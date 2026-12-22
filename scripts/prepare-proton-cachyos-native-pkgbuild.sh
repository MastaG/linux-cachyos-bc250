#!/usr/bin/env bash
set -Eeuo pipefail

# Fetch CachyOS's proton-cachyos-native PKGBUILD and rewrite it into
# proton-cachyos-native-bc250: same Proton, tuned for this hardware, with the
# pinned FSR4 payload built into the compatibility tool.
#
# Rewriting rather than carrying a .patch of the PKGBUILD, for the same reason
# the Mesa packages do it: every edit below asserts on its anchor, so upstream
# moving a line fails the build with a message naming what moved, instead of a
# patch applying at an offset and quietly meaning something else.

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PKGREL="${PROTON_CACHYOS_NATIVE_PKGREL:-${BC250_PKGREL:-1}}"
BUILD_DIR="${PROTON_CACHYOS_NATIVE_BUILD_DIR:-${ROOT_DIR}/build/proton-cachyos-native-bc250}"
CACHYOS_MESA_COMMIT="${CACHYOS_MESA_COMMIT:-}"
MARCH="x86-64-v3"
MTUNE="znver2"

# shellcheck disable=SC1091
source "${ROOT_DIR}/scripts/fsr4-payload-sources.sh"

[[ "$PKGREL" =~ ^[0-9]+$ ]] || {
    printf 'ERROR: PKGREL must be numeric: %s\n' "$PKGREL" >&2
    exit 1
}

# Local builds only (scripts/build-proton-tarball.sh --optiscaler-proxy). Never
# set in CI, so the published package keeps build-fsr4-payload.py's own
# winmm.dll default -- this only overrides that default's baked-in value, same
# shape bc250-fsr4-launch.py enforces for PROTON_OPTISCALER_NAME at runtime.
OPTISCALER_PROXY="${BC250_OPTISCALER_PROXY:-}"
# Local builds only as well (--optiscaler-reserve): DLL names game presets must
# leave alone. build-fsr4-payload.py checks the names.
OPTISCALER_RESERVE="${BC250_OPTISCALER_RESERVE:-}"
if [[ -n "$OPTISCALER_RESERVE" && ! "$OPTISCALER_RESERVE" =~ ^[A-Za-z0-9_+.,-]+$ ]]; then
    printf 'ERROR: BC250_OPTISCALER_RESERVE must be comma-separated DLL names: %s\n' \
        "$OPTISCALER_RESERVE" >&2
    exit 1
fi
if [[ -n "$OPTISCALER_PROXY" && ! "$OPTISCALER_PROXY" =~ ^[A-Za-z0-9_+-]+\.dll$ ]]; then
    printf 'ERROR: BC250_OPTISCALER_PROXY must be a bare DLL name such as dxgi.dll: %s\n' \
        "$OPTISCALER_PROXY" >&2
    exit 1
fi

for cmd in curl sha256sum python3 bash; do
    command -v "$cmd" >/dev/null 2>&1 || {
        printf 'ERROR: required command not found: %s\n' "$cmd" >&2
        exit 1
    }
done

# proton-cachyos-native lives in the same repository as the Mesa PKGBUILDs, so
# it is pinned to the same commit by the same resolver.
if [[ -z "$CACHYOS_MESA_COMMIT" ]]; then
    CACHYOS_MESA_COMMIT="$("$ROOT_DIR/scripts/resolve-cachyos-mesa.sh")"
fi
[[ "$CACHYOS_MESA_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
    printf 'ERROR: invalid CACHYOS_MESA_COMMIT: %s\n' "$CACHYOS_MESA_COMMIT" >&2
    exit 1
}

UPSTREAM_BASE="https://raw.githubusercontent.com/CachyOS/CachyOS-PKGBUILDS/${CACHYOS_MESA_COMMIT}/proton-cachyos-native"

rm -rf -- "$BUILD_DIR"
mkdir -p -- "$BUILD_DIR"

printf '==> Downloading proton-cachyos-native PKGBUILD at %s\n' "$CACHYOS_MESA_COMMIT"
for file in PKGBUILD compatibilitytool.vdf.template ntsync.conf proton-cachyos-native.install; do
    curl -fL --retry 5 --retry-all-errors -o "$BUILD_DIR/$file" "${UPSTREAM_BASE}/${file}"
done

# install= is ${pkgname}-derived, so renaming the package renames the file it
# looks for. Same content, new name.
mv -- "$BUILD_DIR/proton-cachyos-native.install" \
      "$BUILD_DIR/proton-cachyos-native-bc250.install"

printf '==> Selecting the OptiScaler build\n'
select_args=(--preset "${ROOT_DIR}/packages/bc250-fsr4-common/optiscaler-preset.json")
if [[ "${BC250_FSR4_TRACK_OPTISCALER:-0}" != 1 ]]; then
    select_args+=(--force-fallback)
fi
optiscaler_env="$(python3 "${ROOT_DIR}/scripts/select-optiscaler.py" "${select_args[@]}")"
eval "$optiscaler_env"

# Which fakenvapi release to bundle. Tracked live rather than pinned, unlike
# the OptiScaler build: fakenvapi releases rarely, and the point of shipping
# it is that users get the current one without anyone editing a pin.
printf '==> resolving the fakenvapi release\n'
fakenvapi_env="$("$ROOT_DIR/scripts/resolve-fakenvapi.sh")"
eval "$fakenvapi_env"
printf '    %s (%s)\n' "$FAKENVAPI_TAG" "$FAKENVAPI_ASSET"

stage_fsr4_payload_sources "$ROOT_DIR" "$BUILD_DIR" proton-cachyos

: "${BC250_FSR4_PAYLOAD_BASE:=https://github.com/MastaG/linux-cachyos-bc250/releases/download/bc250-fsr4-payload}"

# makepkg wants every integrity array to cover every source. Upstream provides
# only b2sums, and we have SHA256 pins rather than BLAKE2 ones for the payload,
# so the upstream entries keep their b2sums and ours get a sha256sums array
# whose leading entries are SKIP. Every source still ends up verified by exactly
# one of the two. The upstream count has to come from bash rather than a regex:
# the wine-gecko line is a brace expansion and is two elements, not one.
upstream_sources="$(bash -c 'source "$1" >/dev/null 2>&1; printf "%s" "${#source[@]}"' _ "$BUILD_DIR/PKGBUILD")"
[[ "$upstream_sources" =~ ^[0-9]+$ ]] && (( upstream_sources > 0 )) || {
    printf 'ERROR: could not count the upstream source array (got %s)\n' "$upstream_sources" >&2
    exit 1
}
printf '    upstream source entries: %s\n' "$upstream_sources"

python3 - \
    "$BUILD_DIR/PKGBUILD" "$PKGREL" "$MARCH" "$MTUNE" "$upstream_sources" \
    "$OPTISCALER_ASSET" "$OPTISCALER_URL" "$OPTISCALER_SHA256" "$OPTISCALER_VERSION" \
    "$FAKENVAPI_ASSET" "$FAKENVAPI_URL" "$FAKENVAPI_SHA256" \
    "$BC250_FSR4_PAYLOAD_BASE" \
    "${FSR4_PAYLOAD_SHA256[SHA_PATCH]}" "${FSR4_PAYLOAD_SHA256[SHA_LAUNCH]}" \
    "${FSR4_PAYLOAD_SHA256[SHA_MENU]}" \
    "${FSR4_PAYLOAD_SHA256[SHA_PAYLOAD_BUILDER]}" "${FSR4_PAYLOAD_SHA256[SHA_PRESET]}" \
    "${FSR4_PAYLOAD_SHA256[SHA_SHIM]}" "$OPTISCALER_PROXY" "$OPTISCALER_RESERVE" <<'PY'
from pathlib import Path
import re
import sys

(path, pkgrel, march, mtune, upstream_n, opti_asset, opti_url, opti_sha,
 opti_version, fakenvapi_asset, fakenvapi_url, fakenvapi_sha, payload_base,
 sha_patch, sha_launch, sha_menu, sha_builder, sha_preset, sha_shim, proxy, reserve) = sys.argv[1:22]
upstream_n = int(upstream_n)

path = Path(path)
text = path.read_text(encoding="utf-8")


def sub(old, new, what):
    global text
    if text.count(old) != 1:
        raise SystemExit(
            f"ERROR: expected {what} exactly once in proton-cachyos-native PKGBUILD"
        )
    text = text.replace(old, new, 1)


sub("pkgname=proton-cachyos-native\n",
    "pkgname=proton-cachyos-native-bc250\n", "the pkgname assignment")

# The two lines that decide whether this coexists with the official package.
#
# Inherited as-is, replaces= makes pacman REMOVE proton-cachyos when this is
# installed, which is the exact opposite of the intent, and provides= would let
# it satisfy another package's dependency on Proton. Both are cleared. No
# conflicts= is added either: nothing here collides, since every installed path
# and the Steam-internal tool name are all ${pkgname}-derived.
sub("provides=('proton-cachyos' 'proton')\n", "provides=()\n", "the provides array")
sub("replaces=('proton-cachyos')\n", "replaces=()\n", "the replaces array")

# Upstream's own pkgrel stays in front, so an upstream rebuild still sorts
# newer; ours is appended. Any value, not a pinned one: CachyOS resets it to 1
# on every Proton release (20261005 did), which a fixed "pkgrel=3" match broke.
upstream_rel = re.findall(r"(?m)^pkgrel=([0-9]+)$", text)
if len(upstream_rel) != 1:
    raise SystemExit("ERROR: expected exactly one numeric pkgrel= line in proton-cachyos-native PKGBUILD")
sub(f"\npkgrel={upstream_rel[0]}\n", f"\npkgrel={upstream_rel[0]}.{pkgrel}\n", "the pkgrel line")

# Upstream targets a portable baseline. The BC-250 is a fixed Zen 2 part and
# this matches what the kernel and Mesa packages here are built with.
sub('    local march="nocona"\n    local mtune="core-avx2"\n',
    f'    local march="{march}"\n    local mtune="{mtune}"\n',
    "the march/mtune pair")

sub('-e "s|##DISPLAY_NAME##|proton-cachyos-${_srctag} (native)|" \\\n',
    '-e "s|##DISPLAY_NAME##|proton-cachyos-${_srctag} (native, BC-250)|" \\\n',
    "the display-name substitution")

# Teach protonfixes to read our pinned manifest. The Makefile globs
# patches/protonfixes/**.patch, sorts, and applies each with
# `patch -d $(PROTONFIXES_SRC) -Np1`, so dropping a later-sorting directory in
# is the whole integration -- no Makefile or configure change.
sub("    cd proton-cachyos\n",
    "    cd proton-cachyos\n"
    "\n"
    "    # BC-250: pinned FSR4 upscaler manifest, applied by the Makefile's own\n"
    "    # sorted patches/protonfixes glob after upstream's 0002-upscalers set.\n"
    "    install -Dm644 \"$srcdir/0001-pinned-upscaler-manifest.patch\" \\\n"
    "        patches/protonfixes/0003-bc250-fsr4/0001-pinned-upscaler-manifest.patch\n",
    "the `cd proton-cachyos` in prepare()")

# 11.0-20261204 builds two groups upstream's PKGBUILD does not fetch: steam-audio
# (its five submodules; built since this release, not disabled by configure.sh)
# and nvidia-libs/dxvk-nvapi (a new submodule). Without them the build stops at
# "src-steam-audio-flatbuffers does not appear to contain CMakeLists.txt" (run
# 50000156287), then at "src-nvlibs-nvapi ... contain a build file meson.build"
# (run 50012047411). Add each submodule under steam-audio/ or nvidia-libs/ that
# the tree's .gitmodules declares and _submodules does not already name: an
# upstream fix makes this a no-op, an older tag adds nothing it lacks.
sub("    git submodule update --init --filter=tree:0 --recursive ${_submodules[@]}\n",
    "    # BC-250: fetch the steam-audio and nvidia-libs submodules upstream's list leaves out.\n"
    "    local _bc250_sm\n"
    "    for _bc250_sm in $(git config -f .gitmodules --get-regexp '^submodule\\.(steam-audio|nvidia-libs)/.*\\.path$' | awk '{print $2}'); do\n"
    "        [[ \" ${_submodules[*]} \" == *\" $_bc250_sm \"* ]] || _submodules+=(\"$_bc250_sm\")\n"
    "    done\n"
    "    git submodule update --init --filter=tree:0 --recursive ${_submodules[@]}\n",
    "the submodule update in prepare()")

# Debian dropped unzip_6.0-29.debian.tar.xz from its pool when 6.0-29+deb13u1
# superseded it, so the protonfixes Makefile's download 404s and the build
# stops. umu-protonfixes upstream moved to 29+deb13u1; until CachyOS's tree
# picks that up, fetch the exact same files from snapshot.debian.org, which
# never deletes. Only while the pin is still 29: a bumped tree is left alone.
# After the submodule update, which is what brings protonfixes/ in.
sub("    for rustlib in gst-plugins-rs; do\n",
    "    # BC-250: Debian removed unzip_6.0-29.debian.tar.xz from its pool; take the\n"
    "    # identical file from snapshot.debian.org while protonfixes still pins it.\n"
    "    if grep -qx 'UNZIP_DEBIAN_REVISION := 29' protonfixes/Makefile; then\n"
    "        sed -i 's|^UNZIP_BASE_URL := https://deb.debian.org/debian/pool/main/u/unzip$|UNZIP_BASE_URL := https://snapshot.debian.org/archive/debian/20250311T215724Z/pool/main/u/unzip|' protonfixes/Makefile\n"
    "        grep -q '^UNZIP_BASE_URL := https://snapshot.debian.org/' protonfixes/Makefile || return 1\n"
    "    fi\n"
    "\n"
    "    # BC-250: wine-mono from WineHQ's own server first, GitHub's release download\n"
    "    # second, then test the archive is whole. GitHub alone answered 502 mid-build.\n"
    "    # Same file on both. The recipe in Makefile.in is edited, never the variable\n"
    "    # overridden on make's command line (libpcap re-runs $(MAKEFLAGS) in a shell).\n"
    "    mono_old='^[[:space:]]wget --no-use-server-timestamps -O \\$@ \\$(MONO_TARBALL_URL) || (rm \\$@; false)$'\n"
    "    if grep -q \"$mono_old\" Makefile.in; then\n"
    "        sed -i 's#'\"$mono_old\"'#\\t(wget --no-use-server-timestamps -O $@ https://dl.winehq.org/wine/wine-mono/$(WINEMONO_VER)/$(WINEMONO_TARBALL) || wget --no-use-server-timestamps -O $@ $(MONO_TARBALL_URL)) \\&\\& xz -t $@ || (rm $@; false)#' Makefile.in\n"
    "        grep -q 'dl.winehq.org/wine/wine-mono' Makefile.in || return 1\n"
    "    fi\n"
    "\n"
    "    # BC-250: vkd3d-proton skips the barrier behind a buffer ClearUAV (since its\n"
    "    # f7f9beb7): the check looks at image clears alone, the flush at both (issue #47,\n"
    "    # blue static in 3DMark Time Spy). Both copies, only while the source still has it.\n"
    "    vkd3d_old='return list->cmd.clear_uav.num_pending_image_clears != 0;'\n"
    "    vkd3d_new='return list->cmd.clear_uav.num_pending_image_clears != 0 || list->cmd.clear_uav.has_global_barrier;'\n"
    "    for vkd3d_h in vkd3d-proton/libs/vkd3d/vkd3d_private.h extras/vkd3d-low-latency/libs/vkd3d/vkd3d_private.h; do\n"
    "        [ -f \"$vkd3d_h\" ] || continue\n"
    "        if grep -qF \"$vkd3d_old\" \"$vkd3d_h\"; then\n"
    "            sed -i \"s#$vkd3d_old#$vkd3d_new#\" \"$vkd3d_h\"\n"
    "            grep -qF \"$vkd3d_new\" \"$vkd3d_h\" || return 1\n"
    "            echo \"==> ClearUAV barrier fix applied to $vkd3d_h\"\n"
    "        else\n"
    "            echo \"==> ClearUAV check changed upstream, left alone: $vkd3d_h\"\n"
    "        fi\n"
    "    done\n"
    "\n"
    "    for rustlib in gst-plugins-rs; do\n",
    "the rustlib loop at the end of prepare() (unzip URL)")

# Apply a private local build's own patches once the tree is whole.
sub("    for rustlib in gst-plugins-rs; do\n",
    "    # Local private builds only (scripts/build-proton-tarball.sh). Never set in\n"
    "    # CI, so the published package cannot pick up anything from here. The path\n"
    "    # points outside srcdir because these are the user's own files rather than\n"
    "    # a pinned source, which is also why it is gated instead of always on.\n"
    "    #\n"
    "    # Last in prepare() on purpose: wine, dxvk and vkd3d-proton are submodules,\n"
    "    # and before the update above none of their files exist. A patch against one\n"
    "    # of them then finds nothing to patch while its new-file hunks still apply,\n"
    "    # which is a half-patched tree that builds.\n"
    "    if [[ \"${BC250_LOCAL_PATCHES:-0}\" == 1 && -d \"${BC250_LOCAL_PATCHES_DIR:-/workspace/local-patches}/proton-cachyos-native\" ]]; then\n"
    "        for _local_patch in \"${BC250_LOCAL_PATCHES_DIR:-/workspace/local-patches}/proton-cachyos-native\"/*.patch; do\n"
    "            [[ -e \"$_local_patch\" ]] || continue\n"
    "            printf '==> applying local patch %s\\n' \"$(basename \"$_local_patch\")\"\n"
    "            patch --batch -Np1 -i \"$_local_patch\" || return 1\n"
    "        done\n"
    "    fi\n"
    "\n"
    "    for rustlib in gst-plugins-rs; do\n",
    "the rustlib loop at the end of prepare()")

# Local builds only (scripts/build-proton-tarball.sh --optiscaler-proxy): bake
# a non-default OptiScaler proxy name into this build. Omitted entirely when
# unset, so a CI-built package keeps build-fsr4-payload.py's own winmm.dll
# default byte-for-byte identical to before this existed.
proxy_line = f'        --proxy "{proxy}" \\\n' if proxy else ''
proxy_line += f'        --reserve "{reserve}" \\\n' if reserve else ''

# Lay the payload into dist/ so package()'s existing rsync carries it, and point
# Steam at our shim instead of Proton's own launcher.
sub('      "${srcdir}/compatibilitytool.vdf.template" > compatibilitytool.vdf\n}\n',
    '      "${srcdir}/compatibilitytool.vdf.template" > compatibilitytool.vdf\n'
    "\n"
    "    # BC-250 FSR4 payload. Written into dist/, which package() rsyncs whole.\n"
    '    python3 "${srcdir}/build-fsr4-payload.py" \\\n'
    f'        --optiscaler "${{srcdir}}/{opti_asset}" \\\n'
    f'        --optiscaler-version "{opti_version}" \\\n'
    '        --optipatcher "${srcdir}/OptiPatcher_v0.41.asi" \\\n'
    f'        --fakenvapi "${{srcdir}}/{fakenvapi_asset}" \\\n'
    '        --provider "${srcdir}/amdxcffx64_v4.1.1.xz" \\\n'
    '        --fsr4-bridge "${srcdir}/bc250-fsr4-dll-4.0.0-rc12.zip" \\\n'
    '            "https://github.com/daniel-h-0/bc250-fsr4-fork/releases/tag/v4.0.0-rc12" \\\n'
    '        --helixsr-ngx "${srcdir}/HelixSR-3.3.0-20261112-network.zip" \\\n'
    '            "https://github.com/lonewolf0622/HelixSR/releases/tag/v3.3.0" \\\n'
    '        --helixsr-full "${srcdir}/HelixSR-3.3.0-20261112-Scaler-2.3.0-core.zip" \\\n'
    '            "https://github.com/lonewolf0622/HelixSR/releases/tag/v3.3.0" \\\n'
    '        --freefg "${srcdir}/freefg-1.4.0.zip" \\\n'
    '            "https://github.com/daniel-h-0/freefg/releases/tag/v1.4.0" \\\n'
    '        --freefg-ini "${srcdir}/OptiScaler-bc250-4d0c0b9.ini" \\\n'
    '        --mfg-unlocker "${srcdir}/MFGUnlocker-v1.7.0.zip" \\\n'
    '            "${srcdir}/MFGUnlocker-LICENSE-v1.7.0.txt" \\\n'
    '            "https://github.com/dashdogy/MFG-Unlocker/releases/tag/v1.7.0" \\\n'
    '        --dlss "${srcdir}/nvngx_dlss.dll" \\\n'
    '        --licenses "${srcdir}" \\\n'
    '        --preset "${srcdir}/optiscaler-preset.json" \\\n'
    f'{proxy_line}'
    '        --manifest-rel "upscaler-manifest.json" \\\n'
    '        --proton-rel "proton" \\\n'
    "        --output . \\\n"
    "        --config bc250-fsr4-config.json || return 1\n"
    "\n"
    '    install -Dm755 "${srcdir}/proton-shim.sh" bc250-fsr4-proton\n'
    '    install -Dm644 "${srcdir}/bc250-fsr4-launch.py" bc250-fsr4-launch.py\n'
    '    install -Dm644 "${srcdir}/bc250-fsr4-menu.py" bc250-fsr4-menu.py\n'
    "\n"
    "    # Steam runs whatever toolmanifest.vdf names. Point it at the shim so the\n"
    "    # pinned payload is selected before Proton starts; upstream's launcher is\n"
    "    # left untouched at ./proton, which is what the shim goes on to run.\n"
    '    if ! grep -q \'"commandline" "/proton \' toolmanifest.vdf; then\n'
    "        printf 'ERROR: dist/toolmanifest.vdf no longer runs /proton\\n' >&2\n"
    "        cat toolmanifest.vdf >&2\n"
    "        return 1\n"
    "    fi\n"
    "    sed -i 's|\"commandline\" \"/proton |\"commandline\" \"/bc250-fsr4-proton |' \\\n"
    "        toolmanifest.vdf\n"
    "\n"
    "    # CachyOS 11.0-20261014 added \"unlisted\" to the native manifest, which keeps the\n"
    "    # tool out of Steam's compatibility dropdown. It has to be selectable.\n"
    "    sed -i '/\"unlisted\"/d' toolmanifest.vdf\n"
    "    if grep -q unlisted toolmanifest.vdf; then return 1; fi\n"
    "}\n",
    "the end of build()")

payload_sources = [
    (opti_asset, opti_url, opti_sha, True),
    ("OptiPatcher_v0.41.asi", f"{payload_base}/OptiPatcher_v0.41.asi",
     "fb12735bfcc0d47f534f2206d57ec34129dc3d22b6405a1c2ef86745ab48b2eb", False),
    ("amdxcffx64_v4.1.1.xz", f"{payload_base}/amdxcffx64_v4.1.1.xz",
     "5de9b6d9f5475a0f2622e4cbce88cde46c68929d9bd0bbc353c70056997bb771", True),
    # The BC-250 FSR4 fork's RC12 bridge (the build FreeFG pins): the upscaler of
    # "FreeFG + FSR4 RC12", and the Direct3D 11 / Vulkan one of "FreeFG + HLX
    # DLSS". Mirrored, so a deleted upstream release cannot change what a rebuild
    # produces; taken as the release archive for the notices it carries.
    ("bc250-fsr4-dll-4.0.0-rc12.zip", f"{payload_base}/bc250-fsr4-dll-4.0.0-rc12.zip",
     "646778a0d06c42bf3cdcc99f9396680f5cc4a33658b90c0889fd15751bfb800d", True),
    # HelixSR 3.3.0 (lonewolf0622): HLX FSR 4 (AMD's FSR 4 network on HelixSR's
    # pipeline, the default variant's upscaler) and HLX DLSS (HelixSR/helixsr.dll,
    # NVIDIA's DLSS Model E network). Mirrored after its own setup built the
    # network; per its author that remains NVIDIA's. HLX FSR 4 is built from AMD's
    # FSR SDK (MIT).
    ("HelixSR-3.3.0-20261112-network.zip", f"{payload_base}/HelixSR-3.3.0-20261112-network.zip",
     "4484a0990880e2f6607a0d06adee18af7ff30477b73d6d52824bb96543b5e7ab", True),
    # The Scaler 2.3.0 part of HelixSR 3.3.0 (lonewolf0622, GPL-3.0; the
    # HLX FSR 4 Full custom upscaler in it is built from AMD's FSR SDK, MIT): only
    # OptiScaler/custom/HLX FSR 4 Full/ffx/ (freefg-hlxfsr4full), AMD's FSR SDK
    # 2.4.0 upscaler it keeps as amd_fidelityfx_upscaler_dx12.amd.dll (beside HLX
    # FSR 4 in both HLX FSR 4 variants) and its FidelityFX licence are used. Mirrored.
    ("HelixSR-3.3.0-20261112-Scaler-2.3.0-core.zip", f"{payload_base}/HelixSR-3.3.0-20261112-Scaler-2.3.0-core.zip",
     "99fd7eaf07e1b23a6b38dba24453e28f0d957a1ee800a1f26c3d3b070f88338c", True),
    # FreeFG 1.4.0 (daniel-h-0): Intel XeSS frame generation with its own BC-250
    # shaders and a VRR pacing layer; every variant ships it. Mirrored release
    # zip; its OptiScaler build is GPL-3.0, and the matching
    # freefg-1.4.0-source.zip is mirrored beside it.
    ("freefg-1.4.0.zip", f"{payload_base}/freefg-1.4.0.zip",
     "6fa3a44d27acb331d21169549d9b0bbd5bf283a0f37ef169172d4cb65614ef35", True),
    # The OptiScaler.ini of FreeFG's OptiScaler build (fork tag bc250-4d0c0b9-r1),
    # pinned by commit: the variants ship this build and this ini.
    ("OptiScaler-bc250-4d0c0b9.ini",
     "https://raw.githubusercontent.com/daniel-h-0/OptiScaler/4d0c0b9798e07332a0a8a86a7dfa5b0388732957/OptiScaler.ini",
     "7c47167e814469dd887354191786f908c5b8d78de92d384b3e7e3814ac97ccc8", False),
    # MFG Unlocker 1.7.0 (dashdogy, MIT): loaded as an OptiScaler plugin, so
    # OptiScaler's XeFG menu offers 3x and 4x. Mirrored release zip; its license,
    # which the zip does not carry, pinned by the tag's commit.
    ("MFGUnlocker-v1.7.0.zip", f"{payload_base}/MFGUnlocker-v1.7.0.zip",
     "5bd19d03288e1ece1d0bb2030ac072b36758045028da192044dcaad73fd901dd", True),
    ("MFGUnlocker-LICENSE-v1.7.0.txt",
     "https://raw.githubusercontent.com/dashdogy/MFG-Unlocker/b97deee1ea58d9b3d8b318041c89d6f9d27eb959/LICENSE",
     "433da96087fd9b91afd44c6350ca92da53167c9636a0a71e428f71036d8c372f", False),
    # Tracked live, not pinned: resolve-fakenvapi.sh takes the newest release, so
    # a new upstream version changes this package's fingerprint and rebuilds it.
    (fakenvapi_asset, fakenvapi_url, fakenvapi_sha, True),
    ("nvngx_dlss.dll",
     "https://raw.githubusercontent.com/NVIDIA/DLSS/"
     "a291cc7d2cc642a51566f3dfd5376f635cd1b284/lib/Windows_x86_64/rel/nvngx_dlss.dll",
     "be6e434a94ca32499515eb62ca0e6c274526055d568d0426e4c652dcdfb6ee6e", False),
]
local_sources = [
    ("0001-pinned-upscaler-manifest.patch", sha_patch),
    ("bc250-fsr4-launch.py", sha_launch),
    ("bc250-fsr4-menu.py", sha_menu),
    ("build-fsr4-payload.py", sha_builder),
    ("optiscaler-preset.json", sha_preset),
    ("proton-shim.sh", sha_shim),
    ("FidelityFX-SDK-4.0.2.txt",
     "be05d8cd5489deff924dbe91e0c5b8c0ff034d43cd11749bf9a67a0c38252b7b"),
    ("NVIDIA-DLSS.txt",
     "21b5daec892b12bea692e66bc8fe45cf5902ccaf3a7b831e78050d8859881c37"),
]

added = [f'  "{name}::{url}"' for name, url, _, _ in payload_sources]
added += [f"  '{name}'" for name, _ in local_sources]
noextract = [f'  "{name}"' for name, _, _, skip in payload_sources if skip]
sums = [f"  '{sha}'" for _, _, sha, _ in payload_sources]
sums += [f"  '{sha}'" for _, sha in local_sources]
skips = "\n".join("  'SKIP'" for _ in range(upstream_n))

newline = "\n"
text += (
    "\n"
    "# --- BC-250 FSR4 ----------------------------------------------------------\n"
    "#\n"
    "# The archives are handed to build-fsr4-payload.py as-is, so makepkg must not\n"
    "# unpack them. Everything above keeps its upstream b2sum; these carry SHA256\n"
    "# pins instead, so the two arrays together cover every source exactly once.\n"
    f"source+=({newline}{newline.join(added)}{newline})\n"
    f"noextract+=({newline}{newline.join(noextract)}{newline})\n"
    f"b2sums+=({newline}{newline.join('  ' + chr(39) + 'SKIP' + chr(39) for _ in added)}{newline})\n"
    f"sha256sums=({newline}{skips}{newline}{newline.join(sums)}{newline})\n"
    f"depends+=('python-gobject' 'gtk4' 'sdl3')\n"
)

path.write_text(text, encoding="utf-8", newline="\n")
PY

cat > "$BUILD_DIR/bc250-proton-build.env" <<EOF_META
CACHYOS_MESA_COMMIT=${CACHYOS_MESA_COMMIT}
CACHYOS_PROTON_PKGBUILD_URL=${UPSTREAM_BASE}/PKGBUILD
PROTON_CACHYOS_NATIVE_PKGREL=${PKGREL}
PROTON_MARCH=${MARCH}
PROTON_MTUNE=${MTUNE}
OPTISCALER_VERSION=${OPTISCALER_VERSION}
OPTISCALER_TAG=${OPTISCALER_TAG}
FAKENVAPI_VERSION=${FAKENVAPI_VERSION}
FAKENVAPI_TAG=${FAKENVAPI_TAG}
EOF_META

printf '==> Prepared proton-cachyos-native-bc250 in %s\n' "$BUILD_DIR"
printf '    CachyOS PKGBUILDS commit: %s\n' "$CACHYOS_MESA_COMMIT"
printf '    CPU target:               -march=%s -mtune=%s\n' "$MARCH" "$MTUNE"
printf '    OptiScaler:               %s (%s)\n' "$OPTISCALER_VERSION" "$OPTISCALER_TAG"
printf '    pkgrel suffix:            %s\n' "$PKGREL"
