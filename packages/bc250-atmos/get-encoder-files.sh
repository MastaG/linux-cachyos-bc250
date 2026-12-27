#!/bin/bash
# Helps you get your own copies of DolbyMatEnc.dll and DolbyMatEngine.dll.
# Opens the page that lists the Dolby Access package, waits for your download
# (or takes the copied link), takes out the two files and checks them.
#
#   ./get-encoder-files.sh [-o OUTPUT_DIR] [--no-browser]
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
OUT="${XDG_DATA_HOME:-$HOME/.local/share}/bc250-atmos"
STORE='https://apps.microsoft.com/detail/9n0866fs04w8'
SITE='https://store.rg-adguard.net/'
NAME='DolbyLaboratories.DolbyAccess_3.27.14800.0_neutral_~_rz1tebttyb220.msixbundle'
BROWSER_OPEN=1
while [ $# -gt 0 ]; do
    case "$1" in
        -o) [ $# -ge 2 ] || { echo "-o needs a folder"; exit 1; }; OUT="$2"; shift 2 ;;
        --no-browser) BROWSER_OPEN=0; shift ;;
        *) sed -n '2,6p' "$0"; exit 1 ;;
    esac
done
DL=$(xdg-user-dir DOWNLOAD 2>/dev/null); DL="${DL%/}"
# without a setting, xdg-user-dir answers with the home folder
{ [ -d "$DL" ] && [ "$DL" != "${HOME%/}" ]; } || DL="$HOME/Downloads"
TMP=$(mktemp -d "${XDG_CACHE_HOME:-$HOME}/.bc250-atmos.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT

find_package() {   # a finished download: not empty, no partial file, size not growing
    local f a
    for f in "$DL"/DolbyLaboratories.DolbyAccess_*_neutral_*.[Mm]six[Bb]undle; do
        [ -s "$f" ] || continue
        compgen -G "$DL/DolbyLaboratories*.part" >/dev/null && continue
        a=$(stat -c%s "$f"); sleep 2
        [ "$a" = "$(stat -c%s "$f" 2>/dev/null)" ] && { PKG="$f"; return 0; }
    done
    return 1
}

PKG=""
if ! find_package; then
    cat <<T
1. On the page that opens, paste this address and click the check mark:
     $STORE
2. Scroll to the bottom of the list. In the "File" column on the left, click
   the last Dolby Access link:
     $NAME
   Not the .BlockMap file right above it, and not the ads
   ("Click Here to Continue" is an ad).
3. Firefox blocks it at first: "File not downloaded: Potential security risk."
   Click that message in the download list (arrow at the top right), then
   "Allow download". The blue button, "Remove file", is the wrong one.
   This script checks the files afterwards.

If that doesn't work: right-click the file, copy the link, paste it here
and press Enter.

Page: $SITE   (not run by Microsoft)
Waiting for the download in $DL, or for a link. Ctrl+C stops.
T
    [ "$BROWSER_OPEN" = 1 ] && command -v xdg-open >/dev/null && (xdg-open "$SITE" >/dev/null 2>&1 &)
    while [ -z "$PKG" ]; do
        url=""
        if read -r -t 3 url; then :; elif [ $? -le 128 ]; then sleep 3; fi
        if [ -n "$url" ]; then
            if [[ "$url" =~ ^https?://([a-z0-9-]+\.)+microsoft\.com/ ]]; then
                echo "Downloading from Microsoft..."
                if curl -fL --progress-bar -o "$TMP/package.msixbundle" -- "$url"; then
                    PKG="$TMP/package.msixbundle"
                else
                    echo "That didn't work. The links expire: reload the page and copy a new one."
                fi
            else
                echo "That is not a download link from microsoft.com. Copy the link of the file itself."
            fi
        else
            find_package
        fi
    done
fi
bash "$HERE/extract-dolby-dlls.sh" -b "$PKG" -o "$TMP/files" || { echo "Nothing was installed."; exit 1; }
for n in DolbyMatEnc.dll DolbyMatEngine.dll; do
    [ -s "$TMP/files/$n" ] || { echo "$n is missing in the package. Nothing was installed."; exit 1; }
done
mkdir -p "$OUT" && cp "$TMP/files/"DolbyMat{Enc,Engine}.dll "$OUT/" || exit 1
echo "Done. The two files are in $OUT"
