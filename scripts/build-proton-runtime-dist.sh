#!/usr/bin/env bash
# Compile a Proton fork from source inside Valve's Steam Runtime SDK image.
#
# This is stage one of the two Steam Linux Runtime packages. It produces the
# `dist/` tree a Proton build normally ships, tuned for this hardware, which the
# matching PKGBUILD then packages with the FSR4 payload. Two stages because the
# compile has to happen in Valve's SDK image (Debian) while the packaging has to
# happen under makepkg (Arch), and makepkg cannot start a container of its own.
#
#   scripts/build-proton-runtime-dist.sh \
#       --repo https://github.com/GloriousEggroll/proton-ge-custom.git \
#       --tag GE-Proton11-6 --name protonge-latest-bc250 \
#       --out out/dist/protonge-latest-bc250.tar.xz
#
# Why not the container engine the build wants to start itself: Proton's
# Makefile re-enters the SDK image for every target, which would mean running a
# container inside the container CI already builds in. Makefile.in has a
# CONTAINER=1 branch that builds directly instead, so this runs the SDK image
# once and builds inside it.
#
# Tuning matches proton-cachyos-native-bc250 and goes in the way the fork's own
# release workflow does it: CFLAGS and RUSTFLAGS in the environment, which
# configure bakes into HOST_CFLAGS. The Makefile derives the per-arch flags from
# that -- including the -mno-avx DXVK insists on -- so they are never overridden
# here. Overriding them at make time also drops each component's include paths,
# which is what cost a vrclient build its Vulkan headers.
set -Eeuo pipefail

trap 'status=$?; printf "\nERROR: %s failed at line %s (exit %s): %s\n" \
    "${BASH_SOURCE[0]:-$0}" "$LINENO" "$status" "$BASH_COMMAND" >&2' ERR

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
ENGINE_SPEC="${BC250_CONTAINER_ENGINE:-podman}"
read -r -a ENGINE <<< "$ENGINE_SPEC"
MARCH="${BC250_PROTON_MARCH:-x86-64-v3}"
# Which compiler builds the Windows (PE) side. Proton's Makefile picks it from
# whatever `cc` is, which in the SDK image is GCC -- and mingw-gcc then rejects
# Valve's own wine on --enable-werror:
#
#   process.c:807: error: assignment discards 'const' qualifier
#
# in the EAC bootstrapper block, which is Valve's code, not GE's. Valve build
# the PE side with clang, and the image ships clang plus the llvm binutils the
# clang branch expects, so this selects that half explicitly. The unix side
# stays on the image's GCC, which is what SteamRT's own comments assume.
# Which compiler the whole build uses. Proton's Makefile decides this once, by
# asking what `cc` is, and then derives a matched set from it: MINGW_TYPE for
# wine's configure, TOOLCHAIN_PREFIX for objcopy and strip, OBJCOPY_FLAGS, and
# the cross files meson builds its PE components with.
#
# So it is selected the way the Makefile expects -- by putting the compiler on
# PATH as `cc` -- rather than by overriding those variables one at a time.
# Overriding a subset produces a build no one ships: taking llvm- without
# clearing OBJCOPY_FLAGS gives `llvm-objcopy: option is not supported for COFF`,
# and pointing wine at clang while meson still uses mingw-gcc gives
# `llvm-strip: invalid SymbolTableIndex` on a GCC-built DLL.
#
# The image's own GCC by default, which is what the Makefile's SteamRT comments
# assume and what a fork building without --enable-werror wants. Overridable,
# because a fork that does pass --enable-werror will reject Valve's own wine on
# a const discard in the EAC bootstrapper block (process.c) and want clang --
# though note that the PE compiler is hardcoded to mingw-gcc in
# make/rules-common.mk while STRIP follows the compiler branch, so clang there
# strips GCC output with llvm-strip and fails. That combination is why
# GE-Proton is not built from source here.
BUILD_CC="${BC250_PROTON_CC:-gcc}"
MTUNE="${BC250_PROTON_MTUNE:-znver2}"
# Parallelism, bounded by memory rather than by core count alone.
#
# Proton builds several components at once and each runs its own parallel make,
# so the real job count is a multiple of this. At -j$(nproc) on a 51-minute-old
# build the step died mid-compile with no error at all, which is what an
# out-of-memory kill looks like from the outside. Roughly 3 GB per job keeps
# the heavy C++ (gstreamer, ffmpeg, spirv-tools, wine) from stacking up.
if [[ -n "${BC250_PROTON_JOBS:-}" ]]; then
    JOBS="$BC250_PROTON_JOBS"
else
    JOBS="$(nproc)"
    mem_gb="$(awk '/MemTotal/ { print int($2 / 1024 / 1024) }' /proc/meminfo 2>/dev/null || echo 0)"
    # A container memory limit is what the build can really use, not the host.
    if [[ -n "${BC250_CONTAINER_MEMORY:-}" ]]; then
        limit_gb="${BC250_CONTAINER_MEMORY%[gG]}"
        if [[ ! "$limit_gb" =~ ^[0-9]+$ || "$limit_gb" == 0 ]]; then
            echo "ERROR: BC250_CONTAINER_MEMORY must be whole gigabytes like 20g, got: $BC250_CONTAINER_MEMORY" >&2
            exit 2
        fi
        (( mem_gb == 0 || limit_gb < mem_gb )) && mem_gb="$limit_gb"
    fi
    if (( mem_gb > 0 )); then
        by_memory=$(( mem_gb / 3 ))
        (( by_memory < 2 )) && by_memory=2
        (( JOBS > by_memory )) && JOBS="$by_memory"
    fi
fi
REPO="" TAG="" NAME="" OUT="" SRC="" KEEP_BUILD=false
# A named volume, not a host path. $HOME is not a safe assumption where this
# runs: on the CI runner the container engine could not create /root/.cache and
# the whole build died before it started. A volume is the engine's to create,
# survives between runs the way the rest of CI's caches do, and needs no
# permissions on the host at all. Override with a path only if you want one.
CCACHE_VOLUME="${BC250_PROTON_CCACHE:-bc250-proton-ccache}"

usage() {
    awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"
    exit "${1:-0}"
}

while (( $# )); do
    case "$1" in
        --repo) REPO="${2:?--repo needs a value}"; shift 2 ;;
        --tag)  TAG="${2:?--tag needs a value}"; shift 2 ;;
        --name) NAME="${2:?--name needs a value}"; shift 2 ;;
        --out)  OUT="${2:?--out needs a value}"; shift 2 ;;
        --src)  SRC="${2:?--src needs a value}"; shift 2 ;;
        --keep-build) KEEP_BUILD=true; shift ;;
        -h|--help) usage 0 ;;
        *) printf 'ERROR: unexpected argument: %s\n\n' "$1" >&2; usage 1 ;;
    esac
done
for required in REPO TAG NAME OUT; do
    [[ -n "${!required}" ]] || { printf 'ERROR: --%s is required\n' "${required,,}" >&2; exit 1; }
done

SRC="${SRC:-${ROOT_DIR}/build/proton-src/${NAME}}"
OUT="$(cd -- "$(dirname -- "$OUT")" 2>/dev/null && pwd)/$(basename -- "$OUT")" || {
    mkdir -p -- "$(dirname -- "$OUT")"
    OUT="$(cd -- "$(dirname -- "$OUT")" && pwd)/$(basename -- "$OUT")"
}

for tool in "${ENGINE[0]}" git tar; do
    command -v "$tool" >/dev/null 2>&1 || {
        printf 'ERROR: %s is needed to build the Proton tree and is not installed.\n' "$tool" >&2
        exit 1
    }
done

# --- source ----------------------------------------------------------------
#
# Shallow, and shallow in the submodules too: this tree is wine, dxvk,
# vkd3d-proton, ffmpeg and a dozen more, and none of their history is used.
if [[ ! -d "$SRC/.git" ]]; then
    printf '==> cloning %s at %s\n' "$REPO" "$TAG"
    mkdir -p -- "$(dirname -- "$SRC")"
    git clone --depth 1 --branch "$TAG" --recurse-submodules --shallow-submodules \
        "$REPO" "$SRC"
else
    printf '==> updating %s to %s\n' "$SRC" "$TAG"
    git -C "$SRC" fetch --depth 1 origin "refs/tags/$TAG:refs/tags/$TAG" --force
    git -C "$SRC" checkout --force "$TAG"
    git -C "$SRC" submodule update --init --recursive --depth 1 --force
fi
git -C "$SRC" clean -xdf --quiet -e .ccache

# --- the prep step make does not run -----------------------------------------
#
# GE applies wine-staging and its own patch set through this script, by hand,
# before building. Nothing in the Makefile calls it, so a plain `make dist` on a
# fresh checkout compiles unpatched wine -- which fails an hour in, on
# --enable-werror, in code that staging rewrites:
#
#   process.c:804: error: assignment discards 'const' qualifier [-Werror=...]
#
# It resets and cleans each submodule itself, so it wants the pristine tree it
# gets here, and it is versioned with the tag, so it applies to the tag it
# shipped with. Forks that carry their patches in-tree (CachyOS) have no such
# script and skip this.
PREP="$SRC/patches/protonprep-valve-staging.sh"
if [[ -x "$PREP" ]]; then
    printf '==> applying %s\n' "$(basename "$PREP")"
    ( cd "$SRC" && ./patches/protonprep-valve-staging.sh )
else
    printf '==> no prep script in this tree; patches are carried in-tree\n'
fi

# --- vkd3d-proton: the barrier behind a buffer ClearUAV ---------------------
#
# Since vkd3d-proton f7f9beb7 a buffer ClearUAV only sets has_global_barrier,
# which the flush honours, but the check in front of it looks at image clears
# alone: the barrier before the next draw is skipped (issue #47, blue static in
# 3DMark Time Spy). One line, in both copies CachyOS ships, and only while the
# source still has it.
vkd3d_old='return list->cmd.clear_uav.num_pending_image_clears != 0;'
vkd3d_new='return list->cmd.clear_uav.num_pending_image_clears != 0 || list->cmd.clear_uav.has_global_barrier;'
for vkd3d_h in "$SRC"/vkd3d-proton/libs/vkd3d/vkd3d_private.h \
               "$SRC"/extras/vkd3d-low-latency/libs/vkd3d/vkd3d_private.h; do
    [[ -f "$vkd3d_h" ]] || continue
    if grep -qF "$vkd3d_old" "$vkd3d_h"; then
        sed -i "s#${vkd3d_old}#${vkd3d_new}#" "$vkd3d_h"
        grep -qF "$vkd3d_new" "$vkd3d_h" || {
            printf 'ERROR: the ClearUAV fix did not apply to %s\n' "$vkd3d_h" >&2
            exit 1
        }
        printf '==> ClearUAV barrier fix applied to %s\n' "$vkd3d_h"
    else
        printf '==> ClearUAV check changed upstream, left alone: %s\n' "$vkd3d_h"
    fi
done

# --- the one patch ---------------------------------------------------------
#
# configure.sh insists on finding a container engine so it can start the SDK
# image itself. We are already inside that image, so the check has nothing to
# find. CachyOS's fork carries exactly this guard, which is why its own native
# build works; upstream GE does not, so it is added here when missing rather
# than carried as a patch file that would rot on every release.
if grep -q 'arg_container_engine" != "none"' "$SRC/configure.sh"; then
    printf '==> configure.sh already supports --container-engine=none\n'
else
    printf '==> teaching configure.sh --container-engine=none\n'
    python3 - "$SRC/configure.sh" <<'EOF_PATCH'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text()
anchor = '''  if [[ -n "$arg_container_engine" ]]; then
    check_container_engine "$arg_container_engine" "$steamrt_image" || die "Specified container engine \\"$arg_container_engine\\" doesn't work"
'''
if text.count(anchor) != 1:
    raise SystemExit(
        "ERROR: configure.sh no longer has the container-engine check this "
        "patches; it has moved or changed, so rebase it rather than guessing.")
guarded = '''  if [ "$arg_container_engine" != "none" ]; then
''' + anchor
text = text.replace(anchor, guarded, 1)

# Close the guard after the discovery block it wraps.
tail = '''        die "${arg_container_engine:-Container engine discovery} has failed. Please fix your setup."
    fi
  fi
'''
if text.count(tail) != 1:
    raise SystemExit("ERROR: configure.sh engine discovery block has changed shape")
text = text.replace(tail, tail + "  fi\n", 1)
path.write_text(text)
EOF_PATCH
fi

# --- unzip source URL ------------------------------------------------------
#
# Debian dropped unzip_6.0-29.debian.tar.xz from its pool when 6.0-29+deb13u1
# superseded it, so protonfixes' Makefile 404s on it and the whole build stops
# (run 37038047554). umu-protonfixes upstream already moved to 29+deb13u1;
# until the Proton tree picks that up, take the identical file from
# snapshot.debian.org, which never deletes. Only while the pin is still 29.
PF_MAKEFILE="$SRC/protonfixes/Makefile"
if [[ -f "$PF_MAKEFILE" ]] && grep -qx 'UNZIP_DEBIAN_REVISION := 29' "$PF_MAKEFILE"; then
    printf '==> fetching unzip 6.0-29 from snapshot.debian.org\n'
    sed -i 's|^UNZIP_BASE_URL := https://deb.debian.org/debian/pool/main/u/unzip$|UNZIP_BASE_URL := https://snapshot.debian.org/archive/debian/20250311T215724Z/pool/main/u/unzip|' "$PF_MAKEFILE"
    grep -q '^UNZIP_BASE_URL := https://snapshot.debian.org/' "$PF_MAKEFILE" || {
        printf 'ERROR: %s pins unzip 6.0-29 but its UNZIP_BASE_URL line changed shape\n' "$PF_MAKEFILE" >&2
        exit 1
    }
fi

# --- build -----------------------------------------------------------------
# Which SDK image the tree wants. `make get-steamrt-image` is the tree's own
# answer and is used when make is available -- but it is not on a runner where
# everything is built inside containers, so fall back to reading the pin out of
# Makefile.in. The x86_64 line specifically: the file also pins an arm64 image.
IMAGE=""
if command -v make >/dev/null 2>&1; then
    IMAGE="$(make --silent "SRCDIR=$SRC" --file "$SRC/Makefile.in" TARGET_ARCH=x86_64 \
        get-steamrt-image 2>/dev/null || true)"
fi
if [[ -z "$IMAGE" ]]; then
    IMAGE="$(grep -oE '[a-z0-9.-]+/[a-z0-9./_-]*sdk/x86_64:[A-Za-z0-9._-]+' \
        "$SRC/Makefile.in" | head -1 || true)"
fi
if [[ -z "$IMAGE" ]]; then
    printf 'ERROR: could not work out which Steam Runtime SDK image %s wants.\n' "$SRC" >&2
    printf '       Neither `make get-steamrt-image` nor the STEAMRT_IMAGE pin in\n' >&2
    printf '       Makefile.in produced one; check whether upstream moved it.\n' >&2
    exit 1
fi
# Proton's Makefile passes this inward when it re-enters the container, which is
# the half we skip: MFLAGS carries BASE_SOURCE_DATE_EPOCH, and without it the
# CONTAINER=1 branch computes every per-arch timestamp from an empty string.
# That surfaces as `expr: syntax error` at the top of the log and, much later,
# a spirv-tools generator dying on int('') -- an hour in, for a missing variable.
#
# The tag's commit time rather than `date +%s`: the point of SOURCE_DATE_EPOCH
# is a build that does not change just because the clock did.
EPOCH="$(git -C "$SRC" show -s --format=%ct HEAD 2>/dev/null || date +%s)"

printf '==> building %s in %s\n' "$NAME" "$IMAGE"
printf '    %s parallel jobs\n' "$JOBS"

memory=()
if [[ -n "${BC250_CONTAINER_MEMORY:-}" ]]; then
    # Swap equal to memory, i.e. none: zram swap is RAM too.
    memory=(--memory "$BC250_CONTAINER_MEMORY" --memory-swap "$BC250_CONTAINER_MEMORY")
fi

userns=()
if [[ "$ENGINE_SPEC" == *podman* ]] \
   && [[ "$("${ENGINE[@]}" info --format '{{.Host.Security.Rootless}}' 2>/dev/null)" == true ]]; then
    userns=(--userns=keep-id)
fi

# A build directory is single-use unless told otherwise. Proton's source rule
# rsyncs each component from its pristine submodule with --delete, so a second
# run through the same directory removes the autoreconf output (configure,
# aclocal.m4, build-aux/missing) while the configure stamps still look
# satisfied, and automake then tries to regenerate through a script that is no
# longer there. Found the hard way; ccache is what makes starting over cheap.
BUILD="$SRC/../build-$NAME"
if [[ "$KEEP_BUILD" != true ]]; then
    rm -rf -- "$BUILD"
fi
mkdir -p -- "$BUILD"
BUILD="$(cd -- "$BUILD" && pwd)"
# A path is mounted as one; a bare name is a volume the engine manages.
if [[ "$CCACHE_VOLUME" == */* ]]; then
    mkdir -p -- "$CCACHE_VOLUME"
    CCACHE_VOLUME="$(cd -- "$CCACHE_VOLUME" && pwd)"
fi

# wine-mono: try WineHQ's own server first, GitHub's release download second,
# then test the archive is whole. GitHub alone answered 502 and cost a
# three-hour build (run 39260454898); the two files are identical (SHA256 match).
# The recipe line in Makefile.in is edited rather than MONO_TARBALL_URL
# overridden on make's command line: libpcap's Makefile hands $(MAKEFLAGS) to a
# sub-make through the shell, and a "$(WINEMONO_VER)" in it is run as a command
# substitution ("Syntax error: ( unexpected", run 39282820983). Not tied to a
# version, and a reformatted recipe is left alone.
mono_old='^[[:space:]]wget --no-use-server-timestamps -O \$@ \$(MONO_TARBALL_URL) || (rm \$@; false)$'
if grep -q "$mono_old" "$SRC/Makefile.in"; then
    sed -i 's#'"$mono_old"'#\t(wget --no-use-server-timestamps -O $@ https://dl.winehq.org/wine/wine-mono/$(WINEMONO_VER)/$(WINEMONO_TARBALL) || wget --no-use-server-timestamps -O $@ $(MONO_TARBALL_URL)) \&\& xz -t $@ || (rm $@; false)#' "$SRC/Makefile.in"
    grep -q 'dl.winehq.org/wine/wine-mono' "$SRC/Makefile.in"
fi

"${ENGINE[@]}" run --rm \
    "${userns[@]}" \
    "${memory[@]}" \
    --security-opt label=disable \
    -v "$SRC:$SRC" \
    -v "$BUILD:$BUILD" \
    -v "$CCACHE_VOLUME:/ccache" \
    -w "$BUILD" \
    -e HOME="$BUILD" \
    -e CCACHE_DIR=/ccache \
    "$IMAGE" bash -euo pipefail -c "
        # Proton's Makefile asks 'cc' which compiler this is, once, and derives
        # the whole matched set from the answer. So answer it here.
        # /usr/bin, not whatever is first on PATH: the image puts ccache
        # wrappers ahead of it, and a ccache wrapper dispatches on the name it
        # is invoked as -- so a 'cc' symlink pointing at ccache's 'clang' comes
        # straight back as gcc, and the Makefile picks its GCC branch anyway.
        mkdir -p '$BUILD/toolchain'
        ln -sf '/usr/bin/$BUILD_CC' '$BUILD/toolchain/cc'
        ln -sf '/usr/bin/$BUILD_CC++' '$BUILD/toolchain/c++'
        export PATH='$BUILD/toolchain':\"\$PATH\"
        printf '==> building with %s\\n' \"\$(cc --version | head -1)\"

        # configure.sh runs under set -u and only assigns this while probing a
        # container engine, which --container-engine=none skips. CachyOS's
        # PKGBUILD passes it the same way for the same reason. It feeds
        # DOCKER_OPTS, which a CONTAINER=1 build never uses.
        export CFLAGS='-O3 -march=$MARCH -mtune=$MTUNE'
        export CXXFLAGS=\"\$CFLAGS\"
        export RUSTFLAGS='-C opt-level=3 -C target-cpu=$MARCH'
        export LDFLAGS='-Wl,-O1,--sort-common,--as-needed'
        ROOTLESS_CONTAINER='' \
        '$SRC/configure.sh' \
            --container-engine=none \
            --proton-sdk-image='' \
            --build-name='$NAME'
        make CONTAINER=1 -j'$JOBS' ENABLE_CCACHE=1 \
            BASE_SOURCE_DATE_EPOCH='$EPOCH' \
            dist
    "

[[ -d "$BUILD/dist" ]] || { printf 'ERROR: no dist/ after the build\n' >&2; exit 1; }

printf '==> packing %s\n' "$OUT"
mkdir -p -- "$(dirname -- "$OUT")"
tar -C "$BUILD" -caf "$OUT" dist
printf '    %s (%s)\n' "$OUT" "$(du -h "$OUT" | cut -f1)"
