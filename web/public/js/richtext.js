// Rich text for notes. A note's formatted text is a flat list of blocks (one per paragraph), stored as `rich` on the note
// next to `body`, which stays its plain text (search, previews, older apps):
//   { t: 'p' | 'h1' | 'h2' | 'h3' | 'ul' | 'ol', l: 1…8 (how far a list item is indented; left out at 0), r: [run…] }
//   run: { s: text, b, i, u, k (strikethrough), m (highlight): true, a: link }
// Used by the website, the server (Google Docs sync) and, embedded by scripts/embed-note-editor.mjs, the Mac and iPhone apps.
// Same shape as RichBlock / RichRun in Swift. No imports, so it can be embedded as it is.

export const BLOCK_TYPES = ['p', 'h1', 'h2', 'h3', 'ul', 'ol'];
export const MARKS = ['b', 'i', 'u', 'k', 'm'];
export const MAX_LEVEL = 8;
export const isListType = t => t === 'ul' || t === 'ol';

/** Links only go to the web or an email address; anything else (javascript:, file:…) is dropped. "example.com" gets https://. */
export function cleanLink(raw) {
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
export function cleanRuns(runs) {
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

export function cleanBlock(b) {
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
export const cleanBlocks = blocks => (Array.isArray(blocks) ? blocks : []).map(cleanBlock);

export const blockText = b => b.r.map(x => x.s).join('');
export const blockLength = b => b.r.reduce((n, x) => n + x.s.length, 0);
export const isBlank = b => b.t === 'p' && !b.r.length;
/** Equal keys = the same paragraph, formatting included. */
export const blockKey = b => JSON.stringify([b.t, b.l || 0, b.r.map(x => [x.s, MARKS.map(k => (x[k] ? 1 : 0)).join(''), x.a || ''])]);
export const sameBlocks = (a, b) => a.length === b.length && a.every((x, i) => blockKey(x) === blockKey(b[i]));

/** Without the empty lines at the end (Google Docs always ends with a paragraph, which isn't worth syncing). */
export function trimEnd(blocks) {
  let n = blocks.length;
  while (n && isBlank(blocks[n - 1])) n--;
  return n === blocks.length ? blocks : blocks.slice(0, n);
}

export const textOf = blocks => trimEnd(blocks).map(blockText).join('\n');
export const fromText = text => (text ? cleanText(text).split('\n').map(s => ({ t: 'p', r: s ? [{ s }] : [] })) : []);
/** A note's blocks: its formatted text, or its plain text if it has none (notes from before formatting). */
export const noteBlocks = n => (Array.isArray(n?.rich) ? cleanBlocks(n.rich) : fromText(n?.body || ''));

// ---------- splitting and joining (offsets count characters in a block's text) ----------
export function sliceRuns(runs, from, to = Infinity) {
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
export function matches(a, b) {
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
export function hunks(a, b) {
  const out = [];
  let i = 0, j = 0;
  for (const [x, y] of [...matches(a, b), [a.length, b.length]]) {
    if (x > i || y > j) out.push([i, x, j, y]);
    i = x + 1; j = y + 1;
  }
  return out;
}

/** The paragraphs both have: what to call "before" when it isn't known what the two had in common. */
export const commonBlocks = (a, b) => matches(a.map(blockKey), b.map(blockKey)).map(([i]) => a[i]);

/** Every character with its formatting, so two versions of a paragraph can be compared. */
const cells = b => b.r.flatMap(({ s, ...m }) => Array.from(s, c => ({ s: c, ...m })));
const cellKey = c => c.s + MARKS.map(k => (c[k] ? 1 : 0)).join('') + (c.a || '');
/** Two edits of one paragraph as one, or null when they touch the same words. */
export function mergeBlock(base, ours, theirs) {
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
export function merge3(base, ours, theirs) {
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
export function reformat(text, formatted) {
  const plain = fromText(text), out = [...plain];
  for (const [i, j] of matches(plain.map(blockText), formatted.map(blockText))) out[i] = formatted[j];
  return out;
}

// ---------- numbering (1. a. i. by level, like Google Docs) ----------
const roman = n => [[1000, 'm'], [900, 'cm'], [500, 'd'], [400, 'cd'], [100, 'c'], [90, 'xc'], [50, 'l'], [40, 'xl'], [10, 'x'], [9, 'ix'], [5, 'v'], [4, 'iv'], [1, 'i']]
  .reduce((s, [v, c]) => { while (n >= v) { s += c; n -= v; } return s; }, '');
const letters = n => { let s = ''; for (; n > 0; n = Math.floor((n - 1) / 26)) s = String.fromCharCode(97 + ((n - 1) % 26)) + s; return s; };
/** The marker before each block ("•", "2.", "b.") or "" for text that isn't in a list. */
export function markers(blocks) {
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
export function runsHtml(runs) {
  return runs.map(x => {
    let h = escHtml(x.s).replace(/\n/g, '<br>');
    for (const [k, tag] of [['m', 'mark'], ['k', 's'], ['u', 'u'], ['i', 'i'], ['b', 'b']]) if (x[k]) h = `<${tag}>${h}</${tag}>`;
    return x.a ? `<a href="${escHtml(x.a)}">${h}</a>` : h;
  }).join('');
}
export function blocksHtml(blocks) {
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
