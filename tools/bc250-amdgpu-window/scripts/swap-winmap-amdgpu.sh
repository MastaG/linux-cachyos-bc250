#!/usr/bin/env bash
# Replaces amdgpu.ko.zst of the BC-250 test kernel 7.3.8-1.490-cachyos-bc250-winmap with the one next to this
# script, and rebuilds that kernel's initramfs and Limine entry (amdgpu is in the initramfs for early KMS).
# The stock kernels, their modules, initramfs and entries are not touched.
#
# Run on the box, booted into the winmap kernel, from the unpacked directory:
#   sudo ./swap-winmap-amdgpu.sh [reason]        (reason: default "onejob3"; letters, digits, - and _)
# The new module is used from the next boot of the winmap entry. Undo: sudo ./rollback-winmap-amdgpu.sh [reason]
#
# What it changes:
#   /usr/lib/modules/$KVER/kernel/drivers/gpu/drm/amd/amdgpu/amdgpu.ko.zst            replaced
#   /usr/lib/modules/$KVER/kernel/drivers/gpu/drm/amd/amdgpu/amdgpu.ko.zst.pre-<reason> the old one (depmod ignores it)
#   /usr/lib/modules/$KVER/modules.*                                                    depmod output
#   /boot/<machine-id>/linux-cachyos-bc250-winmap/initramfs                             rebuilt
#   /boot/limine.conf                       the winmap entry's initramfs hash; backup limine.conf.pre-<reason>-<time>
#   /var/lib/bc250-winmap/pre-<reason>/                                                 copies of the old initramfs
#                                                                                       and vmlinuz from /boot
# The module is not signed with the key this kernel was built with (that key was not kept): the kernel loads it
# (signatures not enforced, lockdown off) and logs "module verification failed ... tainting kernel" (taint E).
set -euo pipefail

KVER=7.3.8-1.490-cachyos-bc250-winmap
NAME=linux-cachyos-bc250-winmap
COMMENT="Kernel version: $KVER (winmap test kernel, not from a package)"
MODDIR=/usr/lib/modules/$KVER
TARGET=$MODDIR/kernel/drivers/gpu/drm/amd/amdgpu/amdgpu.ko.zst
CONF=/boot/limine.conf
HERE=$(cd "$(dirname "$0")" && pwd)
REASON=${1:-onejob3}

die() { printf 'swap-winmap-amdgpu: %s\n' "$*" >&2; exit 1; }

[[ $REASON =~ ^[A-Za-z0-9_-]+$ ]] || die "reason must be letters, digits, - or _ (got '$REASON')"
BACKUP=$TARGET.pre-$REASON
SAVE=/var/lib/bc250-winmap/pre-$REASON

((EUID == 0)) || die "run as root: sudo $0 $*"
pgrep -x kyty_emulator >/dev/null && die "kyty_emulator is running; refusing to change the system during a game"
[[ $(uname -r) == "$KVER" ]] || die "running $(uname -r), not $KVER: boot the winmap entry first"
for t in mkinitcpio limine-entry-tool depmod modinfo sha256sum b2sum lsinitcpio awk; do
	command -v "$t" >/dev/null || die "$t not found"
done
[[ -f $TARGET ]] || die "$TARGET not found"
[[ -e $BACKUP ]] && die "$BACKUP exists: a swap with reason '$REASON' is in place; roll it back or pick another reason"
[[ -e $SAVE ]] && die "$SAVE exists: pick another reason or remove it"
[[ -f $CONF ]] || die "$CONF not found"

cd "$HERE"
sha256sum --quiet -c SHA256SUMS || die "checksum mismatch in $HERE"
new=$HERE/amdgpu.ko.zst
[[ $(modinfo -F vermagic "$new") == "$(modinfo -F vermagic "$TARGET")" ]] ||
	die "vermagic differs: new '$(modinfo -F vermagic "$new")', installed '$(modinfo -F vermagic "$TARGET")'"
new_src=$(modinfo -F srcversion "$new")
old_src=$(modinfo -F srcversion "$TARGET")
[[ $new_src != "$old_src" ]] || die "the new module has the installed one's srcversion ($old_src): nothing to swap"

# The entry's files, from its lines in limine.conf: "path: boot():/<dir>/vmlinuz#<b2sum>" and "module_path: ...".
entry_field() {
	awk -v n="//$NAME" -v k="$1" '
		$1 == n { e = 1; next }
		e && $1 ~ /^\/\// { exit }
		e && $1 == k { print $2; exit }' "$CONF"
}
entry_ok() { # $1: the initramfs that must be in the entry
	local p m pf mf
	[[ $(grep -c "^ *//$NAME\$" "$CONF") == 1 ]] || return 1
	[[ $(grep -m1 '^default_entry:' "$CONF" || true) == "$default_before" ]] || return 1
	p=$(entry_field path:) m=$(entry_field module_path:)
	[[ $p == *'#'* && $m == *'#'* ]] || return 1
	pf=/boot${p#boot():} pf=${pf%%#*} mf=/boot${m#boot():} mf=${mf%%#*}
	[[ $(b2sum "$pf" | cut -d' ' -f1) == "${p##*#}" ]] || return 1
	[[ $(b2sum "$mf" | cut -d' ' -f1) == "${m##*#}" ]] || return 1
	cmp -s "$mf" "$1" && cmp -s "$pf" "$MODDIR/vmlinuz"
}
add_entry() {
	limine-entry-tool --add-kernel "$NAME" "$MODDIR/vmlinuz" "$1" --comment "$COMMENT" --no-hooks
}

default_before=$(grep -m1 '^default_entry:' "$CONF" || true)
m=$(entry_field module_path:)
[[ -n $m ]] || die "no entry //$NAME in $CONF"
boot_initramfs=/boot${m#boot():} boot_initramfs=${boot_initramfs%%#*}
boot_dir=$(dirname "$boot_initramfs")
[[ -f $boot_initramfs && -f $boot_dir/vmlinuz ]] || die "entry files not found in $boot_dir"
entry_ok "$boot_initramfs" || die "the entry does not match its files now; not touching it"
avail_kib=$(df --output=avail -k /boot | tail -n 1)
((avail_kib > 200 * 1024)) || die "less than 200 MiB free on /boot"

stamp=$(date +%Y%m%d-%H%M%S)
CONF_BAK=$CONF.pre-$REASON-$stamp
cp -p "$CONF" "$CONF_BAK"
install -d -m 700 "$SAVE"
cp -p "$boot_initramfs" "$SAVE/initramfs"
cp -p "$boot_dir/vmlinuz" "$SAVE/vmlinuz"
echo "backups: $CONF_BAK, $SAVE/{initramfs,vmlinuz}"

tmp=$(mktemp -d /tmp/winmap-amdgpu.XXXXXX)
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

restore_boot() {
	install -D -m 700 "$SAVE/initramfs" "$boot_initramfs"
	install -D -m 700 "$SAVE/vmlinuz" "$boot_dir/vmlinuz"
	cp -p "$CONF_BAK" "$CONF"
}

# 1. The module: the old one stays next to it as .pre-<reason>.
cp -p "$TARGET" "$BACKUP"
install -m 644 "$new" "$TARGET.new"
mv -f "$TARGET.new" "$TARGET"
depmod -a "$KVER"
echo "module: $TARGET (srcversion $old_src -> $new_src), old one in $BACKUP"

# 2. The initramfs, as the install script built it; check that it carries the new amdgpu.
/usr/bin/mkinitcpio --kernel "$KVER" --no-cmdline --generate "$tmp/initramfs"
mkdir "$tmp/x"
(cd "$tmp/x" && lsinitcpio -x "$tmp/initramfs" >/dev/null 2>&1) || true
in_img=$(find "$tmp/x" -name 'amdgpu.ko*' | head -n 1)
if [[ -z $in_img || $(modinfo -F srcversion "$in_img") != "$new_src" ]]; then
	cp -p "$BACKUP" "$TARGET" && rm -f "$BACKUP" && depmod -a "$KVER"
	die "the new initramfs does not carry the new amdgpu (found '${in_img:-none}'); module restored, boot files not changed"
fi
echo "initramfs: amdgpu srcversion $new_src included"

# 3. The entry: limine-entry-tool copies the files and writes their BLAKE2 hashes. If adding over the existing
#    entry does not leave exactly one entry with matching hashes, remove it and add it again.
add_entry "$tmp/initramfs" || true
if ! entry_ok "$tmp/initramfs"; then
	echo "entry not updated in place; removing and adding it"
	cp -p "$CONF_BAK" "$CONF"
	limine-entry-tool --remove-kernel "$NAME" --no-hooks || true
	add_entry "$tmp/initramfs" || true
	if ! entry_ok "$tmp/initramfs"; then
		restore_boot
		cp -p "$BACKUP" "$TARGET" && rm -f "$BACKUP" && depmod -a "$KVER"
		die "could not update the entry; limine.conf, boot files and module restored"
	fi
fi

echo
echo "done: the winmap entry boots amdgpu srcversion $new_src from the next start; default stays: ${default_before#default_entry: }"
echo "after the reboot: uname -r; cat /sys/module/amdgpu/srcversion; cat /sys/module/amdgpu/parameters/bc250_winmap_onejob"
echo "undo: sudo $HERE/rollback-winmap-amdgpu.sh $REASON"
