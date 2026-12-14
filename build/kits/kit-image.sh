#!/bin/sh
# kit-image.sh - a system made of kits and nothing else, made bootable and booted in QEMU (docs/RECIPES.md, "An image
# from kits"). Nothing of the host goes into it: the root is kitd's (kit-rootfs.sh), its /usr is the merged view of the
# kits, its initramfs is built inside it by the kits' own dracut with Ribbon's module that mounts the view
# (90ribbon-usrview), and the filesystem is made by the kits' own mke2fs.
#
#   build/kits/kit-image.sh OUT DIR      (root) from the kits kit-set.sh built in OUT: DIR/root.ext4, DIR/vmlinuz,
#                                        DIR/initramfs.img
#   build/kits/kit-image.sh boot DIR     boot it in QEMU: DIR/serial.log, DIR/result.txt (one line per check, then
#                                        "RESULT kit-image: ok (N checks)" or "FAILED (...)"); exit 0 only when ok
#   build/kits/kit-image.sh install DIR  (root; a desktop image) install it onto a disk with Ribbon's installer and boot
#                                        the disk alone under UEFI (install_desktop below)
#
# KIT_IMAGE_RELEASE=DIR signs them with the release keys in DIR instead (build/release/make-keys.sh; its trusted-keys must
# be the list ribbon-kit ships): the image people install (build/kits/kit-usb.sh). Its repository is kept in
# DIR/work/repo, to be published (build/release/publish.sh); a test image's is removed.
# Otherwise this is a TEST image: the kits are signed here with the test keys (tests/fixtures/kittrust, or KIT_IMAGE_KEYS: a
# directory with test-root, test-system and test-index .key/.pub), which no machine trusts, and its services are this
# script's own three (mount what is missing, udevd, a probe that reports on the serial console and powers off):
# Ribbon's own services come with Ribbon's own kits, whose needs are not all kits yet. It shows that the kits make a
# system that boots: kernel, initramfs, the view mounted before the switch to the real root, dinit as PID 1, udev,
# accounts, a clean shutdown.
#
# KIT_IMAGE_SYSTEM=desktop makes Ribbon's own system instead, from Ribbon's kits (ribbon-desktop, ribbon-installer and
# what they need: ribbon-dinit's init and services, ribbon-kit's dracut module): the live session the ISO boots to,
# with the live files (build/live-rootfs: the anon account logged straight in, the installer offered) and the live
# system's probe (ci-probe, started by dinit), held to these checks (the USB image's boots, build/kits/kit-usb.sh, too): dinit
# as PID 1, dbus, elogind, greetd, NetworkManager, polkit answering, anon's labwc session with the shell, the wallpaper,
# the installer and PipeWire, no failed service, a screenshot. `boot` then writes DIR/result.txt from the probe's
# "RIBBON-CI" lines and DIR/session.png from its screenshot, and stops the machine when the probe is done.
# KIT_IMAGE_KITS names the kits to install (short names; what they need comes with them). Environment otherwise as
# kit-rootfs.sh's and kitd's (KITFMT_MK4TCL, TCLLIBPATH for Mk4tcl; KIT_EROFS_MIN). BOOT_SECONDS bounds the boot (600).
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
die() { echo "kit-image: $*" >&2; exit 1; }
SYSTEM=${KIT_IMAGE_SYSTEM:-test}
case $SYSTEM in test | desktop) ;; *) die "KIT_IMAGE_SYSTEM=$SYSTEM: test or desktop" ;; esac
DESKTOP_KITS="kernel ribbon-desktop ribbon-installer"
[ "$SYSTEM" = test ] || KIT_IMAGE_KITS=${KIT_IMAGE_KITS:-$DESKTOP_KITS}
KITS=${KIT_IMAGE_KITS:-kernel base-files glibc bash coreutils util-linux kmod eudev dinit shadow procps-ng iproute2 e2fsprogs btrfs-progs dosfstools dracut cpio erofs-utils less sed grep gawk findutils diffutils tar gzip xz bzip2 zstd file which tzdata iana-etc linux-pam sudo dbus ca-certificates openssl kbd dash iputils labwc tk font-jetbrains-mono elogind turnstile polkit}

boot() {
	d=$1
	for f in root.ext4 vmlinuz initramfs.img; do [ -f "$d/$f" ] || die "no $d/$f (kit-image.sh OUT DIR makes it)"; done
	command -v qemu-system-x86_64 >/dev/null 2>&1 || die "no qemu-system-x86_64"
	[ "$(cat "$d/system" 2>/dev/null)" != desktop ] || { boot_desktop "$d"; return $?; }
	kvm=; [ -w /dev/kvm ] && kvm="-enable-kvm -cpu host"
	# a copy: the boot writes to its root
	cp --reflink=auto "$d/root.ext4" "$d/boot.ext4"
	# shellcheck disable=SC2086
	timeout "${BOOT_SECONDS:-600}" qemu-system-x86_64 $kvm -m 2048 -smp 2 -nographic -no-reboot \
		-kernel "$d/vmlinuz" -initrd "$d/initramfs.img" -drive "file=$d/boot.ext4,if=virtio,format=raw" \
		-append "root=/dev/vda rw init=/usr/bin/dinit console=ttyS0 panic=-1 loglevel=4 rd.shell=0 rd.emergency=halt" \
		> "$d/serial.log" 2>&1 || :
	rm -f "$d/boot.ext4"
	tr -d '\r' < "$d/serial.log" | sed -n 's/^.*\(KITIMG .*\)$/\1/p' > "$d/result.txt"
	fails=$(grep -c '^KITIMG FAIL' "$d/result.txt" || :); oks=$(grep -c '^KITIMG ok' "$d/result.txt" || :)
	if ! grep -q '^KITIMG done' "$d/result.txt"; then v="FAILED (the probe did not finish: see $d/serial.log)"
	elif [ "$fails" != 0 ]; then v="FAILED ($(sed -n 's/^KITIMG FAIL //p' "$d/result.txt" | tr '\n' ';'))"
	elif ! grep -aq 'reboot: Power down' "$d/serial.log"; then v="FAILED (the system did not power itself off)"
	else v="ok ($oks checks)"; fi
	echo "RESULT kit-image: $v" | tee -a "$d/result.txt"
	case $v in ok*) return 0 ;; *) return 1 ;; esac
}

# the desktop: the machine the ISO's boot test gives it (q35, a virtio display, a network), the probe's lines on the
# first serial port; stopped when the probe says done, or at BOOT_SECONDS (1800: without KVM the session takes long)
boot_desktop() {
	d=$1
	# without KVM, QEMU's default processor: with -cpu max (AVX-512 emulated) the btrfs module's RAID6 speed test held a
	# CPU for minutes at early-kmods (soft lockup, 11 Dec)
	accel="-accel tcg"; [ -w /dev/kvm ] && accel="-accel kvm -cpu host"
	cp --reflink=auto "$d/root.ext4" "$d/boot.ext4"
	rm -f "$d/serial.log" "$d/session.png"
	# shellcheck disable=SC2086
	qemu-system-x86_64 $accel -m 4096 -smp 4 -machine q35 -no-reboot \
		-kernel "$d/vmlinuz" -initrd "$d/initramfs.img" -drive "file=$d/boot.ext4,if=virtio,format=raw" \
		-device virtio-vga -display none -device virtio-rng-pci -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
		-serial "file:$d/serial.log" \
		-append "root=/dev/vda rw init=/usr/lib/ribbon/init console=tty0 console=ttyS0,115200 loglevel=4 rd.shell=0 rd.emergency=halt ribbon.ci=1 ${KIT_IMAGE_APPEND:-}" \
		>"$d/qemu.log" 2>&1 &
	q=$!
	t=0
	while [ "$t" -lt "${BOOT_SECONDS:-1800}" ] && kill -0 "$q" 2>/dev/null; do
		grep -aq 'RIBBON-CI done' "$d/serial.log" 2>/dev/null && break
		sleep 10; t=$((t + 10))
	done
	kill "$q" 2>/dev/null || :; wait "$q" 2>/dev/null || :
	# (KIT_IMAGE_APPEND: more for the kernel's command line.) KIT_IMAGE_KEEP_DISK=1 keeps the disk as the boot left it (DIR/boot.ext4: its logs, to look into a failure)
	[ "${KIT_IMAGE_KEEP_DISK:-}" = 1 ] || rm -f "$d/boot.ext4"
	verdict "$d/serial.log" "$d/result.txt" "$d/session.png" "done" "kit-image desktop" "${BOOT_SECONDS:-1800}"
}

# verdict SERIAL RESULT PNG END LABEL SECONDS: the probe's lines of SERIAL into RESULT, its screenshot into PNG, and
# "RESULT LABEL: ok (N checks, after T s)" when the line "RIBBON-CI END" came (within SECONDS) and no check failed
verdict() {
	tr -d '\r' < "$1" | sed -n 's/^.*\(RIBBON-CI \(ok\|FAIL\|info\|done\|install-done\).*\)$/\1/p' > "$2"
	tr -d '\r' < "$1" | sed -n '/RIBBON-CI-SHOT-BEGIN/,/RIBBON-CI-SHOT-END/p' | sed '1d;$d' | base64 -d > "$3" 2>/dev/null || rm -f "$3"
	[ -s "$3" ] || rm -f "$3"
	fails=$(grep -c '^RIBBON-CI FAIL' "$2" || :); oks=$(grep -c '^RIBBON-CI ok' "$2" || :)
	if ! grep -q "^RIBBON-CI $4\$" "$2"; then v="FAILED (the probe did not finish within $6 s: see $1)"
	elif [ "$fails" != 0 ]; then v="FAILED ($(sed -n 's/^RIBBON-CI FAIL *//p' "$2" | tr '\n' ';'))"
	else v="ok ($oks checks, after ${t:-?} s)"; fi
	echo "RESULT $5: $v" | tee -a "$2"
	case $v in ok*) return 0 ;; *) return 1 ;; esac
}

# install DIR: the desktop image installs Ribbon onto a disk with the real installer, and the disk then boots on its own.
# Two QEMU runs under UEFI firmware (OVMF; KIT_IMAGE_OVMF_CODE, KIT_IMAGE_OVMF_VARS name others), the machine of boot:
#   1. the image, with an empty 40 GiB disk beside it (DIR/disk.raw): guest/install-to-disk, started by dinit, runs
#      ribbon-install onto it (btrfs, Limine, zram, the account tester logged in automatically) and powers off.
#      DIR/install.log (serial), DIR/install.txt; bounded by INSTALL_SECONDS (7200).
#   2. the disk alone, through the firmware and the boot loader the installer put on it: the probe (ci-probe, as tester,
#      with the installed system's own checks) reports. DIR/installed.log, DIR/installed.txt, DIR/installed.png;
#      bounded by BOOT_SECONDS (1800).
# DIR/install-result.txt has both verdicts; exit 0 only when both are ok. KIT_IMAGE_KEEP_DISK=1 keeps DIR/disk.raw.
# KIT_IMAGE_INSTALL_PASSPHRASE=WORDS: the installer encrypts the root with it (LUKS2), and in run 2 the host answers the
# boot's passphrase prompt on the serial console (a socket QEMU waits on; its output still goes to DIR/installed.log).
install_desktop() {
	d=$1
	[ "$(cat "$d/system" 2>/dev/null)" = desktop ] || die "$d is not a desktop image (KIT_IMAGE_SYSTEM=desktop makes one)"
	[ "$(id -u)" = 0 ] || die "root puts the install service into the image's disk (a loop mount)"
	code=${KIT_IMAGE_OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}; vars=${KIT_IMAGE_OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}
	[ -r "$code" ] && [ -r "$vars" ] || die "no UEFI firmware ($code, $vars)"
	command -v qemu-system-x86_64 >/dev/null 2>&1 || die "no qemu-system-x86_64"
	accel="-accel tcg"; [ -w /dev/kvm ] && accel="-accel kvm -cpu host"
	rm -f "$d/install.log" "$d/installed.log" "$d/install.txt" "$d/installed.txt" "$d/installed.png" "$d/install-result.txt"
	cp --reflink=auto "$d/root.ext4" "$d/live.ext4"
	# the install service, and the probe as this tree has it, in the live system's disk
	m=$d/live.mnt; mkdir -p "$m"
	mount -o loop "$d/live.ext4" "$m" || die "cannot mount $d/live.ext4"
	install -m755 "$ROOT/build/kits/guest/install-to-disk" "$m/etc/kit-image/install-to-disk"
	install -m755 "$ROOT/build/live-rootfs/usr/lib/ribbon/ci-probe" "$m/etc/kit-image/ci-probe"
	rm -f "$m/etc/kit-image/install-passphrase"
	if [ -n "${KIT_IMAGE_INSTALL_PASSPHRASE:-}" ]; then
		(umask 077; printf '%s' "$KIT_IMAGE_INSTALL_PASSPHRASE" > "$m/etc/kit-image/install-passphrase")
	fi
	printf '%s\n' '# CI only (build/kits/kit-image.sh install): install Ribbon onto /dev/vdb' 'type = process' \
		'command = /etc/kit-image/install-to-disk' 'restart = false' 'depends-on: loginready' > "$m/etc/dinit.d/ribbon-ci-install"
	ln -sfn ../ribbon-ci-install "$m/etc/dinit.d/boot.d/ribbon-ci-install"
	umount "$m"; rmdir "$m"
	rm -f "$d/disk.raw"; truncate -s 40G "$d/disk.raw"
	cp "$vars" "$d/vars.fd"
	fw="-drive if=pflash,format=raw,readonly=on,file=$code -drive if=pflash,format=raw,file=$d/vars.fd"
	net="-device virtio-vga -display none -device virtio-rng-pci -netdev user,id=n0 -device virtio-net-pci,netdev=n0"
	# 1: the live system installs
	# shellcheck disable=SC2086
	qemu-system-x86_64 $accel -m 4096 -smp 4 -machine q35 -no-reboot $fw \
		-kernel "$d/vmlinuz" -initrd "$d/initramfs.img" \
		-drive "file=$d/live.ext4,if=virtio,format=raw" -drive "file=$d/disk.raw,if=virtio,format=raw" $net \
		-serial "file:$d/install.log" \
		-append "root=/dev/vda rw init=/usr/lib/ribbon/init console=tty0 console=ttyS0,115200 loglevel=4 rd.shell=0 rd.emergency=halt" \
		>"$d/qemu.log" 2>&1 &
	q=$!; t=0
	while [ "$t" -lt "${INSTALL_SECONDS:-7200}" ] && kill -0 "$q" 2>/dev/null; do
		grep -aq 'RIBBON-CI install-done' "$d/install.log" 2>/dev/null && { sleep 20; break; }
		sleep 10; t=$((t + 10))
	done
	kill "$q" 2>/dev/null || :; wait "$q" 2>/dev/null || :
	rm -f "$d/live.ext4"
	r1=0; verdict "$d/install.log" "$d/install.txt" "$d/install.png" install-done "kit-image install" "${INSTALL_SECONDS:-7200}" || r1=1
	r2=1
	if [ $r1 = 0 ]; then
		# 2: the installed disk on its own, as the firmware finds it
		ser="file:$d/installed.log"; answer=
		if [ -n "${KIT_IMAGE_INSTALL_PASSPHRASE:-}" ]; then
			rm -f "$d/serial.sock" "$d/installed.log"
			ser="chardev:ser0 -chardev socket,id=ser0,path=$d/serial.sock,server=on,wait=on"
		fi
		# shellcheck disable=SC2086
		qemu-system-x86_64 $accel -m 4096 -smp 4 -machine q35 -no-reboot $fw \
			-drive "file=$d/disk.raw,if=virtio,format=raw" $net -serial $ser >>"$d/qemu.log" 2>&1 &
		q=$!; t=0
		if [ -n "${KIT_IMAGE_INSTALL_PASSPHRASE:-}" ]; then
			# the console's reader: everything into the log; each passphrase prompt (at most 3) answered
			python3 - "$d/serial.sock" "$d/installed.log" <<-'PY' &
				import os, re, socket, sys, time
				path, log = sys.argv[1], sys.argv[2]
				pw = os.environ["KIT_IMAGE_INSTALL_PASSPHRASE"].encode()
				for _ in range(300):
				    if os.path.exists(path): break
				    time.sleep(0.1)
				s = socket.socket(socket.AF_UNIX); s.connect(path)
				tail, answered = b"", 0
				with open(log, "ab", buffering=0) as f:
				    while True:
				        b = s.recv(4096)
				        if not b: break
				        f.write(b); tail = (tail + b)[-400:]
				        if answered < 3 and re.search(rb"[Pp]assphrase[^\n]*: *$", tail):
				            time.sleep(0.5); s.sendall(pw + b"\r"); answered += 1; tail = b""
				            f.write(b"\nRIBBON-CI info the host typed the passphrase at the boot's prompt\n")
			PY
			answer=$!
		fi
		while [ "$t" -lt "${BOOT_SECONDS:-1800}" ] && kill -0 "$q" 2>/dev/null; do
			grep -aq 'RIBBON-CI done' "$d/installed.log" 2>/dev/null && break
			sleep 10; t=$((t + 10))
		done
		kill "$q" 2>/dev/null || :; wait "$q" 2>/dev/null || :
		[ -z "$answer" ] || { kill "$answer" 2>/dev/null || :; wait "$answer" 2>/dev/null || :; rm -f "$d/serial.sock"; }
		r2=0; verdict "$d/installed.log" "$d/installed.txt" "$d/installed.png" "done" "kit-image installed" "${BOOT_SECONDS:-1800}" || r2=1
	else
		echo "RESULT kit-image installed: not booted (the install failed)" > "$d/installed.txt"
	fi
	[ "${KIT_IMAGE_KEEP_DISK:-}" = 1 ] || rm -f "$d/disk.raw"
	grep -h '^RESULT' "$d/install.txt" "$d/installed.txt" > "$d/install-result.txt"
	[ $r1 = 0 ] && [ $r2 = 0 ]
}

if [ "${1:-}" = boot ]; then [ $# -eq 2 ] || die "usage: kit-image.sh boot DIR"; boot "$(cd "$2" && pwd)"; exit $?; fi
if [ "${1:-}" = install ]; then [ $# -eq 2 ] || die "usage: kit-image.sh install DIR"; install_desktop "$(cd "$2" && pwd)"; exit $?; fi
[ $# -eq 2 ] || die "usage: kit-image.sh OUT DIR | kit-image.sh boot DIR | kit-image.sh install DIR"
[ "$(id -u)" = 0 ] || die "root makes an image (loop devices, mounts, chroot)"
OUT=$(cd "$1" 2>/dev/null && pwd) || die "no directory $1"
[ -f "$OUT/kits.txt" ] || die "$OUT holds no built set (kit-set.sh writes kits.txt)"
mkdir -p "$2"; D=$(cd "$2" && pwd)
W=$D/work; R=$W/root
KEYS=${KIT_IMAGE_KEYS:-$ROOT/tests/fixtures/kittrust}
KT=$ROOT/kit/kittrust
TCLSH=$(command -v tclsh || command -v tclsh8.6) || die "no tclsh"
unmount() {
	for m in "$R/dev" "$R/sys" "$R/proc" "$R/usr" "$R/usr"; do
		if mountpoint -q "$m" 2>/dev/null; then umount "$m" 2>/dev/null || umount -l "$m" 2>/dev/null || :; fi
	done
}
unmount; rm -rf "$W"; mkdir -p "$W/kits" "$W/keys"
trap unmount EXIT INT TERM

# a program of the kits, run from their trees with their own loader and libraries (nothing of the host's)
LP=$(for t in "$OUT"/trees/*/lib; do printf '%s:' "$t"; done)
kitrun() { _t=$1 _p=$2; shift 2; "$OUT/trees/glibc/lib/ld-linux-x86-64.so.2" --library-path "$LP" "$OUT/trees/$_t/bin/$_p" "$@"; }
[ -x "$OUT/trees/erofs-utils/bin/mkfs.erofs" ] && [ -x "$OUT/trees/e2fsprogs/bin/mke2fs" ] || die "$OUT has no erofs-utils or e2fsprogs kit"

# ---- the repository: the set's kits, signed with the test keys, and their index ---------------------------------------
cp --reflink=auto "$OUT"/kits/*.kit "$W/kits/"
L=$W/keys/trusted-keys
if [ -n "${KIT_IMAGE_RELEASE:-}" ]; then
	# the release keys (build/release/make-keys.sh): their root-signed list, the system key, the index key
	RK=$(cd "$KIT_IMAGE_RELEASE" && pwd) || die "no directory $KIT_IMAGE_RELEASE"
	sk=$(ls "$RK"/ribbon-system-*.key 2>/dev/null | sort | tail -n1); ik=$(ls "$RK"/ribbon-index-*.key 2>/dev/null | sort | tail -n1)
	[ -f "$RK/trusted-keys" ] && [ -f "$RK/trusted-keys.minisig" ] && [ -n "$sk" ] && [ -n "$ik" ] ||
		die "$RK holds no release keys (trusted-keys, ribbon-system-*.key, ribbon-index-*.key)"
	cmp -s "$RK/trusted-keys" "$ROOT/srcpkgs/ribbon-kit/files/etc/kit/trusted-keys" ||
		die "$RK/trusted-keys is not the list ribbon-kit ships (srcpkgs/ribbon-kit/files/etc/kit/trusted-keys)"
	echo "kit-image: signing $(ls "$OUT"/kits/*.kit | wc -l) kits with the RELEASE keys ($(basename "$sk"), $(basename "$ik"))"
	cp "$RK/trusted-keys" "$RK/trusted-keys.minisig" "$W/keys/"
	{ "$TCLSH" "$KT/kitkey" check "$L" &&
	  "$TCLSH" "$KT/kitseal" -key "$sk" -keys "$L" "$W"/kits/*.kit &&
	  "$TCLSH" "$KT/kitindex" build -key "$ik" -keys "$L" "$W/kits" "$W/repo"; } > "$W/publish.log" 2>&1 ||
		{ tail -n 20 "$W/publish.log" >&2; die "the kits could not be signed and published with the release keys"; }
else
echo "kit-image: signing $(ls "$OUT"/kits/*.kit | wc -l) kits with the TEST keys and publishing them"
{ "$TCLSH" "$KT/kitkey" init -repository org.ribbon.test -root "$KEYS/test-root.pub" "$L" &&
  "$TCLSH" "$KT/kitkey" add -role system -from -30d "$L" "$KEYS/test-system.pub" &&
  "$TCLSH" "$KT/kitkey" add -role index -from -30d "$L" "$KEYS/test-index.pub" &&
  "$TCLSH" "$KT/kitkey" sign -key "$KEYS/test-root.key" "$L" &&
  "$TCLSH" "$KT/kitseal" -key "$KEYS/test-system.key" -keys "$L" "$W"/kits/*.kit &&
  "$TCLSH" "$KT/kitindex" build -key "$KEYS/test-index.key" -keys "$L" "$W/kits" "$W/repo"; } > "$W/publish.log" 2>&1 ||
	{ tail -n 20 "$W/publish.log" >&2; die "the kits could not be signed and published"; }
fi
printf 'keys = %s\nmirror = file://%s\ntimeout = 5\n' "$L" "$W/repo" > "$W/kit.conf"

# ---- the root: kitd installs the kits; the view is built with the kits' own mkfs.erofs --------------------------------
printf '#!/bin/sh\nexec "%s" --library-path "%s" "%s" "$@"\n' "$OUT/trees/glibc/lib/ld-linux-x86-64.so.2" "$LP" \
	"$OUT/trees/erofs-utils/bin/mkfs.erofs" > "$W/mkfs.erofs"
chmod 755 "$W/mkfs.erofs"
# and with the kits' own mount: the view is mounted with a device= option per kit, and a mount older than the kits'
# (util-linux 2.41, which hands each option to the kernel on its own, fsconfig) may pass them as one string, of which
# the kernel reads one page (4096 bytes): ~240 kits. The desktop has more (it failed so: "erofs: Unknown parameter
# 'devic'", 11 Dec). The installed system's own initramfs and kitd use the kits' mount.
mkdir -p "$W/bin"
printf '#!/bin/sh\nexec "%s" --library-path "%s" "%s" "$@"\n' "$OUT/trees/glibc/lib/ld-linux-x86-64.so.2" "$LP" \
	"$OUT/trees/util-linux/bin/mount" > "$W/bin/mount"
chmod 755 "$W/bin/mount"
cc -O2 -o "$W/kit-swapmount" "$ROOT/srcpkgs/mkkitfs/files/src/swapmount.c" || die "kit-swapmount does not build"
# shellcheck disable=SC2086
KIT_CONF=$W/kit.conf KIT_MKFS_EROFS=$W/mkfs.erofs KIT_SWAPMOUNT=$W/kit-swapmount KIT_MOUNT=$W/bin/mount KIT_NOSYNC=1 \
	sh "$ROOT/build/kits/kit-rootfs.sh" "$R" $KITS > "$W/rootfs.log" 2>&1 || { tail -n 20 "$W/rootfs.log" >&2; die "the root was not made"; }
tail -n 1 "$W/rootfs.log"
KV=$(basename "$(ls -d "$OUT"/trees/kernel/lib/modules/*/ | head -n1)")
[ -f "$OUT/trees/kernel/lib/modules/$KV/vmlinuz" ] || die "the kernel kit holds no vmlinuz"

# ---- this image's own services (see the head of this file) ------------------------------------------------------------
if [ "$SYSTEM" = test ]; then
mkdir -p "$R/etc/dinit.d" "$R/etc/kit-image"
echo ribbon-kits > "$R/etc/hostname"
printf 'type = internal\nwaits-for = kits-probe\n' > "$R/etc/dinit.d/boot"
printf 'type = scripted\ncommand = /etc/kit-image/early.sh\nrestart = false\n' > "$R/etc/dinit.d/kits-early"
printf 'type = process\ncommand = /usr/bin/udevd\ndepends-on = kits-early\n' > "$R/etc/dinit.d/kits-udevd"
# the probe has no start timeout (dinit's is 60 s): on an emulated machine under load it takes longer; the boot's own
# limit (BOOT_SECONDS) bounds it
printf 'type = scripted\ncommand = /etc/kit-image/probe.sh\ndepends-on = kits-udevd\nrestart = false\nstart-timeout = 0\n' > "$R/etc/dinit.d/kits-probe"
cat > "$R/etc/kit-image/early.sh" <<'EOF'
#!/bin/sh
# what the initramfs did not hand over, and a writable root
PATH=/usr/bin; export PATH
mountpoint -q /proc || mount -t proc proc /proc
mountpoint -q /sys || mount -t sysfs sys /sys
mountpoint -q /dev || mount -t devtmpfs dev /dev
mountpoint -q /run || mount -t tmpfs -o mode=755 run /run
mkdir -p /dev/pts /dev/shm
mountpoint -q /dev/pts || mount -t devpts devpts /dev/pts
# cgroup v2 alone, as ribbon-dinit's boot.sh mounts it (elogind's own hierarchy and each account's dinit go in it)
mkdir -p /sys/fs/cgroup
mountpoint -q /sys/fs/cgroup || mount -t cgroup2 -o nsdelegate cgroup2 /sys/fs/cgroup
mount -o remount,rw /
hostname "$(cat /etc/hostname)"
# what ribbon-base's /usr/lib/sysctl.d/50-ribbon-ping.conf sets on a Ribbon system (ping without privileges)
sysctl -q -w net.ipv4.ping_group_range="0 2147483647"
exit 0
EOF
cat > "$R/etc/kit-image/probe.sh" <<'EOF'
#!/bin/sh
# the image's report, on the console: one line per check
PATH=/usr/bin; export PATH
exec > /dev/console 2>&1
ok() { echo "KITIMG ok $*"; }
bad() { echo "KITIMG FAIL $*"; }
chk() { _w=$1; shift; if "$@" >/dev/null 2>&1; then ok "$_w"; else bad "$_w"; fi; }
k=$(uname -r)
case $k in *-ribbon_*) ok "the kernel is Ribbon's ($k)" ;; *) bad "the kernel is $k" ;; esac
[ "$(cat /proc/1/comm)" = dinit ] && ok "PID 1 is dinit" || bad "PID 1 is $(cat /proc/1/comm)"
grep -q ' /usr erofs ro' /proc/mounts && ok "/usr is the kits' view, mounted read-only by the initramfs (view $(cat /run/ribbon/usr-view 2>/dev/null))" ||
	bad "/usr is not an erofs view: $(grep ' /usr ' /proc/mounts) $(cat /run/ribbon/usr-view 2>/dev/null)"
n=$(sed 1d "/var/lib/kit/system/usr/view-$(cat /var/lib/kit/system/usr/current).erofs.devices" | wc -l)
[ "$n" -ge 20 ] && ok "the view is made of $n kits" || bad "the view has $n kits"
touch /usr/kit-image-test 2>/dev/null && bad "/usr can be written" || ok "/usr cannot be written"
touch /var/kit-image-test 2>/dev/null && ok "the root is writable" || bad "the root is read-only"
[ "$(id -un)" = root ] && [ "$(id -u nobody)" = 99 ] && ok "the accounts are base-files' (root, nobody)" || bad "accounts: $(id 2>&1)"
grep -q '^NAME="Ribbon OS"' /etc/os-release && ok "os-release says Ribbon OS" || bad "os-release: $(head -n1 /etc/os-release 2>&1)"
udevadm trigger --action=add; udevadm settle --timeout=30
chk "udevd is running here (not the initramfs's) and answers udevadm" sh -c 'pgrep -x udevd >/dev/null && udevadm control --reload'
[ -b /dev/vda ] && [ -e /dev/disk/by-uuid ] && ok "udev named the disk (/dev/disk/by-uuid)" || bad "no /dev/disk/by-uuid"
lsmod | grep -q '^erofs ' && lsmod | grep -q '^virtio_blk ' && ok "the kernel's modules load from the view (erofs, virtio_blk and $(($(lsmod | wc -l) - 3)) more)" || bad "modules: $(lsmod | head -5)"
chk "modprobe loads another module from the view (btrfs)" modprobe btrfs
su -s /usr/bin/sh nobody -c 'test "$(id -un)" = nobody' && ok "su changes to another account (setuid, libxcrypt)" || bad "su nobody failed"
e=$(useradd -m probe-user 2>&1) && [ -d /home/probe-user ] && [ -z "$e" ] && ok "useradd makes an account and its home, and says nothing" || bad "useradd: $e"
echo 'probe-user:kits-image' | chpasswd 2>/dev/null && grep -q '^probe-user:\$y\$' /etc/shadow && ok "a password is set and hashed with yescrypt" || bad "chpasswd: $(grep '^probe-user:' /etc/shadow | cut -c1-20)"
ip link set lo up 2>/dev/null && ip -o addr show lo | grep -q '127.0.0.1' && ok "ip brings the loopback up" || bad "ip: $(ip -o addr show lo 2>&1)"
[ "$(TZ=Europe/Paris date -d @0 +%H)" = 01 ] && ok "time zones are tzdata's (Paris at the epoch: 01h)" || bad "tzdata: $(TZ=Europe/Paris date -d @0)"
grep -q '^ssh[[:space:]]*22/tcp' /etc/services && ok "/etc/services is iana-etc's" || bad "/etc/services"
truncate -s 64M /tmp/fs.img && mkfs.ext4 -q /tmp/fs.img && mkdir -p /mnt/t && mount -o loop /tmp/fs.img /mnt/t && echo x > /mnt/t/f && umount /mnt/t &&
	ok "an ext4 filesystem is made, mounted and written (mkfs.ext4, losetup)" || bad "ext4 on a loop device"
truncate -s 256M /tmp/b.img && mkfs.btrfs -q /tmp/b.img && mount -o loop /tmp/b.img /mnt/t && btrfs subvolume create /mnt/t/@x >/dev/null && umount /mnt/t &&
	ok "a btrfs filesystem is made and a subvolume created" || bad "btrfs on a loop device"
[ "$(dinitctl list | grep -c '^\[')" -ge 3 ] && ok "dinitctl talks to dinit ($(dinitctl list | grep -c '{+}\|\[{+}') services up)" || bad "dinitctl: $(dinitctl list 2>&1 | head -3)"
[ "$(ps -e | wc -l)" -gt 5 ] && [ "$(echo hello | gzip | xz | xz -d | gzip -d)" = hello ] && ok "ps, gzip and xz work" || bad "ps or the compressors"
# PAM: su and chpasswd above went through it; sudo asks it for the user's own password (the rule stands in for
# ribbon-base's file in /etc/sudoers.d), and a wrong one is refused
mkdir -p /etc/sudoers.d && usermod -aG wheel probe-user && echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/wheel && chmod 440 /etc/sudoers.d/wheel
[ "$(echo kits-image | su -s /usr/bin/sh probe-user -c 'sudo -S -p "" id -u' 2>/dev/null)" = 0 ] &&
	ok "sudo runs a command as root after the user's own password (PAM, pam_unix)" || bad "sudo with the right password"
echo wrong | su -s /usr/bin/sh probe-user -c 'sudo -S -p "" -k id -u' >/dev/null 2>&1 && bad "sudo took a wrong password" ||
	ok "and refuses a wrong one"
su -s /usr/bin/sh nobody -c 'sudo -n true' >/dev/null 2>&1 && bad "sudo let nobody (outside wheel) through" ||
	ok "nobody, outside wheel, gets nothing from sudo"
# the system bus, as Ribbon's service will start it: as the dbus account, answering on its socket
mkdir -p /run/dbus && dbus-uuidgen --ensure=/etc/machine-id && dbus-daemon --system --fork >/dev/null 2>&1
sleep 1
dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.ListNames 2>/dev/null | grep -q 'org.freedesktop.DBus' &&
	[ "$(ps -o user= -C dbus-daemon | head -n1)" = dbus ] && ok "the system bus runs as dbus and answers on /run/dbus/system_bus_socket" ||
	bad "system bus: $(ps -o user=,args= -C dbus-daemon 2>&1 | head -n2)"
# elogind, as Ribbon's dinit service starts it (its wrapper), on that bus
/usr/libexec/elogind/elogind.wrapper > /run/elogind.log 2>&1 &
i=0; while [ $i -lt 40 ] && ! loginctl --no-pager list-seats 2>/dev/null | grep -q seat0; do sleep 0.5; i=$((i + 1)); done
loginctl --no-pager list-seats 2>/dev/null | grep -q seat0 && ok "elogind (kits) answers on the system bus and has seat0" ||
	bad "elogind: $(tail -n3 /run/elogind.log 2>&1)"
# a console login (login, through system-login) is an elogind session, with its run directory, and turnstile starts
# the account's own dinit for it
turnstiled > /run/turnstiled.log 2>&1 &
sleep 1
printf '%s\n' 'loginctl --no-pager show-session "$XDG_SESSION_ID" -p Name -p Class > /tmp/sess.out 2>&1' 'echo "RUNDIR $XDG_RUNTIME_DIR" >> /tmp/sess.out' \
	'sleep 3' 'pgrep -u probe-user -x dinit > /dev/null && echo USERDINIT >> /tmp/sess.out' 'exit' | timeout 30 script -qec 'login -f probe-user' /dev/null > /dev/null 2>&1
u=$(id -u probe-user)
grep -q '^Name=probe-user$' /tmp/sess.out 2>/dev/null && grep -q "^RUNDIR /run/user/$u$" /tmp/sess.out &&
	ok "a console login is an elogind session with /run/user/$u (pam_elogind through system-login)" || bad "the login's session: $(tr '\n' ' ' < /tmp/sess.out 2>&1)"
grep -q '^USERDINIT$' /tmp/sess.out 2>/dev/null && ok "turnstile (kits) started probe-user's own dinit at the login" ||
	bad "turnstile: $(tail -n3 /run/turnstiled.log 2>&1)"
# polkit: the bus starts polkitd at the first question (its activation file, the launch helper, the polkitd account);
# root is allowed pkexec's action and probe-user, in wheel but with no agent to answer for them, is not
pkcheck --action-id org.freedesktop.policykit.exec --process $$ >/dev/null 2>&1 && [ "$(ps -o user= -C polkitd | head -n1)" = polkitd ] &&
	ok "polkitd (kits) answers on the system bus as polkitd and allows root" || bad "polkit: $(pkcheck --action-id org.freedesktop.policykit.exec --process $$ 2>&1 | head -n2) $(ps -o user=,args= -C polkitd)"
# pkcheck: 0 authorized, 1 not authorized, 2 authentication needed and no agent to ask (pkcheck(1))
pk=$(su -s /usr/bin/sh probe-user -c 'pkcheck --action-id org.freedesktop.policykit.exec --process $$ 2>&1; echo "pkcheck exit $?"')
case $pk in *"pkcheck exit 2"*) ok "and asks probe-user to authenticate (exit 2: no agent to answer)" ;;
	*) bad "polkit for probe-user: $(printf '%s' "$pk" | tr '\n' ' ' | cut -c1-200)" ;; esac
n=$(openssl storeutl -noout -certs /etc/ssl/cert.pem 2>/dev/null | grep -c '^[0-9]*: Certificate')
[ "$n" -ge 100 ] && ok "openssl reads $n certificate authorities from /etc/ssl/cert.pem (ca-certificates)" || bad "the CA bundle: $n"
if loadkeys --parse de >/dev/null 2>&1 && [ -n "$(ls /usr/share/kbd/consolefonts 2>/dev/null)" ]; then
	ok "kbd reads its keymaps (de) and has its console fonts"; else bad "kbd: $(loadkeys --parse de 2>&1 | head -n2)"; fi
[ "$(dash -c 'echo $((6 * 7))')" = 42 ] && ok "dash runs" || bad "dash"
# the locale the session runs in (ribbon-dinit's /etc/locale.conf), compiled into /var/lib/locale: glibc takes it, and
# Tcl 9 writes UTF-8 under it (in plain C it would refuse to print an e-acute)
LANG=$(sed -n 's/^LANG=//p' /etc/locale.conf 2>/dev/null | tr -d '"'); LANG=${LANG:-en_US.UTF-8}
cm=$(LC_ALL=$LANG locale charmap 2>&1); te=$(LANG=$LANG tclsh9.1 <<'TCL' 2>&1
puts "[encoding system] [string length [format %c 233]]"
TCL
)
[ "$cm" = UTF-8 ] && [ "$te" = "utf-8 1" ] && [ "$(LC_ALL=C.UTF-8 locale charmap 2>&1)" = UTF-8 ] &&
	ok "the session's locale ($LANG) and C.UTF-8 are compiled (/var/lib/locale), and Tcl 9 runs in UTF-8 under it" ||
	bad "locales: $LANG charmap $cm, C.UTF-8 $(LC_ALL=C.UTF-8 locale charmap 2>&1), Tcl 9: $te"
# the compositor from kits: labwc, headless with the software renderer, starts XWayland for an X program (Tk 9's wish,
# as Ribbon's shell is one) and the program sees the screen
mkdir -p /run/lw && chmod 700 /run/lw
printf 'puts "XSCREEN [winfo screenwidth .]x[winfo screenheight .] [winfo server .]"\nexit\n' > /run/lw/x.tcl
XDG_RUNTIME_DIR=/run/lw HOME=/root WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 WLR_HEADLESS_OUTPUTS=1 \
	timeout 60 labwc -s 'sh -c "wish9.1 /run/lw/x.tcl > /run/lw/x.out 2>&1; kill -TERM \$LABWC_PID"' >/run/lw/labwc.log 2>&1
grep -q '^XSCREEN [1-9][0-9]*x[1-9][0-9]* X11R' /run/lw/x.out &&
	ok "labwc (kits) runs XWayland (kits) for Tk 9's wish: $(sed -n 's/^XSCREEN //p' /run/lw/x.out)" ||
	bad "labwc and XWayland: $(cat /run/lw/x.out 2>&1 | tail -n2) / $(grep -i -m2 'error\|xwayland' /run/lw/labwc.log)"
# ping as an ordinary account, with no setuid and no capability (ICMP datagram sockets, ping_group_range)
[ ! -u /usr/bin/ping ] && su -s /usr/bin/sh probe-user -c 'ping -c 1 -W 2 127.0.0.1' >/dev/null 2>&1 &&
	ok "ping works for an ordinary account, not setuid (ICMP datagram sockets)" || bad "ping as probe-user: $(su -s /usr/bin/sh probe-user -c 'ping -c 1 -W 2 127.0.0.1' 2>&1 | tail -n1)"
echo "KITIMG done"
# a clean shutdown through dinit, once this script has returned
(sleep 1; dinit-poweroff) &
exit 0
EOF
chmod 755 "$R/etc/kit-image/early.sh" "$R/etc/kit-image/probe.sh"
fi

# ---- the desktop: the ISO's live session on Ribbon's kits ---------------------------------------------------------------
# Run in the root once the view is mounted (the accounts are made by the kits' own useradd).
desktop_setup() {
	c() { chroot "$R" /usr/bin/env -i PATH=/usr/bin HOME=/root "$@"; }
	echo ribbon-live > "$R/etc/hostname"
	# the live account, as void-mklive makes it for the ISO (dracut/vmklive/adduser.sh): anon, in audio, video and
	# wheel, with no password; sudo and polkit let it act as root without one
	c useradd -m -c anon -G audio,video,wheel -s /bin/bash anon || die "useradd anon failed"
	c passwd -d anon >/dev/null || die "passwd -d anon failed"
	mkdir -p "$R/etc/sudoers.d"
	echo 'anon ALL=(ALL:ALL) NOPASSWD: ALL' > "$R/etc/sudoers.d/99-ribbon-live"
	chmod 440 "$R/etc/sudoers.d/99-ribbon-live"
	mkdir -p "$R/etc/polkit-1/rules.d"
	cat > "$R/etc/polkit-1/rules.d/ribbon-live.rules" <<'RULES'
polkit.addAdminRule(function(action, subject) {
    return ["unix-group:wheel"];
});
polkit.addRule(function(action, subject) {
    if (subject.isInGroup("wheel")) {
        return polkit.Result.YES;
    }
});
RULES
	c chown polkitd:polkitd /etc/polkit-1/rules.d/ribbon-live.rules || die "no polkitd account"
	# the ISO's live files (build/live-rootfs: greetd's autologin, the installer in labwc's autostart, the live marker,
	# the probe's service); /usr is the view, so the probe itself goes to /etc/kit-image
	cp -a "$ROOT/build/live-rootfs/etc/." "$R/etc/"
	mkdir -p "$R/etc/kit-image"
	install -m755 "$ROOT/build/live-rootfs/usr/lib/ribbon/ci-probe" "$R/etc/kit-image/ci-probe"
	sed -i 's|^command = /usr/lib/ribbon/ci-probe$|command = /etc/kit-image/ci-probe|' "$R/etc/dinit.d/ribbon-ci-probe"
	grep -qx 'command = /etc/kit-image/ci-probe' "$R/etc/dinit.d/ribbon-ci-probe" || die "the probe's service names no /usr/lib/ribbon/ci-probe"
	# the report on the stick (RIBBON-REPORT.TXT), likewise
	install -m755 "$ROOT/build/live-rootfs/usr/lib/ribbon/live-report" "$R/etc/kit-image/live-report"
	sed -i 's|^command = /usr/lib/ribbon/live-report$|command = /etc/kit-image/live-report|' "$R/etc/dinit.d/ribbon-live-report"
	grep -qx 'command = /etc/kit-image/live-report' "$R/etc/dinit.d/ribbon-live-report" || die "the report's service names no /usr/lib/ribbon/live-report"
	# the services the ISO enables (build/iso-postsetup.sh), where the view has their description
	mkdir -p "$R/etc/dinit.d/boot.d"
	for s in greetd NetworkManager bluetoothd power-profiles-daemon scx agetty@tty2 agetty@tty3; do
		if [ -e "$R/usr/lib/dinit.d/${s%%@*}" ]; then ln -sfn "../$s" "$R/etc/dinit.d/boot.d/$s"
		else echo "kit-image: the view has no service $s; not enabled" >&2; fi
	done
	[ -L "$R/etc/dinit.d/boot.d/greetd" ] || die "the view has no greetd service (ribbon-desktop's)"
}

# ---- the initramfs: the kits' dracut, run in the root, with Ribbon's own module ---------------------------------------
# /usr as it will be at boot: the view, mounted by the real hook; for the test image, a writable layer over it for this
# step only, to hold Ribbon's dracut module (it comes with Ribbon's own kit, ribbon-kit, which the desktop has)
PATH=$W/bin:$PATH NEWROOT=$R RIBBON_RUN=$W/run RIBBON_KMSG=$W/kmsg sh "$ROOT/srcpkgs/ribbon-kit/files/dracut/90ribbon-usrview/ribbon-usrview.sh"
mountpoint -q "$R/usr" || die "the view did not mount: $(cat "$W/kmsg" 2>/dev/null | tail -n 2)"
files=$(find "$R/usr" ! -type d | wc -l)
if [ "$SYSTEM" = test ]; then
	mkdir -p "$W/up" "$W/wk"
	mount -t overlay overlay -o "lowerdir=$R/usr,upperdir=$W/up,workdir=$W/wk" "$R/usr" || die "no overlay over the view"
	mkdir -p "$R/usr/lib/dracut/modules.d/90ribbon-usrview"
	cp "$ROOT"/srcpkgs/ribbon-kit/files/dracut/90ribbon-usrview/* "$R/usr/lib/dracut/modules.d/90ribbon-usrview/"
	chmod 755 "$R"/usr/lib/dracut/modules.d/90ribbon-usrview/*.sh
else
	[ -f "$R/usr/lib/dracut/modules.d/90ribbon-usrview/module-setup.sh" ] || die "the view has no ribbon-usrview dracut module (ribbon-kit's)"
fi
for m in proc sys dev; do mount --bind "/$m" "$R/$m"; done
chroot "$R" /usr/bin/env -i PATH=/usr/bin /usr/bin/dracut --force --no-hostonly --kver "$KV" --add ribbon-usrview \
	--add-drivers "virtio_blk virtio_pci virtio_scsi ext4 btrfs" --no-hostonly-cmdline "/boot/initramfs-$KV.img" \
	> "$W/dracut.log" 2>&1 || { tail -n 30 "$W/dracut.log" >&2; die "dracut did not build the initramfs"; }
chroot "$R" /usr/bin/env -i PATH=/usr/bin /usr/bin/lsinitrd "/boot/initramfs-$KV.img" > "$W/lsinitrd.txt" 2>&1 || :
# the machine's compiled locales (glibc's /var/lib/locale): C.UTF-8, and en_US.UTF-8, the LANG of ribbon-dinit's
# /etc/locale.conf; the installer adds the one chosen (pkg_locale_enable)
mkdir -p "$R/var/lib/locale"
for l in C en_US; do
	# (localedef answers 1 for a warning too: the locale is judged by whether glibc then takes it)
	chroot "$R" /usr/bin/env -i PATH=/usr/bin /usr/bin/localedef -i $l -c -f UTF-8 $l.UTF-8 >> "$W/localedef.log" 2>&1 || :
	[ "$(chroot "$R" /usr/bin/env -i PATH=/usr/bin LC_ALL=$l.UTF-8 /usr/bin/locale charmap 2>/dev/null)" = UTF-8 ] ||
		{ tail -n 5 "$W/localedef.log" >&2; die "localedef could not make $l.UTF-8"; }
done
[ "$SYSTEM" = test ] || desktop_setup
grep -q 'ribbon-usrview.sh' "$W/lsinitrd.txt" || die "the initramfs has no ribbon-usrview hook (see $W/dracut.log)"
grep -q 'erofs\.ko' "$W/lsinitrd.txt" || die "the initramfs has no erofs module"
cp "$R/boot/initramfs-$KV.img" "$D/initramfs.img"
echo "$SYSTEM" > "$D/system"
cp "$OUT/trees/kernel/lib/modules/$KV/vmlinuz" "$D/vmlinuz"
unmount
[ -z "$(ls -A "$R/usr")" ] || die "$R/usr is not empty after unmounting"

# ---- the filesystem, made by the kits' own mke2fs ---------------------------------------------------------------------
kb=$(du -sk "$R" | cut -f1)
kitrun e2fsprogs mke2fs -q -t ext4 -L ribbon-kits -d "$R" "$D/root.ext4" "$((kb + kb / 3 + 262144))k" || die "mke2fs failed"
rm -rf "$W/kits" "$W/up" "$W/wk" "$R"
[ -n "${KIT_IMAGE_RELEASE:-}" ] || rm -rf "$W/repo"
echo "kit-image: $D: root.ext4 ($(du -h "$D/root.ext4" | cut -f1); $files files in /usr from the kits), vmlinuz $KV, initramfs.img ($(du -h "$D/initramfs.img" | cut -f1))"
