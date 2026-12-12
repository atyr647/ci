#!/bin/sh
# Ribbon's own packages as recipes (build/kits/ribbon-recipes.sh, decision 189): each recipe is what its package's
# template and build/install/deps.map make, so a dependency added to a template reaches the kit, and nothing in the
# recipes is kept by hand.
set -u
cd "$(dirname "$0")/../.." || exit 1
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT INT TERM
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
G=build/kits/ribbon-recipes.sh

n=$(grep -lxF "# Written by build/kits/ribbon-recipes.sh from the package's template and build/install/deps.map: do not edit." recipes/*/recipe | wc -l)
if out=$(sh "$G" --check 2>&1) && [ "$n" -ge 7 ]; then ok "the $n Ribbon recipes are what their templates and deps.map make"
else bad "the Ribbon recipes are not what ribbon-recipes.sh writes ($n of them): $out"; fi

for p in ribbon-base ribbon-desktop ribbon-dinit ribbon-gaming ribbon-installer ribbon-kit ribbon-tools; do
	[ -f "recipes/$p/recipe" ] || bad "no recipe for $p"
done
r=recipes/ribbon-desktop/recipe
grep -q '^kit=org.ribbon.desktop$' "$r" && grep -q '^needs=.*org.ribbon.kit' "$r" && grep -q '^needs=.*org.labwc.labwc' "$r" &&
	ok "ribbon-desktop is org.ribbon.desktop and needs Ribbon's kit and labwc's" || bad "ribbon-desktop: $(grep '^kit=\|^needs=' "$r" | cut -c1-200)"
grep -q '^build_needs=.*org.x.libx11.*' "$r" && grep -q '^build_needs=.*org.x.xorgproto' "$r" &&
	ok "a deps.map line that names two kits gives both (libX11-devel: libx11 and xorgproto)" || bad "build_needs: $(grep '^build_needs=' "$r")"
grep -q '^distfile="SpaceGrotesk-wght.ttf SpaceGrotesk-OFL.txt"$' "$r" && ! grep -q '^source=' recipes/ribbon-dinit/recipe &&
	ok "a recipe's sources are the distfiles its manifest takes (Space Grotesk for the desktop; not void-runit for dinit)" ||
	bad "sources: $(grep '^distfile=\|^source=' "$r" recipes/ribbon-dinit/recipe)"
grep -q 'printf .*com.valvesoftware.Steam' recipes/ribbon-gaming/recipe && ! grep -q '^needs=.*flathub' recipes/ribbon-gaming/recipe &&
	ok "Flathub apps travel in the kit's list, not in its needs" || bad "gaming: $(grep 'Steam\|^needs=' recipes/ribbon-gaming/recipe)"

# a dependency added to a template and not written into the recipe is found
mkdir -p "$T/build"
cp -R build/kits build/install "$T/build/"; cp -R srcpkgs recipes "$T/"
sed -i 's/^depends="/depends="git /' "$T/srcpkgs/ribbon-dinit/template"
if (cd "$T" && sh build/kits/ribbon-recipes.sh --check >"$T/log" 2>&1); then bad "a template's new dependency was not found missing from its recipe"
elif grep -q 'recipes/ribbon-dinit/recipe is not what its template makes' "$T/log"; then ok "a template's new dependency, not in its recipe, is found"
else bad "--check after a template change: $(cat "$T/log")"; fi
(cd "$T" && sh build/kits/ribbon-recipes.sh >/dev/null 2>&1)
grep -q '^needs=.*org.git-scm.git' "$T/recipes/ribbon-dinit/recipe" && ok "and writing the recipes again puts it in" || bad "after writing: $(grep '^needs=' "$T/recipes/ribbon-dinit/recipe")"

# a manifest's PAM lines (ribbon-desktop's "Log in without a password" rule for /etc/pam.d/greetd) are in the PAM file
# the kit that ships it carries, as a kit never edits another kit's file (decision 190); without them, no recipes
norm() { sed -e 's/#.*//' -e 's/[[:space:]][[:space:]]*/ /g' -e 's/^ //' -e 's/ $//' "$1" | grep -v '^$' || :; }
l=$(norm srcpkgs/ribbon-desktop/files/greetd/pam-nopasswdlogin)
norm recipes/greetd/files/greetd.pam | grep -qxF "$l" && grep -q '^-session *optional *pam_gnome_keyring.so auto_start' recipes/greetd/files/greetd.pam &&
	ok "greetd's kit ships its PAM file with Ribbon's rules (no password for nopasswdlogin, gnome-keyring)" || bad "greetd.pam: $(cat recipes/greetd/files/greetd.pam)"
rm -rf "$T/srcpkgs" "$T/recipes"; cp -R srcpkgs recipes "$T/"
sed -i '/ingroup nopasswdlogin/d' "$T/recipes/greetd/files/greetd.pam"
if (cd "$T" && sh build/kits/ribbon-recipes.sh --check >"$T/log" 2>&1); then bad "a PAM rule greetd's kit lacks was not found"
elif grep -q 'greetd.pam lacks "auth sufficient pam_succeed_if.so user ingroup nopasswdlogin"' "$T/log"; then ok "a manifest's PAM rule that greetd's kit lacks stops the recipes"
else bad "--check without the rule: $(cat "$T/log")"; fi
exit $fail
