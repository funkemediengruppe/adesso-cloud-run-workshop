# Keep version in sync with `.python-version`.
FROM python:3.13-slim

ENV PYTHONUNBUFFERED=1

WORKDIR /app/

# Install uv.
COPY --from=ghcr.io/astral-sh/uv:0.12.5 /uv /uvx /bin/

# Place executables in the environment at the front of the path.
ENV PATH="/app/.venv/bin:$PATH"

# Compile bytecode.
ENV UV_COMPILE_BYTECODE=1

# uv Cache
ENV UV_LINK_MODE=copy

# Install dependencies.
COPY ./pyproject.toml ./uv.lock /app/
RUN uv sync --frozen --no-install-project

ENV PYTHONPATH=/app
ENV PYTHON_ENV=production

COPY ./main.py /app/

# Sync project.
RUN uv sync --frozen

# Run the application using uvicorn.
CMD ["uv", "run", "python", "main.py"]
