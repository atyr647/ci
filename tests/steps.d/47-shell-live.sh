#!/bin/sh
# The desktop's surface (shell/mod-desk.tcl: the selection box, asked for after the second real-PC boot) and the live
# system's "Install Ribbon" card over it (shell/mod-live.tcl; the first real PC's installer did not open, and nothing
# on the desktop could open it again): a window of its own, drawn on the live system only, at the main display's
# top-left, opening the installer or bringing it forward, plain at rest and selected by a box (tests/shell-live.tcl).
# labwc keeps both under every window, and runs the root's menu and workspaces for the surface.
set -u
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok() { echo "  ok   $*"; }; bad() { echo "  FAIL $*"; fails=$((fails + 1)); }
rule=$(awk '/<windowRule identifier="RibbonShellLive"/,/<\/windowRule>/' srcpkgs/ribbon-desktop/files/xdg/labwc/rc.xml)
printf '%s\n' "$rule" | grep -q 'serverDecoration="no" skipTaskbar="yes" skipWindowSwitcher="yes" fixedPosition="yes"' &&
	printf '%s\n' "$rule" | grep -q '<action name="ToggleAlwaysOnBottom" />' && printf '%s\n' "$rule" | grep -q '<action name="ToggleOmnipresent" />' &&
	ok "labwc keeps the card under every window, on every workspace, undecorated, out of the task list and Alt+Tab" || bad "rc.xml has no rule for RibbonShellLive"
desk=$(awk '/<windowRule identifier="RibbonShellDesk"/,/<\/windowRule>/' srcpkgs/ribbon-desktop/files/xdg/labwc/rc.xml)
printf '%s\n' "$desk" | grep -q 'serverDecoration="no" skipTaskbar="yes" skipWindowSwitcher="yes" fixedPosition="yes"' &&
	printf '%s\n' "$desk" | grep -q '<action name="ToggleAlwaysOnBottom" />' && printf '%s\n' "$desk" | grep -q '<action name="ToggleOmnipresent" />' &&
	ok "labwc keeps the desktop's surface under every window, on every workspace, out of the task list and Alt+Tab" || bad "rc.xml has no rule for RibbonShellDesk"
client=$(awk '/<context name="Client">/,/<\/context>/' srcpkgs/ribbon-desktop/files/xdg/labwc/rc.xml)
printf '%s\n' "$client" | grep 'button="Right" action="Press"' | grep -q '<query identifier="RibbonShellDesk" /><then><action name="ShowMenu" menu="root-menu" />' &&
	ok "a right click on the desktop's surface opens the desktop's menu" || bad "rc.xml: no root-menu for the desktop's surface"
[ "$(printf '%s\n' "$client" | grep -c 'action="Scroll"><action name="If"><query identifier="RibbonShellDesk" /><then><action name="GoToDesktop"')" = 2 ] &&
	ok "the wheel on it changes workspaces, as on the root" || bad "rc.xml: the wheel on the desktop's surface does not change workspaces"
[ "$(printf '%s\n' "$client" | grep 'action="Press"' | grep -c '<action name="Focus" /><action name="If"><query identifier="RibbonShellDesk" />.*<else><action name="Raise" /></else>')" = 3 ] &&
	ok "every other window is still focused and raised by a press; the surface is never raised" || bad "rc.xml: a press does not focus and raise windows, or raises the desktop"
guard='<action name="If"><query identifier="RibbonShellDesk" /><query identifier="RibbonShellLive" /><else>'
keys=$(awk '/<keyboard>/,/<\/keyboard>/' srcpkgs/ribbon-desktop/files/xdg/labwc/rc.xml)
n=0
for k in 'W-f"><action name="If">.*<else><action name="ToggleFullscreen"' 'W-a"><action name="If">.*<else><action name="ToggleMaximize"' \
	'W-Left".*<else><action name="SnapToEdge" direction="left"' 'W-Right".*<else><action name="SnapToEdge" direction="right"' \
	'W-Up".*<else><action name="SnapToEdge" direction="up"' 'W-Down".*<else><action name="SnapToEdge" direction="down"'; do
	printf '%s\n' "$keys" | grep "$k" | grep -qF "$guard" && n=$((n + 1))
done
[ "$n" = 6 ] && ok "fullscreen, maximize and the snaps leave the desktop's surface alone (it can be focused as it maps)" ||
	bad "rc.xml: $((6 - n)) of the window shortcuts could act on the desktop's surface"
if command -v xvfb-run >/dev/null 2>&1 && command -v wish8.6 >/dev/null 2>&1; then
	T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
	: > "$T/live"
	modes=plain
	if [ -n "${RBNALPHA_LIB:-}" ] && [ -f "$RBNALPHA_LIB" ]; then modes="plain desk"
	else echo "  skip the desktop's surface (no RBNALPHA_LIB: rbnalpha is not built)"; fi
	for mode in $modes; do
		off=; [ $mode = plain ] && off=1
		for expect in card none; do
			marker=$T/live; [ $expect = none ] && marker=$T/absent
			if env ${off:+RBNALPHA_OFF=1} HOME=$T/h-$mode-$expect XDG_RUNTIME_DIR=$(mktemp -d -p "$T") RIBBON_LIVE_MARKER=$marker \
				RIBBON_LIVE_EXPECT=$expect RIBBON_LIVE_MODE=$mode RIBBON_SHELL_TEST=tests/shell-live.tcl timeout -k 5 60 \
				xvfb-run -a -s "-screen 0 1440x900x24" wish8.6 -encoding utf-8 srcpkgs/ribbon-desktop/files/shell/main.tcl \
				-name ribbon-shell > "$T/out" 2>&1
			then sed 's/^ */  /' "$T/out" | grep '^  ok' | sed "s/^  ok */  ok   ($mode) /"
			else sed 's/^/       /' "$T/out"; bad "the live card scene ($mode, $expect)"; fi
		done
	done
else echo "  skip the live card scene (no xvfb-run or wish8.6)"; fi
[ $fails -eq 0 ] || exit 1
