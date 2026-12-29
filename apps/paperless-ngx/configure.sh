#!/usr/bin/env bash
#
# Configures a Paperless-ngx container created by the community script:
# SMB share on the consume folder for scanners, German OCR and unique file names.
# Run as root INSIDE the container (see README.md):
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/configure.sh)"

set -Eeuo pipefail

SCAN_USER="${SCAN_USER:-scanner}"
SCAN_SHARE="${SCAN_SHARE:-consume}"
OCR_LANGUAGE="${OCR_LANGUAGE:-deu+eng}"
# Separate variable: braces cannot be used inside a ${VAR:-default} expansion.
DEFAULT_FILENAME_FORMAT='{{ owner_username }}_{{ created }}_{{ correspondent }}_{{ title }}_{{ doc_pk }}'
FILENAME_FORMAT="${FILENAME_FORMAT:-$DEFAULT_FILENAME_FORMAT}"

CURRENT_STEP="Checking prerequisites"

log() {
  CURRENT_STEP="$*"
  echo "[$(date +%H:%M:%S)] $*"
}

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

install_packages() {
  export DEBIAN_FRONTEND=noninteractive
  log "Updating package lists"
  apt-get update -qq
  log "Installing samba and tesseract-ocr-deu (this can take a few minutes)"
  apt-get install -y -qq samba tesseract-ocr-deu >/dev/null
}

setup_scanner_share() {
  local credentials_file=/root/scanner-smb.creds
  local consume_dir=/opt/paperless_data/consume
  local password=""

  # Keep the password on re-runs, otherwise the scanner would need a new one.
  if [[ -f "$credentials_file" ]]; then
    password="$(sed -n 's/^Password: //p' "$credentials_file")"
  fi
  if [[ -z "$password" ]]; then
    password="$(head -c 512 /dev/urandom | tr -dc 'A-Za-z0-9' | cut -c1-20)"
  fi

  log "Creating scanner user '${SCAN_USER}'"
  id "$SCAN_USER" >/dev/null 2>&1 ||
    useradd --system --no-create-home --shell /usr/sbin/nologin "$SCAN_USER"
  printf '%s\n%s\n' "$password" "$password" | smbpasswd -s -a "$SCAN_USER" >/dev/null

  log "Setting up SMB share '${SCAN_SHARE}' on ${consume_dir}"
  mkdir -p "$consume_dir"
  chown "root:$(id -gn "$SCAN_USER")" "$consume_dir"
  chmod 2770 "$consume_dir"

  [[ -f /etc/samba/smb.conf.orig ]] || cp /etc/samba/smb.conf /etc/samba/smb.conf.orig
  cat >/etc/samba/smb.conf <<EOF
[global]
   server role = standalone server
   server min protocol = SMB2
   map to guest = never
   load printers = no
   disable spoolss = yes

[${SCAN_SHARE}]
   path = ${consume_dir}
   valid users = ${SCAN_USER}
   read only = no
   create mask = 0660
   directory mask = 2770
EOF
  systemctl enable -q smbd
  systemctl restart smbd

  log "Saving credentials to ${credentials_file}"
  (
    umask 077
    cat >"$credentials_file" <<EOF
Share:    \\\\$(hostname -I | awk '{ print $1 }')\\${SCAN_SHARE}
User: ${SCAN_USER}
Password: ${password}
EOF
  )
}

set_paperless_option() {
  local key="$1" value="$2" config=/opt/paperless/paperless.conf

  sed -i "/^#\?${key}=/d" "$config"
  # Make sure the file ends with a newline before appending.
  [[ -z "$(tail -c 1 "$config")" ]] || echo >>"$config"
  echo "${key}=${value}" >>"$config"
}

setup_ocr_language() {
  log "Setting Paperless OCR language to ${OCR_LANGUAGE}"
  set_paperless_option PAPERLESS_OCR_LANGUAGE "$OCR_LANGUAGE"
}

setup_filename_format() {
  log "Setting Paperless filename format to ${FILENAME_FORMAT}"
  set_paperless_option PAPERLESS_FILENAME_FORMAT "'${FILENAME_FORMAT}'"
}

setup_consume_subdirectories() {
  log "Enabling subdirectories in the consume folder"
  set_paperless_option PAPERLESS_CONSUMER_RECURSIVE true
}

restart_paperless() {
  log "Restarting Paperless services"
  systemctl restart paperless-webserver paperless-scheduler paperless-task-queue paperless-consumer
}

main() {
  trap 'echo "ERROR: Failed at step: ${CURRENT_STEP}" >&2' ERR

  [[ "$EUID" -eq 0 ]] || fail "Run this script as root."
  [[ -f /opt/paperless/paperless.conf ]] ||
    fail "No Paperless-ngx found. Run this inside the container, not on the Proxmox host."
  [[ "$SCAN_USER" =~ ^[a-z_][a-z0-9_-]*$ && "$SCAN_USER" != root ]] || fail "Invalid SCAN_USER."
  [[ "$SCAN_SHARE" =~ ^[A-Za-z0-9_-]+$ ]] || fail "Invalid SCAN_SHARE."
  [[ "$FILENAME_FORMAT" != *\'* ]] || fail "FILENAME_FORMAT must not contain single quotes."

  install_packages
  setup_scanner_share
  setup_ocr_language
  setup_filename_format
  setup_consume_subdirectories
  restart_paperless

  log "Done. Scanner credentials: cat /root/scanner-smb.creds"
}

main
