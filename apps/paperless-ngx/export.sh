#!/usr/bin/env bash
#
# Migration, step 1: exports all documents of an existing Paperless-ngx
# container with readable file names and shares the export read only via SMB.
# The configuration of this instance is not changed.
# Run as root INSIDE the OLD container (see README.md):
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/export.sh)"

set -Eeuo pipefail

# Separate variable: braces cannot be used inside a ${VAR:-default} expansion.
DEFAULT_FILENAME_FORMAT='{{ owner_username }}_{{ created }}_{{ correspondent }}_{{ title }}_{{ doc_pk }}'
FILENAME_FORMAT="${FILENAME_FORMAT:-$DEFAULT_FILENAME_FORMAT}"
SMB_USER="${SMB_USER:-migration}"

# Fixed path on purpose: the export deletes unknown files in this directory.
EXPORT_DIR=/opt/paperless_migration
SHARE_SCRIPT_URL=https://raw.githubusercontent.com/marcelbarner/homelab/main/scripts/smb-share.sh
CURRENT_STEP="Checking prerequisites"

log() {
  CURRENT_STEP="$*"
  echo "[$(date +%H:%M:%S)] $*"
}

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

find_python() {
  local candidate
  for candidate in /opt/paperless/.venv/bin/python /opt/paperless/venv/bin/python; do
    if [[ -x "$candidate" ]]; then
      echo "$candidate"
      return 0
    fi
  done
  command -v python3
}

export_documents() {
  local python
  python="$(find_python)"

  mkdir -p "$EXPORT_DIR"
  # The export contains all documents and account data.
  chmod 700 "$EXPORT_DIR"

  # No new documents may arrive while exporting.
  log "Stopping the Paperless consumer"
  systemctl stop paperless-consumer
  trap 'systemctl start paperless-consumer' EXIT

  log "Exporting to ${EXPORT_DIR} (this can take a while)"
  # Environment variables take precedence over paperless.conf.
  cd /opt/paperless/src
  PAPERLESS_FILENAME_FORMAT="$FILENAME_FORMAT" "$python" manage.py \
    document_exporter "$EXPORT_DIR" --use-filename-format --delete --no-progress-bar
}

share_export() {
  local share_script

  log "Sharing the export via SMB"
  share_script="$(curl -fsSL "$SHARE_SCRIPT_URL")"
  SHARE_PATH="$EXPORT_DIR" SHARE_NAME=paperless-export SMB_USER="$SMB_USER" \
    FORCE_USER=root READ_ONLY=yes REMOVE=no bash -c "$share_script"
}

main() {
  trap 'echo "ERROR: Failed at step: ${CURRENT_STEP}" >&2' ERR

  [[ "$EUID" -eq 0 ]] || fail "Run this script as root."
  [[ -f /opt/paperless/src/manage.py ]] ||
    fail "No Paperless-ngx found. Run this inside the container, not on the Proxmox host."

  export_documents
  share_export

  log "Done. Exported with Paperless-ngx $(cat "${HOME}/.paperless" 2>/dev/null || echo 'of unknown version')."
  echo "The new instance must run the same version."
}

main
