#!/bin/bash
# encoder.sh [setup] : runs the encoder (sound on stdin, stream on stdout) in the Proton that ships with the system.
# No network, no sound server, no access to the user's files; writes only to its own folder.
set -e
HERE=$(cd "$(dirname "$0")" && pwd); D=${XDG_DATA_HOME:-$HOME/.local/share}/bc250-atmos; C=/usr/share/steam/compatibilitytools.d
for n in DolbyMatEnc.dll DolbyMatEngine.dll; do [ -s "$D/$n" ] || { echo "$n is missing: run: bc250-atmos setup" >&2; exit 1; }; done
for p in proton-cachyos-native-bc250 proton-cachyos-slr-bc250 protonge-latest-bc250; do [ -x "$C/$p/files/bin/wine" ] && { P=$C/$p/files; break; }; done
[ -n "$P" ] || { echo "no Proton found in $C" >&2; exit 1; }
STAMP="$P $(stat -c %Y "$P/share/default_pfx/system.reg")"
if [ "$(cat "$D/wine/.for" 2>/dev/null)" != "$STAMP" ]; then # new, or Proton was updated
	rm -rf "$D/wine"; bash "$HERE/make-prefix.sh" "$P" "$D/wine"; NEW=1
fi
mkdir -p "$D/wine/drive_c/atmos"; cp -u "$D"/DolbyMat{Enc,Engine}.dll "$HERE/matpipe-atmos.exe" "$HERE/helper/windows.devices.display.core.dll" "$D/wine/drive_c/atmos/"
run() { bwrap --ro-bind /usr /usr --symlink usr/lib /lib --symlink usr/lib /lib64 --symlink usr/bin /bin --symlink usr/bin /sbin --ro-bind /etc /etc --proc /proc --dev /dev \
 --tmpfs /tmp --tmpfs "/run/user/$(id -u)" --bind "$D/wine" /wine --setenv HOME /tmp --setenv WINEPREFIX /wine --setenv WINEDEBUG -all --setenv XDG_RUNTIME_DIR "/run/user/$(id -u)" \
 --unsetenv DISPLAY --unsetenv WAYLAND_DISPLAY --unshare-net --unshare-pid --unshare-ipc --die-with-parent --new-session --chdir /wine/drive_c/atmos "$P/bin/wine" matpipe-atmos.exe 0x1FFE 12; }
# The first start sets the Wine folder up and must not be cut short: done here once, with nothing to encode.
if [ -n "$NEW" ]; then run </dev/null >/dev/null 2>&1; echo "$STAMP" > "$D/wine/.for"; fi
[ "$1" = setup ] || run
