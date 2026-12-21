// Client-side data store + sync with the server (and through it, the Mac app).
// Edits apply locally at once, are queued, and pushed; the server answers with everything
// that changed since our cursor. Conflicts resolve last-writer-wins per record.
import * as M from './model.js';
import { cleanBlocks, textOf } from './richtext.js';

async function api(path, { method = 'GET', body } = {}) {
  const r = await fetch(path, {
    method,
    credentials: 'same-origin',
    headers: body ? { 'Content-Type': 'application/json' } : {},
    body: body ? JSON.stringify(body) : undefined,
  });
  const json = await r.json().catch(() => ({}));
  if (!r.ok) throw Object.assign(new Error(json.error || `Request failed (${r.status})`), { status: r.status });
  return json;
}

const device = (key, fallback) => {
  try { const v = localStorage.getItem(`cadence:device:${key}`); return v == null ? fallback : JSON.parse(v); }
  catch { return fallback; }
};
const setDevice = (key, value) => { try { localStorage.setItem(`cadence:device:${key}`, JSON.stringify(value)); } catch { /* storage blocked */ } };

class Store {
  user = null;
  tasks = new Map();
  reflections = new Map();
  focus = new Map();       // focus sessions
  screen = new Map();      // daily screen-time summaries ("yyyy-MM-dd|DEVICE")
  projects = new Map();    // projects with nested subtasks and deadlines
  courses = new Map();     // study courses (periods, phase, mistakes, flashcards)
  studyLogs = new Map();   // finished study sessions
  notes = new Map();       // Notes tool
  customReminders = new Map(); // Reminders tool
  lists = new Map();       // to-do lists (a topic, project or class) holding tasks and habits
  settings = structuredClone(M.DEFAULT_SETTINGS);
  stamps = new Map();      // "kind|id" -> updatedAt (ms) of our copy
  pending = new Map();     // "kind|id" -> change waiting to be pushed
  cursor = 0;
  syncState = { status: 'idle', lastSynced: null, error: null };
  google = { configured: false, connected: false, email: null, calendars: [], events: new Map(), months: new Set(), loading: new Set() };
  docs = { on: false, notes: {} };   // notes in Google Docs (server/notedocs.js)
  #listeners = new Set();
  #syncListeners = new Set();
  syncing = false;
  #pushTimer = null;
  #syncing = null;

  // ---------- device-only preferences ----------
  device = device;
  setDevice = setDevice;

  subscribe(fn) { this.#listeners.add(fn); return () => this.#listeners.delete(fn); }
  emit() {
    // Lets the public home page show "Open Cadence" from its first frame.
    try { this.user ? localStorage.setItem('cadence:signedIn', '1') : localStorage.removeItem('cadence:signedIn'); } catch { /* storage blocked */ }
    for (const fn of this.#listeners) fn();
  }
  /** Lightweight channel for the sync indicator, so it can animate without re-rendering the page. */
  onSync(fn) { this.#syncListeners.add(fn); return () => this.#syncListeners.delete(fn); }
  #notifySync() { for (const fn of this.#syncListeners) fn(); }

  // ---------- auth ----------
  async boot() {
    try {
      const { user } = await api('/api/me');
      this.user = user;
      this.#loadCache();
      this.emit();
      await this.sync();
      this.refreshGoogle();
      this.refreshDocs();
      this.refreshCalendly();
    } catch (e) {
      if (e.status !== 401) this.syncState = { ...this.syncState, status: 'offline', error: e.message };
      this.user = null;
      this.emit();
    }
    setInterval(() => this.user && this.sync(), 20_000);
    addEventListener('focus', () => this.user && this.sync());
    addEventListener('online', () => this.user && this.sync());
  }

  async signIn(username, password, { create, remember }) {
    const { user } = await api(create ? '/api/register' : '/api/login', {
      method: 'POST', body: { username, password, remember, device: 'web' },
    });
    this.user = user;
    this.#resetData();
    this.#loadCache();
    this.emit();
    await this.sync();
    this.refreshGoogle();
    this.refreshDocs();
    this.refreshCalendly();
  }

  async signOut() {
    await api('/api/logout', { method: 'POST', body: {} }).catch(() => {});
    try { localStorage.removeItem(this.#cacheKey()); } catch { /* ignore */ }
    this.user = null;
    this.#resetData();
    this.emit();
  }

  /** Permanently deletes the account on the server, then forgets everything locally. */
  async deleteAccount(password) {
    await api('/api/account/delete', { method: 'POST', body: { password } });
    try { localStorage.removeItem(this.#cacheKey()); } catch { /* ignore */ }
    this.user = null;
    this.#resetData();
    this.emit();
  }

  #resetData() {
    this.tasks = new Map(); this.reflections = new Map(); this.stamps = new Map(); this.pending = new Map();
    this.focus = new Map(); this.screen = new Map(); this.projects = new Map();
    this.courses = new Map(); this.studyLogs = new Map(); this.notes = new Map(); this.customReminders = new Map(); this.lists = new Map();
    this.settings = structuredClone(M.DEFAULT_SETTINGS); this.cursor = 0;
    this.google = { configured: false, connected: false, email: null, calendars: [], events: new Map(), months: new Set(), loading: new Set() };
    this.docs = { on: false, notes: {} };
    clearTimeout(this.#docsTimer); this.#docsIds.clear(); this.#docsCheck = false;
  }

  // ---------- local cache (fast start + offline edits survive reloads) ----------
  #cacheKey() { return `cadence:data:${this.user?.username?.toLowerCase()}`; }

  #loadCache() {
    try {
      const c = JSON.parse(localStorage.getItem(this.#cacheKey()) || 'null');
      if (!c) return;
      this.tasks = new Map(c.tasks.map(t => [t.id, t]));
      this.reflections = new Map(c.reflections.map(r => [r.id, r]));
      this.focus = new Map((c.focus || []).map(f => [f.id, f]));
      this.screen = new Map((c.screen || []).map(d => [d.id, d]));
      this.projects = new Map((c.projects || []).map(p => [p.id, p]));
      this.courses = new Map((c.courses || []).map(x => [x.id, x]));
      this.studyLogs = new Map((c.studyLogs || []).map(x => [x.id, x]));
      this.notes = new Map((c.notes || []).map(x => [x.id, x]));
      this.customReminders = new Map((c.customReminders || []).map(x => [x.id, x]));
      this.lists = new Map((c.lists || []).map(x => [x.id, x]));
      this.settings = { ...structuredClone(M.DEFAULT_SETTINGS), ...c.settings };
      this.stamps = new Map(c.stamps);
      this.pending = new Map(c.pending);
      this.cursor = c.cursor || 0;
    } catch { /* corrupt or blocked cache: start from the server */ }
  }

  #saveCache() {
    if (!this.user) return;
    try {
      localStorage.setItem(this.#cacheKey(), JSON.stringify({
        tasks: [...this.tasks.values()], reflections: [...this.reflections.values()], settings: this.settings,
        focus: [...this.focus.values()], screen: [...this.screen.values()], projects: [...this.projects.values()],
        courses: [...this.courses.values()], studyLogs: [...this.studyLogs.values()], notes: [...this.notes.values()], customReminders: [...this.customReminders.values()],
        lists: [...this.lists.values()],
        stamps: [...this.stamps], pending: [...this.pending], cursor: this.cursor,
      }));
    } catch { /* storage full or blocked */ }
  }

  // ---------- sync ----------
  #queue(kind, id, data, deleted = false) {
    const now = Date.now();
    const key = `${kind}|${id}`;
    this.stamps.set(key, now);
    this.pending.set(key, { kind, id, updatedAt: now, deleted, data: deleted ? null : data });
    this.#saveCache();
    this.emit();
    clearTimeout(this.#pushTimer);
    this.#pushTimer = setTimeout(() => this.sync(), 400);
  }

  sync() {
    if (!this.user) return Promise.resolve();
    if (this.#syncing) return this.#syncing.then(() => (this.pending.size ? this.sync() : undefined));
    this.#syncing = this.#doSync().finally(() => { this.#syncing = null; });
    return this.#syncing;
  }

  async #doSync() {
    const sent = [...this.pending.values()];
    const before = this.syncState.status;
    let changed = false;
    this.syncing = true;
    this.#notifySync();
    try {
      const res = await api('/api/sync', { method: 'POST', body: { since: this.cursor, changes: sent } });
      // Only clear what we sent and haven't edited again since.
      for (const c of sent) {
        const key = `${c.kind}|${c.id}`;
        if (this.pending.get(key)?.updatedAt === c.updatedAt) this.pending.delete(key);
      }
      changed = this.#applyRemote(res.changes) || sent.length > 0;
      this.cursor = res.cursor;
      this.syncState = { status: 'synced', lastSynced: new Date(), error: null };
    } catch (e) {
      if (e.status === 401) { this.user = null; this.emit(); return; }
      this.syncState = { ...this.syncState, status: 'offline', error: navigator.onLine ? e.message : 'Offline. Changes will sync when the connection returns.' };
    }
    this.syncing = false;
    this.#notifySync();
    this.#saveCache();
    // Only re-render when something visible changed; a quiet poll shouldn't rebuild the page.
    if (changed || before !== this.syncState.status) this.emit();
  }

  #applyRemote(changes) {
    let applied = false;
    for (const c of changes) {
      const id = c.kind === 'settings' ? 'main' : c.id;
      const key = `${c.kind}|${id}`;
      if (this.pending.has(key) && this.pending.get(key).updatedAt > c.updatedAt) continue;
      if ((this.stamps.get(key) ?? -1) > c.updatedAt) continue;
      if (this.stamps.get(key) === c.updatedAt) continue; // our own change echoed back
      this.stamps.set(key, c.updatedAt);
      applied = true;
      if (c.kind === 'task') {
        if (c.deleted) this.tasks.delete(id); else this.tasks.set(id, { ...c.data, id });
      } else if (c.kind === 'reflection') {
        if (c.deleted) this.reflections.delete(id); else this.reflections.set(id, { ...c.data, id });
      } else if (c.kind === 'course' || c.kind === 'study' || c.kind === 'note' || c.kind === 'reminder' || c.kind === 'list') {
        const map = c.kind === 'course' ? this.courses : c.kind === 'study' ? this.studyLogs : c.kind === 'reminder' ? this.customReminders : c.kind === 'list' ? this.lists : this.notes;
        if (c.deleted) map.delete(id); else map.set(id, { ...c.data, id });
      } else if (c.kind === 'project') {
        if (c.deleted) this.projects.delete(id); else this.projects.set(id, { ...c.data, id });
      } else if (c.kind === 'focus' || c.kind === 'screen') {
        const map = this[c.kind];
        if (c.deleted) map.delete(id); else map.set(id, { ...c.data, id });
      } else if (c.kind === 'settings' && !c.deleted && c.data) {
        this.settings = { ...structuredClone(M.DEFAULT_SETTINGS), ...c.data };
      }
    }
    return applied;
  }

  // ---------- study and notes ----------
  #put(kind, map, rec) { const next = { ...rec, updatedAt: M.iso(new Date()) }; map.set(next.id, next); this.#queue(kind, next.id, next); return next; }
  upsertCourse(c) { return this.#put('course', this.courses, c); }
  editCourse(id, fn) { const cur = this.courses.get(id); if (!cur) return; const copy = structuredClone(cur); this.upsertCourse(fn(copy) || copy); }
  deleteCourse(id) { this.courses.delete(id); this.#queue('course', id, null, true); }
  get activeCourses() { return [...this.courses.values()].filter(c => !c.archived).sort((a, b) => a.title.localeCompare(b.title)); }
  saveStudyLog(l) { return this.#put('study', this.studyLogs, l); }
  deleteStudyLog(id) { this.studyLogs.delete(id); this.#queue('study', id, null, true); }
  get sortedStudyLogs() { return [...this.studyLogs.values()].sort((a, b) => String(b.startedAt).localeCompare(String(a.startedAt))); }
  studyMinutes(day) { return [...this.studyLogs.values()].filter(l => M.sameDay(new Date(l.startedAt), day)).reduce((n, l) => n + (l.minutes || 0), 0); }
  get studyStreak() {
    const days = new Set([...this.studyLogs.values()].filter(l => l.minutes > 0).map(l => M.dateKey(new Date(l.startedAt))));
    let d = M.startOfDay(new Date()), n = 0;
    if (!days.has(M.dateKey(d))) d = M.addDays(d, -1);
    while (days.has(M.dateKey(d))) { n++; d = M.addDays(d, -1); }
    return n;
  }
  get dueCardCount() { return this.activeCourses.reduce((n, c) => n + M.dueCards(c).length, 0); }
  upsertNote(n) { const saved = this.#put('note', this.notes, n); this.#docsSoon(n.id); return saved; }
  /** Formatted text from the editor. `docRev`: which synced version it was typed in (server/notedocs.js needs to know). */
  writeNote(id, blocks, docRev) {
    const n = this.notes.get(id);
    if (!n) return;
    const { docRev: _, ...rest } = n, rich = cleanBlocks(blocks);
    this.upsertNote({ ...rest, body: textOf(rich), rich, ...(docRev ? { docRev } : {}) });
  }
  deleteNote(id) { this.notes.delete(id); this.#queue('note', id, null, true); }
  upsertCustomReminder(r) { return this.#put('reminder', this.customReminders, r); }
  editCustomReminder(id, fn) { const cur = this.customReminders.get(id); if (!cur) return; const copy = structuredClone(cur); this.upsertCustomReminder(fn(copy) || copy); }
  deleteCustomReminder(id) { this.customReminders.delete(id); this.#queue('reminder', id, null, true); }
  get sortedCustomReminders() { return [...this.customReminders.values()].sort((a, b) => String(a.createdAt).localeCompare(String(b.createdAt))); }
  get sortedNotes() {
    return [...this.notes.values()].sort((a, b) => (Boolean(b.pinned) - Boolean(a.pinned)) || String(b.updatedAt || b.createdAt).localeCompare(String(a.updatedAt || a.createdAt)));
  }

  // ---------- lists (see M.listSections) ----------
  upsertList(l) { return this.#put('list', this.lists, l); }
  editList(id, fn) { const cur = this.lists.get(id); if (!cur) return; const copy = structuredClone(cur); this.upsertList(fn(copy) || copy); }
  /** Deletes the list only: its tasks and habits stay where they are on Today, the calendars and Habits. */
  deleteList(id) { this.lists.delete(id); this.#queue('list', id, null, true); }
  /** Lists in the order they were made. */
  get activeLists() { return [...this.lists.values()].filter(l => !l.archived).sort((a, b) => String(a.createdAt).localeCompare(String(b.createdAt)) || a.title.localeCompare(b.title)); }
  listOf(taskId) { return M.listOfTask(this.activeLists, taskId); }
  /** Puts a task or habit in a list (taking it out of any other), or in none with a null `listId`. */
  setList(taskId, listId) { for (const l of M.moveToList([...this.lists.values()], taskId, listId || null)) this.upsertList(l); }

  // ---------- projects ----------
  upsertProject(p) {
    const next = { ...p, updatedAt: M.iso(new Date()) };
    this.projects.set(next.id, next);
    this.#queue('project', next.id, next);
  }
  /** Edits one project: `fn` gets a copy to change (and may return a new one). */
  editProject(id, fn) {
    const cur = this.projects.get(id);
    if (!cur) return;
    const copy = structuredClone(cur);
    this.upsertProject(fn(copy) || copy);
  }
  deleteProject(id) { this.projects.delete(id); this.#queue('project', id, null, true); }
  get activeProjects() {
    return [...this.projects.values()].filter(p => !p.archived)
      .sort((a, b) => (a.due || '9999').localeCompare(b.due || '9999') || a.title.localeCompare(b.title));
  }
  projectDeadlines(days = 7, today = new Date()) {
    return [...this.projects.values()].flatMap(p => M.projectDeadlines(p, days, today))
      .sort((a, b) => a.due.localeCompare(b.due) || a.title.localeCompare(b.title));
  }

  // ---------- mutations ----------
  upsertTask(task) {
    const t = { ...task, updatedAt: M.iso(new Date()) };
    this.tasks.set(t.id, t);
    this.#queue('task', t.id, t);
  }

  deleteTask(id) {
    const t = this.tasks.get(id);
    // Imported items are archived (hidden) so the next import doesn't bring them back.
    if (t?.source) { this.upsertTask({ ...t, archived: true }); return; }
    this.tasks.delete(id);
    this.#queue('task', id, null, true);
    this.setList(id, null);
  }

  /** Create/refresh imported tasks for one source in [from, to); archive ones that vanished upstream. */
  applyImport(source, items, from, to, { archiveMissing = true, archiveIds = new Set() } = {}) {
    let added = 0, updated = 0, removed = 0;
    const incoming = new Set(items.map(i => i.id));
    // Google also decides open/closed ("show as free/busy"); Calendly bookings keep whatever you chose.
    const fields = ['title', 'notes', 'startDate', 'timeMinutes', 'durationMinutes', 'externalURL', 'googleEventID', 'sourceCalendar',
      ...(source === 'google' ? ['busy'] : [])];
    for (const item of items) {
      const cur = this.tasks.get(item.id);
      if (!cur) { this.upsertTask(item); added++; continue; }
      if (cur.archived) continue;
      if (fields.some(f => (cur[f] ?? null) !== (item[f] ?? null))) {
        const next = { ...cur };
        for (const f of fields) { if (item[f] == null) delete next[f]; else next[f] = item[f]; }
        this.upsertTask(next); updated++;
      }
    }
    for (const t of [...this.tasks.values()]) {
      if (t.source !== source || t.archived || M.hasHistory(t)) continue;
      const s = new Date(t.startDate);
      const missing = archiveMissing && !incoming.has(t.id) && s >= M.startOfDay(from) && s < to;
      if (missing || archiveIds.has(t.id)) { this.upsertTask({ ...t, archived: true }); removed++; }
    }
    return { added, updated, removed };
  }

  /** `minutes`: how long it took, if you wrote it down. */
  complete(occ, text, minutes = null) {
    if (M.countWords(text) < this.settings.minReflectionWords) return false;
    const t = this.tasks.get(occ.task.id);
    if (!t) return false;
    if (M.timesOf(t) > 1) return this.completeSome(occ, [text], minutes);
    let key = occ.key;
    if (M.isBonus(t)) {
      // A bonus task goes under its next free check-off that day, and stops at its limit.
      if (M.bonusUsedUp(t, occ.day)) return false;
      if (t.completions?.[key]) key = M.nextBonusKey(t, occ.day);
    }
    const missed = { ...t.missed };
    delete missed[key];
    // Done in parts: the time is for all of them, and this reflection joins theirs.
    const parts = M.partCount(t, occ.day);
    minutes = Math.round(minutes || 0) + (parts ? M.partMinutes(t, occ.day) : 0);
    const timed = minutes > 0 ? { timeTaken: { ...t.timeTaken, [key]: minutes } } : {};
    this.upsertTask({ ...t, completions: { ...t.completions, [key]: M.iso(new Date()) }, missed, ...timed });
    for (const f of this.tasks.values()) if (f.after === t.id && !f.archived) this.upsertTask(M.armFollowUp(f, t.id, key));
    if (parts) this.#addUnits(t, { ...occ, key }, M.roundKey(t, occ.day), [`The rest: ${text.trim()}`], true, { inParts: true });
    else this.#addReflection(t, { ...occ, key }, text);
    if (t.source === 'gtasks') this.onGoogleTaskChange?.(t, { status: 'completed' });
    this.focusMove(`${t.id}|${occ.key}`, 'finished', `${t.id}|${key}`);
    this.onComplete?.(this.tasks.get(t.id), key);
    return true;
  }

  /** A task done several times: one reflection for each time done now. They are kept together as one entry, and the
   *  last time checks the task off. `minutes` is for all of them, split evenly. Same as Store.completeSome. */
  completeSome(occ, texts, minutes = null) {
    const t = this.tasks.get(occ.task.id);
    if (!t) return false;
    if (M.timesOf(t) === 1) return this.complete(occ, texts.join('\n\n'), minutes);
    const o = M.makeOccurrence(t, occ.day), n = o.times, had = o.unitsDone;
    texts = texts.slice(0, n - had);
    if (o.resolved || !texts.length || texts.some(x => M.countWords(x) < this.settings.minReflectionWords)) return false;
    const now = M.iso(new Date()), round = M.roundKey(t, o.day), upTo = had + texts.length, all = upTo >= n;
    const next = { ...t, timesDone: { ...t.timesDone } };
    if (minutes > 0) {
      next.timeTaken = { ...t.timeTaken };
      for (let k = had + 1; k <= upTo; k++) next.timeTaken[`${o.key}#${k}`] = Math.max(1, Math.round(minutes / texts.length));
    }
    if (all) {
      delete next.timesDone[round];
      next.completions = { ...t.completions, [o.key]: now };
    } else {
      next.timesDone[round] = upTo;
      // A habit's steps start over for the next time.
      if (t.stepsDone?.[o.key]) { next.stepsDone = { ...t.stepsDone }; delete next.stepsDone[o.key]; }
    }
    if (!Object.keys(next.timesDone).length) delete next.timesDone;
    this.upsertTask(next);
    if (all) for (const f of this.tasks.values()) if (f.after === t.id && !f.archived) this.upsertTask(M.armFollowUp(f, t.id, o.key));
    this.#addUnits(t, o, round, texts.map((x, i) => `${had + 1 + i} of ${n}: ${x.trim()}`), had > 0);
    if (all && t.source === 'gtasks') this.onGoogleTaskChange?.(t, { status: 'completed' });
    const ids = texts.map((_, i) => M.unitId(t, o.day, had + 1 + i));
    this.focusMove(o.id, 'finished', ids, all);
    this.onUnits?.(this.tasks.get(t.id), o.id, ids);
    if (all) this.onComplete?.(this.tasks.get(t.id), o.key);
    return true;
  }
  /** "I did part of it": `n` is how much is done by now, out of `of` things (`unit` names them; without `of` it's a
   *  percentage). It gets its own reflection, kept with the other parts'. All of it checks the task off. Same as
   *  Store.completePart. */
  completePart(occ, n, { of = null, unit = '' } = {}, text = '', minutes = null) {
    const t0 = this.tasks.get(occ.task.id);
    if (!t0 || !M.canDoPart(t0) || !(n >= 1) || M.countWords(text) < this.settings.minReflectionWords) return false;
    const t = M.setPartSize(t0, of, unit), o = M.makeOccurrence(t, occ.day);
    if (o.resolved) return false;
    if (n >= M.partTotal(t)) { if (t !== t0) this.upsertTask(t); return this.complete(o, text, minutes); }
    const had = M.partCount(t, o.day), next = M.addPart(t, o.day, n, minutes);
    this.upsertTask(next);
    this.#addUnits(t, o, M.roundKey(t, o.day), [`${M.partLabel(next, M.partDone(next, o.day))}: ${text.trim()}`], had > 0, { inParts: true, outcome: 'part' });
    // A focus session it was ticked in keeps its time points; the ones for finishing it come when it's finished.
    this.focusMove(o.id, 'dropped');
    return true;
  }
  /** Takes back the last part (its reflection stays, like unchecking anything). */
  takeBackPart(occ) {
    const t = this.tasks.get(occ.task.id);
    if (t && M.partCount(t, occ.day)) this.upsertTask(M.dropPart(t, occ.day));
  }

  /** Adds to this round's reflection (the first time starts one). It's filed under the day of its latest time.
   *  `inParts`: one task done in parts, with outcome 'part' until all of it is done. */
  #addUnits(t, o, round, parts, more, { inParts = false, outcome = null } = {}) {
    const now = M.iso(new Date()), text = parts.join('\n\n'), at = parts.map(() => now);
    const old = more && [...this.reflections.values()].filter(r => r.taskID === t.id && r.round === round && (!r.outcome || r.outcome === 'part')).sort((a, b) => b.createdAt.localeCompare(a.createdAt))[0];
    const r = old ? { ...old, text: `${old.text}\n\n${text}`, occurrenceKey: o.key, units: [...(old.units || [old.createdAt]), ...at], updatedAt: now }
      : { id: M.uuid(), taskID: t.id, taskTitle: t.title, occurrenceKey: o.key, text, createdAt: now, round, units: at };
    if (inParts) r.inParts = true;
    if (outcome) r.outcome = outcome; else delete r.outcome;
    this.reflections.set(r.id, r);
    this.#queue('reflection', r.id, r);
  }
  /** Takes back the last of the times done (its reflection stays, like unchecking anything). */
  takeBack(occ) {
    const t = this.tasks.get(occ.task.id);
    if (!t) return;
    const o = M.makeOccurrence(t, occ.day, M.isBonus(t) ? occ.key : null), n = o.unitsDone;
    if (o.times === 1) { this.uncomplete(occ); return; }
    if (!n) return;
    const round = M.roundKey(t, o.day), id = M.unitId(t, o.day, n);
    const next = { ...t, completions: { ...t.completions }, timesDone: { ...t.timesDone, [round]: n - 1 } };
    delete next.completions[o.key];
    if (n === 1) delete next.timesDone[round];
    if (!Object.keys(next.timesDone).length) delete next.timesDone;
    this.upsertTask(next);
    if (o.done) this.#unfinished(t, o.key);
    this.focusMove(id, 'pending', `${t.id}|${o.key}`);
    this.onUnitBack?.(id);
  }
  /** It's open again: follow-ups its check-off set off go back to waiting (unless they're done), and Google hears. */
  #unfinished(t, key) {
    for (const f of this.tasks.values()) {
      if (f.after === t.id && f.armedBy === `${t.id}|${key}` && !f.completions?.[M.dateKey(new Date(f.startDate))]) {
        const back = { ...f }; delete back.armedAt; delete back.armedBy; this.upsertTask(back);
      }
    }
    if (t.source === 'gtasks') this.onGoogleTaskChange?.(t, { status: 'needsAction' });
  }

  /** Takes back the last check-off of a bonus task on `day` (its reflection stays, like unchecking anything). */
  undoBonus(taskId, day = new Date()) {
    const t = this.tasks.get(taskId);
    const keys = t ? M.bonusKeysOn(t, day) : [];
    if (keys.length) this.uncomplete(M.makeOccurrence(t, day, keys[keys.length - 1]));
  }

  /** "Didn't do it": settles the item without checking it off, with a reflection on why. */
  miss(occ, text) {
    if (M.countWords(text) < this.settings.minReflectionWords) return false;
    const t = this.tasks.get(occ.task.id);
    if (!t) return false;
    const completions = { ...t.completions };
    delete completions[occ.key];
    this.upsertTask({ ...t, completions, missed: { ...t.missed, [occ.key]: M.iso(new Date()) } });
    this.#addReflection(t, occ, text, 'missed');
    this.focusMove(`${t.id}|${occ.key}`, 'dropped');
    return true;
  }

  /** Writes down (or clears, with null) how long one occurrence took. */
  setTimeTaken(occ, minutes) {
    const t = this.tasks.get(occ.task?.id ?? occ.taskId);
    if (!t) return;
    const timeTaken = { ...t.timeTaken };
    if (minutes > 0) timeTaken[occ.key] = Math.round(minutes); else delete timeTaken[occ.key];
    const next = { ...t, timeTaken };
    if (!Object.keys(timeTaken).length) delete next.timeTaken;
    this.upsertTask(next);
  }

  unmiss(occ) {
    const t = this.tasks.get(occ.task.id);
    if (!t) return;
    const missed = { ...t.missed };
    delete missed[occ.key];
    this.upsertTask({ ...t, missed });
  }

  #addReflection(t, occ, text, outcome) {
    const r = { id: M.uuid(), taskID: t.id, taskTitle: t.title, occurrenceKey: occ.key, text, createdAt: M.iso(new Date()), ...(outcome ? { outcome } : {}) };
    this.reflections.set(r.id, r);
    this.#queue('reflection', r.id, r);
  }

  uncomplete(occ) {
    const t = this.tasks.get(occ.task.id);
    if (!t) return;
    if (M.timesOf(t) > 1) { this.takeBack(occ); return; }
    const completions = { ...t.completions };
    delete completions[occ.key];
    this.upsertTask({ ...t, completions });
    this.#unfinished(t, occ.key);
    this.focusMove(`${t.id}|${occ.key}`, 'pending');
  }

  /** Something from a focus session was checked off ('finished'), unchecked ('pending') or not finished after all
   *  ('dropped'): its session's points follow (see M.focusMove). One check-off is credited once, to the newest session
   *  that's waiting for it; `as` lists the ids of a task's several times, and with more sessions waiting each gets one.
   *  `settled`: nothing is left of it, so no session waits for it any more. */
  focusMove(id, to, as = id, settled = true) {
    const t = this.tasks.get(id.split('|')[0]);
    const isBonusId = x => M.isBonus(this.tasks.get(x.split('|')[0]) || {});
    const move = (s, to2, as2, partial = false) => this.saveFocusSession(M.focusMove(s, id, to2, { as: as2, title: t?.title, isBonusId, partial }));
    const list = this.focusSessions.filter(s => {
      const credited = (s.finishedIds || []).includes(id) || (s.bonusIds || []).includes(id), waiting = (s.pendingIds || []).includes(id);
      return to === 'finished' ? waiting : to === 'pending' ? credited : credited || waiting;
    });
    if (to === 'dropped') { for (const s of list) move(s, 'dropped', id); return; }
    if (to === 'pending') { if (list[0]) move(list[0], 'pending', as); return; }
    const ids = [].concat(as), got = Math.min(list.length, ids.length);
    list.forEach((s, i) => {
      if (i < got) move(s, 'finished', i === 0 ? ids.slice(got - 1) : [ids[i - 1]], i > 0 || !settled);
      else if (settled) move(s, 'dropped', id);
    });
  }
  /** Ticked in a focus session of the last week, and not checked off yet. */
  focusPending() {
    const since = Date.now() - 7 * 86_400_000, out = [];
    for (const s of this.focusSessions) if (Date.parse(s.startedAt) > since) for (const id of s.pendingIds || []) if (!out.includes(id)) out.push(id);
    return out;
  }

  skip(occ) {
    const t = this.tasks.get(occ.task.id);
    if (t) this.upsertTask({ ...t, skipped: [...new Set([...(t.skipped || []), occ.key])] });
  }

  /** Put back a deleted task/reflection (Undo). A fresh edit time makes it win over the deletion everywhere. */
  restoreTask(task) { this.upsertTask(task); }
  /** Ticks a habit step for one occurrence. Returns true when that was the last one (time to check it off). */
  toggleStep(occ, stepId) {
    const t = this.tasks.get(occ.task.id);
    if (!t) return false;
    const next = M.toggleStep(t, stepId, occ.key);
    this.upsertTask(next);
    const o = M.makeOccurrence(next, occ.day);
    return !o.resolved && M.habitSteps(next).length > 0 && M.stepsDoneFor(next, o).size === M.habitSteps(next).length;
  }
  restoreReflection(r) {
    this.reflections.set(r.id, r);
    this.#queue('reflection', r.id, r);
  }

  /** Save a finished focus session (they sync, so your score is the same everywhere). */
  /** `skip`: not worth a record (under a minute of work), so it isn't kept. */
  saveFocusSession(s, { skip = false } = {}) {
    const f = { ...s, id: s.id || M.uuid(), updatedAt: M.iso(new Date()) };
    if (skip) return f;
    this.focus.set(f.id, f);
    this.#queue('focus', f.id, f);
    return f;
  }
  /** Focus, work and study time on a day, for the calendars (see M.focusBlocks). */
  focusBlocks(day) { return M.focusBlocks([...this.focus.values()], [...this.studyLogs.values()], day); }
  focusMinutes(day) {
    return this.focusBlocks(day).reduce((t, b) => { t[b.kind === 'study' ? 'study' : 'focus'] += M.blockMinutes(b); return t; }, { focus: 0, study: 0 });
  }

  get focusSessions() { return [...this.focus.values()].sort((a, b) => String(b.startedAt).localeCompare(String(a.startedAt))); }
  /** Screen-time summaries for a day, from every device that tracks it (the Mac app). */
  screenDays(day) { const k = M.dateKey(day); return [...this.screen.values()].filter(d => d.date === k); }

  deleteReflection(id) {
    this.reflections.delete(id);
    this.#queue('reflection', id, null, true);
  }

  updateSettings(patch) {
    this.settings = { ...this.settings, ...patch };
    this.#queue('settings', 'main', this.settings);
  }

  // ---------- queries ----------
  occurrencesOn(day) {
    return [...this.tasks.values()].filter(t => M.occurs(t, day)).map(t => M.makeOccurrence(t, day)).sort(M.sortOccurrences);
  }

  /** Checklist items (tasks) on a day. */
  tasksOn(day) { return this.occurrencesOn(day).filter(o => !o.event); }
  /** Cadence events on a day (your own + imported). */
  eventsOn(day) { return this.occurrencesOn(day).filter(o => o.event); }

  overdue() {
    const today = M.startOfDay(new Date());
    return [...this.tasks.values()]
      .filter(t => !t.archived && !M.isEvent(t) && !M.isBonus(t) && !M.isOptional(t) && !M.isWaiting(t) && !M.isUntilDone(t) && t.recurrence.frequency === 'none' && M.startOfDay(t.startDate) < today && !M.hasHistory(t))
      .map(t => M.makeOccurrence(t, t.startDate))
      .sort((a, b) => a.day - b.day);
  }

  todayChecklist() { return [...this.overdue(), ...this.tasksOn(new Date())]; }
  /** Bonus tasks to show on `day` (today): highest priority first, then oldest. Not counted anywhere. */
  bonusTasks(day = new Date()) {
    return [...this.tasks.values()].filter(t => M.bonusListed(t, day))
      .sort((a, b) => M.priorityRank(a) - M.priorityRank(b) || String(a.createdAt).localeCompare(String(b.createdAt)))
      .map(t => M.makeOccurrence(t, day));
  }
  /** Bonus tasks that can still be checked off today. */
  openBonusTasks(day = new Date()) { return this.bonusTasks(day).filter(o => !o.done); }
  /** One-off tasks dated after today (next `days` days): Today's "Upcoming" section, not counted. Same as Store.upcomingOneOffs. */
  upcomingOneOffs(days = 30) {
    const t = M.startOfDay(new Date()), end = M.addDays(t, days + 1);
    return [...this.tasks.values()].filter(x => !x.archived && !M.isEvent(x) && !M.isBonus(x) && !M.isWaiting(x) && x.recurrence.frequency === 'none' && x.mode !== 'longTerm' && !M.isCycle(x)
        && M.startOfDay(new Date(x.startDate)) > t && new Date(x.startDate) < end && !M.hasHistory(x))
      .map(x => M.makeOccurrence(x, new Date(x.startDate))).sort((a, b) => (a.start || a.day) - (b.start || b.day));
  }
  remainingToday() { const n = M.dayCount(this.countedToday()); return n.total - n.settled + this.projectToday().filter(d => d.item && !M.itemDone(d.item)).length; }
  /** Today's list as it counts in the ring: until-done items not due yet are left out ("Due later") unless urgent. */
  countedToday(items = this.todayChecklist()) { return items.filter(o => M.countsToday(o, this.settings.projectTodayDays ?? 0)); }
  /** Until-done items not due yet (optional ones and ones with no deadline have their own lists below). */
  dueLater(items = this.todayChecklist()) {
    return items.filter(o => !M.countsToday(o, this.settings.projectTodayDays ?? 0) && !M.isOptional(o.task) && !M.isNoDeadline(o.task))
      .sort((a, b) => (M.untilDoneDeadline(a.task, a.day) ?? Infinity) - (M.untilDoneDeadline(b.task, b.day) ?? Infinity));
  }
  /** Optional items on today's list: never counted in its progress. */
  optionalToday(items = this.todayChecklist()) { return items.filter(o => M.isOptional(o.task)); }
  /** Tasks with no deadline on today's list that aren't counted (not urgent, not settled today). */
  noDeadlineToday(items = this.todayChecklist()) {
    return items.filter(o => M.isNoDeadline(o.task) && !M.isOptional(o.task) && !M.countsToday(o, this.settings.projectTodayDays ?? 0))
      .sort((a, b) => M.dayOf(a.task.startDate) - M.dayOf(b.task.startDate));
  }
  setOptional(taskId, on) {
    const t = this.tasks.get(taskId);
    if (!t) return;
    const next = { ...t };
    if (on) { next.optional = true; delete next.nag; delete next.nagEvery; delete next.urgent; } else delete next.optional;
    this.upsertTask(next);
  }
  setUrgent(taskId, on) {
    const t = this.tasks.get(taskId);
    if (!t) return;
    const next = { ...t };
    if (on) next.urgent = true; else delete next.urgent;
    this.upsertTask(next);
  }
  /** Project subtasks on today's list and in its progress ring (urgent, or due within the setting's window). */
  projectToday(today = new Date()) {
    return [...this.projects.values()].flatMap(p => M.projectTodayItems(p, this.settings.projectTodayDays ?? 0, today).today).sort(M.deadlineOrder);
  }
  /** Project deadlines in the next week that aren't on today's list: shown apart, not counted. */
  projectUpcoming(today = new Date()) {
    return [...this.projects.values()].flatMap(p => M.projectTodayItems(p, this.settings.projectTodayDays ?? 0, today).upcoming).sort(M.deadlineOrder);
  }
  /** The reflection for an occurrence: the check-off one, or with outcome 'missed' the "didn't do it" one. */
  reflectionFor(occ, outcome = 'done') {
    return [...this.reflections.values()].find(r => r.taskID === occ.task.id && r.occurrenceKey === occ.key && (r.outcome || 'done') === outcome);
  }

  sortedReflections() { return [...this.reflections.values()].sort((a, b) => b.createdAt.localeCompare(a.createdAt)); }

  get reflectionStreak() {
    const days = new Set([...this.reflections.values()].flatMap(r => r.units || [r.createdAt]).map(M.dateKey));
    let d = M.startOfDay(new Date());
    if (!days.has(M.dateKey(d))) d = M.addDays(d, -1);
    let n = 0;
    while (days.has(M.dateKey(d))) { n++; d = M.addDays(d, -1); }
    return n;
  }

  // ---------- Google Calendar (through the server) ----------
  get googleCalendarIDs() { return device('googleCalendarIDs', []); }

  async refreshGoogle() {
    try {
      Object.assign(this.google, await api('/api/google/status'));
      if (this.google.connected) {
        this.google.calendars = await api('/api/google/calendars').catch(e => { this.google.error = e.message; return []; });
        this.google.events = new Map(); this.google.months = new Set();
        this.ensureGoogle(M.addDays(new Date(), -40), M.addDays(new Date(), 75));
        this.watchGoogle();
      }
    } catch { /* not critical */ }
    this.emit();
  }

  ensureGoogle(from, to) {
    if (!this.google.connected) return;
    for (let m = M.startOfMonth(from); m < to; m = M.addMonths(m, 1)) {
      const key = M.dateKey(m);
      if (this.google.months.has(key) || this.google.loading.has(key)) continue;
      this.google.loading.add(key);
      const q = new URLSearchParams({ from: M.iso(m), to: M.iso(M.addMonths(m, 1)), calendars: this.googleCalendarIDs.join(',') });
      api(`/api/google/events?${q}`).then(list => {
        this.google.error = null;
        const end = M.addMonths(m, 1);
        for (const [id, e] of this.google.events) {
          const s = e.isAllDay ? M.parseKey(e.start) : new Date(e.start);
          if (s >= m && s < end) this.google.events.delete(id);
        }
        for (const e of list) this.google.events.set(e.id, e);
        this.google.months.add(key);
        this.emit();
      }).catch(e => {
        // Don't hide Google failures (e.g. the Calendar API disabled in the Cloud project): show them in Settings.
        if (this.google.error !== e.message) { this.google.error = e.message; this.emit(); }
      }).finally(() => this.google.loading.delete(key));
    }
  }

  // ---------- calendar toggles (synced, so hiding a calendar hides it on every device) ----------
  get primaryCalendarId() { return this.google.calendars?.find(c => c.primary)?.id; }
  calendarShown(key) { return !(this.settings.hiddenCalendars || []).includes(key); }
  taskShown(t) { return this.calendarShown(M.calendarKeyOf(t, this.primaryCalendarId)); }
  setCalendarShown(key, on) {
    const hidden = new Set(this.settings.hiddenCalendars || []);
    if (on) hidden.delete(key); else hidden.add(key);
    this.updateSettings({ hiddenCalendars: [...hidden] });
  }
  /** What the calendar views draw: everything except hidden calendars. (The checklist and reminders ignore the toggles.) */
  visibleOccurrencesOn(day) { return this.occurrencesOn(day).filter(o => this.taskShown(o.task)); }
  visibleGoogleEventsOn(day) {
    return this.googleEventsOn(day).filter(e => this.calendarShown(M.googleCalendarKey(e.calendarID, this.primaryCalendarId)));
  }
  /** Google calendars to check for busy times: this device's picks minus hidden ones (null = none left). */
  get busyCalendarIDs() {
    const ids = this.googleCalendarIDs.length ? this.googleCalendarIDs : ['primary'];
    const shown = ids.filter(id => this.calendarShown(M.googleCalendarKey(id, this.primaryCalendarId)));
    return shown.length ? shown : null;
  }

  googleEventsOn(day) {
    if (!this.google.connected || !this.settings.showGoogleEvents) return [];
    const s = M.startOfDay(day), e = M.addDays(s, 1);
    // Google events already imported into Cadence (or hidden there) show once, as the Cadence item.
    const imported = new Set([...this.tasks.values()].filter(t => t.source === 'google' && t.googleEventID).map(t => t.googleEventID));
    return [...this.google.events.values()]
      .filter(ev => !imported.has(ev.id.slice(ev.id.indexOf('|') + 1)))
      .map(ev => ({
        ...ev,
        startDate: ev.isAllDay ? M.parseKey(ev.start) : new Date(ev.start),
        endDate: ev.isAllDay ? M.parseKey(ev.end) : new Date(ev.end),
      }))
      .filter(ev => ev.startDate < e && ev.endDate > s)
      .sort((a, b) => (a.isAllDay === b.isAllDay ? a.startDate - b.startDate : a.isAllDay ? -1 : 1));
  }

  // ---------- Calendly (through the server) ----------
  calendly = { connected: false, name: null, schedulingUrl: null, eventTypes: [] };
  async refreshCalendly() {
    try {
      this.calendly = { ...this.calendly, ...(await api('/api/calendly/status')) };
      if (this.calendly.connected) this.calendly.eventTypes = await api('/api/calendly/event-types').catch(() => []);
    } catch { /* not critical */ }
    this.emit();
  }
  async connectCalendly(token) {
    this.calendly = { ...this.calendly, ...(await api('/api/calendly/connect', { method: 'POST', body: { token } })) };
    await this.refreshCalendly();
  }
  async disconnectCalendly() {
    await api('/api/calendly/disconnect', { method: 'POST', body: {} });
    this.calendly = { connected: false, name: null, schedulingUrl: null, eventTypes: [] };
    this.emit();
  }
  calendlyMeetings = (from, to) => api(`/api/calendly/meetings?${new URLSearchParams({ from: M.iso(from), to: M.iso(to) })}`);
  googleImportWindow = (from, to) => api(`/api/google/import-window?${new URLSearchParams({ from: M.iso(from), to: M.iso(to), calendars: this.googleCalendarIDs.join(',') })}`);
  googleEvent = (calendar, id) => api(`/api/google/event?${new URLSearchParams({ calendar, id })}`).then(r => r.event);
  /** Tell the server our calendars + time zone and (re)subscribe to Google push updates. */
  watchGoogle = () => api('/api/google/watch', { method: 'POST', body: { calendars: this.googleCalendarIDs, timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone } })
    .then(r => { this.google.push = r.push; this.emit(); }).catch(() => {});
  /** Re-fetch the months already shown so edits in Google appear on the calendars too. */
  refreshGoogleView() { this.google.months.clear(); this.ensureGoogle(M.addDays(new Date(), -40), M.addDays(new Date(), 75)); }

  disconnectGoogle = () => api('/api/google/disconnect', { method: 'POST', body: {} }).then(() => { this.refreshDocs(); return this.refreshGoogle(); });

  // ---------- notes in Google Docs (the server does the syncing; this asks for it) ----------
  #docsIds = new Set();   // notes edited since the last request
  #docsCheck = false;     // also look for docs edited in Google
  #docsRun = null;
  #docsTimer = null;
  #docsFirst = 0;
  #docsHold = 0;          // Google asked us to wait until then
  docsChecked = 0;
  #setDocs(d) { const same = JSON.stringify(d) === JSON.stringify(this.docs); this.docs = d; if (!same) this.emit(); }
  async refreshDocs() { try { this.#setDocs(await api('/api/google/docs')); if (this.docs.on) this.syncDocs({ check: true }); } catch { /* not critical */ } }
  async setDocs(on) { this.#setDocs(await api('/api/google/docs', { method: 'POST', body: { on } })); if (this.docs.on) this.syncDocs({ check: true }); }
  async setNoteDoc(id, on) { this.#setDocs(await api('/api/google/docs/note', { method: 'POST', body: { id, on } })); if (on) this.syncDocs({ ids: [id] }); }
  /** A few seconds after an edit (or every 12 seconds while you keep typing). */
  #docsSoon(id) {
    if (!this.docs.on) return;
    this.#docsIds.add(id);
    this.#docsFirst ||= Date.now();
    clearTimeout(this.#docsTimer);
    this.#docsTimer = setTimeout(() => { this.#docsFirst = 0; this.syncDocs(); }, Math.min(3000, Math.max(0, this.#docsFirst + 12_000 - Date.now())));
  }
  syncDocs({ ids = [], check = false } = {}) {
    if (!this.docs.on || !this.user) return this.#docsRun;
    for (const id of ids) this.#docsIds.add(id);
    this.#docsCheck ||= check;
    if (check) this.docsChecked = Date.now();
    this.#docsRun ??= this.#docsLoop().catch(() => {}).finally(() => { this.#docsRun = null; });
    return this.#docsRun;
  }
  async #docsLoop() {
    for (let busy = 0; (this.#docsIds.size || this.#docsCheck) && this.docs.on && Date.now() > this.#docsHold;) {
      const ids = [...this.#docsIds], check = this.#docsCheck;
      const again = () => { for (const id of ids) this.#docsIds.add(id); this.#docsCheck ||= check; };
      this.#docsIds.clear(); this.#docsCheck = false;
      let r;
      try {
        if (this.pending.size) await this.sync();   // our edits first
        r = await api('/api/google/docs/sync', { method: 'POST', body: { ids, check } });
        this.#setDocs({ ...r, more: undefined, busy: undefined, wait: undefined });
      } catch { again(); this.#docsHold = Date.now() + 20_000; return; }
      if (r.wait) { again(); this.#docsHold = Date.now() + r.wait * 1000; return; }
      if (r.busy) { again(); if (++busy > 8) return; await new Promise(ok => setTimeout(ok, 2500)); continue; }
      if (r.more) this.#docsCheck = true;
      await this.sync();   // what came from Google
    }
  }
  // Google Tasks (needs the connection to include Tasks: google.tasks)
  googleTasks = () => api('/api/google/tasks');
  createGoogleTask = t => api('/api/google/tasks/create', { method: 'POST', body: t });
  updateGoogleTask = t => api('/api/google/tasks/update', { method: 'POST', body: t });
  freeBusy = (from, to) => this.busyCalendarIDs
    ? api('/api/google/freebusy', { method: 'POST', body: { from: M.iso(from), to: M.iso(to), calendars: this.busyCalendarIDs } })
    : Promise.resolve([]);
  /** Push a Cadence edit of a synced event to Google; refresh the calendars afterwards. */
  async updateGoogleEvent(e) {
    const r = await api('/api/google/events/update', { method: 'POST', body: { ...e, timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone } });
    this.refreshGoogleView();
    return r;
  }
  async deleteGoogleEvent(calendarID, eventId) {
    const r = await api('/api/google/events/delete', { method: 'POST', body: { calendarID, eventId } });
    this.refreshGoogleView();
    return r;
  }

  async createGoogleEvent(e) {
    const r = await api('/api/google/events', { method: 'POST', body: { ...e, timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone } });
    this.google.months.clear();
    this.ensureGoogle(M.addDays(new Date(), -40), M.addDays(new Date(), 75));
    return r;
  }
}

export const store = new Store();
