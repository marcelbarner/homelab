#!/usr/bin/env bash
#
# Connects a Docker server (created by the Docker community script) to Komodo:
# installs the Periphery agent, which registers itself with an onboarding key.
# Run as root INSIDE the container (see README.md):
#   KOMODO_URL=http://<komodo>:9120 bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/docker/configure.sh)"

set -Eeuo pipefail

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
