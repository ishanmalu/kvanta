// Focus to-dos, last-write-wins on the whole list. GET → {updated, items} · PUT same.
import { send, route, readJSON } from '../lib/http.js';
import { loadJSON, saveJSON } from '../lib/storage.js';

export default route(async (req, res) => {
  const cur = await loadJSON('todos.json', { updated: 0, items: [] });
  if (req.method === 'GET') return send(res, 200, cur);
  if (req.method === 'PUT') {
    const next = await readJSON(req);
    if (!Array.isArray(next.items)) return send(res, 400, { error: 'Bad todos' });
    if ((next.updated || 0) < cur.updated) return send(res, 409, cur);   // someone newer won
    const v = { updated: next.updated || Date.now(), items: next.items.slice(0, 200).map(t => ({ id: String(t.id), text: String(t.text).slice(0, 300), done: !!t.done })) };
    await saveJSON('todos.json', v);
    return send(res, 200, v);
  }
  send(res, 405, { error: 'Method' });
});
