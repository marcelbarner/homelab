#!/usr/bin/env bash
#
# Migration, step 2: imports an export into a NEW Paperless-ngx container
# created by the community script. The database is recreated, so users and
# settings of the old instance replace those of the new one. Refuses to run if
# the new instance already contains documents.
# Run as root INSIDE the NEW container (see README.md):
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/import.sh)"

set -Eeuo pipefail

IMPORT_DIR="${IMPORT_DIR:-/opt/paperless_data/import}"

CONFIG=/opt/paperless/paperless.conf
PYTHON=/opt/paperless/.venv/bin/python
SERVICES=(paperless-webserver paperless-scheduler paperless-task-queue paperless-consumer)
CURRENT_STEP="Checking prerequisites"

log() {
  CURRENT_STEP="$*"
  echo "[$(date +%H:%M:%S)] $*"
}

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

manage() {
  "$PYTHON" /opt/paperless/src/manage.py "$@"
}

read_option() {
  sed -n "s/^$1=//p" "$CONFIG" | tail -n 1 | tr -d "\"'"
}

check_version() {
  local export_version="" installed_version=""

  if [[ -f "${IMPORT_DIR}/metadata.json" ]]; then
    export_version="$("$PYTHON" -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' \
      "${IMPORT_DIR}/metadata.json")"
  fi
  [[ ! -f "${HOME}/.paperless" ]] || installed_version="$(<"${HOME}/.paperless")"
  installed_version="${installed_version#v}"

  if [[ -z "$export_version" || -z "$installed_version" ]]; then
    log "WARNING: Cannot compare versions, the importer checks again"
    return 0
  fi
  [[ "$export_version" == "$installed_version" ]] ||
    fail "Export is from ${export_version}, this instance runs ${installed_version}. Update both to the same version."
}

check_instance_is_empty() {
  local count

  log "Checking that this instance has no documents"
  count="$(manage shell -c 'from documents.models import Document; print(Document.global_objects.count())' | tail -n 1)"
  [[ "$count" == 0 ]] ||
    fail "This instance already has ${count} documents (including trash). Use a new container."
}

recreate_database() {
  local database user

  database="$(read_option PAPERLESS_DBNAME)"
  user="$(read_option PAPERLESS_DBUSER)"
  [[ -n "$database" && -n "$user" ]] || fail "PAPERLESS_DBNAME or PAPERLESS_DBUSER missing in ${CONFIG}."

  # The importer needs an empty database, without the admin user of the installer.
  log "Recreating database '${database}'"
  runuser -u postgres -- dropdb --force "$database"
  runuser -u postgres -- createdb --owner "$user" --encoding UTF8 --template template0 "$database"
  manage migrate --no-input >/dev/null
}

import_documents() {
  log "Importing documents (this can take a while)"
  manage document_importer "$IMPORT_DIR" --no-progress-bar

  log "Applying the filename format"
  manage document_renamer --no-progress-bar
}

main() {
  trap '((BASH_SUBSHELL)) || echo "ERROR: Failed at step: ${CURRENT_STEP}" >&2' ERR

  [[ "$EUID" -eq 0 ]] || fail "Run this script as root."
  [[ -f "$CONFIG" && -x "$PYTHON" ]] ||
    fail "No Paperless-ngx found. Run this inside the new container, not on the Proxmox host."
  [[ -f "${IMPORT_DIR}/manifest.json" ]] ||
    fail "No export found: ${IMPORT_DIR}/manifest.json is missing."

  IMPORT_DIR="$(realpath "$IMPORT_DIR")"
  # Paperless finds paperless.conf relative to the working directory.
  cd /opt/paperless/src

  check_version
  check_instance_is_empty

  log "Stopping Paperless services"
  systemctl stop "${SERVICES[@]}"
  recreate_database
  import_documents
  log "Starting Paperless services"
  systemctl start "${SERVICES[@]}"

  log "Done. Log in with the users of the old instance."
}

main
