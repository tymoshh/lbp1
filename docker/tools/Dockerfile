# syntax=docker/dockerfile:1.7
#
# lbp1:tools — PS3 recompilation lifting + static-analysis toolbox.
# Build context: docker/tools/ only.
#   docker build -t lbp1:tools docker/tools
#
ARG BASE_IMAGE=ubuntu:24.04
FROM ${BASE_IMAGE}

ARG DEBIAN_FRONTEND=noninteractive
ARG LLVM_MAJOR=18
ARG USER_UID=1000
ARG USER_GID=1000
ARG CAPSTONE_VERSION=5.0.9
ARG UNICORN_VERSION=2.1.4

LABEL org.opencontainers.image.title="lbp1 tools" \
      org.opencontainers.image.description="PS3 recompilation lifting and static-analysis toolbox (LLVM/Clang 18, PPC64 binutils, QEMU user, Python 3.12 venv)" \
      org.opencontainers.image.version="1.0" \
      org.opencontainers.image.base.name="${BASE_IMAGE}"

ENV DEBIAN_FRONTEND=noninteractive

# ---------------------------------------------------------------------------
# System toolchain (single apt layer, ordered early for cache reuse)
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      python3 python3-venv \
      build-essential \
      clang-${LLVM_MAJOR} \
      clang-tidy-${LLVM_MAJOR} \
      clang-format-${LLVM_MAJOR} \
      lld-${LLVM_MAJOR} \
      llvm-${LLVM_MAJOR} llvm-${LLVM_MAJOR}-tools \
      clang-tools-${LLVM_MAJOR} \
      cmake \
      ninja-build \
      cppcheck \
      binutils-powerpc64-linux-gnu \
      qemu-user \
      git make file xxd ripgrep jq 7zip zstd \
 && ln -sf "/usr/bin/clang-${LLVM_MAJOR}" /usr/local/bin/clang \
 && ln -sf "/usr/bin/clang++-${LLVM_MAJOR}" /usr/local/bin/clang++ \
 && ln -sf "/usr/bin/clang-tidy-${LLVM_MAJOR}" /usr/local/bin/clang-tidy \
 && ln -sf "/usr/bin/clang-format-${LLVM_MAJOR}" /usr/local/bin/clang-format \
 && ln -sf "/usr/bin/llvm-objdump-${LLVM_MAJOR}" /usr/local/bin/llvm-objdump \
 && ln -sf "/usr/bin/scan-build-${LLVM_MAJOR}" /usr/local/bin/scan-build \
 && ln -sf "/usr/bin/lld-${LLVM_MAJOR}" /usr/local/bin/lld \
 && if [ -x "/usr/bin/ld.lld-${LLVM_MAJOR}" ]; then \
        ln -sf "/usr/bin/ld.lld-${LLVM_MAJOR}" /usr/local/bin/ld.lld; \
    else \
        ln -sf "/usr/bin/lld-${LLVM_MAJOR}" /usr/local/bin/ld.lld; \
    fi \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# Python 3.12 venv with ps3recomp tool dependencies + capstone/unicorn wheels
# ---------------------------------------------------------------------------
COPY requirements.txt tools-requirements.txt constraints.txt /opt/ps3recomp-requirements/
RUN python3 -m venv /opt/venv \
 && /opt/venv/bin/pip install --no-cache-dir --only-binary=:all: \
      -r /opt/ps3recomp-requirements/requirements.txt \
      -r /opt/ps3recomp-requirements/tools-requirements.txt \
      -c /opt/ps3recomp-requirements/constraints.txt \
      "capstone==${CAPSTONE_VERSION}" \
      "unicorn==${UNICORN_VERSION}" \
 && /opt/venv/bin/python -c "import Crypto, capstone, construct, tabulate, tqdm, unicorn"

ENV VIRTUAL_ENV=/opt/venv \
    PATH="/opt/venv/bin:${PATH}"

# ---------------------------------------------------------------------------
# Non-root dev user + smoke/self-test scripts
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
    install -d -o dev -g dev /work

COPY smoke.sh lift-selftest.sh /usr/local/bin/
RUN chmod 0755 /usr/local/bin/smoke.sh /usr/local/bin/lift-selftest.sh

WORKDIR /work
USER dev
