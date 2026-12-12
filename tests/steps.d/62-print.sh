#!/bin/sh
# Print (apps/print, ribbon-print; decision 172) under xvfb with stand-ins for lpstat and lp (tests/print-scene.tcl):
# the printers and the default, choosing, copies, the lp call, lp's refusal in its own words, no CUPS at all. Then
# shell/print.tcl, the apps' way in: a text written to a file only this account reads, and ribbon-print given it.
set -u
cd "$(dirname "$0")/../.." || exit 1
if ! command -v wish8.6 >/dev/null 2>&1 || ! command -v xvfb-run >/dev/null 2>&1; then echo "  skip Print (no wish8.6 / xvfb-run)"; exit 0; fi
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
D=$PWD/srcpkgs/ribbon-desktop/files
mkdir -p "$T/bin" "$T/nocups"
cat > "$T/bin/lpstat" <<'S'
#!/bin/sh
case $1 in
	-e) printf 'Office_Laser\nHP_DeskJet_2700\nBrother_HL_L2350\n' ;;
	-d) echo "system default destination: HP_DeskJet_2700" ;;
esac
S
cat > "$T/bin/lp" <<'S'
#!/bin/sh
if [ "$(cat "$LP_MODE")" = fail ]; then echo "lp: The printer or class does not exist." >&2; exit 1; fi
echo "$*" > "$LP_LOG"
echo "request id is x-1 (1 file(s))"
S
printf '#!/bin/sh\necho "lpstat: Scheduler is not running." >&2\nexit 1\n' > "$T/nocups/lpstat"
chmod 755 "$T/bin/lpstat" "$T/bin/lp" "$T/nocups/lpstat"
echo "eggs" > "$T/list.txt"; echo ok > "$T/mode"
fails=0
run() { # CASE PATH-DIR
	if env PATH="$2:$PATH" HOME="$T" XDG_CACHE_HOME="$T/cache" TCLLIBPATH="$D" RIBBON_PRINT_SCENE="$PWD/tests/print-scene.tcl" \
		PRINT_CASE="$1" PRINT_RESULT="$T/$1.res" PRINT_FILE="$T/list.txt" LP_LOG="$T/lp.log" LP_MODE="$T/mode" \
		timeout -k 5 60 xvfb-run -a -s "-screen 0 1440x900x24" wish8.6 -encoding utf-8 "$D/apps/print/main.tcl" "$T/list.txt" "Shopping list" >"$T/out" 2>&1; then
		sed 's/^/  /' "$T/$1.res"
	else
		[ -f "$T/$1.res" ] && sed 's/^/  /' "$T/$1.res"; sed 's/^/       /' "$T/out"; echo "  FAIL Print ($1)"; fails=$((fails + 1))
	fi
}
run printers "$T/bin"
run nocups "$T/nocups"
# shell/print.tcl: print::text writes a private file under $XDG_RUNTIME_DIR/ribbon-print and hands it to ribbon-print
printf '#!/bin/sh\necho "$1|$2" > "%s/cmd.log"\n' "$T" > "$T/bin/fake-print"; chmod 755 "$T/bin/fake-print"
mkdir -p "$T/rt"
out=$(env XDG_RUNTIME_DIR="$T/rt" RIBBON_PRINT_CMD="$T/bin/fake-print" tclsh8.6 <<TCL
source $D/shell/print.tcl
puts [print::text "a note\nsecond line" "My note"]
TCL
)
sleep 0.3
f=$(cut -d'|' -f1 "$T/cmd.log" 2>/dev/null)
if [ "$out" = 1 ] && [ "$(cut -d'|' -f2 "$T/cmd.log")" = "My note" ] && [ "$(stat -c %a "$f")" = 600 ] && [ "$(stat -c %a "$T/rt/ribbon-print")" = 700 ] &&
	[ "$(printf 'a note\nsecond line')" = "$(cat "$f")" ]; then
	echo "  ok   print::text writes the text to a file only this account reads (0600 in a 0700 folder) and opens Print on it, titled"
else echo "  FAIL print::text: $out, $(cat "$T/cmd.log" 2>/dev/null), $(stat -c %a "$f" 2>&1)"; fails=$((fails + 1)); fi
[ "$fails" -eq 0 ]
