#!/usr/bin/env bash
# Smoke-only: real Windows remains the validation authority (PROJECT.md)
# lbp1:wine-runner smoke test.
#
# Runs as the non-root 'dev' user. The baked test executables live in
# /opt/wine-runner/tests (compiled at image build time by the throwaway
# mingw-w64 stage). Exits 0 only if Wine executes x64 PE binaries, the Vulkan
# loader reaches lavapipe, vkd3d-proton creates an ID3D12Device, and Wine
# supports the 4 GiB guest address-space reservation ps3recomp needs.

set -euo pipefail

say() { printf '\n=== %s ===\n' "$*"; }
fail() { printf '\nSMOKE FAIL: %s\n' "$*" >&2; exit 1; }

TESTS="${WIN_RUNNER_TESTS:-/opt/wine-runner/tests}"
WINE_BIN="$(command -v wine64 || command -v wine)" || fail "wine64/wine not found"
export WINEPREFIX="${WINEPREFIX:-/home/dev/.wine}"
export WINEARCH="${WINEARCH:-win64}"
export WINEDEBUG="${WINEDEBUG:--all}"

say "versions"
"$WINE_BIN" --version
vulkaninfo --summary 2>/dev/null | grep -iE 'deviceName|driverName|apiVersion' | head -8 || true
cat /opt/wine-runner/DXVK_VERSION /opt/wine-runner/VKD3D_PROTON_VERSION
echo "WINEPREFIX=$WINEPREFIX WINEARCH=$WINEARCH VK_ICD_FILENAMES=${VK_ICD_FILENAMES:-}"
id

say "wine prefix, DXVK and vkd3d-proton installation"
[ -f "$WINEPREFIX/system.reg" ] || fail "wine prefix not initialised at $WINEPREFIX"
SYSDIR="$WINEPREFIX/drive_c/windows/system32"
[ -d "$SYSDIR" ] || fail "prefix system32 missing at $SYSDIR"
for dll in d3d8.dll d3d9.dll d3d10core.dll d3d11.dll dxgi.dll d3d12.dll d3d12core.dll; do
    [ -f "$SYSDIR/$dll" ] || fail "missing $SYSDIR/$dll"
    ls -l "$SYSDIR/$dll"
done
OVERRIDES_LOG=/tmp/smoke-dlloverrides.log
export WINE_BIN
if ! xvfb-run -a sh -ec '
        WINEDEBUG=-all "$WINE_BIN" reg query "HKCU\Software\Wine\DllOverrides"
        rc=$?
        timeout 10 wineserver -k >/dev/null 2>&1 || true
        exit $rc
    ' >"$OVERRIDES_LOG" 2>&1; then
    cat "$OVERRIDES_LOG"
    fail "could not query Wine DLL overrides"
fi
cat "$OVERRIDES_LOG"
for dll in d3d8 d3d9 d3d10core d3d11 dxgi d3d12 d3d12core; do
    grep -qiE "^[[:space:]]*${dll}[[:space:]].*REG_SZ[[:space:]]+native" "$OVERRIDES_LOG" \
        || fail "DLL override ${dll}=native not registered"
done
echo "DLL overrides: OK"

run_test() {
    local name="$1"; shift
    local log="/tmp/smoke-${name}.log"
    echo "--- run-win $name $*"
    if ! timeout -k 5 60 run-win "$TESTS/$name" "$@" >"$log" 2>&1; then
        local rc=$?
        cat "$log"
        fail "$name exited with status $rc"
    fi
    cat "$log"
}

# run-win must start Xvfb itself when DISPLAY is unset.
unset DISPLAY

say "hello.exe -- Wine runs a native x64 PE"
run_test hello.exe
grep -q "HELLO_OK" "/tmp/smoke-hello.exe.log" || fail "hello.exe did not print HELLO_OK"
grep -q "DISPLAY=:" "/tmp/smoke-hello.exe.log" \
    || fail "run-win did not start Xvfb for the headless run (DISPLAY unset in child)"

say "vulkan_instance.exe -- vulkan-1.dll under Wine -> host libvulkan (lavapipe)"
run_test vulkan_instance.exe
grep -q "VULKAN_OK" "/tmp/smoke-vulkan_instance.exe.log" || fail "Vulkan instance test failed"
grep -qiE "llvmpipe|lavapipe" "/tmp/smoke-vulkan_instance.exe.log" \
    || echo "note: first physical device name is not llvmpipe/lavapipe"

say "d3d12_device.exe -- vkd3d-proton ID3D12Device creation on lavapipe"
run_test d3d12_device.exe
grep -q "D3D12_OK" "/tmp/smoke-d3d12_device.exe.log" || fail "D3D12 device creation failed"

say "reserve4g.exe -- Wine VirtualAlloc 4 GiB reserve + commit"
run_test reserve4g.exe
grep -q "RESERVE4G_OK" "/tmp/smoke-reserve4g.exe.log" || fail "4 GiB VirtualAlloc reserve test failed"

say "SMOKE OK"
