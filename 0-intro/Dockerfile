# Keep version in sync with `.python-version`.
FROM python:3.13-slim

# When you set this variable, stdout and stderr data is immediately visible in the container logs, 
# instead of being held in a buffer until a certain amount of data has accumulated or the stream is closed.
ENV PYTHONUNBUFFERED=1

WORKDIR /app/

# Install uv.
# @see https://docs.astral.sh/uv/guides/integration/docker/#installing-uv
COPY --from=ghcr.io/astral-sh/uv:0.12.5 /uv /uvx /bin/

# Place executables in the environment at the front of the path.
# @see https://docs.astral.sh/uv/guides/integration/docker/#using-the-environment
ENV PATH="/app/.venv/bin:$PATH"

# Compile bytecode.
# @see https://docs.astral.sh/uv/guides/integration/docker/#compiling-bytecode
ENV UV_COMPILE_BYTECODE=1

# uv Cache
# @see https://docs.astral.sh/uv/guides/integration/docker/#caching
ENV UV_LINK_MODE=copy

# Install dependencies.
# @see https://docs.astral.sh/uv/guides/integration/docker/#intermediate-layers
COPY ./pyproject.toml ./uv.lock /app/
RUN uv sync --frozen --no-install-project

ENV PYTHONPATH=/app
ENV PYTHON_ENV=production

COPY ./main.py /app/

# Sync the project.
# @see https://docs.astral.sh/uv/guides/integration/docker/#intermediate-layers
RUN uv sync --frozen

# Run the application. FastAPI uses uvicorn as the ASGI server under the hood.
CMD ["uv", "run", "python", "main.py"]
