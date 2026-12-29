#!/usr/bin/env bash
#
# Shares a folder via SMB, or removes such a share again. Existing shares in
# smb.conf stay untouched. For Debian based containers, VMs and Proxmox hosts.
# Run as root (see README.md):
#   SHARE_PATH=/srv/data bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/scripts/smb-share.sh)"

set -Eeuo pipefail

SHARE_PATH="${SHARE_PATH:-}"
SHARE_NAME="${SHARE_NAME:-}"
SMB_USER="${SMB_USER:-smbuser}"
SMB_PASSWORD="${SMB_PASSWORD:-}"
READ_ONLY="${READ_ONLY:-no}"
FORCE_USER="${FORCE_USER:-}"
REMOVE="${REMOVE:-no}"

SMB_CONF=/etc/samba/smb.conf
NEW_CONF=""
CURRENT_STEP="Checking prerequisites"

log() {
  CURRENT_STEP="$*"
  echo "[$(date +%H:%M:%S)] $*"
}

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

cleanup() {
  [[ -z "$NEW_CONF" ]] || rm -f "$NEW_CONF"
}

install_samba() {
  command -v smbd >/dev/null 2>&1 && return 0

  export DEBIAN_FRONTEND=noninteractive
  log "Updating package lists"
  apt-get update -qq
  log "Installing samba (this can take a few minutes)"
  apt-get install -y -qq samba >/dev/null
}

# Copy of smb.conf without the block this script wrote for SHARE_NAME.
prepare_config() {
  NEW_CONF="$(mktemp)"
  sed "/^# BEGIN smb-share ${SHARE_NAME}\$/,/^# END smb-share ${SHARE_NAME}\$/d" \
    "$SMB_CONF" >"$NEW_CONF"
}

apply_config() {
  testparm -s "$NEW_CONF" >/dev/null 2>&1 ||
    fail "Samba rejects the new configuration, ${SMB_CONF} is unchanged."
  [[ -f "${SMB_CONF}.orig" ]] || cp "$SMB_CONF" "${SMB_CONF}.orig"
  cat "$NEW_CONF" >"$SMB_CONF"
  systemctl enable -q smbd
  systemctl restart smbd
}

setup_user() {
  local credentials_file="/root/smb-${SMB_USER}.creds"
  local password="$SMB_PASSWORD"
  local user_exists=no

  if pdbedit -L 2>/dev/null | cut -d: -f1 | grep -qxF "$SMB_USER"; then
    user_exists=yes
  fi

  # Keep the password of existing users, other clients already rely on it.
  if [[ -z "$password" && "$user_exists" == yes ]]; then
    log "Keeping the password of the existing SMB user '${SMB_USER}'"
    return 0
  fi
  if [[ -z "$password" ]]; then
    password="$(head -c 512 /dev/urandom | tr -dc 'A-Za-z0-9' | cut -c1-20)"
  fi

  log "Creating SMB user '${SMB_USER}'"
  id "$SMB_USER" >/dev/null 2>&1 ||
    useradd --system --no-create-home --shell /usr/sbin/nologin "$SMB_USER"
  printf '%s\n%s\n' "$password" "$password" | smbpasswd -s -a "$SMB_USER" >/dev/null

  log "Saving credentials to ${credentials_file}"
  (
    umask 077
    printf 'User: %s\nPassword: %s\n' "$SMB_USER" "$password" >"$credentials_file"
  )
}

add_share() {
  local force_user="$FORCE_USER"

  # File access runs as the folder owner, so no permissions have to be changed.
  if [[ -z "$force_user" ]]; then
    force_user="$(stat -c %U "$SHARE_PATH")"
  fi
  id "$force_user" >/dev/null 2>&1 ||
    fail "Folder owner '${force_user}' is no known user. Set FORCE_USER."

  prepare_config
  if grep -qi "^[[:space:]]*\[${SHARE_NAME}\]" "$NEW_CONF"; then
    fail "Share '${SHARE_NAME}' already exists in ${SMB_CONF}. Set another SHARE_NAME."
  fi

  setup_user

  log "Sharing ${SHARE_PATH} as '${SHARE_NAME}' (file access as '${force_user}')"
  # Make sure the file ends with a newline before appending.
  [[ -z "$(tail -c 1 "$NEW_CONF")" ]] || echo >>"$NEW_CONF"
  cat >>"$NEW_CONF" <<EOF
# BEGIN smb-share ${SHARE_NAME}
[${SHARE_NAME}]
   path = ${SHARE_PATH}
   valid users = ${SMB_USER}
   force user = ${force_user}
   read only = ${READ_ONLY}
# END smb-share ${SHARE_NAME}
EOF
  apply_config

  log "Done. Share: \\\\$(hostname -I | awk '{ print $1 }')\\${SHARE_NAME}"
  if [[ -f "/root/smb-${SMB_USER}.creds" ]]; then
    echo "Credentials: cat /root/smb-${SMB_USER}.creds"
  fi
}

remove_share() {
  grep -qsxF "# BEGIN smb-share ${SHARE_NAME}" "$SMB_CONF" ||
    fail "No share '${SHARE_NAME}' created by this script."

  log "Removing share '${SHARE_NAME}'"
  prepare_config
  apply_config
  log "Done. Folder, files and SMB user were kept."
}

main() {
  trap 'echo "ERROR: Failed at step: ${CURRENT_STEP}" >&2' ERR
  trap cleanup EXIT

  [[ "$EUID" -eq 0 ]] || fail "Run this script as root."
  [[ "$REMOVE" == yes || "$REMOVE" == no ]] || fail "REMOVE must be yes or no."

  if [[ -n "$SHARE_PATH" ]]; then
    [[ -d "$SHARE_PATH" ]] || fail "SHARE_PATH is not an existing folder."
    SHARE_PATH="$(realpath "$SHARE_PATH")"
    [[ -n "$SHARE_NAME" ]] || SHARE_NAME="$(basename "$SHARE_PATH")"
  fi
  [[ "$SHARE_NAME" =~ ^[A-Za-z0-9_-]+$ ]] ||
    fail "Set SHARE_NAME (letters, digits, '_' and '-' only)."
  [[ ! "${SHARE_NAME,,}" =~ ^(global|homes|printers)$ ]] || fail "SHARE_NAME is reserved by Samba."

  if [[ "$REMOVE" == yes ]]; then
    remove_share
    return 0
  fi

  [[ -n "$SHARE_PATH" ]] || fail "Set SHARE_PATH to the folder you want to share."
  # '%' and a trailing backslash have a special meaning in smb.conf.
  [[ "$SHARE_PATH" != / && "$SHARE_PATH" != *[%$'\n']* && "$SHARE_PATH" != *\\ ]] ||
    fail "SHARE_PATH must not be '/' and must not contain '%', newlines or a trailing backslash."
  [[ "$SMB_USER" =~ ^[a-z_][a-z0-9_-]*$ && "$SMB_USER" != root ]] || fail "Invalid SMB_USER."
  [[ "$READ_ONLY" == yes || "$READ_ONLY" == no ]] || fail "READ_ONLY must be yes or no."

  install_samba
  add_share
}

main
