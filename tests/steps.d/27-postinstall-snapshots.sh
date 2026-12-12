#!/bin/bash
# snapper's config for the root (common.sh snapper_root_config), run on a scratch root with stand-ins for snapper, mount,
# umount and btrfs: what postinstall makes at install, and what ribbon-snapshot makes before a snapshot on a system whose
# first setup failed (12 Dec: no /etc/mtab, so every install from kits had no config, and then every system update was
# refused for want of the snapshot before it). /.snapshots is the installer's @snapshots: unmounted for create-config,
# snapper's own subvolume deleted, @snapshots mounted back; on a failure the folder and its mount come back; a
# /.snapshots that cannot be unmounted and holds snapshots is never emptied.
set -u
cd "$(dirname "$0")/../.." || exit 1
LIB=$PWD/srcpkgs/ribbon-tools/files/lib
TOOL=$PWD/srcpkgs/ribbon-tools/files/bin/ribbon-snapshot
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
B=$T/bin; mkdir -p "$B"
export T
rc=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; rc=1; }
check() { local d=$1; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

# snapper as it behaves: create-config makes .snapshots itself (a subvolume; here a folder) and refuses one already
# there; create prints the new number
cat > "$B/snapper" <<'EOF'
#!/bin/sh
echo "snapper $*" >> "$T/calls"
r=${RIBBON_ROOT:-}; r=${r%/}
case " $* " in
	*" create-config "*)
		[ -n "${SNAPPER_FAIL:-}" ] && { echo "Detecting filesystem type failed." >&2; exit 1; }
		[ -e "$r/.snapshots" ] && { echo "Creating btrfs subvolume .snapshots failed since it already exists." >&2; exit 1; }
		mkdir -p "$r/.snapshots" "$r/etc/snapper/configs" && : > "$r/etc/snapper/configs/root" ;;
	*" create "*) echo 7 ;;
esac
EOF
cat > "$B/umount" <<'EOF'
#!/bin/sh
echo "umount $*" >> "$T/calls"
[ -z "${UMOUNT_FAIL:-}" ] || exit 32
EOF
cat > "$B/mount" <<'EOF'
#!/bin/sh
echo "mount $*" >> "$T/calls"
EOF
cat > "$B/btrfs" <<'EOF'
#!/bin/sh
echo "btrfs $*" >> "$T/calls"
[ "$1 $2" = "subvolume delete" ] && rmdir "$3"
EOF
printf '#!/bin/sh\necho btrfs\n' > "$B/findmnt"
printf '#!/bin/sh\necho 0\n' > "$B/id"
chmod +x "$B"/*

R=$T/root
fresh() { rm -rf "$R" "$T/calls"; mkdir -p "$R/.snapshots" "$R/etc/default"; echo 'BOOTLOADER=none' > "$R/etc/default/ribbon-boot"; : > "$T/calls"; }
setup() { PATH="$B:$PATH" RIBBON_ROOT=$R bash -c '. "$1/common.sh"; snapper_root_config' - "$LIB" >/dev/null 2>&1; }
snap() { PATH="$B:$PATH" RIBBON_LIB=$LIB RIBBON_ROOT=$R RIBBON_STATE=$T/state RIBBON_BOOT=$T/boot RIBBON_RUN=$T/run bash "$TOOL" "$@"; }
order() { awk -v want="$1" 'BEGIN { n = split(want, w, "|") } index($0, w[i + 1]) == 1 { i++ } END { exit i != n }' "$T/calls"; }

fresh
setup; r=$?
check "no config: made, with /.snapshots unmounted first, snapper's subvolume deleted and @snapshots mounted back" \
	sh -c "[ $r = 0 ] && [ -f '$R/etc/snapper/configs/root' ] && [ -d '$R/.snapshots' ]"
check "  in that order, then the settings (number cleanup, no timeline)" \
	order "umount $R/.snapshots|snapper --no-dbus -c root create-config $R|btrfs subvolume delete $R/.snapshots|mount $R/.snapshots|snapper --no-dbus -c root set-config TIMELINE_CREATE=no"

: > "$T/calls"
setup; r=$?
check "a config already there: nothing is done" sh -c "[ $r = 0 ] && [ ! -s '$T/calls' ]"

fresh
SNAPPER_FAIL=1 setup; r=$?
check "create-config failing: 1, and /.snapshots is made and mounted again" \
	sh -c "[ $r = 1 ] && [ -d '$R/.snapshots' ] && [ ! -e '$R/etc/snapper/configs/root' ]"
check "  its mount after the failure" order "snapper --no-dbus -c root create-config|mount $R/.snapshots"

fresh
mkdir -p "$R/.snapshots/12/snapshot" && echo kept > "$R/.snapshots/12/info.xml"
UMOUNT_FAIL=1 setup; r=$?
check "/.snapshots busy and holding snapshots: 1, and nothing in it is deleted" \
	sh -c "[ $r = 1 ] && [ \"\$(cat '$R/.snapshots/12/info.xml')\" = kept ] && [ -d '$R/.snapshots/12/snapshot' ]"

echo "ribbon-snapshot: a snapshot on a root with no config"
fresh
out=$(snap create "before kit check" 2>&1); r=$?
check "create: the config is made first, then the snapshot is taken" \
	sh -c "[ $r = 0 ] && [ \"\$1\" = 7 ]" - "$out"
check "  in that order" order "snapper --no-dbus -c root create-config|snapper -c root create -t single -c number -d before kit check"
fresh
out=$(SNAPPER_FAIL=1 snap pre "ribbon update" 2>&1); r=$?
check "pre: the config cannot be made: 1, says so, and no snapshot is asked for" \
	sh -c "[ $r = 1 ] && printf '%s' \"\$1\" | grep -q 'no configuration for the root' && ! grep -q ' -c root create ' '$T/calls'" - "$out"

conf=$(grep -o -- '--with-conf=[^ ]*' recipes/snapper/recipe | cut -d= -f2)
check "snapper's kit carries its list of configs where it reads it (${conf:-?}/snapper; without it create-config fails)" \
	sh -c "[ -n '$conf' ] && grep -q 'install -Dm644 data/sysconfig.snapper \"\$DESTDIR$conf/snapper\"' recipes/snapper/recipe"
# the recipe's stage, with make install standing in: snapper turns on snapper-timeline.timer through systemctl whenever a
# config is made from a template that says TIMELINE_CREATE="yes"; Ribbon keeps no timeline, so its template says no
st=$(mktemp -d); mkdir -p "$st/src/data" "$st/dest"
printf 'SNAPPER_CONFIGS=""\n' > "$st/src/data/sysconfig.snapper"
( cd "$st/src" && make() { mkdir -p "$DESTDIR/usr/share/snapper/config-templates"
	printf 'SUBVOLUME="/"\nTIMELINE_CREATE="yes"\nTIMELINE_CLEANUP="yes"\n' > "$DESTDIR/usr/share/snapper/config-templates/default"; }
	. "$OLDPWD/recipes/snapper/recipe"; DESTDIR=$st/dest; stage ) >/dev/null 2>&1
check "snapper's template makes configs without a timeline (no systemctl call at create-config)" \
	sh -c "grep -qx 'TIMELINE_CREATE=\"no\"' '$st/dest/usr/share/snapper/config-templates/default' && grep -qx 'TIMELINE_CLEANUP=\"yes\"' '$st/dest/usr/share/snapper/config-templates/default'"
check "the staged kit has the list of configs" test -f "$st/dest$conf/snapper"
rm -rf "$st"
check "postinstall makes the first config with the same function" \
	grep -q 'snapper_root_config || { log "snapper setup failed"; return 0; }' srcpkgs/ribbon-tools/files/bin/postinstall
exit $rc
