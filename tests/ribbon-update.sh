#!/bin/bash
# ribbon-update (srcpkgs/ribbon-tools/files/bin/ribbon-update) on the real seam (lib/pkg.sh, pkg-update.sh), with
# stand-ins: kit, ribbon-snapshot, ribbon-limine, flatpak, runuser and id on PATH log what they are asked; kit's
# system check can add a kernel's /usr/lib/modules directory (RIBBON_MODULES). Checked:
#   1. ribbon update in a terminal: the system's kits (kit check --yes, as root: kitd takes the snapshot), the boot
#      menu, flatpak, then kit check as the person who ran sudo (runuser), with -y as --yes; a new kernel writes
#      RIBBON_RUN/reboot-required and the reboot line follows; none without one; run as root itself, kit is not
#      run for root's apps; kit's failures are ribbon update's, with what they mean;
#   2. no package manager: said, exit 0; --no-snapshot is gone (kitd always takes its snapshot);
#   3. --tcl (the desktop): nothing waits outside kit, so the plan is "Nothing to update outside kit" and the cache
#      file is emptied; --tcl --yes: the system's kits, a done line with no rows, no app kits; Flatpak's updates
#      (the system's installation and the person's own) are plan rows tagged flatpak, in the cache file, and
#      --tcl --yes updates both and gives them as done rows;
#   4. no xbps command, Void path, runit conversion or snapshot of its own in ribbon-update.
set -u
cd "$(dirname "$0")/.." || exit 1
REPO=$PWD
LIB=$REPO/srcpkgs/ribbon-tools/files/lib
RU=$REPO/srcpkgs/ribbon-tools/files/bin/ribbon-update
fails=0
ok() { echo "  ok   $*"; }
fail() { echo "  FAIL $*"; fails=$((fails + 1)); }
check() { local d=$1; shift; if "$@"; then ok "$d"; else fail "$d"; fi; }
T=$(mktemp -d)
[ -n "$T" ] && [ -d "$T" ] || exit 1
trap 'rm -rf "$T"' EXIT
S=$T/stubs LOG=$T/log
mkdir -p "$S" "$T/modules/6.18.58_1"
export STUB_LOG=$LOG STUB_DIR=$T

# ---- stand-ins -----------------------------------------------------------------
# kit: logs its words and HOME; `check` as root (the system's kits) adds the kernel in $STUB_DIR/new-kernel and
# answers with $STUB_DIR/kit-rc
cat > "$S/kit" <<'EOF'
#!/bin/sh
echo "kit $* [HOME=$HOME]" >> "$STUB_LOG"
if [ "$1" = check ] && [ "$(id -u)" = 0 ]; then
	[ -s "$STUB_DIR/new-kernel" ] && mkdir -p "$STUB_DIR/modules/$(cat "$STUB_DIR/new-kernel")"
	[ -s "$STUB_DIR/kit-rc" ] && exit "$(cat "$STUB_DIR/kit-rc")"
fi
exit 0
EOF
cat > "$S/ribbon-snapshot" <<'EOF'
#!/bin/sh
echo "ribbon-snapshot $*" >> "$STUB_LOG"
[ "$1" = backend ] && echo btrfs
exit 0
EOF
printf '#!/bin/sh\necho "ribbon-limine $*" >> "$STUB_LOG"\n' > "$S/ribbon-limine"
# flatpak: logs its words; `list` and `remote-ls` of an installation (--system, --user) answer with
# $STUB_DIR/fp-list--INST and fp-updates--INST (tab-separated, as flatpak prints columns into a pipe)
cat > "$S/flatpak" <<'EOF'
#!/bin/sh
echo "flatpak $*" >> "$STUB_LOG"
case $1 in
list) [ -f "$STUB_DIR/fp-list$2" ] && cat "$STUB_DIR/fp-list$2" ;;
remote-ls) [ -f "$STUB_DIR/fp-updates$2" ] && cat "$STUB_DIR/fp-updates$2" ;;
update) echo "Looking for updates…"; echo "Updating 1/1… done" ;;
esac
exit 0
EOF
# runuser drops root: id answers 1000 for what it runs
printf '#!/bin/sh\necho "runuser $1 $2" >> "$STUB_LOG"\nshift 3\nSTUB_UID=1000 exec "$@"\n' > "$S/runuser"
cat > "$S/id" <<'EOF'
#!/bin/sh
case "$*" in -u) echo "${STUB_UID:-0}" ;; -un) [ "${STUB_UID:-0}" = 0 ] && echo root || echo person ;; *) exec /usr/bin/id "$@" ;; esac
EOF
printf '#!/bin/sh\n[ "$1" = passwd ] && [ "$2" = person ] && echo "person:x:1000:1000::/home/person:/bin/sh"\n' > "$S/getent"
# xbps's commands: nothing may run them
for c in xbps-install xbps-query; do printf '#!/bin/sh\necho "%s $*" >> "$STUB_LOG"\n' "$c" > "$S/$c"; done
chmod +x "$S"/*
KPATH=$S:$PATH
# a PATH without kit (no package manager): the stand-ins but kit
NOK=$T/nokit; mkdir -p "$NOK"
for f in "$S"/*; do [ "${f##*/}" = kit ] || ln -s "$f" "$NOK/${f##*/}"; done
# (a directory that holds kit is replaced by links to its other commands, rather than dropped: on a system of kits,
# kit is in /usr/bin beside sh and bash)
nopm_path() {
	local d f c n=0 out=
	while read -r d; do
		[ -n "$d" ] || continue
		if [ -x "$d/kit" ]; then
			n=$((n + 1)); mkdir -p "$T/nopm$n"
			for f in "$d"/*; do
				c=${f##*/}
				[ "$c" = kit ] && continue
				[ -x "$f" ] && ln -s "$f" "$T/nopm$n/$c"
			done
			d=$T/nopm$n
		fi
		out=$out${out:+:}$d
	done <<EOF_PATH
$(printf '%s' "$PATH" | tr ':' '
')
EOF_PATH
	printf '%s' "$out"
}
NPATH=$NOK:$(nopm_path)

reset() {
	rm -rf "$T/run" "$T/modules" "$T/new-kernel" "$T/kit-rc" "$T"/fp-*; mkdir -p "$T/modules/6.18.58_1"
	: > "$LOG"
}
ru() { env PATH="${RUPATH:-$KPATH}" HOME="$T/home" XDG_CACHE_HOME="$T/cache" RIBBON_LIB="$LIB" RIBBON_RUN="$T/run" RIBBON_MODULES="$T/modules" \
	RIBBON_ROOT= RIBBON_PKG_BACKEND= SUDO_USER="${SUDO_USER:-}" STUB_UID="${STUB_UID:-0}" bash "$RU" "$@"; }
logged() { grep -qxF -- "$1" "$LOG"; }
nolog() { ! grep -q -- "$1" "$LOG"; }

# ---- 1. ribbon update in a terminal --------------------------------------------------
echo "ribbon update"
reset; echo 6.18.60-ribbon_1 > "$T/new-kernel"
out=$(SUDO_USER=person ru -y 2>&1); rc=$?
order=$(grep -v '^ribbon-snapshot backend' "$LOG" | tr '\n' '|')
FPL="--columns=application,branch,version" FPR="--updates --columns=application,branch,name,version,download-size"
want="kit check --yes [HOME=$T/home]|ribbon-snapshot prune|flatpak list --system $FPL|flatpak remote-ls --system $FPR|flatpak update --system -y --noninteractive|"
want="${want}runuser -u person|flatpak list --user $FPL|runuser -u person|flatpak remote-ls --user $FPR|runuser -u person|flatpak update --user -y --noninteractive|"
want="${want}runuser -u person|kit check --yes [HOME=/home/person]|"
check "the system's kits, the boot menu, Flatpak (the system's, then the person's own as the person), then kit check --yes as the person (exit $rc)" test "$rc:$order" = "0:$want"
[ "$rc:$order" = "0:$want" ] || printf '       got:  %s\n       want: %s\n' "$order" "$want"
check "no snapshot of its own (kitd takes it) and no xbps" sh -c "! grep -q -e 'ribbon-snapshot pre' -e xbps '$LOG'"
check "a new kernel writes RIBBON_RUN/reboot-required" test -e "$T/run/reboot-required"
check "and a reboot is recommended" sh -c "printf '%s\n' \"\$1\" | grep -qxF 'A reboot is recommended (new kernel).'" - "$out"
reset
out=$(SUDO_USER=person ru -y 2>&1); rc=$?
check "an update without a new kernel: no flag, no reboot line" sh -c "[ $rc = 0 ] && [ ! -e '$T/run/reboot-required' ] && ! printf '%s' \"\$1\" | grep -q -e 'reboot is recommended' -e 'Restart to finish'" - "$out"
reset; mkdir -p "$T/run"; : > "$T/run/reboot-required"
out=$(SUDO_USER=person ru -y 2>&1)
check "a flag another tool wrote (pending's GPU driver) still gives the reboot line" sh -c "printf '%s\n' \"\$1\" | grep -qxF 'A reboot is recommended.'" - "$out"
reset
out=$(SUDO_USER=person ru 2>&1); rc=$?
check "without -y: the person's kit check asks (no --yes)" logged "kit check [HOME=/home/person]"
reset
out=$(ru 2>&1); rc=$?
check "run as root itself: kit is not run for root's apps, and it says so" sh -c "[ \"\$(grep -c '^kit ' '$LOG')\" = 1 ] && printf '%s' \"\$1\" | grep -q 'Not checking app kits'" - "$out"
reset; echo 3 > "$T/kit-rc"
out=$(SUDO_USER=person ru -y 2>&1); rc=$?
check "no mirror answered (3): ribbon update fails with it, says nothing was changed, no rollback advice" sh -c "[ $rc = 3 ] && printf '%s' \"\$1\" | grep -q 'no update server could be reached. Nothing was changed' && ! printf '%s' \"\$1\" | grep -q rollback" - "$out"
reset; echo 4 > "$T/kit-rc"
out=$(SUDO_USER=person ru -y 2>&1); rc=$?
check "nothing verified (4): fails with 4, nothing was changed, no rollback advice" sh -c "[ $rc = 4 ] && printf '%s' \"\$1\" | grep -q 'could not be verified. Nothing was changed' && ! printf '%s' \"\$1\" | grep -q rollback" - "$out"
reset; echo 2 > "$T/kit-rc"
out=$(SUDO_USER=person ru -y 2>&1); rc=$?
check "any other failure keeps the way back (sudo ribbon rollback)" sh -c "[ $rc = 2 ] && printf '%s' \"\$1\" | grep -q 'update exited with 2. To undo everything: sudo ribbon rollback'" - "$out"
reset
out=$(STUB_UID=1000 ru -y 2>&1); rc=$?
check "not root: refused, nothing run" sh -c "[ $rc = 1 ] && [ ! -s '$LOG' ]"
out=$(ru --frobnicate 2>&1); rc=$?
check "an unknown option is refused" sh -c "[ $rc = 1 ] && printf '%s' \"\$1\" | grep -q 'unknown option --frobnicate'" - "$out"

# ---- 2. no package manager; --no-snapshot ----------------------------------------------
reset
out=$(RUPATH=$NPATH ru -y 2>&1); rc=$?
check "a system without kit: says so, nothing run, exit 0" sh -c "[ $rc = 0 ] && printf '%s' \"\$1\" | grep -q 'no package manager Ribbon can use' && ! grep -q -e '^kit ' -e 'ribbon-snapshot pre' -e xbps '$LOG'" - "$out"
reset
out=$(SUDO_USER=person ru --no-snapshot -y 2>&1); rc=$?
check "--no-snapshot is not an option any more (kitd always takes its snapshot)" sh -c "[ $rc = 1 ] && [ ! -s '$LOG' ] && printf '%s' \"\$1\" | grep -q 'unknown option --no-snapshot'" - "$out"

# ---- 3. --tcl, for the desktop --------------------------------------------------
echo "ribbon update --tcl"
tclcheck() { # SCRIPT with $out as `out`
	printf '%s' "$out" > "$T/out.txt"
	tclsh8.6 <<EOF
set out [read [open $T/out.txt]]
foreach l [split \$out \n] { if {[llength \$l] == 2 && [lindex \$l 0] in {plan done}} { set [lindex \$l 0] [lindex \$l 1] } }
if {[catch {$1} r] || !\$r} { puts stderr "tcl check: \$r"; exit 1 }
EOF
}
reset
mkdir -p "$T/cache/ribbon"; printf 'checked 1 updates {{name linux6.18 short linux6.18 version 6.18.58 new 6.18.60 flags restart download 1}}\n' > "$T/cache/ribbon/system-updates"
out=$(STUB_UID=1000 ru --tcl 2>&1); rc=$?
check "the plan, as a user: nothing outside kit, exit 0, nothing run but Flatpak's questions" sh -c "[ $rc = 0 ] && [ \"\$1\" = 'Nothing to update outside kit' ] && ! grep -v -e '^flatpak list ' -e '^flatpak remote-ls ' '$LOG'" - "$out"
check "and an earlier cache file (a Void system's packages) is emptied" grep -q '^checked [0-9]* updates {}$' "$T/cache/ribbon/system-updates"
if command -v tclsh8.6 >/dev/null 2>&1; then
	reset; echo 6.18.60-ribbon_1 > "$T/new-kernel"
	out=$(SUDO_USER=person ru --tcl --yes 2>&1); rc=$?
	tclcheck 'expr {[dict get $done rows] eq {} && [dict get $done restart] eq {} && [dict get $done stale] eq {} && [string is integer -strict [dict get $done time]]}' &&
		ok "--tcl --yes: the done line, with no rows (kit's own done line has the system's kits)" || fail "the done line ($rc): $out"
	check "--tcl --yes: the system's kits and no app kits (the desktop runs kit)" sh -c "[ \"\$(grep '^kit ' '$LOG')\" = 'kit check --yes [HOME=$T/home]' ] && [ -e '$T/run/reboot-required' ]"
	# Flatpak: the plan lists its updates (the system's and the person's own), the cache counts them for the bar and
	# Settings, and --tcl --yes updates both installations and gives them as rows of its done line
	reset
	printf 'org.mozilla.firefox\tstable\tFirefox\t134.0\t85.2\302\240MB\n' > "$T/fp-updates--system"
	printf 'org.mozilla.firefox\tstable\t133.0\n' > "$T/fp-list--system"
	printf 'com.valvesoftware.Steam\tstable\tSteam\t1.0.0.82\t12.5 kB\n' > "$T/fp-updates--user"
	out=$(STUB_UID=1000 ru --tcl 2>&1); rc=$?
	tclcheck 'expr {[dict get $plan rows] eq {{name Firefox short Firefox old 133.0 new 134.0 action update bytes 85200000 tags flatpak note {}} {name Steam short Steam old {} new 1.0.0.82 action update bytes 12500 tags flatpak note {}}} && [dict get $plan question] eq "Update?"}' &&
		ok "the plan, as a user: each Flatpak app with an update, the system's and the person's own, tagged flatpak" || fail "the Flatpak plan ($rc): $out"
	check "  and the cache file has them, for the bar's chip and Settings' count" grep -q '^checked [0-9]* updates {{name Firefox short Firefox version 133.0 new 134.0 flags flatpak download 85200000} {name Steam short Steam version {} new 1.0.0.82 flags flatpak download 12500}}$' "$T/cache/ribbon/system-updates"
	: > "$LOG"
	out=$(SUDO_USER=person ru --tcl --yes 2>/dev/null); rc=$?
	tclcheck 'expr {[llength [dict get $done rows]] == 2 && [dict get [lindex [dict get $done rows] 0] name] eq "Firefox" && [dict get [lindex [dict get $done rows] 1] name] eq "Steam"}' &&
		ok "--tcl --yes updates Flatpak and its done line has the apps it updated" || fail "the Flatpak done line ($rc): $out"
	check "  the system's installation as root, the person's own as the person" sh -c "grep -qxF 'flatpak update --system -y --noninteractive' '$LOG' && grep -A1 -xF 'runuser -u person' '$LOG' | grep -qxF 'flatpak update --user -y --noninteractive'"
	check "  and flatpak's own words stay off the done line's output (stdout)" sh -c "! printf '%s' \"\$1\" | grep -q 'Looking for updates'" - "$out"
	reset; echo 2 > "$T/kit-rc"
	out=$(SUDO_USER=person ru --tcl --yes 2>&1); rc=$?
	check "--tcl --yes, a failed update: no done line, kit's exit code" sh -c "[ $rc = 2 ] && ! printf '%s' \"\$1\" | grep -q '^done '" - "$out"
else
	echo "  skip --tcl --yes (no tclsh8.6)"
fi

# ---- 4. ribbon-update's own code --------------------------------------------------
hits=$(grep -nE 'xbps|/var/db/|voidlinux|sv2dinit|ribbon-snapshot pre|SNAPSHOT_BEFORE_UPDATE|pkg_refresh|pkg_upgrade_self' "$RU" || :)
check "no xbps command, Void path, runit conversion or snapshot of its own in ribbon-update${hits:+: $hits}" test -z "$hits"
check "pending's flag is the one ribbon-update reads" sh -c "grep -q ': > /run/ribbon/reboot-required' '$REPO/srcpkgs/ribbon-tools/files/bin/pending' && grep -q 'RUN=\${RIBBON_RUN:-/run/ribbon}' '$RU' && grep -q '\"\$RUN/reboot-required\"' '$RU'"

# ---- 5. the desktop's pkexec: its polkit action names ribbon-update and asks an admin ----------------------
P=$REPO/srcpkgs/ribbon-desktop/files/apps/settings/policy/org.ribbon.update.policy
if command -v xmllint >/dev/null 2>&1; then
	check "org.ribbon.update.policy is well-formed, names /usr/bin/ribbon-update, asks an admin" sh -c "xmllint --noout --nonet '$P' &&
		grep -q 'exec.path\">/usr/bin/ribbon-update<' '$P' && grep -q '<allow_active>auth_admin_keep</allow_active>' '$P' && grep -q '<allow_any>auth_admin</allow_any>' '$P'"
else
	echo "  skip the policy's XML (no xmllint)"
fi
check "ribbon-update is installed as /usr/bin/ribbon-update (the policy's path)" grep -q '^bin @files/bin/ribbon-update$' "$REPO/build/install/manifests/ribbon-tools.manifest"

[ "$fails" -eq 0 ] || { echo "ribbon-update: $fails failure(s)"; exit 1; }
echo "ribbon-update: all checks passed"
