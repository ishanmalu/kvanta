// One owner. Password checked against KVANTA_PASSWORD_HASH (sha256 hex).
// Sessions are HMAC-signed tokens: cookie for the website, bearer for the app.
import crypto from 'node:crypto';

const SECRET = process.env.SESSION_SECRET || 'dev-only-secret-change-me';
const b64 = b => Buffer.from(b).toString('base64url');

export function sign(kind, days) {
  const body = b64(JSON.stringify({ k: kind, exp: Date.now() + days * 864e5 }));
  const sig = crypto.createHmac('sha256', SECRET).update(body).digest('base64url');
  return `${body}.${sig}`;
}

export function verify(tok) {
  if (!tok || typeof tok !== 'string' || !tok.includes('.')) return false;
  const [body, sig] = tok.split('.');
  const want = crypto.createHmac('sha256', SECRET).update(body).digest('base64url');
  if (sig.length !== want.length || !crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(want))) return false;
  try { return JSON.parse(Buffer.from(body, 'base64url').toString()).exp > Date.now(); } catch { return false; }
}

function cookie(req, name) {
  const m = (req.headers.cookie || '').split(/;\s*/).find(c => c.startsWith(name + '='));
  return m ? decodeURIComponent(m.slice(name.length + 1)) : null;
}

export function authed(req) {
  const h = req.headers.authorization || '';
  if (h.startsWith('Bearer ') && verify(h.slice(7))) return true;
  return verify(cookie(req, 'kv'));
}

const PROD = !!process.env.VERCEL;
if (PROD && (!process.env.SESSION_SECRET || process.env.SESSION_SECRET.length < 32)) throw new Error('SESSION_SECRET missing');

export function checkPassword(pw) {
  // In production there is no fallback: without a hash set, nobody can log in.
  if (PROD && !/^[0-9a-f]{64}$/.test(process.env.KVANTA_PASSWORD_HASH || '')) return false;
  const want = process.env.KVANTA_PASSWORD_HASH || crypto.createHash('sha256').update('kvanta-dev').digest('hex');
  const got = crypto.createHash('sha256').update(String(pw || '')).digest('hex');
  return crypto.timingSafeEqual(Buffer.from(got), Buffer.from(want));
}

export function sessionCookie(tok, maxAgeDays) {
  const secure = process.env.VERCEL ? '; Secure' : '';
  return `kv=${tok}; Path=/; HttpOnly; SameSite=Lax; Max-Age=${Math.round(maxAgeDays * 86400)}${secure}`;
}
