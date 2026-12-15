# syntax=docker/dockerfile:1.7
#
# lbp1:ghidra — Ghidra headless static analysis for PS3 PPU (Cell PPE) ELF/PRX.
# Build context: docker/ghidra/ only.
#   docker build -t lbp1:ghidra docker/ghidra
#
# Base: eclipse-temurin:25-jdk-jammy @ sha256:43d6f1775a0660b561c1c42edfdf8538a89672a040961acb3730c3ccc53c53de
# (Ubuntu 22.04 + pinned Temurin JDK 25 LTS; overridable via --build-arg BASE_IMAGE=...).
# NOTE: Ghidra 12.2 release (https://github.com/NationalSecurityAgency/ghidra/releases/tag/Ghidra_12.2_build)
# declares application.java.min=25 in Ghidra/application.properties (it refuses to
# launch on JDK 21), so the Java 21 bases suggested in the task cannot run it. We keep
# the same eclipse-temurin + jammy family, pinned to 25. Chosen over ubuntu:24.04 +
# openjdk-25-jdk-headless because Temurin guarantees an exact, maintained JDK 25 build
# without pulling a second large apt JDK stack; jammy still has everything needed
# (python3, unzip, curl) for headless operation.
#
ARG BASE_IMAGE=eclipse-temurin:25-jdk-jammy@sha256:43d6f1775a0660b561c1c42edfdf8538a89672a040961acb3730c3ccc53c53de
FROM ${BASE_IMAGE}

ARG DEBIAN_FRONTEND=noninteractive
ARG USER_UID=1000
ARG USER_GID=1000
ARG GHIDRA_VERSION=12.2
ARG GHIDRA_RELEASE_DATE=20261016
ARG GHIDRA_SHA256=2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67
ARG SPU_EXT_TAG=ghidra-rare-v1.0.0
ARG SPU_EXT_ZIP=ghidra_12.2_PUBLIC_20261026_SPU.zip
ARG SPU_EXT_SHA256=d14bfc350fdb1f52f09ae3fa4ec135d05b3ab6fdbd6318368962fae21b3bdad6

LABEL org.opencontainers.image.title="lbp1 ghidra" \
      org.opencontainers.image.description="Ghidra 12.2 headless with Cell/PPU PowerPC languages and GhidraSPU (SPU:BE:32:default) extension" \
      org.opencontainers.image.version="${GHIDRA_VERSION}" \
      org.opencontainers.image.base.name="${BASE_IMAGE}"

ENV DEBIAN_FRONTEND=noninteractive \
    GHIDRA_HOME=/opt/ghidra \
    GHIDRA_INSTALL_DIR=/opt/ghidra

# ---------------------------------------------------------------------------
# Minimal OS deps (java is provided by the base image)
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl unzip python3 \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# Ghidra 12.2 PUBLIC release (SHA-256 from the official release notes)
# ---------------------------------------------------------------------------
RUN set -eux; \
    URL="https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_${GHIDRA_VERSION}_build/ghidra_${GHIDRA_VERSION}_PUBLIC_${GHIDRA_RELEASE_DATE}.zip"; \
    curl -fsSL --retry 3 -o /tmp/ghidra.zip "$URL"; \
    echo "${GHIDRA_SHA256}  /tmp/ghidra.zip" | sha256sum -c -; \
    unzip -q /tmp/ghidra.zip -d /opt; \
    rm -f /tmp/ghidra.zip; \
    ln -sfn "/opt/ghidra_${GHIDRA_VERSION}_PUBLIC" /opt/ghidra; \
    test -x /opt/ghidra/support/analyzeHeadless

# ---------------------------------------------------------------------------
# Cell SPU processor module (GhidraSPU fork, prebuilt for Ghidra 12.2)
# SPDX-License-Identifier: Apache-2.0
# Repo: https://github.com/aleph-void/AV-Ghidra-SLEIGH-IBM-CellSPU
# (fork of aerosoul94/GhidraSPU), release ghidra-rare-v1.0.0, SHA-256 from
# SHA256SUMS. Installs language SPU:BE:32:default as
# /opt/ghidra/Ghidra/Extensions/SPU.
# ---------------------------------------------------------------------------
RUN set -eux; \
    URL="https://github.com/aleph-void/AV-Ghidra-SLEIGH-IBM-CellSPU/releases/download/${SPU_EXT_TAG}/${SPU_EXT_ZIP}"; \
    curl -fsSL --retry 3 -o /tmp/spu-ext.zip "$URL"; \
    echo "${SPU_EXT_SHA256}  /tmp/spu-ext.zip" | sha256sum -c -; \
    mkdir -p /opt/ghidra/Ghidra/Extensions; \
    unzip -q /tmp/spu-ext.zip -d /opt/ghidra/Ghidra/Extensions; \
    rm -f /tmp/spu-ext.zip; \
    test -f /opt/ghidra/Ghidra/Extensions/SPU/data/languages/spu.ldefs

ENV PATH="/opt/ghidra/support:${PATH}"

# ---------------------------------------------------------------------------
# Non-root dev user + smoke test (includes tiny synthetic PPC64 ELF)
# ---------------------------------------------------------------------------
RUN set -eux; \
    if getent passwd "${USER_UID}" >/dev/null; then \
        userdel -r "$(getent passwd "${USER_UID}" | cut -d: -f1)" || true; \
    fi; \
    if getent group "${USER_GID}" >/dev/null; then \
        groupdel "$(getent group "${USER_GID}" | cut -d: -f1)" || true; \
    fi; \
    groupadd --gid "${USER_GID}" dev; \
    useradd --uid "${USER_UID}" --gid "${USER_GID}" --create-home --shell /bin/bash dev; \
    install -d -o dev -g dev /work /usr/local/share/ghidra-smoke

COPY smoke-ppc64.elf smoke-ppc64.s /usr/local/share/ghidra-smoke/
COPY smoke.sh /usr/local/bin/smoke.sh
RUN chmod 0755 /usr/local/bin/smoke.sh

WORKDIR /work
USER dev
