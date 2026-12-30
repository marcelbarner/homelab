# Tvheadend

[Tvheadend](https://tvheadend.org/) als Videorekorder im LXC-Container,
installiert mit dem
[Community Script](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/tvheadend.sh)
und danach mit `configure.sh` ergänzt um:

- kostenlosen Programmführer mit Staffel- und Folgennummern
- Aufnahmen auf der Container-Disk, benannt für Jellyfin
- vier gleichzeitig nutzbare Tuner: Die FritzBox liefert je IP-Adresse nur
  einen Stream, der Container bekommt deshalb je Tuner eine Adresse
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
var_version=12 var_cpu=4 var_disk=<GB> bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/tvheadend.sh)"
```

Die Werbeerkennung rechnet lange, mehr Kerne schaden nicht. Netzwerk bei Bedarf
im Dialog unter „Advanced“ einstellen.

## 2. Speicherplatz

Die Aufnahmen liegen auf der Disk des Containers, deshalb `var_disk` in Schritt 1
groß genug wählen (eine Stunde SD braucht etwa 800 MB, mit `cut-keep` fast das
Doppelte). Später vergrößern: `pct resize <ctid> rootfs +100G`.

**Mit dem Container werden auch die Aufnahmen gelöscht.**

Wer sie lieber in einem Ordner des Hosts hat, setzt in Schritt 5
`RECORDINGS_HOST_DIR=/pfad`; Ordner und Mount legt das Script an.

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

## 4. Wizard von Tvheadend (Tuner und Sender)

`http://<container-ip>:9981` öffnen, Login:
`pct exec <ctid> -- cat /root/tvheadend.creds`. Der Wizard findet die FritzBox als
vier SAT>IP-Tuner (DVB-C). Zunächst **nur einen** aktivieren (ohne Schritt 5
bricht ein zweiter den Stream des ersten ab), ihm ein DVB-C-Netzwerk zuweisen, den
Suchlauf abwarten und die gefundenen Dienste als Sender anlegen.

Schlagen Muxe mit `RTSP cmd error … 408` fehl, stimmt meist die Modulation
nicht: Die FritzBox antwortet dann nicht. Die richtigen Werte je Frequenz stehen
als `mtype` und `sr` in `http://<fritzbox-ip>/dvb/m3u/tvhd.m3u` (üblich:
QAM/256, 6900000). Unter „Muxes“ anpassen und „Force Scan“ wählen.

Der Programmführer wird über den Sendernamen zugeordnet: Die Namen in
`epg/channels.xml` müssen denen aus dem Suchlauf entsprechen.

## 5. Konfigurieren (Proxmox-Host)

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/tvheadend/configure.sh)"
```

Das Script fügt dem Container drei Netzwerkkarten hinzu (gleiche Bridge und
VLAN wie die erste, Adresse per DHCP, Neustart), bindet jeden Tuner an eine
Adresse und aktiviert ihn. Dafür muss der Router im Netz des Containers drei
weitere Adressen vergeben können. Ein Timer trägt geänderte Adressen alle 15
Minuten nach; feste DHCP-Zuweisungen in der FritzBox sind trotzdem sinnvoll.

Das Script findet den Container `tvheadend`, nimmt die Adresse des Programmführers vom Container `epg` und wartet, bis er
liefert.

Aufnahmen planst du in der Weboberfläche im Reiter „Electronic Program Guide“,
ganze Serien mit „Autorec“. Eine Folgennummer, die schon aufgenommen wurde,
wird dabei übersprungen („All: Record if different episode number“, im
Standard-Aufnahmeprofil). Jede Aufnahme beginnt 5 Minuten früher und endet
5 Minuten später.

## Parameter

Umgebungsvariablen vor dem Aufruf. Sie werden in `/etc/tvheadend-homelab.conf`
gespeichert und gelten beim nächsten Aufruf weiter.

| Variable | Default | Bedeutung |
| --- | --- | --- |
| `CTID` | Container `tvheadend` | ID des Containers (nur auf dem Host) |
| `TUNERS` | `4` | Anzahl Netzwerkkarten bzw. parallel nutzbarer Tuner (nur auf dem Host, wird nicht gespeichert) |
| `RECORDINGS_HOST_DIR` | leer | Aufnahmen in diesen Host-Ordner statt auf die Container-Disk |
| `EPG_CTID` | Container `epg` | dort läuft der Programmführer |
| `EPG_URL` | vom Container `epg` | XMLTV-Adresse; ohne bleibt nur der Programmführer aus dem Kabel |
| `RECORDINGS_DIR` | `/var/lib/tvheadend/recordings` | Ablage im Container |
| `AD_MODE` | `cut-keep` | siehe [Werbung](#werbung) |
| `SKIP_CHANNELS` | öffentlich-rechtliche Sender | Regex auf den Sendernamen, diese werden nicht bearbeitet |
| `MAX_CUT_PERCENT` | `40` | Würde mehr entfernt, wird nur markiert |

Nur für den Aufruf selbst: `TVH_USER` und `TVH_PASSWORD` (Default: aus
`/root/tvheadend.creds`).

## Aufnahmen

```text
/var/lib/tvheadend/recordings/tv/tvshows/<Serie>/Season 2/<Serie> - S02E11 - <Folgentitel>.ts
/var/lib/tvheadend/recordings/tv/tvmovies/<Film> (2007)/<Film> (2007).ts
/var/lib/tvheadend/recordings/originals/                                   # nur bei cut-keep
```

In Jellyfin `tv/tvshows` als Serien- und `tv/tvmovies` als Filmbibliothek
einbinden. Vorhandene Aufnahmen werden nicht umbenannt.

Der Programmführer kennt keine Kategorie „Film“. Beim Import gilt als Film, was
keine Folgennummer, aber Regie und Produktionsjahr hat, mindestens 70 Minuten
dauert und weder Doku, Show, Sport noch Nachrichten ist. Die Regel kann
danebenliegen. Sendungen ohne Folgennummer, die kein Film sind, landen unter
`tvshows/<Titel>/Season 0/`.

Die Quelle vergibt gelegentlich dieselbe Folgennummer für zwei Folgen, eine davon
würde dann übersprungen. Bei betroffenen Serien in der Autorec-Regel
„Record if different subtitle“ wählen.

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
su hts -s /bin/bash -c '/usr/local/bin/tvheadend-postprocess "/var/lib/tvheadend/recordings/tv/<Pfad>/<Datei>.ts"'
```

## Was verändert wird

Auf dem Proxmox-Host: zusätzliche Netzwerkkarten `net1`–`net3` am Container.

Im Tvheadend-Container:

- Pakete `comskip`, `ffmpeg`, `jq`, `socat`, `curl`
- in Tvheadend: je SAT>IP-Tuner Bind-Adresse, aktiv/inaktiv und ggf. Netzwerk;
  Standard-Aufnahmeprofil (Ablage, Dateiname,
  Format „pass“, Nachbearbeitung, Duplikatbehandlung, Vor- und Nachlauf), externes
  XMLTV-Modul (mit „Scrape extra details“)
- `/etc/tvheadend-homelab.conf`, `/etc/comskip/comskip.ini` (wird nicht
  überschrieben)
- `/usr/local/bin/tvheadend-postprocess`, `-postprocess-logged`, `-epg-update`
- `tvheadend-epg.service` und `.timer` (Import alle sechs Stunden)
- `tvheadend-tuner-addresses` mit `.service` und `.timer`, dazu Routing-Regeln
  und ARP-Einstellungen je Netzwerkkarte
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

Die Aufnahmen auf der Container-Disk sind damit gelöscht, vorher sichern. Ein
Ordner auf dem Host bleibt erhalten.
