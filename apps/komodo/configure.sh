#!/usr/bin/env bash
#
# Configures a Komodo container created by the community script: database
# backups on a host directory, no self-registration, an onboarding key for
# further Docker servers and a resource sync for the stacks in this repo.
# Run as root INSIDE the container (see README.md):
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/komodo/configure.sh)"

set -Eeuo pipefail

BACKUP_DIR="${BACKUP_DIR:-/mnt/backups}"
TIMEZONE="${TIMEZONE:-Europe/Berlin}"
SYNC_REPO="${SYNC_REPO:-marcelbarner/homelab}"
SYNC_BRANCH="${SYNC_BRANCH:-main}"
SYNC_PATH="${SYNC_PATH:-apps/komodo/stacks.toml}"
SYNC_NAME="${SYNC_NAME:-homelab}"

KOMODO_DIR="${KOMODO_DIR:-/opt/komodo}"
KOMODO_URL="${KOMODO_URL:-http://127.0.0.1:9120}"
KOMODO_CREDENTIALS="${KOMODO_CREDENTIALS:-/root/komodo.creds}"
KEY_FILE="${KEY_FILE:-/root/komodo-onboarding.key}"

CURRENT_STEP="Checking prerequisites"
TOKEN=""

log() {
  CURRENT_STEP="$*"
  echo "[$(date +%H:%M:%S)] $*"
}

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

# api <auth|read|write> <request> <json>; secrets stay out of the process list.
api() {
  local -a headers=(-H "content-type: application/json")
  local path="$1/$2"
  curl -fsS "${headers[@]}" -K <(printf 'header = "authorization: %s"\n' "$TOKEN") \
    --data @- "${KOMODO_URL}/${path}" <<<"$3"
}

compose() {
  local file
  file="$(find "$KOMODO_DIR" -maxdepth 1 -name '*.compose.yaml' -print -quit)"
  docker compose -p komodo -f "$file" \
    --env-file "${KOMODO_DIR}/core.env" --env-file "${KOMODO_DIR}/periphery.env" "$@"
}

set_env() {
  local file="$1" key="$2" value="$3"

  sed -i "/^${key}=/d" "$file"
  # Make sure the file ends with a newline before appending.
  [[ -z "$(tail -c 1 "$file")" ]] || echo >>"$file"
  echo "${key}=${value}" >>"$file"
}

wait_for_komodo() {
  local attempt
  for attempt in $(seq 1 60); do
    curl -fs -o /dev/null "$KOMODO_URL" && return
    sleep 3
  done
  fail "Komodo does not answer on ${KOMODO_URL} after ${attempt} attempts."
}

configure_core() {
  log "Storing database backups in ${BACKUP_DIR}"
  mountpoint -q "$BACKUP_DIR" 2>/dev/null ||
    echo "WARNING: ${BACKUP_DIR} is not a mount point, backups stay on the container disk." >&2
  mkdir -p "$BACKUP_DIR"

  # Kept from the first run, so that the original files can be restored.
  [[ -f "${KOMODO_DIR}/core.env.orig" ]] || cp -p "${KOMODO_DIR}/core.env" "${KOMODO_DIR}/core.env.orig"

  set_env "${KOMODO_DIR}/core.env" COMPOSE_KOMODO_BACKUPS_PATH "$BACKUP_DIR"
  set_env "${KOMODO_DIR}/core.env" TZ "$TIMEZONE"
  set_env "${KOMODO_DIR}/core.env" KOMODO_DISABLE_USER_REGISTRATION true

  log "Restarting Komodo"
  compose up -d >/dev/null 2>&1 || fail "docker compose up failed, see: docker compose -p komodo logs"
  wait_for_komodo
}

login() {
  log "Logging in"
  KOMODO_USER="${KOMODO_USER:-$(sed -n 's/^Admin User *: //p' "$KOMODO_CREDENTIALS" 2>/dev/null | tail -n 1)}"
  KOMODO_PASSWORD="${KOMODO_PASSWORD:-$(sed -n 's/^Admin Password: //p' "$KOMODO_CREDENTIALS" 2>/dev/null | tail -n 1)}"
  [[ -n "$KOMODO_USER" && -n "$KOMODO_PASSWORD" ]] ||
    fail "No credentials in ${KOMODO_CREDENTIALS}. Pass KOMODO_USER and KOMODO_PASSWORD."

  local body
  body="$(USER_NAME="$KOMODO_USER" PASSWORD="$KOMODO_PASSWORD" jq -n '{username: env.USER_NAME, password: env.PASSWORD}')"
  TOKEN="$(api auth/login LoginLocalUser "$body" | jq -r '.data.jwt // .jwt // empty')"
  [[ -n "$TOKEN" ]] || fail "Login failed. Accounts with two-factor authentication are not supported."
}

create_onboarding_key() {
  if [[ -s "$KEY_FILE" ]]; then
    log "Onboarding key exists already in ${KEY_FILE}"
    return
  fi
  log "Creating an onboarding key for further servers"
  local key
  key="$(api write CreateOnboardingKey "{\"name\": \"homelab-$(date +%s)\"}" | jq -r '.private_key // empty')"
  [[ -n "$key" ]] || fail "Komodo returned no onboarding key."
  (
    umask 077
    echo "$key" >"$KEY_FILE"
  )
}

create_resource_sync() {
  if api read ListResourceSyncs '{}' | jq -e --arg name "$SYNC_NAME" 'any(.[]; .name == $name)' >/dev/null; then
    log "Resource sync '${SYNC_NAME}' exists already"
    return
  fi
  log "Creating resource sync '${SYNC_NAME}' for ${SYNC_REPO}/${SYNC_PATH}"
  api write CreateResourceSync "$(jq -n --arg name "$SYNC_NAME" --arg repo "$SYNC_REPO" \
    --arg branch "$SYNC_BRANCH" --arg path "$SYNC_PATH" \
    '{name: $name, config: {repo: $repo, branch: $branch, resource_path: [$path]}}')" >/dev/null
}

main() {
  trap 'echo "ERROR: Failed at step: ${CURRENT_STEP}" >&2' ERR

  [[ "$EUID" -eq 0 ]] || fail "Run this script as root."
  [[ -f "${KOMODO_DIR}/core.env" ]] ||
    fail "No Komodo found. Run this inside the container, not on the Proxmox host."
  [[ "$BACKUP_DIR" == /* ]] || fail "BACKUP_DIR must be an absolute path."

  command -v jq >/dev/null || {
    log "Installing jq"
    apt-get update -qq
    apt-get install -y -qq jq >/dev/null
  }
  configure_core
  login
  create_onboarding_key
  if [[ -n "$SYNC_REPO" ]]; then
    create_resource_sync
  fi

  log "Done. Onboarding key for further servers: cat ${KEY_FILE}"
}

main
