# syntax=docker/dockerfile:1

# A dated Amazon Linux 2023 tag also locks the package repositories to that release.
# Updates come only from a new tag (Dependabot), so do not add a dnf upgrade.
FROM amazonlinux:2023.12.20261217.0@sha256:420626b3a88df1e5f87b9edb925aabe5ba35d1637b7ada340221f84895b61586 AS base

# ============================================================================
# Build stage: Install dependencies using Poetry
# ============================================================================
FROM base AS builder

# Install build dependencies required for compiling Python packages
RUN dnf install -y gcc python3.14 python3.14-devel python3.14-pip

# Install Poetry in its own venv. NO_PIP keeps pip out of the app venv.
ENV POETRY_VERSION=2.5.1 \
    POETRY_NO_INTERACTION=1 \
    POETRY_VIRTUALENVS_IN_PROJECT=1 \
    POETRY_VIRTUALENVS_CREATE=1 \
    POETRY_VIRTUALENVS_OPTIONS_NO_PIP=1 \
    POETRY_CACHE_DIR=/tmp/poetry_cache

RUN --mount=type=cache,target=/root/.cache \
    python3.14 -m venv /opt/poetry && \
    /opt/poetry/bin/pip install "poetry==${POETRY_VERSION}" && \
    ln -s /opt/poetry/bin/poetry /usr/local/bin/poetry

WORKDIR /app

# Copy dependency files first for better layer caching
COPY pyproject.toml poetry.lock ./

# Install dependencies into a virtual environment
# Using --mount=type=cache speeds up rebuilds significantly
RUN --mount=type=cache,target=$POETRY_CACHE_DIR \
    poetry install --only=main --no-interaction --no-ansi --no-root --compile

# ============================================================================
# OS stages: a trimmed Amazon Linux root
# ============================================================================
# Install only the runtime packages into an empty root. The final image has no
# package manager. --releasever keeps it on the same release as the base image.
# ECS Exec needs `script` to log sessions. Copy it with its one library, because
# the full util-linux package adds about 68 MB.
# The ECS health check (set in operationcode_infra) needs curl: keep it.
FROM base AS rootfs
RUN dnf install -y --setopt=install_weak_deps=False shadow-utils util-linux && \
    dnf install -y --installroot=/rootfs \
      --releasever="$(rpm -q --qf '%{VERSION}' system-release)" \
      --setopt=install_weak_deps=False --setopt=tsflags=nodocs \
      system-release bash coreutils-single ca-certificates tzdata python3.14 \
      curl-minimal && \
    cp /usr/bin/script /rootfs/usr/bin/ && \
    cp -L /usr/lib64/libutempter.so.0 /rootfs/usr/lib64/ && \
    groupadd -R /rootfs -r appuser && \
    useradd -R /rootfs -M -g appuser -u 1000 -d /app appuser && \
    rm -rf /rootfs/usr/share/python3.14-wheels/pip-*.whl \
      /rootfs/var/cache/* /rootfs/var/log/*

FROM scratch AS os
COPY --from=rootfs /rootfs /
# FROM scratch has no environment, so set the OS environment here
ENV PATH=/app/.venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LANG=C.UTF-8 \
    PYTHONUNBUFFERED=1

# ============================================================================
# Production/Runtime stage: Minimal production image (DEFAULT)
# ============================================================================
FROM os AS runtime

LABEL org.opencontainers.image.source="https://github.com/operationcode/operationcode-pybot"
LABEL org.opencontainers.image.description="Operation Code Pybot - Slack bot"
LABEL org.opencontainers.image.licenses="MIT"

# Set environment variables for the app
ENV PYTHONPATH=/app \
    VIRTUAL_ENV=/app/.venv

WORKDIR /app

# Copy virtual environment from builder stage (production deps only)
# Root owns the venv and the code, so the app cannot change them
COPY --from=builder /app/.venv /app/.venv

# Copy application code
COPY logging.yml manage.py ./
COPY pybot ./pybot

# Pre-compile Python bytecode for faster startup.
RUN python -m compileall -q ./pybot/

# Switch to non-root user
USER appuser

# Expose port for the web server
EXPOSE 5000

# Health check endpoint
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD curl -f -s -o /dev/null http://localhost:5000/health || exit 1

# Run the bot
CMD ["python", "-m", "pybot"]
