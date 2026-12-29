# Paperless-ngx

[Paperless-ngx](https://docs.paperless-ngx.com/) als LXC-Container, installiert
mit dem
[Community Script](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/paperless-ngx.sh)
und danach mit `configure.sh` ergänzt um:

- SMB-Freigabe auf den `consume`-Ordner für Scanner, mit generiertem Passwort
- OCR in Deutsch und Englisch
- eindeutige Dateinamen, auch für den Export
- Einlesen von Unterordnern in `consume` (ohne daraus Tags zu erzeugen)
- nächtlicher Export aller Dokumente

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

## Dateinamen und Export

Das Script setzt `PAPERLESS_FILENAME_FORMAT` auf:

```text
{{ owner_username }}_{{ created }}_{{ correspondent }}_{{ title }}_{{ doc_pk }}
```

Ergebnis, z. B. `max_2026-03-14_Stadtwerke_Jahresabrechnung_0000042.pdf`. Die ID
(siebenstellig) macht jeden Namen eindeutig. Fehlt Besitzer oder Korrespondent,
steht dort `none`.

- Das Format gilt auch für die Ablage unter `/opt/paperless_data/media`. Neue und
  bearbeitete Dokumente werden automatisch so benannt. Den Bestand benennt
  `uv run --no-sync -- python manage.py document_renamer` um (in
  `/opt/paperless/src`, vorher sichern). Für den Export ist das nicht nötig.
- Ein in Paperless zugewiesener Speicherpfad hat Vorrang vor diesem Format.

## Nächtlicher Export

Ein systemd-Timer exportiert täglich um 02:00 Uhr (Zeitzone des Containers) alle
Dokumente samt Metadaten nach `/opt/paperless_data/export`, mit den Dateinamen
von oben. Im Container:

```bash
systemctl start paperless-export              # sofort exportieren
systemctl list-timers paperless-export.timer  # nächster Lauf
journalctl -u paperless-export                # Protokoll
```

- Der Ordner ist ein **Spiegel** des aktuellen Bestands: Was dort nicht zum Export
  gehört, wird gelöscht, auch in Paperless entfernte Dokumente. Keine eigenen
  Dateien darin ablegen.
- Der Export liegt auf derselben Platte wie die Originale und ersetzt kein
  Backup. Sichere den Ordner oder den Container zusätzlich woandershin.
- Er belegt zusätzlichen Speicher in der Größenordnung des Dokumentenbestands.
  Bei Bedarf auf dem Host vergrößern: `pct resize <ctid> rootfs +10G`.

## Parameter

Als Umgebungsvariablen vor dem Aufruf setzen, z. B.

```bash
SCAN_USER=drucker bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/configure.sh)"
```

| Variable | Default |
| --- | --- |
| `SCAN_USER` | `scanner` |
| `SCAN_SHARE` | `consume` |
| `EXPORT_TIME` | `02:00` |
| `FILENAME_FORMAT` | siehe [Dateinamen und Export](#dateinamen-und-export) |
| `OCR_LANGUAGE` | `deu+eng` (weitere Sprachen brauchen das passende `tesseract-ocr-*`-Paket) |

## Was verändert wird

Nur innerhalb des Containers:

- Pakete `samba` und `tesseract-ocr-deu`
- `PAPERLESS_OCR_LANGUAGE`, `PAPERLESS_FILENAME_FORMAT` und
  `PAPERLESS_CONSUMER_RECURSIVE` in `/opt/paperless/paperless.conf`, Neustart der
  Paperless-Dienste
- Systembenutzer `scanner` ohne Login-Shell
- `/etc/samba/smb.conf` wird ersetzt (Original: `smb.conf.orig`)
- Rechte von `/opt/paperless_data/consume`
- Ordner `/opt/paperless_data/export` (nur für `root`)
- `paperless-export.service` und `.timer` in `/etc/systemd/system`

## Update

- Paperless: im Container `update` ausführen (Community Script).
- Konfiguration: `configure.sh` erneut ausführen. Das Scanner-Passwort bleibt erhalten.

Parameter, die vom Default abweichen, beim erneuten Aufruf wieder mitgeben.

## Entfernen

Löscht den Container **inklusive aller Dokumente**, vorher sichern:

```bash
pct stop <ctid> && pct destroy <ctid>
```
