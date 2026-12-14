#!/bin/sh
# kit and a busy mirror (srcpkgs/ribbon-kit/files/lib/net.tcl): a 429 or 503 is asked again after the mirror's
# Retry-After or a doubling wait, a minute in all; a 404 is not. tests/kit-net-busy.tcl runs against a local server that
# turns each file away once; skips without tclsh8.6 and python3 (the parallel download's part also needs curl).
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v tclsh8.6 >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || { echo "  skip kit busy mirror (needs tclsh8.6 and python3)"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
if TMPDIR=$T timeout -k 5 90 tclsh8.6 -encoding utf-8 tests/kit-net-busy.tcl >"$T/out" 2>&1; then
	echo "  ok   kit asks a busy mirror (429, 503) again, and gives up after a minute ($(grep -c '^  ok ' "$T/out") checks)"
else cat "$T/out"; echo "  FAIL kit and a busy mirror"; exit 1; fi
