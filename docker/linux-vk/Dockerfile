# lbp1:linux-vk -- native Linux build + headless Vulkan (Mesa lavapipe) for ps3recomp
#
# Build context is THIS directory only (docker/linux-vk):
#   docker build -t lbp1:linux-vk docker/linux-vk
#
# Mounts at run time:
#   -v /path/to/ps3recomp:/work       (rw; sources, build dir)
#   -v lbp1-ccache:/ccache            (shared compiler cache)
# Never bake game data, keys or firmware into the image.

FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive
ARG USER_UID=1000
ARG USER_GID=1000

LABEL org.opencontainers.image.title="lbp1:linux-vk" \
      org.opencontainers.image.description="ps3recomp native Linux build/run environment with headless Vulkan on Mesa lavapipe" \
      org.opencontainers.image.base.name="ubuntu:24.04"

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    LIBGL_ALWAYS_SOFTWARE=1 \
    VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
    CCACHE_DIR=/ccache

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        clang-18 \
        gcc \
        g++ \
        cmake \
        ninja-build \
        pkg-config \
        python3 \
        python3-pip \
        python3-venv \
        libsdl2-dev \
        libvulkan-dev \
        mesa-vulkan-drivers \
        vulkan-tools \
        glslang-dev \
        glslang-tools \
        spirv-tools \
        libspirv-cross-c-shared-dev \
        xvfb \
        xauth \
        gdb \
        valgrind \
        ccache \
    && rm -rf /var/lib/apt/lists/*

# Python tool dependencies from ps3recomp/requirements.txt (copied into the
# build context as requirements.txt). Ubuntu 24.04 marks the system Python
# externally managed, hence --break-system-packages.
COPY requirements.txt /tmp/requirements.txt
RUN pip3 install --no-cache-dir --break-system-packages -r /tmp/requirements.txt \
    && rm -f /tmp/requirements.txt

# Non-root developer user, with configurable host UID/GID. The official
# ubuntu image ships an 'ubuntu' user at UID/GID 1000; replace it when the
# requested ids collide.
RUN set -eux; \
    if getent passwd "${USER_UID}" >/dev/null; then \
        existing="$(getent passwd "${USER_UID}" | cut -d: -f1)"; \
        if [ "${existing}" != "dev" ]; then userdel -r "${existing}" || userdel "${existing}"; fi; \
    fi; \
    if getent group "${USER_GID}" >/dev/null; then \
        existing_g="$(getent group "${USER_GID}" | cut -d: -f1)"; \
        if [ "${existing_g}" != "dev" ]; then groupdel "${existing_g}" || true; fi; \
    fi; \
    if ! getent group dev >/dev/null; then groupadd -g "${USER_GID}" dev; fi; \
    if ! getent passwd dev >/dev/null; then \
        useradd -m -u "${USER_UID}" -g "${USER_GID}" -s /bin/bash dev; \
    fi; \
    mkdir -p /work /ccache; \
    chown -R "${USER_UID}:${USER_GID}" /work /ccache /home/dev

COPY smoke.sh /usr/local/bin/smoke.sh
RUN chmod 0755 /usr/local/bin/smoke.sh

WORKDIR /work
USER dev

# Named volume used for ccache; ownership is copied from /ccache when a new
# empty volume is created (or the host mount must be writable by the dev UID).
VOLUME ["/ccache"]
