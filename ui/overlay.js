// Capture overlay: shows the frozen screen, lets the user pick an area, draw on it,
// then copy, save, pin or read its text.

const canvas = document.getElementById('c');
const ctx = canvas.getContext('2d');
const bar = document.getElementById('toolbar');

const TOOLS = [
  ['rect', T('Hình chữ nhật', 'Rectangle'), '<rect x="4" y="6" width="16" height="12" rx="1"/>'],
  ['ellipse', T('Hình tròn', 'Ellipse'), '<ellipse cx="12" cy="12" rx="8" ry="6"/>'],
  ['arrow', T('Mũi tên', 'Arrow'), '<path d="M5 19 19 5M10 5h9v9"/>'],
  ['pen', T('Bút vẽ', 'Pen'), '<path d="M4 20c4-1 6-3 9-6l5-5-3-3-5 5c-3 3-5 5-6 9z"/>'],
  ['marker', T('Bút dạ quang', 'Highlighter'), '<path d="M6 18h12M8 14l6-9 4 3-6 9H8z"/>'],
  ['text', T('Chữ', 'Text'), '<path d="M5 6h14M12 6v13"/>'],
  ['counter', T('Đánh số', 'Number'), '<circle cx="12" cy="12" r="8"/><path d="M11 9l2-1v8"/>'],
  ['mosaic', T('Làm mờ ô vuông', 'Mosaic'), '<path d="M4 4h5v5H4zM15 4h5v5h-5zM9.5 9.5h5v5h-5zM4 15h5v5H4zM15 15h5v5h-5z"/>'],
  ['spot', T('Làm nổi vùng', 'Spotlight'), '<circle cx="12" cy="12" r="4"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3"/>'],
];
const COLORS = ['#ff3b30', '#ffcc00', '#34c759', '#0a84ff', '#ffffff', '#000000'];
const ICON = {
  undo: '<path d="M9 14 4 9l5-5M4 9h10a6 6 0 0 1 0 12h-3"/>',
  ocr: '<path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M8 9h8M12 9v7"/>',
  pin: '<path d="M9 4h6l-1 6 3 3H7l3-3zM12 13v7"/>',
  save: '<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',
  cancel: '<path d="M6 6l12 12M18 6 6 18"/>',
  copy: '<path d="M5 12l4 4 10-10"/>',
};

let S = {};
function reset() {
  S = {
    bitmap: null, imgW: 0, imgH: 0, W: innerWidth, H: innerHeight, k: 1, windows: [], intent: 'normal', magnifier: true,
    phase: 'choosing', drag: null, sel: null, mouse: { x: 0, y: 0 }, candidates: [], ci: 0,
    marks: [], current: null, tool: null, color: COLORS[0], width: 3, note: null, hint: '', busy: false,
  };
  bar.hidden = true;
  document.querySelectorAll('.note').forEach((n) => n.remove());
}
reset();

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

TAURI.event.listen('capture', async (e) => {
  reset();
  const info = e.payload;
  Object.assign(S, { windows: info.windows, intent: info.intent, magnifier: info.magnifier, imgW: info.width, imgH: info.height });
  // The window was just moved and resized natively; wait until the page sees its new size.
  for (let i = 0; i < 40 && Math.abs(innerWidth * devicePixelRatio - info.width) > 2; i++) await sleep(10);
  const buf = await (await fetch(shotUrl('frame') + '?t=' + Date.now())).arrayBuffer();
  S.bitmap = await createImageBitmap(new ImageData(new Uint8ClampedArray(buf), info.width, info.height));
  layout();
  updateCandidates();
  draw();
  await invoke('overlay_ready');
  canvas.focus();
});

function layout() {
  S.W = innerWidth;
  S.H = innerHeight;
  S.k = S.imgW / S.W;
  const d = devicePixelRatio;
  canvas.width = Math.round(S.W * d);
  canvas.height = Math.round(S.H * d);
  canvas.style.width = S.W + 'px';
  canvas.style.height = S.H + 'px';
  ctx.setTransform(d, 0, 0, d, 0, 0);
}
addEventListener('resize', () => { if (S.bitmap) { layout(); draw(); } });

// MARK: geometry

const rectFrom = (a, b) => ({ x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), w: Math.abs(a.x - b.x), h: Math.abs(a.y - b.y) });
const inside = (r, p) => r && p.x >= r.x && p.x <= r.x + r.w && p.y >= r.y && p.y <= r.y + r.h;
const clampMove = (r) => ({ ...r, x: Math.max(0, Math.min(r.x, S.W - r.w)), y: Math.max(0, Math.min(r.y, S.H - r.h)) });
const intersect = (r) => {
  const x0 = Math.max(0, r.x), y0 = Math.max(0, r.y), x1 = Math.min(S.W, r.x + r.w), y1 = Math.min(S.H, r.y + r.h);
  return { x: x0, y: y0, w: Math.max(0, x1 - x0), h: Math.max(0, y1 - y0) };
};
function handles(r) {
  const { x, y, w, h } = r;
  return [['nw', x, y], ['n', x + w / 2, y], ['ne', x + w, y], ['e', x + w, y + h / 2],
    ['se', x + w, y + h], ['s', x + w / 2, y + h], ['sw', x, y + h], ['w', x, y + h / 2]];
}
const hitHandle = (r, p) => (handles(r).find(([, x, y]) => Math.abs(x - p.x) <= 6 && Math.abs(y - p.y) <= 6) || [])[0];
function resize(r, h, p) {
  let x0 = r.x, y0 = r.y, x1 = r.x + r.w, y1 = r.y + r.h;
  if (h.includes('w')) x0 = p.x;
  if (h.includes('e')) x1 = p.x;
  if (h.includes('n')) y0 = p.y;
  if (h.includes('s')) y1 = p.y;
  return intersect(rectFrom({ x: x0, y: y0 }, { x: x1, y: y1 }));
}
const pixelRect = (r) => {
  const x0 = Math.floor(r.x * S.k), y0 = Math.floor(r.y * S.k);
  return { x: x0, y: y0, w: Math.ceil((r.x + r.w) * S.k) - x0, h: Math.ceil((r.y + r.h) * S.k) - y0 };
};

function updateCandidates() {
  const p = S.mouse, screen = { x: 0, y: 0, w: S.W, h: S.H };
  const list = S.windows.filter((r) => inside(r, p)).sort((a, b) => a.w * a.h - b.w * b.h);
  list.push(screen);
  S.candidates = list;
  S.ci = 0;
}
const hovered = () => (S.phase === 'choosing' ? S.candidates[S.ci] : null);

// MARK: drawing

function drawMark(c, m, clip) {
  c.save();
  c.strokeStyle = c.fillStyle = m.color;
  c.lineWidth = m.width;
  c.lineCap = c.lineJoin = 'round';
  const [a, b] = [m.points[0], m.points[m.points.length - 1]];
  const r = rectFrom(a, b);
  switch (m.tool) {
    case 'rect': c.strokeRect(r.x, r.y, r.w, r.h); break;
    case 'ellipse': c.beginPath(); c.ellipse(r.x + r.w / 2, r.y + r.h / 2, r.w / 2, r.h / 2, 0, 0, Math.PI * 2); c.stroke(); break;
    case 'arrow': {
      if (a.x === b.x && a.y === b.y) break;
      const ang = Math.atan2(b.y - a.y, b.x - a.x), head = Math.max(12, m.width * 4);
      c.beginPath(); c.moveTo(a.x, a.y);
      c.lineTo(b.x - Math.cos(ang) * head * 0.8, b.y - Math.sin(ang) * head * 0.8); c.stroke();
      c.beginPath(); c.moveTo(b.x, b.y);
      c.lineTo(b.x - head * Math.cos(ang - Math.PI / 7), b.y - head * Math.sin(ang - Math.PI / 7));
      c.lineTo(b.x - head * Math.cos(ang + Math.PI / 7), b.y - head * Math.sin(ang + Math.PI / 7));
      c.closePath(); c.fill();
      break;
    }
    case 'pen': case 'marker':
      if (m.tool === 'marker') { c.globalAlpha = 0.35; c.lineWidth = m.width * 5; c.lineCap = 'square'; }
      c.beginPath(); c.moveTo(a.x, a.y); m.points.forEach((p) => c.lineTo(p.x, p.y)); c.stroke();
      break;
    case 'text':
      c.font = `600 ${Math.max(14, m.width * 6)}px system-ui, sans-serif`;
      c.textBaseline = 'top';
      m.text.split('\n').forEach((line, i) => c.fillText(line, a.x, a.y + i * Math.max(14, m.width * 6) * 1.25));
      break;
    case 'counter': {
      const d = Math.max(22, m.width * 7);
      c.beginPath(); c.arc(a.x, a.y, d / 2, 0, Math.PI * 2); c.fill();
      c.fillStyle = m.color === '#ffffff' || m.color === '#ffcc00' ? '#000' : '#fff';
      c.font = `700 ${d * 0.55}px system-ui, sans-serif`;
      c.textAlign = 'center'; c.textBaseline = 'middle';
      c.fillText(String(m.number), a.x, a.y + 1);
      break;
    }
    case 'mosaic': {
      const rr = intersect(r);
      if (rr.w < 2 || rr.h < 2) break;
      if (!m.cache || m.cacheKey !== JSON.stringify(rr)) { m.cache = pixelate(rr); m.cacheKey = JSON.stringify(rr); }
      c.imageSmoothingEnabled = false;
      c.drawImage(m.cache, rr.x, rr.y, rr.w, rr.h);
      break;
    }
    case 'spot':
      c.fillStyle = 'rgba(0,0,0,.5)';
      c.beginPath(); c.rect(clip.x, clip.y, clip.w, clip.h);
      c.ellipse(r.x + r.w / 2, r.y + r.h / 2, r.w / 2, r.h / 2, 0, 0, Math.PI * 2);
      c.fill('evenodd');
      break;
  }
  c.restore();
}

function pixelate(r, block = 10) {
  const px = pixelRect(r);
  const tiny = document.createElement('canvas');
  tiny.width = Math.max(1, Math.round(r.w / block));
  tiny.height = Math.max(1, Math.round(r.h / block));
  tiny.getContext('2d').drawImage(S.bitmap, px.x, px.y, px.w, px.h, 0, 0, tiny.width, tiny.height);
  return tiny;
}

function draw() {
  if (!S.bitmap) return;
  ctx.drawImage(S.bitmap, 0, 0, S.W, S.H);
  const focus = S.drag?.type === 'create' || S.phase === 'chosen' ? S.sel : hovered();
  ctx.fillStyle = 'rgba(0,0,0,.4)';
  ctx.beginPath();
  ctx.rect(0, 0, S.W, S.H);
  if (focus) ctx.rect(focus.x, focus.y, focus.w, focus.h);
  ctx.fill('evenodd');

  if (S.sel && (S.phase === 'chosen' || S.drag?.type === 'create')) {
    ctx.save();
    ctx.beginPath(); ctx.rect(S.sel.x, S.sel.y, S.sel.w, S.sel.h); ctx.clip();
    [...S.marks, ...(S.current ? [S.current] : [])].forEach((m) => drawMark(ctx, m, S.sel));
    ctx.restore();
  }
  if (focus && focus.w > 0) {
    ctx.strokeStyle = '#1677e5';
    ctx.lineWidth = 2;
    ctx.strokeRect(focus.x - 1, focus.y - 1, focus.w + 2, focus.h + 2);
    if (S.phase === 'chosen' && !S.tool) {
      ctx.fillStyle = '#fff';
      ctx.lineWidth = 1;
      handles(focus).forEach(([, x, y]) => { ctx.fillRect(x - 3.5, y - 3.5, 7, 7); ctx.strokeRect(x - 3.5, y - 3.5, 7, 7); });
    }
    sizeLabel(focus);
  }
  if (S.phase === 'choosing' && S.magnifier && S.drag?.type !== 'create') magnifier();
  if (S.hint) hintBox(S.hint);
}

function sizeLabel(r) {
  const px = pixelRect(r);
  const s = `${px.w} × ${px.h}`;
  ctx.font = '500 11px ui-monospace, Menlo, Consolas, monospace';
  const w = ctx.measureText(s).width + 10;
  let x = r.x, y = r.y - 22;
  if (y < 2) { y = r.y + 4; x += 4; }
  ctx.fillStyle = 'rgba(0,0,0,.72)';
  ctx.fillRect(x, y, w, 18);
  ctx.fillStyle = '#fff';
  ctx.textBaseline = 'middle';
  ctx.fillText(s, x + 5, y + 9);
}

const probe = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
function colorAt(px, py) {
  probe.clearRect(0, 0, 1, 1);
  probe.drawImage(S.bitmap, px, py, 1, 1, 0, 0, 1, 1);
  const [r, g, b] = probe.getImageData(0, 0, 1, 1).data;
  return '#' + [r, g, b].map((v) => v.toString(16).padStart(2, '0')).join('').toUpperCase();
}

function magnifier() {
  const cells = 15, cell = 8, side = cells * cell;
  const px = Math.floor(S.mouse.x * S.k), py = Math.floor(S.mouse.y * S.k);
  let bx = S.mouse.x + 20, by = S.mouse.y + 20;
  if (bx + side > S.W) bx = S.mouse.x - 20 - side;
  if (by + side + 36 > S.H) by = S.mouse.y - 20 - side - 36;
  ctx.save();
  ctx.imageSmoothingEnabled = false;
  ctx.fillStyle = '#000';
  ctx.fillRect(bx, by, side, side);
  ctx.drawImage(S.bitmap, px - 7, py - 7, cells, cells, bx, by, side, side);
  ctx.restore();
  ctx.strokeStyle = 'rgba(22,119,229,.9)';
  ctx.lineWidth = 1;
  ctx.strokeRect(bx + 7 * cell, by + 7 * cell, cell, cell);
  ctx.strokeStyle = '#fff';
  ctx.strokeRect(bx, by, side, side);
  ctx.fillStyle = 'rgba(0,0,0,.78)';
  ctx.fillRect(bx, by + side, side, 36);
  ctx.fillStyle = '#fff';
  ctx.font = '10px ui-monospace, Menlo, Consolas, monospace';
  ctx.textBaseline = 'top';
  ctx.fillText(`${px}, ${py}  ${colorAt(px, py)}`, bx + 4, by + side + 5);
  ctx.fillText(T('C: chép mã màu', 'C: copy colour'), bx + 4, by + side + 20);
}

function hintBox(s) {
  ctx.font = '500 13px system-ui, sans-serif';
  const w = ctx.measureText(s).width + 24;
  ctx.fillStyle = 'rgba(0,0,0,.78)';
  ctx.fillRect(S.W / 2 - w / 2, 40, w, 28);
  ctx.fillStyle = '#fff';
  ctx.textBaseline = 'middle';
  ctx.fillText(s, S.W / 2 - w / 2 + 12, 54);
}

// MARK: toolbar

function svg(path) { return `<svg viewBox="0 0 24 24">${path}</svg>`; }

function buildToolbar() {
  bar.innerHTML = '';
  const btn = (html, tip, fn) => {
    const b = document.createElement('button');
    b.innerHTML = html; b.title = tip;
    b.addEventListener('mousedown', (e) => e.stopPropagation());
    b.addEventListener('click', (e) => { e.stopPropagation(); fn(b); });
    bar.appendChild(b);
    return b;
  };
  const sep = () => { const s = document.createElement('div'); s.className = 'sep'; bar.appendChild(s); };
  TOOLS.forEach(([id, tip, path]) => {
    const b = btn(svg(path), tip, () => { S.tool = S.tool === id ? null : id; syncToolbar(); draw(); });
    b.dataset.tool = id;
  });
  sep();
  COLORS.forEach((c) => {
    const s = document.createElement('div');
    s.className = 'sw'; s.style.background = c; s.dataset.color = c;
    s.addEventListener('mousedown', (e) => { e.stopPropagation(); S.color = c; syncToolbar(); });
    bar.appendChild(s);
  });
  sep();
  btn(svg(ICON.undo), `${T('Hoàn tác', 'Undo')} (${MOD}Z)`, undo);
  btn(svg(ICON.ocr), `${T('Đọc chữ', 'Read text')} (${MOD}O)`, readText);
  btn(svg(ICON.pin), `${T('Ghim', 'Pin')} (${MOD}T)`, pin);
  btn(svg(ICON.save), `${T('Lưu', 'Save')} (${MOD}S)`, save);
  btn(svg(ICON.cancel), `${T('Huỷ', 'Cancel')} (Esc)`, close);
  btn(svg(ICON.copy), `${T('Sao chép', 'Copy')} (Enter)`, copy);
  syncToolbar();
}

function syncToolbar() {
  bar.querySelectorAll('button[data-tool]').forEach((b) => b.classList.toggle('on', b.dataset.tool === S.tool));
  bar.querySelectorAll('.sw').forEach((s) => s.classList.toggle('on', s.dataset.color === S.color));
}

function showToolbar() {
  if (!bar.childElementCount) buildToolbar();
  bar.hidden = false;
  syncToolbar();
  placeToolbar();
}

function placeToolbar() {
  if (bar.hidden || !S.sel) return;
  const w = bar.offsetWidth, h = bar.offsetHeight, r = S.sel;
  let x = r.x + r.w - w, y = r.y + r.h + 8;
  if (y + h > S.H - 4) y = r.y - h - 8;
  if (y < 4) y = r.y + r.h - h - 8;
  x = Math.max(4, Math.min(x, S.W - w - 4));
  bar.style.left = x + 'px';
  bar.style.top = y + 'px';
}

// MARK: mouse

const pt = (e) => ({ x: Math.max(0, Math.min(e.clientX, S.W)), y: Math.max(0, Math.min(e.clientY, S.H)) });

function setCursor() {
  let c = 'crosshair';
  if (S.phase === 'chosen' && !S.tool) {
    const h = hitHandle(S.sel, S.mouse);
    if (h) c = { n: 'ns-resize', s: 'ns-resize', e: 'ew-resize', w: 'ew-resize', nw: 'nwse-resize', se: 'nwse-resize', ne: 'nesw-resize', sw: 'nesw-resize' }[h];
    else if (inside(S.sel, S.mouse)) c = 'move';
  } else if (S.phase === 'chosen' && S.tool === 'text' && inside(S.sel, S.mouse)) c = 'text';
  document.body.style.cursor = c;
}

canvas.addEventListener('mousemove', (e) => {
  S.mouse = pt(e);
  const d = S.drag;
  if (d) {
    const p = S.mouse;
    if (d.type === 'create') S.sel = rectFrom(d.start, p);
    else if (d.type === 'move') S.sel = clampMove({ ...d.orig, x: d.orig.x + p.x - d.start.x, y: d.orig.y + p.y - d.start.y });
    else if (d.type === 'resize') S.sel = resize(S.sel, d.handle, p);
    else if (d.type === 'draw' && S.current) {
      if (S.current.tool === 'pen' || S.current.tool === 'marker') S.current.points.push(p);
      else S.current.points[1] = p;
    }
  } else if (S.phase === 'choosing') updateCandidates();
  setCursor();
  draw();
});

canvas.addEventListener('mousedown', (e) => {
  const p = pt(e);
  S.mouse = p;
  if (e.button === 1) { if (S.phase === 'chosen') pin(); return; }
  if (e.button === 2) { stepBack(); return; }
  commitNote();
  if (S.phase === 'chosen') {
    if (S.tool && inside(S.sel, p)) { startMark(p); return; }
    if (S.tool) return;
    const h = hitHandle(S.sel, p);
    if (h) { S.drag = { type: 'resize', handle: h }; return; }
    if (inside(S.sel, p)) { S.drag = { type: 'move', start: p, orig: { ...S.sel } }; return; }
    S.marks = []; S.phase = 'choosing'; bar.hidden = true;
  }
  S.drag = { type: 'create', start: p };
  S.sel = { x: p.x, y: p.y, w: 0, h: 0 };
});

addEventListener('mouseup', (e) => {
  const d = S.drag;
  S.drag = null;
  if (!d) return;
  if (d.type === 'create') {
    const p = pt(e);
    if (Math.hypot(p.x - d.start.x, p.y - d.start.y) < 4) S.sel = { ...(hovered() || { x: 0, y: 0, w: S.W, h: S.H }) };
    choose();
  } else if (d.type === 'draw') finishMark();
  else placeToolbar();
  draw();
});

canvas.addEventListener('wheel', (e) => {
  if (S.phase !== 'choosing' || !S.candidates.length) return;
  // Wheel up picks a bigger window, wheel down a smaller one.
  S.ci = e.deltaY < 0 ? Math.min(S.ci + 1, S.candidates.length - 1) : Math.max(S.ci - 1, 0);
  draw();
}, { passive: true });

function stepBack() {
  if (S.phase === 'chosen') {
    S.phase = 'choosing'; S.marks = []; S.tool = null; bar.hidden = true;
    updateCandidates(); draw();
  } else close();
}

function choose() {
  S.sel = intersect(S.sel);
  if (S.sel.w < 2 || S.sel.h < 2) { S.phase = 'choosing'; return; }
  S.phase = 'chosen';
  if (S.intent === 'readText') readText();
  else if (S.intent === 'copyText') copyText();
  else showToolbar();
}

// MARK: marks

function startMark(p) {
  const m = { tool: S.tool, color: S.color, width: S.width, points: [p, p] };
  if (S.tool === 'text') return startNote(p);
  if (S.tool === 'counter') {
    m.number = S.marks.filter((x) => x.tool === 'counter').length + 1;
    S.marks.push(m);
    draw();
    return;
  }
  S.current = m;
  S.drag = { type: 'draw' };
}

function finishMark() {
  const m = S.current;
  S.current = null;
  if (!m) return;
  const r = rectFrom(m.points[0], m.points[m.points.length - 1]);
  const tiny = m.tool === 'pen' || m.tool === 'marker' ? m.points.length < 3 : r.w < 3 && r.h < 3;
  if (!tiny) S.marks.push(m);
}

function startNote(p) {
  const n = document.createElement('div');
  n.className = 'note';
  n.contentEditable = 'plaintext-only';
  n.style.left = p.x + 'px';
  n.style.top = p.y + 'px';
  n.style.color = S.color;
  n.style.fontSize = Math.max(14, S.width * 6) + 'px';
  n.dataset.x = p.x; n.dataset.y = p.y;
  n.addEventListener('mousedown', (e) => e.stopPropagation());
  n.addEventListener('keydown', (e) => {
    e.stopPropagation();
    if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); commitNote(); canvas.focus(); }
    if (e.key === 'Escape') { n.textContent = ''; commitNote(); canvas.focus(); }
  });
  document.body.appendChild(n);
  S.note = n;
  setTimeout(() => n.focus(), 0);
}

function commitNote() {
  const n = S.note;
  if (!n) return;
  S.note = null;
  const text = n.innerText.replace(/\s+$/, '');
  const p = { x: +n.dataset.x + 5, y: +n.dataset.y + 3 };
  n.remove();
  if (text) S.marks.push({ tool: 'text', color: S.color, width: S.width, points: [p, p], text });
  draw();
}

function undo() { S.marks.pop(); draw(); }

// MARK: output

async function render() {
  commitNote();
  const px = pixelRect(S.sel);
  const out = document.createElement('canvas');
  out.width = px.w; out.height = px.h;
  const c = out.getContext('2d');
  c.drawImage(S.bitmap, px.x, px.y, px.w, px.h, 0, 0, px.w, px.h);
  // Marks are stored in logical units: scale them onto the pixels.
  c.setTransform(S.k, 0, 0, S.k, -px.x, -px.y);
  const area = { x: px.x / S.k, y: px.y / S.k, w: px.w / S.k, h: px.h / S.k };
  S.marks.forEach((m) => drawMark(c, m, area));
  const blob = await new Promise((r) => out.toBlob(r, 'image/png'));
  return new Uint8Array(await blob.arrayBuffer());
}

async function guarded(fn) {
  if (S.busy || S.phase !== 'chosen') return;
  S.busy = true;
  try { await fn(); } catch (err) { invoke('show_toast', { message: String(err) }); close(); } finally { S.busy = false; }
}

const copy = () => guarded(async () => { const png = await render(); await invoke('copy_image', png); close(); });

const save = () => guarded(async () => {
  const png = await render();
  await invoke('overlay_hide');
  if (await invoke('save_image', png)) close(); else await invoke('overlay_ready');
});

const pin = () => guarded(async () => {
  const png = await render(), r = S.sel;
  await invoke('pin_image', png, { headers: { x: String(r.x), y: String(r.y), w: String(r.w), h: String(r.h) } });
  close();
});

const readText = () => guarded(async () => {
  const png = await render(), r = S.sel;
  const x = screenX + r.x + r.w + 12, y = screenY + r.y;
  close();
  await invoke('ocr_image', png, { headers: { x: String(x), y: String(y) } });
});

const copyText = () => guarded(async () => { const png = await render(); close(); await invoke('ocr_copy', png); });

function close() {
  reset();
  ctx.clearRect(0, 0, canvas.width, canvas.height);
  invoke('overlay_close');
}

// MARK: keys

function nudge(dx, dy) {
  if (S.phase === 'chosen') { S.sel = clampMove({ ...S.sel, x: S.sel.x + dx, y: S.sel.y + dy }); placeToolbar(); }
  else { S.mouse = { x: Math.max(0, Math.min(S.mouse.x + dx, S.W - 1)), y: Math.max(0, Math.min(S.mouse.y + dy, S.H - 1)) }; updateCandidates(); }
  draw();
}

addEventListener('keydown', (e) => {
  if (S.note) return;
  const mod = e.metaKey || e.ctrlKey, step = e.shiftKey ? 10 : 1, k = e.key.toLowerCase();
  if (e.key === 'Escape') return close();
  if (e.key === 'Enter') return copy();
  if (mod) {
    e.preventDefault();
    if (k === 's') save();
    else if (k === 't') pin();
    else if (k === 'o') readText();
    else if (k === 'c') (e.shiftKey ? copyText : copy)();
    else if (k === 'z') undo();
    return;
  }
  const arrows = { arrowleft: [-1, 0], a: [-1, 0], arrowright: [1, 0], d: [1, 0], arrowup: [0, -1], w: [0, -1], arrowdown: [0, 1], s: [0, 1] };
  if (arrows[k]) { e.preventDefault(); nudge(arrows[k][0] * step, arrows[k][1] * step); return; }
  if (k === 'c' && S.phase === 'choosing') {
    const hex = colorAt(Math.floor(S.mouse.x * S.k), Math.floor(S.mouse.y * S.k));
    invoke('copy_text', { text: hex });
    S.hint = T('Đã chép ', 'Copied ') + hex;
    draw();
  } else if (k === '[') S.width = Math.max(1, S.width - 1);
  else if (k === ']') S.width = Math.min(20, S.width + 1);
});
