/*
 * lbp1:wine-runner smoke test -- Wine VirtualAlloc behaviour for the 4 GB
 * 32-bit guest address space that ps3recomp reserves (runtime/memory/vm.h).
 *
 * 1. Direct reserve of 0x1_0000_0000 bytes (4 GiB) with MEM_RESERVE.
 * 2. The over-reserve / align / free / re-reserve-at-aligned-base dance that
 *    vm.h uses on Windows to guarantee a 4 GiB-aligned base.
 * 3. Commit a few pages inside the reservation and verify read/write works.
 * 4. Commit the 256 MB main-memory window (VM_MAIN_MEM_SIZE) like vm_init.
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>

#define VM_TOTAL_SIZE 0x100000000ull   /* 4 GiB */
#define VM_MAIN_MEM_SIZE (256ull * 1024 * 1024)

static void show_err(const char* what, DWORD err)
{
    char* msg = NULL;
    FormatMessageA(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
                   FORMAT_MESSAGE_IGNORE_INSERTS,
                   NULL, err, 0, (LPSTR)&msg, 0, NULL);
    printf("%s -> error %lu (%s)\n", what, (unsigned long)err,
           msg ? msg : "?");
    if (msg) LocalFree(msg);
}

static int test_commit(uint8_t* base, const char* tag)
{
    const SIZE_T commit = 16 * 4096; /* a few pages */
    void* p = VirtualAlloc(base + 0x00100000, commit, MEM_COMMIT, PAGE_READWRITE);
    if (!p) {
        DWORD e = GetLastError();
        printf("[%s] commit 64 KiB at base+0x100000 FAILED: ", tag);
        show_err("VirtualAlloc(MEM_COMMIT)", e);
        return 0;
    }
    volatile uint8_t* q = (volatile uint8_t*)p;
    for (size_t i = 0; i < commit; i++) q[i] = (uint8_t)(i * 37u + 11u);
    for (size_t i = 0; i < commit; i++) {
        if (q[i] != (uint8_t)(i * 37u + 11u)) {
            printf("[%s] committed memory readback MISMATCH at %zu\n", tag, i);
            return 0;
        }
    }
    printf("[%s] commit+write+readback 64 KiB at %p: OK\n", tag, p);
    return 1;
}

int main(void)
{
    int ok = 1;

    printf("VirtualAlloc 4 GiB reserve test (Wine x64)\n");

    /* 1. Direct 4 GiB reservation. */
    uint8_t* direct = (uint8_t*)VirtualAlloc(NULL, (SIZE_T)VM_TOTAL_SIZE,
                                             MEM_RESERVE, PAGE_NOACCESS);
    if (direct) {
        printf("direct 4 GiB MEM_RESERVE: OK base=%p aligned4g=%s\n",
               direct, ((uintptr_t)direct & (VM_TOTAL_SIZE - 1)) == 0 ? "yes" : "no");
        ok &= test_commit(direct, "direct");
        VirtualFree(direct, 0, MEM_RELEASE);
    } else {
        DWORD e = GetLastError();
        printf("direct 4 GiB MEM_RESERVE: FAILED: ");
        show_err("VirtualAlloc", e);
        ok = 0;
    }

    /* 2. vm_init's over-reserve -> align -> free -> re-reserve dance. */
    uint8_t* vm_base = NULL;
    for (int attempt = 0; attempt < 8 && !vm_base; attempt++) {
        uint8_t* probe = (uint8_t*)VirtualAlloc(NULL, (SIZE_T)(VM_TOTAL_SIZE * 2),
                                                MEM_RESERVE, PAGE_NOACCESS);
        if (!probe) {
            DWORD e = GetLastError();
            printf("over-reserve 8 GiB (attempt %d): FAILED: ", attempt);
            show_err("VirtualAlloc", e);
            break;
        }
        uint8_t* aligned = (uint8_t*)(((uintptr_t)probe + (uintptr_t)VM_TOTAL_SIZE - 1u)
                                      & ~((uintptr_t)VM_TOTAL_SIZE - 1u));
        printf("over-reserve 8 GiB: OK probe=%p aligned=%p\n", probe, aligned);
        VirtualFree(probe, 0, MEM_RELEASE);
        vm_base = (uint8_t*)VirtualAlloc(aligned, (SIZE_T)VM_TOTAL_SIZE,
                                         MEM_RESERVE, PAGE_NOACCESS);
        if (!vm_base) {
            DWORD e = GetLastError();
            printf("re-reserve 4 GiB at aligned %p: FAILED: ", aligned);
            show_err("VirtualAlloc", e);
        } else {
            printf("re-reserve 4 GiB at aligned base: OK base=%p aligned4g=%s\n",
                   vm_base, ((uintptr_t)vm_base & (VM_TOTAL_SIZE - 1)) == 0 ? "yes" : "no");
        }
    }
    if (vm_base) {
        ok &= test_commit(vm_base, "vm_init");
        /* 3. Commit the 256 MB main-memory window as vm_init does. */
        if (VirtualAlloc(vm_base + 0x00010000, (SIZE_T)VM_MAIN_MEM_SIZE,
                         MEM_COMMIT, PAGE_READWRITE)) {
            printf("commit 256 MiB main-memory window: OK\n");
        } else {
            DWORD e = GetLastError();
            printf("commit 256 MiB main-memory window: FAILED: ");
            show_err("VirtualAlloc", e);
            ok = 0;
        }
        VirtualFree(vm_base, 0, MEM_RELEASE);
    } else {
        printf("vm_init-style 4 GiB aligned reserve: FAILED\n");
        ok = 0;
    }

    printf("%s\n", ok ? "RESERVE4G_OK" : "RESERVE4G_FAIL");
    fflush(stdout);
    return ok ? 0 : 1;
}
