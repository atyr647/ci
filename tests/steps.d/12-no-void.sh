#!/bin/sh
# Nothing of Void's comes back (decisions 219-228): no xbps, void-mklive, runit service directories (/etc/sv,
# /var/service) or rc.conf in what Ribbon ships and builds with: srcpkgs/*/files, recipes/ribbon-* and build/kits.
# A line is let through only by a named exception below, each with its reason; an exception that no longer matches
# anything fails too, so the list stays true. ("void" alone is not looked for: C has it.)
set -u
cd "$(dirname "$0")/../.." || exit 1
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
PATTERN='xbps|void-mklive|/etc/sv([/[:space:]"'"'"'):;,.]|$)|/var/service|rc\.conf'
# FILE|TEXT ON THE LINE|why it may stay
EXCEPTIONS='build/kits/kit-build.sh|# builder: no xbps-src, no Void container.|it says what kit-build is not (build/kits/kit-build.sh is not this task'"'"'s to edit)
build/kits/kit-image.sh|# the live account, as void-mklive makes it for the ISO|where the live account'"'"'s groups came from (build/kits/kit-image.sh is not this task'"'"'s to edit)'

# scan DIR: every matching line under DIR's srcpkgs/*/files, recipes/ribbon-* and build/kits, as FILE:LINE:TEXT
# (symbolic links are not followed: a recipe's tree/ links back into srcpkgs)
scan() {
	(cd "$1" && for d in srcpkgs/*/files recipes/ribbon-* build/kits; do
		[ -d "$d" ] && grep -rnIE "$PATTERN" "$d"
	done) || :
}
allowed() { # FILE:LINE:TEXT
	f=${1%%:*} rest=${1#*:}; text=${rest#*:}
	printf '%s\n' "$EXCEPTIONS" | { while IFS='|' read -r ef et _; do
		if [ "$f" = "$ef" ]; then case $text in *"$et"*) exit 0 ;; esac; fi
	done; exit 1; }
}

scan . > "$T/hits"
: > "$T/bad"
while IFS= read -r h; do
	allowed "$h" || printf '%s\n' "$h" >> "$T/bad"
done < "$T/hits"
if [ -s "$T/bad" ]; then
	bad "Void's ways in what Ribbon ships ($(wc -l < "$T/bad") line(s)):"
	sed 's/^/         /' "$T/bad" | cut -c1-200
else
	ok "no xbps, void-mklive, /etc/sv, /var/service or rc.conf in srcpkgs/*/files, recipes/ribbon-* or build/kits"
fi
stale=
while IFS="|" read -r ef et _; do
	grep -qF "$ef:" "$T/hits" && grep -F "$ef:" "$T/hits" | grep -qF "$et" || stale="$stale $ef"
done <<EOF
$EXCEPTIONS
EOF
[ -z "$stale" ] && ok "every exception still matches a line (each has its reason)" || bad "exceptions that match nothing any more:$stale"

# the scan finds what it is for: a scratch tree with one of each
mkdir -p "$T/t/srcpkgs/demo/files/bin" "$T/t/recipes/ribbon-demo" "$T/t/build/kits" "$T/t/srcpkgs/demo/other"
printf '#!/bin/sh\nxbps-install -Su\n' > "$T/t/srcpkgs/demo/files/bin/a"
printf 'ln -s /etc/sv/sshd /var/service/\n' > "$T/t/recipes/ribbon-demo/recipe"
printf '. /etc/rc.conf\n' > "$T/t/build/kits/b.sh"
printf 'sh void-mklive/mklive.sh\n' > "$T/t/build/kits/c.sh"
printf 'xbps\n' > "$T/t/srcpkgs/demo/other/outside"   # not shipped: not looked at
printf 'static void f(void);\nls /etc/svc /etc/sysconfig\n' > "$T/t/srcpkgs/demo/files/bin/d.c"
n=$(scan "$T/t" | wc -l)
[ "$n" = 4 ] && ok "a planted xbps, /etc/sv with /var/service, rc.conf and void-mklive are each found; C's void and /etc/svc are not" ||
	bad "the scan of a planted tree found $n line(s): $(scan "$T/t" | tr '\n' ' ')"
# an exception lets through its own line only
allowed 'build/kits/kit-image.sh:375:	# the live account, as void-mklive makes it for the ISO (dracut/vmklive/adduser.sh)' &&
	! allowed 'build/kits/kit-image.sh:9:xbps-install -y foo' && ! allowed 'build/kits/kit-set.sh:3:# no xbps-src, no Void container.' &&
	ok "an exception lets through its own file's line, not another line or another file" || bad "the exceptions let through too much"
exit $fail
