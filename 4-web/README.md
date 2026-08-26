# Aufgabe 4: Application Load Balancing, Custom Domains, IAM Custom Audiences & Web Security

In dieser Aufgabe lernst du, wie du Cloud Run Services über einen **Google Cloud External Application Load Balancer** global bereitstellst, durch **Ingress-Policies** absicherst, **Custom Domains & DNS** konfigurierst und **IAM-Zugriffskontrollen mit Custom Audiences** implementierst. Zudem werfen wir einen Blick auf **Cloud Armor (WAF)** und **Cloud CDN**.

Diese Aufgabe baut auf den bisherigen Modulen auf.

---

## Lernziele

In diesem Modul lernst du:

- Einen globalen **External Application Load Balancer (HTTP/S)** mit einer **Serverless Network Endpoint Group (Serverless NEG)** für Cloud Run einzurichten.
- Den Cloud Run Service so abzusichern, dass er **ausschließlich** über den Load Balancer erreichbar ist (`--ingress internal-and-cloud-load-balancing`).
- Zu verstehen, wie **Custom Domains, DNS-Records (A-Records)** und **Google-managed SSL-Zertifikate** eingerichtet werden.
- Wie **IAM Access Control mit Custom Audiences** funktioniert, damit geschützte Endpunkte auch hinter Custom Domains / Load Balancern per OIDC JWT authentifiziert werden können.
- Wie **Cloud Armor** (DDoS-Schutz, WAF) und **Cloud CDN** (Edge Caching) auf Load-Balancer-Ebene greifen.
- Den Load Balancer und alle zugehörigen Netzwerk-Komponenten sauber wieder zu löschen.

> **Hinweis zur Domain:**
> Für die Ausstellung eines Google-managed SSL-Zertifikats und die HTTPS-Terminierung ist eine öffentlich registrierte Domain erforderlich. Da im Workshop keine Domains bereitgestellt werden, setzen wir den Load Balancer im Hands-On-Teil mit einer **statischen globalen IPv4-Adresse (HTTP)** auf. Die vollständige DNS- & SSL-Konfiguration für eigene Domains wird detailliert als Best-Practice-Leitfaden erläutert.

---

## Architekturuebersicht

```
+-------------------------------------------------------------------------------------------------------+
|                                      Google Cloud Edge Network                                        |
|                                                                                                       |
|    Client (Browser / API)                                                                             |
|            |                                                                                          |
|            |  HTTP:80 / HTTPS:443 (z. B. https://app.example.com oder http://<LB_IP>)                 |
|            v                                                                                          |
|    [ Global Anycast IP ]                                                                              |
|            |                                                                                          |
|    [ Global Forwarding Rule ]                                                                         |
|            |                                                                                          |
|    [ Target HTTP(S) Proxy ]  <--- (Optional: Google-managed SSL Certificate)                          |
|            |                                                                                          |
|    [ URL Map ] (Host- / Path-based Routing)                                                           |
|            |                                                                                          |
|    [ Backend Service ]  <--- [ Cloud Armor WAF / DDoS ] & [ Cloud CDN Caching ]                       |
|            |                                                                                          |
|    [ Serverless NEG ] (europe-west3)                                                                  |
|            |                                                                                          |
|            v  (Google Internal Network)                                                               |
|    +--------------------------------------------------------------------+                             |
|    | Cloud Run Service: ${NAME}-web                                     |                             |
|    | - Ingress: internal-and-cloud-load-balancing                       |                             |
|    | - Custom Audience: https://app.example.com                         |                             |
|    | - Identity: ${NAME}-cloudrun-sa                                    |                             |
|    +--------------------------------------------------------------------+                             |
+-------------------------------------------------------------------------------------------------------+
```

---

## Aufgabe

### Schritt 1: Cloud Run Service mit Ingress-Restriktion deployen

Standardmäßig ist jeder Cloud Run Service über seine öffentliche `*.run.app`-URL aus dem gesamten Internet erreichbar (`--ingress all`). Wenn wir einen Load Balancer davor schalten, möchten wir **verhindern, dass Angreifer den Load Balancer (und damit Cloud Armor / WAF) umgehen**, indem sie die `*.run.app`-URL direkt aufrufen.

Mit dem Flag `--ingress internal-and-cloud-load-balancing` darf der Container nur noch über den Load Balancer oder aus dem internen VPC aufgerufen werden:

```bash
gcloud run deploy ${NAME}-web \
    --image ${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/intro:v1 \
    --region ${REGION} \
    --platform managed \
    --service-account ${NAME}-cloudrun-sa@${PROJECT_ID}.iam.gserviceaccount.com \
    --ingress internal-and-cloud-load-balancing \
    --allow-unauthenticated
```

---

### Schritt 2: Serverless Network Endpoint Group (NEG) erstellen

Eine **Serverless NEG** fungiert als Adapter zwischen dem Google Compute Engine Load Balancer und dem Serverless-Dienst Cloud Run.

```bash
gcloud compute network-endpoint-groups create ${NAME}-serverless-neg \
    --region=${REGION} \
    --network-endpoint-type=serverless \
    --cloud-run-service=${NAME}-web
```

---

### Schritt 3: Globalen Backend Service erstellen & NEG hinzufügen

Der **Backend Service** definiert, wie der Load Balancer Traffic verteilt, welche Health Checks / NEGs verwendet werden und ob Features wie Cloud Armor oder Cloud CDN aktiviert sind.

1. Erstelle den Backend Service:

```bash
gcloud compute backend-services create ${NAME}-backend-service \
    --global \
    --load-balancing-scheme=EXTERNAL_MANAGED
```

1. Füge die Serverless NEG als Backend hinzu:

```bash
gcloud compute backend-services add-backend ${NAME}-backend-service \
    --global \
    --network-endpoint-group=${NAME}-serverless-neg \
    --network-endpoint-group-region=${REGION}
```

---

### Schritt 4: URL Map erstellen (Routing)

Die **URL Map** steuert das Routing der eingehenden HTTP-Anfragen basierend auf Hostnamen und Pfaden (z. B. `/api/*` auf Service A, `/*` auf Service B). In unserem Fall leiten wir alle Anfragen standardmäßig an unseren Backend Service:

```bash
gcloud compute url-maps create ${NAME}-url-map \
    --default-service=${NAME}-backend-service
```

---

### Schritt 5: Statische globale IP-Adresse reservieren

Wir reservieren eine weltweite, statische IPv4-Anycast-Adresse für unseren Load Balancer:

```bash
gcloud compute addresses create ${NAME}-lb-ip \
    --global \
    --ip-version=IPV4
```

Ermittle die zugewiesene IP-Adresse:

```bash
LB_IP=$(gcloud compute addresses describe ${NAME}-lb-ip --global --format 'value(address)')
echo "Load Balancer IP: $LB_IP"
```

---

### Schritt 6: Target HTTP Proxy & Global Forwarding Rule erstellen

1. Erstelle den **Target HTTP Proxy**, der eingehende Anfragen an die URL Map übergibt:

```bash
gcloud compute target-http-proxies create ${NAME}-http-proxy \
    --url-map=${NAME}-url-map
```

1. Erstelle die **Global Forwarding Rule**, die den Port 80 der statischen IP an den Target Proxy bindet:

```bash
gcloud compute forwarding-rules create ${NAME}-http-rule \
    --global \
    --target-http-proxy=${NAME}-http-proxy \
    --ports=80 \
    --address=${NAME}-lb-ip \
    --load-balancing-scheme=EXTERNAL_MANAGED
```

---

### Schritt 7: Load Balancer testen & Ingress-Schutz verifizieren

> **Hinweis zur Bereitstellung:**
> Die globale Verteilung der Load-Balancer-Konfiguration auf Googles weltweite Edge-Standorte dauert in der Regel **3 bis 7 Minuten**.
> Wenn du unmittelbar nach der Erstellung Meldungen wie `curl: (56) Recv failure: Connection reset by peer`, `curl: (52) Empty reply from server`, `HTTP 404` oder `HTTP 502 Bad Gateway` erhältst, ist das völlig normal – die Google Edge Proxies synchronisieren sich noch. Warte kurz und führe den `curl`-Befehl erneut aus.

1. **Test über die direkte Cloud Run URL (sollte scheitern):**

```bash
DIRECT_URL=$(gcloud run services describe ${NAME}-web --region ${REGION} --format 'value(status.url)')
curl -i -X GET "${DIRECT_URL}/"
```

Erwartetes Ergebnis: `HTTP 403 Forbidden` (`Access blocked by ingress settings`). Der direkte Zugriff über das Internet wird blockiert!

1. **Test über den Load Balancer (erfolgreich):**

```bash
curl -i -X GET "http://${LB_IP}/"
```

Erwartetes Ergebnis:

```http
HTTP/1.1 200 OK
content-type: application/json
...

{"message":"Hello, World!"}
```

---

### Schritt 8: Aufräumen

Lösche die erstellten Load-Balancer- und Cloud-Run-Ressourcen in umgekehrter Reihenfolge:

```bash
# 1. Forwarding Rule loeschen
gcloud compute forwarding-rules delete ${NAME}-http-rule \
    --global --quiet

# 2. Target HTTP Proxy loeschen
gcloud compute target-http-proxies delete ${NAME}-http-proxy \
    --quiet

# 3. URL Map loeschen
gcloud compute url-maps delete ${NAME}-url-map \
    --quiet

# 4. Backend Service loeschen
gcloud compute backend-services delete ${NAME}-backend-service \
    --global --quiet

# 5. Serverless NEG loeschen
gcloud compute network-endpoint-groups delete ${NAME}-serverless-neg \
    --region=${REGION} --quiet

# 6. Statische IP freigeben
gcloud compute addresses delete ${NAME}-lb-ip \
    --global --quiet

# 7. Cloud Run Service loeschen
gcloud run services delete ${NAME}-web \
    --region=${REGION} --quiet
```

---

## Weiterführende Best Practices & Architekturkonzepte (Theorie & Referenz)

> **Hinweis:** Die folgenden Abschnitte dienen als Architektur-Leitfaden für den Produktiveinsatz und müssen im Workshop nicht interaktiv ausgeführt werden.

### 1. Custom Domains, DNS & SSL-Zertifikate

In Produktionsumgebungen möchtest du deinen Service unter einer eigenen Domain (z. B. `api.meine-firma.de`) über verschlüsseltes HTTPS (Port 443) betreiben.

#### Warum Load Balancer statt direktem Cloud Run Domain Mapping?

Google Cloud Run bietet zwar ein einfaches, integriertes Domain Mapping (`gcloud run domain-mappings create`), dieses hat jedoch wesentliche Nachteile:

- Es ist **nur in bestimmten Regionen** verfügbar.
- Keine Unterstützung für **Cloud Armor (WAF/DDoS)**.
- Keine Unterstützung für **Cloud CDN**.
- Keine Multi-Region-Failover-Unterstützung.

**Empfohlener Best-Practice-Weg:** Verwende immer den **External Application Load Balancer** mit Google-managed SSL-Zertifikaten.

#### DNS-Konfiguration (A-Record)

Bei deinem DNS-Registrar (z. B. Cloudflare, Route 53, Google Cloud DNS) erstellst du einen **A-Record**, der auf die reservierte statische IP zeigt:

```text
Typ:   A
Name:  app.meine-firma.de
Wert:  <DEINE_LB_IP> (z. B. 34.120.45.67)
TTL:   300 (5 Minuten)
```

#### Google-Managed SSL-Zertifikat & HTTPS Proxy anlegen

Google Cloud stellt kostenlose, automatisch erneuernde SSL/TLS-Zertifikate bereit:

```bash
# 1. Google-verwaltetes SSL-Zertifikat erstellen
gcloud compute ssl-certificates create ${NAME}-ssl-cert \
    --domains="app.meine-firma.de" \
    --global

# 2. Target HTTPS Proxy mit Zertifikat erstellen
gcloud compute target-https-proxies create ${NAME}-https-proxy \
    --url-map=${NAME}-url-map \
    --ssl-certificates=${NAME}-ssl-cert

# 3. HTTPS Forwarding Rule auf Port 443 anlegen
gcloud compute forwarding-rules create ${NAME}-https-rule \
    --global \
    --target-https-proxy=${NAME}-https-proxy \
    --ports=443 \
    --address=${NAME}-lb-ip \
    --load-balancing-scheme=EXTERNAL_MANAGED
```

Google validiert die Domain-Inhaberschaft automatisch über DNS, sobald der A-Record auf die Load Balancer IP zeigt, und aktiviert das Zertifikat (dauert ca. 15–30 Minuten).

---

### 2. IAM Access Control mit Custom Audiences

Wenn ein Cloud Run Service mit Authentifizierungspflicht (`--no-allow-unauthenticated`) geschützt ist, verlangt Cloud Run ein Google OpenID Connect (OIDC) Identity Token.

#### Das Audience-Problem bei Custom Domains / Load Balancern

Standardmäßig erwartet Cloud Run, dass das `aud` (Audience)-Claim im JWT-Token **exakt der Standard-Service-URL** (`https://${NAME}-web-<hash>-<region>.a.run.app`) entspricht.

Ruft ein Client den Service jedoch über den Load Balancer oder eine Custom Domain (`https://app.meine-firma.de`) auf, kennt der Client die interne `.run.app`-URL oft gar nicht oder der Service liegt hinter einem Multi-Region Load Balancer.

#### Die Lösung: Custom Audiences

Du kannst Cloud Run mitteilen, dass es auch Tokens mit alternativen Audience-Werten akzeptieren soll:

```bash
# Custom Audience für deine Domain registrieren (Beispiel)
gcloud run services update ${NAME}-web \
    --region ${REGION} \
    --add-custom-audiences="https://app.meine-firma.de"
```

Ein programmatischer Client (Service Account) kann sich nun gezielt ein Token für diese Custom Audience ausstellen lassen:

```bash
# Token mit Custom Audience über einen Service Account generieren
# (Hinweis: Zur Impersonation benötigt der User 'roles/iam.serviceAccountTokenCreator' auf dem Service Account)
TOKEN=$(gcloud auth print-identity-token \
    --impersonate-service-account="${NAME}-cloudrun-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --audiences="https://app.meine-firma.de")

# Authentifizierter Aufruf über die Custom Domain / den Load Balancer
curl -i -H "Authorization: Bearer ${TOKEN}" https://app.meine-firma.de/
```

---

### 3. Google Cloud Armor (WAF & DDoS-Schutz)

**Google Cloud Armor** bietet Schutz auf Enterprise-Niveau direkt an der Google Edge (vor deinem Backend):

- **Infrastruktur-DDoS-Schutz:** Wehrt volumetrische Angriffe (SYN Floods, UDP Amplification) auf Googles globalem Netzwerk ab, bevor sie deine Cloud Run Instanzen erreichen.
- **Web Application Firewall (WAF):** Vorkonfigurierte WAF-Regelsets für die **OWASP Top 10** Sicherheitsrisiken (SQLi, XSS, RFI/LFI, RCE).
- **Geo-Blocking & IP-Ratenbegrenzung:**
  - Blockieren oder Zulassen von Anfragen aus bestimmten Ländern (z. B. nur DACH-Region).
  - Rate Limiting (z. B. max. 100 Requests pro Minute pro IP-Adresse).

```bash
# Beispiel: Cloud Armor Sicherheitsrichtlinie an den Backend Service hängen
gcloud compute backend-services update ${NAME}-backend-service \
    --global \
    --security-policy=${NAME}-armor-policy
```

---

### 4. Google Cloud CDN (Content Delivery Network)

**Cloud CDN** nutzt Googles globales Netzwerk von über 100 Edge Points of Presence (PoPs), um Web-Inhalte nahe beim Nutzer zwischenzuspeichern:

- **Latenz-Minimierung:** Statische Assets (Bilder, JS, CSS) und cachebare API-Antworten werden direkt am nächsten Google Edge Cache ausgeliefert (Sub-Millisekunden-Antwortzeiten).
- **Entlastung von Cloud Run:** Anfragen, die aus dem Cache beantwortet werden, erreichen deine Cloud Run Instanzen gar nicht. Das verhindert unnötiges Hochskalieren von Containern und **spart massiv CPU-, Memory- und Netzwerkkosten**.

```bash
# Beispiel: Cloud CDN mit einem Klick auf dem Backend Service aktivieren
gcloud compute backend-services update ${NAME}-backend-service \
    --global \
    --enable-cdn
```
