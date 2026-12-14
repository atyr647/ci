#!/bin/sh
# kit-defaults (srcpkgs/ribbon-kit/files/bin/kit-defaults) puts down what system kits ship outside /usr. A state
# directory's owner is an account of the root it sets up: run for another root (kitd --root, as an image is built on
# another machine), the names are looked up in that root's /etc/passwd and /etc/group, never this machine's.
set -u
cd "$(dirname "$0")/../.." || exit 1
[ "$(id -u)" = 0 ] || { echo "  skip kit-defaults ownership (needs root to chown)"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
KD=srcpkgs/ribbon-kit/files/bin/kit-defaults
R=$T/root
mkdir -p "$R/etc" "$R/usr/share/ribbon/defaults/demo/etc"
# an account this machine does not have, only the root
id _kitdefaultsdemo >/dev/null 2>&1 && { echo "  skip: this machine has the account _kitdefaultsdemo"; exit 0; }
printf 'root:x:0:0::/root:/bin/sh\n_kitdefaultsdemo:x:4321:4322::/var/lib/demo:/bin/false\n' > "$R/etc/passwd"
printf 'root:x:0:\n_kitdefaultsdemo:x:4322:\n' > "$R/etc/group"
printf '/var/lib/demo 0750 _kitdefaultsdemo _kitdefaultsdemo\n/var/lib/rootdir 0700 root root\n/var/lib/numeric 0755 555 556\n/var/lib/nobody-here 0755 _nosuchaccount _nosuchaccount\n' \
	> "$R/usr/share/ribbon/defaults/demo.state"
echo x > "$R/usr/share/ribbon/defaults/demo/etc/demo.conf"
out=$(sh "$KD" "$R" 2>&1); rc=$?
[ $rc = 0 ] && [ -f "$R/etc/demo.conf" ] && ok "kit-defaults puts down the kit's /etc file" || bad "kit-defaults: exit $rc, $out"
[ "$(stat -c '%u:%g %a' "$R/var/lib/demo")" = "4321:4322 750" ] &&
	ok "a state directory belongs to the account of the root's passwd and group (4321:4322), not looked up here" ||
	bad "/var/lib/demo is $(stat -c '%u:%g %a' "$R/var/lib/demo"): $out"
[ "$(stat -c '%u:%g %a' "$R/var/lib/rootdir")" = "0:0 700" ] && [ "$(stat -c '%u:%g' "$R/var/lib/numeric")" = "555:556" ] &&
	ok "root's, and numbers as given" || bad "rootdir $(stat -c '%u:%g %a' "$R/var/lib/rootdir"), numeric $(stat -c '%u:%g' "$R/var/lib/numeric")"
[ "$(stat -c '%u:%g' "$R/var/lib/nobody-here")" = "0:0" ] && printf '%s' "$out" | grep -q "/var/lib/nobody-here stays root's: no account _nosuchaccount" &&
	ok "an account the root does not have leaves the directory root's, and says so" || bad "nobody-here: $(stat -c '%u:%g' "$R/var/lib/nobody-here"); $out"
exit $fail
