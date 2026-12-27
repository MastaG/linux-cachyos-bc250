#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_DIR="${ROOT_DIR}/packages/bc250-atmos"
BUILD_DIR="${BC250_ATMOS_BUILD_DIR:-${ROOT_DIR}/build/bc250-atmos}"
OUT_DIR="${ROOT_DIR}/out/repo"

# No upstream source: this PKGBUILD is entirely our own and source= is local
# files sitting next to it. Work on a copy anyway so a failed build never
# leaves state in the tracked source dir -- same shape as
# build-linux-cachyos-bc250-meta-package.sh and build-bc250-dual-audio-package.sh.
rm -rf -- "$BUILD_DIR"
mkdir -p -- "$BUILD_DIR"
cp -- "$PKG_DIR"/* "$BUILD_DIR/"

# shellcheck disable=SC1091
source "${ROOT_DIR}/scripts/repo-package-helpers.sh"

cd -- "$BUILD_DIR"
makepkg --syncdeps --noconfirm --cleanbuild --clean --skippgpcheck
makepkg --printsrcinfo > .SRCINFO

shopt -s nullglob
packages=("$BUILD_DIR"/*.pkg.tar.zst)
(( ${#packages[@]} == 1 )) || {
    printf 'ERROR: expected exactly one bc250-atmos package; found %d\n' "${#packages[@]}" >&2
    exit 1
}

mkdir -p -- "$OUT_DIR"
remove_pkgbase_from_repo "$OUT_DIR" bc250-atmos
cp -- "${packages[@]}" "$OUT_DIR/"
normalize_repo_package_filenames "$OUT_DIR"

cp -- "$BUILD_DIR/PKGBUILD" "$OUT_DIR/bc250-atmos-PKGBUILD"
cp -- "$BUILD_DIR/.SRCINFO" "$OUT_DIR/bc250-atmos.SRCINFO"

srcinfo_value() {
    local key="$1"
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
    ' "$BUILD_DIR/.SRCINFO"
}

bc250_atmos_pkgbase="$(srcinfo_value pkgbase)"
bc250_atmos_pkgver="$(srcinfo_value pkgver)"
bc250_atmos_pkgrel="$(srcinfo_value pkgrel)"

[[ "$bc250_atmos_pkgbase" == bc250-atmos && -n "$bc250_atmos_pkgver" && -n "$bc250_atmos_pkgrel" ]] || {
    printf 'ERROR: invalid bc250-atmos .SRCINFO metadata\n' >&2
    sed -n '1,100p' "$BUILD_DIR/.SRCINFO" >&2
    exit 1
}

cat > "$OUT_DIR/bc250-atmos-info.env" <<EOF_INFO
BC250_ATMOS_FINGERPRINT=${BC250_ATMOS_FINGERPRINT:-unknown}
BC250_ATMOS_PKGVER=${bc250_atmos_pkgver}
BC250_ATMOS_PKGREL=${bc250_atmos_pkgrel}
EOF_INFO

printf '==> bc250-atmos staged in %s\n' "$OUT_DIR"
printf '    Version: %s-%s\n' "$bc250_atmos_pkgver" "$bc250_atmos_pkgrel"
