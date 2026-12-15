/*
 * lbp1:wine-runner smoke test -- minimal Windows x64 console program.
 * Prints architecture and a marker so the smoke script can prove Wine really
 * executed a native PE64 binary, not a shell fallback.
 */
#include <windows.h>
#include <stdio.h>

int main(void)
{
    SYSTEM_INFO si;
    GetNativeSystemInfo(&si);
    char arch[64] = "unknown";
    DWORD n = sizeof arch;
    GetEnvironmentVariableA("PROCESSOR_ARCHITECTURE", arch, n);

    printf("hello.exe: Windows x64 PE under Wine\n");
    printf("  PROCESSOR_ARCHITECTURE=%s\n", arch);
    printf("  machine=0x%04lx page_size=%lu pid=%lu\n",
           (unsigned long)si.wProcessorArchitecture,
           (unsigned long)si.dwPageSize,
           (unsigned long)GetCurrentProcessId());
    char display[128] = "(unset)";
    if (!GetEnvironmentVariableA("DISPLAY", display, sizeof display))
        snprintf(display, sizeof display, "(unset)");
    printf("  DISPLAY=%s\n", display);
    printf("HELLO_OK\n");
    fflush(stdout);
    return 0;
}
