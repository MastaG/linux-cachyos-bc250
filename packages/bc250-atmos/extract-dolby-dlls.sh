#!/bin/bash
# extract-dolby-dlls.sh - pull the two Dolby MAT DLLs (x64) out of a downloaded
# Dolby Access .msixbundle from the Microsoft Store, and verify them with SHA256.
# Runs on CachyOS (or any Linux with sha256sum + a zip reader).
#
# Usage:
#   ./extract-dolby-dlls.sh                          (looks for the bundle in ~/Downloads)
#   ./extract-dolby-dlls.sh -b /path/to/file.Msixbundle
#   ./extract-dolby-dlls.sh -o /output/dir
#
# Where to get the bundle (free, official Microsoft Store CDN):
#   1. Go to https://store.rg-adguard.net/
#   2. In the box, enter:
#        https://apps.microsoft.com/detail/9n0866fs04w8
#      and click the checkmark.
#   3. In the results, find and click the link named:
#        DolbyLaboratories.DolbyAccess_3.27.14800.0_neutral_~_rz1tebttyb220.msixbundle
#      (a "neutral" bundle - it contains the x64 package; other versions like
#       3.27.12251.0 may only carry ARM64, so prefer one with "x64" inside)
#   4. The browser may warn about the download - keep it.
#
# Requirements: bash, sha256sum, and one zip reader: unzip, bsdtar, or python3
# (whichever is present - CachyOS usually has bsdtar or python3; install unzip
#  with `sudo pacman -S unzip` if you prefer it).

set -e

BUNDLE=""
OUTDIR=""

while [ $# -gt 0 ]; do
    case "$1" in
        -b|--bundle) BUNDLE="$2"; shift 2 ;;
        -o|--outdir) OUTDIR="$2"; shift 2 ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "Unknown argument: $1"; exit 1 ;;
    esac
done

# Known-good reference values (Dolby Access 3.27.14800.0 x64):
KNOWN_BUNDLE_HASH="EAD6ECF7D44F8DADD641F5CA57CE20840137DB37A56DF910B2203F41232D3546"
ENC_HASH="963697FB61EE302699B294B1B6CB59AB42E5EAE3A555F6674ED54FC3A3CFACEA"
ENG_HASH="09DD48B672360B009995808C0F8994D61FB029EF66F57E1F934D2BEFCDD7E2E8"
ENG_HASH_14810="342CBC58A19AFA2B5B58CEF408EF91DCC06C68829520286ACABB7178EDA7F569"

command -v sha256sum >/dev/null || { echo "ERROR: sha256sum not found"; exit 1; }

# Pick a zip reader: unzip, then bsdtar, then python3.
if command -v unzip >/dev/null 2>&1; then
    zip_list() { unzip -Z1 "$1"; }
    zip_get()  { unzip -p "$1" "$2"; }
elif command -v bsdtar >/dev/null 2>&1; then
    zip_list() { bsdtar -tf "$1"; }
    zip_get()  { bsdtar -xOf "$1" "$2"; }
elif command -v python3 >/dev/null 2>&1; then
    zip_list() { python3 -c 'import sys,zipfile; [print(n) for n in zipfile.ZipFile(sys.argv[1]).namelist()]' "$1"; }
    zip_get()  { python3 -c 'import sys,zipfile; sys.stdout.buffer.write(zipfile.ZipFile(sys.argv[1]).read(sys.argv[2]))' "$1" "$2"; }
else
    echo "ERROR: no zip reader found. Install one of: unzip, bsdtar (libarchive), python3" >&2
    exit 1
fi

# --- locate the bundle --------------------------------------------------------
if [ -z "$BUNDLE" ]; then
    for c in "$HOME"/Downloads/DolbyLaboratories.DolbyAccess_*_neutral_~_rz1tebttyb220.[Mm]six[Bb]undle \
             "$HOME"/Downloads/DolbyLaboratories.DolbyAccess_*_neutral_~_rz1tebttyb220.MsixBundle; do
        [ -f "$c" ] && BUNDLE="$c" && break
    done
fi
if [ -z "$BUNDLE" ] || [ ! -f "$BUNDLE" ]; then
    cat >&2 <<EOF
ERROR: bundle not found. Pass it explicitly:
  ./extract-dolby-dlls.sh -b "/path/to/DolbyLaboratories.DolbyAccess_..._neutral_~_rz1tebttyb220.Msixbundle"

(See the header comments for how to download it from store.rg-adguard.net.)
EOF
    exit 1
fi
echo "Bundle: $BUNDLE"

# --- verify the bundle itself (optional, known-good copy) ---------------------
BUNDLE_HASH=$(sha256sum "$BUNDLE" | cut -d' ' -f1 | tr 'a-f' 'A-F')
if [ "$BUNDLE_HASH" = "$KNOWN_BUNDLE_HASH" ]; then
    echo "Bundle SHA256 matches the known-good 3.27.14800.0 neutral bundle."
else
    echo "NOTE: bundle SHA256 ${BUNDLE_HASH:0:16}... differs from the known-good 3.27.14800.0 copy."
    echo "      Other versions exist. What counts is the check of the two files below."
fi

# --- find the x64 package inside the bundle -----------------------------------
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

X64=$(zip_list "$BUNDLE" | grep -E '_x64\.msix$' | head -1)
if [ -z "$X64" ]; then
    echo "ERROR: no x64 .msix package inside the bundle. It may be an ARM64-only bundle -" >&2
    echo "       get one whose name says 'x64' or check the manifest." >&2
    exit 1
fi
echo "Found x64 package: $X64"
zip_get "$BUNDLE" "$X64" > "$TMP/pkg.msix"

# --- extract the two DLLs ------------------------------------------------------
[ -z "$OUTDIR" ] && OUTDIR="$(pwd)/dolby-mat-dlls"
mkdir -p "$OUTDIR"

ENTRIES=$(zip_list "$TMP/pkg.msix" | grep -E '^DLLs/x64/DolbyMat(Enc|Engine)\.dll$')
if [ -z "$ENTRIES" ]; then
    echo "ERROR: no DolbyMat DLLs found in the x64 package." >&2
    exit 1
fi

ALL_OK=1
for e in $ENTRIES; do
    name=$(basename "$e")
    zip_get "$TMP/pkg.msix" "$e" > "$OUTDIR/$name"
    size=$(stat -c%s "$OUTDIR/$name")
    sha=$(sha256sum "$OUTDIR/$name" | cut -d' ' -f1 | tr 'a-f' 'A-F')
    case "$name" in
        DolbyMatEnc.dll)    want="$ENC_HASH" ;;
        DolbyMatEngine.dll) want="$ENG_HASH" ;;
    esac
    # 3.27.14810.0 has a newer engine; same output in our test
    [ "$name" = DolbyMatEngine.dll ] && [ "$sha" = "$ENG_HASH_14810" ] && want="$sha"
    if [ "$sha" = "$want" ]; then
        printf '%-20s %10s bytes  SHA256 OK (%s...)\n' "$name" "$size" "${sha:0:16}"
    else
        printf '%-20s %10s bytes  SHA256 MISMATCH (got %s..., expected %s...)\n' "$name" "$size" "${sha:0:16}" "${want:0:16}"
        ALL_OK=0
    fi
done

echo ""
echo "Extracted to: $OUTDIR"
if [ "$ALL_OK" = "1" ]; then
    echo "Both files verified."
else
    echo "At least one file is not a version we know. Don't use it unless you trust where it came from."
    exit 2
fi
