#!/bin/sh
# kit-usb.sh - Ribbon's install image: the live desktop that kit-image.sh makes from kits, as a disk image to write to a
# USB stick, which a PC starts under UEFI or legacy BIOS. Nothing of Void and nothing of the host goes into it.
#
#   build/kits/kit-usb.sh make DIR OUT IMG   (root) from DIR, a desktop image (KIT_IMAGE_SYSTEM=desktop kit-image.sh
#                                            OUT DIR: root.ext4, vmlinuz, initramfs.img) and the set in OUT (its Limine
#                                            kit's tree): IMG, a GPT disk image
#   build/kits/kit-usb.sh boot IMG DIR FW    boot IMG in QEMU as a USB stick (qemu-xhci, usb-storage), FW uefi (OVMF) or
#                                            bios (SeaBIOS), through the image's own boot loader, with ribbon.ci=1 added
#                                            to a copy's menu: the live checks (ci-probe) in DIR/result-FW.txt, its
#                                            screenshot in DIR/session-FW.png; exit 0 only when ok. KIT_USB_SET: the set
#                                            whose mtools edits the copy's menu (out/base)
#
# The image:
#   1  ESP, FAT32 (512 MiB, label RIBBON-EFI): Limine (EFI/BOOT/BOOTX64.EFI, BOOTIA32.EFI; boot/limine/limine-bios.sys and
#      limine.conf), the kernel and initramfs in ribbon/
#   2  the live system (label RIBBON-LIVE, partition name ribbon-live): DIR/root.ext4 as it is; the kernel finds it by
#      its partition UUID (root=PARTUUID=), so it starts from whatever port and disk name the stick gets
#   3  BIOS boot (1 MiB): Limine's BIOS stage 2 (`limine bios-install IMG 3`; on GPT Limine 12 needs this partition)
# The live system writes to its own partition, as the ISO's did to its overlay: the stick is the install medium, not a
# disk to keep.
#
# Secure Boot: Limine is not signed by Microsoft, so a PC with Secure Boot on refuses the stick (docs/INSTALLING.md).
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
die() { echo "kit-usb: $*" >&2; exit 1; }
ESP_MIB=512
# the boot menu's command line (the live session; ribbon-install writes the installed system's own)
# (quiet sets the console's log level to 4, so loglevel=3 comes after it: errors like a drive's failed power feature
# stay off the screen)
CMDLINE="rw init=/usr/lib/ribbon/init quiet loglevel=3"

# a program of the set's kits in OUT, run from their trees with their own loader and libraries: kr TREE PROGRAM ARGS
set_tools() { KOUT=$1; LP=$(for _lt in "$KOUT"/trees/*/lib; do printf '%s:' "$_lt"; done); }
kr() { _t=$1 _p=$2; shift 2; MTOOLS_SKIP_CHECK=1 GCONV_PATH=$KOUT/trees/glibc/lib/gconv "$KOUT/trees/glibc/lib/ld-linux-x86-64.so.2" --library-path "$LP" "$KOUT/trees/$_t/bin/$_p" "$@"; }
limine() { kr limine limine "$@"; }

# part IMG N start|size: partition N's first sector or its sectors (sfdisk's dump)
part() { sfdisk -d "$1" | sed -n "s|^$1$2 : .*$3= *\([0-9]*\).*|\1|p"; }

# the probe's lines of a serial log into RESULT (as kit-image.sh's verdict)
verdict() { # SERIAL RESULT PNG LABEL SECONDS
	tr -d '\r' < "$1" | sed -n 's/^.*\(RIBBON-CI \(ok\|FAIL\|info\|done\).*\)$/\1/p' > "$2"
	tr -d '\r' < "$1" | sed -n '/RIBBON-CI-SHOT-BEGIN/,/RIBBON-CI-SHOT-END/p' | sed '1d;$d' | base64 -d > "$3" 2>/dev/null || rm -f "$3"
	[ -s "$3" ] || rm -f "$3"
	fails=$(grep -c '^RIBBON-CI FAIL' "$2" || :); oks=$(grep -c '^RIBBON-CI ok' "$2" || :)
	if ! grep -q '^RIBBON-CI done$' "$2"; then v="FAILED (the probe did not finish within $5 s: see $1)"
	elif [ "$fails" != 0 ]; then v="FAILED ($(sed -n 's/^RIBBON-CI FAIL *//p' "$2" | tr '\n' ';'))"
	else v="ok ($oks checks, after ${t:-?} s)"; fi
	echo "RESULT $4: $v" | tee -a "$2"
	case $v in ok*) return 0 ;; *) return 1 ;; esac
}

make_image() { # DIR OUT IMG
	d=$(cd "$1" && pwd) || die "no directory $1"; out=$(cd "$2" && pwd) || die "no directory $2"; img=$3
	[ "$(id -u)" = 0 ] || die "root makes the image (loop devices, mounts)"
	[ "$(cat "$d/system" 2>/dev/null)" = desktop ] || die "$d is not a desktop image (KIT_IMAGE_SYSTEM=desktop kit-image.sh makes one)"
	for f in root.ext4 vmlinuz initramfs.img; do [ -f "$d/$f" ] || die "no $d/$f"; done
	lim=$out/trees/limine
	for f in share/limine/BOOTX64.EFI share/limine/BOOTIA32.EFI share/limine/limine-bios.sys bin/limine; do
		[ -e "$lim/$f" ] || die "the set has no Limine kit tree ($lim/$f)"
	done
	set_tools "$out"
	rootb=$(stat -c %s "$d/root.ext4"); rootm=$(( (rootb + 1048575) / 1048576 ))
	rm -f "$img"; truncate -s "$(( 1 + ESP_MIB + rootm + 1 + 1 ))M" "$img"
	printf 'label: gpt\n,%sM,U,\n,%sM,L,\n,1M,21686148-6449-6E6F-744E-656564454649,\n' "$ESP_MIB" "$rootm" | sfdisk -q --no-reread --no-tell-kernel "$img" >/dev/null ||
		die "sfdisk could not write the partition table"
	sfdisk -q --part-label "$img" 1 RIBBON-EFI >/dev/null; sfdisk -q --part-label "$img" 2 ribbon-live >/dev/null
	puuid=$(sfdisk --part-uuid "$img" 2 | tr '[:upper:]' '[:lower:]')
	[ -n "$puuid" ] || die "no partition UUID for the live system"
	start2=$(part "$img" 2 start); size1=$(part "$img" 1 size); start1=$(part "$img" 1 start)
	{ [ -n "$start2" ] && [ -n "$start1" ]; } || die "cannot read the partitions' places"
	# the live system: root.ext4 into partition 2, its holes kept
	dd if="$d/root.ext4" of="$img" bs=1M seek="$((start2 / 2048))" conv=notrunc,sparse status=none
	l2=$(losetup -f --show -o "$((start2 * 512))" "$img") || die "no loop device"
	e2label "$l2" RIBBON-LIVE; losetup -d "$l2"
	# the ESP, made and filled in place by the kits' own dosfstools and mtools (no mount: nothing of the host's vfat)
	kr dosfstools mkfs.fat -F 32 -n RIBBON-EFI --offset "$start1" "$img" "$((size1 / 2))" >/dev/null || die "mkfs.fat failed"
	E="$img@@$((start1 * 512))"
	for p in EFI EFI/BOOT boot boot/limine ribbon; do kr mtools mmd -i "$E" "::$p" || die "mmd $p failed"; done
	kr mtools mcopy -i "$E" "$lim/share/limine/BOOTX64.EFI" "$lim/share/limine/BOOTIA32.EFI" ::EFI/BOOT/ &&
		kr mtools mcopy -i "$E" "$lim/share/limine/limine-bios.sys" ::boot/limine/ &&
		kr mtools mcopy -i "$E" "$d/vmlinuz" ::ribbon/vmlinuz &&
		kr mtools mcopy -i "$E" "$d/initramfs.img" ::ribbon/initramfs.img || die "mcopy failed"
	# the menu's look (ribbon-desktop's, as ribbon-limine writes it): its settings and the backdrop drawn at 1920x1080
	look=$out/trees/ribbon-desktop/share/ribbon/boot
	[ -r "$look/limine-look.conf" ] && [ -r "$look/wallpaper.png" ] || die "the set's ribbon-desktop has no boot look ($look)"
	kr mtools mcopy -i "$E" "$look/wallpaper.png" ::ribbon-wallpaper.png || die "mcopy wallpaper failed"
	conf=$(mktemp)
	{ echo "timeout: 5"
	  grep -E '^(interface_|term_|wallpaper_style:|backdrop:)' "$look/limine-look.conf"
	  echo "wallpaper: boot():/ribbon-wallpaper.png"; } > "$conf"
	cat >> "$conf" <<EOF

/Ribbon OS
    protocol: linux
    path: boot():/ribbon/vmlinuz
    module_path: boot():/ribbon/initramfs.img
    cmdline: root=PARTUUID=$puuid $CMDLINE

/Ribbon OS (safe graphics)
    protocol: linux
    path: boot():/ribbon/vmlinuz
    module_path: boot():/ribbon/initramfs.img
    cmdline: root=PARTUUID=$puuid $CMDLINE nomodeset
EOF
	kr mtools mcopy -i "$E" "$conf" ::boot/limine/limine.conf || die "mcopy limine.conf failed"
	rm -f "$conf"
	limine bios-install "$img" 3 >/dev/null 2>&1 || die "limine bios-install failed on $img"
	echo "kit-usb: $img ($(du -h --apparent-size "$img" | cut -f1); live system on PARTUUID=$puuid)"
}

boot_image() { # IMG DIR FW
	img=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); [ -f "$img" ] || die "no image $1"
	mkdir -p "$2"; d=$(cd "$2" && pwd); fw=$3
	set_tools "${KIT_USB_SET:-$ROOT/out/base}"
	case $fw in
	uefi)
		code=${KIT_IMAGE_OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}; vars=${KIT_IMAGE_OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}
		{ [ -r "$code" ] && [ -r "$vars" ]; } || die "no UEFI firmware ($code, $vars)"
		cp "$vars" "$d/vars-uefi.fd"
		firm="-drive if=pflash,format=raw,readonly=on,file=$code -drive if=pflash,format=raw,file=$d/vars-uefi.fd" ;;
	bios) firm= ;;
	*) die "firmware $fw: uefi or bios" ;;
	esac
	# a copy, whose menu starts the CI probe (ribbon.ci=1)
	c=$d/usb-$fw.img; cp --sparse=always "$img" "$c"
	E="$c@@$(($(part "$c" 1 start) * 512))"; conf=$d/limine-$fw.conf
	kr mtools mcopy -n -i "$E" ::boot/limine/limine.conf "$conf" || die "cannot read the copy's limine.conf"
	sed -i 's|^\(    cmdline: .*\)$|\1 ribbon.ci=1 console=tty0 console=ttyS0,115200 loglevel=4|; s|^timeout: .*|timeout: 1|' "$conf"
	kr mtools mcopy -o -i "$E" "$conf" ::boot/limine/limine.conf || die "cannot write the copy's limine.conf"
	accel="-accel tcg"; [ -w /dev/kvm ] && accel="-accel kvm -cpu host"
	rm -f "$d/serial-$fw.log"
	# shellcheck disable=SC2086
	qemu-system-x86_64 $accel -m 4096 -smp 4 -machine q35 -no-reboot $firm \
		-device qemu-xhci,id=xhci -drive "if=none,id=stick,format=raw,file=$c" -device usb-storage,bus=xhci.0,drive=stick,bootindex=1 \
		-device virtio-vga -display none -device virtio-rng-pci -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
		-serial "file:$d/serial-$fw.log" >"$d/qemu-$fw.log" 2>&1 &
	q=$!; t=0
	while [ "$t" -lt "${BOOT_SECONDS:-1800}" ] && kill -0 "$q" 2>/dev/null; do
		grep -aq 'RIBBON-CI done' "$d/serial-$fw.log" 2>/dev/null && break
		sleep 10; t=$((t + 10))
	done
	kill "$q" 2>/dev/null || :; wait "$q" 2>/dev/null || :
	[ "${KIT_IMAGE_KEEP_DISK:-}" = 1 ] || rm -f "$c"
	verdict "$d/serial-$fw.log" "$d/result-$fw.txt" "$d/session-$fw.png" "kit-usb $fw" "${BOOT_SECONDS:-1800}"
}

case ${1:-} in
make) [ $# -eq 4 ] || die "usage: kit-usb.sh make DIR OUT IMG"; make_image "$2" "$3" "$4" ;;
boot) [ $# -eq 4 ] || die "usage: kit-usb.sh boot IMG DIR uefi|bios"; boot_image "$2" "$3" "$4" ;;
*) die "usage: kit-usb.sh make DIR OUT IMG | kit-usb.sh boot IMG DIR uefi|bios" ;;
esac
