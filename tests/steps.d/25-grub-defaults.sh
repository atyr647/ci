#!/bin/sh
# GRUB's defaults (srcpkgs/ribbon-base/files/ribbon-grub, sourced by /etc/default/grub when GRUB is the boot loader):
# entry 0 is the newest kernel, as GRUB sorts them by version; the older kernel kits follow. Nothing moves one kernel
# to the top (GRUB_TOP_LEVEL put Ribbon's ahead of Void's of the same version, and there are no Void kernels now). The
# file reads /boot, so it is sourced in a sandbox whose /boot is made here. Skips without bwrap.
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v bwrap >/dev/null 2>&1 || { echo "  skip GRUB's defaults (no bwrap)"; exit 0; }
bwrap --ro-bind / / --dev /dev true 2>/dev/null || { echo "  skip GRUB's defaults (bubblewrap cannot make a sandbox here)"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
G=$PWD/srcpkgs/ribbon-base/files/ribbon-grub
vars() { bwrap --ro-bind / / --dev /dev --bind "$T/boot" /boot sh -c '. "$1"; echo "${GRUB_TOP_LEVEL:-}|$GRUB_DEFAULT|$GRUB_DISTRIBUTOR"' vars "$G"; }
mkdir -p "$T/boot"
for v in 6.18.63-ribbon_1 6.18.64-ribbon_1 6.18.64-ribbon_2 6.18.70_1; do : > "$T/boot/vmlinuz-$v"; done
[ "$(vars)" = "|0|Ribbon OS" ] && ok "entry 0, GRUB's newest, is the default; no kernel is moved to the top (GRUB_TOP_LEVEL)" ||
	bad "GRUB_TOP_LEVEL|GRUB_DEFAULT|GRUB_DISTRIBUTOR: '$(vars)'"
grep -q -e '[Vv]oid' -e '-ribbon_' "$G" && bad "ribbon-grub still sorts by whose kernel it is" || ok "ribbon-grub names no one's kernels"
exit $fail
