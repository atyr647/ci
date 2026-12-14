#!/bin/sh
# Variable names Tcl 9 finds (docs/STACK.md §4, T1): Tcl 9 no longer looks a relative qualified variable name up in
# the global namespace (TIP 278), so `$theme::c(BAR)` from inside ::bar is "no such variable" there, `set theme::n`
# "parent namespace doesn't exist", and `info exists theme::n` silently 0, where 8.6 found ::theme. Ribbon writes
# such names absolute (::theme::c). build/tools/tcl9-qualify.py reads which namespace each line runs in:
#   1. on its fixture it flags exactly the lines marked "flag" (a child namespace's name and absolute names are kept)
#   2. nothing under srcpkgs, kit (but kit/poc) or tests is left
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v python3 >/dev/null 2>&1 || { echo "  skip Tcl 9 names (no python3)"; exit 0; }
fails=0
ok() { echo "  ok   $*"; }
fail() { echo "  FAIL $*"; fails=$((fails + 1)); }
fx=tests/fixtures/tcl9-names/sample.tcl
want=$(grep -n ';# flag' "$fx" | cut -d: -f1 | tr '\n' ' ')
got=$(python3 build/tools/tcl9-qualify.py "$fx" 2>/dev/null | sed -n 's/^[^:]*:\([0-9]*\):.*/\1/p' | sort -n | uniq | tr '\n' ' ')
[ "$got" = "$want" ] && ok "the fixture: the lines Tcl 9 breaks are flagged ($want), the others kept" ||
	fail "the fixture: flagged lines $got, want $want"
if out=$(python3 build/tools/tcl9-qualify.py 2>&1); then
	ok "no variable name under srcpkgs, kit or tests relies on 8.6's global fallback"
else
	echo "$out" | tail -n 12 | sed 's/^/       /'; fail "names that Tcl 9 does not find (build/tools/tcl9-qualify.py --fix writes them absolute)"
fi
exit $((fails > 0))
