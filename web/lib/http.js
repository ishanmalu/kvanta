import crypto from 'node:crypto';

export async function readBody(req, limit = 4.4 * 1024 * 1024) {
  if (req.body !== undefined && !(req.readable)) {
    return Buffer.isBuffer(req.body) ? req.body : Buffer.from(typeof req.body === 'string' ? req.body : JSON.stringify(req.body));
  }
  const chunks = []; let n = 0;
  for await (const c of req) { n += c.length; if (n > limit) throw Object.assign(new Error('Too large'), { status: 413 }); chunks.push(c); }
  return Buffer.concat(chunks);
}
export async function readJSON(req) { const b = await readBody(req); return b.length ? JSON.parse(b.toString('utf8')) : {}; }

export function send(res, status, data, headers = {}) {
  res.statusCode = status;
  for (const [k, v] of Object.entries(headers)) res.setHeader(k, v);
  if (Buffer.isBuffer(data)) { res.end(data); return; }
  res.setHeader('Content-Type', 'application/json');
  res.setHeader('Cache-Control', 'no-store');
  res.end(JSON.stringify(data));
}

export function query(req) { return Object.fromEntries(new URL(req.url, 'http://x').searchParams); }

/** Wraps a handler: auth check + error → JSON. */
export function route(handler, { auth = true } = {}) {
  return async (req, res) => {
    try {
      if (auth) {
        const { authed } = await import('./auth.js');
        if (!authed(req)) return send(res, 401, { error: 'Not logged in' });
      }
      await handler(req, res);
    } catch (e) {
      send(res, e.status || 500, { error: e.status ? e.message : 'Server error' });
      if (!e.status) console.error(e);
    }
  };
}

export const safeId = s => (typeof s === 'string' && /^[A-Za-z0-9-]{1,64}$/.test(s)) ? s : (() => { throw Object.assign(new Error('Bad id'), { status: 400 }); })();
export const uuid = () => crypto.randomUUID();
