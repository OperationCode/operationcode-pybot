# A dated Amazon Linux 2023 tag also locks the package repositories to that release.
# Updates come only from a new tag (Dependabot), so do not add a dnf upgrade.
FROM amazonlinux:2023.12.20261217.0@sha256:420626b3a88df1e5f87b9edb925aabe5ba35d1637b7ada340221f84895b61586 AS base

FROM base AS builder

ENV PIP_DISABLE_PIP_VERSION_CHECK=on \
    PYTHONUNBUFFERED=1 \
    POETRY_VERSION=2.5.1 \
    POETRY_HOME="/opt/poetry" \
    POETRY_NO_INTERACTION=1 \
    POETRY_VIRTUALENVS_IN_PROJECT=true \
    POETRY_VIRTUALENVS_CREATE=true \
    POETRY_VIRTUALENVS_OPTIONS_NO_PIP=true \
    POETRY_CACHE_DIR=/tmp/poetry_cache

# Install build dependencies
RUN dnf install -y gcc python3.14 python3.14-devel python3.14-pip

WORKDIR /app

# Install Poetry into its own isolated environment
RUN python3.14 -m venv $POETRY_HOME && \
    $POETRY_HOME/bin/pip install --no-cache-dir poetry==$POETRY_VERSION && \
    ln -s $POETRY_HOME/bin/poetry /usr/local/bin/poetry

# Copy dependency files
COPY pyproject.toml poetry.lock README.md logging.yml manage.py ./
COPY pybot ./pybot

# Install dependencies into .venv in project
RUN poetry install --only=main --no-interaction --no-cache --compile && \
    rm -rf $POETRY_CACHE_DIR

# Install only the runtime packages into an empty root. The final image has no
# package manager. --releasever keeps it on the same release as the base image.
# ECS Exec needs `script` to log sessions. Copy it with its one library, because
# the full util-linux package adds about 68 MB.
# The ECS health check (set in operationcode_infra) uses wget now and curl next:
# keep both until then.
FROM base AS rootfs
RUN dnf install -y --setopt=install_weak_deps=False shadow-utils util-linux && \
    dnf install -y --installroot=/rootfs \
      --releasever="$(rpm -q --qf '%{VERSION}' system-release)" \
      --setopt=install_weak_deps=False --setopt=tsflags=nodocs \
      system-release bash coreutils-single ca-certificates tzdata python3.14 \
      curl-minimal wget && \
    cp /usr/bin/script /rootfs/usr/bin/ && \
    cp -L /usr/lib64/libutempter.so.0 /rootfs/usr/lib64/ && \
    groupadd -R /rootfs -r appuser && \
    useradd -R /rootfs -M -g appuser -u 1000 -d /app appuser && \
    rm -rf /rootfs/usr/share/python3.14-wheels/pip-*.whl \
      /rootfs/var/cache/* /rootfs/var/log/*

# Production image
FROM scratch AS prod

COPY --from=rootfs /rootfs /

ENV PATH=/app/.venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LANG=C.UTF-8 \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Copy application and virtual environment from builder; root owns it, so the app cannot change its code
COPY --from=builder /app ./

USER appuser

EXPOSE 5000

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD curl -f -s -o /dev/null http://localhost:5000/health || exit 1

CMD ["python", "-m", "pybot"]
