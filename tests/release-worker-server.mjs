// tests/release-worker-server.mjs WORKER PORTFILE - the ribbon-updates Worker (build/release/worker) behind a local HTTP
// server, over a bucket in memory with what the Worker uses of R2's API, for tests/release-worker.sh: it writes the
// port it listens on to PORTFILE and serves until killed, logging "METHOD URL STATUS" for each request on stdout.
// UPLOAD_TOKEN is "sekrit".
import http from "node:http";
import fs from "node:fs";
const w = (await import(process.argv[2])).default;
const objs = new Map();
const mp = new Map();
let n = 0;
const obj = (key, bytes, meta) => ({
  key, size: bytes.length, etag: `e${++n}`, bytes, httpMetadata: meta?.httpMetadata || {},
  get httpEtag() { return `"${this.etag}"`; },
  writeHttpMetadata(h) { const m = this.httpMetadata; if (m.cacheControl) h.set("cache-control", m.cacheControl); if (m.contentType) h.set("content-type", m.contentType); },
});
const bytesOf = async (body) => body instanceof Uint8Array ? body : new Uint8Array(await new Response(body).arrayBuffer());
const REPO = {
  head: async (k) => objs.get(k) || null,
  get: async (k, o = {}) => {
    const x = objs.get(k); if (!x) return null;
    const rh = o.range?.get?.("range"); const m = rh && rh.match(/^bytes=(\d+)-(\d*)$/);
    let b = x.bytes, range;
    if (m) { const s = +m[1], e = m[2] ? +m[2] : x.size - 1; b = x.bytes.subarray(s, e + 1); range = { offset: s, length: e - s + 1 }; }
    return Object.assign(Object.create(x), { range, body: new Blob([b]).stream(), arrayBuffer: async () => b.slice().buffer });
  },
  put: async (k, body, meta) => { const x = obj(k, await bytesOf(body), meta); objs.set(k, x); return x; },
  delete: async (k) => { for (const x of [].concat(k)) objs.delete(x); },
  list: async ({ prefix = "" } = {}) => ({ objects: [...objs.values()].filter((o) => o.key.startsWith(prefix)), truncated: false }),
  createMultipartUpload: async (k, meta) => { const id = `u${++n}`; mp.set(id, { meta, parts: new Map() }); return { uploadId: id }; },
  resumeMultipartUpload: (k, id) => ({
    uploadPart: async (p, body) => { mp.get(id).parts.set(p, await bytesOf(body)); return { partNumber: p, etag: `p${p}` }; },
    complete: async (list) => { const u = mp.get(id); mp.delete(id); return REPO.put(k, new Uint8Array(Buffer.concat(list.map((p) => u.parts.get(p.partNumber)))), u.meta); },
  }),
};
const env = { REPO, UPLOAD_TOKEN: "sekrit" };
const server = http.createServer(async (req, res) => {
  const chunks = []; for await (const c of req) chunks.push(c);
  const body = ["GET", "HEAD"].includes(req.method) ? undefined : Buffer.concat(chunks);
  const r = await w.fetch(new Request(`http://127.0.0.1${req.url}`, { method: req.method, headers: req.headers, body }), env);
  const h = {}; r.headers.forEach((v, k) => { h[k] = v; });
  console.log(`${req.method} ${req.url} ${r.status}`);
  res.writeHead(r.status, h);
  res.end(req.method === "HEAD" || !r.body ? undefined : Buffer.from(await r.arrayBuffer()));
});
server.listen(0, "127.0.0.1", () => fs.writeFileSync(process.argv[3], String(server.address().port)));
