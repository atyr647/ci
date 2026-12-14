#!/bin/sh
# cloudflare-setup.sh KEYDIR - Ribbon's update host on the owner's Cloudflare account, once (docs/UPDATES.md; decision
# 210). Idempotent: run again, it changes nothing that is already right and deploys the Worker again.
#
#   - R2 bucket ribbon-updates: the kit repository and the install images, public at its r2.dev address
#     (pub-<hash>.r2.dev: names nothing of the owner, where the account's workers.dev subdomain may)
#   - R2 bucket ribbon-private: the online keys (system, index, app) and the upload token, for the publisher (never served)
#   - Worker ribbon-updates (build/release/worker/ribbon-updates.js) on the account's workers.dev subdomain, bound to
#     ribbon-updates as REPO, with the secrets INDEX_KEY (KEYDIR/ribbon-index-*.key) and UPLOAD_TOKEN (KEYDIR/upload-token,
#     made here when missing), and a cron every 6 hours that refreshes the index
# KEYDIR/url gets the r2.dev address (the url = line of /etc/kit/repos.d/org.ribbon.main.conf); KEYDIR/upload-url the
# Worker's, which only build/release/publish.sh uses.
#
# The API token: an account token with Workers R2 Storage: Edit, Workers Scripts: Edit and Account Settings: Read
# (docs/UPDATES.md has the link that fills those in). In a Claude Code cloud session the network proxy adds it to every
# request to api.cloudflare.com; elsewhere set CLOUDFLARE_API_TOKEN.
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
die() { echo "cloudflare-setup: $*" >&2; exit 1; }
[ $# -eq 1 ] || die "usage: cloudflare-setup.sh KEYDIR"
K=$(cd "$1" && pwd) || die "no directory $1"
API=https://api.cloudflare.com/client/v4
NAME=ribbon-updates; BUCKET=ribbon-updates; PRIVATE=ribbon-private; CRON="17 */6 * * *"
AUTH="Authorization: Bearer ${CLOUDFLARE_API_TOKEN:-proxy-injected}"
ik=$(ls "$K"/ribbon-index-*.key 2>/dev/null | sort | tail -n1); [ -n "$ik" ] || die "$K has no ribbon-index-*.key"
command -v jq >/dev/null || die "needs jq"

cf() { # METHOD PATH [curl args...]: the API's JSON; dies on success=false
	m=$1 p=$2; shift 2
	out=$(curl -sS --retry 3 -X "$m" -H "$AUTH" "$API$p" "$@") || die "$m $p: no answer"
	[ "$(printf '%s' "$out" | jq -r '.success // empty')" = true ] || { printf '%s\n' "$out" | jq -c '.errors // .' >&2; return 1; }
	printf '%s' "$out"
}

ACC=$(cf GET /accounts | jq -r '.result[0].id') || die "the token cannot list accounts (it needs Account Settings: Read)"
[ -n "$ACC" ] && [ "$ACC" != null ] || die "no account for this token"
echo "cloudflare-setup: account ${ACC%"${ACC#????}"}…"

for b in "$BUCKET" "$PRIVATE"; do
	if cf GET "/accounts/$ACC/r2/buckets/$b" >/dev/null 2>&1; then echo "cloudflare-setup: bucket $b is there"
	else cf POST "/accounts/$ACC/r2/buckets" -H 'content-type: application/json' --data "{\"name\":\"$b\"}" >/dev/null ||
		die "bucket $b was not made (is R2 enabled on the account? dashboard: R2, then Enable)"; echo "cloudflare-setup: bucket $b made"; fi
done

# the upload token: random, kept with the keys and in the private bucket
[ -s "$K/upload-token" ] || (umask 077; head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | cut -c1-48 > "$K/upload-token")
for f in "$K"/ribbon-system-*.key "$K"/ribbon-index-*.key "$K"/ribbon-app-*.key "$K"/*.pub "$K/trusted-keys" "$K/trusted-keys.minisig" "$K/upload-token"; do
	[ -f "$f" ] || continue
	cf PUT "/accounts/$ACC/r2/buckets/$PRIVATE/objects/keys/$(basename "$f")" -H 'content-type: application/octet-stream' \
		--data-binary "@$f" >/dev/null || die "could not keep $(basename "$f") in $PRIVATE"
done
echo "cloudflare-setup: the online keys and the upload token are in $PRIVATE (the root key is not: it is the owner's)"

# the workers.dev subdomain
sub=$(cf GET "/accounts/$ACC/workers/subdomain" 2>/dev/null | jq -r '.result.subdomain // empty') || sub=
if [ -z "$sub" ]; then
	want=ribbon-$(head -c 4 /dev/urandom | od -An -tx1 | tr -d ' \n')
	sub=$(cf PUT "/accounts/$ACC/workers/subdomain" -H 'content-type: application/json' --data "{\"subdomain\":\"$want\"}" |
		jq -r '.result.subdomain') || die "no workers.dev subdomain could be made"
fi

# the Worker, its bindings and secrets
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
jq -n --arg b "$BUCKET" --rawfile ik "$ik" --rawfile up "$K/upload-token" '{
	main_module: "ribbon-updates.js", compatibility_date: "2025-09-01",
	bindings: [ {type: "r2_bucket", name: "REPO", bucket_name: $b},
		{type: "secret_text", name: "INDEX_KEY", text: $ik},
		{type: "secret_text", name: "UPLOAD_TOKEN", text: ($up | rtrimstr("\n"))} ] }' > "$t/metadata.json"
cf PUT "/accounts/$ACC/workers/scripts/$NAME" \
	-F "metadata=@$t/metadata.json;type=application/json" \
	-F "ribbon-updates.js=@$ROOT/build/release/worker/ribbon-updates.js;type=application/javascript+module" >/dev/null ||
	die "the Worker was not deployed"
cf PUT "/accounts/$ACC/workers/scripts/$NAME/schedules" -H 'content-type: application/json' --data "[{\"cron\":\"$CRON\"}]" >/dev/null ||
	die "the Worker's schedule was not set"
cf POST "/accounts/$ACC/workers/scripts/$NAME/subdomain" -H 'content-type: application/json' --data '{"enabled":true}' >/dev/null ||
	die "the Worker was not put on workers.dev"
echo "https://$NAME.$sub.workers.dev" > "$K/upload-url"
echo "cloudflare-setup: the Worker takes uploads and refreshes the index at minute 17 every 6 hours"

# the bucket's own public address
pub=$(cf PUT "/accounts/$ACC/r2/buckets/$BUCKET/domains/managed" -H 'content-type: application/json' --data '{"enabled":true}' |
	jq -r '.result.domain // empty') || die "the bucket's r2.dev address could not be turned on"
[ -n "$pub" ] || die "no r2.dev address for $BUCKET"
echo "https://$pub" > "$K/url"
echo "cloudflare-setup: the repository is public at https://$pub"
