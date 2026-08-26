# Aufgabe 5: Workload Identity Federation (WIF) & Infrastructure as Code (Terraform)

In dieser finalen Aufgabe lernst du moderne Best Practices für den sicheren Betrieb (Operations) und die Automatisierung von Cloud Run Services kennen:

1. **Workload Identity Federation (WIF):** Wie schlüssellose Authentifizierung (Keyless CI/CD) ohne unsichere Service Account Keys funktioniert.
2. **Infrastructure as Code (IaC) mit Terraform:** Wie das gesamte Setup aus den Aufgaben 0 bis 3 in einer deklarativen, produktionsreifen Terraform-Konfiguration zusammengeführt wird.
3. **Architektur-Entscheidungshilfe:** Wann Terraform auch für das kontinuierliche Application Deployment (Service Revisions / Image Tags) eingesetzt werden sollte und wann ein getrenntes CI/CD-Setup mit `gcloud run deploy` vorteilhafter ist.

---

## Getting Started

Du solltest dich im Verzeichnis `5-ops` befinden.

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

## Teil 1: Workload Identity Federation (WIF) - Keyless CI/CD

### Das Sicherheitsrisiko: Langlebige Service Account Keys (.json)

In traditionellen CI/CD-Pipelines (z. B. GitHub Actions, GitLab CI, Jenkins) wurde früher häufig eine Service Account Schlüsseldatei (`sa-key.json`) als verschlüsseltes Secret hinterlegt.

**Warum Service Account Keys vermieden werden sollten:**

- **Keine automatische Rotation:** Schlüssel bleiben oft über Jahre hinweg unverändert gültig.
- **Leak-Gefahr:** Ein versehentlicher Commit ins Git-Repository oder ein Logging im Build-Runner kompromittiert das gesamte Google Cloud Projekt.
- **Fehlende Nachvollziehbarkeit:** Wird ein Key kompromittiert, kann er von jedem beliebigen Ort der Welt aus missbraucht werden.
- **Google Best Practice:** *„Do not use service account keys in external CI/CD systems.“*

---

### Die moderne Loesung: Workload Identity Federation

Workload Identity Federation (WIF) ermöglicht es externen Systemen (wie GitHub Actions), sich **vollkommen schlüssellos** gegenüber Google Cloud zu authentifizieren.

```
+---------------------------------------------------------------------------------------------------+
|                                 Workload Identity Federation Flow                                 |
|                                                                                                   |
|  1. GitHub Actions Job                                                                            |
|     Fordert OIDC-Token von GitHub an (signiertes JWT mit Repo-Name, Branch, Actor)                |
|               |                                                                                   |
|               | (1) GitHub OIDC JWT                                                               |
|               v                                                                                   |
|  2. Google Security Token Service (STS)                                                           |
|     Validiert Signatur über GitHub OIDC Discovery & prüft hinterlegte Attribute                  |
|               |                                                                                   |
|               | (2) Kurzlebiges Google STS Token (Exchange)                                       |
|               v                                                                                   |
|  3. Service Account Impersonation                                                                 |
|     Tauscht STS Token gegen kurzlebiges Google Cloud OAuth2 Access Token (max. 1h Lifetime)       |
|               |                                                                                   |
|               | (3) Kurzlebiges Google Access Token                                               |
|               v                                                                                   |
|  4. Cloud Run / Artifact Registry API Aufruf                                                      |
|     Führt 'gcloud builds submit' oder 'gcloud run deploy' autorisiert aus                         |
+---------------------------------------------------------------------------------------------------+
```

#### Funktionsweise in 4 Schritten

1. **OIDC Token anfordern:** Der GitHub Actions Runner fordert beim Start vom internen GitHub OIDC Provider ein kurzlebiges, kryptografisch signiertes OpenID Connect (OIDC) JWT an. Dieses enthält Metadaten (*Claims*) wie `repository: "my-org/my-repo"`, `actor: "username"`, `ref: "refs/heads/main"`.
2. **Token Exchange bei Google STS:** GitHub sendet dieses Token an den Google Cloud Security Token Service (STS). Google prüft über GitHubs öffentliche JWKS-Schlüssel, ob das Token authentisch ist.
3. **Attribut-Prüfung im Workload Identity Pool:** Ein in Google Cloud konfigurierter **Workload Identity Pool & Provider** prüft, ob das Repository und der Branch für den Zugriff autorisiert sind (z. B. nur `attribute.repository == "my-org/cloud-run-workshop"`).
4. **Service Account Impersonation:** Google stellt ein kurzlebiges Google Access Token (Gültigkeit max. 60 Minuten) aus, mit dem der Runner den Deployment Service Account übernimmt.

---

### WIF Konfigurationsbeispiel (GitHub Actions)

In einem echten CI/CD-Szenario würde der Workload Identity Pool einmalig in GCP eingerichtet:

```bash
# 1. Workload Identity Pool erstellen
gcloud iam workload-identity-pools create "github-pool" \
    --location="global" \
    --display-name="GitHub Actions Pool"

# 2. OIDC Provider für GitHub hinzufügen
gcloud iam workload-identity-pools providers create-oidc "github-provider" \
    --location="global" \
    --workload-identity-pool="github-pool" \
    --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="google.subject=assertion.sub,attribute.actor=assertion.actor,attribute.repository=assertion.repository"

# 3. Service Account für das GitHub Repository berechtigen
gcloud iam service-accounts add-iam-policy-binding "${NAME}-cloudbuild-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/iam.workloadIdentityUser" \
    --member="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github-pool/attribute.repository/DEINE_ORGA/DEIN_REPO"
```

In deiner GitHub Actions Workflow-Datei (`.github/workflows/deploy.yml`) nutzt du dann die offizielle Google Action **ohne jegliche Passwoerter oder Keys**:

```yaml
name: Deploy to Cloud Run

on:
  push:
    branches: [ main ]

jobs:
  deploy:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      id-token: write  # Zwingend erforderlich für OIDC JWT Generierung

    steps:
      - name: Checkout Code
        uses: actions/checkout@v4

      - name: Authenticate to Google Cloud via WIF
        uses: google-github-actions/auth@v2
        with:
          workload_identity_provider: 'projects/PROJECT_NUMBER/locations/global/workloadIdentityPools/github-pool/providers/github-provider'
          service_account: 'cloudbuild-sa@PROJECT_ID.iam.gserviceaccount.com'

      - name: Set up Cloud SDK
        uses: google-github-actions/setup-gcloud@v2

      - name: Build and Deploy to Cloud Run
        run: |
          gcloud builds submit --tag europe-west3-docker.pkg.dev/${PROJECT_ID}/my-repo/app:${GITHUB_SHA} .
          gcloud run deploy my-service --image europe-west3-docker.pkg.dev/${PROJECT_ID}/my-repo/app:${GITHUB_SHA} --region europe-west3
```

---

## Teil 2: Das gesamte Workshop-Setup in Terraform (IaC)

Im Ordner `5-ops/terraform/` findest du eine vollständige **Terraform-Konfiguration**, die alle in den Aufgaben 0 bis 3 erarbeiteten Komponenten deklarativ zusammenfasst:

1. **Artifact Registry** (`google_artifact_registry_repository`) für Docker Container Images.
2. **Least-Privilege Service Accounts** (`google_service_account` & IAM Bindings) für Cloud Build und Cloud Run Runtime.
3. **Custom VPC & Subnetz** (`google_compute_network`, `google_compute_subnetwork`) für Direct VPC Egress.
4. **Cloud Storage Bucket & IAM Binding** (`google_storage_bucket`, `google_storage_bucket_iam_member`) für persistente Dateiablage.
5. **Cloud Run v2 Service** (`google_cloud_run_v2_service`) mit:
   - Gen2 Execution Environment
   - Direct VPC Egress (`vpc_access` mit `PRIVATE_RANGES_ONLY`)
   - Cloud Storage Volume Mount (`volume_mounts` auf `/mnt/storage` & GCS Volume Definition)
   - HTTP Startup Probe (`startup_probe` auf `/health` mit 2s Intervall und 10 Fehlversuchen)
   - Runtime Service Account Zuweisung
6. **IAM Invoker Zuweisung** (`google_cloud_run_v2_service_iam_member`) für öffentlichen Zugriff.

---

### Hands-On: Terraform ausführen

Wechsle in das Terraform-Verzeichnis:

```bash
cd terraform
```

#### 1. tfvars-Datei anlegen

Erstelle eine `terraform.tfvars`-Datei basierend auf dem Template (wir verwenden den Prefix `${NAME}-tf`, um Namenskonflikte mit den manuell erstellten Ressourcen aus vorherigen Aufgaben zu vermeiden):

```bash
cat <<EOF > terraform.tfvars
project_id      = "${PROJECT_ID}"
region          = "${REGION}"
name_prefix     = "${NAME}-tf"
container_image = "${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/networking:v1"
EOF
```

#### 2. Terraform initialisieren & ausführen

```bash
# Provider-Plugins herunterladen
terraform init

# Ausführungsplan prüfen
terraform plan

# Infrastruktur bereitstellen
terraform apply
```

Bestätige die Ausführung mit `yes`.

#### 3. Bereitstellung verifizieren

Nach erfolgreichem `terraform apply` gibt Terraform die Output-Werte aus:

```bash
# Service URL abfragen und testen
SERVICE_URL=$(terraform output -raw service_url)
echo "Terraform Service URL: $SERVICE_URL"

# Hauptendpunkt testen
curl -i "${SERVICE_URL}/"

# Storage-Mount testen
curl -i "${SERVICE_URL}/storage"
```

#### 4. Ressourcen wieder abbauen

Nach dem Testen kannst du den gesamten erstellten Stack mit einem einzigen Befehl wieder sauber entfernen:

```bash
terraform destroy
```

Bestätige die Löschung mit `yes`. Kehre anschließend ins Hauptverzeichnis zurück:

```bash
cd ..
```

---

## Teil 3: Architektur-Empfehlung: IaC vs. CI/CD für Service Deployments

Eine der wichtigsten architektonischen Fragestellungen in Cloud Run Projekten lautet:

> **„Soll Terraform nur die Grundinfrastruktur (VPC, SAs, Bucket, Registry) verwalten oder auch den laufenden Service-Code / das Image-Tag bei jedem Deployment aktualisieren?“**

Es gibt zwei etablierte Vorgehensweisen:

---

### Option A: Reines IaC / GitOps (Terraform verwaltet ALLES inkl. Image-Tags)

In diesem Modell wird der Cloud Run Service vollständig durch Terraform deklariert. Ein neues Deployment erfolgt, indem die CI/CD-Pipeline den neuen Image-Tag (z. B. `container_image = "repo:sha-12345"`) in einer Terraform-Variablendatei in Git committet und anschließend ein `terraform apply` ausgeführt wird.

#### Vorteile

- **100 % GitOps-Traceability:** Der exakte Zustand aller Produktiv-Services ist lückenlos im Git-Repository dokumentiert und versioniert.
- **Konsistente Rollbacks:** Ein `git revert` setzt nicht nur den Code/Image-Tag zurück, sondern auch alle gleichzeitig geänderten Umgebungsvariablen, Secrets, CPU/Memory-Limits und IAM-Rollen.
- **Drift Detection:** Manuelle Änderungen an Cloud Run in der GCP-Konsole werden beim nächsten `terraform plan` erkannt und automatisch überschrieben.

#### Nachteile

- **Langsamere Deployment-Pipelines:** `terraform plan` und `terraform apply` dauern in größeren Umgebungen deutlich länger als ein direkter API-Call.
- **State Locking & Concurrency:** Parallele Deployments von mehreren Feature-Branches oder Microservices können durch State-Locks blockiert werden.
- **Erweiterte Berechtigungen in CI/CD:** Der CI/CD-Runner benötigt weitreichende Terraform-Berechtigungen auf den Terraform State und das gesamte Projekt.

#### Wann verwenden?

- In **regulierten Branchen (Finance, Insurance, Healthcare)**, in denen jede Produktionsänderung zwingend einen genehmigten Git-Commit / Pull Request und einen vollständigen Audit-Trail erfordert.
- Bei **niedriger bis mittlerer Release-Frequenz** (z. B. 1–5 geplante Releases pro Tag/Woche).
- Wenn Infrastrukturänderungen (z. B. CPU, VPC, Secrets) und Applikationscode fast immer gemeinsam deployed werden.

---

### Option B: Hybrid-Modell (Terraform für Basis-Infrastruktur + gcloud/CI-CD für Application Deploy)

In diesem Modell verwaltet Terraform nur die langlebige Grundinfrastruktur:

- VPC-Netzwerke, Subnetze & Firewall-Regeln
- Service Accounts & IAM-Rollen
- Artifact Registry Repositories & Cloud Storage Buckets
- Cloud SQL Instanzen & Secrets im Secret Manager

Der Cloud Run Service wird entweder initial per Terraform angelegt (mit dem `lifecycle { ignore_changes = [template[0].containers[0].image] }` Block) oder das gesamte Application Deployment läuft unabhängig über die CI/CD-Pipeline mittels `gcloud run deploy` bzw. der GitHub Action `google-github-actions/deploy-cloudrun`.

#### Vorteile

- **Maximale Deployment-Geschwindigkeit:** Der Container wird gebaut und in wenigen Sekunden direkt per Cloud Run API aktualisiert (kein Terraform Overhead).
- **Keine State-Locking-Konflikte:** Entwicklerteams können dutzende Microservices parallel und unabhängig voneinander deployen.
- **Klare organisatorische Trennung:**
  - **Plattform-Team (SRE / DevOps):** Verwaltet VPCs, IAM, Buckets und Sicherheitsrichtlinien über Terraform.
  - **Entwickler-Teams:** Haben nur Rechte, Images zu bauen und ihre Cloud Run Revisions zu aktualisieren (`roles/run.developer`).
- **Autonome Feature-Branch / Preview-Environments:** Temporäre Preview-Services können in Pipelines on-the-fly erstellt und gelöscht werden, ohne den Terraform State zu belasten.

#### Nachteile

- Der aktuell laufende Image-Tag steht nicht im Git-Repository der Terraform-Konfiguration.

#### Wann verwenden?

- Bei **hoher Release-Frequenz (Continuous Delivery / Multiple Deploys per Day)**.
- In **Microservice-Architekturen** mit vielen autonomen Entwickler-Teams.
- Für Web-Apps, APIs und agile Entwicklungsumgebungen, bei denen schnelle Feedback-Schleifen im Vordergrund stehen.

---

### Entscheidungsmatrix auf einen Blick

| Kriterium | Option A: Reines IaC (Terraform verwaltet Image-Tag) | Option B: Hybrid-Modell (Terraform Basis + CI/CD Deploy) |
| :--- | :--- | :--- |
| **Deployment-Geschwindigkeit** | Mittel (Terraform Plan/Apply Overhead) | Extrem schnell (wenige Sekunden) |
| **Release-Frequenz** | Ideal für 1-5 Deploys pro Tag | Ideal für 10-100+ Deploys pro Tag |
| **GitOps-Audit-Trail** | Vollstaendig im Git versioniert | Versionierung im CI/CD Log und Cloud Run Revisions |
| **Team-Entkopplung** | Plattform- und App-Aenderungen im selben State | Strikte Trennung von Plattform- & App-Entwicklern |
| **State-Locking Risiko** | Erhoeht bei parallelen Pipelines | Keine Blockaden |
| **Empfehlung für...** | Compliance-, Banken- & Enterprise-Kernsysteme | Agile Web-Apps, APIs & Microservices (Google Standard) |
