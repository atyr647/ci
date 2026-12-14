#!/bin/sh
# Ribbon's font names reach a wish started from the source tree. Tk 9 reads fontconfig's configuration while
# wish starts, before the script runs, so shell/text.tcl setting FONTCONFIG_FILE from inside the script (enough
# for Tk 8.6) came too late and every "Ribbon ..." family fell back to the default face: wrong letters and
# weights in every scene a test compares with its board. tests/fonts-env.sh exports the file before wish starts
# (tests/run.sh sources it). This starts wish the way the steps do and checks that each name opens the family
# fonts.conf gives it, for the families this machine has.
set -u
cd "$(dirname "$0")/../.." || exit 1
if ! command -v wish8.6 >/dev/null 2>&1 || ! command -v xvfb-run >/dev/null 2>&1; then
	echo "  skip Ribbon's font names in wish (no wish8.6 / xvfb-run)"; exit 0
fi
. tests/fonts-env.sh
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
cat > "$T/fonts.tcl" <<'EOF'
source -encoding utf-8 srcpkgs/ribbon-desktop/files/shell/text.tcl
# each name and the families fonts.conf gives it (the first one installed is used)
set names {
	"Ribbon Inter 400" {Inter} "Ribbon Inter 600" {Inter} "Ribbon Inter 700" {Inter}
	"Ribbon Space Grotesk 600" {{Space Grotesk SemiBold} {Space Grotesk}} "Ribbon Space Grotesk 700" {{Space Grotesk}}
	"Ribbon Mono" {{JetBrains Mono}}
}
set have [font families]
set bad 0; set n 0
foreach {name want} $names {
	set want [lmap f $want { expr {$f in $have ? $f : [continue]} }]
	if {![llength $want]} continue
	incr n
	text::font ::probe $name 20
	set got [font actual ::probe -family]
	if {$got in $want} {
		puts "  ok   \"$name\" opens $got (Tk [info patchlevel])"
	} else {
		puts "  FAIL \"$name\" opens $got, not [lindex $want 0] (Tk [info patchlevel])"; set bad 1
	}
}
if {!$n} { puts "  skip Ribbon's font names in wish (none of Inter, Space Grotesk, JetBrains Mono is installed)" }
exit $bad
EOF
if timeout -k 10 60 xvfb-run -a -s "-screen 0 640x480x24" wish8.6 -encoding utf-8 "$T/fonts.tcl" > "$T/out" 2>&1; then
	cat "$T/out"
else
	cat "$T/out"; echo "  FAIL Ribbon's font names in wish"; exit 1
fi
