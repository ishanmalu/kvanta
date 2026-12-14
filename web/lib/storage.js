// Storage: Vercel Blob in production, a local .data/ folder in dev.
// The Blob store is PRIVATE (no public URLs). Paths also sit under a secret
// prefix, and files are only ever served through the authenticated API.
import fs from 'node:fs/promises';
import path from 'node:path';

const LOCAL = !process.env.BLOB_READ_WRITE_TOKEN;
const ROOT = path.join(process.cwd(), '.data');
const PREFIX = `kv/${process.env.KVANTA_STORE_PREFIX || 'dev'}`;
let blob = null;
async function B() { return blob ||= await import('@vercel/blob'); }

export const mode = LOCAL ? 'local' : 'blob';
const full = p => `${PREFIX}/${p}`;

export async function save(p, body, contentType = 'application/octet-stream') {
  if (LOCAL) {
    const f = path.join(ROOT, full(p));
    await fs.mkdir(path.dirname(f), { recursive: true });
    await fs.writeFile(f, body);
    return;
  }
  const { put } = await B();
  await put(full(p), body, { access: 'private', contentType, addRandomSuffix: false, allowOverwrite: true, cacheControlMaxAge: 60 });
}

export async function load(p) {
  if (LOCAL) {
    try { return await fs.readFile(path.join(ROOT, full(p))); } catch { return null; }
  }
  const { get } = await B();
  const r = await get(full(p), { access: 'private', useCache: false }).catch(() => null);
  if (!r || r.statusCode !== 200 || !r.stream) return null;
  return Buffer.from(await new Response(r.stream).arrayBuffer());
}

export async function loadJSON(p, fallback) {
  const b = await load(p);
  if (!b) return fallback;
  try { return JSON.parse(b.toString('utf8')); } catch { return fallback; }
}

export const saveJSON = (p, v) => save(p, JSON.stringify(v), 'application/json');

/** Lists files under a prefix (relative paths). */
export async function list(prefix) {
  if (LOCAL) {
    const dir = path.join(ROOT, full(prefix));
    try { return (await fs.readdir(dir)).map(n => `${prefix}${prefix.endsWith('/') ? '' : '/'}${n}`); } catch { return []; }
  }
  const { list: l } = await B();
  const out = [];
  let cursor;
  do {
    const r = await l({ prefix: full(prefix), cursor });
    out.push(...r.blobs.map(b => b.pathname.slice(PREFIX.length + 1)));
    cursor = r.hasMore ? r.cursor : undefined;
  } while (cursor);
  return out;
}

export async function remove(paths) {
  if (!paths.length) return;
  if (LOCAL) { await Promise.all(paths.map(p => fs.rm(path.join(ROOT, full(p)), { force: true, recursive: true }))); return; }
  const { del, head } = await B();
  const urls = (await Promise.all(paths.map(p => head(full(p)).then(h => h.url).catch(() => null)))).filter(Boolean);
  if (urls.length) await del(urls);
}

/** Absolute path used for client-side direct uploads (prod only). */
export const blobPath = p => full(p);
