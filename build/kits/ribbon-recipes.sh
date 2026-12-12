#!/bin/sh
# ribbon-recipes.sh - Ribbon's own packages as recipes (docs/RECIPES.md, "Ribbon's own packages"; decision 189).
#
#   build/kits/ribbon-recipes.sh            write recipes/PACKAGE/ for each package of build/install/manifests
#   build/kits/ribbon-recipes.sh --check    say which of them differ from what would be written; exit 1 if any
#
# A Ribbon package's recipe builds this repository's own source in a root of kits, like any recipe, and stages it with
# build/install/install.sh from the package's manifest (the same one `make install` and the xbps template are held
# to). Its recipe directory links the parts of the tree it needs (tree/: srcpkgs/ (build/install/deps.sh reads every template), build/install,
# kit/, config/, LICENSE), so the build key changes with them. Everything in the recipe comes from the package's
# template and build/install/deps.map, never by hand:
#   kit            org.ribbon.NAME, NAME the package's without "ribbon-" (decision 129)
#   version        the template's version; revision=git (kit-build: the time of the newest commit to what the package
#                  ships, decision 203); summary and license the template's
#   source         the template's distfiles, with its checksums
#   needs          the kits of the template's depends (deps.map's KIT column), Ribbon's own as org.ribbon.*, and of
#                  what the manifest's external lines name (void-runit for ribbon-dinit)
#   build_needs    the common build tools, and the kits of its makedepends and hostmakedepends
# Flathub apps among the depends travel in the kit as share/ribbon/flathub/PACKAGE.list (decision 186), the manifest's
# state lines as share/ribbon/defaults/PACKAGE.state (decision 126). Packages that have a recipe of their own (one
# whose source is not only this tree: mk4tcl, mkkitfs, tcl-unix-extra) are left alone.
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
die() { echo "ribbon-recipes: $*" >&2; exit 1; }
check=0
case ${1:-} in --check) check=1 ;; '') ;; *) die "usage: ribbon-recipes.sh [--check]" ;; esac

COMMON="org.gnu.gcc org.gnu.make org.gnu.bash org.gnu.coreutils org.gnu.sed org.gnu.grep org.gnu.gawk org.gnu.findutils org.gnu.diffutils org.gnu.gzip org.gnu.tar org.tukaani.xz"
MARK="# Written by build/kits/ribbon-recipes.sh from the package's template and build/install/deps.map: do not edit."

kitname() { echo "org.ribbon.${1#ribbon-}"; }
# the KIT column of deps.map for a template name: a kit name, flathub:ID, or nothing ("-")
kit_of() {
	k=$(awk -F'|' -v n="$1" '/^#/ { next } { v = $1; gsub(/^ +| +$/, "", v); if (v == n) { k = $4; gsub(/^ +| +$/, "", k); print k; f = 1; exit } }
		END { if (!f) print "?" }' build/install/deps.map)
	case $k in
	'?') if [ -f "build/install/manifests/$1.manifest" ]; then kitname "$1"; else die "$1 is not in build/install/deps.map"; fi ;;
	-) ;;
	flathub:*) echo "$k" ;;
	*) for r in $k; do
		id=$(sed -n 's/^kit=//p' "recipes/$r/recipe" 2>/dev/null)
		[ -n "$id" ] || die "build/install/deps.map: $1's kit $r has no recipe"
		echo "$id"
	   done ;;
	esac
}
# a template's field, as the template's shell leaves it
field() {
	# shellcheck disable=SC1090,SC2034
	(set +eu; XBPS_CROSS_BASE=; XBPS_TARGET_MACHINE=x86_64; . "srcpkgs/$1/template" >/dev/null 2>&1; eval "printf '%s\n' \"\$$2\"")
}
words() { tr -s ' \t\n' '\n\n\n' | grep . || :; }

recipe() { # PACKAGE: the recipe's text
	p=$1
	ver=$(field "$p" version)
	[ -n "$ver" ] || die "cannot read srcpkgs/$p/template"
	needs=; flathub=
	for d in $(field "$p" depends | words); do
		for k in $(kit_of "${d%%[<>=]*}"); do
			case $k in flathub:*) flathub="$flathub ${k#flathub:}" ;; *) needs="$needs $k" ;; esac
		done
	done
	# what the manifest's external lines name (files the template installs from third-party code) is a kit it needs
	for w in $(awk '$1 == "external" { print $3 }' "build/install/manifests/$p.manifest" | sort -u); do
		needs="$needs $(kit_of "$w")"
	done
	bneeds=$COMMON
	for d in $(field "$p" makedepends | words) $(field "$p" hostmakedepends | words); do
		for k in $(kit_of "${d%%[<>=]*}"); do case $k in flathub:*) ;; *) bneeds="$bneeds $k" ;; esac; done
	done
	needs=$(printf '%s\n' $needs | sort -u | tr '\n' ' ' | sed 's/ $//')
	flathub=$(printf '%s\n' $flathub | grep . | sort -u | tr '\n' ' ' | sed 's/ $//' || :)
	# the common tools first, in their order, then the rest sorted
	extra=$(printf '%s\n' $bneeds | sort -u | grep -vxF "$(printf '%s\n' $COMMON)" | tr '\n' ' ' | sed 's/ $//' || :)
	bneeds="$COMMON${extra:+ $extra}"
	# the template's distfiles that the manifest takes (@dist/NAME): third-party code the template builds is a recipe of
	# its own (the manifest's external lines name it), not part of this one
	src=; sums=; dist=; i=0
	# one positional parameter per checksum, in the distfiles' order
	# shellcheck disable=SC2046
	set -- $(field "$p" checksum | words)
	for u in $(field "$p" distfiles | words); do
		i=$((i + 1)); h=${1:-}; [ $# -eq 0 ] || shift
		case $u in *'>'*) n=${u##*>}; u=${u%%>*} ;; *) n=$(basename "$u") ;; esac
		grep -q "@dist/$n\\b" "build/install/manifests/$p.manifest" || continue
		src="$src $u"; sums="$sums $h"; dist="$dist $n"
	done
	sums=${sums# }
	cat <<EOF
# $p: Ribbon's own package, built from this repository (tree/ links to it) in a root of kits and staged by
# build/install/install.sh from build/install/manifests/$p.manifest, as \`make install\` stages it.
$MARK
name=$p
kit=$(kitname "$p")
version=$ver
revision=git
summary="$(field "$p" short_desc)"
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
	O="\$PWD/o" DISTDIR="\$PWD" PREFIX=/usr RIBBON_PKG_BACKEND=kit sh ribbon/build/install/install.sh install $p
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

# PAM lines a manifest puts into another package's PAM file (its pam lines: install.sh merges them on a Void-based
# install) cannot be merged on a system of kits, where /etc/pam.d/FILE is the default of the kit that ships it and no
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
	# a recipe written by hand (its source is not only this tree) is its own
	if [ -f "$d/recipe" ] && ! grep -qxF "$MARK" "$d/recipe"; then continue; fi
	miss=$(pam_lines "$p")
	[ -z "$miss" ] || die "$p's manifest has PAM lines that the kit of that PAM file does not ship (decision 190):
$miss"
	want=$(recipe "$p")
	if [ $check = 1 ]; then
		[ "$(cat "$d/recipe" 2>/dev/null)" = "$want" ] || { echo "ribbon-recipes: $d/recipe is not what its template makes"; bad=1; }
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
