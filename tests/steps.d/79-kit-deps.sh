#!/bin/sh
# What brings each need of Ribbon's own packages on a system of kits (decisions 185, 219): build/install/packages names
# each need by its recipe (or flathub:APP-ID, decision 186), build/install/deps.map says what each is for, and
# build/kits/ribbon-kits.sh turns a Ribbon kit's needs into those kits (OUT/base-kits.txt). No package's metadata is read
# from an xbps-src template.
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
MAP=build/install/deps.map
PKGS=build/install/packages

# every package of build/install/manifests has its version, revision, summary and license, and nothing else is there
: > "$T/bad"
for m in build/install/manifests/*.manifest; do
	p=$(basename "$m" .manifest)
	for f in version revision summary license; do
		awk -v p="$p" -v f="$f" '$1 == p && $2 == f && NF >= 3 { x = 1 } END { exit !x }' "$PKGS" || echo "$p $f" >> "$T/bad"
	done
done
awk '!/^#/ && NF { print $1 }' "$PKGS" | sort -u | while read -r p; do [ -f "build/install/manifests/$p.manifest" ] || echo "$p: no manifest"; done >> "$T/bad"
awk '!/^#/ && NF && $2 !~ /^(version|revision|summary|license|needs|build_needs|source)$/ { print $1 " " $2 }' "$PKGS" >> "$T/bad"
if [ -s "$T/bad" ]; then bad "build/install/packages: $(tr '\n' ';' < "$T/bad")"; else ok "build/install/packages says each package's version, revision, summary and license, and only known fields"; fi

# every need is a recipe or a Flathub app, and deps.map describes it; every line of deps.map is a need of a package
awk '!/^#/ && ($2 == "needs" || $2 == "build_needs") { for (i = 3; i <= NF; i++) print $i }' "$PKGS" | sort -u > "$T/needs"
: > "$T/bad"
while read -r k; do
	case $k in
	flathub:*) printf '%s\n' "${k#flathub:}" | grep -Eq '^[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+){2,}$' || echo "$k" >> "$T/bad" ;;
	*) [ -f "recipes/$k/recipe" ] || echo "$k" >> "$T/bad" ;;
	esac
done < "$T/needs"
if [ -s "$T/bad" ]; then bad "needs no recipe makes: $(tr '\n' ' ' < "$T/bad")"; else
	ok "each of the $(wc -l < "$T/needs") needs is a recipe or a Flathub app ($(grep -c 'flathub:' "$T/needs") Flathub)"; fi
grep -v '^#' "$MAP" | grep '|' | awk -F'|' '{ for (i = 1; i <= NF; i++) gsub(/^ +| +$/, "", $i); print NF "\t" $1 }' > "$T/cols"
awk -F'\t' '$1 != 3 { print $2 }' "$T/cols" > "$T/short"
if [ -s "$T/short" ]; then bad "deps.map lines that are not RECIPE | WHAT | WHY: $(tr '\n' ' ' < "$T/short")"; else ok "every one of deps.map's $(wc -l < "$T/cols") lines is RECIPE | WHAT | WHY"; fi
cut -f2 "$T/cols" | sort > "$T/mapped"
own=$(for m in build/install/manifests/*.manifest; do basename "$m" .manifest; done)
undesc=$(comm -23 "$T/needs" "$T/mapped" | grep -vxF "$own" | tr '\n' ' ')
unused=$(comm -13 "$T/needs" "$T/mapped" | tr '\n' ' ')
[ -z "$undesc" ] && ok "deps.map describes every need that is not one of Ribbon's own packages" || bad "needs deps.map does not describe: $undesc"
[ -z "$unused" ] && ok "deps.map has no line no package needs" || bad "deps.map lines no package needs: $unused"
# xbps-src's names are gone: no template, no Void column, no -devel or -32bit names
if [ -z "$(ls srcpkgs/*/template 2>/dev/null)" ] && ! grep -Eq -- '-devel( |$)|-32bit( |$)|(^| )(xbps|removed-packages|linux6\.18)( |$)' "$T/needs" "$T/mapped"; then
	ok "no package is described by an xbps-src template, and no need is a Void package name"
else bad "xbps-src templates or Void names are back: $(ls srcpkgs/*/template 2>/dev/null) $(grep -E -- '-devel|-32bit|xbps' "$T/needs" "$T/mapped" | tr '\n' ' ')"; fi
# the readers take nothing from a template
hits=$(grep -nE 'srcpkgs/[^ ]*/template|XBPS_' build/kits/ribbon-recipes.sh build/kits/ribbon-kits.sh build/install/*.sh build/ci/check.sh \
	build/ci/build-mk4tcl.sh build/ci/build-unix-sockets.sh build/local-deps.sh 2>/dev/null || :)
[ -z "$hits" ] && ok "ribbon-recipes.sh, ribbon-kits.sh, build/install, check.sh and the CI builders read no template" || bad "a template is read: $hits"

# ribbon-kits.sh's base_kits, taken out of the script and run on its own
sed -n '/^base_kits() {/,/^}/p' build/kits/ribbon-kits.sh > "$T/bk.sh"
if [ ! -s "$T/bk.sh" ]; then
	bad "ribbon-kits.sh has no base_kits"
else
	bk() { (die() { echo "ribbon-kits: $*" >&2; exit 1; }; ROOT=$ROOT; . "$T/bk.sh"; base_kits "$@"); }
	tclk=$(sed -n 's/^kit=//p' recipes/tcl/recipe)
	got=$(bk tcl flathub:com.valvesoftware.Steam tcl 2>&1)
	want=$(printf '%s\n' "$tclk" flathub:com.valvesoftware.Steam | sort | tr '\n' ' ' | sed 's/ $//')
	[ "$got" = "$want" ] && ok "tcl, tcl again and Steam's Flathub app come to: $got" ||
		bad "base_kits tcl flathub:com.valvesoftware.Steam tcl: '$got', not '$want'"
	got=$(bk mkkitfs kernel 2>&1)
	[ "$got" = "org.ribbon.kernel org.ribbon.mkkitfs" ] && ok "a Ribbon package not built here (mkkitfs without METAKIT) and the kernel are their recipes' kits" ||
		bad "base_kits mkkitfs kernel: '$got'"
	if got=$(bk tcl no-such-recipe 2>&1); then bad "a need no recipe makes passes: '$got'"; else
		case $got in *"no-such-recipe is not a recipe"*) ok "a need no recipe makes stops the build" ;;
		*) bad "an unknown need: '$got'" ;; esac
	fi
fi
# the report: every need described, Ribbon's own named as packages
if out=$(sh build/install/deps.sh 2>&1); then
	echo "$out" | grep -q '^== ribbon-desktop: ' && echo "$out" | grep -q '| kit: labwc$' && ! echo "$out" | grep -qi 'xbps' &&
		ok "deps.sh describes every need (labwc for the desktop), with no xbps name" || bad "deps.sh's report: $(echo "$out" | grep -i xbps | head -n 3)"
else bad "deps.sh: $out"; fi
mkdir -p "$T/r/build/install/manifests"
cp build/install/deps.sh build/install/deps.map "$T/r/build/install/"
cp build/install/manifests/ribbon-tools.manifest "$T/r/build/install/manifests/"
printf 'ribbon-tools summary t\nribbon-tools needs bash no-such-need\n' > "$T/r/build/install/packages"
if got=$(sh "$T/r/build/install/deps.sh" 2>&1 >/dev/null); then bad "a need deps.map does not describe passes the report"; else
	case $got in *"no-such-need, which build/install/deps.map does not describe"*) ok "a need deps.map does not describe stops the report" ;;
	*) bad "deps.sh with an unknown need: '$got'" ;; esac
fi
exit $fail
