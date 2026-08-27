#!/usr/bin/env bash
set -e

# ==============================================================================
# Challenge 6 Pipeline Test Script (Solution)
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
TEST_FILE="workshop_test_doc.txt"

echo "=== Pipeline Test ==="
echo "1. Erstelle Beispieldokument in deutscher Sprache..."
cat <<EOF > "$TEST_FILE"
Google Cloud Run ist eine vollstaendig verwaltete Serverless-Plattform.
Sie ermoeglicht es Entwicklern, containerisierte Anwendungen hochskalierbar und sicher in der Cloud bereitzustellen.
Die automatische Skalierung reicht von null bis zu tausenden parallelen Instanzen.
EOF

echo "2. Lade Dokument in den Input-Bucket hoch (gs://${INPUT_BUCKET})..."
gcloud storage cp "$TEST_FILE" "gs://${INPUT_BUCKET}/${TEST_FILE}"

echo "3. Warte auf asynchrone Event-Verarbeitung (15 Sekunden)..."
sleep 15

echo "4. Pruefe uebersetzte Datei im Output-Bucket (gs://${OUTPUT_BUCKET})..."
if gcloud storage ls "gs://${OUTPUT_BUCKET}/translated-${TEST_FILE}" > /dev/null 2>&1; then
    echo "=== ERFOLG: Uebersetzte Datei gefunden! ==="
    echo "--- Inhalt der uebersetzten Datei ---"
    gcloud storage cat "gs://${OUTPUT_BUCKET}/translated-${TEST_FILE}"
    echo "-------------------------------------"
else
    echo "Hinweis: Datei noch nicht sichtbar. Pruefe Functions-Logs:"
    echo "gcloud beta functions logs read ${NAME}-parser --region=${REGION} --limit=20"
fi

# Cleanup local temp test file
rm -f "$TEST_FILE"
