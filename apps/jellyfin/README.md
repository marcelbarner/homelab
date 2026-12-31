# Jellyfin

[Jellyfin](https://jellyfin.org/) im LXC-Container, installiert mit dem
[Community Script](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/jellyfin.sh),
zeigt die Aufnahmen aus dem [Tvheadend](../tvheadend/README.md)-Container als
Serien- und Filmbibliothek.

Jellyfin liest die Aufnahmen **nur lesend über SSHFS** direkt aus dem
Tvheadend-Container: kein Ordner und kein Mount auf dem Host. Der Verkehr läuft
über die Bridge und verlässt den Host nicht.

## Voraussetzungen

- Tvheadend ist nach [seiner Anleitung](../tvheadend/README.md) eingerichtet
- beide Container auf demselben Proxmox-Host, an derselben Bridge

## 1. Container anlegen (Proxmox-Host)

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/jellyfin.sh)"
```

## 2. Wizard von Jellyfin

`http://<container-ip>:8096` öffnen und das Administratorkonto anlegen.
Bibliotheken dort **nicht** hinzufügen, das macht Schritt 3.

## 3. Konfigurieren (Proxmox-Host)

```bash
JELLYFIN_USER=<name> JELLYFIN_PASSWORD='<passwort>' bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/jellyfin/configure.sh)"
```

Das Script findet die Container `tvheadend` und `jellyfin`, erlaubt Jellyfin
FUSE (mit Neustart), richtet den Lesezugriff ein und legt die Bibliotheken
„Serien“ und „Filme“ an.

## Parameter

| Variable | Default | Bedeutung |
| --- | --- | --- |
| `JELLYFIN_USER`, `JELLYFIN_PASSWORD` | leer | Administrator; ohne beide werden keine Bibliotheken angelegt |
| `CTID` | Container `jellyfin` | ID des Jellyfin-Containers |
| `TVH_CTID` | Container `tvheadend` | ID des Tvheadend-Containers |
| `TVH_IP` | erste Adresse des Tvheadend-Containers | Adresse, über die gelesen wird |

Die Adresse wird fest eingetragen: im Router für Tvheadend eine feste
DHCP-Zuweisung setzen, sonst nach einem Wechsel das Script erneut ausführen.

## Was verändert wird

- Jellyfin-Container: Feature `fuse=1`, Pakete `sshfs` und `jq`, Schlüssel in
  `/etc/jellyfin-homelab`, eine Zeile in `/etc/fstab` (`/media/recordings`),
  `jellyfin-recordings.service` und `.timer` (mountet jede Minute erneut, falls
  nötig), die Bibliotheken und ein stündlicher Bibliotheksscan
- Tvheadend-Container: Benutzer `media-reader` ohne Passwort, nur mit diesem
  Schlüssel und nur für lesenden Dateizugriff (SFTP), Dienst `ssh` aktiviert,
  Ordner `tv/tvshows` und `tv/tvmovies`

Der Benutzer `media-reader` kann alles lesen, was in diesem Container für alle
lesbar ist, nicht nur die Aufnahmen.

## Gut zu wissen

- Neue Aufnahmen erscheinen spätestens nach einer Stunde, sofort mit „Alle
  Bibliotheken scannen“.
- Gelöscht wird in Tvheadend.
- Aufnahmen aus der Zeit vor der Aufteilung in `tvshows` und `tvmovies` werden
  nicht angezeigt.
- Läuft der Tvheadend-Container nicht, sind die Bibliotheken nicht lesbar.

## Update

- Jellyfin: im Container `update` ausführen (Community Script).
- Konfiguration: `configure.sh` erneut ausführen.

## Entfernen

```bash
pct stop <ctid> && pct destroy <ctid>                                   # Proxmox-Host
pct exec <tvheadend-ctid> -- userdel --remove media-reader              # Lesezugriff
```
