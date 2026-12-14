#!/bin/bash
# The kernel flags that find the root (common.sh root_cmdline), which the installer's Limine menu is written from: an
# encrypted root carries rd.luks.uuid= (its LUKS partition's UUID), or the initramfs never asks for the passphrase and
# the installed system does not boot. Run with stand-ins for findmnt, blkid and lsblk, and a scratch /sys
# (RIBBON_SYSFS) that describes a real block device here (/dev/loop0, or any other) as an opened LUKS volume on vdb2.
# 13 Dec: the encrypted install test's menu had no rd.luks.uuid: `lsblk -d` reports the volume as crypt but leaves its
# PKNAME empty (no parent is looked up with -d), so there was no partition to read the UUID from. The kernel's own
# record of the device (dm/uuid CRYPT-..., slaves/) is read first now, and lsblk, if at all, lists the parents (-s).
set -u
cd "$(dirname "$0")/../.." || exit 1
LIB=$PWD/srcpkgs/ribbon-tools/files/lib
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
rc=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; rc=1; }

dev=
for d in /dev/loop0 /dev/vda /dev/sda /dev/nvme0n1 /dev/loop*; do [ -b "$d" ] && { dev=$d; break; }; done
[ -n "$dev" ] || { echo "  skip no block device here to stand for the root"; exit 0; }
mm=$(printf '%d:%d' "0x$(stat -Lc %t "$dev")" "0x$(stat -Lc %T "$dev")")

B=$T/bin; mkdir -p "$B"
cat > "$B/findmnt" <<EOF
#!/bin/sh
case "\$*" in
	*SOURCE*) echo "${dev}[/@]" ;;
	*FSTYPE*) echo btrfs ;;
	*OPTIONS*) echo rw,relatime,subvol=/@ ;;
esac
EOF
cat > "$B/blkid" <<EOF
#!/bin/sh
for a; do :; done
case "\$a" in
	$dev) echo 11111111-2222-3333-4444-555555555555 ;;
	/dev/vdb2) echo aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee ;;
esac
EOF
# lsblk as it answers for an opened volume: TYPE crypt; with -d no PKNAME; with -s the volume, then its partition
cat > "$B/lsblk" <<'EOF'
#!/bin/sh
case "$*" in
	*-s*) [ -n "${LSBLK_S:-}" ] && printf 'ribbon-root\nvdb2\n' ;;
	*PKNAME*) echo ;;
	*TYPE*) echo crypt ;;
esac
EOF
chmod +x "$B"/*

flags() { PATH="$B:$PATH" RIBBON_ROOT=/ RIBBON_SYSFS=$T/sys bash -c '. "$1/common.sh"; root_cmdline' - "$LIB" 2>&1; }

S=$T/sys/dev/block/$mm
mkdir -p "$S/dm" "$S/slaves/vdb2"
echo CRYPT-LUKS2-aaaaaaaabbbbccccddddeeeeeeeeeeee-ribbon-root > "$S/dm/uuid"
got=$(flags)
want="root=UUID=11111111-2222-3333-4444-555555555555 rootfstype=btrfs rootflags=subvol=@ rd.luks.uuid=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee rw"
[ "$got" = "$want" ] && ok "an opened LUKS root: rd.luks.uuid is its partition's" || bad "an opened LUKS root: got '$got'"

# another device-mapper volume (LVM) is not unlocked at boot
echo LVM-abcdef > "$S/dm/uuid"
got=$(flags)
case $got in *rd.luks*) bad "an LVM volume got rd.luks.uuid: '$got'" ;; *" rw") ok "an LVM volume: no rd.luks.uuid" ;; *) bad "an LVM volume: got '$got'" ;; esac

# a plain partition (no dm/ at all)
rm -rf "$S/dm" "$S/slaves"
got=$(flags)
[ "$got" = "root=UUID=11111111-2222-3333-4444-555555555555 rootfstype=btrfs rootflags=subvol=@ rw" ] &&
	ok "a plain root: no rd.luks.uuid" || bad "a plain root: got '$got'"

# where /sys says nothing, lsblk still can
rm -rf "$T/sys"
got=$(LSBLK_S=1 flags)
[ "$got" = "$want" ] && ok "lsblk's answer when /sys has none" || bad "lsblk's answer when /sys has none: got '$got'"
exit $rc
