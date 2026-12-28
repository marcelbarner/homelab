#!/usr/bin/env bash
#
# Configures a Paperless-ngx container created by the community script: SMB share
# for scanners, German OCR and Office/e-mail import (Tika + Gotenberg).
# Run as root INSIDE the container (see README.md):
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/configure.sh)"

set -euo pipefail

TIKA_IMAGE="${TIKA_IMAGE:-docker.io/apache/tika:3.3.1.0}"
GOTENBERG_IMAGE="${GOTENBERG_IMAGE:-docker.io/gotenberg/gotenberg:8.38}"
SCAN_USER="${SCAN_USER:-scanner}"
SCAN_SHARE="${SCAN_SHARE:-consume}"
OCR_LANGUAGE="${OCR_LANGUAGE:-deu+eng}"
UI_LANGUAGE="${UI_LANGUAGE:-de-de}"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

set_paperless_option() {
  local key="$1" value="$2" config=/opt/paperless/paperless.conf

  sed -i "/^#\?${key}=/d" "$config"
  # Make sure the file ends with a newline before appending.
  [[ -z "$(tail -c 1 "$config")" ]] || echo >>"$config"
  echo "${key}=${value}" >>"$config"
}

install_packages() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq samba docker.io docker-cli tesseract-ocr-deu curl >/dev/null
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

  id "$SCAN_USER" >/dev/null 2>&1 ||
    useradd --system --no-create-home --shell /usr/sbin/nologin "$SCAN_USER"
  printf '%s\n%s\n' "$password" "$password" | smbpasswd -s -a "$SCAN_USER" >/dev/null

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

  (
    umask 077
    cat >"$credentials_file" <<EOF
Share:    \\\\$(hostname -I | awk '{ print $1 }')\\${SCAN_SHARE}
User: ${SCAN_USER}
Password: ${password}
EOF
  )
}

run_service_container() {
  local name="$1" port="$2"
  shift 2

  docker pull -q "$1" >/dev/null
  docker rm -f "$name" >/dev/null 2>&1 || true
  docker run -d --name "$name" --restart unless-stopped -p "127.0.0.1:${port}:${port}" "$@" >/dev/null ||
    fail "Docker cannot start '$name'. Enable nesting=1 and keyctl=1 for this container (Options > Features)."
}

wait_for_url() {
  local url="$1"

  curl -fsS -o /dev/null --retry 30 --retry-delay 2 --retry-all-errors "$url" ||
    { echo "ERROR: $url is not reachable, check 'docker ps -a' and 'docker logs'." >&2; return 1; }
}

setup_office_import() {
  systemctl enable -q --now docker
  run_service_container tika 9998 "$TIKA_IMAGE"
  # No JavaScript and no remote content while rendering e-mails.
  run_service_container gotenberg 3000 "$GOTENBERG_IMAGE" \
    gotenberg --chromium-disable-javascript=true '--chromium-allow-list=^file:///tmp/.*'
  wait_for_url http://127.0.0.1:9998/version
  wait_for_url http://127.0.0.1:3000/health

  set_paperless_option PAPERLESS_TIKA_ENABLED 1
  set_paperless_option PAPERLESS_TIKA_ENDPOINT http://127.0.0.1:9998
  set_paperless_option PAPERLESS_TIKA_GOTENBERG_ENDPOINT http://127.0.0.1:3000
}

setup_languages() {
  set_paperless_option PAPERLESS_OCR_LANGUAGE "$OCR_LANGUAGE"

  cd /opt/paperless/src
  UI_LANGUAGE="$UI_LANGUAGE" uv run --no-sync -- python manage.py shell <<'EOF'
import os
from django.contrib.auth.models import User
from documents.models import UiSettings

admin = User.objects.filter(username="admin").first()
if admin:
    ui_settings, _ = UiSettings.objects.get_or_create(user=admin)
    ui_settings.settings = {**(ui_settings.settings or {}), "language": os.environ["UI_LANGUAGE"]}
    ui_settings.save()
EOF
}

main() {
  [[ "$EUID" -eq 0 ]] || fail "Run this script as root."
  [[ -f /opt/paperless/paperless.conf ]] ||
    fail "No Paperless-ngx found. Run this inside the container, not on the Proxmox host."
  [[ "$SCAN_USER" =~ ^[a-z_][a-z0-9_-]*$ && "$SCAN_USER" != root ]] || fail "Invalid SCAN_USER."
  [[ "$SCAN_SHARE" =~ ^[A-Za-z0-9_-]+$ ]] || fail "Invalid SCAN_SHARE."

  install_packages
  setup_scanner_share
  setup_office_import
  setup_languages
  systemctl restart paperless-webserver paperless-scheduler paperless-task-queue paperless-consumer

  echo "Done. Scanner credentials: cat /root/scanner-smb.creds"
}

main
