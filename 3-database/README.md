# Aufgabe 3: Cloud SQL (Theorie) & Cloud Storage Volume Mounts in Cloud Run

In dieser Aufgabe lernst du zwei zentrale Speicher- und Datenbankkonzepte in Google Cloud Run kennen:

1. **Cloud SQL Integration:** Die Architektur und Best Practices für sichere, private Datenbankverbindungen.
2. **Cloud Storage Volume Mounts:** Die Bereitstellung und Einbindung von Object Storage als POSIX-Dateisystem direkt im Container

Diese Aufgabe baut auf den in **Aufgabe 1** erstellten Service Accounts und dem in **Aufgabe 2** gebauten Image `networking:v1` auf.

---

## Getting Started

Du solltest dich im Verzeichnis `3-database` befinden.

### Umgebungsvariablen laden

Lade die Umgebungsvariablen aus der Root-`.env`-Datei:

```bash
set -a
source ../.env
set +a
```

Überprüfe die Variablen:

```bash
echo "Project ID:  $PROJECT_ID"
echo "Region:      $REGION"
echo "Name Prefix: $NAME"
```

---

## Teil 1: Cloud SQL Integration mit Cloud Run (Theorie & Best Practices)

In produktiven Architekturen betreibt man relationale Datenbanken (PostgreSQL, MySQL, SQL Server) auf **Google Cloud SQL**. Um Cloud Run sicher und hochperformant mit Cloud SQL zu verbinden, folgt man diesen vier Kernschritten:

```
+---------------------------------------------------------------------------------+
|                                Google Cloud                                     |
|                                                                                 |
|   +------------------------------------+                                        |
|   |         Cloud Run Service          |                                        |
|   |                                    |                                        |
|   |  +------------------------------+  |         Direct VPC Egress              |
|   |  |        App-Container         |  |       (Private IP / mTLS)              |
|   |  |   (Cloud SQL Auth Proxy /    |  | =============================+         |
|   |  |    Cloud SQL Connector)      |  |                              |         |
|   |  +------------------------------+  |                              |         |
|   |   Identity: ${NAME}-cloudrun-sa    |                              |         |
|   +------------------------------------+                              |         |
|                                                                       v         |
|                                                        +--------------------+   |
|                                                        |     Cloud SQL      |   |
|                                                        |     (PostgreSQL/   |   |
|                                                        |      MySQL)        |   |
|                                                        |  Private IP Only   |   |
|                                                        +--------------------+   |
+---------------------------------------------------------------------------------+
```

### 1. Private IP & VPC-Anbindung (Private Services Access)

- **Keine öffentliche IP:** Eine Produktionsdatenbank sollte keine öffentliche IP-Adresse besitzen, um Angriffsvektoren aus dem Internet auszuschließen.
- **Private Services Access (PSA):** Cloud SQL läuft in einem von Google verwalteten Service-Producer-Netzwerk. Über ein internes VPC-Peering (Service Networking) wird dieses Netzwerk mit deinem eigenen VPC (aus Aufgabe 2) verbunden.
- **Direct VPC Egress:** Dein Cloud Run Service nutzt Direct VPC Egress (`--network`, `--subnet`), um die private IP der Cloud SQL Instanz direkt und mit minimaler Latenz zu erreichen.

### 2. Verschlüsselung & Cloud SQL Auth Proxy

- **Automatische mTLS-Verschlüsselung:** Der Datenverkehr zwischen Cloud Run und Cloud SQL muss verschlüsselt werden.
- **Integrierter Proxy in Cloud Run:** Cloud Run verfügt über einen integrierten Cloud SQL Auth Proxy. Über das Deployment-Flag `--add-cloudsql-instances=PROJECT_ID:REGION:INSTANCE_NAME` stellt Cloud Run automatisch einen lokalen Unix Domain Socket (`/cloudsql/PROJECT_ID:REGION:INSTANCE_NAME`) bereit. Die Anwendung verbindet sich einfach mit diesem Socket; der Proxy kümmert sich transparent um Zertifikatsrotation und mTLS.
- **Cloud SQL Python Connector:** Für moderne Python-Anwendungen empfiehlt sich alternativ die Bibliothek `cloud-sql-python-connector` (zusammen mit SQLAlchemy/asyncpg), die den Verbindungsaufbau und IAM-Token-Refresh nativ im Anwendungscode durchführt.

### 3. IAM-Berechtigungen (Least Privilege)

Der Cloud Run Runtime Service Account (`${NAME}-cloudrun-sa`) benötigt die IAM-Rolle **`roles/cloudsql.client`**, um sich beim Cloud SQL Admin API für den Verbindungsaufbau zu autorisieren:

```bash
# Beispiel: IAM-Rolle fuer Cloud SQL Zugriff vergeben
gcloud projects add-iam-policy-binding $PROJECT_ID \
    --member="serviceAccount:${NAME}-cloudrun-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/cloudsql.client"
```

### 4. IAM Database Authentication (Passwortlos)

Statt Datenbank-Passwörter in Umgebungsvariablen oder dem Secret Manager zu hinterlegen, unterstützt Cloud SQL **IAM Database Authentication**:

- Der Service Account selbst wird als Datenbankbenutzer angelegt (z. B. `my-sa@project.iam`).
- Bei jedem Verbindungsaufbau generiert die Client-Bibliothek kurzlebige OAuth2-Zugriffstoken.
- Passwörter müssen weder rotiert noch sicher gespeichert werden – kompromittierte Passwörter gehören der Vergangenheit an.

---

## Teil 2: Cloud Storage Bucket anlegen & als Volume mounten (Hands-On)

Cloud Run ermöglicht es, **Google Cloud Storage (GCS) Buckets** direkt als lokales Dateisystem-Verzeichnis (z. B. `/mnt/storage`) in den Container einzubinden (Volume Mount via Cloud Storage FUSE).

---

### Trade-offs eines Cloud Storage Mounts

Bevor du ein Cloud Storage Volume mountest, solltest du die Vor- und Nachteile verstehen:

| Kriterium | Cloud Storage Volume Mount (FUSE) | Natives Cloud Storage SDK (`google-cloud-storage`) |
| :--- | :--- | :--- |
| **Code-Aufwand** | Kein Code nötig. Zugriff über normale Datei-Pfade (`open()`, `read()`, `write()`). | Erfordert SDK-Code und API-Aufrufe (`storage.Client()`). |
| **Legacy-Kompatibilität** | Ideal für existierende Binaries, ML-Tools oder Bibliotheken, die nur Dateipfade akzeptieren. | Kann nicht direkt von Tools genutzt werden, die Dateipfade erwarten. |
| **POSIX-Treue** | **Kein echtes POSIX-Dateisystem:** Kein In-Place-Append, kein echtes File-Locking, Verzeichnis-Umbenennungen sind ineffizient. | Nativer Zugriff auf Objekte und Metadaten. |
| **Latenz & Performance** | Höhere Latenz, da jeder Datei-I/O-Aufruf über das FUSE-Modul in HTTP-Requests übersetzt wird. | Sehr performant mit asynchronem Streaming, Chunking und Parallelität. |
| **Kosten** | Viele kleine Dateioperationen (z. B. `ls`, `stat`) erzeugen viele API-Calls. | Gezielte, optimierte API-Aufrufe minimieren die Kosten. |

#### Wann sollte man einen Mount verwenden?

- Wenn du **existierende Software oder Third-Party-Tools** nutzt, die zwingend ein Dateisystem erwarten (z. B. Modell-Inferenz in TensorFlow/PyTorch, Bildverarbeitung mit CLI-Tools, statische Web-Assets).
- Für **Read-Heavy Workloads**, bei denen Dateien beim Start einmalig gelesen werden (z.B. Modellgewichte, Mediadateien)

#### Wann sollte man ihn NICHT verwenden?

- Für **hochfrequente Schreiboperationen** oder Append-Operationen (z. B. Logging).
- Wenn mehrere Instanzen **gleichzeitig dieselbe Datei manipulieren** (GCS bietet kein POSIX File-Locking).
- Für **neue Cloud-Native Anwendungen**: Verwende hier immer das offizielle `google-cloud-storage` SDK!

---

### Schritt 1: Cloud Storage Bucket erstellen

Definiere einen eindeutigen Bucket-Namen und erstelle den Bucket:

```bash
BUCKET_NAME="${PROJECT_ID}-${NAME}-storage"

gcloud storage buckets create gs://${BUCKET_NAME} \
    --location=${REGION} \
    --uniform-bucket-level-access
```

---

### Schritt 2: IAM-Berechtigungen für den Runtime Service Account vergeben

Damit der Cloud Run Container Dateien im gemounteten Bucket lesen und schreiben darf, weisen wir unserem Runtime Service Account (`${NAME}-cloudrun-sa`) die Rolle **`roles/storage.objectUser`** auf dem Bucket zu:

```bash
gcloud storage buckets add-iam-policy-binding gs://${BUCKET_NAME} \
    --member="serviceAccount:${NAME}-cloudrun-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/storage.objectUser"
```

> **Warum `roles/storage.objectUser`?**
> Nach dem Least-Privilege-Prinzip erhält der Service Account nur Rechte zum Lesen und Schreiben von Objekten in diesem spezifischen Bucket, aber keine administrativen Rechte zur Änderung von Bucket-Einstellungen oder zum Löschen des gesamten Buckets.

---

### Schritt 3: Cloud Run Service mit gemountetem Bucket deployen

Wir deployen das Container-Image `networking:v1` (aus Aufgabe 2) und binden den Bucket über die Flags `--add-volume` und `--add-volume-mount` am Pfad `/mnt/storage` ein:

```bash
gcloud run deploy ${NAME}-storage \
    --image ${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/networking:v1 \
    --region ${REGION} \
    --platform managed \
    --service-account ${NAME}-cloudrun-sa@${PROJECT_ID}.iam.gserviceaccount.com \
    --add-volume name=storage-volume,type=cloud-storage,bucket=${BUCKET_NAME},readonly=false \
    --add-volume-mount volume=storage-volume,mount-path=/mnt/storage \
    --startup-probe httpGet.path=/health,initialDelaySeconds=0,periodSeconds=2,failureThreshold=10,timeoutSeconds=1 \
    --allow-unauthenticated
```

> **Erläuterung der Volume-Flags:**
>
> - `--add-volume`: Definiert das Volume (`name=storage-volume`), den Typ (`type=cloud-storage`), den Bucket (`bucket=${BUCKET_NAME}`) sowie Schreib-/Leserechte (`readonly=false`).
> - `--add-volume-mount`: Hängt das definierte Volume am angegebenen Container-Pfad (`volume=storage-volume,mount-path=/mnt/storage`) ein.
> - **Hinweis zur Startup Probe:** Achte darauf, dass der Pfad (`/healthz` bzw. `/health`) mit deinem in Aufgabe 2 implementierten Endpunkt übereinstimmt.

---

### Schritt 4: Begrüßungsdatei im gemounteten Bucket überprüfen

Der in `2-networking/main.py` definierte Service führt beim Starten automatisch die Funktion `write_greeting_to_storage()` aus. Da der Bucket nun erfolgreich unter `/mnt/storage` gemountet ist, wurde die Datei `greeting.txt` direkt in deinen Cloud Storage Bucket geschrieben!

1. **Test über den HTTP-Endpunkt des Cloud Run Services:**

Ermittle die Service-URL und frage den Endpunkt `/storage` ab:

```bash
SERVICE_URL=$(gcloud run services describe ${NAME}-storage --region ${REGION} --format 'value(status.url)')
echo "Service URL: $SERVICE_URL"

curl -i -X GET "${SERVICE_URL}/storage"
```

Erwartete Antwort:

```http
HTTP/2 200 
content-type: application/json
...

{
  "status": "mounted",
  "mount_path": "/mnt/storage",
  "file": "/mnt/storage/greeting.txt",
  "content": "Herzliche Gruesse aus Cloud Run!\nDer Cloud Storage Volume Mount funktioniert einwandfrei.\n..."
}
```

1. **Verifikation direkt in Google Cloud Storage via CLI:**

Prüfe mit dem `gcloud storage` CLI, ob die Datei tatsächlich im Bucket abgelegt wurde:

```bash
# Bucket-Inhalt auflisten
gcloud storage ls gs://${BUCKET_NAME}/

# Dateiinhalt direkt aus dem Bucket ausgeben
gcloud storage cat gs://${BUCKET_NAME}/greeting.txt
```

---

### Schritt 5: Aufräumen

Lösche den Cloud Run Service und den Bucket nach Abschluss der Übung:

```bash
# 1. Cloud Run Service löschen
gcloud run services delete ${NAME}-storage \
    --region ${REGION} --quiet

# 2. Bucket samt Inhalt löschen
gcloud storage rm -r gs://${BUCKET_NAME}
```
