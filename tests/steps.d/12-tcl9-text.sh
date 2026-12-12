#!/bin/sh
# Text Ribbon didn't write, on Tcl 9 (docs/STACK.md §4, T1): Tcl 9 decodes strictly, so bytes that aren't UTF-8
# fail a read (or `encoding convertfrom`) where 8.6 read them as Latin-1. Where the text comes from outside (a
# .desktop entry, a file the Inspector shows, a note imported, a drive's label, a %-escaped path) Ribbon asks for
# 8.6's reading (-profile tcl8): tests/outside-text.tcl under tclsh8.6, and under each tclsh9.x there is.
set -u
cd "$(dirname "$0")/../.." || exit 1
fails=0
n=0
for t in tclsh8.6 tclsh9.0 tclsh9.1; do
	command -v "$t" >/dev/null 2>&1 || continue
	n=$((n + 1))
	if out=$(TMPDIR=${TMPDIR:-/tmp} timeout -k 5 60 "$t" tests/outside-text.tcl 2>&1); then
		echo "  ok   $t reads outside text as 8.6 does ($(printf '%s\n' "$out" | grep -c '^  ok ') checks)"
	else
		printf '%s\n' "$out" | sed 's/^/       /'; echo "  FAIL $t: outside text (tests/outside-text.tcl)"; fails=$((fails + 1))
	fi
done
[ "$n" -gt 0 ] || echo "  skip outside text (no tclsh8.6 or tclsh9.x)"
exit $((fails > 0))
