// End-to-end API test against the local server (local storage mode).
import { spawn } from 'node:child_process';
import fs from 'node:fs';
const PORT = 5099, B = `http://localhost:${PORT}`;
fs.rmSync('.data', { recursive: true, force: true });
const srv = spawn('node', ['server.js'], { env: { ...process.env, PORT }, stdio: 'ignore' });
await new Promise(r => setTimeout(r, 600));
let pass = 0, fail = 0;
const ok = (c, m) => { c ? pass++ : (fail++, console.log('FAIL', m)); };
const j = r => r.json();
try {
  ok((await fetch(`${B}/api/notebooks`)).status === 401, 'unauth blocked');
  ok((await fetch(`${B}/api/login`, { method: 'POST', body: JSON.stringify({ password: 'nope' }) })).status === 401, 'wrong password');
  const lr = await fetch(`${B}/api/login`, { method: 'POST', body: JSON.stringify({ password: 'kvanta-dev' }) });
  const cookie = lr.headers.get('set-cookie').split(';')[0];
  ok(cookie.startsWith('kv='), 'web cookie');
  const { token } = await j(await fetch(`${B}/api/login`, { method: 'POST', body: JSON.stringify({ password: 'kvanta-dev', app: true }) }));
  const A = { Authorization: `Bearer ${token}` };
  ok((await j(await fetch(`${B}/api/me`, { headers: { cookie } }))).authed, 'cookie authed');
  ok((await fetch(`${B}/api/notebooks`, { headers: { Authorization: 'Bearer x.y' } })).status === 401, 'forged token');

  const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 0xff, 0xd9]);
  ok((await fetch(`${B}/api/page?nb=nb1&page=p1&hash=h1`, { method: 'PUT', headers: A, body: jpeg })).ok, 'upload page');
  ok((await fetch(`${B}/api/page?nb=nb1&page=p1&hash=h1`, { method: 'PUT', headers: A, body: Buffer.from('nope') })).status === 400, 'non-jpeg rejected');
  ok((await fetch(`${B}/api/page?nb=../x&page=p1&hash=h1`, { method: 'PUT', headers: A, body: jpeg })).status === 400, 'path traversal rejected');
  ok((await fetch(`${B}/api/page?nb=nb1&page=p1&hash=h1&check=1`, { headers: A })).status === 200, 'page exists check');
  ok((await fetch(`${B}/api/page?nb=nb1&page=p2&hash=h1&check=1`, { headers: A })).status === 404, 'missing page check');
  await fetch(`${B}/api/page?nb=nb1&page=p1&hash=old`, { method: 'PUT', headers: A, body: jpeg });
  const meta = { id: 'nb1', title: 'Calculus', folder: 'Maths', cover: 'navy', updated: '2026-12-01T10:00:00Z', pages: [{ id: 'p1', hash: 'h1', aspect: 1.414, text: 'integration by parts' }] };
  ok((await fetch(`${B}/api/notebooks?id=nb1`, { method: 'PUT', headers: A, body: JSON.stringify(meta) })).ok, 'commit');
  const idx = await j(await fetch(`${B}/api/notebooks`, { headers: { cookie } }));
  ok(idx.notebooks.length === 1 && idx.notebooks[0].title === 'Calculus' && idx.notebooks[0].thumb === 'p1-h1', 'index');
  ok(idx.notebooks[0].search.includes('integration'), 'handwriting searchable');
  ok(!fs.existsSync('.data/kv/dev/nb/nb1/p/p1-old.jpg'), 'stale page pruned');
  const img = await fetch(`${B}/api/page?nb=nb1&page=p1&hash=h1`, { headers: { cookie } });
  ok(img.headers.get('content-type') === 'image/jpeg' && Buffer.from(await img.arrayBuffer()).equals(jpeg), 'page served');

  const pdf = Buffer.from('%PDF-1.4 test');
  ok((await fetch(`${B}/api/inbox?name=Lecture 3.pdf&type=application/pdf`, { method: 'PUT', headers: { cookie }, body: pdf })).ok, 'inbox add');
  ok((await fetch(`${B}/api/inbox?name=x.exe&type=application/x-msdownload`, { method: 'PUT', headers: { cookie }, body: pdf })).status === 400, 'inbox rejects exe');
  const box = await j(await fetch(`${B}/api/inbox`, { headers: A }));
  ok(box.items.length === 1 && box.items[0].name === 'Lecture 3.pdf', 'inbox list');
  const f = await fetch(`${B}/api/inbox?id=${box.items[0].id}`, { headers: A });
  ok(Buffer.from(await f.arrayBuffer()).equals(pdf), 'inbox download');
  await fetch(`${B}/api/inbox?id=${box.items[0].id}`, { method: 'DELETE', headers: A });
  ok((await j(await fetch(`${B}/api/inbox`, { headers: A }))).items.length === 0, 'inbox delete');

  const t1 = { updated: 1000, items: [{ id: 'a', text: 'Revise', done: false }] };
  ok((await fetch(`${B}/api/todos`, { method: 'PUT', headers: A, body: JSON.stringify(t1) })).ok, 'todos put');
  ok((await fetch(`${B}/api/todos`, { method: 'PUT', headers: A, body: JSON.stringify({ updated: 500, items: [] }) })).status === 409, 'older todos rejected');
  ok((await j(await fetch(`${B}/api/todos`, { headers: { cookie } }))).items[0].text === 'Revise', 'todos get');

  ok((await fetch(`${B}/api/notebooks?id=nb1`, { method: 'DELETE', headers: A })).ok, 'delete nb');
  ok((await j(await fetch(`${B}/api/notebooks`, { headers: A }))).notebooks.length === 0, 'index empty');
} finally { srv.kill(); }
console.log(`${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
