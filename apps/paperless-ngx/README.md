# Paperless-ngx

[Paperless-ngx](https://docs.paperless-ngx.com/) als LXC-Container, installiert
mit dem
[Community Script](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/paperless-ngx.sh)
und danach mit `configure.sh` ergänzt um:

- SMB-Freigabe auf den `consume`-Ordner für Scanner, mit generiertem Passwort
- OCR in Deutsch und Englisch, deutsche Oberfläche für `admin`
- Import von Office-Dateien und E-Mails (Apache Tika und Gotenberg)

## Voraussetzungen

- Proxmox VE mit Internetzugang
- Container mit rund 4 GB RAM, 24 GB Speicher sowie den Features `nesting` und
  `keyctl` (für Docker)

## 1. Container anlegen (Proxmox-Host)

Das Community Script mit den passenden Ressourcen starten:

```bash
var_ram=4096 var_disk=24 var_nesting=1 var_keyctl=1 bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/paperless-ngx.sh)"
```

Netzwerk bei Bedarf im Dialog unter „Advanced“ einstellen oder mitgeben:
`var_net=192.168.1.50/24 var_gateway=192.168.1.1`, `var_vlan=<id>`,
`var_brg=<bridge>`.

## 2. Konfigurieren (im Container)

In der Konsole des neuen Containers (oder per `pct enter <ctid>` vom Host):

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/configure.sh)"
```

## Zugangsdaten

Im Container, nur für `root` lesbar:

| Datei | Inhalt |
| --- | --- |
| `/root/scanner-smb.creds` | Freigabe, Benutzer und Passwort für den Scanner |
| `/root/paperless-ngx.creds` | Login der Weboberfläche (vom Community Script) |

```bash
cat /root/scanner-smb.creds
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
SCAN_USER=drucker bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/configure.sh)"
```

| Variable | Default |
| --- | --- |
| `SCAN_USER` | `scanner` |
| `SCAN_SHARE` | `consume` |
| `OCR_LANGUAGE` | `deu+eng` (weitere Sprachen brauchen das passende `tesseract-ocr-*`-Paket) |
| `UI_LANGUAGE` | `de-de` |
| `TIKA_IMAGE` | `docker.io/apache/tika:3.3.1.0` |
| `GOTENBERG_IMAGE` | `docker.io/gotenberg/gotenberg:8.38` |

## Was verändert wird

Nur innerhalb des Containers:

- Pakete `samba`, `docker.io`, `docker-cli`, `tesseract-ocr-deu`
- Systembenutzer `scanner` ohne Login-Shell
- `/etc/samba/smb.conf` wird ersetzt (Original: `smb.conf.orig`)
- Docker-Container `tika` und `gotenberg`, nur über `127.0.0.1` erreichbar
- OCR- und Tika-Einstellungen in `/opt/paperless/paperless.conf`

Docker läuft hier innerhalb eines LXC-Containers. Proxmox empfiehlt dafür
eigentlich eine VM; halte den Host aktuell, falls Docker nicht startet.

## Update

- Paperless: im Container `update` ausführen (Community Script).
- Tika, Gotenberg und Konfiguration: `configure.sh`
  erneut ausführen. Das Scanner-Passwort bleibt erhalten. Neue Versionen über
  `TIKA_IMAGE` und `GOTENBERG_IMAGE` angeben.

Parameter, die vom Default abweichen, beim erneuten Aufruf wieder mitgeben.

## Entfernen

Löscht den Container **inklusive aller Dokumente**, vorher sichern:

```bash
pct stop <ctid> && pct destroy <ctid>
```
