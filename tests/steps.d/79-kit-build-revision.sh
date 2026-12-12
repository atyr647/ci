#!/bin/sh
# revision=git (build/kits/kit-build.sh, decision 203): a Ribbon package's revision is the time, UTC, of the newest commit
# that touched what it ships (srcpkgs/NAME, its manifest, the repository files the manifest names with @repo/), so each
# change to them reaches installed systems as an update and nothing else does. Read with --info from a scratch
# repository whose commits carry set dates. Before this, every Ribbon kit stayed 0.1.0_1 whatever changed.
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v git >/dev/null 2>&1 || { echo "  skip revision=git (no git)"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
G=$T/repo
mkdir -p "$G/build/kits" "$G/build/install/manifests" "$G/srcpkgs/ribbon-demo/files" "$G/kit" "$G/recipes/ribbon-demo" "$G/recipes/plain"
cp build/kits/kit-build.sh "$G/build/kits/"
printf 'file 644 usr/lib/demo @files/demo.tcl\nfile 644 usr/lib/demo @repo/kit/shared.tcl\n' > "$G/build/install/manifests/ribbon-demo.manifest"
echo 'puts demo' > "$G/srcpkgs/ribbon-demo/files/demo.tcl"
echo 'puts shared' > "$G/kit/shared.tcl"
echo readme > "$G/README"
printf '%s\n' 'name=ribbon-demo' 'kit=org.ribbon.demo' 'version=0.1.0' 'revision=git' 'summary=s' 'license=MIT' \
	'build_needs=org.gnu.bash' > "$G/recipes/ribbon-demo/recipe"
printf '%s\n' 'name=plain' 'kit=org.test.plain' 'version=1' 'revision=git' 'summary=s' 'license=MIT' \
	'build_needs=org.gnu.bash' > "$G/recipes/plain/recipe"
commit() { # DATE PATH...: commit PATHs (changed) at DATE
	d=$1; shift
	for p in "$@"; do echo "$d" >> "$G/$p"; done
	(cd "$G" && git add -A && GIT_AUTHOR_DATE=$d GIT_COMMITTER_DATE=$d git -c user.name=t -c user.email=t@t commit -qm "$d") >/dev/null
}
ver() { sh "$G/build/kits/kit-build.sh" --info "$G/recipes/ribbon-demo" 2>&1 | sed -n 's/^version //p'; }
(cd "$G" && git init -q) || { bad "git init"; exit 1; }
commit 2026-01-02T03:04:05Z README
v1=$(ver)
[ "$v1" = 0.1.0_20260102030405 ] && ok "the revision is the newest commit's time, UTC ($v1)" || bad "first commit: '$v1'"
commit 2026-02-01T00:00:00Z README
[ "$(ver)" = "$v1" ] && ok "a commit to anything else leaves it" || bad "after a commit elsewhere: $(ver)"
commit 2026-03-01T10:00:00Z kit/shared.tcl
v2=$(ver)
[ "$v2" = 0.1.0_20260301100000 ] && ok "a commit to a repository file the manifest names (@repo/) raises it" || bad "after kit/shared.tcl: $v2"
commit 2026-04-01T10:00:00Z srcpkgs/ribbon-demo/files/demo.tcl
v3=$(ver)
[ "$v3" = 0.1.0_20260401100000 ] && ok "a commit to the package's own files raises it" || bad "after its files: $v3"
commit 2026-05-01T10:00:00Z build/install/manifests/ribbon-demo.manifest
[ "$(ver)" = 0.1.0_20260501100000 ] && ok "and so does one to its manifest" || bad "after its manifest: $(ver)"
# each newer than the last, as kit compares versions
if tclsh srcpkgs/ribbon-kit/files/lib/core.tcl >/dev/null 2>&1 </dev/null || :; then
	r=$(printf 'source srcpkgs/ribbon-kit/files/lib/core.tcl\nputs [list [::kit::vcmp 0.1.0_1 %s] [::kit::vcmp %s %s]]\n' "$v1" "$v2" "$v3" | tclsh 2>&1)
	[ "$r" = "-1 -1" ] && ok "kit takes each as newer than the last, and 0.1.0_1 as older" || bad "kit's comparison: $r"
fi
echo 'puts changed' >> "$G/srcpkgs/ribbon-demo/files/demo.tcl"
[ "$(ver)" = 0.1.0_20260501100000 ] && ok "uncommitted changes build under the last commit's revision" || bad "dirty tree: $(ver)"
if out=$(sh "$G/build/kits/kit-build.sh" --info "$G/recipes/plain" 2>&1); then bad "revision=git on a recipe that is not Ribbon's own: $out"
else ok "revision=git is refused for a recipe that is not Ribbon's own"; fi
rm -rf "$G/.git"
if out=$(sh "$G/build/kits/kit-build.sh" --info "$G/recipes/ribbon-demo" 2>&1); then bad "without git history: $out"
else printf '%s' "$out" | grep -q 'no git history' && ok "without the repository's history the build stops, saying why" || bad "without history: $out"; fi
# Ribbon's own recipes all say so (ribbon-recipes.sh writes it)
n=$(grep -l '^revision=git$' recipes/ribbon-*/recipe | wc -l)
m=$(ls -d recipes/ribbon-*/ | wc -l)
[ "$n" = "$m" ] && [ "$n" -ge 7 ] && ok "Ribbon's $n own recipes take their revision from git" || bad "$n of $m Ribbon recipes say revision=git"
exit $fail
