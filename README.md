# adesso Cloud Run Workshop

Dieses Repository dient als Trainings- und Begleitmaterial für den adesso Cloud Run Workshop.
Es besteht aus einer Reihe von Aufgabenordnern `0-intro`, `1-storage`, `2-database` etc.
Jedes dieser Aufgabenordner bauen auf gewissen Features von Cloud Run auf. Sie folgen dem Learning-by-Doing Ansatz. Dementsprechend müssen gewisse Dinge selbständig erarbeitet und durchgeführt werden.

Die Aufgabe befindet sich immer im `main` branch.
Eine mögliche Lösung findet man im `solution` branch. Nutze diese wenn du nicht mehr weiter kommst oder deine Lösung abgleichen möchtest.

## Vorraussetzungen

- Grundkenntnisse Python und Terraform
- [gcloud CLI](https://docs.cloud.google.com/sdk/docs/install-sdk) installiert
- python >=3.13 installiert
- Google Cloud Projekt

## Getting Started

Starte indem du `.env.example` kopierst und die relevanten Einträge vornimmst.

```bash
cp .env.example .env
```

Das `.env` file wird genutzt um in deinem Google Cloud Projekt die Einträge zu prefixen.
Es kann im Laufe der Aufgaben vorkommen, das du diese Eingaben erneut machen musst. Dann kannst du
die Werte im `env` einfach erneut kopieren.

Als nächstes wechselst du in einen lokalen Branch, damit du deine Änderungen committen kannst:

```bash
git checkout -b <your-name>
```

Ersetze `<your-name>` mit deinem Namen. Du kannst auch jeden anderen Branch-Namen verwenden.

Final wechselst du in in den ersten Aufgabenordner:

```bash
cd 0-intro
```

Lies dort das README.md für die nächsten Schritte.
