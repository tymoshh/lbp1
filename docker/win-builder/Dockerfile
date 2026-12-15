# syntax=docker/dockerfile:1
#
# lbp1 win-builder - cross-compile x86-64 Windows executables (C17 / C++20)
# for the ps3recomp / LittleBigRecomp project on a Linux host.
#
# Two toolchain variants share this Dockerfile:
#
#   TOOLCHAIN=xwin  (default, tag lbp1:win-builder)
#       Microsoft CRT + Windows SDK fetched by xwin, compiled with clang-cl
#       and linked with lld-link. This matches ps3recomp's upstream Windows
#       CI. xwin downloads Microsoft-licensed files, so the build FAILS
#       unless ACCEPT_MSVC_LICENSE=yes is passed explicitly:
#
#           docker build -t lbp1:win-builder \
#             --build-arg ACCEPT_MSVC_LICENSE=yes docker/win-builder
#
#   TOOLCHAIN=mingw (fallback, tag lbp1:win-builder-mingw)
#       llvm-mingw (UCRT, x86_64-w64-mingw32, clang + lld + libc++/libunwind).
#       No Microsoft licence needed:
#
#           docker build -t lbp1:win-builder-mingw \
#             --build-arg TOOLCHAIN=mingw docker/win-builder
#
# Build context is this directory only. Sources are bind-mounted at /work
# (rw), the disc dump at /disc (ro). No game data is baked into the image.
#
# Cross-built Windows dependencies in the sysroot /opt/winsdk:
#   - SDL2 (x86_64-w64-mingw32 dev package for mingw; VC x64 dev package for xwin)
#   - Vulkan-Headers (headers only; the loader is loaded at run time)
#   - glslang (static, HLSL front end on, ENABLE_OPT=ON with SPIRV-Tools at
#     the commits in glslang's known_good.json; CMake config installed)
#
# Toolchain files installed in /opt/toolchains; LBP_WIN_TOOLCHAIN points at the
# active one. ccache uses /ccache (mount the shared volume lbp1-ccache there).

ARG TOOLCHAIN=xwin

# ---------------------------------------------------------------------------
# Pinned versions (update the ARG and its SHA256 together)
# ---------------------------------------------------------------------------
ARG LLVM_MINGW_VERSION=20261202
ARG LLVM_MINGW_SHA256=a6e2251b0e80035795726afe6b8f5be7c095826ff28434188ce18c4b82f0802b
ARG SDL2_VERSION=2.32.10
ARG SDL2_MINGW_SHA256=83a5d74012311edc3c0d40ea6faecbe57ad692aa033fa5dc273cc937e3938ff2
ARG SDL2_VC_SHA256=af347939395a58b365846aaea27391e69f9ec9d4dd650d6ac40802159b418a6e
ARG VULKAN_HEADERS_VERSION=vulkan-sdk-1.4.363.0
ARG VULKAN_HEADERS_SHA256=4a078be12bef21cfebc09d878b77a63cff9d68f899254a0b00d0e37ef73e7f7e
ARG GLSLANG_VERSION=16.7.0
ARG GLSLANG_SHA256=68b6beb0d4575fdac61b0530a46a427993543124f751fd08954048b4bf6ec04e
# SPIRV-Tools + SPIRV-Headers at the commits glslang 16.7.0's known_good.json
# names: glslang must be built WITH SPIRV-Tools (ENABLE_OPT=ON) or the HLSL
# path silently skips legalization and emits different/invalid SPIR-V.
ARG SPIRV_TOOLS_COMMIT=bae21b0eccf2959ae63addd37723403a30eb1070
ARG SPIRV_TOOLS_SHA256=a8dc95612d2d8f75b3b5a71030043f3bfb72e5038c446d6ca49a997b50482521
ARG SPIRV_HEADERS_COMMIT=fb1379425b16e58dcbdda7be0f8604a7f5cdce78
ARG SPIRV_HEADERS_SHA256=392a1bdee677e72186fa1bebca50231bc66a3c266ea3288a8aec5f2ff61e0074
ARG XWIN_VERSION=0.10.0
ARG XWIN_SHA256=d870eb4b2f390878af6da1ccd3cf321d22fcb72720984853b4be732ae597fc88
ARG XWIN_SDK_VERSION=10.0.26100
ARG XWIN_CRT_VERSION=14.44.17.14

# Ubuntu 24.04 (noble) apt package versions.
ARG APT_CMAKE=3.28.3-1build7
ARG APT_NINJA=1.11.1-2
ARG APT_PYTHON3=3.12.3-0ubuntu2.1
ARG APT_PIP=24.0+dfsg-1ubuntu1.3
ARG APT_VENV=3.12.3-0ubuntu2.1
ARG APT_GIT=1:2.43.0-1ubuntu7.5
ARG APT_CCACHE=4.9.1-1
ARG APT_PKGCONFIG=1.8.1-2build1
ARG APT_NASM=2.16.01-1build1
ARG APT_CACERT=20261130ubuntu0.24.04.1
ARG APT_CURL=8.5.0-2ubuntu10.16
ARG APT_XZ=5.6.1+really5.4.5-1ubuntu0.4
ARG APT_UNZIP=6.0-28ubuntu4.1
ARG APT_CLANG=1:20.1.2-0ubuntu1~24.04.3
ARG APT_LLD=1:20.1.2-0ubuntu1~24.04.3
ARG APT_LLVM=1:20.1.2-0ubuntu1~24.04.3

# ---------------------------------------------------------------------------
# Base: Ubuntu 24.04 + common tools + Python 3.12 deps + dev user
# ---------------------------------------------------------------------------
FROM ubuntu:24.04 AS base

ARG APT_CMAKE
ARG APT_NINJA
ARG APT_PYTHON3
ARG APT_PIP
ARG APT_VENV
ARG APT_GIT
ARG APT_CCACHE
ARG APT_PKGCONFIG
ARG APT_NASM
ARG APT_CACERT
ARG APT_CURL
ARG APT_XZ

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    CCACHE_DIR=/ccache

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates=${APT_CACERT} \
        curl=${APT_CURL} \
        xz-utils=${APT_XZ} \
        cmake=${APT_CMAKE} \
        ninja-build=${APT_NINJA} \
        python3=${APT_PYTHON3} \
        python3-pip=${APT_PIP} \
        python3-venv=${APT_VENV} \
        git=${APT_GIT} \
        ccache=${APT_CCACHE} \
        pkg-config=${APT_PKGCONFIG} \
        nasm=${APT_NASM} \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt /usr/local/share/ps3recomp/requirements.txt
RUN python3 -m pip install --no-cache-dir --break-system-packages \
        -r /usr/local/share/ps3recomp/requirements.txt

ARG UID=1000
ARG GID=1000
RUN set -eux; \
    if getent passwd ubuntu >/dev/null; then userdel -r ubuntu || true; fi; \
    if getent group ubuntu >/dev/null; then groupdel ubuntu || true; fi; \
    groupadd -g "${GID}" dev; \
    useradd -m -u "${UID}" -g "${GID}" -s /bin/bash dev; \
    mkdir -p /work /ccache; \
    chown -R dev:"${GID}" /work /ccache

WORKDIR /work

# ---------------------------------------------------------------------------
# Fallback: llvm-mingw (UCRT, x86_64-w64-mingw32), no Microsoft licence
# ---------------------------------------------------------------------------
FROM base AS mingw

ARG LLVM_MINGW_VERSION
ARG LLVM_MINGW_SHA256
ARG SDL2_VERSION
ARG SDL2_MINGW_SHA256
ARG VULKAN_HEADERS_VERSION
ARG VULKAN_HEADERS_SHA256
ARG GLSLANG_VERSION
ARG GLSLANG_SHA256
ARG SPIRV_TOOLS_COMMIT
ARG SPIRV_TOOLS_SHA256
ARG SPIRV_HEADERS_COMMIT
ARG SPIRV_HEADERS_SHA256

ENV PATH=/opt/llvm-mingw/bin:${PATH} \
    LBP_WIN_TOOLCHAIN=/opt/toolchains/win64-mingw.cmake

COPY toolchains/ /opt/toolchains/

# llvm-mingw 20261202, UCRT flavour (clang + lld + libc++/libunwind).
RUN set -eux; \
    mkdir -p /opt/llvm-mingw; \
    curl -fsSL -o /tmp/llvm-mingw.tar.xz \
        "https://github.com/mstorsjo/llvm-mingw/releases/download/${LLVM_MINGW_VERSION}/llvm-mingw-${LLVM_MINGW_VERSION}-ucrt-ubuntu-22.04-x86_64.tar.xz"; \
    echo "${LLVM_MINGW_SHA256}  /tmp/llvm-mingw.tar.xz" | sha256sum -c -; \
    tar -xJf /tmp/llvm-mingw.tar.xz -C /opt/llvm-mingw --strip-components=1; \
    rm /tmp/llvm-mingw.tar.xz; \
    x86_64-w64-mingw32-clang --version | head -1

# SDL2 x86_64-w64-mingw32 dev package -> /opt/winsdk (include/SDL2, lib, bin).
RUN set -eux; \
    curl -fsSL -o /tmp/sdl2-mingw.tar.gz \
        "https://github.com/libsdl-org/SDL/releases/download/release-${SDL2_VERSION}/SDL2-devel-${SDL2_VERSION}-mingw.tar.gz"; \
    echo "${SDL2_MINGW_SHA256}  /tmp/sdl2-mingw.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/sdl2 /opt/winsdk; \
    tar -xzf /tmp/sdl2-mingw.tar.gz -C /tmp/sdl2; \
    cp -a "/tmp/sdl2/SDL2-${SDL2_VERSION}/x86_64-w64-mingw32/." /opt/winsdk/; \
    rm -rf /tmp/sdl2 /tmp/sdl2-mingw.tar.gz

# Vulkan-Headers (headers only; the loader is loaded at run time).
RUN set -eux; \
    curl -fsSL -o /tmp/vulkan-headers.tar.gz \
        "https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/${VULKAN_HEADERS_VERSION}.tar.gz"; \
    echo "${VULKAN_HEADERS_SHA256}  /tmp/vulkan-headers.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/vk-src /tmp/vk-build; \
    tar -xzf /tmp/vulkan-headers.tar.gz -C /tmp/vk-src --strip-components=1; \
    cmake -S /tmp/vk-src -B /tmp/vk-build -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE=/opt/toolchains/win64-mingw.cmake \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/opt/winsdk \
        -DVULKAN_HEADERS_ENABLE_TESTS=OFF \
        -DVULKAN_HEADERS_ENABLE_INSTALL=ON; \
    cmake --install /tmp/vk-build; \
    rm -rf /tmp/vk-src /tmp/vk-build /tmp/vulkan-headers.tar.gz

# glslang cross-built for Windows x64 (static, HLSL front end enabled, built
# WITH SPIRV-Tools so the HLSL legalization passes are linked).
RUN set -eux; \
    curl -fsSL -o /tmp/glslang.tar.gz \
        "https://github.com/KhronosGroup/glslang/archive/refs/tags/${GLSLANG_VERSION}.tar.gz"; \
    echo "${GLSLANG_SHA256}  /tmp/glslang.tar.gz" | sha256sum -c -; \
    curl -fsSL -o /tmp/spirv-tools.tar.gz \
        "https://github.com/KhronosGroup/SPIRV-Tools/archive/${SPIRV_TOOLS_COMMIT}.tar.gz"; \
    echo "${SPIRV_TOOLS_SHA256}  /tmp/spirv-tools.tar.gz" | sha256sum -c -; \
    curl -fsSL -o /tmp/spirv-headers.tar.gz \
        "https://github.com/KhronosGroup/SPIRV-Headers/archive/${SPIRV_HEADERS_COMMIT}.tar.gz"; \
    echo "${SPIRV_HEADERS_SHA256}  /tmp/spirv-headers.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/glslang-src /tmp/glslang-build \
        /tmp/glslang-src/External/spirv-tools/external/spirv-headers; \
    tar -xzf /tmp/glslang.tar.gz -C /tmp/glslang-src --strip-components=1; \
    tar -xzf /tmp/spirv-tools.tar.gz -C /tmp/glslang-src/External/spirv-tools --strip-components=1; \
    tar -xzf /tmp/spirv-headers.tar.gz -C /tmp/glslang-src/External/spirv-tools/external/spirv-headers --strip-components=1; \
    cmake -S /tmp/glslang-src -B /tmp/glslang-build -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE=/opt/toolchains/win64-mingw.cmake \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/opt/winsdk \
        -DBUILD_SHARED_LIBS=OFF \
        -DBUILD_EXTERNAL=ON \
        -DENABLE_OPT=ON \
        -DENABLE_HLSL=ON \
        -DENABLE_GLSLANG_BINARIES=OFF \
        -DENABLE_PCH=OFF \
        -DGLSLANG_TESTS=OFF \
        -DGLSLANG_ENABLE_INSTALL=ON \
        -DSPIRV_SKIP_TESTS=ON \
        -DSPIRV_SKIP_EXECUTABLES=ON; \
    cmake --build /tmp/glslang-build --parallel "$(nproc)"; \
    cmake --install /tmp/glslang-build; \
    rm -rf /tmp/glslang-src /tmp/glslang-build /tmp/glslang.tar.gz \
        /tmp/spirv-tools.tar.gz /tmp/spirv-headers.tar.gz

RUN set -eux; \
    printf '%s\n' \
        "variant=mingw" \
        "toolchain=llvm-mingw ${LLVM_MINGW_VERSION} (UCRT, x86_64-w64-mingw32)" \
        "cmake_toolchain=/opt/toolchains/win64-mingw.cmake" \
        "SDL2=${SDL2_VERSION} (SDL2-devel-${SDL2_VERSION}-mingw.tar.gz)" \
        "Vulkan-Headers=${VULKAN_HEADERS_VERSION}" \
        "SPIRV-Tools=${SPIRV_TOOLS_COMMIT}" \
        "SPIRV-Headers=${SPIRV_HEADERS_COMMIT}" \
        "glslang=${GLSLANG_VERSION} (static, ENABLE_HLSL=ON, ENABLE_OPT=ON with SPIRV-Tools)" \
        > /opt/toolchains/VERSION.txt; \
    cat /opt/toolchains/VERSION.txt

# ---------------------------------------------------------------------------
# Default: xwin (Microsoft CRT/SDK) + clang-cl + lld-link
# ---------------------------------------------------------------------------
FROM base AS xwin

ARG ACCEPT_MSVC_LICENSE=no

RUN if [ "${ACCEPT_MSVC_LICENSE}" != "yes" ]; then \
        echo "ERROR: the xwin toolchain downloads the Microsoft CRT and Windows SDK," >&2; \
        echo "       which are subject to Microsoft's licence terms." >&2; \
        echo "       Re-run with --build-arg ACCEPT_MSVC_LICENSE=yes to accept them," >&2; \
        echo "       or build the licence-free fallback with --build-arg TOOLCHAIN=mingw." >&2; \
        exit 1; \
    fi

ARG APT_CLANG
ARG APT_LLD
ARG APT_LLVM
ARG APT_UNZIP

RUN apt-get update && apt-get install -y --no-install-recommends \
        clang-20=${APT_CLANG} \
        lld-20=${APT_LLD} \
        llvm-20=${APT_LLVM} \
        unzip=${APT_UNZIP} \
    && rm -rf /var/lib/apt/lists/*

# Unversioned driver names so CMake/CI idioms (clang-cl, lld-link, llvm-lib,
# llvm-rc, llvm-mt) work unchanged on Ubuntu's versioned LLVM packages.
RUN set -eux; \
    ln -sf /usr/bin/clang-20 /usr/local/bin/clang-cl; \
    ln -sf /usr/bin/lld-link-20 /usr/local/bin/lld-link; \
    ln -sf /usr/bin/llvm-lib-20 /usr/local/bin/llvm-lib; \
    ln -sf /usr/bin/llvm-rc-20 /usr/local/bin/llvm-rc; \
    ln -sf /usr/bin/llvm-mt-20 /usr/local/bin/llvm-mt; \
    ln -sf /usr/bin/llvm-ar-20 /usr/local/bin/llvm-ar; \
    ln -sf /usr/bin/llvm-ranlib-20 /usr/local/bin/llvm-ranlib; \
    ln -sf /usr/bin/llvm-windres-20 /usr/local/bin/llvm-windres; \
    ln -sf /usr/bin/llvm-readobj-20 /usr/local/bin/llvm-readobj; \
    clang-cl --version | head -1; \
    lld-link --version

ARG XWIN_VERSION
ARG XWIN_SHA256
ARG XWIN_SDK_VERSION
ARG XWIN_CRT_VERSION

ENV LBP_WIN_TOOLCHAIN=/opt/toolchains/win64-clangcl.cmake

# Fetch and splat the Microsoft CRT + Windows SDK into /opt/xwin/{crt,sdk}.
# The cache dir is removed in the same layer so no MS packages remain staged.
RUN set -eux; \
    curl -fsSL -o /tmp/xwin.tar.gz \
        "https://github.com/Jake-Shadle/xwin/releases/download/${XWIN_VERSION}/xwin-${XWIN_VERSION}-x86_64-unknown-linux-musl.tar.gz"; \
    echo "${XWIN_SHA256}  /tmp/xwin.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/xwin /opt/xwin; \
    tar -xzf /tmp/xwin.tar.gz -C /tmp/xwin --strip-components=1 \
        "xwin-${XWIN_VERSION}-x86_64-unknown-linux-musl/xwin"; \
    test -x /tmp/xwin/xwin; \
    /tmp/xwin/xwin --accept-license --cache-dir /tmp/xwin-cache \
        --arch x86_64 --variant desktop \
        --crt-version "${XWIN_CRT_VERSION}" --sdk-version "${XWIN_SDK_VERSION}" \
        splat --include-debug-libs --output /opt/xwin > /tmp/xwin-splat.log 2>&1; \
    tail -30 /tmp/xwin-splat.log; \
    rm -rf /tmp/xwin /tmp/xwin-cache /tmp/xwin.tar.gz /tmp/xwin-splat.log; \
    test -d /opt/xwin/crt/include && test -d /opt/xwin/sdk/include

COPY toolchains/ /opt/toolchains/

ARG SDL2_VERSION
ARG SDL2_VC_SHA256

# SDL2 VC x64 dev package -> /opt/winsdk/SDL2 (include, lib/x64, cmake).
RUN set -eux; \
    curl -fsSL -o /tmp/sdl2-vc.zip \
        "https://github.com/libsdl-org/SDL/releases/download/release-${SDL2_VERSION}/SDL2-devel-${SDL2_VERSION}-VC.zip"; \
    echo "${SDL2_VC_SHA256}  /tmp/sdl2-vc.zip" | sha256sum -c -; \
    mkdir -p /tmp/sdl2vc /opt/winsdk/SDL2/lib; \
    unzip -q /tmp/sdl2-vc.zip -d /tmp/sdl2vc; \
    cp -a "/tmp/sdl2vc/SDL2-${SDL2_VERSION}/include" /opt/winsdk/SDL2/; \
    cp -a "/tmp/sdl2vc/SDL2-${SDL2_VERSION}/lib/x64" /opt/winsdk/SDL2/lib/; \
    cp -a "/tmp/sdl2vc/SDL2-${SDL2_VERSION}/cmake" /opt/winsdk/SDL2/; \
    rm -f /opt/winsdk/SDL2/lib/x64/SDL2.pdb; \
    rm -rf /tmp/sdl2vc /tmp/sdl2-vc.zip

ARG VULKAN_HEADERS_VERSION
ARG VULKAN_HEADERS_SHA256

# Vulkan-Headers (headers only; the loader is loaded at run time).
RUN set -eux; \
    curl -fsSL -o /tmp/vulkan-headers.tar.gz \
        "https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/${VULKAN_HEADERS_VERSION}.tar.gz"; \
    echo "${VULKAN_HEADERS_SHA256}  /tmp/vulkan-headers.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/vk-src /tmp/vk-build; \
    tar -xzf /tmp/vulkan-headers.tar.gz -C /tmp/vk-src --strip-components=1; \
    cmake -S /tmp/vk-src -B /tmp/vk-build -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE=/opt/toolchains/win64-clangcl.cmake \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/opt/winsdk \
        -DVULKAN_HEADERS_ENABLE_TESTS=OFF \
        -DVULKAN_HEADERS_ENABLE_INSTALL=ON; \
    cmake --install /tmp/vk-build; \
    rm -rf /tmp/vk-src /tmp/vk-build /tmp/vulkan-headers.tar.gz

ARG GLSLANG_VERSION
ARG GLSLANG_SHA256
ARG SPIRV_TOOLS_COMMIT
ARG SPIRV_TOOLS_SHA256
ARG SPIRV_HEADERS_COMMIT
ARG SPIRV_HEADERS_SHA256

# glslang cross-built for Windows x64 against the xwin MSVC CRT/SDK (static,
# HLSL front end enabled, built WITH SPIRV-Tools so the HLSL legalization
# passes are linked). Built with the static CRT (/MT) because the Windows
# LittleBigRecomp exe links statically (/MT) and lld-link rejects mixing
# RuntimeLibrary MT and MD in one link.
RUN set -eux; \
    curl -fsSL -o /tmp/glslang.tar.gz \
        "https://github.com/KhronosGroup/glslang/archive/refs/tags/${GLSLANG_VERSION}.tar.gz"; \
    echo "${GLSLANG_SHA256}  /tmp/glslang.tar.gz" | sha256sum -c -; \
    curl -fsSL -o /tmp/spirv-tools.tar.gz \
        "https://github.com/KhronosGroup/SPIRV-Tools/archive/${SPIRV_TOOLS_COMMIT}.tar.gz"; \
    echo "${SPIRV_TOOLS_SHA256}  /tmp/spirv-tools.tar.gz" | sha256sum -c -; \
    curl -fsSL -o /tmp/spirv-headers.tar.gz \
        "https://github.com/KhronosGroup/SPIRV-Headers/archive/${SPIRV_HEADERS_COMMIT}.tar.gz"; \
    echo "${SPIRV_HEADERS_SHA256}  /tmp/spirv-headers.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/glslang-src /tmp/glslang-build \
        /tmp/glslang-src/External/spirv-tools/external/spirv-headers; \
    tar -xzf /tmp/glslang.tar.gz -C /tmp/glslang-src --strip-components=1; \
    tar -xzf /tmp/spirv-tools.tar.gz -C /tmp/glslang-src/External/spirv-tools --strip-components=1; \
    tar -xzf /tmp/spirv-headers.tar.gz -C /tmp/glslang-src/External/spirv-tools/external/spirv-headers --strip-components=1; \
    cmake -S /tmp/glslang-src -B /tmp/glslang-build -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE=/opt/toolchains/win64-clangcl.cmake \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/opt/winsdk \
        -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded \
        -DBUILD_SHARED_LIBS=OFF \
        -DBUILD_EXTERNAL=ON \
        -DENABLE_OPT=ON \
        -DENABLE_HLSL=ON \
        -DENABLE_GLSLANG_BINARIES=OFF \
        -DENABLE_PCH=OFF \
        -DGLSLANG_TESTS=OFF \
        -DGLSLANG_ENABLE_INSTALL=ON \
        -DSPIRV_SKIP_TESTS=ON \
        -DSPIRV_SKIP_EXECUTABLES=ON; \
    cmake --build /tmp/glslang-build --parallel "$(nproc)"; \
    cmake --install /tmp/glslang-build; \
    rm -rf /tmp/glslang-src /tmp/glslang-build /tmp/glslang.tar.gz \
        /tmp/spirv-tools.tar.gz /tmp/spirv-headers.tar.gz

RUN set -eux; \
    printf '%s\n' \
        "variant=xwin" \
        "toolchain=xwin ${XWIN_VERSION} splat + clang-cl/lld-link (Ubuntu clang-20 / llvm-20 / lld-20)" \
        "msvc_crt=${XWIN_CRT_VERSION}" \
        "windows_sdk=${XWIN_SDK_VERSION}" \
        "cmake_toolchain=/opt/toolchains/win64-clangcl.cmake" \
        "SDL2=${SDL2_VERSION} (SDL2-devel-${SDL2_VERSION}-VC.zip)" \
        "Vulkan-Headers=${VULKAN_HEADERS_VERSION}" \
        "SPIRV-Tools=${SPIRV_TOOLS_COMMIT}" \
        "SPIRV-Headers=${SPIRV_HEADERS_COMMIT}" \
        "glslang=${GLSLANG_VERSION} (static, ENABLE_HLSL=ON, ENABLE_OPT=ON with SPIRV-Tools)" \
        > /opt/toolchains/VERSION.txt; \
    cat /opt/toolchains/VERSION.txt

# ---------------------------------------------------------------------------
# Final image: whichever toolchain variant was selected.
# ---------------------------------------------------------------------------
FROM ${TOOLCHAIN} AS final

ARG TOOLCHAIN

COPY smoke.sh build-ps3recomp-win.sh /usr/local/bin/
COPY README.md /opt/toolchains/README.md
RUN chmod +x /usr/local/bin/smoke.sh /usr/local/bin/build-ps3recomp-win.sh

LABEL org.opencontainers.image.title="lbp1:win-builder" \
      org.opencontainers.image.description="Linux container that cross-compiles x86-64 Windows executables for ps3recomp/LittleBigRecomp (C17/C++20)" \
      org.opencontainers.image.vendor="NSBuild" \
      org.opencontainers.image.version="1.0" \
      lbp1.toolchain="${TOOLCHAIN}"

USER dev
WORKDIR /work

CMD ["/usr/local/bin/smoke.sh"]
