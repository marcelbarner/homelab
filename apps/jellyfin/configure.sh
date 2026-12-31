#!/usr/bin/env bash
#
# Connects a Jellyfin container created by the community script with the
# recordings of the Tvheadend container: read-only over SSHFS, plus one library
# for series and one for movies.
# Run on the Proxmox host, see README.md:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/jellyfin/configure.sh)"
#
# The script runs itself inside both containers, ROLE selects the part.

set -Eeuo pipefail

RAW_URL="${RAW_URL:-https://raw.githubusercontent.com/marcelbarner/homelab/main/apps}"

READER=media-reader
MOUNT_DIR=/media/recordings
KEY_DIR="${KEY_DIR:-/etc/jellyfin-homelab}"
JELLYFIN_URL="${JELLYFIN_URL:-http://localhost:8096}"

# Everything goes to stderr, stdout carries the keys back to the host.
log() {
  echo "[$(date +%H:%M:%S)] $*" >&2
}

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

install_packages() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq >&2
  apt-get install -y -qq "$@" >&2
}

# --- Proxmox host ------------------------------------------------------------

# container_id <hostname>: empty if there is no such container.
container_id() {
  local ids
  ids="$(pct list | awk -v name="$1" 'NR > 1 && $NF == name { print $1 }')"
  [[ "$ids" != *$'\n'* ]] || fail "Several containers are named '$1'. Pass their ID."
  echo "$ids"
}

container_ip() {
  pct exec "$1" -- hostname -I | awk '{ print $1 }'
}

ensure_running() {
  [[ "$(pct status "$1")" == *running* ]] || pct start "$1"
  local attempt
  for attempt in $(seq 1 30); do
    [[ -n "$(container_ip "$1" 2>/dev/null)" ]] && return
    sleep 2
  done
  fail "Container $1 has no network after ${attempt} attempts."
}

# SSHFS needs FUSE, which a container has to be allowed to use.
ensure_fuse() {
  local id="$1" features
  features="$(pct config "$id" | sed -n 's/^features: //p')"
  [[ ",${features}," != *,fuse=1,* ]] || return 0
  log "Allowing FUSE in container ${id} (restarts it)"
  pct set "$id" -features "${features:+${features},}fuse=1"
  pct reboot "$id"
}

# run_inside <id> [NAME=value ...]
run_inside() {
  local id="$1"
  shift
  # The inner shell expands $1, not this one.
  # shellcheck disable=SC2016
  pct exec "$id" -- env "$@" bash -c 'script="$(curl -fsSL "$1")" && bash -c "$script"' _ "${RAW_URL}/jellyfin/configure.sh"
}

run_on_host() {
  local tvheadend="${TVH_CTID:-$(container_id tvheadend)}"
  local jellyfin="${CTID:-$(container_id jellyfin)}"
  [[ -n "$tvheadend" ]] || fail "No container 'tvheadend'. Pass TVH_CTID."
  [[ -n "$jellyfin" ]] || fail "No container 'jellyfin'. Run the community script first or pass CTID."
  ensure_running "$tvheadend"
  ensure_fuse "$jellyfin"
  ensure_running "$jellyfin"

  local public_key answer
  log "Creating the key in the Jellyfin container ${jellyfin}"
  public_key="$(run_inside "$jellyfin" ROLE=key)"
  [[ "$public_key" == ssh-* ]] || fail "No public key from the Jellyfin container."

  log "Granting read access in the Tvheadend container ${tvheadend}"
  answer="$(run_inside "$tvheadend" ROLE=server "PUBLIC_KEY=${public_key}")"
  local host_key recordings
  host_key="$(sed -n 's/^HOSTKEY=//p' <<<"$answer")"
  recordings="$(sed -n 's/^RECORDINGS=//p' <<<"$answer")"
  [[ -n "$host_key" && -n "$recordings" ]] || fail "No answer from the Tvheadend container."

  local -a variables=(ROLE=client "TVH_IP=${TVH_IP:-$(container_ip "$tvheadend")}"
    "TVH_HOSTKEY=${host_key}" "TVH_DIR=${recordings}")
  local name
  for name in JELLYFIN_USER JELLYFIN_PASSWORD; do
    [[ -z "${!name:-}" ]] || variables+=("${name}=${!name}")
  done
  run_inside "$jellyfin" "${variables[@]}"
  log "Jellyfin: http://$(container_ip "$jellyfin"):8096"
}

# --- Jellyfin container: key -------------------------------------------------

create_key() {
  if ! command -v ssh-keygen >/dev/null || ! command -v sshfs >/dev/null; then
    install_packages sshfs openssh-client
  fi
  mkdir -p "$KEY_DIR"
  chmod 700 "$KEY_DIR"
  [[ -f "${KEY_DIR}/id_ed25519" ]] ||
    ssh-keygen -q -t ed25519 -N '' -C jellyfin -f "${KEY_DIR}/id_ed25519"
  cat "${KEY_DIR}/id_ed25519.pub"
}

# --- Tvheadend container -----------------------------------------------------

setup_server() {
  local RECORDINGS_DIR=""
  # shellcheck source=/dev/null
  [[ ! -f /etc/tvheadend-homelab.conf ]] || source /etc/tvheadend-homelab.conf
  [[ -n "$RECORDINGS_DIR" ]] || fail "Run the Tvheadend configure.sh first."
  [[ "${PUBLIC_KEY:-}" == ssh-* ]] || fail "PUBLIC_KEY is missing."

  command -v sshd >/dev/null || install_packages openssh-server
  ssh-keygen -A >&2

  local home="/var/lib/${READER}"
  id "$READER" >/dev/null 2>&1 ||
    useradd --system --create-home --home-dir "$home" --shell /usr/sbin/nologin "$READER"
  # No password at all, the key is the only way in.
  usermod -p '*' "$READER"
  mkdir -p "${home}/.ssh"
  # Read-only file transfer and nothing else.
  echo "restrict,command=\"internal-sftp -R\" ${PUBLIC_KEY}" >"${home}/.ssh/authorized_keys"
  chmod 755 "$home" "${home}/.ssh"
  chmod 644 "${home}/.ssh/authorized_keys"

  # The libraries need their folders before the first recording.
  local folder
  for folder in tv tv/tvshows tv/tvmovies; do
    mkdir -p "${RECORDINGS_DIR}/${folder}"
    chown hts:video "${RECORDINGS_DIR}/${folder}"
  done

  systemctl enable -q ssh >&2
  systemctl restart ssh >&2

  echo "HOSTKEY=$(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)"
  echo "RECORDINGS=${RECORDINGS_DIR}/tv"
}

# --- Jellyfin container: mount and libraries ---------------------------------

setup_mount() {
  [[ -n "${TVH_IP:-}" && -n "${TVH_HOSTKEY:-}" && -n "${TVH_DIR:-}" ]] ||
    fail "TVH_IP, TVH_HOSTKEY and TVH_DIR are required."
  log "Mounting the recordings from ${TVH_IP} to ${MOUNT_DIR}"
  echo "${TVH_IP} ${TVH_HOSTKEY}" >"${KEY_DIR}/known_hosts"
  mkdir -p "$MOUNT_DIR"
  systemctl stop media-recordings.mount 2>/dev/null || true
  umount -l "$MOUNT_DIR" 2>/dev/null || true

  local options="ro,_netdev,nofail,allow_other,reconnect,ServerAliveInterval=15,ServerAliveCountMax=3"
  options+=",IdentityFile=${KEY_DIR}/id_ed25519,UserKnownHostsFile=${KEY_DIR}/known_hosts"
  options+=",StrictHostKeyChecking=yes"
  sed -i "\# ${MOUNT_DIR} #d" /etc/fstab
  echo "${READER}@${TVH_IP}:${TVH_DIR} ${MOUNT_DIR} fuse.sshfs ${options} 0 0" >>/etc/fstab

  # Containers cannot use systemd automounts, so a timer retries the mount for
  # as long as the Tvheadend container is not up yet.
  cat >/etc/systemd/system/jellyfin-recordings.service <<'EOF'
[Unit]
Description=Mount the Tvheadend recordings

[Service]
Type=oneshot
ExecStart=/usr/bin/systemctl start media-recordings.mount
EOF
  cat >/etc/systemd/system/jellyfin-recordings.timer <<'EOF'
[Unit]
Description=Retry to mount the Tvheadend recordings

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min

[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload
  if ! systemctl start media-recordings.mount ||
    ! ls "${MOUNT_DIR}/tvshows" "${MOUNT_DIR}/tvmovies" >/dev/null; then
    fail "Cannot read ${MOUNT_DIR}, see: journalctl -u media-recordings.mount"
  fi
  systemctl enable -q jellyfin-recordings.timer
  systemctl restart jellyfin-recordings.timer
}

# jellyfin <path> [curl arguments]
jellyfin() {
  local path="$1"
  shift
  curl -fsS -m 60 -K <(printf 'header = "Authorization: %s"\n' "$AUTHORIZATION") \
    -H 'Content-Type: application/json' "${JELLYFIN_URL}${path}" "$@"
}

# add_library <name> <type> <folder>
add_library() {
  local name="$1" type="$2" folder="$3"
  if jellyfin /Library/VirtualFolders | jq -e --arg path "$folder" 'any(.[].Locations[]?; . == $path)' >/dev/null; then
    log "Library for ${folder} exists already"
    return
  fi
  log "Adding library ${name}"
  jellyfin "/Library/VirtualFolders?name=${name}&collectionType=${type}&refreshLibrary=false" -X POST \
    -d "$(jq -n --arg path "$folder" '{LibraryOptions: {PathInfos: [{Path: $path}]}}')"
}

setup_libraries() {
  if [[ -z "${JELLYFIN_USER:-}" || -z "${JELLYFIN_PASSWORD:-}" ]]; then
    log "No JELLYFIN_USER and JELLYFIN_PASSWORD: add the libraries yourself or run again with both."
    log "Series: ${MOUNT_DIR}/tvshows, movies: ${MOUNT_DIR}/tvmovies"
    return
  fi
  command -v jq >/dev/null || install_packages jq
  AUTHORIZATION='MediaBrowser Client=\"homelab\", Device=\"configure\", DeviceId=\"homelab-configure\", Version=\"1\"'

  local answer token
  answer="$(jellyfin /Users/AuthenticateByName -X POST \
    --data-binary @<(jq -n '{Username: env.JELLYFIN_USER, Pw: env.JELLYFIN_PASSWORD}'))" ||
    fail "Login failed. Finish the Jellyfin wizard first and check JELLYFIN_USER and JELLYFIN_PASSWORD."
  token="$(jq -r '.AccessToken' <<<"$answer")"
  AUTHORIZATION+=", Token=\\\"${token}\\\""

  add_library Serien tvshows "${MOUNT_DIR}/tvshows"
  add_library Filme movies "${MOUNT_DIR}/tvmovies"
  # One scan for both, two started side by side can miss files.
  jellyfin /Library/Refresh -X POST

  # Changes on a network mount are not noticed, so look for them every hour.
  local task
  task="$(jellyfin /ScheduledTasks | jq -r '.[] | select(.Key == "RefreshLibrary") | .Id')"
  jellyfin "/ScheduledTasks/${task}/Triggers" -X POST \
    -d '[{"Type": "IntervalTrigger", "IntervalTicks": 36000000000}]'
}

main() {
  trap 'echo "ERROR: Failed at line ${LINENO}" >&2' ERR
  if command -v pct >/dev/null 2>&1; then
    run_on_host
    return
  fi
  [[ "$EUID" -eq 0 ]] || fail "Run this script as root."
  case "${ROLE:-}" in
    key) create_key ;;
    server) setup_server ;;
    client)
      setup_mount
      setup_libraries
      log "Done"
      ;;
    *) fail "Run this script on the Proxmox host." ;;
  esac
}

main
