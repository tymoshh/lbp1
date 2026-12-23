#!/usr/bin/env bash
# Runs INSIDE lbp1:win-builder (xwin + clang-cl default). The wrapper mounts
# a tmpfs at /tmp (LBP_BUILD_ROOT, default /tmp/lbp-build) and disables ccache;
# build trees belong there, results under /work/out.
set -euo pipefail
export CCACHE_DISABLE=1

find_generic_script() {
  local cand
  for cand in \
    "${LBP_WIN_BUILD_SCRIPT:-}" \
    /work/docker/scripts/build-ps3recomp-win.sh \
    /work/docker/win-builder/build-ps3recomp-win.sh \
    /work/scripts/build-ps3recomp-win.sh \
    /usr/local/bin/build-ps3recomp-win.sh \
    /opt/lbp1/build-ps3recomp-win.sh; do
    if [ -n "$cand" ] && [ -f "$cand" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  if command -v build-ps3recomp-win.sh >/dev/null 2>&1; then
    command -v build-ps3recomp-win.sh
    return 0
  fi
  return 1
}

if script="$(find_generic_script)"; then
  echo "==> Running generic Windows build script: $script"
  exec bash "$script" "$@"
fi

cat <<'EOF'
==> win-build PLACEHOLDER (no build performed)

No generic build-ps3recomp-win.sh was found (looked in the image PATH and at
/work/docker/scripts/, /work/docker/win-builder/, /usr/local/bin/, etc.).

Intended steps (lbp1:win-builder = xwin + clang-cl, Ninja, CMake):

  1. Lift first (host):        make lift
     Produces LittleBigRecomp/src/{recomp,gen,spu_gen} and analysis/.

  2. xwin provides the MSVC CRT/SDK headers + import libraries under the
     image's xwin sysroot (the image's env/toolchain file sets this up).

  3. Configure the port with clang-cl + Ninja, Release:
       cmake -S /work/LittleBigRecomp -B /work/out/build-win -G Ninja \
         -DCMAKE_BUILD_TYPE=Release \
         -DCMAKE_C_COMPILER=clang-cl \
         -DCMAKE_CXX_COMPILER=clang-cl
     NOTE: LittleBigRecomp/CMakeLists.txt currently hard-codes
     ${CMAKE_CURRENT_SOURCE_DIR}/ps3recomp, but that nested submodule
     directory is empty. The generic build script must overlay/link
     /work/ps3recomp there (e.g. via a staging tree under /work/out, as
     docker/scripts/container/relift.sh does) without modifying the submodule,
     or LittleBigRecomp/CMakeLists.txt needs a tiny change to honour
     -DPS3RECOMP_DIR.

  4. Build:
       cmake --build /work/out/build-win

  5. Result: /work/out/build-win/LittleBigRecomp.exe (host: out/build-win/).
     Smoke-test with: make wine-smoke

The xwin image was built with ACCEPT_MSVC_LICENSE=yes because the user
accepted the Microsoft CRT/SDK licence (consent recorded in PROJECT.md).
EOF
