/*
 * lbp1:wine-runner smoke test -- create a Vulkan instance and enumerate
 * physical devices through Wine's vulkan-1.dll -> host libvulkan (lavapipe).
 *
 * Deliberately uses only LoadLibrary/GetProcAddress + minimal hand-written
 * ABI structs so it does not need Vulkan import libraries at cross-compile
 * time. The struct layouts are the Vulkan 1.0 ABI.
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint32_t VkFlags;
typedef int32_t VkResult;
#define VK_SUCCESS 0

#define VK_MAKE_VERSION(major, minor, patch) \
    (((uint32_t)(major) << 22) | ((uint32_t)(minor) << 12) | (uint32_t)(patch))

typedef struct VkApplicationInfo {
    uint32_t sType;              /* VK_STRUCTURE_TYPE_APPLICATION_INFO = 0 */
    const void* pNext;
    const char* pApplicationName;
    uint32_t applicationVersion;
    const char* pEngineName;
    uint32_t engineVersion;
    uint32_t apiVersion;
} VkApplicationInfo;

typedef struct VkInstanceCreateInfo {
    uint32_t sType;              /* VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO = 1 */
    const void* pNext;
    VkFlags flags;
    const VkApplicationInfo* pApplicationInfo;
    uint32_t enabledLayerCount;
    const char* const* ppEnabledLayerNames;
    uint32_t enabledExtensionCount;
    const char* const* ppEnabledExtensionNames;
} VkInstanceCreateInfo;

/* Only the leading fields are read; the tail is padding so the loader can
 * write the complete (much larger) VkPhysicalDeviceProperties structure. */
typedef struct VkPhysicalDevicePropertiesPrefix {
    uint32_t apiVersion;
    uint32_t driverVersion;
    uint32_t vendorID;
    uint32_t deviceID;
    uint32_t deviceType;
    char deviceName[256];
    uint8_t pipelineCacheUUID[16];
    uint8_t tail[2048];
} VkPhysicalDevicePropertiesPrefix;

typedef void* VkInstance;
typedef void* VkPhysicalDevice;

typedef VkResult (WINAPI *PFN_vkCreateInstance)(const VkInstanceCreateInfo*, const void*, VkInstance*);
typedef void (WINAPI *PFN_vkDestroyInstance)(VkInstance, const void*);
typedef VkResult (WINAPI *PFN_vkEnumeratePhysicalDevices)(VkInstance, uint32_t*, VkPhysicalDevice*);
typedef void (WINAPI *PFN_vkGetPhysicalDeviceProperties)(VkPhysicalDevice, VkPhysicalDevicePropertiesPrefix*);

int main(void)
{
    HMODULE mod = LoadLibraryA("vulkan-1.dll");
    if (!mod) {
        printf("LoadLibrary(vulkan-1.dll) failed: error %lu\n",
               (unsigned long)GetLastError());
        printf("VULKAN_FAIL\n");
        return 1;
    }
    char path[MAX_PATH] = {0};
    GetModuleFileNameA(mod, path, MAX_PATH);
    printf("vulkan-1.dll loaded from: %s\n", path);

    PFN_vkCreateInstance pCreateInstance =
        (PFN_vkCreateInstance)(void*)GetProcAddress(mod, "vkCreateInstance");
    PFN_vkDestroyInstance pDestroyInstance =
        (PFN_vkDestroyInstance)(void*)GetProcAddress(mod, "vkDestroyInstance");
    PFN_vkEnumeratePhysicalDevices pEnum =
        (PFN_vkEnumeratePhysicalDevices)(void*)GetProcAddress(mod, "vkEnumeratePhysicalDevices");
    PFN_vkGetPhysicalDeviceProperties pProps =
        (PFN_vkGetPhysicalDeviceProperties)(void*)GetProcAddress(mod, "vkGetPhysicalDeviceProperties");
    if (!pCreateInstance || !pDestroyInstance || !pEnum || !pProps) {
        printf("vulkan-1.dll missing expected exports\n");
        printf("VULKAN_FAIL\n");
        return 1;
    }

    VkApplicationInfo app = {0};
    app.sType = 0;
    app.pApplicationName = "lbp1-vk-smoke";
    app.applicationVersion = 1;
    app.pEngineName = "lbp1";
    app.engineVersion = 1;
    app.apiVersion = VK_MAKE_VERSION(1, 0, 0);

    VkInstanceCreateInfo ci = {0};
    ci.sType = 1;
    ci.pApplicationInfo = &app;

    VkInstance inst = NULL;
    VkResult r = pCreateInstance(&ci, NULL, &inst);
    printf("vkCreateInstance(1.0.0) -> VkResult %d (%s)\n", r,
           r == VK_SUCCESS ? "VK_SUCCESS" : "FAILED");
    if (r != VK_SUCCESS || !inst) {
        printf("VULKAN_FAIL\n");
        return 1;
    }

    uint32_t count = 0;
    r = pEnum(inst, &count, NULL);
    printf("vkEnumeratePhysicalDevices count=%u -> VkResult %d\n", count, r);
    int ok = 0;
    if (r == VK_SUCCESS && count > 0) {
        VkPhysicalDevice devs[16];
        uint32_t n = count > 16 ? 16 : count;
        r = pEnum(inst, &n, devs);
        for (uint32_t i = 0; i < n; i++) {
            VkPhysicalDevicePropertiesPrefix props;
            memset(&props, 0, sizeof props);
            pProps(devs[i], &props);
            printf("  device[%u]: %s (type %u, api %u.%u.%u, driver 0x%08x)\n",
                   i, props.deviceName, props.deviceType,
                   (props.apiVersion >> 22) & 0x7F,
                   (props.apiVersion >> 12) & 0x3FF,
                   props.apiVersion & 0xFFF,
                   props.driverVersion);
            if (i == 0) ok = 1;
        }
    }

    pDestroyInstance(inst, NULL);
    FreeLibrary(mod);
    if (!ok) {
        printf("VULKAN_FAIL: no physical device\n");
        return 1;
    }
    printf("VULKAN_OK\n");
    fflush(stdout);
    return 0;
}
