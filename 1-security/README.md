# Aufgabe 1: Sicherheit & IAM in Cloud Run

In dieser Aufgabe geht es um die Absicherung von Google Cloud Run Services mit IAM und Identity-Aware Proxy (IAP) sowie um die Anwendung des Least-Privilege-Prinzips für Service Accounts.

In diesem Modul lernst du:

- Dedizierte Service Accounts für **Cloud Build** und **Cloud Run** nach dem **Least-Privilege-Prinzip** zu erstellen und zu berechtigen.
- Den in Aufgabe 0 gebauten Container mit dem dedizierten Runtime Service Account zu betreiben (`--service-account`).
- Den Service vor unauthentifiziertem Zugriff zu schützen (`--no-allow-unauthenticated`).
- Berechtigungen (`roles/run.invoker`) gezielt an deinen IAM-Nutzer-Account zu vergeben.
- Einen unauthentifizierten Aufruf via `curl` auszuführen, der abgewiesen wird (`401/403`).
- Einen authentifizierten Aufruf via `curl` mit Google Identity Token (`gcloud auth print-identity-token`) durchzuführen.
- Zu verstehen, warum ein direkter Browser-Aufruf fehlschlägt.
- **Identity-Aware Proxy (IAP)** direkt auf dem Cloud Run Service einzurichten, damit Nutzer sich im Browser per Google OAuth anmelden können.
- Wie **Binary Authorization** die Software-Lieferkette (Supply Chain) absichert.
- Wie **Threat Detection** (Security Command Center) Bedrohungen zur Container-Laufzeit erkennt.
- Nach erfolgreichem Testen den Cloud Run Service wieder sauber zu löschen.

---

## Getting Started

Du solltest dich im Verzeichnis `1-security` befinden.

### Umgebungsvariablen laden

Lade die Umgebungsvariablen aus der Root-`.env`-Datei:

```bash
set -a
source ../.env
set +a
```

Ermittle zusätzlich deine angemeldete Google Cloud User-E-Mail-Adresse und Projektnummer:

```bash
USER_EMAIL=$(gcloud config get-value account)
PROJECT_NUMBER=$(gcloud projects describe $PROJECT_ID --format 'value(projectNumber)')

echo "Project ID:     $PROJECT_ID"
echo "Project Number: $PROJECT_NUMBER"
echo "Region:         $REGION"
echo "Name Prefix:    $NAME"
echo "User Email:     $USER_EMAIL"
```

> **Hinweis:** In dieser Aufgabe wird kein neuer Container gebaut. Wir verwenden das in **Aufgabe 0** erstellte Image `${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/intro:v1` wieder.

---

## Aufgabe

### Schritt 1: Service Accounts erstellen (Least Privilege)

> **Warum dedizierte Service Accounts?**
> Standardmäßig greifen Google Cloud Dienste (Cloud Build und Cloud Run) auf Standard-Service-Accounts zurück, die in vielen Projekten mit weitreichenden Rollen wie `Editor` ausgestattet sind.
>
> **Sicherheitsrisiko:** Sollte ein Build-Skript bösartigen Code ausführen oder ein Container kompromittiert werden, hätte ein Angreifer über den Standard-Account weitreichende Zugriffe auf das gesamte Projekt!
>
> **Best Practice:** Wir trennen die Identitäten strikt:
>
> 1. **Cloud Build Service Account:** Erhält nur die Rechte, um Logs zu schreiben, Source-Code zwischenzuspeichern und Images in die Artifact Registry zu pushen. (Diesen richten wir hier bereits als Best Practice für zukünftige Builds ein).
> 2. **Cloud Run Runtime Service Account:** Erhält exakt **0 Rollen**, da die Anwendung nur HTTP-Requests beantwortet und keine Google Cloud APIs aufruft.

#### A. Cloud Build Service Account erstellen & berechtigen

1. Erstelle das Service Account für Cloud Build:

    ```bash
    gcloud iam service-accounts create ${NAME}-cloudbuild-sa \
        --description="Dedizierter Build Service Account fuer Cloud Build" \
        --display-name="${NAME}-cloudbuild-sa"
    ```

2. Weise dem Build Service Account die minimal erforderlichen Rollen zu:

    ```bash
    # 1. Logs in Cloud Logging schreiben
    gcloud projects add-iam-policy-binding $PROJECT_ID \
        --member="serviceAccount:${NAME}-cloudbuild-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
        --role="roles/logging.logWriter"

    # 2. Container Images in Artifact Registry schreiben
    gcloud projects add-iam-policy-binding $PROJECT_ID \
        --member="serviceAccount:${NAME}-cloudbuild-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
        --role="roles/artifactregistry.writer"

    # 3. Quellcode-Staging und Logs-Buckets in Cloud Storage verwalten
    gcloud projects add-iam-policy-binding $PROJECT_ID \
        --member="serviceAccount:${NAME}-cloudbuild-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
        --role="roles/storage.admin"
    ```

#### B. Cloud Run Runtime Service Account erstellen

Erstelle das Service Account für die Laufzeitumgebung von Cloud Run (keine Rollenzuweisung notwendig):

```bash
gcloud iam service-accounts create ${NAME}-cloudrun-sa \
    --description="Dedizierter Runtime Service Account fuer Cloud Run" \
    --display-name="${NAME}-cloudrun-sa"
```

---

### Schritt 2: Cloud Run Service mit Runtime Service Account & Authentifizierungspflicht deployen

> **Warum `--no-allow-unauthenticated`?**
> Cloud Run besitzt einen integrierten, hochskalierbaren API-Gateway/Reverse-Proxy vor deinen Containern.
>
> - Bei `--allow-unauthenticated` leitet Cloud Run jede öffentliche Anfrage direkt an deine Applikation weiter (Aufgabe 0).
> - Bei `--no-allow-unauthenticated` verlangt Cloud Run auf Infrastrukturebene ein gültiges Google-Identitäts-Token. Unberechtigte Anfragen werden sofort mit `401 Unauthorized` bzw. `403 Forbidden` abgewiesen, **bevor** sie deine Container-Instanz überhaupt erreichen. Das spart Kosten (keine Instanz muss hochskalieren) und erhöht die Sicherheit, da deine App keinen eigenen Authentifizierungs-Code benötigt.
> - Bei `--internal` kann der Container nur von internen APIs und Services innerhalb des Projektes angesprochen werden. Diese Einstellung ist äußerst praktisch für private Backend-Services, die miteinander kommunizieren sollen.

Wir verwenden das Container-Image aus Aufgabe 0 (`intro:v1`) und stellen es mit dem dedizierten Runtime Service Account sowie geschütztem Endpunkt bereit:

```bash
gcloud run deploy ${NAME}-security \
    --image ${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/intro:v1 \
    --region ${REGION} \
    --platform managed \
    --service-account ${NAME}-cloudrun-sa@${PROJECT_ID}.iam.gserviceaccount.com \
    --no-allow-unauthenticated
```

---

### Schritt 3: Invoker-Rolle für deinen Benutzer vergeben

> **Warum `roles/run.invoker`?**
> Die Rolle `roles/run.invoker` regelt auf Ressourcenebene, wer berechtigt ist, den HTTP-Endpunkt des Cloud Run Services aufzurufen.
> Ohne diese Zuweisung wird selbst dein persönlicher Google-Account abgewiesen, da standardmäßig niemand (außer Projekt-Owner/Editoren) den geschützten Endpunkt aufrufen darf.

Weise deinem Benutzer-Account die Aufrufer-Rolle zu:

```bash
gcloud run services add-iam-policy-binding ${NAME}-security \
    --region ${REGION} \
    --member="user:${USER_EMAIL}" \
    --role="roles/run.invoker"
```

---

### Schritt 4: Zugriff mit curl testen (Unauthentifiziert vs. Authentifiziert)

1. Ermittle die Service-URL:

    ```bash
    SERVICE_URL=$(gcloud run services describe ${NAME}-security --region ${REGION} --format 'value(status.url)')
    echo "Service URL: $SERVICE_URL"
    ```

2. **Unauthentifizierter Test** (wird abgewiesen):

    ```bash
    curl -i -X GET "${SERVICE_URL}/"
    ```

    Erwartetes Ergebnis: `HTTP 401 Unauthorized` oder `HTTP 403 Forbidden`. Der Request wird an der Google Cloud Edge abgewiesen.

3. **Authentifizierter Test mit Google Identity Token**:

    > **Warum `gcloud auth print-identity-token`?**
    > Google Cloud unterscheidet zwischen zwei Token-Arten:
    >
    > - **Access Tokens (`oauth2`):** Werden für Aufrufe von Google Cloud Management APIs (z. B. `compute.googleapis.com`) genutzt.
    > - **Identity Tokens (OIDC JWTs):** Bestätigen deine Identität gegenüber Services und Anwendungen (wie Cloud Run).
    >
    > Mit `gcloud auth print-identity-token` holt das CLI ein signiertes OpenID Connect (OIDC) Token für deinen Google-Account, das im `Authorization: Bearer`-Header übergeben wird. Cloud Run verifiziert die Signatur und die `run.invoker`-Berechtigung und lässt den Request passieren.

    Führe den authentifizierten Aufruf aus:

    ```bash
    curl -i -X GET "${SERVICE_URL}/" \
        -H "Authorization: Bearer $(gcloud auth print-identity-token)"
    ```

Erwartetes Ergebnis:

```http
HTTP/2 200 
content-type: application/json
...

{"message":"Hello, World!"}
```

---

### Schritt 5: Browser-Aufruf & Identity-Aware Proxy (IAP) einrichten

> **Warum scheitert der direkte Aufruf im Webbrowser?**
> Während die CLI oder Microservices problemlos einen `Authorization: Bearer <TOKEN>` Header mitsenden können, verhält sich ein Standard-Webbrowser anders: Er ruft die URL auf, ohne automatisch ein Google OIDC Identity Token im Header mitzugeben. Die Folge: Cloud Run blockiert den Browser mit `403 Forbidden`.
>
> **Die Lösung – Identity-Aware Proxy (IAP):**
> IAP schaltet sich als intelligenter Authentifizierungs-Proxy vor deinen Cloud Run Service:
>
> 1. Nicht-angemeldete Browser-Nutzer werden automatisch auf den Google OAuth Login-Screen umgeleitet.
> 2. Nach erfolgreichem Login prüft IAP, ob der Nutzer die Berechtigung `roles/iap.httpsResourceAccessor` besitzt.
> 3. IAP leitet die Anfrage anschließend mit seiner eigenen Identität (`gcp-sa-iap`) an Cloud Run weiter.

1. **Browser-Test:** Öffne die `$SERVICE_URL` in deinem Webbrowser.
   - **Ergebnis:** `403 Forbidden` (`Your client does not have permission to get URL / from this server`).

2. **IAP API aktivieren:**

    ```bash
    gcloud services enable iap.googleapis.com
    ```

3. **IAM Invoker Check deaktivieren & IAP für den Cloud Run Service aktivieren:**

    > Wenn IAP als Authentifizierungs-Layer vorgeschaltet wird, muss die parallele IAM-Zugriffsprüfung auf Cloud Run deaktiviert werden (`--no-invoker-iam-check`), damit der Browser-Zugriff nicht durch den doppelten IAM-Check bzw. fehlende OAuth-Client-Konfiguration blockiert wird.

    ```bash
    # IAP aktivieren
    gcloud run services update ${NAME}-security \
        --region ${REGION} \
        --iap \
        --no-invoker-iam-check
    ```

4. **IAP Service Agent autorisieren:**
   > **Warum braucht der IAP Service Agent `roles/run.invoker`?**
   > Da Cloud Run Anfragen nur noch mit IAM-Berechtigung akzeptiert, muss der interne Service Agent von IAP (`service-${PROJECT_NUMBER}@gcp-sa-iap.iam.gserviceaccount.com`) autorisiert werden, den Service im Namen des Nutzers aufzurufen.

    ```bash
    gcloud run services add-iam-policy-binding ${NAME}-security \
        --region ${REGION} \
        --member="serviceAccount:service-${PROJECT_NUMBER}@gcp-sa-iap.iam.gserviceaccount.com" \
        --role="roles/run.invoker"
    ```

5. **IAP-Zugriffsrechte für deinen Nutzer erteilen:**
   > **Warum `roles/iap.httpsResourceAccessor`?**
   > Diese Rolle bestimmt, welche Benutzer sich über den IAP-Login an der Webanwendung anmelden dürfen.

    ```bash
    gcloud iap web add-iam-policy-binding \
        --member="user:${USER_EMAIL}" \
        --role="roles/iap.httpsResourceAccessor" \
        --region ${REGION} \
        --resource-type=cloud-run \
        --service=${NAME}-security
    ```

6. **Erneuter Browser-Aufruf:**
   Öffne nun erneut die `$SERVICE_URL` im Browser.
   - Du wirst auf die Google Login-Seite weitergeleitet.
   - Nach der Authentifizierung leitet IAP dich direkt zur Anwendung weiter und du siehst:

    ```json
    {"message":"Hello, World!"}
    ```

---

### Schritt 6: Cloud Run Service löschen (Aufräumen)

Lösche den Cloud Run Service nach Abschluss der Übung, um unnötige Ressourcen zu vermeiden:

```bash
gcloud run services delete ${NAME}-security \
    --region ${REGION}
```

*(Das Image in der Artifact Registry und die erstellten Service Accounts können für spätere Aufgaben bestehen bleiben)*

---

## Weiterführende Sicherheitsfeatures

In Produktionsumgebungen reichen IAM-Absicherungen und Service Accounts oft nicht aus, um moderne Compliance- und Sicherheitsanforderungen (z. B. SLSA-Level, Zero-Trust-Architekturen) vollständig abzudecken. Im Folgenden lernst du zwei zentrale Google Cloud Sicherheitsmechanismen kennen:

---

### 1. Binary Authorization (Deploy-Time Security Gatekeeper)

#### Was ist Binary Authorization?

**Binary Authorization** ist ein softwarebasierter Gatekeeper für deine Software-Lieferkette (Supply Chain Security). Er stellt sicher, dass auf Cloud Run **ausschließlich verifizierte, signierte Container-Images** ausgeführt werden dürfen.

```
+----------------+      +--------------------+      +--------------------+      +---------------+
| Quellcode-Push | ---> | CI/CD Pipeline     | ---> | Signatur           | ---> | Cloud Run     |
| (z.B. Git)     |      | (Build, Test, Scan)|      | (Attestation)      |      | (Deployment)  |
+----------------+      +--------------------+      +--------------------+      +---------------+
                                                                                       ^
                                                                                       | Prüft Signatur vor
                                                                                       | dem Start
                                                                           +-----------------------+
                                                                           | Binary Authorization  |
                                                                           | Policy Enforcer       |
                                                                           +-----------------------+
```

#### Wie funktioniert es?

1. **Automatisches Container Scanning in Artifact Registry (Artifact Analysis):**
   - Wird die **Container Scanning API** (`containerscanning.googleapis.com` bzw. `containeranalysis.googleapis.com`) im Google Cloud Projekt aktiviert, scannt die Artifact Registry jedes neu hochgeladene Container-Image **automatisch direkt beim Push/Upload** auf bekannte Sicherheitslücken (CVEs in OS-Paketen und Programmiersprachen-Abhängigkeiten wie Python/pip, Node/npm, Java etc.).
   - **Continuous Vulnerability Scanning:** Neben dem Initial-Scan beim Upload führt Google fortlaufend automatisierte Rescans durch, sobald neue CVEs in der National Vulnerability Database (NVD) veröffentlicht werden.

2. **Attestors & Signaturen (Vulnerability-basierte Freigabe):**
   - Während oder nach der CI/CD-Pipeline (z. B. in Cloud Build) wird das Scan-Ergebnis aus der Artifact Registry ausgewertet.
   - Ein sogenannter **Attestor** signiert das Image kryptografisch mit einem PGP/PKIX-Schlüssel (*Attestation*), sofern definierte Qualitätskriterien erfüllt sind (z. B. *„Keine ungefixten Schwachstellen mit Severity CRITICAL oder HIGH“*).

3. **Policy Enforcement:** Eine zentral hinterlegte Binary-Authorization-Policy definiert Regeln wie:
   - *„Nur Images zulassen, die von der autorisierten Cloud Build Pipeline gebaut wurden.“*
   - *„Nur Images zulassen, für die ein gültiges Vulnerability-Attestation-Zertifikat nach dem Artifact-Registry-Scan vorliegt.“*

4. **Deployment-Prüfung:** Wird ein `gcloud run deploy --binary-authorization=default` ausgeführt, prüft die Google Cloud Plattform die digitale Signatur des Images. Fehlt die Signatur oder entspricht sie nicht der Policy (z. B. wegen gefundener kritischer Sicherheitslücken), wird das Deployment **sofort blockiert**.

5. **Breakglass-Notfallmodus:** Im Falle eines kritischen Notfalls (z. B. Notfall-Hotfix) erlaubt ein konfigurierbarer *Breakglass*-Modus autorisierten Personen, die Policy zu umgehen. Jede Nutzung von Breakglass wird manipulationssicher in den Cloud Audit Logs protokolliert.

```bash
# Beispiel: Container Scanning API fuer automatischen Scan beim Artifact Registry Push aktivieren
gcloud services enable containerscanning.googleapis.com containeranalysis.googleapis.com
```

---

### 2. Threat Detection (Runtime Security mit Security Command Center)

#### Was ist Threat Detection in Cloud Run?

Während Binary Authorization die Sicherheit **vor** dem Deployment prüft (*Deploy-Time*), überwacht **Threat Detection** das Verhalten des Containers **während der Ausführung** (*Runtime*).

In Google Cloud ist dies Teil des **Security Command Center (SCC)** mit der Komponente **Container Threat Detection**.

#### Was wird erkannt?

Google überwacht die Container-Laufzeitumgebung auf Hypervisor- und Kernel-Ebene (ohne dass du ressourcenhungrige Third-Party-Agenten im Container installieren musst). Typische Erkennungsmuster sind:

| Detektor-Kategorie | Erkannte Bedrohung | Warum ist das kritisch? |
| :--- | :--- | :--- |
| **Added Binary Executed** | Ein Binary wird ausgeführt, das nicht Teil des ursprünglichen Container-Images war. | Typisches Anzeichen für Remote Code Execution (RCE), bei der Angreifer Malware oder Exploit-Payloads zur Laufzeit nachladen. |
| **Credential Access** | Befehle wie `find` oder `grep` durchsuchen das Dateisystem nach GCP Service Account Keys oder privaten SSH/GPG-Schlüsseln (`FIND_GCP_CREDENTIALS`). | Angreifer versuchen nach einem Einbruch Zugangsdaten abzugreifen (*Privilege Escalation*). |
| **Defense Evasion** | Ausführung von Base64-kodierten Python- oder Shell-Skripten (`BASE64_ENCODED_PYTHON_SCRIPT_EXECUTED`). | Angreifer versuchen, ihre Schad-Befehle vor einfachen Log- und Prozessprüfungen zu verschleiern. |
| **Reverse Shells / C2** | Ausführung verdächtiger Netzwerk- oder Steganographie-Tools zur Kommunikation mit externen Command-and-Control-Servern. | Aufbau von persistenten Hintertüren und Vorbereitung von Datenabflüssen (*Data Exfiltration*). |

#### Reaktion auf Findings

Erkennt Container Threat Detection verdächtiges Verhalten, wird sofort ein **Security Finding** im Security Command Center generiert. Über **Cloud Functions** oder **Eventarc** können automatische Reaktionen (z. B. sofortiges Stoppen der Cloud Run Instanz oder Alerting im SIEM/SOC) ausgelöst werden.
