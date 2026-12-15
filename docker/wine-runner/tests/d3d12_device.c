/*
 * lbp1:wine-runner smoke test -- create an ID3D12Device through the native
 * vkd3d-proton d3d12.dll under Wine (which in turn needs Vulkan from lavapipe).
 *
 * Uses LoadLibrary + GetProcAddress and a minimal IUnknown declaration so it
 * builds with just mingw-w64 and does not depend on d3d12 headers/import libs.
 * Accepts an optional feature level argument (1100=11_0, 1200=12_0, 1210=12_1).
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static const GUID IID_ID3D12Device = {
    0x189819f1, 0x1db6, 0x4b57,
    { 0xbe, 0x54, 0x18, 0x21, 0x33, 0x9b, 0x85, 0xf7 }
};

typedef HRESULT (WINAPI *PFN_D3D12CreateDevice)(void* adapter, uint32_t minFeatureLevel,
                                                const GUID* riid, void** device);

static const char* hr_name(HRESULT hr)
{
    switch (hr) {
    case S_OK: return "S_OK";
    case E_FAIL: return "E_FAIL";
    case E_INVALIDARG: return "E_INVALIDARG";
    case E_OUTOFMEMORY: return "E_OUTOFMEMORY";
    case E_NOINTERFACE: return "E_NOINTERFACE";
    case DXGI_ERROR_UNSUPPORTED: return "DXGI_ERROR_UNSUPPORTED";
    case DXGI_ERROR_DRIVER_INTERNAL_ERROR: return "DXGI_ERROR_DRIVER_INTERNAL_ERROR";
    case DXGI_ERROR_DEVICE_REMOVED: return "DXGI_ERROR_DEVICE_REMOVED";
    default: return "other";
    }
}

int main(int argc, char** argv)
{
    uint32_t levels[] = { 0xB000u, 0xC000u, 0xC100u }; /* 11_0, 12_0, 12_1 */
    uint32_t start = 0;
    if (argc > 1) {
        unsigned long v = strtoul(argv[1], NULL, 0);
        if (v == 1200) start = 1;
        else if (v == 1210) start = 2;
    }

    HMODULE mod = LoadLibraryA("d3d12.dll");
    if (!mod) {
        printf("LoadLibrary(d3d12.dll) failed: error %lu\n",
               (unsigned long)GetLastError());
        printf("D3D12_FAIL\n");
        return 1;
    }
    char path[MAX_PATH] = {0};
    GetModuleFileNameA(mod, path, MAX_PATH);
    printf("d3d12.dll loaded from: %s\n", path);

    PFN_D3D12CreateDevice pCreate =
        (PFN_D3D12CreateDevice)(void*)GetProcAddress(mod, "D3D12CreateDevice");
    if (!pCreate) {
        printf("d3d12.dll has no D3D12CreateDevice export\n");
        printf("D3D12_FAIL\n");
        return 1;
    }

    int ok = 0;
    for (uint32_t i = start; i < sizeof levels / sizeof levels[0]; i++) {
        void* device = NULL;
        HRESULT hr = pCreate(NULL, levels[i], &IID_ID3D12Device, &device);
        const char* lvl = levels[i] == 0xB000u ? "11_0"
                        : levels[i] == 0xC000u ? "12_0" : "12_1";
        printf("D3D12CreateDevice(NULL, %s, IID_ID3D12Device) -> 0x%08lX (%s), device=%p\n",
               lvl, (unsigned long)hr, hr_name(hr), device);
        if (SUCCEEDED(hr) && device) {
            IUnknownVtbl* vtbl = *(IUnknownVtbl**)device;
            ULONG refs = vtbl->Release((IUnknown*)device);
            printf("  IUnknown::Release -> %lu\n", (unsigned long)refs);
            ok = 1;
            break;
        }
    }
    FreeLibrary(mod);
    if (!ok) {
        printf("D3D12_FAIL\n");
        fflush(stdout);
        return 1;
    }
    printf("D3D12_OK\n");
    fflush(stdout);
    return 0;
}
