#!/usr/bin/env bash
#
# Connects a Docker server (created by the Docker community script) to Komodo:
# installs the Periphery agent, which registers itself with an onboarding key.
# Run on the Proxmox host (or inside the container), see README.md:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/docker/configure.sh)"

set -Eeuo pipefail

# Started on the Proxmox host, the script prepares the container created by the
# community script and then runs itself inside it.
RAW_URL="${RAW_URL:-https://raw.githubusercontent.com/marcelbarner/homelab/main/apps}"

host_log() {
  echo "[$(date +%H:%M:%S)] $*"
}

host_fail() {
  echo "ERROR: $*" >&2
  exit 1
}

# container_id <hostname>: empty if there is no such container.
container_id() {
  local ids
  ids="$(pct list | awk -v name="$1" 'NR > 1 && $NF == name { print $1 }')"
  [[ "$ids" != *$'\n'* ]] || host_fail "Several containers are named '$1'. Pass their ID."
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
  host_fail "Container $1 has no network after ${attempt} attempts."
}

# ensure_mount <id> <host directory> <path in the container>
ensure_mount() {
  local id="$1" source="$2" target="$3" index=0
  if pct config "$id" | grep -qE "^mp[0-9]+:.*[,]mp=${target}(,|$)"; then
    host_log "${target} is mounted already"
    return
  fi
  while pct config "$id" | grep -q "^mp${index}:"; do
    index=$((index + 1))
  done
  host_log "Mounting ${source} to ${target} in container ${id}"
  mkdir -p "$source"
  # root of an unprivileged container
  if pct config "$id" | grep -q '^unprivileged: 1'; then
    chown 100000:100000 "$source"
  fi
  pct set "$id" "-mp${index}" "${source},mp=${target}"
  pct reboot "$id"
}

# run_inside <id> <app> [NAME=value ...]
run_inside() {
  local id="$1" app="$2"
  shift 2
  # The inner shell expands $1, not this one.
  # shellcheck disable=SC2016
  pct exec "$id" -- env "$@" bash -c 'script="$(curl -fsSL "$1")" && bash -c "$script"' _ "${RAW_URL}/${app}/configure.sh"
}

# Only what the caller has set is handed into the container.
forwarded() {
  local name
  for name in "$@"; do
    [[ -z "${!name+set}" ]] || printf '%s=%s\0' "$name" "${!name}"
  done
}

run_on_host() {
  local id="${CTID:-$(container_id "${DOCKER_HOSTNAME:-docker}")}" komodo
  [[ -n "$id" ]] || host_fail "No container 'docker'. Run the community script first or pass CTID."
  komodo="${KOMODO_CTID:-$(container_id komodo)}"
  ensure_running "$id"

  if [[ -n "$komodo" ]]; then
    ensure_running "$komodo"
    KOMODO_URL="${KOMODO_URL:-http://$(container_ip "$komodo"):9120}"
    if [[ -z "${ONBOARDING_KEY:-}" ]] && ! pct exec "$id" -- test -f /etc/komodo/periphery.config.toml; then
      ONBOARDING_KEY="$(pct exec "$komodo" -- cat /root/komodo-onboarding.key)" ||
        host_fail "No onboarding key. Configure Komodo first."
    fi
  fi

  local -a variables
  mapfile -d '' variables < <(forwarded KOMODO_URL ONBOARDING_KEY SERVER_NAME KOMODO_VERSION CONNECT_TIMEOUT)
  run_inside "$id" docker "${variables[@]}"

  if [[ -n "$komodo" ]]; then
    host_log "Rolling out the stacks"
    run_inside "$komodo" komodo RUN_SYNC=yes
  fi
}

if command -v pct >/dev/null 2>&1; then
  run_on_host
  exit
fi

KOMODO_URL="${KOMODO_URL:-}"
ONBOARDING_KEY="${ONBOARDING_KEY:-}"
SERVER_NAME="${SERVER_NAME:-$(hostname)}"
KOMODO_VERSION="${KOMODO_VERSION:-}"
CONNECT_TIMEOUT="${CONNECT_TIMEOUT:-60}"

INSTALLER_URL="${INSTALLER_URL:-https://raw.githubusercontent.com/moghtech/komodo/main/scripts/setup-periphery.py}"
CONFIG=/etc/komodo/periphery.config.toml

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
  log "Installing curl, git and python3"
  apt-get update -qq
  apt-get install -y -qq curl ca-certificates git python3 >/dev/null
}

install_periphery() {
  local installer
  installer="$(mktemp)"
  log "Installing the Komodo Periphery agent"
  curl -fsSL "$INSTALLER_URL" -o "$installer"

  local -a arguments=(--core-address "$KOMODO_URL" --connect-as "$SERVER_NAME")
  [[ -z "$KOMODO_VERSION" ]] || arguments+=(--version "$KOMODO_VERSION")
  # The key goes through the environment, so that "ps" does not show it.
  if [[ -n "$ONBOARDING_KEY" ]]; then
    PERIPHERY_ONBOARDING_KEY="$ONBOARDING_KEY" python3 "$installer" "${arguments[@]}"
  else
    python3 "$installer" "${arguments[@]}"
  fi
  rm -f "$installer"

  # The installer keeps an existing config, so update the values on re-runs.
  sed -i "s|^core_address = .*|core_address = \"${KOMODO_URL}\"|; s|^connect_as = .*|connect_as = \"${SERVER_NAME}\"|" "$CONFIG"
  if [[ -n "$ONBOARDING_KEY" ]] && ! grep -q '^onboarding_key = ' "$CONFIG"; then
    # At the top, so that it does not end up inside a table.
    sed -i "1i onboarding_key = \"${ONBOARDING_KEY}\"" "$CONFIG"
  fi
  chmod 600 "$CONFIG"
}

start_periphery() {
  log "Starting the agent and waiting for the connection to Komodo"
  local since
  since="$(date '+%F %T')"
  systemctl daemon-reload
  systemctl enable -q periphery
  systemctl restart periphery

  local deadline=$((SECONDS + CONNECT_TIMEOUT))
  until journalctl -u periphery --since "$since" --no-pager 2>/dev/null | grep -q 'Logged in to Komodo Core'; do
    ((SECONDS < deadline)) ||
      fail "No connection to ${KOMODO_URL}. Check the address and the key: journalctl -u periphery"
    sleep 3
  done
}

# The key is only needed once, the agent has its own key pair from now on.
remove_onboarding_key() {
  sed -i '/^onboarding_key = /d' "$CONFIG"
  systemctl restart periphery
}

main() {
  trap 'echo "ERROR: Failed at step: ${CURRENT_STEP}" >&2' ERR

  [[ "$EUID" -eq 0 ]] || fail "Run this script as root."
  command -v docker >/dev/null ||
    fail "No Docker found. Run this inside the Docker container, not on the Proxmox host."
  # On re-runs the address is already known.
  if [[ -z "$KOMODO_URL" && -f "$CONFIG" ]]; then
    KOMODO_URL="$(sed -n 's/^core_address = "\(.*\)"/\1/p' "$CONFIG")"
  fi
  [[ "$KOMODO_URL" =~ ^(http|https|ws|wss)://[A-Za-z0-9._:-]+/?$ ]] ||
    fail "Pass KOMODO_URL, for example http://<komodo>:9120."
  [[ "$SERVER_NAME" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid SERVER_NAME."

  # A key is only required if this server has not been registered yet.
  if [[ -z "$ONBOARDING_KEY" && ! -f "$CONFIG" ]]; then
    read -rsp "Onboarding key from Komodo: " ONBOARDING_KEY
    echo
  fi
  [[ -n "$ONBOARDING_KEY" || -f "$CONFIG" ]] || fail "Pass ONBOARDING_KEY."
  [[ "$ONBOARDING_KEY" =~ ^[A-Za-z0-9+/=._-]*$ ]] || fail "Invalid ONBOARDING_KEY."

  install_packages
  install_periphery
  start_periphery
  remove_onboarding_key

  log "Done. Server '${SERVER_NAME}' is connected to ${KOMODO_URL}."
}

main
