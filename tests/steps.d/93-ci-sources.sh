#!/bin/sh
# build/ci/fetch-sources.sh (the ribbon-sources workflow and the way back into out/distfiles) with file:// sources: a
# file whose sha256 is the list's is taken; one whose is not stops the download and is not written; take reads the
# branch ribbon-distfiles of a clone and checks each file again. And the export carries the workflow.
set -u
cd "$(dirname "$0")/../.." || exit 1
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
fails=0; ok() { echo "  ok   $*"; }; bad() { echo "  FAIL $*"; fails=1; }
F=build/ci/fetch-sources.sh
mkdir -p "$T/src"; echo one > "$T/src/a.tar.gz"; echo two > "$T/src/b.tar.gz"
sa=$(sha256sum "$T/src/a.tar.gz" | cut -d' ' -f1); sb=$(sha256sum "$T/src/b.tar.gz" | cut -d' ' -f1)
printf '# test\na.tar.gz %s file://%s/src/a.tar.gz\nb.tar.gz %s file://%s/src/b.tar.gz\n' "$sa" "$T" "$sb" "$T" > "$T/good.list"
if RIBBON_SOURCES_LIST=$T/good.list sh $F download "$T/d1" >/dev/null 2>&1 && cmp -s "$T/d1/a.tar.gz" "$T/src/a.tar.gz" &&
	[ "$(cat "$T/d1/SHA256SUMS")" = "$(printf '%s  a.tar.gz\n%s  b.tar.gz' "$sa" "$sb")" ]; then
	ok "download: each file whose checksum is the list's, and SHA256SUMS"
else bad "download of good files"; fi
printf 'a.tar.gz %s file://%s/src/a.tar.gz\nb.tar.gz %s file://%s/src/b.tar.gz\n' "$sa" "$T" "$sa" "$T" > "$T/bad.list"
if RIBBON_SOURCES_LIST=$T/bad.list sh $F download "$T/d2" > "$T/o" 2>&1; then bad "a bad checksum was taken (exit 0)"
elif [ -e "$T/d2/b.tar.gz" ] || [ -e "$T/d2/b.tar.gz.part" ]; then bad "a file with a bad checksum was written"
elif grep -q "b.tar.gz: sha256 $sb, the list says $sa" "$T/o"; then ok "a file whose checksum is not the list's stops the download, named, and is not written"
else bad "a bad checksum: $(cat "$T/o")"; fi
# a sha512 (128 hex digits, as Gentoo's manifests give them) is checked with sha512sum, a wrong one refused
s5=$(sha512sum "$T/src/a.tar.gz" | cut -d' ' -f1); w5=$(sha512sum "$T/src/b.tar.gz" | cut -d' ' -f1)
printf 'a.tar.gz %s file://%s/src/a.tar.gz\n' "$s5" "$T" > "$T/s5.list"
if RIBBON_SOURCES_LIST=$T/s5.list sh $F download "$T/d3" >/dev/null 2>&1 && cmp -s "$T/d3/a.tar.gz" "$T/src/a.tar.gz" &&
	[ "$(cat "$T/d3/SHA512SUMS")" = "$s5  a.tar.gz" ] && [ ! -s "$T/d3/SHA256SUMS" ]; then ok "a sha512 in the list is checked as one, and listed in SHA512SUMS"
else bad "a sha512 line: $(ls "$T/d3" 2>&1)"; fi
printf 'b.tar.gz %s file://%s/src/b.tar.gz\n' "$s5" "$T" > "$T/w5.list"
RIBBON_SOURCES_LIST=$T/w5.list sh $F download "$T/d4" > "$T/o" 2>&1 && bad "a wrong sha512 was taken" ||
	{ grep -q "b.tar.gz: sha512 $w5, the list says $s5" "$T/o" && [ ! -e "$T/d4/b.tar.gz" ] && ok "a wrong sha512 stops the download" || bad "wrong sha512: $(cat "$T/o")"; }
# take: a "CI clone" whose origin has the branch ribbon-distfiles holding the files
git init -q -b ribbon-distfiles "$T/origin" && cp "$T/d1/a.tar.gz" "$T/d1/b.tar.gz" "$T/origin/" &&
	git -C "$T/origin" -c user.name=t -c user.email=t@t add -A && git -C "$T/origin" -c user.name=t -c user.email=t@t commit -q -m files &&
	git clone -q "$T/origin" "$T/clone" 2>/dev/null
if RIBBON_SOURCES_LIST=$T/good.list sh $F take "$T/clone" "$T/dist" >/dev/null 2>&1 && cmp -s "$T/dist/b.tar.gz" "$T/src/b.tar.gz"; then
	ok "take: the branch's files into the distfiles folder, each checked"
else bad "take"; fi
echo changed > "$T/origin/a.tar.gz"; git -C "$T/origin" -c user.name=t -c user.email=t@t commit -q -am changed
rm -rf "$T/dist"
RIBBON_SOURCES_LIST=$T/good.list sh $F take "$T/clone" "$T/dist" > "$T/o" 2>&1 && bad "take took a file whose checksum changed" ||
	{ [ ! -e "$T/dist/a.tar.gz" ] && grep -q "a.tar.gz: sha256" "$T/o" && ok "take refuses a branch file whose checksum is not the list's" || bad "take: $(cat "$T/o")"; }
# a file over the branch's size limit (RIBBON_SOURCES_SPLIT bytes; GitHub refuses files over 100 MB) is committed in
# numbered parts, and take joins them before the checksum
seq 1 2000 > "$T/src/big.tar.gz"; sg=$(sha256sum "$T/src/big.tar.gz" | cut -d' ' -f1)
printf 'big.tar.gz %s file://%s/src/big.tar.gz\n' "$sg" "$T" > "$T/big.list"
if RIBBON_SOURCES_SPLIT=3000 RIBBON_SOURCES_LIST=$T/big.list sh $F download "$T/d5" >/dev/null 2>&1 &&
	[ ! -e "$T/d5/big.tar.gz" ] && [ -f "$T/d5/big.tar.gz.split-000" ] && [ -f "$T/d5/big.tar.gz.split-002" ] &&
	[ "$(wc -c < "$T/d5/big.tar.gz.split-000")" = 3000 ]; then ok "download: a file over the limit is written in numbered parts"
else bad "split: $(ls "$T/d5" 2>&1)"; fi
git init -q -b ribbon-distfiles "$T/origin2" && cp "$T/d5/"big.tar.gz.split-* "$T/origin2/" &&
	git -C "$T/origin2" -c user.name=t -c user.email=t@t add -A && git -C "$T/origin2" -c user.name=t -c user.email=t@t commit -q -m parts &&
	git clone -q "$T/origin2" "$T/clone2" 2>/dev/null
if RIBBON_SOURCES_LIST=$T/big.list sh $F take "$T/clone2" "$T/dist2" >/dev/null 2>&1 && cmp -s "$T/dist2/big.tar.gz" "$T/src/big.tar.gz"; then
	ok "take: the parts joined in order, then checked"
else bad "take of parts: $(ls "$T/dist2" 2>&1)"; fi
# members=LIST: an archive too big to keep, checked as a second source for files a recipe downloads one by one; only the
# record FILE.members is written, and take holds it to the list as it is now
mkdir -p "$T/arc/top/f" && echo font1 > "$T/arc/top/f/x.ttf" && echo font2 > "$T/arc/top/f/y.ttf" && (cd "$T/arc" && tar czf "$T/src/arc.tar.gz" top)
sz=$(sha256sum "$T/src/arc.tar.gz" | cut -d' ' -f1)
mkdir -p "$T/root/build/ci"
printf '%s  top/f/x.ttf\n%s  top/f/y.ttf\n' "$(echo font1 | sha256sum | cut -d' ' -f1)" "$(echo font2 | sha256sum | cut -d' ' -f1)" > "$T/root/build/ci/m.members"
printf 'arc.tar.gz %s file://%s/src/arc.tar.gz members=build/ci/m.members\n' "$sz" "$T" > "$T/m.list"
if RIBBON_SOURCES_ROOT=$T/root RIBBON_SOURCES_LIST=$T/m.list sh $F download "$T/d6" > "$T/o" 2>&1 && [ ! -e "$T/d6/arc.tar.gz" ] &&
	cmp -s "$T/d6/arc.tar.gz.members" "$T/root/build/ci/m.members" && ! grep -q arc "$T/d6/SHA256SUMS" && grep -q '2 members as listed' "$T/o"; then
	ok "members=: the archive checked, then each member against the list; only the record is kept"
else bad "members download: $(cat "$T/o"; ls "$T/d6" 2>&1)"; fi
printf '%s  top/f/x.ttf\n%s  top/f/y.ttf\n' "$(echo font1 | sha256sum | cut -d' ' -f1)" "$(echo other | sha256sum | cut -d' ' -f1)" > "$T/root/build/ci/m.members"
RIBBON_SOURCES_ROOT=$T/root RIBBON_SOURCES_LIST=$T/m.list sh $F download "$T/d7" > "$T/o" 2>&1 && bad "a member that is not the list's was taken" ||
	{ grep -q "top/f/y.ttf is sha256" "$T/o" && [ ! -e "$T/d7/arc.tar.gz.members" ] && ok "a member whose sha256 is not the list's stops the download" || bad "members mismatch: $(cat "$T/o")"; }
git init -q -b ribbon-distfiles "$T/origin3" && cp "$T/d6/arc.tar.gz.members" "$T/origin3/" &&
	git -C "$T/origin3" -c user.name=t -c user.email=t@t add -A && git -C "$T/origin3" -c user.name=t -c user.email=t@t commit -q -m m &&
	git clone -q "$T/origin3" "$T/clone3" 2>/dev/null
RIBBON_SOURCES_ROOT=$T/root RIBBON_SOURCES_LIST=$T/m.list sh $F take "$T/clone3" "$T/dist3" > "$T/o" 2>&1
grep -q "arc.tar.gz: the branch has no check of the members as listed now" "$T/o" && [ ! -e "$T/dist3/arc.tar.gz" ] &&
	cp "$T/d6/arc.tar.gz.members" "$T/root/build/ci/m.members" &&
	RIBBON_SOURCES_ROOT=$T/root RIBBON_SOURCES_LIST=$T/m.list sh $F take "$T/clone3" "$T/dist3" 2>&1 | grep -q "arc.tar.gz: its members checked as listed" &&
	ok "take: the branch's record of the members must be the list as it is now" || bad "members take: $(cat "$T/o")"
grep -q 'cp "$T/tree/build/ci/sources.yml" "$T/tree/.github/workflows/sources.yml"' build/ci/export.sh &&
	grep -q 'fetch-sources.sh download' build/ci/sources.yml && ok "the export carries the ribbon-sources workflow, which runs the download" ||
	bad "the export or the workflow"
grep -v '^#' build/ci/sources.list | grep -v '^$' | while read -r f sum url extra; do
	printf '%s' "$sum" | grep -qE '^([0-9a-f]{64}|[0-9a-f]{128})$' && [ -n "$url" ] || { echo "  FAIL sources.list: $f"; exit 1; }
	case $extra in ''|members=*) ;; *) echo "  FAIL sources.list: $f: '$extra'"; exit 1 ;; esac
	case $extra in members=*) [ -f "${extra#members=}" ] || { echo "  FAIL sources.list: $f: no ${extra#members=}"; exit 1; } ;; esac
done && ok "every line of sources.list names a file, a sha256 or sha512, and a URL" || fails=1
exit $fails
