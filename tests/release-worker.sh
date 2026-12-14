#!/bin/sh
# The Cloudflare Worker that serves and refreshes Ribbon's kit repository (build/release/worker/ribbon-updates.js),
# run under Node against kittrust itself:
#   - its BLAKE2b-512 is Node's, at every block boundary
#   - its refresh of a repository that kitindex built is byte for byte `kitindex refresh` at the same moment (index and
#     snapshot), its signatures verify with minisign, and kitindex checks the new index as the next one (-prev) and its
#     snapshot pinned; a changed byte is refused
#   - it serves with ETag (304 on If-None-Match), Range (206), the cache rules (60 s for the index and keys, a year for
#     what is named by its hash), and refuses uploads without the upload token; a multipart upload makes one object
set -u
cd "$(dirname "$0")/.." || exit 1
command -v node >/dev/null 2>&1 || { echo "  skip release-worker (no node)"; exit 0; }
command -v minisign >/dev/null 2>&1 || { echo "  skip release-worker (no minisign)"; exit 0; }
[ -n "${KITFMT_MK4TCL:-}" ] || { echo "  skip release-worker (kitpack needs Mk4tcl: KITFMT_MK4TCL)"; exit 0; }
TCLSH=$(command -v tclsh || command -v tclsh8.6)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
F=tests/fixtures/kittrust; KT=kit/kittrust; W=${RELEASE_WORKER:-$PWD/build/release/worker/ribbon-updates.js}
n=0; fails=0
ok() { echo "  ok   $*"; n=$((n + 1)); }
bad() { echo "  FAIL $*"; fails=$((fails + 1)); }

# a repository as the publisher makes it: a key list (test keys), no kits yet, an index
L=$T/keys/trusted-keys; mkdir -p "$T/keys" "$T/kits" "$T/src/bin"
printf '#!/bin/sh\necho hello\n' > "$T/src/bin/hello"; chmod 755 "$T/src/bin/hello"
printf '%s\n' 'name org.example.hello version 1.0.0 kind app summary {Hello} license MIT' 'entries {{hello bin/hello {} app}}' > "$T/manifest"
$TCLSH kit/kitfmt/kitpack -q -manifest "$T/manifest" -date 1797000000 "$T/src" "$T/kits/hello-1.0.0.kit" > "$T/pack.log" 2>&1 ||
	{ cat "$T/pack.log"; bad "kitpack could not make the test kit"; exit 1; }
{ $TCLSH $KT/kitkey init -repository org.ribbon.test -root $F/test-root.pub "$L" &&
  $TCLSH $KT/kitkey add -role index -from -30d "$L" $F/test-index.pub &&
  $TCLSH $KT/kitkey add -role app -from -30d "$L" $F/test-app.pub &&
  $TCLSH $KT/kitkey sign -key $F/test-root.key "$L" &&
  $TCLSH $KT/kitseal -key $F/test-app.key -keys "$L" "$T/kits/hello-1.0.0.kit" &&
  $TCLSH $KT/kitindex build -key $F/test-index.key -keys "$L" -now @1797000000 "$T/kits" "$T/repo"; } > "$T/build.log" 2>&1 ||
	{ cat "$T/build.log"; bad "kitindex could not build the test repository"; exit 1; }
cp -a "$T/repo" "$T/tcl"; cp "$T/repo/index" "$T/index.prev"; cp "$T/repo/index.minisig" "$T/index.prev.minisig"

cat > "$T/t.mjs" <<JS
import w, { blake2b512, refresh, minisign, minisignKey } from "$W";
import { createHash } from "node:crypto";
import fs from "node:fs";
const out = (s) => console.log(s);
let same = true;
for (const n of [0, 1, 63, 64, 127, 128, 129, 255, 256, 257, 1000, 65536]) {
  const d = new Uint8Array(n).map((_, i) => (i * 31 + 7) & 255);
  if (Buffer.from(blake2b512(d)).toString("hex") !== createHash("blake2b512").update(d).digest("hex")) { same = false; out("blake2b differs at " + n); }
}
out(same ? "BLAKE2B ok" : "BLAKE2B bad");
const dir = "$T/repo";
const store = { get: async (k) => { try { return new Uint8Array(fs.readFileSync(dir + "/" + k)); } catch { return null; } },
  put: async (k, b) => { fs.mkdirSync((dir + "/" + k).replace(/\/[^/]*$/, ""), { recursive: true }); fs.writeFileSync(dir + "/" + k, b); } };
const keytext = fs.readFileSync("$F/test-index.key", "utf8");
const r = await refresh(store, keytext, 1797100000);
out("REFRESH " + r.serial);
fs.writeFileSync("$T/m", "message\n");
fs.writeFileSync("$T/m.minisig", await minisign(new TextEncoder().encode("message\n"), await minisignKey(keytext), "a comment"));

// a bucket in memory, with what the Worker uses of R2's API
const objs = new Map();
const mk = (key, bytes, meta) => ({ key, size: bytes.length, etag: "e" + bytes.length + "-" + key.length, get httpEtag() { return '"' + this.etag + '"'; },
  httpMetadata: meta?.httpMetadata || {}, writeHttpMetadata(h) { const m = this.httpMetadata; if (m.cacheControl) h.set("cache-control", m.cacheControl); if (m.contentType) h.set("content-type", m.contentType); }, bytes });
const REPO = {
  head: async (k) => objs.get(k) || null,
  get: async (k, o = {}) => { const x = objs.get(k); if (!x) return null; const rh = o.range?.get?.("range"); let b = x.bytes, range;
    const m = rh && rh.match(/^bytes=(\d+)-(\d*)$/); if (m) { const s = +m[1], e = m[2] ? +m[2] : x.size - 1; b = x.bytes.subarray(s, e + 1); range = { offset: s, length: e - s + 1 }; }
    return { ...x, writeHttpMetadata: x.writeHttpMetadata, get httpEtag() { return x.httpEtag; }, range, body: new Blob([b]).stream(), arrayBuffer: async () => b.buffer }; },
  put: async (k, body, meta) => { const b = body instanceof Uint8Array ? body : new Uint8Array(await new Response(body).arrayBuffer()); const x = mk(k, b, meta); objs.set(k, x); return x; },
  delete: async (k) => { for (const x of [].concat(k)) objs.delete(x); },
  list: async () => ({ objects: [...objs.values()], truncated: false }),
  createMultipartUpload: async (k, meta) => { const parts = new Map(); REPO._mp = { k, meta, parts }; return { uploadId: "u1" }; },
  resumeMultipartUpload: (k, id) => ({
    uploadPart: async (n, body) => { const b = new Uint8Array(await new Response(body).arrayBuffer()); REPO._mp.parts.set(n, b); return { partNumber: n, etag: "p" + n }; },
    complete: async (list) => { const b = Buffer.concat(list.map((p) => REPO._mp.parts.get(p.partNumber))); return REPO.put(k, new Uint8Array(b), REPO._mp.meta); } }),
};
const env = { REPO, UPLOAD_TOKEN: "sekrit" };
const req = (m, p, h = {}, body) => w.fetch(new Request("https://r.example/" + p, { method: m, headers: h, body }), env);
let res = await req("PUT", "_upload/index", {}, "x");
out("NOAUTH " + res.status);
res = await req("PUT", "_upload/index", { authorization: "Bearer sekrit" }, fs.readFileSync(dir + "/index"));
res = await req("PUT", "_upload/chunks/ab/abcd", { authorization: "Bearer sekrit" }, "0123456789");
res = await req("GET", "index"); out("GET " + res.status + " " + res.headers.get("cache-control"));
const et = res.headers.get("etag");
res = await req("GET", "index", { "if-none-match": et }); out("INM " + res.status);
res = await req("GET", "chunks/ab/abcd", { range: "bytes=2-5" }); out("RANGE " + res.status + " " + (await res.text()) + " " + res.headers.get("cache-control"));
res = await req("GET", "nothing"); out("MISSING " + res.status);
res = await req("POST", "_upload/images/x.img?uploads", { authorization: "Bearer sekrit" });
const { uploadId } = await res.json();
await req("PUT", "_upload/images/x.img?uploadId=" + uploadId + "&partNumber=1", { authorization: "Bearer sekrit" }, "abc");
await req("PUT", "_upload/images/x.img?uploadId=" + uploadId + "&partNumber=2", { authorization: "Bearer sekrit" }, "def");
await req("POST", "_upload/images/x.img?uploadId=" + uploadId, { authorization: "Bearer sekrit", "content-type": "application/json" }, JSON.stringify([{ partNumber: 1, etag: "p1" }, { partNumber: 2, etag: "p2" }]));
res = await req("GET", "images/x.img"); out("MULTIPART " + (await res.text()));
res = await req("DELETE", "index"); out("DELETE " + res.status);
JS
node "$T/t.mjs" > "$T/node.out" 2> "$T/node.err" || { cat "$T/node.err"; bad "the Worker's test did not run"; exit 1; }
o() { grep -q "^$1\$" "$T/node.out"; }

o "BLAKE2B ok" && ok "BLAKE2b-512 is Node's at every block boundary" || bad "BLAKE2b: $(grep -i blake "$T/node.out")"
o "REFRESH 2" && ok "the Worker refreshed serial 1 to 2" || bad "refresh: $(cat "$T/node.out" "$T/node.err")"
$TCLSH $KT/kitindex refresh -key $F/test-index.key -keys "$L" -now @1797100000 "$T/tcl" > /dev/null 2>&1
cmp -s "$T/repo/index" "$T/tcl/index" && cmp -s "$T/repo/snapshots/2" "$T/tcl/snapshots/2" &&
	ok "its index and snapshot are byte for byte kitindex refresh's at the same moment" || bad "the Worker's index differs from kitindex refresh's"
minisign -V -q -p $F/test-index.pub -m "$T/m" && ok "its signature verifies with minisign (prehashed, and the trusted comment)" || bad "minisign refuses the Worker's signature"
$TCLSH $KT/kitindex check -keys "$L" -prev "$T/index.prev" -now @1797100100 "$T/repo/index" > /dev/null 2>&1 &&
	ok "kitindex checks it as the next index after the one it replaced" || bad "kitindex refuses the Worker's index"
$TCLSH $KT/kitindex check -keys "$L" -pinned -now @1797100100 "$T/repo/snapshots/2" > /dev/null 2>&1 &&
	ok "  and its snapshot, pinned" || bad "kitindex refuses the Worker's snapshot"
sed -i 's/^serial\t2$/serial\t3/' "$T/repo/index"
$TCLSH $KT/kitindex check -keys "$L" -now @1797100100 "$T/repo/index" > /dev/null 2>&1 &&
	bad "a changed index still checks" || ok "  a changed byte in it is refused"
$TCLSH $KT/kitindex check -keys "$L" -now @$((1797100000 + 8 * 86400)) "$T/tcl/index" > /dev/null 2>&1 &&
	bad "an index past its 7 days still checks" || ok "  and it expires after 7 days (the cron refreshes every 6 hours)"
o "NOAUTH 403" && ok "an upload without the upload token is refused (403)" || bad "upload without the token: $(grep NOAUTH "$T/node.out")"
o "GET 200 public, max-age=60, must-revalidate" && ok "the index is served, cached for 60 s" || bad "GET index: $(grep '^GET' "$T/node.out")"
o "INM 304" && ok "  If-None-Match with its ETag answers 304" || bad "If-None-Match: $(grep INM "$T/node.out")"
o "RANGE 206 2345 public, max-age=31536000, immutable" && ok "a chunk is served by range (206), cached for a year" || bad "range: $(grep RANGE "$T/node.out")"
o "MISSING 404" && ok "a missing file is 404" || bad "missing: $(grep MISSING "$T/node.out")"
o "MULTIPART abcdef" && ok "a multipart upload makes one object" || bad "multipart: $(grep MULTIPART "$T/node.out")"
o "DELETE 405" && ok "a DELETE outside _upload/ is refused" || bad "delete: $(grep DELETE "$T/node.out")"

# build/release/publish.sh through the Worker, behind a local server: the repository (kitindex refresh's, serial 2), a
# second time (nothing named by its hash goes up again), and an image of 150 MB (multipart, in 64 MB parts)
node tests/release-worker-server.mjs "$W" "$T/port" > "$T/server.log" 2>&1 &
sp=$!; i=0; while [ ! -s "$T/port" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
U=http://127.0.0.1:$(cat "$T/port"); echo sekrit > "$T/token"
p1=$(sh build/release/publish.sh repo "$T/tcl" "$U" "$T/token" 2>&1)
p2=$(sh build/release/publish.sh repo "$T/tcl" "$U" "$T/token" 2>&1)
curl -fsS "$U/index" -o "$T/got-index" && curl -fsS "$U/index.minisig" -o "$T/got-index.minisig" &&
	cmp -s "$T/got-index" "$T/tcl/index" && $TCLSH $KT/kitindex check -keys "$L" -now @1797100100 "$T/got-index" > /dev/null 2>&1 &&
	ok "publish.sh put the repository up; its index comes back and checks ($p1)" || bad "publish repo: $p1"
case $p2 in *": 0 files up, "*) ok "  a second publish sends nothing named by its hash again ($p2)" ;; *) bad "second publish: $p2" ;; esac
# the first publish asks once about each file it then sends: a 404 is an answer, not an error to retry
nk=$(cd "$T/tcl" && find kits chunks snapshots -type f 2>/dev/null | wc -l)
nh=$(grep -c '^HEAD /\(kits\|chunks\|snapshots\)/' "$T/server.log")
[ "$nk" -gt 0 ] && [ "$nh" = $((nk * 2)) ] && ok "  each file is asked about once per publish ($nk files, $nh HEADs over both)" ||
	bad "HEAD requests: $nh for $nk files over two publishes (expected $((nk * 2)))"
# an index the host has seen past, or another of the same serial, is not put up (a client would refuse it as a replay)
cp -a "$T/tcl" "$T/tcl3"; cp -a "$T/tcl" "$T/tcl3b"
$TCLSH $KT/kitindex refresh -key $F/test-index.key -keys "$L" -now @1797100050 "$T/tcl3" > /dev/null 2>&1
$TCLSH $KT/kitindex refresh -key $F/test-index.key -keys "$L" -now @1797100060 "$T/tcl3b" > /dev/null 2>&1
p4=$(sh build/release/publish.sh repo "$T/tcl3" "$U" "$T/token" 2>&1) && curl -fsS "$U/index" | cmp -s - "$T/tcl3/index" &&
	ok "  a newer index (serial 3) goes up" || bad "serial 3: $p4"
p5=$(sh build/release/publish.sh repo "$T/tcl" "$U" "$T/token" 2>&1) && bad "an older index went up: $p5" ||
	{ case $p5 in *"the host's index is serial 3; this one is 2 (build it with kitindex build -serial 4)"*)
		ok "  an older one (serial 2) is refused, and says the serial to build with" ;; *) bad "older index: $p5" ;; esac; }
p6=$(sh build/release/publish.sh repo "$T/tcl3b" "$U" "$T/token" 2>&1) && bad "another serial 3 went up: $p6" ||
	ok "  so is another index of the same serial"
curl -fsS "$U/index" | cmp -s - "$T/tcl3/index" && ok "  and the host's index is still the newer one" || bad "the host's index changed"
k=$(cd "$T/tcl" && find kits -type f | head -n1)
curl -fsS "$U/$k" -o "$T/got-kit" && cmp -s "$T/got-kit" "$T/tcl/$k" && ok "  and a kit comes back as it went ($k)" || bad "kit $k did not come back"
head -c $((150 * 1024 * 1024)) /dev/urandom > "$T/ribbon-test.img"
p3=$(sh build/release/publish.sh image "$T/ribbon-test.img" "$U" "$T/token" 2>&1)
curl -fsS "$U/images/ribbon-test.img" -o "$T/got.img" && cmp -s "$T/got.img" "$T/ribbon-test.img" &&
	curl -fsS "$U/images/ribbon-test.img.sha256" | grep -q "$(sha256sum "$T/ribbon-test.img" | cut -d' ' -f1)  ribbon-test.img" &&
	ok "an image of 150 MB goes up in parts and comes back whole, with its sha256 ($p3)" || bad "publish image: $p3"
rm -f "$T/ribbon-test.img" "$T/got.img"
kill "$sp" 2>/dev/null; wait "$sp" 2>/dev/null
[ $fails -eq 0 ] && echo "release worker: $n checks passed" || { echo "release worker: $fails FAILED"; exit 1; }
