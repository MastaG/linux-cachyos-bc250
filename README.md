# BC-250 CachyOS kernels + Mesa + AI repository

[![Build and publish BC-250 CachyOS kernels and Mesa](https://github.com/MastaG/linux-cachyos-bc250/actions/workflows/build-release.yml/badge.svg)](https://github.com/MastaG/linux-cachyos-bc250/actions/workflows/build-release.yml)

A pacman repository for the **AMD BC-250** on CachyOS: patched kernels, patched
Mesa with working FSR4, ready-made FSR4 Proton builds, and Dolby Digital audio
output. Everything is prebuilt — you add the repository and install packages.

Packages: <https://github.com/MastaG/linux-cachyos-bc250/releases/tag/repo>

> **Running 8 CPU cores?** Your SMU firmware must be patched to match — there
> is no supported fallback for unlocking 8 cores on stock SMU firmware anymore.
> See [step 5](#5-running-8-cpu-cores) before you do anything else with core
> count. Everything below this applies equally either way.

## What you get

| Package | What it is |
|---|---|
| `linux-cachyos-bc250` | Stable BC-250 kernel (`-rc` and `-bore` variants also built), with the `nct6687` fan and temperature driver built as a module (step 2 loads it at boot), plus VRM and (opt-in) GDDR6 temperature drivers |
| `mesa` / `lib32-mesa` | Patched Mesa: GFX1013 async compute on by default, mesh/task shaders (on by default with a BC-250, `RADV_DIRECTMESH=0` turns them off), FSR4 support |
| `mesa-git` / `lib32-mesa-git` | Same patches on Mesa main, optional |
| `proton-cachyos-native-bc250` | CachyOS Proton with FSR4, built for Zen 2 |
| `proton-cachyos-slr-bc250` | The same, on the Steam Linux Runtime: the one for anti-cheat games |
| `protonge-latest-bc250` | GE-Proton with FSR4 ready to go |
| `bc250-dual-audio` | Dolby Digital 5.1 output over DisplayPort |
| `bc250-cec` | Identifies as `SteamOS` over HDMI CEC; retrains the link when the display powers on or switches to the board |
| `bc250-fixes` | Small corrections for other packages: a pacman hook that repairs the broken Return to Gaming Mode shortcut from `cachyos-handheld`, makes the Steam beta's `/run/host/...` tool paths resolve, removes `steamos-manager` -- whose session-switch half does not work against this image's display manager, so *Switch to Desktop* bounces back to Steam -- and runs the kernel's `ksoftirqd` threads at real-time priority (`bc250-ksoftirqd-rt.service`), above KytyPS5-Native's real-time game threads, so GPU page-table updates are not starved (late flushes, game watchdog aborts, GPU page faults), sets the real-time round-robin time slice to 4 ms as on the PS5 (`kernel.sched_rr_timeslice_ms`, kernel default 100; only matters for Kyty's `KYTY_THREAD_RT=1`), and starts the `scx_lavd` scheduler without its futex boosting (`--no-futex-boost` in `/etc/scx_loader.toml`, unless you configured lavd there yourself): its futex hooks cost CPU on every wake of a game's threads and can leave a thread stuck behind a pinned real-time thread. Once each, and never again after (marker files `/etc/.swappiness_tweaked` and `/etc/.dynamic_uma`, so your own later choice stays): `vm.swappiness` 100 -> 10 where a file in `/etc/sysctl.d` or `/etc/sysctl.conf` sets 100 (only that line is changed, nothing is added; in a dense-city drive this cut a PS5 game's major page faults from 12/s to 2/s), and on boards with a 256 or 512 MiB carve-out that boot with Limine, `amdgpu.bc250_dynamic_uma=1` added to the existing line in `/etc/default/limine` plus `limine-mkinitcpio`, unless the parameter is already there ([below](#call-for-testers-a-free-vram-carve-out-for-the-screen-bc250_dynamic_uma)); GRUB and systemd-boot systems are left alone |
| `bc250-paccache-cleanup` | Optional: empties the pacman package cache after every update, to save disk space |
| `bc250-ch7218-fw` | Optional: UGREEN's updater and seven firmware images for the UGREEN DP-to-HDMI 2.1 adapter, behind a manual flash command (see [docs/HDMI.md](docs/HDMI.md#ugreen-dp-to-hdmi-21-adapter-firmware-optional)) |
| `bc250-atmos` | Optional: height sound (7.1.4) for all programs, as Dolby Atmos with your own encoder files or through a receiver's DTS Neural:X (see [its README](packages/bc250-atmos/README.md)) |
| `bc250-vcn-fw` | Parked: the firmware file for the BC-250 VCN video-block experiment. No shipped kernel uses it (see [Hardware video (VCN)](#hardware-video-vcn-parked)) |
| `bc250-pytorch` | Optional: PyTorch with ROCm built for the BC-250 GPU, in its own Python under `/opt` (see [docs/ROCM.md](docs/ROCM.md#pytorch-bc250-pytorch)). New: tested on one board so far |
| `q36-git` | Optional: [QuarkStar (q36)](https://github.com/Ninnix/q36), Vulkan LLM inference written for the BC-250, built from its `main` branch. Not part of the meta package: `sudo pacman -S q36-git`. |
| `linux-cachyos-bc250-meta` | Installs the recommended set in one go |

Emulator packages for the BC-250 are maintained in a separate repository, with its own pacman repository: [bc250-emulators](https://github.com/MastaG/bc250-emulators).

---

## Kernel choices

The repository always builds these three independent kernel families:

| Package | CachyOS source | Purpose |
|---|---|---|
| `linux-cachyos-bc250` | `linux-cachyos` | Stable/default BC-250 kernel |
| `linux-cachyos-rc-bc250` | `linux-cachyos-rc` | Release-candidate/testing kernel |
| `linux-cachyos-bore-bc250` | `linux-cachyos-bore` | Stable-series BORE kernel |

Each has a matching `-headers` package.  
The package names are intentionally different, so multiple variants can remain installed side-by-side as fallback/test kernels.

The old `CACHYOS_SOURCE_VARIANT` switch and the Linux 7.3 RC guard are gone.  
The workflow follows all three upstream CachyOS packages independently and rebuilds only the kernel family whose fingerprint changed.

---

## Quick start for BC-250 users

### 1. Add the BC-250 package repository

On CachyOS, run this once:

```bash
sudo sed -i \
  -e '/^[[:space:]]*\[bc250-cachyos\][[:space:]]*$/,/^[[:space:]]*Server[[:space:]]*=[[:space:]]*https:\/\/github\.com\/MastaG\/linux-cachyos-bc250\/releases\/download\/repo[[:space:]]*$/d' \
  -e '/^[[:space:]]*\[cachyos-v3\][[:space:]]*$/i [bc250-cachyos]\nSigLevel = Optional TrustAll\nServer = https://github.com/MastaG/linux-cachyos-bc250/releases/download/repo\n' \
  /etc/pacman.conf
```

The repository is inserted directly above `[cachyos-v3]`.  
That priority is intentional because this repository also provides patched Mesa packages.

On plain Arch Linux, add the same block manually above the normal repositories:

```ini
[bc250-cachyos]
SigLevel = Optional TrustAll
Server = https://github.com/MastaG/linux-cachyos-bc250/releases/download/repo
```

#### Optional: the emulator repository

Emulators for the BC-250 have their own package repository:
[bc250-emulators](https://github.com/MastaG/bc250-emulators). To add it, run this once
(running it again does nothing):

```bash
grep -q '^\[bc250-emulators\]' /etc/pacman.conf || printf '\n[bc250-emulators]\nSigLevel = Optional TrustAll\nServer = https://github.com/MastaG/bc250-emulators/releases/download/repo\n' | sudo tee -a /etc/pacman.conf >/dev/null
sudo pacman -Sy
```

Which emulators it has and how to set them up is in that repository's README.
Its Steam sync tools can also check their "Sync … games" shortcut at every
login; that is opt-in, per user:

```bash
systemctl --user enable kytyps5-native-syncer   # KytyPS5-Native: "Sync PS5 games"
systemctl --user enable lichii-syncer           # Lichii: "Sync Switch 2 games"
```

### 2. Enable the BC-250 fan/sensor driver at boot

```bash
printf '%s\n' 'nct6687' | sudo tee /etc/modules-load.d/nct6687.conf >/dev/null
```

All three kernels contain the external `nct6687` driver as an in-tree-built module.

#### VRM and GDDR6 temperature drivers

All three kernels also include two BC-250 sensor drivers by Hexxeh. Neither needs a separate package or DKMS.

##### VRM telemetry (`bc250_vrm`): on by default

Reads the CPU and GPU rail voltage, current, temperature and power, plus the 12 V input, from the board's VRM controller.

- **No hardware modification needed** since the driver's v1.1.0: it reads the VRM through the SMBus master of the board's NCT6687 Super I/O chip, next to the `nct6687` fan and temperature driver (each uses its own port of the chip). Older versions needed wired SMBus lines. Upstream: [Hexxeh/bc250-vrm-dkms](https://github.com/Hexxeh/bc250-vrm-dkms).
- **Nothing to enable.** The module loads automatically on every BC-250.
- **To check it:** `sensors bc250_vrm-*` should list `CPU VRM Temp`, `GPU VRM Temp` and the rest.

##### GDDR6 memory temperatures (`bc250_memory`): off by default

Reads the temperature of each of the eight GDDR6 chips, plus a hotspot and an average. Upstream repository: [Hexxeh/bc250-memory-dkms](https://github.com/Hexxeh/bc250-memory-dkms).

**This one is disabled by default until it has had more widespread testing.** It works by adding a small temperature readout to the SMU, the chip that manages the board's power and clocks, each time it loads; nothing is changed permanently. It needs **SMU debug access unlocked**, either by a BIOS that does this or with [bc250-smu-unlock](https://github.com/rw-r-r-0644/bc250-smu-unlock); without it the driver refuses to load and changes nothing.

To enable it at boot:

```bash
printf '%s\n' bc250_memory | sudo tee /etc/modules-load.d/bc250-memory.conf >/dev/null
```

Reboot, or load it right away with `sudo modprobe bc250_memory`, then check:

```bash
sensors bc250_memory-*
```

You should see `VRAM Hotspot`, `VRAM Average` and `VRAM Chip 0` to `VRAM Chip 7`. If `modprobe` fails, `sudo dmesg | grep bc250_memory` says why (usually SMU debug access is locked).

To disable it again, remove the file and reboot:

```bash
sudo rm /etc/modules-load.d/bc250-memory.conf
```

One more caution: `bc250_memory` talks to the SMU through the same mailbox as `bc250-smu-oc` and other SMU tools, and they cannot coordinate with each other. Avoid running an SMU tool, such as an overclock detection run, while something like MangoHud or CoolerControl is polling the memory temperatures.

### 3. Install a kernel

The stable kernel is the recommended default:

```bash
sudo pacman -Syu linux-cachyos-bc250 linux-cachyos-bc250-headers
```

Or install [`linux-cachyos-bc250-meta`](#linux-cachyos-bc250-meta) instead, which pulls in the stable kernel, its headers, and the other BC-250 extras (currently `bc250-dual-audio`, `bc250-cec`, `bc250-fixes`, and all three FSR4 Proton packages) together, and picks up any new ones added to it in the future on a normal `pacman -Syu`.

Optional RC/testing kernel:

```bash
sudo pacman -S linux-cachyos-rc-bc250 linux-cachyos-rc-bc250-headers
```

Optional BORE kernel:

```bash
sudo pacman -S linux-cachyos-bore-bc250 linux-cachyos-bore-bc250-headers
```

Because the package names are separate, installing the RC or BORE variant does not require removing the stable BC-250 kernel.

With `[bc250-cachyos]` above the normal CachyOS repositories, installed stable Mesa and lib32-Mesa split packages also update to the patched BC-250 builds during a normal `pacman -Syu`.  
`mesa-git` and `lib32-mesa-git` remain opt-in alternatives.

### 4. Reboot and verify

```bash
sudo reboot
```

After rebooting:

```bash
uname -r
lsmod | grep nct6687
```

### 5. Running 8 CPU cores?

Check what your board reports:

```bash
lscpu | grep '^Core(s) per socket'
```

Skip the rest of this step if that says `6` — everything works out of the box and nothing here applies to you.

> ## ⚠️ If you unlocked 8 cores, your SMU firmware MUST also be patched
>
> **There is no supported fallback for running 8 cores on stock, unpatched SMU
> firmware.** An older kernel patch set used to offer
> `amdgpu.cs_legacy_8core_metrics=1` as a workaround for that combination — it
> has been **removed**. It only ever produced partial, gap-riddled telemetry,
> and kept people running an unsupported firmware/kernel combination without
> realizing it. If your BIOS unlocks 8 cores without also patching the SMU
> firmware, your telemetry (clocks, power, temperatures, `gpu_busy_percent`,
> MangoHud, everything) **will read as garbage**, because the kernel decodes
> the 8-core table assuming the patched layout unconditionally.
>
> Patch your SMU firmware. Two ways to do it, pick one:
>
> - **Flash a prebuilt UEFI firmware** that bundles the core unlock with the
>   SMU patch — the easiest option for most people:
>   <https://github.com/Forbidden-Darkness/AMD-BC-250-UEFI-v2.2-Firmware-Menu-Script/releases>
>   Follow that repository's own instructions — it ships a script that unpacks
>   the firmware to a USB stick and reboots you into the flashing environment.
>   Flashing firmware can brick a board if it is interrupted, so read its
>   README first and do not do it on a machine you cannot afford to lose.
>   Or, as a test version, our own combination with TPM 2.0 and the CU unlock
>   in the BIOS: <https://github.com/MastaG/bc250-bios>. It needs kernel
>   7.4.0-6.560 or newer.
> - **Patch the SMU firmware yourself from a running system**, if you would
>   rather not flash a new BIOS:
>   <https://github.com/rw-r-r-0644/bc250-smu-unlock>

The kernel picks the right decoding automatically once your firmware is patched, so there is nothing to configure:

| Your BIOS | Supported? | What you get |
|---|---|---|
| 6 cores (stock) | Yes | Normal telemetry, nothing to do |
| Unlocks 8 cores **and** patches the SMU | Yes — this is the default once you flash it | Clock, power, temperature and C0 residency for **all 8 cores** |
| Unlocks 8 cores on **stock, unpatched** SMU | **No** | Garbage telemetry — patch your SMU firmware, see above |

To confirm you are actually on the patched layout, look at per-core temperatures in `amdgpu_top`: all eight should be plausible room-temperature-and-up values. If most of them read zero or nonsense, your SMU firmware is not patched — fix that before reporting a telemetry bug.

---

## Mesa behavior, performance and stability

The patched Mesa packages enable the GFX1013 async-compute path by default; no environment variable is required for normal use.  
Games that benefit from async compute can see a significant performance improvement. In current BC-250 community testing, Cyberpunk 2077 has shown gains of roughly 10–15 FPS.

Async compute can also increase GPU load and voltage requirements.  
Some BC-250 systems that were previously stable have shown green-screen or black-screen GPU crashes after enabling the async-compute path. Community reports indicate that some boards need a small GPU-voltage increase to remain stable, with around +25 mV being sufficient in several cases. This is not required on every BC-250: if the GPU is stable, no voltage change is needed.

### Compute wave numbers

Some compute shaders ask in which wave of their group they run. This chip does not say, and Mesa's substitute can be wrong on the graphics queue until the next restart; FSR 4 then flickers. The packages compute the number another way, on by default. `RADV_BC250_WAVE_ID=0 %command%` brings the old way back for comparison. Details: [docs/PATCHES.md](docs/PATCHES.md#compute-wave-numbers-from-the-local-ids-0010).

### Mesh and task shaders (DirectMesh)

The patched Mesa packages include [DirectMesh](https://github.com/lonewolf0622/bc250meshtaskwork) by lonewolf0622: `VK_EXT_mesh_shader` (Mesh **and** Task shaders) and `VK_KHR_fragment_shader_barycentric` for the BC-250, so D3D12 games that need mesh shaders run through Proton / vkd3d-proton. Since v1.2 it also supports D3D12 `ExecuteIndirect` with mesh draws (device-generated commands, which Crimson Desert needs) and multiview with mesh shaders; v1.3 adds indexed mesh draws, which its author measures at about 1.5–1.9x faster than v1.2 for meshlets of 96 vertices or more, and v1.3.1 keeps that route's storage in GTT instead of VRAM, which fixed a GPU hang at 4K. Since v1.3.1 it is on by default whenever a BC-250 (PCI `1002:13fe` or `1002:143f`) is present, so no launch option is needed. The packages now carry **v1.4**: Mesh shaders that used to be refused (objects missing, or a 3D world that stays black while menus work) now render through its new Task index route, which is slower than the Mesh route and only used when no Mesh route fits (`RADV_BC250_MESH_TASK_IDX=0` turns it off). Its author ran it through a BC-250 GPU gate but not yet in games. The switch is unchanged (`RADV_DIRECTMESH=0/1`, on with a BC-250); upstream's automatic RDNA1 default is not enabled here (see docs/PATCHES.md). To switch it off for a game, set this in the game's Steam launch options:

```text
RADV_DIRECTMESH=0 %command%
```

Any value other than `1` turns it off (`RADV_DIRECTMESH=1` forces it on). DirectMesh also turns on fragment shader barycentrics and a no-op variable-rate-shading extension (always full-rate shading), which vkd3d-proton needs before it reports DirectX 12 Ultimate. With it off none of this is exposed and the driver is the plain BC-250 driver, with FSR4 support still on; other GPUs are never affected. Mesh workgroups are drawn on a safe direct path that rules out the index patterns that hang this chip; a shader nothing can prove safe falls back to an older protected path or is refused at pipeline creation, never drawn unprotected. Its author reports 3,558/3,558 Vulkan CTS mesh-shader cases passing on real hardware with no hangs, and Final Fantasy VII Rebirth, Control, Hellblade 2, Alan Wake 2 and Crimson Desert running with mesh shaders.

This replaces the older `RADV_GFX103=1` override, which only worked for Final Fantasy VII Rebirth and had broken task shaders; that variable no longer does anything. While mesh shaders are enabled, D3D12 games (vkd3d-proton) do not get graphics pipeline libraries or shader objects; D3D9-11 games through DXVK keep them. Mesh pipeline-statistics queries and per-primitive shading rate from mesh shaders are not supported. DirectMesh also turns on wider NGG culling and a different render-target compression setting for everything the game draws, not only mesh shaders, so compare with and without it if a game looks wrong. `RADV_DEBUG=nomeshshader` hides mesh shaders again for comparison, and `RADV_BC250_MESH_IDXPASS=0` turns off just the indexed route introduced in v1.3. If a game hangs, boot with `amdgpu.gpu_recovery=0` so the machine stays reachable over SSH, and include `dmesg`, the game and your launch options in the report. After updating to the 26.2.5 Mesa build, shader and pipeline caches rebuild themselves once — the update moves a bit layout inside the driver's cache key — and from the second launch onwards everything behaves as before. Details: [docs/PATCHES.md](docs/PATCHES.md#patched-stable-cachyos-mesa).

---

## HDMI 2.1 adapters, 4K120 and VRR

4K120 with full 4:4:4 colour over a DP-to-HDMI 2.1 adapter, fixes for UGREEN /
CH7218 and Cable Matters / VMM7100 adapters (black screens, 4:2:2 after standby,
losing the picture on a mode change), VRR through an adapter, and the optional
UGREEN adapter firmware: see **[docs/HDMI.md](docs/HDMI.md)**.

## FSR4-capable Proton (opt-in)

Three packages, same idea: a Steam compatibility tool with everything FSR 4.1.1
needs on this hardware already inside it — the AMD FSR4 provider, OptiScaler,
OptiPatcher, [fakenvapi](https://github.com/optiscaler/fakenvapi) and a
known-good OptiScaler configuration.

| package | base | anti-cheat games | notes |
|---|---|---|---|
| `proton-cachyos-native-bc250` | CachyOS's Proton, from source | no | the fastest: no runtime container |
| `proton-cachyos-slr-bc250` | the same Proton, from source | **yes** | Steam Linux Runtime build |
| `protonge-latest-bc250` | GE-Proton, repacked | yes | tracks GE's own releases within hours |

Both CachyOS packages are compiled for this hardware (`-O3 -march=x86-64-v3
-mtune=znver2`) rather than repacked from someone's generic release. They differ
only in where they run: the native one talks to the system directly, which is
quicker, while the SLR one runs inside the Steam Linux Runtime — the environment
games with EasyAntiCheat or BattlEye require, and the one the native build cannot
offer.

```bash
sudo pacman -S proton-cachyos-native-bc250      # or
sudo pacman -S proton-cachyos-slr-bc250         # or
sudo pacman -S protonge-latest-bc250
```

All three can be installed at once — `linux-cachyos-bc250-meta` pulls in all of
them — and all sit alongside the distro's own Proton packages. Restart Steam,
then pick **proton-cachyos-… (native, BC-250)**, **proton-cachyos-…
(BC-250)** or **GE-Proton <version> (BC-250)** under a game's Properties →
Compatibility.

**Anti-cheat, and why it needs saying.** These packages inject DLLs into the
prefix, which is exactly what anti-cheat software is built to notice, and
accounts have been banned for less. FSR4 and OptiScaler therefore switch
themselves off when a game is detected as using EasyAntiCheat or BattlEye. That
detection looks for Steam's layered anti-cheat runtimes and for the files both
products leave in a game directory — it is a safety net, not a guarantee. A game
whose anti-cheat arrives on first launch, or that lays its files out unusually,
will not be caught, and VAC leaves nothing to find at all. **If you play a game
with anti-cheat, set `PROTON_FSR4_UPGRADE=0 %command%` yourself rather than
relying on the detection**, or use a Proton without this payload in it.

If you accept the ban risk and want the upscaler in an anti-cheat game anyway,
switch the guard off: `BC250_FSR4_IGNORE_ANTICHEAT=1 %command%` for one game, or
for every game:

```bash
mkdir -p ~/.config/bc250-fsr4 && touch ~/.config/bc250-fsr4/ignore-anticheat
```

Delete that file to turn the guard back on. The launcher says in Steam's log
when it skipped the guard and why. Besides bans, anti-cheat may simply refuse
to start a game with OptiScaler loaded, so it will not work in every title.

**That is the whole setup.** No launch options, no DLLs to copy into game
folders, no environment variables. A game you have not set up yet starts with
**No upscaling**: the [upscaler menu](#the-upscaler-menu) at its launch lets you
pick one, and the [settings file](#settings-for-every-game) can change that
default or keep the menu away for every game.

**fakenvapi** is bundled and always active — there is no variable to enable it.
It stands in for `nvapi64.dll` so OptiScaler can reach AntiLag 2, Vulkan
AntiLag+, XeLL or LatencyFlex in games that would otherwise need NVIDIA Reflex.
OptiScaler picks whichever of those the hardware supports; on the BC-250 that
means the Reflex-shaped latency path works without an NVIDIA GPU. Unlike the
pinned OptiScaler build, fakenvapi is **tracked live**: a new upstream release
changes all three packages' fingerprints and they rebuild with it.

All three need the `vulkan-radeon` package from this repository: the provider calls
into FSR4 support that lives in our patched RADV, not in stock Mesa. They also
work under Heroic and Lutris, which run them through umu. (Flatpak Steam cannot
see them — its sandbox has its own `/usr`.)

### Launch options

Per game, if you want them:

```text
BC250_FSR4_DEBUG=1 %command%              # FSR4 watermark + OptiScaler log + PROTON_LOG
PROTON_FSR4_UPGRADE=0 %command%           # turn the packaged FSR4 upgrade off
PROTON_USE_OPTISCALER=freefg-hlxdlss %command%  # force one of the upscalers by name
                                          # every launch (see below); skips the menu
PROTON_OPTISCALER_MENU=1 %command%        # show the upscaler menu again after "Save selection"
PROTON_OPTISCALER_MENU=0 %command%        # skip the menu, start with this game's current choice
BC250_OPTISCALER_EXTRA="A.B=c;D.E=f"      # override individual OptiScaler settings
PROTON_OPTISCALER_NAME=dxgi.dll %command% # load OptiScaler as dxgi instead of winmm
BC250_GAME_PRESET=0 %command%             # no known per-game settings (see Game presets)
BC250_GAME_PRESET=everything %command%    # apply all of this game's known settings again
```

### The upscaler menu

Every game launch first shows a small menu: the upscaler (**No upscaling**, where
a new game starts; **FreeFG + HLX FSR 4**; **FreeFG + HLX DLSS** with a choice of
**DLSS Model E** or **DLSS Preset K**; **FreeFG + HLX FSR 4 Full**; **FreeFG +
FSR 4 RC12**), **GPU spoofing**, **Enable frame generation**, **Use the game's
DLSS frame generation**, and **Save selection for next time**.
It works with a controller (Steam Controller, PS5 pad; D-pad or stick to move, A
to select, Start to start the game), with mouse and keyboard, in Gaming Mode and
on the desktop, and it waits until you choose.

- The upscaler the game is on now is pre-selected, read from the game's
  `OptiScaler.ini`: pick another one in the OptiScaler overlay (Insert, the
  Upscalers list, *Save Settings*) and the menu shows that one at the next
  launch. The frame generation box likewise shows what the game really does
  now. Pressing Start without touching anything changes nothing. An upscaler
  the menu does not list (XeSS, say, picked in the overlay) gets a row of its
  own, **Keep the overlay's choice**.
- Frame generation starts **off**: a new game gets `FrameGen.Enabled=false`
  written into its `OptiScaler.ini`. Tick **Enable frame generation** to turn it on, or turn it on
  in the OptiScaler overlay (Insert, Frame Gen mode, *Save Settings*); either way
  the box is ticked at the next launch, because it reads the game's own ini.
  The generator is already wired, so nothing else needs picking: FreeFG's XeFG,
  unless you picked something else in the overlay.
- Choosing another upscaler changes only that (`[Upscalers] Dx12Upscaler`):
  every upscaler is in the game's files already, so your other OptiScaler
  settings stay.
- **Use the game's DLSS frame generation** takes the game's own DLSS Frame
  Generation as the input for FreeFG's frame generation
  (`FrameGen.FGInput=dlssg`) instead of OptiFG: its motion vectors and its image
  without the HUD, so the UI is not interpolated. Ticking it also sets GPU
  spoofing to **On** (a game only offers DLSS FG on an "NVIDIA" card) and
  enables frame generation; then turn DLSS Frame Generation on in the game's own
  menu. It is the player's pick, so a known game's preset does not change it back.
  Unticked, the input returns to OptiFG.
- **GPU spoofing (DXGI)**: Auto lets OptiScaler decide (on when the game ships
  `nvngx_dlss.dll`, which is what brings its DLSS option); On and Off force it
  for this game. Like the frame generation box, it shows the prefix's current
  value and is written only when you change it.
- **No upscaling** runs the game as it ships, the same as
  `PROTON_FSR4_UPGRADE=0`: no FSR4 and no OptiScaler. It leaves the game's
  OptiScaler files and settings alone for when you come back.
- **Save selection** skips the menu from then on. `PROTON_OPTISCALER_MENU=1
  %command%` shows it again. `PROTON_OPTISCALER_MENU=0 %command%` skips it
  without saving anything: the game starts with its current choice (the last one
  picked in the menu or the overlay). A launch option that names an upscaler
  (`PROTON_USE_OPTISCALER=...`) skips it too. Anti-cheat games never see it,
  unless the anti-cheat guard is switched off (`BC250_FSR4_IGNORE_ANTICHEAT=1`
  or `~/.config/bc250-fsr4/ignore-anticheat`).
- No display, or `python-gobject`, `gtk4` or `sdl3` missing: no menu, and the
  game starts with its current choice (a new game: No upscaling, or the
  settings file's default).
- **Force apply known settings** appears only for a game the preset database
  knows (next section). Ticked, it applies them again over what the prefix has
  now: **Apply matching only** (the default) or **Apply everything**.

### Settings for every game

Steam has no launch option for all games, so the menu reads
`~/.config/bc250-fsr4/settings` (`key = value` lines, `#` starts a comment):

```ini
# Never show the menu by itself (PROTON_OPTISCALER_MENU=1 still shows it for one game).
menu = 0
# What a game you have not set up yet starts with:
#   off                  No upscaling (the default)
#   freefg-hlxfsr4       FreeFG + HLX FSR 4
#   freefg-hlxdlss       FreeFG + HLX DLSS, DLSS Model E
#   freefg-hlxdlssk      FreeFG + HLX DLSS, DLSS Preset K
#   freefg-hlxfsr4full   FreeFG + HLX FSR 4 Full
#   freefg               FreeFG + FSR 4 RC12
default = freefg-hlxfsr4
```

```bash
mkdir -p ~/.config/bc250-fsr4 && printf 'menu = 0\n' > ~/.config/bc250-fsr4/settings
```

`default` only decides how a new game starts (no menu choice and no OptiScaler
files in its prefix yet); a game you have played keeps its own choice. With
`menu = 0` and the default `off`, these packages behave like their upstream
Proton until you turn OptiScaler on for a game (`PROTON_OPTISCALER_MENU=1` once,
or `PROTON_USE_OPTISCALER=...`). A line the launcher does not understand is
skipped and named in Steam's log.

### Game presets

Known working OptiScaler settings per game are applied by themselves. They come
from two sources, merged every night into one file on the
[`bc250-game-presets`](https://github.com/MastaG/linux-cachyos-bc250/releases/tag/bc250-game-presets)
release:

- [FreeFG](https://github.com/daniel-h-0/freefg)'s recipes for the games its
  maintainers tested on a BC-250, with their OptiScaler settings (including the
  `XeFG.*` and `FrameGen.*` ones), frame-generation input and launch options
  such as `-dx12`. These always win.
- The [OptiScaler wiki](https://github.com/optiscaler/OptiScaler/wiki/), about
  750 games: settings, the conditions they come with ("for DLSS inputs", "on
  AMD/Intel"), and the DLL name OptiScaler needs where that is unusual.

The launcher downloads the file at most once a day into
`~/.cache/bc250-fsr4/game-presets.json.gz` and keeps using the old copy when it
cannot (offline, GitHub down): a game never waits more than a few seconds for it
and never fails to start because of it. The game is recognised by its Steam app
id, its `.exe`, or its name.

- **When:** on a fresh `OptiScaler.ini` only — a new prefix, or after switching
  upscaler, which starts fresh anyway. After that the INI is yours: what you
  change in the OptiScaler overlay stays. Launch options and the DLL name are
  applied on every launch, since they live nowhere else.
- **Matching** (the default): the tested BC-250 settings, plus the wiki's that
  have no condition or whose condition holds here (AMD, Linux, FSR4, the
  frame-generation input and output of the upscaler you picked). Settings
  OptiScaler already applies by itself are left out. When the wiki's tester ran
  OptiScaler under another DLL name than the package's `winmm.dll` (usually
  `dxgi.dll`), that name is used; a `PROTON_OPTISCALER_NAME` you set still wins.
- **Everything**: every setting the game has, whatever its condition (where the
  wiki gives several values for one setting, the matching one still wins). For a
  game that does not work with matching only. It can also apply fixes meant for
  NVIDIA or for another input, so try it rather than start with it.
- **Never touched**: settings this upscaler's OptiScaler does not have,
  the package's own wiring (library paths, the upscaler, the frame-generation
  output, logging, the overlay itself) and the frame generation on/off switch,
  which stays the menu's.
- What was applied is in `<compatdata>/bc250-game-preset.json` and in the game's
  log (`bc250-fsr4: applied the matching preset for ...`).

`PROTON_OPTISCALER_NAME` is for one specific symptom: FSR4 quietly does nothing
in a game that has a mod loader, an ASI loader, or anything else of its own
installed as `winmm.dll`. OptiScaler is proxied as `winmm` here, so in that game
the game's own file wins and the upscaler never loads. Point it at another
import the game does not use — `dxgi.dll` is the usual one, and is upstream
protonfixes' own default:

```text
PROTON_OPTISCALER_NAME=dxgi.dll %command%
```

The payload is the same pinned OptiScaler either way. The first launch with a
new name makes a link of that name next to the pinned `winmm.dll` in the prefix
(`drive_c/windows/system32/umu/`), because Wine looks for the requested name
there, and the matching `WINEDLLOVERRIDES` entry follows the name automatically.
The link always points at the pinned file, so it follows `PROTON_USE_OPTISCALER`
variant switches. Confirm it worked with `BC250_FSR4_DEBUG=1` and look for the
watermark. Needs a Proton package built after 2026-10-06; earlier builds ignored
the name unless you linked the file yourself.

OptiScaler answers to a fixed set of names — `dxgi.dll`, `winmm.dll`,
`version.dll`, `dbghelp.dll`, `d3d12.dll`, `wininet.dll`, `winhttp.dll` — so pick
one of those, and one the game does not already have a file for. Anything else
just means OptiScaler never loads.

This is unrelated to the `Spoofing.Dxgi` setting, despite the shared word. The
proxy name decides which import the loader resolves to OptiScaler; `Spoofing.Dxgi`
decides whether OptiScaler reports a spoofed GPU to the game once it is running.
This package seeds that one with `auto` (see below).

`BC250_OPTISCALER_EXTRA` is the per-game switch that is still enforced on every
launch. The shipped preset only seeds a prefix that has no answer of its own (see
below), so what the overlay wrote stays put; this is how you pin a value for one
game without touching the file. It takes `Section.Option=value` pairs separated
by `;` and merges them over everything else for that game only:

```text
BC250_OPTISCALER_EXTRA="Spoofing.Dxgi=auto;FrameGen.Enabled=true" %command%
```

A key the shipped OptiScaler build does not define stops the launch and names
it, rather than being silently ignored.

**No DLSS option in a game's menu?** A fresh prefix starts with
`Spoofing.Dxgi=auto`, as FreeFG's own installer leaves it:
OptiScaler then reports an NVIDIA GPU whenever the game ships its own
`nvngx_dlss.dll`, and games gate their DLSS row on seeing one. Without that file
it reports the BC-250, and the OptiScaler overlay says `Spoof: Off`. A prefix
from an older package can still hold the old `false` (that value counts as an
answer and is kept). Set **GPU spoofing** to **On** in the upscaler menu, or per
game:

```text
BC250_OPTISCALER_EXTRA="Spoofing.Dxgi=true" %command%
```

Some games crash with spoofing on; **Off** in the menu forces it off for that
game. `Spoofing.VulkanExtensionSpoofing` stays off: that one was behind the
"DX12 not supported" report.

The upscaler itself does not need spoofing. With it off the game's own FSR or
XeSS option is the input and OptiScaler translates it — the overlay shows
`Input: FFX` or `Input: XeSS`.

The DLSS path is still often the better input: OptiScaler translates it the same
way, it brings NVIDIA Reflex with it, it has measured faster than the game's own
FSR input on a BC-250, and it is reported working in The Last of Us Part II and A
Plague Tale: Innocence. The fuller version, which also answers the
driver-version question below:

```text
BC250_OPTISCALER_EXTRA="Spoofing.Dxgi=true;Spoofing.Registry=true" %command%
```

Then pick DLSS in the game's own graphics menu.

The OptiScaler overlay owns the whole preset now. OptiScaler ships every key as
`auto`, a key that still says `auto` is nobody's answer, and the preset writes
only those: change one in the overlay, save, and it sticks from then on. A
package update that ships a new OptiScaler build resets the file and seeds it
again, and a launch option still beats both. A variant's own library paths and
the debug keys are what stays enforced on every launch — those are the things
*Save Settings* cannot win.

Two follow-ups, both seen on a BC-250 in The Last of Us Part II:

- The game may then warn that no graphics card was found, or that your RTX 4090
  is on the wrong driver version. DXGI spoofing only changes what the adapter
  reports; that game also reads the registry. Add `;Spoofing.Registry=true`,
  which spoofs vendor, device and driver version there, and `;Spoofing.User32=true`
  if the first complaint survives. The game runs either way — these are warnings,
  not failures.
- If spoofing brings back "DX12 not supported" in an Unreal Engine game, that is
  the error `Spoofing.UEIntelAtomics=true` exists for. Try it before giving the
  spoofing up.

`BC250_FSR4_DEBUG=1` is the one to reach for when something looks wrong — it
puts the FSR4 watermark on screen and writes a Proton log, which turns "FSR4
doesn't seem to work" into something diagnosable.

Without it the package writes no logs, except HelixSR's own `helixsr.log`, which
stays on because its author asks for it with every report. That includes fakenvapi, which
logs to `fakenvapi.log` beside its own DLL by default; the package ships a
`fakenvapi.ini` that turns it off. If you are chasing a Reflex or latency problem
and want it back, edit that file in the prefix — it is not checksummed, so the
change sticks:

```text
<prefix>/drive_c/windows/system32/umu/OptiScaler/fakenvapi.ini
```

### The upscalers

One payload carries five upscalers, all on [FreeFG](#freefg-xess-frame-generation-for-the-bc-250-the-default)
(its OptiScaler build with Intel's XeSS frame generation, sped up for the BC-250,
off until you turn it on). Pick one in the menu, or in the OptiScaler overlay
(Insert, the Upscalers list for DirectX 12, then *Save Settings*); the overlay
lists them as below, and the menu shows the overlay's pick at the next launch.

| Menu | In the OptiScaler overlay | Launch option (forces it every launch) |
|---|---|---|
| FreeFG + HLX FSR 4 | `FSR 3.X/4`, with HLX FSR 4 in its *FFX Upscaler* list | `PROTON_USE_OPTISCALER=freefg-hlxfsr4` |
| FreeFG + HLX DLSS, DLSS Model E | `hlx-dlss` | `PROTON_USE_OPTISCALER=freefg-hlxdlss` |
| FreeFG + HLX DLSS, DLSS Preset K | `hlx-dlss-k` | `PROTON_USE_OPTISCALER=freefg-hlxdlssk` |
| FreeFG + HLX FSR 4 Full | `HLX FSR 4 Full` | `PROTON_USE_OPTISCALER=freefg-hlxfsr4full` |
| FreeFG + FSR 4 RC12 | `FSR 4 RC12` | `PROTON_USE_OPTISCALER=freefg` |

`PROTON_USE_OPTISCALER=freefg-all` turns OptiScaler on without forcing an
upscaler (the overlay's pick stays), and `PROTON_USE_OPTISCALER=0` turns it off.

The two HLX DLSS entries are called `hlx-dlss` and `hlx-dlss-k` because FreeFG's
OptiScaler recognises HLX DLSS by a folder name starting with `hlx-dlss` to hand
it the game's input type (FreeFG's own names). Until 2026-11-12 Preset K was
`HLX DLSS Preset K`; a game set to it moves to `hlx-dlss-k` by itself.

- **HLX FSR 4** (the payload's first pick): AMD's FSR 4 network on the
  faster pipeline of [HelixSR](https://github.com/lonewolf0622/HelixSR) 3.3.0 by
  lonewolf0622 (the DirectMesh author), an FSR 3.1 drop-in as OptiScaler's
  FidelityFX upscaler. On a BC-250 in Shadow of the Tomb Raider it took 1.17 ms
  from 720p to 1080p, against 3.6 ms for the fork's RC11. Its shaders are built
  from AMD's FSR SDK 2.4.0 (FSR 4.1.2, MIT); since 3.2.1 it no longer ends the
  game under Proton 11.0 on a BC-250. AMD's own FidelityFX upscaler from the
  same release (FSR SDK 2.4.0, FSR 4.1.2) sits beside it as
  `amd_fidelityfx_upscaler_dx12.amd.dll`, its fallback for what its own runtime
  does not cover. It also carries the Direct3D 11 games (OptiScaler's `ffx_12`
  route), whichever DirectX 12 upscaler is picked. Vulkan games get HelixSR's
  Vulkan build of HLX FSR 4 natively (`OptiScaler/custom/HLX FSR 4/ffx_vk`),
  also whichever upscaler is picked; before, they went through OptiScaler's
  DirectX 12 bridge. If a Vulkan game misbehaves, the bridge is still there:
  `BC250_OPTISCALER_EXTRA="Upscalers.VulkanUpscaler=ffx_12" %command%`.
- **HLX DLSS, DLSS Model E**: HelixSR's NVIDIA DLSS neural network (Model E)
  as ordinary DirectX 12 compute shaders, so no NVIDIA GPU or driver is needed,
  set up the way FreeFG's own installer does for `--upscaler hlx-dlss`. Pick DLSS,
  FSR or XeSS in the game; OptiScaler hands the frames to HLX DLSS in Direct3D 12
  games. HelixSR's int8 path is
  off (`Int8 = off` in its `helixsr.ini`): the BC-250 has no fast int8. On a
  BC-250, a good starting point is 1440p output, medium to high settings and
  HLX DLSS at Quality (960p render), which often runs well enough without frame
  generation.
- **HLX DLSS, DLSS Preset K**: HelixSR 3.3.0's DLSS 4 Preset K network in a
  folder of its own (`OptiScaler/custom/hlx-dlss-k/dlss/`, its kernels and
  weights beside it). Since FreeFG 1.4.0 it gets the game's input type too, as
  Model E does. Sharper than Model E and a little slower (2.54 ms at 1080p
  Quality on a BC-250), but it can sparkle on foliage and showed artifacts and
  ghosting in our tests; some players like it. With the Steam overlay on, a game
  can freeze at startup: turn the overlay off for that game if it does.
- **FSR 4 RC12**: the BC-250 FSR4 fork's
  [v4.0.0-rc12](https://github.com/daniel-h-0/bc250-fsr4-fork/releases/tag/v4.0.0-rc12)
  bridge (`4.1.1r12`, by daniel-h-0), the build FreeFG pins itself: made for and
  measured on this hardware, the RC8/RC9 shader work extended to the 1080p and
  8K context families. `BC250_FSR4_DEBUG=1` puts its watermark on screen. It is
  an OptiScaler custom upscaler here (`OptiScaler/custom/FSR 4 RC12/ffx/`),
  since HLX FSR 4 has the FidelityFX slot.
- **HLX FSR 4 Full**: HelixSR 3.3.0's full FSR 4.1.2
  network, sharper and slower than HLX FSR 4 (about 2.15 ms at 1080p Quality on
  a BC-250). Installed the way HelixSR's own setup does it: an OptiScaler
  custom upscaler in `OptiScaler/custom/HLX FSR 4 Full/ffx/` with its own
  `hlx_fsr4.ini`. `DeepReuse = 1:2` or `1:4` in that `hlx_fsr4.ini` is
  faster with some ghosting in motion; `exact`, the default, has none. Games
  that draw to a 10-bit (R10G10B10A2) output, Ghost of Tsushima among them,
  showed a black image with 3.2.1's Full
  ([HelixSR #187](https://github.com/lonewolf0622/HelixSR/issues/187)); 3.3.0
  fixes that, and its Full network kernels are about 2.5% faster on a BC-250.
  If you still see a black image, Full's `hlx_fsr4.log` beside it helps.

Until 2026-11-08 each upscaler was a variant of its own, and switching meant
starting the game's OptiScaler settings over. A game that ran one of those
moves to the one payload on its next launch with the same upscaler picked; its
`OptiScaler.ini` starts fresh that one time. The older names still work as
launch options too: `hlxfsr4` is HLX FSR 4, `hlxdlssk` DLSS Preset K, the
HelixSR ones (`helixsr`, `helixsr-ffx`, `freefg-helixsr`) DLSS Model E, and the
stock nightly's bridges and `optiscaler` FSR 4 RC12. Once
OptiScaler's nightly has merged FreeFG's changes, FreeFG's own OptiScaler build
gives way to the nightly.

On a game launch the wrapper also removes every file and folder an older
package left in the prefix that the payload no longer has (`.ini` files and
logs included, which Proton's own replacement keeps), so a game never runs with
pieces of two payloads.

None of them ever uses a DLL from the game's own folder: the upscaler always
comes from the pinned payload, and the game's FSR/DLSS DLLs are only the API it
talks to. HLX DLSS writes `helixsr.log` beside itself
(`system32/umu/OptiScaler/custom/hlx-dlss/dlss/`), HLX FSR 4 `HLX_FSR.log` in
`system32/umu/OptiScaler`; attach them when reporting a HelixSR problem.

Provenance, stated plainly: HelixSR is free to use under its own freeware
licence (its source is not published). The DLSS network it runs is, per its
author, NVIDIA's property and not covered by any licence here; its release
does not contain it: its setup script builds it from NVIDIA's public DLSS
310.7.0 DLL. HLX FSR 4's shaders ship built in the release. We ran the setup
script once and mirrored the result (`HelixSR-3.3.0-20261112-network.zip`), so the Proton
packages need no setup step and nothing is downloaded at game launch. HelixSR and
the RC12 bridge are unsigned; each is pinned by SHA256 and its origin is written
into the prefix (`Licenses/THIRD-PARTY-UPSCALER.txt`, notices under
`Licenses/<version>/`), so they are reproducible, not vouched for.

Design and packaging details are in [docs/FSR4-PROTON.md](docs/FSR4-PROTON.md)
and [packages/bc250-fsr4-common/README.md](packages/bc250-fsr4-common/README.md).

### FreeFG: XeSS frame generation for the BC-250 (the default)

Every upscaler runs on [FreeFG](https://github.com/daniel-h-0/freefg) 1.4.0 by
daniel-h-0. Frame generation is Intel's XeSS FG (XeFG): Intel's unmodified
runtime generates the frames, and FreeFG's wrapper runs part of its GPU work with
FreeFG's own shaders, which are faster on the BC-250 (its author measured +21% in
Cyberpunk 2077 at 2×) and gave the same pixels where compared. FreeFG's Vulkan
layer paces the frames for VRR displays (under gamescope only). See
[the upscalers](#the-upscalers) for what it upscales with.
OptiScaler's files around FreeFG's build are those of the nightly FreeFG pins
(2026-10-25).

A game that ran a variant that is gone now (HelixSR Scaler, a bridge on the stock
nightly, or one of the one-upscaler variants) starts fresh on its next launch:
its old files and its `OptiScaler.ini` are removed, so settings saved in the
OptiScaler overlay for it are reset once, and the upscaler it had stays picked.

FreeFG has optional generated-frame scaling since 1.1.4 (cheaper in 1.1.5; 50–100% or a resolution
limit, with a choice of filters); the default, and what this package leaves it
at, is generated frames at full output size. It is set in FreeFG's
`settings.ini` beside the game's `.exe`, which this package does not ship.

What the variant sets, as FreeFG's installer would for its OptiScaler route:
frame generation wired for XeFG output at 2× but off until you enable it (the
upscaler menu), borderless instead of exclusive
fullscreen (XeFG does not interpolate in exclusive fullscreen), Reflex forced on
for XeLL, and OptiFG as the input (`FrameGen.FGInput=upscaler`, which works in
any game whose upscaler OptiScaler sees). FreeFG's own installer picks the input
per game from its recipes; here a game that has DLSS or FSR frame generation can
ask for it instead, with the menu's **Use the game's DLSS frame generation**
box, or per launch:

```text
BC250_OPTISCALER_EXTRA="FrameGen.FGInput=dlssg" %command%
```

Choose the upscaler in the game as usual, and leave the game's own frame
generation off with the OptiFG input. It is DirectX 12 only, and only the
first XeFG context of a game is sped up.

Every variant also loads [MFG Unlocker](https://github.com/dashdogy/MFG-Unlocker)
1.7.0 by dashdogy (MIT) as an OptiScaler plugin (FreeFG's author used 1.6.0 for
3× and 4× on the BC-250; 1.7.0 keeps 1.6.1's frame pacing under Wine/Proton). With frame generation on, OptiScaler's
overlay (Insert) then offers 3× and 4× in its XeFG multiplier; the default stays 2×, and a
multiplier saved there is kept across launches. Higher factors cost more GPU
time per output frame, so they suit games with headroom and a high-refresh
display.

GTA V Enhanced (Story Mode) works with FreeFG since 1.2.0: its OptiScaler keeps
the Social Club overlay out of frame generation. The per-game presets turn frame
generation on for it. FreeFG's own recipe also sets
`[BC250] RequireArgument=-nobattleye`, which keeps OptiScaler inactive unless the
game is started with `-nobattleye`; on a BC-250 that option is not needed, so
the presets leave it unset. The game ships BattlEye, so the launcher keeps
OptiScaler out until you accept that for it:
`BC250_FSR4_IGNORE_ANTICHEAT=1 %command%`. For GTA Online, keep OptiScaler out
of it with `PROTON_FSR4_UPGRADE=0 %command%` instead.

Status: experimental, though FreeFG has been in the default since 2026-10-26. Its author qualifies
each release on a BC-250 in menus and benchmarks; here it was tried in
Spider-Man 2 and Shadow of the Tomb Raider. Its logs, `BC250-MFG.log` and
`BC250-XeFG-fast.log`, are in `system32/umu/OptiScaler` of the prefix; report
FreeFG problems [to FreeFG](https://github.com/daniel-h-0/freefg/issues). The
package ships FreeFG's release files unchanged, pinned by SHA256: its
OptiScaler build (GPL-3.0; source at
[daniel-h-0/OptiScaler](https://github.com/daniel-h-0/OptiScaler/releases/tag/bc250-4d0c0b9-r1),
and `freefg-1.4.0-source.zip` is mirrored beside the package inputs), its
wrapper, shaders and layer (MIT). Intel's XeFG and XeLL runtimes are the ones in
the pinned OptiScaler nightly, byte-identical to what FreeFG pins.

---

## Optional BC-250 dual-output audio

`bc250-dual-audio` packages [MastaG/bc250-dual-audio](https://github.com/MastaG/bc250-dual-audio), a WirePlumber policy that gives the BC-250 two permanent, mutually-exclusive outputs:

- **Native HDMI/DisplayPort** — the normal ACP sink, untouched and EDID/ELD-driven;
- **Dolby Digital 5.1 (AC3 Encoder)** — a permanent virtual sink. Selecting it moves normal playback over, waits for native HDMI to suspend, then opens a hidden `plug:bc250_a52 -> hw:Generic,3` backend; selecting native HDMI again tears that backend down first. A runtime hardware lock between the AC3 arbiter and a patched ALSA monitor keeps a DP/HDMI hotplug from racing the AC3 backend into `EBUSY`.

Installed by `linux-cachyos-bc250-meta`; otherwise install it explicitly:

```bash
sudo pacman -S bc250-dual-audio
systemctl --user restart pipewire pipewire-pulse wireplumber
```

Then verify with the diagnostic script it ships:

```bash
/usr/share/bc250-dual-audio/check.sh
```

Rebased on and tested against **WirePlumber 0.5.17**. Installing prints a warning if your WirePlumber version differs, or if its stock ALSA monitor is not the exact file this override was rebased onto — that override is a full replacement of that script, so a WirePlumber update can silently leave it based on the wrong source. See the [upstream README](https://github.com/MastaG/bc250-dual-audio) for the full mode-authority model, mutual-exclusion behavior and expected log output while switching.

Packaging note: its ALSA-monitor override installs to `/usr/local/share/wireplumber/scripts/monitors/alsa.lua` rather than `/usr/share`. That is not a leftover — `wireplumber`'s own package owns the `/usr/share` copy of that exact file, and `/usr/local/share` precedes `/usr/share` in `XDG_DATA_DIRS`, so this shadows the stock script without a package conflict and without being overwritten when `wireplumber` updates. This package's other script, which has no name collision with anything `wireplumber` ships, installs normally under `/usr/share`.

---

## Optional BC-250 CEC

**This is a workaround for the adapter, not the board.** With a CH7218-based DP-to-HDMI adapter, turning the TV off for a while (or switching an AVR away and back) can leave you with "no signal" even though the board is still sending a perfectly good picture. Reproduced live on 2026-10-03: the board's link stayed trained and streaming the whole time, but the adapter never restarted its HDMI output when the TV/AVR came back, and never told the board. Switching an AVR's input to the board produces no hotplug at all, only CEC traffic, so the kernel cannot see it. A link retrain brings the picture back every time; waking the adapter's input alone does not.

`bc250-cec` identifies this board to the HDMI CEC bus as `SteamOS`, and **retrains the DisplayPort link** when the display reports powering on over CEC, or when another device (a TV or AVR) switches its active input to this board. A retrain is invisible to everything above the link — no disconnect, no compositor reconfiguration — and takes a fraction of a second. The older full replug (the re-detect a physical cable pull triggers, via `trigger_hotplug`) is still available with `BC250_CEC_RELINK_METHOD=hotplug`.

Deliberately narrow: by default it only detects and reacts. It never sends a power command to the display — no waking it, no putting it to sleep — and by default never sends a command that could change the input either. One opt-in exception exists, off by default: see `BC250_CEC_SWITCH_INPUT_ON_POWER_ON` below. It only helps at all on a display chain that actually tunnels CEC — see below.

Separately, it can work around a Steam/gamescope UI quirk: after a full replug, Steam can be left showing a black screen instead of its usual screensaver until something is pressed. A retrain does not cause that, so this is **off by default**; with `BC250_CEC_RELINK_METHOD=hotplug`, turn on the two `WAKE_KEY_ON_*` settings and a second after the replug the service injects one synthetic keypress (`F15` by default — not present on physical keyboards, and essentially never bound to anything in a game) through a throwaway virtual keyboard — not a CEC command, just a workaround for the UI's own redraw.

**Needs a CEC-capable link.** Most cheap active DP-to-HDMI adapters do not tunnel CEC at all; ones built on a Chrontel CH7218 have been confirmed to. Check before installing:

```bash
sudo pacman -S v4l-utils   # cec-ctl, if you don't already have it
cec-ctl --list-devices
```

If that lists an `amdgpu (DP-1):` entry with a `/dev/cecN` device, it works. If it lists nothing, this package will install fine but the service will log once that it is waiting for a CEC adapter and then sit idle — harmless, but pointless. (It also means the service can start before the display is on: it picks up the adapter as soon as one appears.) Without a CEC-capable link there is currently no workaround for the underlying bug at all.

Enabled by default on install, including when pulled in as a dependency of `linux-cachyos-bc250-meta`:

```bash
sudo pacman -S bc250-cec
```

Watch it react to the display turning on:

```bash
sudo journalctl -u bc250-cec -f
```

Runs as root — the debugfs write it needs (`/sys/kernel/debug/dri/*/DP-1/link_settings`, or `trigger_hotplug` for a replug) requires it outright, regardless of how the CEC side is set up.

**Configuration**: `/etc/bc250-cec.conf`, commented out by default — uncomment a line to override that default, then `sudo systemctl restart bc250-cec.service`. It is read by systemd itself (`EnvironmentFile=`), not sourced as a shell script, so it cannot run arbitrary commands even if edited carelessly.

| Setting | Default | What it does |
| --- | --- | --- |
| `BC250_CEC_DISPLAY_NAME` | `SteamOS` | The name this board reports to the CEC bus |
| `BC250_CEC_HOTPLUG_ON_POWER_ON` | `1` | Relink on the display reporting power-on (the name predates the retrain) |
| `BC250_CEC_HOTPLUG_ON_ACTIVE_SOURCE` | `1` | Relink on another device switching its active input to this board |
| `BC250_CEC_RELINK_METHOD` | `retrain` | `retrain` the DisplayPort link, or `hotplug` for the old full replug |
| `BC250_CEC_WAKE_KEY_ON_POWER_ON` | `0` | Inject the wake keypress after a power-on relink |
| `BC250_CEC_WAKE_KEY_ON_ACTIVE_SOURCE` | `0` | Inject the wake keypress after an active-source relink |
| `BC250_CEC_WAKE_KEY` | `KEY_F15` | The `evdev` `KEY_*` name to inject; empty disables it entirely |
| `BC250_CEC_WAKE_DELAY_S` | `1` | Seconds after a relink before injecting the keypress |
| `BC250_CEC_POLL_INTERVAL_S` | `5` | How often to poll the display's power status |
| `BC250_CEC_TRIGGER_COOLDOWN_S` | `30` | Minimum seconds between relinks: per trigger source for a retrain (so an AVR input switch right after power-on still relinks), shared across both for a replug |
| `BC250_CEC_SWITCH_INPUT_ON_POWER_ON` | `0` | Broadcast `<Active Source>` and `<System Audio Mode Request>` after a power-on, so the TV switches its input and the AVR its audio to this board on their own — the one setting that can change what's on screen or playing, off by default |
| `BC250_CEC_SWITCH_INPUT_DELAY_S` | `3` | Seconds after a power-on relink to wait before switching the input |
| `BC250_CEC_ON_POWER_ON_COMMAND` | (none) | Full path to a script to run (as root, in the background) on a genuine display power-on |
| `BC250_CEC_ON_POWER_OFF_COMMAND` | (none) | Same, on a genuine display power-off |
| `BC250_CEC_REMOTE_KEYS` | `1` | Remap the TV remote's OK to Enter and Back/Exit to Esc so they work in Steam's UI; `0` keeps the kernel's stock keymap |
| `BC250_CEC_REMOTE_KEYMAP` | `0x00=KEY_ENTER,0x0d=KEY_ESC,0x4c=KEY_ESC` | The map applied when the above is on: comma-separated CEC-code=KEY_NAME pairs |

`BC250_CEC_ON_POWER_ON_COMMAND`/`BC250_CEC_ON_POWER_OFF_COMMAND` always come from this file, never from anything received over CEC — the CEC bus only ever supplies the trigger (a boolean "the display just turned on/off"), never the payload, so nothing on the bus can influence what runs, only whether it does. The script itself still runs as root, same as the rest of this service.

---

## Optional pacman cache cleanup

pacman never cleans its package cache on its own: every package it downloads stays in `/var/cache/pacman/pkg`. On a BC-250 with a small disk, a few days of updates (kernels with headers, Mesa, the Proton packages) can fill several gigabytes.

`bc250-paccache-cleanup` adds a pacman hook that empties that cache after every install, upgrade or removal (`paccache -rk0` and `paccache -ruk0`). It is **not** installed by `linux-cachyos-bc250-meta`; install it only if you want it:

```bash
sudo pacman -S bc250-paccache-cleanup
```

With it installed there are no older package versions left on your disk to downgrade to. This repository keeps the previous builds of every package, so a downgrade comes from there instead; see [Downgrading a package](#downgrading-a-package). To keep the last version in the cache instead, copy `/usr/share/libalpm/hooks/bc250-paccache-cleanup.hook` to `/etc/pacman.d/hooks/` and change `-rqk0` to `-rqk1` in its `Exec` line (a hook there overrides the packaged one). To stop the cleanup, remove the package.

## Hardware video (VCN), parked

The BC-250 reports a Video Core Next block (VCN 2.0.3) in its IP discovery table, and mainline Linux skips it. We ported the PS5's VCN patch from the ps5-linux project ([ps5-linux-patches PR #38](https://github.com/ps5-linux/ps5-linux-patches/pull/38)) and tested it on two boards. **It does not work: the machine freezes.**

What we found: the BC-250's security processor refuses the VCN firmware, so the patch loads it directly the way the PS5 does. With that, every other part of the GPU initialises, and then the first register read of the VCN block never returns. The block's addresses are right (the same as the PS5's), and nothing in the driver powers it up. People who tried harder, down to wiring things to the board, report that the block appears to be disabled on purpose in hardware. So **no kernel we ship carries the patch**: it is kept, unapplied, in `patches/linux-cachyos/disabled/bc250-vcn.patch` (and in the RC set's `disabled/`, which is the same list) together with a note on how it was tested, and the optional `bc250-vcn-fw` package (the firmware file) stays in the repository for anyone who wants to continue. You do not need either for anything.

## Downgrading a package

The repository keeps the **three previous builds** of every package next to the current one. `pacman -Syu` only ever sees the current build; the older ones are there so you can go back if an update breaks something, without needing them in your local package cache.

See which older builds are available:

```bash
curl -sL https://github.com/MastaG/linux-cachyos-bc250/releases/download/repo/archive-index.txt | grep -v pruned
```

Each line lists the file, its package base, version and when it was replaced. Install an older build straight from the release, for example:

```bash
sudo pacman -U https://github.com/MastaG/linux-cachyos-bc250/releases/download/repo/<file>
```

Install every file of the same version together: a kernel with its `-headers` package, Mesa with the split packages you have installed (`vulkan-radeon`, `lib32-mesa`, ...). The next `pacman -Syu` brings you back to the current build; to stay on the older one until you are ready, add the package names to `IgnorePkg` in `/etc/pacman.conf`.

---

## linux-cachyos-bc250-meta

A pure metapackage — it installs no files of its own, it just depends on the recommended BC-250 software set:

- `linux-cachyos-bc250`
- `linux-cachyos-bc250-headers`
- `bc250-dual-audio`
- `bc250-cec`
- `bc250-fixes`
- `proton-cachyos-native-bc250`
- `proton-cachyos-slr-bc250`
- `protonge-latest-bc250`

```bash
sudo pacman -S linux-cachyos-bc250-meta
```

The three Proton packages are alternatives rather than complements — the same pinned FSR4 payload over a different Proton — so having all of them costs roughly 4.5 GB and puts three entries in Steam's compatibility list. That is deliberate: a BC-250 owner gets whichever one a given game prefers without having to know the difference up front — `proton-cachyos-native-bc250` is the fastest, `proton-cachyos-slr-bc250` is the only one that can run a game with EasyAntiCheat or BattlEye, and `protonge-latest-bc250` follows GE-Proton's own releases for the games that want a GE-specific fix. If you would rather pick one, install it directly and skip the metapackage.

The point of it is future-proofing: as more BC-250-specific extras land in this repository (for example a VCN unlock, once upstream support for that exists), they get added to this package's `depends=` array instead of requiring users to notice and install each one by hand. Once you have `linux-cachyos-bc250-meta` installed, a plain `sudo pacman -Syu` picks up any newly added extra the next time this package's version is bumped for that — the same mechanism that already updates every other package in this repository, extended to cover the set as a whole.

Installing it does not remove the ability to manage those packages individually, and does not pull in the RC or BORE kernel variants — it only ever tracks the stable kernel.

---

## Optional tuning

Each of these is genuinely optional; the defaults are fine.

- **[40 CU unlock](docs/PATCHES.md#optional-40-cu-unlock)** — enables the 16
  disabled compute units with `amdgpu.bc250_cc_write_mode=3`, or only the
  healthy ones with `amdgpu.bc250_cc_wgp_mask`. **Read the thermal
  notes first**: it raises power draw, and not every board is stable at 40 CUs.
- **[BIOS with TPM 2.0, 8 cores and the CU unlock](https://github.com/MastaG/bc250-bios)**
  — a modified P3.00, a test version. The CUs are then set in the BIOS, so leave
  `amdgpu.bc250_cc_write_mode` out. **Flashing can brick a board**: have a
  3.3 V programmer and a backup. Nothing here needs it.
- **[4K120 at 4:4:4 over HDMI 2.1](docs/HDMI.md#4k120-at-444-over-an-hdmi-21-adapter)** —
  on by default; `amdgpu.bc250_hdmi21=0` switches DSC and HDMI 2.1 PCON
  negotiation off. Only does anything with an active DP→HDMI 2.1 FRL adapter.
- **[HDR10+ dynamic metadata](docs/HDMI.md#hdr10-dynamic-metadata-opt-in)** —
  off by default; lets a compositor send HDR10+ per-frame metadata to an HDR10+
  TV through a DP→HDMI 2.1 adapter (`BC250_HDR10PLUS_VSIF` connector property,
  or a fixed payload with `amdgpu.bc250_hdr10plus_vsif`).
- **[10-bit 4K60 through an FRL adapter](docs/HDMI.md#10-bit-4k60-through-an-frl-adapter-opt-in)** —
  off by default; `amdgpu.bc250_pcon_frl_bpc=1` sends 4K60 HDR as 10 bpc over FRL
  instead of 8 bpc over TMDS through a DP→HDMI 2.1 adapter. Can go black on some
  adapter/receiver combinations: turn it off again and 8 bpc is back (by humdrum725).
- **[Small VRAM carve-out in Game Mode](#call-for-testers-a-free-vram-carve-out-for-the-screen-bc250_dynamic_uma)** (`bc250-dynamic-uma-scanout.patch`) —
  off in the kernel, turned on once by `bc250-fixes` on 256/512 MiB carve-outs with Limine; with `amdgpu.bc250_dynamic_uma=1` and a carve-out of 1 GiB or less, application
  buffers go to GTT so a game cannot fill the memory the display scans out from (Gamescope aborting
  with `Failed to pin framebuffer: -ENOMEM`, issue #28).
- **[AMDGPU scheduler tuning](#optional-amdgpu-scheduler-tuning)** — `sched_policy=2`
  helps some systems and hurts others. Workload-dependent; measure it.
- **[GPU telemetry cache](docs/PATCHES.md#gpu-telemetry-cache-tunables)** — tunables for
  how often SMU metrics are polled.
- **[ROCm / KFD](docs/ROCM.md)** — experimental compute support.
- **[Deferred TLB flush](docs/PATCHES.md)** (`bc250-gem-va-defer-tlb-flush.patch`) —
  only used when a program asks for it (KytyPS5-Native with
  `KYTY_NATIVE_GPU_VA_BATCH=1`); `amdgpu.bc250_va_defer_tlb_flush=0` makes the
  kernel ignore the request.
- **[Live VM flush](docs/PATCHES.md)** (`bc250-vm-live-flush.patch`) — only
  used when a program asks for it (KytyPS5-Native with
  `KYTY_NATIVE_GPU_STREAM_LIVE_FLUSH`); `amdgpu.bc250_vm_flush=0` makes the kernel
  refuse it, `=1` keeps the TLB invalidation without marking the VMID up to date.
- **[2 MiB CPU mappings of GPU memory](docs/PATCHES.md)** (`bc250-gem-huge-fault.patch`) —
  **off by default, experimental**; `amdgpu.bc250_huge_fault=1` maps GEM buffers
  to the CPU with 2 MiB pages where it can, which cut page walks and frame time
  in a CPU-bound KytyPS5-Native title.
- **[Compute ring with tunnelling](docs/PATCHES.md#kytyps5-a-compute-ring-with-tunnelling-0052)**
  (`bc250-compute-tunnel-ring.patch`) — **off by default, experimental**, not run on a board yet;
  `amdgpu.bc250_tunnel_ring=1` keeps one compute ring apart whose work goes ahead of graphics, for
  programs that ask for it. Nothing asks yet, and any program may, so it can hold up graphics.

## Call for testers: a free VRAM carve-out for the screen (`bc250_dynamic_uma`)

**Turned on once by `bc250-fixes` (from pkgrel 8) on boards with a 256 or 512 MiB carve-out that boot with Limine**;
the kernel default is still off, and other boards (1 GiB or more, GRUB, systemd-boot) can enable it by hand as below.
If you remove it, it stays removed (`/etc/.dynamic_uma` records that it was done). Reports are still welcome in
[issue #28](https://github.com/MastaG/linux-cachyos-bc250/issues/28).

**What it is for.** On this board every picture that goes to the screen has to sit in one contiguous block inside
the carve-out. Games put their own buffers there first, so a DX12 game can fill it within seconds; the next screen
buffer then has no room and Gamescope aborts with `Failed to pin framebuffer: -ENOMEM`. With
`amdgpu.bc250_dynamic_uma=1`, while the carve-out is 1 GiB or smaller, a game's buffers go to GTT instead (the same
GDDR6 on this board) and 128 MiB of the carve-out is kept for the screen. The patch is by ssanchez-mad, based on
alexcid123's RFC; details are in [docs/PATCHES.md](docs/PATCHES.md).

**What we have seen so far** (two boards, short sessions):

- Hogwarts Legacy in Game Mode, which aborted within 30 s of its window appearing, ran 12 minutes with a 512 MB
  carve-out (ssanchez-mad).
- Red Dead Redemption 2 (DX12) on our board: VRAM in use 278 of 512 MiB instead of 504, the same total memory, and
  it played the same, with no errors in the kernel log.

**What has not been tested, and where we want reports:**

- more PC games, on DX12 and on Vulkan, in Game Mode and on the desktop;
- recompiled ports and emulators, **PS5 emulation (KytyPS5-Native) above all**: it manages GPU memory in its own
  way and nobody has run it with this switch yet;
- long sessions, suspend and resume, a second screen, HDR and VRR;
- carve-outs above 1 GiB (the switch should then only hold back the 128 MiB).

**How to enable it** on CachyOS with Limine (append inside the quotes of the existing line, then regenerate the
boot entry and reboot). It needs the kernel build that follows 2026-12-13 (newer than 7.3.8-2.496; the RC kernel has
it too):

```bash
sudo sed -i 's|^\(KERNEL_CMDLINE\[default\]+=".*\)"$|\1 amdgpu.bc250_dynamic_uma=1"|' /etc/default/limine
sudo limine-mkinitcpio
```

Check after the reboot (prints `1` when active), and watch VRAM while a game runs:

```bash
cat /sys/module/amdgpu/parameters/bc250_dynamic_uma
cat /sys/class/drm/card*/device/mem_info_vram_used
```

To switch it off again:

```bash
sudo sed -i 's| amdgpu.bc250_dynamic_uma=1||' /etc/default/limine
sudo limine-mkinitcpio
```

**What to report:** the game or program and its API, your carve-out size, how long you ran it, VRAM in use while it
ran, and whether anything changed: frame rate, stutter while loading, picture errors, a black screen, a crash. If
something goes wrong, attach `journalctl -k -b`. "It behaves the same" is a useful report too.

---

## Optional AMDGPU scheduler tuning

Do **not** add `amdgpu.sched_policy=2` as a required installation step.  
Current BC-250 testing shows that scheduler performance is workload-dependent: some systems or games are slightly faster or smoother with the default hardware scheduler (`sched_policy=0`), while others can benefit from the non-HWS path (`sched_policy=2`). Average FPS and frametime behavior can also move in different directions.

The kernel default is `amdgpu.sched_policy=0`. Test both values on your own system if you want to tune gaming performance or frametimes, and keep the setting that works best for your workload.  
To verify the active value after boot:

```bash
cat /proc/cmdline | grep -o 'amdgpu.sched_policy=[^ ]*'
```

If no value is printed, the normal kernel default (`0`) is in use.

If you previously followed an older version of this README that appended a separate `KERNEL_CMDLINE[default]+=amdgpu.sched_policy=2` line: that line never did anything — `limine-mkinitcpio` only reads the quoted `KERNEL_CMDLINE[default]+="…"` line, and a second one is silently ignored (verified against the tool on a BC-250) — so you were on the default all along. Delete it to avoid confusion:

```bash
sudo sed -i '/^[[:space:]]*KERNEL_CMDLINE\[default\]+=[[:space:]]*amdgpu\.sched_policy=2[[:space:]]*$/d' /etc/default/limine
sudo limine-mkinitcpio
```

To test `sched_policy=2` on CachyOS with Limine, append it inside the quotes of the existing line and regenerate the boot entry:

```bash
sudo sed -i 's|^\(KERNEL_CMDLINE\[default\]+=".*\)"$|\1 amdgpu.sched_policy=2"|' /etc/default/limine
sudo limine-mkinitcpio
```

To return to the default HWS policy:

```bash
sudo sed -i 's| amdgpu.sched_policy=2||' /etc/default/limine
sudo limine-mkinitcpio
```

For ROCm/KFD, `sched_policy=2` is the recommended mode: the kernel then flushes each compute process's VMID directly, while the runlist-rebuild workaround for hardware scheduling locks the board under sustained load (see [docs/ROCM.md](docs/ROCM.md)).

---

## cyan-skillfish-governor recommendations

The 8-core telemetry decoding in this repository's kernel patches is unofficial and community-reverse-engineered; it requires the patched SMU firmware described in [step 5](#5-running-8-cpu-cores) of the quick start — **the extra decoding is not a substitute for that firmware patch**, it only applies once you have it.

For [cyan-skillfish-governor](https://github.com/filippor/cyan-skillfish-governor/tree/smu) users on this kernel:

- Use `set-method = "kernel"`. The widened Cyan Skillfish SCLK range from `cyan-skillfish-sclk-range.patch` exists specifically to make this option viable end to end. Setting frequency through the kernel interface avoids the extra SMU mailbox round-trips that `set-method = "smu"` requires, and excessive SMU traffic is a real crash risk on this board.
- Leave `fix-metrics = false` and `fix-freq = false`. Both bind-mount a corrected value over a sysfs file to work around inaccurate stock telemetry, but this repository's kernel patches already fix that telemetry at the source: `gpu_metrics`'s `average_gfx_activity` and `gpu_busy_percent` are populated by the same corrected kernel function, and `freq1_input` is read straight from the same already-cached SMU metrics table, not a separate mailbox round-trip. Enabling either on this kernel only adds an extra bind mount (and, for `fix-freq`, a second independent SMU connection) to duplicate a number the kernel already reports correctly.
- A GPU governor makes the display more likely to go black on a mode change, but the kernels now recover from that by themselves — see [Losing the picture on a mode change](docs/HDMI.md#losing-the-picture-on-a-mode-change). The governor is not the cause; what it does is make session handovers much slower (measured at 4.4 s against 0.09 s for the same switch), and a slow handover is what makes the HDMI converter drop out. If your build of cyan-skillfish-governor supports `temp-read = "sysfs"`, use it: a governor holding a DRM connection open just to read the GPU temperature is what makes the handover slow.

### Recommended `config.toml` for this kernel

Putting the above together, the settings that matter on a BC-250 running these
kernels:

```toml
[gpu-usage]
fix-metrics = false
fix-freq    = false
method      = "kernel"
flush-every = 10
temp-read   = "sysfs"   # needs governor v0.4.13 or newer -- see below

[gpu]
set-method = "kernel"
```

Everything else can stay at its default. The file lives at
`/etc/cyan-skillfish-governor-smu/config.toml`; restart the service after
editing it.

`temp-read` needs **cyan-skillfish-governor v0.4.13 or newer**. It landed in
[pull request #30](https://github.com/filippor/cyan-skillfish-governor/pull/30).
Note the quotes: `"sysfs"`, not bare `sysfs`.

**Check that your build actually has it**, because an unknown key is silently
ignored — a governor that does not understand `temp-read` will quietly keep
using DRM:

```bash
sudo journalctl -u cyan-skillfish-governor-smu | grep "temperature read"
```

A build that supports it logs `temperature read: sysfs` at startup. **No output
at all means your governor predates the option**, whatever the config file says.

If you installed the governor from the AUR or the COPR, update the package. If
some setup script or "one-click" toolkit built it from source for you, it may
never update on its own — those installs tend to be pinned to whatever commit
was current on the day they ran. In that case reinstall from the AUR/COPR, or
just leave `temp-read` out: the governor then reads the temperature over DRM,
which works fine. It only makes session handovers slower, and the kernel now
recovers from that by itself, so nothing is broken — you simply do not get the
reduction in how often the display has to be re-detected.

---

## NCT6687D hardware-monitoring module

Each workflow run resolves the configured `Fred78290/nct6687d` revision, downloads `nct6687.c` from that immutable commit and builds it as:

```text
nct6687.ko.zst
```

The upstream kernel's `nct6683` driver recognizes overlapping Super-I/O IDs.  
All three BC-250 kernels therefore build:

```text
# CONFIG_SENSORS_NCT6683 is not set
CONFIG_SENSORS_NCT6687=m
```

To pin a known driver revision, set repository variable `NCT6687D_REF` to a full 40-character commit hash.  
When unset, the resolver follows the configured upstream branch.

The BC-250 VRM and GDDR6 drivers work much the same way, except that they follow **release tags**: `scripts/resolve-bc250-sensor-drivers.sh` builds the highest `vX.Y.Z` tag of `Hexxeh/bc250-vrm-dkms` and `Hexxeh/bc250-memory-dkms` (pre-release tags are ignored), so untagged commits on their `main` branches are never built and the kernels move on only when the author tags a higher version. Repository variables `BC250_VRM_REF` / `BC250_MEMORY_REF` override that with a branch, tag or commit. The kernel fingerprints hash the downloaded sources, so a new tag rebuilds the kernels only if a driver source actually changed; the tag and commit are recorded in the build info and release notes, and the patch `bc250-vrm-memory-hwmon.patch` adds their Kconfig entries. They build as `bc250_vrm.ko` and `bc250_memory.ko` (`CONFIG_SENSORS_BC250_VRM=m`, `CONFIG_SENSORS_BC250_MEMORY=m`), and both upstream drivers carry a DMI alias that udev loads on every BC-250. `bc250_vrm` keeps it: since upstream `2d503bc` it binds only when a PMBus VRM answers at `0x60`. For `bc250_memory` the kernel build removes its `MODULE_DEVICE_TABLE(dmi, …)` line, so it never loads by itself but `/etc/modules-load.d/` and `modprobe` still work (a modprobe.d blacklist would not do: systemd-modules-load honours blacklists too). The package build checks the built modules: `bc250_vrm` must keep its DMI alias and `bc250_memory` must have none.

---

## Documentation

| Document | What's in it |
|---|---|
| [docs/PATCHES.md](docs/PATCHES.md) | Every kernel and Mesa patch, 4K120 over DSC, the 40 CU unlock, APU telemetry layouts |
| [docs/FSR4-PROTON.md](docs/FSR4-PROTON.md) | How the FSR4 Proton packages are pinned and built |
| [docs/ROCM.md](docs/ROCM.md) | Experimental ROCm / KFD support |
| [docs/HDMI.md](docs/HDMI.md) | HDMI 2.1 adapters: 4K120 at 4:4:4, adapter fixes, VRR, HDR10+, UGREEN firmware |
| [docs/AI.md](docs/AI.md) | Local AI: a chat LLM (Qwen3.8-27B) and image generation (ComfyUI) |
| [docs/BUILDING.md](docs/BUILDING.md) | CI, ccache, the self-hosted runner, published assets, local builds, signing |

---

## Credits

- keyboardspecialist / bombers — reverse engineering work for BC-250 telemetry and the original audio/telemetry work.  
  <https://github.com/keyboardspecialist/bc250-steamos/tree/master/bc250-audio-fix>
- higorprado / higorevop — porting the telemetry patches to Linux 7.x.  
  <https://github.com/higorprado/bc250-8core-telemetry-report>
- DryhoppedIPA — GFX1013 amdgpu and Mesa fixes.  
  <https://github.com/DryhoppedIPA/bc250-gfx1013-fix>
- GabriWar — BC-250 ROCm/KFD TLB investigation, runlist invalidation workaround and AMDGPU TTM NULL-page guard.  
  <https://github.com/GabriWar/bc250-rocm-working>
- punsh — additional BC-250 APU telemetry and GPU Metrics power-field fixes.
- David Moraza Sanchez (dmorazasanchez) — BC-250 FSR4 EXP-042B (V3) deferred SDot lowering.  
  <https://github.com/dmorazasanchez/bc250-fsr4/tree/v3>
- fish / @iamastrangeloop — BC-250 FSR4 optimization beyond V3: the combined-unroll
  selection, the image-preparation and texture candidates, and the resolution-variant
  coverage with its 8K masked-store guard, together with the measurement harness,
  evidence and prebuilt drivers those results were produced with.
- daniel-h-0 — BC-250 FSR4 v4: the production defaults, and the pinned local
  upscaler manifest that lets Proton load a checksum-verified FSR4 provider and
  OptiScaler from disk instead of downloading them at launch.  
  <https://github.com/daniel-h-0/bc250-fsr4-fork>
- lonewolf0622 — DirectMesh (mesh and task shaders on the BC-250), HelixSR and
  HelixSR Scaler.  
  <https://github.com/lonewolf0622>
- daniel-h-0 / fish — FreeFG, XeSS frame generation sped up for the BC-250.  
  <https://github.com/daniel-h-0/freefg>
- FilippoR / ViRazY - For the kernel GPU frequency ranges
- @dejan_994 — the CH7218 DP-to-HDMI 2.1 adapter quirk: identifying the DPCD
  misreport behind the black screen at 4K120, and the original patch this
  repository's opt-in version is derived from.
- duggasco — BC-250 40 CU unlock: dual-register (CC + SPI) research, testing and tooling.  
  <https://github.com/duggasco/bc250-40cu-unlock>
- rw-r-r-0644 — BC-250 SMU unlock, including the 8-core metrics firmware patch this repository's kernel decoding is derived from.  
  <https://github.com/rw-r-r-0644/bc250-smu-unlock>
- TeleBooth — BC-250 4K120 4:4:4 over DSC: identifying that Cyan Skillfish carries
  two usable DCN200-compatible DSC engines the Linux driver declared absent, the
  DCN201 DSC and HDMI 2.1 PCON patches this repository carries (`dcn201-hdmi21-pcon.patch`
  and `dcn201-enable-dsc.patch` — see [Kernel patch set](docs/PATCHES.md#kernel-patch-set)
  for their current numbers in each set), and the working debugfs capture that proved them.  
  <https://gist.github.com/TeleBooth/d88ef745895d444a401d0e621de9818e>
- Forbidden-Darkness — prebuilt BC-250 UEFI firmware bundling the 8-core unlock with the SMU telemetry patch, and the script that flashes it.  
  <https://github.com/Forbidden-Darkness/AMD-BC-250-UEFI-v2.2-Firmware-Menu-Script/releases>
- superkeka — KytyPS5-Native and its `bc250-amdgpu` kernel work (the second gfx
  ring, KFD EOP events, the runlist and no-HWS TLB flushes, MTYPE `C_RW_S`),
  which this repository's kernel patches `0008-bc250-kfd-flush-tlb-by-runlist.patch`
  and `0023`-`0027` are based on.
  <https://github.com/superkeka/KytyPS5-Native>
