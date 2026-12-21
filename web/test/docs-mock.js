// A stand-in for the parts of Google Drive and Google Docs that Cadence uses, strict about the rules in Google's API
// reference: UTF-16 indexes, what can't be deleted, styles copied from neighbours, bullets made from leading tabs, partial
// updates by field mask, requiredRevisionId, and a whole batch failing if one request does.
const bad = m => Object.assign(new Error(m), { status: 400 });
const clone = x => structuredClone(x);
const GLYPHS = {
  BULLET_DISC_CIRCLE_SQUARE: l => ({ glyphSymbol: ['●', '○', '■'][l % 3] }),
  NUMBERED_DECIMAL_ALPHA_ROMAN: l => ({ glyphType: ['DECIMAL', 'ALPHA', 'ROMAN'][l % 3] }),
  CHECKBOX: () => ({ glyphType: 'GLYPH_TYPE_UNSPECIFIED' }),
};
const LINK_BLUE = { color: { rgbColor: { red: 0.07, green: 0.33, blue: 0.8 } } };

/** A doc is a list of cells: a character (one UTF-16 unit), "\n" (with its paragraph's style), an object, or a table. */
class Doc {
  constructor(id) { this.id = id; this.cells = [{ c: '\n', p: { named: 'NORMAL_TEXT' }, s: {} }]; this.lists = {}; this.rev = 1; this.n = 0; }
  // positions: the section break is [0, 1), then each cell in turn
  offsets() { const at = []; let i = 1; for (const x of this.cells) { at.push(i); i += x.len ?? 1; } at.push(i); return at; }
  cellAt(index, what) { const i = this.offsets().indexOf(index); if (i < 0) throw bad(`Invalid ${what}: index ${index} is not a position in this document.`); return i; }
  range(r) {
    if (!r || !(r.endIndex > r.startIndex)) throw bad('The range should not be empty.');
    const a = this.cellAt(r.startIndex, 'range'), b = this.cellAt(r.endIndex, 'range');
    return [a, b];
  }
  /** Index of the newline that ends the paragraph a cell is in (null for a table). */
  newline(i) { while (i < this.cells.length && this.cells[i].c !== '\n') { if (this.cells[i].table) return null; i++; } return i; }
  startOf(nl) { let i = nl; while (i > 0 && this.cells[i - 1].c !== '\n' && !this.cells[i - 1].table) i--; return i; }
  paragraphs(a, b) { const out = []; for (let i = a; i < b;) { if (this.cells[i].table) { i++; continue; } const n = this.newline(i); if (!out.includes(this.cells[n])) out.push(this.cells[n]); i = n + 1; } return out; }

  insertText({ location, text }) {
    if (!text) throw bad('insertText: text is required.');
    const i = location.index === this.offsets().at(-1) ? -1 : this.cellAt(location.index, 'insertion index');
    if (i < 0 || !this.cells[i]) throw bad('The insertion index must be inside the bounds of an existing paragraph.');
    if (this.cells[i].table) throw bad('The insertion index cannot be at the start of a table.');
    if (this.half(i)) throw bad('Cannot insert text inside a surrogate pair.');
    const nl = this.cells[this.newline(i)], prev = i > 0 && this.cells[i - 1].c !== '\n' && !this.cells[i - 1].table ? this.cells[i - 1] : null;
    const style = clone((prev ?? this.cells[i]).s ?? {});   // awkward on purpose: links are copied too
    const clean = text.replace(/[\u0000-\u0008\u000c-\u001f\ue000-\uf8ff]/g, '');
    this.cells.splice(i, 0, ...clean.split('').map(c => (c === '\n' ? { c, p: clone(nl.p), s: clone(style) } : { c, s: clone(style) })));
  }
  half(i) { const c = this.cells[i]?.c, p = this.cells[i - 1]?.c; return Boolean(c && p && /[\udc00-\udfff]/.test(c) && /[\ud800-\udbff]/.test(p)); }
  deleteContentRange({ range }) {
    const [a, b] = this.range(range);
    if (this.half(a) || this.half(b)) throw bad('Cannot delete one code unit of a surrogate pair.');
    if (b === this.cells.length) throw bad('Cannot delete the last newline of the body.');
    if (this.cells[b - 1].c === '\n' && this.cells[b].table) throw bad('Cannot delete the newline before a table.');
    this.cells.splice(a, b - a);
  }
  updateTextStyle({ range, textStyle, fields }) {
    const [a, b] = this.range(range), all = fields === '*';
    const f = all ? ['bold', 'italic', 'underline', 'strikethrough', 'backgroundColor', 'foregroundColor', 'link', 'weightedFontFamily', 'fontSize'] : fields.split(',');
    if (!fields) throw bad('At least one field must be listed.');
    for (let i = a; i < b; i++) {
      const s = this.cells[i].s ??= {}, had = Boolean(s.link);
      for (const k of f) { if (k === 'link' && this.cells[i].c === '\n') continue; if (textStyle?.[k] === undefined) delete s[k]; else s[k] = clone(textStyle[k]); }
      if (f.includes('link') && s.link) { if (!f.includes('underline')) s.underline = true; if (!f.includes('foregroundColor')) s.foregroundColor = clone(LINK_BLUE); }
      if (f.includes('link') && had && !s.link && !f.includes('underline')) delete s.underline;
    }
  }
  updateParagraphStyle({ range, paragraphStyle, fields }) {
    const [a, b] = this.range(range);
    for (const nl of this.paragraphs(a, b)) for (const k of fields.split(',')) {
      if (k === 'namedStyleType') nl.p.named = paragraphStyle.namedStyleType ?? 'NORMAL_TEXT';
      else if (paragraphStyle?.[k] === undefined) delete nl.p[k]; else nl.p[k] = clone(paragraphStyle[k]);
    }
  }
  createParagraphBullets({ range, bulletPreset }) {
    if (!GLYPHS[bulletPreset]) throw bad('Unknown bullet preset.');
    const [a, b] = this.range(range), ps = this.paragraphs(a, b);
    const first = this.startOf(this.cells.indexOf(ps[0])), above = this.cells[first - 1];
    let list = above?.c === '\n' && above.p.list && this.lists[above.p.list] === bulletPreset ? above.p.list : null;
    if (!list) { list = `kix.list${++this.n}`; this.lists[list] = bulletPreset; }
    for (const nl of ps) {
      const s = this.startOf(this.cells.indexOf(nl));
      let tabs = 0;
      while (this.cells[s + tabs].c === '\t') tabs++;
      this.cells.splice(s, tabs);
      nl.p.list = list; nl.p.level = Math.min(8, tabs);
      nl.p.indentStart = { magnitude: 36 * (tabs + 1), unit: 'PT' }; nl.p.indentFirstLine = { magnitude: 36 * tabs + 18, unit: 'PT' };
    }
  }
  deleteParagraphBullets({ range }) {
    const [a, b] = this.range(range);
    for (const nl of this.paragraphs(a, b)) if (nl.p.list) { nl.p.indentStart = { magnitude: 36 * (nl.p.level + 1), unit: 'PT' }; nl.p.indentFirstLine = clone(nl.p.indentStart); delete nl.p.list; delete nl.p.level; }
  }

  body() {
    const content = [{ endIndex: 1, sectionBreak: { sectionStyle: {} } }], at = this.offsets();
    for (let i = 0; i < this.cells.length;) {
      if (this.cells[i].table) { content.push({ startIndex: at[i], endIndex: at[i + 1], table: { rows: 1, columns: 1 } }); i++; continue; }
      const nl = this.newline(i), elements = [];
      for (let k = i; k <= nl; k++) {
        const x = this.cells[k], last = elements[elements.length - 1];
        if (x.obj) { elements.push({ startIndex: at[k], endIndex: at[k + 1], [x.obj]: x.suggest ? { content: x.text, suggestedInsertionIds: ['s1'], textStyle: {} } : { textStyle: {} } }); continue; }
        if (last?.textRun && !last.textRun.suggestedInsertionIds && JSON.stringify(last.textRun.textStyle) === JSON.stringify(x.s)) { last.textRun.content += x.c; last.endIndex = at[k + 1]; } else elements.push({ startIndex: at[k], endIndex: at[k + 1], textRun: { content: x.c, textStyle: clone(x.s) } });
      }
      const { named, list, level, ...rest } = this.cells[nl].p;
      content.push({ startIndex: at[i], endIndex: at[nl + 1], paragraph: { elements, paragraphStyle: { namedStyleType: named, direction: 'LEFT_TO_RIGHT', ...rest }, ...(list ? { bullet: { listId: list, ...(level ? { nestingLevel: level } : {}) } } : {}) } });
      i = nl + 1;
    }
    const lists = Object.fromEntries(Object.entries(this.lists).map(([id, p]) => [id, { listProperties: { nestingLevels: Array.from({ length: 9 }, (_, l) => GLYPHS[p](l)) } }]));
    return { body: { content }, lists };
  }
  /** The marker Google would show before each paragraph (only 1. a. i. and bullets). */
  numbers() {
    const counts = {};
    return this.cells.filter(x => x.c === '\n').map(({ p }) => {
      if (!p.list) return '';
      if (this.lists[p.list] !== 'NUMBERED_DECIMAL_ALPHA_ROMAN') return ['•', '◦', '▪'][(p.level || 0) % 3];
      const c = counts[p.list] ??= []; c.length = Math.min(c.length, p.level + 1); c[p.level] = (c[p.level] || 0) + 1;
      return `${[String, n => String.fromCharCode(96 + n), n => ['', 'i', 'ii', 'iii', 'iv', 'v', 'vi', 'vii', 'viii', 'ix', 'x', 'xi', 'xii'][n]][p.level % 3](c[p.level])}.`;
    });
  }
}

export class FakeGoogle {
  files = new Map(); docs = new Map(); clock = Date.parse('2026-12-20T12:00:00Z'); n = 0; calls = []; fail = null;
  touch(id) { this.clock += 1000; const f = this.files.get(id); f.modifiedTime = new Date(this.clock).toISOString(); this.docs.get(id) && this.docs.get(id).rev++; }
  create(meta) {
    const id = `mock${++this.n}`;
    this.files.set(id, { trashed: false, ...meta, id, webViewLink: `https://docs.google.com/document/d/${id}/edit` });
    if (meta.mimeType?.endsWith('document')) this.docs.set(id, new Doc(id));
    this.touch(id);
    return this.files.get(id);
  }
  /** Someone editing in Google Docs itself: fn gets the doc. */
  edit(id, fn) { fn(this.docs.get(id)); this.touch(id); }
  batch(id, requests, control) {
    const d = this.docs.get(id);
    if (control?.requiredRevisionId && control.requiredRevisionId !== `r${d.rev}`) throw bad('The required revision ID does not match the latest revision.');
    const work = Object.assign(new Doc(id), clone({ cells: d.cells, lists: d.lists, rev: d.rev, n: d.n }));
    requests.forEach((r, i) => {
      const [k] = Object.keys(r);
      if (typeof work[k] !== 'function') throw bad(`Unknown request ${k}`);
      try { work[k](r[k]); } catch (e) { e.message = `Invalid requests[${i}].${k}: ${e.message}`; throw e; }
    });
    Object.assign(d, { cells: work.cells, lists: work.lists, n: work.n });
    this.touch(id);
  }
  /** Answers a request to /drive/v3/… or /docs/v1/…; null if it isn't one. */
  handle(method, path, query, body) {
    const drive = path.match(/^\/drive\/v3\/files(?:\/([^/]+))?$/), docs = path.match(/^\/docs\/v1\/documents\/([^/:]+)(:batchUpdate)?$/);
    if (!drive && !docs) return null;
    this.calls.push(`${method} ${docs ? `docs${docs[2] ?? ''}` : `drive${drive[1] ? '/id' : ''}`}`);
    const json = (status, j) => ({ status, json: j }), err = (status, message, reason) => json(status, { error: { code: status, message, errors: reason ? [{ reason }] : undefined } });
    if (this.fail) { const f = this.fail(method, path); if (f) return err(...f); }
    try {
      if (drive) {
        if (method === 'POST') { if (body.parents?.some(p => !this.files.get(p))) return err(404, `File not found: ${body.parents[0]}.`); return json(200, this.create(body)); }
        if (!drive[1]) {
          const want = [...(query.get('q') ?? '').matchAll(/key='([^']+)' and value='([^']+)'/g)], notTrashed = /trashed ?= ?false/.test(query.get('q') ?? '');
          return json(200, { files: [...this.files.values()].filter(f => want.some(([, k, v]) => f.appProperties?.[k] === v) && !(notTrashed && f.trashed)).sort((a, b) => (a.modifiedTime < b.modifiedTime ? 1 : -1)) });
        }
        const f = this.files.get(drive[1]);
        if (!f) return err(404, `File not found: ${drive[1]}.`, 'notFound');
        if (method === 'PATCH') { Object.assign(f, body); this.touch(f.id); }
        return json(200, f);
      }
      const d = this.docs.get(docs[1]);
      if (!d) return err(404, 'Requested entity was not found.');
      if (docs[2]) { this.batch(docs[1], body.requests, body.writeControl); return json(200, { documentId: docs[1], replies: [], writeControl: { requiredRevisionId: `r${d.rev}` } }); }
      return json(200, { documentId: docs[1], title: this.files.get(docs[1]).name, revisionId: `r${d.rev}`, ...(query.get('includeTabsContent') === 'true' ? { tabs: [{ tabProperties: { tabId: 't.0' }, documentTab: d.body() }] } : d.body()) });
    } catch (e) { if (e.status) return err(e.status, e.message); throw e; }
  }
}
export { Doc };
