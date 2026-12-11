#!/usr/bin/env bash
# Undoes swap-winmap-amdgpu.sh: puts amdgpu.ko.zst.pre-<reason> back as the winmap kernel's amdgpu.ko.zst and the
# initramfs saved before the swap back into that kernel's Limine entry. Works from any running kernel (from the
# stock one too, if the winmap entry no longer boots); on the winmap kernel the old module is used from the next boot.
#
#   sudo ./rollback-winmap-amdgpu.sh [reason]      (the reason given to the swap; default "onejob3")
#
# What it changes: the module and depmod output of $KVER, /boot/<machine-id>/linux-cachyos-bc250-winmap/initramfs,
# the winmap entry's hash in /boot/limine.conf (backup limine.conf.pre-rollback-<reason>-<time>). On success it removes
# amdgpu.ko.zst.pre-<reason> (then identical to amdgpu.ko.zst) and /var/lib/bc250-winmap/pre-<reason>/.
set -euo pipefail

KVER=7.3.8-1.490-cachyos-bc250-winmap
NAME=linux-cachyos-bc250-winmap
COMMENT="Kernel version: $KVER (winmap test kernel, not from a package)"
MODDIR=/usr/lib/modules/$KVER
TARGET=$MODDIR/kernel/drivers/gpu/drm/amd/amdgpu/amdgpu.ko.zst
CONF=/boot/limine.conf
REASON=${1:-onejob3}

die() { printf 'rollback-winmap-amdgpu: %s\n' "$*" >&2; exit 1; }

[[ $REASON =~ ^[A-Za-z0-9_-]+$ ]] || die "reason must be letters, digits, - or _ (got '$REASON')"
BACKUP=$TARGET.pre-$REASON
SAVE=/var/lib/bc250-winmap/pre-$REASON

((EUID == 0)) || die "run as root: sudo $0 $*"
pgrep -x kyty_emulator >/dev/null && die "kyty_emulator is running; refusing to change the system during a game"
for t in limine-entry-tool depmod modinfo b2sum lsinitcpio awk cmp; do
	command -v "$t" >/dev/null || die "$t not found"
done
[[ -f $BACKUP ]] || die "$BACKUP not found: no swap with reason '$REASON' to undo"
[[ -f $SAVE/initramfs && -f $SAVE/vmlinuz ]] || die "$SAVE/{initramfs,vmlinuz} not found"
[[ -f $CONF ]] || die "$CONF not found"

tmp=$(mktemp -d /tmp/winmap-amdgpu.XXXXXX)
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

# modinfo takes a path ending in .ko.zst as a file and anything else (such as .ko.zst.pre-<reason>) as a module
# name ("Module alias ... not found"), so the backup is read through a copy with the right suffix.
cp -p "$BACKUP" "$tmp/backup.ko.zst"
old_src=$(modinfo -F srcversion "$tmp/backup.ko.zst")
cur_src=$(modinfo -F srcversion "$TARGET")
[[ -n $old_src && -n $cur_src ]] || die "could not read the srcversion of $BACKUP or $TARGET; nothing changed"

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

# The saved initramfs must carry the old module.
mkdir "$tmp/x"
(cd "$tmp/x" && lsinitcpio -x "$SAVE/initramfs" >/dev/null 2>&1) || true
in_img=$(find "$tmp/x" -name 'amdgpu.ko*' | head -n 1)
[[ -n $in_img && $(modinfo -F srcversion "$in_img") == "$old_src" ]] ||
	die "$SAVE/initramfs does not carry amdgpu srcversion $old_src; nothing changed"
cmp -s "$SAVE/vmlinuz" "$MODDIR/vmlinuz" || die "$SAVE/vmlinuz differs from $MODDIR/vmlinuz; nothing changed"

default_before=$(grep -m1 '^default_entry:' "$CONF" || true)
m=$(entry_field module_path:)
[[ -n $m ]] || die "no entry //$NAME in $CONF"
boot_initramfs=/boot${m#boot():} boot_initramfs=${boot_initramfs%%#*}
boot_dir=$(dirname "$boot_initramfs")
[[ -f $boot_initramfs && -f $boot_dir/vmlinuz ]] || die "entry files not found in $boot_dir"
stamp=$(date +%Y%m%d-%H%M%S)
CONF_BAK=$CONF.pre-rollback-$REASON-$stamp
cp -p "$CONF" "$CONF_BAK"
cp -p "$TARGET" "$tmp/current.ko.zst"
cp -p "$boot_initramfs" "$tmp/boot-initramfs"
cp -p "$boot_dir/vmlinuz" "$tmp/boot-vmlinuz"
echo "backup: $CONF_BAK"

# 1. The module.
cp -p "$BACKUP" "$TARGET.new"
mv -f "$TARGET.new" "$TARGET"
depmod -a "$KVER"
echo "module: $TARGET (srcversion $cur_src -> $old_src)"

# 2. The entry, with the initramfs saved before the swap.
add_entry "$SAVE/initramfs" || true
if ! entry_ok "$SAVE/initramfs"; then
	echo "entry not updated in place; removing and adding it"
	cp -p "$CONF_BAK" "$CONF"
	limine-entry-tool --remove-kernel "$NAME" --no-hooks || true
	add_entry "$SAVE/initramfs" || true
	if ! entry_ok "$SAVE/initramfs"; then
		install -D -m 700 "$tmp/boot-initramfs" "$boot_initramfs"
		install -D -m 700 "$tmp/boot-vmlinuz" "$boot_dir/vmlinuz"
		cp -p "$CONF_BAK" "$CONF"
		cp -p "$tmp/current.ko.zst" "$TARGET" && depmod -a "$KVER"
		die "could not update the entry; limine.conf, boot files and module put back as they were"
	fi
fi

# 3. The swap's backups are copies of what is installed now.
cmp -s "$BACKUP" "$TARGET" && rm -f "$BACKUP"
rm -rf "$SAVE"
rmdir --ignore-fail-on-non-empty /var/lib/bc250-winmap 2>/dev/null || true

echo
echo "rolled back: the winmap entry boots amdgpu srcversion $old_src$([[ $(uname -r) == "$KVER" ]] && echo ' from the next start')"
