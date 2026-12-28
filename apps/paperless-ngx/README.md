# Paperless-ngx

[Paperless-ngx](https://docs.paperless-ngx.com/) als LXC-Container, installiert
über das
[Community Script](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/paperless-ngx.sh)
und ergänzt um:

- SMB-Freigabe auf den `consume`-Ordner für Scanner, mit generiertem Passwort
- OCR in Deutsch und Englisch, deutsche Oberfläche für `admin`
- Import von Office-Dateien und E-Mails (Apache Tika und Gotenberg)

## Voraussetzungen

- Proxmox VE mit Internetzugang, Ausführung als `root` auf dem Host
- Rund 4 GB RAM und 24 GB Speicher für den Container

## Installation

In der Shell des Proxmox-Hosts:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/install.sh)"
```

Zuerst läuft der gewohnte Dialog des Community Scripts, danach die Erweiterung.

Bereits vorhandenen Paperless-Container erweitern (`nesting` und `keyctl` müssen
aktiv sein):

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/install.sh)" -- --ctid 105
```

## Zugangsdaten

Im Container, nur für `root` lesbar:

| Datei | Inhalt |
| --- | --- |
| `/root/scanner-smb.creds` | Freigabe, Benutzer und Passwort für den Scanner |
| `/root/paperless-ngx.creds` | Login der Weboberfläche (vom Community Script) |

```bash
pct exec <ctid> -- cat /root/scanner-smb.creds
```

## Scanner einrichten

| Feld | Wert |
| --- | --- |
| Protokoll | SMB / Netzwerkordner (SMB2 oder neuer) |
| Server | IP des Containers |
| Freigabe | `consume` |
| Benutzer | `scanner` |
| Passwort | aus `/root/scanner-smb.creds` |

Gib dem Container im Router eine feste IP, sonst verliert der Scanner sein Ziel.

## Parameter

Als Umgebungsvariablen vor dem Aufruf setzen, z. B.

```bash
SCAN_USER=drucker bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/install.sh)"
```

| Variable | Default |
| --- | --- |
| `SCAN_USER` | `scanner` |
| `SCAN_SHARE` | `consume` |
| `OCR_LANGUAGE` | `deu+eng` (weitere Sprachen brauchen das passende `tesseract-ocr-*`-Paket) |
| `UI_LANGUAGE` | `de-de` |
| `TIKA_IMAGE` | `docker.io/apache/tika:3.3.1.0` |
| `GOTENBERG_IMAGE` | `docker.io/gotenberg/gotenberg:8.38` |
| `var_ram` | `4096` (MB) |
| `var_disk` | `24` (GB) |

Alle weiteren `var_*`-Variablen des Community Scripts funktionieren ebenfalls.

## Was verändert wird

Im Container, auf dem Host wird nur der Container angelegt:

- Pakete `samba`, `docker.io`, `docker-cli`, `tesseract-ocr-deu`
- Systembenutzer `scanner` ohne Login-Shell
- `/etc/samba/smb.conf` wird ersetzt (Original: `smb.conf.orig`)
- Docker-Container `tika` und `gotenberg`, nur über `127.0.0.1` erreichbar
- OCR- und Tika-Einstellungen in `/opt/paperless/paperless.conf`

Docker läuft hier innerhalb eines LXC-Containers. Proxmox empfiehlt dafür
eigentlich eine VM; halte den Host aktuell, falls Docker nicht startet.

## Update

- Paperless: im Container `update` ausführen (Community Script).
- Tika, Gotenberg und Konfiguration: den Aufruf mit
  `-- --ctid <ctid>` erneut ausführen. Das Scanner-Passwort bleibt erhalten. Neue Versionen über
  `TIKA_IMAGE` und `GOTENBERG_IMAGE` angeben.

Parameter, die vom Default abweichen, beim erneuten Aufruf wieder mitgeben.

## Entfernen

Löscht den Container **inklusive aller Dokumente**, vorher sichern:

```bash
pct stop <ctid> && pct destroy <ctid>
```
