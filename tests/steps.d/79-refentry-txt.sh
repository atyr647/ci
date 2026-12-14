#!/bin/sh
# recipes/xdg-utils/files/refentry-txt.py: the plain text an xdg-utils script prints for --help and --manual, made from
# its DocBook page without xmlto. A small page in the shape of xdg-utils' own: the name line, each synopsis with its
# required and optional groups, sections under their titles, paragraphs filled and indented, a bulleted list whose
# second line lines up under the first's text, a term list, quotes, and the DTD left unfetched.
set -u
cd "$(dirname "$0")/../.." || exit 1
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
fails=0; ok() { echo "  ok   $*"; }; bad() { echo "  FAIL $*"; fails=1; }
cat > "$T/x.xml" <<'X'
<?xml version="1.0"?>
<!DOCTYPE refentry PUBLIC "-//OASIS//DTD DocBook XML V4.3//EN"
    "http://www.oasis-open.org/docbook/xml/4.3/docbookx.dtd" [
]>
<refentry id="xdg-x">
  <refnamediv><refname>xdg-x</refname><refpurpose>does a thing</refpurpose></refnamediv>
  <refsynopsisdiv>
    <cmdsynopsis><command>xdg-x</command><arg choice="opt">--mode <replaceable>mode</replaceable></arg>
      <group choice="req"><arg choice="plain"><option><replaceable>file</replaceable></option></arg><arg choice="plain"><option>URL</option></arg></group></cmdsynopsis>
  </refsynopsisdiv>
  <refsect1><title>Description</title>
    <para>xdg-x does a thing to a file or a URL, and this sentence is long enough that it has to be filled onto a second line.</para>
    <itemizedlist><listitem><para>Pass absolute paths, or prefix a relative one with a <quote>./</quote> so that it wraps here.</para></listitem></itemizedlist>
  </refsect1>
  <refsect1><title>Options</title>
    <variablelist><varlistentry><term><option>--help</option></term><listitem><para>Show command synopsis.</para></listitem></varlistentry></variablelist>
  </refsect1>
</refentry>
X
cat > "$T/want" <<'W'
Name

   xdg-x - does a thing

Synopsis

   xdg-x [--mode mode] {file | URL}

Description

   xdg-x does a thing to a file or a URL, and this sentence is long enough
   that it has to be filled onto a second line.

     * Pass absolute paths, or prefix a relative one with a "./" so that it
       wraps here.

Options

   --help

       Show command synopsis.
W
if python3 -I recipes/xdg-utils/files/refentry-txt.py "$T/x.xml" > "$T/got" 2> "$T/err"; then
	cmp -s "$T/want" "$T/got" && ok "a DocBook page becomes xmlto's plain text (name, synopsis, sections, lists)" ||
		bad "the text differs: $(diff "$T/want" "$T/got" | head -20)"
else bad "refentry-txt.py failed: $(cat "$T/err")"; fi
# every page the recipe renders reads (the ones in the release, when its source is in out/distfiles)
src=out/distfiles/xdg-utils-v1.2.1.tar.bz2
if [ -f "$src" ]; then
	mkdir -p "$T/xu" && tar xjf "$src" -C "$T/xu" && n=0 && f=
	for x in xdg-desktop-menu xdg-desktop-icon xdg-mime xdg-icon-resource xdg-open xdg-email xdg-screensaver xdg-settings; do
		python3 -I recipes/xdg-utils/files/refentry-txt.py "$T/xu/xdg-utils-v1.2.1/scripts/desc/$x.xml" > "$T/$x.txt" 2>/dev/null &&
			head -n 3 "$T/$x.txt" | grep -q "^   $x - " && n=$((n + 1)) || f="$f $x"
	done
	[ -z "$f" ] && ok "the release's $n pages are rendered" || bad "pages that did not render:$f"
else echo "  skip the release's pages ($src is not here)"; fi
exit $fails
