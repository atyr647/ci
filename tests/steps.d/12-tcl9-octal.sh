#!/bin/sh
# Tcl 9 reads a number with a leading zero as decimal (TIP 114): 0644 is six hundred and forty-four, not rw-r--r--,
# while Tcl 8.6 read it as octal. An octal number in Tcl is written 0o644, which both read the same. This lints
# Ribbon's Tcl (srcpkgs, kit, the tests) for a leading-zero number where Tcl computes or compares with it (expr, if,
# while, a mode mask or test); what Tcl hands on as a string is not flagged: `file attributes -permissions 0644` and
# `open ... 0600` read their mode as octal in both, and a date's +0100, a USB or PCI id are text.
set -u
cd "$(dirname "$0")/../.." || exit 1
files=$( { find srcpkgs kit tests -type f \( -name '*.tcl' -o -name '*.tm' -o -name '*.test' \); \
	grep -rlE '^#!.*(tclsh|wish)|^exec (tclsh|wish)' srcpkgs kit 2>/dev/null; } | sort -u)
# shellcheck disable=SC2086
hits=$(grep -nHE '(expr|if \{|while \{|elseif \{|incr |[&|^] |[!=]= |[<>]=? )' $files 2>/dev/null \
	| grep -Ev ':[0-9]+:[[:space:]]*#' \
	| grep -E '(^|[^0-9A-Za-z_.,:/+#x\\-])0[0-7]{2,5}([^0-9A-Za-z_.:*]|$)' \
	| grep -Ev -- '-permissions 0[0-7]+|\{[A-Z ]*(CREAT|WRONLY|RDWR|RDONLY)[A-Z ]*\} 0[0-7]+|clock (format|scan)|return 0[0-7]+ *\}|" 0[0-7]{3,4} *\}|"[^"]*0[0-7]{2,}[^"]*"' || true)
if [ -z "$hits" ]; then
	echo "  ok   no leading-zero octal number in Tcl's arithmetic (Tcl 9 reads it as decimal; 0o644 reads the same in both)"
else
	printf '%s\n' "$hits" | sed 's/^/    /'
	echo "  FAIL a leading-zero number is computed with (Tcl 9 reads 0644 as decimal: write 0o644)"; exit 1
fi
