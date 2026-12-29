# Hilfsscripts

## smb-share.sh

Gibt einen Ordner per SMB frei, mit eigenem Benutzer und generiertem Passwort.
Bestehende Freigaben in `smb.conf` bleiben erhalten.

### Voraussetzungen

- Debian-basierter LXC-Container, VM oder Proxmox-Host, Aufruf als `root`
- Internetzugang, falls Samba noch nicht installiert ist
- der Ordner existiert bereits

### Aufruf

```bash
SHARE_PATH=/srv/data bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/scripts/smb-share.sh)"
```

Die Zugangsdaten stehen danach in `/root/smb-<benutzer>.creds`, nur für `root`
lesbar:

```bash
cat /root/smb-smbuser.creds
```

### Parameter

| Variable | Default | Bedeutung |
| --- | --- | --- |
| `SHARE_PATH` | (Pflicht) | Ordner, der freigegeben wird |
| `SHARE_NAME` | Ordnername | Name der Freigabe (Buchstaben, Ziffern, `_`, `-`) |
| `SMB_USER` | `smbuser` | Benutzer für die Anmeldung |
| `SMB_PASSWORD` | generiert | eigenes Passwort, setzt auch ein bestehendes neu |
| `READ_ONLY` | `no` | `yes` erlaubt nur Lesen |
| `FORCE_USER` | Besitzer des Ordners | Systembenutzer, unter dem auf Dateien zugegriffen wird |
| `REMOVE` | `no` | `yes` entfernt die Freigabe |

### Zugriffsrechte

Das Script ändert keine Rechte am Ordner. Alle Zugriffe über die Freigabe laufen
als `FORCE_USER`, neue Dateien gehören also diesem Benutzer.

- Gehört der Ordner `root`, wird über die Freigabe **als `root`** geschrieben.
  Gib dann besser `FORCE_USER` an und passe die Rechte des Ordners an.
- In unprivilegierten LXC-Containern gehören vom Host eingebundene Ordner oft
  `nobody`. Schreiben klappt erst, wenn die UID/GID-Zuordnung passt.

### Was verändert wird

- Paket `samba`, falls noch nicht installiert
- ein Block `# BEGIN smb-share <name>` in `/etc/samba/smb.conf` (vorheriger
  Stand einmalig in `smb.conf.orig`), Neustart von `smbd`
- Systembenutzer ohne Login-Shell und `/root/smb-<benutzer>.creds`

Eine frisch installierte Debian-`smb.conf` enthält zusätzlich die
Standardfreigaben `[homes]` und `[printers]`. Das Script lässt sie unverändert.

### Update

Erneut mit denselben Werten aufrufen. Die Freigabe wird ersetzt, das Passwort
bleibt erhalten.

Im Paperless-Container ersetzt
[`apps/paperless-ngx/configure.sh`](../apps/paperless-ngx/README.md) die ganze
`smb.conf`. Nach einem erneuten Lauf dort dieses Script nochmals ausführen.

### Entfernen

```bash
REMOVE=yes SHARE_NAME=data bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/scripts/smb-share.sh)"
```

Ordner, Dateien und Benutzer bleiben erhalten. Benutzer und Zugangsdaten
löschen, wenn keine Freigabe sie mehr nutzt:

```bash
smbpasswd -x smbuser && userdel smbuser && rm /root/smb-smbuser.creds
```
