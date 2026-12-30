# Tvheadend

[Tvheadend](https://tvheadend.org/) als Videorekorder im LXC-Container,
installiert mit dem
[Community Script](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/tvheadend.sh)
und danach mit `configure.sh` ergänzt um:

- FritzBox Cable als Tuner (Senderlisten HD und SD, vier Tuner)
- kostenlosen Programmführer mit Staffel- und Folgennummern
- Aufnahmen auf einer Platte des Proxmox-Hosts, benannt für Jellyfin
- Werbeerkennung mit [Comskip](https://github.com/erikkaashoek/Comskip), auf
  Wunsch mit Schnitt

## Voraussetzungen

- Proxmox VE mit Internetzugang
- FritzBox Cable (z. B. 6490) mit aktiviertem TV-Streaming („DVB-C“ in der
  Oberfläche) und durchgeführtem Sendersuchlauf, am besten mit fester IP
- ein Docker-Host im selben Netz für den Programmführer
- Nur **unverschlüsselte** Sender sind möglich, die FritzBox hat kein CI-Modul.

## 1. Container anlegen (Proxmox-Host)

**Mit Debian 12**, denn Debian 13 hat kein `comskip`-Paket:

```bash
var_version=12 var_cpu=4 bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/tvheadend.sh)"
```

Die Werbeerkennung rechnet lange, mehr Kerne schaden nicht. Netzwerk bei Bedarf
im Dialog unter „Advanced“ einstellen.

## 2. Aufnahmeplatte wählen

Ordner und Mount legt das Script in Schritt 4 an, Vorgabe auf dem Host:
`/mnt/homelab/recordings`. Für eine andere Platte `RECORDINGS_HOST_DIR` setzen.
Die Vorgabe liegt auf der Systemplatte des Hosts, prüfe mit `df -h`, ob dort
genug Platz ist. Denselben Ordner kann später ein Jellyfin-Container einhängen.

## 3. Programmführer starten

Die Daten kommen von MagentaTV über
[iptv-org/epg](https://github.com/iptv-org/epg), ohne Konto. Er läuft als
[Komodo](../komodo/README.md)-Stack `epg` auf einem
eigenen [Docker-Server](../docker/README.md) mit dem Hostnamen `epg`: zuerst
Komodo, dann diesen Server einrichten.

Nach einigen Minuten liefert `http://<docker-host>:3000/guide.xml` sieben Tage
Programm, täglich um 02:00 Uhr neu.

`channels.xml` legt fest, für welche Sender Daten geholt werden. Der Name im
Element muss **exakt** dem Sendernamen in Tvheadend entsprechen. Weitere
`site_id`s stehen in der
[Senderliste](https://github.com/iptv-org/epg/blob/master/sites/web.magentatv.de/web.magentatv.de.channels.xml).
Änderungen committen und in Komodo den Stack neu ausrollen.

## 4. Konfigurieren (Proxmox-Host)

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/tvheadend/configure.sh)"
```

Das Script findet den Container `tvheadend`, bindet die Aufnahmeplatte ein,
nimmt die Adresse des Programmführers vom Container `epg` und wartet, bis er
liefert. Bei Bedarf voranstellen, z. B. `FRITZBOX_HOST=<fritzbox-ip>`.

Der Sendersuchlauf dauert einige Minuten. Meldet das Script, dass er noch läuft,
später erneut ausführen.

Danach die Weboberfläche auf `http://<container-ip>:9981` öffnen, Zugangsdaten:
`pct exec <ctid> -- cat /root/tvheadend.creds`. Aufnahmen planst du im Reiter „Electronic Program
Guide“, ganze Serien mit „Autorec“.

## Parameter

Umgebungsvariablen vor dem Aufruf. Sie werden in `/etc/tvheadend-homelab.conf`
gespeichert und gelten beim nächsten Aufruf weiter.

| Variable | Default | Bedeutung |
| --- | --- | --- |
| `CTID` | Container `tvheadend` | ID des Containers (nur auf dem Host) |
| `RECORDINGS_HOST_DIR` | `/mnt/homelab/recordings` | Ordner auf dem Host |
| `EPG_CTID` | Container `epg` | dort läuft der Programmführer |
| `FRITZBOX_HOST` | `fritz.box` | IP oder Name der FritzBox |
| `PLAYLISTS` | `tvhd tvsd` | Senderlisten der FritzBox |
| `EPG_URL` | vom Container `epg` | XMLTV-Adresse; ohne bleibt nur der Programmführer aus dem Kabel |
| `RECORDINGS_DIR` | `/mnt/recordings` | Ablage im Container |
| `AD_MODE` | `cut-keep` | siehe [Werbung](#werbung) |
| `SKIP_CHANNELS` | öffentlich-rechtliche Sender | Regex auf den Sendernamen, diese werden nicht bearbeitet |
| `MAX_CUT_PERCENT` | `40` | Würde mehr entfernt, wird nur markiert |

Nur für den Aufruf selbst: `TVH_USER` und `TVH_PASSWORD` (Default: aus
`/root/tvheadend.creds`), `SCAN_TIMEOUT` (`900` Sekunden).

## Aufnahmen

```text
/mnt/recordings/tv/<Serie>/<Serie>-S03E14-<Folgentitel>.ts
/mnt/recordings/originals/                                   # nur bei cut-keep
```

Staffel und Folge stehen nur im Namen, wenn der Programmführer sie liefert. In
Jellyfin später `/mnt/recordings/tv` als Bibliothek einbinden, nicht den
übergeordneten Ordner. Filme liegen dort ebenfalls, je in einem eigenen Ordner.

## Werbung

Nach jeder Aufnahme eines nicht ausgenommenen Senders läuft Comskip.

| `AD_MODE` | Wirkung |
| --- | --- |
| `off` | nichts |
| `mark` | Werbezeiten als `.edl` neben die Aufnahme (liest z. B. Kodi) |
| `cut-keep` | schneiden, Original nach `originals/` verschieben |
| `cut` | schneiden, Original **unwiderruflich** ersetzen |

Zum Testen `cut-keep`: geschnittene Datei ansehen und mit dem Original
vergleichen. Die Erkennung ist nicht fehlerfrei. `originals/` wird nicht
automatisch geleert, alte Dateien selbst löschen. Passt das Ergebnis:

```bash
sed -i 's/^AD_MODE=.*/AD_MODE=cut/' /etc/tvheadend-homelab.conf
```

Geschnitten wird ohne Neukodierung, die Schnitte liegen daher nur ungefähr
bildgenau. Feinjustage in `/etc/comskip/comskip.ini`, Protokoll in
`/var/lib/tvheadend/postprocess.log`.

Eine Aufnahme nachträglich bearbeiten:

```bash
su hts -s /bin/bash -c '/usr/local/bin/tvheadend-postprocess "/mnt/recordings/tv/<Serie>/<Datei>.ts"'
```

## Was verändert wird

Im Tvheadend-Container:

- Pakete `comskip`, `ffmpeg`, `jq`, `socat`, `curl`
- in Tvheadend: Netzwerke „FritzBox tvhd“ und „FritzBox tvsd“, Sender aus allen
  gefundenen Diensten ohne Sender, Standard-Aufnahmeprofil (Ablage, Dateiname,
  Format „pass“, Nachbearbeitung), externes XMLTV-Modul
- `/etc/tvheadend-homelab.conf`, `/etc/comskip/comskip.ini` (wird nicht
  überschrieben)
- `/usr/local/bin/tvheadend-postprocess`, `-postprocess-logged`, `-epg-update`
- `tvheadend-epg.service` und `.timer` (Import alle sechs Stunden)
- Ordner `tv` und `originals` in `RECORDINGS_DIR`

Auf dem Docker-Host: ein Container auf Port 3000, **ohne Anmeldung**, nur im
Heimnetz betreiben.

Programmführer sofort importieren: `systemctl start tvheadend-epg`, Protokoll:
`journalctl -u tvheadend-epg`.

## Update

- Tvheadend: im Container `update` ausführen (Community Script).
- Konfiguration: `configure.sh` erneut ausführen.
- Programmführer: in Komodo beim Stack `epg` „Redeploy“. Liefert er nichts mehr, hat sich meist die Quelle geändert; ein Update hilft.

## Entfernen

```bash
pct stop <ctid> && pct destroy <ctid>                  # Proxmox-Host
```

Den Stack `epg` in Komodo löschen (vorher „Destroy“).

Die Aufnahmen auf der eingehängten Platte bleiben erhalten.
