#!/bin/sh
# kit_defaults (build/kits/lib.sh) turns what a package staged outside /usr into its kit's defaults. A kit carries
# files, so an empty directory the package made is kept as a state line for kit-defaults to make: on 11 Dec an
# installed system's bolt, crond and chronyd found no /var/lib/boltd, /var/spool/cron or /var/lib/chrony, which their
# packages make empty and the old kit_defaults dropped without a word.
set -u
cd "$(dirname "$0")/../.." || exit 1
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
die() { echo "die: $*"; exit 1; }
ROOT=$PWD
. build/kits/lib.sh

S=$T/stage; U=$T/tree
mkdir -p "$S/etc/cron.d" "$S/etc/cron.daily" "$S/var/lib/boltd" "$S/var/spool/cron" "$S/var/run/dbus" "$S/run/demo" \
	"$S/var/tmp" "$S/var/lib/two words" "$U/share/ribbon/defaults"
chmod 0700 "$S/var/spool/cron"; chmod 1777 "$S/var/tmp"
echo x > "$S/etc/cron.d/0hourly"
ln -s ../run "$S/var/lock"
# a state file the recipe wrote itself (ribbon-dinit's, from its manifest) is added to, not replaced
echo "/var/log/demo 0750 root root" > "$U/share/ribbon/defaults/demo.state"
out=$(kit_defaults "$S" "$U" demo)
st=$(cat "$U/share/ribbon/defaults/demo.state" 2>/dev/null)
want="/var/log/demo 0750 root root
/etc/cron.daily 0755 root root
/var/lib/boltd 0755 root root
/var/spool/cron 0700 root root"
[ "$st" = "$want" ] && ok "empty directories outside /usr become state lines (mode kept; the recipe's own lines kept)" ||
	bad "demo.state is:
$st"
printf '%s\n' "$st" | grep -qE '^/(var/)?run|^/var/tmp|two words' &&
	bad "a boot-time directory or a path with a space is in the state file" ||
	ok "not /run, /var/run, /var/tmp, nor a path with a space"
[ -f "$U/share/ribbon/defaults/demo/etc/cron.d/0hourly" ] && [ -L "$U/share/ribbon/defaults/demo/var/lock" ] &&
	[ ! -d "$U/share/ribbon/defaults/demo/var/lib/boltd" ] &&
	ok "files and links are defaults as before; the empty directories are not carried" ||
	bad "defaults tree: $(cd "$U/share/ribbon/defaults/demo" 2>/dev/null && find . | sort | tr '\n' ' ')"
[ "$out" = "/etc/cron.d/0hourly
/var/lock" ] && ok "the files and links are printed (the kit's .outside record)" || bad "printed: $out"

# and kit-defaults makes them in a root
R=$T/root; mkdir -p "$R/etc"; printf 'root:x:0:0::/root:/bin/sh\n' > "$R/etc/passwd"; printf 'root:x:0:\n' > "$R/etc/group"
mkdir -p "$R/usr/share"; cp -R "$U/share/ribbon" "$R/usr/share/"
sh srcpkgs/ribbon-kit/files/bin/kit-defaults "$R" 2>/dev/null
[ -d "$R/var/lib/boltd" ] && [ "$(stat -c %a "$R/var/spool/cron")" = 700 ] && [ -d "$R/etc/cron.daily" ] &&
	ok "kit-defaults makes them in the root it sets up" || bad "root: $(cd "$R" && find var etc -type d | sort | tr '\n' ' ')"

# a package with nothing empty outside /usr gets no state file
S2=$T/stage2; mkdir -p "$S2/etc"; echo y > "$S2/etc/plain.conf"
kit_defaults "$S2" "$U" plain >/dev/null
[ ! -e "$U/share/ribbon/defaults/plain.state" ] && ok "no state file when nothing is empty" || bad "plain.state was made"
exit $fail
