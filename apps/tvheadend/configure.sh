#!/usr/bin/env bash
#
# Configures a Tvheadend container created by the community script:
# FritzBox Cable as tuner, external XMLTV guide with season/episode, recording
# layout for Jellyfin and commercial detection (optionally cutting).
# Run on the Proxmox host (or inside the container), see README.md:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/tvheadend/configure.sh)"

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
  local id="${CTID:-$(container_id tvheadend)}" docker url attempt
  [[ -n "$id" ]] || host_fail "No container 'tvheadend'. Run the community script first or pass CTID."
  ensure_running "$id"
  ensure_mount "$id" "${RECORDINGS_HOST_DIR:-/mnt/homelab/recordings}" "${RECORDINGS_DIR:-/mnt/recordings}"
  ensure_running "$id"

  docker="${DOCKER_CTID:-$(container_id docker)}"
  if [[ -z "${EPG_URL+set}" && -n "$docker" ]]; then
    ensure_running "$docker"
    url="http://$(container_ip "$docker"):3000/guide.xml"
    host_log "Waiting for the guide on ${url} (the first download takes a while)"
    for attempt in $(seq 1 "${EPG_WAIT_ATTEMPTS:-90}"); do
      if curl -fs -m 10 -o /dev/null "$url"; then
        EPG_URL="$url"
        break
      fi
      sleep 10
    done
    [[ -n "${EPG_URL:-}" ]] ||
      echo "WARNING: No guide after ${attempt} attempts, run this script again later." >&2
  fi

  local -a variables
  mapfile -d '' variables < <(forwarded FRITZBOX_HOST PLAYLISTS EPG_URL RECORDINGS_DIR AD_MODE SKIP_CHANNELS \
    MAX_CUT_PERCENT TVH_USER TVH_PASSWORD SCAN_TIMEOUT)
  run_inside "$id" tvheadend "${variables[@]}"
  host_log "Tvheadend: http://$(container_ip "$id"):9981, login: pct exec ${id} -- cat /root/tvheadend.creds"
}

if command -v pct >/dev/null 2>&1; then
  run_on_host
  exit
fi

SETTINGS_FILE="${SETTINGS_FILE:-/etc/tvheadend-homelab.conf}"
SETTINGS=(FRITZBOX_HOST PLAYLISTS EPG_URL RECORDINGS_DIR AD_MODE SKIP_CHANNELS MAX_CUT_PERCENT)

# Values from the environment win over the ones saved by an earlier run.
declare -A from_environment=()
for name in "${SETTINGS[@]}"; do
  [[ -z "${!name+set}" ]] || from_environment[$name]="${!name}"
done
# shellcheck source=/dev/null
[[ ! -f "$SETTINGS_FILE" ]] || source "$SETTINGS_FILE"
for name in "${!from_environment[@]}"; do
  printf -v "$name" '%s' "${from_environment[$name]}"
done

FRITZBOX_HOST="${FRITZBOX_HOST:-fritz.box}"
PLAYLISTS="${PLAYLISTS:-tvhd tvsd}"
EPG_URL="${EPG_URL:-}"
RECORDINGS_DIR="${RECORDINGS_DIR:-/mnt/recordings}"
AD_MODE="${AD_MODE:-cut-keep}"
# Public broadcasters show no commercial breaks, so there is nothing to detect.
DEFAULT_SKIP_CHANNELS='^(Das Erste|ZDF|arte|3sat|phoenix|KiKA|ONE HD|tagesschau24|ARD|MDR|WDR|NDR|BR |rbb|SWR|SR |hr-|Radio Bremen)'
SKIP_CHANNELS="${SKIP_CHANNELS:-$DEFAULT_SKIP_CHANNELS}"
MAX_CUT_PERCENT="${MAX_CUT_PERCENT:-40}"

TVH_URL="${TVH_URL:-http://localhost:9981}"
TVH_CREDENTIALS="${TVH_CREDENTIALS:-/root/tvheadend.creds}"
SCAN_TIMEOUT="${SCAN_TIMEOUT:-900}"

CURRENT_STEP="Checking prerequisites"

log() {
  CURRENT_STEP="$*"
  echo "[$(date +%H:%M:%S)] $*"
}

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

# api <path> [curl arguments]; the password stays out of the process list.
api() {
  local path="$1"
  shift
  curl -fsS --anyauth -K <(printf 'user = "%s:%s"\n' "$TVH_USER" "$TVH_PASSWORD") \
    "${TVH_URL}/api/${path}" "$@"
}

# save_node <json>: changes the settings of an existing Tvheadend object.
save_node() {
  api idnode/save --data-urlencode "node=$1" >/dev/null
}

load_credentials() {
  TVH_USER="${TVH_USER:-$(sed -n 's/^Username: //p' "$TVH_CREDENTIALS" 2>/dev/null || true)}"
  TVH_PASSWORD="${TVH_PASSWORD:-$(sed -n 's/^Password: //p' "$TVH_CREDENTIALS" 2>/dev/null || true)}"
  [[ -n "$TVH_USER" && -n "$TVH_PASSWORD" ]] ||
    fail "No credentials in ${TVH_CREDENTIALS}. Pass TVH_USER and TVH_PASSWORD."
}

install_packages() {
  export DEBIAN_FRONTEND=noninteractive
  log "Updating package lists"
  apt-get update -qq
  apt-cache show comskip >/dev/null 2>&1 ||
    fail "No comskip package. Create the container with Debian 12 (var_version=12)."
  log "Installing comskip, ffmpeg, jq and socat (this can take a few minutes)"
  apt-get install -y -qq comskip ffmpeg jq socat curl >/dev/null
}

save_settings() {
  log "Saving settings to ${SETTINGS_FILE}"
  local setting
  for setting in "${SETTINGS[@]}"; do
    printf '%s=%q\n' "$setting" "${!setting}"
  done >"$SETTINGS_FILE"
  chmod 644 "$SETTINGS_FILE"
}

setup_recordings_dir() {
  log "Preparing ${RECORDINGS_DIR}"
  mountpoint -q "$RECORDINGS_DIR" 2>/dev/null ||
    echo "WARNING: ${RECORDINGS_DIR} is not a mount point, recordings land on the container disk." >&2
  mkdir -p "${RECORDINGS_DIR}/tv" "${RECORDINGS_DIR}/originals"
  chown hts:video "$RECORDINGS_DIR" "${RECORDINGS_DIR}/tv" "${RECORDINGS_DIR}/originals"
}

install_postprocessor() {
  log "Installing commercial detection"
  mkdir -p /etc/comskip
  # Kept on re-runs so that manual tuning survives.
  [[ -f /etc/comskip/comskip.ini ]] || cat >/etc/comskip/comskip.ini <<'EOF'
output_edl=1
output_txt=0
; German commercial breaks can be longer than the default of 600 seconds.
max_commercialbreak=750
EOF

  cat >/usr/local/bin/tvheadend-postprocess <<'EOF'
#!/usr/bin/env bash
# Called by Tvheadend after a recording: <file> [error] [channel]
# AD_MODE: off | mark (write .edl) | cut-keep (cut, keep original) | cut
set -euo pipefail

SETTINGS_FILE="${SETTINGS_FILE:-/etc/tvheadend-homelab.conf}"
# shellcheck source=/dev/null
source "$SETTINGS_FILE"

file="$1"
error="${2:-OK}"
channel="${3:-}"

log() {
  echo "$(date '+%F %T') ${file##*/}: $*"
}

[[ "$AD_MODE" != off ]] || exit 0
[[ "$error" == OK ]] || { log "skipped, recording failed: ${error}"; exit 0; }
[[ -f "$file" ]] || { log "skipped, file not found"; exit 0; }
if [[ -n "$channel" && "$channel" =~ $SKIP_CHANNELS ]]; then
  log "skipped, channel ${channel}"
  exit 0
fi

# One job at a time, detection is CPU heavy.
exec 9>"${RECORDINGS_DIR}/.postprocess.lock"
flock 9

work="$(mktemp -d "${RECORDINGS_DIR}/.work.XXXXXX")"
trap 'rm -rf "$work"' EXIT
ln -s "$(realpath "$file")" "${work}/input.ts"

log "detecting commercials"
status=0
nice comskip --ini=/etc/comskip/comskip.ini --output="$work" --output-filename=result \
  "${work}/input.ts" >"${work}/comskip.log" 2>&1 || status=$?
if [[ ! -s "${work}/result.edl" ]]; then
  # Exit status 1 means "no commercials found".
  ((status <= 1)) || { log "comskip failed with status ${status}"; exit 1; }
  log "no commercials found"
  exit 0
fi

edl="${file%.*}.edl"
if [[ "$AD_MODE" == mark ]]; then
  install -m 664 "${work}/result.edl" "$edl"
  log "wrote ${edl##*/}"
  exit 0
fi

duration="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$file")"

# Broadcast streams do not start at zero. Comskip counts from the beginning of
# the file, ffmpeg expects the timestamps of the stream.
start="$(ffprobe -v error -show_entries format=start_time -of csv=p=0 "$file")"

# Turn the commercial blocks into the list of parts to keep.
kept="$(awk -v total="$duration" -v start="$start" -v list="${work}/parts.txt" '
  function keep(from, to) {
    if (to - from < 1) return
    printf "file '\''input.ts'\''\ninpoint %.3f\noutpoint %.3f\n", start + from, start + to >> list
    sum += to - from
  }
  NF >= 2 { keep(position, $1); if ($2 > position) position = $2 }
  END { keep(position, total); printf "%.0f", sum }
' "${work}/result.edl")"

removed_percent="$(awk -v total="$duration" -v kept="$kept" 'BEGIN { printf "%.0f", 100 - kept * 100 / total }')"
if ((removed_percent > MAX_CUT_PERCENT)); then
  install -m 664 "${work}/result.edl" "$edl"
  log "NOT cut: ${removed_percent}% would be removed (limit ${MAX_CUT_PERCENT}%), wrote ${edl##*/} instead"
  exit 0
fi

log "cutting, removing ${removed_percent}%"
cut_file="${work}/cut.${file##*.}"
# The concat demuxer resolves "input.ts" relative to parts.txt. No re-encoding.
nice ffmpeg -nostdin -v error -f concat -safe 0 -i "${work}/parts.txt" \
  -map 0:v -map '0:a?' -map '0:s?' -c copy "$cut_file"

new_duration="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$cut_file")"
awk -v new="$new_duration" -v kept="$kept" 'BEGIN { d = new - kept; exit !(d < 60 && d > -60) }' ||
  { log "NOT cut: result is ${new_duration}s, expected ${kept}s"; exit 1; }

chmod 664 "$cut_file"
if [[ "$AD_MODE" == cut-keep ]]; then
  # Outside of the library folder so that Jellyfin does not show it twice.
  mv --backup=numbered "$file" "${RECORDINGS_DIR}/originals/${file##*/}"
fi
mv -f "$cut_file" "$file"
rm -f "$edl"
log "done"
EOF
  chmod 755 /usr/local/bin/tvheadend-postprocess

  # Tvheadend does not show the output of post-processors, so keep a log.
  cat >/usr/local/bin/tvheadend-postprocess-logged <<'EOF'
#!/usr/bin/env bash
exec /usr/local/bin/tvheadend-postprocess "$@" >>/var/lib/tvheadend/postprocess.log 2>&1
EOF
  chmod 755 /usr/local/bin/tvheadend-postprocess-logged
}

configure_recorder() {
  log "Configuring the recorder"
  local uuid profile
  uuid="$(api dvr/config/grid | jq -r '.entries[] | select(.name == "") | .uuid')"
  profile="$(api profile/list | jq -r '.entries[] | select(.val == "pass") | .key')"
  [[ -n "$uuid" && -n "$profile" ]] || fail "Default recording profile not found."

  # Series/Series-S01E02-Episode.ts, which Jellyfin recognizes.
  save_node "$(jq -n --arg uuid "$uuid" --arg profile "$profile" --arg storage "${RECORDINGS_DIR}/tv" '{
    uuid: $uuid,
    profile: $profile,
    storage: $storage,
    charset: "UTF-8",
    pathname: "$t/$t$-e$-u$n.$x",
    postproc: "/usr/local/bin/tvheadend-postprocess-logged \"%f\" \"%e\" \"%c\""
  }')"
}

setup_tuner() {
  local playlist name url
  for playlist in $PLAYLISTS; do
    name="FritzBox ${playlist}"
    url="http://${FRITZBOX_HOST}/dvb/m3u/${playlist}.m3u"
    curl -fsS -m 30 "$url" | grep -q '^#EXTINF' ||
      fail "No channel list at ${url}. Enable TV streaming in the FritzBox and run its channel scan."

    if api 'mpegts/network/grid?limit=999' | jq -e --arg name "$name" 'any(.entries[]; .networkname == $name)' >/dev/null; then
      log "Network '${name}' exists already"
      continue
    fi
    log "Adding network '${name}'"
    # The FritzBox Cable has four tuners.
    api mpegts/network/create --data-urlencode class=iptv_auto_network \
      --data-urlencode "conf=$(jq -n --arg name "$name" --arg url "$url" \
        '{networkname: $name, url: $url, max_streams: 4}')" >/dev/null
  done
}

map_channels() {
  log "Waiting for the channel scan (up to ${SCAN_TIMEOUT}s)"
  local deadline=$((SECONDS + SCAN_TIMEOUT))
  sleep 10
  until api 'mpegts/network/grid?limit=999' | jq -e '[.entries[] | .scanq_length] | add == 0' >/dev/null; do
    ((SECONDS < deadline)) || { echo "WARNING: Scan still running, run this script again later." >&2; break; }
    sleep 10
  done

  local services
  services="$(api 'mpegts/service/grid?limit=999' |
    jq -c '[.entries[] | select((.channel // []) | length == 0) | .uuid]')"
  if [[ "$services" == "[]" ]]; then
    log "No new channels to map"
    return
  fi
  log "Mapping $(jq length <<<"$services") channels"
  api service/mapper/save --data-urlencode "node=$(jq -n --argjson services "$services" '{
    services: $services,
    encrypted: false,
    merge_same_name: false,
    check_availability: false
  }')" >/dev/null
}

setup_guide() {
  if [[ -z "$EPG_URL" ]]; then
    log "No EPG_URL given, keeping the guide from the cable signal"
    return
  fi
  log "Setting up the guide import from ${EPG_URL}"

  local uuid
  uuid="$(api epggrab/module/list | jq -r '.entries[] | select(.title == "External: XMLTV") | .uuid')"
  [[ -n "$uuid" ]] || fail "External XMLTV module not found."
  # A higher priority than the over-the-air guide.
  save_node "$(jq -n --arg uuid "$uuid" '{uuid: $uuid, enabled: true, priority: 5}')"

  cat >/usr/local/bin/tvheadend-epg-update <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=/dev/null
source /etc/tvheadend-homelab.conf

socket="$(find /var/lib/tvheadend -type s -name xmltv.sock -print -quit)"
[[ -n "$socket" ]] || { echo "XMLTV socket not found, is the external module enabled?" >&2; exit 1; }

guide="$(mktemp)"
trap 'rm -f "$guide"' EXIT
curl -fsS -m 300 -o "$guide" "$EPG_URL"
grep -q '<programme' "$guide" || { echo "No programmes in ${EPG_URL}" >&2; exit 1; }

# Some titles end in a running number such as "(35)", which would create one
# recording folder per episode.
sed -E 's#(<title[^>]*>[^<]*[^< ]) +\([0-9]+\)</title>#\1</title>#g' "$guide" |
  socat -u - "UNIX-CONNECT:${socket}"
echo "Imported $(grep -o '<programme ' "$guide" | wc -l) programmes"
EOF
  chmod 755 /usr/local/bin/tvheadend-epg-update

  cat >/etc/systemd/system/tvheadend-epg.service <<'EOF'
[Unit]
Description=Import XMLTV guide into Tvheadend
After=tvheadend.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/tvheadend-epg-update
EOF
  cat >/etc/systemd/system/tvheadend-epg.timer <<'EOF'
[Unit]
Description=Import XMLTV guide into Tvheadend every six hours

[Timer]
OnBootSec=5min
OnCalendar=*-*-* 00/6:30:00
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload
  systemctl enable -q tvheadend-epg.timer
  systemctl restart tvheadend-epg.timer
  # The first import only links the guide channels, the second one adds the
  # programmes.
  if systemctl start tvheadend-epg.service && sleep 15 && systemctl start tvheadend-epg.service; then
    return
  fi
  echo "WARNING: Guide import failed, see: journalctl -u tvheadend-epg" >&2
}

main() {
  trap 'echo "ERROR: Failed at step: ${CURRENT_STEP}" >&2' ERR

  [[ "$EUID" -eq 0 ]] || fail "Run this script as root."
  command -v tvheadend >/dev/null ||
    fail "No Tvheadend found. Run this inside the container, not on the Proxmox host."
  [[ "$FRITZBOX_HOST" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid FRITZBOX_HOST."
  [[ "$RECORDINGS_DIR" == /* ]] || fail "RECORDINGS_DIR must be an absolute path."
  [[ "$AD_MODE" =~ ^(off|mark|cut-keep|cut)$ ]] || fail "AD_MODE must be off, mark, cut-keep or cut."
  [[ "$MAX_CUT_PERCENT" =~ ^[0-9]{1,2}$ ]] || fail "MAX_CUT_PERCENT must be 0 to 99."
  [[ -z "$EPG_URL" || "$EPG_URL" =~ ^https?:// ]] || fail "EPG_URL must start with http:// or https://."

  install_packages
  load_credentials
  api serverinfo >/dev/null || fail "Tvheadend API not reachable at ${TVH_URL}."
  save_settings
  setup_recordings_dir
  install_postprocessor
  configure_recorder
  setup_tuner
  map_channels
  setup_guide

  log "Done. Web interface: port 9981, login: cat ${TVH_CREDENTIALS}"
}

main
