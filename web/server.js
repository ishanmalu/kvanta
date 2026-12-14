// Local dev server: static public/ + api/*.js handlers (same shape as Vercel).
import http from 'node:http';
import fs from 'node:fs/promises';
import path from 'node:path';

const PORT = process.env.PORT || 5020;
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.png': 'image/png', '.json': 'application/json', '.webmanifest': 'application/manifest+json' };

http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://x');
  if (url.pathname.startsWith('/api/')) {
    const name = url.pathname.slice(5).replace(/[^a-z]/g, '');
    try { const mod = await import(`./api/${name}.js`); return mod.default(req, res); }
    catch { res.statusCode = 404; return res.end('no api'); }
  }
  let f = path.join('public', url.pathname === '/' ? 'index.html' : url.pathname);
  try { await fs.access(f); } catch { f = f + '.html'; }
  try {
    const data = await fs.readFile(f);
    res.setHeader('Content-Type', types[path.extname(f)] || 'application/octet-stream');
    res.end(data);
  } catch { res.statusCode = 404; res.end('not found'); }
}).listen(PORT, () => console.log(`kvanta web on http://localhost:${PORT}  (dev password: kvanta-dev)`));
