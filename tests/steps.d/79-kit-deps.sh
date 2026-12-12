#!/bin/sh
# What brings each of Ribbon's dependencies on a system of kits (decision 185): build/install/deps.map's KIT column
# names a recipe, "-" (nothing: Void's own housekeeping) or flathub:APP-ID (decision 186), and build/kits/ribbon-kits.sh
# turns a Ribbon kit's template dependencies into those kits (OUT/base-kits.txt).
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
MAP=build/install/deps.map

# every line has the column, and what it names exists
grep -v '^#' "$MAP" | grep '|' | awk -F'|' '{ for (i = 1; i <= NF; i++) gsub(/^ +| +$/, "", $i); print NF "\t" $1 "\t" $4 }' > "$T/cols"
n=$(wc -l < "$T/cols")
awk -F'\t' '$1 != 4 { print $2 }' "$T/cols" > "$T/short"
if [ -s "$T/short" ]; then bad "deps.map lines without a KIT column: $(tr '\n' ' ' < "$T/short")"; else ok "every one of deps.map's $n lines says what brings it on a system of kits"; fi
: > "$T/bad"
while IFS="$(printf '\t')" read -r _ dep kit; do
	case $kit in
	-) ;;
	flathub:*) printf '%s\n' "${kit#flathub:}" | grep -Eq '^[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+){2,}$' || echo "$dep: $kit" >> "$T/bad" ;;
	*) for k in $kit; do [ -f "recipes/$k/recipe" ] || echo "$dep: $k" >> "$T/bad"; done ;;
	esac
done < "$T/cols"
if [ -s "$T/bad" ]; then bad "deps.map names kits no recipe makes: $(tr '\n' ';' < "$T/bad")"; else
	ok "each KIT is a recipe, '-' or a Flathub app ($(awk -F'\t' '$3 != "-" && $3 !~ /^flathub:/' "$T/cols" | wc -l) recipes, $(grep -c 'flathub:' "$T/cols") Flathub)"; fi
# Ribbon's own packages are its kits, not the map's: a template's dependency on one is a need between Ribbon kits
for p in srcpkgs/ribbon-*; do
	p=${p#srcpkgs/}
	if awk -F'\t' -v n="$p" '$2 == n && $3 != "-" && $3 !~ /^(kernel)$/ { f = 1 } END { exit !f }' "$T/cols"; then
		bad "deps.map maps Ribbon's own $p to a recipe"
	fi
done
ok "no Ribbon package is mapped to a recipe in its place (ribbon-kernel's is the kernel recipe)"

# ribbon-kits.sh's base_kits, taken out of the script and run on its own
sed -n '/^base_kits() {/,/^}/p' build/kits/ribbon-kits.sh > "$T/bk.sh"
if [ ! -s "$T/bk.sh" ]; then
	bad "ribbon-kits.sh has no base_kits"
else
	bk() { (die() { echo "ribbon-kits: $*" >&2; exit 1; }; kitname() { echo "org.ribbon.${1#ribbon-}"; }
		ROOT=$ROOT; MD=build/install/manifests; . "$T/bk.sh"; base_kits "$@"); }
	tclk=$(sed -n 's/^kit=//p' recipes/tcl/recipe)
	got=$(bk tcl steam tcl-devel xbps libgcc-32bit 2>&1)
	want=$(printf '%s\n' "$tclk" flathub:com.valvesoftware.Steam | sort | tr '\n' ' ' | sed 's/ $//')
	[ "$got" = "$want" ] && ok "a template's tcl, tcl-devel, steam and a 32-bit library come to: $got" ||
		bad "base_kits tcl steam tcl-devel xbps libgcc-32bit: '$got', not '$want'"
	got=$(bk mkkitfs 2>&1)
	[ "$got" = org.ribbon.mkkitfs ] && ok "a Ribbon package not built here (mkkitfs without METAKIT) is its own kit, not a line of the map" ||
		bad "base_kits mkkitfs: '$got'"
	if got=$(bk tcl no-such-package 2>&1); then bad "a dependency deps.map does not name passes: '$got'"; else
		case $got in *"no-such-package is not in build/install/deps.map"*) ok "a dependency deps.map does not name stops the build" ;;
		*) bad "an unknown dependency: '$got'" ;; esac
	fi
	# a map naming a recipe that does not exist stops it too
	mkdir -p "$T/root/build/install"
	printf 'thing | a thing | a test | no-such-recipe\n' > "$T/root/build/install/deps.map"
	if got=$( (die() { echo "ribbon-kits: $*" >&2; exit 1; }; ROOT=$T/root; MD=$T/root/none; . "$T/bk.sh"; base_kits thing) 2>&1); then
		bad "a KIT with no recipe passes: '$got'"
	else
		case $got in *"no recipe"*) ok "a KIT with no recipe stops the build" ;; *) bad "a KIT with no recipe: '$got'" ;; esac
	fi
fi
# deps.sh under bash: the templates are read whole there (dash stops at their bash parts), so their depends
# carry version constraints (ribbon-kernel's ribbon-kernel-headers>=VERSION) that are not names
if command -v bash >/dev/null 2>&1; then
	got=$(bash build/install/deps.sh 2>&1 >/dev/null) && ok "deps.sh describes every dependency when bash reads the templates" ||
		bad "deps.sh under bash: $got"
fi
exit $fail
