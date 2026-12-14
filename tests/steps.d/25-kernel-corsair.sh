#!/bin/sh
# Corsair keyboards (recipes/kernel/corsair-keyboard-quirks.patch): Linux 6.18 quirks only three of the K70 models,
# and a K70 outside them did nothing on the first real PC Ribbon started on. The recipe applies the patch after the
# stable updates; on the real sources (when DISTDIR has them) every K70 model ckb-next knows, and the other wired
# Corsair keyboards, get the quirks Linux gives the K70 RGB RAPIDFIRE (no init reports, always poll).
# shellcheck disable=SC2015
set -u
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok() { echo "  ok   $*"; }
fail() { echo "  FAIL $*"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
R=recipes/kernel P=$R/corsair-keyboard-quirks.patch
[ -f "$P" ] && ok "the kernel has the Corsair patch" || fail "no $P"
awk '/patch-6\.18\.64\.xz \| patch/ { s = NR } /corsair-keyboard-quirks\.patch/ && !/^#/ && /patch -s/ { c = NR } END { exit !(s && c > s) }' "$R/recipe" &&
	ok "the recipe applies it after the stable updates (it is written against them)" || fail "the patch is not applied after the stable patch"
[ ! -d "$R/patches" ] && ok "nothing in patches/ (kit-build would apply it before the stable updates)" || fail "recipes/kernel/patches exists"
grep -qx 'revision=2' "$R/recipe" && ok "a new kernel release (revision 2)" || fail "the kernel's revision did not change"

D=${DISTDIR:-out/distfiles}
if [ -f "$D/linux-6.18.tar.xz" ] && [ -f "$D/patch-6.18.64.xz" ]; then
	mkdir -p "$T/k"
	tar -xJf "$D/linux-6.18.tar.xz" -C "$T/k" --strip-components=1 linux-6.18/drivers/hid/hid-ids.h linux-6.18/drivers/hid/hid-quirks.c
	xz -dc "$D/patch-6.18.64.xz" | python3 -c '
import re, sys
parts = re.split(r"(?m)^(?=diff --git )", sys.stdin.read())
sys.stdout.write("".join(p for p in parts if p.startswith(("diff --git a/drivers/hid/hid-ids.h", "diff --git a/drivers/hid/hid-quirks.c"))))' > "$T/stable.patch"
	if (cd "$T/k" && patch -s -p1 < "$T/stable.patch" && patch -s -p1 < "$OLDPWD/$P"); then
		ok "it applies to Linux 6.18.64's HID files"
		# K70: legacy, RGB, LUX, LUX non-RGB, RAPIDFIRE, RAPIDFIRE non-RGB, MK.2, MK.2 SE, MK.2 low profile, TKL,
		# TKL champion optical, PRO, PRO optical, CORE RGB (three); then other wired keyboards ckb-next lists
		missing=$(python3 - "$T/k/drivers/hid/hid-ids.h" "$T/k/drivers/hid/hid-quirks.c" <<'PY'
import re, sys
ids = dict(re.findall(r"#define (USB_DEVICE_ID_CORSAIR_\w+)\s+0x([0-9a-fA-F]+)", open(sys.argv[1]).read()))
quirked = {}
for name, q in re.findall(r"HID_USB_DEVICE\(USB_VENDOR_ID_CORSAIR, (USB_DEVICE_ID_CORSAIR_\w+)\), ([^}]*)\}", open(sys.argv[2]).read()):
    quirked[int(ids[name], 16)] = q
k70 = [0x1b09, 0x1b13, 0x1b33, 0x1b36, 0x1b38, 0x1b3a, 0x1b49, 0x1b6b, 0x1b55, 0x1b73, 0x1bb9, 0x1bb3, 0x1bd4, 0x2b0a, 0x1bff, 0x1bfd]
other = [0x1b3d, 0x1ba4, 0x1ba1, 0x1ba0, 0x1bad, 0x1b8d, 0x1b83, 0x1bc7, 0x1b40, 0x1b07, 0x1b37, 0x1baf, 0x1b41, 0x1b4f, 0x1b3f,
         0x1b08, 0x1b2d, 0x1b89, 0x1b20, 0x1b44, 0x1b48, 0x1b7c, 0x1b7d, 0x1bc5]
print(" ".join("%04x" % p for p in k70 + other if "HID_QUIRK_NO_INIT_REPORTS" not in quirked.get(p, "")))
PY
)
		[ -z "$missing" ] && ok "every K70 model and the other wired Corsair keyboards have HID_QUIRK_NO_INIT_REPORTS" ||
			fail "Corsair keyboards without the quirk: $missing"
		dup=$(sed -n 's/^#define USB_DEVICE_ID_CORSAIR_\([A-Z0-9_]*\).*/\1/p' "$T/k/drivers/hid/hid-ids.h" | sort | uniq -d)
		[ -z "$dup" ] && ok "no ID defined twice" || fail "defined twice: $dup"
	else
		fail "the patch does not apply to 6.18.64"
	fi
else
	echo "  skip the real sources (no linux-6.18.tar.xz and patch-6.18.64.xz in $D)"
fi
exit $((fails > 0))
