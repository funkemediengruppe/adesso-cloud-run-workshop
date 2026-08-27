#!/usr/bin/env bash
set -e

# ==============================================================================
# Challenge 6 Cleanup Script (Solution)
# ==============================================================================

if [ -f ../.env ]; then
    set -a
    source ../.env
    set +a
else
    echo "Fehler: ../.env Datei nicht gefunden."
    exit 1
fi

INPUT_BUCKET="${PROJECT_ID}-${NAME}-input-docs"
OUTPUT_BUCKET="${PROJECT_ID}-${NAME}-translated-docs"

echo "=== Challenge 6 Cleanup Start ==="

echo "1. Loesche Cloud Run Function..."
gcloud functions delete "${NAME}-parser" --region="${REGION}" --quiet || true

echo "2. Loesche Cloud Run Service..."
gcloud run services delete "${NAME}-translator" --region="${REGION}" --quiet || true

echo "3. Loesche Cloud Storage Buckets..."
gcloud storage rm -r "gs://${INPUT_BUCKET}" || true
gcloud storage rm -r "gs://${OUTPUT_BUCKET}" || true

echo "4. Loesche Service Accounts..."
gcloud iam service-accounts delete "${NAME}-parser-sa@${PROJECT_ID}.iam.gserviceaccount.com" --quiet || true
gcloud iam service-accounts delete "${NAME}-translator-sa@${PROJECT_ID}.iam.gserviceaccount.com" --quiet || true

echo "=== Cleanup erfolgreich abgeschlossen! ==="
