# syntax=docker/dockerfile:1
#
# Optional Docker deployment, in parallel to the LXC install path (see install.sh).
# Builds the same "app" package via pip - no separate packaging mechanism. There is
# no systemd and no privileged companion agent in this image: in-app updates and
# NTP/timezone management are handled by the LXC deployment only (see app/main.py,
# PVE_USV_DEPLOYMENT).
#
# Multi-arch: published for linux/amd64, linux/arm64 (Raspberry Pi 3/4/5 on a 64-bit OS)
# and linux/arm/v7 (Raspberry Pi 3/4/5 on a 32-bit OS). amd64 and arm64 get prebuilt
# wheels for every dependency; on arm/v7 several (cffi, argon2-cffi-bindings, httptools,
# uvloop, pyyaml, websockets) only ship sources, so they are compiled in the build stage
# below and the runtime image stays free of a compiler.
FROM python:3.11-slim AS compiler-amd64
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential libffi-dev \
    && rm -rf /var/lib/apt/lists/*

FROM compiler-amd64 AS compiler-arm64

# arm/v7 is built under emulation, and an emulated compiler is very slow. So it gets a compiler
# for the machine that builds: that one runs natively, only its output is ARM code. Everything
# it needs is under paths of its own, next to the ARM system.
FROM --platform=$BUILDPLATFORM python:3.11-slim AS cross
ARG BUILDARCH
RUN set -eu; mkdir -p /cross/usr; \
    if [ "$BUILDARCH" != arm ]; then \
        apt-get update; \
        apt-get install -y --no-install-recommends gcc-arm-linux-gnueabihf libc6-dev-armhf-cross; \
        cp -a --parents /usr/bin/arm-linux-gnueabihf-* /usr/arm-linux-gnueabihf /usr/lib/gcc-cross \
            "/usr/lib/$(uname -m)-linux-gnu" /cross; \
        cp -a --parents /usr/lib64 /cross 2>/dev/null || true; \
        cp -a --parents /usr/lib/ld-linux-* /cross 2>/dev/null || true; \
        cp -a --parents /usr/libexec/gcc-cross /cross 2>/dev/null || true; \
    fi

FROM python:3.11-slim AS compiler-arm
ARG BUILDARCH
COPY --from=cross /cross/usr /usr
RUN set -eu; \
    apt-get update; \
    if [ "$BUILDARCH" = arm ]; then \
        apt-get install -y --no-install-recommends build-essential libffi-dev; \
    else \
        apt-get install -y --no-install-recommends make libffi-dev libatomic1; \
        [ ! -d /usr/lib64 ] || [ -e /lib64 ] || ln -s usr/lib64 /lib64; \
        for tool in gcc ar ld nm ranlib strip objdump; do \
            ln -s "/usr/bin/arm-linux-gnueabihf-$tool" "/usr/local/bin/$tool"; \
        done; \
        ln -s gcc /usr/local/bin/cc; \
        gcc --version; \
    fi; \
    rm -rf /var/lib/apt/lists/*

FROM compiler-${TARGETARCH} AS build

WORKDIR /src

# All dependencies as wheels, in the versions and with the hashes of uv.lock: downloaded where
# available, built otherwise. What such a build needs is not in uv.lock (arm/v7 only), so pip
# takes no release of it younger than a week.
COPY deploy/requirements.txt deploy/requirements-build.txt ./deploy/
RUN pip install --no-cache-dir --require-hashes -r deploy/requirements-build.txt \
    && PIP_UPLOADED_PRIOR_TO=P7D pip wheel --no-cache-dir --wheel-dir /wheels \
        --require-hashes -r deploy/requirements.txt

# The app itself. pyproject.toml references README.md as the package's long description.
COPY pyproject.toml README.md ./
COPY app ./app
RUN pip wheel --no-cache-dir --no-deps --no-build-isolation --wheel-dir /wheels .

FROM python:3.11-slim AS runtime

# Dedicated non-root user, mirroring the "pveusv" system user used by the LXC deploy.
RUN useradd --system --create-home --home-dir /opt/pve-usv --shell /usr/sbin/nologin pveusv

WORKDIR /opt/pve-usv

# Offline install from the build stage's wheels - nothing is compiled or fetched here.
RUN --mount=type=bind,from=build,source=/wheels,target=/wheels \
    pip install --no-cache-dir --no-index --find-links=/wheels pve-usv \
    && mkdir -p /etc/pve-usv /var/lib/pve-usv \
    && chown -R pveusv:pveusv /etc/pve-usv /var/lib/pve-usv

ENV PVE_USV_DEPLOYMENT=docker \
    PVE_USV_CONFIG=/etc/pve-usv/config.yaml \
    PVE_USV_DB=/var/lib/pve-usv/events.db \
    PYTHONUNBUFFERED=1

USER pveusv
EXPOSE 8080
VOLUME ["/etc/pve-usv", "/var/lib/pve-usv"]

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/api/health').status==200 else 1)"

# Console script from pyproject.toml [project.scripts]; binds 0.0.0.0:8080 (app/main.py).
CMD ["pve-usv"]
