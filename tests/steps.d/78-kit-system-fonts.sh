#!/bin/sh
# kit's system scope makes the system's font cache again when a system change brings, changes or drops fonts
# (srcpkgs/ribbon-kit/files/lib/system.tcl, FontsChanged, FontCache; decision 191): tests/kit-system-fonts.tcl with a
# stand-in for fc-cache. Needs no Mk4tcl, root or mounts; skips without tclsh8.6.
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v tclsh8.6 >/dev/null 2>&1 || { echo "  skip kit's font cache (no tclsh8.6)"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
if TMPDIR=$T timeout -k 5 60 tclsh8.6 -encoding utf-8 tests/kit-system-fonts.tcl >"$T/out" 2>&1; then
	echo "  ok   a change to the fonts in the system view makes the font cache again ($(grep -c '^  ok ' "$T/out") checks)"
else cat "$T/out"; echo "  FAIL kit's font cache"; exit 1; fi
