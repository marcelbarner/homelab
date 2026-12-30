# Komodo

[Komodo](https://komo.do/) als zentrale Oberfläche für alle Docker-Server, in
einem eigenen LXC-Container. Installiert mit dem Community Script für
[Docker](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/docker.sh)
und dem
[Komodo-Addon](https://github.com/community-scripts/ProxmoxVE/blob/main/tools/addon/komodo.sh),
danach mit `configure.sh` ergänzt um:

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
var_hostname=komodo var_disk=10 bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/docker.sh)"
```

Am Hostnamen `komodo` erkennt `configure.sh` den Container. Den
Docker-TCP-Socket nicht freigeben (`n`). Feste IP gleich mitgeben:
`var_net=<ip>/24 var_gateway=<gateway-ip>`.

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
| `RUN_SYNC` | `no` | `yes` wendet den Sync an und wartet |
| `TIMEZONE` | `Europe/Berlin` | Zeitzone für Zeitpläne |
| `SYNC_REPO` | `marcelbarner/homelab` | öffentliches GitHub-Repo mit den Stacks, leer = kein Sync |
| `SYNC_BRANCH` | `main` | |
| `SYNC_PATH` | `apps/komodo/stacks.toml` | |
| `SYNC_NAME` | `homelab` | Name des Syncs in Komodo |
| `KOMODO_USER`, `KOMODO_PASSWORD` | aus `/root/komodo.creds` | Admin-Login, ohne Zwei-Faktor |

Eigene Stacks: Repo forken, in `stacks.toml` `repo` anpassen und `SYNC_REPO`
mitgeben.

## Was verändert wird

- `/opt/komodo/core.env`: Zeitzone, Registrierung aus
  (Original: `core.env.orig`), Neustart der Komodo-Container
- Paket `jq`
- in Komodo: ein Onboarding-Schlüssel und der Resource Sync
- `/root/komodo-onboarding.key` (nur für `root` lesbar)

## Sicherung

`configure.sh` richtet keine ein. Komodo legt von sich aus nachts eine
Datenbanksicherung im Container ab, die mit ihm verloren geht.

## Updates

- Komodo: im Container das Addon-Script erneut ausführen und das Update
  bestätigen.
- Images der Stacks: Komodo zeigt verfügbare Updates an, eingespielt werden sie
  erst mit „Redeploy“.

## Entfernen

```bash
pct stop <ctid> && pct destroy <ctid>
```

Auf den Docker-Servern den Agenten
[entfernen](../docker/README.md#entfernen).
