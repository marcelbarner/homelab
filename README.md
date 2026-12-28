# homelab

Scripts und Dokumentation rund um mein Proxmox-Homelab, zum Nachnutzen.

Viele Anwendungen basieren auf den
[Proxmox VE Community Scripts](https://github.com/community-scripts/ProxmoxVE).
Die Wrapper hier ergänzen sie um zusätzliche Anforderungen.

## Aufbau

| Pfad | Inhalt |
| --- | --- |
| `apps/<name>/` | Installation einer Anwendung (`install.sh`, `README.md`) |
| `scripts/` | Sonstige Hilfsscripts |

## Übersicht

| Anwendung | Ergänzungen zum Community Script |
| --- | --- |
| [Paperless-ngx](apps/paperless-ngx/README.md) | Scanner-Freigabe (SMB), deutsche OCR, Office- und E-Mail-Import |

## Hinweis

Die Scripts laufen in der Regel als `root` auf dem Proxmox-Host.
Lies sie vor dem Ausführen. Nutzung auf eigene Verantwortung.

## Lizenz

[MIT](LICENSE)
