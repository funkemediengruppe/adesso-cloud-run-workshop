# Challenge 6: Event-getriebene Dokumenten-übersetzungspipeline

In dieser Abschluss-Challenge wendest du die wichtigsten Konzepte des Workshops in einer realen, mehrstufigen Enterprise-Architektur an.

Du baust eine vollständig serverlose, event-getriebene Verarbeitungspipeline, die beim Upload eines Dokuments automatisch anspringt, den Text analysiert, ihn sicher an einen internen Microservice weiterleitet, maschinell ins Englische übersetzt und das Ergebnis in einem Ziel-Bucket ablegt.

---

## Motivation & Business-Szenario

Viele Unternehmen stehen vor der Herausforderung, eingehende Dokumente (z. B. Rechnungen, Verträge, Kunden-Feedback) in verschiedenen Landessprachen automatisiert zu verarbeiten:

- **Event-getrieben:** Keine Polling-Kosten oder langlebigen Server; Ressourcen laufen nur, wenn tatsächlich ein Dokument hochgeladen wird.
- **Sicherheit & Zero-Trust:** Der übersetzungs- und Speicher-Microservice ist nicht oeffentlich erreichbar. Die Kommunikation zwischen den Komponenten erfolgt rein intern über Google IAM-Authentifizierung (OIDC Identity Tokens).
- **Loose Coupling:** Trennung zwischen Event-Handling (Cloud Run Function) und Fachlogik (Cloud Run Service).

---

## Architekturübersicht

```
+-------------------------------------------------------------------------------------------------------------------+
|                                                 Google Cloud                                                      |
|                                                                                                                   |
|  1. Upload                                                                                                        |
|  [ User / CLI ] --( gsutil cp )--> [ Input Cloud Storage Bucket ]                                                 |
|                                                  |                                                                |
|                                                  | (Eventarc GCS Finalize Event)                                  |
|                                                  v                                                                |
|                                    +---------------------------+                                                  |
|                                    |    Cloud Run Function     |                                                  |
|                                    |   (Document Parser)       |                                                  |
|                                    |   Identity: parser-sa     |                                                  |
|                                    +---------------------------+                                                  |
|                                                  |                                                                |
|                                                  | 2. Interne IAM-authentifizierte HTTP-Anfrage                   |
|                                                  |    - Header: 'Authorization: Bearer <OIDC_TOKEN>'              |
|                                                  |    - Target: Private Service URL                               |
|                                                  v                                                                |
|                                    +---------------------------+                                                  |
|                                    |     Cloud Run Service     |                                                  |
|                                    |   (Translation Service)   |                                                  |
|                                    |   - Ingress: Internal     |                                                  |
|                                    |   - No Unauthenticated    |                                                  |
|                                    |   Identity: translator-sa |                                                  |
|                                    +---------------------------+                                                  |
|                                        |                   |                                                      |
|         3. Text übersetzen            |                   | 4. Ergebnis speichern                                |
|         (Google Cloud Translation API) |                   |    (gs://${OUTPUT_BUCKET}/...)                       |
|                                        v                   v                                                      |
|                           [ Cloud Translation API ]    [ Output Cloud Storage Bucket ]                            |
+-------------------------------------------------------------------------------------------------------------------+
```

---

## Enthaltene Kernkonzepte aus den vorherigen Modulen

1. **Cloud Run Functions (Aufgabe 0):** Event-getriebene FaaS-Laufzeitumgebung mit Eventarc-Trigger auf Cloud Storage Events.
2. **Security & IAM (Aufgabe 1):**
   - Dedizierte Service Accounts nach dem Least-Privilege-Prinzip (`parser-sa`, `translator-sa`).
   - Absicherung des übersetzungsdienstes mit `--no-allow-unauthenticated`.
   - Programmatische Generierung und übergabe von Google OIDC Identity Tokens für Service-to-Service Aufrufe.
3. **Networking & Ingress (Aufgabe 2 & 4):**
   - Beschränkung der Erreichbarkeit des Translation Services auf internen Traffic (`--ingress internal` oder `internal-and-cloud-load-balancing`).
4. **Cloud Storage Integration (Aufgabe 3):**
   - Lesen von Input-Objekten und Schreiben übersetzter Dokumente in Google Cloud Storage.

---

## Aufgabenstellung

Setze die Pipeline Schritt für Schritt um. Du kannst den Code frei strukturieren oder dich an den folgenden Meilensteinen orientieren.

### Meilenstein 1: Vorbereitung & Storage Buckets

1. Aktiviere die benoetigten APIs:
   - `run.googleapis.com`
   - `cloudfunctions.googleapis.com`
   - `eventarc.googleapis.com`
   - `translate.googleapis.com`
   - `storage.googleapis.com`

2. Erstelle zwei Cloud Storage Buckets:
   - **Input-Bucket:** `${PROJECT_ID}-${NAME}-input-docs` (für hochgeladene Originaldokumente)
   - **Output-Bucket:** `${PROJECT_ID}-${NAME}-translated-docs` (für die übersetzten Dokumente)

3. Erstelle zwei dedizierte Service Accounts:
   - `${NAME}-parser-sa` (für die Cloud Run Function)
   - `${NAME}-translator-sa` (für den Cloud Run Service)

---

### Meilenstein 2: Translation Cloud Run Service (Backend)

Erstelle einen FastAPI-Service mit folgendem Verhalten:

1. **Funktionalität:**
   - Ein HTTP POST-Endpunkt `/translate`, der ein JSON-Payload erwartet:

     ```json
     {
       "filename": "beispiel.txt",
       "content": "Hallo Welt! Dies ist ein Testdokument."
     }
     ```

   - Der Service nutzt die **Google Cloud Translation API** (z. B. über die Bibliothek `google-cloud-translate`), um den Text ins Englische (`target_language_code="en"`) zu übersetzen.
   - Der übersetzte Text wird anschliessend in den Output-Bucket unter dem Namen `translated-<filename>` gespeichert.
   - Der Endpunkt antwortet mit HTTP 200 und dem übersetzungsstatus.

2. **Deployment-Anforderungen:**
   - **Service Account:** `${NAME}-translator-sa`
   - **Authentifizierung:** `--no-allow-unauthenticated` (kein anonymer Zugriff)
   - **Netzwerk-Ingress:** `--ingress internal-only` oder `--ingress internal-and-cloud-load-balancing` (nicht aus dem oeffentlichen Internet aufrufbar)
   - **IAM-Rollen für `translator-sa`:**
     - `roles/cloudtranslate.user` (um die Translation API aufzurufen)
     - `roles/storage.objectUser` auf dem Output-Bucket (um die Datei zu schreiben)
     - `roles/logging.logWriter` (für Cloud Logging)

---

### Meilenstein 3: Document Parser Cloud Run Function (Event-Trigger)

Erstelle eine Cloud Run Function (2nd Gen), die auf Cloud Storage Uploads reagiert:

1. **Funktionalität:**
   - Entry Point reagiert auf das Event `google.cloud.storage.object.v1.finalized` des Input-Buckets.
   - Liest das neu hochgeladene Textdokument aus dem Input-Bucket aus.
   - Erzeugt programmatisch ein **Google OIDC Identity Token** mit der Ziel-Audience der URL des Translation Services.
   - Sendet den gelesenen Text via HTTP POST an den Endpunkt `/translate` des Translation Services:

     ```text
     Header: Authorization: Bearer <ID_TOKEN>
     Body:   {"filename": "<DATEINAME>", "content": "<INHALT>"}
     ```

2. **Deployment-Anforderungen:**
   - **Laufzeit:** Python 3.11 oder 3.12 (`--runtime=python311`)
   - **Trigger:** Cloud Storage Finalize Event auf dem Input-Bucket
   - **Service Account:** `${NAME}-parser-sa`
   - **IAM-Rollen für `parser-sa`:**
     - `roles/storage.objectViewer` auf dem Input-Bucket (um das Originaldokument zu lesen)
     - `roles/eventarc.eventReceiver` (um Events zu empfangen)
     - `roles/run.invoker` auf dem Translation Service (um den internen Service aufzurufen)
     - `roles/logging.logWriter`

---

### Meilenstein 4: Service-to-Service IAM Autorisierung

Damit die Cloud Run Function den geschützten Translation Service aufrufen darf, musst du dem Service Account der Function explizit die Aufrufer-Rolle zuweisen:

```bash
gcloud run services add-iam-policy-binding ${NAME}-translator \
    --region ${REGION} \
    --member="serviceAccount:${NAME}-parser-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/run.invoker"
```

---

## Hilfestellungen & Code-Vorlagen

### 1. Service-to-Service OIDC Token in Python abrufen

In der Cloud Run Function kannst du die offizielle Google Auth Bibliothek nutzen, um automatisch ein signiertes OIDC Identity Token für den Ziel-Service zu beziehen:

```python
import urllib.request
import json
import google.auth.transport.requests
import google.oauth2.id_token

def call_internal_service(service_url: str, payload: dict):
    # 1. Google OIDC Identity Token für die Ziel-URL generieren
    auth_req = google.auth.transport.requests.Request()
    id_token = google.oauth2.id_token.fetch_id_token(auth_req, service_url)

    # 2. Authentifizierten HTTP POST Request senden
    req = urllib.request.Request(
        f"{service_url}/translate",
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {id_token}"
        }
    )
    with urllib.request.urlopen(req) as response:
        return json.loads(response.read().decode("utf-8"))
```

### 2. Google Cloud Translation API Aufruf (Python)

Im Translation Service kannst du die Bibliothek `google-cloud-translate` verwenden:

```python
from google.cloud import translate_v2 as translate

translate_client = translate.Client()

def translate_text(text: str, target_language: str = "en") -> str:
    result = translate_client.translate(text, target_language=target_language)
    return result["translatedText"]
```

### 3. Cloud Storage File Upload & Read

```python
from google.cloud import storage

storage_client = storage.Client()

def read_from_gcs(bucket_name: str, file_name: str) -> str:
    bucket = storage_client.bucket(bucket_name)
    blob = bucket.blob(file_name)
    return blob.download_as_text()

def write_to_gcs(bucket_name: str, file_name: str, content: str):
    bucket = storage_client.bucket(bucket_name)
    blob = bucket.blob(file_name)
    blob.upload_from_string(content, content_type="text/plain")
```

---

## Verifikation & Ende-zu-Ende Test

1. **Beispieldokument erstellen:**
   Erstelle lokal eine Textdatei mit deutschem Inhalt:

   ```bash
   echo "Google Cloud Run ermoeglicht das Ausführen von containerisierten Anwendungen in einer vollständig verwalteten Serverless-Umgebung." > nachricht.txt
   ```

2. **Dokument in den Input-Bucket hochladen:**

   ```bash
   gcloud storage cp nachricht.txt gs://${PROJECT_ID}-${NAME}-input-docs/
   ```

3. **Logs der Pipeline beobachten:**

   ```bash
   # Logs der Cloud Run Function prüfen
   gcloud beta functions logs read ${NAME}-parser --region=${REGION} --limit=20

   # Logs des Translation Services prüfen
   gcloud run services logs read ${NAME}-translator --region=${REGION} --limit=20
   ```

4. **übersetztes Ergebnis im Output-Bucket prüfen:**

   ```bash
   # Prüfen, ob die übersetzte Datei vorhanden ist
   gcloud storage ls gs://${PROJECT_ID}-${NAME}-translated-docs/

   # Inhalt der übersetzten Datei anzeigen
   gcloud storage cat gs://${PROJECT_ID}-${NAME}-translated-docs/translated-nachricht.txt
   ```

   Erwarteter Inhalt:

   ```text
   Google Cloud Run enables running containerized applications in a fully managed serverless environment.
   ```

---

## Aufräumen

Nach erfolgreichem Abschluss der Challenge kannst du alle erstellten Ressourcen loeschen:

```bash
# 1. Cloud Run Function loeschen
gcloud functions delete ${NAME}-parser --region=${REGION} --quiet

# 2. Cloud Run Service loeschen
gcloud run services delete ${NAME}-translator --region=${REGION} --quiet

# 3. Cloud Storage Buckets loeschen
gcloud storage rm -r gs://${PROJECT_ID}-${NAME}-input-docs
gcloud storage rm -r gs://${PROJECT_ID}-${NAME}-translated-docs

# 4. Service Accounts loeschen
gcloud iam service-accounts delete ${NAME}-parser-sa@${PROJECT_ID}.iam.gserviceaccount.com --quiet
gcloud iam service-accounts delete ${NAME}-translator-sa@${PROJECT_ID}.iam.gserviceaccount.com --quiet
```
