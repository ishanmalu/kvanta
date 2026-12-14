// Files sent from the website to the iPad.
//  GET → { items }   GET ?id= → file   PUT ?name=&type= (body) → add   DELETE ?id= → remove
//  POST ?commit (JSON {name,type,size,path}) → register a file uploaded directly to Blob
import { send, route, query, readBody, readJSON, safeId, uuid } from '../lib/http.js';
import { save, load, loadJSON, saveJSON, remove } from '../lib/storage.js';

const INBOX = 'inbox.json';
const OK = /^(application\/pdf|image\/(png|jpeg|heic|webp|gif))$/;
const clean = n => String(n || 'file').replace(/[^\w.\- ()]/g, '_').slice(0, 120);

export default route(async (req, res) => {
  const q = query(req);
  const box = await loadJSON(INBOX, { items: [] });
  if (req.method === 'GET' && !q.id) return send(res, 200, box);

  if (req.method === 'GET') {
    const it = box.items.find(i => i.id === safeId(q.id));
    const data = it && await load(it.path);
    if (!data) return send(res, 404, { error: 'Not found' });
    return send(res, 200, data, { 'Content-Type': it.type, 'Content-Disposition': `attachment; filename="${it.name}"` });
  }

  if (req.method === 'PUT') {
    const type = String(q.type || ''), name = clean(q.name);
    if (!OK.test(type)) return send(res, 400, { error: 'PDF or image only' });
    const body = await readBody(req);
    const id = uuid();
    const path = `inbox/${id}-${name}`;
    await save(path, body, type);
    box.items.push({ id, name, type, size: body.length, path, added: new Date().toISOString() });
    await saveJSON(INBOX, box);
    return send(res, 200, { ok: true, id });
  }

  if (req.method === 'POST' && 'commit' in q) {
    const { name, type, size, id, path } = await readJSON(req);
    if (!OK.test(type) || !/^inbox\/[\w.\- ()]{1,200}$/.test(String(path))) return send(res, 400, { error: 'Bad file' });
    box.items.push({ id: safeId(id), name: clean(name), type, size, path, added: new Date().toISOString() });
    await saveJSON(INBOX, box);
    return send(res, 200, { ok: true });
  }

  if (req.method === 'DELETE') {
    const id = safeId(q.id);
    const it = box.items.find(i => i.id === id);
    if (it) await remove([it.path]);
    box.items = box.items.filter(i => i.id !== id);
    await saveJSON(INBOX, box);
    return send(res, 200, { ok: true });
  }
  send(res, 405, { error: 'Method' });
});
