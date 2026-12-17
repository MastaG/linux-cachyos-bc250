#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_DIR="${ROOT_DIR}/packages/q36-git"
BUILD_DIR="${Q36_BUILD_DIR:-${ROOT_DIR}/build/q36-git}"
OUT_DIR="${ROOT_DIR}/out/repo"

# Our own PKGBUILD around the upstream main branch of Ninnix/q36. The commit is
# resolved once per run (scripts/resolve-q36.sh) and written into the copy of
# the PKGBUILD built here, so the fingerprint, the build and the published
# PKGBUILD all name the same source. Work on a copy so a failed build never
# leaves state in the tracked source dir.
Q36_COMMIT="${Q36_COMMIT:-}"
if [[ -z "$Q36_COMMIT" ]]; then
    Q36_COMMIT="$("$ROOT_DIR/scripts/resolve-q36.sh")"
fi
[[ "$Q36_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
    printf 'ERROR: invalid Q36_COMMIT: %s\n' "$Q36_COMMIT" >&2
    exit 1
}

rm -rf -- "$BUILD_DIR"
mkdir -p -- "$BUILD_DIR"
# makepkg resolves local sources by file name, so everything goes in flat.
cp -- "$PKG_DIR"/* "$BUILD_DIR/"

[[ "$(grep -c '^_commit=main$' "$BUILD_DIR/PKGBUILD")" == 1 ]] || {
    printf 'ERROR: the q36-git PKGBUILD has no single "_commit=main" line to pin\n' >&2
    exit 1
}
sed -i "s/^_commit=main\$/_commit=${Q36_COMMIT}/" "$BUILD_DIR/PKGBUILD"

# shellcheck disable=SC1091
source "${ROOT_DIR}/scripts/repo-package-helpers.sh"

cd -- "$BUILD_DIR"
printf '==> Building q36-git from Ninnix/q36 commit %s\n' "$Q36_COMMIT"
makepkg --syncdeps --noconfirm --cleanbuild --clean --skippgpcheck
# makepkg wrote the pkgver() result back into the PKGBUILD.
makepkg --printsrcinfo > .SRCINFO

shopt -s nullglob
packages=("$BUILD_DIR"/*.pkg.tar.zst)
(( ${#packages[@]} == 1 )) || {
    printf 'ERROR: expected exactly one q36-git package; found %d\n' "${#packages[@]}" >&2
    exit 1
}

mkdir -p -- "$OUT_DIR"
remove_pkgbase_from_repo "$OUT_DIR" q36-git
cp -- "${packages[@]}" "$OUT_DIR/"
normalize_repo_package_filenames "$OUT_DIR"

cp -- "$BUILD_DIR/PKGBUILD" "$OUT_DIR/q36-git-PKGBUILD"
cp -- "$BUILD_DIR/.SRCINFO" "$OUT_DIR/q36-git.SRCINFO"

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

q36_pkgbase="$(srcinfo_value pkgbase)"
q36_pkgver="$(srcinfo_value pkgver)"
q36_pkgrel="$(srcinfo_value pkgrel)"

[[ "$q36_pkgbase" == q36-git && -n "$q36_pkgver" && "$q36_pkgver" != 0 && -n "$q36_pkgrel" ]] || {
    printf 'ERROR: invalid q36-git .SRCINFO metadata\n' >&2
    sed -n '1,100p' "$BUILD_DIR/.SRCINFO" >&2
    exit 1
}

cat > "$OUT_DIR/q36-git-info.env" <<EOF_INFO
Q36_FINGERPRINT=${Q36_FINGERPRINT:-unknown}
Q36_COMMIT=${Q36_COMMIT}
Q36_PKGVER=${q36_pkgver}
Q36_PKGREL=${q36_pkgrel}
EOF_INFO

printf '==> q36-git staged in %s\n' "$OUT_DIR"
printf '    Version: %s-%s\n' "$q36_pkgver" "$q36_pkgrel"
printf '    Commit:  %s\n' "$Q36_COMMIT"
