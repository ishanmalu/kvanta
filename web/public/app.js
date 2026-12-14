// Kvanta web: view notes synced from the iPad, manage Focus, send files to the iPad inbox.
const $ = (s, el = document) => el.querySelector(s);
const app = $('#app');
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

const COVERS = {
  ink: ['#121212', '#fff', ''], paper: ['#f7f7f7', '#000', 'grid'], graphite: ['#525252', '#fff', 'lines'],
  quanta: ['#ff6b35', '#fff', 'orbit'], navy: ['#1a294d', '#fff', 'dots'], forest: ['#1f4533', '#fff', 'diag'],
  oxblood: ['#6b1a1f', '#fff', ''], sand: ['#e6d9c2', '#000', 'lines'], sky: ['#9ec7eb', '#000', 'dots'], blueprint: ['#1c4f9e', '#fff', 'grid'],
};
const PAT = (p, c) => ({
  grid: `linear-gradient(${c} 1px, transparent 1px) 0 0/11% 8%, linear-gradient(90deg, ${c} 1px, transparent 1px) 0 0/11% 8%`,
  lines: `linear-gradient(${c} 1px, transparent 1px) 0 0/100% 8%`,
  dots: `radial-gradient(${c} 1.2px, transparent 1.6px) 0 0/11% 8%`,
  diag: `repeating-linear-gradient(-45deg, ${c} 0 1px, transparent 1px 12px)`,
  orbit: `repeating-radial-gradient(circle at 72% 30%, transparent 0 14px, ${c} 14px 15px)`,
}[p] || 'none');
const SUBJECT = { free: '✎', algebra: '√x', calculus: 'ƒ(x)', geometry: '△', linear: '▦', mechanics: '↗', em: 'ϟ', waves: '∿', thermo: '🌡︎', modern: '⚛︎' };

function coverHTML(n) {
  const [bg, fg, pat] = COVERS[n.cover] || COVERS.ink;
  const c = fg === '#fff' ? 'rgba(255,255,255,.14)' : 'rgba(0,0,0,.1)';
  return `<div class="cover" style="background:${PAT(pat, c)}, ${bg}; color:${fg}">
    <div class="s">${esc(n.journal ? '📓' : SUBJECT[n.subject] || '✎')}</div><div class="t">${esc(n.title)}</div></div>`;
}

async function api(path, opts = {}) {
  const r = await fetch(`/api/${path}`, { credentials: 'same-origin', ...opts });
  if (r.status === 401) { state.authed = false; render(); throw new Error('auth'); }
  if (!r.ok) throw new Error((await r.json().catch(() => ({}))).error || r.statusText);
  return r.headers.get('content-type')?.includes('json') ? r.json() : r;
}

function toast(msg) { const t = $('#toast'); t.textContent = msg; t.classList.add('show'); clearTimeout(t._h); t._h = setTimeout(() => t.classList.remove('show'), 2200); }

const state = { authed: null, mode: 'local', notebooks: [], todos: { updated: 0, items: [] }, folder: null, q: '', inbox: [] };

// ---------- views ----------

function loginView() {
  app.innerHTML = `<div class="login"><form id="lf">
    <img src="/icon.png" alt="">
    <div style="font:700 26px var(--serif)">Kvanta</div>
    <div style="color:var(--muted);margin-top:-8px">Your notes, everywhere.</div>
    <input id="pw" type="password" placeholder="Password" autocomplete="current-password" autofocus>
    <button class="btn dark" style="justify-content:center;padding:12px">Log in</button>
    <div class="err" id="err"></div></form></div>`;
  $('#lf').onsubmit = async e => {
    e.preventDefault();
    $('#err').textContent = '';
    const r = await fetch('/api/login', { method: 'POST', body: JSON.stringify({ password: $('#pw').value }) });
    if (r.ok) { const me = await (await fetch('/api/me')).json(); Object.assign(state, { authed: true, mode: me.mode, prefix: me.prefix }); await loadAll(); route(); } else { $('#err').textContent = 'Wrong password'; $('#pw').select(); }
  };
}

function topBar(extra = '') {
  return `<div class="top">
    <a class="brand" href="#/"><img src="/icon.png" alt=""><span>Kvanta</span></a>
    ${extra}<div class="spacer"></div>
    <a class="btn" href="#/send">⇪ <span>Send to iPad</span></a>
    <button class="icon-btn" id="logout" title="Log out">⎋</button></div>`;
}

function greeting() { const h = new Date().getHours(); return h < 5 ? 'Late night' : h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'; }

function homeView() {
  const q = state.q.toLowerCase();
  const folders = [...new Set(state.notebooks.map(n => n.folder).filter(Boolean))].sort();
  const shown = state.notebooks.filter(n => (!state.folder || (state.folder === '★' ? n.pinned : n.folder === state.folder)) && (!q || (n.search || '').toLowerCase().includes(q)))
    .sort((a, b) => (b.pinned - a.pinned) || String(b.updated).localeCompare(String(a.updated)));
  const open = state.todos.items.filter(t => !t.done).length;
  app.innerHTML = topBar(`<label class="search">⌕<input id="q" placeholder="Search notes & handwriting" value="${esc(state.q)}"></label>`) + `
  <div class="wrap">
    ${q ? '' : `<div class="date">${new Date().toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long' })}</div>
    <h1>${greeting()}</h1>
    <div class="focus">
      <div class="focus-head"><span class="dot"></span>Focus<span class="spacer"></span>
        <span style="color:var(--muted);font-weight:400;font-size:14px">${state.todos.items.length ? open + ' left' : ''}</span>
        ${state.todos.items.some(t => t.done) ? '<button class="icon-btn" id="clear" style="font-size:14px;color:var(--muted)">Clear done</button>' : ''}</div>
      ${state.todos.items.map(t => `<div class="todo ${t.done ? 'done' : ''}" data-id="${esc(t.id)}">
        <button class="check" aria-label="Toggle">${t.done ? '<svg width="12" height="12" viewBox="0 0 12 12"><path d="M2 6.5l2.5 2.5L10 3.5" stroke="#fff" stroke-width="2" fill="none" stroke-linecap="round"/></svg>' : ''}</button>
        <span>${esc(t.text)}</span><button class="del" aria-label="Delete">✕</button></div>`).join('')}
      <div class="add-todo">＋<input id="nt" placeholder="${state.todos.items.length ? 'Add a task' : 'What do you want to focus on today?'}"></div>
    </div>`}
    <h2>${q ? 'Results' : 'Library'}</h2>
    ${q ? '' : `<div class="chips"><button class="chip ${!state.folder ? 'on' : ''}" data-f="">All</button><button class="chip ${state.folder === '★' ? 'on' : ''}" data-f="★">📌 Pinned</button>
      ${folders.map(f => `<button class="chip ${state.folder === f ? 'on' : ''}" data-f="${esc(f)}">${esc(f)}</button>`).join('')}</div>`}
    ${shown.length ? `<div class="grid">${shown.map(n => `<a class="card" href="#/nb/${esc(n.id)}">${coverHTML(n)}
      <div class="name">${esc(n.title)}</div>
      ${q && (n.search || '').toLowerCase().includes(q) && !n.title.toLowerCase().includes(q) ? '<div class="hit">Found in handwriting</div>' : `<div class="meta">${esc(n.folder || '')}${n.folder ? ' · ' : ''}${n.pageCount} p</div>`}</a>`).join('')}</div>`
      : `<div class="empty">${q ? `Nothing matches “${esc(state.q)}”` : 'No notebooks yet. In Kvanta on your iPad: Settings → Sync → Log in.'}</div>`}
  </div>`;
  const qi = $('#q');
  qi.oninput = () => { state.q = qi.value; const pos = qi.selectionStart; homeView(); const n = $('#q'); n.focus(); n.setSelectionRange(pos, pos); };
  app.querySelectorAll('.chip').forEach(c => c.onclick = () => { state.folder = c.dataset.f || null; homeView(); });
  app.querySelectorAll('.todo').forEach(row => {
    const id = row.dataset.id;
    row.querySelector('.check').onclick = () => saveTodos(state.todos.items.map(t => t.id === id ? { ...t, done: !t.done } : t));
    row.querySelector('.del').onclick = () => saveTodos(state.todos.items.filter(t => t.id !== id));
  });
  $('#clear') && ($('#clear').onclick = () => saveTodos(state.todos.items.filter(t => !t.done)));
  const nt = $('#nt');
  nt && (nt.onkeydown = e => { if (e.key === 'Enter' && nt.value.trim()) { saveTodos([...state.todos.items, { id: crypto.randomUUID(), text: nt.value.trim(), done: false }]).then(() => $('#nt')?.focus()); } });
  wireTop();
}

async function nbView(id) {
  const n = state.notebooks.find(x => x.id === id);
  app.innerHTML = topBar(`<span style="font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(n?.title || '')}</span>
    <button class="btn" id="print">⎙ PDF</button>`) + `<div class="pages" id="pages"><div class="page skeleton" style="aspect-ratio:.707"></div></div>`;
  wireTop();
  $('#print').onclick = () => window.print();
  let meta;
  try { meta = await api(`notebooks?id=${encodeURIComponent(id)}`); } catch { $('#pages').innerHTML = '<div class="empty">Notebook not found.</div>'; return; }
  $('#pages').innerHTML = meta.pages.map((p, i) => `<div class="page" style="aspect-ratio:${1 / (p.aspect || 1.414)}">
      <img loading="lazy" alt="Page ${i + 1}" src="/api/page?nb=${encodeURIComponent(id)}&page=${encodeURIComponent(p.id)}&hash=${encodeURIComponent(p.hash)}"><div class="n">${i + 1}</div></div>`).join('');
}

function sendView() {
  app.innerHTML = topBar() + `<div class="wrap">
    <h1 style="margin-top:20px">Send to iPad</h1>
    <p style="color:var(--muted);margin-top:-14px">PDFs become new notebooks, images land in your Inbox notebook, the next time Kvanta syncs.</p>
    <label class="drop" id="drop"><input type="file" id="file" accept="application/pdf,image/*" multiple hidden>
      <div style="font-size:34px">⇪</div><div style="font-weight:600;color:var(--fg)">Drop PDFs or images here</div><div>or click to choose</div></label>
    <h2>Waiting for the iPad</h2><div id="inbox"></div></div>`;
  wireTop();
  const drop = $('#drop');
  ['dragenter', 'dragover'].forEach(e => drop.addEventListener(e, ev => { ev.preventDefault(); drop.classList.add('over'); }));
  ['dragleave', 'drop'].forEach(e => drop.addEventListener(e, ev => { ev.preventDefault(); drop.classList.remove('over'); }));
  drop.addEventListener('drop', ev => upload([...ev.dataTransfer.files]));
  $('#file').onchange = e => upload([...e.target.files]);
  renderInbox();
}

async function renderInbox() {
  state.inbox = (await api('inbox')).items;
  const el = $('#inbox'); if (!el) return;
  el.innerHTML = state.inbox.length ? state.inbox.map(i => `<div class="inbox-row"><span style="font-size:20px">${i.type === 'application/pdf' ? '📄' : '🖼'}</span>
    <div style="flex:1;min-width:0"><div style="font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(i.name)}</div>
    <div style="font-size:12px;color:var(--muted)">${(i.size / 1048576).toFixed(1)} MB · ${new Date(i.added).toLocaleString()}</div></div>
    <button class="icon-btn" data-del="${esc(i.id)}" title="Remove">✕</button></div>`).join('') : '<div style="color:var(--muted)">Nothing waiting. Everything has reached the iPad.</div>';
  el.querySelectorAll('[data-del]').forEach(b => b.onclick = async () => { await api(`inbox?id=${b.dataset.del}`, { method: 'DELETE' }); renderInbox(); });
}

async function upload(files) {
  for (const f of files) {
    if (!/^(application\/pdf|image\/)/.test(f.type)) { toast(`${f.name}: PDFs and images only`); continue; }
    toast(`Uploading ${f.name}…`);
    try {
      if (f.size > 4 * 1024 * 1024 && state.mode === 'blob') {
        const { upload: up } = await import('https://cdn.jsdelivr.net/npm/@vercel/blob@2.9.0/dist/client.js/+esm');
        const id = crypto.randomUUID();
        const prefix = state.prefix;
        const name = f.name.replace(/[^\w.\- ()]/g, '_');
        await up(`${prefix}inbox/${id}-${name}`, f, { access: 'private', handleUploadUrl: '/api/upload' });
        await api('inbox?commit', { method: 'POST', body: JSON.stringify({ id, name, type: f.type, size: f.size, path: `inbox/${id}-${name}` }) });
      } else {
        await api(`inbox?name=${encodeURIComponent(f.name)}&type=${encodeURIComponent(f.type)}`, { method: 'PUT', body: f });
      }
      toast(`Sent ${f.name} ✓`);
    } catch (e) { if (e.message !== 'auth') toast(`${f.name}: ${e.message}`); }
  }
  renderInbox();
}

async function saveTodos(items) {
  const next = { updated: Date.now(), items };
  state.todos = next; homeView();
  try { state.todos = await api('todos', { method: 'PUT', body: JSON.stringify(next) }); }
  catch (e) { if (e.message !== 'auth') { state.todos = await api('todos'); toast('Updated from iPad'); } }
  if (location.hash === '' || location.hash === '#/') homeView();
}

function wireTop() {
  const lo = $('#logout'); if (lo) lo.onclick = async () => { await fetch('/api/login', { method: 'DELETE' }); state.authed = false; render(); };
}

// ---------- boot ----------

async function loadAll() {
  const [idx, todos] = await Promise.all([api('notebooks'), api('todos')]);
  state.notebooks = idx.notebooks; state.todos = todos;
}

function route() {
  if (!state.authed) return loginView();
  const h = location.hash.slice(1) || '/';
  if (h.startsWith('/nb/')) return nbView(decodeURIComponent(h.slice(4)));
  if (h === '/send') return sendView();
  homeView();
}
const render = route;

window.addEventListener('hashchange', () => { window.scrollTo(0, 0); route(); });
window.addEventListener('focus', async () => { if (state.authed && (location.hash === '' || location.hash === '#/')) { await loadAll().catch(() => {}); homeView(); } });

(async () => {
  const me = await (await fetch('/api/me')).json();
  state.authed = me.authed; state.mode = me.mode; state.prefix = me.prefix;
  if (state.authed) await loadAll().catch(() => {});
  route();
})();
