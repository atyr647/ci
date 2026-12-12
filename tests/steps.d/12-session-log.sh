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
exit $fail
