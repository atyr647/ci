#!/bin/sh
# publish.sh - put a kit repository, or an install image, on Ribbon's update host: the ribbon-updates Worker
# (build/release/worker; docs/UPDATES.md). Uploads go to URL/_upload/ with the Worker's upload token.
#
#   build/release/publish.sh repo REPODIR URL TOKENFILE     the repository kitindex built (or refreshed) in REPODIR:
#        what is named by its hash (kits/, chunks/, snapshots/) first, and only what the host does not have yet (same
#        size); then keys.minisig, keys, index.minisig and index last, so that no one reads an index whose files are
#        not there yet. Refused when the host's index has a higher serial, or the same serial and other bytes: a client
#        that has seen the host's would refuse this one as a replay (build it with kitindex build -serial HOSTSERIAL+1)
#   build/release/publish.sh image FILE URL TOKENFILE       FILE as images/NAME, with NAME.sha256 beside it
#
# Files over 90 MB go up in 64 MB parts (the Worker's multipart upload; a request may carry 100 MB). Each request is
# tried up to 4 times.
set -eu
die() { echo "publish: $*" >&2; exit 1; }
[ $# -eq 4 ] || die "usage: publish.sh repo REPODIR URL TOKENFILE | publish.sh image FILE URL TOKENFILE"
MODE=$1; SRC=$2; URL=${3%/}; TOKF=$4
[ -r "$TOKF" ] || die "no token file $TOKF"
AUTH="Authorization: Bearer $(cat "$TOKF")"
PART=$((64 * 1024 * 1024)); BIG=$((90 * 1024 * 1024))
c() { curl -fsS --retry 4 --retry-delay 3 --retry-all-errors "$@"; }

# the host's size of KEY, or nothing: asked once (retried only when the host does not answer, or answers 5xx; a 404
# is the answer, not an error to retry)
have() {
	curl -sS -I --retry 4 --retry-delay 3 "$URL/$1" 2>/dev/null | tr -d '\r' |
		awk 'NR == 1 { ok = ($2 == 200) } ok && tolower($1) == "content-length:" { n = $2 } END { if (ok) print n }'
}

put() { # FILE KEY
	sz=$(stat -c %s "$1")
	if [ "$sz" -le "$BIG" ]; then
		c -X PUT -H "$AUTH" --data-binary "@$1" "$URL/_upload/$2" >/dev/null || die "upload of $2 failed"
		return
	fi
	id=$(c -X POST -H "$AUTH" "$URL/_upload/$2?uploads" | sed -n 's/.*"uploadId":"\([^"]*\)".*/\1/p')
	[ -n "$id" ] || die "the multipart upload of $2 did not start"
	t=$(mktemp -d); parts="["; n=1; off=0
	while [ "$off" -lt "$sz" ]; do
		dd if="$1" of="$t/p" bs=1M skip=$((off / 1048576)) count=$((PART / 1048576)) status=none
		e=$(c -X PUT -H "$AUTH" --data-binary "@$t/p" "$URL/_upload/$2?uploadId=$id&partNumber=$n" |
			sed -n 's/.*"etag":"\([^"]*\)".*/\1/p')
		[ -n "$e" ] || { rm -rf "$t"; die "part $n of $2 failed"; }
		[ $n -gt 1 ] && parts="$parts,"
		parts="$parts{\"partNumber\":$n,\"etag\":\"$e\"}"
		n=$((n + 1)); off=$((off + PART))
	done
	rm -rf "$t"
	c -X POST -H "$AUTH" -H 'content-type: application/json' --data "$parts]" "$URL/_upload/$2?uploadId=$id" >/dev/null ||
		die "the multipart upload of $2 did not complete"
}

case $MODE in
repo)
	[ -f "$SRC/index" ] && [ -f "$SRC/keys" ] || die "$SRC is not a kit repository (no index or keys)"
	cd "$SRC"
	mine=$(sed -n 's/^serial\t//p' index); t=$(mktemp)
	curl -sS --retry 4 --retry-delay 3 -o "$t" -w '%{http_code}' "$URL/index" > "$t.code" 2>/dev/null || :
	if [ "$(cat "$t.code")" = 200 ]; then
		host=$(sed -n 's/^serial\t//p' "$t")
		{ [ "$host" -lt "$mine" ] || { [ "$host" = "$mine" ] && cmp -s "$t" index; }; } || {
			rm -f "$t" "$t.code"
			die "the host's index is serial $host; this one is $mine (build it with kitindex build -serial $((host + 1)))"
		}
	fi
	rm -f "$t" "$t.code"
	n=0; skipped=0
	for f in $(find kits chunks snapshots -type f 2>/dev/null | sort); do
		if [ "$(have "$f")" = "$(stat -c %s "$f")" ]; then skipped=$((skipped + 1)); continue; fi
		put "$f" "$f"; n=$((n + 1))
	done
	for f in keys.minisig keys index.minisig index; do put "$f" "$f"; done
	echo "publish: $URL: $n files up, $skipped already there; keys and index (serial $(sed -n 's/^serial\t//p' index)) last"
	;;
image)
	[ -f "$SRC" ] || die "no file $SRC"
	name=$(basename "$SRC"); s=$(mktemp)
	(cd "$(dirname "$SRC")" && sha256sum "$name") > "$s"
	put "$SRC" "images/$name"; put "$s" "images/$name.sha256"; rm -f "$s"
	[ "$(have "images/$name")" = "$(stat -c %s "$SRC")" ] || die "the host does not have all of images/$name"
	echo "publish: $URL/images/$name"
	;;
*) die "unknown mode $MODE" ;;
esac
