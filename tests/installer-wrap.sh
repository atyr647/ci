#!/bin/sh
# run.tcl --wrap: the engine's output becomes protocol lines. rsync's last progress line can arrive with the next
# message on the same line (CI's runner, not this machine); the message must still be a LOG line, not dropped.
cd "$(dirname "$0")/.." || exit 1
RUN=srcpkgs/ribbon-installer/files/backend/run.tcl
fail=0
check() { d=$1; shift; if "$@"; then echo "  ok   $d"; else echo "  FAIL $d"; fail=1; fi; }
has() { printf '%s\n' "$out" | grep -q "$@"; }
out=$(tclsh8.6 "$RUN" --wrap -- sh -c '
	printf "\036RIBBON STEP 3 Copying Ribbon\n"
	printf "\r            138  70%%  130.86kB/s    0:00:00 (xfr#2, to-chk=1/4)"
	printf "\r            138 100%%  130.86kB/s    0:00:00 (xfr#3, to-chk=0/4)==> Mounting the new system\n"
	printf "            140 100%%  1.00kB/s    0:00:00==> Writing /etc/fstab\n"
	printf "==> Done\n\036RIBBON DONE\n"' 2>&1)
check "the message after rsync's last progress line is a LOG line" has -x "LOG {==> Mounting the new system}"
check "and after a progress line without rsync's file count" has -x "LOG {==> Writing /etc/fstab}"
check "the progress line itself is still progress" has "^PROGRESS 72 "
check "the install still ends DONE" test "$(printf '%s\n' "$out" | tail -n1)" = DONE
[ $fail = 0 ] || printf '%s\n' "$out" | sed 's/^/     /'
exit $fail
