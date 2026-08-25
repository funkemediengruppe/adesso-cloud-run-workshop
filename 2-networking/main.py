import asyncio
import os
import time
from contextlib import asynccontextmanager

import uvicorn
from fastapi import FastAPI
from fastapi.responses import JSONResponse

# State variable to track startup status
is_ready = False

# Mount path for Cloud Storage Volume Mount
STORAGE_MOUNT_PATH = os.getenv("STORAGE_MOUNT_PATH", "/mnt/storage")


def write_greeting_to_storage():
    """Writes a greeting file to the mounted Cloud Storage path if available."""
    try:
        if os.path.exists(STORAGE_MOUNT_PATH):
            file_path = os.path.join(STORAGE_MOUNT_PATH, "greeting.txt")
            with open(file_path, "w", encoding="utf-8") as f:
                f.write(
                    f"Herzliche Gruesse aus Cloud Run!\n"
                    f"Der Cloud Storage Volume Mount funktioniert einwandfrei.\n"
                    f"Erstellt am: {time.ctime()}\n"
                )
            print(f"[Storage] Begrüßungsdatei erfolgreich geschrieben: {file_path}")
        else:
            print(
                f"[Storage] Pfad '{STORAGE_MOUNT_PATH}' existiert nicht (kein Volume gemountet)."
            )
    except Exception as e:
        print(
            f"[Storage] Fehler beim Schreiben in den Pfad '{STORAGE_MOUNT_PATH}': {e}"
        )


async def simulate_startup_delay():
    """Simulates a heavy initialization (e.g. database connection pool, loading ML models, warming caches)."""
    global is_ready
    print(
        "[Startup] Application starting: running background initialization (5s delay)..."
    )
    await asyncio.sleep(5)
    write_greeting_to_storage()
    is_ready = True
    print("[Startup] Application initialized and ready to receive traffic!")


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Start the startup delay in the background on server boot
    asyncio.create_task(simulate_startup_delay())
    yield


app = FastAPI(
    title="Networking & Probes API",
    lifespan=lifespan,
    docs_url=None,
    redoc_url=None,
    openapi_url=None,
)


# ==============================================================================
# TODO: Implementiere hier die Healthcheck-Funktion für die Startup Probe!
# ==============================================================================
# Anforderungen:
# 1. Definiere einen GET-Endpunkt unter z.B. '/healthz'.
# 2. Prüfe den Status `is_ready`:
#    - Wenn `is_ready == True`: Gib HTTP Status 200 OK zurück (z.B. {"status": "healthy"}).
#    - Wenn `is_ready == False`: Gib HTTP Status 503 (Service Unavailable) zurück
#      (z.B. `return JSONResponse(status_code=503, content={"status": "starting"})`
#      oder `raise HTTPException(status_code=503, detail="Application is starting...")`).
#
# Hintergrund:
# Cloud Run ruft diesen Endpunkt nach dem Start des Containers periodisch auf.
# Erst wenn der Endpunkt HTTP 200 meldet, wird der Container als "Ready" markiert
# und der reguläre Nutzer-Traffic (z. B. auf '/') weitergeleitet.
# ==============================================================================

# DEIN CODE HIER:
# @app.get("/healthz")
# def healthz():
#     ...


@app.get("/storage")
def get_storage():
    """Liest die Begruessungsdatei aus dem gemounteten Storage-Pfad."""
    file_path = os.path.join(STORAGE_MOUNT_PATH, "greeting.txt")
    if os.path.exists(file_path):
        with open(file_path, "r", encoding="utf-8") as f:
            content = f.read()
        return {
            "status": "mounted",
            "mount_path": STORAGE_MOUNT_PATH,
            "file": file_path,
            "content": content,
        }
    return JSONResponse(
        status_code=404,
        content={
            "status": "not_mounted_or_missing",
            "mount_path": STORAGE_MOUNT_PATH,
            "message": "Keine Datei am Mount-Pfad gefunden. Wurde das Cloud Storage Volume gemountet?",
        },
    )


@app.get("/")
def hello_world() -> JSONResponse:
    return JSONResponse(
        content={
            "message": "Hello from Cloud Run with Direct VPC Egress & Startup Probes!",
            "ready": is_ready,
        },
        status_code=200 if is_ready else 503,
    )


if __name__ == "__main__":
    uvicorn.run(
        "main:app",
        host="0.0.0.0",
        port=int(os.getenv("PORT", 8080)),
        reload=os.getenv("ENV") == "dev",
        workers=int(os.getenv("WORKERS", 1)),
        log_config={
            "version": 1,
            "disable_existing_loggers": True,
            "formatters": {
                "default": {
                    "()": "uvicorn.logging.DefaultFormatter",
                    "fmt": "%(levelprefix)s %(message)s",
                    "use_colors": None,
                },
            },
            "handlers": {
                "default": {
                    "formatter": "default",
                    "class": "logging.StreamHandler",
                    "stream": "ext://sys.stdout",
                },
            },
            "loggers": {
                "app": {"handlers": ["default"], "level": "DEBUG", "propagate": False},
                "uvicorn": {
                    "handlers": ["default"],
                    "level": "INFO",
                    "propagate": False,
                },
                "uvicorn.error": {"level": "INFO"},
                "uvicorn.access": {"level": "INFO"},
            },
        },
        access_log=False,
        server_header=False,
    )
