// Checks what a DLSS game sees before it offers DLSS: the adapter DXGI
// reports, whether NVAPI loads and names an NVIDIA GPU, where the registry
// sends NGX, and whether NGX's core library initialises on Direct3D 11 and 12.
// Results go to dlssprobe.log beside the executable (`start` gives a console
// program a window of its own, so stdout is not in the bottle log).
//
//   x86_64-w64-mingw32-gcc -O1 -o dlssprobe.exe dlssprobe.c -ld3d11 -ldxgi -ldxguid -ladvapi32
//   koprik run <bottle> dlssprobe.exe --backend d3dmetal --dlss   (or dxmt, --no-dlss)
//
// See docs/SINOV.md (DLSS, 2026-11-18) for the expected output.
#define COBJMACROS
#include <windows.h>
#include <stdio.h>
#include <d3d11.h>
#include <dxgi.h>

typedef void *(__cdecl *QueryInterface_t)(unsigned int);
typedef int (__cdecl *Initialize_t)(void);
typedef int (__cdecl *EnumGPUs_t)(void *handles[64], unsigned int *count);
typedef int (__cdecl *FullName_t)(void *handle, char name[64]);
typedef int (__cdecl *NGXInit_t)(unsigned long long, const wchar_t *, ID3D11Device *, const void *, int);
typedef int (__cdecl *NGXCaps_t)(void **);

int main(void) {
    char log[MAX_PATH];
    GetModuleFileNameA(NULL, log, MAX_PATH);
    strcpy(strrchr(log, '\\') + 1, "dlssprobe.log");
    freopen(log, "w", stdout);
    setvbuf(stdout, NULL, _IONBF, 0);
    ID3D11Device *device = NULL;
    D3D_FEATURE_LEVEL level;
    HRESULT hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &device, &level, NULL);
    printf("D3D11CreateDevice: 0x%08lx\n", hr);
    if (SUCCEEDED(hr)) {
        IDXGIDevice *dxgi = NULL;
        IDXGIAdapter *adapter = NULL;
        DXGI_ADAPTER_DESC desc;
        if (SUCCEEDED(ID3D11Device_QueryInterface(device, &IID_IDXGIDevice, (void **)&dxgi))
            && SUCCEEDED(IDXGIDevice_GetAdapter(dxgi, &adapter))
            && SUCCEEDED(IDXGIAdapter_GetDesc(adapter, &desc))) {
            printf("Adapter: vendor 0x%04x device 0x%04x \"%ls\"\n", desc.VendorId, desc.DeviceId, desc.Description);
        }
    }

    char path[MAX_PATH];
    HMODULE nvapi = LoadLibraryA("nvapi64.dll");
    if (!nvapi) {
        printf("nvapi64.dll: not loaded (error %lu)\n", GetLastError());
    } else {
        GetModuleFileNameA(nvapi, path, MAX_PATH);
        printf("nvapi64.dll: %s\n", path);
        QueryInterface_t query = (QueryInterface_t)GetProcAddress(nvapi, "nvapi_QueryInterface");
        Initialize_t initialize = query ? (Initialize_t)query(0x0150E828) : NULL;
        int status = initialize ? initialize() : -999;
        printf("NvAPI_Initialize: %d\n", status);
        EnumGPUs_t enumGPUs = query ? (EnumGPUs_t)query(0xE5AC921F) : NULL;
        FullName_t fullName = query ? (FullName_t)query(0xCEEE8E9F) : NULL;
        void *gpus[64] = {0};
        unsigned int count = 0;
        if (status == 0 && enumGPUs && enumGPUs(gpus, &count) == 0 && count > 0 && fullName) {
            char name[64] = {0};
            fullName(gpus[0], name);
            printf("NvAPI GPU: %u found, first \"%s\"\n", count, name);
        }
    }

    wchar_t folder[MAX_PATH] = {0};
    DWORD size = sizeof(folder);
    LONG found = RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\NVIDIA Corporation\\Global\\NGXCore", L"FullPath", RRF_RT_REG_SZ, NULL, folder, &size);
    printf("NGXCore FullPath: %ls\n", found == ERROR_SUCCESS ? folder : L"(not set)");

    const wchar_t *names[] = {L"_nvngx.dll", L"nvngx.dll"};
    for (int i = 0; i < 2; i++) {
        wchar_t file[MAX_PATH];
        swprintf(file, MAX_PATH, L"%ls\\%ls", found == ERROR_SUCCESS ? folder : L"C:\\Windows\\System32", names[i]);
        HMODULE ngx = LoadLibraryW(file);
        if (!ngx) { printf("%ls: not loaded (error %lu)\n", names[i], GetLastError()); continue; }
        GetModuleFileNameA(ngx, path, MAX_PATH);
        NGXInit_t init = (NGXInit_t)GetProcAddress(ngx, "NVSDK_NGX_D3D11_Init");
        NGXCaps_t caps = (NGXCaps_t)GetProcAddress(ngx, "NVSDK_NGX_D3D11_GetCapabilityParameters");
        int result = (init && device) ? init(0x1234, L".", device, NULL, 0x15) : -1;
        void *parameters = NULL;
        int capsResult = (caps && result == 1) ? caps(&parameters) : -1;
        printf("%ls: %s, D3D11_Init 0x%x, GetCapabilityParameters 0x%x\n", names[i], path, result, capsResult);

        typedef int (__cdecl *NGX12Init_t)(unsigned long long, const wchar_t *, void *, const void *, int);
        NGX12Init_t init12 = (NGX12Init_t)GetProcAddress(ngx, "NVSDK_NGX_D3D12_Init");
        NGXCaps_t caps12 = (NGXCaps_t)GetProcAddress(ngx, "NVSDK_NGX_D3D12_GetCapabilityParameters");
        if (!init12) { printf("%ls: no D3D12 entry points\n", names[i]); continue; }
        typedef HRESULT (WINAPI *CreateDevice12_t)(void *, int, REFIID, void **);
        HMODULE d3d12 = LoadLibraryA("d3d12.dll");
        CreateDevice12_t create12 = d3d12 ? (CreateDevice12_t)GetProcAddress(d3d12, "D3D12CreateDevice") : NULL;
        static const GUID IID_ID3D12Device_ = {0x189819f1, 0x1db6, 0x4b57, {0xbe, 0x54, 0x18, 0x21, 0x33, 0x9b, 0x85, 0xf7}};
        void *device12 = NULL;
        HRESULT hr12 = create12 ? create12(NULL, 0xb000, &IID_ID3D12Device_, &device12) : E_FAIL;
        int result12 = SUCCEEDED(hr12) ? init12(0x1234, L".", device12, NULL, 0x15) : -1;
        void *parameters12 = NULL;
        int caps12Result = (caps12 && result12 == 1) ? caps12(&parameters12) : -1;
        printf("%ls: D3D12CreateDevice 0x%08lx, D3D12_Init 0x%x, GetCapabilityParameters 0x%x\n", names[i], hr12, result12, caps12Result);
    }
    return 0;
}
