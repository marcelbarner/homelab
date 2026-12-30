# Komodo

[Komodo](https://komo.do/) als zentrale Oberfläche für alle Docker-Server, in
einem eigenen LXC-Container. Installiert mit dem Community Script für
[Docker](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/docker.sh)
und dem
[Komodo-Addon](https://github.com/community-scripts/ProxmoxVE/blob/main/tools/addon/komodo.sh),
danach mit `configure.sh` ergänzt um:

- nächtliche Datenbanksicherung, auf Wunsch auf einen Ordner des Hosts
- keine Selbstregistrierung neuer Benutzer
- Onboarding-Schlüssel, mit dem sich [Docker-Server](../docker/README.md)
  anmelden
- Resource Sync, der die Stacks aus [`stacks.toml`](stacks.toml) einliest

Gedacht für den Betrieb **nur im Heimnetz** (HTTP ohne Reverse Proxy). Wer
Komodo verwalten darf, hat über die Terminals Root-Zugriff auf alle
angebundenen Server.

## Voraussetzungen

- Proxmox VE mit Internetzugang
- feste IP für den Container (Router oder statisch), die Server melden sich dort

## 1. Container anlegen und Komodo installieren

Auf dem Proxmox-Host einen Docker-Container anlegen:

```bash
var_disk=10 bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/docker.sh)"
```

Unter „Advanced“ den Hostnamen **`komodo`** setzen, daran erkennt `configure.sh`
den Container. Den Docker-TCP-Socket nicht freigeben (`n`).

Dann im Container (`pct enter <ctid>`, die ID zeigt `pct list`) das Addon
ausführen:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/tools/addon/komodo.sh)"
```

Die Installation mit `y` bestätigen und `MongoDB` wählen. MongoDB braucht eine
CPU mit AVX, sonst `FerretDB`. Mit `exit` zurück auf den Host.

`ct/komodo.sh` der Community Scripts kann nicht mehr neu installieren, nur noch
alte Container aktualisieren.

## 2. Konfigurieren (Proxmox-Host)

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/komodo/configure.sh)"
```

Das Script findet den Container `komodo` selbst. Oberfläche:
`http://<komodo-ip>:9120`, Zugangsdaten:
`pct exec <ctid> -- cat /root/komodo.creds`.

Sollen die Sicherungen auf dem Host liegen, `BACKUP_HOST_DIR=/pfad` voranstellen;
Ordner und Mount legt das Script an.

## 3. Docker-Server anbinden

[Docker-Server einrichten](../docker/README.md). Sein Script holt Adresse und
Schlüssel selbst aus diesem Container, meldet ihn an und rollt die Stacks aus
`stacks.toml` aus. Nach Änderungen an `stacks.toml` in Komodo unter „Syncs“ →
`homelab` „Execute“ wählen.

## Parameter

Umgebungsvariablen vor dem Aufruf:

| Variable | Default | Bedeutung |
| --- | --- | --- |
| `CTID` | Container `komodo` | ID des Containers (nur auf dem Host) |
| `BACKUP_HOST_DIR` | leer | Host-Ordner für die Sicherungen |
| `RUN_SYNC` | `no` | `yes` wendet den Sync an und wartet |
| `BACKUP_DIR` | `/mnt/backups` | Ablage der Sicherungen im Container |
| `TIMEZONE` | `Europe/Berlin` | Zeitzone für Zeitpläne |
| `SYNC_REPO` | `marcelbarner/homelab` | öffentliches GitHub-Repo mit den Stacks, leer = kein Sync |
| `SYNC_BRANCH` | `main` | |
| `SYNC_PATH` | `apps/komodo/stacks.toml` | |
| `SYNC_NAME` | `homelab` | Name des Syncs in Komodo |
| `KOMODO_USER`, `KOMODO_PASSWORD` | aus `/root/komodo.creds` | Admin-Login, ohne Zwei-Faktor |

Eigene Stacks: Repo forken, in `stacks.toml` `repo` anpassen und `SYNC_REPO`
mitgeben.

## Was verändert wird

- `/opt/komodo/core.env`: Sicherungspfad, Zeitzone, Registrierung aus
  (Original: `core.env.orig`), Neustart der Komodo-Container
- Paket `jq`
- in Komodo: ein Onboarding-Schlüssel und der Resource Sync
- `/root/komodo-onboarding.key` (nur für `root` lesbar)

## Sicherung

Komodo sichert seine Datenbank täglich um 01:00 Uhr (Prozedur „Backup Core
Database“) nach `BACKUP_DIR` im Container; ohne `BACKUP_HOST_DIR` geht die Sicherung mit
dem Container verloren. Zurückspielen:
[Anleitung von Komodo](https://komo.do/docs/setup/backup). Die Schlüssel im
Volume `keys` und `/opt/komodo/*.env` sind nicht enthalten, dafür den Container
mit Proxmox sichern.

## Updates

- Komodo: im Container das Addon-Script erneut ausführen und das Update
  bestätigen.
- Images der Stacks: Komodo zeigt verfügbare Updates an, eingespielt werden sie
  erst mit „Redeploy“.

## Entfernen

```bash
pct stop <ctid> && pct destroy <ctid>
```

Sicherungen in einem Host-Ordner bleiben erhalten. Auf den Docker-Servern den Agenten
[entfernen](../docker/README.md#entfernen).
