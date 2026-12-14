#!/bin/bash
# What was the Void base's, gone from behind its seams:
#   1. no package-manager wrapper: no xbps-install wrapper installed or put first on root's PATH, ribbon.conf
#      without its lines;
#   2. make install: no `base` directive (it put Void's xbps.d files and kernel.d hook point only where xbps was the
#      package manager), so nothing of xbps's is installed, whatever the target holds; its record on the target;
#   3. kernel-changed (/usr/lib/ribbon/kernel-changed), called by kernel-boot-files: the Limine menu, and
#      /run/ribbon/reboot-required for a new kernel (not for the running one, not in a chroot); no kernel.d hook;
#   4. ribbon-dinit: no xbps, rc.conf or runit services in its programs; the console keymap and font from
#      /etc/vconsole.conf alone (boot.sh's console step), whatever an rc.conf says.
set -u
cd "$(dirname "$0")/.." || exit 1
REPO=$PWD
TOOLS=$REPO/srcpkgs/ribbon-tools
DINIT=$REPO/srcpkgs/ribbon-dinit/files
fails=0
ok() { echo "  ok   $*"; }
fail() { echo "  FAIL $*"; fails=$((fails + 1)); }
check() { local d=$1; shift; if "$@"; then ok "$d"; else fail "$d"; fi; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# ---- 1. no wrapper in front of the package manager ------------------------------------
echo "no package-manager wrapper"
check "no xbps-install wrapper in ribbon-tools (files, manifest)" sh -c "[ ! -e '$TOOLS/files/bin/xbps-install-wrapper' ] && ! grep -q 'xbps' build/install/manifests/ribbon-tools.manifest && ! grep -q 'usr/lib/ribbon/bin' build/install/manifests/ribbon-tools.manifest"
check "sudoers: no secure_path putting a wrapper first on root's PATH" sh -c "! grep -q secure_path srcpkgs/ribbon-base/files/sudoers && grep -qx '%wheel ALL=(ALL:ALL) ALL' srcpkgs/ribbon-base/files/sudoers"
check "ribbon.conf: no wrapper, no runit setting, no snapshot switch of ribbon update's (kitd always takes one)" sh -c "! grep -qi -e wrapper -e SV2DINIT -e SNAPSHOT_BEFORE_UPDATE srcpkgs/ribbon-base/files/ribbon.conf && grep -qx 'SNAPSHOT_KEEP=10' srcpkgs/ribbon-base/files/ribbon.conf"
check "nothing reads SV2DINIT_AFTER_UPDATE or SNAPSHOT_BEFORE_UPDATE, or sets RIBBON_NO_SNAPSHOT" sh -c "! grep -rqE 'SV2DINIT_AFTER_UPDATE|SNAPSHOT_BEFORE_UPDATE|RIBBON_NO_SNAPSHOT=1' srcpkgs/ribbon-tools srcpkgs/ribbon-base srcpkgs/ribbon-dinit srcpkgs/ribbon-kit/files srcpkgs/ribbon-desktop/files"
check "ribbon-base ships no xbps.d file" sh -c "! ls srcpkgs/ribbon-base/files | grep -q xbps"

# ---- 2. make install ---------------------------------------------------------------------------------
echo "make install: nothing of xbps's"
lst() { O=$T/nobuild sh build/install/install.sh list "$1" 2>/dev/null; }
check "no manifest has a base line" sh -c "! grep -q '^base ' build/install/manifests/*.manifest"
check "a manifest's base line is refused as an unknown directive" sh -c "mkdir -p '$T/man'; echo 'base xbps file 644 etc/xbps.d @files/x' > '$T/man/x.manifest'; ! MANIFESTS='$T/man' sh build/install/install.sh list x 2>/dev/null"
check "ribbon-base: no xbps.d file; sudoers, ribbon.conf, dracut.conf, nftables.conf" sh -c "out=\$(O='$T/nobuild' sh build/install/install.sh list ribbon-base); ! printf '%s\n' \"\$out\" | grep -q xbps && [ \"\$(printf '%s\n' \"\$out\" | grep -cE 'sudoers.d/10-ribbon|ribbon/ribbon.conf|10-ribbon.conf|nftables.conf')\" = 4 ]"
check "ribbon-tools: kernel-changed and kernel-boot-files, no kernel.d" sh -c "out=\$(O='$T/nobuild' sh build/install/install.sh list ribbon-tools); printf '%s\n' \"\$out\" | grep -qx 'f 755 /usr/lib/ribbon/kernel-changed' && printf '%s\n' \"\$out\" | grep -qx 'f 755 /usr/lib/ribbon/kernel-boot-files' && ! printf '%s\n' \"\$out\" | grep -q kernel.d"
mkdir -p "$T/xroot/var/db/xbps" "$T/xroot/etc"
check "a target with an xbps database gets nothing of xbps's" sh -c "! O='$T/nobuild' DESTDIR='$T/xroot' sh build/install/install.sh list ribbon-base | grep -q xbps"
check "install.sh does not ask which package manager the target has" sh -c "! grep -q -e RIBBON_PKG_BACKEND -e 'pkg.sh. backend' build/install/install.sh"
check "list names the record left on the target" sh -c "O='$T/nobuild' sh build/install/install.sh list ribbon-installer | grep -qx 'r /var/lib/ribbon/installed/ribbon-installer.files'"
# install and uninstall: the record on the target goes with the package
D=$T/dest
if O=$T/nobuild RECORD=$T/rec DESTDIR=$D sh build/install/install.sh install ribbon-installer >/dev/null 2>&1; then
	check "install: the target's record lists the package's files" sh -c "[ \"\$(grep -c '^f ' '$D/var/lib/ribbon/installed/ribbon-installer.files')\" = \"\$(grep -c '^f ' '$T/rec/ribbon-installer.files')\" ]"
	O=$T/nobuild RECORD=$T/rec DESTDIR=$D sh build/install/install.sh uninstall ribbon-installer >/dev/null 2>&1
	check "uninstall: nothing left, the target's record included" test -z "$(find "$D" -mindepth 1 | head -n1)"
else
	fail "install.sh install ribbon-installer"
fi

# ---- 3. the kernel hook --------------------------------------------------------------------------
echo "kernel hook"
KC=$TOOLS/files/bin/kernel-changed
R=$T/kroot; mkdir -p "$R/etc/default"
printf '#!/bin/sh\necho "ribbon-limine $*" >> "%s"\n' "$T/klog" > "$T/limine"; chmod +x "$T/limine"
kc() { : > "$T/klog"; rm -rf "$T/run"; RIBBON_ROOT=$R RIBBON_RUN=$T/run RIBBON_LIMINE=$T/limine RIBBON_RUNNING=6.18.58_1 RIBBON_CHROOTED=${CHR:-0} sh "$KC" "$@"; }
printf 'RIBBON_ROOT_CMDLINE="root=UUID=x"\n' > "$R/etc/default/ribbon-limine"
printf 'BOOTLOADER=limine\n' > "$R/etc/default/ribbon-boot"
kc install 6.18.63-ribbon_1
check "a new kernel: the Limine menu again, and the restart flag" sh -c "[ \"\$(cat '$T/klog')\" = 'ribbon-limine update' ] && [ -e '$T/run/reboot-required' ]"
kc install 6.18.58_1
check "the running kernel reinstalled: the menu, no restart flag" sh -c "[ -s '$T/klog' ] && [ ! -e '$T/run/reboot-required' ]"
kc remove 6.18.40_1
check "a kernel removed: the menu, no restart flag" sh -c "[ \"\$(cat '$T/klog')\" = 'ribbon-limine update' ] && [ ! -e '$T/run/reboot-required' ]"
CHR=1 kc install 6.18.63-ribbon_1
check "inside a chroot (an installer's target): no restart flag for the running system" test ! -e "$T/run/reboot-required"
printf 'BOOTLOADER="grub"\n' > "$R/etc/default/ribbon-boot"
kc install 6.18.63-ribbon_1
check "GRUB is the boot loader: no Limine menu, the restart flag still" sh -c "[ ! -s '$T/klog' ] && [ -e '$T/run/reboot-required' ]"
printf '#!/bin/sh\nexit 1\n' > "$T/limine"
printf 'BOOTLOADER=limine\n' > "$R/etc/default/ribbon-boot"
kc install 6.18.63-ribbon_1 2>/dev/null; rc=$?
check "a menu that cannot be written does not fail the kernel package (exit $rc)" test "$rc" = 0
check "no kernel.d hook point (Void's kernel packages ran it)" test ! -e "$TOOLS/files/kernel.d"

# ---- 4. ribbon-dinit -----------------------------------------------------------------------------
echo "ribbon-dinit"
check "no xbps, rc.conf, /etc/sv or /var/service in ribbon-dinit's programs" sh -c "! grep -v '^[[:space:]]*#' '$DINIT/init' '$DINIT/boot.sh' '$DINIT/shutdown-hook' '$DINIT/boot-tools/modules-load' '$DINIT/boot-tools/zzz' | grep -q -e xbps -e rc.conf -e /etc/sv -e /var/service"
check "no runit converter or compatibility left in ribbon-dinit" sh -c "! ls '$DINIT/ribbon-sv2dinit' '$DINIT/sv-exec' '$DINIT/sv' '$DINIT/services/runit-compat' 2>/dev/null | grep -q ."
check "dinit reads /etc/dinit.d and /usr/{local/,}lib/dinit.d only (no converted services in /run or /var/lib)" sh -c "! grep -q -e /run/dinit.d -e /var/lib/ribbon/dinit.d '$DINIT/init'"
check "ribbon doctor has no runit check" sh -c "! grep -q -e sv2dinit -e /etc/sv '$TOOLS/files/bin/ribbon-doctor'"
# boot.sh's console settings, on a fake /etc (its paths taken to it)
B=$T/boot; mkdir -p "$B/etc"
sed -e "s|/etc/rc.conf|$B/etc/rc.conf|g" -e "s|/etc/vconsole.conf|$B/etc/vconsole.conf|g" "$DINIT/boot.sh" |
	sed -n '1,/^msg()/p' | sed '$d' > "$T/console.sh"
cons() { KEYMAP=env FONT=env sh -c ". '$T/console.sh'; echo \"\$KEYMAP|\$FONT|\$FONT_MAP\""; }
printf 'KEYMAP="es"\nFONT="lat9w-16"\n' > "$B/etc/rc.conf"
check "no vconsole.conf: no keymap or font, whatever rc.conf (Void's place) or the environment says" test "$(cons)" = "||"
printf 'KEYMAP=de-latin1\nFONT_MAP=8859-1\n' > "$B/etc/vconsole.conf"
check "vconsole.conf is the source: its keymap and font map, nothing of rc.conf's" test "$(cons)" = "de-latin1||8859-1"
printf 'KEYMAP=\nFONT="ter-v16n"\n' > "$B/etc/vconsole.conf"
check "an empty KEYMAP= in vconsole.conf: no keymap" test "$(cons)" = "|ter-v16n|"
rm -f "$B/etc/rc.conf"; printf "KEYMAP='uk'\n" > "$B/etc/vconsole.conf"
check "quoted values are read" test "$(cons)" = "uk||"

[ "$fails" -eq 0 ] && echo "base-neutral pieces: all checks passed" || { echo "base-neutral pieces: $fails failure(s)"; exit 1; }
