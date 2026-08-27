import json
import os
import urllib.request
import functions_framework
from google.cloud import storage
import google.auth.transport.requests
import google.oauth2.id_token

TRANSLATOR_SERVICE_URL = os.getenv("TRANSLATOR_SERVICE_URL")
_storage_client = None


def get_storage_client():
    global _storage_client
    if _storage_client is None:
        _storage_client = storage.Client()
    return _storage_client


def fetch_oidc_token(target_audience: str) -> str:
    """Fetches a Google OIDC Identity Token for the target service audience."""
    auth_req = google.auth.transport.requests.Request()
    return google.oauth2.id_token.fetch_id_token(auth_req, target_audience)


def send_to_translator(service_url: str, filename: str, content: str) -> dict:
    """Sends document content to the internal Cloud Run translation service with OIDC authentication."""
    endpoint = f"{service_url.rstrip('/')}/translate"
    payload = json.dumps({"filename": filename, "content": content}).encode("utf-8")

    # Acquire identity token
    print(f"[Parser] Acquiring OIDC identity token for audience: {service_url}")
    token = fetch_oidc_token(service_url)

    req = urllib.request.Request(
        endpoint,
        data=payload,
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {token}",
        },
        method="POST",
    )

    print(f"[Parser] Sending POST request to {endpoint} for file '{filename}'...")
    with urllib.request.urlopen(req, timeout=60) as response:
        response_body = response.read().decode("utf-8")
        return json.loads(response_body)


@functions_framework.cloud_event
def parse_document(cloud_event):
    """Triggered by a change to a Cloud Storage bucket (object.v1.finalized)."""
    data = cloud_event.data
    event_id = cloud_event.get("id", "unknown")
    event_type = cloud_event.get("type", "unknown")

    print(f"[Parser] Received event {event_id} of type {event_type}")

    bucket_name = data.get("bucket")
    file_name = data.get("name")

    if not bucket_name or not file_name:
        print("[Parser] Error: Event data does not contain bucket or file name.")
        return

    # Ignore subfolders or empty file names
    if file_name.endswith("/"):
        print(f"[Parser] Skipping directory marker: {file_name}")
        return

    print(f"[Parser] Processing file '{file_name}' from bucket '{bucket_name}'...")

    # 1. Download file content from Google Cloud Storage
    try:
        s_client = get_storage_client()
        bucket = s_client.bucket(bucket_name)
        blob = bucket.blob(file_name)
        content = blob.download_as_text(encoding="utf-8")
        print(f"[Parser] Successfully read '{file_name}' ({len(content)} characters).")
    except Exception as e:
        print(f"[Parser] Error reading file from bucket gs://{bucket_name}/{file_name}: {e}")
        raise e

    # 2. Check translator service URL
    service_url = TRANSLATOR_SERVICE_URL
    if not service_url:
        error_msg = "Environment variable TRANSLATOR_SERVICE_URL is not set."
        print(f"[Parser] Error: {error_msg}")
        raise ValueError(error_msg)

    # 3. Call internal translation service via IAM-authenticated HTTP request
    try:
        result = send_to_translator(service_url, file_name, content)
        print(f"[Parser] Translation service response: {result}")
    except Exception as e:
        print(f"[Parser] Error calling translation service: {e}")
        raise e

    print(f"[Parser] Pipeline successfully completed for file '{file_name}'.")
