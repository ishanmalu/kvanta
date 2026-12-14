import { readJSON, send, route } from '../lib/http.js';
import { checkPassword, sign, sessionCookie } from '../lib/auth.js';
import { loadJSON, saveJSON } from '../lib/storage.js';

// Lockout that survives serverless cold starts: 10 wrong passwords in 15 min → locked for the rest of the window.
const WINDOW = 15 * 60 * 1000, MAX = 10, FAILS = 'auth/fails.json';

export default route(async (req, res) => {
  if (req.method === 'DELETE') return send(res, 200, { ok: true }, { 'Set-Cookie': 'kv=; Path=/; Max-Age=0; HttpOnly; SameSite=Lax' });
  if (req.method !== 'POST') return send(res, 405, { error: 'POST' });
  const { password, app } = await readJSON(req);
  const now = Date.now();
  let f = await loadJSON(FAILS, { n: 0, since: 0 });
  if (now - f.since > WINDOW) f = { n: 0, since: now };
  if (f.n >= MAX) return send(res, 429, { error: 'Too many attempts. Try again in 15 minutes.' });
  if (!checkPassword(password)) {
    f.n += 1;
    await saveJSON(FAILS, f);
    await new Promise(r => setTimeout(r, 800));        // slow down guessing
    return send(res, 401, { error: 'Wrong password' });
  }
  if (f.n) await saveJSON(FAILS, { n: 0, since: now });
  if (app) return send(res, 200, { token: sign('app', 365) });
  send(res, 200, { ok: true }, { 'Set-Cookie': sessionCookie(sign('web', 30), 30) });
}, { auth: false });
