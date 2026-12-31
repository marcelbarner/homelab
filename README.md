# homelab

Scripts und Dokumentation rund um mein Proxmox-Homelab, zum Nachnutzen.

Viele Anwendungen basieren auf den
[Proxmox VE Community Scripts](https://github.com/community-scripts/ProxmoxVE).
Erst das Community Script ausführen, dann das passende `configure.sh` auf dem
Proxmox-Host. Ordner, Mounts, Adressen und Schlüssel erledigt es selbst.

## Aufbau

| Pfad | Inhalt |
| --- | --- |
| `apps/<name>/` | Konfiguration einer Anwendung (`configure.sh`, `README.md`) |
| `scripts/` | Sonstige Hilfsscripts |

## Übersicht

| Anwendung | Ergänzungen zum Community Script |
| --- | --- |
| [Paperless-ngx](apps/paperless-ngx/README.md) | Scanner-Freigabe (SMB), deutsche OCR, eindeutige Dateinamen, nächtlicher Export, Umzug alter Instanzen |
| [Tvheadend](apps/tvheadend/README.md) | FritzBox Cable als Tuner, Programmführer mit Staffel/Folge, Aufnahmen für Jellyfin, Werbung erkennen und schneiden |
| [Jellyfin](apps/jellyfin/README.md) | Aufnahmen aus Tvheadend als Serien- und Filmbibliothek, nur lesend über SSHFS |
| [Komodo](apps/komodo/README.md) | Zentrale Docker-Oberfläche: Onboarding-Schlüssel, Stacks aus diesem Repo |
| [Docker-Server](apps/docker/README.md) | Automatische Anbindung an Komodo |

| Script | Zweck |
| --- | --- |
| [smb-share.sh](scripts/README.md#smb-sharesh) | Ordner per SMB freigeben |

## Hinweis

Die Scripts laufen in der Regel als `root` auf dem Proxmox-Host.
Lies sie vor dem Ausführen. Nutzung auf eigene Verantwortung.

## Lizenz

[MIT](LICENSE)
