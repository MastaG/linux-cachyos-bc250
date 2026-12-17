#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_ROOT="${GAMESCOPE_BUILD_DIR:-${ROOT_DIR}/build/gamescope}"
OUT_DIR="${ROOT_DIR}/out/repo"

# Temporary: CachyOS's own gamescope and lib32-gamescope PKGBUILDs, unchanged
# (packages/*/UPSTREAM says from which commit), built while CachyOS's binary
# repositories still lag behind its PKGBUILD repository. lib32-gamescope
# depends on gamescope=<same version>, so the gamescope built here is installed
# in this build container first: the version lib32-gamescope is built against
# is then exactly the one published next to it.
#
# Both builds work on copies so a failed build never leaves state in the
# tracked source dirs.

# shellcheck disable=SC1091
source "${ROOT_DIR}/scripts/repo-package-helpers.sh"

srcinfo_value() {
    local file="$1" key="$2"
    awk -F '=' -v key="$key" '
        {
            lhs = $1
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", lhs)
            if (lhs == key) {
                value = substr($0, index($0, "=") + 1)
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
                print value
                exit
            }
        }
    ' "$file"
}

export MAKEFLAGS="${MAKEFLAGS:--j$(nproc)}"
rm -rf -- "$BUILD_ROOT"
mkdir -p -- "$OUT_DIR"

declare -A built_ver
for pkgbase in gamescope lib32-gamescope; do
    dir="$BUILD_ROOT/$pkgbase"
    mkdir -p -- "$dir"
    cp -- "$ROOT_DIR/packages/$pkgbase/PKGBUILD" "$dir/"
    cd -- "$dir"
    if [[ "$pkgbase" == gamescope ]]; then
        # The one change to CachyOS's PKGBUILD, made on the copy: the wlroots
        # bundled with 3.17.1 builds with -Werror, and libinput 1.33 added
        # LIBINPUT_SWITCH_CAMERA_LENS_COVER, which its switch_type_from_libinput()
        # does not list (-Werror=switch). That function returns false for any
        # type it does not know (the switch is ignored), so only the warning is
        # new. Arch's 3.17.1-1 was built before libinput 1.33.
        [[ "$(grep -c -- '^    -Dpipewire=enabled$' PKGBUILD)" == 1 ]] || {
            printf 'ERROR: the gamescope PKGBUILD has no single "    -Dpipewire=enabled" line to extend\n' >&2
            exit 1
        }
        sed -i 's/^    -Dpipewire=enabled$/    -Dpipewire=enabled \\\n    -Dwlroots:werror=false/' PKGBUILD
    fi
    printf '==> Building %s from CachyOS'"'"'s PKGBUILD\n' "$pkgbase"
    makepkg --syncdeps --noconfirm --cleanbuild --clean --skippgpcheck
    makepkg --printsrcinfo > .SRCINFO

    # makepkg's default options=(debug) also makes <pkgbase>-debug; not published.
    rm -f -- "$dir/$pkgbase"-debug-*.pkg.tar.zst
    shopt -s nullglob
    packages=("$dir"/*.pkg.tar.zst)
    shopt -u nullglob
    (( ${#packages[@]} == 1 )) || {
        printf 'ERROR: expected exactly one %s package; found %d\n' "$pkgbase" "${#packages[@]}" >&2
        exit 1
    }

    ver="$(srcinfo_value .SRCINFO pkgver)-$(srcinfo_value .SRCINFO pkgrel)"
    [[ "$(srcinfo_value .SRCINFO pkgbase)" == "$pkgbase" && "$ver" != "-" ]] || {
        printf 'ERROR: invalid %s .SRCINFO metadata\n' "$pkgbase" >&2
        sed -n '1,60p' .SRCINFO >&2
        exit 1
    }
    built_ver[$pkgbase]="$ver"

    if [[ "$pkgbase" == gamescope ]]; then
        # lib32-gamescope's depends=(gamescope=<pkgver>) must resolve to this build.
        sudo pacman -U --noconfirm "${packages[0]}"
    fi

    remove_pkgbase_from_repo "$OUT_DIR" "$pkgbase"
    cp -- "${packages[@]}" "$OUT_DIR/"
    cp -- PKGBUILD "$OUT_DIR/$pkgbase-PKGBUILD"
    cp -- .SRCINFO "$OUT_DIR/$pkgbase.SRCINFO"
done
normalize_repo_package_filenames "$OUT_DIR"

[[ "${built_ver[gamescope]%-*}" == "${built_ver[lib32-gamescope]%-*}" ]] || {
    printf 'ERROR: gamescope %s and lib32-gamescope %s differ in version\n' \
        "${built_ver[gamescope]}" "${built_ver[lib32-gamescope]}" >&2
    exit 1
}

cat > "$OUT_DIR/gamescope-info.env" <<EOF_INFO
GAMESCOPE_FINGERPRINT=${GAMESCOPE_FINGERPRINT:-unknown}
GAMESCOPE_VERSION=${built_ver[gamescope]}
LIB32_GAMESCOPE_VERSION=${built_ver[lib32-gamescope]}
EOF_INFO

printf '==> gamescope staged in %s\n' "$OUT_DIR"
printf '    gamescope:       %s\n' "${built_ver[gamescope]}"
printf '    lib32-gamescope: %s\n' "${built_ver[lib32-gamescope]}"
