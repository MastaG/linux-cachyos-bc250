# Building, CI and repository internals

How this repository builds and publishes itself. None of this is needed to use
the packages — see the [README](../README.md) for that.

---

## CPU optimization

All kernels use CachyOS' safe x86-64-v3 baseline with additional Zen 2 tuning:

```text
_processor_opt=generic_v3
KCFLAGS=-mtune=znver2
```

Mesa, lib32-mesa, mesa-git and lib32-mesa-git use:

```text
-march=x86-64-v3 -mtune=znver2
```

The build runner's own CPU therefore cannot leak a wider `-march=native` target into BC-250 packages.

## Persistent ccache

The CI container enables makepkg's native `ccache` integration and also prepends `/usr/lib/ccache/bin` to `PATH`.  
This applies to **all makepkg builds in the workflow**, not only the kernels:

```text
linux-cachyos-bc250
linux-cachyos-rc-bc250
linux-cachyos-bore-bc250
mesa / its split packages
lib32-mesa / its split packages
mesa-git + lib32-mesa-git
```

The cache lives in the persistent container-engine named volume:

```text
bc250-ccache:/ccache
```

and is sized automatically: 60% of the free space on the volume's filesystem (counting what the cache already occupies), clamped to 20–150 GiB.  
`vars.CCACHE_MAXSIZE` on the repository overrides that, and so does a size written to `<volume>/.bc250-maxsize` (for example `echo 60G > .../.bc250-maxsize`).  
Because the volume survives the temporary `archlinux:base-devel` container, clean `makepkg --cleanbuild` runs can still reuse compiler output.  
The workflow prints `ccache -s` statistics at the end of every build.

## Self-hosted runner

The workflow targets:

```text
self-hosted
Linux
X64
bc250
```

It expects a Docker-compatible CLI/API.  
The tested setup is a GitHub Actions runner in Podman with the Podman socket exposed as `/var/run/docker.sock`.  
The build itself runs in a disposable `archlinux:base-devel` container while `bc250-ccache` persists separately.

## Automatic updates

Every component has its own source fingerprint (`scripts/source-fingerprint.sh`):

```text
kernel-stable
kernel-rc
kernel-bore
mesa
lib32-mesa
mesa-git
bc250-dual-audio
bc250-cec
bc250-paccache-cleanup
bc250-fixes
bc250-ch7218-fw
bc250-atmos
bc250-vcn-fw
bc250-pytorch                 (optional: see below)
q36-git                       (optional: see below)
gamescope                     (temporary, optional: see below)
linux-cachyos-bc250-meta
protonge-latest-bc250
proton-cachyos-native-bc250
proton-cachyos-slr-bc250      (optional: see below)
```

A change to one kernel does **not** force the other kernels or any Mesa component to rebuild.  
Likewise, a new Mesa `main` commit normally rebuilds only `mesa-git`/`lib32-mesa-git`.  

For partial publications, `scripts/seed-from-release.sh` downloads the previous fixed `repo` release into `out/repo` — every asset except the archived older builds (see [Older builds](#older-builds)).  
Each builder reads `.PKGINFO` from existing package archives and removes only packages whose `pkgbase` matches the component being rebuilt.  
This means package ownership does not depend on filename guessing and remains correct when a CachyOS PKGBUILD adds or removes split package names.

The kernel package families are:

```text
linux-cachyos-bc250
linux-cachyos-rc-bc250
linux-cachyos-bore-bc250
```

The Mesa package families are:

```text
mesa
lib32-mesa
mesa-git
```

After the changed components are added, `scripts/finalize-repository.sh` validates that every required component's `*-info.env` is present and rebuilds the complete pacman database.  
`proton-cachyos-slr-bc250` is optional: a component that has never published has nothing to carry forward, so its first failed build must not block publishing everything else.
`bc250-pytorch` is optional too: there is no package until `rocm/update-pkgbuild.sh` points its PKGBUILD at a wheel build; until then its build stages nothing and records only its fingerprint.
`q36-git` is optional as well. It builds [Ninnix/q36](https://github.com/Ninnix/q36) from its `main` branch: each run resolves the newest commit (`scripts/resolve-q36.sh`; repository variable `Q36_REF` pins a full 40-character commit hash), and a new upstream commit rebuilds only this package. Because it follows `main`, a build can fail when upstream changes the code our two packaging edits touch (`packages/q36-git/PKGBUILD` says which); the previous package then stays published.
`gamescope` is temporary and optional: CachyOS's own `gamescope` and `lib32-gamescope` PKGBUILDs, copied unchanged into `packages/` (each `UPSTREAM` file names the CachyOS-PKGBUILDS commit), built because CachyOS's binary repositories lagged behind its PKGBUILD repository. One build step builds both; gamescope is installed in the build container first, because lib32-gamescope depends on exactly that version. When CachyOS's repositories carry the same version or newer, delete both package directories and their CI wiring and add both names to `scripts/retired-packages.sh`.

## ROCm and PyTorch wheels

`bc250-pytorch` packages wheels it does not build itself. They come from the separate workflow *ROCm and PyTorch wheels* (`.github/workflows/rocm-pytorch.yml`), which only runs when started by hand: ROCm and PyTorch are compiled from pinned sources (`rocm/pins.env`, `rocm/patches/`) by `rocm/build-rocm.sh`, in TheRock's own build image, and the result does not depend on the system Python or ROCm. So a CachyOS Python or ROCm update never needs a rebuild; a new PyTorch or ROCm release, or a fix, does. The nightly workflow does not watch `rocm/`.

1. Change the pins or patches, then run the workflow (a cold build takes most of a night at 6 CPUs and 20 GB; its work directory, about 150 GB, is kept next to the runner's checkout so later builds are incremental).
2. It uploads the wheels to the `rocm-pytorch` release, each asset prefixed with the build id, so builds never overwrite each other.
3. `rocm/update-pkgbuild.sh <build id>` writes that build's wheels and checksums into `packages/bc250-pytorch/PKGBUILD`. Commit it: the nightly workflow then packages it like any other component.

The same script builds locally: `rocm/build-rocm.sh` (state in `~/.cache/bc250-rocm`), then `rocm/update-pkgbuild.sh ~/.cache/bc250-rocm/out/wheelhouse`.

The first run after migrating from the former single-kernel workflow intentionally rebuilds all three kernel families because the old release has no fingerprints for the new RC and BORE packages.  
Existing unchanged Mesa packages can be preserved.

## Published assets

A complete fixed release contains at least:

- `linux-cachyos-bc250` + headers;
- `linux-cachyos-rc-bc250` + headers;
- `linux-cachyos-bore-bc250` + headers;
- stable Mesa split packages;
- stable lib32-mesa split packages;
- `mesa-git` + `lib32-mesa-git`;
- `bc250-cachyos.db` and `bc250-cachyos.files` plus compressed forms;
- `kernel-stable-PKGBUILD`, `kernel-stable.SRCINFO`, `kernel-stable-config`;
- `kernel-rc-PKGBUILD`, `kernel-rc.SRCINFO`, `kernel-rc-config`;
- `kernel-bore-PKGBUILD`, `kernel-bore.SRCINFO`, `kernel-bore-config`;
- both rebased kernel patch sets;
- the exact fetched `nct6687.c` and the BC-250 sensor driver sources (`bc250_vrm`, `bc250_memory`, from their release tags);
- Mesa PKGBUILDs, SRCINFO files and patch assets;
- `kernel-stable-info.env`, `kernel-rc-info.env`, `kernel-bore-info.env`;
- `mesa-info.env`, `lib32-mesa-info.env`, `mesa-git-info.env`;
- `bc250-dual-audio` + its PKGBUILD, `.SRCINFO` and `bc250-dual-audio-info.env`;
- `bc250-cec` + its PKGBUILD, `.SRCINFO` and `bc250-cec-info.env`;
- `bc250-paccache-cleanup` + its PKGBUILD, `.SRCINFO` and `bc250-paccache-cleanup-info.env`;
- `bc250-fixes` + its PKGBUILD, `.SRCINFO` and `bc250-fixes-info.env`;
- `bc250-ch7218-fw` + its PKGBUILD, `.SRCINFO` and `bc250-ch7218-fw-info.env`;
- `bc250-atmos` + its PKGBUILD, `.SRCINFO` and `bc250-atmos-info.env`;
- `bc250-vcn-fw` + its PKGBUILD, `.SRCINFO` and `bc250-vcn-fw-info.env`;
- `bc250-pytorch` + its PKGBUILD, `.SRCINFO` and `bc250-pytorch-info.env`, once a wheel build is selected;
- `q36-git` + its PKGBUILD, `.SRCINFO` and `q36-git-info.env`, once it has published;
- while it is hosted: `gamescope` and `lib32-gamescope` + their PKGBUILDs and `.SRCINFO`s, and `gamescope-info.env`;
- `linux-cachyos-bc250-meta` + its PKGBUILD, `.SRCINFO` and `linux-cachyos-bc250-meta-info.env`;
- `protonge-latest-bc250` + its PKGBUILD, `.SRCINFO` and `protonge-latest-bc250-info.env`;
- `proton-cachyos-native-bc250` + its PKGBUILD, `.SRCINFO` and `proton-cachyos-native-bc250-info.env`;
- `proton-cachyos-slr-bc250` + its metadata, once it has published;
- `archive-index.txt` and the older builds it lists (see below);
- aggregate `build-info.env`, release notes and `SHA256SUMS`.

Publication validates the complete staged repository, then `scripts/publish-repo-delta.sh` uploads only what changed and deletes assets that are no longer current — the release is updated in place, never deleted and recreated.

## Older builds

The database only ever lists the current build of each package, but the release also keeps the **three previous builds of every package base** so users can downgrade with `pacman -U <url>` (the README's "Downgrading a package" section shows how).

`scripts/package-archive.py` keeps the bookkeeping in `archive-index.txt`, itself a release asset:

- when a build replaces a package, the old files are recorded as `archived` instead of deleted;
- after each run only the three newest archived versions per package base stay; older ones become `pruned`, and `publish-repo-delta.sh` deletes them from the release (a failed delete is retried for a week);
- a retired package's archived builds are pruned straight away;
- `seed-from-release.sh` never downloads archived files, so they are not re-added to the database, re-uploaded, or carried in the workflow artifact.

## Local kernel builds

The generic kernel builder accepts one of the three upstream variants:

```bash
CACHYOS_SOURCE_VARIANT=linux-cachyos ./scripts/build-package.sh
CACHYOS_SOURCE_VARIANT=linux-cachyos-rc ./scripts/build-package.sh
CACHYOS_SOURCE_VARIANT=linux-cachyos-bore ./scripts/build-package.sh
```

`prepare-pkgbuild.sh` selects the package name and kernel patch directory automatically.

The Mesa builders are:

```text
scripts/build-mesa-package.sh
scripts/build-lib32-mesa-package.sh
scripts/build-mesa-git-package.sh
```

For reproducible full repository builds, CI remains the recommended path because it configures multilib, ccache, the clean build user, source fingerprints and previous-release preservation.

## Reading a failed Proton or kernel build

GitHub truncates the middle of very long step logs, and the error that ends a
build is usually in the part that goes missing: three runs in a row showed
nothing after "configuring wine" although the step ran for hours more. So the
workflow also writes the complete output of every component build, and of the
Steam Linux Runtime compile, to files and uploads them as the artifact
`bc250-build-logs-<run number>` (kept for 7 days, uploaded even when the build
fails):

```bash
gh run download <run id> -n bc250-build-logs-<run number> -D logs
```

The runner's own work directory and build containers are removed after a run, so
this artifact is the only place the real error survives.

Two things in the Proton builds that were found this way and are worth knowing:

- `proton-cachyos-native-bc250` and `proton-cachyos-slr-bc250` apply
  `packages/bc250-fsr4-common/patches/proton-cachyos/0001-pinned-upscaler-manifest.patch`
  to CachyOS's protonfixes. When CachyOS moves that submodule the patch can stop
  applying (`Hunk #N FAILED` / `.protonfixes-post-source ... Error 1`); rebase it
  as described in `packages/bc250-fsr4-common/README.md` and replace the test
  fixture.
- wine-mono is fetched from WineHQ's server first and from GitHub's release
  download second, then checked with `xz -t`. This is done by rewriting the
  download recipe in `Makefile.in` (`scripts/prepare-proton-cachyos-native-pkgbuild.sh`
  for the native package, `scripts/build-proton-runtime-dist.sh` for the SLR
  compile). Do not set `MONO_TARBALL_URL` (or any variable containing `$(...)`)
  on make's command line instead: libpcap's Makefile hands `$(MAKEFLAGS)` to a
  shell, which runs it, and the build dies in `grammar.h` with
  `Syntax error: "(" unexpected`.

## Local Proton builds for private distribution

`scripts/build-proton-tarball.sh` builds `proton-cachyos-native-bc250` the way CI builds
it — the same package scripts, in the same `archlinux:base-devel` container —
but hands back a tarball instead of a pacman package:

```bash
./scripts/build-proton-tarball.sh --suffix test1
```

Only the native package builds this way. The other two Proton
packages are Steam Linux Runtime builds — the environment anti-cheat trusts —
and this repository is not going to make it convenient to carry private patches
into one of those.

Each tarball lands in `dist/` and unpacks straight into a user's Steam:

```bash
mkdir -p ~/.local/share/Steam/compatibilitytools.d
tar -C ~/.local/share/Steam/compatibilitytools.d -xzf proton-cachyos-native-bc250-test1.tar.gz
```

No pacman, no repository, no root — which is the point: a build can be handed to
one tester without publishing it.

`--suffix` renames the tool so it sits *beside* whatever is already installed.
The directory becomes `proton-cachyos-native-bc250-test1`, and both the internal
name and the display name in `compatibilitytool.vdf` are rewritten to match, so
Steam lists it as its own entry with its own per-game selection and the packaged
version keeps working. Steam keys the per-game choice on the internal name, so a
tarball built with a different suffix is a different tool as far as Steam is
concerned.

Options and environment:

```text
--suffix NAME               appended to the tool name; [A-Za-z0-9._-], default none
--out DIR                   where the tarballs go (default: dist/)
--image REF                 base image (default: docker.io/library/archlinux:base-devel)
--optiscaler-proxy NAME.dll bake the OptiScaler proxy name into the payload (default
                            winmm.dll; dxgi.dll is the usual alternative). A real build
                            only. The same can be chosen per game at launch with
                            PROTON_OPTISCALER_NAME, without rebuilding
--optiscaler-reserve LIST   comma-separated DLL names game presets may not load
                            OptiScaler as, kept for your own loaders (for example
                            version.dll,winmm.dll with --optiscaler-proxy dxgi.dll). A
                            preset asking for one gets the build's proxy instead; other
                            names it asks for still apply, and PROTON_OPTISCALER_NAME
                            is not held to the list. Cannot include the proxy itself
--repack-only               skip the container and re-wrap the package the last build
                            left in out/repo. It repacks that package as it is, so a fix
                            made to the scripts since then is not picked up
native                      accepted and ignored: native is the only local build
BC250_CONTAINER_ENGINE      default podman; split on whitespace, so "sudo podman"
                            and "flatpak-spawn --host podman" both work
BC250_PKGREL                pkgrel for the build (default 1)
```

`scripts/build-proton-runtime-dist.sh` also reads `BC250_CONTAINER_MEMORY`
(whole gigabytes, e.g. `20g`). It limits the build container's RAM, with swap
capped to the same figure, and sizes the parallel job count from that limit
instead of the host's RAM. CI sets it from the `BC250_BUILD_MEMORY` repository
variable (default `20g`) for every build container it starts, so a self-hosted
runner cannot starve other workloads on the same machine.

The memory cap alone does not stop an OOM: at `-j32` a build reaches the
ceiling and dies without an error. CI therefore also pins each component build
to a CPU list with `taskset` (repository variable `BC250_BUILD_CPUS`, default
`0-5,16-21`, i.e. 6 cores with both SMT threads on the 9950X3D; `all` lifts the
limit). `nproc`, ninja, meson and cargo all follow CPU affinity, so every
`-j$(nproc)` and every default job count shrinks together. A cgroup `cpuset`
would be cleaner but rootless podman has no `cpuset` controller here.

The Steam Linux Runtime compile (`proton-cachyos-slr-bc250`, see below) runs
before that loop and is not pinned: its job count is the smaller of `nproc` and
a third of the memory cap in gigabytes, so `BC250_BUILD_MEMORY` is what sizes it.
Both variables are repository variables, not workflow constants; check
`gh variable list` before assuming the defaults above are in force.

A runner can carry its own limits, which win over the repository variables:
`BC250_RUNNER_BUILD_MEMORY` and `BC250_RUNNER_BUILD_CPUS` in the runner's
environment (its `.env` file next to `run.sh`, or `Environment=` in the unit
or container that runs it). A host that shares its RAM and cores with other
work needs tight caps; a dedicated build machine does not. The first step of
the build logs which runner it is and the limits it applies.

The build runs in an Arch container, but the repacking at the end runs on the
host, so the host needs `bsdtar` — or GNU `tar` plus a `zstd` binary, which is
the usual case on Fedora, where `bsdtar` is not installed by default. Both are
checked before the container starts rather than after the build, since a native
build that fails at the repack has already cost an hour.

Two container details worth knowing. Rootless podman gets `--userns=keep-id` so
the build user inside can be created with the uid that already owns the
checkout: without it every file the build writes into `out/` and `build/` would
come back owned by a subuid, leaving the user locked out of their own working
tree. And the checkout is mounted with `--security-opt label=disable` rather
than `:Z`, because `:Z` would recursively relabel the working tree for SELinux —
a persistent change to the user's files for the sake of a container they started
themselves. Both are no-ops on the Arch host this normally runs on.

ccache is shared with a named volume (`bc250-local-ccache`), which is what makes
a second native build minutes rather than hours. It survives between runs and
between suffixes.

### Custom patches

Anything in `local-patches/` is applied to a local build and only to a local
build. CI never sets `BC250_LOCAL_PATCHES`, so nothing here can reach a
published package.

```text
local-patches/proton-cachyos-native/   applied to the Proton source tree
```

They are applied in sorted order with `patch --batch -Np1`, after everything
this repository already applies, and a failure stops the build. That happens at
the very end of `prepare()`, once `git submodule update` has brought in wine,
dxvk, vkd3d-proton and the rest — run any earlier and a patch against an
existing file in one of those submodules silently finds nothing to patch while
its new-file hunks still apply, leaving a half-patched tree that builds.

The directory is git-ignored, so private patches stay private.

### What a tarball leaves behind

A tarball is only the compatibility tool. The packaged
`/usr/lib/modules-load.d` entry that loads `ntsync` at boot is not part of it,
so on a machine with none of the Proton packages installed from the repository:

```bash
echo ntsync | sudo tee /etc/modules-load.d/ntsync.conf
sudo modprobe ntsync
```

## The Steam Linux Runtime Proton is built in two stages

`proton-cachyos-slr-bc250` is the only component that cannot be built by a single
`makepkg` run, because the tree it packages has to be compiled inside Valve's
Steam Runtime SDK image and makepkg cannot start a container of its own.

```bash
# stage one: compile the tree (runs on the host, needs podman or docker)
eval "$(./scripts/resolve-proton-cachyos-slr.sh)"
./scripts/build-proton-runtime-dist.sh \
    --repo https://github.com/CachyOS/proton-cachyos.git \
    --tag "$SLR_TAG" --name proton-cachyos-slr-bc250 \
    --out "out/dist/proton-cachyos-slr-bc250-${SLR_VERSION}-dist.tar.xz"

# stage two: package it (runs under makepkg, in the Arch container as usual)
./scripts/build-proton-cachyos-slr-bc250-package.sh
```

Stage two refuses to run without stage one's output and prints the command
above, so the two cannot get out of step silently. In CI the workflow runs stage
one on the runner before the component build, and treats a failure there like
any other failed component: the previously published package is kept and the
rest of the run still publishes.

What the harness supplies that the fork's own CI does implicitly:

- `--container-engine=none`, so `configure.sh` does not try to start the SDK
  image from inside it. CachyOS's configure already accepts this; GE's does not,
  which is one reason GE is not built from source here.
- `ROOTLESS_CONTAINER=""`, because `configure.sh` runs under `set -u` and only
  assigns it while probing for an engine.
- `BASE_SOURCE_DATE_EPOCH`, which Proton's Makefile normally passes inward when
  it re-enters the container — the half that is skipped by building with
  `CONTAINER=1` directly. Without it every per-arch timestamp is computed from
  an empty string, which fails an hour later inside a spirv-tools generator.
- A fresh build directory per run. The source rule rsyncs each component from
  its pristine submodule with `--delete`, so a second run through the same
  directory removes the autoreconf output while the configure stamps still look
  satisfied.

Tuning goes in as `CFLAGS`/`RUSTFLAGS` before `configure`, exactly as the fork's
own release workflow does it, never as make-time overrides of `i386_CFLAGS` or
`x86_64_CFLAGS`: those variables also carry each component's include paths, and
overriding them cost a vrclient build its Vulkan headers.

## Package signing

Packages and the repository database are currently unsigned, hence:

```ini
SigLevel = Optional TrustAll
```

GitHub HTTPS and `SHA256SUMS` are not a replacement for pacman package signatures.  
Only use this repository when you trust the project and its workflow.

