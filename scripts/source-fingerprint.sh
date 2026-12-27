#!/usr/bin/env bash
set -Eeuo pipefail

# Fingerprints must not depend on the machine computing them. Glob expansion and
# sort order follow LC_COLLATE, and the temporary directory below mixes cases
# (PKGBUILD vs config, cpu-tune, ...), so a runner using C collation hashes those
# files in a different order than one using a UTF-8 locale and produces a
# different fingerprint for identical sources. That made every component look
# changed whenever a job moved between the two self-hosted runners.
export LC_ALL=C

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
COMPONENT="${1:?component is required}"
NCT6687D_COMMIT="${NCT6687D_COMMIT:-}"
BC250_VRM_COMMIT="${BC250_VRM_COMMIT:-}"
BC250_MEMORY_COMMIT="${BC250_MEMORY_COMMIT:-}"
CACHYOS_MESA_COMMIT="${CACHYOS_MESA_COMMIT:-}"
MESA_GIT_COMMIT="${MESA_GIT_COMMIT:-}"
Q36_COMMIT="${Q36_COMMIT:-}"
PROTONGE_TAG="${PROTONGE_TAG:-}"
FAKENVAPI_TAG="${FAKENVAPI_TAG:-}"

case "$COMPONENT" in
    kernel-stable)
        CACHYOS_SOURCE_VARIANT=linux-cachyos
        EXPECTED_PKGBASE=linux-cachyos-bc250
        PATCH_SET=linux-cachyos
        ;;
    kernel-rc)
        CACHYOS_SOURCE_VARIANT=linux-cachyos-rc
        EXPECTED_PKGBASE=linux-cachyos-rc-bc250
        PATCH_SET=linux-cachyos-rc
        ;;
    kernel-bore)
        CACHYOS_SOURCE_VARIANT=linux-cachyos-bore
        EXPECTED_PKGBASE=linux-cachyos-bore-bc250
        PATCH_SET=linux-cachyos
        ;;
    mesa|lib32-mesa|mesa-git) ;;
    bc250-dual-audio) ;;
    bc250-cec) ;;
    bc250-paccache-cleanup) ;;
    bc250-fixes) ;;
    bc250-ch7218-fw) ;;
    bc250-atmos) ;;
    bc250-vcn-fw) ;;
    bc250-pytorch) ;;
    q36-git) ;;
    gamescope) ;;
    linux-cachyos-bc250-meta) ;;
    protonge-latest-bc250) ;;
    proton-cachyos-native-bc250) ;;
    proton-cachyos-slr-bc250) ;;
    *)
        printf 'ERROR: unsupported fingerprint component: %s\n' "$COMPONENT" >&2
        exit 1
        ;;
esac

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Hash file contents plus the bare file name. Plain `sha256sum "$@"` would put
# the absolute path in its output, which makes the fingerprint depend on where
# the checkout happens to live. Self-hosted runners use different work
# directories, so that made every component look changed whenever a job moved
# between machines, forcing a full rebuild of all three kernels and all of Mesa.
# Basenames are unique within each call site here, so renames still count.
hash_files() {
    local f
    for f in "$@"; do
        printf '%s  %s\n' "$(sha256sum < "$f" | awk '{print $1}')" "$(basename -- "$f")"
    done
}

case "$COMPONENT" in
    kernel-*)
        if [[ -z "$NCT6687D_COMMIT" ]]; then
            NCT6687D_COMMIT="$("$ROOT_DIR/scripts/resolve-nct6687d.sh")"
        fi
        [[ "$NCT6687D_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
            printf 'ERROR: invalid NCT6687D_COMMIT: %s\n' "$NCT6687D_COMMIT" >&2
            exit 1
        }

        patch_dir="$ROOT_DIR/patches/$PATCH_SET"
        [[ -d "$patch_dir" ]] || {
            printf 'ERROR: missing patch set: %s\n' "$patch_dir" >&2
            exit 1
        }

        base="https://raw.githubusercontent.com/CachyOS/linux-cachyos/master/${CACHYOS_SOURCE_VARIANT}"
        curl -fsSL --retry 5 --retry-all-errors -o "$TMP/PKGBUILD" "$base/PKGBUILD"
        curl -fsSL --retry 5 --retry-all-errors -o "$TMP/config" "$base/config"
        curl -fsSL --retry 5 --retry-all-errors -o "$TMP/nct6687.c" \
            "https://raw.githubusercontent.com/Fred78290/nct6687d/${NCT6687D_COMMIT}/nct6687.c"
        # The BC-250 VRM and GDDR6 hwmon drivers: hashed by content, like
        # nct6687.c, so a new upstream commit rebuilds the kernels only when a
        # driver source actually changed.
        # shellcheck disable=SC1091
        source "$ROOT_DIR/scripts/bc250-sensor-drivers.sh"
        bc250_sensor_drivers_resolve
        bc250_sensor_drivers_fetch "$TMP"
        printf '%s\n' "$CACHYOS_SOURCE_VARIANT" > "$TMP/source-variant"
        printf '%s\n' "$EXPECTED_PKGBASE" > "$TMP/pkgbase"
        printf '%s\n' "$PATCH_SET" > "$TMP/patch-set"
        printf '%s\n' 'generic_v3' > "$TMP/processor-opt"
        printf '%s\n' 'znver2' > "$TMP/cpu-tune"
        {
            (cd "$TMP" && sha256sum *)
            hash_files "$patch_dir"/*.patch
            hash_files "$ROOT_DIR/scripts/prepare-pkgbuild.sh" \
                "$ROOT_DIR/scripts/build-package.sh" \
                "$ROOT_DIR/scripts/resolve-nct6687d.sh" \
                "$ROOT_DIR/scripts/resolve-bc250-sensor-drivers.sh" \
                "$ROOT_DIR/scripts/bc250-sensor-drivers.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    bc250-dual-audio)
        # Unlike the other components, this PKGBUILD has no upstream PKGBUILD to
        # fetch: it is our own, and source= is already pinned to an immutable git
        # tag. Our own packaging files fully determine the build, so hash those.
        pkg_dir="$ROOT_DIR/packages/bc250-dual-audio"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        {
            hash_files "$pkg_dir/PKGBUILD" "$pkg_dir/bc250-dual-audio.install"
            hash_files "$ROOT_DIR/scripts/build-bc250-dual-audio-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    bc250-cec)
        # Same shape as bc250-dual-audio, except the source files live right
        # here rather than in a separate repo -- small enough that a dedicated
        # repo would be pure overhead. Hash everything that determines the build.
        pkg_dir="$ROOT_DIR/packages/bc250-cec"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        {
            hash_files "$pkg_dir/PKGBUILD" "$pkg_dir/bc250-cec-daemon.sh" \
                "$pkg_dir/bc250-cec.service" "$pkg_dir/bc250-cec.install" \
                "$pkg_dir/bc250-cec.conf" "$pkg_dir/bc250-cec-keymap.sh" \
                "$pkg_dir/71-bc250-cec-keys.rules"
            hash_files "$ROOT_DIR/scripts/build-bc250-cec-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    bc250-paccache-cleanup)
        # One pacman hook and its PKGBUILD, both our own and sitting in the
        # package directory; hash them and the build script.
        pkg_dir="$ROOT_DIR/packages/bc250-paccache-cleanup"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        {
            hash_files "$pkg_dir/PKGBUILD" "$pkg_dir/bc250-paccache-cleanup.hook"
            hash_files "$ROOT_DIR/scripts/build-bc250-paccache-cleanup-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    bc250-fixes)
        # A pacman hook, the script it runs and the PKGBUILD, all our own and
        # sitting in the package directory; hash them and the build script.
        pkg_dir="$ROOT_DIR/packages/bc250-fixes"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        {
            hash_files "$pkg_dir/PKGBUILD" "$pkg_dir/bc250-fixes.hook" "$pkg_dir/bc250-fixes.sh" \
                "$pkg_dir/bc250-fixes.tmpfiles" "$pkg_dir/bc250-fixes.install" "$pkg_dir/bc250-ksoftirqd-rt.service" "$pkg_dir/bc250-fixes.sysctl"
            hash_files "$ROOT_DIR/scripts/build-bc250-fixes-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    bc250-ch7218-fw)
        # Our wrapper, UGREEN's updater and the three images, all sitting in
        # the package directory: hash every file in it, so a changed image or
        # a changed updater rebuilds the package.
        pkg_dir="$ROOT_DIR/packages/bc250-ch7218-fw"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        {
            hash_files "$pkg_dir/PKGBUILD" "$pkg_dir/bc250-ch7218-fw.install" \
                "$pkg_dir/bc250-ch7218-flash" "$pkg_dir/ch7218_fwu" "$pkg_dir/README.md" \
                "$pkg_dir"/firmware/*
            hash_files "$ROOT_DIR/scripts/build-bc250-ch7218-fw-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    bc250-atmos)
        # Everything is ours and sits in the package directory.
        pkg_dir="$ROOT_DIR/packages/bc250-atmos"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        {
            hash_files "$pkg_dir"/*
            hash_files "$ROOT_DIR/scripts/build-bc250-atmos-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    bc250-vcn-fw)
        # The firmware, its licence and our PKGBUILD/README: hash every file in
        # the package directory, so a changed blob rebuilds the package.
        pkg_dir="$ROOT_DIR/packages/bc250-vcn-fw"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        {
            hash_files "$pkg_dir"/*
            hash_files "$ROOT_DIR/scripts/build-bc250-vcn-fw-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    gamescope)
        # CachyOS's gamescope and lib32-gamescope PKGBUILDs (temporary copies,
        # see packages/gamescope/UPSTREAM) and the script that builds both.
        for pkg_dir in "$ROOT_DIR/packages/gamescope" "$ROOT_DIR/packages/lib32-gamescope"; do
            [[ -d "$pkg_dir" ]] || {
                printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
                exit 1
            }
        done
        {
            hash_files "$ROOT_DIR/packages/gamescope"/* "$ROOT_DIR/packages/lib32-gamescope"/*
            hash_files "$ROOT_DIR/scripts/build-gamescope-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    q36-git)
        # Our PKGBUILD and shader patch, the scripts that build them, and the
        # upstream main commit: a new commit in Ninnix/q36 rebuilds the package.
        pkg_dir="$ROOT_DIR/packages/q36-git"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        if [[ -z "$Q36_COMMIT" ]]; then
            Q36_COMMIT="$("$ROOT_DIR/scripts/resolve-q36.sh")"
        fi
        [[ "$Q36_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
            printf 'ERROR: invalid Q36_COMMIT: %s\n' "$Q36_COMMIT" >&2
            exit 1
        }
        printf '%s\n' "$Q36_COMMIT" > "$TMP/q36-commit"
        {
            hash_files "$pkg_dir"/*
            hash_files "$TMP/q36-commit" \
                "$ROOT_DIR/scripts/build-q36-git-package.sh" \
                "$ROOT_DIR/scripts/resolve-q36.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    bc250-pytorch)
        # Our PKGBUILD, which pins the standalone Python and every wheel by
        # checksum, and the files next to it. Deliberately not rocm/: a new
        # wheel build only matters once rocm/update-pkgbuild.sh writes it into
        # the PKGBUILD. No system Python or ROCm version takes part, so their
        # updates never rebuild this package.
        pkg_dir="$ROOT_DIR/packages/bc250-pytorch"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        {
            hash_files "$pkg_dir"/*
            hash_files "$ROOT_DIR/scripts/build-bc250-pytorch-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    protonge-latest-bc250)
        # Two things decide what this package contains: which GE-Proton release
        # it repacks, and the FSR4 payload we lay over it.
        #
        # The OptiScaler build is pinned by FALLBACK_TAG inside
        # select-optiscaler.py, so hashing that script is what makes bumping the
        # pin trigger exactly one rebuild. Deliberately NOT resolved live here:
        # OptiScaler-nightly publishes most days, and tracking it would rebuild a
        # ~700 MB package daily for a payload nobody asked to move. See
        # scripts/build-protonge-latest-bc250-package.sh for that reasoning and
        # for BC250_FSR4_TRACK_OPTISCALER, which opts into the live check.
        if [[ -z "$PROTONGE_TAG" ]]; then
            PROTONGE_TAG="$(
                "$ROOT_DIR/scripts/resolve-protonge.sh" |
                    awk -F= '$1 == "PROTONGE_TAG" { print $2; exit }'
            )"
        fi
        [[ "$PROTONGE_TAG" =~ ^GE-Proton[0-9]+-[0-9]+$ ]] || {
            printf 'ERROR: invalid PROTONGE_TAG: %s\n' "$PROTONGE_TAG" >&2
            exit 1
        }

        pkg_dir="$ROOT_DIR/packages/protonge-latest-bc250"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        # shellcheck disable=SC1091
        source "$ROOT_DIR/scripts/fsr4-payload-sources.sh"

        printf '%s\n' "$PROTONGE_TAG" > "$TMP/ge-tag"
        # fakenvapi is tracked live, not pinned: a new upstream release has to
        # change this fingerprint, or the package would keep shipping whatever
        # version it was last built with. It releases rarely, so this costs one
        # rebuild per actual release rather than the daily churn that made the
        # OptiScaler build a pin.
        if [[ -z "$FAKENVAPI_TAG" ]]; then
            FAKENVAPI_TAG="$(
                "$ROOT_DIR/scripts/resolve-fakenvapi.sh" |
                    awk -F= '$1 == "FAKENVAPI_TAG" { print $2; exit }'
            )"
        fi
        [[ "$FAKENVAPI_TAG" =~ ^v[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || {
            printf 'ERROR: invalid FAKENVAPI_TAG: %s\n' "$FAKENVAPI_TAG" >&2
            exit 1
        }
        printf '%s\n' "$FAKENVAPI_TAG" > "$TMP/fakenvapi-tag"
        {
            (cd "$TMP" && sha256sum *)
            mapfile -t payload_sources < <(fsr4_payload_source_paths "$ROOT_DIR" ge-proton)
            hash_files "${payload_sources[@]}"
            hash_files "$pkg_dir/PKGBUILD.in" "$pkg_dir/ntsync.conf"
            hash_files "$ROOT_DIR/scripts/build-protonge-latest-bc250-package.sh" \
                "$ROOT_DIR/scripts/resolve-protonge.sh" \
                "$ROOT_DIR/scripts/resolve-fakenvapi.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    proton-cachyos-native-bc250)
        # Same repository as the Mesa PKGBUILDs, so the same commit pin, and the
        # same reasoning as protonge-latest-bc250 for the OptiScaler build: it is
        # pinned by FALLBACK_TAG in select-optiscaler.py rather than resolved
        # live, so this rebuilds only when something actually changed. That
        # matters more here -- this one compiles Proton and Wine from source.
        if [[ -z "$CACHYOS_MESA_COMMIT" ]]; then
            CACHYOS_MESA_COMMIT="$("$ROOT_DIR/scripts/resolve-cachyos-mesa.sh")"
        fi
        [[ "$CACHYOS_MESA_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
            printf 'ERROR: invalid CACHYOS_MESA_COMMIT: %s\n' "$CACHYOS_MESA_COMMIT" >&2
            exit 1
        }
        # shellcheck disable=SC1091
        source "$ROOT_DIR/scripts/fsr4-payload-sources.sh"

        base="https://raw.githubusercontent.com/CachyOS/CachyOS-PKGBUILDS/${CACHYOS_MESA_COMMIT}/proton-cachyos-native"
        for file in PKGBUILD compatibilitytool.vdf.template ntsync.conf proton-cachyos-native.install; do
            curl -fsSL --retry 5 --retry-all-errors -o "$TMP/$file" "$base/$file"
        done
        printf '%s\n' 'x86-64-v3' > "$TMP/march"
        printf '%s\n' 'znver2' > "$TMP/mtune"

        # Same reasoning as protonge-latest-bc250: fakenvapi is tracked live, so
        # a new upstream release has to move this fingerprint. It matters more
        # here, because this package compiles Proton and Wine from source.
        if [[ -z "$FAKENVAPI_TAG" ]]; then
            FAKENVAPI_TAG="$(
                "$ROOT_DIR/scripts/resolve-fakenvapi.sh" |
                    awk -F= '$1 == "FAKENVAPI_TAG" { print $2; exit }'
            )"
        fi
        [[ "$FAKENVAPI_TAG" =~ ^v[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || {
            printf 'ERROR: invalid FAKENVAPI_TAG: %s\n' "$FAKENVAPI_TAG" >&2
            exit 1
        }
        printf '%s\n' "$FAKENVAPI_TAG" > "$TMP/fakenvapi-tag"
        {
            (cd "$TMP" && sha256sum *)
            mapfile -t payload_sources < <(fsr4_payload_source_paths "$ROOT_DIR" proton-cachyos)
            hash_files "${payload_sources[@]}"
            hash_files "$ROOT_DIR/scripts/prepare-proton-cachyos-native-pkgbuild.sh" \
                "$ROOT_DIR/scripts/build-proton-cachyos-native-bc250-package.sh" \
                "$ROOT_DIR/scripts/resolve-cachyos-mesa.sh" \
                "$ROOT_DIR/scripts/resolve-fakenvapi.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    proton-cachyos-slr-bc250)
        # The Steam Linux Runtime sibling of proton-cachyos-native-bc250: same
        # fork, same commit pin, same payload, different build environment. It
        # rebuilds when any of that moves.
        #
        # The tag comes from CachyOS's own proton-cachyos-slr PKGBUILD rather
        # than from a pin here, so their release and this package cannot drift.
        # build-proton-runtime-dist.sh is hashed too: it decides the toolchain,
        # the tuning and the container this tree is compiled in, so a change
        # there is a different binary even from an identical source tag.
        if [[ -z "$CACHYOS_MESA_COMMIT" ]]; then
            CACHYOS_MESA_COMMIT="$("$ROOT_DIR/scripts/resolve-cachyos-mesa.sh")"
        fi
        [[ "$CACHYOS_MESA_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
            printf 'ERROR: invalid CACHYOS_MESA_COMMIT: %s\n' "$CACHYOS_MESA_COMMIT" >&2
            exit 1
        }
        # shellcheck disable=SC1091
        source "$ROOT_DIR/scripts/fsr4-payload-sources.sh"

        slr_env="$("$ROOT_DIR/scripts/resolve-proton-cachyos-slr.sh")"
        eval "$slr_env"
        printf '%s\n' "$SLR_TAG" > "$TMP/slr-tag"
        printf '%s\n' 'x86-64-v3' > "$TMP/march"
        printf '%s\n' 'znver2' > "$TMP/mtune"

        if [[ -z "$FAKENVAPI_TAG" ]]; then
            FAKENVAPI_TAG="$(
                "$ROOT_DIR/scripts/resolve-fakenvapi.sh" |
                    awk -F= '$1 == "FAKENVAPI_TAG" { print $2; exit }'
            )"
        fi
        [[ "$FAKENVAPI_TAG" =~ ^v[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || {
            printf 'ERROR: invalid FAKENVAPI_TAG: %s\n' "$FAKENVAPI_TAG" >&2
            exit 1
        }
        printf '%s\n' "$FAKENVAPI_TAG" > "$TMP/fakenvapi-tag"
        {
            (cd "$TMP" && sha256sum *)
            mapfile -t payload_sources < <(fsr4_payload_source_paths "$ROOT_DIR" proton-cachyos)
            hash_files "${payload_sources[@]}"
            hash_files "$ROOT_DIR/packages/proton-cachyos-slr-bc250/PKGBUILD.in" \
                "$ROOT_DIR/packages/proton-cachyos-slr-bc250/ntsync.conf" \
                "$ROOT_DIR/scripts/build-proton-cachyos-slr-bc250-package.sh" \
                "$ROOT_DIR/scripts/build-proton-runtime-dist.sh" \
                "$ROOT_DIR/scripts/resolve-proton-cachyos-slr.sh" \
                "$ROOT_DIR/scripts/resolve-cachyos-mesa.sh" \
                "$ROOT_DIR/scripts/resolve-fakenvapi.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    linux-cachyos-bc250-meta)
        # Pure metapackage: no upstream source, nothing but our own PKGBUILD
        # decides what gets built. Its depends= array is the only thing that
        # ever needs to change, so hashing the PKGBUILD is exact.
        pkg_dir="$ROOT_DIR/packages/linux-cachyos-bc250-meta"
        [[ -d "$pkg_dir" ]] || {
            printf 'ERROR: missing package directory: %s\n' "$pkg_dir" >&2
            exit 1
        }
        {
            hash_files "$pkg_dir/PKGBUILD"
            hash_files "$ROOT_DIR/scripts/build-linux-cachyos-bc250-meta-package.sh" \
                "$ROOT_DIR/scripts/repo-package-helpers.sh"
            # The retired-package list is hashed here and nowhere else: a
            # retirement needs some fingerprint to change so the run reaches
            # the database builders, and this is the cheapest package to
            # rebuild. See scripts/retired-packages.sh.
            hash_files "$ROOT_DIR/scripts/retired-packages.sh"
        } | sha256sum | awk '{print $1}'
        ;;

    mesa|lib32-mesa|mesa-git)
        if [[ -z "$CACHYOS_MESA_COMMIT" ]]; then
            CACHYOS_MESA_COMMIT="$("$ROOT_DIR/scripts/resolve-cachyos-mesa.sh")"
        fi
        [[ "$CACHYOS_MESA_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
            printf 'ERROR: invalid CACHYOS_MESA_COMMIT: %s\n' "$CACHYOS_MESA_COMMIT" >&2
            exit 1
        }
        printf '%s\n' 'x86-64-v3' > "$TMP/march"
        printf '%s\n' 'znver2' > "$TMP/mtune"

        if [[ "$COMPONENT" == mesa ]]; then
            base="https://raw.githubusercontent.com/CachyOS/CachyOS-PKGBUILDS/${CACHYOS_MESA_COMMIT}/mesa/mesa"
            curl -fsSL --retry 5 --retry-all-errors -o "$TMP/PKGBUILD" "$base/PKGBUILD"
            "$ROOT_DIR"/scripts/fetch-pkgbuild-local-sources.sh "$TMP" "$base" >&2
            {
                (cd "$TMP" && sha256sum *)
                hash_files "$ROOT_DIR"/patches/mesa/*.patch
                # The prefetcher verifies -- and can correct -- the tarball sum,
                # and can stop the build, so its content is an input to this
                # component just like the PKGBUILD preparation is.
                hash_files "$ROOT_DIR"/scripts/resolve-cachyos-mesa.sh \
                    "$ROOT_DIR"/scripts/prepare-mesa-pkgbuild.sh \
                    "$ROOT_DIR"/scripts/fetch-pkgbuild-local-sources.sh \
                    "$ROOT_DIR"/scripts/fetch-mesa-tarball.sh \
                    "$ROOT_DIR"/scripts/check-mesa-source-sums.py \
                    "$ROOT_DIR"/scripts/pin-llvm-depends.py \
                    "$ROOT_DIR"/scripts/build-mesa-package.sh \
                    "$ROOT_DIR"/scripts/mesa-rebuild-reason.txt \
                    "$ROOT_DIR"/scripts/check-fsr4-driver.py \
                    "$ROOT_DIR"/scripts/repo-package-helpers.sh
            } | sha256sum | awk '{print $1}'

        elif [[ "$COMPONENT" == lib32-mesa ]]; then
            base="https://raw.githubusercontent.com/CachyOS/CachyOS-PKGBUILDS/${CACHYOS_MESA_COMMIT}/mesa/lib32-mesa"
            curl -fsSL --retry 5 --retry-all-errors -o "$TMP/PKGBUILD" "$base/PKGBUILD"
            "$ROOT_DIR"/scripts/fetch-pkgbuild-local-sources.sh "$TMP" "$base" >&2
            {
                (cd "$TMP" && sha256sum *)
                hash_files "$ROOT_DIR"/patches/mesa/*.patch
                # Same reason as the 64-bit branch above.
                hash_files "$ROOT_DIR"/scripts/resolve-cachyos-mesa.sh \
                    "$ROOT_DIR"/scripts/prepare-lib32-mesa-pkgbuild.sh \
                    "$ROOT_DIR"/scripts/fetch-pkgbuild-local-sources.sh \
                    "$ROOT_DIR"/scripts/fetch-mesa-tarball.sh \
                    "$ROOT_DIR"/scripts/check-mesa-source-sums.py \
                    "$ROOT_DIR"/scripts/pin-llvm-depends.py \
                    "$ROOT_DIR"/scripts/build-lib32-mesa-package.sh \
                    "$ROOT_DIR"/scripts/mesa-rebuild-reason.txt \
                    "$ROOT_DIR"/scripts/check-fsr4-driver.py \
                    "$ROOT_DIR"/scripts/repo-package-helpers.sh
            } | sha256sum | awk '{print $1}'

        else
            if [[ -z "$MESA_GIT_COMMIT" ]]; then
                MESA_GIT_COMMIT="$("$ROOT_DIR/scripts/resolve-mesa-git.sh")"
            fi
            [[ "$MESA_GIT_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
                printf 'ERROR: invalid MESA_GIT_COMMIT: %s\n' "$MESA_GIT_COMMIT" >&2
                exit 1
            }
            base="https://raw.githubusercontent.com/CachyOS/CachyOS-PKGBUILDS/${CACHYOS_MESA_COMMIT}/mesa/mesa-git"
            for file in PKGBUILD customization.cfg LICENSE llvm32.native; do
                curl -fsSL --retry 5 --retry-all-errors -o "$TMP/$file" "$base/$file"
            done
            printf '%s\n' "$MESA_GIT_COMMIT" > "$TMP/mesa-git-commit"
            {
                (cd "$TMP" && sha256sum *)
                hash_files "$ROOT_DIR"/patches/mesa-git/*.patch
                hash_files "$ROOT_DIR"/scripts/resolve-cachyos-mesa.sh \
                    "$ROOT_DIR"/scripts/resolve-mesa-git.sh \
                    "$ROOT_DIR"/scripts/prepare-mesa-git-pkgbuild.sh \
                    "$ROOT_DIR"/scripts/pin-llvm-depends.py \
                    "$ROOT_DIR"/scripts/build-mesa-git-package.sh \
                    "$ROOT_DIR"/scripts/mesa-rebuild-reason.txt \
                    "$ROOT_DIR"/scripts/check-fsr4-driver.py \
                    "$ROOT_DIR"/scripts/repo-package-helpers.sh
            } | sha256sum | awk '{print $1}'
        fi
        ;;
esac
