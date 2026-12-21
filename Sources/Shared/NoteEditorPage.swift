// Made by scripts/embed-note-editor.mjs from web/public/js/richtext.js, noteeditor.js and css/noteeditor.css. Don't edit it here.
enum NoteEditorPage {
    static let html = #"""
<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
<style>
:root { --panel: #1d2229; --bg: #14181d; --raised: #1d2229; --text: rgba(255,255,255,.88); --muted: rgba(255,255,255,.55); --faint: rgba(255,255,255,.3);
  --line: rgba(255,255,255,.12); --line-strong: rgba(255,255,255,.22); --accent: #82a8ef; --accent-soft: rgba(130,168,239,.15); --shadow: 0 6px 20px rgba(0,0,0,.45); color-scheme: dark; }
@media (prefers-color-scheme: light) { :root { --panel: #fff; --bg: #fff; --raised: #fff; --text: rgba(0,0,0,.86); --muted: rgba(0,0,0,.55); --faint: rgba(0,0,0,.32);
  --line: rgba(0,0,0,.12); --line-strong: rgba(0,0,0,.2); --accent: #3366cc; --accent-soft: rgba(51,102,204,.12); --shadow: 0 6px 20px rgba(0,0,0,.18); color-scheme: light; } }
html, body { margin: 0; height: 100%; background: transparent; overflow: hidden; -webkit-text-size-adjust: 100%; }
body { display: flex; font-family: var(--font, -apple-system), -apple-system, sans-serif; }
.ne-bar { cursor: default; -webkit-user-select: none; }
/* The note editor (js/noteeditor.js). Used on the website and, embedded, in the Mac and iPhone apps, which set the
   same colour names. */
.ne { position: relative; display: flex; flex-direction: column; flex: 1; min-height: 0; min-width: 0; }
.ne-bar { display: flex; flex-wrap: wrap; align-items: center; gap: 2px; padding: 4px 0 8px; border-bottom: 1px solid var(--line); flex: none; }
.ne-btn, .ne-style { height: 28px; border: 0; border-radius: 6px; background: none; color: var(--muted); font: inherit; font-size: 14px; cursor: pointer; }
.ne-btn { width: 30px; display: inline-flex; align-items: center; justify-content: center; padding: 0; }
.ne-btn b, .ne-btn i, .ne-btn u, .ne-btn s { font-size: 15px; }
.ne-btn i { font-family: Georgia, serif; }
.ne-style { padding: 0 4px; margin-right: 4px; font-size: 13px; }
.ne-style option { color: var(--text); background: var(--panel); }
@media (hover: hover) { .ne-btn:hover:not(:disabled), .ne-style:hover { background: var(--accent-soft); color: var(--text); } }
.ne-btn[aria-pressed="true"] { background: var(--accent-soft); color: var(--accent); }
.ne-btn:disabled { opacity: .35; cursor: default; }
.ne-btn:focus-visible, .ne-style:focus-visible { outline: 2px solid var(--accent); outline-offset: -2px; }
.ne-sep { width: 1px; height: 16px; background: var(--line); margin: 0 5px; }

.ne-body { flex: 1; min-height: 160px; overflow-y: auto; outline: none; padding: 12px 2px 40px; font-size: 15px; line-height: 1.55; color: var(--text);
  white-space: pre-wrap; overflow-wrap: anywhere; position: relative; -webkit-user-select: text; user-select: text; tab-size: 4; }
.ne-body.empty::before { content: attr(data-placeholder); color: var(--faint); position: absolute; pointer-events: none; }
.ne-b { position: relative; min-height: 1.55em; }
.ne-b[data-t="p"] + .ne-b[data-t="p"] { margin-top: 2px; }
.ne-b[data-t="h1"], .ne-b[data-t="h2"], .ne-b[data-t="h3"] { font-weight: 650; line-height: 1.3; }
.ne-b[data-t="h1"] { font-size: 1.55em; margin: .55em 0 .2em; }
.ne-b[data-t="h2"] { font-size: 1.27em; margin: .55em 0 .2em; }
.ne-b[data-t="h3"] { font-size: 1.08em; margin: .55em 0 .15em; }
.ne-b:first-child { margin-top: 0; }
.ne-b[data-t="ul"], .ne-b[data-t="ol"] { padding-left: calc(26px + var(--l, 0) * 24px); }
.ne-b[data-n]::before { content: attr(data-n); position: absolute; left: calc(var(--l, 0) * 24px); width: 20px; text-align: right; color: var(--muted); font-variant-numeric: tabular-nums; white-space: nowrap; direction: rtl; unicode-bidi: plaintext; }
.ne-b[data-t="ul"][data-n]::before { font-size: 1.25em; line-height: 1.24; }
.ne-b a { color: var(--accent); text-decoration: underline; text-underline-offset: 2px; cursor: text; }
.ne-b mark { background: rgba(255, 214, 64, .32); color: inherit; border-radius: 2px; }

.ne-link { position: absolute; z-index: 5; display: flex; gap: 4px; align-items: center; padding: 5px; border: 1px solid var(--line-strong); border-radius: 8px; background: var(--raised); box-shadow: var(--shadow); max-width: 100%; box-sizing: border-box; }
.ne-link[hidden] { display: none; }
.ne-link input { width: 230px; min-width: 60px; flex: 1; height: 26px; border: 1px solid var(--line); border-radius: 6px; background: var(--bg); color: var(--text); font: inherit; font-size: 13px; padding: 0 8px; outline: none; }
.ne-link input:focus { border-color: var(--accent); }
.ne-link button { height: 26px; padding: 0 8px; border: 0; border-radius: 6px; background: none; color: var(--accent); font: inherit; font-size: 13px; cursor: pointer; }
.ne-link button[hidden] { display: none; }
@media (hover: hover) { .ne-link button:hover { background: var(--accent-soft); } }
@media (pointer: coarse) { .ne-btn { width: 34px; height: 34px; } .ne-style { height: 34px; } .ne-body { font-size: 16px; } .ne-link input { font-size: 16px; } }
@media (max-width: 560px) { .ne-bar { flex-wrap: nowrap; overflow-x: auto; scrollbar-width: none; } .ne-bar::-webkit-scrollbar { display: none; } .ne-btn, .ne-style, .ne-sep { flex: none; } .ne-sep { margin: 0 3px; } }
</style></head><body><script type="module">
// Rich text for notes. A note's formatted text is a flat list of blocks (one per paragraph), stored as `rich` on the note
// next to `body`, which stays its plain text (search, previews, older apps):
//   { t: 'p' | 'h1' | 'h2' | 'h3' | 'ul' | 'ol', l: 1…8 (how far a list item is indented; left out at 0), r: [run…] }
//   run: { s: text, b, i, u, k (strikethrough), m (highlight): true, a: link }
// Used by the website, the server (Google Docs sync) and, embedded by scripts/embed-note-editor.mjs, the Mac and iPhone apps.
// Same shape as RichBlock / RichRun in Swift. No imports, so it can be embedded as it is.

const BLOCK_TYPES = ['p', 'h1', 'h2', 'h3', 'ul', 'ol'];
const MARKS = ['b', 'i', 'u', 'k', 'm'];
const MAX_LEVEL = 8;
const isListType = t => t === 'ul' || t === 'ol';

/** Links only go to the web or an email address; anything else (javascript:, file:…) is dropped. "example.com" gets https://. */
function cleanLink(raw) {
  const s = String(raw ?? '').trim();
  if (!s || /\s/.test(s) || s.length > 2000) return '';
  if (/^(https?:\/\/|mailto:)/i.test(s)) return s;
  if (/^[^@/:]+@[^@/:]+\.[a-z]{2,}$/i.test(s)) return `mailto:${s}`;
  if (/^[a-z][a-z0-9+.-]*:(?!\d)/i.test(s)) return '';
  return /^[^/.]+(\.[^/.]+)+([/?#:].*)?$/.test(s) ? `https://${s}` : '';
}

/** Characters Google Docs drops or that only exist to help the editor; a line break inside a block is "\n". */
const cleanText = s => String(s ?? '').replace(/\r\n?|\u000b|\u2028/g, '\n').replace(/\u00a0/g, ' ')
  // eslint-disable-next-line no-control-regex
  .replace(/[\u0000-\u0008\u000c-\u001f\u200b\u2060\ufeff\ue000-\uf8ff]/g, '');

const sameMarks = (a, b) => MARKS.every(k => Boolean(a[k]) === Boolean(b[k])) && (a.a || '') === (b.a || '');

/** One spelling for the same text: no empty runs, neighbours with the same formatting joined, no false or unknown fields. */
function cleanRuns(runs) {
  const out = [];
  for (const raw of Array.isArray(runs) ? runs : []) {
    const s = cleanText(raw?.s);
    if (!s) continue;
    const run = { s };
    for (const k of MARKS) if (raw[k]) run[k] = true;
    const a = raw.a ? cleanLink(raw.a) : '';
    if (a) { run.a = a; delete run.u; }   // a link is always underlined
    const last = out[out.length - 1];
    if (last && sameMarks(last, run)) last.s += s; else out.push(run);
  }
  return out;
}

function cleanBlock(b) {
  const t = BLOCK_TYPES.includes(b?.t) ? b.t : 'p';
  const r = cleanRuns(b?.r);
  const out = { t, r };
  if (isListType(t)) {
    const l = Math.min(MAX_LEVEL, Math.max(0, Math.floor(Number(b.l) || 0)));
    if (l) out.l = l;
    // Tabs at the start of a list item mean its level in Google Docs, so they can't be part of the text.
    if (r.length) { r[0].s = r[0].s.replace(/^\t+/, ''); if (!r[0].s) return cleanBlock({ ...out, r: r.slice(1) }); }
  }
  return out;
}
const cleanBlocks = blocks => (Array.isArray(blocks) ? blocks : []).map(cleanBlock);

const blockText = b => b.r.map(x => x.s).join('');
const blockLength = b => b.r.reduce((n, x) => n + x.s.length, 0);
const isBlank = b => b.t === 'p' && !b.r.length;
/** Equal keys = the same paragraph, formatting included. */
const blockKey = b => JSON.stringify([b.t, b.l || 0, b.r.map(x => [x.s, MARKS.map(k => (x[k] ? 1 : 0)).join(''), x.a || ''])]);
const sameBlocks = (a, b) => a.length === b.length && a.every((x, i) => blockKey(x) === blockKey(b[i]));

/** Without the empty lines at the end (Google Docs always ends with a paragraph, which isn't worth syncing). */
function trimEnd(blocks) {
  let n = blocks.length;
  while (n && isBlank(blocks[n - 1])) n--;
  return n === blocks.length ? blocks : blocks.slice(0, n);
}

const textOf = blocks => trimEnd(blocks).map(blockText).join('\n');
const fromText = text => (text ? cleanText(text).split('\n').map(s => ({ t: 'p', r: s ? [{ s }] : [] })) : []);
/** A note's blocks: its formatted text, or its plain text if it has none (notes from before formatting). */
const noteBlocks = n => (Array.isArray(n?.rich) ? cleanBlocks(n.rich) : fromText(n?.body || ''));

// ---------- splitting and joining (offsets count characters in a block's text) ----------
function sliceRuns(runs, from, to = Infinity) {
  const out = [];
  let at = 0;
  for (const x of runs) {
    const a = Math.max(from, at) - at, b = Math.min(to, at + x.s.length) - at;
    if (b > a) out.push({ ...x, s: x.s.slice(a, b) });
    at += x.s.length;
  }
  return out;
}

// ---------- comparing ----------
/** Pairs [i, j] of equal items, in order: the longest common subsequence of two lists of keys. */
function matches(a, b) {
  let start = 0, endA = a.length, endB = b.length;
  while (start < endA && start < endB && a[start] === b[start]) start++;
  while (endA > start && endB > start && a[endA - 1] === b[endB - 1]) { endA--; endB--; }
  const out = [];
  for (let i = 0; i < start; i++) out.push([i, i]);
  const n = endA - start, m = endB - start;
  if (n && m) {
    const w = m + 1, len = new Int32Array((n + 1) * w);
    for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) {
      len[i * w + j] = a[start + i] === b[start + j] ? len[(i + 1) * w + j + 1] + 1 : Math.max(len[(i + 1) * w + j], len[i * w + j + 1]);
    }
    for (let i = 0, j = 0; i < n && j < m;) {
      if (a[start + i] === b[start + j]) out.push([start + i++, start + j++]);
      else if (len[(i + 1) * w + j] >= len[i * w + j + 1]) i++; else j++;
    }
  }
  for (let i = 0; i < a.length - endA; i++) out.push([endA + i, endB + i]);
  return out;
}

/** What differs between two lists of keys, as [aFrom, aTo, bFrom, bTo] stretches. */
function hunks(a, b) {
  const out = [];
  let i = 0, j = 0;
  for (const [x, y] of [...matches(a, b), [a.length, b.length]]) {
    if (x > i || y > j) out.push([i, x, j, y]);
    i = x + 1; j = y + 1;
  }
  return out;
}

/** The paragraphs both have: what to call "before" when it isn't known what the two had in common. */
const commonBlocks = (a, b) => matches(a.map(blockKey), b.map(blockKey)).map(([i]) => a[i]);

/** Every character with its formatting, so two versions of a paragraph can be compared. */
const cells = b => b.r.flatMap(({ s, ...m }) => Array.from(s, c => ({ s: c, ...m })));
const cellKey = c => c.s + MARKS.map(k => (c[k] ? 1 : 0)).join('') + (c.a || '');
/** Two edits of one paragraph as one, or null when they touch the same words. */
function mergeBlock(base, ours, theirs) {
  const kb = blockKey(base), ko = blockKey(ours), kt = blockKey(theirs);
  if (ko === kt || kt === kb) return ours;
  if (ko === kb) return theirs;
  const type = b => `${b.t}${b.l || 0}`;
  if (type(ours) !== type(base) && type(theirs) !== type(base) && type(ours) !== type(theirs)) return null;
  const shape = type(ours) !== type(base) ? ours : theirs;
  const B = cells(base), O = cells(ours), T = cells(theirs), bk = B.map(cellKey);
  const span = x => {   // the one stretch that differs: base[from, to) became x[from, x.length - (base.length - to))
    const k = x.map(cellKey);
    let from = 0, end = 0;
    while (from < k.length && from < bk.length && k[from] === bk[from]) from++;
    while (end < k.length - from && end < bk.length - from && k[k.length - 1 - end] === bk[bk.length - 1 - end]) end++;
    return { from, to: B.length - end, put: x.slice(from, x.length - end), changed: from < B.length - end || from < x.length - end };
  };
  const o = span(O), t = span(T);
  let r;
  if (!o.changed) r = T; else if (!t.changed) r = O; else {
    const [x, y] = o.from <= t.from ? [o, t] : [t, o];
    if (x.to > y.from || (x.from === y.from && x.to === y.to) || (x.to === y.from && (x.from === x.to || y.from === y.to))) return null;
    r = [...B.slice(0, x.from), ...x.put, ...B.slice(x.to, y.from), ...y.put, ...B.slice(y.to)];
  }
  return cleanBlock({ t: shape.t, l: shape.l, r });
}

/**
 * Combines two edits of the same text. Paragraphs only one side changed take that side's version, and edits to different
 * parts of one paragraph are both made. Where both changed the same words, both versions are kept, ours first, so nothing
 * written is lost.
 */
function merge3(base, ours, theirs) {
  const kb = base.map(blockKey), ko = ours.map(blockKey), kt = theirs.map(blockKey);
  const inOurs = new Map(matches(kb, ko)), inTheirs = new Map(matches(kb, kt));
  const out = [];
  let conflicts = 0, b = 0, o = 0, t = 0;
  const same = (x, y) => x.length === y.length && x.every((k, i) => k === y[i]);
  const chunk = (b2, o2, t2) => {
    const B = kb.slice(b, b2), O = ko.slice(o, o2), T = kt.slice(t, t2);
    if (same(O, B)) out.push(...theirs.slice(t, t2));
    else if (same(T, B) || same(O, T)) out.push(...ours.slice(o, o2));
    else {
      if (B.length && B.length === O.length && B.length === T.length) {   // the same paragraphs, each edited in place
        const both = B.map((_, i) => mergeBlock(base[b + i], ours[o + i], theirs[t + i]));
        if (both.every(Boolean)) { out.push(...both); return; }
      }
      const seen = new Set([...B, ...O]);
      const extra = theirs.slice(t, t2).filter((x, i) => !seen.has(T[i]));
      if (O.length && extra.length) conflicts++;
      out.push(...ours.slice(o, o2), ...extra);
    }
  };
  for (let i = 0; i < base.length; i++) {
    const x = inOurs.get(i), y = inTheirs.get(i);
    if (x == null || y == null || x < o || y < t) continue;
    chunk(i, x, y);
    out.push(ours[x]);
    b = i + 1; o = x + 1; t = y + 1;
  }
  chunk(base.length, ours.length, theirs.length);
  return { blocks: out, conflicts };
}

/** An app from before formatting saved only the plain text: lines it left alone get their formatting back. */
function reformat(text, formatted) {
  const plain = fromText(text), out = [...plain];
  for (const [i, j] of matches(plain.map(blockText), formatted.map(blockText))) out[i] = formatted[j];
  return out;
}

// ---------- numbering (1. a. i. by level, like Google Docs) ----------
const roman = n => [[1000, 'm'], [900, 'cm'], [500, 'd'], [400, 'cd'], [100, 'c'], [90, 'xc'], [50, 'l'], [40, 'xl'], [10, 'x'], [9, 'ix'], [5, 'v'], [4, 'iv'], [1, 'i']]
  .reduce((s, [v, c]) => { while (n >= v) { s += c; n -= v; } return s; }, '');
const letters = n => { let s = ''; for (; n > 0; n = Math.floor((n - 1) / 26)) s = String.fromCharCode(97 + ((n - 1) % 26)) + s; return s; };
/** The marker before each block ("•", "2.", "b.") or "" for text that isn't in a list. */
function markers(blocks) {
  let counts = [];
  return blocks.map(b => {
    if (!isListType(b.t)) { counts = []; return ''; }
    const l = b.l || 0;
    counts = counts.slice(0, l + 1);
    if (b.t === 'ul') { counts[l] = 0; return ['•', '◦', '▪'][l % 3]; }
    counts[l] = (counts[l] || 0) + 1;
    return `${[String, letters, roman][l % 3](counts[l])}.`;
  });
}

// ---------- HTML (copying to other apps) ----------
const escHtml = s => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
function runsHtml(runs) {
  return runs.map(x => {
    let h = escHtml(x.s).replace(/\n/g, '<br>');
    for (const [k, tag] of [['m', 'mark'], ['k', 's'], ['u', 'u'], ['i', 'i'], ['b', 'b']]) if (x[k]) h = `<${tag}>${h}</${tag}>`;
    return x.a ? `<a href="${escHtml(x.a)}">${h}</a>` : h;
  }).join('');
}
function blocksHtml(blocks) {
  let html = '';
  const open = [];   // the list tags we're inside
  const closeTo = n => { while (open.length > n) html += `</li></${open.pop()}>`; };
  for (const b of blocks) {
    const inner = runsHtml(b.r);
    if (!isListType(b.t)) { closeTo(0); html += `<${b.t}>${inner || '<br>'}</${b.t}>`; continue; }
    const depth = (b.l || 0) + 1;
    closeTo(depth);
    if (open.length === depth) {
      if (open[depth - 1] === b.t) html += '</li><li>'; else { closeTo(depth - 1); html += `<${b.t}><li>`; open.push(b.t); }
    }
    while (open.length < depth) { html += `<${b.t}><li>`; open.push(b.t); }
    html += inner;
  }
  closeTo(0);
  return html;
}

// The rich text editor for notes: a toolbar and an editable page over a list of blocks (richtext.js).
// Plain typing is the browser's own, read back after each key (so input methods, dictation and spelling fixes work);
// everything that changes the structure (Return, lists, headings, formatting, pasting, undo) works on the blocks and is
// drawn from them, so it behaves the same in every browser. The Mac and iPhone apps show this same editor in a web view
// (scripts/embed-note-editor.mjs copies this file into them), so keep it free of anything but richtext.js.

const mac = /Mac|iPhone|iPad/.test(navigator.platform || '');
const key = s => (mac ? s : s.replace('⌘', 'Ctrl+').replace('⇧', 'Shift+').replace('⌥', 'Alt+'));
const svg = d => `<svg viewBox="0 0 20 20" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;
const ICONS = {
  ul: svg('<path d="M8 5h9M8 10h9M8 15h9"/><g fill="currentColor" stroke="none"><circle cx="3.6" cy="5" r="1.4"/><circle cx="3.6" cy="10" r="1.4"/><circle cx="3.6" cy="15" r="1.4"/></g>'),
  ol: svg('<path d="M8.5 5H17M8.5 10H17M8.5 15H17M3 3.8 4.2 3v4M2.8 12.6c.4-1 2.4-1 2.4.3 0 1-2.4 2-2.4 3.1h2.6"/>'),
  out: svg('<path d="M9 5h8M9 10h8M9 15h8M5.5 7.5 3 10l2.5 2.5"/>'),
  in: svg('<path d="M9 5h8M9 10h8M9 15h8M3 7.5 5.5 10 3 12.5"/>'),
  link: svg('<path d="M8.5 11.5a3 3 0 0 0 4.2 0l3-3a3 3 0 0 0-4.2-4.2l-.9.9M11.5 8.5a3 3 0 0 0-4.2 0l-3 3a3 3 0 0 0 4.2 4.2l.9-.9"/>'),
  m: svg('<path d="m11.8 3.6 4.6 4.6-6.2 6.2H7l-1.4-1.4V9.8zM4 17h12"/>'),
};
const STYLES = [['p', 'Text'], ['h1', 'Heading 1'], ['h2', 'Heading 2'], ['h3', 'Heading 3']];
const BUTTONS = [
  ['b', '<b>B</b>', `Bold (${key('⌘B')})`], ['i', '<i>I</i>', `Italic (${key('⌘I')})`], ['u', '<u>U</u>', `Underline (${key('⌘U')})`],
  ['k', '<s>S</s>', `Strikethrough (${key('⌘⇧X')})`], ['m', ICONS.m, `Highlight (${key('⌘⇧H')})`], null,
  ['ul', ICONS.ul, `Bulleted list (${key('⌘⇧8')})`], ['ol', ICONS.ol, `Numbered list (${key('⌘⇧7')})`],
  ['out', ICONS.out, 'Indent less (Shift+Tab in a list)'], ['in', ICONS.in, 'Indent more (Tab in a list)'], null,
  ['link', ICONS.link, `Link (${key('⌘⇧K')})`],
];
const ZW = '\u200b';   // holds the place of formatting that's on but has nothing typed in it yet
const TAGS = { B: 'b', STRONG: 'b', I: 'i', EM: 'i', U: 'u', INS: 'u', S: 'k', STRIKE: 'k', DEL: 'k', MARK: 'm' };
const TAG_OF = { b: 'b', i: 'i', u: 'u', k: 's', m: 'mark' };

// ---------- HTML from other apps ----------
/** Blocks from pasted HTML: keeps headings, lists, links and the five kinds of formatting, and drops everything else. */
function fromHtml(html) {
  const doc = new DOMParser().parseFromString(html, 'text/html');
  const out = [], lists = [];
  let cur = null;
  const begin = (t = 'p', l = 0) => { flush(); cur = { t, l, r: [], explicit: t !== 'p' }; };
  const flush = () => {
    if (!cur) return;
    const r = cleanRuns(cur.r);
    if (r.length) { r[0].s = r[0].s.replace(/^ +/, ''); const z = r[r.length - 1]; z.s = z.s.replace(/[ \n]+$/, ''); }
    if (cleanRuns(r).length || cur.blank) out.push(cleanBlock({ t: cur.t, l: cur.l, r }));
    cur = null;
  };
  const HEAD = { H1: 'h1', H2: 'h2', H3: 'h3', H4: 'h3', H5: 'h3', H6: 'h3' };
  const BLOCK = /^(P|DIV|H[1-6]|LI|BLOCKQUOTE|PRE|TR|TABLE|TBODY|THEAD|SECTION|ARTICLE|HEADER|FOOTER|MAIN|ASIDE|FIGURE|FIGCAPTION|DL|DT|DD|ADDRESS|HR|UL|OL)$/;
  const walk = (node, marks, pre) => {
    for (const n of node.childNodes) {
      if (n.nodeType === 3) {
        const s = pre ? n.data : n.data.replace(/[ \t\r\n]+/g, ' ');
        if (!s || (s === ' ' && (!cur || !cur.r.length))) continue;
        if (!cur) begin(lists.length ? lists[lists.length - 1] : 'p', Math.max(0, lists.length - 1));
        cur.r.push({ ...marks, s });
        continue;
      }
      if (n.nodeType !== 1 || /^(SCRIPT|STYLE|HEAD|TITLE|META|TEMPLATE|NOSCRIPT|SVG|IFRAME|OBJECT)$/i.test(n.tagName)) continue;
      const st = n.style || {}, tag = n.tagName;
      if (st.display === 'none') continue;
      if (tag === 'BR') {
        if (n.className === 'Apple-interchange-newline') continue;
        if (cur && cur.r.length) cur.r.push({ ...marks, s: '\n' }); else { if (!cur) begin(); cur.blank = true; if (!cur.inBlock) flush(); }
        continue;
      }
      const next = { ...marks };
      if (TAGS[tag]) next[TAGS[tag]] = true;
      if (st.fontWeight) next.b = st.fontWeight === 'bold' || Number(st.fontWeight) >= 600 || undefined;
      if (st.fontStyle) next.i = st.fontStyle === 'italic' || undefined;
      const deco = st.textDecorationLine || st.textDecoration || '';
      if (/underline/.test(deco)) next.u = true;
      if (/line-through/.test(deco)) next.k = true;
      if (st.backgroundColor && !/^(transparent|inherit|initial|white|rgb\(255, 255, 255\)|rgba\(\d+, \d+, \d+, 0\))$/.test(st.backgroundColor) && !BLOCK.test(tag)) next.m = true;
      if (tag === 'A') { const a = cleanLink(n.getAttribute('href')); if (a) { next.a = a; delete next.u; } }
      if (tag === 'UL' || tag === 'OL') { flush(); lists.push(tag === 'OL' ? 'ol' : 'ul'); walk(n, next, pre); flush(); lists.pop(); continue; }
      if (!BLOCK.test(tag)) {
        if (/^(TD|TH)$/.test(tag) && cur?.r.length) cur.r.push({ s: '\t' });
        walk(n, next, pre);
        continue;
      }
      // A paragraph inside a list item is that item, not a block of its own.
      if (!(cur && !cur.r.length && cur.t !== 'p' && !HEAD[tag] && tag !== 'LI')) {
        if (HEAD[tag] && !lists.length) begin(HEAD[tag]);
        else if (lists.length) begin(lists[lists.length - 1], lists.length - 1);
        else begin();
      }
      if (cur) cur.inBlock = true;
      if (HEAD[tag]) delete next.b;   // headings are bold already
      walk(n, next, pre || tag === 'PRE');
      flush();
    }
  };
  walk(doc.body, {}, false);
  flush();
  return out;
}

// ---------- the editor ----------
/**
 * Puts an editor in `host`. `onChange(blocks)` runs shortly after you stop typing (flush() runs it at once) and
 * `onOpen(url)` when a link is opened. Returns { el, body, blocks, dirty, setBlocks, focus, blur, flush, selection, select, destroy }.
 */
function createNoteEditor(host, { blocks = [], onChange = () => {}, onOpen = url => window.open(url, '_blank', 'noopener'), placeholder = 'Write anything…', wait = 300 } = {}) {
  const el = document.createElement('div');
  el.className = 'ne';
  el.innerHTML = `<div class="ne-bar" role="toolbar" aria-label="Formatting">
      <select class="ne-style" aria-label="Paragraph style" title="Paragraph style">${STYLES.map(([v, l]) => `<option value="${v}">${l}</option>`).join('')}</select>
      ${BUTTONS.map(b => (b ? `<button type="button" class="ne-btn" data-cmd="${b[0]}" title="${b[2]}" aria-label="${b[2].replace(/ \(.*/, '')}">${b[1]}</button>` : '<span class="ne-sep"></span>')).join('')}
    </div>
    <div class="ne-body" contenteditable="true" role="textbox" aria-multiline="true" aria-label="Note" spellcheck="true" data-placeholder="${placeholder.replace(/"/g, '&quot;')}"></div>
    <form class="ne-link" hidden><input type="text" inputmode="url" autocapitalize="off" autocomplete="off" spellcheck="false" placeholder="Paste or type a link" aria-label="Link address">
      <button type="submit">Apply</button><button type="button" data-link="open">Open</button><button type="button" data-link="remove">Remove</button></form>`;
  host.append(el);
  const bar = el.querySelector('.ne-bar'), body = el.querySelector('.ne-body'), linkBox = el.querySelector('.ne-link'), linkInput = linkBox.querySelector('input');
  const styleSel = el.querySelector('.ne-style');

  let doc = [];             // what's on the page, as blocks (always at least one)
  let last = null;          // the last selection in the page: { a, f } points { b: block, o: offset }
  let history = [], at = -1, typedAt = 0;
  let composing = false, timer = null, dirty = false;

  // ----- drawing -----
  const markTags = run => MARKS.filter(k => run[k]).map(k => TAG_OF[k]);
  function drawBlock(b) {
    const d = document.createElement('div');
    d.className = 'ne-b';
    d.dataset.t = b.t;
    d.style.setProperty('--l', b.l || 0);
    for (const run of b.r) {
      let node = document.createTextNode(run.s);
      for (const tag of markTags(run).reverse()) { const w = document.createElement(tag); w.append(node); node = w; }
      if (run.a) { const w = document.createElement('a'); w.href = run.a; w.append(node); node = w; }
      d.append(node);
    }
    fill(d);
    d._key = blockKey(b);
    return d;
  }
  /** An empty line (or one ending in a line break) needs something in it to have a height. */
  function fill(d) {
    const text = d.textContent;
    if (!text || text.endsWith('\n')) { const br = document.createElement('br'); br.dataset.fill = ''; d.append(br); }
  }
  /** Draws `doc`, reusing the lines that didn't change. */
  function draw() {
    const kids = [...body.children], keys = doc.map(blockKey);
    const ok = i => kids[i].className === 'ne-b' && kids[i]._key;
    let s = 0, e = 0;
    if (kids.length === body.childNodes.length && kids.every((_, i) => ok(i))) {
      while (s < kids.length && s < keys.length && kids[s]._key === keys[s]) s++;
      while (e < kids.length - s && e < keys.length - s && kids[kids.length - 1 - e]._key === keys[keys.length - 1 - e]) e++;
      for (let i = s; i < kids.length - e; i++) kids[i].remove();
    } else { body.textContent = ''; }
    const before = body.children[s] || null;
    for (let i = s; i < doc.length - e; i++) body.insertBefore(drawBlock(doc[i]), before);
    number();
  }
  function number() {
    markers(doc).forEach((n, i) => { const k = body.children[i]; if (k && (k.dataset.n || '') !== n) { if (n) k.dataset.n = n; else delete k.dataset.n; } });
    body.classList.toggle('empty', doc.length === 1 && isBlank(doc[0]) && !body.textContent.includes(ZW));
  }

  // ----- reading the page back -----
  function readRuns(d) {
    const runs = [];
    const walk = (n, m) => {
      for (const c of n.childNodes) {
        if (c.nodeType === 3) { runs.push({ ...m, s: c.data }); continue; }
        if (c.nodeType !== 1) continue;
        if (c.tagName === 'BR') { if (!('fill' in c.dataset) && c !== lastLeaf(d)) runs.push({ ...m, s: '\n' }); continue; }
        const next = { ...m };
        if (TAGS[c.tagName]) next[TAGS[c.tagName]] = true;
        if (c.tagName === 'A') next.a = c.getAttribute('href');
        walk(c, next);
      }
    };
    walk(d, {});
    return cleanRuns(runs);
  }
  const lastLeaf = d => { let n = d; while (n.lastChild) n = n.lastChild; return n; };
  /** Brings `doc` up to date after the browser changed the page itself. Redraws only if it broke the structure. */
  function read() {
    let broken = !body.children.length;
    const out = [];
    for (const n of [...body.childNodes]) {
      if (n.nodeType === 1 && n.className === 'ne-b' && !n.querySelector('.ne-b')) {
        const b = cleanBlock({ t: n.dataset.t, l: +n.style.getPropertyValue('--l') || 0, r: readRuns(n) });
        n._key = blockKey(b);
        out.push(b);
      } else {
        broken = true;
        const r = n.nodeType === 3 ? cleanRuns([{ s: n.data }]) : n.nodeType === 1 ? readRuns(n) : [];
        if (r.length) out.push({ t: 'p', r });
      }
    }
    const sel = broken ? selection() : null;
    doc = out.length ? out : [{ t: 'p', r: [] }];
    if (broken) { draw(); select(sel || end()); } else number();
  }

  // ----- the selection, as points in the blocks -----
  const len = s => s.replace(/[\u200b\ufeff]/g, '').length;
  function pointOf(node, offset) {
    if (node === body) {
      if (offset >= body.childNodes.length) return end();
      return { b: offset, o: 0 };
    }
    let d = node;
    while (d && d.parentNode !== body) d = d.parentNode;
    if (!d) return null;
    const b = [...body.childNodes].indexOf(d);
    const r = document.createRange();
    r.setStart(d, 0);
    try { r.setEnd(node, offset); } catch { return { b, o: 0 }; }
    return { b, o: Math.min(len(r.toString()), doc[b] ? blockLength(doc[b]) : Infinity) };
  }
  function selection() {
    const s = document.getSelection();
    if (!s || !s.rangeCount || !body.contains(s.anchorNode) || !body.contains(s.focusNode)) return null;
    const a = pointOf(s.anchorNode, s.anchorOffset), f = pointOf(s.focusNode, s.focusOffset);
    return a && f ? { a, f } : null;
  }
  const before = (x, y) => x.b < y.b || (x.b === y.b && x.o <= y.o);
  const ordered = s => (before(s.a, s.f) ? [s.a, s.f] : [s.f, s.a]);
  const collapsed = s => s.a.b === s.f.b && s.a.o === s.f.o;
  const end = () => ({ b: Math.max(0, doc.length - 1), o: doc.length ? blockLength(doc[doc.length - 1]) : 0 });
  const caret = (b, o) => ({ a: { b, o }, f: { b, o } });

  /** Where a point is in the page. At a boundary it's the end of the earlier text, so typing keeps its formatting. */
  function place({ b, o }) {
    const d = body.children[Math.min(b, body.children.length - 1)];
    if (!d) return [body, 0];
    const w = document.createTreeWalker(d, NodeFilter.SHOW_TEXT);
    let left = o, node, lastText = null;
    while ((node = w.nextNode())) {
      const n = len(node.data);
      if (left < n || (left === n && (n || node.data.includes(ZW)))) {
        let i = 0;
        for (let seen = 0; i < node.data.length && (seen < left || node.data[i] === ZW); i++) if (node.data[i] !== ZW && node.data[i] !== '\ufeff') seen++;
        return [node, i];
      }
      left -= n; lastText = node;
    }
    return lastText ? [lastText, lastText.data.length] : [d, 0];
  }
  function select(sel) {
    if (sel && 'b' in sel) sel = { a: sel, f: sel };
    if (!sel) return;
    const s = document.getSelection(), [an, ao] = place(sel.a), [fn, fo] = place(sel.f);
    s.setBaseAndExtent(an, ao, fn, fo);
    last = sel;
  }
  function reveal() {
    const s = document.getSelection();
    if (!s?.rangeCount) return;
    let r = s.getRangeAt(0).getBoundingClientRect();
    if (!r.height) { const n = s.focusNode?.nodeType === 3 ? s.focusNode.parentElement : s.focusNode; if (n?.getBoundingClientRect) r = n.getBoundingClientRect(); }
    const v = body.getBoundingClientRect();
    if (r.bottom > v.bottom - 8) body.scrollTop += r.bottom - v.bottom + 28; else if (r.top < v.top) body.scrollTop -= v.top - r.top + 12;
  }

  // ----- changes and undo -----
  function changed() {
    dirty = true;
    clearTimeout(timer);
    timer = setTimeout(flush, wait);
  }
  function flush() {
    clearTimeout(timer);
    if (!dirty) return;
    dirty = false;
    onChange(cleanBlocks(doc));
  }
  function record(typing) {
    const now = Date.now(), sel = selection() || last;
    const join = typing && at > 0 && now - typedAt < 900 && history[at].typing && history[at].doc.length === doc.length;
    typedAt = typing ? now : 0;
    history = history.slice(0, at + 1);
    if (join) history[at] = { doc, sel, typing: true }; else { history.push({ doc, sel, typing }); at++; }
    if (history.length > 200) { history.shift(); at--; }
  }
  /** Replaces the text: draws it, puts the caret there and remembers it for undo. */
  function apply(next, sel) {
    if (at >= 0) history[at].sel = selection() || last || history[at].sel;
    doc = next.length ? next.map(cleanBlock) : [{ t: 'p', r: [] }];
    draw();
    select(sel);
    record(false);
    reveal();
    changed();
    state();
  }
  function travel(d) {
    if (at + d < 0 || at + d >= history.length) return;
    at += d;
    doc = history[at].doc;
    typedAt = 0;
    draw();
    select(history[at].sel || end());
    reveal();
    changed();
    state();
  }

  // ----- editing the blocks -----
  const cut = (s, e) => {   // the text without what's between two points
    const joined = { ...doc[s.b], r: [...sliceRuns(doc[s.b].r, 0, s.o), ...sliceRuns(doc[e.b].r, e.o)] };
    return [...doc.slice(0, s.b), joined, ...doc.slice(e.b + 1)];
  };
  const piece = (s, e) => doc.slice(s.b, e.b + 1).map((b, i, all) => ({ ...b, r: sliceRuns(b.r, i === 0 ? s.o : 0, i === all.length - 1 ? e.o : Infinity) }));
  const runAt = (b, o) => { let n = 0; for (const x of doc[b].r) { n += x.s.length; if (o <= n) return x; } return doc[b].r[doc[b].r.length - 1] || null; };
  /** Formatting that typing at a point takes on: the text before it, but not a link you're at the end of. */
  function marksAt({ b, o }) {
    const x = o === 0 ? doc[b].r[0] : runAt(b, o);
    if (!x) return {};
    const { s, ...m } = x;
    if (m.a && !insideLink(b, o)) delete m.a;
    return m;
  }
  function linkRange(b, o) {   // the whole link around a point: [from, to, url]
    let n = 0, from = null, url = '';
    for (const x of [...doc[b].r, { s: '', a: '' }]) {
      if (from != null && (x.a || '') !== url) { if (o >= from && o <= n) return [from, n, url]; from = null; }
      if (x.a && from == null) { from = n; url = x.a; }
      n += x.s.length;
    }
    return null;
  }
  const insideLink = (b, o) => { const l = linkRange(b, o); return Boolean(l && o > l[0] && o < l[1]); };

  function insert(text) {
    const sel = selection() || last || caret(end().b, end().o), [s, e] = ordered(sel), m = marksAt(s);
    const next = cut(s, e);
    next[s.b] = { ...next[s.b], r: cleanRuns([...sliceRuns(next[s.b].r, 0, s.o), { ...m, s: text }, ...sliceRuns(next[s.b].r, s.o)]) };
    apply(next, { b: s.b, o: s.o + text.length });
  }
  function enter() {
    const [s, e] = ordered(selection() || last);
    autolink(s);
    const next = cut(s, e), b = next[s.b];
    if (isListType(b.t) && !b.r.length) {   // Return on an empty item leaves the list, a level at a time
      next[s.b] = b.l ? { ...b, l: b.l - 1 } : { t: 'p', r: [] };
      return apply(next, { b: s.b, o: 0 });
    }
    const left = { ...b, r: sliceRuns(b.r, 0, s.o) }, right = { ...b, r: sliceRuns(b.r, s.o) };
    if (/^h/.test(b.t)) { if (!right.r.length) right.t = 'p'; else if (!left.r.length) left.t = 'p'; }
    next.splice(s.b, 1, left, right);
    apply(next, { b: s.b + 1, o: 0 });
  }
  function joinBack(b) {   // Backspace at the start of a line
    const x = doc[b], next = [...doc];
    if (isListType(x.t)) { next[b] = x.l ? { ...x, l: x.l - 1 } : { t: 'p', r: x.r }; return apply(next, { b, o: 0 }); }
    if (x.t !== 'p') { next[b] = { t: 'p', r: x.r }; return apply(next, { b, o: 0 }); }
    if (!b) return;
    const p = doc[b - 1];
    if (isBlank(p)) { next.splice(b - 1, 1); return apply(next, { b: b - 1, o: 0 }); }
    next.splice(b - 1, 2, { ...p, r: [...p.r, ...x.r] });
    apply(next, { b: b - 1, o: blockLength(p) });
  }
  function joinNext(b) {   // forward delete at the end of a line
    if (b + 1 >= doc.length) return;
    const next = [...doc], o = blockLength(doc[b]);
    next.splice(b, 2, isBlank(doc[b]) ? doc[b + 1] : { ...doc[b], r: [...doc[b].r, ...doc[b + 1].r] });
    apply(next, { b, o });
  }
  function remove() { const [s, e] = ordered(selection() || last); apply(cut(s, e), s); }

  /** Changes the runs between two points. */
  function format(s, e, fn) {
    return doc.map((b, i) => {
      if (i < s.b || i > e.b) return b;
      const from = i === s.b ? s.o : 0, to = i === e.b ? e.o : blockLength(b);
      return { ...b, r: cleanRuns([...sliceRuns(b.r, 0, from), ...sliceRuns(b.r, from, to).map(fn), ...sliceRuns(b.r, to)]) };
    });
  }
  function toggleMark(k) {
    const sel = selection() || last;
    if (!sel) return;
    const [s, e] = ordered(sel);
    if (collapsed(sel)) return holdMark(k, s);
    const runs = piece(s, e).flatMap(b => b.r), on = runs.length > 0 && runs.every(x => x[k] || !x.s.trim());
    apply(format(s, e, x => ({ ...x, [k]: on ? undefined : true })), sel);
  }
  /** Nothing selected: what's typed next gets the formatting (or loses it). */
  function holdMark(k, p) {
    const now = held(p) || marksAt(p), m = { ...now, [k]: now[k] ? undefined : true };
    const d = body.children[p.b];
    read();
    draw();   // drops an earlier placeholder that wasn't used
    const line = body.children[p.b] || d;
    let node = document.createTextNode(ZW);
    const text = node;
    for (const tag of markTags(m).reverse()) { const w = document.createElement(tag); w.append(node); node = w; }
    if (m.a) { const w = document.createElement('a'); w.href = m.a; w.append(node); node = w; }
    splitAt(line, p.o).before(node);
    line.querySelector('br[data-fill]')?.remove();
    line._key = null;
    document.getSelection().collapse(text, 1);
    last = caret(p.b, p.o);
    number();
    state();
  }
  /** The formatting of an unused placeholder the caret is in. */
  function held() {
    const s = document.getSelection(), n = s?.focusNode;
    if (!n || n.nodeType !== 3 || n.data !== ZW || !body.contains(n)) return null;
    const m = {};
    for (let x = n.parentNode; x && x.className !== 'ne-b'; x = x.parentNode) { if (TAGS[x.tagName]) m[TAGS[x.tagName]] = true; if (x.tagName === 'A') m.a = x.getAttribute('href'); }
    return m;
  }
  /** An empty text node at an offset, directly in the line (splitting the formatting around it). */
  function splitAt(line, o) {
    const mark = document.createTextNode('');
    if (!o) { line.prepend(mark); return mark; }
    const b = doc[[...body.children].indexOf(line)];
    const draw2 = runs => [...drawBlock({ t: 'p', r: runs }).childNodes].filter(n => !(n.tagName === 'BR'));
    line.replaceChildren(...draw2(sliceRuns(b.r, 0, o)), mark, ...draw2(sliceRuns(b.r, o)));
    return mark;
  }
  function setType(t) {
    const sel = selection() || last;
    if (!sel) return;
    const [s, e] = ordered(sel), all = doc.slice(s.b, e.b + 1).every(b => b.t === t);
    apply(doc.map((b, i) => (i < s.b || i > e.b ? b : all && t !== 'p' ? { t: 'p', r: b.r } : { t, l: isListType(b.t) ? b.l : 0, r: b.r })), sel);
  }
  function indent(d) {
    const sel = selection() || last;
    if (!sel) return;
    const [s, e] = ordered(sel), next = [...doc];
    for (let i = s.b; i <= e.b; i++) {
      const b = next[i];
      if (!isListType(b.t)) continue;
      const prev = next[i - 1], most = prev && isListType(prev.t) ? Math.min(MAX_LEVEL, (prev.l || 0) + 1) : 0;
      next[i] = { ...b, l: Math.max(0, d > 0 ? Math.max(b.l || 0, Math.min(most, (b.l || 0) + 1)) : (b.l || 0) - 1) };
    }
    if (!sameBlocks(next.map(cleanBlock), doc)) apply(next, sel);
  }
  function setLink(raw) {
    const sel = last, url = raw ? cleanLink(raw) : '';
    if (!sel || (raw && !url)) return false;
    let [s, e] = ordered(sel);
    if (collapsed(sel)) {
      const l = linkRange(s.b, s.o);
      if (l) { e = { b: s.b, o: l[1] }; s = { b: s.b, o: l[0] }; } else if (url) {
        const text = String(raw).trim(), next = [...doc], b = doc[s.b], { a, ...m } = marksAt(s);
        next[s.b] = { ...b, r: [...sliceRuns(b.r, 0, s.o), { ...m, s: text, a: url }, ...sliceRuns(b.r, s.o)] };
        body.focus({ preventScroll: true });
        apply(next, { b: s.b, o: s.o + text.length });
        return true;
      }
    }
    body.focus({ preventScroll: true });
    apply(format(s, e, ({ a, ...x }) => (url ? { ...x, a: url } : x)), sel);
    return true;
  }
  /** A web address you just finished typing becomes a link. */
  function autolink({ b, o }) {
    const text = blockText(doc[b]).slice(0, o), word = text.match(/(?:^|\s)((?:https?:\/\/|www\.)[^\s]+[^\s.,;:!?)\]'"])$/i)?.[1];
    if (!word || linkRange(b, o)) return false;
    const url = cleanLink(word);
    if (!url) return false;
    doc = format({ b, o: o - word.length }, { b, o }, x => ({ ...x, a: url }));
    return true;
  }
  /** "- ", "1. " and "# " at the start of a line start a list or a heading. */
  function shorthand({ b, o }) {
    const x = doc[b], head = blockText(x).slice(0, o);
    const t = x.t === 'p' && ({ '- ': 'ul', '* ': 'ul', '• ': 'ul', '1. ': 'ol', '1) ': 'ol', '# ': 'h1', '## ': 'h2', '### ': 'h3' })[head];
    if (!t) return false;
    apply(doc.map((y, i) => (i === b ? { t, r: sliceRuns(y.r, o) } : y)), { b, o: 0 });
    return true;
  }
  function insertBlocks(list) {
    if (!list.length) return;
    const [s, e] = ordered(selection() || last || caret(end().b, end().o)), next = cut(s, e), b = next[s.b];
    const left = sliceRuns(b.r, 0, s.o), right = sliceRuns(b.r, s.o), n = list.length;
    if (n === 1 && (list[0].t === 'p' || left.length || right.length)) {
      next[s.b] = { ...b, r: [...left, ...list[0].r, ...right] };
      return apply(next, { b: s.b, o: s.o + blockLength(list[0]) });
    }
    const put = list.map(x => ({ ...x }));
    if (left.length) { if (put[0].t === 'p') put[0] = { ...b, r: [...left, ...put[0].r] }; else put.unshift({ ...b, r: left }); }
    const z = put.length - 1, o = blockLength(put[z]);
    put[z] = { ...put[z], r: [...put[z].r, ...right] };
    next.splice(s.b, 1, ...put);
    apply(next, { b: s.b + z, o });
  }

  // ----- events -----
  body.addEventListener('beforeinput', e => {
    const t = e.inputType;
    if (t === 'historyUndo' || t === 'historyRedo') { e.preventDefault(); travel(t === 'historyUndo' ? -1 : 1); return; }
    if (composing || t === 'insertCompositionText') return;
    const sel = selection();
    if (!sel) return;
    const [s, f] = ordered(sel), range = !collapsed(sel);
    const stop = fn => { e.preventDefault(); fn(); };
    if (t === 'insertParagraph') return stop(enter);
    if (t === 'insertLineBreak') return stop(() => insert('\n'));
    if (t === 'insertFromPaste' || t === 'insertFromDrop' || t === 'insertFromYank' || t === 'insertFromPasteAsQuotation') {
      const d = e.dataTransfer;
      return stop(() => { if (t === 'insertFromDrop' && d) paste(d); });
    }
    const mark = { formatBold: 'b', formatItalic: 'i', formatUnderline: 'u', formatStrikeThrough: 'k' }[t];
    if (mark) return stop(() => toggleMark(mark));
    if (t.startsWith('format')) return e.preventDefault();
    if (t.startsWith('delete')) {
      if (range) return stop(remove);
      if (/Backward$/.test(t) && s.o === 0) return stop(() => joinBack(s.b));
      if (/Forward$/.test(t) && s.o === blockLength(doc[s.b])) return stop(() => joinNext(s.b));
      return;
    }
    if (t === 'insertText' && e.data != null) {
      if (s.b !== f.b) return stop(() => insert(e.data));
      // Typing just after a link isn't part of it.
      if (!range && !held()) { const l = linkRange(s.b, s.o); if (l && (s.o === l[1] || s.o === l[0])) return stop(() => insert(e.data)); }
    }
  });
  body.addEventListener('input', e => {
    if (composing) return;
    typed(e.inputType === 'insertText' ? e.data : null);
  });
  function typed(data) {
    read();
    changed();
    const sel = selection();
    if (sel) last = sel;
    record(true);
    if (data?.endsWith(' ') && sel && collapsed(sel)) {   // (phone keyboards put in a whole word with its space)
      if (shorthand(sel.a)) return;
      if (autolink({ b: sel.a.b, o: sel.a.o - 1 })) { draw(); select(sel); record(false); }
    }
    state();
  }
  body.addEventListener('compositionstart', () => { const s = selection(); if (s && s.a.b !== s.f.b) remove(); composing = true; });
  body.addEventListener('compositionend', () => { composing = false; typed(null); });
  body.addEventListener('blur', () => { if (!composing) flush(); });

  function copy(e) {
    const sel = selection();
    if (!sel || collapsed(sel)) return false;
    const [s, f] = ordered(sel), p = piece(s, f);
    if (p.length === 1) p[0] = { t: 'p', r: p[0].r };   // part of a line is just text
    e.clipboardData.setData('text/html', blocksHtml(p));
    e.clipboardData.setData('text/plain', p.map(blockText).join('\n'));
    e.preventDefault();
    return true;
  }
  body.addEventListener('copy', copy);
  body.addEventListener('cut', e => { if (copy(e)) remove(); });
  function paste(data) {
    const html = data.getData('text/html'), text = data.getData('text/plain');
    const sel = selection() || last, url = /^\S+$/.test(text.trim()) && /^(https?:\/\/|www\.)/i.test(text.trim()) ? cleanLink(text) : '';
    if (url && sel && !collapsed(sel) && sel.a.b === sel.f.b) { last = sel; setLink(url); return; }
    if (url) { insertBlocks([{ t: 'p', r: [{ s: text.trim(), a: url }] }]); return; }
    const rich = html ? fromHtml(html) : [];
    insertBlocks(rich.length ? rich : fromText(text));
  }
  body.addEventListener('paste', e => { e.preventDefault(); if (e.clipboardData) paste(e.clipboardData); });

  body.addEventListener('keydown', e => {
    if (e.isComposing) return;
    const cmd = mac ? e.metaKey : e.ctrlKey, k = e.key.toLowerCase();
    const run = fn => { e.preventDefault(); e.stopPropagation(); fn(); };
    if (e.key === 'Tab' && !e.metaKey && !e.ctrlKey && !e.altKey) {
      const sel = selection();
      if (!sel) return;
      const [s, f] = ordered(sel);
      if (doc.slice(s.b, f.b + 1).some(b => isListType(b.t))) return run(() => indent(e.shiftKey ? -1 : 1));
      if (!e.shiftKey) run(() => insert('\t'));   // Shift+Tab leaves the note
      return;
    }
    if (!cmd) return;
    if (e.altKey) { const t = { Digit0: 'p', Digit1: 'h1', Digit2: 'h2', Digit3: 'h3' }[e.code]; if (t) run(() => setType(t)); return; }
    if (k === 'z') return run(() => travel(e.shiftKey ? 1 : -1));
    if (k === 'y' && !mac) return run(() => travel(1));
    if (!e.shiftKey) { if (k === 'b' || k === 'i' || k === 'u') run(() => toggleMark(k)); return; }
    if (k === 'x') run(() => toggleMark('k'));
    else if (k === 'h') run(() => toggleMark('m'));
    else if (k === 'k') run(openLink);
    else if (e.code === 'Digit7') run(() => setType('ol'));
    else if (e.code === 'Digit8') run(() => setType('ul'));
  });

  // The toolbar keeps the selection in the text.
  bar.addEventListener('mousedown', e => { if (e.target.closest('button')) e.preventDefault(); });
  const back = () => { if (document.activeElement !== body) { body.focus({ preventScroll: true }); select(last || end()); } };
  bar.addEventListener('click', e => {
    const c = e.target.closest('[data-cmd]')?.dataset.cmd;
    if (!c) return;
    if (c === 'link') return openLink();
    back();
    if (MARKS.includes(c)) toggleMark(c);
    else if (c === 'ul' || c === 'ol') setType(c);
    else indent(c === 'in' ? 1 : -1);
  });
  styleSel.addEventListener('change', () => { const t = styleSel.value; back(); const [s, e] = ordered(selection() || last); if (doc.slice(s.b, e.b + 1).some(b => b.t !== t)) setType(t); });

  // Links: a small box by the text with the address, shown for the link the caret is in or a new one.
  let linkOpen = false;
  function openLink() { back(); linkOpen = true; state(); linkInput.focus(); linkInput.select(); }
  function placeLink(url) {
    linkBox.hidden = false;
    if (document.activeElement !== linkInput) linkInput.value = url;
    linkBox.querySelector('[data-link=open]').hidden = linkBox.querySelector('[data-link=remove]').hidden = !url;
    const s = document.getSelection(), host2 = el.getBoundingClientRect();
    let r = s.rangeCount && body.contains(s.focusNode) ? s.getRangeAt(0).getBoundingClientRect() : null;
    if (r && !r.height) { const n = s.focusNode.nodeType === 3 ? s.focusNode.parentElement : s.focusNode; r = n.getBoundingClientRect(); }
    if (r) {
      linkBox.style.top = `${Math.min(r.bottom - host2.top + 6, host2.height - 46)}px`;
      linkBox.style.left = `${Math.max(0, Math.min(r.left - host2.left, host2.width - linkBox.offsetWidth - 4))}px`;
    }
  }
  linkBox.addEventListener('submit', e => { e.preventDefault(); if (!linkInput.value.trim() || setLink(linkInput.value)) { linkOpen = false; back(); state(); } else linkInput.select(); });
  linkBox.addEventListener('mousedown', e => { if (e.target.closest('button')) e.preventDefault(); });
  linkBox.addEventListener('click', e => {
    const c = e.target.closest('[data-link]')?.dataset.link, l = last && linkRange(last.f.b, last.f.o);
    if (c === 'open' && l) onOpen(l[2]);
    if (c === 'remove') { setLink(''); linkOpen = false; state(); }
  });
  linkInput.addEventListener('keydown', e => { e.stopPropagation(); if (e.key === 'Escape') { linkOpen = false; back(); state(); } });
  linkInput.addEventListener('blur', () => setTimeout(() => { if (!linkBox.contains(document.activeElement)) { linkOpen = false; state(); } }, 0));
  body.addEventListener('click', e => {
    const a = e.target.closest('a');
    if (!a) return;
    e.preventDefault();
    if (mac ? e.metaKey : e.ctrlKey) onOpen(cleanLink(a.getAttribute('href')));
  });

  /** The toolbar shows what the caret is in. */
  function state() {
    const sel = selection() || last;
    if (!sel || !doc[sel.a.b] || !doc[sel.f.b]) { linkBox.hidden = true; return; }
    const [s, e] = ordered(sel), types = new Set(doc.slice(s.b, e.b + 1).map(b => b.t));
    const h = held(), runs = collapsed(sel) ? [h || marksAt(s)] : piece(s, e).flatMap(b => b.r).filter(x => x.s.trim());
    const link = collapsed(sel) ? linkRange(s.b, s.o) : null;
    for (const btn of bar.querySelectorAll('[data-cmd]')) {
      const c = btn.dataset.cmd;
      const on = MARKS.includes(c) ? runs.length > 0 && runs.every(x => x[c]) : c === 'ul' || c === 'ol' ? types.size === 1 && types.has(c) : c === 'link' ? Boolean(link) : false;
      btn.setAttribute('aria-pressed', on);
      if (c === 'in' || c === 'out') btn.disabled = ![...types].some(isListType);
    }
    const t = types.size === 1 ? [...types][0] : '';
    styleSel.value = isListType(t) ? 'p' : t;
    const inBox = linkBox.contains(document.activeElement);
    if (linkOpen || inBox || (link && document.activeElement === body)) placeLink(link ? link[2] : ''); else linkBox.hidden = true;
  }
  const onSelection = () => {
    if (composing) return;
    const s = selection();
    if (s) { last = s; state(); } else if (!linkBox.contains(document.activeElement)) linkBox.hidden = true;
  };
  document.addEventListener('selectionchange', onSelection);

  // ----- from outside -----
  /** Shows other text (another note, or a change from another device), keeping the caret in the same words if it can. */
  function setBlocks(list) {
    const next = cleanBlocks(list);
    if (!next.length) next.push({ t: 'p', r: [] });
    clearTimeout(timer);
    dirty = false;
    if (sameBlocks(next, doc) && at >= 0) return;
    const focused = document.activeElement === body, sel = focused ? selection() : null;
    const to = new Map(matches(doc.map(blockKey), next.map(blockKey)));
    const move = p => {
      for (let b = p.b; b >= 0; b--) if (to.has(b)) return b === p.b ? { b: to.get(b), o: p.o } : { b: Math.min(next.length - 1, to.get(b) + p.b - b), o: p.o };
      return p;
    };
    const fit = p => { const b = Math.min(p.b, next.length - 1); return { b, o: Math.min(p.o, blockLength(next[b])) }; };
    doc = next;
    draw();
    history = [{ doc, sel: null }]; at = 0; typedAt = 0; last = null;
    if (sel) select({ a: fit(move(sel.a)), f: fit(move(sel.f)) });
    state();
  }
  setBlocks(blocks);
  if (at < 0) { doc = [{ t: 'p', r: [] }]; draw(); history = [{ doc, sel: null }]; at = 0; }

  return {
    el, body, setBlocks, flush, selection, select, undo: () => travel(-1), redo: () => travel(1),
    get blocks() { return cleanBlocks(doc); },
    get text() { return textOf(doc); },
    get dirty() { return dirty; },
    get composing() { return composing; },
    focus(p) { body.focus({ preventScroll: true }); select(p === 'start' ? { b: 0, o: 0 } : p || last || end()); },
    destroy() { flush(); document.removeEventListener('selectionchange', onSelection); el.remove(); },
  };
}


const post = m => webkit.messageHandlers.note.postMessage(m);
let open = null;   // { id, docRev: the synced version of the note its text came from, editor }
window.cadence = {
  show({ id, rich, body, docRev, font, size, focus }) {
    document.documentElement.style.setProperty('--font', font ? JSON.stringify(font) : '-apple-system');
    const blocks = noteBlocks({ rich, body });
    if (open && open.id !== id) { open.editor.destroy(); open = null; }
    if (!open) {
      const mine = open = { id, docRev };
      mine.editor = createNoteEditor(document.body, { blocks, wait: 150, onOpen: url => post({ type: 'open', url }),
        onChange: b => post({ type: 'change', id, blocks: JSON.stringify(b), docRev: mine.docRev || '' }) });
    } else if (!open.editor.dirty && !open.editor.composing) {
      open.docRev = docRev;
      if (!sameBlocks(open.editor.blocks, blocks)) open.editor.setBlocks(blocks);
    }
    open.editor.body.style.fontSize = size ? size + 'px' : '';
    if (focus) open.editor.focus('start');
  },
  focus() { open?.editor.focus('start'); },
  flush() { open?.editor.flush(); return true; },
};
post({ type: 'ready' });
</script></body></html>
"""#
}
