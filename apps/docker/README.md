# Docker-Server

LXC-Container mit Docker, installiert mit dem
[Community Script](https://github.com/community-scripts/ProxmoxVE/blob/main/ct/docker.sh)
und mit `configure.sh` an [Komodo](../komodo/README.md) angebunden. Das Script
installiert den Agenten „Periphery“, der sich selbst bei Komodo anmeldet. Am
Docker-Server muss dafür kein Port geöffnet werden.

## Voraussetzungen

- laufendes [Komodo](../komodo/README.md) und dessen Onboarding-Schlüssel

## 1. Container anlegen (Proxmox-Host)

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/docker.sh)"
```

Den Docker-TCP-Socket **nicht** freigeben (`n`). Die Vorgabe von 4 GB Disk ist
für mehrere Images knapp, unter „Advanced“ mehr einstellen. Jeder Server braucht
einen eigenen Hostnamen, er entscheidet, welche Stacks aus
[`stacks.toml`](../komodo/stacks.toml) dort landen. Für den Programmführer ist das
`epg`:

```bash
var_os=debian var_version=13 var_hostname=epg var_disk=10 bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/docker.sh)"
```

## 2. Anbinden (Proxmox-Host)

```bash
DOCKER_HOSTNAME=epg bash -c "$(curl -fsSL https://raw.githubusercontent.com/marcelbarner/homelab/main/apps/docker/configure.sh)"
```

Das Script findet die Container `epg` und `komodo`, holt Adresse und
Onboarding-Schlüssel, meldet den Server an und rollt die Stacks aus. Danach
erscheint er in Komodo unter „Servers“.

Ohne `DOCKER_HOSTNAME` sucht es einen Container namens `docker`. Im Container selbst
gestartet, braucht es `KOMODO_URL` und fragt den Schlüssel verdeckt ab.

## Parameter

| Variable | Default | Bedeutung |
| --- | --- | --- |
| `CTID`, `DOCKER_HOSTNAME` | Container `docker` | welcher Container (nur auf dem Host) |
| `KOMODO_CTID` | Container `komodo` | nur auf dem Host |
| `KOMODO_URL` | vom Komodo-Container | Adresse von Komodo |
| `ONBOARDING_KEY` | vom Komodo-Container | nur beim ersten Lauf nötig |
| `SERVER_NAME` | Hostname | Name des Servers in Komodo |
| `KOMODO_VERSION` | neueste | z. B. `v2.4.0`, sollte zur Version von Komodo passen |
| `CONNECT_TIMEOUT` | `60` | Sekunden bis zum Abbruch |

## Was verändert wird

- Pakete `curl`, `ca-certificates`, `git`, `python3`
- `/usr/local/bin/periphery`, `/etc/komodo/` und `periphery.service`
  (vom [Installer von Komodo](https://komo.do/docs/setup/connect-servers))
- Der Onboarding-Schlüssel wird nach erfolgreicher Anmeldung wieder aus der
  Konfiguration entfernt.

Der Agent läuft als `root` und erlaubt Komodo auch Terminals auf dem Server. Er
vertraut dem ersten Komodo, mit dem er sich verbindet, und merkt sich dessen
Schlüssel.

## Update

`configure.sh` erneut ausführen, ohne Parameter. Docker selbst: `update`
(Community Script).

## Entfernen

Im Container:

```bash
systemctl disable --now periphery
rm -rf /usr/local/bin/periphery /etc/komodo /etc/systemd/system/periphery.service
```

`/etc/komodo` enthält auch die Arbeitskopien der Stacks. Daten in Docker-Volumes
bleiben erhalten. Danach den Server in Komodo löschen. Oder den ganzen Container:
`pct stop <ctid> && pct destroy <ctid>`.
