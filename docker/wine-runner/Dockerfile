# lbp1:wine-runner -- Wine (WineHQ stable, win64 prefix) + DXVK + vkd3d-proton
# for smoke-testing Windows x64 builds on a GPU-less host (Mesa lavapipe).
#
# Build context is THIS directory only (docker/wine-runner):
#   docker build -t lbp1:wine-runner docker/wine-runner
#
# Smoke tests only -- real Windows remains the validation authority.
# Mounts at run time:
#   -v /path/to/build-output:/work   (rw; Windows .exe / DLLs)
#   -v /path/to/disc:/disc:ro        (never needed for graphics smoke tests)
# Never bake game data, keys or firmware into the image.

# ---------------------------------------------------------------------------
# Stage 1: cross-compile the tiny smoke-test executables with mingw-w64.
# The final image does NOT contain a compiler.
# ---------------------------------------------------------------------------
FROM ubuntu:24.04 AS winbuild

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        mingw-w64 \
    && rm -rf /var/lib/apt/lists/*

COPY tests/ /src/tests/

RUN set -eux; \
    mkdir -p /out; \
    for t in hello vulkan_instance d3d12_device reserve4g; do \
        x86_64-w64-mingw32-gcc -O2 -Wall -Wextra -static \
            -o "/out/${t}.exe" "/src/tests/${t}.c"; \
        x86_64-w64-mingw32-strip "/out/${t}.exe"; \
    done; \
    ls -l /out

# ---------------------------------------------------------------------------
# Stage 2: download and unpack pinned DXVK / vkd3d-proton release tarballs.
# ---------------------------------------------------------------------------
FROM ubuntu:24.04 AS graphics-deps

ARG DEBIAN_FRONTEND=noninteractive
# Pinned upstream release assets (version + SHA-256). Digests are taken from the
# GitHub release API asset `digest` fields and cross-checked against the
# downloaded tarballs:
#   https://api.github.com/repos/doitsujin/dxvk/releases/tags/v3.2.1
#   https://api.github.com/repos/HansKristian-Work/vkd3d-proton/releases/tags/v3.2
ARG DXVK_VERSION=3.2.1
ARG DXVK_SHA256=18798917339c189a6b310f7f72a52fb85bbffc3b2c947b7934b5d271e522405c
ARG VKD3D_PROTON_VERSION=3.2
ARG VKD3D_PROTON_SHA256=48c7bec7ce0846d045d97998a66a9d1a34bc7643ef6dae75a3cb81e810d08d9b

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        zstd \
    && rm -rf /var/lib/apt/lists/*

RUN set -eux; \
    mkdir -p /out/dxvk/x64 /out/vkd3d-proton/x64; \
    curl -fsSL --retry 3 -o /tmp/dxvk.tar.gz \
        "https://github.com/doitsujin/dxvk/releases/download/v${DXVK_VERSION}/dxvk-${DXVK_VERSION}.tar.gz"; \
    echo "${DXVK_SHA256}  /tmp/dxvk.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/dxvk.tar.gz -C /tmp; \
    cp -a "/tmp/dxvk-${DXVK_VERSION}/x64/." /out/dxvk/x64/; \
    curl -fsSL --retry 3 -o /tmp/vkd3d.tar.zst \
        "https://github.com/HansKristian-Work/vkd3d-proton/releases/download/v${VKD3D_PROTON_VERSION}/vkd3d-proton-${VKD3D_PROTON_VERSION}.tar.zst"; \
    echo "${VKD3D_PROTON_SHA256}  /tmp/vkd3d.tar.zst" | sha256sum -c -; \
    tar --zstd -xf /tmp/vkd3d.tar.zst -C /tmp; \
    cp -a "/tmp/vkd3d-proton-${VKD3D_PROTON_VERSION}/x64/." /out/vkd3d-proton/x64/; \
    printf 'DXVK %s\n' "${DXVK_VERSION}" > /out/DXVK_VERSION; \
    printf 'vkd3d-proton %s\n' "${VKD3D_PROTON_VERSION}" > /out/VKD3D_PROTON_VERSION; \
    rm -rf /tmp/dxvk* /tmp/vkd3d*; \
    find /out -maxdepth 3 -type f -printf '%p\n' | sort

# ---------------------------------------------------------------------------
# Stage 3: final runtime image -- Wine, Xvfb, lavapipe, prefix with DXVK +
# vkd3d-proton, run-win wrapper, baked smoke tests.
# ---------------------------------------------------------------------------
FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive
ARG USER_UID=1000
ARG USER_GID=1000
ARG WINE_VERSION=11.0.0.0~noble-1
# Pinned WineHQ archive signing-key fingerprint (primary key, documented by
# WineHQ's Debian/Ubuntu wiki "Winehq key problems": D43F 6401 4536 9C51 D786
# DDEA 76F1 A20F F987 672F), asserted against the fetched key below.
ARG DXVK_VERSION=3.2.1
ARG VKD3D_PROTON_VERSION=3.2

LABEL org.opencontainers.image.title="lbp1:wine-runner" \
      org.opencontainers.image.description="Wine stable + DXVK + vkd3d-proton smoke-test runner on Mesa lavapipe" \
      org.opencontainers.image.base.name="ubuntu:24.04" \
      org.opencontainers.image.version="wine-${WINE_VERSION}" \
      com.lbp1.dxvk.version="${DXVK_VERSION}" \
      com.lbp1.vkd3d_proton.version="${VKD3D_PROTON_VERSION}"

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    WINEPREFIX=/home/dev/.wine \
    WINEARCH=win64 \
    VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
    LIBGL_ALWAYS_SOFTWARE=1

# WineHQ stable, 64-bit only: package `wine-stable-amd64` supplies the 64-bit
# runtime and PE builtins; the small launcher/symlink packages `wine-stable`
# and `winehq-stable` are unpacked directly because installing the meta package
# would drag in `wine-stable-i386` (~1.2 GB of i386 files + syswow64 copies).
# The pure-win64 prefix smoke test passes without i386 (a harmless
# "failed to start syswow64\rundll32.exe" is printed during wineboot).
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg; \
    mkdir -pm755 /etc/apt/keyrings; \
    curl -fsSL --retry 3 https://dl.winehq.org/wine-builds/winehq.key \
        -o /tmp/winehq.key; \
    GNUPGHOME=/tmp/gnupg; \
    mkdir -p "$GNUPGHOME"; \
    chmod 700 "$GNUPGHOME"; \
    export GNUPGHOME; \
    WINEHQ_KEY_FPR="D43F640145369C51D786DDEA76F1A20FF987672F"; \
    key_fpr="$(gpg --show-keys --with-colons /tmp/winehq.key \
        | awk -F: '$1 == "fpr" { print $10; exit }')"; \
    test "${key_fpr}" = "${WINEHQ_KEY_FPR}"; \
    install -m 0644 /tmp/winehq.key /etc/apt/keyrings/winehq-archive.key; \
    rm -rf /tmp/winehq.key "$GNUPGHOME"; \
    printf '%s\n' \
        'Types: deb' \
        'URIs: https://dl.winehq.org/wine-builds/ubuntu/' \
        'Suites: noble' \
        'Components: main' \
        'Architectures: amd64' \
        'Signed-By: /etc/apt/keyrings/winehq-archive.key' \
        > /etc/apt/sources.list.d/winehq-noble.sources; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        "wine-stable-amd64=${WINE_VERSION}" \
        xvfb \
        xauth \
        procps \
        libvulkan1 \
        mesa-vulkan-drivers \
        vulkan-tools \
        libfreetype6 \
        libfontconfig1 \
        libgnutls30t64 \
        libdbus-1-3 \
        libsdl2-2.0-0; \
    mkdir -p /tmp/wine-debs; \
    cd /tmp/wine-debs; \
    apt-get download \
        "wine-stable=${WINE_VERSION}" \
        "winehq-stable=${WINE_VERSION}"; \
    dpkg-deb -x wine-stable_*.deb /; \
    dpkg-deb -x winehq-stable_*.deb /; \
    cd /; \
    rm -rf /tmp/wine-debs; \
    apt-get purge -y curl gnupg; \
    apt-get autoremove -y; \
    rm -rf /var/lib/apt/lists/* /etc/apt/keyrings/winehq-archive.key /etc/apt/sources.list.d/winehq-noble.sources

# Non-root developer user, replacing the base image's ubuntu user if the
# requested host UID/GID is 1000.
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
    mkdir -p /work /opt/wine-runner/tests; \
    chown -R "${USER_UID}:${USER_GID}" /work /opt/wine-runner /home/dev

# DXVK (d3d8/9/10/11 + dxgi) and vkd3d-proton (d3d12/d3d12core), 64-bit DLLs.
COPY --from=graphics-deps /out/ /opt/wine-runner/

USER dev

# Initialise the 64-bit Wine prefix at build time, then install the native
# D3D translation DLLs into it and register the DLL overrides. wineserver is
# stopped with -k (not -w): Wine's background service processes keep a -w
# wait alive forever in a build container.
RUN set -eux; \
    export WINEDEBUG=-all; \
    export WINEDLLOVERRIDES="mscoree,mshtml="; \
    WINE_BIN="$(command -v wine64 || command -v wine)"; \
    export WINE_BIN; \
    xvfb-run -a sh -ec 'wineboot --init; timeout 15 wineserver -k || true'; \
    SYSDIR="${WINEPREFIX}/drive_c/windows/system32"; \
    test -d "${SYSDIR}"; \
    cp -a /opt/wine-runner/dxvk/x64/*.dll "${SYSDIR}/"; \
    cp -a /opt/wine-runner/vkd3d-proton/x64/*.dll "${SYSDIR}/"; \
    xvfb-run -a sh -ec 'for dll in d3d8 d3d9 d3d10core d3d11 dxgi d3d12 d3d12core; do \
        "${WINE_BIN}" reg add "HKCU\Software\Wine\DllOverrides" /v "${dll}" /d native /f; \
    done; timeout 15 wineserver -k || true'; \
    ! pgrep -x wineserver >/dev/null

# Smoke-test executables (compiled in the throwaway winbuild stage) and the
# wrapper scripts are copied last so editing them does not rebuild the prefix.
COPY --from=winbuild /out/ /opt/wine-runner/tests/
COPY --chmod=0755 run-win /usr/local/bin/run-win
COPY --chmod=0755 smoke.sh /usr/local/bin/smoke.sh

WORKDIR /work
