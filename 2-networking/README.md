# Aufgabe 2: Networking, Direct VPC Egress & Health Probes in Cloud Run

In dieser Aufgabe geht es um fortgeschrittenes Netzwerk-Management in Cloud Run: die direkte Integration in eine **Google Virtual Private Cloud (VPC)** via **Direct VPC Egress** sowie die Implementierung und Konfiguration von **HTTP Startup Probes** für zuverlässiges Container-Lifecycle-Management.

Diese Aufgabe baut auf den Service Accounts aus **Aufgabe 1** auf.

In diesem Modul lernst du:

- Ein eigenes **VPC-Netzwerk** und **Subnetz** in Google Cloud zu erstellen.
- Warum **Direct VPC Egress** der moderne Standard ist und veraltete **Serverless VPC Access Connectors** nicht mehr genutzt werden sollten.
- Einen **Healthcheck-Endpunkt** (`/health`) in FastAPI zu schreiben, der auf eine simulierte Initialisierungsverzögerung reagiert.
- Das neue Image mit dem in Aufgabe 1 erstellten **Cloud Build Service Account** zu bauen.
- Den Cloud Run Service mit **Direct VPC Egress** (`--network`, `--subnet`, `--vpc-egress`) und einer **HTTP Startup Probe** (`--startup-probe`) bereitzustellen.
- Zu verstehen, wie Startup Probes verhindern, dass unfertige Container-Instanzen Nutzer-Traffic erhalten.
- Wie **Cloud Service Mesh** komplexe Microservice-Architekturen absichert und steuert.

---

## Getting Started

Du solltest dich im Verzeichnis `2-networking` befinden.

### 1. Umgebungsvariablen laden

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

### 2. Abhängigkeiten installieren

```bash
uv sync
```

---

## Aufgabe

### Schritt 1: Healthcheck-Endpunkt in FastAPI implementieren (TODO lösen)

In realen Produktionsanwendungen benötigt ein Container beim Starten oft einige Sekunden, um Datenbank-Verbindungspools aufzubauen, Caches vorzuwärmen oder ML-Modelle in den Arbeitsspeicher zu laden.

In `main.py` findest du eine simulierte Startverzögerung von 5 Sekunden (`simulate_startup_delay()`), die im Hintergrund eine globale Variable `is_ready` nach 5 Sekunden auf `True` setzt.

Öffne `main.py` und implementiere den Endpunkt unter der Sektion **TODO**. (Wenn du nichtmehr weiter weißt, siehe die Lösung im `solution` branch)

#### Lokaler Test (optional)

Du kannst dein Verhalten lokal testen. (Vermutlich solltest du den startup delay auf 15s verlängern):

```bash
uv run python main.py
```

In einem zweiten Terminal innerhalb der ersten x Sekunden:

```bash
watch -n 2 curl -i http://localhost:8080/health
# Antwort: HTTP 503 Service Unavailable

# Nach x Sekunden:
# Antwort: HTTP 200 OK {"status": "healthy", "ready": true}
```

---

### Schritt 2: VPC-Netzwerk & Subnetz erstellen (Direct VPC Egress)

> ### Hintergrund: Direct VPC Egress vs. Serverless VPC Access Connector
>
> Früher benötigte Cloud Run sogenannte **Serverless VPC Access Connectors**, um auf private Ressourcen (z. B. Cloud SQL mit privater IP, Memorystore Redis, Compute Engine VMs) in einem VPC zuzugreifen.
>
> **Warum Serverless VPC Connectors vermieden werden sollten:**
>
> - **Hohe Grundkosten:** Erfordert mindestens 2 bis 3 durchgehend laufende `e2-micro` oder `f1-micro` VM-Instanzen (~15–25 €/Monat), selbst wenn gar kein Traffic fließt.
> - **Latenz & Flaschenhals:** Jeder Request muss über die Connector-VMs geleitet werden. Bei Lastspitzen können die VMs überlasten.
> - **Langsame Skalierung:** Die Connector-VMs skalieren deutlich langsamer als die Cloud Run Container selbst.
>
> **Der moderne Weg: Direct VPC Egress:**
>
> - **Keine Vermittler-VMs:** Cloud Run Instanzen erhalten virtuelle Netzwerkkarten direkt im Subnetz deines VPCs.
> - **0 € Grundkosten:** Es fallen keine Kosten für ungenutzte Connector-VMs an.
> - **Höchste Performance & Skalierbarkeit:** Bis zu 10 Gbps Durchsatz pro Instanz und minimale Latenz.

1. Erstelle ein benutzerdefiniertes VPC-Netzwerk:

```bash
gcloud compute networks create ${NAME}-vpc \
    --subnet-mode=custom \
    --description="VPC fuer Cloud Run Workshop"
```

1. Erstelle ein Subnetz für deine Cloud Run Instanzen:

```bash
gcloud compute networks subnets create ${NAME}-subnet \
    --network=${NAME}-vpc \
    --region=${REGION} \
    --range=10.0.0.0/24 \
    --description="Cloud Run Direct VPC Subnet"
```

---

### Schritt 3: Container Image mit dem Cloud Build Service Account bauen

Nutze den in Aufgabe 1 eingerichteten Cloud Build Service Account (`${NAME}-cloudbuild-sa`), um das neue Container-Image nach dem Least-Privilege-Prinzip zu bauen:

```bash
gcloud builds submit \
    --region=${REGION} \
    --service-account="projects/${PROJECT_ID}/serviceAccounts/${NAME}-cloudbuild-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --default-buckets-behavior=regional-user-owned-bucket \
    --tag ${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/networking:v1 .
```

---

### Schritt 4: Cloud Run Service mit Direct VPC Egress & Startup Probe deployen

Wir stellen den Service bereit und konfigurieren:

1. Den Runtime Service Account aus Aufgabe 1 (`--service-account`).
2. Die direkte VPC-Anbindung (`--network`, `--subnet`, `--vpc-egress`).
3. Die HTTP Startup Probe (`--startup-probe`).

```bash
gcloud run deploy ${NAME}-networking \
    --image ${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/networking:v1 \
    --region ${REGION} \
    --platform managed \
    --service-account ${NAME}-cloudrun-sa@${PROJECT_ID}.iam.gserviceaccount.com \
    --network ${NAME}-vpc \
    --subnet ${NAME}-subnet \
    --vpc-egress private-ranges-only \
    --startup-probe httpGet.path=/health,initialDelaySeconds=0,periodSeconds=2,failureThreshold=10,timeoutSeconds=1 \
    --allow-unauthenticated
```

> **Erläuterung der Parameter:**
>
> - `--network` & `--subnet`: Verbindet den Container direkt per Direct VPC Egress mit deinem Subnetz.
> - `--vpc-egress private-ranges-only`: Leitet Traffic zu privaten IP-Bereichen (RFC 1918) über das VPC; öffentlicher Internet-Traffic geht direkt über die Google Edge. (Mit `all-traffic` würde sämtlicher ausgehender Datenverkehr über das VPC und ein Cloud NAT geroutet). Das sollte nur konfiguriert werden bei passender Netzwerkkonfiguration oder wenn kein öffentlicher Zugang notwendig und gewünscht ist.
> - `--startup-probe`:
>   - `httpGet.path=/health`: Der Pfad, den Cloud Run intern aufruft.
>   - `initialDelaySeconds=0`: Startet die Probes unmittelbar nach Container-Start.
>   - `periodSeconds=2`: Wiederholt die Probe alle 2 Sekunden.
>   - `failureThreshold=10`: Bis zu 10 Fehlversuche (10 × 2s = 20s Karenzzeit für den 5s Startup), bevor der Container als fehlerhaft neu gestartet wird.

---

### Schritt 5: Service testen & Startup-Verhalten verifizieren

1. Ermittle die Service-URL:

```bash
SERVICE_URL=$(gcloud run services describe ${NAME}-networking --region ${REGION} --format 'value(status.url)')
echo "Service URL: $SERVICE_URL"
```

1. Führe einen Request auf den Hauptendpunkt `/` aus:

```bash
curl -i -X GET "${SERVICE_URL}/"
```

Erwartetes Ergebnis:

```http
HTTP/2 200 
content-type: application/json
...

{"message":"Hello from Cloud Run with Direct VPC Egress & Startup Probes!","ready":true}
```

> **Erkenntnis:** Obwohl die Anwendung nach dem Container-Start 5 Sekunden für die Initialisierung benötigt, erhältst du niemals einen `503 Service Unavailable` oder Fehler auf `/`. Cloud Run wartet dank der Startup Probe, bis `/health` mit `200 OK` antwortet, bevor die Instanz in den Load-Balancer eingehängt wird!

1. Überprüfe die VPC-Konfiguration deines Services:

```bash
gcloud run services describe ${NAME}-networking \
    --region ${REGION} \
    --format="yaml(spec.template.metadata.annotations, spec.template.spec.containers[0].startupProbe)"
```

---

### Schritt 6: Aufräumen

1. Cloud Run Service löschen:

```bash
gcloud run services delete ${NAME}-networking \
    --region ${REGION}
```

2. **Hinweis zum Löschen von Subnetz & VPC:**
> **Wichtig:** Bei **Direct VPC Egress** reserviert Cloud Run interne IP-Adressblöcke (`serverless-ipv4-...`) im Subnetz. Nach dem Löschen des Services behält Cloud Run diese IP-Reservierung für eine gewisse Haltezeit (ca. 20 Minuten bis 1–2 Stunden) vor, bevor sie im Hintergrund vollständig freigegeben wird.
>
> Ein sofortiges Löschen des Subnetzes schlägt daher mit `... already being used by addresses/serverless-ipv4-...` fehl. Da für leere VPCs und Subnetze **keine Kosten** anfallen, können diese einfach bestehen bleiben oder nach dem Workshop gelöscht werden:

```bash
# Kann erst nach Ablauf der IP-Haltezeit (oder am Ende des Workshops) gelöscht werden:
gcloud compute networks subnets delete ${NAME}-subnet --region=${REGION} --quiet
gcloud compute networks delete ${NAME}-vpc --quiet
```

---

## Weiterführende Netzwerkkonzepte

### Cloud Service Mesh

In wachsenden Microservice-Landschaften (verteilt über Cloud Run, Google Kubernetes Engine (GKE) und Compute Engine VMs) reicht einfaches IP-Routing oft nicht mehr aus. Hier kommt **Cloud Service Mesh** (Googles vollständig verwaltetes Service Mesh auf Basis von Envoy und Istio-APIs) ins Spiel.

```
+-------------------------------------------------------------------------+
|                        Google Cloud Service Mesh                        |
|                                                                         |
|   +-----------------------+              +--------------------------+   |
|   |   Cloud Run Service   |  == mTLS ==> |      GKE Pod / VM        |   |
|   |  (Envoy Sidecar /     |   (AuthZ /   |    (Envoy Sidecar /      |   |
|   |   Proxyless gRPC)     |   Telemetry) |     Proxyless gRPC)      |   |
|   +-----------------------+              +--------------------------+   |
|               ^                                      ^                  |
|               |              Control Plane           |                  |
|               +----------- (Google Managed) ---------+                  |
+-------------------------------------------------------------------------+
```

#### Was löst Cloud Service Mesh?

1. **Zero-Trust Service-to-Service Security (mTLS):**
   - Jeder Dienst erhält eine kryptografische Workload-Identität (SPIFFE).
   - Der gesamte Datenverkehr zwischen Services wird automatisch beidseitig TLS-verschlüsselt und authentifiziert (Mutual TLS), ohne dass Entwickler TLS-Zertifikate im Anwendungscode verwalten müssen.

2. **Erweitertes Traffic Routing & Deployment-Strategien:**
   - **Traffic Splitting / Canary Deployments:** Leite z. B. 95 % des Traffics auf `v1` und 5 % auf `v2`.
   - **Fault Injection & Chaos Testing:** Simuliere künstliche Delays oder HTTP 500 Fehler, um die Ausfallsicherheit von abhängigen Services zu testen.
   - **Circuit Breaking & Outlier Detection:** Trenne instabile Service-Instanzen automatisch ab, bevor kaskadierende Ausfälle entstehen.

3. **Einheitliche Observability & Telemetrie:**
   - Automatische Erfassung von "Golden Signals" (Latenz, Fehlerrate, Request-Volumen, Sättigung).
   - Ende-zu-Ende **Distributed Tracing** (z. B. via Cloud Trace) über Service-Grenzen hinweg.

4. **Service Discovery über Plattformgrenzen hinweg:**
   - Ein Cloud Run Service kann einen internen Service im GKE-Cluster oder auf einer VM direkt über standardisierte DNS-Namen (z. B. `orders.myservice.internal`) ansprechen, unabhängig vom physischen Hosting-Ort.
