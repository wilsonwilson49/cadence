// Tests for rich text notes: the text model (public/js/richtext.js) and the Google Docs sync (server/notedocs.js)
// against a stand-in for Google that enforces the Docs API's rules (test/docs-mock.js).
//   node test/notes.js            everything, its parts side by side
//   node test/notes.js <part>     one of: text, edits, others, sync, random
import { createServer } from 'node:http';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import * as R from '../public/js/richtext.js';
import { readDoc, planEdits } from '../server/docplan.js';
import { FakeGoogle, Doc } from './docs-mock.js';

const PARTS = ['text', 'edits', 'others', 'sync', 'random'], part = PARTS.find(x => process.argv.includes(x));
if (!part) {
  const codes = await Promise.all(PARTS.map(x => new Promise(ok => spawn(process.execPath, [process.argv[1], x, ...process.argv.slice(2)], { stdio: 'inherit' }).on('exit', ok))));
  process.exit(codes.some(Boolean) ? 1 : 0);
}
let fail = 0;
const check = (ok, msg, extra) => { if (!ok) { fail++; console.log('FAIL', msg, extra === undefined ? '' : JSON.stringify(extra)); } else if (process.argv.includes('-v')) console.log('PASS', msg); };
const eq = (a, b, msg) => check(JSON.stringify(a) === JSON.stringify(b), msg, { got: a, want: b });
const p = (...r) => R.cleanBlock({ t: 'p', r: r.map(x => (typeof x === 'string' ? { s: x } : x)) });
const li = (t, l, s) => R.cleanBlock({ t, l, r: [{ s }] });

let done = '';
// ----- reading and editing docs -----
const rnd = (seed => () => { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 2 ** 32; })(7);
const pick = a => a[Math.floor(rnd() * a.length)], int = n => Math.floor(rnd() * n);
const WORDS = ['alpha', 'beta', 'gamma', 'mole', 'x²', '세포', '🎵', '👩‍🔬', 'e\u0301tude', 'the', 'of', '—', 'ATP.', '(a)', 'line\nbreak', '𝒙'];
const randomRuns = () => Array.from({ length: int(4) }, () => {
  const r = { s: Array.from({ length: 1 + int(4) }, () => pick(WORDS)).join(' ') + pick(['', ' ']) };
  for (const k of R.MARKS) if (rnd() < 0.15) r[k] = true;
  if (rnd() < 0.12) r.a = pick(['https://a.example/1', 'https://b.example/2']);
  return r;
});
const randomBlock = () => R.cleanBlock({ t: pick(['p', 'p', 'p', 'h1', 'h2', 'h3', 'ul', 'ul', 'ol', 'ol', 'ol']), l: pick([0, 0, 1, 1, 2, 3]), r: randomRuns() });
const mutate = blocks => {
  const out = blocks.map(b => ({ ...b, r: b.r.map(x => ({ ...x })) }));
  for (let n = 1 + int(4); n > 0; n--) {
    const i = int(out.length + 1), b = out[i];
    switch (int(7)) {
      case 0: out.splice(i, 0, randomBlock()); break;
      case 1: out.splice(i, 1); break;
      case 2: if (b) out[i] = R.cleanBlock({ ...b, t: pick(R.BLOCK_TYPES), l: int(3) }); break;
      case 3: if (b?.r.length) { const x = pick(b.r); x.s = x.s.slice(0, Array.from(x.s)[0].length) + pick(WORDS) + pick(['', x.s]); out[i] = R.cleanBlock(b); } break;
      case 4: if (b?.r.length) { const x = pick(b.r); x[pick(R.MARKS)] = rnd() < 0.5; if (rnd() < 0.3) x.a = rnd() < 0.5 ? '' : 'https://c.example/'; out[i] = R.cleanBlock(b); } break;
      case 5: out.splice(i, 0, ...Array.from({ length: 3 }, randomBlock)); break;
      default: if (b) { out.splice(i, 1); out.splice(int(out.length + 1), 0, b); }
    }
  }
  return R.trimEnd(out.map(R.cleanBlock));
};
const g0 = new FakeGoogle();
const newDoc = () => g0.create({ name: 'x', mimeType: 'application/vnd.google-apps.document' }).id;
const read = id => readDoc(g0.handle('GET', `/docs/v1/documents/${id}`, new URLSearchParams()).json);
/** Makes the doc say `blocks`; returns how many rounds it took (0 = nothing to do). */
const write = (id, blocks) => { for (let n = 0; n < 4; n++) { const req = planEdits(read(id), blocks); if (!req.length) return n; g0.batch(id, req); } return 99; };
const same = (id, blocks) => R.sameBlocks(read(id).blocks, R.trimEnd(blocks));
const obj = kind => ({ obj: kind, len: 1, s: {} });
if (part === 'text') {
// ----- the text model -----
eq(R.cleanBlock({ t: 'p', r: [{ s: 'a', b: true }, { s: 'b', b: 1, junk: 2 }, { s: '' }, { s: 'c', b: false }] }), { t: 'p', r: [{ s: 'ab', b: true }, { s: 'c' }] }, 'neighbours with the same formatting join');
eq(R.cleanBlock({ t: 'nope', l: 3, r: null }), { t: 'p', r: [] }, 'an unknown kind of block is plain text');
eq(R.cleanBlock({ t: 'ul', l: 99, r: [{ s: '\t\tx' }] }), { t: 'ul', r: [{ s: 'x' }], l: 8 }, 'list levels are limited and leading tabs dropped');
eq(R.cleanBlock({ t: 'p', r: [{ s: 'x', a: 'javascript:alert(1)' }, { s: 'y', a: 'https://a.co', u: true }] }).r, [{ s: 'x' }, { s: 'y', a: 'https://a.co' }], 'unsafe links are dropped');
for (const [raw, want] of [['example.com/x', 'https://example.com/x'], ['a@b.co', 'mailto:a@b.co'], ['data:text/html,x', ''], ['file:///etc/passwd', ''], ['two words', ''], ['localhost', ''], ['http://localhost:8080', 'http://localhost:8080'], [' https://x.y ', 'https://x.y'], ['JaVaScRiPt:1', '']]) eq(R.cleanLink(raw), want, `link: ${raw}`);
eq(R.textOf(R.fromText('a\n\nb\n')), 'a\n\nb', 'plain text there and back');
eq(R.noteBlocks({ body: 'x\ny' }).length, 2, 'a note from before formatting has its lines as paragraphs');
eq(R.markers([li('ol', 0, 'a'), li('ol', 1, 'b'), li('ol', 1, 'c'), li('ol', 2, 'd'), li('ol', 0, 'e'), li('ul', 1, 'f'), li('ol', 0, 'g'), p('x'), li('ol', 0, 'h')]), ['1.', 'a.', 'b.', 'i.', '2.', '◦', '3.', '', '1.'], 'list numbers');
eq(R.blocksHtml([li('ul', 0, 'a'), li('ul', 1, 'b<'), li('ul', 0, 'c'), li('ol', 0, 'd'), p({ s: 'x', b: true, a: 'https://a.co?x=1&y=2' })]),
  '<ul><li>a<ul><li>b&lt;</li></ul></li><li>c</li></ul><ol><li>d</li></ol><p><a href="https://a.co?x=1&amp;y=2"><b>x</b></a></p>', 'HTML for copying');
// Merging.
const T = s => s.split('/').map(x => p(x)), S = bs => bs.map(R.blockText).join('/');
for (const [b, o, t, want, conflicts, name] of [
  ['a/b/c', 'a/B/c', 'a/b/c', 'a/B/c', 0, 'only we changed it'], ['a/b/c', 'a/b/c', 'a/b/C', 'a/b/C', 0, 'only they changed it'],
  ['a/b/c', 'A/b/c', 'a/b/C', 'A/b/C', 0, 'different paragraphs'], ['a/b/c', 'a/c', 'a/b/c/d', 'a/c/d', 0, 'a deletion and an addition'],
  ['a/b', 'a/x/b', 'a/y/b', 'a/x/y/b', 1, 'both added at the same place'], ['one two', 'ONE two', 'one TWO', 'ONE TWO', 0, 'different ends of a paragraph'],
  ['one two', 'one 2', 'one deux', 'one 2/one deux', 1, 'the same words'], ['a', 'a', '', '', 0, 'they emptied it'], ['a/b', 'a', 'a/B', 'a/B', 0, 'an edit survives a deletion'],
  ['a/b', 'a/b!', 'a/b!', 'a/b!', 0, 'the same edit on both sides'],
]) { const m = R.merge3(T(b), T(o), T(t)); eq([S(m.blocks), m.conflicts], [want, conflicts], `merge: ${name}`); }
eq(R.mergeBlock(p('plain words'), p({ s: 'plain', b: true }, ' words'), p('plain words, more')), p({ s: 'plain', b: true }, ' words, more'), 'merge: bold here and typing there');
eq(R.reformat('Title\nnew\nitem', [R.cleanBlock({ t: 'h1', r: [{ s: 'Title' }] }), li('ul', 0, 'item')]).map(b => b.t), ['h1', 'p', 'ul'], 'plain text from an old app gets its formatting back');

// Numbering stays right through edits (nothing but text and lists here).
let numbered = 0;
for (let k = 0; k < 400; k++) {
  const id = newDoc(), item = (kinds = ['ol', 'ol', 'ol', 'ul', 'p']) => R.cleanBlock({ t: pick(kinds), l: pick([0, 0, 0, 1, 1, 2]), r: [{ s: pick(WORDS) + int(99) }] });
  let want = Array.from({ length: 3 + int(6) }, item);
  write(id, want);
  for (let step = 0; step < 4; step++) {
    const i = int(want.length), had = want;
    want = [...want];
    // (Google goes on counting past a plain paragraph put in the middle of a list; a note starts again. So: no new ones here.)
    if (step === 3) want.splice(i, 1); else if (step % 2) want.splice(i, 1, item(want[i].t === 'p' ? undefined : ['ol', 'ul'])); else want.splice(i, 0, item(['ol', 'ul']));
    write(id, want);
    const nums = g0.docs.get(id).numbers().slice(0, want.length), ok = JSON.stringify(nums) === JSON.stringify(R.markers(want));
    if (ok) numbered++; else if (process.argv.includes('-v')) console.log('numbers', JSON.stringify({ had: had.map(b => b.t + (b.l || 0)), want: want.map(b => b.t + (b.l || 0)), nums, note: R.markers(want) }));
  }
}
check(numbered === 1600, `list numbers after edits match the note (${numbered} of 1600)`);
// What isn't edited keeps its Google formatting, and an edited paragraph keeps its own.
{
  const id = newDoc(), d = g0.docs.get(id);
  write(id, [p('First paragraph here'), p('Second one'), li('ul', 0, 'item')]);
  g0.edit(id, x => { for (const c of x.cells) c.s = { ...c.s, fontSize: { magnitude: 18, unit: 'PT' }, foregroundColor: { color: { rgbColor: { green: 1 } } } }; x.cells.find(c => c.c === '\n').p.alignment = 'CENTER'; });
  write(id, [p('First long paragraph ', { s: 'here', b: true }), p('Second one'), li('ul', 0, 'item'), li('ul', 0, 'another')]);
  check(d.cells.every(c => c.s.fontSize?.magnitude === 18), 'edits keep the font size');
  check(d.cells.find(c => c.c === '\n').p.alignment === 'CENTER' && d.cells.find(c => c.c === 'h').s.foregroundColor.color.rgbColor.green === 1, 'and the colour and alignment');
  check(new Set(d.cells.filter(c => c.p?.list).map(c => c.p.list)).size === 1, 'a new item joins the list above it');
  const reqs = planEdits(read(id), [p('First long paragraph ', { s: 'here', b: true }), p('Second two'), li('ul', 0, 'item'), li('ul', 0, 'another')]);
  check(reqs.length === 3 && JSON.stringify(reqs).includes('"text":"two"'), 'one changed word is one small edit', reqs);
  check(read(id).kept.length === 0, 'nothing to mention');
  g0.edit(id, x => { x.cells.splice(0, 0, obj('inlineObjectElement'), obj('inlineObjectElement')); });
  eq(read(id).kept, ['2 images'], 'what only Google Docs shows');
}
eq(readDoc({ body: { content: [{ endIndex: 1, sectionBreak: {} }, { startIndex: 1, endIndex: 6, paragraph: { elements: [{ startIndex: 1, endIndex: 6, textRun: { content: 'Plan\n', textStyle: { backgroundColor: {}, link: { headingId: 'h.1' }, underline: true } } }], paragraphStyle: { namedStyleType: 'TITLE' } } }] } }).blocks, [{ t: 'h1', r: [{ s: 'Plan' }] }], 'a title is a heading, and links inside the doc are left out');

}

if (part === 'edits') {
let rounds = 0, once = 0;
for (let k = 0; k < 400; k++) {
  const id = newDoc();
  let want = R.trimEnd(Array.from({ length: int(12) }, randomBlock));
  for (let step = 0; step < 6; step++) {
    let n; const had = read(id).blocks;
    try { n = write(id, want); } catch (e) { check(false, `random docs: ${e.message}`, { had, want }); k = 1e9; break; }
    if (!same(id, want)) { check(false, 'random docs: the doc says what the note says', { had, want, got: read(id).blocks }); k = 1e9; break; }
    rounds++; if (n <= 1) once++;
    if (step === 0) {
      const nums = g0.docs.get(id).numbers().slice(0, want.length);
      if (JSON.stringify(nums) !== JSON.stringify(R.markers(want))) { check(false, 'random docs: new lists are numbered like the note', { want, nums, note: R.markers(want) }); k = 1e9; break; }
    }
    want = mutate(want);
  }
}
check(once === rounds, `random docs: one batch is always enough (${once} of ${rounds})`);

done = `${rounds} random edits`;
}

if (part === 'others') {
// Docs with things a note can't show: they're never deleted, whatever happens to the note.
const things = d => d.cells.filter(c => c.table || c.obj).length;
const decorate = d => {
  for (let n = 1 + int(4); n > 0; n--) {
    const nls = d.cells.map((c, i) => (c.c === '\n' ? i : -1)).filter(i => i >= 0), kind = int(4), at = pick(nls);
    if (kind === 0) d.cells.splice(at, 0, { c: '\n', p: { named: 'NORMAL_TEXT' }, s: {} }, { table: true, len: 5 + int(20) });   // before the last newline of a paragraph
    else if (kind === 1) d.cells.splice(d.startOf(at) + int(at - d.startOf(at) + 1), 0, obj(pick(['inlineObjectElement', 'footnoteReference', 'person', 'horizontalRule'])));
    else if (kind === 2) d.cells.splice(at, 0, { obj: 'textRun', suggest: true, text: 'maybe', len: 5, s: {} });
    else d.cells.splice(at, 0, { c: '\n', p: { named: 'NORMAL_TEXT' }, s: {} }, obj('inlineObjectElement'), { c: '\n', p: { named: 'NORMAL_TEXT' }, s: {} });
  }
  // Never split a surrogate pair by accident.
  for (let i = 1; i < d.cells.length; i++) if (/[\udc00-\udfff]/.test(d.cells[i].c || '') && !/[\ud800-\udbff]/.test(d.cells[i - 1].c || '')) { const j = d.cells.findLastIndex((c, k) => k < i && /[\ud800-\udbff]/.test(c.c || '')); d.cells.splice(i, 0, ...d.cells.splice(j, 1)); }
};
let kept = 0, most = 0;
for (let k = 0; k < 500; k++) {
  const id = newDoc(), d = g0.docs.get(id);
  write(id, R.trimEnd(Array.from({ length: 1 + int(8) }, randomBlock)));
  g0.edit(id, decorate);
  let want = read(id).blocks;
  if (planEdits(read(id), want).length) { check(false, 'docs with other things: nothing to do when nothing changed', want); break; }
  for (let step = 0; step < 5; step++) {
    const had = read(id).blocks, n0 = things(d), units = JSON.stringify(read(id).units.map(u => [u.other, u.hidden, u.last, u.beforeOther, u.objects, u.block && R.blockText(u.block)]));
    want = mutate(want);
    let n; try { n = write(id, want); } catch (e) { check(false, `docs with other things: ${e.message}`, { had, want, units }); k = 1e9; break; }
    most = Math.max(most, n);
    if (things(d) !== n0) { check(false, 'docs with other things: nothing else is deleted', { had, want, units }); k = 1e9; break; }
    if (!same(id, want)) { check(false, 'docs with other things: the text still follows the note', { had, want, got: read(id).blocks, units }); k = 1e9; break; }
    kept++;
  }
}
check(most <= 2, `docs with other things: settles quickly (${most})`);
done = `${kept} random edits around other things`;
}

if (part === 'sync' || part === 'random') {
// ----- the whole sync, over HTTP, with a scratch database -----
const dir = mkdtempSync(join(tmpdir(), 'cadence-notes-'));
const g = new FakeGoogle();
const server = createServer(async (req, res) => {
  let raw = ''; for await (const c of req) raw += c;
  const url = new URL(req.url, 'http://x'), r = g.handle(req.method, url.pathname, url.searchParams, raw ? JSON.parse(raw) : {}) ?? { status: 404, json: {} };
  if (g.after) { const f = g.after; g.after = null; f(req.method, url.pathname); }
  res.writeHead(r.status, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(r.json));
});
await new Promise(ok => server.listen(0, '127.0.0.1', ok));
process.env.TURSO_DATABASE_URL = `file:${join(dir, 'test.db')}`;
delete process.env.TURSO_AUTH_TOKEN; delete process.env.VERCEL;
process.env.GOOGLE_API_BASE = `http://127.0.0.1:${server.address().port}/calendar/v3`;
const { db, ready, sync: pushPull } = await import('../server/db.js');
const N = await import('../server/notedocs.js'), G = await import('../server/google.js');
await ready();
const DRIVE = 'https://www.googleapis.com/auth/drive.file';
let person = 0;
async function account({ scopes = DRIVE, on = true } = {}) {
  const id = `user${++person}`;
  await db.execute({ sql: 'INSERT INTO users (id, username, password_hash, created_at) VALUES (?, ?, ?, 0)', args: [id, id, 'x'] });
  await db.execute({ sql: 'INSERT INTO google_tokens (user_id, refresh_token, access_token, expires_at, email, scopes) VALUES (?, ?, ?, ?, ?, ?)', args: [id, 'r', 'a', Date.now() + 9e8, `${id}@example.com`, scopes] });
  if (on) await N.setEnabled(id, true);
  return id;
}
/** A device: keeps its own copy and pushes and pulls the way the apps do (last edit wins). `old`: from before formatting. */
class Device {
  constructor(user, { old = false } = {}) { this.user = user; this.old = old; this.notes = new Map(); this.stamp = new Map(); this.pending = new Set(); this.cursor = 0; }
  static clock = Date.now() - 1e9;
  edit(id, blocks, extra = {}) {
    const had = this.notes.get(id) ?? { id, title: '', body: '' };
    this.notes.set(id, { ...had, ...extra, ...(blocks ? { body: R.textOf(blocks), ...(this.old ? {} : { rich: blocks }) } : {}) });
    this.stamp.set(id, Device.clock += 1000); this.pending.add(id);
  }
  remove(id) { this.notes.delete(id); this.stamp.set(id, Device.clock += 1000); this.pending.add(id); }
  async sync() {
    const changes = [...this.pending].map(id => ({ kind: 'note', id, updatedAt: this.stamp.get(id), deleted: !this.notes.has(id), data: this.notes.get(id) }));
    const r = await pushPull(this.user, this.cursor, structuredClone(changes));
    this.pending.clear(); this.cursor = r.cursor;
    for (const c of r.changes) {
      if (c.kind !== 'note' || (this.stamp.get(c.id) ?? -1) >= c.updatedAt) continue;
      this.stamp.set(c.id, c.updatedAt);
      if (c.deleted) this.notes.delete(c.id); else { const d = { ...c.data }; if (this.old) { delete d.rich; delete d.docRev; } this.notes.set(c.id, d); }
    }
  }
  blocks(id) { return R.trimEnd(R.noteBlocks(this.notes.get(id))); }
}
const linkFor = async (user, id) => (await db.execute({ sql: 'SELECT * FROM note_docs WHERE user_id = ? AND note_id = ?', args: [user, id] })).rows[0];
const readG = id => readDoc(g.handle('GET', `/docs/v1/documents/${id}`, new URLSearchParams()).json);
const writeG = (id, blocks) => { for (let n = 0; n < 4; n++) { const req = planEdits(readG(id), blocks); if (!req.length) return; g.batch(id, req); } };
const fetches = async fn => { const n = g.calls.length; await fn(); return g.calls.slice(n); };
if (part === 'sync') {
{
  const user = await account(), mac = new Device(user), phone = new Device(user);
  mac.edit('A1', [R.cleanBlock({ t: 'h1', r: [{ s: 'Moles' }] }), li('ul', 0, 'one mole'), li('ul', 1, '6.02 × 10²³')], { title: 'Chem', pinned: true });
  await mac.sync();
  let s = await N.sync(user, { ids: ['a1'] });
  const link = await linkFor(user, 'A1'), id = link.doc_id;
  check(s.notes.A1?.url.includes(id) && s.on && !s.error, 'sync: a note gets a doc', s);
  check(g.files.get(id).name === 'Chem' && g.files.get(g.files.get(id).parents[0]).name === 'Ostinary Notes', 'sync: named after the note, in the Ostinary Notes folder');
  eq(readG(id).blocks, mac.blocks('A1'), 'sync: with its headings and lists');
  eq(await fetches(() => N.sync(user, { check: true })).then(async () => fetches(() => N.sync(user, { check: true }))), ['GET drive'], 'sync: nothing changed, nothing read but the list');
  // Edited in Google.
  g.edit(id, d => { d.insertText({ location: { index: 1 }, text: 'All about ' }); });
  s = await N.sync(user, { check: true });
  await phone.sync(); await mac.sync();
  check(R.blockText(phone.blocks('A1')[0]) === 'All about Moles' && mac.notes.get('A1').pinned === true && mac.notes.get('A1').title === 'Chem', 'sync: an edit in Google reaches the devices, and the rest of the note stays', phone.notes.get('A1'));
  check(phone.notes.get('A1').docRev && phone.notes.get('A1').body === 'All about Moles\none mole\n6.02 × 10²³', 'sync: with its plain text');
  // Renames.
  g.files.get(id).name = 'Chemistry'; g.touch(id);
  await N.sync(user, { check: true }); await mac.sync();
  check(mac.notes.get('A1').title === 'Chemistry', 'sync: renaming the doc renames the note');
  mac.edit('A1', null, { title: 'Chem 2' }); await mac.sync(); await N.sync(user, {});
  check(g.files.get(id).name === 'Chem 2', 'sync: and the other way round');
  // Typing on while Google's change arrives: the device's copy is from before it.
  g.edit(id, d => { d.insertText({ location: { index: d.offsets().at(-1) - 1 }, text: '\nfrom Google' }); });
  mac.edit('A1', [...mac.blocks('A1'), p('typed on')]); await mac.sync();
  await N.sync(user, { check: true });
  mac.edit('A1', [...mac.blocks('A1').slice(0, -1), p('typed on the Mac')]);   // before it pulled
  await mac.sync(); await N.sync(user, { check: true }); await mac.sync();
  const text = R.textOf(mac.blocks('A1'));
  check(text.includes('from Google') && text.includes('typed on the Mac') && text.split('typed on').length === 2, 'sync: typing through a change from Google keeps both, once', text);
  eq(readG(id).blocks, mac.blocks('A1'), 'sync: and the doc agrees');
  // The doc changes while we're writing to it: Google refuses, and we start over.
  mac.edit('A1', [...mac.blocks('A1'), p('racing')]); await mac.sync();
  const type = d => d.insertText({ location: { index: 1 }, text: 'RACE ' });
  let races = 0;
  const hook = (m, path) => { if (m === 'GET' && path.includes('/documents/') && races++ < 1) g.edit(id, type); else g.after = hook; };
  g.after = hook;
  await N.sync(user, { ids: ['A1'] }); g.after = null; await mac.sync();
  check(R.textOf(mac.blocks('A1')).startsWith('RACE ') && readG(id).blocks.some(b => R.blockText(b) === 'racing'), 'sync: an edit in Google at the same moment is kept');
  // … and right after it, before we look again.
  mac.edit('A1', [...mac.blocks('A1'), p('second race')]); await mac.sync();
  const hook2 = (m, path) => { if (path.endsWith(':batchUpdate')) g.edit(id, d => d.insertText({ location: { index: 1 }, text: 'LATE ' })); else g.after = hook2; };
  g.after = hook2;
  await N.sync(user, { ids: ['A1'] }); g.after = null;
  await N.sync(user, { check: true }); await mac.sync();
  check(R.textOf(mac.blocks('A1')).startsWith('LATE RACE ') && R.blockText(readG(id).blocks[0]).startsWith('LATE RACE '), 'sync: typing in Google right after our edit isn’t undone', R.textOf(mac.blocks('A1')).slice(0, 40));
  // An app from before formatting.
  const oldMac = new Device(user, { old: true }); await oldMac.sync();
  oldMac.edit('A1', R.fromText(`${oldMac.notes.get('A1').body}\nfrom the old app`)); await oldMac.sync();
  await N.sync(user, { check: true }); await mac.sync();
  check(mac.blocks('A1')[0].t === 'h1' && mac.blocks('A1')[1].t === 'ul' && readG(id).blocks[0].t === 'h1', 'sync: an old app’s edit keeps the formatting', mac.blocks('A1'));
  check(R.blockText(readG(id).blocks.at(-1)) === 'from the old app', 'sync: and reaches the doc');
  // Images stay, and the note says so.
  g.edit(id, d => d.cells.splice(0, 0, { obj: 'inlineObjectElement', len: 1, s: {} }));
  mac.edit('A1', [p('Everything replaced')]); await mac.sync(); s = await N.sync(user, { check: true });
  check(g.docs.get(id).cells.some(c => c.obj) && s.notes.A1.kept[0] === 'an image', 'sync: an image in the doc is kept and mentioned', s.notes.A1);
  // Kept in Cadence only, and back.
  s = await N.sync(user, {}); await N.setNote(user, 'A1', false);
  mac.edit('A1', [p('secret')]); await mac.sync(); await N.sync(user, { check: true, ids: ['A1'] });
  check(!R.textOf(readG(id).blocks).includes('secret'), 'sync: a note kept in Ostinary only isn’t sent');
  await N.setNote(user, 'A1', true); s = await N.sync(user, { ids: ['A1'] });
  check(R.textOf(readG(id).blocks) === 'secret' && s.notes.A1.url.includes(id), 'sync: turned back on, it uses the same doc', [R.textOf(readG(id).blocks), s.notes]);
  // The doc is deleted in Drive: the note stays.
  await db.execute('UPDATE note_docs SET synced_at = 0');
  g.files.get(id).trashed = true; g.touch(id);
  s = await N.sync(user, { check: true }); await mac.sync();
  check(s.notes.A1.state === 'gone' && mac.notes.has('A1'), 'sync: deleting the doc keeps the note', s.notes);
  g.files.get(id).trashed = false; g.touch(id); s = await N.sync(user, { check: true });
  check(s.notes.A1.state === 'on', 'sync: taking it out of the trash carries on');
  g.files.delete(id); g.docs.delete(id); await db.execute('UPDATE note_docs SET synced_at = 0');
  s = await N.sync(user, { check: true }); check(s.notes.A1.state === 'gone', 'sync: deleted for good');
  await N.setNote(user, 'A1', true); s = await N.sync(user, {});
  check(s.notes.A1.state === 'on' && !s.notes.A1.url.includes(`${id}/`), 'sync: a new doc on request');
  // Deleting the note leaves the doc.
  const id2 = (await linkFor(user, 'A1')).doc_id;
  mac.remove('A1'); await mac.sync(); s = await N.sync(user, { check: true });
  check(!s.notes.A1 && g.files.get(id2) && !g.files.get(id2).trashed, 'sync: deleting the note leaves its doc in Drive');
  // Empty notes don't make docs; two at once don't make two docs.
  mac.edit('B1', []); mac.edit('B2', [p('hello')]); await mac.sync();
  const n = g.files.size, both = await Promise.all([N.sync(user, {}), N.sync(user, {})]);
  check(g.files.size === n + 1 && both.some(x => x.busy), 'sync: one sync at a time, and no doc for an empty note');
}
{ // Permission, switching off, disconnecting, problems.
  const plain = await account({ scopes: 'calendar', on: false }), d = new Device(plain); d.edit('N', [p('x')]); await d.sync();
  let calls = await fetches(async () => { const s = await N.sync(plain, { check: true }); check(!s.on && !s.granted, 'without permission nothing is sent'); });
  check(!calls.length, 'and Google isn’t asked');
  const user = await account(), m = new Device(user); m.edit('N', [p('first')], { title: 'T' }); m.edit('S', [p('private')]); await m.sync(); await N.setNote(user, 'S', false); await N.sync(user, {});
  const doc = (await linkFor(user, 'N')).doc_id;
  await N.setEnabled(user, false); m.edit('N', [p('second')]); await m.sync(); calls = await fetches(() => N.sync(user, { check: true }));
  check(!calls.length, 'switched off: nothing is sent');
  await N.setEnabled(user, true); await N.sync(user, {}); check(R.textOf(readG(doc).blocks) === 'second', 'switched on again: the same doc catches up');
  const real = globalThis.fetch; globalThis.fetch = (u, o) => (String(u).startsWith('https://oauth2') ? Promise.resolve(new Response('{}')) : real(u, o));
  await G.disconnect(user); globalThis.fetch = real;
  check(!(await linkFor(user, 'N')) && (await linkFor(user, 'S'))?.state === 'off', 'disconnecting forgets the docs but not what’s private');
  await db.execute({ sql: "INSERT INTO google_tokens (user_id, refresh_token, access_token, expires_at, email, scopes) VALUES (?, 'r', 'a', ?, 'u@example.com', ?)", args: [user, Date.now() + 9e8, DRIVE] });
  await N.setEnabled(user, true); g.edit(doc, x => x.insertText({ location: { index: 1 }, text: 'new line\n' }));
  let s = await N.sync(user, {}); await m.sync();
  check(s.notes.N.url.includes(doc) && !s.notes.S.url && R.textOf(m.blocks('N')) === 'new line\nsecond', 'connected again: the same doc, combined', [s.notes, m.notes.get('N')]);
  // Problems.
  m.edit('N', [p('third')]); await m.sync();
  g.fail = () => [403, 'Google Docs API has not been used in project 123 before or it is disabled.', 'accessNotConfigured'];
  s = await N.sync(user, {}); check(/Docs API isn’t turned on/.test(s.error), 'a clear message when the API is off', s.error);
  g.fail = () => [429, 'Quota exceeded', 'rateLimitExceeded']; s = await N.sync(user, {}); check(s.wait === 60 && !s.error, 'too many requests: wait', s);
  g.fail = () => [503, 'Backend error']; s = await N.sync(user, {}); check(/couldn’t be reached/.test(s.error), 'Google down');
  g.fail = null; s = await N.sync(user, {}); check(!s.error && R.textOf(readG(doc).blocks) === 'third', 'and it recovers');
  await db.execute({ sql: "UPDATE google_tokens SET email = 'other@example.com' WHERE user_id = ?", args: [user] }); await N.setEnabled(user, true);
  check(!(await linkFor(user, 'N')), 'another Google account gets its own docs');
}
}

if (part === 'random') {
// Two devices, an old app and someone in Google Docs, all adding things at random moments: nothing is lost or doubled.
let tokens = 0, doubled = 0;
for (let k = 0; k < 60; k++) {
  const user = await account(), mac = new Device(user), id = 'NOTE', added = [];
  const word = who => { const w = `${who}${++tokens}`; added.push(w); return w; };
  mac.edit(id, [p('start'), li('ul', 0, 'middle one'), p('end of it')], { title: `Note ${k}` }); await mac.sync(); await N.sync(user, {});
  const doc = (await linkFor(user, id)).doc_id;
  const add = (blocks, who) => {
    const out = blocks.map(b => ({ ...b })), i = int(out.length + 1);
    if (rnd() < 0.5 && out[i]) out[i] = R.cleanBlock({ ...out[i], r: [...out[i].r, { s: ` ${word(who)}`, b: rnd() < 0.3 }] }); else out.splice(i, 0, R.cleanBlock({ t: pick(['p', 'ul', 'ol', 'h2']), r: [{ s: word(who) }] }));
    return out;
  };
  for (let step = 0; step < 14; step++) {
    const what = rnd();
    if (what < 0.4) mac.edit(id, add(mac.blocks(id), 'mac'));
    else if (what < 0.65) { writeG(doc, add(readG(doc).blocks, 'goog')); }
    else if (what < 0.8) await mac.sync(); else await N.sync(user, { check: rnd() < 0.5 });
  }
  for (let n = 0; n < 3; n++) { await mac.sync(); await N.sync(user, { check: true }); }
  await mac.sync();
  const note = R.textOf(mac.blocks(id)), counts = added.map(w => note.split(/\s+/).filter(x => x === w).length);
  if (!R.sameBlocks(readG(doc).blocks, mac.blocks(id))) { check(false, 'random syncing: both sides end the same', { note, doc: R.textOf(readG(doc).blocks) }); break; }
  if (counts.some(n => n < 1)) { check(false, 'random syncing: nothing is lost', { note, lost: added.filter((_, i) => !counts[i]) }); break; }
  doubled += counts.filter(n => n > 1).length;
}
done = `${tokens} additions, ${doubled} kept twice because both sides changed the same words`;
}

server.close(); db.close(); rmSync(dir, { recursive: true, force: true });

}

console.log(`notes/${part}: ${fail ? `${fail} failed` : 'all passed'}${done ? ` (${done})` : ''}`);
process.exit(fail ? 1 : 0);
