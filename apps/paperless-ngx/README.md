# Paperless-ngx

[Paperless-ngx](https://docs.paperless-ngx.com/) als LXC-Container, installiert
mit dem
[Community Script](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/paperless-ngx.sh)
und danach mit `configure.sh` ergänzt um:

- SMB-Freigabe auf den `consume`-Ordner für Scanner, mit generiertem Passwort
- OCR in Deutsch und Englisch

## Voraussetzungen

- Proxmox VE mit Internetzugang

## 1. Container anlegen (Proxmox-Host)

Das Community Script starten:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/paperless-ngx.sh)"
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

## Was verändert wird

Nur innerhalb des Containers:

- Pakete `samba` und `tesseract-ocr-deu`
- `PAPERLESS_OCR_LANGUAGE` in `/opt/paperless/paperless.conf`, Neustart der
  Paperless-Dienste
- Systembenutzer `scanner` ohne Login-Shell
- `/etc/samba/smb.conf` wird ersetzt (Original: `smb.conf.orig`)
- Rechte von `/opt/paperless_data/consume`

## Update

- Paperless: im Container `update` ausführen (Community Script).
- Konfiguration: `configure.sh` erneut ausführen. Das Scanner-Passwort bleibt erhalten.

Parameter, die vom Default abweichen, beim erneuten Aufruf wieder mitgeben.

## Entfernen

Löscht den Container **inklusive aller Dokumente**, vorher sichern:

```bash
pct stop <ctid> && pct destroy <ctid>
```
