import os
from typing import Optional

import uvicorn
from fastapi import FastAPI, HTTPException, status
from fastapi.responses import JSONResponse
from google.cloud import storage, translate_v2 as translate
from pydantic import BaseModel

OUTPUT_BUCKET = os.getenv("OUTPUT_BUCKET")

app = FastAPI(
    title="Document Translation Service",
    docs_url=None,
    redoc_url=None,
    openapi_url=None,
)

# Lazy clients to avoid failing if credentials are only loaded at runtime
_translate_client = None
_storage_client = None


def get_translate_client():
    global _translate_client
    if _translate_client is None:
        _translate_client = translate.Client()
    return _translate_client


def get_storage_client():
    global _storage_client
    if _storage_client is None:
        _storage_client = storage.Client()
    return _storage_client


class TranslationRequest(BaseModel):
    filename: str
    content: str
    target_language: Optional[str] = "en"


@app.get("/healthz")
def healthz():
    return {"status": "healthy"}


@app.get("/")
def root():
    return {
        "service": "Document Translation Service",
        "output_bucket": OUTPUT_BUCKET,
        "status": "running",
    }


@app.post("/translate")
def translate_document(req: TranslationRequest):
    if not req.content or not req.content.strip():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Content must not be empty",
        )

    output_bucket_name = OUTPUT_BUCKET
    if not output_bucket_name:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Environment variable OUTPUT_BUCKET is not configured",
        )

    print(f"[Translation] Processing file '{req.filename}' ({len(req.content)} chars)...")

    # 1. Translate content using Google Cloud Translation API
    try:
        t_client = get_translate_client()
        result = t_client.translate(req.content, target_language=req.target_language)
        translated_text = result["translatedText"]
        detected_source_lang = result.get("detectedSourceLanguage", "unknown")
        print(
            f"[Translation] Successfully translated from '{detected_source_lang}' to '{req.target_language}'"
        )
    except Exception as e:
        print(f"[Translation] Error during translation: {e}")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"Translation API error: {str(e)}",
        )

    # 2. Save translated content to Google Cloud Storage
    target_filename = f"translated-{req.filename}"
    try:
        s_client = get_storage_client()
        bucket = s_client.bucket(output_bucket_name)
        blob = bucket.blob(target_filename)
        blob.upload_from_string(translated_text, content_type="text/plain; charset=utf-8")
        print(f"[Storage] Saved translated file to gs://{output_bucket_name}/{target_filename}")
    except Exception as e:
        print(f"[Storage] Error writing to Cloud Storage: {e}")
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"Cloud Storage error: {str(e)}",
        )

    return JSONResponse(
        status_code=status.HTTP_200_OK,
        content={
            "status": "success",
            "original_filename": req.filename,
            "translated_filename": target_filename,
            "output_bucket": output_bucket_name,
            "detected_source_language": detected_source_lang,
            "target_language": req.target_language,
            "translated_content": translated_text,
        },
    )


if __name__ == "__main__":
    uvicorn.run(
        "main:app",
        host="0.0.0.0",
        port=int(os.getenv("PORT", 8080)),
        reload=os.getenv("ENV") == "dev",
        workers=int(os.getenv("WORKERS", 1)),
    )
