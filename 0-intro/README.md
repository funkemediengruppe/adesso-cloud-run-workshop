# Aufgabe 0: Einführung in Cloud Run

In dieser Aufgabe geht es um das erste Kennenlernen von Google Cloud Run und den grundlegenden `gcloud`-Workflows.

In diesem Modul lernst du:

- Einen einfachen HTTP-Server auf Basis von **FastAPI** lokal auszuführen und zu verstehen.
- Dich bei Google Cloud über das **gcloud CLI** zu authentifizieren und dein Projekt zu konfigurieren.
- Ein Docker-Repository in der **Google Artifact Registry** anzulegen.
- Das Container-Image mit **Google Cloud Build** in der Cloud zu bauen und zu pushen.
- Den Container als Serverless-Service auf **Google Cloud Run** bereitzustellen.
- Deinen bereitgestellten Cloud Run Service mit einem vorgegebenen **curl**-Kommando zu testen.
- Den bereitgestellten Cloud Run Service wieder zu entfernen (ohne das Image aus der Artifact Registry zu löschen).
- Die Unterschiede zwischen den vier Ausprägungen des Cloud Run Ökosystems (**Cloud Run Services**, **Cloud Run Jobs**, **Cloud Run Functions** und **Cloud Run Worker Pools**) zu verstehen.

---

## Getting Started

Du solltest dich im Verzeichnis `0-intro` befinden.

### 1. Umgebungsvariablen laden

Lade die Umgebungsvariablen aus der Root-`.env`-Datei:

```bash
set -a              # Turn on auto-export
source ../.env         # Load variables from file
set +a              # Turn off auto-export
```

*(Alternativ: `export $(grep -v '^#' ../.env | xargs)`)*

Überprüfe, ob die Variablen `$PROJECT_ID`, `$REGION` und `$NAME` korrekt geladen wurden:

```bash
echo "Project: $PROJECT_ID | Region: $REGION | Name: $NAME"
```

### 2. Abhängigkeiten installieren

Starte mit der Installation von `uv` (falls noch nicht geschehen):

```bash
pipx install uv
```

Falls pipx noch nicht installiert, installiere pipx via

```bash
python3 -m pip install pipx && python3 -m pipx install uv
```

**Dann starte deine Command Line Session neu.**. Dann folge

```bash
uv --version
```

`uv` ist ein moderner Package-Manager basierend auf Rust. Die Nutzung ist vollkommen optional, wird aber zur Vereinfachung des Setups in dieser und den folgenden Aufgaben verwendet.
Wenn ihr nicht die Python-Version nutzen wollt, die in `.python-version` eingetragen ist, passt diese Datei entsprechend an.

Als Nächstes installieren wir die notwendigen Packages und Dependencies:

```bash
uv sync
```

### Lokaler Test (optional)

Du kannst den FastAPI-Server lokal starten:

```bash
uv run python main.py
```

In einem separaten Terminal kannst du den lokalen Server testen:

```bash
curl http://localhost:8080/
```

Erwartete Antwort: `{"message":"Hello, World!"}`.

Alternativ kannst du die URL auch im Browser aufrufen.

---

## Aufgabe

Führe nun die folgenden Schritte durch, um die Anwendung in Google Cloud zu deployen:

### Schritt 1: Google Cloud Authentifizierung & Projekt-Konfiguration

> **Warum `gcloud auth` & API-Aktivierung?**
> Die `gcloud` CLI benötigt deine Zugangsdaten, um Aufrufe gegen die Google Cloud APIs durchzuführen. Jedes Google Cloud Projekt startet standardmäßig mit deaktivierten Services, um ungewollte Kosten und Sicherheitsrisiken zu minimieren. Wir aktivieren daher explizit nur die Dienste, die wir benötigen.

1. Authentifiziere dich über die `gcloud` CLI:

    ```bash
    gcloud auth login
    ```

2. Setze dein Standardprojekt:

    ```bash
    gcloud config set project $PROJECT_ID
    ```

3. Erstelle Appication Default Credentials

    ```bash
    gcloud auth application-default login
    ```

4. Aktiviere die benötigten Google Cloud APIs (Cloud Run, Cloud Build, Artifact Registry):

    ```bash
    gcloud services enable run.googleapis.com \
        cloudbuild.googleapis.com \
        artifactregistry.googleapis.com
    ```

---

### Schritt 2: Artifact Registry Repository erstellen

> **Warum Google Artifact Registry?**
> Artifact Registry ist der zentrale, verwaltete Speicherort für Container-Images in Google Cloud (der moderne Nachfolger der alten Container Registry `gcr.io`).

Erstelle ein Docker-Repository in der Google Artifact Registry zur Speicherung deiner Container-Images:

```bash
gcloud artifacts repositories create ${NAME}-repo \
    --repository-format=docker \
    --location=${REGION} \
    --description="Docker repository for Cloud Run workshop"
```

---

### Schritt 3: Container Image mit Cloud Build bauen

> **Warum Google Cloud Build?**
> Mit `gcloud builds submit` wird dein lokaler Quellcode gepackt und an Googles CI/CD-Dienst Cloud Build gesendet. Der Build läuft auf Google Cloud-Infrastruktur – du benötigst lokal **weder eine laufende Docker Desktop-Installation noch Root-Rechte**. Das fertige Image wird automatisch in deine Artifact Registry abgelegt.
> Du kannst alternativ auch die Docker-Images lokal oder im CI/CD-Runner (github actions, gitlab pipelines) bauen und dann in deine Artifact Registry hochladen.

Nutze Google Cloud Build, um das Container-Image direkt in Google Cloud zu bauen und in dein Artifact Registry Repository zu pushen:

```bash
gcloud builds submit \
    --tag ${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/intro:v1 .
```

---

### Schritt 4: Service auf Cloud Run deployen

> Cloud Run ist eine vollständig verwaltete Serverless-Plattform. Sie skaliert Container automatisch von **0 bis N Instanzen** basierend auf eingehenden HTTP-Anfragen. Wenn kein Request ankommt, zahlst du nichts (Scale-to-Zero).

Stelle deinen Container nun auf Google Cloud Run bereit:

```bash
gcloud run deploy ${NAME}-intro \
    --image ${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/intro:v1 \
    --region ${REGION} \
    --platform managed \
    --allow-unauthenticated
```

---

### Schritt 5: Cloud Run Service mit curl testen

1. Ermittle die öffentlich erreichbare URL deines Cloud Run Services:

    ```bash
    SERVICE_URL=$(gcloud run services describe ${NAME}-intro --region ${REGION} --format 'value(status.url)')
    echo "Service URL: $SERVICE_URL"
    ```

2. Teste den Endpunkt mit dem vorgegebenen `curl`-Befehl:

    ```bash
    curl -i -X GET "${SERVICE_URL}/"
    ```

Erwartete Ausgabe:

```http
HTTP/2 200 
content-type: application/json
...

{"message":"Hello, World!"}
```

---

### Schritt 6: Cloud Run Service löschen (Aufräumen)

> Auch wenn Cloud Run im Leerlauf nichts kostet, ist es Best Practice, ungenutzte Services zu entfernen, um eine saubere Projektumgebung zu bewahren. Das Container-Image in der Artifact Registry bleibt dabei erhalten und kann jederzeit erneut deployt werden.

Lösche den Cloud Run Service nach Abschluss der Übung:

```bash
gcloud run services delete ${NAME}-intro \
    --region ${REGION}
```

Bestätige die Löschung in der CLI mit `y` (oder verwende das Flag `--quiet`, um die Bestätigungsabfrage zu überspringen).

---

## Das Cloud Run Ökosystem: Services, Jobs, Functions und Worker Pools

Google Cloud Run hat sich von einer reinen Container-Hosting-Plattform zu einer umfassenden Serverless-Laufzeitumgebung entwickelt. Es stehen vier Betriebsmodi zur Verfügung, die denselben Technologie-Stack (gVisor-Containerisolation, IAM, Direct VPC, Artifact Registry, Cloud Logging) teilen:

```
+--------------------------------------------------------------------------------------------------------------------------+
|                                              Google Cloud Run Platform                                                   |
|                                                                                                                          |
|  +------------------------+  +------------------------+  +----------------------------+  +----------------------------+  |
|  |   Cloud Run Services   |  |     Cloud Run Jobs     |  |    Cloud Run Functions     |  |   Cloud Run Worker Pools   |  |
|  +------------------------+  +------------------------+  +----------------------------+  +----------------------------+  |
|  | - Request-driven (HTTP)|  | - Run-to-Completion    |  | - Code-driven / FaaS       |  | - Continuous Background    |  |
|  | - Web APIs & Frontends |  | - Batch & Data Pipelines| | - Eventarc / PubSub Trigger|  | - Queue & Stream Consumer  |  |
|  | - Scale-to-Zero & Reqs |  | - Array-Tasks & Cron   |  | - Buildpack Auto-Container |  | - No HTTP Endpoint / Port  |  |
|  +------------------------+  +------------------------+  +----------------------------+  +----------------------------+  |
|                                                                                                                          |
|  Basis-Infrastruktur: gVisor Container Sandbox | IAM | Direct VPC | Artifact Registry | Cloud Logging | Cloud Trace      |
+--------------------------------------------------------------------------------------------------------------------------+
```

---

### 1. Cloud Run Services (Web-Services & APIs)

- **Charakteristik:** Request-driven. Der Container lauscht auf einem HTTP-Port (Standard: `8080`) und beantwortet eingehende HTTP/gRPC/WebSocket-Anfragen.
- **Lebenszyklus:** Langläufer oder zustandslos auf Abruf. Skaliert automatisch von 0 bis auf tausende Instanzen basierend auf eingehendem Request-Volumen (Concurrency bis zu 1000 Anfragen pro Container-Instanz).
- **Typische Use Cases:** REST/GraphQL APIs (wie unsere FastAPI-App), Webanwendungen, Webhook-Receiver, Microservices.

---

### 2. Cloud Run Jobs (Batch-Verarbeitung & Cronjobs)

- **Charakteristik:** Run-to-Completion. Ein Job lauscht auf **keinen HTTP-Port**, sondern führt ein Skript oder Programm aus und beendet sich nach getaner Arbeit (`exit 0`).
- **Lebenszyklus:** Wird manuell via `gcloud run jobs execute`, zeitgesteuert über den **Google Cloud Scheduler** (Cron-Syntax) oder ereignisbasiert gestartet.
- **Parallele Verarbeitung (Array-Tasks):** Ein Job kann in mehrere parallele Tasks aufgeteilt werden (`--tasks=N`), wobei jeder Task eine eigene Instanz-ID erhält (z. B. zur verteilten Datenverarbeitung von 1000 Dateien im Cloud Storage).
- **Laufzeit-Limit:** Bis zu **24 Stunden** Ausführungszeit pro Task (im Gegensatz zu max. 60 Minuten Request-Timeout bei Services).
- **Typische Use Cases:** Datenbank-Migrationen (z. B. Alembic / Liquibase vor einem Release), nächtliche ETL-Pipelines, Batch-Bild-/Videoverarbeitung, ML-Modell-Training/Evaluation.

```bash
# Beispiel: Einen Cloud Run Job erstellen und ausfuehren
gcloud run jobs create data-processor \
    --image=${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/processor:v1 \
    --tasks=5 \
    --max-retries=3 \
    --region=${REGION}

# Job manuell starten
gcloud run jobs execute data-processor --region=${REGION}
```

---

### 3. Cloud Run Functions (Event-Driven FaaS)

- **Charakteristik:** Function-as-a-Service (FaaS). Der moderne Nachfolger von Google Cloud Functions (2nd Gen) läuft technisch zu 100 % auf der Cloud Run Infrastruktur.
- **Code-First (kein Dockerfile nötig):** Du schreibst lediglich eine Python-Funktion (oder Node.js, Go, Java). Google Cloud Buildpacks erstellen daraus automatisch das optimierte Container-Image.
- **Event-Integration (Eventarc):** Direkte, deklarative Anbindung an hunderte Google Cloud Events (z. B. "Neues Objekt in Cloud Storage hochgeladen", "Neue Nachricht in Pub/Sub Thema", "Audit Log Eintrag").
- **Typische Use Cases:** Asynchrone Event-Handler (z. B. Thumbnail-Generierung bei Bild-Uploads), Webhooks, einfache Datenanreicherungen, Alerting-Automatisierungen.

```bash
# Beispiel: Eine Funktion direkt aus dem Quellcode bereitstellen
gcloud functions deploy process-storage-upload \
    --runtime=python311 \
    --trigger-event-filters="type=google.cloud.storage.object.v1.finalized" \
    --trigger-event-filters="bucket=my-upload-bucket" \
    --entry-point=on_file_uploaded \
    --region=${REGION}
```

---

### 4. Cloud Run Worker Pools (Dauerhafte Hintergrund-Verarbeitung & Queue Consumer)

- **Charakteristik:** Continuous Background Processing. Ein Worker Pool betreibt eine feste oder konfigurierbare Anzahl von Container-Instanzen, die **dauerhaft durchlaufen**, ohne auf eingehende HTTP-Requests zu warten.
- **Kein HTTP-Port / Kein Load Balancer:** Worker Pools besitzen weder eine öffentliche noch eine interne URL und binden keinen Netzwerk-Port.
- **Volle CPU-Zuteilung:** Die CPU steht den Containern kontinuierlich und ohne Throttling zur Verfügung (im Gegensatz zu Cloud Run Services, die im Standard die CPU drosseln, sobald kein Request aktiv verarbeitet wird).

#### Wann und warum verwendet man Worker Pools?

1. **Queue- & Message-Consumer (Pull-Modell):**
   - Hintergrund-Worker wie **Celery**, **RabbitMQ Consumer**, **Apache Kafka Consumer** oder **Google Cloud Pub/Sub Pull Subscriber**, die kontinuierlich eine Message-Queue nach neuen Aufgaben abfragen (*Polling*).
   - In normalen Cloud Run Services ist dieses Pattern problematisch, weil ohne eingehende HTTP-Requests die Instanz auf 0 herunterskaliert oder die CPU gedrosselt wird.

2. **Event-Streaming & CDC (Change Data Capture):**
   - Dauerhafter Empfang und Verarbeitung von Datenströmen (z. B. IoT-Telemetrie-Streams, Debezium Datenbank-CDC, WebSocket-Clients zu externen Börsendaten).

3. **Hintergrund-Daemons & System-Agenten:**
   - Kontinuierliches Polling von Drittanbieter-APIs, Synchronisations-Dienste oder Log-Forwarder.

4. **Warum nicht VMs (Compute Engine) oder Kubernetes (GKE)?**
   - **Vollständig Serverless:** Keine VM-Wartung, keine OS-Patches, kein Cluster-Management.
   - **Container-Lifecycle:** Google überwacht die Instanzen und startet abgestürzte Container automatisch neu.
   - **Einfache Bereitstellung:** Nahtlose Integration in Artifact Registry, IAM-Service Accounts, Secret Manager und Direct VPC Egress.

```bash
# Beispiel: Einen Worker Pool fuer Celery- oder Kafka-Consumer bereitstellen
gcloud run worker-pools deploy queue-worker \
    --image=${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/worker:v1 \
    --region=${REGION} \
    --service-account=${NAME}-cloudrun-sa@${PROJECT_ID}.iam.gserviceaccount.com \
    --set-env-vars="QUEUE_NAME=order-processing"
```

---

### Vergleichsübersicht aller vier Betriebsmodi

| Kriterium | Cloud Run Services | Cloud Run Jobs | Cloud Run Functions | Cloud Run Worker Pools |
| :--- | :--- | :--- | :--- | :--- |
| **Auslöser (Trigger)** | Eingehende HTTP/gRPC/WebSocket Anfragen | CLI, Cloud Scheduler, Workflows | HTTP oder GCP Events (Eventarc / PubSub) | Kontinuierlicher Dauerbetrieb (Daemon) |
| **Netzwerk-Port** | Zwingend erforderlich (z.B. Port 8080) | Kein HTTP-Port | HTTP-Port (automatisch verwaltet) | Kein HTTP-Port |
| **Lebenszyklus** | Request-driven / Scale-to-Zero | Run-to-Completion (Terminiert bei `exit 0`) | Request/Event-driven / Scale-to-Zero | Dauerläufer (Continuous / Long-running) |
| **Packaging** | Beliebiger Container (Dockerfile) | Beliebiger Container (Dockerfile) | Reiner Quellcode (oder Container) | Beliebiger Container (Dockerfile) |
| **Max. Laufzeit** | 60 Minuten pro Request | Bis zu 24 Stunden pro Task | 60 Minuten pro Aufruf | Unbegrenzt (Dauerbetrieb) |
| **Skalierung** | Automatisch nach Concurrency / CPU | Statisch definierte Task-Anzahl | Automatisch nach Event-Aufkommen | Konfigurierte Instanz-Anzahl |
| **Primärer Einsatzzweck** | Web-APIs, Frontends, Microservices | ETL, DB-Migrationen, Batch-Scripts | Asynchrone Event-Handler, Webhooks | Celery, Kafka/RabbitMQ/PubSub Consumer |
