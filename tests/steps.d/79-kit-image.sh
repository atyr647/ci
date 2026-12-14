#!/bin/sh
# build/kits/kit-image.sh (a system made of kits, made bootable and booted in QEMU): what can be checked of it without
# the built set, which takes hours to build (docs/RECIPES.md records its boots): it parses, shellcheck has no warning,
# it says what it needs when it is not given it, and its verdict is read off the serial log as documented.
set -u
cd "$(dirname "$0")/../.." || exit 1
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
K=build/kits/kit-image.sh
sh -n "$K" && ok "kit-image.sh parses" || bad "kit-image.sh does not parse"
if command -v shellcheck >/dev/null 2>&1; then
	shellcheck -S warning "$K" > "$T/sc" 2>&1 && ok "shellcheck: no warnings" || bad "shellcheck: $(head -n 5 "$T/sc")"
fi
sh "$K" > "$T/o" 2>&1 && bad "no arguments ran" || { grep -q 'usage: kit-image.sh OUT DIR | kit-image.sh boot DIR' "$T/o" && ok "without arguments it says how it is called" || bad "usage: $(cat "$T/o")"; }
mkdir "$T/d"
sh "$K" boot "$T/d" > "$T/o" 2>&1 && bad "boot without an image ran" || { grep -q "no $T/d/root.ext4" "$T/o" && ok "boot without an image says which file is missing" || bad "boot: $(cat "$T/o")"; }
# the probe in the image and the verdict agree on the words: every check is "KITIMG ok|FAIL ...", the end "KITIMG done"
n=$(grep -c 'ok "\|chk "' "$K"); [ "$n" -ge 20 ] && grep -q 'echo "KITIMG done"' "$K" && grep -q "grep -q '^KITIMG done'" "$K" &&
	ok "the image's probe makes $n checks and the verdict waits for its last line" || bad "the probe or the verdict ($n checks)"
grep -q 'TEST image' "$K" && grep -q 'tests/fixtures/kittrust' "$K" && ok "it says its kits are signed with the test keys (no machine trusts them)" || bad "the test keys are not named"
# a release image's repository is the one to publish (docs/UPDATES.md): only a test image's is removed
rm_repo=$(grep -n 'rm -rf .*"\$W/repo"' "$K")
[ "$(echo "$rm_repo" | wc -l)" = 1 ] && echo "$rm_repo" | grep -q '\[ -n "\${KIT_IMAGE_RELEASE:-}" \] || rm -rf "\$W/repo"$' &&
	ok "a release image keeps its signed repository in DIR/work/repo" || bad "the repository is removed: $rm_repo"

# ---- the desktop (KIT_IMAGE_SYSTEM=desktop): Ribbon's own system from its kits, held to the ISO's probe --------------
KIT_IMAGE_SYSTEM=bogus sh "$K" "$T" "$T/x" > "$T/o" 2>&1 && bad "KIT_IMAGE_SYSTEM=bogus ran" ||
	{ grep -q 'KIT_IMAGE_SYSTEM=bogus: test or desktop' "$T/o" && ok "an unknown KIT_IMAGE_SYSTEM is refused" || bad "bogus: $(cat "$T/o")"; }
svc() { sed -n "s/^[[:space:]]*for s in \(greetd .*\); do$/\1/p" "$1"; }
# the live system's services (those the Void-built ISO enabled, whose build is gone)
[ "$(svc "$K")" = "greetd NetworkManager bluetoothd power-profiles-daemon scx agetty@tty2 agetty@tty3" ] &&
	ok "the desktop enables the live system's services ($(svc "$K"))" || bad "services: kit-image '$(svc "$K")'"
grep -q 'build/live-rootfs/usr/lib/ribbon/ci-probe' "$K" && grep -q 'cp -a "$ROOT/build/live-rootfs/etc/." "$R/etc/"' "$K" &&
	ok "it takes the ISO's live files and probe (build/live-rootfs)" || bad "the live files are not the ISO's"
# the verdict, from a stand-in for QEMU that writes the serial log a boot would
mkdir -p "$T/b" "$T/bin"; for f in root.ext4 vmlinuz initramfs.img; do : > "$T/b/$f"; done; echo desktop > "$T/b/system"
printf 'PNGDATA' | base64 > "$T/shot.b64"
cat > "$T/bin/qemu-system-x86_64" <<QEMU
#!/bin/sh
for a; do case \$a in file:*) log=\${a#file:} ;; esac; done
{ cat "$T/lines"; echo RIBBON-CI-SHOT-BEGIN; cat "$T/shot.b64"; echo RIBBON-CI-SHOT-END; echo 'RIBBON-CI done'; } > "\$log"
sleep 30
QEMU
chmod 755 "$T/bin/qemu-system-x86_64"
printf 'RIBBON-CI ok   dinit is PID 1 (after 0 s)\r\nRIBBON-CI FAIL the Ribbon shell is running (not within 90 s)\r\n' > "$T/lines"
PATH=$T/bin:$PATH BOOT_SECONDS=60 sh "$K" boot "$T/b" > "$T/o" 2>&1 && bad "a boot with a FAIL line passed" ||
	{ grep -q 'RESULT kit-image desktop: FAILED (the Ribbon shell is running (not within 90 s);)' "$T/o" &&
	  ok "a desktop boot fails on the probe's FAIL line, and names it" || bad "verdict: $(cat "$T/o")"; }
[ "$(cat "$T/b/session.png" 2>/dev/null)" = PNGDATA ] && [ ! -e "$T/b/boot.ext4" ] &&
	ok "  the probe's screenshot is kept (session.png) and the boot's disk is not" || bad "session.png: $(ls "$T/b")"
printf 'RIBBON-CI ok   dinit is PID 1 (after 0 s)\nRIBBON-CI ok   the Ribbon shell is running (after 4 s)\n' > "$T/lines"
PATH=$T/bin:$PATH BOOT_SECONDS=60 sh "$K" boot "$T/b" > "$T/o" 2>&1 && grep -q 'RESULT kit-image desktop: ok (2 checks' "$T/o" &&
	ok "and passes when every check is ok and the probe is done" || bad "verdict: $(cat "$T/o")"
exit $fail
