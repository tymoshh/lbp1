# syntax=docker/dockerfile:1.7
#
# lbp1:rpcs3 - headless RPCS3 ("ground truth" PS3 oracle) for the LBP1
# static-recompilation project: LittleBigPlanet BCES00611 (APP_VER 01.25).
# Note: task brief said BCES00141; verified with grep -a on PARAM.SFO.
#
# Build context is THIS directory only (no game data, firmware, keys or ISOs
# are copied into the image).  At run time the user bind-mounts:
#   /disc  (ro)  dump of the game disc: PS3_GAME/, PS3_UPDATE/PS3UPDAT.PUP, PS3_DISC.SFB
#   /iso   (ro)  optional lbp1.iso
#   /out   (rw)  captured oracle data (logs, screenshots, audio, .rrc captures)
# and persistent RPCS3 state lives in the named volume
#   lbp1-rpcs3-config -> /config  (compose sets XDG_CONFIG_HOME=/config and
#   XDG_CACHE_HOME=/config, so config.yml, vfs.yml, dev_flash/, dev_hdd0/,
#   RPCS3.log, PPU/SPU caches, audio dumps, screenshots and captures all live
#   under /config/rpcs3/).  Standalone image defaults use $HOME/.config/rpcs3
#   and $HOME/.cache/rpcs3.
#
# No GPU is required: Mesa lavapipe (Vulkan on CPU) is installed for --no-gui
# Vulkan runs under Xvfb, and RPCS3's Null renderer works with --headless.

# ---------------------------------------------------------------------------
# Stage 1: fetch + verify + extract the pinned official RPCS3 Linux AppImage
# ---------------------------------------------------------------------------
FROM ubuntu:24.04 AS rpcs3-fetch

ARG RPCS3_TAG=build-33afa21ffc9df88724b54fe610661dff569353ef
ARG RPCS3_APPIMAGE=rpcs3-v0.0.44-20769-33afa21f_linux64.AppImage
ARG RPCS3_SHA256=cc909abb22212567910f169816b6cfbeee79f8c902da32ee04239f58af80e352
ARG RPCS3_RELEASE="0.0.44-20769"

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /tmp/rpcs3
RUN curl -fsSL --retry 5 --retry-delay 2 \
      -o "${RPCS3_APPIMAGE}" \
      "https://github.com/RPCS3/rpcs3-binaries-linux/releases/download/${RPCS3_TAG}/${RPCS3_APPIMAGE}" \
 && echo "${RPCS3_SHA256}  ${RPCS3_APPIMAGE}" | sha256sum -c - \
 && chmod +x "${RPCS3_APPIMAGE}" \
 && ./"${RPCS3_APPIMAGE}" --appimage-extract >/dev/null \
 && root="$(readlink -f ./squashfs-root)" \
 && mv "$root" /opt/rpcs3 \
 && test -x /opt/rpcs3/AppRun \
 && test -x /opt/rpcs3/usr/bin/rpcs3 \
 && rm -rf /tmp/rpcs3

# ---------------------------------------------------------------------------
# Stage 2: runtime image
# ---------------------------------------------------------------------------
FROM ubuntu:24.04

ARG RPCS3_TAG=build-33afa21ffc9df88724b54fe610661dff569353ef
ARG RPCS3_APPIMAGE=rpcs3-v0.0.44-20769-33afa21f_linux64.AppImage
ARG RPCS3_SHA256=cc909abb22212567910f169816b6cfbeee79f8c902da32ee04239f58af80e352
ARG RPCS3_RELEASE="0.0.44-20769"
ARG UID=1000
ARG GID=1000

LABEL org.opencontainers.image.title="lbp1:rpcs3" \
      org.opencontainers.image.description="Headless RPCS3 oracle for LittleBigPlanet BCES00611 (APP_VER 01.25): Null renderer headless runs and lavapipe Vulkan under Xvfb for screenshots/RSX captures" \
      org.opencontainers.image.version="${RPCS3_RELEASE}" \
      org.opencontainers.image.source="https://github.com/RPCS3/rpcs3-binaries-linux/releases/tag/${RPCS3_TAG}" \
      org.opencontainers.image.licenses="GPL-2.0-only" \
      org.rpcs3.release.tag="${RPCS3_TAG}" \
      org.rpcs3.appimage="${RPCS3_APPIMAGE}" \
      org.rpcs3.appimage.sha256="${RPCS3_SHA256}"

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    HOME=/var/lib/dev \
    XDG_CONFIG_HOME=/var/lib/dev/.config \
    XDG_CACHE_HOME=/var/lib/dev/.cache

# Runtime dependencies:
#  - Qt6 xcb platform plugin + X11/XCB libs (excluded from the AppImage)
#  - libglvnd/EGL/OpenGL + Vulkan loader + Mesa lavapipe (software Vulkan)
#  - Xvfb + xdotool: virtual X display and synthetic F12 / Alt+C hotkeys for
#    screenshots and RSX (.rrc) captures in --no-gui mode
#  - x11-utils / x11-xserver-utils for diagnostics; procps for run-lbp.sh
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      libasound2t64 \
      libdrm2 \
      libegl1 \
      libfontconfig1 \
      libfreetype6 \
      libgcc-s1 \
      libgl1 \
      libglib2.0-0t64 \
      libglx0 \
      libgmp10 \
      libice6 \
      libopengl0 \
      libsm6 \
      libstdc++6 \
      libvulkan1 \
      libx11-6 \
      libx11-xcb1 \
      libxcb-cursor0 \
      libxcb-icccm4 \
      libxcb-image0 \
      libxcb-keysyms1 \
      libxcb-randr0 \
      libxcb-render-util0 \
      libxcb-shape0 \
      libxcb-shm0 \
      libxcb-sync1 \
      libxcb-xfixes0 \
      libxcb-xinerama0 \
      libxcb-xkb1 \
      libxext6 \
      libxkbcommon-x11-0 \
      libxkbcommon0 \
      libxrender1 \
      libxtst6 \
      mesa-vulkan-drivers \
      procps \
      vulkan-tools \
      x11-utils \
      x11-xserver-utils \
      xauth \
      xdotool \
      xvfb \
 && rm -rf /var/lib/apt/lists/*

# RPCS3 itself (official AppImage contents, extracted at build time).
COPY --from=rpcs3-fetch /opt/rpcs3 /opt/rpcs3

# Non-root user `dev` (UID/GID configurable for bind-mount friendliness).
# ubuntu:24.04 ships an `ubuntu` user at 1000:1000; drop/rename it so the image
# always has a user literally named `dev` with the requested UID/GID.
RUN set -eux; \
    if [ "${UID}" = "1000" ] && id -u ubuntu >/dev/null 2>&1; then userdel -r ubuntu || true; fi; \
    if [ "${GID}" = "1000" ] && getent group ubuntu >/dev/null 2>&1; then groupdel ubuntu || true; fi; \
    if getent group "${GID}" >/dev/null 2>&1; then \
        gname="$(getent group "${GID}" | cut -d: -f1)"; \
        if [ "$gname" != "dev" ]; then groupmod -n dev "$gname"; fi; \
    else \
        groupadd --gid "${GID}" dev; \
    fi; \
    if getent passwd "${UID}" >/dev/null 2>&1; then \
        uname="$(getent passwd "${UID}" | cut -d: -f1)"; \
        if [ "$uname" != "dev" ]; then \
            usermod --login dev --home /var/lib/dev --move-home "$uname" 2>/dev/null || \
            usermod --login dev --home /var/lib/dev "$uname"; \
        fi; \
    else \
        useradd --uid "${UID}" --gid dev --create-home --home-dir /var/lib/dev --shell /bin/bash dev; \
    fi; \
    usermod -g dev -d /var/lib/dev dev; \
    mkdir -p /var/lib/dev/.config/rpcs3 /var/lib/dev/.cache/rpcs3 /config/rpcs3 \
             /disc /iso /out /usr/local/share/rpcs3-oracle; \
    chown -R "${UID}:${GID}" /var/lib/dev /config; \
    chmod 0755 /var/lib/dev/.config/rpcs3 /var/lib/dev/.cache/rpcs3 /config /config/rpcs3

# Launcher for the extracted AppImage.  AppRun resolves its own directory, so a
# tiny wrapper keeps the RPCS3 executable location stable (/opt/rpcs3) and lets
# us invoke rpcs3 from anywhere without a FUSE mount.
COPY rpcs3-wrapper.sh /usr/local/bin/rpcs3
COPY smoke.sh /usr/local/bin/smoke.sh
COPY install-firmware.sh /usr/local/bin/install-firmware.sh
COPY run-lbp.sh /usr/local/bin/run-lbp.sh
COPY dev-flash-path.sh /usr/local/bin/dev-flash-path.sh
COPY config /usr/local/share/rpcs3-oracle/config
# ALSA null default PCM so RPCS3's Cubeb backend opens without a sound device
# and the cellAudio "Dump to file" WAV dumper receives samples (see README).
COPY config/asound.conf /etc/asound.conf

RUN chmod 0755 /usr/local/bin/rpcs3 /usr/local/bin/smoke.sh \
               /usr/local/bin/install-firmware.sh /usr/local/bin/run-lbp.sh \
               /usr/local/bin/dev-flash-path.sh \
 && chmod -R a+rX /usr/local/share/rpcs3-oracle

USER ${UID}:${GID}
WORKDIR /var/lib/dev

ENV PS3_DEV_FLASH=/var/lib/dev/.config/rpcs3/dev_flash
ENV RPCS3_BIN=/usr/local/bin/rpcs3

# No ENTRYPOINT so callers can run `docker run ... lbp1:rpcs3 <cmd>`;
# smoke.sh is the documented self-check.
CMD ["/usr/local/bin/smoke.sh"]
