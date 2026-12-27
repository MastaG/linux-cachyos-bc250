/* MIT License, see LICENSE. */
// DisplayManager stub for Dolby MAT engine EDID discovery under Wine/Proton.
// WinRT class Windows.Devices.Display.Core.DisplayManager, activatable via
// registry: HKLM\Software\Microsoft\WindowsRuntime\ActivatableClassId\
//   Windows.Devices.Display.Core.DisplayManager -> (DllPath, ActivatableClassId)
//
// Call chain used by the engine (all verified in disassembly):
//   RoGetActivationFactory("Windows.Devices.Display.Core.DisplayManager")
//     -> factory QI(IAgileObject)  [IID {94EA2B94-E9CC-49E0-C0FFEE64CA8F5B90}]
//   factory vtable[6] = Create(options=1, &manager)   [IDisplayManagerStatics]
//   manager vtable[6] = GetCurrentTargets(&collection) [IDisplayManager]
//   collection vtable[7]=get_Size (=1), vtable[6]=GetAt(0,&target) [IVectorView]
//   target  vtable[9]=IsConnected(&true), vtable[15]=TryGetMonitor(&monitor)
//   monitor vtable[9]=PhysicalConnector (4=HDMI)
//           vtable[7]=DisplayName (must equal default endpoint FriendlyName)
//           vtable[25]=GetDescriptor(Edid=0,&size,&data)
//
// All vtables are raw WinRT ABI: IUnknown slots 0-2, IInspectable 3-5,
// interface methods from slot 6.
#include <windows.h>
#include <objbase.h>
#include <winstring.h>
#include <mmdeviceapi.h>
#include <propsys.h>
#include <stdio.h>

// ---- GUIDs (SID_ prefix to avoid header collisions) ----
static HINSTANCE g_hInst = NULL;
static const GUID SID_IUnknown         = {0x00000000,0x0000,0x0000,{0xC0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
static const GUID SID_IAgileObject     = {0x94EA2B94,0xE9CC,0x49E0,{0xC0,0xFF,0xEE,0x64,0xCA,0x8F,0x5B,0x90}};
static const GUID SID_IActivationFactory = {0x00000038,0x0000,0x0000,{0xC0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
static const GUID SID_IInspectable     = {0xAF86E2E0,0xB12D,0x4C6A,{0x9C,0x5A,0xD7,0xAA,0x65,0x10,0x1E,0x90}};
static const GUID SID_IDisplayManagerStatics = {0x2B6B9446,0xB999,0x5535,{0x9D,0x69,0x53,0xF0,0x92,0xC7,0x80,0xA1}};
static const GUID SID_IDisplayManager  = {0x4ED9245B,0x15EC,0x56E2,{0x90,0x72,0x7F,0xE5,0x08,0x4A,0x31,0x27}};
static const GUID SID_IDisplayTarget   = {0xAEC57C6F,0x47B4,0x546B,{0x98,0x7C,0xE7,0x3F,0xA7,0x91,0xFE,0x3A}};
static const GUID SID_IDisplayMonitor  = {0x1F6B15D4,0x1D01,0x4C51,{0x87,0xE2,0x6F,0x95,0x4A,0x77,0x2B,0x59}};
static const GUID SID_IVectorView1Target = {0x5011224D,0x182D,0x5D88,{0xA5,0x6B,0xD5,0x43,0xCB,0xE3,0x62,0x21}};

static int same_guid(const GUID* a, const GUID* b) {
    return memcmp(a, b, sizeof(GUID)) == 0;
}

// ---- EDID of an HDMI receiver that takes MAT (audio block: MAT, profile value 3, 8 channels) ----
// Read by the engine only if the default audio endpoint has the HDMI form factor.
static const unsigned char g_edid[256] = {
    0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00, 0x1f, 0x6f, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x01, 0x25, 0x01, 0x04, 0x82, 0x4e, 0x3c, 0x64, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xfc, 0x00, 0x44, 0x6f, 0x6c, 0x62, 0x79, 0x20,
    0x41, 0x74, 0x6d, 0x6f, 0x73, 0x20, 0x20, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x61,
    0x02, 0x03, 0x6c, 0x80, 0xe2, 0x78, 0x01, 0x26, 0x67, 0x54, 0x03, 0x0f, 0x54, 0x07, 0x83, 0xcf,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x14
};
static const unsigned g_edidSize = sizeof(g_edid);

// Messages only in a debug build (-DSTUB_DEBUG): stdout may carry the encoded stream.
#ifdef STUB_DEBUG
#define TRACE(...) fwprintf(stderr, __VA_ARGS__)
#else
#define TRACE(...) ((void)0)
#endif

// ---- FriendlyName of the default audio endpoint, read via the same COM path
//      the engine uses (MMDeviceEnumerator -> GetDefaultAudioEndpoint ->
//      OpenPropertyStore -> PKEY_Device_FriendlyName) so the wide-string
//      equality check in the engine matches exactly. ----
static WCHAR g_friendly[256] = L"Speakers";
static BOOL  g_friendlyLoaded = FALSE;

// Manual GUID defs (header DEFINE_GUIDs need mmdevapi.lib; same trick as probe.c)
static const GUID MY_CLSID_MMDeviceEnumerator = {0xBCDE0395,0xE52F,0x467C,{0x8E,0x3D,0xC4,0x57,0x92,0x91,0x69,0x2E}};
static const GUID MY_IID_IMMDeviceEnumerator = {0xA95664D2,0x9614,0x4F35,{0xA7,0x46,0xDE,0x8D,0xB6,0x36,0x17,0xE6}};
static const PROPERTYKEY PKEY_Device_FriendlyName =
    {{0xA45C254E,0xDF1C,0x4EFD,{0x80,0x20,0x67,0xD1,0x46,0xA8,0x50,0xE0}},14};

static void load_friendly_name(void) {
    if (g_friendlyLoaded) return;
    g_friendlyLoaded = TRUE;
    setvbuf(stdout, NULL, _IONBF, 0);
    IMMDeviceEnumerator* en = NULL;
    HRESULT hr = CoCreateInstance(&MY_CLSID_MMDeviceEnumerator, NULL, CLSCTX_INPROC_SERVER,
                                  &MY_IID_IMMDeviceEnumerator, (void**)&en);
    TRACE(L"[stub] CoCreateInstance(MMDeviceEnumerator) hr=%08lx\n", hr);
    if (SUCCEEDED(hr) && en) {
        IMMDevice* dev = NULL;
        // eRender=0, eConsole=0 (same default-endpoint query the engine makes)
        hr = en->lpVtbl->GetDefaultAudioEndpoint(en, eRender, eConsole, &dev);
        TRACE(L"[stub] GetDefaultAudioEndpoint hr=%08lx\n", hr);
        if (SUCCEEDED(hr) && dev) {
            IPropertyStore* store = NULL;
            hr = dev->lpVtbl->OpenPropertyStore(dev, STGM_READ, &store);
            TRACE(L"[stub] OpenPropertyStore hr=%08lx\n", hr);
            if (SUCCEEDED(hr) && store) {
                PROPVARIANT pv;
                PropVariantInit(&pv);
                hr = store->lpVtbl->GetValue(store, &PKEY_Device_FriendlyName, &pv);
                TRACE(L"[stub] GetValue(FriendlyName) hr=%08lx vt=%d\n", hr, (int)pv.vt);
                if (SUCCEEDED(hr)) {
                    LPCWSTR s = NULL;
                    if (pv.vt == VT_BSTR) s = pv.bstrVal;
                    else if (pv.vt == VT_LPWSTR) s = pv.pwszVal;
                    if (s) {
                        TRACE(L"[stub]   raw=[%ls] hex=", s);
                        for (int i = 0; i < 8 && s[i]; i++) TRACE(L"%04x ", s[i]);
                        TRACE(L"\n");
                        wcsncpy(g_friendly, s, 255);
                        g_friendly[255] = 0;
                    }
                }
                PropVariantClear(&pv);
                store->lpVtbl->Release(store);
            }
            dev->lpVtbl->Release(dev);
        }
        en->lpVtbl->Release(en);
    }
    TRACE(L"[stub] FriendlyName = %ls\n", g_friendly);
}

// ================= IInspectable helpers (slots 3-5) =================
static HRESULT Insp_GetIids(void* p, ULONG* count, GUID** iids) {
    *count = 0; *iids = NULL; return S_OK;
}

// ---- singletons ----
static LONG g_factoryRef = 1;
static LONG g_managerRef = 1;
static LONG g_collectionRef = 1;
static LONG g_targetRef = 1;
static LONG g_monitorRef = 1;

static void* g_monitor = NULL;
static void* g_target = NULL;
static void* g_collection = NULL;
static void* g_manager = NULL;
static HRESULT Insp_GetRuntimeClassName(void* p, HSTRING* out) {
    static const WCHAR cls[] = L"Windows.Devices.Display.Core.DisplayManager";
    return WindowsCreateString(cls, (UINT32)(sizeof(cls)/sizeof(cls[0]) - 1), out);
}
static HRESULT Insp_GetTrustLevel(void* p, BYTE* level) { *level = 1; return S_OK; } // PartiallyTrustworthy

static HRESULT Stub_NotImpl(void* p, ...) {
    TRACE(L"[stub] unexpected vtable call on %p -> E_NOTIMPL\n", p);
    return E_NOTIMPL;
}
static void fill_notimpl(void** v, int count) {
    for (int i = 0; i < count; i++) v[i] = (void*)Stub_NotImpl;
}

// ================= Monitor =================
static HRESULT Monitor_QI(void* p, REFIID riid, void** out) {
    if (!out) return E_INVALIDARG;
    if (same_guid(riid, &SID_IUnknown) || same_guid(riid, &SID_IDisplayMonitor) || same_guid(riid, &SID_IAgileObject)
        || same_guid(riid, &SID_IInspectable)) { *out = p; InterlockedIncrement(&g_monitorRef); return S_OK; }
    *out = NULL; return E_NOINTERFACE;
}
static ULONG Monitor_AddRef(void* p) { return (ULONG)InterlockedIncrement(&g_monitorRef); }
static ULONG Monitor_Release(void* p) {
    LONG r = InterlockedDecrement(&g_monitorRef);
    if (r <= 0) { CoTaskMemFree(p); g_monitor = NULL; }
    return (ULONG)r;
}
static HRESULT Monitor_GetDisplayName(void* p, HSTRING* out) {
    load_friendly_name();
    TRACE(L"[stub] Monitor_GetDisplayName -> %ls\n", g_friendly);
    return WindowsCreateString(g_friendly, (UINT32)wcslen(g_friendly), out);
}
static HRESULT Monitor_GetPhysicalConnector(void* p, int* out) { *out = 4; TRACE(L"[stub] Monitor_GetPhysicalConnector -> 4 (HDMI)\n"); return S_OK; }
static HRESULT Monitor_GetDescriptor(void* p, int kind, UINT32* size, unsigned char** data) {
    if (kind != 0) return E_INVALIDARG; // Edid only
    *size = g_edidSize;
    *data = (unsigned char*)CoTaskMemAlloc(g_edidSize);
    if (!*data) return E_OUTOFMEMORY;
    memcpy(*data, g_edid, g_edidSize);
    TRACE(L"[stub] Monitor_GetDescriptor -> %u bytes EDID\n", *size);
    return S_OK;
}

static const void* g_monitorVtbl[32];

static void* monitor_create(void) {
    void** v = (void**)g_monitorVtbl;
    fill_notimpl(v, 32);
    v[0] = Monitor_QI; v[1] = Monitor_AddRef; v[2] = Monitor_Release;
    v[3] = Insp_GetIids; v[4] = Insp_GetRuntimeClassName; v[5] = Insp_GetTrustLevel;
    v[6] = NULL;
    v[7] = Monitor_GetDisplayName;       // DisplayName
    v[8] = NULL;
    v[9] = Monitor_GetPhysicalConnector; // PhysicalConnector
    v[25] = Monitor_GetDescriptor;       // GetDescriptor(Edid)
    void* p = CoTaskMemAlloc(sizeof(void*));
    if (!p) return NULL;
    *(void**)p = g_monitorVtbl;          // object[0] = vtable pointer (COM layout)
    g_monitorRef = 1;
    g_monitor = p;
    return p;
}

// ================= Target =================
static HRESULT Target_QI(void* p, REFIID riid, void** out) {
    if (!out) return E_INVALIDARG;
    if (same_guid(riid, &SID_IUnknown) || same_guid(riid, &SID_IDisplayTarget) || same_guid(riid, &SID_IAgileObject)
        || same_guid(riid, &SID_IInspectable)) { *out = p; InterlockedIncrement(&g_targetRef); return S_OK; }
    *out = NULL; return E_NOINTERFACE;
}
static ULONG Target_AddRef(void* p) { return (ULONG)InterlockedIncrement(&g_targetRef); }
static ULONG Target_Release(void* p) {
    LONG r = InterlockedDecrement(&g_targetRef);
    if (r <= 0) { CoTaskMemFree(p); g_target = NULL; }
    return (ULONG)r;
}
static HRESULT Target_GetIsConnected(void* p, BOOL* out) { *out = TRUE; TRACE(L"[stub] Target_GetIsConnected -> TRUE\n"); return S_OK; }
static HRESULT Target_TryGetMonitor(void* p, void** out) {
    if (!g_monitor) g_monitor = monitor_create();
    if (!g_monitor) return E_OUTOFMEMORY;
    *out = g_monitor;
    ((ULONG(*)(void*))((void**)*(void**)g_monitor)[1])(g_monitor); // AddRef
    TRACE(L"[stub] Target_TryGetMonitor -> monitor %p\n", g_monitor);
    return S_OK;
}

static const void* g_targetVtbl[32];

static void* target_create(void) {
    void** v = (void**)g_targetVtbl;
    fill_notimpl(v, 32);
    v[0] = Target_QI; v[1] = Target_AddRef; v[2] = Target_Release;
    v[3] = Insp_GetIids; v[4] = Insp_GetRuntimeClassName; v[5] = Insp_GetTrustLevel;
    v[9] = Target_GetIsConnected;  // IsConnected
    v[15] = Target_TryGetMonitor;  // TryGetMonitor
    void* p = CoTaskMemAlloc(sizeof(void*));
    if (!p) return NULL;
    *(void**)p = g_targetVtbl;
    g_targetRef = 1;
    g_target = p;
    return p;
}

// ================= Collection =================
static HRESULT Collection_QI(void* p, REFIID riid, void** out) {
    if (!out) return E_INVALIDARG;
    if (same_guid(riid, &SID_IUnknown) || same_guid(riid, &SID_IVectorView1Target) || same_guid(riid, &SID_IAgileObject)
        || same_guid(riid, &SID_IInspectable)) { *out = p; InterlockedIncrement(&g_collectionRef); return S_OK; }
    *out = NULL; return E_NOINTERFACE;
}
static ULONG Collection_AddRef(void* p) { return (ULONG)InterlockedIncrement(&g_collectionRef); }
static ULONG Collection_Release(void* p) {
    LONG r = InterlockedDecrement(&g_collectionRef);
    if (r <= 0) { CoTaskMemFree(p); g_collection = NULL; }
    return (ULONG)r;
}
static HRESULT Collection_get_Size(void* p, UINT32* out) { *out = 1; TRACE(L"[stub] Collection_get_Size -> 1\n"); return S_OK; }
static HRESULT Collection_GetAt(void* p, UINT32 idx, void** out) {
    if (idx != 0) return E_INVALIDARG; // out-of-range index (never happens: engine asks for 0)
    if (!g_target) g_target = target_create();
    if (!g_target) return E_OUTOFMEMORY;
    *out = g_target;
    ((ULONG(*)(void*))((void**)*(void**)g_target)[1])(g_target); // AddRef
    TRACE(L"[stub] Collection_GetAt(0) -> target %p\n", g_target);
    return S_OK;
}

static const void* g_collectionVtbl[32];

static void* collection_create(void) {
    void** v = (void**)g_collectionVtbl;
    fill_notimpl(v, 32);
    v[0] = Collection_QI; v[1] = Collection_AddRef; v[2] = Collection_Release;
    v[3] = Insp_GetIids; v[4] = Insp_GetRuntimeClassName; v[5] = Insp_GetTrustLevel;
    v[6] = Collection_GetAt;    // GetAt
    v[7] = Collection_get_Size; // get_Size
    void* p = CoTaskMemAlloc(sizeof(void*));
    if (!p) return NULL;
    *(void**)p = g_collectionVtbl;
    g_collectionRef = 1;
    g_collection = p;
    return p;
}

// ================= Manager =================
static HRESULT Manager_QI(void* p, REFIID riid, void** out) {
    if (!out) return E_INVALIDARG;
    TRACE(L"[stub] Manager_QI(%08x...)\n", riid->Data1);
    if (same_guid(riid, &SID_IUnknown) || same_guid(riid, &SID_IDisplayManager) || same_guid(riid, &SID_IAgileObject)
        || same_guid(riid, &SID_IInspectable)) { *out = p; InterlockedIncrement(&g_managerRef); return S_OK; }
    *out = NULL; return E_NOINTERFACE;
}
static ULONG Manager_AddRef(void* p) { TRACE(L"[stub] Manager_AddRef\n"); return (ULONG)InterlockedIncrement(&g_managerRef); }
static ULONG Manager_Release(void* p) {
    TRACE(L"[stub] Manager_Release\n");
    LONG r = InterlockedDecrement(&g_managerRef);
    if (r <= 0) { CoTaskMemFree(p); g_manager = NULL; }
    return (ULONG)r;
}
static HRESULT Manager_GetCurrentTargets(void* p, void** out) {
    TRACE(L"[stub] Manager_GetCurrentTargets ENTER p=%p out=%p\n", p, out);
    if (!g_collection) g_collection = collection_create();
    if (!g_collection) { TRACE(L"[stub]   collection_create FAILED\n"); return E_OUTOFMEMORY; }
    *out = g_collection;
    ((ULONG(*)(void*))((void**)*(void**)g_collection)[1])(g_collection); // AddRef
    TRACE(L"[stub] Manager_GetCurrentTargets -> collection %p\n", g_collection);
    return S_OK;
}

static const void* g_managerVtbl[32];

static void* manager_create(void) {
    void** v = (void**)g_managerVtbl;
    fill_notimpl(v, 32);
    v[0] = Manager_QI; v[1] = Manager_AddRef; v[2] = Manager_Release;
    v[3] = Insp_GetIids; v[4] = Insp_GetRuntimeClassName; v[5] = Insp_GetTrustLevel;
    v[6] = Manager_GetCurrentTargets; // GetCurrentTargets
    void* p = CoTaskMemAlloc(sizeof(void*));
    if (!p) return NULL;
    *(void**)p = g_managerVtbl;
    g_managerRef = 1;
    g_manager = p;
    return p;
}

// ================= Factory =================
static HRESULT Factory_QI(void* p, REFIID riid, void** out) {
    if (!out) return E_INVALIDARG;
    TRACE(L"[stub] Factory_QI(%08x...)\n", riid->Data1);
    if (same_guid(riid, &SID_IAgileObject) || same_guid(riid, &SID_IUnknown) || same_guid(riid, &SID_IActivationFactory)
        || same_guid(riid, &SID_IDisplayManagerStatics) || same_guid(riid, &SID_IInspectable)) {
        *out = p; InterlockedIncrement(&g_factoryRef); return S_OK;
    }
    *out = NULL; return E_NOINTERFACE;
}
static ULONG Factory_AddRef(void* p) { return (ULONG)InterlockedIncrement(&g_factoryRef); }
static ULONG Factory_Release(void* p) {
    LONG r = InterlockedDecrement(&g_factoryRef);
    if (r <= 0) { CoTaskMemFree(p); }
    return (ULONG)r;
}
static HRESULT Factory_Create(UINT32 options, void** out);
// Slot 6 serves both IActivationFactory::ActivateInstance(IInspectable** out)
// and IDisplayManagerStatics::Create(UINT32 options, T** out). The engine's
// acquisition wrapper calls it with (options=1, &out) -> a=1, b=&out.
// RoActivateInstance calls it with (out) -> a=&out (pointer), r8 unused.
static HRESULT Factory_Slot6(void* p, UINT64 a, void** b) {
    TRACE(L"[stub] Factory_Slot6(a=%llu)\n", (unsigned long long)a);
    if (a <= 1) return Factory_Create((UINT32)a, b);
    return Factory_Create(1, (void**)a); // ActivateInstance: out is rdx (a)
}
static HRESULT Factory_Create(UINT32 options, void** out) {
    if (!out) return E_INVALIDARG;
    if (!g_manager) g_manager = manager_create();
    if (!g_manager) return E_OUTOFMEMORY;
    *out = g_manager;
    ((ULONG(*)(void*))((void**)*(void**)g_manager)[1])(g_manager); // AddRef
    TRACE(L"[stub] Factory_Create(options=%u) -> manager %p\n", options, g_manager);
    return S_OK;
}

static const void* g_factoryVtbl[32];

HRESULT WINAPI DllGetActivationFactory(HSTRING classId, void** factory) {
    setvbuf(stdout, NULL, _IONBF, 0);
    load_friendly_name();
    TRACE(L"[stub] DllGetActivationFactory: class len=%u edidSize=%u\n", WindowsGetStringLen(classId), g_edidSize);
    void** v = (void**)g_factoryVtbl;
    fill_notimpl(v, 32);
    v[0] = Factory_QI; v[1] = Factory_AddRef; v[2] = Factory_Release;
    v[3] = Insp_GetIids; v[4] = Insp_GetRuntimeClassName; v[5] = Insp_GetTrustLevel;
    v[6] = Factory_Slot6; // ActivateInstance / Create
    void* p = CoTaskMemAlloc(sizeof(void*));
    if (!p) return E_OUTOFMEMORY;
    *(void**)p = g_factoryVtbl;
    g_factoryRef = 1;
    *factory = p;
    return S_OK;
}

BOOL WINAPI DllMain(HINSTANCE h, DWORD reason, LPVOID r) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_hInst = h;
        setvbuf(stdout, NULL, _IONBF, 0);
        TRACE(L"[stub] DllMain ATTACH\n");
        DisableThreadLibraryCalls(h);
    } else if (reason == DLL_PROCESS_DETACH) {
        TRACE(L"[stub] DllMain DETACH\n");
    }
    return TRUE;
}
