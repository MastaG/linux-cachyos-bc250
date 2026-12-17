// SPDX-License-Identifier: MIT
/*
 * winmap-test: user-space self-test of DRM_IOCTL_AMDGPU_BC250_WINMAP
 * (patches/linux-cachyos/0044-bc250-amdgpu-window-map.patch).
 *
 * Build against the patched kernel's exported headers (make headers_install):
 *   cc -O2 -Wall -I<INSTALL_HDR_PATH>/include -o winmap-test winmap-test.c
 * Run, as a user with access to the render node, nothing else using the fd:
 *   ./winmap-test [-d /dev/dri/renderD128] [-b] [-g|-G]   (-b: short benchmark)
 * -g: also read through the window with the GPU (SDMA copies, see
 * gpu_read_through()): a map after a PRT unmap of its 2 MiB block in one batch;
 * -G: and after a clear of its block. On a kernel that writes such a batch's
 * page tables wrongly these reads are GPU VM faults (dmesg; the copy reads
 * the dummy page); run them with no game running.
 * Exit: 0 all checks passed, 1 a check failed, 77 the kernel has no winmap.
 *
 * What it checks, all on the CPU side or through existing ioctls:
 *  - QUERY, CREATE / DESTROY argument checks, mmap() of the window;
 *  - BATCH: CPU contents through the window equal the BO's own mapping
 *    (both directions), protections (SIGSEGV on unmapped pages and on writes
 *    to read-only pieces), partial unmaps, replaces, PRT unmaps, argument
 *    errors with nothing changed, the timeline syncobj;
 *  - GPU side: the GPU VM mappings each BO has afterwards, read back with
 *    AMDGPU_GEM_OP_GET_MAPPING_INFO (address, size, offset). This is the
 *    driver's mapping list, not what the GPU reads: see the end of the file;
 *  - the mapping refuses munmap of a part, mprotect, mremap, MADV_DONTNEED,
 *    MADV_DOFORK, and is absent in a fork()ed child; a child cannot change
 *    the window's CPU side (ENXIO); /proc/self/mem reads through it;
 *  - munmap of the window drops its CPU side and keeps the GPU mappings.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <drm/amdgpu_drm.h>

#define KiB ((uint64_t)1 << 10)
#define MiB ((uint64_t)1 << 20)
#define PG ((uint64_t)4096)

static int fd = -1;
static int fails, passes;

#define CHECK(cond, ...)						\
	do {								\
		if (cond) {						\
			passes++;					\
		} else {						\
			fails++;					\
			printf("FAIL %s:%d: ", __func__, __LINE__);	\
			printf(__VA_ARGS__);				\
			printf("\n");					\
		}							\
	} while (0)

static int xioctl(unsigned long req, void *arg)
{
	int r;

	do {
		r = ioctl(fd, req, arg);
	} while (r == -1 && (errno == EINTR || errno == EAGAIN));
	return r ? -errno : 0;
}

/* winmap ioctl: no retry, EINTR means "partly done" for BATCH */
static int wm(struct drm_amdgpu_bc250_winmap *a)
{
	return ioctl(fd, DRM_IOCTL_AMDGPU_BC250_WINMAP, a) ? -errno : 0;
}

/* ---- SIGSEGV probing ---------------------------------------------------- */

static sigjmp_buf probe_jmp;
static volatile sig_atomic_t probing;

static void on_segv(int sig)
{
	if (probing)
		siglongjmp(probe_jmp, 1);
	signal(sig, SIG_DFL);
	raise(sig);
}

/* 0: the access worked (value in *v for reads), 1: SIGSEGV or SIGBUS */
static int probe(volatile uint64_t *p, int write, uint64_t *v)
{
	if (sigsetjmp(probe_jmp, 1)) {
		probing = 0;
		return 1;
	}
	probing = 1;
	if (write)
		*p = *v;
	else
		*v = *p;
	probing = 0;
	return 0;
}

static uint64_t rd(uint64_t va, int *segv)
{
	uint64_t v = 0;

	*segv = probe((volatile uint64_t *)(uintptr_t)va, 0, &v);
	return v;
}

/* ---- GEM helpers ---------------------------------------------------------- */

static uint32_t bo_create(uint64_t size, uint64_t domains, uint64_t flags)
{
	union drm_amdgpu_gem_create a = { 0 };

	a.in.bo_size = size;
	a.in.alignment = 2 * MiB;
	a.in.domains = domains;
	a.in.domain_flags = flags;
	if (xioctl(DRM_IOCTL_AMDGPU_GEM_CREATE, &a))
		return 0;
	return a.out.handle;
}

static uint64_t *bo_cpu(uint32_t h, uint64_t size)
{
	union drm_amdgpu_gem_mmap m = { 0 };
	void *p;

	m.in.handle = h;
	if (xioctl(DRM_IOCTL_AMDGPU_GEM_MMAP, &m))
		return NULL;
	p = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, m.out.addr_ptr);
	return p == MAP_FAILED ? NULL : p;
}

static void bo_close(uint32_t h)
{
	struct drm_gem_close c = { .handle = h };

	xioctl(DRM_IOCTL_GEM_CLOSE, &c);
}

/* the BO's GPU VM mappings; returns the count (entries beyond max dropped) */
static int bo_maps(uint32_t h, struct drm_amdgpu_gem_vm_entry *e, int max)
{
	struct drm_amdgpu_gem_op op = { 0 };
	int r;

	op.handle = h;
	op.op = AMDGPU_GEM_OP_GET_MAPPING_INFO;
	op.value = (uintptr_t)e;
	op.num_entries = max;
	r = xioctl(DRM_IOCTL_AMDGPU_GEM_OP, &op);
	if (r)
		return r;
	return op.num_entries;
}

static int bo_has_map(uint32_t h, uint64_t va, uint64_t size, uint64_t off)
{
	struct drm_amdgpu_gem_vm_entry e[64];
	int n = bo_maps(h, e, 64), i;

	for (i = 0; i < n && i < 64; i++)
		if (e[i].addr == va && e[i].size == size && e[i].offset == off)
			return 1;
	return 0;
}

static void bo_print_maps(const char *name, uint32_t h)
{
	struct drm_amdgpu_gem_vm_entry e[64];
	int n = bo_maps(h, e, 64), i;

	printf("  %s GPU mappings: %d\n", name, n);
	for (i = 0; i < n && i < 64; i++)
		printf("    va 0x%" PRIx64 " size 0x%" PRIx64 " offset 0x%" PRIx64
		       " flags 0x%" PRIx64 "\n", (uint64_t)e[i].addr,
		       (uint64_t)e[i].size, (uint64_t)e[i].offset,
		       (uint64_t)e[i].flags);
}

/* ---- winmap helpers ------------------------------------------------------- */

static struct drm_amdgpu_bc250_winmap_op op_map(uint64_t va, uint64_t size,
						uint32_t h, uint64_t off,
						uint32_t cpu, uint32_t gpu)
{
	struct drm_amdgpu_bc250_winmap_op o = { 0 };

	o.op = AMDGPU_BC250_WINMAP_OP_MAP;
	o.va = va;
	o.size = size;
	o.handle = h;
	o.offset = off;
	o.flags = cpu;
	o.gpu_flags = gpu;
	return o;
}

static struct drm_amdgpu_bc250_winmap_op op_unmap(uint64_t va, uint64_t size,
						  uint32_t gpu)
{
	struct drm_amdgpu_bc250_winmap_op o = { 0 };

	o.op = AMDGPU_BC250_WINMAP_OP_UNMAP;
	o.va = va;
	o.size = size;
	o.gpu_flags = gpu;
	return o;
}

static int batch(uint32_t win, struct drm_amdgpu_bc250_winmap_op *ops,
		 uint32_t n, struct drm_amdgpu_bc250_winmap_batch *out)
{
	struct drm_amdgpu_bc250_winmap a = { 0 };
	int r;

	a.op = AMDGPU_BC250_WINMAP_BATCH;
	a.u.batch.ops = (uintptr_t)ops;
	a.u.batch.num_ops = n;
	a.u.batch.window = win;
	r = wm(&a);
	if (out)
		*out = a.u.batch;
	return r;
}

static int create(uint64_t va, uint64_t size, uint32_t *win, uint64_t *off)
{
	struct drm_amdgpu_bc250_winmap a = { 0 };
	int r;

	a.op = AMDGPU_BC250_WINMAP_CREATE;
	a.u.create.va = va;
	a.u.create.size = size;
	r = wm(&a);
	if (!r) {
		*win = a.u.create.window;
		*off = a.u.create.mmap_offset;
	}
	return r;
}

static int destroy(uint32_t win)
{
	struct drm_amdgpu_bc250_winmap a = { 0 };

	a.op = AMDGPU_BC250_WINMAP_DESTROY;
	a.u.destroy.window = win;
	return wm(&a);
}

/* a free, 2 MiB aligned CPU range */
static uint64_t free_range(uint64_t size)
{
	void *p = mmap(NULL, size + 2 * MiB, PROT_NONE,
		       MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
	uint64_t va;

	if (p == MAP_FAILED)
		return 0;
	munmap(p, size + 2 * MiB);
	va = ((uintptr_t)p + 2 * MiB - 1) & ~(2 * MiB - 1);
	return va;
}

static double now_us(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e6 + t.tv_nsec / 1e3;
}

#define PAT_A(pg) (0xA000000000000000ULL | (pg))
#define PAT_B(pg) (0xB000000000000000ULL | (pg))
#define RW_GPU (AMDGPU_VM_PAGE_READABLE | AMDGPU_VM_PAGE_WRITEABLE)
#define R_CPU AMDGPU_BC250_WINMAP_CPU_READ
#define RW_CPU (AMDGPU_BC250_WINMAP_CPU_READ | AMDGPU_BC250_WINMAP_CPU_WRITE)

/* ---- GPU read-through (-g / -G) -------------------------------------------- */

/*
 * An SDMA COPY_LINEAR from a window GPU address into a result BO, through the
 * page tables the batches wrote. All BOs are VM_ALWAYS_VALID, so the CS needs
 * no BO list; the CS waits for the VM's page-table updates (vm->last_update).
 */
struct gpu_rd {
	uint32_t ctx, ib, dst;
	uint32_t *ib_cpu;
	uint64_t *dst_cpu;
	uint64_t ib_va, dst_va;
};

static int gem_va_map(uint32_t h, uint64_t va, uint64_t size)
{
	struct drm_amdgpu_gem_va a = { 0 };

	a.handle = h;
	a.operation = AMDGPU_VA_OP_MAP;
	a.flags = AMDGPU_VM_PAGE_READABLE | AMDGPU_VM_PAGE_WRITEABLE |
		  AMDGPU_VM_PAGE_EXECUTABLE;
	a.va_address = va;
	a.map_size = size;
	return xioctl(DRM_IOCTL_AMDGPU_GEM_VA, &a);
}

static int gpu_rd_init(struct gpu_rd *g)
{
	union drm_amdgpu_ctx c = { 0 };

	c.in.op = AMDGPU_CTX_OP_ALLOC_CTX;
	if (xioctl(DRM_IOCTL_AMDGPU_CTX, &c))
		return -1;
	g->ctx = c.out.alloc.ctx_id;
	g->ib = bo_create(2 * MiB, AMDGPU_GEM_DOMAIN_GTT, AMDGPU_GEM_CREATE_VM_ALWAYS_VALID);
	g->dst = bo_create(2 * MiB, AMDGPU_GEM_DOMAIN_GTT, AMDGPU_GEM_CREATE_VM_ALWAYS_VALID);
	if (!g->ib || !g->dst)
		return -1;
	g->ib_cpu = (uint32_t *)bo_cpu(g->ib, 2 * MiB);
	g->dst_cpu = bo_cpu(g->dst, 2 * MiB);
	g->ib_va = free_range(4 * MiB);
	g->dst_va = g->ib_va + 2 * MiB;
	if (!g->ib_cpu || !g->dst_cpu || !g->ib_va)
		return -1;
	if (gem_va_map(g->ib, g->ib_va, 2 * MiB) || gem_va_map(g->dst, g->dst_va, 2 * MiB))
		return -1;
	return 0;
}

/* copy @size bytes from GPU address @src into the result BO; 0 or -errno/-ETIME */
static int gpu_rd_copy(struct gpu_rd *g, uint64_t src, uint32_t size)
{
	struct drm_amdgpu_cs_chunk_ib ib = { 0 };
	struct drm_amdgpu_cs_chunk ch = { 0 };
	union drm_amdgpu_cs cs = { 0 };
	union drm_amdgpu_wait_cs w = { 0 };
	uint64_t chp = (uintptr_t)&ch;
	struct timespec t;
	uint32_t *p = g->ib_cpu;
	int r;

	memset(g->dst_cpu, 0xEE, size);
	p[0] = 1;			/* SDMA_OP_COPY, SDMA_SUBOP_COPY_LINEAR */
	p[1] = size - 1;
	p[2] = 0;
	p[3] = (uint32_t)src;
	p[4] = (uint32_t)(src >> 32);
	p[5] = (uint32_t)g->dst_va;
	p[6] = (uint32_t)(g->dst_va >> 32);
	p[7] = 0;			/* SDMA_OP_NOP: pad to 8 dw */
	__sync_synchronize();

	ib.va_start = g->ib_va;
	ib.ib_bytes = 8 * 4;
	ib.ip_type = AMDGPU_HW_IP_DMA;
	ch.chunk_id = AMDGPU_CHUNK_ID_IB;
	ch.length_dw = sizeof(ib) / 4;
	ch.chunk_data = (uintptr_t)&ib;
	cs.in.ctx_id = g->ctx;
	cs.in.num_chunks = 1;
	cs.in.chunks = (uintptr_t)&chp;
	r = xioctl(DRM_IOCTL_AMDGPU_CS, &cs);
	if (r)
		return r;

	clock_gettime(CLOCK_MONOTONIC, &t);
	w.in.handle = cs.out.handle;
	w.in.timeout = (t.tv_sec + 2) * 1000000000ULL + t.tv_nsec;
	w.in.ip_type = AMDGPU_HW_IP_DMA;
	w.in.ctx_id = g->ctx;
	r = xioctl(DRM_IOCTL_AMDGPU_WAIT_CS, &w);
	if (r)
		return r;
	return w.out.status ? -ETIME : 0;
}

/* pages of the result BO that differ from @want (NULL: all zero) */
static int gpu_rd_diff(struct gpu_rd *g, const uint64_t *want, uint32_t size)
{
	uint32_t i, bad = 0;

	for (i = 0; i < size / 8; i += PG / 8)
		bad += want ? g->dst_cpu[i] != want[i] : g->dst_cpu[i] != 0;
	return bad;
}

/*
 * The batch shapes the PPSA38500 run failed on with the one-job page-table batch
 * (v2): a range whose clear or PRT unmap releases a page table (all of a
 * 2 MiB block written as one leaf entry), then, in the same batch, a map
 * inside that block. Each read-through is preceded by 32 x 64 KiB maps over
 * the block, so it has a page table to release. GPU-side ops only.
 */
static void gpu_read_through(uint32_t win, uint64_t region, int with_clear)
{
	const uint32_t gpu_only = AMDGPU_BC250_WINMAP_SKIP_CPU;
	struct drm_amdgpu_bc250_winmap_op o[33];
	struct drm_amdgpu_bc250_winmap_batch out;
	struct gpu_rd g = { 0 };
	uint64_t *s_cpu;
	uint32_t s, i;
	int r, bad;

	s = bo_create(2 * MiB, AMDGPU_GEM_DOMAIN_GTT, AMDGPU_GEM_CREATE_VM_ALWAYS_VALID);
	s_cpu = s ? bo_cpu(s, 2 * MiB) : NULL;
	CHECK(s_cpu && !gpu_rd_init(&g), "GPU read-through setup");
	if (!s_cpu || !g.dst_cpu)
		return;
	for (i = 0; i < 2 * MiB / 8; i++)
		s_cpu[i] = 0xC000000000000000ULL | i;

#define PIECES()							\
	do {								\
		for (i = 0; i < 32; i++)				\
			o[i] = op_map(region + i * 64 * KiB, 64 * KiB, s,	\
				      i * 64 * KiB, gpu_only, RW_GPU);	\
		r = batch(win, o, 32, &out);				\
		CHECK(r == 0, "32 GPU pieces: %d", r);			\
	} while (0)

	/* control: plain pieces read back through the GPU */
	PIECES();
	r = gpu_rd_copy(&g, region + 64 * KiB, 64 * KiB);
	bad = r ? -1 : gpu_rd_diff(&g, s_cpu + 64 * KiB / 8, 64 * KiB);
	CHECK(r == 0 && bad == 0, "GPU read of a 64 KiB piece: cs %d, %d bad pages", r, bad);

	/* PRT unmap of the block, then a map inside it, one batch */
	o[0] = op_unmap(region, 2 * MiB, AMDGPU_VM_PAGE_PRT);
	o[0].flags = gpu_only;
	o[1] = op_map(region + 128 * KiB, 64 * KiB, s, 1 * MiB, gpu_only, RW_GPU);
	r = batch(win, o, 2, &out);
	CHECK(r == 0, "PRT unmap + map: %d", r);
	r = gpu_rd_copy(&g, region + 128 * KiB, 64 * KiB);
	bad = r ? -1 : gpu_rd_diff(&g, s_cpu + 1 * MiB / 8, 64 * KiB);
	CHECK(r == 0 && bad == 0, "GPU read of a map after a PRT unmap of its block, one batch: cs %d, %d bad pages", r, bad);
	r = gpu_rd_copy(&g, region + 256 * KiB, 64 * KiB);
	bad = r ? -1 : gpu_rd_diff(&g, NULL, 64 * KiB);
	CHECK(r == 0 && bad == 0, "GPU read of the PRT part (zeros): cs %d, %d bad pages", r, bad);

	if (with_clear) {
		/* clear of the block, then a map inside it: a wrong page table
		 * here is a GPU VM fault (logged in dmesg) */
		PIECES();
		o[0] = op_unmap(region, 2 * MiB, 0);
		o[0].flags = gpu_only;
		o[1] = op_map(region + 64 * KiB, 64 * KiB, s, 1536 * KiB, gpu_only, RW_GPU);
		r = batch(win, o, 2, &out);
		CHECK(r == 0, "clear + map: %d", r);
		r = gpu_rd_copy(&g, region + 64 * KiB, 64 * KiB);
		bad = r ? -1 : gpu_rd_diff(&g, s_cpu + 1536 * KiB / 8, 64 * KiB);
		CHECK(r == 0 && bad == 0, "GPU read of a map after a clear of its block, one batch: cs %d, %d bad pages", r, bad);
	}
#undef PIECES

	o[0] = op_unmap(region, 2 * MiB, 0);
	o[0].flags = gpu_only;
	CHECK(batch(win, o, 1, &out) == 0, "GPU read-through cleanup");
	bo_close(g.ib);
	bo_close(g.dst);
	bo_close(s);
	{
		union drm_amdgpu_ctx c = { 0 };

		c.in.op = AMDGPU_CTX_OP_FREE_CTX;
		c.in.ctx_id = g.ctx;
		xioctl(DRM_IOCTL_AMDGPU_CTX, &c);
	}
}


int main(int argc, char **argv)
{
	const char *dev = "/dev/dri/renderD128";
	const uint64_t bo_size = 16 * MiB, W = 64 * MiB;
	struct drm_amdgpu_bc250_winmap q = { 0 };
	struct drm_amdgpu_bc250_winmap_batch out;
	struct drm_amdgpu_bc250_winmap_op ops[8];
	uint64_t *a_cpu, *b_cpu, va, off, v, i;
	uint32_t a, b, c, win, win2;
	int bench = 0, gpu = 0, opt, r, segv;
	void *m;

	while ((opt = getopt(argc, argv, "d:bgG")) != -1) {
		if (opt == 'd')
			dev = optarg;
		else if (opt == 'b')
			bench = 1;
		else if (opt == 'g')
			gpu = gpu > 1 ? gpu : 1;
		else if (opt == 'G')
			gpu = 2;
		else
			return 2;
	}

	signal(SIGSEGV, on_segv);
	signal(SIGBUS, on_segv);

	fd = open(dev, O_RDWR | O_CLOEXEC);
	if (fd < 0) {
		perror(dev);
		return 2;
	}

	/* --- QUERY ----------------------------------------------------------- */
	q.op = AMDGPU_BC250_WINMAP_QUERY;
	r = wm(&q);
	if (r == -EINVAL || r == -ENOTTY) {
		printf("SKIP: no DRM_IOCTL_AMDGPU_BC250_WINMAP here (%d)\n", r);
		return 77;
	}
	CHECK(r == 0, "QUERY: %d", r);
	printf("winmap v%u enabled=%u max_windows=%u max_ops=%u max_size=%" PRIu64
	       " MiB max_pinned=%" PRIu64 " MiB\n", q.u.query.version,
	       q.u.query.enabled, q.u.query.max_windows, q.u.query.max_ops,
	       (uint64_t)q.u.query.max_size / MiB,
	       (uint64_t)q.u.query.max_pinned / MiB);
	if (!q.u.query.enabled) {
		printf("SKIP: amdgpu.bc250_winmap=0\n");
		return 77;
	}

	/* --- objects --------------------------------------------------------- */
	a = bo_create(bo_size, AMDGPU_GEM_DOMAIN_GTT, AMDGPU_GEM_CREATE_VM_ALWAYS_VALID);
	b = bo_create(bo_size, AMDGPU_GEM_DOMAIN_GTT,
		      AMDGPU_GEM_CREATE_VM_ALWAYS_VALID | AMDGPU_GEM_CREATE_CPU_GTT_USWC);
	c = bo_create(bo_size, AMDGPU_GEM_DOMAIN_GTT, 0);	/* not always valid */
	CHECK(a && b && c, "GEM_CREATE");
	a_cpu = bo_cpu(a, bo_size);
	b_cpu = bo_cpu(b, bo_size);
	CHECK(a_cpu && b_cpu, "BO mmap");
	if (!a || !b || !c || !a_cpu || !b_cpu)
		goto out;
	for (i = 0; i < bo_size / PG; i++) {
		a_cpu[i * PG / 8] = PAT_A(i);
		b_cpu[i * PG / 8] = PAT_B(i);
	}

	/* --- CREATE ---------------------------------------------------------- */
	va = free_range(W);
	CHECK(va, "no free range");
	CHECK(create(va + PG / 2, W, &win, &off) == -EINVAL, "unaligned va");
	CHECK(create(va, 0, &win, &off) == -EINVAL, "size 0");
	CHECK(create(va, q.u.query.max_size + PG, &win, &off) == -EINVAL, "size > max");
	CHECK(create(PG, W, &win, &off) == -EINVAL, "va in reserved bottom");
	r = create(va, W, &win, &off);
	CHECK(r == 0, "CREATE: %d", r);
	if (r)
		goto out;
	CHECK(create(va + W / 2, W, &win2, &off) == -EEXIST, "overlapping window");
	printf("window %u: va 0x%" PRIx64 " size %" PRIu64 " MiB mmap offset 0x%"
	       PRIx64 "\n", win, va, W / MiB, off);

	/* --- mmap -------------------------------------------------------------- */
	m = mmap((void *)va, W / 2, PROT_READ | PROT_WRITE,
		 MAP_SHARED | MAP_FIXED_NOREPLACE, fd, off);
	CHECK(m == MAP_FAILED && errno == EINVAL, "short mmap accepted");
	if (m != MAP_FAILED)
		munmap(m, W / 2);
	m = mmap((void *)va, W, PROT_READ | PROT_WRITE,
		 MAP_PRIVATE | MAP_FIXED_NOREPLACE, fd, off);
	CHECK(m == MAP_FAILED && errno == EINVAL, "private mmap accepted");
	if (m != MAP_FAILED)
		munmap(m, W);
	m = mmap((void *)va, W, PROT_READ | PROT_WRITE,
		 MAP_SHARED | MAP_FIXED_NOREPLACE, fd, off);
	CHECK(m == (void *)va, "mmap: %s", m == MAP_FAILED ? strerror(errno) : "moved");
	if (m != (void *)va)
		goto out;

	rd(va, &segv);
	CHECK(segv, "empty window readable");

	/* --- BATCH: map ---------------------------------------------------------- */
	ops[0] = op_map(va, 4 * MiB, a, 0, RW_CPU, RW_GPU);
	ops[1] = op_map(va + 8 * MiB, 1 * MiB, b, 1 * MiB, R_CPU, RW_GPU);
	r = batch(win, ops, 2, &out);
	CHECK(r == 0 && out.ops_done == 2 && out.fail_index == ~0u,
	      "map batch: %d done %u fail %u", r, out.ops_done, out.fail_index);
	CHECK(out.cpu_pages_mapped == (4 * MiB + 1 * MiB) / PG &&
	      out.cpu_pages_unmapped == 0, "pages mapped %" PRIu64 " unmapped %" PRIu64,
	      (uint64_t)out.cpu_pages_mapped, (uint64_t)out.cpu_pages_unmapped);

	for (i = 0; i < 4 * MiB / PG; i++) {
		v = rd(va + i * PG, &segv);
		if (segv || v != PAT_A(i))
			break;
	}
	CHECK(i == 4 * MiB / PG, "A through window differs at page %" PRIu64, i);
	for (i = 0; i < 1 * MiB / PG; i++) {
		v = rd(va + 8 * MiB + i * PG, &segv);
		if (segv || v != PAT_B(256 + i))
			break;
	}
	CHECK(i == 1 * MiB / PG, "B through window differs at page %" PRIu64, i);

	v = 0x1234;
	CHECK(!probe((uint64_t *)(va + 3 * PG + 8), 1, &v) && a_cpu[3 * PG / 8 + 1] == 0x1234,
	      "write through window not in BO");
	a_cpu[5 * PG / 8 + 1] = 0x5678;
	CHECK(rd(va + 5 * PG + 8, &segv) == 0x5678 && !segv, "BO write not in window");
	v = 1;
	CHECK(probe((uint64_t *)(va + 8 * MiB), 1, &v), "write to read-only piece worked");
	rd(va + 4 * MiB, &segv);
	CHECK(segv, "gap after A readable");

	CHECK(bo_has_map(a, va, 4 * MiB, 0), "A GPU mapping missing");
	CHECK(bo_has_map(b, va + 8 * MiB, 1 * MiB, 1 * MiB), "B GPU mapping missing");

	/* --- partial unmap, replace ---------------------------------------------- */
	ops[0] = op_unmap(va + 1 * MiB, 1 * MiB, 0);
	r = batch(win, ops, 1, &out);
	CHECK(r == 0 && out.ops_done == 1 && out.cpu_pages_unmapped == 256,
	      "partial unmap: %d unmapped %" PRIu64, r, (uint64_t)out.cpu_pages_unmapped);
	rd(va + 1 * MiB, &segv);
	CHECK(segv, "unmapped middle readable");
	CHECK(rd(va + 1 * MiB - PG, &segv) == PAT_A(255) && !segv, "left fragment");
	CHECK(rd(va + 2 * MiB, &segv) == PAT_A(512) && !segv, "right fragment");
	CHECK(bo_has_map(a, va, 1 * MiB, 0) && bo_has_map(a, va + 2 * MiB, 2 * MiB, 2 * MiB),
	      "A GPU fragments");

	ops[0] = op_map(va, 512 * KiB, b, 0, RW_CPU, RW_GPU);
	r = batch(win, ops, 1, &out);
	CHECK(r == 0 && out.cpu_pages_unmapped == 128 && out.cpu_pages_mapped == 128,
	      "replace: %d", r);
	CHECK(rd(va, &segv) == PAT_B(0) && !segv, "replace: B not at va");
	CHECK(rd(va + 512 * KiB, &segv) == PAT_A(128) && !segv, "replace: A tail");
	CHECK(bo_has_map(b, va, 512 * KiB, 0) && bo_has_map(a, va + 512 * KiB, 512 * KiB, 512 * KiB),
	      "replace: GPU mappings");

	/* --- PRT unmap ------------------------------------------------------------- */
	ops[0] = op_unmap(va + 8 * MiB, 1 * MiB, AMDGPU_VM_PAGE_PRT);
	r = batch(win, ops, 1, &out);
	CHECK(r == 0 && out.cpu_pages_unmapped == 256, "PRT unmap: %d", r);
	rd(va + 8 * MiB, &segv);
	CHECK(segv, "PRT-unmapped range readable");
	CHECK(!bo_has_map(b, va + 8 * MiB, 1 * MiB, 1 * MiB), "B GPU mapping kept");

	/* --- GPU only, CPU only ---------------------------------------------------- */
	ops[0] = op_map(va + 16 * MiB, 1 * MiB, a, 0, AMDGPU_BC250_WINMAP_SKIP_CPU, RW_GPU);
	ops[1] = op_map(va + 20 * MiB, 1 * MiB, a, 0, AMDGPU_BC250_WINMAP_SKIP_GPU | R_CPU, 0);
	r = batch(win, ops, 2, &out);
	CHECK(r == 0 && out.cpu_pages_mapped == 256, "skip flags: %d", r);
	rd(va + 16 * MiB, &segv);
	CHECK(segv && bo_has_map(a, va + 16 * MiB, 1 * MiB, 0), "SKIP_CPU");
	CHECK(rd(va + 20 * MiB, &segv) == PAT_A(0) && !segv &&
	      !bo_has_map(a, va + 20 * MiB, 1 * MiB, 0), "SKIP_GPU");

	/* --- argument errors: nothing may change ---------------------------------- */
	{
		struct { struct drm_amdgpu_bc250_winmap_op o; int err; const char *what; } bad[] = {
			{ op_map(va, PG, a, 0, R_CPU, RW_GPU), 0, "" },
			{ op_map(va + PG / 2, PG, a, 0, R_CPU, RW_GPU), -EINVAL, "unaligned va" },
			{ op_map(va, PG + 1, a, 0, R_CPU, RW_GPU), -EINVAL, "unaligned size" },
			{ op_map(va + W - PG, 2 * PG, a, 0, R_CPU, RW_GPU), -EINVAL, "past window" },
			{ op_map(va - PG, PG, a, 0, R_CPU, RW_GPU), -EINVAL, "before window" },
			{ op_map(va, PG, a, bo_size, R_CPU, RW_GPU), -EINVAL, "past BO" },
			{ op_map(va, PG, c, 0, R_CPU, RW_GPU), -EINVAL, "not always valid" },
			{ op_map(va, PG, 0xdead, 0, R_CPU, RW_GPU), -ENOENT, "bad handle" },
			{ op_map(va, PG, a, 0, AMDGPU_BC250_WINMAP_CPU_WRITE, RW_GPU), -EINVAL, "write without read" },
			{ op_map(va, PG, a, 0, R_CPU | AMDGPU_BC250_WINMAP_CPU_EXEC, RW_GPU), -EACCES, "exec, mapping not PROT_EXEC" },
			{ op_map(va, PG, a, 0, R_CPU, AMDGPU_VM_PAGE_PRT), -EINVAL, "PRT on MAP" },
			{ op_unmap(va, PG, AMDGPU_VM_PAGE_READABLE), -EINVAL, "flags on UNMAP" },
			{ op_map(va, PG, a, 0, AMDGPU_BC250_WINMAP_SKIP_CPU | AMDGPU_BC250_WINMAP_SKIP_GPU, 0), -EINVAL, "skip both" },
		};
		struct drm_amdgpu_bc250_winmap_op two[2];
		unsigned int k;

		two[0] = op_unmap(va, 512 * KiB, 0);	/* would change things */
		for (k = 1; k < sizeof(bad) / sizeof(bad[0]); k++) {
			two[1] = bad[k].o;
			r = batch(win, two, 2, &out);
			CHECK(r == bad[k].err && out.ops_done == 0 && out.fail_index == 1,
			      "%s: %d (want %d) done %u fail %u", bad[k].what, r,
			      bad[k].err, out.ops_done, out.fail_index);
		}
		two[1].op = 7;
		r = batch(win, two, 2, &out);
		CHECK(r == -EINVAL && out.fail_index == 1, "bad op: %d", r);
		CHECK(batch(win, two, 0, &out) == -EINVAL, "0 ops");
		CHECK(batch(win, two, q.u.query.max_ops + 1, &out) == -EINVAL, "too many ops");
		CHECK(batch(win + 1, two, 1, &out) == -ENOENT, "bad window");
		CHECK(rd(va, &segv) == PAT_B(0) && !segv && bo_has_map(b, va, 512 * KiB, 0),
		      "a refused batch changed the window");
	}

	/* --- the mapping's own rules ------------------------------------------- */
	CHECK(munmap((void *)(va + PG), PG) && errno == EINVAL, "partial munmap allowed");
	CHECK(mprotect((void *)va, W, PROT_READ) && errno == EACCES, "mprotect allowed");
	{
		uint64_t nv = free_range(W);

		CHECK(nv && mremap((void *)va, W, W, MREMAP_MAYMOVE | MREMAP_FIXED,
				   (void *)nv) == MAP_FAILED, "mremap allowed");
	}
	CHECK(madvise((void *)va, PG, MADV_DONTNEED) && errno == EINVAL, "MADV_DONTNEED allowed");
	CHECK(madvise((void *)va, W, MADV_DOFORK) && errno == EINVAL, "MADV_DOFORK allowed");
	CHECK(rd(va, &segv) == PAT_B(0) && !segv, "window changed by refused calls");

	{
		int st;
		pid_t pid = fork();

		if (!pid) {
			struct drm_amdgpu_bc250_winmap_op o = op_unmap(va, PG, 0);

			/* not ours: the CPU side belongs to the parent's mm */
			if (batch(win, &o, 1, NULL) != -ENXIO)
				_exit(3);
			signal(SIGSEGV, SIG_DFL);
			(void)*(volatile uint64_t *)va;
			_exit(0);
		}
		waitpid(pid, &st, 0);
		CHECK(WIFSIGNALED(st) && WTERMSIG(st) == SIGSEGV,
		      "fork child: status 0x%x (want SIGSEGV; exit 3 = batch not refused)", st);
		CHECK(rd(va, &segv) == PAT_B(0) && !segv, "window changed by child");
	}

	{
		int mem = open("/proc/self/mem", O_RDONLY);
		uint64_t x = 0;

		CHECK(mem >= 0 && pread(mem, &x, 8, va + 512 * KiB) == 8 && x == PAT_A(128),
		      "/proc/self/mem read 0x%" PRIx64, x);
		CHECK(pread(mem, &x, 8, va + 4 * MiB) < 0, "/proc/self/mem read of a hole");
		close(mem);
	}

	/* --- closing a handle keeps its CPU pieces until they are unmapped ---- */
	{
		uint32_t d = bo_create(2 * MiB, AMDGPU_GEM_DOMAIN_GTT,
				       AMDGPU_GEM_CREATE_VM_ALWAYS_VALID);

		ops[0] = op_map(va + 40 * MiB, 2 * MiB, d, 0, RW_CPU, RW_GPU);
		r = d ? batch(win, ops, 1, &out) : -1;
		CHECK(r == 0, "map D: %d", r);
		v = 0x77;
		CHECK(!probe((uint64_t *)(va + 40 * MiB), 1, &v), "write D");
		bo_close(d);
		CHECK(rd(va + 40 * MiB, &segv) == 0x77 && !segv, "D piece gone with its handle");
		ops[0] = op_unmap(va + 40 * MiB, 2 * MiB, 0);
		r = batch(win, ops, 1, &out);
		CHECK(r == 0 && out.cpu_pages_unmapped == 512, "unmap D: %d", r);
		rd(va + 40 * MiB, &segv);
		CHECK(segv, "D readable after unmap");
	}

	/* --- timeline syncobj -------------------------------------------------- */
	{
		struct drm_syncobj_create sc = { 0 };
		struct drm_syncobj_timeline_wait tw = { 0 };
		struct drm_syncobj_destroy sd = { 0 };
		struct drm_amdgpu_bc250_winmap a2 = { 0 };
		uint64_t point = 1;
		struct timespec t;

		CHECK(!xioctl(DRM_IOCTL_SYNCOBJ_CREATE, &sc), "SYNCOBJ_CREATE");
		ops[0] = op_map(va + 24 * MiB, 2 * MiB, b, 2 * MiB, RW_CPU, RW_GPU);
		a2.op = AMDGPU_BC250_WINMAP_BATCH;
		a2.u.batch.ops = (uintptr_t)ops;
		a2.u.batch.num_ops = 1;
		a2.u.batch.window = win;
		a2.u.batch.vm_timeline_syncobj_out = sc.handle;
		a2.u.batch.vm_timeline_point = point;
		r = wm(&a2);
		CHECK(r == 0, "batch with timeline: %d", r);
		clock_gettime(CLOCK_MONOTONIC, &t);
		tw.handles = (uintptr_t)&sc.handle;
		tw.points = (uintptr_t)&point;
		tw.count_handles = 1;
		tw.timeout_nsec = (t.tv_sec + 2) * 1000000000LL + t.tv_nsec;
		tw.flags = DRM_SYNCOBJ_WAIT_FLAGS_WAIT_FOR_SUBMIT;
		r = xioctl(DRM_IOCTL_SYNCOBJ_TIMELINE_WAIT, &tw);
		CHECK(r == 0, "timeline point not signalled: %d", r);
		sd.handle = sc.handle;
		xioctl(DRM_IOCTL_SYNCOBJ_DESTROY, &sd);
	}

	/* --- GPU read-through (opt-in: it submits SDMA work) ----------------- */
	if (gpu)
		gpu_read_through(win, va + 48 * MiB, gpu > 1);

	/* --- benchmark --------------------------------------------------------- */
	if (bench) {
		enum { K = 32, N = 2000 };
		static struct drm_amdgpu_bc250_winmap_op mo[K], uo[K];
		double t0, tm = 0, tu = 0;
		int n;

		for (n = 0; n < K; n++) {
			mo[n] = op_map(va + 32 * MiB + n * 128 * KiB, 64 * KiB, a,
				       n * 64 * KiB, RW_CPU, RW_GPU);
			uo[n] = op_unmap(va + 32 * MiB + n * 128 * KiB, 64 * KiB,
					 AMDGPU_VM_PAGE_PRT);
		}
		for (n = 0; n < N; n++) {
			t0 = now_us();
			r = batch(win, mo, K, NULL);
			tm += now_us() - t0;
			if (r)
				break;
			t0 = now_us();
			r = batch(win, uo, K, NULL);
			tu += now_us() - t0;
			if (r)
				break;
		}
		CHECK(r == 0, "bench batch: %d", r);
		printf("bench: %d x (batch of %d 64 KiB maps, batch of %d unmaps): "
		       "%.2f us per map, %.2f us per unmap (ioctl time)\n",
		       n, K, K, tm / n / K, tu / n / K);
	}

	{
		char s[256] = "";
		FILE *f = fopen("/sys/module/amdgpu/parameters/bc250_winmap_stats", "r");

		if (f && fgets(s, sizeof(s), f))
			printf("stats (batches,ops,mapped,unmapped,faults,pinned): %s", s);
		if (f)
			fclose(f);
	}
	bo_print_maps("A", a);
	bo_print_maps("B", b);

	/* --- teardown ---------------------------------------------------------- */
	CHECK(!munmap((void *)va, W), "munmap window");
	rd(va + 512 * KiB, &segv);
	CHECK(segv, "readable after munmap");
	CHECK(bo_has_map(a, va + 512 * KiB, 512 * KiB, 512 * KiB), "GPU mapping lost at munmap");
	ops[0] = op_map(va, PG, a, 0, R_CPU, RW_GPU);
	CHECK(batch(win, ops, 1, &out) == -ENXIO, "CPU op on unmapped window");
	CHECK(destroy(win) == 0, "DESTROY");
	CHECK(destroy(win) == -ENOENT, "DESTROY twice");
	bo_close(a);
	bo_close(b);
	bo_close(c);

out:
	printf("%d passed, %d failed\n", passes, fails);
	close(fd);
	return fails ? 1 : 0;
}

/*
 * A GPU-side check (not done here) needs a submission that reads through the
 * window's GPU addresses: e.g. an SDMA COPY_LINEAR (DRM_IOCTL_AMDGPU_CTX,
 * an IB in a GTT BO mapped with GEM_VA, DRM_IOCTL_AMDGPU_CS on
 * AMDGPU_HW_IP_DMA with the IB chunk, DRM_IOCTL_AMDGPU_WAIT_CS) from
 * va + x to a result BO, then compare the result BO with the pattern on the
 * CPU; and the same after a replace and after a PRT unmap (reads of a PRT
 * range return 0). It would test the page table contents and the TLB flush
 * (a stale GPU TLB would copy the old piece), which GET_MAPPING_INFO cannot.
 */
