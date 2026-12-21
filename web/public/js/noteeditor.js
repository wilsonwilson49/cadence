// The rich text editor for notes: a toolbar and an editable page over a list of blocks (richtext.js).
// Plain typing is the browser's own, read back after each key (so input methods, dictation and spelling fixes work);
// everything that changes the structure (Return, lists, headings, formatting, pasting, undo) works on the blocks and is
// drawn from them, so it behaves the same in every browser. The Mac and iPhone apps show this same editor in a web view
// (scripts/embed-note-editor.mjs copies this file into them), so keep it free of anything but richtext.js.
import {
  MARKS, MAX_LEVEL, isListType, cleanLink, cleanBlock, cleanBlocks, cleanRuns, blockText, blockLength, blockKey, isBlank, sameBlocks,
  fromText, textOf, sliceRuns, matches, markers, blocksHtml,
} from './richtext.js';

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
export function fromHtml(html) {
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
export function createNoteEditor(host, { blocks = [], onChange = () => {}, onOpen = url => window.open(url, '_blank', 'noopener'), placeholder = 'Write anything…', wait = 300 } = {}) {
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
