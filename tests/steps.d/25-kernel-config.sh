#!/bin/sh
# Ribbon's kernel configuration (build/kernel/config, merged and checked by srcpkgs/ribbon-kernel/files/kconfig.sh, both
# linked into recipes/kernel): what can be checked without building the kernel.
#   the base is the pinned file; the fragments lint; merged, every fragment line is in place and check passes; on the
#   base unchanged, check names what Ribbon changes (deflate erofs, sched_ext, xz modules, the trims); a setting
#   olddefconfig drops fails check, a "not set" option that is gone holds; lint refuses an unknown option, two values
#   and a malformed line; the trims keep VM storage and laptop Wi-Fi.
# word splitting of the file lists (paths without spaces) is intended throughout
# shellcheck disable=SC2046,SC2086
set -u
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok() { echo "  ok   $*"; }
fail() { echo "  FAIL $*"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
K=srcpkgs/ribbon-kernel/files/kconfig.sh
C=build/kernel/config
# ---- 1. the configuration
base=$(awk '!/^#/ && NF { print $1; exit }' $C/SOURCE)
want=$(awk '!/^#/ && NF { print $2; exit }' $C/SOURCE)
[ -n "$base" ] && [ "$(sha256sum "$C/$base" | cut -d' ' -f1)" = "$want" ] &&
	ok "the base is Void's linux6.18 configuration as pinned in SOURCE ($base)" || fail "the base $C/$base does not match SOURCE"
grep -q '^# Linux/x86_64 6\.18\.[0-9]* Kernel Configuration' "$C/$base" && ok "the base is a 6.18 x86_64 configuration" || fail "the base is not 6.18 x86_64"
set -- $(sh $K dir $C)
[ "$1" = "$C/$base" ] && [ $# -ge 3 ] && ok "kconfig.sh dir: the base, then $(($# - 1)) fragments in order" || fail "kconfig.sh dir: $*"
frags=$(sh $K dir $C | tail -n +2)
if sh $K lint $(sh $K dir $C) > "$T/lint" 2>&1; then ok "the fragments lint (well formed, known to the base, one value each)"; else fail "lint: $(head -n3 "$T/lint")"; fi
sh $K merge $(sh $K dir $C) > "$T/merged"
if sh $K check "$T/merged" $frags > "$T/check" 2>&1; then ok "merged, every fragment line is in place"; else fail "check after merge: $(head -n3 "$T/check")"; fi
# every option is in the merged file once
dups=$(sed -n 's/^\(CONFIG_[A-Za-z0-9_]*\)=.*/\1/p; s/^# \(CONFIG_[A-Za-z0-9_]*\) is not set$/\1/p' "$T/merged" | sort | uniq -d | head -n3)
[ -z "$dups" ] && ok "merged, no option is set twice" || fail "merged has options twice: $dups"
sh $K check "$C/$base" $frags > "$T/onbase" 2>&1 && fail "check passes on Void's base unchanged" || {
	miss=
	for s in EROFS_FS_ZIP_DEFLATE SCHED_CLASS_EXT MODULE_COMPRESS_XZ INFINIBAND MEDIA_DIGITAL_TV_SUPPORT GFS2_FS NET_VENDOR_MELLANOX; do
		grep -q "^CONFIG_$s: wanted" "$T/onbase" || miss="$miss $s"
	done
	[ -z "$miss" ] && ok "on Void's base, check names what Ribbon changes (deflate erofs, sched_ext, xz modules, the trims)" ||
		fail "check on the base does not name:$miss"
}
grep -v '^CONFIG_SCHED_CLASS_EXT=y$' "$T/merged" > "$T/dropped"
sh $K check "$T/dropped" $frags > "$T/drop" 2>&1 && fail "check passes when olddefconfig dropped sched_ext" ||
	{ grep -q '^CONFIG_SCHED_CLASS_EXT: wanted y, olddefconfig made it n$' "$T/drop" && ok "a setting olddefconfig dropped fails check, by name" || fail "check's message: $(cat "$T/drop")"; }
sed 's/^CONFIG_MODULE_COMPRESS_XZ=y$/CONFIG_MODULE_COMPRESS_XZ=m/' "$T/merged" > "$T/changed"
sh $K check "$T/changed" $frags >/dev/null 2>&1 && fail "check passes a changed value" || ok "a changed value fails check"
grep -v '^# CONFIG_INFINIBAND is not set$' "$T/merged" > "$T/gone"
sh $K check "$T/gone" $frags >/dev/null 2>&1 && ok "a \"not set\" option that olddefconfig removed holds" || fail "check refuses a not-set option that is gone"
printf 'CONFIG_EROFS_FS_ZIP_DEFLATTE=y\n' > "$T/typo.config"
sh $K lint "$C/$base" "$T/typo.config" > "$T/l1" 2>&1 && fail "lint passes an option the base does not know" ||
	{ grep -q 'unknown to the base: CONFIG_EROFS_FS_ZIP_DEFLATTE' "$T/l1" && ok "lint refuses an option the base does not know (a typo)" || fail "lint typo: $(cat "$T/l1")"; }
printf '# CONFIG_SCHED_CLASS_EXT is not set\n' > "$T/two.config"
sh $K lint "$C/$base" $frags "$T/two.config" > "$T/l2" 2>&1 && fail "lint passes two values for one option" ||
	{ grep -q 'two values for CONFIG_SCHED_CLASS_EXT' "$T/l2" && ok "lint refuses two values for one option" || fail "lint two: $(cat "$T/l2")"; }
printf 'CONFIG_EROFS_FS = y\n' > "$T/bad.config"
sh $K lint "$C/$base" "$T/bad.config" > "$T/l3" 2>&1 && fail "lint passes a malformed line" ||
	{ grep -q 'malformed' "$T/l3" && ok "lint refuses a malformed line" || fail "lint malformed: $(cat "$T/l3")"; }
# an option with no prompt unless a gate is on keeps its default in olddefconfig (CI run 43770307058: the media types
# are all y unless CONFIG_MEDIA_SUPPORT_FILTER=y); lint refuses the fragments without the gate, by name
mkdir -p "$T/nogate" && for f in $frags; do grep -vx 'CONFIG_MEDIA_SUPPORT_FILTER=y' "$f" > "$T/nogate/$(basename "$f")"; done
sh $K lint "$C/$base" "$T"/nogate/*.config > "$T/l4" 2>&1 && fail "lint passes the digital TV trim without the media filter" ||
	{ grep -qx 'not user-visible: CONFIG_MEDIA_DIGITAL_TV_SUPPORT=n needs CONFIG_MEDIA_SUPPORT_FILTER=y (without it olddefconfig makes it y)' "$T/l4" &&
		ok "lint refuses an option without its prompt (the media types without CONFIG_MEDIA_SUPPORT_FILTER=y), by name" || fail "lint gate: $(cat "$T/l4")"; }
grep -qx 'CONFIG_MEDIA_SUPPORT_FILTER=y' "$T/merged" && grep -qx '# CONFIG_MEDIA_DIGITAL_TV_SUPPORT is not set' "$T/merged" &&
	grep -qx 'CONFIG_MEDIA_CAMERA_SUPPORT=y' "$T/merged" && grep -qx 'CONFIG_MEDIA_ANALOG_TV_SUPPORT=y' "$T/merged" &&
	ok "merged: the media filter on, digital TV off, cameras and analog TV kept" || fail "merged media settings"
printf 'CONFIG_MEDIA_CAMERA_SUPPORT=y\n' > "$T/dflt.config"
sh $K lint "$C/$base" "$T/dflt.config" >/dev/null 2>&1 && ok "lint passes a gated option set to the default it keeps without its gate" ||
	fail "lint refuses a gated option at its default"
# what the trims must keep: storage in virtual machines, laptop Wi-Fi and cameras from staging, desktop 10 GbE
kept=
for s in SCSI_VIRTIO VMWARE_PVSCSI HYPERV_STORAGE FUSION SCSI_SYM53C8XX_2 ISCSI_TCP RTL8723BS INTEL_ATOMISP VIDEO_IPU3_IMGU IXGBE I40E STAGING SCSI_LOWLEVEL; do
	grep -qE "^(# )?CONFIG_${s}[= ]" $frags && kept="$kept $s"
	grep -qE "^CONFIG_$s=[ym]$" "$T/merged" || kept="$kept $s(off)"
done
[ -z "$kept" ] && ok "the trims keep VM storage, laptop Wi-Fi and cameras, desktop 10 GbE" || fail "the trims touch:$kept"

[ "$(readlink recipes/kernel/kconfig.sh)" = ../../srcpkgs/ribbon-kernel/files/kconfig.sh ] && [ "$(readlink recipes/kernel/config)" = ../../build/kernel/config ] &&
	ok "recipes/kernel builds with this kconfig.sh and configuration (its links)" || fail "recipes/kernel's links to kconfig.sh and build/kernel/config"
if command -v shellcheck >/dev/null; then
	shellcheck -S warning $K tests/steps.d/25-kernel-config.sh > "$T/sc" 2>&1 && ok "shellcheck (warnings): kconfig.sh, this step" || fail "shellcheck: $(head -n5 "$T/sc")"
fi

[ $fails -eq 0 ] || exit 1
