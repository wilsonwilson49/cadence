// Database access. Uses Turso (libSQL) when TURSO_DATABASE_URL is set,
// otherwise a local SQLite file with the exact same API — handy for development.
import { createClient } from '@libsql/client';
import { mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { cleanBlocks, reformat } from '../public/js/richtext.js';

const here = dirname(fileURLToPath(import.meta.url));

function makeClient() {
  if (process.env.TURSO_DATABASE_URL) {
    return createClient({ url: process.env.TURSO_DATABASE_URL, authToken: process.env.TURSO_AUTH_TOKEN });
  }
  if (process.env.VERCEL) {
    throw new Error('TURSO_DATABASE_URL and TURSO_AUTH_TOKEN must be set in the Vercel project settings.');
  }
  const file = resolve(here, '..', 'data', 'cadence.db');
  mkdirSync(dirname(file), { recursive: true });
  return createClient({ url: `file:${file}` });
}

export const db = makeClient();
export const usingTurso = Boolean(process.env.TURSO_DATABASE_URL);

let migrated;
/** Serverless instances start cold; create tables once per instance (cheap no-op afterwards). */
export const ready = () => (migrated ??= migrate().catch(e => { migrated = undefined; throw e; }));

async function migrate() {
  await db.batch([
    `CREATE TABLE IF NOT EXISTS users (
       id TEXT PRIMARY KEY,
       username TEXT NOT NULL UNIQUE COLLATE NOCASE,
       password_hash TEXT NOT NULL,
       seq INTEGER NOT NULL DEFAULT 0,          -- per-user sync version counter
       created_at INTEGER NOT NULL
     )`,
    `CREATE TABLE IF NOT EXISTS sessions (
       token_hash TEXT PRIMARY KEY,             -- sha256 of the token; the raw token is never stored
       user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       device TEXT,
       created_at INTEGER NOT NULL,
       last_seen INTEGER NOT NULL,
       expires_at INTEGER NOT NULL
     )`,
    `CREATE INDEX IF NOT EXISTS sessions_user ON sessions(user_id)`,
    // Every task, reflection and the settings blob is one row. "version" orders changes for sync.
    `CREATE TABLE IF NOT EXISTS records (
       user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       kind TEXT NOT NULL,                      -- 'task' | 'reflection' | 'settings' | 'focus' | 'screen'
       id TEXT NOT NULL,
       data TEXT,                               -- JSON, same shape the Mac app encodes
       updated_at INTEGER NOT NULL,             -- client edit time (ms), last-writer-wins
       deleted INTEGER NOT NULL DEFAULT 0,
       version INTEGER NOT NULL,
       PRIMARY KEY (user_id, kind, id)
     )`,
    `CREATE INDEX IF NOT EXISTS records_version ON records(user_id, version)`,
    // Serverless functions keep no memory between requests, so these live in the database.
    `CREATE TABLE IF NOT EXISTS login_failures (
       key TEXT PRIMARY KEY, first_at INTEGER NOT NULL, count INTEGER NOT NULL
     )`,
    `CREATE TABLE IF NOT EXISTS oauth_states (
       state TEXT PRIMARY KEY, user_id TEXT NOT NULL, created_at INTEGER NOT NULL
     )`,
    `CREATE TABLE IF NOT EXISTS google_tokens (
       user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
       refresh_token TEXT NOT NULL,
       access_token TEXT,
       expires_at INTEGER,
       email TEXT
     )`,
  ], 'write');
  // Later additions (ALTER fails harmlessly if the column already exists).
  for (const sql of [
    'ALTER TABLE google_tokens ADD COLUMN time_zone TEXT',
    'ALTER TABLE google_tokens ADD COLUMN calendar_ids TEXT',
    'ALTER TABLE google_tokens ADD COLUMN scopes TEXT',
    `CREATE TABLE IF NOT EXISTS google_channels (
       channel_id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       calendar_id TEXT NOT NULL, resource_id TEXT, token TEXT NOT NULL, expiration INTEGER NOT NULL
     )`,
    // Notes ↔ Google Docs (notedocs.js): one row per person who turned it on, and one per note.
    `CREATE TABLE IF NOT EXISTS google_docs (
       user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
       enabled INTEGER NOT NULL DEFAULT 0, email TEXT, folder_id TEXT,
       busy_until INTEGER NOT NULL DEFAULT 0,   -- one sync at a time
       error TEXT
     )`,
    `CREATE TABLE IF NOT EXISTS note_docs (
       user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       note_id TEXT NOT NULL,
       state TEXT NOT NULL,                     -- 'on' | 'off' (kept in Cadence only) | 'gone' (the doc was deleted in Drive)
       doc_id TEXT, url TEXT,
       note_version INTEGER NOT NULL DEFAULT 0, -- records.version already in the doc
       doc_modified TEXT,                       -- Drive's modifiedTime already in the note
       title TEXT, last TEXT, shown TEXT, bases TEXT, -- what both sides said after the last sync (see notedocs.js)
       kept TEXT,                               -- what the doc has that the note can't show
       error TEXT, retry_at INTEGER NOT NULL DEFAULT 0, synced_at INTEGER,
       PRIMARY KEY (user_id, note_id)
     )`,
  ]) { await db.execute(sql).catch(() => {}); }
}

// focus: one record per focus session; screen: one screen-time summary per day per device.
// list: a to-do list (a topic, project or class) with the IDs of its tasks and habits.
const KINDS = new Set(['task', 'reflection', 'settings', 'focus', 'screen', 'project', 'course', 'study', 'note', 'reminder', 'list']);

/**
 * Applies a batch of client changes (last-writer-wins on updatedAt) and returns
 * everything that changed after `since`, plus the new cursor.
 */
/** Formatted notes are bigger than their text; this is about 100 pages. */
const MAX_NOTE = 1_000_000;

/** An app from before notes had formatting sends only the plain text: the lines it left alone keep their formatting. */
function keepFormatting(note, saved) {
  if (!note || Array.isArray(note.rich) || !saved) return note;
  const was = JSON.parse(saved);
  if (!Array.isArray(was?.rich)) return note;
  if ((note.body || '') === (was.body || '')) return { ...note, rich: was.rich, ...(was.docRev ? { docRev: was.docRev } : {}) };
  return { ...note, rich: reformat(note.body || '', cleanBlocks(was.rich)) };
}

/** An app from before tasks could be partly done leaves `part` out when it saves one (the others keep it, if only as
 *  {}): the progress stays. */
function keepParts(task, saved) {
  if (!task || task.part || !saved) return task;
  const { part } = JSON.parse(saved) || {};
  return part ? { ...task, part } : task;
}

/** Saves the server's own change to a record, unless it changed since `version`. Returns the new version, or null. */
export async function replaceRecord(userId, kind, id, version, data, updatedAt) {
  const tx = await db.transaction('write');
  try {
    const cur = (await tx.execute({ sql: 'SELECT version, deleted FROM records WHERE user_id = ? AND kind = ? AND id = ?', args: [userId, kind, id] })).rows[0];
    if (!cur || cur.deleted || Number(cur.version) !== version) { await tx.rollback(); return null; }
    const seq = Number((await tx.execute({ sql: 'SELECT seq FROM users WHERE id = ?', args: [userId] })).rows[0].seq) + 1;
    await tx.execute({ sql: 'UPDATE records SET data = ?, updated_at = ?, version = ? WHERE user_id = ? AND kind = ? AND id = ?', args: [JSON.stringify(data), updatedAt, seq, userId, kind, id] });
    await tx.execute({ sql: 'UPDATE users SET seq = ? WHERE id = ?', args: [seq, userId] });
    await tx.commit();
    return seq;
  } catch (e) {
    await tx.rollback().catch(() => {});
    throw e;
  } finally {
    tx.close();
  }
}

export async function sync(userId, since, changes) {
  const tx = await db.transaction('write');
  try {
    const u = await tx.execute({ sql: 'SELECT seq FROM users WHERE id = ?', args: [userId] });
    let seq = Number(u.rows[0].seq);
    for (const c of changes) {
      if (!KINDS.has(c.kind) || typeof c.id !== 'string' || !c.id || c.id.length > 100) continue;
      const id = c.kind === 'settings' ? 'main' : c.id.toUpperCase();
      const updatedAt = Math.floor(Number(c.updatedAt) || 0);
      const cur = await tx.execute({
        sql: `SELECT updated_at${c.kind === 'note' || c.kind === 'task' ? ', data' : ''} FROM records WHERE user_id = ? AND kind = ? AND id = ?`,
        args: [userId, c.kind, id],
      });
      if (cur.rows.length && Number(cur.rows[0].updated_at) > updatedAt) continue; // server copy is newer
      const value = c.deleted ? c.data : c.kind === 'note' ? keepFormatting(c.data, cur.rows[0]?.data) : c.kind === 'task' ? keepParts(c.data, cur.rows[0]?.data) : c.data;
      const data = c.deleted ? null : JSON.stringify(value ?? null);
      if (data && data.length > (c.kind === 'note' ? MAX_NOTE : 200_000)) continue;
      seq += 1;
      await tx.execute({
        sql: `INSERT INTO records (user_id, kind, id, data, updated_at, deleted, version)
              VALUES (?, ?, ?, ?, ?, ?, ?)
              ON CONFLICT (user_id, kind, id) DO UPDATE SET
                data = excluded.data, updated_at = excluded.updated_at,
                deleted = excluded.deleted, version = excluded.version`,
        args: [userId, c.kind, id, data, updatedAt, c.deleted ? 1 : 0, seq],
      });
    }
    await tx.execute({ sql: 'UPDATE users SET seq = ? WHERE id = ?', args: [seq, userId] });
    const out = await tx.execute({
      sql: `SELECT kind, id, data, updated_at, deleted, version FROM records
            WHERE user_id = ? AND version > ? ORDER BY version`,
      args: [userId, Math.max(0, Number(since) || 0)],
    });
    await tx.commit();
    return {
      cursor: seq,
      changes: out.rows.map(r => ({
        kind: r.kind,
        id: r.id,
        updatedAt: Number(r.updated_at),
        deleted: Boolean(r.deleted),
        data: r.data ? JSON.parse(r.data) : null,
      })),
    };
  } catch (e) {
    await tx.rollback().catch(() => {});
    throw e;
  } finally {
    tx.close();
  }
}
