#!/bin/sh
# Properties on a system kit: its facts from the machine's set (kitd's /var/lib/kit, a fake one), the kits locked to
# it, the restart it waits for, and its changes through kitd (tests/properties-systemkit.tcl). Skips without tclsh8.6.
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v tclsh8.6 >/dev/null 2>&1 || { echo "  skip Properties on a system kit (no tclsh8.6)"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
if TMPDIR=$T timeout -k 5 60 tclsh8.6 -encoding utf-8 tests/properties-systemkit.tcl >"$T/out" 2>"$T/err"; then
	echo "  ok   Properties on a system kit: its facts, who uses it, the restart it waits for, changes through kitd ($(grep -c '^  ok ' "$T/out") checks)"
else cat "$T/out" "$T/err"; echo "  FAIL Properties on a system kit"; exit 1; fi
