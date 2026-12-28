# Homelab-Repo

Öffentliches Repo für alles rund um das Homelab: Wrapper um die
[Proxmox VE Community Scripts](https://github.com/community-scripts/ProxmoxVE)
und weitere hilfreiche Scripts.

## Neue Anwendung für Proxmox

1. **Immer zuerst fragen**, ob es zusätzliche Anforderungen gibt, die ein eigenes
   Script um das Community Script nötig machen. Erst danach umsetzen.
2. Das aktuelle Community Script lesen, bevor ein Wrapper dafür gebaut wird.
3. Wrapper rufen das Community Script auf, statt es zu kopieren.
4. Jede Anwendung liegt in `apps/<name>/` mit `install.sh` und `README.md`.
5. `install.sh` ist eigenständig und per `raw.githubusercontent.com`-URL
   aufrufbar, wie die Community Scripts.

## Dokumentation

Fremde müssen die Scripts ohne Rückfragen nutzen können. Jedes `README.md` nennt:
Zweck, Voraussetzungen, Aufruf, Parameter mit Defaults, was das Script verändert,
Update und Entfernen. Neue Scripts in der Übersicht im Haupt-`README.md` eintragen.

## Öffentliches Repo

Keine Passwörter, Tokens, Schlüssel, echten IPs, Domains oder Hostnamen
einchecken. Werte als Parameter übergeben, in Beispielen Platzhalter nutzen.

## Scripts

- Bash mit `set -euo pipefail`, Prüfung mit `shellcheck`.
- LF-Zeilenenden (per `.gitattributes` erzwungen).
- Weitere Scripts, die zu keiner Anwendung gehören, liegen in `scripts/`.
