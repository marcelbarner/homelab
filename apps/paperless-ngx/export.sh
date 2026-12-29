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

# Storage paths of documents take precedence over the filename format, so they
# are ignored while naming the files. Only copies are changed: the database and
# the manifest keep the storage paths.
read -r -d '' EXPORT_CODE <<'EOF' || true
import copy, os
from django.core.management import call_command
from documents.management.commands import document_exporter as exporter

original = exporter.generate_filename

def without_storage_path(document, **kwargs):
    document = copy.copy(document)
    document.storage_path = None
    if getattr(document, "root_document_id", None) is not None:
        root = copy.copy(document.root_document)
        root.storage_path = None
        document.root_document = root
    return original(document, **kwargs)

exporter.generate_filename = without_storage_path
call_command("document_exporter", os.environ["EXPORT_DIR"],
             "--use-filename-format", "--delete", "--no-progress-bar")
EOF

# Fails unless the file names are safe to copy and, for the default format,
# contain the document ID.
read -r -d '' VERIFY_CODE <<'EOF' || true
import json, sys

entries = json.load(open(sys.argv[1] + "/manifest.json", encoding="utf-8"))
documents = [e for e in entries if e["model"] == "documents.document"]
problems, seen = [], set()
for entry in documents:
    name = entry["__exported_file_name__"]
    if sys.argv[2] == "yes" and not name.rsplit(".", 1)[0].endswith("_%07d" % entry["pk"]):
        problems.append("without document ID: " + name)
    if name.lower() in seen:
        problems.append("collides on Windows: " + name)
    seen.add(name.lower())
for problem in problems[:20]:
    print(problem, file=sys.stderr)
if problems:
    sys.exit("%d of %d file names are wrong." % (len(problems), len(documents)))
print("Checked %d file names, for example:" % len(documents))
for entry in documents[:3]:
    print("  " + entry["__exported_file_name__"])
EOF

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
  EXPORT_DIR="$EXPORT_DIR" PAPERLESS_FILENAME_FORMAT="$FILENAME_FORMAT" \
    "$python" manage.py shell -v 0 -c "$EXPORT_CODE"

  log "Checking the file names"
  local expect_id=no
  [[ "$FILENAME_FORMAT" != "$DEFAULT_FILENAME_FORMAT" ]] || expect_id=yes
  "$python" -c "$VERIFY_CODE" "$EXPORT_DIR" "$expect_id"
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
