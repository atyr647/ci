#!/bin/bash
# The package manager's seam (srcpkgs/ribbon-tools/files/lib/pkg.sh, pkg-update.sh and pkg.tcl), on stand-ins: kit,
# kitd, chroot, dracut, localedef, getent and nm-online on PATH log what they are asked. Checked:
#   1. kit is the one backend: never xbps, even with xbps-install on PATH and a /var/db/xbps in the root, nor when
#      RIBBON_PKG_BACKEND names it; no tool names an xbps command, a Void path or rc.conf;
#   2. kit: install and remove through kit (running system) or kitd --root (a target), the update as kit check;
#   3. no package manager: honest failures, nothing removed, no cache; locales from glibc's SUPPORTED;
#   4. regen_initramfs: dracut for each kernel, the boot menu after;
#   5. pending, postinstall's drivers, later and apps steps, ribbon-gpu install and ribbon-reserve's package cache,
#      all through kit;
#   6. pkg.tcl (the installer): installed, missing and locales, with the real pkg.sh on a fake root and with a
#      stand-in pkg.sh;
#   7. the console keymap: /etc/vconsole.conf only (rc.conf is never read or written), and Ribbon's own packages by
#      make install's record.
set -u
cd "$(dirname "$0")/.." || exit 1
REPO=$PWD
LIB=$REPO/srcpkgs/ribbon-tools/files/lib
BIN=$REPO/srcpkgs/ribbon-tools/files/bin
fails=0
ok() { echo "  ok   $*"; }
fail() { echo "  FAIL $*"; fails=$((fails + 1)); }
check() { local d=$1; shift; if "$@"; then ok "$d"; else fail "$d"; fi; }
T=$(mktemp -d)
[ -n "$T" ] && [ -d "$T" ] || exit 1
trap 'rm -rf "$T"' EXIT
S=$T/stubs LOG=$T/log
mkdir -p "$S"
export STUB_LOG=$LOG STUB_DIR=$T

# ---- stand-ins -----------------------------------------------------------------
for c in ribbon-limine localedef; do
	printf '#!/bin/sh\necho "%s $*" >> "$STUB_LOG"\n' "$c" > "$S/$c"
done
cat > "$S/chroot" <<'EOF'
#!/bin/sh
r=$1; shift
echo "chroot $r" >> "$STUB_LOG"
STUB_ROOT=$r exec "$@"
EOF
# dracut writes its image (under the root the chroot stand-in names), unless told to fail; lsinitrd lists what
# $STUB_DIR/initramfs-lists says (a system of kits' images must hold the /usr view's hook)
cat > "$S/dracut" <<'EOF'
#!/bin/sh
echo "dracut $*" >> "$STUB_LOG"
[ -e "$STUB_DIR/dracut-fails" ] && exit 1
for a in "$@"; do case $a in /*) printf 'image\n' > "${STUB_ROOT:-}$a"; break ;; esac; done
exit 0
EOF
printf '#!/bin/sh\ncat "$STUB_DIR/initramfs-lists" 2>/dev/null\n' > "$S/lsinitrd"
printf '#!/bin/sh\nexit 0\n' > "$S/getent"
printf '#!/bin/sh\nexit 0\n' > "$S/nm-online"
chmod +x "$S"/*
# kit and kitd: they log their words and answer with $KIT_RC
KB=$T/kitbin; mkdir -p "$KB"
printf '#!/bin/sh\necho "kit $*" >> "%s"\nexit "${KIT_RC:-0}"\n' "$LOG" > "$KB/kit"
printf '#!/bin/sh\necho "kitd $*" >> "%s"\nexit "${KIT_RC:-0}"\n' "$LOG" > "$KB/kitd"
# xbps's commands, which nothing may run any more
XB=$T/xbpsbin; mkdir -p "$XB"
for c in xbps-install xbps-query xbps-remove xbps-reconfigure xbps-pkgdb; do
	printf '#!/bin/sh\necho "%s $*" >> "%s"\n' "$c" "$LOG" > "$XB/$c"
done
chmod +x "$KB"/* "$XB"/*
# (a directory that holds kit is replaced by links to its other commands, rather than dropped: on a system of kits,
# kit is in /usr/bin beside sh and bash)
nopm_path() {
	local d f c n=0 out=
	while read -r d; do
		[ -n "$d" ] || continue
		if [ -x "$d/xbps-install" ] || [ -x "$d/kit" ]; then
			n=$((n + 1)); mkdir -p "$T/nopm$n"
			for f in "$d"/*; do
				c=${f##*/}
				case $c in xbps-*|kit) continue ;; esac
				[ -x "$f" ] && ln -s "$f" "$T/nopm$n/$c"
			done
			d=$T/nopm$n
		fi
		out=$out${out:+:}$d
	done <<EOF_PATH
$(printf '%s' "$PATH" | tr ':' '
')
EOF_PATH
	printf '%s' "$out"
}
NPATH=$S:$(nopm_path)   # no package manager
KPATH=$KB:$NPATH        # kit
XPATH=$XB:$NPATH        # xbps's commands, and no kit

seam() { # PATH-to-use, then a bash snippet with pkg.sh sourced
	local p=$1; shift
	PATH=$p RIBBON_ROOT=${ROOT:-} RIBBON_PKG_BACKEND=${BACKEND:-} bash -c '. "$1/pkg.sh"; shift; eval "$*"' _ "$LIB" "$@"
}
logged() { grep -qxF -- "$1" "$LOG"; }
nolog() { ! grep -q -- "$1" "$LOG"; }

# ---- 1. kit is the one backend --------------------------------------------------------
echo "backend"
X=$T/xroot; mkdir -p "$X/var/db/xbps" "$X/etc/xbps.d" "$X/usr/bin"
: > "$X/usr/bin/xbps-install"; chmod +x "$X/usr/bin/xbps-install"
check "xbps-install on PATH: none, not xbps" test "$(seam "$XPATH" pkg_backend)" = none
check "a root with /var/db/xbps and xbps-install: none, not xbps" test "$(ROOT=$X seam "$XPATH" pkg_backend)" = none
check "RIBBON_PKG_BACKEND=xbps: none (kit and none are the only answers)" test "$(BACKEND=xbps seam "$XPATH" pkg_backend)" = none
check "RIBBON_PKG_BACKEND=kit: kit" test "$(BACKEND=kit seam "$NPATH" pkg_backend)" = kit
check "kit on PATH: kit" test "$(seam "$KPATH" pkg_backend)" = kit
: > "$X/usr/bin/kit"; chmod +x "$X/usr/bin/kit"
check "a root with kit, and /var/db/xbps beside it: kit" test "$(ROOT=$X seam "$XPATH" pkg_backend)" = kit
rm -f "$X/usr/bin/kit"
: > "$LOG"
seam "$XPATH" 'pkg_install steam; pkg_remove bolt; pkg_query bolt; pkg_missing bolt; pkg_installed_names; pkg_locales; pkg_cache_dir; pkg_clean_cache' >/dev/null 2>&1
ROOT=$X seam "$XPATH" 'pkg_install steam; pkg_remove bolt; pkg_installed_names; pkg_online_host' >/dev/null 2>&1
check "with xbps's commands on PATH and its database in the root, no xbps command is run" nolog xbps
check "the seam's files name no xbps command, Void path or rc.conf" \
	sh -c "! grep -n -E 'xbps|/var/db|voidlinux|libc-locales|rc\\.conf|/etc/sv|sv2dinit' '$LIB/pkg.sh' '$LIB/pkg-update.sh' '$LIB/pkg.tcl'"
check "no xbps name map (pkg-names.xbps)" test ! -e "$LIB/pkg-names.xbps"
TOOLS="$BIN/postinstall $BIN/pending $BIN/ribbon-gpu $BIN/ribbon-hw $BIN/ribbon-reserve $BIN/ribbon-doctor $BIN/ribbon-update $BIN/ribbon $LIB/common.sh
	srcpkgs/ribbon-installer/files/bin/ribbon-install srcpkgs/ribbon-installer/files/backend/*.tcl"
# shellcheck disable=SC2086
hits=$(grep -nE 'xbps|/var/db/|voidlinux|libc-locales|offline-repo|rc\.conf|sv2dinit' $TOOLS || :)
check "no xbps command, Void path, offline repository or rc.conf in the tools${hits:+: $hits}" test -z "$hits"

# every seam file is installed beside common.sh, by the manifest
for f in "$LIB"/*; do
	b=${f##*/}
	check "lib/$b installed by the manifest" sh -c "grep -qxF 'file 644 usr/lib/ribbon @files/lib/$b' '$REPO/build/install/manifests/ribbon-tools.manifest'"
done

# ---- 2. kit -------------------------------------------------------------------------------
echo "kit"
kitseam() { PATH="$KPATH" RIBBON_PKG_BACKEND=kit bash -c ". '$LIB/common.sh'; . '$LIB/pkg-update.sh'; $1"; }
: > "$LOG"
kitseam 'pkg_install firmware-amd mesa'
check "running system: install is kit grab --yes with the ids as kit names" logged "kit grab --yes firmware-amd mesa"
check "names pass through (there is no map)" test "$(seam "$KPATH" 'pkg_name_map nvidia firmware-amd' | tr '\n' ' ')" = "nvidia firmware-amd "
: > "$LOG"; kitseam 'pkg_remove mesa'
check "remove is kit toss --yes" logged "kit toss --yes mesa"
: > "$LOG"; kitseam 'pkg_upgrade -y'
check "upgrade is kit check --yes (kitd takes the snapshot)" logged "kit check --yes"
kitseam 'pkg_updates'; rc=$?
check "pkg_updates answers 2 (kit's own list has the system's kits)" test "$rc" = 2
check "pkg_versions lists nothing outside kit" test -z "$(kitseam 'pkg_versions')"
KIT_RC=3 kitseam 'pkg_install mesa'; rc=$?
check "kit's exit status is the seam's (a failed grab fails the install)" test "$rc" = 3
KIT_RC=4 kitseam 'pkg_upgrade'; rc=$?
check "a failed system check fails the upgrade" test "$rc" = 4
check "query: cannot tell (2) for what no record covers" sh -c "PATH='$KPATH' bash -c '. \"$LIB/pkg.sh\"; pkg_query bolt'; [ \$? -eq 2 ]"
check "missing: every id no record covers" test "$(seam "$KPATH" 'pkg_missing bolt cups' | tr '\n' ' ')" = "bolt cups "
check "no package cache of Ribbon's to clean (kitd removes what it fetched)" test "$(seam "$KPATH" 'pkg_cache_dir; pkg_clean_cache && echo empty')" = empty
KR=$T/krepos; mkdir -p "$KR"
printf '# Ribbon\nkeys = /etc/kit/trusted-keys\nurl = https://kits.example.org/main\nmirror = https://m2.example.org/x\n' > "$KR/org.ribbon.main.conf"
check "online host: kit's first repository" test "$(RIBBON_KIT_REPOS=$KR seam "$KPATH" pkg_online_host)" = kits.example.org
check "online host: none without a repository url" test -z "$(RIBBON_KIT_REPOS=$T/none seam "$KPATH" pkg_online_host)"
: > "$LOG"; mkdir -p "$T/kroot2/usr/bin"; cp "$KB/kit" "$T/kroot2/usr/bin/kit"
PATH="$NPATH" RIBBON_ROOT="$T/kroot2" RIBBON_PKG_BACKEND=kit RIBBON_KITD=/nonexistent bash -c ". '$LIB/common.sh'; pkg_install mesa" 2>"$T/err"; rc=$?
check "a target root without a kitd here: nothing is run and it says so" sh -c "[ '$rc' != 0 ] && [ ! -s '$LOG' ] && grep -q 'no kitd here' '$T/err'"
PATH="$NPATH" RIBBON_ROOT="$T/kroot2" RIBBON_KITD="$KB/kitd" bash -c ". '$LIB/common.sh'; pkg_install firmware-amd mesa && pkg_remove mesa"; rc=$?
check "a target root with kit: kitd itself puts the kits in (kitd --root ROOT grab ...), and takes them out" sh -c "[ '$rc' = 0 ] && grep -qxF 'kitd --root $T/kroot2 grab firmware-amd mesa' '$LOG' && grep -qxF 'kitd --root $T/kroot2 toss mesa' '$LOG' && ! grep -q '^kit ' '$LOG'"
KIT_RC=4 PATH="$NPATH" RIBBON_ROOT="$T/kroot2" RIBBON_KITD="$KB/kitd" bash -c ". '$LIB/common.sh'; pkg_install mesa"; rc=$?
check "a target root: kitd's exit status is the seam's" test "$rc" = 4
: > "$LOG"; PATH="$NPATH" RIBBON_ROOT="$T/kroot2" bash -c ". '$LIB/common.sh'; . '$LIB/pkg-update.sh'; pkg_upgrade" 2>"$T/err"
check "a target root: the update is the running system's (nothing run)" sh -c "[ ! -s '$LOG' ] && grep -q 'updated on the running system' '$T/err'"

# ---- 3. no package manager ------------------------------------------------------------------
echo "no package manager"
N=$T/plain
mkdir -p "$N/usr/bin" "$N/usr/share/i18n"
printf 'en_US.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8\n' > "$N/usr/share/i18n/SUPPORTED"
: > "$LOG"
check "backend: none" test "$(ROOT=$N seam "$NPATH" pkg_backend)" = none
check "install fails, and says why" sh -c "! PATH='$NPATH' RIBBON_ROOT='$N' bash -c '. \"$LIB/pkg.sh\"; pkg_install steam' 2>'$T/err' && grep -q 'no package manager' '$T/err'"
check "query: cannot tell (2)" sh -c "PATH='$NPATH' RIBBON_ROOT='$N' bash -c '. \"$LIB/pkg.sh\"; pkg_query bolt'; [ \$? -eq 2 ]"
check "missing: every id" test "$(ROOT=$N seam "$NPATH" 'pkg_missing bolt cups' | tr '\n' ' ')" = "bolt cups "
check "remove: refused, nothing run" sh -c "! PATH='$NPATH' RIBBON_ROOT='$N' bash -c '. \"$LIB/pkg.sh\"; pkg_remove installer' 2>/dev/null"
check "no cache, cleanup does nothing" test "$(ROOT=$N seam "$NPATH" 'pkg_cache_dir; pkg_clean_cache && echo empty')" = empty
check "no online host" test -z "$(ROOT=$N seam "$NPATH" pkg_online_host)"
: > "$LOG"; PATH="$NPATH" bash -c ". '$LIB/common.sh'; . '$LIB/pkg-update.sh'; pkg_upgrade -y" 2>"$T/err"; rc=$?
check "upgrade: nothing to do, said so" sh -c "[ '$rc' = 0 ] && [ ! -s '$LOG' ] && grep -q 'no package manager' '$T/err'"
check "locales from glibc's SUPPORTED" test "$(ROOT=$N seam "$NPATH" pkg_locales | tr '\n' ' ')" = "en_US.UTF-8 de_DE.UTF-8 "
cp "$N/usr/share/i18n/SUPPORTED" "$T/SUPPORTED.deb"
printf '# glibc localedata\nSUPPORTED-LOCALES=\\\nen_US.UTF-8/UTF-8 \\\nde_DE/ISO-8859-1 \\\nsr_RS@latin/UTF-8 \\\n' > "$N/usr/share/i18n/SUPPORTED"
check "locales from SUPPORTED in glibc's own form (LOCALE/CHARSET \\, as Arch has it)" test "$(ROOT=$N seam "$NPATH" pkg_locales | tr '\n' ' ')" = "en_US.UTF-8 de_DE sr_RS@latin "
cp "$T/SUPPORTED.deb" "$N/usr/share/i18n/SUPPORTED"
mkdir -p "$N/etc/default"; printf '#en_GB.UTF-8 UTF-8\n' > "$N/etc/default/libc-locales"
check "locales: /etc/default/libc-locales is not read" test "$(ROOT=$N seam "$NPATH" pkg_locales | tr '\n' ' ')" = "en_US.UTF-8 de_DE.UTF-8 "
: > "$N/usr/bin/localedef"; chmod +x "$N/usr/bin/localedef"
ROOT=$N seam "$NPATH" 'pkg_locale_enable de_DE.UTF-8'
check "locale enable: glibc's localedef in the root" logged "localedef -i de_DE -c -f UTF-8 de_DE.UTF-8"
check "locale enable: libc-locales untouched" test "$(cat "$N/etc/default/libc-locales")" = "#en_GB.UTF-8 UTF-8"
: > "$N/usr/bin/kit"; chmod +x "$N/usr/bin/kit"
ROOT=$N seam "$NPATH" 'pkg_locale_enable de_DE.UTF-8'
check "locale enable on a system of kits: /var/lib/locale made (its glibc's complocaledir)" test -d "$N/var/lib/locale"
rm -f "$N/usr/bin/kit"

# ---- 4. regen_initramfs -------------------------------------------------------------
echo "initramfs"
K=$T/kroot
mkdir -p "$K/usr/lib/modules/6.18.2_1" "$K/usr/lib/modules/6.12.60_1" "$K/usr/lib/modules/6.9.1_1/extra" "$K/etc/default" "$K/boot"
: > "$K/usr/lib/modules/6.18.2_1/modules.dep"; : > "$K/usr/lib/modules/6.12.60_1/modules.dep"
: > "$K/boot/vmlinuz-6.18.2_1"; echo kernel-6.12 > "$K/usr/lib/modules/6.12.60_1/vmlinuz"   # the image on /boot, or beside the modules
mkdir -p "$K/usr/lib/modules/6.6.1_1"; : > "$K/usr/lib/modules/6.6.1_1/modules.dep"   # a removed kernel's leftovers
printf 'BOOTLOADER=limine\n' > "$K/etc/default/ribbon-boot"
regen() { PATH=$1 RIBBON_ROOT=$K bash -c '. "$1/common.sh"; regen_initramfs' _ "$LIB" 2>"$T/err"; }
: > "$LOG"; regen "$KPATH"
check "dracut for each installed kernel, written beside its name and renamed in" sh -c "grep -qxF 'dracut -q --force /boot/.initramfs-6.18.2_1.new 6.18.2_1' '$LOG' && grep -qxF 'dracut -q --force /boot/.initramfs-6.12.60_1.new 6.12.60_1' '$LOG' && [ -s '$K/boot/initramfs-6.18.2_1.img' ] && [ -s '$K/boot/initramfs-6.12.60_1.img' ] && [ ! -e '$K/boot/.initramfs-6.18.2_1.new' ]"
check "an image only beside its modules (a kernel kit) is put on /boot for the menu; one there already is left" sh -c "[ \"\$(cat '$K/boot/vmlinuz-6.12.60_1' 2>/dev/null)\" = kernel-6.12 ] && [ ! -s '$K/boot/vmlinuz-6.18.2_1' ] && [ -z \"\$(ls -A '$K/boot' | grep '^\\.')\" ]"
# a system of kits: an image without the hook that mounts /usr is not put in place (dracut said 0 with a cp that
# could not keep extended attributes, and left the hook out)
mkdir -p "$K/var/lib/kit/system/usr"; echo 1 > "$K/var/lib/kit/system/usr/current"; echo old > "$K/boot/initramfs-6.18.2_1.img"
printf 'usr/lib/dracut/hooks/pre-pivot/50-ribbon-usrview.sh\n' > "$T/initramfs-lists"
: > "$LOG"; regen "$KPATH"
check "a system of kits: an image with the /usr view's hook replaces the old one" sh -c "[ \"\$(cat '$K/boot/initramfs-6.18.2_1.img')\" = image ]"
echo old > "$K/boot/initramfs-6.18.2_1.img"; printf 'usr/lib/modules/x\n' > "$T/initramfs-lists"
: > "$LOG"; regen "$KPATH"
check "a system of kits: an image without the hook is not put in place (the old one stays) and it is said" sh -c "[ \"\$(cat '$K/boot/initramfs-6.18.2_1.img')\" = old ] && [ -z \"\$(ls -A '$K/boot' | grep '^\\.')\" ] && grep -q 'initramfs rebuild failed for 6.18.2_1' '$T/err'"
rm -rf "$K/var/lib/kit" "$T/initramfs-lists"
check "a modules folder without a kernel (6.9.1_1) is left alone" nolog "6.9.1_1"
check "a removed kernel's modules.dep without its image (6.6.1_1) is left alone" nolog "6.6.1_1"
check "nothing but dracut and the boot menu run" nolog xbps
check "Limine not set up yet: its menu is not touched" nolog ribbon-limine
: > "$K/etc/default/ribbon-limine"
: > "$LOG"; regen "$NPATH"
check "without kit too; then the Limine menu, as kernel-changed does" sh -c "grep -q '^dracut ' '$LOG' && grep -qxF 'ribbon-limine update' '$LOG'"

# ---- 5. the tools ----------------------------------------------------------------------
echo "tools"
Q=$T/q BD=$T/boot.d
pend() { PATH=$1 RIBBON_LIB=$LIB RIBBON_PENDING_DIR=$Q RIBBON_PENDING_LOG=$T/pending.log RIBBON_BOOTD=$BD \
	RIBBON_PKG_BACKEND=${BACKEND:-} bash "$BIN/pending" "${@:2}"; }
pend "$KPATH" add pkg mesa nvidia
check "pending add pkg: queued, and the service enabled" sh -c "[ \"\$(cat '$Q/pkg')\" = 'mesa nvidia' ] && [ -L '$BD/ribbon-pending' ]"
check "pending add xbps: refused" sh -c "! PATH='$KPATH' RIBBON_LIB='$LIB' RIBBON_PENDING_DIR='$Q' RIBBON_BOOTD='$BD' bash '$BIN/pending' add xbps foo 2>/dev/null"
if [ "$(id -u)" -eq 0 ]; then
	: > "$LOG"; pend "$KPATH" run
	check "pending run: the queue through the seam (kit grab)" sh -c "grep -qxF 'kit grab --yes mesa nvidia' '$LOG' && [ ! -e '$Q/pkg' ]"
	check "pending run: everything done, the service disabled" sh -c "[ ! -e '$BD/ribbon-pending' ] && grep -q 'all pending jobs done' '$T/pending.log'"
	pend "$NPATH" add pkg steam
	BACKEND=none pend "$NPATH" run
	check "pending run without a package manager: the job stays queued" sh -c "[ \"\$(cat '$Q/pkg')\" = steam ] && [ -L '$BD/ribbon-pending' ]"
	rm -rf "$Q" "$BD"
else
	echo "  skip pending run (needs root)"
fi
post() { PATH=$1 RIBBON_LIB=$LIB RIBBON_PENDING=$T/pending-stub bash "$BIN/postinstall" "${@:2}"; }
printf '#!/bin/sh\necho "pending $*" >> "$STUB_LOG"\n' > "$T/pending-stub"; chmod +x "$T/pending-stub"
: > "$LOG"; post "$KPATH" drivers "firmware-amd broadcom-wl cups" "" >/dev/null
check "postinstall drivers: what is missing, through kit" logged "kit grab --yes firmware-amd broadcom-wl cups"
: > "$LOG"; KIT_RC=3 post "$KPATH" drivers "broadcom-wl cups" "" >/dev/null
check "postinstall drivers: what can't be had now is queued, by id" logged "pending add pkg broadcom-wl cups"
: > "$LOG"; post "$KPATH" later "steam bolt" "com.discordapp.Discord" >/dev/null
check "postinstall later: the missing apps queued, Flatpaks too" sh -c "grep -qxF 'pending add pkg steam bolt' '$LOG' && grep -qxF 'pending add flatpak com.discordapp.Discord' '$LOG'"
: > "$LOG"; post "$KPATH" apps "steam" >/dev/null
check "postinstall apps: installed now" logged "kit grab --yes steam"
: > "$LOG"; post "$NPATH" apps "steam" >/dev/null 2>&1
check "postinstall apps without a package manager: queued for later" logged "pending add pkg steam"
G=$T/groot
mkdir -p "$G/usr/bin" "$G/etc/default" "$G/usr/lib/modules/6.18.2_1"
cp "$KB/kit" "$G/usr/bin/kit"
: > "$G/usr/lib/modules/6.18.2_1/modules.dep"; mkdir -p "$G/boot"; : > "$G/boot/vmlinuz-6.18.2_1"
if [ "$(id -u)" -eq 0 ]; then
	: > "$LOG"
	PATH=$NPATH RIBBON_LIB=$LIB RIBBON_ROOT=$G RIBBON_KITD=$KB/kitd bash "$BIN/ribbon-gpu" install amd >"$T/gpu.out" 2>&1
	check "ribbon-gpu install amd: kitd puts the ids' kits into the target" \
		sh -c "grep -qE \"^kitd --root $G grab firmware-amd mesa mesa-vulkan-amd( microcode-intel)? va-amd\$\" '$LOG' || { cat '$LOG' '$T/gpu.out'; false; }"
	check "ribbon-gpu install: the initramfs rebuilt with dracut" sh -c "grep -qxF 'dracut -q --force /boot/.initramfs-6.18.2_1.new 6.18.2_1' '$LOG' && [ -s '$G/boot/initramfs-6.18.2_1.img' ]"
else
	echo "  skip ribbon-gpu install (needs root)"
fi
check "ribbon-gpu packages: ids" test "$(RIBBON_LIB=$LIB bash "$BIN/ribbon-gpu" packages nvidia)" = "nvidia va-nvidia vulkan-loader"
if [ "$(id -u)" -eq 0 ]; then
	R=$T/root; mkdir -p "$R/var/cache/xbps"; head -c 5000 /dev/zero > "$R/var/cache/xbps/a-1_1.x86_64.xbps"
	: > "$LOG"
	PATH=$XPATH RIBBON_LIB=$LIB RIBBON_ROOT=$R RESERVE_STATE_DIR=$T/st bash "$BIN/ribbon-reserve" cleanup pkgcache >/dev/null 2>&1
	check "ribbon-reserve cleanup pkgcache: nothing run (xbps's commands on PATH)" nolog xbps
	check "ribbon-reserve state: no package cache (an xbps cache in the root is not counted)" grep -qx 'pkgcache=0' "$T/st/reserve"
else
	echo "  skip ribbon-reserve cleanup (needs root)"
fi

# ---- 7. the console keymap; Ribbon's own packages ---------------------------------------------
echo "keymap, records"
K=$T/kmroot; mkdir -p "$K/etc" "$K/var/db/xbps"
printf '# void-runit\nKEYMAP="es"\nHARDWARECLOCK="UTC"\n' > "$K/etc/rc.conf"
cp "$K/etc/rc.conf" "$T/rc.conf.before"
check "keymap: us when vconsole.conf says nothing (rc.conf's KEYMAP is not read, even with /var/db/xbps)" test "$(ROOT=$K seam "$XPATH" pkg_console_keymap)" = us
ROOT=$K seam "$XPATH" 'pkg_console_keymap de-latin1'
check "keymap written: /etc/vconsole.conf, and rc.conf untouched" sh -c "[ \"\$(cat '$K/etc/vconsole.conf')\" = KEYMAP=de-latin1 ] && cmp -s '$K/etc/rc.conf' '$T/rc.conf.before'"
printf 'FONT=ter-v16n\nKEYMAP=us\n' > "$K/etc/vconsole.conf"
ROOT=$K seam "$NPATH" 'pkg_console_keymap fr'
check "keymap: an existing vconsole.conf keeps its font" sh -c "[ \"\$(tr '\n' ' ' < '$K/etc/vconsole.conf')\" = 'FONT=ter-v16n KEYMAP=fr ' ]"
check "keymap read back: vconsole.conf's" test "$(ROOT=$K seam "$NPATH" pkg_console_keymap)" = fr
rm -f "$K/etc/vconsole.conf"
check "keymap: a name with shell or sed characters is refused" sh -c "! RIBBON_ROOT='$K' PATH='$NPATH' bash '$LIB/pkg.sh' keymap 'us/../x' 2>/dev/null && [ ! -e '$K/etc/vconsole.conf' ]"
RIBBON_ROOT=$K PATH=$NPATH bash "$LIB/pkg.sh" keymap uk
check "pkg.sh keymap (the installer's): vconsole.conf only, rc.conf untouched" sh -c "[ \"\$(cat '$K/etc/vconsole.conf')\" = KEYMAP=uk ] && cmp -s '$K/etc/rc.conf' '$T/rc.conf.before'"


# Ribbon's own packages by make install's record (build/install/install.sh), on a base without a package manager
M=$T/mk; mkdir -p "$M/etc"
if O=$T/nobuild RECORD=$T/rec DESTDIR=$M sh build/install/install.sh install ribbon-installer >/dev/null 2>"$T/mk.err"; then
	mkdir -p "$M/usr/share/applications"; : > "$M/usr/share/applications/other.desktop"   # another package's
	rec=$M/var/lib/ribbon/installed/ribbon-installer.files
	check "make install leaves its record on the target (the paths as that system sees them)" sh -c "[ \"\$(head -n1 '$rec')\" = '# DESTDIR=' ] && grep -qxF 'f /usr/bin/ribbon-install' '$rec' && ! grep -qF '$M' '$rec'"
	check "query: Ribbon's installer is installed by its record (no package manager)" sh -c "PATH='$NPATH' RIBBON_ROOT='$M' bash -c '. \"$LIB/pkg.sh\"; pkg_query installer'"
	check "missing: not the recorded installer, still the rest" test "$(ROOT=$M seam "$NPATH" 'pkg_missing installer cups' | tr '\n' ' ')" = "cups "
	ROOT=$M seam "$NPATH" 'pkg_remove installer'; rc=$?
	left=$(cd "$M" && find . ! -type d | sort | tr '\n' ' ')
	check "remove: by the record, every file and the record gone, another package's left (exit $rc; left: $left)" \
		test "$rc:$left" = "0:./usr/share/applications/other.desktop "
	check "remove: the directories it made and left empty are gone" sh -c "[ ! -e '$M/usr/lib/ribbon/installer-backend' ] && [ ! -e '$M/var/lib/ribbon/installed' ] && [ -d '$M/usr/share/applications' ]"
	check "after the removal: no record, so nothing to tell (2)" sh -c "PATH='$NPATH' RIBBON_ROOT='$M' bash -c '. \"$LIB/pkg.sh\"; pkg_query installer'; [ \$? -eq 2 ]"
	check "postinstall live-cleanup drops the installer through the seam (pkg_query, pkg_remove)" sh -c "grep -q 'local drop=\"installer\"' '$BIN/postinstall' && grep -q 'pkg_query \"\$p\" || continue' '$BIN/postinstall' && grep -q 'pkg_remove \"\$p\"' '$BIN/postinstall'"
else
	sed 's/^/       /' "$T/mk.err"; fail "make install of ribbon-installer into a scratch root"
fi
check "pkg-names.ribbon names the installer's package, and every name is a package of this repository" sh -c "awk 'sub(/#.*/, \"\") >= 0 && NF == 2 { print \$2 }' '$LIB/pkg-names.ribbon' | while read -r p; do [ -f \"build/install/manifests/\$p.manifest\" ] || exit 1; done && grep -qE '^installer[[:space:]]+ribbon-installer\$' '$LIB/pkg-names.ribbon'"

# ---- 6. pkg.tcl ------------------------------------------------------------------------
echo "pkg.tcl"
cat > "$T/stub-pkg.sh" <<'EOF'
case "$1" in
	map) echo "mesa mesa-dri mesa-dri-32bit"; echo "firmware-amd linux-firmware-amd" ;;
	installed) printf 'mesa-dri\nmesa-dri-32bit\n' ;;
	locales) printf 'en_GB.UTF-8\n' ;;
esac
EOF
out=$(PATH=$XPATH tclsh8.6 <<EOF
source $LIB/pkg.tcl
puts [list [::rbpkg::has $X microcode-intel] [::rbpkg::missing $X {firmware-network cups}] [::rbpkg::locales $N]]
set env(RIBBON_PKG) $T/stub-pkg.sh
::rbpkg::reset
puts [list [::rbpkg::has $N mesa] [::rbpkg::missing $N {mesa firmware-amd}] [::rbpkg::locales $N]]
EOF
)
check "pkg.tcl with the real seam on a root with /var/db/xbps: nothing known as installed, glibc's locales" test "$(echo "$out" | sed -n 1p)" = "0 {firmware-network cups} {en_US.UTF-8 de_DE.UTF-8}"
check "pkg.tcl with a stand-in seam: its map and its installed list" test "$(echo "$out" | sed -n 2p)" = "1 firmware-amd en_GB.UTF-8"

[ "$fails" -eq 0 ] || { echo "package seam: $fails failure(s)"; exit 1; }
echo "package seam: all checks passed"
