#!/bin/sh
# fetch-sources.sh - the sources of build/ci/sources.list, checked against their checksums.
#   build/ci/fetch-sources.sh download DIR      (CI, the ribbon-sources workflow) download each into DIR; any file whose
#                                               checksum is not the list's stops it, and nothing is written for it
#   build/ci/fetch-sources.sh take CI-CLONE DIR  (here) the files of the branch ribbon-distfiles in CI-CLONE (a clone of
#                                               the CI repository) into DIR (out/distfiles), each checked again
# A file over RIBBON_SOURCES_SPLIT bytes (95 MB; GitHub refuses a file over 100 MB) goes on the branch as numbered
# parts, FILE.split-000, -001, ...; take joins them in order and checks the whole file's checksum.
# A line may end in members=LIST (a file of this repository, "SHA256  PATH-IN-THE-ARCHIVE" lines): the archive is a
# second source for files a recipe downloads one by one, too big to keep. download checks it as any other, then each
# member against the list, and keeps only FILE.members (the list, as checked) in place of the archive; take holds
# that record to the list as it is now, and writes nothing into DIR for the line.
set -eu
SPLIT=${RIBBON_SOURCES_SPLIT:-95000000}
H=$(cd "$(dirname "$0")" && pwd)
ROOT=${RIBBON_SOURCES_ROOT:-$(cd "$H/../.." && pwd)}
LIST=${RIBBON_SOURCES_LIST:-$H/sources.list}
# the list's lines in a file: a loop fed by a pipe would run in a subshell, where its exit stops only the loop
L=$(mktemp); trap 'rm -f "$L"' EXIT
grep -v '^#' "$LIST" | grep -v '^[[:space:]]*$' > "$L" || :
# the list's checksum is a sha256 (64 hex digits) or a sha512 (128), as the second source published it
algo() { if [ ${#1} -eq 128 ]; then echo sha512; else echo sha256; fi; }
case ${1:-} in
download)
	d=${2:?usage: fetch-sources.sh download DIR}; mkdir -p "$d"
	while read -r f sum url extra; do
		curl -fsSL --retry 3 -o "$d/$f.part" "$url" || { echo "fetch-sources: $url did not download" >&2; exit 1; }
		a=$(algo "$sum"); got=$(${a}sum "$d/$f.part" | cut -d' ' -f1)
		[ "$got" = "$sum" ] || { rm -f "$d/$f.part"; echo "fetch-sources: $f: $a $got, the list says $sum" >&2; exit 1; }
		case $extra in members=*)
			m=$ROOT/${extra#members=}; [ -f "$m" ] || { rm -f "$d/$f.part"; echo "fetch-sources: $f: no members list $m" >&2; exit 1; }
			n=0
			while read -r ms mp; do
				case $f in *.zip) mg=$(unzip -p "$d/$f.part" "$mp" 2>/dev/null | sha256sum | cut -d' ' -f1) ;;
					*) mg=$(tar -xOf "$d/$f.part" "$mp" 2>/dev/null | sha256sum | cut -d' ' -f1) ;; esac
				[ "$mg" = "$ms" ] || { rm -f "$d/$f.part"; echo "fetch-sources: $f: $mp is sha256 $mg, the members list says $ms" >&2; exit 1; }
				n=$((n + 1))
			done < "$m"
			rm -f "$d/$f.part"; cp "$m" "$d/$f.members"; echo "fetch-sources: $f ok, $n members as listed (the archive not kept)"
			continue ;;
		esac
		mv "$d/$f.part" "$d/$f"; echo "fetch-sources: $f ok"
		if [ "$(wc -c < "$d/$f")" -gt "$SPLIT" ]; then
			split -b "$SPLIT" -d -a 3 "$d/$f" "$d/$f.split-" && rm "$d/$f" && echo "fetch-sources: $f in parts"
		fi
	done < "$L"
	while read -r f sum url extra; do [ -z "$extra" ] && [ "$(algo "$sum")" = sha256 ] && echo "$sum  $f"; done < "$L" > "$d/SHA256SUMS" || :
	while read -r f sum url extra; do [ -z "$extra" ] && [ "$(algo "$sum")" = sha512 ] && echo "$sum  $f"; done < "$L" > "$d/SHA512SUMS" || : ;;
take)
	ci=${2:?usage: fetch-sources.sh take CI-CLONE DIR}; d=${3:?}; mkdir -p "$d"
	git -C "$ci" fetch -q --depth 1 origin "+ribbon-distfiles:refs/remotes/origin/ribbon-distfiles"
	while read -r f sum url extra; do
		case $extra in members=*)
			if git -C "$ci" show "origin/ribbon-distfiles:$f.members" 2>/dev/null | cmp -s - "$ROOT/${extra#members=}"; then
				echo "fetch-sources: $f: its members checked as listed"
			else echo "fetch-sources: $f: the branch has no check of the members as listed now (${extra#members=})" >&2; fi
			continue ;;
		esac
		if ! git -C "$ci" show "origin/ribbon-distfiles:$f" > "$d/$f.part" 2>/dev/null; then
			parts=$(git -C "$ci" ls-tree --name-only origin/ribbon-distfiles |
				awk -v p="$f.split-" 'index($0, p) == 1 && substr($0, length(p) + 1) ~ /^[0-9][0-9][0-9]$/' | sort)
			[ -n "$parts" ] || { rm -f "$d/$f.part"; echo "fetch-sources: $f is not on ribbon-distfiles" >&2; continue; }
			: > "$d/$f.part"
			for p in $parts; do git -C "$ci" show "origin/ribbon-distfiles:$p" >> "$d/$f.part"; done
		fi
		a=$(algo "$sum"); got=$(${a}sum "$d/$f.part" | cut -d' ' -f1)
		[ "$got" = "$sum" ] || { rm -f "$d/$f.part"; echo "fetch-sources: $f: $a $got, the list says $sum" >&2; exit 1; }
		mv "$d/$f.part" "$d/$f"; echo "fetch-sources: $f ok"
	done < "$L" ;;
*) echo "usage: fetch-sources.sh download DIR | take CI-CLONE DIR" >&2; exit 2 ;;
esac
