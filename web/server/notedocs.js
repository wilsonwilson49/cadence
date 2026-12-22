// Notes ↔ Google Docs. Every note (except ones kept in Cadence only) has a Google Doc in the "Cadence Notes" folder, and
// edits on either side reach the other. Runs when a client asks (after an edit, and every half minute while Notes is open).
//
// Each sync is a three-way merge of paragraphs: what the note says, what the doc says, and what they had in common.
// Knowing what they had in common is the tricky part, because a device may still be typing in a copy from before the last
// change that came from Google. So a note carries `docRev`, a name for the last version it got from here, and for every
// recent docRev we keep what a note of that line said when it was last put in the doc (`bases`):
//   • note → doc only: bases[docRev] = the note. Its docRev stays, so whoever is typing isn't disturbed.
//   • the doc had changes: the note gets the merged text and a new docRev.
// `last` is the text both sides have after a sync, and `shown` how the doc reads back (normally the same), so something
// Google writes differently doesn't count as an edit.
import { randomBytes } from 'node:crypto';
import { db, replaceRecord } from './db.js';
import { call, googleConfigured, DOCS_SCOPE, DRIVE_API, DOCS_API } from './google.js';
import { readDoc, planEdits } from './docplan.js';
import { noteBlocks, textOf, trimEnd, sameBlocks, merge3, matches, blockKey, commonBlocks } from '../public/js/richtext.js';

const DOC = 'application/vnd.google-apps.document', FOLDER = 'application/vnd.google-apps.folder';
const FIELDS = 'id,name,modifiedTime,trashed,webViewLink,appProperties,mimeType';
const BUDGET = 7_000;       // no new note is started after this long; the client asks again
const LEASE = 45_000;
const RETRY = 5 * 60_000;
const BASES = 6;

const rows = async (sql, ...args) => (await db.execute({ sql, args })).rows;
const parse = (s, or) => { try { return s ? JSON.parse(s) : or; } catch { return or; } };
const titleOf = n => ((n.title || '').trim() || textOf(noteBlocks(n)).split('\n')[0].trim().slice(0, 60) || 'Untitled').slice(0, 300);
const isEmpty = n => !(n.title || '').trim() && !textOf(noteBlocks(n)).trim();

// ---------- what clients see ----------
export async function status(userId) {
  const token = (await rows('SELECT email, scopes FROM google_tokens WHERE user_id = ?', userId))[0];
  const set = (await rows('SELECT enabled, folder_id, error FROM google_docs WHERE user_id = ?', userId))[0];
  const granted = Boolean(token?.scopes?.includes(DOCS_SCOPE)), enabled = Boolean(set?.enabled);
  const notes = {};
  for (const r of await rows('SELECT note_id, state, url, kept, error, synced_at FROM note_docs WHERE user_id = ?', userId)) {
    notes[r.note_id] = { state: r.state, url: r.url ?? null, kept: parse(r.kept, []), error: r.error ?? null, at: r.synced_at ? Number(r.synced_at) : null };
  }
  return {
    configured: googleConfigured(), connected: Boolean(token), granted, on: granted && enabled, email: token?.email ?? null,
    // Turned on, but Google ended the connection (or the permission was taken back): connecting again carries on.
    lost: enabled && !granted, error: enabled ? set.error ?? null : null,
    folder: enabled && set.folder_id ? `https://drive.google.com/drive/folders/${set.folder_id}` : null, notes,
  };
}

/** Turns it on (after Google said yes) or off. Off leaves the notes and the docs as they are. */
export async function setEnabled(userId, on) {
  const email = (await rows('SELECT email FROM google_tokens WHERE user_id = ?', userId))[0]?.email ?? null;
  const was = (await rows('SELECT email FROM google_docs WHERE user_id = ?', userId))[0];
  // Another Google account can't open the first one's docs, so every note gets a new one.
  if (on && was?.email && email && was.email !== email) {
    await db.execute({ sql: "DELETE FROM note_docs WHERE user_id = ? AND state <> 'off'", args: [userId] });
    await db.execute({ sql: 'DELETE FROM google_docs WHERE user_id = ?', args: [userId] });
  }
  await db.execute({
    sql: `INSERT INTO google_docs (user_id, enabled, email) VALUES (?, ?, ?)
          ON CONFLICT (user_id) DO UPDATE SET enabled = excluded.enabled, email = COALESCE(excluded.email, google_docs.email), error = NULL`,
    args: [userId, on ? 1 : 0, email],
  });
}

/** One note: keep it in Cadence only (its doc stays in Drive), or sync it (again). */
export async function setNote(userId, id, on) {
  const noteId = String(id || '').toUpperCase(), link = await linkOf(userId, noteId);
  if (!on) {
    await db.execute({ sql: `INSERT INTO note_docs (user_id, note_id, state) VALUES (?, ?, 'off') ON CONFLICT (user_id, note_id) DO UPDATE SET state = 'off', error = NULL`, args: [userId, noteId] });
  } else if (link?.state === 'off' && link.doc_id) await db.execute({ sql: "UPDATE note_docs SET state = 'on', note_version = 0, retry_at = 0 WHERE user_id = ? AND note_id = ?", args: [userId, noteId] });
  else if (link && link.state !== 'on') await db.execute({ sql: 'DELETE FROM note_docs WHERE user_id = ? AND note_id = ?', args: [userId, noteId] });   // makes a new doc
}

const linkOf = async (userId, noteId) => (await rows('SELECT * FROM note_docs WHERE user_id = ? AND note_id = ?', userId, noteId))[0] ?? null;
async function save(userId, noteId, fields) {
  const keys = Object.keys(fields);
  await db.execute({
    sql: `INSERT INTO note_docs (user_id, note_id, ${keys.join(', ')}${'state' in fields ? '' : ', state'}) VALUES (?, ?, ${keys.map(() => '?').join(', ')}${'state' in fields ? '' : ", 'on'"})
          ON CONFLICT (user_id, note_id) DO UPDATE SET ${keys.map(k => `${k} = excluded.${k}`).join(', ')}`,
    args: [userId, noteId, ...Object.values(fields)],
  });
}

// ---------- syncing ----------
/**
 * Syncs notes that changed since last time, on either side. `ids`: these first. `check`: also ask Drive which docs changed.
 * Returns the status plus `more` (not finished: call again) or `wait` (seconds to hold off).
 */
export async function sync(userId, { ids = [], check = false } = {}) {
  const now = Date.now();
  const s = await status(userId);
  if (!s.on) return s;
  const got = await db.execute({ sql: 'UPDATE google_docs SET busy_until = ? WHERE user_id = ? AND busy_until < ?', args: [now + LEASE, userId, now] });
  if (!got.rowsAffected) return { ...s, busy: true };
  const run = { userId, started: now, files: null };
  const out = {};
  try {
    const first = new Set(ids.slice(0, 200).map(x => String(x).toUpperCase()));
    const notes = await rows(`SELECT r.id, r.version, r.deleted, r.updated_at, d.note_id, d.state, d.note_version, d.doc_id, d.doc_modified, d.retry_at, d.synced_at
      FROM records r LEFT JOIN note_docs d ON d.user_id = r.user_id AND d.note_id = r.id WHERE r.user_id = ? AND r.kind = 'note' ORDER BY r.updated_at DESC`, userId);
    if (check || notes.some(n => !n.deleted && !n.note_id)) await listFiles(run);
    const todo = [];
    for (const n of notes) {
      const file = n.doc_id && run.files?.get(n.doc_id);
      if (n.deleted) { if (n.note_id) await db.execute({ sql: 'DELETE FROM note_docs WHERE user_id = ? AND note_id = ?', args: [userId, n.id] }); continue; }
      if (n.state === 'off') continue;
      if (n.state === 'gone') { if (file && !file.trashed) await save(userId, n.id, { state: 'on', error: null }); else continue; }   // put back from the trash
      if (n.state === 'on' && run.files && n.doc_id && (!file || file.trashed) && now - Number(n.synced_at || 0) > 60_000 && await isGone(userId, n.doc_id)) { await save(userId, n.id, { state: 'gone', error: null }); continue; }
      const changed = !n.note_id || Number(n.version) > Number(n.note_version) || (file && file.modifiedTime !== n.doc_modified);
      if (changed && (first.has(n.id) || Number(n.retry_at || 0) < now)) todo.push(n.id);
    }
    todo.sort((a, b) => first.has(b) - first.has(a));
    for (const [i, id] of todo.entries()) {
      if (i && Date.now() - now > BUDGET) { out.more = true; break; }
      try { await syncNote(run, id); } catch (e) {
        const stop = trouble(e);
        if (stop) throw e;
        console.error('note sync failed', e.google ?? '', e.message);
        if (await linkOf(userId, id)) await save(userId, id, { error: 'This note couldn’t be synced. Ostinary will try again.', retry_at: Date.now() + RETRY });
      }
    }
    await db.execute({ sql: 'UPDATE google_docs SET error = NULL WHERE user_id = ?', args: [userId] });
  } catch (e) {
    const t = trouble(e) ?? { message: 'Google couldn’t be reached. Ostinary will try again.' };
    if (!trouble(e)) console.error('notes sync failed', e.message);
    if (t.wait) out.wait = t.wait;
    await db.execute({ sql: 'UPDATE google_docs SET error = ? WHERE user_id = ?', args: [t.message ?? null, userId] });
  } finally {
    await db.execute({ sql: 'UPDATE google_docs SET busy_until = 0 WHERE user_id = ?', args: [userId] }).catch(() => {});
  }
  return { ...(await status(userId)), ...out };
}

/** Problems that aren't about one note: what to tell the person, or how long to wait. */
function trouble(e) {
  const why = `${e.reason ?? ''} ${e.message}`;
  if (e.status === 409) return { message: e.message };
  if (e.google === 429 || /rateLimit|RATE_LIMIT|RESOURCE_EXHAUSTED/i.test(e.reason ?? '')) return { wait: 60 };
  if (/SERVICE_DISABLED|accessNotConfigured|has not been used in project/i.test(why)) {
    return { message: `The Google ${/docs\.googleapis|Docs API/i.test(e.message) ? 'Docs' : 'Drive'} API isn’t turned on for this Ostinary site yet. Its owner turns it on in Google Cloud.` };
  }
  if (/storageQuota/i.test(why)) return { message: 'Your Google Drive is full, so new notes can’t be copied there.' };
  if (e.google === 401 || /insufficient|SCOPE/i.test(e.reason ?? '')) return { message: 'Ostinary no longer has permission to make Google Docs. Connect Google Docs again.' };
  if (e.google >= 500 || e.name === 'TimeoutError' || e.name === 'TypeError') return { message: 'Google couldn’t be reached. Ostinary will try again.' };
  return null;
}

async function listFiles(run) {
  run.files = new Map();
  let pageToken;
  do {
    const j = await call(run.userId, 'GET', `${DRIVE_API}/files`, { query: {
      q: "appProperties has { key='cadence' and value='note' } or appProperties has { key='cadence' and value='folder' }",
      fields: `nextPageToken,files(${FIELDS})`, pageSize: '1000', orderBy: 'modifiedTime desc', pageToken,
    } });
    for (const f of j.files ?? []) run.files.set(f.id, f);
    pageToken = j.nextPageToken;
  } while (pageToken);
}
async function isGone(userId, docId) {
  try { return Boolean((await call(userId, 'GET', `${DRIVE_API}/files/${docId}`, { query: { fields: 'trashed' } })).trashed); } catch (e) { if (e.google === 404) return true; throw e; }
}

async function folder(run) {
  const id = (await rows('SELECT folder_id FROM google_docs WHERE user_id = ?', run.userId))[0]?.folder_id;
  if (!run.files) await listFiles(run);
  const usable = f => f && f.mimeType === FOLDER && !f.trashed;
  let f = usable(run.files.get(id)) ? run.files.get(id) : [...run.files.values()].find(usable);
  if (!f) {
    f = await call(run.userId, 'POST', `${DRIVE_API}/files`, { query: { fields: FIELDS }, body: { name: 'Ostinary Notes', mimeType: FOLDER, appProperties: { cadence: 'folder' } } });
    run.files.set(f.id, f);
  }
  if (f.id !== id) await db.execute({ sql: 'UPDATE google_docs SET folder_id = ? WHERE user_id = ?', args: [f.id, run.userId] });
  return f.id;
}

/** The note's doc: one made for it earlier (before Google was disconnected, say), or a new one. */
async function link(run, noteId, note) {
  if (!run.files) await listFiles(run);
  let f = [...run.files.values()].find(x => x.mimeType === DOC && !x.trashed && x.appProperties?.note === noteId);
  const adopted = Boolean(f);
  f ??= await call(run.userId, 'POST', `${DRIVE_API}/files`, { query: { fields: FIELDS },
    body: { name: titleOf(note), mimeType: DOC, parents: [await folder(run)], appProperties: { cadence: 'note', note: noteId } } });
  run.files.set(f.id, f);
  await save(run.userId, noteId, { state: 'on', doc_id: f.id, url: f.webViewLink ?? `https://docs.google.com/document/d/${f.id}/edit`, title: f.name, ...(adopted ? {} : { bases: '{"":[]}', last: '[]', shown: '[]' }) });
  return linkOf(run.userId, noteId);
}

/** The base a note was written from: by its docRev, or (an app that doesn't keep docRev) the most similar one. */
function baseFor(bases, docRev, ours) {
  if (docRev && bases[docRev]) return bases[docRev];
  const keys = ours.map(blockKey);
  let best = null, least = Infinity;
  for (const b of Object.values(bases)) {
    const d = b.length + ours.length - 2 * matches(b.map(blockKey), keys).length;
    if (d <= least) { least = d; best = b; }
  }
  return best;
}

async function syncNote(run, noteId) {
  const { userId } = run;
  for (let attempt = 0; attempt < 5; attempt++) {
    const rec = (await rows("SELECT data, version, updated_at, deleted FROM records WHERE user_id = ? AND kind = 'note' AND id = ?", userId, noteId))[0];
    if (!rec || rec.deleted) return;
    const note = JSON.parse(rec.data), version = Number(rec.version);
    let row = await linkOf(userId, noteId);
    if (!row) { if (isEmpty(note)) return; row = await link(run, noteId, note); }
    if (row.state !== 'on') return;
    const file = run.files?.get(row.doc_id);
    const read = async () => { const document = await call(userId, 'GET', `${DOCS_API}/documents/${row.doc_id}`, { query: { includeTabsContent: 'true', suggestionsViewMode: 'SUGGESTIONS_INLINE' } }); return readDoc(document); };
    let doc;
    try { doc = await read(); } catch (e) { if (e.google === 404) { await save(userId, noteId, { state: 'gone', error: null }); return; } throw e; }

    const ours = trimEnd(noteBlocks(note)), bases = parse(row.bases, {}), rev = note.docRev || '';
    const last = parse(row.last, null), shown = parse(row.shown, null);
    const theirs = last && shown && sameBlocks(doc.blocks, shown) ? last : doc.blocks;
    const base = baseFor(bases, rev, ours) ?? commonBlocks(ours, theirs);
    const merged = trimEnd(merge3(base, ours, theirs).blocks);
    // The title: whichever side changed it; the note's if both did.
    const mine = titleOf(note), renamed = doc.title && doc.title !== row.title && mine === row.title;

    // Doc first. If someone typed in it meanwhile, Google refuses the whole batch, and we start over from what it says now.
    let after = doc, clash = false;
    for (let round = 0; round < 3; round++) {
      const requests = planEdits(after, merged);
      if (!requests.length) break;
      let r;
      try { r = await call(userId, 'POST', `${DOCS_API}/documents/${row.doc_id}:batchUpdate`, { body: { requests, writeControl: { requiredRevisionId: after.revisionId } } }); } catch (e) {
        if (e.google !== 400) throw e;
        const nowDoc = await read();
        if (nowDoc.revisionId === after.revisionId) throw e;
        clash = true;
        break;
      }
      const now = await read();
      // Not our revision any more: someone is typing right now. What they typed is for the next sync, not for us to undo.
      if (r.writeControl?.requiredRevisionId && now.revisionId !== r.writeControl.requiredRevisionId) { after = { ...now, blocks: merged }; break; }
      after = now;
    }
    if (clash) continue;
    if (!renamed && doc.title !== mine) await call(userId, 'PATCH', `${DRIVE_API}/files/${row.doc_id}`, { query: { fields: 'id' }, body: { name: mine } });

    // The doc now has this note's text, so that's what the next version of this line of the note is compared with.
    const { [rev]: _, ...others } = bases;
    const keep = (b, extra = {}) => { const e = [...Object.entries(b), ...Object.entries(extra)]; return JSON.stringify(Object.fromEntries(e.slice(-BASES))); };
    const lines = { ...others, [rev]: ours };
    await save(userId, noteId, {
      bases: keep(lines), last: JSON.stringify(merged), shown: JSON.stringify(after.blocks), title: renamed ? doc.title : mine,
      kept: JSON.stringify(after.kept), error: null, retry_at: 0, synced_at: Date.now(), ...(file ? { doc_modified: file.modifiedTime } : {}),
    });
    // An app that doesn't keep docRev saved this note: name its version again, or later edits would be compared with a guess.
    const unnamed = !rev && Object.keys(bases).some(Boolean);
    if (sameBlocks(merged, ours) && !renamed && !unnamed) { await save(userId, noteId, { note_version: version }); return; }

    // Then the note. For syncing it's dated just after the version it replaces, never now: a device whose clock is behind
    // must not lose what's being typed on it. When it was really edited is only for showing (`updatedAt` inside).
    const docRev = `r${randomBytes(6).toString('base64url')}`;
    const at = Number(rec.updated_at) + 1, edited = Math.max(at, Date.parse(file?.modifiedTime ?? '') || Date.now());
    await save(userId, noteId, { bases: keep(lines, { [docRev]: merged }) });
    const next = { ...note, title: renamed ? doc.title : note.title, body: textOf(merged), rich: merged, docRev, updatedAt: new Date(edited).toISOString().replace(/\.\d+Z$/, 'Z') };
    const saved = await replaceRecord(userId, 'note', noteId, version, next, at);
    if (saved) { await save(userId, noteId, { note_version: saved }); return; }
    // The note changed while we were at it: go again with the new version.
  }
}
