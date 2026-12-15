#!/usr/bin/env bash
# Cross-build the ps3recomp runtime (and its CMake test executables) for
# x86-64 Windows using the active toolchain in the lbp1:win-builder images.
#
# Usage: build-ps3recomp-win.sh <src> <builddir>
#   <src>      ps3recomp source tree (the directory containing CMakeLists.txt)
#   <builddir> CMake build directory (created or reused)
#
# Environment:
#   LBP_WIN_TOOLCHAIN   CMake toolchain file (set in the image)
#   BUILD_TYPE          CMake build type (default: Release)
#   BUILD_JOBS          parallel jobs (default: nproc)
#   PS3RECOMP_BUILD_TESTS  ON/OFF (default: ON, builds the CMake test targets)
set -euo pipefail

if [ "$#" -lt 2 ]; then
    echo "usage: $0 <src> <builddir>" >&2
    exit 2
fi

src=$(readlink -f "$1")
builddir=$2
toolchain=${LBP_WIN_TOOLCHAIN:?LBP_WIN_TOOLCHAIN is not set}
build_type=${BUILD_TYPE:-Release}
tests=${PS3RECOMP_BUILD_TESTS:-ON}
jobs=${BUILD_JOBS:-$(nproc)}

if [ ! -f "$src/CMakeLists.txt" ]; then
    echo "error: $src/CMakeLists.txt not found" >&2
    exit 1
fi
if [ ! -f "$toolchain" ]; then
    echo "error: toolchain file $toolchain not found" >&2
    exit 1
fi

echo "== configure =="
echo "src:       $src"
echo "builddir:  $builddir"
echo "toolchain: $toolchain"
echo "build:     $build_type (tests=$tests, jobs=$jobs)"

cmake -S "$src" -B "$builddir" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$toolchain" \
    -DCMAKE_BUILD_TYPE="$build_type" \
    -DPS3RECOMP_BUILD_TESTS="$tests"

echo "== build =="
cmake --build "$builddir" --parallel "$jobs"
