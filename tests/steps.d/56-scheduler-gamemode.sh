#!/bin/sh
# `ribbon-scheduler gamemode on|off` (srcpkgs/ribbon-tools/files/bin/ribbon-scheduler), run by GameMode when a game starts
# and ends: the power mode goes to performance and back to balanced through power-profiles-daemon's D-Bus property
# (dbus-send, the dbus kit's), since powerprofilesctl (Python with PyGObject) is not shipped; the marker file is made and
# removed and the scheduler restarted. dbus-send, dinitctl and id are stubs that log their calls.
set -u
cd "$(dirname "$0")/../.." || exit 1
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
mkdir -p "$T/bin" "$T/run"
sed -e "s|/usr/lib/ribbon/common.sh|$(pwd)/srcpkgs/ribbon-tools/files/lib/common.sh|" \
	-e "s|/run/ribbon/gamemode|$T/run/gamemode|g" -e "s|^CONF=.*|CONF=$T/scheduler.conf|" \
	srcpkgs/ribbon-tools/files/bin/ribbon-scheduler >"$T/ribbon-scheduler"
for c in dbus-send dinitctl powerprofilesctl; do
	printf '#!/bin/sh\necho "%s $*" >>"%s/calls"\n' "$c" "$T" >"$T/bin/$c"
done
printf '#!/bin/sh\necho 0\n' >"$T/bin/id"
chmod +x "$T/bin/"*
run() { PATH=$T/bin:$PATH bash "$T/ribbon-scheduler" gamemode "$1" >"$T/out" 2>&1; }

run on
grep -qx "dbus-send --system --print-reply --dest=net.hadess.PowerProfiles /net/hadess/PowerProfiles org.freedesktop.DBus.Properties.Set string:net.hadess.PowerProfiles string:ActiveProfile variant:string:performance" "$T/calls" 2>/dev/null &&
	ok "gamemode on sets ActiveProfile performance over the system bus" || bad "gamemode on: $(cat "$T/calls" 2>/dev/null)"
[ -e "$T/run/gamemode" ] && ok "and makes the marker" || bad "no marker after gamemode on"
grep -q '^dinitctl restart scx' "$T/calls" && ok "and restarts the scheduler with its game-mode flags" || bad "no restart: $(cat "$T/calls")"
: >"$T/calls"
run off
grep -qx "dbus-send --system --print-reply --dest=net.hadess.PowerProfiles /net/hadess/PowerProfiles org.freedesktop.DBus.Properties.Set string:net.hadess.PowerProfiles string:ActiveProfile variant:string:balanced" "$T/calls" &&
	ok "gamemode off sets it back to balanced" || bad "gamemode off: $(cat "$T/calls")"
[ ! -e "$T/run/gamemode" ] && ok "and removes the marker" || bad "marker left after gamemode off"
! grep -q powerprofilesctl "$T/calls" && ok "powerprofilesctl is not run" || bad "powerprofilesctl run"
exit $fail
