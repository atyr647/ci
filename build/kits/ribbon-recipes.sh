#!/bin/sh
# ribbon-recipes.sh - Ribbon's own packages as recipes (docs/RECIPES.md, "Ribbon's own packages"; decision 189).
#
#   build/kits/ribbon-recipes.sh            write recipes/PACKAGE/ for each package of build/install/manifests
#   build/kits/ribbon-recipes.sh --check    say which of them differ from what would be written; exit 1 if any
#
# A Ribbon package's recipe builds this repository's own source in a root of kits, like any recipe, and stages it with
# build/install/install.sh from the package's manifest (the same one `make install` is held to). Its recipe directory
# links the parts of the tree it needs (tree/: srcpkgs/ (the packages' files), build/install, kit/, config/, LICENSE), so
# the build key changes with them. Everything in the recipe comes from the package's lines in build/install/packages and
# its manifest, never by hand (decision 219):
#   kit            org.ribbon.NAME, NAME the package's without "ribbon-" (decision 129)
#   version        its version; revision=git (kit-build: the time of the newest commit to what the package ships,
#                  decision 203); summary and license its own
#   source         its sources (the third-party files the manifest takes, @dist/NAME), with their checksums
#   needs          the kits of its needs (each a recipe: recipes/NAME's kit; Ribbon's own are org.ribbon.*)
#   build_needs    the common build tools, and the kits of its build_needs
# Flathub apps among the needs travel in the kit as share/ribbon/flathub/PACKAGE.list (decision 186), the manifest's
# state lines as share/ribbon/defaults/PACKAGE.state (decision 126). Packages that have a recipe of their own (one
# whose source is not only this tree: mk4tcl, mkkitfs, tcl-unix-extra) are left alone.
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
die() { echo "ribbon-recipes: $*" >&2; exit 1; }
check=0
case ${1:-} in --check) check=1 ;; '') ;; *) die "usage: ribbon-recipes.sh [--check]" ;; esac

COMMON="org.gnu.gcc org.gnu.make org.gnu.bash org.gnu.coreutils org.gnu.sed org.gnu.grep org.gnu.gawk org.gnu.findutils org.gnu.diffutils org.gnu.gzip org.gnu.tar org.tukaani.xz"
MARK="# Written by build/kits/ribbon-recipes.sh from build/install/packages and the manifest: do not edit."
PKGS=build/install/packages

kitname() { echo "org.ribbon.${1#ribbon-}"; }
# a need's kit: recipes/NAME's kit name, or flathub:ID as it is
kit_of() {
	case $1 in
	flathub:*) echo "$1" ;;
	*) id=$(sed -n 's/^kit=//p' "recipes/$1/recipe" 2>/dev/null)
	   [ -n "$id" ] || die "$PKGS: $1 is not a recipe (recipes/$1/recipe)"
	   echo "$id" ;;
	esac
}
# a package's field in build/install/packages (its lines joined by spaces)
field() {
	awk -v p="$1" -v f="$2" '/^#/ { next } $1 == p && $2 == f { $1 = $2 = ""; sub(/^ +/, ""); v = v (v == "" ? "" : " ") $0 } END { print v }' "$PKGS"
}

recipe() { # PACKAGE: the recipe's text
	p=$1
	ver=$(field "$p" version)
	[ -n "$ver" ] || die "$PKGS has no version for $p"
	needs=; flathub=
	for d in $(field "$p" needs); do
		k=$(kit_of "$d")
		case $k in flathub:*) flathub="$flathub ${k#flathub:}" ;; *) needs="$needs $k" ;; esac
	done
	# what the manifest's external lines name (files of third-party code it does not install) is a kit it needs
	for w in $(awk '$1 == "external" { print $3 }' "build/install/manifests/$p.manifest" | sort -u); do
		needs="$needs $(kit_of "$w")"
	done
	bneeds=$COMMON
	for d in $(field "$p" build_needs); do
		k=$(kit_of "$d")
		case $k in flathub:*) die "$PKGS: $p builds with $d, which is not a recipe" ;; *) bneeds="$bneeds $k" ;; esac
	done
	needs=$(printf '%s\n' $needs | sort -u | tr '\n' ' ' | sed 's/ $//')
	flathub=$(printf '%s\n' $flathub | grep . | sort -u | tr '\n' ' ' | sed 's/ $//' || :)
	# the common tools first, in their order, then the rest sorted
	extra=$(printf '%s\n' $bneeds | sort -u | grep -vxF "$(printf '%s\n' $COMMON)" | tr '\n' ' ' | sed 's/ $//' || :)
	bneeds="$COMMON${extra:+ $extra}"
	# its sources (NAME SHA256 URL, three words each) that the manifest takes (@dist/NAME)
	src=; sums=; dist=
	# shellcheck disable=SC2046
	set -- $(field "$p" source)
	while [ $# -ge 3 ]; do
		n=$1 h=$2 u=$3; shift 3
		grep -q "@dist/$n\\b" "build/install/manifests/$p.manifest" || die "$PKGS: $p's source $n is not in its manifest (@dist/$n)"
		src="$src $u"; sums="$sums $h"; dist="$dist $n"
	done
	[ $# -eq 0 ] || die "$PKGS: $p's source lines are NAME SHA256 URL"
	sums=${sums# }
	cat <<EOF
# $p: Ribbon's own package, built from this repository (tree/ links to it) in a root of kits and staged by
# build/install/install.sh from build/install/manifests/$p.manifest, as \`make install\` stages it.
$MARK
name=$p
kit=$(kitname "$p")
version=$ver
revision=git
summary="$(field "$p" summary)"
license="$(field "$p" license)"
EOF
	if [ -n "$src" ]; then
		printf 'source="%s"\n' "${src# }"
		printf 'distfile="%s"\n' "${dist# }"
		printf 'sha256="%s"\n' "$sums"
	fi
	[ -z "$needs" ] || printf 'needs="%s"\n' "$needs"
	printf 'build_needs="%s"\n' "$bneeds"
	cat <<EOF

build() {
	# the tree is read-only at /run/recipe; the scripts work in a copy of it
	cp -RL "\$RECIPE/tree" ribbon
	O="\$PWD/o" DISTDIR="\$PWD" sh ribbon/build/install/build.sh $p
}

stage() {
	O="\$PWD/o" DISTDIR="\$PWD" PREFIX=/usr sh ribbon/build/install/install.sh install $p
	# a kit is its own record (the install record is the base-neutral installer's)
	rm -rf "\$DESTDIR/var/lib/ribbon/installed"
EOF
	if grep -q '^state ' "build/install/manifests/$p.manifest"; then
		cat <<EOF
	# the directories the package wants made (the manifest's state lines; kit-defaults makes them)
	mkdir -p "\$DESTDIR/usr/share/ribbon/defaults"
	sed -n 's/^state  *//p' ribbon/build/install/manifests/$p.manifest > "\$DESTDIR/usr/share/ribbon/defaults/$p.state"
EOF
	fi
	if [ -n "$flathub" ]; then
		cat <<EOF
	# the Flathub apps the package depends on: at boot pending queues each once (decision 186)
	mkdir -p "\$DESTDIR/usr/share/ribbon/flathub"
	printf '%s\n' $flathub > "\$DESTDIR/usr/share/ribbon/flathub/$p.list"
EOF
	fi
	echo "}"
}

# the links of a recipe's tree/ (relative to recipes/PACKAGE/tree): path and target
links() {
	printf '%s %s\n' LICENSE ../../../LICENSE kit ../../../kit config ../../../config \
		build/install ../../../../build/install srcpkgs ../../../srcpkgs
}

# PAM lines a manifest puts into another package's PAM file (its pam lines: install.sh merges them on a base it
# installs onto) cannot be merged on a system of kits, where /etc/pam.d/FILE is the default of the kit that ships it and no
# kit edits another's (decision 190): the recipe that stages FILE must ship them already. pam_lines PACKAGE says which
# are missing, "PATH: LINE" per line.
norm() { sed -e 's/#.*//' -e 's/[[:space:]][[:space:]]*/ /g' -e 's/^ //' -e 's/ $//' "$1" | grep -v '^$' || :; }
pam_lines() {
	awk '$1 == "pam" { print $2, $3 }' "build/install/manifests/$1.manifest" | while read -r path src; do
		s=srcpkgs/$1/files/${src#@files/}
		[ -f "$s" ] || { echo "$path: its lines' file $s is missing"; continue; }
		# the recipe whose stage installs a file of its own as $DESTDIR/PATH
		t=$(grep -hF "\"\$DESTDIR/$path\"" recipes/*/recipe | sed -n 's|.*"\$RECIPE/\([^"]*\)".*|\1|p' | head -n 1)
		r=$(grep -lF "\"\$DESTDIR/$path\"" recipes/*/recipe | head -n 1)
		[ -n "$t" ] && [ -f "${r%/recipe}/$t" ] || { echo "$path: no recipe ships it from a file of its own"; continue; }
		norm "$s" | while IFS= read -r l; do
			norm "${r%/recipe}/$t" | grep -qxF -- "$l" || echo "$path: ${r%/recipe}/$t lacks \"$l\""
		done
	done
}

bad=0
for m in build/install/manifests/*.manifest; do
	p=$(basename "$m" .manifest)
	d=recipes/$p
	# a recipe written by hand (its source is not only this tree) is its own; one this script wrote says so on its third line
	if [ -f "$d/recipe" ] && ! sed -n 3p "$d/recipe" | grep -q "^# Written by build/kits/ribbon-recipes.sh "; then continue; fi
	miss=$(pam_lines "$p")
	[ -z "$miss" ] || die "$p's manifest has PAM lines that the kit of that PAM file does not ship (decision 190):
$miss"
	want=$(recipe "$p")
	if [ $check = 1 ]; then
		[ "$(cat "$d/recipe" 2>/dev/null)" = "$want" ] || { echo "ribbon-recipes: $d/recipe is not what build/install/packages makes"; bad=1; }
		links "$p" | while read -r l t; do
			[ "$(readlink "$d/tree/$l" 2>/dev/null)" = "$t" ] || { echo "ribbon-recipes: $d/tree/$l does not link to $t"; exit 1; }
		done || bad=1
		continue
	fi
	mkdir -p "$d/tree/build"
	[ -L "$d/tree/srcpkgs" ] || rm -rf "$d/tree/srcpkgs"
	printf '%s\n' "$want" > "$d/recipe"
	links "$p" | while read -r l t; do ln -sfn "$t" "$d/tree/$l"; done
	echo "ribbon-recipes: $d"
done
exit $bad
