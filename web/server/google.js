// Server-side Google Calendar for the web app. Needs a "Web application" OAuth client:
//   GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET, and PUBLIC_URL (e.g. https://cadence.example.com)
// with redirect URI  {PUBLIC_URL}/api/google/callback  registered in Google Cloud Console.
import { randomBytes } from 'node:crypto';
import { db } from './db.js';

// Overridable only for local tests (test/google-mock.js); production always talks to Google.
const CALENDAR_API = (!process.env.VERCEL && process.env.GOOGLE_API_BASE) || 'https://www.googleapis.com/calendar/v3';
const TASKS_API = (!process.env.VERCEL && process.env.GOOGLE_API_BASE?.replace('/calendar/v3', '/tasks/v1')) || 'https://tasks.googleapis.com/tasks/v1';
const TASKS_SCOPE = 'https://www.googleapis.com/auth/tasks';
// Notes ↔ Google Docs. drive.file only reaches files Cadence itself made. It's asked for separately, when you turn that on.
export const DOCS_SCOPE = 'https://www.googleapis.com/auth/drive.file';
const mock = !process.env.VERCEL && process.env.GOOGLE_API_BASE?.replace('/calendar/v3', '');
export const DRIVE_API = mock ? `${mock}/drive/v3` : 'https://www.googleapis.com/drive/v3';
export const DOCS_API = mock ? `${mock}/docs/v1` : 'https://docs.googleapis.com/v1';

const SCOPES = [
  'https://www.googleapis.com/auth/calendar.readonly',
  'https://www.googleapis.com/auth/calendar.events',
  TASKS_SCOPE,
  'email',
].join(' ');

export const googleConfigured = () => Boolean(process.env.GOOGLE_CLIENT_ID && process.env.GOOGLE_CLIENT_SECRET);
const redirectUri = origin => `${process.env.PUBLIC_URL || origin}/api/google/callback`;

/** `docs`: to turn on notes in Google Docs. If Google is connected already, that's the only thing asked for. */
export async function authUrl(userId, origin, { docs = false } = {}) {
  const state = randomBytes(16).toString('base64url') + (docs ? '.docs' : '');
  const had = docs ? (await db.execute({ sql: 'SELECT email FROM google_tokens WHERE user_id = ?', args: [userId] })).rows[0] : null;
  await db.execute({ sql: 'DELETE FROM oauth_states WHERE created_at < ?', args: [Date.now() - 10 * 60_000] });
  await db.execute({ sql: 'INSERT INTO oauth_states (state, user_id, created_at) VALUES (?, ?, ?)', args: [state, userId, Date.now()] });
  const p = new URLSearchParams({
    client_id: process.env.GOOGLE_CLIENT_ID,
    redirect_uri: redirectUri(origin),
    response_type: 'code',
    scope: had ? `email ${DOCS_SCOPE}` : docs ? `${SCOPES} ${DOCS_SCOPE}` : SCOPES,
    ...(had?.email ? { login_hint: had.email } : {}),
    access_type: 'offline',
    include_granted_scopes: 'true',
    prompt: 'consent',
    state,
  });
  return `https://accounts.google.com/o/oauth2/v2/auth?${p}`;
}

async function postForm(url, form) {
  const r = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams(form),
  });
  const json = await r.json().catch(() => ({}));
  if (!r.ok) throw Object.assign(new Error(json.error_description || json.error || `HTTP ${r.status}`), { status: r.status });
  return json;
}

export async function handleCallback(params, origin) {
  const state = params.get('state') || '';
  const r = await db.execute({ sql: 'SELECT user_id, created_at FROM oauth_states WHERE state = ?', args: [state] });
  await db.execute({ sql: 'DELETE FROM oauth_states WHERE state = ?', args: [state] });
  const row = r.rows[0];
  if (!row || Date.now() - Number(row.created_at) > 10 * 60_000) throw new Error('Sign-in expired. Try again.');
  const pending = { userId: row.user_id }, docs = state.endsWith('.docs');
  if (params.get('error')) throw new Error(params.get('error'));
  const tok = await postForm('https://oauth2.googleapis.com/token', {
    client_id: process.env.GOOGLE_CLIENT_ID,
    client_secret: process.env.GOOGLE_CLIENT_SECRET,
    code: params.get('code'),
    grant_type: 'authorization_code',
    redirect_uri: redirectUri(origin),
  });
  if (!tok.refresh_token) throw new Error('Google did not return a refresh token.');
  let email = null;
  try {
    const info = await fetch('https://www.googleapis.com/oauth2/v3/userinfo', { headers: { Authorization: `Bearer ${tok.access_token}` } });
    email = (await info.json()).email ?? null;
  } catch { /* optional */ }
  if (docs) {
    if (!tok.scope?.includes(DOCS_SCOPE)) throw new Error('The box for Google Drive wasn’t ticked, so notes stay in Ostinary only.');
    const had = (await db.execute({ sql: 'SELECT email FROM google_tokens WHERE user_id = ?', args: [pending.userId] })).rows[0];
    if (had?.email && email && had.email !== email) throw new Error(`Ostinary is connected to ${had.email}, but you picked ${email}. Pick the same account, or disconnect the other one in Settings first.`);
  }
  await db.execute({
    sql: `INSERT INTO google_tokens (user_id, refresh_token, access_token, expires_at, email, scopes) VALUES (?, ?, ?, ?, ?, ?)
          ON CONFLICT (user_id) DO UPDATE SET refresh_token = excluded.refresh_token,
            access_token = excluded.access_token, expires_at = excluded.expires_at, email = excluded.email, scopes = excluded.scopes`,
    args: [pending.userId, tok.refresh_token, tok.access_token, Date.now() + (tok.expires_in ?? 3600) * 1000, email, tok.scope ?? null],
  });
  return { userId: pending.userId, docs, email };
}

export async function status(userId) {
  const r = await db.execute({ sql: 'SELECT email, scopes FROM google_tokens WHERE user_id = ?', args: [userId] });
  const row = r.rows[0];
  // Connections made before Google Tasks support don't include it; connecting again adds it.
  return { configured: googleConfigured(), connected: Boolean(row), email: row?.email ?? null, tasks: Boolean(row?.scopes?.includes(TASKS_SCOPE)), docs: Boolean(row?.scopes?.includes(DOCS_SCOPE)) };
}

/** `expired`: Google ended the connection by itself, so connecting again carries on with the same docs. */
export async function disconnect(userId, { expired = false } = {}) {
  await stopChannels(userId).catch(() => {});
  const r = await db.execute({ sql: 'SELECT refresh_token FROM google_tokens WHERE user_id = ?', args: [userId] });
  if (r.rows[0]) {
    fetch('https://oauth2.googleapis.com/revoke', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ token: r.rows[0].refresh_token }),
    }).catch(() => {});
  }
  await db.execute({ sql: 'DELETE FROM google_tokens WHERE user_id = ?', args: [userId] });
  if (!expired) {
    await db.execute({ sql: "DELETE FROM note_docs WHERE user_id = ? AND state <> 'off'", args: [userId] });
    await db.execute({ sql: 'UPDATE note_docs SET doc_id = NULL, url = NULL, title = NULL, kept = NULL, bases = NULL, last = NULL, shown = NULL WHERE user_id = ?', args: [userId] });
    await db.execute({ sql: 'DELETE FROM google_docs WHERE user_id = ?', args: [userId] });
  }
}

async function accessToken(userId) {
  const r = await db.execute({ sql: 'SELECT * FROM google_tokens WHERE user_id = ?', args: [userId] });
  const t = r.rows[0];
  if (!t) throw Object.assign(new Error('Google Calendar is not connected.'), { status: 409 });
  if (t.access_token && Number(t.expires_at) > Date.now() + 60_000) return t.access_token;
  try {
    const tok = await postForm('https://oauth2.googleapis.com/token', {
      client_id: process.env.GOOGLE_CLIENT_ID,
      client_secret: process.env.GOOGLE_CLIENT_SECRET,
      refresh_token: t.refresh_token,
      grant_type: 'refresh_token',
    });
    await db.execute({
      sql: 'UPDATE google_tokens SET access_token = ?, expires_at = ? WHERE user_id = ?',
      args: [tok.access_token, Date.now() + (tok.expires_in ?? 3600) * 1000, userId],
    });
    return tok.access_token;
  } catch (e) {
    if (e.status === 400 || e.status === 401) await disconnect(userId, { expired: true });
    throw Object.assign(new Error('Google access was revoked. Connect again in Settings.'), { status: 409 });
  }
}

async function api(userId, method, path, { query, body, base = CALENDAR_API } = {}) {
  const token = await accessToken(userId);
  const url = new URL(`${base}${path}`);
  for (const [k, v] of Object.entries(query ?? {})) url.searchParams.set(k, v);
  const r = await fetch(url, {
    method,
    headers: { Authorization: `Bearer ${token}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const json = await r.json().catch(() => ({}));
  if (!r.ok) throw Object.assign(new Error(json.error?.message || `Google returned ${r.status}`), { status: 502 });
  return json;
}

/** A Drive or Docs request. Errors carry Google's own status (`google`) and reason, because what to do differs. */
export async function call(userId, method, url, { query, body } = {}, again = true) {
  const token = await accessToken(userId), u = new URL(url);
  for (const [k, v] of Object.entries(query ?? {})) if (v != null) u.searchParams.set(k, v);
  const r = await fetch(u, {
    method, signal: AbortSignal.timeout(20_000),
    headers: { Authorization: `Bearer ${token}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const json = await r.json().catch(() => ({}));
  if (r.ok) return json;
  if (r.status === 401 && again) {   // a token that stopped working early: get a new one, once
    await db.execute({ sql: 'UPDATE google_tokens SET access_token = NULL WHERE user_id = ?', args: [userId] });
    return call(userId, method, url, { query, body }, false);
  }
  const e = json.error ?? {};
  throw Object.assign(new Error(e.message || `Google returned ${r.status}`), {
    status: 502, google: r.status, reason: e.details?.find(d => d.reason)?.reason || e.errors?.[0]?.reason || e.status || '',
  });
}

const enc = encodeURIComponent;

export async function calendars(userId) {
  const j = await api(userId, 'GET', '/users/me/calendarList');
  return (j.items ?? []).map(c => ({
    id: c.id, summary: c.summaryOverride || c.summary || c.id, primary: Boolean(c.primary),
    colorHex: c.backgroundColor ?? null, canWrite: c.accessRole === 'owner' || c.accessRole === 'writer',
  }));
}

export async function events(userId, calendarIds, timeMin, timeMax) {
  const ids = calendarIds.length ? calendarIds : ['primary'];
  const cals = await calendars(userId).catch(() => []);
  const color = id => cals.find(c => c.id === id || (id === 'primary' && c.primary))?.colorHex ?? null;
  const out = [];
  for (const calId of ids) {
    let pageToken;
    do {
      const j = await api(userId, 'GET', `/calendars/${enc(calId)}/events`, {
        query: { timeMin, timeMax, singleEvents: 'true', orderBy: 'startTime', maxResults: '2500', ...(pageToken ? { pageToken } : {}) },
      });
      for (const e of j.items ?? []) {
        if (e.status === 'cancelled' || !e.start) continue;
        const allDay = Boolean(e.start.date);
        out.push({
          id: `${calId}|${e.id}`, calendarID: calId, title: e.summary || '(No title)',
          start: e.start.dateTime || e.start.date, end: e.end?.dateTime || e.end?.date,
          isAllDay: allDay, location: e.location ?? null, description: e.description ?? null, link: e.htmlLink ?? null, colorHex: color(calId),
          transparent: e.transparency === 'transparent',
        });
      }
      pageToken = j.nextPageToken;
    } while (pageToken);
  }
  return out;
}

/** Events in a window plus raw IDs of events deleted/cancelled in Google (showDeleted tombstones). */
export async function eventsWithCancelled(userId, calendarIds, timeMin, timeMax) {
  const ids = calendarIds.length ? calendarIds : ['primary'];
  const events = [], cancelled = [];
  for (const calId of ids) {
    let pageToken;
    do {
      const j = await api(userId, 'GET', `/calendars/${enc(calId)}/events`, {
        query: { timeMin, timeMax, singleEvents: 'true', showDeleted: 'true', maxResults: '2500', ...(pageToken ? { pageToken } : {}) },
      });
      for (const e of j.items ?? []) {
        if (e.status === 'cancelled') { cancelled.push(e.id); continue; }
        if (e.start) events.push(shapeEvent(e, calId));
      }
      pageToken = j.nextPageToken;
    } while (pageToken);
  }
  return { events, cancelled };
}

/** One event by ID, or null if it's gone/cancelled. */
export async function eventById(userId, calendarId, eventId) {
  try {
    const e = await api(userId, 'GET', `/calendars/${enc(calendarId)}/events/${enc(eventId)}`);
    return e.status === 'cancelled' || !e.start ? null : shapeEvent(e, calendarId);
  } catch (err) {
    if (/404|410|Not Found|deleted/i.test(err.message)) return null;
    throw err;
  }
}

function shapeEvent(e, calId) {
  return {
    id: `${calId}|${e.id}`, calendarID: calId, title: e.summary || '(No title)',
    start: e.start.dateTime || e.start.date, end: e.end?.dateTime || e.end?.date,
    isAllDay: Boolean(e.start.date), location: e.location ?? null, description: e.description ?? null, link: e.htmlLink ?? null,
    transparent: e.transparency === 'transparent',
  };
}

// ---------- push notifications (watch channels) ----------
const pushAddress = () => {
  const base = process.env.PUBLIC_URL || '';
  return base.startsWith('https://') ? `${base}/api/google/webhook` : null;
};

export async function stopChannels(userId) {
  const r = await db.execute({ sql: 'SELECT * FROM google_channels WHERE user_id = ?', args: [userId] });
  for (const ch of r.rows) {
    await api(userId, 'POST', '/channels/stop', { body: { id: ch.channel_id, resourceId: ch.resource_id } }).catch(() => {});
  }
  await db.execute({ sql: 'DELETE FROM google_channels WHERE user_id = ?', args: [userId] });
}

/** (Re)subscribes to change notifications for the user's calendars. Returns how many are watched. */
export async function watch(userId) {
  const address = pushAddress();
  if (!address) return 0;
  const t = (await db.execute({ sql: 'SELECT calendar_ids FROM google_tokens WHERE user_id = ?', args: [userId] })).rows[0];
  if (!t) return 0;
  const ids = JSON.parse(t.calendar_ids || '[]');
  await stopChannels(userId);
  let n = 0;
  for (const calId of ids.length ? ids : ['primary']) {
    const channelId = randomBytes(16).toString('hex');
    const token = randomBytes(24).toString('base64url');
    const j = await api(userId, 'POST', `/calendars/${enc(calId)}/events/watch`, {
      body: { id: channelId, type: 'web_hook', address, token, params: { ttl: '604800' } },
    });
    await db.execute({
      sql: 'INSERT INTO google_channels (channel_id, user_id, calendar_id, resource_id, token, expiration) VALUES (?, ?, ?, ?, ?, ?)',
      args: [channelId, userId, calId, j.resourceId ?? null, token, Number(j.expiration) || Date.now() + 6 * 86_400_000],
    });
    n++;
  }
  return n;
}

export async function setPreferences(userId, { calendars, timeZone }) {
  await db.execute({
    sql: 'UPDATE google_tokens SET calendar_ids = ?, time_zone = ? WHERE user_id = ?',
    args: [JSON.stringify(Array.isArray(calendars) ? calendars.slice(0, 20) : []), String(timeZone || 'UTC').slice(0, 64), userId],
  });
}

export async function channelFor(channelId) {
  return (await db.execute({ sql: 'SELECT * FROM google_channels WHERE channel_id = ?', args: [channelId] })).rows[0] ?? null;
}

export async function freeBusy(userId, calendarIds, timeMin, timeMax) {
  const ids = calendarIds.length ? calendarIds : ['primary'];
  const j = await api(userId, 'POST', '/freeBusy', { body: { timeMin, timeMax, items: ids.map(id => ({ id })) } });
  return Object.values(j.calendars ?? {}).flatMap(c => c.busy ?? []);
}

export async function createEvent(userId, e) {
  const tz = e.timeZone || 'UTC';
  const body = { summary: e.title, description: e.details ?? '' };
  if (e.allDay) {
    body.start = { date: e.startDate };
    body.end = { date: e.endDate };
  } else {
    body.start = { dateTime: e.start, timeZone: tz };
    body.end = { dateTime: e.end, timeZone: tz };
  }
  if (e.busy != null) body.transparency = e.busy ? 'opaque' : 'transparent';
  if (e.attendees?.length) body.attendees = e.attendees.map(a => ({ email: a.email, displayName: a.name }));
  if (e.rrule) body.recurrence = [e.rrule];
  const query = { sendUpdates: e.attendees?.length ? 'all' : 'none' };
  if (e.addMeetLink) {
    body.conferenceData = { createRequest: { requestId: randomBytes(8).toString('hex'), conferenceSolutionKey: { type: 'hangoutsMeet' } } };
    query.conferenceDataVersion = '1';
  }
  const j = await api(userId, 'POST', `/calendars/${enc(e.calendarID || 'primary')}/events`, { query, body });
  return { id: j.id, link: j.htmlLink, calendarID: e.calendarID || 'primary' };
}

/**
 * Pushes a Cadence edit of a synced event back to Google (title, notes, time, open/closed). Fields left out stay
 * as they are in Google, so a drag on the calendar can change just the time.
 */
export async function updateEvent(userId, e) {
  const tz = e.timeZone || 'UTC';
  const body = {};
  if (e.title != null) body.summary = e.title;
  if (e.details != null) body.description = e.details;
  if (e.start == null && e.startDate == null) { /* time unchanged */ } else if (e.allDay) {
    body.start = { date: e.startDate, dateTime: null, timeZone: null };
    body.end = { date: e.endDate, dateTime: null, timeZone: null };
  } else {
    body.start = { dateTime: e.start, timeZone: tz, date: null };
    body.end = { dateTime: e.end, timeZone: tz, date: null };
  }
  if (e.busy != null) body.transparency = e.busy ? 'opaque' : 'transparent';
  const j = await api(userId, 'PATCH', `/calendars/${enc(e.calendarID || 'primary')}/events/${enc(e.eventId)}`, { body });
  return { id: j.id, link: j.htmlLink };
}

/** Deletes a synced event from Google Calendar. Already-gone counts as success. */
export async function deleteEvent(userId, { calendarID, eventId }) {
  try {
    await api(userId, 'DELETE', `/calendars/${enc(calendarID || 'primary')}/events/${enc(eventId)}`);
  } catch (err) {
    if (!/404|410|Not Found|deleted/i.test(err.message)) throw err;
  }
  return { ok: true };
}

// ---------- Google Tasks ----------
const tasksApi = (userId, method, path, opts = {}) => api(userId, method, path, { ...opts, base: TASKS_API });

/** Every task list and its tasks (completed and deleted ones too, so Cadence can hide them). */
export async function googleTasks(userId) {
  const lists = (await tasksApi(userId, 'GET', '/users/@me/lists', { query: { maxResults: '20' } })).items ?? [];
  const tasks = [];
  for (const l of lists) {
    let pageToken;
    do {
      const j = await tasksApi(userId, 'GET', `/lists/${enc(l.id)}/tasks`, {
        query: { maxResults: '100', showCompleted: 'true', showHidden: 'true', showDeleted: 'true', ...(pageToken ? { pageToken } : {}) },
      });
      for (const t of j.items ?? []) {
        if (!t.title && !t.notes) continue;   // Google's empty placeholder rows
        tasks.push({ id: t.id, listId: l.id, listTitle: l.title, title: t.title || '(No title)', notes: t.notes ?? '',
          due: t.due ? t.due.slice(0, 10) : null, status: t.status, deleted: Boolean(t.deleted), link: t.webViewLink ?? null });
      }
      pageToken = j.nextPageToken;
    } while (pageToken && tasks.length < 1000);
  }
  return { lists: lists.map(l => ({ id: l.id, title: l.title })), tasks };
}

const taskBody = t => ({
  ...(t.title != null ? { title: t.title } : {}), ...(t.notes != null ? { notes: t.notes } : {}),
  ...(t.due !== undefined ? { due: t.due ? `${t.due}T00:00:00.000Z` : null } : {}),
  ...(t.status ? { status: t.status, ...(t.status === 'needsAction' ? { completed: null } : {}) } : {}),
});

export async function createGoogleTask(userId, t) {
  const j = await tasksApi(userId, 'POST', `/lists/${enc(t.listId || '@default')}/tasks`, { body: taskBody(t) });
  return { id: j.id, listId: t.listId || '@default', link: j.webViewLink ?? null };
}

export async function updateGoogleTask(userId, t) {
  const j = await tasksApi(userId, 'PATCH', `/lists/${enc(t.listId || '@default')}/tasks/${enc(t.taskId)}`, { body: taskBody(t) });
  return { id: j.id, status: j.status };
}
