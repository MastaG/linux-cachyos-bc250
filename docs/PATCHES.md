# Patch sets and hardware details

Everything this repository changes in the kernel and in Mesa, and the hardware
detail behind those changes. For installing and using the packages, see the
[README](../README.md).

---

## Kernel patch sets

Patches are organized per upstream CachyOS source package rather than per kernel version:

```text
patches/linux-cachyos/
patches/linux-cachyos-rc/
```

`patches/linux-cachyos` is applied to both `linux-cachyos-bc250` and `linux-cachyos-bore-bc250`, since `linux-cachyos` and `linux-cachyos-bore` are built from the same upstream source series.
`patches/linux-cachyos-rc` is applied only to `linux-cachyos-rc-bc250`. The stable and BORE PKGBUILDs build `cachyos-7.4.0-5`. **The RC set is frozen since 2026-12-26**: it stays as it is on `cachyos-7.4-rc7-1`, without the newer changes of the stable set. When 7.5-rc1 comes, the whole stable set is taken over and rebased.

**Moving the stable set to 7.4.0 (2026-12-21).** CachyOS moved its stable and BORE kernels
to `cachyos-7.4.0-1`. Between the last RC and the first stable release little changes, so
`patches/linux-cachyos` started as a copy of the 7.4-rc7 set and adds `0048` to `0051`: all fifty-one patches apply to a
clean `cachyos-7.4.0-1` tree with **no fuzz**; nine landed at an offset (`0007`, `0017`,
`0024`, `0025`, `0030`, `0042`, `0043`, `0045`, `0046`) and only their hunk line numbers were
moved, so every patch makes the same changes as its RC twin and `DIFFERENT_BY_SERIES` is empty.
The patched amdgpu/amdkfd, display, hwmon, ccp and mm code compiles with CI's clang toolchain
against CachyOS's 7.4.0 config. `patches/linux-cachyos-rc` is left as it is until CachyOS
ships 7.5-rc1. Not run on a board. The 7.3 notes below are history.

**Rebasing onto 7.3.8 (2026-12-07).** `cachyos-7.3.8-1` brings upstream `566ed98e48be`
("drm/amdgpu: fix TLB invalidation fence handling v4", in 7.4 since rc3): the TLB-flush fence
of a KFD VM now lives in `vm->last_tlb_inv` instead of replacing the page-table update fence.
On 7.3.7 every gfx submission after a map change waited for that flush worker, and Ghost of
Yotei stalled 12 s after start on every launch; on 7.3.8 it runs as on the RC kernel. Four
patches changed, taken from git's three-way rebase of the 7.3.7 series: `0030` and `0032` now
match their RC form (the TLB fence API is the 7.4 one), `0036` only around that, and `0019`
lost its VCP-rule hunk because 7.3.8 no longer has that rule. The other patches are unchanged
and still apply without fuzz.

**Rebasing onto 7.3.9 (2026-12-15).** `cachyos-7.3.9-1` brings upstream `8b899b15cb3f`
("drm/amdgpu: clear the entire mapping when partially unmapping", in 7.4 since rc5): it
drops the clamp of the removed mappings to the unmapped range in
`amdgpu_vm_bo_clear_mappings()`. Three patches changed, all in that loop and all now
matching their RC form: `0030` and `0031` only lost the clamp from their context (same
changed lines as before), and `0033` restores the clamp (with its comment) instead of
re-indenting it, as on the RC, so partial unmaps keep clearing only the unmapped range.
The other patches are unchanged and still apply without fuzz.

**Rebasing onto 7.3.10 (2026-12-20).** `cachyos-7.3.10-1` brings the 7.4-rc7 changes
the RC set was rebased onto on 2026-12-14: `destroy_event()` removes the event id first
(RCU-safe lookups), the TLB flush sequence is a `dma_fence_chain` (`vm->tlb_seq` a plain
u64, `amdgpu_vm_tlb_flush()` takes a chain node and wants the eviction lock,
`amdgpu_vm_update_pdes()` takes the eviction lock), and `amdgpu_vm_bo_del()` takes
`adev->notifier_lock` for userptr BOs. It also has both RGBA8888 fixes, so
`amdgpu-dm-rgba8888.patch` is dropped and `0040`–`0046` became `0039`–`0045`, the RC
numbers. Changed, each now matching its RC form apart from 7.3's own API: `0024` (context
only), `0030` (`amdgpu_vm.h` context, `ctx->adev->notifier_lock`), `0032` (the settle
allocates a chain node under `amdgpu_vm_eviction_lock()`; without one the flush stays owed),
`0036` (context only), `0038` (comment only) and `0043` (the batch holds a chain node,
moved PDEs flush through it, the PDE branch of `amdgpu_vm_update_pdes()` runs under the
eviction lock). The other patches are unchanged and still apply without fuzz. Not run on a board.

**Rebasing onto 7.4.0-5 (2026-12-26).** `cachyos-7.4.0-5` (package `7.4.0-6`) drops the rule
that turned FreeSync off for HDMI and for an allowlisted PCON whose screen has no MCCS VCP
code. `0019` worked around that rule and no longer applied: it lost those parts, plain HDMI
screens (issue #46) get their VRR from upstream now, and only the SDP v1.3 packing for the
PCON is left. 7.4-rc7 still has the rule, and the frozen RC set keeps the longer `0019`. The
other patches still apply without fuzz. Not run on a board.
`0052` came on 2027-01-02: all fifty-two patches apply to `cachyos-7.4.0-5` without fuzz.

**Rebasing onto 7.4-rc1.** The RC set was an exact copy of the stable set while both
targeted 7.3; it is now generated against its own tag. All twenty-eight patches were
applied in order to a clean `cachyos-7.4-rc1-1` tree and regenerated from it, keeping
their headers, so each lands with **no offset and no fuzz** there. Twenty-six do exactly
what they do on 7.3 (the same files and the same changed lines); two were rewritten:

- `0007-gfx1013-compute-gfxoff-guard.patch`: 7.4 dropped GFX 12 from the condition in
  `amdgpu_amdkfd_set_compute_idle()` that the patch extends; the BC-250 is added to the
  remaining GFX 11 clause.
- `0019-pcon-vrr-hf-vsdb.patch`: 7.4 parses the AMD VSDB in the DRM core instead of
  DMUB/DMCU firmware, falls back to the HF-VSDB VRR range for every sink by itself, and
  turns FreeSync off for an allowlisted PCON without an MCCS VCP code. What remains is a
  PCON whose TV has HDMI Forum VRR but no AMD VSDB (an LG G5), or one that leaves the VCP
  code at 0 (another LG TV, and the Hisense in issue #43): the patch gives it the SDP
  v1.3 packing and adaptive-sync type and keeps the VCP rule from undoing that. A screen on plain HDMI
  (a passive DP-to-HDMI cable) with HDMI Forum VRR is left out of that rule too (issue #46). On 7.4
  the 7.3 patch still applied, with fuzz, **inside `apply_dsc_policy_for_stream()`** —
  "applies" is not enough; check where each hunk lands.

The RC kernel is built by CI again (`parked_kernel_rc=false` in the build workflow; set it
to `true` to park it). Its patch set is frozen until 7.5-rc1, so changes go into the stable
set only.

The directories stay separate because each kernel family is still prepared from its own upstream PKGBUILD and its own tag, and either tag can move on its own.

The two sets carry the same BC-250 patches with the same content — today the
same count and the same file names. When a series absorbs one of our carries (or
stops providing something the other series still needs) the patch belongs in one
directory only, and the allow-list in the test below is where that gets written
down.
Two tests keep this from drifting apart silently: `KernelPatchSetTests`
compares the two directories by patch *content name* (ignoring the `NNNN-`
number) and asserts the shared ones are byte-identical in substance — the
files touched and the lines changed — and that any patch existing in only one
set is on an explicit, reasoned allow-list (empty since the 7.3 bump). A patch that does
something different on purpose in the two series is on a
second allow-list with the reason. Both checks are skipped while the RC set is frozen (`RC_SET_FROZEN`). A patch added to one set and forgotten in the other
fails before CI ever builds it.

### Kernel patch set

The stable and BORE kernels carry these fifty-two BC-250 patches in `patches/linux-cachyos` — used by `linux-cachyos-bc250` and `linux-cachyos-bore-bc250` (Linux 7.4.0). The RC kernel carries the same patches under the same numbers, without `0048` to `0052`:

```text
0001-bc250-8core-metrics.patch
0002-bc250-telemetry-gpu-load.patch
0003-bc250-full-telemetry.patch
0004-bc250-telemetry-cache.patch
0005-nct6687d-hwmon.patch
0006-gfx1013-pasid-tlb-invalidation.patch
0007-gfx1013-compute-gfxoff-guard.patch
0008-bc250-kfd-flush-tlb-by-runlist.patch
0009-amdgpu-ttm-null-page-guard.patch
0010-cyan-skillfish-sclk-range.patch
0011-bc250-40cu-unlock.patch
0012-dcn201-hdmi21-pcon.patch
0013-dcn201-enable-dsc.patch
0014-cs-relink-after-long-blank.patch
0015-ch7218-pcon-quirk.patch
0016-ch7218-dsc-restore.patch
0017-ch7218-vrr-allowlist.patch
0018-pcon-force-dsc.patch
0019-pcon-vrr-hf-vsdb.patch
0020-bc250-psp-ccp.patch
0021-bc250-vrm-memory-hwmon.patch
0022-ch7218-vrr-assert.patch
0023-bc250-gfx10-second-gfx-ring.patch
0024-bc250-kfd-eop-events.patch
0025-bc250-kfd-nohws-vmid-flush.patch
0026-bc250-gmc-flush-type-knob.patch
0027-bc250-mtype-rw-c-rw-s.patch
0028-bc250-gmc-kfd-vmid-mmio-flush.patch
0029-bc250-cc-wgp-mask.patch
0030-amdgpu-vm-update-ctx.patch
0031-amdgpu-vm-explicit-sync-prt-unmaps.patch
0032-bc250-gem-va-defer-tlb-flush.patch
0033-amdgpu-vm-keep-partial-unmap-remainders.patch
0034-bc250-gem-fault-prefault.patch
0035-amdgpu-vm-clear-freed-runs.patch
0036-bc250-vm-live-flush.patch
0037-bc250-gem-huge-fault.patch
0038-bc250-vm-live-flush-ack.patch
0039-amdgpu-vm-keep-huge-remainder.patch
0040-bc250-kfd-align-dword.patch
0041-bc250-hdr10plus-vsif.patch
0042-mm-export-batched-tlb-flush-for-drm.patch
0043-bc250-amdgpu-window-map.patch
0044-bc250-dynamic-uma-scanout.patch
0045-ch7218-dsc-status-check.patch
0046-bc250-pcon-frl-bpc.patch
0047-rtw89-coex-iterate-stations-mtx.patch
0048-bc250-dv-through-pcon.patch
0049-btrtl-skip-chip-subver-on-known-ic.patch
0050-btusb-barrot-legacy-le.patch
0051-bc250-metrics-stock-layout-marker.patch
0052-bc250-compute-tunnel-ring.patch
```

`patches/linux-cachyos-rc` is the same list, spelled out here as well because the
two directories are free to diverge again (the VCN patch is in neither: it
freezes the BC-250 and is parked in `disabled/bc250-vcn.patch` in both sets):

```text
0001-bc250-8core-metrics.patch
0002-bc250-telemetry-gpu-load.patch
0003-bc250-full-telemetry.patch
0004-bc250-telemetry-cache.patch
0005-nct6687d-hwmon.patch
0006-gfx1013-pasid-tlb-invalidation.patch
0007-gfx1013-compute-gfxoff-guard.patch
0008-bc250-kfd-flush-tlb-by-runlist.patch
0009-amdgpu-ttm-null-page-guard.patch
0010-cyan-skillfish-sclk-range.patch
0011-bc250-40cu-unlock.patch
0012-dcn201-hdmi21-pcon.patch
0013-dcn201-enable-dsc.patch
0014-cs-relink-after-long-blank.patch
0015-ch7218-pcon-quirk.patch
0016-ch7218-dsc-restore.patch
0017-ch7218-vrr-allowlist.patch
0018-pcon-force-dsc.patch
0019-pcon-vrr-hf-vsdb.patch
0020-bc250-psp-ccp.patch
0021-bc250-vrm-memory-hwmon.patch
0022-ch7218-vrr-assert.patch
0023-bc250-gfx10-second-gfx-ring.patch
0024-bc250-kfd-eop-events.patch
0025-bc250-kfd-nohws-vmid-flush.patch
0026-bc250-gmc-flush-type-knob.patch
0027-bc250-mtype-rw-c-rw-s.patch
0028-bc250-gmc-kfd-vmid-mmio-flush.patch
0029-bc250-cc-wgp-mask.patch
0030-amdgpu-vm-update-ctx.patch
0031-amdgpu-vm-explicit-sync-prt-unmaps.patch
0032-bc250-gem-va-defer-tlb-flush.patch
0033-amdgpu-vm-keep-partial-unmap-remainders.patch
0034-bc250-gem-fault-prefault.patch
0035-amdgpu-vm-clear-freed-runs.patch
0036-bc250-vm-live-flush.patch
0037-bc250-gem-huge-fault.patch
0038-bc250-vm-live-flush-ack.patch
0039-amdgpu-vm-keep-huge-remainder.patch
0040-bc250-kfd-align-dword.patch
0041-bc250-hdr10plus-vsif.patch
0042-mm-export-batched-tlb-flush-for-drm.patch
0043-bc250-amdgpu-window-map.patch
0044-bc250-dynamic-uma-scanout.patch
0045-ch7218-dsc-status-check.patch
0046-bc250-pcon-frl-bpc.patch
0047-rtw89-coex-iterate-stations-mtx.patch
```

`amdgpu-vm-update-ctx.patch` and `amdgpu-vm-explicit-sync-prt-unmaps.patch`
add `AMDGPU_VM_EXPLICIT_SYNC` (bit 10) to `DRM_IOCTL_AMDGPU_GEM_VA`, from Natalie
Vock's ["Explicit sync for PRT unmaps"](https://lore.kernel.org/amd-gfx/20260529-prt-explicit-sync-v1-2-9f1c60955cab@gmx.de/T)
series, as Valve carries it in the SteamOS 7.2 kernel. Not upstream. With the
flag, unmapping a PRT range or an always-valid buffer no longer waits for every
command submission in the VM. KytyPS5-Native probes for it at start ("page-table
updates with explicit sync" in a game's log): without it a remap waits for all
of the title's GPU work and the page-table updates behind it queue up, which
shows as stutter while a title streams. Nothing changes for programs that don't
pass the flag. The series' third patch, a KMS minor bump to 3.65, is left out.

`bc250-gem-va-defer-tlb-flush.patch` adds `AMDGPU_VM_BC250_DEFER_TLB_FLUSH`
(bit 15) to `DRM_IOCTL_AMDGPU_GEM_VA`. Ours, not upstream. A GEM_VA with the
flag skips its TLB flush, unless its update freed page tables, and the VM owes
one; the next update of the VM without the flag pays it (a GEM_VA, a CS, a KFD
map), and closing a GEM object settles it. KytyPS5-Native uses it with
`KYTY_NATIVE_GPU_VA_BATCH=1` to give a batch of sparse-tile commits one flush
instead of one each (a camera pan in a streaming title did ~280 per frame).
Programs that don't pass the flag see no change. `amdgpu.bc250_va_defer_tlb_flush`
(default 1, writable at runtime) is the off switch, and the file
`/sys/module/amdgpu/parameters/bc250_va_defer_tlb_flush` is how userspace learns
the kernel has the flag. Ran on board1 (7.4-rc4) over ~350,000 deferred updates
without GPU faults; it cut those flushes by 90% but did not change frame times,
so KytyPS5-Native keeps it opt-in. The 7.3 version fences the closed BO with the
owed flush (7.3 has no `last_tlb_inv`).

`amdgpu-vm-keep-partial-unmap-remainders.patch` keeps a partly unmapped
mapping's other pieces mapped. Ours, not upstream. Upstream
[8b899b15cb3f](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/commit/?id=8b899b15cb3f210f476e044760f0208f3182f9a5)
(7.4-rc5, Cc stable) fixed a leak there: the pieces kept their PTEs, and
unmapping one or closing the BO freed it without clearing them. It does so by
clearing the whole old mapping and writing the pieces again at the BO's next
update, which leaves them unmapped until then. KFD and user queues read them in
between: on rc5, KytyPS5-Native stopped on a GPU read fault seconds after a
title started drawing. The patch clears only the requested range again, as
before rc5, and fixes the leak where it is: an invalids-list mapping gets its
PTEs cleared like a valid one when it is unmapped or its BO is deleted.
8b899b15cb3f reached 7.3.y in 7.3.9, so since then the stable patch restores
the clamp the same way the RC patch does.
`amdgpu.bc250_prt_remainder` (read-only, `Y`) tells userspace about it:
KytyPS5-Native reads it and stops pre-splitting PRT mappings around a
replacement, one GEM_VA less per streamed map (31% less GPU bind time per map
on board1).

`bc250-gem-fault-prefault.patch` adds `amdgpu.bc250_fault_prefault` (1-512,
writable at runtime): how many pages one CPU fault on a GEM mapping maps. Ours,
not upstream. **The default stays TTM's 16.** Each fault takes the BO's
reservation, which an always-valid BO shares with the VM root that every CS and
GEM_VA holds, so a title that streams into freshly mapped memory
(KytyPS5-Native remaps its views while streaming) retries faults behind
submissions. 512 (2 MiB per fault) cut those faults 2.5-3x and halved the frames
over 40 ms in a blind A/B on board1 (7.4-rc5), but the same title then crashed on
corrupt guest data in about half of its starts, and at 511 in 3 of 5 (0 of 5 at
16). Until that is understood, values above 16 are for testing only.

`amdgpu-vm-clear-freed-runs.patch` clears each run of adjacent freed GPU
mappings with one page-table update instead of one per mapping. Ours, not
upstream. A GEM_VA that replaces a range holding tens of thousands of small
mappings (KytyPS5-Native unmapping a large guest region during a loading screen)
otherwise builds one SDMA job, IB and TLB fence per mapping, runs the IB pool
dry and takes about a second. With the emulator unmapping such a region in one
call, that drops to ~120 ms on board1.

`bc250-vm-live-flush.patch` adds `AMDGPU_VM_OP_BC250_FLUSH` to
`DRM_IOCTL_AMDGPU_VM`. Ours, not upstream. A job takes its VM's page-table
updates in through the VM flush in front of it, so GPU work that is already
running keeps translating with what its TLBs hold. KytyPS5-Native runs a title's
command buffer as one job whose IB chain grows while the GPU runs it, and a
page-table update had to end that chain: in a streaming title the rest of the
command buffer then went as dozens of small jobs a frame, each with a GPU drain,
a VM flush and a full register reload. With the op the emulator asks the kernel
to wait for the VM's page-table updates in flight (never for its jobs) and to
invalidate, through MMIO, the TLBs of the VMIDs the VM holds, and the chain goes
on. `amdgpu.bc250_vm_flush` (writable at runtime): 0 refuses the op, 1
invalidates, 2 (default) also marks those VMIDs up to date, so the VM's next job
starts without its own VM flush and the drain before it. Only a process that
issues the op is affected. On board1 (7.4-rc5), in a streaming title's dense
part: from 40-55 GPU jobs a frame to about 1, frames of 40 ms or more 12% -> 5%.
`bc250_vm_flush_stats` counts calls, waits, timeouts and credits. The 7.3
version is the same against 7.3's VMID manager.

`bc250-vm-live-flush-ack.patch` fixes the live flush after a review by David
Moraza Sanchez. An invalidation whose semaphore or ACK timed out now fails the op
with `-ETIMEDOUT` and credits nothing, where it used to report success and could
let the next job skip its VM flush. The TLB sequence it credits is read with the
fences, under the root reservation, so a page-directory update submitted while
it waits is no longer credited before its entries are written. `last_unlocked`
is read under the eviction lock, and the statistics counters are atomic. On
board1 (7.4-rc5) a city drive ran as fast as before it.

`amdgpu-vm-keep-huge-remainder.patch` closes a hole that `amdgpu-vm-keep-partial-unmap-remainders.patch`
leaves where a mapping was written as a huge page: a contiguous, aligned 2 MiB of it is one PDE, and clearing
part of that window gives it a fresh page table block in which the kept remainder has no PTEs until its BO's
next update, which a KFD queue never triggers. KytyPS5-Native replaces the tail of a block mapping with PRT
while a game streams, and the GPU faulted on the kept head (exit 70) a few minutes into a game. The patch writes
that part of the remainder again in the same update, before the PDE switches to the new block, and only where
the window really is a huge PDE (per-VM BOs and PRT remainders). `amdgpu.bc250_prt_remainder_huge` (Y, writable)
turns it off; KytyPS5-Native reads it and skips its own remap of the kept part. `bc250_kept_huge` and
`bc250_kept_rewrites` count the windows found and written. On board1 (7.3.7) the game crashed in one of two
starts without it and in none of five with it, with 6,000-8,000 such windows per start, every one written.

`bc250-kfd-align-dword.patch` lets one process ask for `SH_MEM_CONFIG.ALIGNMENT_MODE = DWORD` on its own
VMIDs. amdgpu and KFD program every VMID UNALIGNED, and on the BC-250 a buffer atomic at an address that is
not a multiple of four then halts its wave: no fault, the queue hangs until a reset. PS5 titles issue such
atomics and expect the dword below, which DWORD mode gives in hardware. Because DWORD applies to every access
of a VMID it is per process, never global. On the KFD side `SET_MEMORY_POLICY` with
`KFD_PROC_FLAG_BC250_ALIGN_DWORD` (bit 31 of `misc_process_flag`) puts it in the process's own
`sh_mem_config`, which KFD loads at every VMID assignment and runlist map; `amdgpu.bc250_kfd_align_dword`
(read-only, Y) marks a kernel that honours the flag. On the GFX hub `AMDGPU_VM_OP_BC250_ALIGN` (`0xbc26`,
next to the live flush's `0xbc25`) sets it on the VM's reserved VMID only; amdgpu writes it again at init,
resume and after a GPU reset, and unreserving the VMID or closing the VM puts UNALIGNED back. Without the
flag or the op nothing changes. The patch also makes `set_cache_memory_policy()` program a VMID the process
already holds when the policy was set (it did so only when that failed). KytyPS5-Native uses both with
`KYTY_NATIVE_GPU_PS5_REGS=...,align`. On board1 (7.3.8) six titles ran with it: Kyty's KFD and gfx VMIDs in
DWORD, every other VMID UNALIGNED, UNALIGNED again on the gfx VMID after exit.

`bc250-hdr10plus-vsif.patch` lets a compositor send HDR10+ dynamic metadata over DisplayPort. A TV behind
a DP to HDMI 2.1 converter (the BC-250's CH7218) switches to HDR10+ and tone-maps per scene only when the
HDR10+ vendor InfoFrame (IEEE OUI `90-84-8B`) accompanies the static HDR10 metadata, and Linux had no way to
send it, so such TVs fall back to plain HDR10. The patch adds a generic SDP slot (6) to the DP stream encoder
for one 27-byte VSIF (header `00 81 1d 4c`), sent only while HDR10 static metadata is valid on the stream; a
connector blob property `BC250_HDR10PLUS_VSIF` (27 bytes, OUI checked, reference counted in the connector
state), whose changes take the same fast path as an HDR metadata change (the info frames are rebuilt, no
modeset); and `amdgpu.bc250_hdr10plus_vsif` (54 hex digits), a fixed payload used while no blob is set. **Off
by default**: with no blob and an empty parameter nothing is programmed and the stream is exactly as before.
The property is amdgpu-private and DP only. Each payload change is logged at `drm.debug=0x2`. The layout of
the nine percentile entries was checked against one reference payload, not against the HDR10+ specification.
The payload comes from the compositor; a gamescope patch (GPU histogram of the final frame, rate limited)
produces it per frame and is linked from the pull request. Tested on one BC-250 with a Hisense U8N.

`amdgpu-dm-rgba8888.patch` (stable set only, dropped 2026-12-20: 7.3.10 has both fixes) backported two upstream fixes from
7.4 (Harry Wentland, `drm/amd/display: Add RGBA8888 surface pixel format support`
and `Fix DCE crossbar for RGBA8888 surface format`, both tagged for stable). amdgpu
advertised `RGBA8888` on its planes but rejected it at modeset, so a compositor
that chose it failed every modeset with `Unsupported screen format RA24`: on a
BC-250 booted without a display and plugged in later, KWin showed a pink, frozen
screen ([issue #20](https://github.com/MastaG/linux-cachyos-bc250/issues/20)).
`cachyos-7.3.10-1` has these commits, so the patch is gone (with the PCON FRL option, `0046`, the stable set is forty-six patches again).

`mm-export-batched-tlb-flush-for-drm.patch` exports three mm
functions to amdgpu only (`EXPORT_SYMBOL_FOR_MODULES`): `zap_special_vma_range_batched()`,
`tlb_gather_mmu_alloc()` and `tlb_finish_mmu_free()`, so a driver can zap many ranges of a `VM_PFNMAP`
mapping it owns with one TLB flush. Existing callers are unchanged. It changes vmlinux, so an `amdgpu.ko`
with the window map does not load on a kernel without it. Used by `bc250-amdgpu-window-map.patch`.

`bc250-dynamic-uma-scanout.patch` keeps the VRAM carve-out free for the display. DCN 2.0.1 has no display
GPUVM, so every framebuffer that goes to the screen is pinned as one contiguous block inside the carve-out
(`UMA_SIZE`). With a small carve-out, the usual 512 MB, that is also where RADV puts a game's allocations
first: a DX12 title fills it within seconds, the pin in `amdgpu_dm_plane_helper_prepare_fb()` fails with
`-ENOMEM` and Gamescope aborts on the failed flip
([issue #28](https://github.com/MastaG/linux-cachyos-bc250/issues/28)). With `amdgpu.bc250_dynamic_uma=1`,
while the carve-out is 1 GiB or smaller, a userspace allocation that asks for VRAM and does not have to be
contiguous is created in GTT (the same GDDR6 on this board); a framebuffer that the pin has moved into VRAM
keeps VRAM as its preferred domain, so command submission does not move it back before the next flip; and
128 MiB of the carve-out is kept back from allocations that are neither kernel-owned nor contiguous, on any
split. **Off by default** (read-only at runtime): it changes where every client's buffers go, and it has been
tested on one board only. It does in the kernel, for every client, what `BC250_EXPERIMENTAL_PRIVATE_GTT=1`
does in Mesa for RADV. By ssanchez-mad, based on alexcid123's RFC for plain 7.3.6
(`bc250-512mb-dynamic-vram-patch`), without its `amdgpu_dm.c` hunk: that tested `DCE_HWIP` for 2.0.1, and the
board reports 2.0.3, where `gpu_vm_support` is already off. Tested on one BC-250 as an external `amdgpu`
module on 7.3.8: Hogwarts Legacy in Game Mode ran 12 minutes with a 512 MB carve-out and 3 minutes with
1 GiB, VRAM in use never above 180 MiB, where it aborted within 30 s of its window appearing before. Not
tested: carve-outs above 1 GiB, non-RADV clients, suspend.

`bc250-amdgpu-window-map.patch` adds
`DRM_IOCTL_AMDGPU_BC250_WINMAP`: a process creates a window (one VMA, up to 64 GiB) and maps or unmaps
pieces of GEM buffers in it for the CPU and the GPU together, up to 4096 per call, with one CPU TLB flush
per call instead of three syscalls and a flush per piece. Ours, not upstream; built on
`amdgpu-vm-update-ctx.patch`, `amdgpu-vm-explicit-sync-prt-unmaps.patch`,
`bc250-gem-va-defer-tlb-flush.patch` and `amdgpu-vm-clear-freed-runs.patch`. Nothing changes for a
process that does not create a window; KytyPS5-Native uses it only where a title opts in.
**Both switches are opt-in (default 0)**: `amdgpu.bc250_winmap=1` lets processes create windows (with
0, the probe still answers and reports it off, and window creation fails), and
`amdgpu.bc250_winmap_onejob=1` writes a call's GPU page tables in one SDMA job instead of one per
mapping range (measured on PPSA38500 only). To enable them, put
`options amdgpu bc250_winmap=1 bc250_winmap_onejob=1` in a file in `/etc/modprobe.d/` and rebuild the
initramfs (amdgpu loads from it), or add `amdgpu.bc250_winmap=1 amdgpu.bc250_winmap_onejob=1` to the
kernel command line; both can also be written at runtime in `/sys/module/amdgpu/parameters/`.
`bc250_winmap_stats` and `bc250_winmap_job_stats` count what it did. Measured and run on 7.3.8; the
7.4 port (the update parameters moved to `amdgpu_vm_internal.h`, the eviction lock is taken through
`amdgpu_vm_begin_critical()`) is compile-tested only so far.

`bc250-gem-huge-fault.patch` lets amdgpu map a GEM buffer to the CPU with 2 MiB
page-table entries instead of 4 KiB ones. Ours, not upstream. **Off by default
and experimental** (one report of a crash with it on, on 7.4-rc5):
`amdgpu.bc250_huge_fault=1`, on the kernel command line or at runtime in
`/sys/module/amdgpu/parameters/`, turns it on for new CPU faults. Under
KytyPS5-Native a title's guest memory is GEM buffers, and with 4 KiB entries a
streaming title's loads into it miss the CPU's L2 TLB often enough to matter (~4%
of them, each ~230 cycles slower in IBS sampling). The handler maps a whole 2 MiB
when that range lies in the mapping and the buffer, the buffer is cached system
memory, populated and idle, and its 512 pages there are physically contiguous and
aligned (TTM's pool hands out such chunks). Anything else, including a buffer
that is reserved at that moment, falls back to the normal 4 KiB path; it never
waits. On 7.3.7 in a dense, CPU-bound scene: data page walks ~27M/s -> ~10M/s,
guest frames 0.3-0.8 ms faster. `bc250_huge_fault_hits`, `_misses` and `_why`
count what it did; writing 1 to `bc250_huge_zap` drops all GEM CPU mappings so
they refault (for an on/off comparison in one session). The 7.4 version also
holds a runtime-PM reference around the 2 MiB fault, as 7.4's 4 KiB fault does.

`dcn201-hdmi21-pcon.patch` and `dcn201-enable-dsc.patch` are the DCN201 display patches described in [4K120 4:4:4 through an HDMI 2.1 PCON](#4k120-444-through-an-hdmi-21-pcon) below. **On by default**; `amdgpu.bc250_hdmi21=0` gives an unpatched kernel back.

The display going dark on a mode change is fixed by `cs-relink-after-long-blank.patch` — see [Losing the picture on a mode change](#solved-black-screen-from-kernel-takeover-until-a-hotplug) below. An earlier attempt was shipped briefly and withdrawn; it is in `disabled/`.

#### Patches that must be regenerated together

`cs-relink-after-long-blank.patch` and `ch7218-pcon-quirk.patch` both touch
`amdgpu_dm.c`, so **changing the relink patch shifts the quirk's hunk** and the
quirk starts applying with an offset. It still applies — `patch` absorbs it —
but an offset is the drift that eventually becomes a failed apply after an
upstream change, so regenerate both whenever either changes.

That is cheap and needs no container round trip: applying the new relink patch
to the saved pre-relink `amdgpu_dm.c` reproduces exactly the tree the quirk
sees, so the quirk can be regenerated against it locally. A full build then
confirms the result, and **our patches applying without fuzz is the pass
condition** — an offset on its own is normal now (see the note below), fuzz
means the context really moved.

`ch7218-dsc-restore.patch` sits between the quirk and `pcon-force-dsc.patch`:
it adds `bc250_ch7218_restore_dsc_support()` next to the quirk's helpers and
uses the quirk's `bc250_ch7218_detected()`, and `pcon-force-dsc.patch` is in
turn anchored on the lines it adds. So the chain is **relink → quirk →
dsc-restore → force-dsc**, and a change anywhere in it means regenerating
everything downstream of the change. All four applying without fuzz is the pass
condition.

`ch7218-vrr-allowlist.patch` (both sets) touches `amdgpu_dm_helpers.c` and
`ddc_service_types.h`, which no other patch in either set touches, so it
cannot drift against the others.

Known pre-existing noise that is *not* a regression: upstream's own `dkms-clang.patch`
applies with `offset -5` on both.

One set serves two tags, and only the tree it was generated on applies cleanly:
`cachyos-7.3.1-1` (2026-11-02) is the base. The twenty-two patches the repository already
carried needed nothing for it — applied to a clean `git archive cachyos-7.3.1-1` with CI's own
`patch -Np1`, all twenty-two land with **0 offsets, 0 fuzz and 0 rejects** — so only `0008`
changed content (it is Kyty's runlist flush now) and `0023`-`0027` are new. All twenty-seven
land with **no offset and no fuzz**, while the same files on the parked RC tag
`cachyos-7.3-rc6-1` put twelve hunks at an offset — **no fuzz there either**.
Everything the series touches also compiles with the toolchain the package is built with: CI's
`kernel-stable-PKGBUILD` passes its `BUILD_FLAGS`, for this release `CC=clang LD=ld.lld LLVM=1
LLVM_IAS=1` (`_use_llvm_lto=thin`), and the final config CI publishes with the package says
`CONFIG_CC_VERSION_TEXT="clang version 23.1.4"` and `CONFIG_LTO_CLANG_THIN=y`. Building
`drivers/gpu/drm/amd/amdgpu/amdgpu.ko` with exactly those flags and that config in the Arch
container image CI uses (`clang version 23.1.4`, `LLD 23.1.4`) compiled 1042 module objects —
`amdgpu_ctx`, `amdgpu_trace_points`, `amdgpu_gfx`, `gfx_v10_0`, `gmc_v10_0`, `kfd_chardev`,
`kfd_device_queue_manager`, `kfd_events`, `kfd_int_process_v10` and `kfd_svm` among them — with
**0 errors and 0 warnings**, and the objects come out as LLVM IR, so ThinLTO was genuinely in
effect. Linking the module's LTO objects on their own (`make CC=clang LD=ld.lld LLVM=1 LLVM_IAS=1
drivers/gpu/drm/amd/amdgpu/amdgpu.o`) also passes: no error, no warning, and a 730 MB ELF
relocatable out of the ThinLTO backend in 114 s. What a single-module build cannot do is the
standalone `scripts/Makefile.modpost` step — it has no vmlinux symbol table, so it reports the
whole tree's exports as unresolved; CI runs that inside `make all`. `0028` (2026-11-06) was made on the same
tree with all twenty-seven applied and lands with no offset and no fuzz. Regenerate a
patch when it starts needing fuzz, not merely when it moves.

#### Disabled patches

`patches/linux-cachyos/disabled/` and `patches/linux-cachyos-rc/disabled/` hold six `cs-*` patches (plus the parked `bc250-vcn.patch`) that are **not applied**. The build only globs `*.patch` at the top level of a patch set, so a patch in `disabled/` ships to nobody; they are kept in-tree because the analysis behind them is sound and they will be needed again.

```text
cs-defer-od-during-frl-link-training.patch
cs-defer-od-during-pcon-frl-training.patch
cs-defer-od-during-dp-link-training.patch
cs-release-gfx-override-during-link-bringup.patch
cs-map-unforce-gfxfreq.patch
cs-release-gfx-override-at-modeset.patch
```

One of them, `cs-release-gfx-override-at-modeset.patch`, was shipped and then withdrawn — see the status box in [Losing the picture on a mode change](#solved-black-screen-from-kernel-takeover-until-a-hotplug) below for why. Two of the older five were also shown to be *ineffective*: their release path went through `RequestGfxclk` (0xE), which has no counterpart and does not actually un-force the clock. They are all kept because the analysis behind them is sound and will be needed again.

There is intentionally no `0002-bc250-audio.patch` (by that old name) here. That Cyan Skillfish DP spread-spectrum fix (disabling `ignore_dpref_ss`) was required on the older Linux 7.1 series this repository previously built, but it has been upstream since Linux 7.2, so applying it again would fail to patch cleanly.

#### The two 7.3-series carries

- `ch7218-vrr-allowlist.patch` — every kernel here, since Linux 7.3. One line: the Chrontel CH7218 (DPCD branch OUI `2B:02:F0`) added to `dm_freesync_pcon_whitelist`, plus its `DP_BRANCH_DEVICE_ID_2B02F0` define. CachyOS's old 7.2 kernel already had this through its `7.2/hdmi` branch, which is why VRR through a CH7218 worked on `linux-cachyos-bc250`; the 7.3 line was rebuilt on a different VRR series (HF-VSDB / ALLM / passive VRR, Aug 2026) and dropped the entry, so on 7.3 the same adapter fails the allowlist and DC refuses to pass FreeSync through — VRR silently absent, identical hardware. Re-checked on `cachyos-7.3.0-2` on 2026-10-21: the entry and the define are still absent, so the carry is still needed by every kernel here. Unconditional on purpose: a static table cannot be gated, and the entry only states that this converter may carry FreeSync-over-HDMI, which the chip does. Unrelated to the opt-in `ch7218-pcon-quirk.patch`, which is about capability *misreporting*. **Drop it when the source carries the ID itself** — the duplicate define then fails the build, which is the intended signal.

- `pcon-vrr-hf-vsdb.patch` — every kernel here, since Linux 7.3. The allowlist entry above turned out to be necessary but not sufficient: with it in place a CH7218 still reported `vrr_capable=0` and a `0/0` `vrr_range` on 7.3, on a TV that advertises both HDMI Forum VRR and AMD FreeSync. The three DPCD gates (`0x2214` bit 0 Adaptive-Sync SDP, `0x007` bit 6 Ignore-MSA, allowlist) all pass on this adapter — read back as `0x15`, `0xc1`, OUI `2B02F0` — so the connector reaches the `FREESYNC_TYPE_PCON_IN_WHITELIST` block. That block takes its range **only from the AMD VSDB, parsed by DMUB or DMCU firmware**. DCN201 has neither (`dm_dmub_sw_init()` has no case for it; `dcn201_resource` sets `disable_dmcu`), so `dc_edid_parser_send_cea()` returns false, the parse fails with `-ENODEV` on every Cyan Skillfish, and no range is ever set. 7.2 works because CachyOS's `7.2/hdmi` branch prefers the HDMI 2.1 VRR range the DRM core parses in software from the HF-VSDB; the 7.3 branch does that only on the native HDMI path. This patch adds the same fallback to the PCON block: no range from the AMD VSDB and the sink advertises HF-VSDB VRR → take `vrr_min`/`vrr_max` from there (VRRMAX = 0 resolved to the base refresh rate the way the HDMI branch does), set `pack_sdp_v1_3` and the adaptive-sync type, publish the range. DPCD gates untouched; a sink with a usable AMD VSDB still takes that path first; also covers TVs with no AMD VSDB at all (an LG G5 carries only the HDMI and HF-VSDB blocks). `drm.debug=0x2` shows the decision as `VRR: PCON HF-VSDB fallback: …` next to the tag's own `VRR:` lines. Regenerate whenever a tag moves — CachyOS's `7.3/hdmi` HEAD already reworks the MCCS clause in this function.

This patch set contains:

> The telemetry logic is split across `0001`-`0004` (8-core metrics layout, GPU load, full telemetry, activity/metrics caches).  
> Both cache windows default to 25 ms and can still be changed at runtime or disabled with `0`.

- automatic 6-core / 8-core Cyan Skillfish SMU metrics layout detection — **8-core boards must run the patched SMU firmware; see the warning in [BC-250 APU telemetry](#bc-250-apu-telemetry)**;
- GPU activity reporting through GPU Metrics and `GPU_LOAD` derived from the emitted-fence count of the GFX ring and every compute ring, so compute-only loads such as Vulkan LLM inference register too (Cyan Skillfish's `GRBM_STATUS` register reads back all-ones regardless of GPU state, which previously pegged `gpu_busy_percent` at 100% even at idle), with a tunable per-device cache (`amdgpu.cs_activity_cache_ms`, default 25 ms, `0` disables it) and a real sleep (not a busy-wait) between ring samples;
- GFX clock read directly from the SMU metrics table (no separate SMU mailbox round trip — see below);
- a tunable cache (`amdgpu.cs_metrics_cache_ms`, default 25 ms, `0` disables it) for the bulk SMU metrics table refresh backing temperature, power, voltage, socclk/vclk/dclk/uclk, GFX clock and throttler-status reads. Upstream's own internal debounce for that transfer is only 1 ms, so every distinct hwmon attribute a monitoring tool polls in one cycle could otherwise trigger its own SMU mailbox round trip;
- corrected `gpu_metrics` CPU-power reporting and overflow-safe 16-bit power export;
- optional full BC-250 APU telemetry through `pp_dpm_socclk` (`amdgpu.cs_full_telemetry=1`), disabled by default so the normal sysfs clock ABI is preserved;
- the v33 merged GFX1013 PASID TLB invalidation fix;
- the GFX1013 compute GFXOFF guard;
- an **opt-in** KFD/HWS runlist rebuild workaround for stale ROCm compute TLB translations (`amdgpu.bc250_flush_by_runlist`, a bitmask of the call sites: 1 = on unmap, 2 = on map, `3` = both; default 0, off). Under HWS the PASID sweep finds no VMID on this board, so the invalidation never happens; rebuilding an already-active runlist (queue preempt + VMID reassign) is the path measured to work. Sites: the KFD map and unmap ioctls and the SVM map/unmap paths. It takes `dqm_lock`, so `kfd_flush_tlb()` must never call it;
- the same invalidation for the **no-HWS** path (`sched_policy=2`), where a process keeps one static VMID that neither the PASID sweep nor a runlist rebuild reaches: `kfd_flush_tlb()` flushes that VMID directly, as amdgpu did before PASID flushes existed (unconditional, no knob);
- that VMID flush, and every other GFX hub flush of a KFD VMID, sent over MMIO (semaphore-guarded, type 0) like the GFX1013 PASID flushes instead of through the KIQ (`0028`, unconditional on the BC-250). Through the KIQ it stalled for seconds under concurrent compute (`failed to write reg 28b4 wait reg 28c6`, `Timeout waiting for VM flush hub: 0!`); graphics VMIDs and the GART flush keep their route, so ordinary Vulkan games are unaffected. Tested with three and four concurrent HIP processes on a BC-250 under `sched_policy=2`: no flush errors, no wrong results, about 50% more work done in the same time;
- a **second gfx ring** on pipe 0, the PS5's AGR ring, opt-in with `amdgpu.bc250_gfx_queues=2` (default 1 = the stock single ring). `amdgpu_ctx` then maps ring index N to gfx ring N instead of balancing a context over both, because a PS5 title's queue is one hardware queue, and an EOP on pipe 0 checks the fences of every ring on it (queue 1's own EOP does not arrive);
- EOP interrupts of render-node submissions delivered to the process as KFD events, which is what a PS5 title expects (`amdgpu.bc250_gfx_eop_events`, **default 0 = off**, unlike upstream's 2; `1` = on, `2` = on and an id-0 interrupt from inside an IB goes to the EOP log too). A context id with bit 27 set names the KFD event to signal; the others go to a per-process EOP log ring in the upper half of its signal page, which user space reads after registering a signal event with `AMDKFD_IOC_BC250_EOP_LOG` (ioctl number 0x80 — defined in `kfd_chardev.c` only, not in `include/uapi/linux/kfd.h`, so callers must carry the define). It ships off because with any non-zero value every end-of-pipe interrupt of every game on the board takes this path, and no BC-250 board has run it yet; Kyty's native GPU backend needs `amdgpu.bc250_gfx_eop_events=2` on the **kernel command line** (a `/etc/modprobe.d/` drop-in only applies if it was copied into the initramfs that loads `amdgpu`) — see the README's KytyPS5-Native section;
- `amdgpu.bc250_tlb_flush_type` to force the flush type of **every** GPU TLB invalidation (default -1 = keep what the caller asked for, 0 = legacy). A heavyweight (type 2) invalidation of a KFD VMID waits for that VMID's outstanding requests and did not get its ACK while a KFD queue's GL2 flush was in flight, which stopped the KIQ and with it the GPU; our GFX1013 PASID path is forced to type 0 unconditionally, this knob covers the paths that stay heavyweight;
- `AMDGPU_VM_MTYPE_RW` mapped to MTYPE `C_RW_S`, the cached-and-shared type the PS5 kernel gives a title's shared memory (`amdgpu.bc250_mtype_rw=0` restores the previous NC mapping);
- a defensive AMDGPU TTM NULL-page guard so partially populated BO cleanup cannot dereference a missing page;
- a widened Cyan Skillfish SMU SCLK range (350–2230 MHz, up from the stock 1000–2000 MHz) so userspace SMU-based governors such as [filippor/cyan-skillfish-governor](https://github.com/filippor/cyan-skillfish-governor/tree/smu) can drive the full clock range;
- integration of the external `nct6687` hwmon/PWM driver;
- integration of two external BC-250 hwmon drivers by Hexxeh (`bc250-vrm-memory-hwmon.patch` adds their Kconfig/Makefile entries; the sources are fetched at the commit of each upstream repository's highest `vX.Y.Z` release tag, by `scripts/resolve-bc250-sensor-drivers.sh`): `bc250_vrm` (VRM rail voltage/current/temperature/power through the NCT6687 Super I/O's SMBus master; no hardware modification since v1.1.0) and `bc250_memory` (per-chip GDDR6 temperatures through the SMU, which it patches on load and which needs BIOS SMU debug access). Both carry a DMI alias that udev would load on every BC-250: `bc250_vrm` keeps it, since every board has the VRM, while the build removes `bc250_memory`'s, so it loads only via `/etc/modules-load.d/` or `modprobe`; see the README for enabling it;
- an **opt-in** 40 CU unlock for the harvested shader engines (`amdgpu.bc250_cc_write_mode=3`), described below;
- HDMI 2.1 PCON negotiation and the two on-die DCN201 DSC engines, **on by default** (`amdgpu.bc250_hdmi21=0` switches them off) — see [4K120 4:4:4 through an HDMI 2.1 PCON](#4k120-444-through-an-hdmi-21-pcon) below;

The five GPU-side entries above (`0008` as it now stands and `0023`-`0027`) are
our own patches, based on the features of
`tools/bc250-amdgpu/bc250-amdgpu.patch` in
[superkeka/KytyPS5-Native](https://github.com/superkeka/KytyPS5-Native) at
`faf53a5`, split one patch per feature and rebased onto `cachyos-7.3.1-1`
(upstream is credited in the [README](../README.md#credits)). That
series was written against a SteamOS-era tree and overlaps our own carries, so
some of its hunks are deliberately not here:

- `bc250_flush_pasid_kiq` (default 1) and the `flush_pasid_uses_kiq` line it
  gates: `0006` already routes every GFX1013 PASID flush through MMIO, and their
  default would hand that flush back to the KIQ — exactly what `0006` exists to
  avoid. Their own tested cmdline sets `bc250_flush_pasid_kiq=0`;
- the wave-save-area sizing in `kfd_queue.c` (two hunks), which sizes the area
  for the chip's 40 physical CUs instead of the 24 amdgpu enables at init. That
  matters only with a runtime CU unlock, which none of the shipped defaults
  turns on;
- their `Makefile` and `amdgpu_trace.h` (`TRACE_INCLUDE_PATH .`) edits, which
  exist to build the driver out of tree, and their `sched_policy` wording: the
  no-HWS flush above keys on `KFD_SCHED_POLICY_NO_HWS`, which is 2, so the
  `amdgpu.sched_policy=2` in their cmdline is what selects it.

The knobs ship off or at the stock value, with one of upstream's defaults kept:
`bc250_mtype_rw` is on, as upstream ships it, and is the only new default that changes
behaviour for every board. `bc250_gfx_eop_events` ships off rather than at upstream's 2,
because it is the one path that touches every game's end-of-pipe interrupts and no BC-250
board has run it. Upstream's Kyty line is
`options amdgpu sched_policy=2 bc250_tlb_flush_type=0 bc250_gfx_queues=2 vm_update_mode=0 bc250_flush_pasid_kiq=0 bc250_flush_by_runlist=3 gpu_recovery=0`.

## HDMI 2.1 VRR and ALLM backport (removed)

The RC kernel used to carry `hdmi21-vtem-on-tmds.patch` (upstream
`640fd039dc8b`, "Emit VTEM for HF-VSDB VRR on TMDS links"), supporting HDMI 2.1
Variable Refresh Rate for sinks that advertise it through the HDMI Forum VSDB
rather than AMD's own FreeSync VSDB.

**It is no longer carried.** It was the last survivor of an eight-patch
backport: CachyOS merged its `7.3/hdmi` branch into `7.3/base`, so seven of the
eight arrived in `cachyos-7.3-rc2-1` and were dropped here at the time, and this
one came from `drm-next` directly. It is queued for **Linux 7.4** — it landed in
`drm-next` on 2026-09-02, one day after 7.3-rc1 was tagged — so it arrives on its
own with the next series.

It also only ever applied through a **passive** DP++ adapter, where the GPU
drives HDMI TMDS directly. The BC-250 is DisplayPort-only, so through an
**active** DP→HDMI converter the GPU speaks DisplayPort and this code never ran.
For active adapters the relevant path is the DCN201 display patches below, which
negotiate FRL and compress the stream with DSC — a different and much
higher-bandwidth path than anything this patch touched.

## 4K120 4:4:4 through an HDMI 2.1 PCON

Two patches, `dcn201-hdmi21-pcon.patch` and `dcn201-enable-dsc.patch` — `0012`
and `0013` in both sets.
Called "the PCON patch" and "the DSC patch" below. Together they make 3840x2160@120Hz at full 4:4:4
chroma reachable on a BC-250 through a DisplayPort 1.4 → HDMI 2.1 FRL protocol
converter. **Both are on by default**, behind one parameter that exists as an
off switch:

```text
amdgpu.bc250_hdmi21=0
```

Verified on a BC-250 into an LG G5 through a UGREEN 8K adapter — FRL PCON
negotiated, DSC at 12 bpp, 3840x2160@120 RGB with HDR, against 4:2:0 on the same
hardware with the switch off.

These were briefly shipped off-by-default while a display blackout on a mode
change was suspected to be a DSC problem. It was then reproduced on hardware
with `amdgpu.bc250_hdmi21=0`, on an uncompressed 4-lane HBR2 link, with none of
our display workarounds applied — so DSC was not the cause and the default went
back on. The blackout is a separate issue, since fixed by `cs-relink-after-long-blank.patch` -- see the status box in [Losing the picture on a mode change](#solved-black-screen-from-kernel-takeover-until-a-hotplug) below.

The PCON patch defines the parameter in `amdgpu_drv.c` (default 1), `amdgpu_dm.c`
copies it into `dc_init_data.flags`, and it arrives in the resource pool as
`dc->config.bc250_hdmi21` — the same route DC already uses for its other
OS-side switches. With it at `0`, the off switch, every touched path is identical
to an unpatched kernel: the stock `res_cap_dnc201` (num_dsc = 0) is selected, the DSC
create and destroy loops run zero times, `.add_dsc_to_stream_resource` stays
NULL, `dcn201_ip.num_dsc` is assigned the zero it already held, and
`dp_hdmi21_pcon_support` is never set.

Both are the work of **TeleBooth**, who published them at
<https://gist.github.com/TeleBooth/d88ef745895d444a401d0e621de9818e> along with
the debugfs capture proving DSC engaged on real hardware — a Cable Matters 102101
PCON into an LG CX — and several other BC-250 owners have reported them working
since. The patch files themselves are signed "Anonymous". They are not upstream.
The logic is theirs unchanged; the parameter gating around it is this
repository's.

### Why it needs both

DP 1.4 HBR3 x4 is 8.1 Gbit/s per lane raw, 32.4 Gbit/s over four lanes, and
25.92 Gbit/s after 8b/10b. A TV advertises 4K120 as CTA-861 VIC 118, a 1188 MHz
pixel clock, which costs:

| 4K120 encoding | 8-bit | 10-bit | fits 25.92 Gbit/s? |
|---|---:|---:|---|
| RGB / 4:4:4 | 28.5 | 35.6 | **no, at any depth** |
| 4:2:2 | 19.0 | 23.8 | yes |
| 4:2:0 | 14.3 | 17.8 | yes |

So uncompressed 4K120 over this link is 4:2:2 at best, and full-colour 4K120
needs DSC no matter the bit depth. DSC compresses roughly 1.7:1 (the working
capture runs at 224/16 = 14 bpp) and RGB fits.

That table is the DisplayPort link's own limit, which is what applies when the
adapter presents as a plain DP sink. A DP→HDMI converter that reports itself as
an HDMI downstream port is held to a second, tighter check — its TMDS clock cap
— and that is what the PCON patch is about.

The PCON patch, when enabled, sets `dc->caps.dp_hdmi21_pcon_support = true`. DCN201 is the only
DCN2-class resource pool in the tree that leaves it false. What the flag gates
is more specific than "FRL on or off": it decides **which ceiling the driver
validates modes against**. With it set, `link_dp_capability.c` reads the
converter's FRL link bandwidth from DPCD and `link_validation.c` checks each
mode against that. Without it, that field stays zero and every mode is checked
against the converter's *TMDS* pixel-clock limit instead — one DPCD byte times
2.5 MHz, so 637.5 MHz at the absolute most and typically 600.

That ceiling is why an FRL-capable adapter still behaves like HDMI 2.0 on an
unpatched kernel even though its own HDMI side is happily doing FRL. The check
halves the clock for 4:2:0, takes two thirds for 4:2:2 and scales by 10/8 for
10-bit, so against 600 MHz: 4K120 4:2:0 8-bit is 594 MHz and passes, 4K120
4:2:0 10-bit is 742 MHz and is refused, 4K60 4:4:4 10-bit is 742 MHz and is
refused, 4K60 4:2:2 10-bit is 495 MHz and passes. A "4K120 HDR" desktop on the
old kernel is therefore 8-bit on the wire with HDR10 metadata attached — which
looks correct, since the metadata does not depend on wire depth — and 4K60 HDR
is most likely riding 4:2:2 to get its 10 bits. The PCON patch removes that ceiling for
the adapter; the DSC patch then supplies the bandwidth to use the headroom at 4:4:4.

The DSC patch, when enabled, turns on the DSC hardware. Cyan Skillfish carries two DSC
engines on-die, but the DCN201 pool ships with `num_dsc = 0`, creates no DSC
objects and leaves `.add_dsc_to_stream_resource` NULL, so DC can never select
DSC. The patch does four things, and all four are required:

- select a second `resource_caps` with `num_dsc = 2` (the stock one is left
  untouched for the default case);
- create the two DSC objects with `dcn20_dsc_create()`, and destroy them in
  `dcn201_resource_destruct()`;
- wire `.add_dsc_to_stream_resource = dcn20_add_dsc_to_stream_resource`;
- propagate `num_dsc` into `dcn201_ip` before `dml_init_instance()`.

The last one is the non-obvious half. The Display Mode Library validates modes
against its own IP description, so without it DML reads `NumberOfDSC = 0` and
rejects every DSC-requiring mode with `Not enough DSC Units` while the hardware
objects sit there unused.

### Why reusing DCN200's DSC code is safe

`dcn20_dsc_create()` hands the block dcn20's own static register table, which is
built from Navi10's offsets rather than Cyan Skillfish's. That would be a bug if
the two disagreed. They do not:

```text
navi10   DCN_BASE__INST0_SEG0..5 = 0x12, 0xC0, 0x34C0, 0x9000, 0, 0
cyanskf  DMU_BASE__INST0_SEG0..5 = 0x12, 0xC0, 0x34C0, 0x9000, 0, 0
```

`mmDSC_TOP0_DSC_TOP_CONTROL` is `0x3000` with `BASE_IDX = 2` in the DCN 2.0.0
headers, so both resolve to the same absolute address. The public DCN 2.0.1
headers contain no DSC register definitions at all — 600 in 2.0.0 against 0 in
2.0.1 — which is why the driver described the hardware as having none.

### Known limitation: DSC power gating

DCN201 leaves `.dsc_pg_control`, `.enable_stream_gating` and
`.disable_stream_gating` NULL, so the DSC power islands are never explicitly
ungated. Every call site in the tree NULL-checks before dereferencing, so nothing
crashes — this was checked rather than assumed — and DCN201's own `init_hw` does
not touch DSC at all. It works because the islands come up powered on this part.
Wiring `dcn20_dsc_pg_control()` in would not change that either: it returns early
when `DOMAIN16_PG_CONFIG` is absent from the register list, and DCN201 has no
DSC power domains defined. If a future kernel starts gating them, the failure
mode is a dark screen rather than an oops.

### What you need for it to do anything

- An **active** DP 1.4 → HDMI 2.1 FRL protocol converter. A passive DP++ adapter
  cannot do FRL and is unaffected by these patches.
- A sink that reports DSC and FEC support — any HDMI 2.1 TV, in practice.
- Nothing on the kernel command line: `amdgpu.bc250_hdmi21` defaults to `1`.
  Setting it to `0` makes these patches inert and the board behaves like an
  unpatched kernel.
- Beyond that, nothing: DC uses DSC when a mode needs it, and only then, so with
  a stream that fits uncompressed DSC stays off even with the switch on.

To confirm it engaged, with debugfs mounted:

```bash
sudo grep -H . /sys/kernel/debug/dri/*/DP-1/dsc_clock_en \
                /sys/kernel/debug/dri/*/DP-1/dsc_bits_per_pixel
```

`dsc_clock_en: 1` with a `dsc_bits_per_pixel` of `192` (12 bpp, the HDMI-spec
value for a CTA 4K120 timing) is the working state seen on the LG G5; the gist's
LG CX capture shows `224` (14 bpp). If DSC is not engaged the mode simply falls
back to what fits — 4K120 4:2:0 or 4K60 4:4:4 — rather than failing visibly.

### Adapters that misreport themselves: the CH7218 quirk

`ch7218-pcon-quirk.patch` (`0015` in both sets). **Opt-in, default off**,
behind `amdgpu.bc250_ch7218_quirk=1`.

Some DP→HDMI 2.1 adapters built on a **Chrontel CH7218** ship firmware that
misreports the downstream port. It clears `DP_DOWNSTREAMPORT_PRESENT`, or
reports the detailed downstream port as DP, while the device identity and the
EDID describe a DP→HDMI 2.1 PCON. DC then classifies the adapter
`DISPLAY_DONGLE_NONE`, never runs FRL negotiation, and sends 4K90/4K120 as DP
RGB that the adapter cannot emit over TMDS. The sink stays black.

**4K60 still works**, which is what makes it look like a mode problem rather
than a detection problem.

Found and diagnosed by **@dejan_994**, who traced it to the DPCD misreport and
wrote the original patch; the version here is his work made opt-in and gated.
Reported against a UGREEN DP→HDMI 2.1 adapter, DPCD branch OUI `2B:02:F0`,
branch name `CH7218`. A Cable Matters 102101 on the same board does not need
it — that one already identifies as an HDMI converter.

#### Why it is off by default, and must stay that way

**Healthy CH7218 units report themselves correctly, and nothing in the DPCD
distinguishes an affected unit from a healthy one.** The OUI and the branch
name are identical either way. Applying the quirk to everyone with a CH7218
would override correct information coming from a working adapter — trading one
group's broken 4K120 for another group's working setup.

So the requirement is stronger than "it has a switch": with
`amdgpu.bc250_ch7218_quirk` unset, **nothing the patch adds may take effect**.
Every function that mutates link state begins with the same gate:

```c
static bool bc250_ch7218_quirk_wanted(const struct dc_link *link)
{
	if (!link || !link->dc)
		return false;

	if (!link->dc->config.bc250_ch7218_quirk ||
	    !link->dc->caps.dp_hdmi21_pcon_support)
		return false;

	return link->dpcd_caps.branch_dev_id == BC250_CH7218_BRANCH_DEV_ID &&
	       !memcmp(link->dpcd_caps.branch_dev_name, "CH7218", 6);
}
```

`bc250_hdmi21` is required as well, since the quirk restores HDMI 2.1 PCON
ceilings that mean nothing when PCON support is off.

`test_ch7218_quirk_is_opt_in_and_every_change_is_behind_the_switch` pins all of
this: the default, the gate at the top of each mutating helper, and the absence
of any static-table edit. **A static table entry cannot be gated at runtime**,
which is why the patch adds none.

#### What it does when enabled

1. Forces `DISPLAY_DONGLE_DP_HDMI_CONVERTER` at the two points where the
   firmware's misreport would otherwise produce `DISPLAY_DONGLE_NONE` — no
   downstream port present, and detailed downstream port reported as DP.
2. Restores the documented ceilings: 12 bpc, FRL 48 Gbps, YCbCr 4:2:2 and 4:2:0
   pass-through.
3. Re-asserts those ceilings **after** the DFP capability extension is parsed,
   which would otherwise overwrite them with the firmware's own wrong values —
   but only in a detection where step 1 actually fired. An adapter that
   reported its port correctly keeps every value DC derived from it, including
   the FRL rate intersected with the PCON's own training status. (Until
   2026-09-21 this re-assert ran unconditionally on every CH7218 detect, which
   on a healthy unit replaced a measured value with a constant; it was found
   while chasing an audio loss that turned out to be unrelated, and tightened
   because a no-op quirk should be a no-op.)

The DSC-support restore that used to be step 4 here is now its own patch,
[`ch7218-dsc-restore.patch`](#the-dsc-bit-also-vanishes-on-healthy-units-after-a-re-detect), and
is **not** behind this parameter.

#### What was deliberately left out

The version this was adapted from also added `DP_BRANCH_DEVICE_ID_2B02F0` to
`ddc_service_types.h` and an entry to the FreeSync PCON allowlist. Neither
ships here:

- **The branch-ID define**: it belongs to `ch7218-vrr-allowlist.patch`, which
  every kernel here now carries; neither `cachyos-7.3.0-2` nor
  `cachyos-7.3-rc6-1` defines it (checked 2026-10-21). Adding it a second time
  in the gated quirk would duplicate it, so the quirk uses a file-local
  constant in `link_dp_capability.c` instead.
- **The FreeSync allowlist entry**: not in this patch, because a static
  table cannot be gated. CachyOS's old 7.2 kernel already listed the ID
  (through its `7.2/hdmi` branch); 7.3 does not, and that turned out to be
  exactly why VRR worked on 7.2 and not on 7.3 with the same adapter — so both
  sets carry it as their own unconditional one-liner,
  `ch7218-vrr-allowlist.patch` (see [The two 7.3-series
  carries](#the-two-73-series-carries)).

#### The DSC bit also vanishes on healthy units after a re-detect

Found 2026-09-20 on a UGREEN CH7218 that identifies itself correctly and
never needed the rest of the quirk. At boot the adapter advertised DSC and DC
selected it — `DSC is selected from DP-HDMI PCON`, stream `pixel_encoding:RGB,
color_depth:12-bpc, dsc: 1`. After the TV was switched off and on again, the
converter re-initialised its HDMI side, the driver re-detected the link, and
the same adapter now answered `DSC_Basic_Sink_Support: no`: DC fell back to
`pixel_encoding:YUV422, color_depth:10-bpc, dsc: 0`, silently, with the
picture still there. Both TV-on cycles that day did this. Reading the DPCD
afterwards shows the shape the quirk's restore heuristic was written for —
`0x060` = `00 21 00 07 3b 04 01 c0 …`, a fully populated DSC 1.2 decoder block
with only `DSC_SUPPORT` clear.

That is why the restore is **`ch7218-dsc-restore.patch` (`0016` in both
sets), always on when a CH7218 is present** — no parameter, nothing to enable.
It was part of the opt-in quirk until 2026-09-23 and was split out because the
two do very different things. The identity quirk *overrides* what the adapter
says about its downstream port, which a healthy adapter reports correctly, so
it has to be opt-in. The DSC restore cannot override a correct report at all:
if `DSC_SUPPORT` is set there is nothing to do, and if the capability block is
empty the adapter genuinely has no decoder and is left alone. It fires only on
the one combination that cannot describe real hardware, and then only
re-states what the rest of the block already says. `amdgpu.bc250_hdmi21=0`
switches it off with the rest of the PCON path.

Check with

```bash
sudo cat /sys/kernel/debug/dri/*/DP-1/dsc_clock_en     # 1 = DSC engaged
sudo dmesg | grep -E 'DSC_Basic_Sink_Support|restored cleared DSC_SUPPORT'
```

#### Not a kernel problem

If 4K120 is still missing from the mode list after enabling the quirk, check
the sink EDID for CTA **VIC 118**. Some TVs omit it, and injecting EDID is a
userspace matter rather than something that belongs in this kernel.

### Adapters that hide their DSC decoder: the force-DSC experiment

`pcon-force-dsc.patch` (`0017` stable, `0018` RC). **Experimental, opt-in,
default off**, behind `amdgpu.bc250_pcon_force_dsc=1`.

A Cable Matters 102101 (Synaptics VMM7100, DPCD branch OUI `90:CC:24`, name
`SYNA`, firmware `07.02.120`) on this board advertises **no DSC and no FEC at
all**: `0x060`–`0x06F` all zero, `0x0A0`–`0x0A2` zero, `0x090` zero. DC
believes it, and since HBR3×4 (25.92 Gbit/s) cannot carry 4K120 RGB
uncompressed, the stream is built as YUV 4:2:2 10-bit — the same TV on a
CH7218 gets RGB 12-bit with DSC. The chip is documented as a DSC 1.2a decoder,
and the vendor's other firmware images target 4K240, which needs DSC, so the
suspicion is that this particular firmware hides a decoder it has.

With the parameter set, a DP-to-HDMI converter whose 16-byte DSC capability
block is **entirely zero** is treated as a DSC 1.2a decoder with FEC. The
capability block substituted is the one the known-good CH7218 reports
(`01 21 00 07 3b 04 01 c0 00 07 0e 71 08 01 00 00`: DSC 1.2, 12 bpp max,
RGB/4:4:4/4:2:2, 8/10/12 bpc, 2560-px slices, `DSC_SUPPORT` set, passthrough
clear), and `FEC_CAPABLE` is set because DP 1.4 requires FEC under DSC. From
there DC does what it does for any decoder: enables FEC, encodes DSC on the
link, writes DSC enable to the PCON. Adapters that advertise any DSC byte at
all are left exactly as reported, so a CH7218 — populated block, cleared bit
— is never touched by this; that case belongs to the quirk above.

**This is a probe, not a fix.** If the firmware really cannot decode, every
mode that needs DSC comes up black or corrupted, and the parameter has to go.
It logs at warning level, visible in a plain `dmesg`:

```text
BC-250: pcon_force_dsc: advertising a DSC 1.2a decoder and FEC on behalf of branch 90cc24 'SYNA' fw 07.02, which reported none
```

and success is `dsc_clock_en: 1` plus `pixel_encoding:RGB` in the stream log.
The gate is the module parameter, `dp_hdmi21_pcon_support`, a DP-to-HDMI
converter dongle type, and the all-zero block; with the parameter unset the
helper returns before touching anything. Plumbing mirrors the CH7218 quirk
(module parameter → `dc_config` flag → one gated helper), and it is called
right after the quirk's DSC restore in `retrieve_link_cap()`, where
`dongle_type` is already known — which also means it must be regenerated
whenever the quirk patch changes.

### Realtek rtw89 USB Wi-Fi: no register access under RCU

`rtw89-coex-iterate-stations-mtx.patch` (`0047`), from ChronoStriker1 (issue
#48). An upstream driver bug, not BC-250 specific: with an RTL8851BU USB adapter
the kernel warned once per boot about a context switch inside an RCU section when
a Bluetooth controller connected. The station walk now relies on the wiphy lock,
which its caller already holds. Drop it when mainline has the fix.

### Realtek RTL8761BU: a Bluetooth adapter stuck in a reset loop

`btrtl-skip-chip-subver-on-known-ic.patch` (`0049`, stable and BORE only: the RC set
is frozen), from Omarchy's kernel (issue #54). Not BC-250 specific. Some RTL8761BU
adapters (UGREEN `2b89:8761`, TP-Link `2357:0604`) sometimes do not answer the vendor
register read `btrtl` starts with (`command 0xfc61 tx timeout`), and the reset that
follows does not bring them back. The driver now asks for the standard HCI version
first and leaves that read out when it already knows the chip and it is not an 8822B.
Drop it when mainline has a fix.

### Barrot BR8554 (UGREEN BT5.4/BT6.0): no LE devices, and a reset loop once one is bonded

`btusb-barrot-legacy-le.patch` (`0050`, stable and BORE only: the RC set is frozen),
based on [omocatodico/btusb-barrot](https://github.com/omocatodico/btusb-barrot). Not
BC-250 specific. The Barrot chip in the UGREEN BT5.4 (`33fa:0010`) and BT6.0 (`33fa:0012`)
adapters claims LE extended scanning, extended connect and extended advertising, but never
answers LE Set Extended Scan Parameters with the accept-list policy background scanning uses
(`command 0x2041 tx timeout`). btusb resets the device, so once an LE keyboard or mouse is
bonded the adapter drops off USB every few seconds, taking classic devices like a DualSense
with it. LE pairing fails with a misleading `AuthenticationFailed`. btusb now sets the
broken-extended-scan, extended-connect and Coded PHY quirks for these IDs and hides the LE
Extended Advertising bit, because with it the firmware rejects the legacy scan commands too.
It also turns the Controller Busy the chip answers LE Read Remote Used Features with right
after connecting into success, since the core drops the link on it. `btusb.barrot_legacy_le=0`
turns it all off. Classic Bluetooth is unchanged. Drop it when mainline has a fix.

### GPU sensors with the current MeiMeiDXEv3 SMU Patch

`bc250-metrics-stock-layout-marker.patch` (`0051`, stable and BORE only: the RC set is
frozen), always on, nothing to configure. There are two SMU firmware patches for boards with
8 CPU cores. The older one widens the metrics table; the current
[MeiMeiDXEv3 SMU Patch](https://github.com/RescueMei/BC250-DXEv3-SMU-Patch) keeps AMD's
own table and puts cores 7 and 8 behind it. `0001` chose the wide layout from the number of
cores alone, so with such a BIOS every GPU sensor was wrong: 0 °C, 42 V, 20 GHz. A GPU
governor that reads the temperature then never slows a hot GPU down. The driver now looks
for the marker (`Current.Spare` = `0x67`) in every transfer and reads the matching layout.
Boards without it are read as before.

In current builds of that SMU patch the power of cores 7 and 8 is a timestamp and the averages
stay 0 ([fix](https://github.com/RescueMei/BC250-DXEv3-SMU-Patch/pull/6)). That power is
reported as not available unless the BIOS has the fix, and the current values take the place of
empty averages. Checked on one BC-250 (P3.00, 8 cores, 40 CUs) with both versions.

### KytyPS5: a compute ring with tunnelling (`0052`)

`bc250-compute-tunnel-ring.patch` (`0052`, stable and BORE only: the RC set is
frozen), **off by default**: `amdgpu.bc250_tunnel_ring=1` turns it on, read at load.

A compute dispatch gets ahead of graphics work that waits for the shader cores only when the
dispatch has TUNNEL_ENABLE, which RADV sets in every one, and its queue has TUNNEL_DISPATCH.
amdgpu sets the queue's bit on its one high-priority ring alone, which takes `CAP_SYS_NICE`.
With the parameter on, the last compute ring is kept out of the balance and gets the bit at
normal priority. Only programs that ask reach it (`AMDGPU_CTX_OP_BC250_TUNNEL`, `0xbc27`,
documented in `amdgpu_drm.h`); the others share six normal rings instead of seven.

Measured on a BC-250 without the patch, the bit set on the normal rings by debugfs, a 4K
picture by compute beside a made-up graphics load of 23 ms jobs: 186 ms from submit to done
as it is, 0.92 ms with tunnelling, 12.1 ms at high priority without it, 0.91 ms at high
priority as amdgpu sets it up. So tunnelling brings the gain, not the priority.

Any program that may open the render node may ask, and can hold up graphics with it: for a
machine whose owner trusts what runs on it. KytyPS5-Native does not ask yet. The patch is
compiled, not run on a board. Not measured: whether a long job on the same pipe (`comp_1.3.0`
or a KFD queue) holds the ring up.

### CH7218 DSC decoder errors after a warm reboot: the DSC status check

`ch7218-dsc-status-check.patch` (`0045`), on by default.
After some warm reboots a CH7218 keeps reporting a DSC decoder error
(DP_DSC_STATUS `0x20F` bit 2, CHUNK_LENGTH_ERROR) and shows blocks of noise
every second or two, on a DP link that is otherwise clean (all lanes locked,
zero symbol errors). Clearing the bits does not help: they are set again
within seconds. A forced re-detect fixes it at once (#40). The converter
stays powered through a warm reboot, and apparently does not always take
over the PPS sent with the new DSC enable. `cs_relink_at_boot` cannot catch
it, because its re-detect runs at the first bring-up, before the
compositor's 4K120 DSC modeset.

After every modeset that enables DSC on a CH7218, the check reads
DP_DSC_STATUS once, `amdgpu.cs_dsc_check_ms` (2000) later. A clean read ends
it. An error is cleared and read again `amdgpu.cs_dsc_recheck_ms` (2000)
later, and only an error that is back by then runs the relink's re-detect,
followed by a full modeset (the display output goes off and on again; the
screen is black for about two seconds). A re-detect alone leaves the stream up
and did not last: the error was back after 11 s on an LG CX, while the full
modeset removed the blocks on a Hisense (#40).
The relink cooldown applies, and an error that comes back within 30 s of a
re-detect the check started is logged and left until the next modeset, so
it cannot loop. A healthy converter reads `0x00`, so the cost is one AUX read
per DSC modeset. `cs_dsc_check_ms=0` turns it off at runtime; dmesg lines
start with `bc250 dsc check:`.

The error can also start later: about a minute after the modeset, or during
normal use (#40). `amdgpu.cs_dsc_poll_ms=10000` (default 0, off) repeats the
check every 10 seconds while DSC is on, from the next modeset. It is opt-in
because the repair blanks the picture for a moment, and the bit does not always
mean visible noise: on one cable it stayed set for 30 s with a clean picture (#50).
**So only turn it on if you see blocks that stay or keep flashing.** It repairs once in five minutes at
most, then leaves it until the next modeset. `amdgpu.cs_relink_force_modeset`
is not needed for this.

`amdgpu.cs_dsc_decoder_reset=1` (default 0, off; stable and BORE only) tries a smaller repair
first: it resets only the converter's DSC decoder (register `0x22D1`, bits 1 and 2, found by
humdrum725 and huntyh, #50), which costs half a second to a second of black. If the error is
back at the next read, the re-detect and the modeset follow as before. It runs once in five
minutes at most. It is opt-in because it clears the error, but is only known to have helped on
one cable (firmware 03.09.48), whose blocks kept flashing in different places and did not come
back in the next race; where the blocks stay without the error, the check
would not go on to the full repair. Compiled, not run on hardware by us.

### 8-bit 4K60 HDR through an FRL adapter: the PCON FRL colour-depth option

`bc250-pcon-frl-bpc.patch` (`0046`, stable and RC), off by default.
`adjust_colour_depth_from_display_info()` runs for every DP-to-HDMI converter and
lowers the depth until pixel clock x bpc/8 fits the sink's EDID max TMDS clock, so
4K60 10 bpc (742.5 MHz) becomes 8 bpc (594 MHz) before validation, although the
converter carries it over FRL and `dp_active_dongle_validate_timing()` already
checks uncompressed streams against the converter's FRL bandwidth.
`amdgpu.bc250_pcon_frl_bpc=1` (0644, next modeset) skips the clamp when the stream
is DP, the dongle is a DP-to-HDMI converter with `dp_hdmi_frl_max_link_bw_in_kbps`
> 0 and the sink EDID has FRL (`drm_display_info.hdmi.max_lanes` /
`max_frl_rate_per_lane`; `edid_caps.max_frl_rate` is only filled with native FRL
enabled). Opt-in because the converter must then pick an FRL rate the sink accepts;
a CH7218 on stock firmware behind a Denon AVR showed black at 6G x4.

### Dolby Vision through a DP-to-HDMI adapter

`bc250-dv-through-pcon.patch` (`0048`, stable and BORE only: the RC set is frozen), off by default.
CroqueMr's Standard DV transport (as ported to 7.3 in dangerouslaser/linux-ps5) plus a
route through a converter. The player prepares the RGB picture; the driver keeps the
bytes unchanged and sends the Dolby vendor InfoFrame and the AVI InfoFrame as SDPs
(GSP3 and GSP6, the slot `0041` added), because DC sends neither on DisplayPort.
`amdgpu.dv_pcon=1` (0444) offers the connector properties on DisplayPort;
`amdgpu.dv_pcon_avi=0` (0644, next modeset) leaves the AVI packet out for testing.
With the option off no commit takes the connection lock for it (`dv_offered`, added when it was merged);
with it on, every commit does.
Needs `0041`.

### Solved: black screen from kernel takeover until a hotplug

> **Status: mode 2 is FIXED. Mode 1 remains withdrawn, and is falsified as the
> operative mechanism anyway.**
>
> **Mode 2 — the converter dropping its HDMI side — is fixed** by
> `cs-relink-after-long-blank.patch` (`0014` in both sets). It times how
> long the display stream has been off, and if it returns after more than
> `amdgpu.cs_relink_ms` (default 3000) it runs the `trigger_hotplug` sequence
> a quarter second after the commit, instead of letting DC bring the stream
> back on cached converter state. All of it lives in `amdgpu_dm.c`: no new SMU
> message, no DPCD polling, no DC core change.
>
> Runtime-writable parameters: `cs_relink_ms` (3000; 0 disables),
> `cs_relink_delay_ms` (250), `cs_relink_cooldown_ms` (10000, a hard loop
> breaker), `cs_relink_at_boot` (0, off), `cs_relink_debug` (on).
>
> **`cs_relink_at_boot` covers a gap and is OFF by default.** The timestamp is
> only set when *we* observe a stream go down, so the first bring-up of a boot
> has nothing to measure and is skipped — a machine that boots with the
> converter already dropped gets no help at all. Reported from the field: black
> across several reboots, then clearing on its own, which fits the adapter
> holding state across a warm reboot since it stays powered from the DP side.
>
> It stays off because adversarial review established that the cost is higher
> than first assumed and the benefit remains unproven:
>
> - **It is not a passive probe.** `dc_link_detect()` does
>   `dc_sink_release(link->local_sink); link->local_sink = NULL;` and recreates
>   the sink, so `amdgpu_dm_update_connector_after_detect()` sees a new sink and
>   drives a real modeset plus a hotplug uevent.
> - **It may be redundant.** Every capture shows DC already running a full
>   detect at boot, about three seconds before the first mode:
>
>   ```text
>     t=6.24  retrieve_link_cap
>     t=6.41  link_detect
>     t=9.18  first dpms_on
>   ```
>
>   and the DPCD readiness bits cannot tell a dropped converter from a healthy
>   one (`0x00` either way).
>
> Two defects found in review and fixed before shipping, both worth knowing if
> the feature is ever revisited:
>
> 1. **It must not start the cooldown.** `cs_relink_work_fn` stamps
>    `cs_relink_last_run` on every exit as a loop breaker. A speculative boot
>    detect at ~9 s would then refuse every genuine recovery until ~19 s — and
>    the real 9.8 s boot blank in our own captures lands inside that window. The
>    boot run is one-shot by construction, so it is exempt from stamping.
> 2. **It must expire.** Without a bound, `boot_pending` is spent on whatever
>    commit first carries a converter stream. A board powered up before its TV
>    would hold the shot for hours and then force a redundant modeset 250 ms
>    after the user's picture finally arrives. Bounded to
>    `CS_RELINK_BOOT_WINDOW_MS` (60 s of uptime), which also stops a runtime
>    parameter toggle from arming a live re-detect long after boot.
>
> **Mode 1 — a held GFX override — is still withdrawn**, and is also no longer
> believed to be what breaks bring-up. `cs-release-gfx-override-at-modeset.patch`
> sits unapplied in `patches/<set>/disabled/` because it **broke boot on a
> machine with no governor running at all**: the release is guarded on
> `cyan_skillfish_user_settings.vddc != CYAN_SKILLFISH_VDDC_MAGIC`, but that
> struct is `static`, so `vddc` starts at **0**, and 0 != MAGIC — on a fresh
> boot with nothing forced the guard is true and the release fires anyway,
> sending `UnForceGfxFreq`/`UnforceGfxVid` during every modeset including the
> boot ones. `amdgpu.cs_od_unforce_ms=0` (making it inert) was what recovered
> the machine. If it is ever revived: track whether *we* forced with our own
> flag, never infer it from `user_settings.vddc`, and test with the governor
> **disabled** as well as enabled — that case was never tested before shipping,
> which is how this escaped.
>
> **The mode 1 A/B is now considered confounded.** The `cs_od_unforce_ms`
> 3000 → 0 → 3000 result (pass → fail → pass) was read as proof that a held
> override breaks bring-up. It is not: in a single boot with the governor
> running throughout, a 0.73 s handover passed and a 4.44 s handover failed,
> so a held override is not sufficient. The window lengths differed across
> those A/B runs, and blank length is the variable that actually tracks the
> fault.
>
> **What remains true from the analysis below:**
>
> - `RequestGfxclk` (0xE) has no release counterpart; only the matched
>   `ForceGfxFreq`/`UnForceGfxFreq` (0x39/0x3A) pair genuinely un-forces.
> - It is **not** a DSC problem — reproduced with `amdgpu.bc250_hdmi21=0` on an
>   uncompressed 4-lane HBR2 link.
> - A governor is not the cause but is a strong aggravator: it lengthens
>   session handovers (0.09 s without, 4.44 s with, same switch), and a long
>   handover is what makes the converter drop out.
>
> **There is no clean blank-length threshold.** Below ~3.4 s the fault has never
> occurred; above ~4.4 s it is probabilistic — 6 blanks went dark, 2 came back
> unaided. An earlier revision of this document claimed a clean split with zero
> overlap across 19 transitions; that was overfitting to a sample containing no
> surviving long blank. A long blank is necessary, not sufficient.
>
> **How well the fix is verified:** it arms on every blank over the threshold,
> recovers each time, leaves shorter blanks alone, and has not looped. It is
> *not* verified that each recovery was necessary — with the patch enabled the
> counterfactual cannot be observed. `amdgpu.cs_relink_ms=0` at runtime turns it
> off for an A/B.
>
> **If you still lose the picture:** re-seat the cable, or trigger a software
> hotplug:
> `echo 0 > /sys/kernel/debug/dri/*/DP-1/trigger_hotplug; sleep 3; echo 1 > ...`

Not caused by the DCN201 display patches above, but found while testing them,
and anyone with a DP→HDMI 2.1 adapter (active PCON, e.g. a Chrontel CH7218) or
a native HDMI 2.1 FRL output could hit it. Symptoms varied with how governor
software was configured, from a screen that stayed black indefinitely until a
physical hotplug, to one that eventually synced but late enough to miss the
boot splash and the SteamOS intro video.

**Root cause: a GPU clock/voltage commit landing while the HDMI FRL link is
still training.** `cyan_skillfish_od_edit_dpm_table()`'s commit path
(`cyan_skillfish_ppt.c`) sends `SMU_MSG_RequestGfxclk` and
`SMU_MSG_ForceGfxVid`/`UnforceGfxVid` — forced, immediate hardware clock and
voltage overrides, not soft requests — whenever userspace writes to
`pp_od_clk_voltage`. `cyan-skillfish-governor` does exactly that on its very
first frequency-adjustment cycle, which fires within seconds of boot,
regardless of `gpu-usage.method` or `gpu-set-method` — the OD commit path is
the same either way. If that forced override lands while the CH7218 (or any
HDMI FRL sink) is still mid link-training, the transient disturbance is enough
to desync the link. Confirmed by isolation on real hardware: with the governor
fully masked, a single manual write of `vc 0 <freq> <vddc>` + commit to
`pp_od_clk_voltage`, timed to land during boot, reproduced the same symptom on
its own — no governor code, no polling, no D-Bus involved.

Two extra factors, established the same way:

- The `0001-bc250-8core-metrics.patch` through
  `0004-bc250-telemetry-cache.patch` telemetry series was never the cause — it
  changes metrics decode, GPU activity reporting, and telemetry caching, all
  separate from the OD-commit write path
  above. It does very plausibly make the symptom *worse* by keeping the SMU
  busier around boot (a bigger periodic metrics transfer, before this rework
  removed the extra `GetGfxclkFrequency` mailbox call — see [above](#kernel-patch-set)),
  stretching an otherwise brief, invisible glitch into one long enough to
  desync the link. Kernels without it still take the same forced commit; they
  just usually recover before anyone notices.
- On an **active DP→HDMI PCON** (as opposed to a native HDMI FRL output), the
  PCON trains HDMI FRL to the actual display autonomously — DC only ever reads
  its status via DPCD (`read_and_intersect_post_frl_lt_status()` in
  `link_dp_capability.c`), it never drives or waits on that training itself.
  That means there was no existing "training in progress" signal for the fix
  below to hook for this specific case, unlike a native HDMI FRL output where
  DC's own `hdmi_frl_perform_link_training_with_retries()` /
  `hdmi_frl_poll_start()` bracket the whole operation.

**The original fix** was four patches, now unapplied in `patches/<set>/disabled/`
(see [Disabled patches](#disabled-patches) above). Three of them
*defer* GPU clock/voltage commits while a link is being brought up; the fourth
*releases* an override that is already held, which is what a runtime mode
change actually needs.

The three `cs-defer-*` patches feed one lock-free interlock: a flag that DC
sets while a link is coming up, which `cyan_skillfish_od_edit_dpm_table()`'s
commit path checks before sending `RequestGfxclk`/`ForceGfxVid`, returning
`-EBUSY` rather than landing the override mid-training. The governor retries
its next cycle roughly 100 ms later, so a deferred commit is not a lost one.
They cover three different windows:

- `cs-defer-od-during-dp-link-training.patch` — **DP link training itself**, by
  bracketing `perform_link_training_with_retries()`. This runs on every mode
  change on a DP-out board.
- `cs-defer-od-during-frl-link-training.patch` — **native HDMI FRL** output:
  the boot-time training call and the async SCDC-triggered retrain that
  `hdmi_frl_status_polling_work` can fire at any point while an FRL link stays
  up. A DP-out board never runs this path; it is here for boards with a native
  HDMI output or a passive adapter.
- `cs-defer-od-during-pcon-frl-training.patch` — the **active DP→HDMI PCON**'s
  own autonomous HDMI-side training, which starts only after the stream
  unblanks and which DC has no signal for. It arms a deadline
  (`amdgpu.cs_pcon_frl_defer_ms`, default 2000 ms; `0` disables it) and the
  commit path defers while the clock is before it. It never blocks the modeset.

### Deferring commits is not sufficient on its own

Boot is fixed by the deferral patches. A **runtime** mode change is not, and
the reason is that the damage is not done by the commit — it is done by the
override being **held**.

Isolated on hardware with `cyan-skillfish-governor-smu` **stopped in both
cases**, so the governor process was not a variable and no commit occurred
during either run. The only difference was whether a `ForceGfxVid` override was
in effect:

| override | GFX state | KDE ↔ gamescope |
| --- | --- | --- |
| held | 1000 MHz / 799 mV | **loses sync** |
| released | SMU defaults (1500 MHz / ~890 mV) | **works** |

Supporting evidence from the same board: governor never started since boot
(nothing ever forced) is 3/3 reliable; governor running (override held) is
0/3. Three consecutive failures had no OD commit within 37 s, 41 s and 94 s of
the modeset — which is what rules out commit timing, and with it any deferral
window at any length. Forcing a *higher* clock does not help either: pinning
the governor's floor to 1500 MHz, the same clock the passing runs sat at,
still failed, and failed at boot.

So `cs-release-gfx-override-during-link-bringup.patch` takes the override off
for the bring-up and puts it back afterwards. `cs_od_force_suspend()` sends the
same `RequestGfxclk` + `UnforceGfxVid` pair that `PP_OD_RESTORE_DEFAULT_TABLE`
followed by `PP_OD_COMMIT_DPM_TABLE` does — that exact sequence, issued by
hand, is what was shown to fix a live failure:

```bash
printf 'r' | sudo tee /sys/class/drm/card1/device/pp_od_clk_voltage
printf 'c' | sudo tee /sys/class/drm/card1/device/pp_od_clk_voltage
```

A delayed work restores the user's settings once the window closes, rather
than a matching "link is up" callback, because no such signal exists for a
PCON — it trains its HDMI side autonomously and DC never learns when it
finished. Every modeset re-arms the timer, so back-to-back modesets hold the
release open instead of restoring between them.
`amdgpu.cs_od_unforce_ms` tunes the window (default 3000 ms; `0` disables the
release and restores the previous behaviour). A commit arriving while the
release is open is refused, but its settings are already recorded — the
restore applies whatever is current when it fires, so such a commit is delayed
rather than lost.

### The clock override could not be released at all

There is a second, more basic reason the deferral and release above were not
enough: **the driver could force the GFX clock but never un-force it.**

`PP_OD_COMMIT_DPM_TABLE` sends `RequestGfxclk`, which is a manual request
whatever value it carries — PMFW keeps honouring it until told otherwise, and
there is no "request nothing". `PP_OD_RESTORE_DEFAULT_TABLE` did not tell it
otherwise either: it simply requested the *default* clock, still a manual
request. Only the voltage was ever genuinely released, via `UnforceGfxVid`.

The missing message was in the firmware header the whole time.
`smu_v11_8_ppsmc.h` declares `PPSMC_MSG_UnForceGfxFreq` (`0x3A`) directly
beside the `ForceGfxVid`/`UnforceGfxVid` pair the driver does map — it was
simply never added to `cyan_skillfish_message_map`. `cyan-skillfish-governor`'s
own SMU backend sends `0x3A` on both startup and shutdown, which is where this
came to light.

`cs-map-unforce-gfxfreq.patch` maps it and makes a release an actual release:
when `PP_OD_RESTORE_DEFAULT_TABLE` has selected `CYAN_SKILLFISH_VDDC_MAGIC`,
the commit sends `UnForceGfxFreq` + `UnforceGfxVid` and skips `RequestGfxclk`
entirely. The forcing path is unchanged.

This is consistent with the one condition that has been reliable across
*every* affected board: a boot where the governor never ran, and
`RequestGfxclk` was therefore never sent, switches modes fine. Once it has
been sent, releasing the voltage alone does not recover — the clock is still
latched, and until this patch nothing short of a reboot could unlatch it.


**The PCON patch used to wait, and that was a mistake worth recording.** Its
first version polled the PCON's own completion bits
(`DP_PCON_HDMI_TX_LINK_STATUS` / `DP_PCON_HDMI_POST_FRL_STATUS`) from the
modeset path for up to 10 s, holding the interlock flag until they reported
ready. They never do. With `amdgpu.cs_od_defer_debug=1` on a BC-250 into an LG
G5 through a UGREEN 8K adapter, every invocation ran the full timeout and
returned `ready=0` — two invocations per boot, 10000 ms each:

```text
[    9.626492] cs_od_defer: DP-HDMI21 PCON FRL wait started
[   20.030431] cs_od_defer: DP-HDMI21 PCON FRL wait finished after 10000ms (ready=0)
[   29.867259] cs_od_defer: DP-HDMI21 PCON FRL wait started
[   40.270402] cs_od_defer: DP-HDMI21 PCON FRL wait finished after 10000ms (ready=0)
```

It cost roughly 20 s of added boot time and the same again on shutdown, both
reported from the field as "boots and shuts down noticeably slower".

**And the poll was not merely useless — it was destroying the training it was
waiting for.** Those 200 AUX DPCD reads (two every 100 ms for 10 s) go out
while the PCON is trying to train its HDMI side, which is why they always read
back `ready=0`: the polling is what stopped it finishing. Established by a
three-way A/B on one board into an LG G5 through a UGREEN 8K adapter, at
3840x2160@120 with VRR and **12-bit** HDR:

| kernel | poll | defer | boot | 12-bit 4K120 |
| --- | --- | --- | --- | --- |
| 1.171 (pre-patch) | no | no | black until cable replug | works |
| 1.177 (10 s poll) | yes | 10 s | clean | **corrupts, sink loses sync** |
| 1.178 (deadline) | no | 2 s | clean | works |

The 1.177 and 1.178 runs negotiated byte-identical link and DSC parameters —
4 lanes at HBR2, DSC at 12.0 bpp, `max_requested_bpc=12`, same slice and chunk
sizes — so nothing about the mode's bandwidth explains the difference. What
separates them is a second
`read_and_intersect_post_frl_lt_status: PCON TX link training has not finished`
appearing at the modeset on 1.177 and not on 1.178. (One such line at boot, from
the capability probe before video flows, is normal and appears on every kernel
including 1.171.)

So the deadline does the one thing the wait was actually there to do, and stops
doing the thing that broke it.

**One more thing worth knowing if you go looking at the code.** The PCON
patch's async-retrain coverage is intentionally narrower than the native-FRL
one: it has not been established whether a plain, same-resolution
compositor-to-desktop handoff re-triggers PCON training the way it can for
native FRL, so if a *runtime* (not boot) desync is ever reported specifically
on an active-PCON setup, that gap is the place to look first.

The disabled `cs-defer-*` patches added a debug parameter for this; current
kernels do not have it. With those patches applied: enable
`amdgpu.cs_od_defer_debug=1` (or `echo 1 | sudo tee /sys/module/amdgpu/parameters/cs_od_defer_debug`
at runtime) and dmesg logs when link training starts/ends and whenever an OD
commit is actually deferred because of it.


## The BC-250 secure processor (ccp)

`bc250-psp-ccp.patch` (`0018` stable, `0020` RC) carries a three-patch series by
**Mattia Tadini** posted to linux-crypto/LKML on 2026-09-19
([cover letter](https://lore.kernel.org/lkml/178984289056.12336.17662860552012704364@mtsistemi.it/)),
unmerged at the time of carrying. The BC-250's AMD Secure Processor sits at PCI
`1022:143e` (`01:00.2`) and matches nothing in the `ccp` driver's ID table, so it
has always been left unbound with its memory windows disabled. The series:

1. fixes a NULL dereference in `psp_firmware_is_visible()` — the sysfs callback
   tests the hardware TEE capability bit and then dereferences the driver's
   `vdata->tee` pointer without checking it, an oops at probe on any part whose
   firmware advertises a TEE the driver was given no data for;
2. makes `psp_init()` require both the capability bit **and** the vdata before
   starting the SEV and TEE sub-devices, so a vdata that deliberately omits TEE
   keeps platform access instead of losing the whole PSP;
3. adds the board: pspv3/pspv4 register layout read off the device, platform
   access only (this firmware's TEE ring never initialises, there is no SEV and
   no CCP crypto engine behind the function).

What you get is modest and honest: the device is no longer `(no driver)`, the
PSP platform mailbox answers, `bootloader_version` in sysfs reads `00.1c.01.02`,
dynamic boost control is probed and cleanly rejected, HSTI reports nothing.
Nothing user-facing depends on it today; it is carried so the board is fully
enumerated and so the two generic fixes are in. The two `ccp` files it touches
are byte-identical on `cachyos-7.3.0-2` and `cachyos-7.3-rc6-1`, so one patch serves both sets.
Drop it when the series lands upstream.

## Optional 40 CU unlock

The BC-250 is a salvaged PS5 APU and ships with **24 of its 40 RDNA2 compute units enabled**. The remaining 16 were fused off by firmware policy rather than because they are defective: they still have power, clocks and matching CGTS configuration, and no power gating is active on them.

`bc250-40cu-unlock.patch` (`0011` in both sets) re-enables them by writing two hardware registers during CU enumeration, based on the research and testing in [duggasco/bc250-40cu-unlock](https://github.com/duggasco/bc250-40cu-unlock).

Both registers are required, and this is the part that took the original author a controlled experiment to establish — neither one alone does anything:

| Register | Role | Stock | Unlocked |
|---|---|---|---|
| `CC_GC_SHADER_ARRAY_CONFIG` | enumeration mask: how many CUs the driver, RADV and KFD *see* | `0xfff80000` | `0xffe00000` |
| `SPI_PG_ENABLE_STATIC_WGP_MASK` | dispatch gate: where the SPI is allowed to *send waves* | `0x7` (WGP 0–2) | `0x1F` (WGP 0–4) |

Clearing only the enumeration mask makes the driver report 40 CUs while the hardware still dispatches to 24; enabling only dispatch leaves the driver generating work for 24. A third register, `RLC_PG_ALWAYS_ON_WGP_MASK`, keeps the newly enabled WGPs powered.

**It is disabled by default and does nothing unless you ask for it.** The module parameter defaults to `0`, and every register write is additionally guarded on PCI device ID `0x13FE`, so the patch is inert on any other GPU. There is no permanent change to the hardware: boot without the setting and the board is back to 24 CUs.

Enable it at boot:

```text
amdgpu.bc250_cc_write_mode=3
```

Or persist it with a modprobe drop-in:

```bash
printf '%s\n' 'options amdgpu bc250_cc_write_mode=3' | \
  sudo tee /etc/modprobe.d/bc250-40cu.conf >/dev/null
```

Verify after rebooting:

```bash
dmesg | grep active_cu_number     # expect: active_cu_number 40
dmesg | grep bc250-40cu           # shows the before/after register values
RADV_DEBUG=info vulkaninfo --summary 2>&1 | grep num_cu   # expect: num_cu = 40
```

### Thermals — read this before enabling

The extra CUs cost power. The upstream measurements, on a Vulkan LLM inference workload, were roughly **1.6x throughput for about +30 W and +4 °C** when clocks are held at 1500 MHz. Left at the governor's 2 GHz default the same board drew around 181 W and reached **96 °C**, which is not a sustainable operating point.

If you enable this, cap the clocks. With [cyan-skillfish-governor](https://github.com/filippor/cyan-skillfish-governor/tree/smu), the widened SCLK range from `cyan-skillfish-sclk-range.patch` (`0010` in both sets) makes 1500 MHz / 900 mV reachable as a safe point, and that is the combination the author recommends. Watch temperatures on the first few runs rather than assuming your board behaves like theirs.

### Not every board may be healthy at 40 CUs

Harvest patterns vary. Boards whose disabled CUs are contiguous appear to be policy-harvested, but a scattered pattern may indicate genuinely defective silicon. The upstream project ships tooling to map your own board and to mask individual WGPs through `amdgpu.disable_cu=SE.SH.WGP` if some of the unlocked units turn out to be unstable. Masking works at WGP granularity, so disabling one CU disables its partner.

This patch is carried unmodified apart from one rebase: upstream Linux added an `adev` argument to `amdgpu_gfx_parse_disable_cu()` after the patch was written, so its context needed updating. The register writes themselves are untouched.

### Unlocking only some WGPs: `amdgpu.bc250_cc_wgp_mask`

Mode 3 is all or nothing. On a board where some of the harvested WGPs are defective, `bc250-cc-wgp-mask.patch` (`0029` in both sets, [issue #14](https://github.com/MastaG/linux-cachyos-bc250/issues/14)) sets the same three registers per shader array from a mask: one 5-bit WGP enable mask (bit set = enabled, 2 CUs per WGP) for each shader array, in the order SE0.SH0, SE0.SH1, SE1.SH0, SE1.SH1. For example, a board whose WGP 1 in SE0.SH0 and WGP 4 in SE1.SH0 are bad runs at 36 CUs with:

```text
amdgpu.bc250_cc_wgp_mask=0x1d,0x1f,0x0f,0x1f
```

The disabled WGPs stay disabled in `CC_GC_SHADER_ARRAY_CONFIG` too, so the driver, RADV and KFD/ROCm all count exactly the enabled CUs. Entries left out are all-on, and the mask takes precedence over `bc250_cc_write_mode`. A value that does not parse, a fifth entry or a mask above `0x1f` leaves the board as fused and logs a warning. Check with `dmesg | grep bc250-wgp-mask` (one line per shader array, with the register values before and after) and `rocminfo | grep 'Compute Unit'`. The thermal notes above apply in the same way.

This is the kernel-side way to do what a userspace unlock through UMR does after boot. Such a tool unlocks dispatch for games, but runs after the driver has counted the CUs, so KFD (ROCm) keeps the fused 24.

Validated by the reporter of issue #14 on 7.3.4, on a board with a defective WGP pair: with `amdgpu.sched_policy=2 amdgpu.bc250_cc_wgp_mask=0x1d,0x1f,0x0f,0x1f` and no userspace unlock, CC reads back `0xffe20000` / `0xffe00000` / `0xfff00000` / `0xffe00000`, the driver reports `active_cu_number 36` and `rocminfo` reports 36 CUs. A short LoRA fp16 training run then completed without `failed to write reg`, VM flush, queue preemption or GPU reset errors.

## BC-250 APU telemetry

> **8-core boards must run the patched SMU firmware. There is no fallback.**
> The Cyan Skillfish SMU firmware was written for 6 CPU cores; unlocking the
> two extra cores in the BIOS without also patching the SMU firmware to
> understand them leaves the metrics table in a shape this kernel does not
> know how to decode, and telemetry (`gpu_busy_percent`, clocks, power,
> temperatures, `gpu_metrics`, and anything reading them — MangoHud included)
> **will be garbage** on such a board. There used to be an
> `amdgpu.cs_legacy_8core_metrics=1` opt-in that decoded the old, unpatched
> 8-core layout; it has been **removed**, because it only ever produced
> partial, gap-riddled telemetry and made it easy to end up running an
> unsupported firmware/kernel combination without realizing it. If you are
> unlocking 8 cores, patch the SMU firmware first, with either:
>
> - a **prebuilt, easy-to-flash UEFI firmware** that bundles the core unlock
>   with the SMU patch:
>   <https://github.com/Forbidden-Darkness/AMD-BC-250-UEFI-v2.2-Firmware-Menu-Script/releases>
> - or the **userspace unlocker/patcher tool**, if you would rather not flash
>   new firmware:
>   <https://github.com/rw-r-r-0644/bc250-smu-unlock>
>
> Either one gets you a real, fully-populated 8-core metrics table. See
> [step 5 of the quick start](../README.md#5-running-8-cpu-cores) for the
> full instructions and a way to check which firmware you are currently on.

The main telemetry patch includes the additional Cyan Skillfish metrics work while keeping the normal interfaces safe by default.  
GPU activity sampling and the 25 ms activity/metrics caches are unchanged.

### 6-core and 8-core metrics layouts

On a BIOS that unlocks all 8 cores **and** carries the SMU metrics patch, the firmware's metrics table changes shape, and the kernel decodes it differently. The layout is selected automatically from the number of physical cores the CPU reports, so nothing normally needs configuring:

| Cores detected | Layout used |
|---|---|
| 6 | Stock Cyan Skillfish table |
| 8 | 8-core table as produced by the patched SMU firmware |

The 8-core layout matches the SMU metrics patch in [rw-r-r-0644/bc250-smu-unlock](https://github.com/rw-r-r-0644/bc250-smu-unlock), which is carried by the current community BIOS ([prebuilt firmware here](https://github.com/Forbidden-Darkness/AMD-BC-250-UEFI-v2.2-Firmware-Menu-Script/releases); see [step 5](../README.md#5-running-8-cpu-cores) of the quick start). That firmware widens every per-core array to eight entries and keeps its own slot for each remaining field, so **all eight cores report clock, power, temperature and C0 residency**, with no gaps. The struct offsets in the kernel patch are taken directly from that firmware patch's store instructions rather than guessed, and the total export length is asserted at compile time against the 0x11c bytes the firmware actually DMAs.

**An 8-core board without that firmware patch is not supported.** The kernel assumes the patched layout unconditionally once it sees 8 cores; an unpatched 8-core board's table is read as if it were that layout and the result is garbage — not incomplete-but-labeled telemetry, actual garbage. Patch your SMU firmware (see the warning at the top of this section) rather than relying on the kernel to work around it. If you are unsure which firmware you are on, compare per-core temperatures in `amdgpu_top`: on the patched firmware all eight are plausible; on unpatched firmware read as 8 cores, they are nonsense.

The `gpu_metrics` export now places the VDDCR_VDD rail in `average_cpu_power` instead of incorrectly exposing it as SoC power. The VDDCR_GFX rail continues to feed `average_gfx_power`, while `average_soc_power` remains at the unsupported sentinel because this firmware table has no separate SoC-rail power value.  
The GPU Metrics v2.2 power fields are only 16-bit milliwatt values, so values above their usable range are saturated instead of silently wrapping to a much lower number. `0xffff` remains reserved as the kernel's unsupported-value sentinel.

A more detailed human-readable APU telemetry view is also available, but is **opt-in** because replacing the normal `pp_dpm_socclk` contents unconditionally would break the standard sysfs clock interface. Enable it at runtime with:

```bash
echo 1 | sudo tee /sys/module/amdgpu/parameters/cs_full_telemetry
cat /sys/bus/pci/devices/0000:01:00.0/pp_dpm_socclk
```

Or enable it at boot with:

```text
amdgpu.cs_full_telemetry=1
```

The diagnostic view reports the detected layout, per-core clocks/power/temperature/C0 residency, L3 clocks and temperatures, GFX/SOC/VCLK/DCLK/memory clocks, edge temperature, CPU and GPU rail voltage/current/power, socket power and throttler status.  
Its first line names the active layout (`6-core stock` or `8-core`), which is the quickest way to confirm what the kernel decided.

While `cs_full_telemetry=1` is active, `pp_dpm_socclk` is intentionally used as the diagnostic output instead of its normal single-clock listing. Return to the standard behavior at runtime with:

```bash
echo 0 | sudo tee /sys/module/amdgpu/parameters/cs_full_telemetry
```

## GPU telemetry cache tunables

Reading GPU telemetry on Cyan Skillfish means talking to the SMU firmware, and doing that too often is a real stability risk on this board. This is also why some userspace SMU-based governors, such as [cyan-skillfish-governor](https://github.com/filippor/cyan-skillfish-governor/tree/smu), offer a `set-method = "kernel"` option to set clocks through the kernel interface instead of the SMU directly.

Two independent caches bound how often the kernel talks to the SMU for telemetry:

| Parameter | Default | Covers |
|---|---|---|
| `amdgpu.cs_activity_cache_ms` | 25 ms | `gpu_busy_percent` / `GPU_LOAD` sampling |
| `amdgpu.cs_metrics_cache_ms` | 25 ms | The bulk SMU metrics table: temperature, power, voltage, GFX clock, socclk/vclk/dclk/uclk and throttler status |

Both default to 25 ms, matching [MangoHud](https://github.com/flightlessmango/MangoHud)'s default telemetry poll interval, since that is the most common way BC-250 users watch these values live while gaming. Each is independently tunable and `0` disables that cache (every read then hits the SMU directly). There used to be a third, `amdgpu.cs_gfxclk_cache_ms`, for a separate `GetGfxclkFrequency` SMU mailbox message; that message has been removed entirely — GFX clock is now always read straight from the same already-cached bulk metrics table `cs_metrics_cache_ms` covers, so there is nothing left for a third cache to throttle.

Change either at runtime:

```bash
echo 50 | sudo tee /sys/module/amdgpu/parameters/cs_activity_cache_ms
echo 50 | sudo tee /sys/module/amdgpu/parameters/cs_metrics_cache_ms
```

Or set them permanently at boot, the same way as the other `amdgpu.*` parameters documented above:

```text
amdgpu.cs_activity_cache_ms=50 amdgpu.cs_metrics_cache_ms=50
```

`gpu_busy_percent` itself no longer touches the SMU or any hardware register at all: it is derived purely from the existing software fence-tracking of the GFX ring and all compute rings (a sample counts as busy if any of them has an outstanding fence, so compute-only workloads such as llama.cpp over Vulkan are seen), the same activity signal that already backs `fdinfo`'s `drm-engine-gfx`/`drm-engine-compute`, sampled with a real sleep between reads rather than a busy-wait. `cs_activity_cache_ms` only bounds how often that essentially free sample is retaken, not SMU traffic.

**Limitation: ROCm/KFD compute is not seen.** Work submitted through the kernel's own rings (graphics, and Vulkan or OpenCL-via-Mesa compute) is counted. ROCm/HIP workloads run on KFD user queues that the GPU's firmware scheduler maps itself, with no kernel fence, so they leave `gpu_busy_percent` and the governor's `method = "kernel"` flat. The governor's `busy-flag` method still sees them. Vulkan LLM inference (llama.cpp's Vulkan backend) is covered.

## Patched stable CachyOS Mesa

The workflow resolves a single exact commit from `CachyOS/CachyOS-PKGBUILDS` and downloads the current stable Mesa packaging from that revision.  
The upstream Mesa version and epoch remain unchanged; the GitHub Actions run number is appended to `pkgrel`.

All nine BC-250 Mesa patches are applied at build time, in order:

```text
patches/mesa/0001-gfx1013-compute-queue-fix.patch
patches/mesa/0002-bc250-directmesh.patch
patches/mesa/0003-bc250-fsr4-v3.patch
patches/mesa/0004-bc250-fsr4-combined-unroll.patch
patches/mesa/0005-bc250-fsr4-imageprep-texture.patch
patches/mesa/0006-bc250-fsr4-resolution-variants.patch
patches/mesa/0007-bc250-fsr4-production-defaults.patch
patches/mesa/0008-bc250-kyty-dcc-import.patch
patches/mesa/0009-bc250-kyty-dcc-layouts.patch
patches/mesa/0010-bc250-compute-wave-id.patch
```

The stable set is based on Mesa 26.3.0 (CachyOS since 2026-11-11). 26.3 branched from Mesa main in mid-October, so its `0002` is the Mesa main port, with the code that three later main changes touch (the command-buffer upload buffer, the PS input setup and the indirect Mesh draw packets) taken from the 26.2 port. The patch header lists them.

Every Mesa package that links LLVM (`mesa`, `opencl-mesa`, `vulkan-radeon`, `vulkan-swrast`, their `lib32-` versions, and `mesa-git`) is pinned to the LLVM it was built with: `libLLVM.so=<major>.<minor>-64`, or a `lib32-llvm-libs` range for 32-bit (`scripts/pin-llvm-depends.py`). Upstream only depends on plain `llvm-libs`, which is safe there because Arch and CachyOS rebuild Mesa together with LLVM; this repository builds Mesa separately, and on 2026-10-01 a `pacman -Syu` installed LLVM 23 under a Mesa built for LLVM 22, which left no working Vulkan or OpenGL driver. With the pin pacman refuses that update with a dependency error until a matching Mesa is published.

`0001` is the normal BC-250 path and remains active at all times. It exposes the dedicated ACE compute queue and applies the GFX1013 async-compute workaround required by the matching kernel fixes.

### Mesh and task shaders: DirectMesh (`0002`)

`0002` is [DirectMesh v1.4](https://github.com/lonewolf0622/bc250meshtaskwork) by lonewolf0622: `VK_EXT_mesh_shader` (Mesh **and** Task) and `VK_KHR_fragment_shader_barycentric` on the BC-250, so D3D12 games that need mesh shaders run through Proton / vkd3d-proton. v1.2 adds `VK_EXT_device_generated_commands` for Mesh/Task draws (D3D12 `ExecuteIndirect`, which Crimson Desert needs), multiview with Mesh shaders, Mesh shaders that write images when split into pieces, and indirect Task draws whose rarely used extra chunks are recorded once per call instead of per draw. v1.3 adds indexed Mesh draws: eligible Mesh-only triangle pipelines run their index work as compute and then draw with ordinary indexed draws (the author measures about 1.5-1.9x over v1.2 for meshlets of 96 vertices or more, 3-7% for 64, none for 32 or fewer, which stay on the Mesh route), and admits multiview Task + Mesh pipelines. Since v1.3.1 it is on by default whenever a BC-250 (PCI `1002:13fe` or `1002:143f`) is present, and it moves the index route's storage from VRAM to GTT (the 512 MiB carveout was too small at 4K). The author's development release after v1.3.1 (`directmesh-v131-auto-rdna1-975ec91`) added automatic IDX pass selection and RDNA1 support. v1.4 (release `directmesh-v1.4`, commit `cac0bcc`) adds the **Task index route**: a Task + Mesh pipeline that no Mesh route can take safely used to fail at creation, so the game drew nothing for it (a 3D world that stays black while menus work); it now runs the Task stage as a compute producer, the Mesh stage as a compute pass that runs each workgroup once and stores its outputs, and draws them with an ordinary vertex pipeline. It handles large shared memory, shared atomics, primitive compaction, `gl_CullPrimitiveEXT`, multiview, fragment shaders that read `gl_PrimitiveID`, `gl_Layer`, `gl_ViewportIndex` or barycentrics, 2D/3D workgroups, storage writes and indirect draws. It is slower than the Mesh route and only used when no Mesh route fits; `RADV_BC250_MESH_TASK_IDX=0` turns it off. v1.4 also keeps more shapes on the Mesh route (shared-memory atomics in the split when the driver proves every piece draws the same primitives, staging over shared memory the shader no longer uses), skips device-generated commands it cannot handle instead of failing `vkEndCommandBuffer`, and no longer writes its defaults into the process environment: they are looked up per GPU, so they never reach other GPUs or child processes. v1.4.1 is not carried: its author withdrew it after GPU hangs on a BC-250. Upstream's automatic RDNA1 default is not shipped — the single BC-250 gate below stays the only switch. To turn it off for a game:

```text
RADV_DIRECTMESH=0 %command%
```

Any value other than `1` turns it off; `RADV_DIRECTMESH=1` forces it on. With it off, nothing `0002` adds is exposed or active: no mesh or task shaders, no fragment shader barycentrics, no no-op `VK_KHR_fragment_shading_rate`, and the base driver's command-buffer reuse — the driver is the plain BC-250 driver with `0001` and the FSR4 patches. No other GPU is ever affected. (Upstream turns mesh, barycentrics and the no-op VRS on for every GFX1013 device whether or not DirectMesh is on, and when it is off its fail-closed safety settings are not filled in; this repository gates all of it behind the one DirectMesh decision — see below.) Any `RADV_BC250_*` / `BC250_*` variable set explicitly still takes priority over what the switch selects, which is what makes the individual parts testable.

What the switch turns on besides mesh, per the author's validated configuration, and worth knowing when reading a bug report:

- **Barycentrics and a no-op VRS.** vkd3d-proton only reports DirectX 12 Ultimate (feature level 12_2) with variable-rate shading tier 2. GFX10.1 has no VRS hardware, so the extension is exposed and shading is always full rate. `RADV_BC250_VRS_NOOP=0` or `RADV_BC250_NO_BARYCENTRICS=1` turn either off.
- **Experimental memory and submission settings** the author validated along with mesh: local BOs, known-signal submission, retained command-buffer memory (`RADV_BC250_KEEP_IB_KB=640`), and the NIR cache (`RADV_PERFTEST=nircache`, only when `RADV_PERFTEST` is otherwise unset). v1.2 dropped private buffers in GTT from the set.
- **v1.3's new routes**: the indexed draws (`RADV_BC250_MESH_IDXPASS`), LDS planning and coverage, merged survivor checks, direct per-primitive attributes, 65-primitive pieces and the multiview routes. The author validated them with the CTS and image checks below, but the indexed route is new and its own source comment still calls it a prototype; each can be set to `0` on its own, and `RADV_BC250_MESH_IDXPASS=0` is the first thing to try if a game draws wrongly with v1.3 and did not with v1.2.
- **Two settings that affect all rendering, not only mesh shaders** (new in v1.2): `RADV_BC250_NGGC_WIDE` lets more vertex shaders use NGG culling (the BC-250 reports as an APU but has GDDR6), and `RADV_BC250_DCC_32B` uses the 32-byte minimum compressed block for render-target compression. Set either to `0` to compare if a game renders wrongly with the switch.
- **`maxDrawIndirectCount` is 4096**, below the Vulkan minimum; vkd3d-proton copes, a strict Vulkan application may not.
- **A shader the direct path cannot prove safe fails pipeline creation** with `VK_ERROR_FEATURE_NOT_PRESENT`, instead of hanging the GPU. vkd3d-proton reports that as a failed pipeline.
- **The shader cache key does not cover every sub-switch.** After changing an individual `RADV_BC250_*` / `BC250_*` variable (not the main switch), clear the game's shader cache or old compiled shaders can be reused.
- The switch is applied with `setenv()` while the Vulkan instance is created, so an application that reads or writes its own environment from another thread at that moment could race it. No real game does this.

The name is the design: each Mesh workgroup is drawn in a single launch, with no split/replay, and after culling the driver picks per workgroup the cheapest vertex export it can prove safe on this chip — shared vertices when the surviving triangles use every vertex with small index backjumps, renumbered vertices when culling left unused ones, and otherwise private triangle corners, which rule out the index patterns that hang the BC-250 by construction. An automatic converter rewrites application Mesh and Task shaders into a form that path accepts, with no per-game profiles: it splits large meshlets into pieces (Task pipelines included), keeps written `gl_PrimitiveID` values across pieces, runs subgroup-free wave32 shaders in wave64, drops task payload declarations a Mesh shader never reads, and folds unbounded Task launch counts into their own grid dimension. It fails closed: a shape nothing can prove safe takes the older split/expansion path (also private corners) or is refused at pipeline creation, and is never drawn on the unprotected raw route.

The author's validation, on real hardware with DirectMesh on: all 3,558 `dEQP-VK.mesh_shader.ext.*` and fragment-barycentric Mesh CTS cases that run on this device pass with no hangs and every pipeline direct, plus 10,036 Mesh/Task-stage cases in other groups; Final Fantasy VII Rebirth, Control, Hellblade 2 and Alan Wake 2 run with Mesh direct. For v1.2 the author adds byte-identical image checks against the proven route for device-generated Mesh and Task draws, descriptor buffers with device-generated commands, graphics pipeline libraries and shader objects with Mesh, and large indirect Task draws, and reports Crimson Desert running with Mesh shaders. For v1.3: 1,902/1,902 `dEQP-VK.mesh_shader.*` including every multiview case, image checks against vertex-shader references, and indirect-pool overflow, storage exhaustion and command-buffer reuse without GPU faults. Those are the author's numbers, not ours — the patch has not been run on hardware by this repository in this form. What was verified here: it applies and compiles cleanly in both series, and the rebased code was reviewed. For the development release the author reports CPU unit tests only. For v1.4 the author ran a BC-250 GPU gate (24/24 steps, no GPU faults, the Task index route's images identical to the Mesh route's for culling, 2D workgroups, `gl_PrimitiveID`, barycentrics, layer/viewport and multiview), but no game sessions, Mesh CTS or RDNA1 hardware yet. On this repository's rebased stable tree the author's CPU unit tests build and run: 135/135 pass with the author's own test fixtures (`tests/bc250-mesh/`) added on top. One line is ours in a file that is otherwise upstream's: `struct bc250_idx_setup_args` in `radv_bc250_idx.h` gets an explicit `uint32_t pad`, because the release's new `static_assert` hard-codes size 88, which is only true where pointers are 8 bytes — on i386 the struct is 84 and the assert fires, which is what broke `lib32-mesa` and the multilib half of `mesa-git`. Field offsets do not move; the pad makes size, asserted offset and the 8-byte alignment of every batch entry the same on both ABIs.

It is not a complete mesh implementation. While Mesh uses the hybrid Task path, graphics pipeline libraries, shader objects and pipeline binaries are hidden; since v1.2 that does not apply to D3D9-11 games through DXVK (identified by engine name), which use no mesh shaders and keep them. Mesh pipeline-statistics queries and per-primitive shading rate from Mesh shaders are not supported. Two v1.2 limits were found in review and reported upstream. v1.3 fixes the first: multiview Task + Mesh pipelines are admitted instead of refused. The second is not re-checked for v1.3: device-generated commands that DirectMesh cannot handle (very large sequence counts, view masks, shading-rate or transform-feedback state) fail `vkEndCommandBuffer` instead of degrading. Neither is known to affect a released game. `RADV_DEBUG=nomeshshader` hides mesh shaders so a game uses its non-mesh path, for comparison. If a game hangs, set `amdgpu.gpu_recovery=0` so the machine stays reachable over SSH and collect `dmesg` (and a `umr` wave dump if possible) with the game and launch options — the upstream README asks for exactly that.

`0002` replaces this repository's earlier `0002`-`0004` (mesh/task plumbing, mesh queries, and a `RADV_GFX103=1` override that promoted GFX1013's software level to GFX10.3). That approach only ever worked for Final Fantasy VII Rebirth and never had working task shaders; `RADV_GFX103` no longer does anything.

The upstream patch is carried as its author wrote it (release `directmesh-v1.4`, commit `cac0bcc`, sha256 `a51b430e…caff7418` of `bc250-directmesh-mesa-26.2.1.patch`), with the differences below, all recorded in the patch header. v1.4's own `radv_bc250_directmesh_env()` marks DirectMesh active on its detected BC-250/RDNA1 devices; here it does so only when the one gate below says so, and upstream's detection helper is carried unused. **The switch gates everything:** upstream exposes mesh/task shaders, barycentrics and the no-op VRS, and changes command-buffer reuse, on every GFX1013 device by default; here each of those requires DirectMesh to be on through one helper (`radv_bc250_directmesh_requested()`: `RADV_DIRECTMESH=1` forces it on, any other value turns it off, and unset means on exactly when a BC-250 is present, the rule upstream v1.3.1 introduced), so a GFX1013 system with `RADV_DIRECTMESH=0` gets the plain driver. A source comment claiming mesh is exposed through `RADV_PERFTEST=mesh` is corrected (there is no such flag; unknown names are ignored). The two fixes this repository made to v1.2 (the DXVK carve-out decided once per process, and a debug variable read once instead of on every state flush) are upstream in v1.3. v1.3 added a call on every draw that only matters on its indexed route; here the two hot draw paths check for that route inline first, so other draws skip the call. The two `ac_gpu_info.c` hunks that expose the GFX1013 compute queue and route it through the async-compute threadgroup workaround are dropped, because they are the same code `0001` already carries. And CachyOS' stable Mesa is 26.2.6, not the 26.2.1 the patch targets (26.2.6 needed no change over 26.2.5). 26.2.3 brought the first real conflict, `radv_pipeline_cache.c`, where upstream backported its fix for the same descriptor-set-layout hashing bug DirectMesh fixed independently (`9679ac6cf19`); DirectMesh's version is kept, because it also hashes which set slots are empty, and it is the version that was validated on hardware. 26.2.4 backported two fixes that land on code v1.2 changes, resolved the same way as on Mesa main: upstream's `CmdBindShadersEXT` now marks graphics shaders dirty only when graphics stages are bound, which already does what v1.2's change there does, so upstream's version is kept; and the fragment-shading-rate strip now requires a fragment shader, so the BC-250 no-op-VRS backstop is kept outside that check. 26.2.5 spent one of the padding bits the flags are funded from (`ba176f6851e`, the exact-FMA option backported to 26.2), so the 28 bc250 bits no longer fit the two words they had on 26.2.4; on this branch they spill into a third, with the leftover bits named explicitly — as they already are on main — so the byte-hashed key still contains no uninitialised bits. That moves the key's size pin from 24 to 28 bytes, both route-key mirrors with it (a 24-byte mirror would now copy only part of the key, and the policy could silently ignore a flag), and `RADV_BC250_PIPELINE_PLAN_VERSION` goes to 9, so a plan serialized by the previous layout is not read as the new one. The development release spends one of those explicit padding bits on `corner_alias` (17 left, still explicit); the key stays 28 bytes and the plan version does not move again.

### FSR4 (`0003`-`0007`)

`0003` is always active regardless of environment variables. GFX1013 has no working packed signed dot product, so `sdot_4x8_iadd` (used by `[iu]dp4a`) falls back to software. The patch makes that fallback much cheaper in two ways: a dense-reduction prepass that expands the largest FSR4 reduction kernels into signed 24-bit multiply chains, and a deferred lowering round that holds the remaining packed `SDot` operations through one full NIR optimization pass before restoring the real capability set and lowering them. Keeping the `SDot` intact lets Mesa's own `iadd(sdot(a, b, 0), c)` fold absorb FSR4's accumulator wrapper, which is what shortens the live ranges that were spilling. A 64-shader FSR4 capture found register pressure and occupancy, not static instruction count, are what actually govern runtime: the worst shader in the corpus dropped from 1314 VGPR spills at 4 waves/SIMD to 0 spills at 6 waves/SIMD, despite a higher naive instruction-cost estimate. This never advertises hardware dot-product support and never emits the broken `v_dot4_i32_i8`. Based on EXP-042B (V3) from BC-250 FSR4 testing (David Moraza Sanchez, [dmorazasanchez/bc250-fsr4, `v3` branch](https://github.com/dmorazasanchez/bc250-fsr4/tree/v3)), verified with FSR 4.1.1 in Cyberpunk 2077 at 63 FPS (up from 58 FPS pre-V3), superseding the earlier EXP-028 selective-reassociation patch.

The patch is carried as upstream wrote it, apart from two hunks dropped while rebasing onto this tree: the GFX1013 compute-queue change, which duplicates `0001` byte-for-byte, and a `RADV_GFX103` override that this repository no longer carries at all (DirectMesh replaced that approach; nothing in the FSR4 patches depends on it). The patch header records the drop.

One fix is made here, also recorded in the header. The multiply-chain rules in `nir_opt_algebraic.py` emit `imad24_ir3`, an opcode only the Adreno compiler and ACO (with this patch) implement, but upstream gated them only on "no hardware dot product", which is true for many drivers. Any of them handed an `SDot` — RADV or radeonsi running on LLVM, for one — would have got an opcode it cannot compile. The rules now also require a new compiler option, `bc250_sdot_mad24`, which RADV sets only for ACO on GFX1013; every other driver keeps Mesa's normal lowering, byte for byte.

A second fix is in `0007`. The FSR4 patches separate their shader caches by hashing their version strings and `BC250_FSR4_*` switches into the driver's cache UUID. As written, that happened on every AMD GPU. It is now done only on GFX1013, and the bytes hashed there are unchanged, so existing BC-250 shader caches stay valid.

One part of the upstream V3 patch is deliberately **not** carried: its override in `aco_spill.cpp` that raised the LDS spill-slot budget for heavily spilling GFX1013 compute shaders. Bisecting on real hardware showed that restoring it alone to an otherwise-trimmed build reproduced the full regression, so it earns nothing and trades occupancy away; the patch header records this.

`0004` and `0005` come from the downstream BC-250 FSR4 research kit dated 2026-09-06 (by "fish"), rebased onto this tree. That kit's own base patch is a squash of work this repository already carries plus its newer optimization; only the part we did not already have is kept here, so `0001` and `0003` are not duplicated. The kit ships its own measurement harness, evidence and prebuilt drivers, and its numbers below are the kit's, not ours.

`0004` is the "combined-unroll" selection and is **active by default**. It adds NIR-level pattern matching and rematerialization over FSR4's dot and convolution loops — grouped dots, loop and cooperative rematerialization, and pointwise column streaming. Every rewrite is gated on exact shader identity: the `bc250_*_expected[]` tables verify the incoming shader's constants before any `bc250_*_prepacked[]` replacement is used, so a shader that does not match is passed through untouched. It also carries two supporting changes it depends on — correct NIR metadata invalidation in `ac_nir_fixup_smem_loads_null_prt()`, and separation of the FSR4 pipeline cache key so cached shaders cannot be served across `BC250_FSR4_DISABLE` settings. The kit measures 8.015 ms to 5.843 ms per FSR4.1.1 INT8 upscale (1506x848 to 2560x1440 Balanced, 40 CU at 1850 MHz): 2.172 ms, 27.1%, against a within-window standard deviation of about 0.01 ms.

`0005` adds two candidates that are **off unless their environment variable is set**. `BC250_FSR4_IMAGEPREP=1` swaps FSR4's image-preparation shader for a rewritten SPIR-V module that interleaves the sixteen feature channels across quad phases; the arithmetic, addresses and packing are unchanged, only channel ownership moves. Selection is a whole-module `memcmp`, so any other shader passes through untouched, and the cooperative region is additionally guarded by even output dimensions. `BC250_FSR4_TEXTURE=1` groups eight output columns instead of four in the final texture shader's pointwise streaming schedule, for one shader identity only.

Treat `0005`'s numbers with more caution than `0004`'s. The kit measures imageprep alone at 0.062 ms (1.07%), texture alone at 0.057 ms (0.97%) and both together at 0.069 ms (1.19%) — they overlap rather than sum. Each arm is two launches, and the six control runs across those campaigns span 0.061 ms, which is the size of the effect being claimed. The kit's own stated next step is to replicate this with more launches on a second board. That is why these were opt-in in `0005` and `0004` was not (`0007` later flips them on).

Both are pinned to FSR4.1.1 INT8 by exact shader identity. A different FSR4 build, or a resolution outside the matched bucket, silently produces no uplift and no warning — the same mechanism that made the upstream author's 1080p results flat until they found FSR4 ships separate shaders per resolution bucket.

`0006` is that bucket problem addressed, and is **opt-in** via `BC250_FSR4_RESOLUTION_VARIANTS=1`. It adds 24 further shader identities covering the 1080p and 4K+ buckets, each tagged with flag bit `0x40000000` so they are ignored entirely unless the switch is set.

It also carries a correctness fix rather than an optimization. The pinned INT8 8K shaders encode masked DWORD stores at byte `0x08000000`, an address inside their own 332 MB scratch allocation, where a store can overwrite a live input and race a neighbouring invocation at clipped edges. For eight exactly identified bytecodes — matched by size and FNV-1a hash, and additionally verified to hold an `OpConstant` of that value at the expected word before anything is written — the constant is rewritten so the store lands beyond any scratch buffer this provider supports. That guard can be enabled on its own with `BC250_FSR4_RESOLUTION_GUARD=1`.

`0007` flips every FSR4 candidate from opt-in to on by default — `BC250_FSR4_IMAGEPREP`, `BC250_FSR4_TEXTURE`, `BC250_FSR4_RESOLUTION_VARIANTS` and `BC250_FSR4_RESOLUTION_GUARD` all default on, with the pipeline cache key moved to `v3` so pipelines cached by an older driver are not reused. Each remains individually overridable. `BC250_FSR4_DISABLE=1` disables the profile-specific rewrites and image-preparation replacement; the generic GFX1013 lowering and independent masked-store correctness guard remain active. It does not reproduce a V3 or stock-Mesa comparison. The original kit's image-preparation and texture measurements were about 1% each at n=2 per arm. Later [v4 qualification](https://github.com/daniel-h-0/bc250-fsr4-fork/blob/v4.0.0-rc6/docs/qualification.md) and [matched game measurements](https://github.com/daniel-h-0/bc250-fsr4-fork/blob/v4.0.0-rc6/docs/performance.md) record the combined implementation's tested scope; those results do not qualify a newly built package binary.

The production patch directories are the ordered build series. The stable,
lib32 and Mesa-Git preparation scripts stage every patch from their respective
directory. Before promotion, `scripts/check-fsr4-driver.py` examines the actual
packaged RADV ELF for the compiled v4 path and verifies its architecture. This
prevents publishing only V3 while uploading unused v4 patches beside it; it is
a build-coverage check, not a replacement for GPU correctness or gameplay tests.

Upstream notes the 4K+ bucket previously failed to show an uplift and is curious whether the multi-bucket logic changes that. That is unverified here, as are `0006`'s performance effects generally.

Stable Mesa is built with:

```text
-march=x86-64-v3 -mtune=znver2
```

### KytyPS5 DCC display-buffer import (`0008`)

**Off unless `RADV_BC250_KYTY_DCC_IMPORT=1`** (read once when the Vulkan device is created, GFX1013 only). Unset, the driver is byte-for-byte the `0001`-`0007` driver in behaviour: nothing is listed, created or skipped differently, so no Steam game is affected. KytyPS5-Native sets the variable in its own process only.

Purpose: a PS5 title can draw its display buffers with DCC and keep the DCC metadata in a separate allocation (GT7: pixels at `0x200a00000 + n*0x1fe0000`, metadata at `0x1200000000 + n*0x30000`, `DCC_CONTROL 0x80208`: 64-byte compressed blocks, independent 64-byte blocks, pipe-aligned). Stock RADV cannot import that as a Vulkan image: it wants the DCC plane right after the pixels in the same memory, refuses `DISJOINT` for modifiers, lists no GFX10 modifier with 64-byte blocks, and would overwrite the live metadata with clear codes on an `UNDEFINED` transition. Kyty therefore copies such buffers to a plain buffer in a GPU pass inside the title's frame.

With the switch on:

- modifier `0x020000000091bb02` (GFX10 `64K_R_X`, DCC, 64B max compressed, independent 64B, pipe-aligned, constant encode, `PIPE_XOR_BITS` from the chip) is listed for 32bpp colour formats, with sampled, transfer-source, blit-source and `DISJOINT` features only (read-only);
- an image created `DISJOINT` with it gets a private virtual BO, as sparse images do; memory plane 0 (pixels) is page-mapped at its start and memory plane 1 (DCC) at the surface's metadata offset, each from its own `VkDeviceMemory` at the page-aligned `pPlaneLayouts` offset (`vkBindImageMemory2` with `VkBindImagePlaneMemoryInfo`, `MEMORY_PLANE_0/1`);
- layout transitions never touch these images' metadata;
- `ac_surface`'s debug assert that NAVI10/GFX1013 L2 supports only independent 128B blocks lets this modifier through: the PS5 title's colour block wrote the DCC on the same chip, and only the texture unit reads it.

Checked here: applies on top of `0001`-`0007` against Mesa 26.3.2; the driver builds; a test on Mesa's amdgpu drm-shim (no GPU, test-only GFX1013 device entry) passes 19 checks: unset, nothing is listed and the first `UNDEFINED` barrier clears the DCC as stock RADV does; set, the modifier is listed read-only with `DISJOINT`, a two-allocation import is sized, bound, viewed and destroyed, bad offsets and short memory are refused, and the barrier leaves the DCC alone; addrlib on a 16-pipe GFX10.1 model gives 3840x2160 2_10_10_10 pixels of `0x1fe0000` bytes (GT7's buffer spacing) and DCC of `0x28000` bytes at a 4 KiB-aligned offset (inside GT7's `0x30000` spacing). On a BC-250 (16 pipes, `GB_ADDR_CONFIG 0x00100044`), with this driver loaded for Kyty only: the same test passes on the GPU, and in KytyPS5-Native GT7's DCC display buffers read through the import match Kyty's plain copy bit for bit (8 of 8 comparisons, 2 runs; the same memory read without DCC differs in ~60,000 pixels), so the texture unit decodes these 64-byte blocks on GFX1013. Showing frames from the import instead of the copy cuts Kyty's presentation work by about 0.65 ms of GPU time per frame (2 runs each). The `mesa-git` copy is rebased onto Mesa main `c3f9abcb910`: it applies with no offset or fuzz after the mesa-git `0001`-`0007`, the driver builds, and the drm-shim test gives the same results. Not checked: lib32 builds; titles other than GT7 (Ghost of Yotei's buffers have not been tried).

### KytyPS5: every DCC layout, CB decompress for the unreadable ones (`0009`)

**Off unless `RADV_BC250_KYTY_DCC_IMPORT=1`**, as `0008`; unset, nothing changes.

Purpose: PS5 titles do not all draw their display buffers with GT7's layout. Hollow Knight: Silksong uses `DCC_CONTROL 0x48`: 256B max compressed blocks, neither independent-64B nor independent-128B. The colour block writes that layout, but the texture unit of GFX1013 does not decode it (on the PS5 only the display engine reads these buffers): every texture read of them, Kyty's copy pass and a `0008`-style import alike, showed per-pixel colour noise.

With the switch on:

- `ac_bc250_kyty_dcc_modifier(info, layout)` builds every GFX10 layout a title can use (independent 64B, independent 128B, max compressed 64/128/256B, constant encode): 24 modifiers, listed for 32bpp colour formats. `0008`'s modifier `0x020000000091bb02` is one of them, unchanged; Silksong's is `0x020000000088bb02`.
- An image imported with any of them except the layout measured to read right (independent 64B, 64B max: GT7, Ghost of Yotei) gets the colour block's own `DCC_DECOMPRESS` pass (`radv_decompress_dcc`) on each acquire from the foreign owner on the graphics queue, in place, before it is read: blocks written back uncompressed, keys set to uncompressed. Modifier images have no predication slot, so the pass always runs.

Checked here: applies on top of `0001`-`0008` against Mesa 26.3.2 and Mesa main; both build. On a BC-250 with KytyPS5-Native (`KYTY_PRESENT_DCC_IMPORT=3`): Silksong's title menu clean, its metadata all "uncompressed" after the pass; GT7 and Ghost of Yotei imported with the 64B modifier, no pass, unchanged. Not measured: the pass's GPU cost; Silksong past its menu.

### Compute wave numbers from the local IDs (`0010`)

**On by default on GFX1013; `RADV_BC250_WAVE_ID=0` turns it off** (read once when the Vulkan device is created; part of the pipeline cache key, so programs of one setting are never taken from the shader cache for the other). Other chips are unchanged.

Purpose: GFX10.1 gives a compute shader no wave number (GFX10.3 does). Mesa takes the low 6 bits of the ordered append term in `tg_size` for it, for `gl_SubgroupID` and `gl_LocalInvocationIndex` in groups of more than one wave. That is right only while the counter behind the term starts at 0. On a BC-250 the graphics queue was seen to number its waves from 455, 309, 583 and 506, each value staying until something moved it again, and from 0 after a restart; the compute queue always from 0. Shaders that use the number then address the wrong group-shared memory: FSR 4 (the full model, through vkd3d-proton) builds up no history, its picture flickers and stays coarse until a restart. What moves the counter is not proven: twice it was at 0 before one PS5 title ran in an emulator and off zero after it, so any program that uses ordered append on the graphics queue is a candidate. It stays moved for every program started later. The kernel can reset it per submission (`AMDGPU_IB_FLAG_RESET_GDS_MAX_WAVE_ID`), but `gfx_v10_0.c` does so only for compute rings.

With the patch, compute and task shaders derive both values from the local invocation IDs: index = x + y * size_x + z * size_x * size_y, wave = first lane's index >> log2(wave size). Only the ID registers of the dimensions larger than 1 are enabled, and only in shaders that need them. The driver's own shaders that can run partly filled groups of more than one dimension (`radv_unaligned_dispatch`) keep the old way; none of them reads either value.

Checked here: applies with no fuzz on top of `0001`-`0009` against Mesa 26.3.2, 26.3.3 and Mesa main (`2f8478ce085`).

Measured on a BC-250 (40 CUs) with a test program that feeds FSR 4 the same made-up frames (error of the picture, lower is better) and one that checks the wave numbers of 10 group shapes in wave32 and wave64:

| Build | Counter | Off | On |
|---|---|---|---|
| this series on 26.3.3, `libvulkan_radeon.so` only | 506 | 24.98-25.00 (n=4), 19 of 20 cases wrong | 8.80 (n=4), 0 of 20 wrong |
| private build before the switch | 455, 309 | 24.7 (n=4), 19 of 20 wrong | 8.80 (n=2), 0 of 20 wrong |
| private build before the switch | 0 | 8.80 (n=4), 2.18 ms per frame | 8.80 (n=4), 2.17 ms per frame |

The 26.3.3 library was built from the package's own PKGBUILD with the other drivers, OpenGL, video and the layers switched off. Its runs alternated on and off with one cache folder, so the switch does keep the cached programs apart. The private build used the same formula without the switch and without the exceptions for the driver's own shaders and variable group sizes; the numbers in the header of `0010` and in the commit that added it come from that build. GPU time with the counter at 0 has not been measured on the 26.3.3 build.

PC games: 3,439 compute pipelines from the Fossilize databases of nine games, compiled with the 26.3.3 library both ways: 116 programs in four games change, none loses waves, the largest growth in code size is 0.17 %, and the totals get slightly smaller. For the largest of these games 2,400 of 3,855 pipelines were compiled.

## Patched stable CachyOS lib32-mesa

`lib32-mesa` comes directly from the current CachyOS `mesa/lib32-mesa/PKGBUILD` at the same pinned packaging commit.  
It receives the same ten-patch production series and runtime gating as stable 64-bit Mesa. Source inclusion and a successful build do not by themselves extend the upstream v4 binary qualification to 32-bit workloads.

The clean Arch build container explicitly enables `[multilib]` before dependency resolution.

## Optional patched CachyOS mesa-git

Mesa-Git also uses the current CachyOS PKGBUILD and **unchanged upstream `customization.cfg`**.  
The workflow resolves Mesa `main` first and pins that exact commit through CachyOS' `mesa-userpatches/user.cfg` mechanism, so the source cannot move during a build.

CachyOS' `_lib32=true` remains enabled.  
One Mesa-Git build therefore produces the matched pair:

```text
mesa-git
lib32-mesa-git
```

The Git variant carries a separately rebased copy of `0001`-`0010`:

```text
patches/mesa-git/0001-gfx1013-compute-queue-fix.patch
patches/mesa-git/0002-bc250-directmesh.patch
patches/mesa-git/0003-bc250-fsr4-v3.patch
patches/mesa-git/0004-bc250-fsr4-combined-unroll.patch
patches/mesa-git/0005-bc250-fsr4-imageprep-texture.patch
patches/mesa-git/0006-bc250-fsr4-resolution-variants.patch
patches/mesa-git/0007-bc250-fsr4-production-defaults.patch
patches/mesa-git/0008-bc250-kyty-dcc-import.patch
patches/mesa-git/0009-bc250-kyty-dcc-layouts.patch
patches/mesa-git/0010-bc250-compute-wave-id.patch
```

The same runtime gating as stable Mesa applies: `0001`, the FSR4 patches `0003`-`0007` and `0010` are on by default, and DirectMesh is on by default with a BC-250 (`RADV_DIRECTMESH=0` turns it off).

**`0002` is a real port, not a copy.** DirectMesh was written against Mesa 26.2.1, and Mesa main has moved underneath it in ways a clean `patch` run does not reveal — most of the incompatibilities surfaced as compile errors, not conflicts. Each one is resolved by keeping upstream's change and re-applying DirectMesh's intent on top, and the patch header lists them all. The ones worth knowing about:

- **A workaround Mesa main deleted is carried again.** GFX1013 firmware hangs on `DISPATCH_TASKMESH_INDIRECT_MULTI_ACE` with a zero indirect count. RADV had a driver-side workaround, which DirectMesh builds on and extends for GFX1013's additional zero-dimensional ACE hang. Mesa main removed it in [`5d95a8f141d`](https://gitlab.freedesktop.org/mesa/mesa/-/commit/5d95a8f141d) and now refuses task/mesh on affected firmware — but on the BC-250 that firmware is what there is. `0002` restores the deleted code from `5d95a8f141d^` with DirectMesh's refinement, including the count-buffer allocation in the indirect-count entry point. The BC-250 never goes through main's refusal (it is GFX10.1, and DirectMesh exposes mesh through its own path), and every other device keeps upstream's behaviour. That is roughly 60 lines of code upstream no longer has, so it has to be re-checked whenever the surrounding RADV code moves. The stable series does not need this: neither 26.2.4 nor 26.2.5 carries the removal.
- **The compiler cache key grew by one word.** DirectMesh used all 28 spare bits of the key's second word on 26.2.1; main has since spent two of them, so its flags spill into a third word, padded explicitly so the byte-hashed key never contains uninitialised bits, and the key's size pin moves from 24 to 28 bytes.
- **Renamed internals**: `RADV_CMD_FLAG_*` flush bits became `AC_BARRIER_*` (mapping taken from upstream's own rename commit), `radv_emit_cache_flush` gained an argument that only matters on GFX11+, NGG face culling moved from front/back to determinant-sign bits, and the per-family queue arrays were flattened.
- **Three changes compiled fine but meant something different on main**, and were found by review rather than by the compiler: main's barrier rework stopped implying the "command processor waits for the shader engines" flag that DirectMesh's flushes relied on before the next draw reads its arguments, so it is now set explicitly on each; main's new rasterizer-discard branch in the Mesh lowering exports nothing, which hangs GFX10 hardware, so the chip's fully-culled workaround is emitted there as the other discard paths already do; and main moved the mesh-query emulation check, which would have silently compiled GFX1013 shaders without query counters.
- **Three more were found in the final review and handled.** An experimental, opt-in merge option (`RADV_BC250_MESH_MERGE`, not part of the `RADV_DIRECTMESH` preset and never run on hardware by its author) reads a value through an internal intrinsic that main now treats as a push constant, so its option A is pinned off on main until it is ported. Main newly rewrites Mesh/Task shared-memory access into subgroup shuffles, which would change which DirectMesh route a shader takes; that rewrite is skipped for Mesh/Task while DirectMesh is on, keeping the routes the author validated. And a VRS safety backstop that main narrowed to pipelines with a fragment shader is kept unconditional for the no-op VRS.
- **One upstream optimisation is deliberately not taken.** Main skips the Mesh finale barrier under rasterizer discard; DirectMesh's culling and compaction passes read shared memory written before that barrier, so it stays unconditional, as it was for every GPU before.

There is deliberately no separate `series` file. The build script explicitly applies the ten numbered patches in order through CachyOS' `mesa-userpatches` mechanism.

To switch explicitly to Git Mesa:

```bash
sudo pacman -S bc250-cachyos/mesa-git bc250-cachyos/lib32-mesa-git
```

