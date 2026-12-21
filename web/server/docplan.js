// Google Docs ↔ note blocks (public/js/richtext.js), without any network or database.
//   readDoc(document)      what a Google Doc says, as blocks, and what's in it that a note can't show
//   planEdits(doc, blocks) the smallest set of batchUpdate requests that makes the doc say `blocks`
// Rules kept here: paragraphs that already match are never touched, so their fonts, colours, comments and the like stay;
// tables, images and anything else a note can't show are never deleted; and indexes always obey the Docs API
// (positions are UTF-16 units, the last newline and the one before a table can't be removed, and so on).
import { MARKS, isListType, cleanLink, blockKey, blockText, cleanBlock, isBlank, hunks, trimEnd } from '../public/js/richtext.js';

const ORDERED = new Set(['DECIMAL', 'ZERO_DECIMAL', 'UPPER_ALPHA', 'ALPHA', 'UPPER_ROMAN', 'ROMAN']);
const TYPE_OF = { TITLE: 'h1', SUBTITLE: 'h2', HEADING_1: 'h1', HEADING_2: 'h2', HEADING_3: 'h3', HEADING_4: 'h3', HEADING_5: 'h3', HEADING_6: 'h3' };
const STYLE_OF = { p: 'NORMAL_TEXT', h1: 'HEADING_1', h2: 'HEADING_2', h3: 'HEADING_3', ul: 'NORMAL_TEXT', ol: 'NORMAL_TEXT' };
const PRESET = { ul: 'BULLET_DISC_CIRCLE_SQUARE', ol: 'NUMBERED_DECIMAL_ALPHA_ROMAN' };
const FIELD = { b: 'bold', i: 'italic', u: 'underline', k: 'strikethrough', m: 'backgroundColor' };
const HIGHLIGHT = { color: { rgbColor: { red: 1, green: 0.93, blue: 0.55 } } };
const NAMES = {
  table: ['a table', 'tables'], image: ['an image', 'images'], tableOfContents: ['a table of contents', 'tables of contents'], footnote: ['a footnote', 'footnotes'],
  equation: ['an equation', 'equations'], horizontalRule: ['a horizontal line', 'horizontal lines'], pageBreak: ['a page break', 'page breaks'], chip: ['a smart chip', 'smart chips'],
  suggestion: ['a suggested edit', 'suggested edits'], tab: ['another tab', 'other tabs'], other: ['something else', 'other things'],
};
const KIND = {
  inlineObjectElement: 'image', footnoteReference: 'footnote', equation: 'equation', horizontalRule: 'horizontalRule', pageBreak: 'pageBreak', columnBreak: 'pageBreak',
  person: 'chip', richLink: 'chip', dateElement: 'chip', dropdown: 'chip', autoText: 'chip',
};

const isWhite = c => { const x = c?.color?.rgbColor; return !c?.color || (x && (x.red ?? 0) > 0.99 && (x.green ?? 0) > 0.99 && (x.blue ?? 0) > 0.99); };
function marksOf(style = {}) {
  const m = {};
  if (style.bold) m.b = true;
  if (style.italic) m.i = true;
  if (style.strikethrough) m.k = true;
  if (!isWhite(style.backgroundColor)) m.m = true;
  const a = cleanLink(style.link?.url);
  if (a) m.a = a; else if (style.underline && !style.link) m.u = true;
  return m;
}

/** The doc's body as units (one per paragraph, table…). Each paragraph has its block and every character's index. */
export function readDoc(document) {
  const tab = document.tabs?.[0]?.documentTab ?? document;
  const lists = tab.lists ?? {}, found = {};
  const note = k => { found[k] = (found[k] || 0) + 1; };
  const units = (tab.body?.content ?? []).map(el => {
    const start = el.startIndex ?? 0, end = el.endIndex;
    if (!el.paragraph) {
      if (el.table) note('table'); else if (el.tableOfContents) note('tableOfContents'); else if (!el.sectionBreak) note('other');
      return { other: true, start, end };
    }
    const { elements = [], paragraphStyle = {}, bullet } = el.paragraph;
    const cells = [], runs = [];
    for (const x of elements) {
      const at = x.startIndex ?? start, len = Math.min(x.endIndex ?? at, end - 1) - at;   // without the newline
      const t = x.textRun;
      if (!t || t.suggestedInsertionIds?.length) {
        const kind = t ? 'suggestion' : KIND[Object.keys(KIND).find(k => x[k])] ?? 'other';
        note(kind);
        if (len > 0) cells.push({ obj: true, len });
        continue;
      }
      if (t.suggestedDeletionIds?.length) note('suggestion');
      const marks = marksOf(t.textStyle), linked = Boolean(t.textStyle?.link);
      let text = t.content ?? '';
      if (at + text.length === end && text.endsWith('\n')) text = text.slice(0, -1);
      for (const ch of text) cells.push({ s: ch, len: ch.length, marks, linked });
      runs.push({ ...marks, s: text });
    }
    const floating = el.paragraph.positionedObjectIds ?? [];   // images anchored to this paragraph
    for (const _ of floating) note('image');
    const named = paragraphStyle.namedStyleType || 'NORMAL_TEXT';
    let t = TYPE_OF[named] || 'p', l = 0;
    if (bullet) {
      l = bullet.nestingLevel ?? 0;
      t = ORDERED.has(lists[bullet.listId]?.listProperties?.nestingLevels?.[l]?.glyphType) ? 'ol' : 'ul';
    }
    const text = cells.filter(c => !c.obj);
    return {
      start, end, cells, named, listId: bullet?.listId ?? null, objects: cells.length > text.length || floating.length > 0,
      pageBreak: Boolean(paragraphStyle.pageBreakBefore), block: cleanBlock({ t, l, r: runs }),
    };
  });
  // Lines that are there only because of something a note can't show: an image on its own line, the blank line before a table.
  units.forEach((u, i) => {
    if (u.other) return;
    const next = units[i + 1];
    u.last = !next;
    u.beforeOther = Boolean(next?.other);
    u.hidden = !blockText(u.block) && (u.objects || (u.beforeOther && isBlank(u.block)));
  });
  let shown = units.filter(u => !u.other && !u.hidden);
  shown = shown.slice(0, trimEnd(shown.map(u => u.block)).length);
  if (document.tabs?.length > 1) found.tab = document.tabs.length - 1;
  const kept = Object.entries(found).map(([k, n]) => (n === 1 ? NAMES[k][0] : `${k === 'tab' ? '' : `${n} `}${NAMES[k][1]}`));
  return { units, shown, blocks: shown.map(u => u.block), kept, revisionId: document.revisionId, title: document.title ?? '' };
}

// ---------- lining the two up ----------
const words = s => s.match(/[\p{L}\p{N}\p{M}_]+|\s|[^\p{L}\p{N}_\s][\p{M}\ufe0f]*(?:\u200d.[\p{M}\ufe0f]*)*/gu) ?? [];
/** How alike two paragraphs' texts are, 0…1. */
function likeness(a, b) {
  const x = blockText(a), y = blockText(b);
  if (x === y) return 1;
  const p = words(x), q = words(y);
  if (!p.length || !q.length) return 0;
  const count = new Map();
  for (const w of p) if (/\S/.test(w)) count.set(w, (count.get(w) || 0) + 1);
  let same = 0, total = 0;
  for (const w of p) if (/\S/.test(w)) total++;
  for (const w of q) if (/\S/.test(w)) { total++; const n = count.get(w) || 0; if (n) { same += 2; count.set(w, n - 1); } }
  return total ? same / total : 0;
}
/** Steps turning paragraphs `a` into `b`: [i, j] is the same paragraph (perhaps edited), [i, -1] removed, [-1, j] new. */
function align(a, b) {
  const steps = [], ka = a.map(blockKey), kb = b.map(blockKey);
  let i = 0;
  for (const [a1, a2, b1, b2] of [...hunks(ka, kb), [a.length, a.length, b.length, b.length]]) {
    for (let j = b1 - (a1 - i); i < a1; i++, j++) steps.push([i, j]);
    const n = a2 - a1, m = b2 - b1;
    i = a2;
    if (!n || !m) { for (let x = a1; x < a2; x++) steps.push([x, -1]); for (let y = b1; y < b2; y++) steps.push([-1, y]); continue; }
    if (n * m > 40_000) {   // a huge rewrite: pair them in order
      for (let k = 0; k < Math.max(n, m); k++) steps.push([k < n ? a1 + k : -1, k < m ? b1 + k : -1]);
      continue;
    }
    // Pair as many as possible, the most alike first choice; what's left over is removed or new.
    const w = m + 1, best = new Float64Array((n + 1) * w), score = new Float64Array(n * m);
    for (let x = n - 1; x >= 0; x--) for (let y = m - 1; y >= 0; y--) {
      score[x * m + y] = 0.01 + likeness(a[a1 + x], b[b1 + y]);
      best[x * w + y] = Math.max(best[(x + 1) * w + y], best[x * w + y + 1], score[x * m + y] + best[(x + 1) * w + y + 1]);
    }
    for (let x = 0, y = 0; x < n || y < m;) {
      if (x < n && y < m && best[x * w + y] === score[x * m + y] + best[(x + 1) * w + y + 1]) steps.push([a1 + x++, b1 + y++]);
      else if (x < n && (y >= m || best[x * w + y] === best[(x + 1) * w + y])) steps.push([a1 + x++, -1]);
      else steps.push([-1, b1 + y++]);
    }
  }
  return steps;
}

// ---------- planning ----------
const toDoc = s => s.replace(/\n/g, '\u000b');
const wantCells = b => b.r.flatMap(({ s, ...m }) => Array.from(toDoc(s), c => ({ s: c, len: c.length, want: m, was: null })));

export function planEdits(doc, blocks) {
  const target = trimEnd(blocks.map(cleanBlock)), { units, shown } = doc;
  const steps = align(shown.map(u => u.block), target);
  const byUnit = new Map(), before = new Map(), after = new Map();   // unit → its step; unit → new paragraphs next to it
  let blank = null;
  const kept = x => x && x[1] >= 0;
  const alike = (x, j) => kept(x) && isListType(target[j].t) && target[x[1]].t === target[j].t && (target[x[1]].l || 0) === (target[j].l || 0);
  for (let s = 0; s < steps.length;) {
    if (steps[s][0] >= 0) { byUnit.set(shown[steps[s][0]], steps[s][1]); s++; continue; }
    let e = s;
    while (e < steps.length && steps[e][0] < 0) e++;
    // New paragraphs in a row go after the one above them, except that list items right above a list like them join it.
    const p = steps[s - 1], n = steps[e], js = steps.slice(s, e).map(x => x[1]);
    let cut = js.length;
    if (kept(n)) { if (!kept(p)) cut = 0; else while (cut && alike(n, js[cut - 1]) && !alike(p, js[cut - 1])) cut--; }
    if (cut < js.length) before.set(shown[n[0]], js.slice(cut));
    if (cut) {
      const anchor = p ? shown[p[0]] : (blank = units.find(u => !u.other && !u.hidden) ?? units.findLast(u => !u.other));
      after.set(anchor, js.slice(0, cut));
    }
    s = e;
  }
  // An empty doc: the text goes in its one empty paragraph instead of after it.
  if (blank && !byUnit.has(blank) && isBlank(blank.block) && !blank.objects) { const [first, ...rest] = after.get(blank); byUnit.set(blank, first); after.set(blank, rest); }

  // The doc as it will be, and the text changes that get it there.
  const final = [], edits = [];   // edits in document order; sent last first, so earlier positions stay right
  const text = js => js.map(j => toDoc(blockText(target[j])));
  const fresh = (j, from) => final.push({ j, cells: wantCells(target[j]), from, isNew: true });
  units.forEach((u, k) => {
    if (u.other) { final.push({ other: true, len: u.end - u.start }); return; }
    const pre = before.get(u) ?? [], post = after.get(u) ?? [];
    if (pre.length) { edits.push({ at: u.start, put: `${text(pre).join('\n')}\n` }); for (const j of pre) fresh(j, u); }
    const j = byUnit.get(u);
    if (j === undefined) final.push({ cells: u.cells.map(c => ({ ...c, was: c.marks })), unit: u });
    else if (j < 0) {
      // The newline can go too, unless the doc has to keep it or something a note can't show is in the paragraph.
      if (!u.last && !u.beforeOther && !u.objects && !post.length) edits.push({ del: [u.start, u.end] });
      else {
        for (const r of textRanges(u, 0, Infinity)) edits.push({ del: r });
        final.push({ cells: u.cells.filter(c => c.obj), unit: u, clear: !u.objects });
      }
    } else final.push({ j, cells: editText(u, target[j], edits), unit: u });
    if (post.length) { edits.push({ at: u.end - 1, put: `\n${text(post).join('\n')}` }); for (const x of post) fresh(x, u); }
  });

  let at = units[0]?.start ?? 0;
  for (const f of final) {
    f.start = at;
    f.len = f.other ? f.len : f.cells.reduce((n, c) => n + c.len, 0) + 1;
    at += f.len;
  }
  const requests = edits.reverse().map(e => (e.del
    ? { deleteContentRange: { range: { startIndex: e.del[0], endIndex: e.del[1] } } }
    : { insertText: { location: { index: e.at }, text: e.put } }));
  for (const f of final) if (!f.other) paragraphStyle(f, target, requests);
  for (const f of final) if (!f.other && f.j !== undefined) textStyle(f, target[f.j], requests);
  bullets(final, target, requests, units);
  return requests;
}

/** Where characters [from, to) of a paragraph's text are, skipping anything between them that isn't text. */
function textRanges(u, from, to) {
  const out = [];
  let at = u.start, i = 0;
  for (const c of u.cells) {
    if (!c.obj) {
      if (i >= from && i < to) { const last = out[out.length - 1]; if (last && last[1] === at) last[1] = at + c.len; else out.push([at, at + c.len]); }
      i++;
    }
    at += c.len;
  }
  return out;
}
/** Changes a paragraph's text word by word; returns its characters afterwards, with the formatting the kept ones had. */
function editText(u, b, edits) {
  const old = u.cells.filter(c => !c.obj), want = wantCells(b);
  const split = cs => { let k = 0; return words(cs.map(c => c.s).join('')).map(w => { const n = Array.from(w).length; k += n; return [w, k - n, k]; }); };
  const a = split(old), z = split(want), edge = (list, i, n) => (i < list.length ? list[i][1] : n);
  const offset = [];   // the index of each character, and of the end
  let pos = u.start;
  for (const c of u.cells) { if (!c.obj) offset.push(pos); pos += c.len; }
  const cells = u.cells.map(c => ({ ...c })), kept = cells.filter(c => !c.obj), gone = new Set(), put = new Map();
  let done = 0, wdone = 0;
  const keep = (to, wto) => { for (; done < to; done++, wdone++) { kept[done].was = old[done].marks; kept[done].want = want[wdone].want; } done = to; wdone = wto; };
  for (const [a1, a2, b1, b2] of hunks(a.map(x => x[0]), z.map(x => x[0]))) {
    const from = edge(a, a1, old.length), to = edge(a, a2, old.length), wf = edge(z, b1, want.length), wt = edge(z, b2, want.length);
    keep(from, wf);
    for (let i = from; i < to; i++) gone.add(kept[i]);
    const index = from ? offset[from - 1] + old[from - 1].len : u.start, s = want.slice(wf, wt).map(c => c.s).join('');
    // In document order: what's put in goes before what's taken out, so taking out happens first.
    if (s) edits.push({ at: index, put: s });
    for (const r of textRanges(u, from, to)) edits.push({ del: r });
    if (s) put.set(from ? kept[from - 1] : null, want.slice(wf, wt));
    done = to; wdone = wt;
  }
  keep(old.length, want.length);
  const out = [...(put.get(null) ?? [])];
  for (const c of cells) { if (!gone.has(c)) out.push(c); if (put.has(c)) out.push(...put.get(c)); }
  return out;
}

const rangeOf = f => ({ startIndex: f.start, endIndex: f.start + f.len });
/** Text or a heading, or no longer a list item. (Becoming a list item is up to bullets().) */
function paragraphStyle(f, target, requests) {
  const src = f.unit ?? f.from, b = f.clear ? { t: 'p' } : f.j === undefined ? null : target[f.j];
  if (!b) return;
  const style = {}, fields = [], now = src.block;
  f.bulleted = src.listId;
  if (src.listId && !isListType(b.t)) {
    requests.push({ deleteParagraphBullets: { range: rangeOf(f) } });
    fields.push('indentStart', 'indentFirstLine');
    f.bulleted = null;
  }
  const named = isListType(b.t) ? (f.isNew || !src.listId) && src.named !== 'NORMAL_TEXT' : (src.listId ? TYPE_OF[src.named] || 'p' : now.t) !== b.t;
  if (named) { style.namedStyleType = STYLE_OF[b.t]; fields.push('namedStyleType'); }
  if (f.isNew && src.pageBreak) fields.push('pageBreakBefore');
  if (fields.length) requests.push({ updateParagraphStyle: { range: rangeOf(f), paragraphStyle: style, fields: fields.join(',') } });
}

/** Formatting: everything for new text (it copies its neighbours' otherwise), only what differs for text that was there. */
function textStyle(f, b, requests) {
  const heading = t => /^h/.test(t), src = f.unit ?? f.from;
  const length = f.len - 1;
  if (f.isNew && length && heading(src.block.t) !== heading(b.t)) {
    requests.push({ updateTextStyle: { range: { startIndex: f.start, endIndex: f.start + length }, textStyle: {}, fields: '*' } });
  }
  let at = f.start, open = null;
  const nearLink = f.isNew ? src.cells.some(c => c.linked) : f.cells.some(c => c.linked);
  const close = () => {
    if (!open) return;
    const { style, fields } = JSON.parse(open.key);
    requests.push({ updateTextStyle: { range: { startIndex: open.from, endIndex: open.to }, textStyle: style, fields: fields.join(',') } });
    open = null;
  };
  for (const c of f.cells) {
    if (!c.obj) {
      const { want, was } = c, style = {}, fields = [];
      const relink = (want.a || '') !== (was?.a || '');
      for (const k of MARKS) {
        if (k === 'u' && want.a) continue;   // links bring their own underline
        if (was && !relink && Boolean(was[k]) === Boolean(want[k])) continue;
        if (was && relink && k !== 'u' && Boolean(was[k]) === Boolean(want[k])) continue;
        fields.push(FIELD[k]);
        if (want[k]) style[FIELD[k]] = k === 'm' ? HIGHLIGHT : true;
      }
      if (!was || relink) {
        fields.push('link');
        if (want.a) style.link = { url: want.a };
        else if (was || nearLink) fields.push('foregroundColor');
      }
      const key = fields.length ? JSON.stringify({ style, fields }) : '';
      if (open && open.key !== key) close();
      if (key) { open ??= { key, from: at }; open.to = at + c.len; }
    } else close();
    at += c.len;
  }
  close();
}

/**
 * Lists. New items next to a list join it by themselves (a new line copies its neighbour), so this only handles items
 * that became one, moved in or out a level, or would be numbered wrongly. Where numbering can't be mended by adding to
 * the list above, that stretch of list is made again.
 */
function bullets(final, target, requests, units) {
  let run = [];
  const flush = () => { if (run.length) listRun(run, requests, units); run = []; };
  for (const f of final) {
    const b = f.j === undefined ? null : target[f.j];
    if (b && isListType(b.t)) {
      const src = f.unit ?? f.from;
      run.push({ f, t: b.t, l: b.l || 0, listId: f.bulleted, need: !f.bulleted || src.block.t !== b.t || (src.block.l || 0) !== (b.l || 0) });
    } else flush();
  }
  flush();
}
function listRun(run, requests, units) {
  // Which items are numbered together (the same way markers() counts): a nested item goes on with its parent's list if
  // that's the same kind, and an item goes on with the one above it on its level unless that's the other kind.
  let stack = [], n = 0;
  for (const x of run) {
    const above = stack[x.l];
    stack = stack.slice(0, x.l);
    const parent = stack.findLast(Boolean);
    x.group = above ? (above.t === x.t ? above.group : ++n) : parent?.t === x.t ? parent.group : ++n;
    stack[x.l] = x;
  }
  // Lists this edit didn't touch are left as they are, however they're numbered.
  const beside = (x, y) => x.f.unit && y.f.unit && units.indexOf(y.f.unit) === units.indexOf(x.f.unit) + 1;
  if (!run.some((x, i) => x.need || (i && !beside(run[i - 1], x)))) return;
  const lists = new Map();
  let again = false;
  run.forEach((x, i) => {
    if (x.t !== 'ol') return;
    if (!lists.has(x.group)) {
      if (!x.need && [...lists.values()].includes(x.listId)) again = true;   // two lists that Google counts as one
      lists.set(x.group, x.need ? `new ${x.group}` : x.listId);
    }
    else if (x.need ? run[i - 1].group !== x.group : lists.get(x.group) !== x.listId) again = true;   // one list that Google would count as two
  });
  const items = again ? run : run.filter(x => x.need);
  // Outer lists first, over everything inside them; inner ones then take their own lines back.
  const groups = [...new Set(items.map(x => x.group))];
  for (const g of groups) {
    const mine = items.filter(x => x.group === g);
    // One stretch per list when making it again, otherwise only the lines that need it.
    const spans = again ? [run.slice(run.indexOf(mine[0]), run.indexOf(mine[mine.length - 1]) + 1)]
      : mine.reduce((out, x) => { const last = out[out.length - 1]; if (last && run.indexOf(last[last.length - 1]) === run.indexOf(x) - 1) last.push(x); else out.push([x]); return out; }, []);
    for (const span of spans) {
      const startIndex = span[0].f.start, end = span[span.length - 1].f, endIndex = end.start + end.len;
      if (span.some(x => x.f.bulleted)) {
        requests.push({ deleteParagraphBullets: { range: { startIndex, endIndex } } });
        requests.push({ updateParagraphStyle: { range: { startIndex, endIndex }, paragraphStyle: {}, fields: 'indentStart,indentFirstLine' } });
      }
      let tabs = 0;
      for (const x of [...span].reverse()) if (x.l) { requests.push({ insertText: { location: { index: x.f.start }, text: '\t'.repeat(x.l) } }); tabs += x.l; }
      requests.push({ createParagraphBullets: { range: { startIndex, endIndex: endIndex + tabs }, bulletPreset: PRESET[mine[0].t] } });
      for (const x of span) x.f.bulleted = 'new';
    }
  }
}
