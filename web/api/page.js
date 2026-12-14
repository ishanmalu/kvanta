// Rendered page images. PUT ?nb&page&hash (image/jpeg body) · GET same → image.
import { send, route, query, readBody, safeId } from '../lib/http.js';
import { save, load, list } from '../lib/storage.js';

export default route(async (req, res) => {
  const q = query(req);
  const nb = safeId(q.nb), page = safeId(q.page), hash = safeId(q.hash);
  const p = `nb/${nb}/p/${page}-${hash}.jpg`;
  if (req.method === 'PUT') {
    const body = await readBody(req);
    if (body[0] !== 0xff || body[1] !== 0xd8) return send(res, 400, { error: 'JPEG only' });
    await save(p, body, 'image/jpeg');
    return send(res, 200, { ok: true });
  }
  if (req.method === 'HEAD' || q.check) {
    const have = (await list(`nb/${nb}/p/`)).includes(p);
    return send(res, have ? 200 : 404, { have });
  }
  const img = await load(p);
  if (!img) return send(res, 404, { error: 'Not found' });
  send(res, 200, img, { 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, max-age=31536000, immutable' });
});
