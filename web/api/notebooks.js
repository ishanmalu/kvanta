// Library index + per-notebook metadata.
//  GET                       → { notebooks: [...] } (index)
//  GET ?id=                  → notebook meta (pages, ocr…)
//  PUT ?id=   body=meta JSON → commit a notebook after its pages are uploaded
//  DELETE ?id=               → remove notebook + its pages
import { send, route, query, readJSON, safeId } from '../lib/http.js';
import { loadJSON, saveJSON, list, remove } from '../lib/storage.js';

const INDEX = 'index.json';

export default route(async (req, res) => {
  const q = query(req);
  if (req.method === 'GET' && !q.id) return send(res, 200, await loadJSON(INDEX, { notebooks: [] }));
  const id = safeId(q.id);

  if (req.method === 'GET') {
    const meta = await loadJSON(`nb/${id}/meta.json`, null);
    return meta ? send(res, 200, meta) : send(res, 404, { error: 'Not found' });
  }

  if (req.method === 'PUT') {
    const meta = await readJSON(req);
    if (meta.id !== id || !Array.isArray(meta.pages)) return send(res, 400, { error: 'Bad notebook' });
    meta.syncedAt = new Date().toISOString();
    await saveJSON(`nb/${id}/meta.json`, meta);
    // drop page images that are no longer referenced
    const keep = new Set(meta.pages.map(p => `nb/${id}/p/${p.id}-${p.hash}.jpg`));
    const existing = await list(`nb/${id}/p/`);
    await remove(existing.filter(p => !keep.has(p)));
    const idx = await loadJSON(INDEX, { notebooks: [] });
    const entry = {
      id, title: meta.title, folder: meta.folder || '', subject: meta.subject, cover: meta.cover, journal: !!meta.journal,
      pinned: !!meta.pinned, updated: meta.updated, pageCount: meta.pages.length,
      thumb: meta.pages[0] ? `${meta.pages[0].id}-${meta.pages[0].hash}` : null,
      search: [meta.title, meta.folder, ...(meta.pages.map(p => p.text || ''))].join(' ').slice(0, 20000),
    };
    idx.notebooks = [entry, ...idx.notebooks.filter(n => n.id !== id)];
    await saveJSON(INDEX, idx);
    return send(res, 200, { ok: true });
  }

  if (req.method === 'DELETE') {
    await remove([...(await list(`nb/${id}/p/`)), `nb/${id}/meta.json`]);
    const idx = await loadJSON(INDEX, { notebooks: [] });
    idx.notebooks = idx.notebooks.filter(n => n.id !== id);
    await saveJSON(INDEX, idx);
    return send(res, 200, { ok: true });
  }
  send(res, 405, { error: 'Method' });
});
