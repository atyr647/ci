#!/bin/sh
# ribbon-session keeps what the session says (labwc and what it starts) in ~/.local/state/ribbon/session.log, the
# previous login's in session.log.old, so a desktop that does not come up leaves something to read: the login daemon
# keeps none of it (a desktop of kits that died at once, 11 Dec, left nothing).
set -u
cd "$(dirname "$0")/../.." || exit 1
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
S=srcpkgs/ribbon-desktop/files/bin/ribbon-session
mkdir -p "$T/bin" "$T/home"
printf '#!/bin/sh\necho "labwc says $*"\necho "labwc complains" >&2\n' > "$T/bin/labwc"; chmod 755 "$T/bin/labwc"
run() { env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T/home" DBUS_SESSION_BUS_ADDRESS=unix:path=/nowhere RIBBON_LOCALE_CONF=/nonexistent "$@" sh "$S" > "$T/out" 2>&1; }
run
L=$T/home/.local/state/ribbon/session.log
grep -q '^labwc says --merge-config$' "$L" 2>/dev/null && grep -q '^labwc complains$' "$L" && ! grep -q labwc "$T/out" &&
	ok "the session's output and errors go to ~/.local/state/ribbon/session.log" || bad "log: $(cat "$L" 2>&1) / out: $(cat "$T/out")"
grep -q '^ribbon-session: [0-9-]* [0-9:]* for ' "$L" && ok "  it starts with the time and the account" || bad "head: $(head -n1 "$L")"
echo first-login-marker >> "$L"
run
grep -q first-login-marker "$L.old" && ! grep -q first-login-marker "$L" && ok "the next login keeps the previous log as session.log.old" ||
	bad "rotation: $(ls "$T/home/.local/state/ribbon")"
run RIBBON_SESSION_LOG=-
grep -q '^labwc says' "$T/out" && ok "RIBBON_SESSION_LOG=- leaves the output where it was" || bad "RIBBON_SESSION_LOG=-: $(cat "$T/out")"
grep -q "session.log" build/live-rootfs/usr/lib/ribbon/ci-probe && ok "the ISO's CI probe prints it when the shell did not come up" || bad "ci-probe does not print the session log"
# the live system's report on the stick (RIBBON-REPORT.TXT on RIBBON-EFI): what the hardware is and what took it,
# and the session's and the installer's logs, for reading on another computer (the first real PC's keyboard did
# nothing and its installer did not open, and the live system kept no word of either where anyone could read it)
R=build/live-rootfs/usr/lib/ribbon/live-report
mkdir -p "$T/live/.local/state/ribbon"; : > "$T/marker"
echo "session-log-marker" > "$T/live/.local/state/ribbon/session.log"
echo "installer-log-marker" > "$T/live/.local/state/ribbon/installer.log"
RIBBON_LIVE_MARKER=$T/marker RIBBON_LIVE_HOME=$T/live sh "$R" --print > "$T/report" 2>&1
for s in "USB devices" "HID devices" "input devices (/proc/bus/input/devices)" "input devices as udev sees them" "modules loaded" \
	"kernel: warnings and worse" "kernel: USB, HID and input"; do
	grep -qF "==== $s" "$T/report" && ok "the report has: $s" || bad "the report has no section '$s'"
done
grep -q session-log-marker "$T/report" && grep -q installer-log-marker "$T/report" && ok "it carries the session's and the installer's logs" ||
	bad "the logs are not in the report"
# a first real PC showed one of its disks and no way on past "Where to install": the report now says what storage the
# kernel found, what the installer's probe made of it (the probe it kept), and which controllers carry the disks
echo "probe-marker" > "$T/live/.local/state/ribbon/installer-probe.txt"
RIBBON_LIVE_MARKER=$T/marker RIBBON_LIVE_HOME=$T/live sh "$R" --print > "$T/report" 2>&1
for s in "storage controllers (PCI class: vendor:device, driver)" "disks and partitions (lsblk)"; do
	grep -qF "==== $s" "$T/report" && ok "the report has: $s" || bad "the report has no section '$s'"
done
grep -A3 -F "==== what the installer's probe found" "$T/report" | grep -q probe-marker && ok "it carries the installer's saved probe" ||
	bad "the installer's probe is not in the report"
# the installer started from the desktop's card keeps its output too
L2=srcpkgs/ribbon-installer/files/bin/ribbon-installer-launch
mkdir -p "$T/fakebin" "$T/lh"; printf '#!/bin/sh\necho wish-says-hello >&2\n' > "$T/fakebin/wish"; chmod +x "$T/fakebin/wish"
PATH=$T/fakebin:$PATH HOME=$T/lh XDG_STATE_HOME= XDG_RUNTIME_DIR=$T/lh sh "$L2" 2>/dev/null </dev/null
grep -q wish-says-hello "$T/lh/.local/state/ribbon/installer.log" 2>/dev/null && grep -q '^ribbon-installer-launch: started' "$T/lh/.local/state/ribbon/installer.log" &&
	ok "the installer's launcher keeps what it says in installer.log when no terminal is watching" || bad "the launcher throws the installer's output away"
# key presses counted per device, from events as the kernel gives them (two presses, a release, a repeat, syncs)
mkdir -p "$T/input"
python3 -c 'import struct,sys
ev = lambda t, c, v: struct.pack("<qqHHi", 1, 2, t, c, v)
sys.stdout.buffer.write(ev(4, 4, 30) + ev(1, 30, 1) + ev(0, 0, 0) + ev(1, 30, 0) + ev(1, 31, 1) + ev(1, 31, 2) + ev(0, 0, 0))' > "$T/input/event7"
: > "$T/input/event8"
RIBBON_LIVE_MARKER=$T/marker RIBBON_REPORT_INPUT=$T/input RIBBON_REPORT_COUNT_DIR=$T/count sh "$R" --count
RIBBON_LIVE_MARKER=$T/marker RIBBON_LIVE_HOME=$T/live RIBBON_REPORT_COUNT_DIR=$T/count sh "$R" --print > "$T/report2" 2>&1
grep -qF '==== key presses the kernel delivered' "$T/report2" && grep -qx 'event7 ?: 2' "$T/report2" && grep -qx 'event8 ?: 0' "$T/report2" &&
	ok "it counts each device's key presses (not releases or repeats), and shows a silent device as 0" ||
	bad "key presses miscounted: $(grep '^event' "$T/report2" | tr '\n' ';')"
grep -qF '==== input devices the compositor has open' "$T/report2" && ok "it shows which input devices the compositor holds" ||
	bad "no compositor section"
RIBBON_LIVE_MARKER=$T/none sh "$R" --print > "$T/none.out" 2>&1; [ ! -s "$T/none.out" ] && ok "it does nothing on a system that is not live" || bad "it ran without the live marker"
grep -q 'ribbon-installer-launch > "${XDG_STATE_HOME:-$HOME/.local/state}/ribbon/installer.log" 2>&1 &' build/live-rootfs/etc/xdg/labwc/autostart &&
	ok "the live session keeps what the installer says in installer.log" || bad "the installer's output is thrown away"
grep -qx 'command = /usr/lib/ribbon/live-report' build/live-rootfs/etc/dinit.d/ribbon-live-report &&
	[ "$(readlink build/live-rootfs/etc/dinit.d/boot.d/ribbon-live-report)" = ../ribbon-live-report ] &&
	grep -q 'build/live-rootfs/usr/lib/ribbon/live-report" "$R/etc/kit-image/live-report"' build/kits/kit-image.sh &&
	ok "the live system runs it at boot (dinit's boot.d; kit-image.sh puts it in /etc/kit-image)" || bad "the report's service is not wired"
grep -q 'rm -f /etc/dinit.d/boot.d/ribbon-live-report /etc/dinit.d/ribbon-live-report /etc/kit-image/live-report' srcpkgs/ribbon-tools/files/bin/postinstall &&
	ok "an installed system does not keep it (postinstall live-cleanup)" || bad "live-cleanup leaves the report's service"
exit $fail
