#!/bin/sh
# The boot's own tools (srcpkgs/ribbon-dinit/files/boot-tools, from void-runit: no void-runit kit any more) at work in
# boot.sh's steps and dinit's shutdown hook, on a fake root: the random number generator seeded from the seed saved at
# the last shutdown, modules-load.d's modules loaded, /etc/crypttab's volumes opened, and wtmp's boot and shutdown
# records written. build.sh compiles the C programs (their paths taken to the fake root), install.sh stages the
# package there; boot.sh and shutdown-hook run from copies whose absolute paths point into it, with every command
# that would touch the machine (cryptsetup, modprobe, mount, hwclock, ...) a stub that writes down how it was called.
set -u
cd "$(dirname "$0")/../.." || exit 1
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
D=srcpkgs/ribbon-dinit/files
R=$T/root
L=$T/log
mkdir -p "$R/etc" "$R/run" "$R/var/log" "$R/var/lib" "$R/proc/sys/kernel" "$R/tmp" "$T/bin"
: > "$L"

# ---- built and staged ------------------------------------------------------------------------------------------------
[ ! -e recipes/void-runit ] && ! grep -q 'void-runit' recipes/ribbon-dinit/recipe &&
	! grep -q '^external' build/install/manifests/ribbon-dinit.manifest &&
	ok "no void-runit recipe; ribbon-dinit needs no such kit and names no external files" || bad "void-runit is still used"
if O=$T/o CFLAGS="-O2 -DOUR_WTMP=\"$R/var/log/wtmp\" -DOUR_UTMP=\"$R/run/utmp\" -DLOCALSTATEDIR=\"$R/var/lib\"" \
	sh build/install/build.sh ribbon-dinit >"$T/build.log" 2>&1; then
	ok "build.sh ribbon-dinit compiles seedrng, wtmp and pause"
else
	bad "build.sh ribbon-dinit failed: $(tail -5 "$T/build.log")"; exit 1
fi
if O=$T/o DESTDIR=$R PREFIX=/usr sh build/install/install.sh install ribbon-dinit >"$T/install.log" 2>&1; then
	ok "install.sh stages ribbon-dinit"
else
	bad "install.sh ribbon-dinit failed: $(tail -5 "$T/install.log")"; exit 1
fi
miss=
for f in usr/bin/seedrng usr/bin/pause usr/bin/modules-load usr/bin/zzz usr/lib/ribbon/wtmp usr/lib/ribbon/crypt.awk \
	etc/rc.local etc/rc.shutdown; do
	[ -x "$R/$f" ] || [ "$f" = usr/lib/ribbon/crypt.awk ] && [ -f "$R/$f" ] || miss="$miss $f"
done
[ "$(readlink "$R/usr/bin/ZZZ")" = zzz ] || miss="$miss usr/bin/ZZZ"
for f in man8/modules-load.8 man8/zzz.8 man1/pause.1; do [ -f "$R/usr/share/man/$f" ] || miss="$miss $f"; done
[ -z "$miss" ] && ok "the package has the boot's tools, their manuals and rc.local and rc.shutdown" || bad "missing:$miss"
miss=
for f in "$D"/boot-tools/*; do
	head -n 4 "$f" | tr '\n' ' ' | grep -q 'void-runit 20250212.* (https://github.com/void-linux/void-runit), released under CC0-1.0' ||
		miss="$miss $(basename "$f")"
done
[ -z "$miss" ] && ok "each file taken from void-runit says so (CC0-1.0)" || bad "no attribution in:$miss"
miss=
for f in rc.local rc.shutdown; do
	sh "$R/etc/$f" || miss="$miss $f"
done
[ -z "$miss" ] && ok "Ribbon's own rc.local and rc.shutdown run and do nothing" || bad "these fail:$miss"

# ---- the fake root's commands ----------------------------------------------------------------------------------------
# The copies run with PATH set to $T/bin alone: the stubs, the package's own tools and links to the few harmless real
# programs the steps need. Anything else is "not found", never the machine's own (a mount or cryptsetup here would act
# on the machine that runs the tests).
for c in ip dmesg sysctl kmod modprobe dmraid mdadm btrfs bcachefs vgchange zpool zfs cryptsetup mkswap dbus-uuidgen \
	hwclock swapoff umount mount sync dmsetup setfont loadkeys mountpoint; do
	printf '#!/bin/sh\necho "%s $*" >> "%s"\n' "$c" "$L" > "$T/bin/$c"
done
# blkid: the device a UUID= names
printf '#!/bin/sh\necho "blkid $*" >> "%s"\necho /dev/by-uuid-disk\n' "$L" > "$T/bin/blkid"
# install: makes what it is asked to (the owner and mode are not this test's)
printf '#!/bin/sh\necho "install $*" >> "%s"\nd=; for a; do case $a in -d*) d=1 ;; esac; done\nif [ -n "$d" ]; then for a; do case $a in -*|root|utmp) ;; *) mkdir -p "$a" ;; esac; done; else for a; do l=$a; done; : > "$l"; fi\n' "$L" > "$T/bin/install"
chmod 755 "$T"/bin/*
# (coreutils, findutils, grep, sed, gawk and util-linux's flock: the suite's own needs)
set -- sh sed tr cat awk grep mkdir rm ln chmod find sort uniq cut xargs head flock
for c; do
	p=$(PATH=/usr/bin:/bin command -v "$c") && ln -s "$p" "$T/bin/$c" || { bad "no $c here"; exit 1; }
done
ln -s "$R/usr/bin/seedrng" "$T/bin/seedrng"
# a copy of SCRIPT whose absolute paths point into the fake root, with PATH=$T/bin (set last: $T is itself under /tmp)
redirect() { # SCRIPT
	sed -e "s#\([[:space:]=\"'(]\)/\(etc\|run\|var\|proc\|tmp\|usr/lib/ribbon\|usr/lib/modules-load\.d\|\.dockerenv\|forcefsck\|forcequotacheck\|fastboot\)#\1$R/\2#g" \
		-e "s|^\(export \)\{0,1\}PATH=[^ ]*|\1PATH=$T/bin|" "$1"
}
redirect "$R/usr/lib/ribbon/boot.sh" > "$T/boot.sh"
redirect "$R/usr/lib/dinit/shutdown-hook" > "$T/shutdown-hook"
redirect "$R/usr/bin/modules-load" > "$T/bin/modules-load"
chmod 755 "$T/bin/modules-load"
for f in "$T/boot.sh" "$T/shutdown-hook" "$T/bin/modules-load"; do
	grep -q "^\(export \)\{0,1\}PATH=$T/bin\( \|$\)" "$f" && [ "$(grep -c 'PATH=' "$f")" = 1 ] ||
		{ bad "$(basename "$f")'s PATH is not the stubs' alone: not run"; exit 1; }
done
run() { # SCRIPT [ARG]: in a clean environment
	env -i PATH="$T/bin" SEEDRNG_SKIP_CREDIT=1 RIBBON_ADJTIME="$R/etc/adjtime" "$T/bin/sh" "$@" > "$T/out" 2>&1
}
boot() { run "$T/boot.sh" "$1"; }
called() { grep -qxF "$1" "$L"; }

# ---- the RNG's seed and the wtmp boot record (early-misc) ------------------------------------------------------------
printf '#!/bin/sh\n: > "%s/rc.local.ran"\n' "$T" > "$R/etc/rc.local"
echo ribbon-test > "$R/etc/hostname"
# what rc.conf (Void's) said is no longer read: no zone link from its TIMEZONE
printf 'TIMEZONE="Asia/Tokyo"\nHARDWARECLOCK="localtime"\nKEYMAP="fr"\n' > "$R/etc/rc.conf"
boot misc
if [ "$(id -u)" = 0 ]; then
	{ [ -f "$R/var/lib/seedrng/seed.credit" ] || [ -f "$R/var/lib/seedrng/seed.no-credit" ]; } &&
		grep -q 'Saving [0-9]* bits of .* seed for next boot' "$T/out" &&
		ok "the first boot saves a seed for the next (seedrng, in /var/lib/seedrng)" || bad "no seed saved: $(cat "$T/out")"
else
	echo "  skip seedrng runs only as root"
fi
[ -f "$R/var/log/wtmp" ] && [ -f "$R/run/utmp" ] && ok "wtmp and utmp are there" || bad "no wtmp or utmp"
recs() { utmpdump "$1" 2>/dev/null | sed -n 's/^\[\([0-9]\)\] \[[0-9 ]*\] \[[^]]*\] \[\([a-z]*\) *\].*/\1 \2/p' | tr '\n' ' '; }
[ "$(recs "$R/var/log/wtmp")" = "2 reboot " ] && ok "the boot's record is in wtmp on the very first boot (last reboot)" ||
	bad "wtmp after the boot: '$(recs "$R/var/log/wtmp")'"
[ "$(recs "$R/run/utmp")" = "2 reboot " ] && ok "and in utmp" || bad "utmp: '$(recs "$R/run/utmp")'"
[ -e "$T/rc.local.ran" ] && ok "/etc/rc.local runs" || bad "rc.local did not run"
[ "$(cat "$R/proc/sys/kernel/hostname" 2>/dev/null)" = ribbon-test ] && ok "the hostname is set from /etc/hostname" ||
	bad "hostname: $(cat "$R/proc/sys/kernel/hostname" 2>/dev/null)"
[ ! -e "$R/etc/localtime" ] && [ ! -L "$R/etc/localtime" ] && ok "rc.conf's TIMEZONE is not read (the zone is /etc/localtime's own)" ||
	bad "/etc/localtime was linked from rc.conf"
called "ip link set up dev lo" && ok "lo is brought up" || bad "no ip link call"

# ---- modules (early-kmods) -------------------------------------------------------------------------------------------
: > "$R/proc/modules"
echo "quiet modules-load=one,two" > "$R/proc/cmdline"
mkdir -p "$R/etc/modules-load.d" "$R/run/modules-load.d" "$R/usr/lib/modules-load.d"
printf '# the first\nfoo\n\n' > "$R/etc/modules-load.d/a.conf"
printf 'shadowed\n' > "$R/usr/lib/modules-load.d/a.conf"
printf 'bar\n;not this\n' > "$R/usr/lib/modules-load.d/b.conf"
printf 'baz\n' > "$R/run/modules-load.d/c.conf"
: > "$L"
boot kmods
called "modprobe -ab one two foo bar baz" &&
	ok "early-kmods loads modules-load= from the command line, then modules-load.d's (/etc's file over /usr/lib's)" ||
	bad "modprobe was called: $(grep modprobe "$L")"
# a quiet boot (the kernel's "quiet") lists nothing; without it, each module is named as it loads
[ ! -s "$T/out" ] && ok "a quiet boot says nothing while the modules load" || bad "a quiet boot said: $(cat "$T/out")"
echo "modules-load=one" > "$R/proc/cmdline"; : > "$L"
boot kmods
called "modprobe -ab -v one foo bar baz" && grep -q 'Loading kernel modules' "$T/out" &&
	ok "without quiet, the step and each module are named on the console" ||
	bad "modprobe was called: $(grep modprobe "$L")"
grep -q shadowed "$L" && bad "a file of /usr/lib/modules-load.d that /etc's replaces was read" || :

# ---- crypttab's volumes (early-devices) ------------------------------------------------------------------------------
printf '# name source key options\nhome UUID=1111-aaaa none luks\ndata /dev/sdb1 /etc/keys/data.key luks,discard\nswap /dev/sdc1 /dev/urandom swap,cipher=aes-xts-plain64\nplain /dev/sdd1\n' > "$R/etc/crypttab"
: > "$L"
boot devices
miss=
for c in "cryptsetup luksOpen /dev/by-uuid-disk home" \
	"cryptsetup --allow-discards luksOpen -d /etc/keys/data.key /dev/sdb1 data" \
	"cryptsetup -c aes-xts-plain64 -d /dev/urandom create swap /dev/sdc1" "mkswap /dev/mapper/swap" \
	"cryptsetup luksOpen /dev/sdd1 plain"; do
	called "$c" || miss="$miss [$c]"
done
[ -z "$miss" ] && ok "early-devices opens every crypttab volume (UUID=, a key file, options, a swap, a bare line)" ||
	bad "not called:$miss; the log: $(cat "$L")"
called "blkid -l -o device -t UUID=1111-aaaa" && ok "a UUID= source is found with blkid" || bad "no blkid call"
[ "$(grep -c '^vgchange --sysinit -a ay$' "$L")" = 2 ] && ok "LVM is looked at again after the volumes open" || bad "vgchange: $(grep vgchange "$L")"

# ---- the shutdown: the seed for the next boot and the wtmp shutdown record --------------------------------------------
printf '#!/bin/sh\n: > "%s/rc.shutdown.ran"\n' "$T" > "$R/etc/rc.shutdown"
printf '0.0 0 0.0\n0\nLOCAL\n' > "$R/etc/adjtime"
old=$(cat "$R"/var/lib/seedrng/seed.* 2>/dev/null | od -An -tx1 | tr -d ' \n')
: > "$L"
run "$T/shutdown-hook"
rc=$?
[ $rc = 0 ] && ok "the shutdown hook ends 0 (/ read-only)" || bad "shutdown-hook exit $rc: $(cat "$T/out")"
if [ "$(id -u)" = 0 ]; then
	new=$(cat "$R"/var/lib/seedrng/seed.* 2>/dev/null | od -An -tx1 | tr -d ' \n')
	if grep -q '^Seeding [0-9]* bits without crediting$' "$T/out" && [ -n "$new" ] && [ "$new" != "$old" ]; then
		ok "the saved seed goes into the kernel's pool and a new one is saved for the next boot"
	else
		bad "seedrng at shutdown: $(cat "$T/out")"
	fi
	grep -q 'Unable to seed' "$T/out" && echo "  note the kernel refused the seed here (no CAP_SYS_ADMIN); the call was made" || :
fi
[ -e "$T/rc.shutdown.ran" ] && ok "/etc/rc.shutdown runs" || bad "rc.shutdown did not run"
called "hwclock --systohc --localtime" && ok "the clock is written back in adjtime's mode (LOCAL)" || bad "hwclock: $(grep hwclock "$L")"
[ "$(recs "$R/var/log/wtmp")" = "2 reboot 1 shutdown " ] && ok "wtmp has the boot and then the shutdown record (last -x)" ||
	bad "wtmp after the shutdown: '$(recs "$R/var/log/wtmp")'"
[ "$(recs "$R/run/utmp")" = "2 reboot " ] && ok "the shutdown record is not put in utmp" || bad "utmp: '$(recs "$R/run/utmp")'"
called "mount -o remount,ro /" && called "swapoff -a" && ok "swap off and / read-only" || bad "the unmounting: $(cat "$L")"

# ---- the wtmp program on its own -------------------------------------------------------------------------------------
"$R/usr/lib/ribbon/wtmp" >/dev/null 2>&1; [ $? = 2 ] && "$R/usr/lib/ribbon/wtmp" halt >/dev/null 2>&1; rc=$?
[ $rc = 2 ] && ok "wtmp takes boot or shutdown only (it halts nothing)" || bad "wtmp with a wrong word: $rc"
rm -f "$R/var/log/wtmp"
"$R/usr/lib/ribbon/wtmp" shutdown; rc=$?
[ $rc = 1 ] && [ ! -e "$R/var/log/wtmp" ] && ok "with no wtmp it makes none and says so by its status" || bad "no wtmp: $rc"
! grep -q 'runit-init\|reboot(' "$D/boot-tools/wtmp.c" && ok "wtmp has no halt, reboot or runit-init of halt.c's" || bad "wtmp.c halts"

sh -n "$D/boot.sh" && sh -n "$D/shutdown-hook" && sh -n "$D/boot-tools/modules-load" && sh -n "$D/boot-tools/zzz" &&
	ok "the scripts parse" || bad "syntax"
exit $fail
