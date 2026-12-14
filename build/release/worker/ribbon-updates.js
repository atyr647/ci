// ribbon-updates - Ribbon's kit repository on Cloudflare (docs/UPDATES.md; decision 210).
//
// One Worker, bound to one R2 bucket (REPO), does three things:
//   GET/HEAD /PATH     serves the repository (index, index.minisig, keys, keys.minisig, snapshots/N, kits/..., chunks/...)
//                      and the install images (images/...) from the bucket: ETag and If-None-Match (304), Range, and the
//                      cache rules of docs/UPDATES.md (the index and keys: 60 s; everything named by its hash: a year)
//   cron (every 6 h)   re-signs the index as `kitindex refresh` does (kit/kittrust/kitindex, publish.tcl): serial + 1,
//                      generated now, expires in 7 days, the same kits; and its snapshot (expires in 90 days), so the
//                      index never lapses while nothing new is published. INDEX_KEY (a secret) is the index key's
//                      minisign secret key file, unencrypted (build/release/make-keys.sh)
//   PUT/POST /_upload/ the publisher's uploads (build/release/publish.sh), with "Authorization: Bearer UPLOAD_TOKEN"
//                      (a secret): PUT /_upload/KEY puts one object; POST /_upload/KEY?uploads starts a multipart
//                      upload, PUT /_upload/KEY?uploadId=U&partNumber=N sends a part, POST /_upload/KEY?uploadId=U
//                      (body: [{partNumber, etag}, ...]) completes it; DELETE /_upload/KEY removes an object
// The signing below is minisign's (prehashed Ed25519 over BLAKE2b-512, then the global signature over the signature
// and the trusted comment), checked against minisign and kittrust by tests/release-worker.sh.

const DAY = 86400;
export const INDEX_EXPIRES = 7 * DAY;
export const SNAPSHOT_EXPIRES = 90 * DAY;
const KEEP_SNAPSHOTS = 400; // 100 days of refreshes every 6 hours

// ---- BLAKE2b-512 (RFC 7693) ------------------------------------------------------------------------------------------
const IV = [
  0x6a09e667f3bcc908n, 0xbb67ae8584caa73bn, 0x3c6ef372fe94f82bn, 0xa54ff53a5f1d36f1n,
  0x510e527fade682d1n, 0x9b05688c2b3e6c1fn, 0x1f83d9abfb41bd6bn, 0x5be0cd19137e2179n,
];
const SIGMA = [
  [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15], [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
  [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4], [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
  [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13], [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
  [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11], [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
  [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5], [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
];
const M64 = (1n << 64n) - 1n;
const rotr = (x, n) => ((x >> BigInt(n)) | (x << BigInt(64 - n))) & M64;

export function blake2b512(data) {
  const h = IV.slice();
  h[0] ^= 0x01010000n ^ 64n; // no key, 64-byte digest
  let t = 0n;
  const block = new Uint8Array(128);
  const compress = (last) => {
    const m = new Array(16);
    for (let i = 0; i < 16; i++) {
      let w = 0n;
      for (let b = 7; b >= 0; b--) w = (w << 8n) | BigInt(block[i * 8 + b]);
      m[i] = w;
    }
    const v = h.concat(IV);
    v[12] ^= t & M64; v[13] ^= t >> 64n;
    if (last) v[14] ^= M64;
    const G = (a, b, c, d, x, y) => {
      v[a] = (v[a] + v[b] + x) & M64; v[d] = rotr(v[d] ^ v[a], 32);
      v[c] = (v[c] + v[d]) & M64; v[b] = rotr(v[b] ^ v[c], 24);
      v[a] = (v[a] + v[b] + y) & M64; v[d] = rotr(v[d] ^ v[a], 16);
      v[c] = (v[c] + v[d]) & M64; v[b] = rotr(v[b] ^ v[c], 63);
    };
    for (let r = 0; r < 12; r++) {
      const s = SIGMA[r % 10];
      G(0, 4, 8, 12, m[s[0]], m[s[1]]); G(1, 5, 9, 13, m[s[2]], m[s[3]]);
      G(2, 6, 10, 14, m[s[4]], m[s[5]]); G(3, 7, 11, 15, m[s[6]], m[s[7]]);
      G(0, 5, 10, 15, m[s[8]], m[s[9]]); G(1, 6, 11, 12, m[s[10]], m[s[11]]);
      G(2, 7, 8, 13, m[s[12]], m[s[13]]); G(3, 4, 9, 14, m[s[14]], m[s[15]]);
    }
    for (let i = 0; i < 8; i++) h[i] ^= v[i] ^ v[i + 8];
  };
  let off = 0;
  const n = data.length;
  // every full block but the last is compressed as it fills
  while (n - off > 128) {
    block.set(data.subarray(off, off + 128)); t += 128n; compress(false); off += 128;
  }
  block.fill(0); block.set(data.subarray(off)); t += BigInt(n - off); compress(true);
  const out = new Uint8Array(64);
  for (let i = 0; i < 8; i++) for (let b = 0; b < 8; b++) out[i * 8 + b] = Number((h[i] >> BigInt(8 * b)) & 0xffn);
  return out;
}

// ---- minisign ----------------------------------------------------------------------------------------------------------
const enc = new TextEncoder();
const b64 = (u8) => btoa(String.fromCharCode(...u8));
const unb64 = (s) => Uint8Array.from(atob(s.trim()), (c) => c.charCodeAt(0));
const b64url = (u8) => b64(u8).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const cat = (...a) => { const o = new Uint8Array(a.reduce((n, x) => n + x.length, 0)); let i = 0; for (const x of a) { o.set(x, i); i += x.length; } return o; };

// an unencrypted minisign secret key file: { keynum, sign(bytes) -> 64 bytes }
export async function minisignKey(text) {
  const line = text.split("\n").filter((l) => l && !l.startsWith("untrusted comment:"))[0];
  const k = unb64(line);
  // sig_alg(2) kdf_alg(2) chk_alg(2) salt(32) opslimit(8) memlimit(8) keynum(8) sk(64) checksum(32)
  if (k.length !== 158 || k[0] !== 0x45 || k[1] !== 0x64) throw new Error("not a minisign Ed25519 secret key");
  if (k[2] !== 0 || k[3] !== 0) throw new Error("the index key is encrypted; the Worker needs it unencrypted (minisign -W)");
  const keynum = k.subarray(54, 62), sk = k.subarray(62, 126);
  const jwk = { kty: "OKP", crv: "Ed25519", d: b64url(sk.subarray(0, 32)), x: b64url(sk.subarray(32, 64)) };
  const key = await crypto.subtle.importKey("jwk", jwk, { name: "Ed25519" }, false, ["sign"]);
  return { keynum, sign: async (m) => new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, key, m)) };
}

// minisign -S -s KEY -c "ribbon kit signature" -t COMMENT (kittrust::sign): the .minisig text
export async function minisign(data, key, comment) {
  const sig = await key.sign(blake2b512(data));
  const sigblob = cat(enc.encode("ED"), key.keynum, sig);
  const global = await key.sign(cat(sig, enc.encode(comment)));
  return `untrusted comment: ribbon kit signature\n${b64(sigblob)}\ntrusted comment: ${comment}\n${b64(global)}\n`;
}

// ---- the index -------------------------------------------------------------------------------------------------------
async function sha256hex(u8) {
  return [...new Uint8Array(await crypto.subtle.digest("SHA-256", u8))].map((b) => b.toString(16).padStart(2, "0")).join("");
}

// kittrust's lines: fields joined by tabs, each escaped (Esc: \\ \t \n); the header fields hold no such characters
function parseIndex(text) {
  const lines = text.split("\n");
  if (lines[0] !== "ribbon-kit-repo 1") throw new Error("not a ribbon-kit-repo 1 index");
  const o = { mirrors: [], revoked: [], kits: [] };
  for (const l of lines.slice(1)) {
    if (!l) continue;
    const f = l.split("\t");
    switch (f[0]) {
      case "generated": case "expires": case "serial": case "repository": o[f[0]] = f[1]; break;
      case "keys": o.keys = f[1]; o.keysHash = f[2]; break;
      case "snapshot": o.snapshot = f[1]; break;
      case "mirror": o.mirrors.push(l); break;
      case "revoked": o.revoked.push(l); break;
      case "kit": o.kits.push(l); break;
      default: throw new Error(`unknown index line: ${f[0]}`);
    }
  }
  return o;
}

// publish.tcl's IndexText: the header, the mirrors, the revocations sorted, the kits sorted (byte order of UTF-8)
function indexText(d, snapshot) {
  const out = ["ribbon-kit-repo 1", `generated\t${d.generated}`, `expires\t${d.expires}`, `serial\t${d.serial}`,
    `repository\t${d.repository}`, `keys\t${d.keys}\t${d.keysHash}`];
  if (snapshot) out.push(`snapshot\t${snapshot}`);
  out.push(...d.mirrors, ...d.revoked.slice().sort(byBytes), ...d.kits.slice().sort(byBytes));
  return out.join("\n") + "\n";
}
const byBytes = (a, b) => { const x = enc.encode(a), y = enc.encode(b); for (let i = 0; i < Math.min(x.length, y.length); i++) if (x[i] !== y[i]) return x[i] - y[i]; return x.length - y.length; };

// the refresh: STORE has get(key) -> Uint8Array|null and put(key, bytes, contentType, cacheControl)
export async function refresh(store, indexKeyText, now = Math.floor(Date.now() / 1000)) {
  const prevBytes = await store.get("index");
  const keysBytes = await store.get("keys");
  if (!prevBytes || !keysBytes) throw new Error("the bucket holds no index or keys: publish first (build/release/publish.sh)");
  const prev = parseIndex(new TextDecoder().decode(prevBytes));
  const keysSerial = (new TextDecoder().decode(keysBytes).match(/^serial\t(\d+)$/m) || [])[1];
  if (!keysSerial) throw new Error("the keys file has no serial");
  const key = await minisignKey(indexKeyText);
  const serial = String(BigInt(prev.serial) + 1n);
  const d = { ...prev, generated: String(now), expires: String(now + INDEX_EXPIRES), serial,
    keys: keysSerial, keysHash: await sha256hex(keysBytes) };
  const text = enc.encode(indexText(d, ""));
  const sig = enc.encode(await minisign(text, key, `ribbon-kit-repo ${d.repository} serial ${serial}`));
  const s = { ...d, expires: String(now + SNAPSHOT_EXPIRES) };
  const stext = enc.encode(indexText(s, serial));
  const ssig = enc.encode(await minisign(stext, key, `ribbon-kit-repo ${d.repository} snapshot ${serial}`));
  // as Publish writes them: the snapshot, then the index's signature, then the index
  await store.put(`snapshots/${serial}.minisig`, ssig, "text/plain", CACHE_FOREVER);
  await store.put(`snapshots/${serial}`, stext, "text/plain", CACHE_FOREVER);
  await store.put("index.minisig", sig, "text/plain", CACHE_SHORT);
  await store.put("index", text, "text/plain", CACHE_SHORT);
  return { serial, expires: d.expires };
}

// ---- serving -----------------------------------------------------------------------------------------------------------
export const CACHE_SHORT = "public, max-age=60, must-revalidate";
export const CACHE_FOREVER = "public, max-age=31536000, immutable";
export function cacheFor(key) {
  if (key === "index" || key === "index.minisig" || key === "keys" || key === "keys.minisig") return CACHE_SHORT;
  if (key.startsWith("images/") && !/\.(img|xz|zst|sha256)$/.test(key)) return CACHE_SHORT;
  return CACHE_FOREVER;
}
const typeFor = (key) => key.endsWith(".zst") ? "application/zstd" : key.endsWith(".xz") ? "application/x-xz"
  : key.endsWith(".img") ? "application/octet-stream" : key.startsWith("kits/") || key.startsWith("chunks/") ? "application/octet-stream"
  : "text/plain; charset=utf-8";

async function serve(request, env, key) {
  if (key === "" || key.endsWith("/")) return new Response("Not found\n", { status: 404 });
  const h = request.headers;
  const opts = { onlyIf: h, range: h };
  const obj = request.method === "HEAD" ? await env.REPO.head(key) : await env.REPO.get(key, opts);
  if (!obj) return new Response("Not found\n", { status: 404 });
  const headers = new Headers();
  obj.writeHttpMetadata(headers);
  headers.set("etag", obj.httpEtag);
  headers.set("accept-ranges", "bytes");
  if (!headers.has("cache-control")) headers.set("cache-control", cacheFor(key));
  if (!headers.has("content-type")) headers.set("content-type", typeFor(key));
  const inm = h.get("if-none-match");
  if (inm && (inm === obj.httpEtag || inm === obj.etag)) return new Response(null, { status: 304, headers });
  if (request.method === "HEAD" || !("body" in obj)) {
    headers.set("content-length", String(obj.size));
    return new Response(null, { status: request.method === "HEAD" ? 200 : 412, headers });
  }
  if (obj.range && h.get("range")) {
    const off = obj.range.offset ?? (obj.size - obj.range.suffix);
    const len = obj.range.length ?? (obj.size - off);
    headers.set("content-range", `bytes ${off}-${off + len - 1}/${obj.size}`);
    headers.set("content-length", String(len));
    return new Response(obj.body, { status: 206, headers });
  }
  headers.set("content-length", String(obj.size));
  return new Response(obj.body, { status: 200, headers });
}

async function upload(request, env, key, url) {
  const auth = request.headers.get("authorization") || "";
  if (!env.UPLOAD_TOKEN || auth !== `Bearer ${env.UPLOAD_TOKEN}`) return new Response("Forbidden\n", { status: 403 });
  if (!key || key.includes("..")) return new Response("Bad key\n", { status: 400 });
  const meta = { httpMetadata: { cacheControl: request.headers.get("x-cache-control") || cacheFor(key),
    contentType: request.headers.get("content-type") || typeFor(key) } };
  const id = url.searchParams.get("uploadId");
  if (request.method === "DELETE") { await env.REPO.delete(key); return new Response("deleted\n"); }
  if (request.method === "POST" && url.searchParams.has("uploads")) {
    const mp = await env.REPO.createMultipartUpload(key, meta);
    return Response.json({ uploadId: mp.uploadId });
  }
  if (request.method === "PUT" && id) {
    const part = await env.REPO.resumeMultipartUpload(key, id).uploadPart(Number(url.searchParams.get("partNumber")), request.body);
    return Response.json({ partNumber: part.partNumber, etag: part.etag });
  }
  if (request.method === "POST" && id) {
    const obj = await env.REPO.resumeMultipartUpload(key, id).complete(await request.json());
    return Response.json({ key, size: obj.size, etag: obj.etag });
  }
  if (request.method === "PUT") {
    const obj = await env.REPO.put(key, request.body, meta);
    return Response.json({ key, size: obj.size, etag: obj.etag });
  }
  return new Response("Method not allowed\n", { status: 405 });
}

// the bucket as refresh() wants it
function bucketStore(env) {
  return {
    get: async (k) => { const o = await env.REPO.get(k); return o ? new Uint8Array(await o.arrayBuffer()) : null; },
    put: (k, b, type, cache) => env.REPO.put(k, b, { httpMetadata: { contentType: type, cacheControl: cache } }),
  };
}

async function prune(env, serial) {
  const below = BigInt(serial) - BigInt(KEEP_SNAPSHOTS);
  let cursor;
  do {
    const l = await env.REPO.list({ prefix: "snapshots/", cursor });
    const old = l.objects.map((o) => o.key).filter((k) => { const m = k.match(/^snapshots\/(\d+)(\.minisig)?$/); return m && BigInt(m[1]) < below; });
    if (old.length) await env.REPO.delete(old);
    cursor = l.truncated ? l.cursor : undefined;
  } while (cursor);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = decodeURIComponent(url.pathname.replace(/^\/+/, ""));
    if (path.startsWith("_upload/")) return upload(request, env, path.slice(8), url);
    if (request.method !== "GET" && request.method !== "HEAD") return new Response("Method not allowed\n", { status: 405 });
    return serve(request, env, path);
  },
  async scheduled(event, env, ctx) {
    const r = await refresh(bucketStore(env), env.INDEX_KEY);
    ctx.waitUntil(prune(env, r.serial));
  },
};
