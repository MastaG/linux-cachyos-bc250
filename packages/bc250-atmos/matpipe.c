/* matpipe MASK CHANNELS [480] [noobject] < float32 48 kHz interleaved > MAT (IEC 61937, 8 ch 192 kHz S16). Runs under Wine; loads the owner's own encoder files, which are not part of this folder. Build: winegcc -b x86_64-windows -o matpipe-atmos.exe matpipe.c -lole32 -lcombase */
#include <windows.h>
#include <objbase.h>
#include <winstring.h>
#include <stdio.h>
#include <stdlib.h>
#include <io.h>
#include <fcntl.h>
#include <string.h>
typedef HRESULT (WINAPI *Dgaf)(HSTRING, void**);
typedef HRESULT (WINAPI *Act)(void*, void**);
typedef HRESULT (WINAPI *Qi)(void*, const GUID*, void**);
typedef HRESULT (WINAPI *Init)(void*, int, int, int, int, int, void*, void*, void*);
typedef HRESULT (WINAPI *Mix)(void*, float*, UINT32, UINT32, float, int);
typedef HRESULT (WINAPI *Proc)(void*, UINT32, BYTE*, UINT32*);
#define V(p) (*(void***)(p))
#define MAXN 960
static const GUID IID_ENC = {0xdeff1192,0xf581,0x4d77,{0x9c,0x1b,0x3e,0x59,0x6b,0x0c,0xa9,0x89}};
/* One silent sound object with metadata next to the channels: this is what makes a receiver show Dolby Atmos (checked on a Denon AVR-S760H). */
typedef HRESULT (WINAPI *Obj)(void*, void*, void*, void*, const float*, UINT32, float);
typedef struct { void **vt; float pos[3]; BYTE flag; int next; } Reader;
static HRESULT WINAPI r_qi(void *t, const GUID *g, void **o) { (void)t; (void)g; if (o) *o = 0; return E_NOINTERFACE; }
static ULONG WINAPI r_ref(void *t) { (void)t; return 2; }
static HRESULT WINAPI r_open(void *t, UINT16 *frames, UINT16 *items) { ((Reader*)t)->next = 0; if (frames) *frames = 1; if (items) *items = 2; return S_OK; }
static HRESULT WINAPI r_item(void *t, UINT8 *n, UINT16 *off) { ((Reader*)t)->next = 0; if (n) *n = 2; if (off) *off = 0; return S_OK; }
static HRESULT WINAPI r_cmd(void *t, UINT8 *id, void **d, UINT32 *n) {
    Reader *r = t;
    switch (r->next++) { case 0: *id = 0xc8; *d = r->pos; *n = 12; return S_OK; case 1: *id = 0x08; *d = &r->flag; *n = 1; return S_OK; default: return E_FAIL; }
}
static void *r_vt[6] = {r_qi, r_ref, r_ref, r_open, r_item, r_cmd};
typedef struct { int id, res, type, flags; UINT32 meta; float r1, r2, gain; } Desc;
int main(int c, char** v) {
    int mask = c > 1 ? strtol(v[1], 0, 0) : 0x1FE, nch = c > 2 ? atoi(v[2]) : 8;
    int N = c > 3 ? atoi(v[3]) : 480; static float pcm[MAXN * 16]; static BYTE out[MAXN * 64]; BYTE blob[16] = {0};
    void *f = 0, *i = 0, *e = 0; HSTRING s; HRESULT hr; unsigned long long blocks = 0; LARGE_INTEGER q, a, b; long long worst = 0, sum = 0;
    if (nch < 1 || nch > 16 || N < 1 || N > MAXN) return 2;
    /* the display helper prints to stdout: keep the real stdout for the stream, send its text to stderr */
    int raw = _dup(1); _dup2(2, 1); _setmode(raw, _O_BINARY); _setmode(0, _O_BINARY);
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    HMODULE h = LoadLibraryA("DolbyMatEnc.dll"); if (!h) { fprintf(stderr, "no encoder dll\n"); return 1; }
    Dgaf g = (Dgaf)GetProcAddress(h, "DllGetActivationFactory");
    WindowsCreateString(L"Dolby.DolbyMatEncoder", 21, &s);
    if (!g || (hr = g(s, &f)) || (hr = ((Act)V(f)[6])(f, &i)) || (hr = ((Qi)V(i)[0])(i, &IID_ENC, &e))) { fprintf(stderr, "encoder not available\n"); return 1; }
    hr = ((Init)V(e)[3])(e, N, 48000, mask, 8, 0, i, blob, NULL);
    Reader rd = {r_vt, {0, 1, 0}, 1, 0}; UINT32 cfg[8] = {0, 0, 0, 2}; static float quiet[MAXN]; int object = !(c > 4 && !strcmp(v[4], "noobject"));
    if (object && N > 480) { fprintf(stderr, "objects need blocks of 480 frames or less\n"); return 2; } /* the encoder refuses them (887c00a3) */
    if (hr) { fprintf(stderr, "Initialize %08lx\n", (unsigned long)hr); return 1; }
    QueryPerformanceFrequency(&q);
    for (;;) {
        size_t want = sizeof(float) * N * nch, have = 0; int r;
        while (have < want && (r = _read(0, (char*)pcm + have, (unsigned)(want - have))) > 0) have += r;
        if (have < want) break;
        QueryPerformanceCounter(&a);
        UINT32 got = 0; Desc d = {1, 0, 1, 2, 1, 0, 0, 1.0f};
        if ((hr = ((Mix)V(e)[6])(e, pcm, N, nch, 1.0f, 0)) || (object && (hr = ((Obj)V(e)[5])(e, cfg, &d, &rd, quiet, N, 1.0f))) || (hr = ((Proc)V(e)[7])(e, N * 64, out, &got))) { fprintf(stderr, "block %llu: %08lx\n", blocks, (unsigned long)hr); return 1; }
        QueryPerformanceCounter(&b); b.QuadPart -= a.QuadPart; sum += b.QuadPart; if (b.QuadPart > worst) worst = b.QuadPart;
        for (UINT32 o = 0; o < got;) { r = _write(raw, out + o, got - o); if (r <= 0) return 0; o += r; }
        blocks++;
    }
    if (blocks) fprintf(stderr, "%llu blocks, average %.1f us, worst %.1f us\n", blocks, 1e6 * sum / q.QuadPart / blocks, 1e6 * worst / q.QuadPart);
    return 0;
}
