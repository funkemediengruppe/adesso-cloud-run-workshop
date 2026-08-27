#!/usr/bin/env bash
set -e

# ==============================================================================
# Challenge 6 Deployment Script (Solution)
# ==============================================================================

# 1. Load environment variables
if [ -f ../.env ]; then
    set -a
    source ../.env
    set +a
else
    echo "Fehler: ../.env Datei nicht gefunden."
    exit 1
fi

PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format 'value(projectNumber)')

INPUT_BUCKET="${PROJECT_ID}-${NAME}-input-docs"
OUTPUT_BUCKET="${PROJECT_ID}-${NAME}-translated-docs"

echo "=== Challenge 6 Deployment Start ==="
echo "Project ID:      $PROJECT_ID"
echo "Project Number:  $PROJECT_NUMBER"
echo "Region:          $REGION"
echo "Name Prefix:     $NAME"
echo "Input Bucket:    gs://$INPUT_BUCKET"
echo "Output Bucket:   gs://$OUTPUT_BUCKET"
echo "===================================="

# 2. Enable necessary APIs
echo "[1/7] Aktiviere benoetigte Google Cloud APIs..."
gcloud services enable \
    run.googleapis.com \
    cloudfunctions.googleapis.com \
    eventarc.googleapis.com \
    translate.googleapis.com \
    storage.googleapis.com \
    artifactregistry.googleapis.com \
    cloudbuild.googleapis.com

# 3. Create Cloud Storage Buckets
echo "[2/7] Erstelle Cloud Storage Buckets..."
gcloud storage buckets create "gs://${INPUT_BUCKET}" --location="${REGION}" --uniform-bucket-level-access || true
gcloud storage buckets create "gs://${OUTPUT_BUCKET}" --location="${REGION}" --uniform-bucket-level-access || true

# Grant Pub/Sub Publisher role to Cloud Storage Service Agent (required for Eventarc GCS triggers)
echo "Berechtige Cloud Storage Service Agent fuer Eventarc Trigger..."
GCS_SERVICE_ACCOUNT=$(gcloud storage service-agent --project="$PROJECT_ID")
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${GCS_SERVICE_ACCOUNT}" \
    --role="roles/pubsub.publisher" --quiet

# 4. Create Service Accounts
echo "[3/7] Erstelle Service Accounts..."
gcloud iam service-accounts create "${NAME}-translator-sa" \
    --description="Runtime Service Account fuer Cloud Run Translator Service" \
    --display-name="${NAME}-translator-sa" || true

gcloud iam service-accounts create "${NAME}-parser-sa" \
    --description="Runtime Service Account fuer Cloud Run Parser Function" \
    --display-name="${NAME}-parser-sa" || true

# 5. Assign IAM Roles (Least Privilege)
echo "[4/7] Weise IAM-Rollen zu..."

# Translator Service Account IAM
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${NAME}-translator-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/cloudtranslate.user" --quiet

gcloud storage buckets add-iam-policy-binding "gs://${OUTPUT_BUCKET}" \
    --member="serviceAccount:${NAME}-translator-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/storage.objectUser" --quiet

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${NAME}-translator-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/logging.logWriter" --quiet

# Parser Function Service Account IAM
gcloud storage buckets add-iam-policy-binding "gs://${INPUT_BUCKET}" \
    --member="serviceAccount:${NAME}-parser-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/storage.objectViewer" --quiet

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${NAME}-parser-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/eventarc.eventReceiver" --quiet

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${NAME}-parser-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/logging.logWriter" --quiet

# 6. Build and Deploy Translator Service
echo "[5/7] Baue und deploye Translator Cloud Run Service..."
gcloud builds submit \
    --tag "${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/translator:v1" \
    ./translator-service

gcloud run deploy "${NAME}-translator" \
    --image "${REGION}-docker.pkg.dev/${PROJECT_ID}/${NAME}-repo/translator:v1" \
    --region "${REGION}" \
    --platform managed \
    --service-account "${NAME}-translator-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --set-env-vars "OUTPUT_BUCKET=${OUTPUT_BUCKET}" \
    --no-allow-unauthenticated

TRANSLATOR_URL=$(gcloud run services describe "${NAME}-translator" --region "${REGION}" --format 'value(status.url)')
echo "Translator Service URL: $TRANSLATOR_URL"

# Authorize Parser SA to invoke Translator Service
echo "Autorisiere Parser Service Account als Invoker..."
gcloud run services add-iam-policy-binding "${NAME}-translator" \
    --region "${REGION}" \
    --member="serviceAccount:${NAME}-parser-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/run.invoker" --quiet

# 7. Deploy Parser Cloud Run Function
echo "[6/7] Deploye Parser Cloud Run Function (2nd Gen)..."
gcloud functions deploy "${NAME}-parser" \
    --gen2 \
    --runtime=python311 \
    --region="${REGION}" \
    --source=./parser-function \
    --entry-point=parse_document \
    --trigger-event-filters="type=google.cloud.storage.object.v1.finalized" \
    --trigger-event-filters="bucket=${INPUT_BUCKET}" \
    --service-account="${NAME}-parser-sa@${PROJECT_ID}.iam.gserviceaccount.com" \
    --set-env-vars "TRANSLATOR_SERVICE_URL=${TRANSLATOR_URL}"

echo "[7/7] === Deployment erfolgreich abgeschlossen! ==="
echo "Pipeline ist bereit zum Testen."
echo "Fuehre './test_pipeline.sh' aus, um einen Test-Upload zu starten."
