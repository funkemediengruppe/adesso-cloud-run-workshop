# Aufgabe 0: Einführung in Cloud Run

In dieser Aufgabe geht es um das erste Kennenlernen von Cloud Run Containern.

<!-- The following topics need to be placed here: Simple HTTP Server based on FastAPI with a POST route called save_document, Implement a basic Route, Build a Container, Deploy to Google Cloud using gcloud commands -->

## Getting Started

Du solltest dich in diesem Ordner befinden in deiner Kommandozeile.

Dann starten wir mit der installation von `uv`:

```bash
pipx install uv
```

`uv` ist ein moderner package-manager basierend auf Rust. Die Nutzung ist vollkommen optional, wird aber zur Vereinfachung des Setups in dieser und den folgenden Aufgaben verwendet.
Wenn ihr nicht die Python Version die in `.python-version` eingetragen ist installieren wollt, dann ändert diese Versionsnummer. Stellt sicher ihr habt diese Version installiert.
Als nächstes installieren wir die notwendigen packages und dependencies:

```bash
uv sync
```

## Aufgabe

Jetzt beginnt die eigentliche Aufgabe

<!-- Fill in instructions here -->

Vergiss nicht: Wenn du nichtmehr weiterkommst kannst du jederzeit die Lösung anschauen.
Dafür musst du erstmal deinen aktuellen Stand sichern:

```bash
git stash
```

oder

```bash
git add --all && git commit
```

Dann kannst du die Lösung ansehen:

```bash
git checkout solution
```

Sobald du weitermachen möchtest wechsle zurück auf deinen Branch

```bash
git restore . && git checkout <branch>
```

Um deine temporären Veränderungen wiederherzustellen, nutze:

```bash
git stash pop
```
