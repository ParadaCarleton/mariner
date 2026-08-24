//! The demo web console: a compact file-manager UI served by the backend at
//! `/`. This is *not* the real frontend (that's the Flutter app in `app/`) —
//! it exists so the backend API can be exercised in a browser with zero build
//! steps (e.g. `cargo run` + open http://localhost:8787).

use std::sync::OnceLock;

use crate::http::Response;

static TOKEN: OnceLock<Option<String>> = OnceLock::new();

pub fn set_token(token: Option<String>) {
    let _ = TOKEN.set(token);
}

fn embedded_token() -> String {
    match TOKEN.get() {
        Some(Some(t)) => format!("window.__MARINER_TOKEN__ = {};", json_quote(t)),
        _ => "window.__MARINER_TOKEN__ = '';".to_string(),
    }
}

fn json_quote(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

pub fn console_page() -> Response {
    let mut html = String::from(r##"<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Mariner backend console</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
  :root { color-scheme: light dark; }
  * { box-sizing: border-box; }
  body { margin: 0; font: 14px/1.45 system-ui, "Segoe UI", sans-serif;
         background: #f6f5f4; color: #2e3436; }
  @media (prefers-color-scheme: dark) {
    body { background: #242424; color: #ededed; }
    .bar, .side, .card, .modal, .toast { background: #353535; }
    .entry:hover { background: #3d3d3d; }
    .entry.sel { background: #1c71d8 !important; color: #fff; }
    table th { color: #9a9996; }
    input, select { background: #454545; color: #ededed; border-color: #555; }
  }
  body { display: flex; height: 100vh; overflow: hidden; }
  .side { width: 210px; background: #e9e8e6; padding: 8px; overflow-y: auto; flex: none; }
  .side button { display: flex; gap: 8px; align-items: center; width: 100%; text-align: left;
    padding: 6px 8px; margin: 1px 0; border: 0; border-radius: 6px; background: transparent;
    font: inherit; color: inherit; cursor: pointer; }
  .side button:hover { background: rgba(0,0,0,.07); }
  .side button.active { background: #1c71d8; color: #fff; }
  .side .cap { font-size: 11px; text-transform: uppercase; letter-spacing: .06em;
    color: #777; margin: 10px 4px 4px; }
  .main { flex: 1; display: flex; flex-direction: column; min-width: 0; }
  .bar { display: flex; gap: 6px; align-items: center; padding: 6px 10px;
    background: #fff; border-bottom: 1px solid rgba(0,0,0,.12); flex-wrap: wrap; }
  .bar .crumb { display: flex; align-items: center; min-width: 0; flex: 1; }
  .bar .crumb span { padding: 4px 8px; border-radius: 6px; cursor: pointer; white-space: nowrap; }
  .bar .crumb span:hover { background: rgba(0,0,0,.08); }
  .bar .crumb .cur { font-weight: 600; }
  .bar button { border: 0; background: transparent; border-radius: 6px; cursor: pointer;
    font: inherit; padding: 5px 9px; color: inherit; }
  .bar button:hover { background: rgba(0,0,0,.08); }
  .bar button:disabled { opacity: .35; cursor: default; }
  .bar input[type=text] { padding: 5px 9px; border: 1px solid rgba(0,0,0,.2);
    border-radius: 6px; font: inherit; width: 220px; }
  .wrap { flex: 1; overflow: auto; padding: 10px; }
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(96px, 1fr)); gap: 4px; }
  .tile { display: flex; flex-direction: column; align-items: center; gap: 4px; padding: 8px 4px;
    border-radius: 8px; cursor: default; text-align: center; }
  .tile:hover { background: rgba(0,0,0,.06); }
  .tile.sel { background: #1c71d8 !important; color: #fff; }
  .tile .ic { font-size: 34px; line-height: 1; }
  .tile .nm { font-size: 12px; word-break: break-all; max-width: 100%;
    display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
  table { width: 100%; border-collapse: collapse; }
  th { text-align: left; font-size: 11px; color: #777; padding: 4px 10px; cursor: pointer;
    border-bottom: 1px solid rgba(0,0,0,.15); position: sticky; top: 0; background: inherit; }
  td { padding: 4px 10px; border-bottom: 1px solid rgba(0,0,0,.06); }
  tr:hover { background: rgba(0,0,0,.05); }
  tr.sel { background: #1c71d8 !important; color: #fff; }
  .ic { width: 26px; text-align: center; }
  .empty { padding: 40px; text-align: center; color: #888; }
  .toast { position: fixed; bottom: 14px; left: 50%; transform: translateX(-50%);
    background: #fff; border: 1px solid rgba(0,0,0,.2); border-radius: 8px; padding: 8px 14px;
    box-shadow: 0 4px 14px rgba(0,0,0,.18); z-index: 50; max-width: 80vw; }
  .modal { position: fixed; inset: 0; background: rgba(0,0,0,.4); display: flex;
    align-items: center; justify-content: center; z-index: 60; }
  .card { background: #fff; border-radius: 10px; padding: 16px; min-width: 380px; max-width: 90vw;
    max-height: 80vh; overflow: auto; box-shadow: 0 8px 30px rgba(0,0,0,.3); }
  .card h3 { margin: 0 0 10px; }
  .card .row { display: flex; gap: 8px; align-items: center; margin: 8px 0; }
  .card input[type=text] { flex: 1; padding: 6px 8px; border: 1px solid rgba(0,0,0,.25);
    border-radius: 6px; font: inherit; }
  .btn { border: 0; border-radius: 6px; padding: 6px 12px; font: inherit; cursor: pointer;
    background: rgba(0,0,0,.08); color: inherit; }
  .btn.primary { background: #1c71d8; color: #fff; }
  .btn.danger { background: #c01c28; color: #fff; }
  .ops { position: fixed; bottom: 0; right: 0; width: 360px; max-height: 220px; overflow: auto;
    background: rgba(0,0,0,.75); color: #fff; border-radius: 10px 0 0 0; z-index: 40; padding: 8px 12px; }
  .ops .op { padding: 4px 0; border-bottom: 1px solid rgba(255,255,255,.12); font-size: 12.5px; }
  .ops progress { width: 100%; }
  .ops .op .lbl { display: flex; justify-content: space-between; }
  pre.out { background: #101010; color: #d0d0d0; padding: 10px; border-radius: 8px;
    overflow: auto; max-height: 300px; font-size: 12px; }
  .badge { display: inline-block; background: rgba(0,0,0,.12); border-radius: 10px;
    padding: 1px 8px; font-size: 11px; margin-left: 6px; }
  @media (max-width: 720px) { .side { display: none; } }
</style>
</head>
<body>
<aside class="side" id="side"></aside>
<div class="main">
  <div class="bar">
    <button id="back" title="Back (Alt+Left)">←</button>
    <button id="fwd" title="Forward (Alt+Right)">→</button>
    <button id="up" title="Up">↑</button>
    <button id="home" title="Home">⌂</button>
    <div class="crumb" id="crumbs"></div>
    <input type="text" id="q" placeholder="Search this folder…" title="Ctrl+F">
    <button id="run" title="Run a shell command here">❯_</button>
    <button id="du" title="Analyze disk usage">◧</button>
    <button id="view" title="Toggle grid/list">▦</button>
    <button id="hidden" title="Show hidden files">.</button>
    <button id="refresh" title="Refresh (F5)">⟳</button>
  </div>
  <div class="wrap" id="wrap"></div>
</div>
<div id="toasts"></div>
<div class="ops" id="ops" style="display:none"></div>
<div id="modal"></div>
<script>
"use strict";
const TOKEN = window.__MARINER_TOKEN__ || new URLSearchParams(location.search).get('token') || '';

const $ = (id) => document.getElementById(id);
const T = (msg) => { const d = document.createElement('div'); d.className = 'toast';
  d.textContent = msg; $('toasts').appendChild(d); setTimeout(() => d.remove(), 3500); };
const esc = (s) => s.replace(/[&<>"']/g, (c) =>
  ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));

async function api(method, path, body) {
  const url = path + (path.includes('?') ? '&' : '?') + (TOKEN ? 'token=' + TOKEN : '');
  const r = await fetch(url, { method,
    headers: body ? { 'Content-Type': 'application/json' } : {},
    body: body ? JSON.stringify(body) : undefined });
  const ct = r.headers.get('content-type') || '';
  if (ct.includes('application/json')) {
    const j = await r.json();
    if (!r.ok) throw new Error(j.error || ('HTTP ' + r.status));
    return j;
  }
  if (!r.ok) throw new Error('HTTP ' + r.status);
  return r;
}

// ---- state ----
const state = {
  path: '/', history: [], fwd: [], entries: [], sel: new Set(),
  grid: true, hidden: false, sort: 'name', asc: true,
  searching: false, searchRoot: '/', places: [],
  trash: null, du: null,
};

// ---- sidebar ----
async function loadPlaces() {
  try {
    const j = await api('GET', '/api/places');
    state.places = j.places || [];
    renderSide();
  } catch (e) { T('places: ' + e.message); }
}
function renderSide() {
  const side = $('side');
  side.innerHTML = '';
  const mk = (p) => {
    const b = document.createElement('button');
    b.dataset.path = p.path;
    b.innerHTML = '<span>' + iconFor({ isDir: true, name: p.name, mime: '' }, p.icon) + '</span><span>' +
      esc(p.name) + (p.trashCount != null ? '<span class="badge">' + p.trashCount + '</span>' : '') + '</span>';
    b.onclick = () => { go(p.path); };
    if (p.path === state.path) b.classList.add('active');
    return b;
  };
  const places = state.places.filter((p) => p.kind === 'place');
  const mounts = state.places.filter((p) => p.kind === 'mount');
  const cap = (t) => { const c = document.createElement('div'); c.className = 'cap'; c.textContent = t; side.appendChild(c); };
  if (places.length) { cap('Places'); places.forEach((p) => side.appendChild(mk(p))); }
  if (mounts.length) { cap('Devices'); mounts.forEach((p) => side.appendChild(mk(p))); }
}

// ---- navigation ----
async function go(path, { push = true } = {}) {
  if (push) { state.history.push(state.path); state.fwd = []; }
  state.path = path; state.searching = false; state.du = null;
  renderCrumbs(); renderSide();
  await load(path);
}
async function load(path) {
  try {
    const j = await api('GET', '/api/list?path=' + encodeURIComponent(path) +
      '&hidden=' + (state.hidden ? 1 : 0) + '&sort=' + state.sort + '&asc=' + (state.asc ? 1 : 0));
    state.entries = j.entries || [];
    $('wrap').dataset.free = j.freeBytes;
    render();
  } catch (e) { T(e.message); state.entries = []; render(); }
}
function renderCrumbs() {
  const c = $('crumbs'); c.innerHTML = '';
  const parts = state.path.split('/').filter(Boolean);
  let acc = state.path.startsWith('/') ? '/' : '';
  const seg = (label, p) => {
    const s = document.createElement('span');
    s.textContent = label;
    s.className = p === state.path ? 'cur' : '';
    s.onclick = () => go(p);
    c.appendChild(s);
  };
  seg('⌂', '/');
  parts.forEach((p, i) => {
    acc += (acc === '/' ? '' : '/') + p;
    if (i < parts.length - 1) seg(p, acc);
    else seg(p, acc);
  });
}

// ---- rendering ----
const ICONS = {
  folder: '📁', image: '🖼️', video: '🎬', audio: '🎵', archive: '🗜️', text: '📄',
  code: '⌨️', pdf: '📕', app: '⚙️', link: '🔗', trash: '🗑️', generic: '📄', home: '🏠',
  computer: '💻', hard_drive: '💽', delete: '🗑️',
};
function iconFor(e, hint) {
  if (hint && ICONS[hint]) return ICONS[hint];
  if (e.isDir) return ICONS.folder;
  const m = e.mime || '';
  if (m.startsWith('image/')) return ICONS.image;
  if (m.startsWith('video/')) return ICONS.video;
  if (m.startsWith('audio/')) return ICONS.audio;
  if (m.includes('zip') || m.includes('tar') || m.includes('gzip') || m.includes('compressed')
      || m.includes('rar') || m.includes('7z')) return ICONS.archive;
  if (m === 'application/pdf') return ICONS.pdf;
  if (m.startsWith('text/') || m.includes('json') || m.includes('xml') || m.includes('javascript')) return ICONS.text;
  if (m.includes('shellscript') || m.includes('x-desktop')) return ICONS.app;
  if (e.isSymlink) return ICONS.link;
  return ICONS.generic;
}
function fmtSize(n) {
  if (n == null) return '';
  if (n < 1024) return n + ' B';
  const u = ['KB', 'MB', 'GB', 'TB'];
  let v = n / 1024, i = 0;
  while (v >= 1024 && i < u.length - 1) { v /= 1024; i++; }
  return v.toFixed(v >= 100 ? 0 : 1) + ' ' + u[i];
}
function fmtDate(t) {
  if (!t) return '';
  const d = new Date(t * 1000);
  return d.toLocaleDateString(undefined, { year: 'numeric', month: 'short', day: 'numeric' }) + ' ' +
    d.toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' });
}

function render() {
  const wrap = $('wrap');
  if (state.du) { renderDu(wrap); return; }
  if (state.searching) { renderSearch(wrap); return; }
  $('q').value = state.searchQuery || '';
  if (!state.entries.length) {
    wrap.innerHTML = '<div class="empty">This folder is empty</div>';
    return;
  }
  const sorted = [...state.entries].sort((a, b) => {
    if (a.isDir !== b.isDir) return a.isDir ? -1 : 1;
    let cmp = 0;
    if (state.sort === 'size') cmp = a.size - b.size;
    else if (state.sort === 'modified') cmp = a.mtime - b.mtime;
    else if (state.sort === 'type') cmp = (a.mime || '').localeCompare(b.mime || '') || a.name.localeCompare(b.name);
    else cmp = a.name.localeCompare(b.name, undefined, { sensitivity: 'base' });
    return state.asc ? cmp : -cmp;
  });
  if (state.grid) {
    const g = document.createElement('div'); g.className = 'grid';
    sorted.forEach((e) => {
      const t = document.createElement('div'); t.className = 'tile';
      t.dataset.path = e.path;
      t.innerHTML = '<div class="ic">' + iconFor(e) + '</div><div class="nm">' + esc(e.name) + '</div>';
      t.onclick = (ev) => select(ev, e, t);
      t.ondblclick = () => openEntry(e);
      t.oncontextmenu = (ev) => { ev.preventDefault(); select(ev, e, t, true); ctxMenu(ev, e); };
      g.appendChild(t);
    });
    wrap.innerHTML = ''; wrap.appendChild(g);
  } else {
    const table = document.createElement('table');
    const th = (label, key) => {
      const c = document.createElement('th');
      c.textContent = label + (state.sort === key ? (state.asc ? ' ↑' : ' ↓') : '');
      c.onclick = () => { if (state.sort === key) state.asc = !state.asc; else { state.sort = key; state.asc = true; } load(state.path); };
      return c;
    };
    const tr = document.createElement('tr');
    tr.appendChild(th('Name', 'name')); tr.appendChild(th('Size', 'size'));
    tr.appendChild(th('Modified', 'modified')); tr.appendChild(th('Type', 'type'));
    table.appendChild(tr);
    sorted.forEach((e) => {
      const r = document.createElement('tr');
      r.dataset.path = e.path;
      r.innerHTML = '<td class="ic">' + iconFor(e) + '</td><td>' + esc(e.name) +
        '</td><td>' + (e.isDir ? '—' : fmtSize(e.size)) + '</td><td>' + fmtDate(e.mtime) +
        '</td><td>' + esc((e.mime || '').replace('inode/directory', 'Folder').split('/')[1] || '') + '</td>';
      r.onclick = (ev) => select(ev, e, r);
      r.ondblclick = () => openEntry(e);
      r.oncontextmenu = (ev) => { ev.preventDefault(); select(ev, e, r, true); ctxMenu(ev, e); };
      table.appendChild(r);
    });
    wrap.innerHTML = ''; wrap.appendChild(table);
  }
  updateNav();
}

function select(ev, e, el, force) {
  if (ev.ctrlKey || ev.metaKey) {
    if (state.sel.has(e.path)) state.sel.delete(e.path); else state.sel.add(e.path);
  } else if (ev.shiftKey && state.lastSel) {
    const list = [...state.entries];
    const a = list.findIndex((x) => x.path === state.lastSel);
    const b = list.findIndex((x) => x.path === e.path);
    state.sel.clear();
    for (let i = Math.min(a, b); i <= Math.max(a, b); i++) state.sel.add(list[i].path);
  } else {
    state.sel = new Set([e.path]);
  }
  state.lastSel = e.path;
  if (force) state.sel = new Set([e.path]);
  applySel();
}
function applySel() {
  document.querySelectorAll('.tile, tr').forEach((el) => {
    const p = el.dataset.path;
    el.classList.toggle('sel', p && state.sel.has(p));
  });
}
function openEntry(e) {
  if (e.isDir) { go(e.path); return; }
  preview(e);
}

// ---- preview ----
async function preview(e) {
  const card = document.createElement('div'); card.className = 'card';
  const close = () => { $('modal').innerHTML = ''; };
  card.innerHTML = '<h3>' + esc(e.name) + '</h3><div id="pvbody">Loading…</div>' +
    '<div class="row"><button class="btn" id="pvclose">Close</button></div>';
  $('modal').innerHTML = ''; $('modal').appendChild(card);
  $('pvclose').onclick = close;
  const body = $('pvbody');
  const m = e.mime || '';
  if (m.startsWith('image/')) {
    const img = document.createElement('img');
    img.style.maxWidth = '70vw'; img.style.maxHeight = '60vh';
    img.src = '/api/file?path=' + encodeURIComponent(e.path) + (TOKEN ? '&token=' + TOKEN : '');
    body.innerHTML = ''; body.appendChild(img);
  } else if (m.startsWith('text/') || m.includes('json') || m.includes('xml') || m.includes('javascript') || m.includes('shellscript')) {
    try {
      const j = await api('GET', '/api/read?path=' + encodeURIComponent(e.path) + '&max=100000');
      const pre = document.createElement('pre'); pre.className = 'out';
      pre.textContent = j.text + (j.truncated ? '\n… (truncated)' : '');
      body.innerHTML = ''; body.appendChild(pre);
    } catch (err) { body.textContent = 'Cannot preview: ' + err.message; }
  } else {
    body.innerHTML = '<p>Type: ' + esc(m) + '</p><p>Size: ' + fmtSize(e.size) + '</p>' +
      '<p>Modified: ' + fmtDate(e.mtime) + '</p><p>Mode: ' + esc(e.mode || '') + '</p>';
  }
}

// ---- search ----
let searchTimer = null;
$('q').addEventListener('input', () => {
  clearTimeout(searchTimer);
  const q = $('q').value;
  state.searchQuery = q;
  if (!q) { state.searching = false; load(state.path); return; }
  searchTimer = setTimeout(() => doSearch(q), 250);
});
async function doSearch(q) {
  state.searching = true; state.searchRoot = state.path;
  try {
    const j = await api('GET', '/api/search?path=' + encodeURIComponent(state.path) +
      '&q=' + encodeURIComponent(q) + '&limit=400&contents=1');
    state.searchResults = j.matches || [];
    render();
  } catch (e) { T('search: ' + e.message); state.searching = false; }
}
function renderSearch(wrap) {
  const q = state.searchQuery || '';
  if (!state.searchResults || !state.searchResults.length) {
    wrap.innerHTML = '<div class="empty">No matches for “' + esc(q) + '” in ' + esc(state.searchRoot) + '</div>';
    return;
  }
  const table = document.createElement('table');
  const tr = document.createElement('tr');
  ['Name', 'Location', 'Match', 'Snippet'].forEach((t) => {
    const th = document.createElement('th'); th.textContent = t; tr.appendChild(th);
  });
  table.appendChild(tr);
  state.searchResults.forEach((m) => {
    const r = document.createElement('tr');
    const loc = m.path.slice(0, m.path.lastIndexOf('/'));
    r.innerHTML = '<td class="ic">' + iconFor(m) + '</td><td>' + esc(m.name) + '</td><td>' +
      esc(loc) + '</td><td>' + (m.kind === 'contents' ? 'contents' : 'name') + '</td><td style="color:#888;font-size:12px">' +
      esc((m.snippet || '').slice(0, 120)) + '</td>';
    r.style.cursor = 'pointer';
    r.ondblclick = () => { if (m.isDir) go(m.path); else preview(m); };
    table.appendChild(r);
  });
  wrap.innerHTML = ''; wrap.appendChild(table);
}

// ---- context menu ----
function ctxMenu(ev, e) {
  const m = document.createElement('div');
  m.style.cssText = 'position:fixed;z-index:70;background:#fff;border:1px solid rgba(0,0,0,.2);border-radius:8px;padding:4px;box-shadow:0 4px 16px rgba(0,0,0,.2);min-width:170px';
  const item = (label, fn) => {
    const b = document.createElement('button');
    b.textContent = label;
    b.style.cssText = 'display:block;width:100%;text-align:left;padding:6px 10px;border:0;background:none;font:inherit;border-radius:6px;cursor:pointer';
    b.onmouseenter = () => b.style.background = 'rgba(0,0,0,.08)';
    b.onmouseleave = () => b.style.background = 'none';
    b.onclick = () => { m.remove(); fn(); };
    m.appendChild(b);
  };
  item('Open', () => openEntry(e));
  item('Preview', () => preview(e));
  if (!e.isDir) item('Rename…', () => renameDialog(e));
  item('Delete', () => deleteSel([e]));
  item('Copy here', () => copyDialog([e]));
  item('Move to…', () => moveDialog([e]));
  item('New folder here', () => mkdirDialog(e.path));
  document.body.appendChild(m);
  m.style.left = Math.min(ev.clientX, innerWidth - 190) + 'px';
  m.style.top = Math.min(ev.clientY, innerHeight - 220) + 'px';
  setTimeout(() => document.addEventListener('mousedown', function h(ev2) {
    if (!m.contains(ev2.target)) { m.remove(); document.removeEventListener('mousedown', h); }
  }), 0);
}

// ---- dialogs ----
function modal(card) { $('modal').innerHTML = ''; $('modal').appendChild(card); }
function fieldCard(title, label, value, onOk) {
  const card = document.createElement('div'); card.className = 'card';
  card.innerHTML = '<h3>' + esc(title) + '</h3><div class="row"><input type="text" id="fld" value="' + esc(value) + '"></div>' +
    '<div class="row"><button class="btn" id="ok">OK</button><button class="btn" id="cn">Cancel</button></div>';
  modal(card);
  $('ok').onclick = () => { const v = $('fld').value; $('modal').innerHTML = ''; onOk(v); };
  $('cn').onclick = () => { $('modal').innerHTML = ''; };
  $('fld').focus(); $('fld').select();
}
function renameDialog(e) {
  const parent = e.path.slice(0, e.path.lastIndexOf('/')) || '/';
  fieldCard('Rename', 'New name', e.name, async (v) => {
    if (!v || v === e.name) return;
    const to = parent + (parent === '/' ? '' : '/') + v;
    try { await api('POST', '/api/rename', { from: e.path, to }); T('Renamed'); load(state.path); }
    catch (err) { T(err.message); }
  });
}
function mkdirDialog(at) {
  fieldCard('New folder', 'Name', 'New Folder', async (v) => {
    if (!v) return;
    const p = (at || state.path) + '/' + v;
    try { await api('POST', '/api/mkdir', { path: p }); load(state.path); } catch (err) { T(err.message); }
  });
}
function deleteSel(items) {
  const list = items || [...state.entries].filter((e) => state.sel.has(e.path));
  if (!list.length) return;
  const card = document.createElement('div'); card.className = 'card';
  card.innerHTML = '<h3>Move to trash?</h3><p>' + list.length + ' item(s): ' + esc(list.slice(0, 3).map((e) => e.name).join(', ')) + (list.length > 3 ? '…' : '') + '</p>' +
    '<div class="row"><button class="btn primary" id="yes">Move to Trash</button>' +
    '<button class="btn danger" id="no">Delete Forever</button><button class="btn" id="cn">Cancel</button></div>';
  modal(card);
  const doIt = async (trash) => {
    $('modal').innerHTML = '';
    try {
      await api('POST', '/api/delete', { paths: list.map((e) => e.path), trash });
      T(trash ? 'Moved to trash' : 'Deleted');
      load(state.path);
    } catch (err) { T(err.message); }
  };
  $('yes').onclick = () => doIt(true);
  $('no').onclick = () => doIt(false);
  $('cn').onclick = () => { $('modal').innerHTML = ''; };
}
function copyDialog(items) {
  const list = items || [...state.entries].filter((e) => state.sel.has(e.path));
  if (!list.length) return;
  fieldCard('Copy ' + list.length + ' item(s)', 'Destination folder', state.path, async (v) => {
    try { await api('POST', '/api/copy', { sources: list.map((e) => e.path), dest: v, conflict: 'ask' }); T('Copy started'); }
    catch (err) { T(err.message); }
  });
}
function moveDialog(items) {
  const list = items || [...state.entries].filter((e) => state.sel.has(e.path));
  if (!list.length) return;
  fieldCard('Move ' + list.length + ' item(s)', 'Destination folder', state.path, async (v) => {
    try { await api('POST', '/api/move', { sources: list.map((e) => e.path), dest: v, conflict: 'ask' }); T('Move started'); }
    catch (err) { T(err.message); }
  });
}

// ---- toolbar ----
$('back').onclick = () => { if (state.history.length) { state.fwd.push(state.path); go(state.history.pop(), { push: false }); } };
$('fwd').onclick = () => { if (state.fwd.length) { state.history.push(state.path); go(state.fwd.pop(), { push: false }); } };
$('up').onclick = () => {
  const p = state.path.replace(/\/+$/, '');
  const parent = p.includes('/') ? p.slice(0, p.lastIndexOf('/')) : '/';
  if (parent !== p) go(parent || '/');
};
$('home').onclick = () => go('/');
$('refresh').onclick = () => { if (state.searching) doSearch(state.searchQuery || ''); else load(state.path); };
$('view').onclick = () => { state.grid = !state.grid; render(); };
$('hidden').onclick = () => { state.hidden = !state.hidden; load(state.path); };
$('run').onclick = runDialog;
$('du').onclick = async () => {
  try {
    const j = await api('GET', '/api/du?path=' + encodeURIComponent(state.path));
    state.du = j; render();
  } catch (e) { T(e.message); }
};
function updateNav() {
  $('back').disabled = !state.history.length;
  $('fwd').disabled = !state.fwd.length;
}

// ---- disk usage ----
function renderDu(wrap) {
  const d = state.du;
  wrap.innerHTML = '<div class="empty" style="cursor:pointer" onclick="state.du=null;render()">' +
    '◧ Disk usage of <b>' + esc(d.path) + '</b> — ' + fmtSize(d.total) + ' in ' + d.items + ' items (click to close)</div>';
  const top = (d.tree.children || []).slice(0, 40);
  const max = Math.max(1, ...top.map((c) => c.size));
  const table = document.createElement('table');
  const tr = document.createElement('tr');
  ['Name', 'Size', 'Share', 'Usage'].forEach((t) => { const th = document.createElement('th'); th.textContent = t; tr.appendChild(th); });
  table.appendChild(tr);
  top.forEach((c) => {
    const r = document.createElement('tr');
    const pct = (c.size / d.total * 100).toFixed(1);
    r.innerHTML = '<td>' + esc(c.name) + '</td><td>' + fmtSize(c.size) + '</td><td>' + pct + '%</td>' +
      '<td><div style="width:180px;height:10px;background:rgba(0,0,0,.1);border-radius:5px;overflow:hidden">' +
      '<div style="width:' + (c.size / max * 100) + '%;height:100%;background:#1c71d8"></div></div></td>';
    r.style.cursor = 'pointer';
    r.ondblclick = () => { if (c.isDir && c.path !== d.path) go(c.path); };
    table.appendChild(r);
  });
  wrap.appendChild(table);
}

// ---- command runner ----
function runDialog() {
  const card = document.createElement('div'); card.className = 'card';
  card.innerHTML = '<h3>Run command in ' + esc(state.path) + '</h3>' +
    '<div class="row"><input type="text" id="cmd" placeholder="e.g. ls -la; git status" style="font-family:monospace"></div>' +
    '<pre class="out" id="cmdout"></pre>' +
    '<div class="row"><button class="btn primary" id="runok">Run</button><button class="btn" id="runcn">Close</button></div>';
  modal(card);
  const out = $('cmdout');
  const runIt = () => {
    const cmd = $('cmd').value;
    if (!cmd) return;
    out.textContent = '';
    fetch('/api/command?token=' + TOKEN, { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cwd: state.path, command: cmd }) })
      .then((r) => {
        const reader = r.body.getReader();
        const dec = new TextDecoder();
        const pump = () => reader.read().then(({ done, value }) => {
          if (done) { load(state.path); return; }
          out.textContent += dec.decode(value);
          out.scrollTop = out.scrollHeight;
          pump();
        });
        pump();
      })
      .catch((e) => { out.textContent = 'error: ' + e.message; });
  };
  $('runok').onclick = runIt;
  $('runcn').onclick = () => { $('modal').innerHTML = ''; };
  $('cmd').addEventListener('keydown', (ev) => { if (ev.key === 'Enter') runIt(); });
  $('cmd').focus();
}

// ---- operations poller ----
const opById = new Map();
async function pollOps() {
  try {
    const j = await api('GET', '/api/ops');
    const alive = new Set();
    (j.ops || []).forEach((op) => {
      alive.add(op.id);
      const prev = opById.get(op.id);
      if (prev && prev.status === 'conflict' && op.status !== 'conflict') {
        // resolved: refresh views
        load(state.path);
      }
      opById.set(op.id, op);
      if (op.status === 'conflict' && (!prev || prev.status !== 'conflict')) {
        conflictDialog(op);
      }
      if (op.status === 'done' && (!prev || prev.status !== 'done')) {
        T(op.kind + ' finished');
        load(state.path);
      }
      if (op.status === 'error' && (!prev || prev.status !== 'error')) {
        T(op.kind + ' failed: ' + (op.error || ''));
      }
    });
    opById.forEach((_, id) => { if (!alive.has(id)) opById.delete(id); });
    renderOps();
  } catch (e) { /* backend down? */ }
}
function renderOps() {
  const box = $('ops');
  const active = [...opById.values()].filter((o) => o.status === 'running' || o.status === 'conflict');
  const done = [...opById.values()].filter((o) => o.status === 'done' || o.status === 'error' || o.status === 'cancelled');
  if (!active.length && !done.length) { box.style.display = 'none'; return; }
  box.style.display = 'block';
  box.innerHTML = '';
  const row = (op) => {
    const d = document.createElement('div'); d.className = 'op';
    const pct = op.totalItems ? Math.round(op.doneItems / op.totalItems * 100) : 0;
    const label = op.kind + (op.message ? ' — ' + op.message : '') + ' (' + op.doneItems + '/' + op.totalItems + ')';
    d.innerHTML = '<div class="lbl"><span>' + esc(label) + '</span>' +
      (op.status === 'running' ? '<button class="btn" data-cancel="' + op.id + '">✕</button>' : '') + '</div>' +
      (op.totalItems ? '<progress value="' + op.doneItems + '" max="' + op.totalItems + '"></progress>' : '') +
      '<div style="font-size:11px;opacity:.7">' + op.status + ' · ' + pct + '%</div>';
    d.querySelector('[data-cancel]')?.addEventListener('click', () => {
      api('POST', '/api/ops/' + op.id + '/cancel', {}).catch(() => {});
    });
    box.appendChild(d);
  };
  active.forEach(row); done.slice(-3).forEach(row);
}
function conflictDialog(op) {
  const card = document.createElement('div'); card.className = 'card';
  const first = op.conflicts[0];
  card.innerHTML = '<h3>Conflict</h3><p>"' + esc(first.src.split('/').pop()) + '" already exists in the destination.</p>' +
    '<div class="row"><button class="btn primary" data-p="replace">Replace</button>' +
    '<button class="btn" data-p="skip">Skip</button><button class="btn" data-p="keep-both">Keep Both</button></div>' +
    '<label><input type="checkbox" id="all"> Apply to all remaining conflicts</label>';
  modal(card);
  card.querySelectorAll('[data-p]').forEach((b) => {
    b.onclick = () => {
      $('modal').innerHTML = '';
      api('POST', '/api/ops/' + op.id + '/resolve',
        { conflict: b.dataset.p, applyToAll: $('all').checked }).catch(() => {});
    };
  });
}

// ---- keyboard ----
document.addEventListener('keydown', (ev) => {
  const tag = (ev.target.tagName || '').toLowerCase();
  if (tag === 'input') {
    if (ev.key === 'Escape') { ev.target.value = ''; state.searching = false; load(state.path); }
    return;
  }
  if (ev.key === 'F5' || (ev.ctrlKey && ev.key.toLowerCase() === 'r')) { ev.preventDefault(); $('refresh').click(); }
  else if (ev.ctrlKey && ev.key.toLowerCase() === 'f') { ev.preventDefault(); $('q').focus(); $('q').select(); }
  else if (ev.key === 'Escape') { state.searching = false; state.du = null; render(); }
  else if (ev.key === 'Delete') { deleteSel(); }
  else if (ev.ctrlKey && ev.key === 'Enter') { }
  else if (ev.key === 'Enter') {
    const sel = [...state.entries].filter((e) => state.sel.has(e.path));
    if (sel.length === 1) openEntry(sel[0]);
  }
  else if (ev.altKey && ev.key === 'ArrowLeft') { $('back').click(); }
  else if (ev.altKey && ev.key === 'ArrowRight') { $('fwd').click(); }
  else if (ev.altKey && ev.key === 'ArrowUp') { $('up').click(); }
});

// ---- boot ----
(async function boot() {
  await loadPlaces();
  await go('/');
  setInterval(pollOps, 600);
  document.title = 'Mariner backend console';
})();
</script>
</body>
</html>
"##);
    html = html.replace("</head>", &format!("<script>{}</script></head>", embedded_token()));
    Response::bytes(200, "text/html; charset=utf-8", html.as_bytes().to_vec())
}
