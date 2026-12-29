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
- Ein in Paperless zugewiesener Speicherpfad hat Vorrang vor diesem Format, auch
  beim nächtlichen Export.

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

## Umzug von einer alten Instanz

Für den Wechsel von einem alten Community-Script-Container auf einen neuen, mit
`export.sh` und `import.sh`.

**Beide Instanzen müssen dieselbe Paperless-Version haben.** Vorher in beiden
`update` ausführen (alten Container vorher per `pct snapshot <ctid> vorher`
sichern; von 2.x auf 3.x sind ggf. mehrere Läufe nötig). Der neue Container ist
angelegt, konfiguriert und enthält noch **keine Dokumente**.

### 1. Exportieren (alter Container)

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/export.sh)"
```

Der Export liegt in `/opt/paperless_migration` und ist als
`\\<alte-ip>\paperless-export` nur lesbar freigegeben. Zugangsdaten:
`cat /root/smb-migration.creds`.

Speicherpfade werden für die Dateinamen des Exports ignoriert, bleiben aber in
Paperless und im Import erhalten. Vor der Freigabe prüft das Script, ob jeder
Name die Dokument-ID enthält und sich unter Windows eindeutig kopieren lässt,
sonst bricht es ab.

**Erneut exportiert?** Vor dem Kopieren den Import-Ordner leeren:
`find /opt/paperless_data/import -mindepth 1 -delete`

### 2. Kopieren

Im neuen Container den Zielordner freigeben
(siehe [smb-share.sh](../../scripts/README.md#smb-sharesh)):

```bash
mkdir -p /opt/paperless_data/import && chmod 700 /opt/paperless_data/import
SHARE_PATH=/opt/paperless_data/import SMB_USER=migration FORCE_USER=root bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/scripts/smb-share.sh)"
```

Dann den **Inhalt** von `\\<alte-ip>\paperless-export` vollständig nach
`\\<neue-ip>\import` kopieren. `manifest.json` muss direkt in der Freigabe
liegen.

### 3. Importieren (neuer Container)

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/paperless-ngx/import.sh)"
```

Das Script bricht ab, wenn die Instanz schon Dokumente enthält oder die
Versionen abweichen. Sonst legt es die Datenbank neu an, importiert (inklusive
Suchindex) und benennt die Dateien nach dem Dateiformat um.

- Benutzer, Passwörter und Einstellungen kommen aus der alten Instanz. Das
  Passwort in `/root/paperless-ngx.creds` gilt danach nicht mehr.
- API-Tokens werden nicht exportiert und müssen neu erzeugt werden.
- Bricht der Import ab, bleiben die Dienste gestoppt. Am einfachsten den neuen
  Container neu anlegen.

### 4. Aufräumen

Nach Prüfung der Dokumente im neuen Container:

```bash
REMOVE=yes SHARE_NAME=import bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/scripts/smb-share.sh)"
rm -rf /opt/paperless_data/import
```

Im alten Container, falls er weiterlaufen soll, ebenso mit
`SHARE_NAME=paperless-export` und `rm -rf /opt/paperless_migration`.

### Parameter und Änderungen

| Script | Variable | Default |
| --- | --- | --- |
| `export.sh` | `FILENAME_FORMAT` | wie bei [Dateinamen und Export](#dateinamen-und-export) |
| `export.sh` | `SMB_USER` | `migration` |
| `import.sh` | `IMPORT_DIR` | `/opt/paperless_data/import` |

- `export.sh` hält während des Exports den Consumer an, legt
  `/opt/paperless_migration` an und richtet die Freigabe ein (ggf. wird Samba
  installiert). Die Konfiguration der alten Instanz bleibt unverändert.
- `import.sh` ersetzt die Datenbank und füllt `media` im neuen Container.
- Export und Kopie belegen jeweils zusätzlichen Platz in der Größe des
  Dokumentenbestands, bei Bedarf `pct resize <ctid> rootfs +10G`.

## Update

- Paperless: im Container `update` ausführen (Community Script).
- Konfiguration: `configure.sh` erneut ausführen. Das Scanner-Passwort bleibt erhalten.

Parameter, die vom Default abweichen, beim erneuten Aufruf wieder mitgeben.

## Entfernen

Löscht den Container **inklusive aller Dokumente**, vorher sichern:

```bash
pct stop <ctid> && pct destroy <ctid>
```
