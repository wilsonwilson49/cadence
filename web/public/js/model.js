// Data model shared with the Mac app. Records use the exact JSON the Swift app encodes:
//   PlanTask   { id, title, notes, startDate (ISO, start of local day), timeMinutes?, durationMinutes,
//                recurrence: { frequency, interval, weekdays[1=Sun..7], end: {never:{}} | {onDate:{_0:ISO}} | {afterCount:{_0:n}} },
//                reminderOffsets[], channels[], color, completions{ 'yyyy-MM-dd': ISO }, missed?{ 'yyyy-MM-dd': ISO }, skipped[], googleEventID?, createdAt, updatedAt? }
//   Reflection { id, taskID, taskTitle, occurrenceKey, text, createdAt }
// Dates are ISO-8601 *without* milliseconds, because Swift's .iso8601 decoder rejects them.

export const iso = d => new Date(d).toISOString().replace(/\.\d{3}Z$/, 'Z');
export const uuid = () => crypto.randomUUID().toUpperCase();

/** Same key → same UUID as the Mac app's stableUUID (SHA-256, v5-style bits). Used for imported events. */
export async function stableUUID(key) {
  const b = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(key))).slice(0, 16);
  b[6] = (b[6] & 0x0f) | 0x50;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = [...b].map(x => x.toString(16).padStart(2, '0')).join('').toUpperCase();
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

/** Notes for an imported Google event: its description as plain text, else its location.
 *  The Mac (GoogleCalendar.swift) and server (importer.js) use the exact same rule. */
export function eventNotes(description, location) {
  const text = String(description || '')
    .replace(/<br\s*\/?>/gi, '\n').replace(/<\/p>/gi, '\n').replace(/<[^>]+>/g, '')
    .replace(/&nbsp;/g, ' ').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&')
    .trim();
  return text || String(location || '').trim();
}

/** Calendar toggles: each item belongs to one calendar key. 'tasks' and 'events' are your own Cadence items,
 *  'calendly' the Calendly imports, and 'google:<id>' a Google calendar ('google:primary' for your main one). */
export const googleCalendarKey = (calId, primaryId) =>
  !calId || calId === 'primary' || calId === primaryId ? 'google:primary' : `google:${calId}`;
export function calendarKeyOf(task, primaryId) {
  if (task.source === 'google') return googleCalendarKey(task.sourceCalendar, primaryId);
  if (task.source === 'calendly') return 'calendly';
  if (task.source === 'gtasks') return 'gtasks';
  return isEvent(task) ? 'events' : isHabit(task) ? 'habits' : 'tasks';
}

/** A Google Tasks item as a Cadence task: kept on your list until done (Google Tasks have no schedule), due on
 *  its due date, silent like other imports. Same fields as the Mac's importer. `firstSeen` is the day it arrived. */
export async function taskFromGoogleTask(gt, firstSeen = new Date()) {
  return newTask({
    id: await stableUUID(`gtasks:${gt.id}`), kind: 'task', mode: 'untilDone', title: gt.title, notes: gt.notes || '',
    startDate: iso(startOfDay(firstSeen)), ...(gt.due ? { dueDate: iso(parseKey(gt.due)) } : {}),
    channels: [], color: 'blue', source: 'gtasks', googleTaskID: gt.id, sourceCalendar: gt.listId, ...(gt.link ? { externalURL: gt.link } : {}),
  });
}

/** Checked off or marked "didn't do" at least once (imports never hide items with history). */
export const hasHistory = task => Object.keys(task.completions || {}).length > 0 || Object.keys(task.missed || {}).length > 0;
export const isSilent = task => !(task.channels && task.channels.length);
/** Events live on the calendars only: never on the checklist, no check-off, no reflection.
 *  Imported items (Google, Calendly) are events unless you explicitly make them a task. */
export const isEvent = task => task.kind === 'event' || (task.kind !== 'task' && Boolean(task.source));
/** Habits are anything you repeat on a schedule (Atomic Habits style), kept apart from one-off tasks.
 *  Explicit kind 'habit', or any repeating non-event item (so older repeating tasks became habits). */
export const isHabit = task => !isEvent(task) && !isBonus(task) && (task.kind === 'habit' || (task.recurrence?.frequency || 'none') !== 'none');
export const HABIT_STYLES = [
  ['build', 'Build a new habit'], ['stack', 'Stack it on a habit'], ['replace', 'Replace a bad habit'], ['break', 'Break a habit'],
];

/** Closed items block their time; open ones are just for info. Unset: events are closed, tasks open. */
export const isBusy = task => task.busy ?? isEvent(task);

// ---------- dates ----------
export const startOfDay = d => { const x = new Date(d); x.setHours(0, 0, 0, 0); return x; };
export const addDays = (d, n) => { const x = new Date(d); x.setDate(x.getDate() + n); return x; };
export const addMonths = (d, n) => { const x = new Date(d); x.setMonth(x.getMonth() + n); return x; };
export const addMinutes = (d, n) => new Date(new Date(d).getTime() + n * 60_000);
export const startOfWeek = d => addDays(startOfDay(d), -new Date(d).getDay()); // weeks start Sunday
export const startOfMonth = d => { const x = startOfDay(d); x.setDate(1); return x; };
export const weekday = d => new Date(d).getDay() + 1; // 1 = Sunday … 7 = Saturday (Swift Calendar)
export const sameDay = (a, b) => dateKey(a) === dateKey(b);
export const isToday = d => sameDay(d, new Date());
export const minutesOf = d => new Date(d).getHours() * 60 + new Date(d).getMinutes();
export const dayAt = (day, minutes) => { const x = startOfDay(day); x.setHours(Math.floor(minutes / 60), minutes % 60, 0, 0); return x; };
export const daysBetween = (a, b) => Math.round((startOfDay(b) - startOfDay(a)) / 86_400_000);

export function dateKey(d) {
  const x = new Date(d);
  return `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, '0')}-${String(x.getDate()).padStart(2, '0')}`;
}
export function parseKey(k) {
  // A bonus task's extra check-offs on a day are "yyyy-MM-dd#2", "#3", …
  const [y, m, d] = String(k).split('#')[0].split('-').map(Number);
  return new Date(y, m - 1, d);
}

// ---------- formatting ----------
const fmt = (opts) => new Intl.DateTimeFormat(undefined, opts);
export const fmtTime = d => fmt({ hour: 'numeric', minute: '2-digit' }).format(new Date(d));
export const fmtTimeMinutes = m => fmtTime(dayAt(new Date(), m));
export const fmtDay = (d, opts = { weekday: 'long', month: 'long', day: 'numeric' }) => fmt(opts).format(new Date(d));
export const WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
export const WEEKDAY_LETTER = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];

export function offsetLabel(m) {
  if (m < 0) { const a = -m; return a % 60 === 0 ? `${a / 60} hr into task` : `${a} min into task`; }
  if (m === 0) return 'At start';
  if (m % 1440 === 0) return m === 1440 ? '1 day before' : `${m / 1440} days before`;
  if (m % 60 === 0) return m === 60 ? '1 hour before' : `${m / 60} hours before`;
  return `${m} min before`;
}

export function countWords(text) {
  return String(text).split(/\s+/).filter(w => /[\p{L}\p{N}]/u.test(w)).length;
}

// ---------- recurrence ----------
export const FREQUENCIES = [
  ['none', 'Does not repeat', ''], ['daily', 'Daily', 'day'], ['weekly', 'Weekly', 'week'],
  ['monthly', 'Monthly', 'month'], ['yearly', 'Yearly', 'year'],
];

export function endOf(rec) {
  const e = rec.end || { never: {} };
  if (e.onDate) return { type: 'onDate', date: new Date(e.onDate._0) };
  if (e.afterCount) return { type: 'afterCount', count: e.afterCount._0 };
  return { type: 'never' };
}

export const effectiveWeekdays = (rec, start) =>
  (rec.weekdays && rec.weekdays.length ? [...rec.weekdays].sort((a, b) => a - b) : [weekday(start)]);

function matches(task, d, s) {
  const r = task.recurrence;
  const n = Math.max(1, r.interval || 1);
  switch (r.frequency) {
    case 'none': return daysBetween(s, d) === 0;
    case 'daily': return daysBetween(s, d) % n === 0;
    case 'weekly':
      if (!effectiveWeekdays(r, s).includes(weekday(d))) return false;
      return Math.floor(daysBetween(startOfWeek(s), startOfWeek(d)) / 7) % n === 0;
    case 'monthly': {
      if (d.getDate() !== s.getDate()) return false;
      const months = (d.getFullYear() - s.getFullYear()) * 12 + d.getMonth() - s.getMonth();
      return months % n === 0;
    }
    case 'yearly':
      if (d.getDate() !== s.getDate() || d.getMonth() !== s.getMonth()) return false;
      return (d.getFullYear() - s.getFullYear()) % n === 0;
    default: return false;
  }
}

function patternIndex(task, d, s) {
  let count = 0;
  for (let c = s, i = 0; c < d && i < 20000; c = addDays(c, 1), i++) if (matches(task, c, s)) count++;
  return count;
}

/** Long-term: every day until an end date (each day is its own check-off).
 *  Until done ("keep it on my list"): each one stays on the list every day until it's checked off or marked
 *  not done, or until the next repeat arrives (the next one takes over). */
export const isLongTerm = task => task.mode === 'longTerm';
export const isUntilDone = task => task.mode === 'untilDone';

/** The ordinary kind of task: for one day (it's due that day), and kept on the list until it's done. New tasks are
 *  this by default (settings.defaultUntilDone). Same as PlanTask.isDayTask. */
export const isDayTask = t => isUntilDone(t) && !isCycle(t) && (!t.after || t.armedAt) && t.recurrence.frequency === 'none' && Boolean(t.dueDate) && sameDay(dayOf(t.dueDate), dayOf(t.startDate));
/** The local day of a saved date (a day key as it is). */
export const dayOf = d => (/^\d{4}-\d{2}-\d{2}$/.test(String(d)) ? parseKey(d) : startOfDay(d));
/** What makes a new task for `day` that kind. */
export const untilDoneFrom = day => ({ mode: 'untilDone', dueDate: iso(startOfDay(day)) });
/** An until-done item listed apart from the day's own: everything but an ordinary task on its own day. */
export const isOngoing = o => isUntilDone(o.task) && !(isDayTask(o.task) && o.day <= startOfDay(o.task.startDate));

// Optional tasks and tasks with no deadline. Same rules as Deadlines.swift.
// Optional: worth doing, but not required. It is on its day's list in a section of its own and never counts in today's
// progress. It is never overdue or past due, it has no "didn't do it" box, and it doesn't keep after you. If it isn't
// done by its due date (its own day, for most), it leaves the list and nothing is recorded against you.
// No deadline: an until-done task without a due date. It stays on the list from the day it starts until it is checked
// off, and it isn't counted in today's progress unless you mark it urgent.
/** Only tasks can be optional (events, habits and bonus tasks have their own rules). */
export const isOptional = t => t?.optional === true && !isEvent(t) && !isBonus(t) && !isHabit(t);
/** A one-off until-done task with no due date (a follow-up gets its due date when it is set off). */
export const isNoDeadline = t => isUntilDone(t) && !isCycle(t) && (t.recurrence?.frequency || 'none') === 'none' && !t.dueDate && !t.after;
/** The days from one reminder of a task with no deadline to the next, after a reminder `d` days after it started:
 *  1 + d/5 for the first month (so 7, once a week, at a month), then 7 + (d − 30)/15. Same as PlanTask.fadingGap. */
export const fadingGap = d => Math.max(1, Math.round(d <= 30 ? 1 + d / 5 : 7 + (d - 30) / 15));
/** The first reminder day of a task with no deadline on or after `day`. */
export function fadingReminderDay(t, day) {
  const start = dayOf(t.startDate), n = daysBetween(start, startOfDay(day));
  let r = 0;
  while (r < n) r += fadingGap(r);
  return addDays(start, r);
}
/** Whether its reminders go off on `day`: always, except a task with no deadline that isn't urgent, whose reminders
 *  come less and less often, and one that a part of was done that day (see restsAfterPart). */
export function remindsOn(t, day) {
  if (restsAfterPart(t, day)) return false;
  if (!isNoDeadline(t) || t.urgent) return true;
  const d = startOfDay(day);
  return d >= dayOf(t.startDate) && sameDay(fadingReminderDay(t, d), d);
}
/** An optional task after its due date: it is no longer on the list. */
export function optionalLapsed(t, day) {
  if (!isOptional(t)) return false;
  const d = startOfDay(day);
  if (t.dueDate) return d > dayOf(t.dueDate);
  return !isUntilDone(t) && d > dayOf(t.startDate);
}

/** "After it's done, with a break": an until-done task with no dates. When a round is settled it takes a break of
 *  cycleGapDays, then comes back, for cycleTimes rounds in total. */
export const isCycle = task => isUntilDone(task) && task.cycleGapDays != null;

/** A cycle task's rounds so far: [{ start, settled }] (settled = the day key it was checked off / marked not done). */
export function cycleRounds(task) {
  const keys = [...Object.keys(task.completions || {}), ...Object.keys(task.missed || {})].sort();
  const times = Math.max(1, task.cycleTimes || 1), rounds = [];
  let start = startOfDay(task.startDate);
  for (let i = 0; i < times; i++) {
    const from = dateKey(start), settled = keys.find(k => k >= from) ?? null;
    rounds.push({ start, settled });
    if (!settled) break;
    start = addDays(parseKey(settled), Math.max(0, task.cycleGapDays));
  }
  return rounds;
}

/** Where a cycle task stands today: the round, or the break before the next one, or finished. */
export function cycleStatus(task, day = new Date()) {
  const rounds = cycleRounds(task), times = Math.max(1, task.cycleTimes || 1), d = startOfDay(day);
  const last = rounds[rounds.length - 1];
  if (last.settled && rounds.length >= times) return { finished: true, round: times, times };
  if (last.settled) return { round: rounds.length + 1, times, nextStart: addDays(parseKey(last.settled), task.cycleGapDays) };
  if (last.start > d) return { round: rounds.length, times, nextStart: last.start };
  return { round: rounds.length, times, active: true };
}

/** Where an until-done task's current one started: the latest repeat day on or before `day` (its start if it doesn't repeat). */
export function repStartOn(task, day, ignoringSkips = false) {
  if (isCycle(task)) {
    const d = startOfDay(day);
    return cycleRounds(task).filter(r => r.start <= d).pop()?.start ?? null;
  }
  const s = startOfDay(task.startDate);
  for (let c = startOfDay(day), i = 0; c >= s && i < 400; c = addDays(c, -1), i++) if (occursByPattern(task, c, ignoringSkips)) return c;
  return null;
}

/** How the current one (as of `day`) was settled: { key, missed } for the first check-off or "didn't do it", or null. */
export function finishOf(task, day = new Date()) {
  const rep = repStartOn(task, day);
  if (!rep) return null;
  const from = dateKey(rep);
  const keys = [...Object.keys(task.completions || {}), ...Object.keys(task.missed || {})].filter(k => k >= from).sort();
  return keys.length ? { key: keys[0], missed: !(task.completions && task.completions[keys[0]]) } : null;
}
export const finishedKey = (task, day) => finishOf(task, day)?.key ?? null;

/** When the next one of a repeating until-done task takes over on its day: at its time (midnight if it has none). */
export const handoffAt = (task, day) => task.timeMinutes != null ? dayAt(day, task.timeMinutes) : startOfDay(day);

/**
 * Until the new one's time arrives, the previous one stays on your list (today only): if it's still open,
 * or you settled it earlier today. Checking it off then is filed under yesterday, so it counts for the old
 * one and not the new one. Returns { rep, key, until } or null.
 */
export function heldOver(task, day, now = new Date()) {
  if (!isUntilDone(task) || isCycle(task) || task.recurrence.frequency === 'none' || task.timeMinutes == null) return null;
  const d = startOfDay(day);
  if (!sameDay(d, now) || !occursByPattern(task, d)) return null;
  const until = handoffAt(task, d);
  if (now >= until) return null;
  const prev = repStartOn(task, addDays(d, -1));
  if (!prev) return null;
  const from = dateKey(prev), key = dateKey(addDays(d, -1)), today = dateKey(d);
  const settled = [...Object.keys(task.completions || {}), ...Object.keys(task.missed || {})].filter(k => k >= from && k < today);
  if (!settled.length) return { rep: prev, key, until };
  const at = (task.completions || {})[key] ?? (task.missed || {})[key];
  return settled.length === 1 && settled[0] === key && at && sameDay(new Date(at), d) ? { rep: prev, key, until } : null;
}

/**
 * When an until-done item is due: when the next one takes over (repeating), or the end of its due date.
 * null = no deadline (a cycle, or no due date). Same as untilDoneDeadline on the Mac.
 */
export function untilDoneDeadline(task, day, now = new Date()) {
  if (!isUntilDone(task) || isCycle(task)) return null;
  const held = heldOver(task, day, now);
  if (held) return held.until;
  if (task.recurrence.frequency !== 'none') { const n = nextScheduled(task, startOfDay(day)); return n ? handoffAt(task, n) : null; }
  return task.dueDate ? addDays(startOfDay(new Date(task.dueDate)), 1) : null;
}
/**
 * On today's list and in its progress ring: everything, except optional items and an until-done item that isn't due
 * within `window` days (0 = due by tonight) and isn't urgent. Settled ones stay counted so the ring fills up.
 */
export function countsToday(o, window = 0, today = new Date()) {
  if (isOptional(o.task)) return false;
  if (!isUntilDone(o.task) || o.event || o.task.urgent || o.resolved || o.overdue) return true;
  const d = untilDoneDeadline(o.task, o.day, today);
  return window >= 0 && d != null && d <= addDays(startOfDay(today), window + 1);
}

// ---------- habit tracker ----------
/** The next day the habit's schedule lands on after `day` (null if none within a year). */
function nextScheduled(task, day) {
  for (let c = addDays(day, 1), i = 0; i < 400; c = addDays(c, 1), i++) if (occursByPattern(task, c)) return c;
  return null;
}

/** Streaks, rate and a 30-day grid for a habit. Each scheduled day is done (checked off), missed
 *  ("didn't do it"), open (today, still to do) or lapsed (passed without either). For a habit that's kept
 *  until done, a scheduled day counts as done if it was checked off before the next one came. */
export function habitStats(task, today = new Date()) {
  const t0 = startOfDay(today), start = startOfDay(task.startDate);
  const done = new Set(Object.keys(task.completions || {})), missed = new Set(Object.keys(task.missed || {}));
  const carry = isUntilDone(task);
  const stateOf = d => {
    const key = dateKey(d);
    if (!carry) return done.has(key) ? 'done' : missed.has(key) ? 'missed' : sameDay(d, t0) ? 'open' : 'lapsed';
    const next = nextScheduled(task, d), until = next ? dateKey(next) : '9999';
    const inRep = k => k >= key && k < until;
    if ([...done].some(inRep)) return 'done';
    if ([...missed].some(inRep)) return 'missed';
    // It stays open until the next one's time, not just its day.
    return next && handoffAt(task, next) <= today ? 'lapsed' : 'open';
  };
  const days = [];   // scheduled days, oldest first, up to today (a year at most)
  for (let c = addDays(t0, -365), i = 0; i <= 365; c = addDays(c, 1), i++) if (c >= start && occursByPattern(task, c)) days.push(c);
  const states = days.map(d => ({ day: d, state: stateOf(d) }));
  // Current streak: done days in a row, not counting the ones still open (today, and yesterday's until its handoff).
  let streak = 0, i = states.length - 1;
  while (i >= 0 && states[i].state === 'open') i--;
  for (; i >= 0 && states[i].state === 'done'; i--) streak++;
  let best = 0, run = 0;
  for (const s of states) { run = s.state === 'done' ? run + 1 : 0; best = Math.max(best, run); }
  const recent = states.filter(s => s.day > addDays(t0, -30) && s.state !== 'open');
  const rate = recent.length ? Math.round(100 * recent.filter(s => s.state === 'done').length / recent.length) : null;
  // "Never miss twice": the last scheduled day before today wasn't done.
  const past = states.filter(s => s.state !== 'open');
  const last = past[past.length - 1];
  const missTwice = Boolean(last && last.state !== 'done' && states.some(s => s.state === 'open'));
  const grid = [...Array(30)].map((_, i) => {
    const d = addDays(t0, i - 29), s = states.find(x => sameDay(x.day, d));
    return { day: d, state: s ? s.state : 'off' };
  });
  return { streak, best, rate, votes: done.size, missTwice, grid, today: states.find(s => sameDay(s.day, t0))?.state ?? null };
}

/** For an until-done occurrence: "On your list since Mon · day 3", so carried-over items read as one task. */
export function carryLabel(task, day) {
  const held = heldOver(task, day);
  const rep = held?.rep ?? repStartOn(task, day);
  if (!rep) return '';
  const n = daysBetween(rep, day) + 1;
  const label = n <= 1 ? 'New today' : `On your list since ${fmtDay(rep, { weekday: 'short', month: 'short', day: 'numeric' })} · day ${n}`;
  return held ? `${label} · until ${fmtTime(held.until)}` : label;
}
/** Whether an until-done task was (or will be) on your list on `day`, past days included: for drawing its whole stretch. */
export function untilDoneActive(task, day) {
  if (task.archived) return false;
  const d = startOfDay(day);
  if (heldOver(task, d)) return true;
  const rep = repStartOn(task, d);
  if (!rep || roundDeleted(task, d, rep)) return false;
  const key = dateKey(d), from = dateKey(rep);
  if (optionalLapsed(task, d)) return Boolean(task.completions?.[key] || task.missed?.[key]);
  return ![...Object.keys(task.completions || {}), ...Object.keys(task.missed || {})].some(k => k >= from && k < key);
}
/** Where an until-done task appears on a month grid: the day one starts, the day it's settled, and today. */
export function untilDoneMarker(o) {
  const rep = repStartOn(o.task, o.day);
  return Boolean(rep && sameDay(rep, o.day)) || o.resolved || isToday(o.day);
}

/** Where an until-done task sits on the week calendar (same as Occurrence.isUntilDoneWeekDay in Swift): its due date
 *  (or the day it started if none), the day it was settled, or today once that day has passed and it's still open. */
export function untilDoneWeekDay(o) {
  if (o.resolved) return true;
  const d = startOfDay(o.day);
  const home = o.task.dueDate ? dayOf(o.task.dueDate) : (heldOver(o.task, d)?.rep ?? repStartOn(o.task, d));
  if (!home) return isToday(d);
  return sameDay(home, d) || (isToday(d) && home < d);
}

export function occurs(task, day) {
  if (task.archived) return false;
  // A follow-up that hasn't been set off yet is on no list.
  if (task.after && !task.armedAt) return false;
  // Bonus tasks aren't on any day: they have their own list (store.bonusTasks), so nothing reminds or counts them.
  if (isBonus(task)) return false;
  const d = startOfDay(day);
  if (d < startOfDay(task.startDate)) return false;
  if (!isUntilDone(task)) return occursByPattern(task, d);
  // Until done: shows every day from its repeat day until it's settled (checked off or "didn't do it");
  // the next repeat replaces it. Past days only keep the day it was settled.
  const rep = repStartOn(task, d);
  if (!rep || roundDeleted(task, d, rep)) return false;
  const key = dateKey(d), from = dateKey(rep);
  const settled = [...Object.keys(task.completions || {}), ...Object.keys(task.missed || {})].some(k => k >= from && k < key);
  if (settled) return false;
  const today = startOfDay(new Date());
  // An optional task leaves the list after its due date.
  if (d < today || optionalLapsed(task, d)) return Boolean((task.completions && task.completions[key]) || (task.missed && task.missed[key]));
  // An ordinary task is ahead only on its own day: it isn't on the days after until it's actually carried over.
  if (d > today && isDayTask(task) && !sameDay(d, task.startDate)) return false;
  return true;
}

/** The plain repeat schedule (no until-done carry-over). */
function occursByPattern(task, d, ignoringSkips = false) {
  const s = startOfDay(task.startDate);
  if (d < s) return false;
  const repeating = task.recurrence.frequency !== 'none';
  const end = endOf(task.recurrence);
  if (repeating && end.type === 'onDate' && d > startOfDay(end.date)) return false;
  if (!matches(task, d, s)) return false;
  if (repeating && end.type === 'afterCount' && patternIndex(task, d, s) >= end.count) return false;
  return ignoringSkips || !(task.skipped || []).includes(dateKey(d));
}
/** Repeats less often than once a month (yearly, every 2 months, every 5 weeks…), so long gaps are normal. */
export function repeatsLessThanMonthly(task) {
  const n = Math.max(1, task.recurrence?.interval || 1);
  return { daily: n > 31, weekly: n > 4, monthly: n > 1, yearly: true }[task.recurrence?.frequency] ?? false;
}
/** A habit that hasn't come up in more than a month: it ended, or it only came up once. The Habits page leaves these
 *  out unless you ask to see them. Habits that repeat less often than monthly never count. Same as
 *  PlanTask.isDormantHabit in Swift. */
export function habitDormant(task, today = new Date()) {
  if (!isHabit(task) || repeatsLessThanMonthly(task)) return false;
  const t0 = startOfDay(today), y = t0.getFullYear(), m = t0.getMonth() - 1;
  // A month back, on the last day of that month if it's shorter (Mar 31 → Feb 28), like Calendar in Swift.
  const cutoff = new Date(y, m, Math.min(t0.getDate(), new Date(y, m + 1, 0).getDate()));
  if (startOfDay(task.startDate) >= cutoff) return false;
  const from = dateKey(cutoff);
  if ([...Object.keys(task.completions || {}), ...Object.keys(task.missed || {})].some(k => k >= from)) return false;
  // A skipped day still counts as coming up: skipping isn't stopping.
  for (let c = cutoff; c <= t0; c = addDays(c, 1)) if (occursByPattern(task, c, true)) return false;
  return true;
}
/** A deleted round of an until-done task (its repeat day is in `skipped`) is gone; don't fall back to the round before it. */
const roundDeleted = (task, d, rep) => { const raw = repStartOn(task, d, true); return Boolean(raw) && +raw !== +rep; };

export function nextOccurrence(task, from = new Date()) {
  let day = startOfDay(Math.max(startOfDay(from), startOfDay(task.startDate)));
  for (let i = 0; i < 400; i++) {
    if (occurs(task, day)) return day;
    if (task.recurrence.frequency === 'none' && !isUntilDone(task)) return null;
    day = addDays(day, 1);
  }
  return null;
}

/** How a task repeats, in words: covers the long-term and until-done types too. */
export function planSummary(task) {
  if (isCycle(task)) {
    const gap = task.cycleGapDays % 7 === 0 && task.cycleGapDays ? `${task.cycleGapDays / 7} week${task.cycleGapDays === 7 ? '' : 's'}` : `${task.cycleGapDays} day${task.cycleGapDays === 1 ? '' : 's'}`;
    const st = cycleStatus(task);
    if (st.finished) return `Until done, back ${gap} later · all ${st.times} times done`;
    if (st.nextStart) return `Until done, back ${gap} later · round ${st.round} of ${st.times} on ${fmtDay(st.nextStart, { month: 'short', day: 'numeric' })}`;
    return `Until done, back ${gap} later · round ${st.round} of ${st.times}`;
  }
  if (isUntilDone(task)) {
    const repeats = task.recurrence.frequency !== 'none';
    if (isDayTask(task)) { const f = finishOf(task); return f ? `Until done · ${f.missed ? 'not done' : 'finished'}` : 'Until done'; }
    if (isNoDeadline(task)) { const f = finishOf(task); return f ? `No deadline · ${f.missed ? 'not done' : 'finished'}` : 'No deadline'; }
    const base = repeats ? `Until done · a new one ${recurrenceSummary(task.recurrence, task.startDate).replace(/^Every /, 'every ').replace(/^(Daily|Weekly|Monthly|Yearly)/, m => m.toLowerCase())}` : 'Every day until done';
    const f = finishOf(task);
    if (f) return `${base} · ${f.missed ? 'not done' : 'finished'}`;
    if (!task.dueDate || repeats) return base;
    const left = daysBetween(new Date(), task.dueDate);
    return `${base} · due ${fmtDay(task.dueDate, { month: 'short', day: 'numeric' })}${left > 1 ? ` (${left} days left)` : left === 1 ? ' (tomorrow)' : left === 0 ? ' (today)' : ''}`;
  }
  if (isLongTerm(task)) {
    const e = endOf(task.recurrence);
    if (e.type !== 'onDate') return 'Long-term · every day';
    const left = daysBetween(new Date(), e.date);
    return `Long-term · every day until ${fmtDay(e.date, { month: 'short', day: 'numeric' })}${left > 0 ? ` (${left} day${left === 1 ? '' : 's'} left)` : left === 0 ? ' (last day)' : ''}`;
  }
  return task.recurrence.frequency === 'none' ? '' : recurrenceSummary(task.recurrence, task.startDate);
}

/** An until-done task past its due date that still isn't finished. */
export const pastDue = task => isUntilDone(task) && !isCycle(task) && !isOptional(task) && task.recurrence.frequency === 'none' && task.dueDate && !finishOf(task) && startOfDay(task.dueDate) < startOfDay(new Date());

export function recurrenceSummary(rec, start) {
  const n = Math.max(1, rec.interval || 1);
  let s;
  switch (rec.frequency) {
    case 'none': return 'Once';
    case 'daily': s = n === 1 ? 'Every day' : `Every ${n} days`; break;
    case 'weekly': {
      const days = effectiveWeekdays(rec, start);
      if (n === 1 && days.join() === '2,3,4,5,6') s = 'Every weekday';
      else if (n === 1 && days.length === 7) s = 'Every day';
      else s = `${n === 1 ? 'Weekly' : `Every ${n} weeks`} on ${days.map(w => WEEKDAY_SHORT[w - 1]).join(', ')}`;
      break;
    }
    case 'monthly': s = `${n === 1 ? 'Monthly' : `Every ${n} months`} on day ${new Date(start).getDate()}`; break;
    case 'yearly': s = `${n === 1 ? 'Yearly' : `Every ${n} years`} on ${fmtDay(start, { month: 'short', day: 'numeric' })}`; break;
  }
  const e = endOf(rec);
  if (e.type === 'onDate') s += `, until ${fmtDay(e.date, { month: 'short', day: 'numeric', year: 'numeric' })}`;
  if (e.type === 'afterCount') s += `, ${e.count} times`;
  return s;
}

export function rrule(rec, start) {
  if (rec.frequency === 'none') return null;
  const parts = [`FREQ=${rec.frequency.toUpperCase()}`];
  if ((rec.interval || 1) > 1) parts.push(`INTERVAL=${rec.interval}`);
  if (rec.frequency === 'weekly') {
    const codes = ['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'];
    parts.push(`BYDAY=${effectiveWeekdays(rec, start).map(w => codes[w - 1]).join(',')}`);
  }
  const e = endOf(rec);
  if (e.type === 'onDate') {
    const eod = new Date(addDays(startOfDay(e.date), 1) - 1000);
    parts.push(`UNTIL=${iso(eod).replace(/[-:]/g, '')}`);
  }
  if (e.type === 'afterCount') parts.push(`COUNT=${e.count}`);
  return `RRULE:${parts.join(';')}`;
}

// ---------- quick add: "Essay outline tomorrow 3pm for 45m !high x3 #school" ----------
// Pulls the date, time, length, priority, number of times and tags out of what was typed; the rest is the title.
// English only. Same rules as QuickAdd.swift.
const WEEKDAYS = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'];
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const WD = '(sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(?:day|nesday|rsday|urday|sday)?';
const MO = '(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*';
/** "3", "15", "3:30" with am/pm or not → minutes after midnight. A bare hour from 1 to 6 is taken as afternoon. */
function clockMinutes(h, m, ap) {
  h = Number(h); m = Number(m || 0);
  if (m > 59) return null;
  if (ap) { if (h < 1 || h > 12) return null; h = (h % 12) + (ap.toLowerCase() === 'pm' ? 12 : 0); }
  else if (h > 23) return null;
  else if (h >= 1 && h <= 6 && m === 0) h += 12;
  return h * 60 + m;
}
export function parseQuickAdd(text, now = new Date()) {
  const today = startOfDay(now), out = { title: '', day: null, timeMinutes: null, durationMinutes: null, priority: null, times: null, tags: [], optional: false, noDeadline: false, parts: [] };
  let s = ` ${String(text).replace(/\s+/g, ' ')} `;
  const take = (re, fn) => { s = s.replace(re, (...m) => (fn(...m) === false ? m[0] : ' ')); };
  take(/ #([\p{L}\p{N}_-]+)(?= )/gu, (_, t) => { if (!out.tags.includes(t.toLowerCase())) out.tags.push(t.toLowerCase()); });
  // Priority 1 (the highest) to 5: !1 … !5 or p1 … p5; !high, !medium and !low (or !!!, !! and !) are 1, 3 and 5.
  take(/ (?:!(high|medium|med|low|[1-5])|p([1-5])|(!{1,3}))(?= )/i, (_, w, p, bangs) => {
    const k = (w || p || '').toLowerCase();
    out.priority = k === 'high' ? '1' : k === 'medium' || k === 'med' ? '3' : k === 'low' ? '5' : k
      || (bangs.length === 3 ? '1' : bangs.length === 2 ? '3' : '5');
  });
  take(/ \(?optional\)?(?= )/i, () => { out.optional = true; });
  take(/ (?:someday|no deadline|no due date)(?= )/i, () => { out.noDeadline = true; });
  take(/ (?:[x×](\d{1,2})|(\d{1,2})[x×])(?= )/i, (_, a, b) => { const n = Number(a || b); if (n < 2) return false; out.times = n; });
  take(/ for (\d+(?:\.\d+)?) ?(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)(?: ?(\d+) ?(m|min|mins|minutes))?(?= )/i, (_, n, u, n2) => {
    const m = Math.round(Number(n) * (u[0].toLowerCase() === 'h' ? 60 : 1) + Number(n2 || 0));
    if (m < 5 || m > 1440) return false;
    out.durationMinutes = m;
  });
  take(/ (?:at )?(\d{1,2})(?::(\d{2}))? ?(am|pm)(?= )/i, (_, h, m, ap) => { const t = clockMinutes(h, m, ap); if (t == null) return false; out.timeMinutes = t; });
  if (out.timeMinutes == null) take(/ (?:at )?(\d{1,2}):(\d{2})(?= )/i, (_, h, m) => { const t = clockMinutes(h, m, null); if (t == null) return false; out.timeMinutes = Number(h) * 60 + Number(m); });
  if (out.timeMinutes == null) take(/ at (\d{1,2})(?= )/i, (_, h) => { const t = clockMinutes(h, 0, null); if (t == null) return false; out.timeMinutes = t; });
  if (out.timeMinutes == null) take(/ (?:at )?(noon|midday)(?= )/i, () => { out.timeMinutes = 720; });
  const setDay = d => { out.day = startOfDay(d); };
  take(/ (?:on )?(today|tod)(?= )/i, () => setDay(today));
  take(/ (?:on )?(tonight)(?= )/i, () => { setDay(today); if (out.timeMinutes == null) out.timeMinutes = 20 * 60; });
  take(/ (?:on )?(tomorrow|tmrw|tmr)(?= )/i, () => setDay(addDays(today, 1)));
  take(/ (?:on )?(?:the )?day after tomorrow(?= )/i, () => setDay(addDays(today, 2)));
  take(/ in (\d{1,3}) (day|days|week|weeks)(?= )/i, (_, n, u) => setDay(addDays(today, Number(n) * (u[0].toLowerCase() === 'w' ? 7 : 1))));
  take(/ next week(?= )/i, () => setDay(addDays(today, ((8 - today.getDay()) % 7) || 7)));
  take(new RegExp(` (?:on |by |due |this |next )?${WD}(?= )`, 'i'), (_, w) => {
    const i = WEEKDAYS.indexOf(w.toLowerCase().slice(0, 3));
    setDay(addDays(today, ((i - today.getDay() + 7) % 7) || 7));
  });
  const yearOf = (mo, d) => { const x = new Date(today.getFullYear(), mo, d); return x < today ? new Date(today.getFullYear() + 1, mo, d) : x; };
  const okDay = (mo, d) => mo >= 0 && mo < 12 && d >= 1 && d <= new Date(2000, mo + 1, 0).getDate();
  take(new RegExp(` (?:on |by |due )?${MO} (\\d{1,2})(?:st|nd|rd|th)?(?= )`, 'i'), (_, mo, d) => { const i = MONTHS.indexOf(mo.toLowerCase().slice(0, 3)); if (!okDay(i, +d)) return false; setDay(yearOf(i, +d)); });
  take(new RegExp(` (?:on |by |due )?(\\d{1,2})(?:st|nd|rd|th)? ${MO}(?= )`, 'i'), (_, d, mo) => { const i = MONTHS.indexOf(mo.toLowerCase().slice(0, 3)); if (!okDay(i, +d)) return false; setDay(yearOf(i, +d)); });
  take(/ (?:on |by |due )?(\d{1,2})\/(\d{1,2})(?= )/, (_, mo, d) => { if (!okDay(mo - 1, +d)) return false; setDay(yearOf(mo - 1, +d)); });
  out.title = s.replace(/\s+/g, ' ').trim().replace(/\s+(on|at|by|for)$/i, '');
  if (out.day && !sameDay(out.day, today)) out.parts.push(fmtDay(out.day, { weekday: 'short', month: 'short', day: 'numeric' }));
  else if (out.day) out.parts.push('Today');
  if (out.timeMinutes != null) out.parts.push(fmtTimeMinutes(out.timeMinutes));
  if (out.durationMinutes) out.parts.push(fmtMinutes(out.durationMinutes));
  if (out.priority) out.parts.push(`Priority ${out.priority}`);
  if (out.times) out.parts.push(`${out.times} times`);
  if (out.noDeadline) out.parts.push('No deadline');
  if (out.optional) out.parts.push('Optional');
  for (const t of out.tags) out.parts.push(`#${t}`);
  return out;
}
/** The task fields from a quick add (what wasn't typed is left out). */
export function quickAddFields(p) {
  return {
    ...(p.day ? { startDate: iso(p.day) } : {}), ...(p.timeMinutes != null ? { timeMinutes: p.timeMinutes } : {}),
    ...(p.durationMinutes ? { durationMinutes: p.durationMinutes } : {}), ...(p.priority ? { priority: p.priority } : {}),
    ...(p.times ? { times: p.times } : {}), ...(p.tags.length ? { tags: p.tags } : {}), ...(p.optional ? { optional: true } : {}),
  };
}

// ---------- time management ----------
// What takes your time regularly (sleep, school, practice, a job), each so long a day, a week or a month. Added up for
// this week or this month, they show how much time remains. Same rules as TimeBudget.swift; kept in settings.timeTakers.
export const TIME_PERS = [['day', 'a day'], ['week', 'a week'], ['month', 'a month']];
export const perLabel = per => (TIME_PERS.find(p => p[0] === per) || TIME_PERS[1])[1];
/** Offered as one-click additions (the same list in the apps). */
export const COMMON_TIME_TAKERS = [
  { name: 'Sleep', minutes: 480, per: 'day' }, { name: 'Meals', minutes: 90, per: 'day' }, { name: 'School', minutes: 2100, per: 'week' },
  { name: 'Homework', minutes: 600, per: 'week' }, { name: 'Commute', minutes: 300, per: 'week' }, { name: 'Practice', minutes: 360, per: 'week' },
];
/** Days in the period that contains `now`: 7 for a week, the month's own length for a month. */
export const periodDays = (period, now = new Date()) => (period === 'month' ? new Date(now.getFullYear(), now.getMonth() + 1, 0).getDate() : 7);
/** Minutes one time taker uses in the period: a day's amount on every day, a week's in proportion to the days (a 31-day
 *  month has 31/7 weeks), and a month's in proportion to the weeks (12 months in 52 weeks). */
export function takerMinutes(t, period, now = new Date()) {
  const m = Math.max(0, Number(t.minutes) || 0), days = periodDays(period, now);
  if (t.per === 'day') return m * days;
  if (t.per === 'month') return period === 'month' ? m : m * 12 / 52;
  return m * days / 7;
}
export function timeSummary(takers, period, now = new Date()) {
  const days = periodDays(period, now), items = (takers || []).map(taker => ({ taker, minutes: takerMinutes(taker, period, now) }));
  const total = days * 1440, taken = items.reduce((n, x) => n + x.minutes, 0);
  return { total, taken, left: total - taken, leftPerDay: (total - taken) / days, items, days };
}
/** "56 h", "1 h 30 min", "45 min" (minutes rounded, sign dropped). */
export function fmtHours(minutes) {
  const m = Math.round(Math.abs(minutes)), h = Math.floor(m / 60), r = m % 60;
  return !h ? `${r} min` : r ? `${h} h ${r} min` : `${h} h`;
}
/** "1.5" → 90; null unless it's a positive number of hours (up to a month's worth). */
export function parseHours(text) {
  const h = Number(String(text ?? '').trim().replace(',', '.'));
  return Number.isFinite(h) && h > 0 && h <= 744 ? Math.round(h * 60) : null;
}
/** 90 → "1.5" (for editing). */
export const hoursText = minutes => String(Math.round(minutes / 60 * 100) / 100);

// ---------- tags ----------
/** A task's tags, lowercase, without "#". */
export const tagsOf = t => (Array.isArray(t?.tags) ? t.tags.filter(x => typeof x === 'string' && x) : []);
/** "school, Lab #reading" → ["school", "lab", "reading"]. */
export const parseTags = text => [...new Set(String(text || '').split(/[\s,]+/).map(x => x.replace(/^#/, '').trim().toLowerCase()).filter(Boolean))];
/** Every tag in use, most used first. */
export function allTags(tasks) {
  const n = new Map();
  for (const t of tasks) if (!t.archived) for (const x of tagsOf(t)) n.set(x, (n.get(x) || 0) + 1);
  return [...n].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).map(([x]) => x);
}

// ---------- moving a task to another day ----------
/** A task that's on one day (not a repeat, a habit, an event's series, a bonus task or a follow-up still waiting). */
export const canMove = t => !isBonus(t) && !isHabit(t) && t.recurrence.frequency === 'none' && !isCycle(t) && !isLongTerm(t) && !isWaiting(t) && !t.source;
/** The task moved to `day`; a due date moves with it by the same number of days. */
export function moveTask(t, day) {
  const d = startOfDay(day), shift = daysBetween(dayOf(t.startDate), d), next = { ...t, startDate: iso(d) };
  if (t.dueDate) next.dueDate = iso(addDays(dayOf(t.dueDate), shift));
  return next;
}
/** The Monday after today. */
export const nextWeekStart = (now = new Date()) => addDays(startOfDay(now), ((8 - startOfDay(now).getDay()) % 7) || 7);

// ---------- done several times ("×5") ----------
// A task can be something you do several times before it's checked off. Each time gets its own reflection, kept
// together as one entry; `timesDone` counts the ones done so far of the current round, under its round key, and
// `completions` is only set by the last one. Same as Times.swift.
export const MAX_TIMES = 99;
/** How many times it's done before it's checked off (1 for most; never for events or bonus tasks). */
export const timesOf = t => (t && t.times > 1 && !isEvent(t) && !isBonus(t) ? Math.min(MAX_TIMES, Math.round(t.times)) : 1);
/** What one time around is counted under: the day it repeats on (an until-done task's current one started on), or
 *  "once" for a task that doesn't repeat, so moving it to another day keeps the count. */
export function roundKey(t, day) {
  if (t.recurrence.frequency === 'none' && !isCycle(t)) return 'once';
  const rep = isUntilDone(t) ? heldOver(t, day)?.rep ?? repStartOn(t, day) : null;
  return dateKey(rep ?? day);
}
/** How many of its times are done in this occurrence: all of them once it's checked off. */
const unitsDoneOf = (t, day, done, n = timesOf(t)) => (done ? n : n > 1 ? Math.min(n - 1, Math.max(0, t.timesDone?.[roundKey(t, day)] || 0)) : 0);
/** The focus id of one of its times ("task|round#3"): the same one whichever day it was done. */
export const unitId = (t, day, k) => `${t.id}|${roundKey(t, day)}#${k}`;
/** The ring and "x of y" counts: every item counts as many times as it's done. `part`: what the open ones that are
 *  partly done add up to (0.4 for a task that is 40% done), which moves the ring but not the counts. */
export function dayCount(items) {
  const n = { done: 0, settled: 0, total: 0, part: 0 };
  for (const o of items) { n.total += o.times; n.done += o.unitsDone; n.settled += o.missed ? o.times : o.unitsDone; n.part += o.resolved ? 0 : partFraction(o); }
  return n;
}

// ---------- partly done ----------
// A longer task (a calculus problem set) can be done a part at a time. Each part says how much is done by now and gets
// its own reflection, kept together as one entry; the task is checked off when the rest is done.
// task.part = { of, unit, done: { round: [30, 60] }, minutes: { round: [25, 40] }, at: { round: time } }
//   of, unit  what there is to do ("24", "problems"); without `of`, progress is a percentage
//   done      how much was done after each part; the last one is where it stands
//   minutes   how long each part took (0 = not written down); added up when the task is checked off
//   at        when the last part was done
// Once a task has `part` it keeps it, if only as {}: a task without it was saved by an app that doesn't know about
// parts, and the server puts back what it left out (keepParts in db.js). Same as Parts.swift.
export const MAX_PART = 9999;
/** Whether it can be done in parts (not events, bonus tasks, tasks done several times or habits with steps). */
export const canDoPart = t => Boolean(t) && !isEvent(t) && !isBonus(t) && timesOf(t) === 1 && !habitSteps(t).length;
const cleanOf = n => { const x = Math.round(Number(n)); return x >= 2 ? Math.min(MAX_PART, x) : null; };
/** How much there is to do: a number of things, or null for a percentage. */
export const partSize = t => cleanOf(t?.part?.of);
export const partUnit = t => (partSize(t) ? String(t.part.unit || '').trim() : '');
/** The number that means all of it. */
export const partTotal = t => partSize(t) ?? 100;
const partList = (t, round, k) => (Array.isArray(t.part?.[k]?.[round]) ? t.part[k][round].map(n => Math.round(Number(n)) || 0) : []);
/** How much is done so far in the round `day` is in (0 = nothing yet). */
export function partDone(t, day) {
  if (!t?.part || !canDoPart(t)) return 0;
  const log = partList(t, roundKey(t, day), 'done');
  return log.length ? Math.min(partTotal(t) - 1, Math.max(0, log[log.length - 1])) : 0;
}
/** How many parts it has been done in, and the minutes written down for them. */
export const partCount = (t, day) => (canDoPart(t) ? partList(t, roundKey(t, day), 'done').length : 0);
export const partMinutes = (t, day) => (canDoPart(t) ? partList(t, roundKey(t, day), 'minutes').reduce((a, n) => a + Math.max(0, n), 0) : 0);
/** "12 of 24 problems", or "40%". */
export const partLabel = (t, n) => (partSize(t) ? `${n} of ${partSize(t)}${partUnit(t) ? ` ${partUnit(t)}` : ''}` : `${n}%`);
/** An open item's share done, 0 to 1. */
export const partFraction = o => (o.done || !o.partDone ? 0 : o.partDone / partTotal(o.task));
/** What a row says about how far along it is: "3 of 5", "12 of 24 problems", "40%", or null. */
export const progressLabel = o => (o.times > 1 ? `${o.unitsDone} of ${o.times}`
  : o.done || !canDoPart(o.task) || !(o.partDone || partSize(o.task)) ? null : partLabel(o.task, o.partDone));
/** Where the form starts: halfway through what's left. */
export const partGuess = (total, had) => { const n = had + Math.ceil((total - had) / 2); return Math.min(total - 1, Math.max(1, total === 100 ? Math.round(n / 5) * 5 : n)); };
/** The same share of a different whole (never all of it, and never nothing once something is done). */
export const rescalePart = (n, from, to) => (n <= 0 ? 0 : Math.min(to - 1, Math.max(1, Math.round((n / from) * to))));

/** A copy with what there is to do changed. Changing between a percentage and a number of things carries the progress
 *  over; changing the number keeps how many are done. */
export function setPartSize(t, of, unit = '') {
  const size = cleanOf(of), had = partSize(t), name = size ? String(unit || '').trim().slice(0, 40) : '';
  if (!t.part && !size) return t;
  const part = { ...t.part };
  if (size) part.of = size; else delete part.of;
  if (name) part.unit = name; else delete part.unit;
  if (part.done && size !== had) {
    const to = size ?? 100;
    part.done = Object.fromEntries(Object.entries(part.done).map(([k, log]) => [k, log.map(n => (Boolean(size) === Boolean(had) ? Math.min(to - 1, n) : rescalePart(n, had ?? 100, to)))]));
  }
  return { ...t, part };
}
/** A copy with one more part done: `n` is how much is done by now. Rounds from more than 60 days ago are dropped. */
export function addPart(t, day, n, minutes = null, now = new Date()) {
  const round = roundKey(t, day), cutoff = dateKey(addDays(now, -60)), part = { ...t.part };
  const keep = map => Object.fromEntries(Object.entries(map || {}).filter(([k]) => k >= cutoff || k === round));
  part.done = { ...keep(part.done), [round]: [...partList(t, round, 'done'), Math.min(partTotal(t) - 1, Math.max(1, Math.round(n)))] };
  part.minutes = { ...keep(part.minutes), [round]: [...partList(t, round, 'minutes'), minutes > 0 ? Math.round(minutes) : 0] };
  part.at = { ...keep(part.at), [round]: iso(now) };
  return { ...t, part };
}
/** A copy with the last part taken back. */
export function dropPart(t, day) {
  const round = roundKey(t, day), part = { ...t.part }, done = partList(t, round, 'done').slice(0, -1);
  part.done = { ...part.done }; part.minutes = { ...part.minutes }; part.at = { ...part.at };
  if (done.length) { part.done[round] = done; part.minutes[round] = partList(t, round, 'minutes').slice(0, done.length); } else { delete part.done[round]; delete part.minutes[round]; }
  // (When the part before it was done isn't known any more, so reminders carry on as usual.)
  delete part.at[round];
  for (const k of ['done', 'minutes', 'at']) if (!Object.keys(part[k]).length) delete part[k];
  return { ...t, part };
}
/** A new copy of a task starts with nothing done, but there is as much to do. */
export function freshPart(t) {
  if (!t.part) return t;
  const { of, unit } = t.part, next = { ...t };
  if (cleanOf(of)) next.part = { of, ...(unit ? { unit } : {}) }; else delete next.part;
  return next;
}
/** When the last part was done, if the item is still partly done. */
export const partAt = (t, day) => (partDone(t, day) && t.part.at?.[roundKey(t, day)] ? new Date(t.part.at[roundKey(t, day)]) : null);
/** After a part of something that isn't due that day (and isn't urgent), its reminders stop until the next day. */
export function restsAfterPart(t, day) {
  if (!isUntilDone(t) || t.urgent) return false;
  const at = partAt(t, day);
  if (!at || !sameDay(at, day)) return false;
  const due = untilDoneDeadline(t, day);
  return !due || due > addDays(startOfDay(day), 1);
}

// ---------- occurrences ----------
export function makeOccurrence(task, day, fixedKey = null) {
  const d = startOfDay(day);
  // Before the new one's time, today's item is still the previous one (see heldOver).
  // A bonus task's is its next free check-off that day (or its last one once it's used up), unless one is given.
  const bonus = isBonus(task);
  const held = bonus || fixedKey ? null : heldOver(task, d);
  const key = fixedKey || (bonus ? bonusKeyOn(task, d) : held ? held.key : dateKey(d));
  const start = task.timeMinutes != null ? dayAt(d, task.timeMinutes) : null;
  const event = isEvent(task);
  const done = !event && Boolean(task.completions && task.completions[key]);
  // "Didn't do it": marked with the X box and a reflection on why. Settles the item like a check-off.
  const missed = !event && !done && Boolean(task.missed && task.missed[key]);
  return {
    task, day: d, key,
    id: `${task.id}|${key}`,
    start,
    end: start ? addMinutes(start, Math.max(5, task.durationMinutes || 30)) : null,
    event,
    busy: isBusy(task),
    held: Boolean(held),
    bonus,
    done, missed, resolved: done || missed,
    overdue: !bonus && !event && !done && !missed && !isOptional(task) && d < startOfDay(new Date()),
    times: timesOf(task), unitsDone: unitsDoneOf(task, d, done), partDone: partDone(task, d),
  };
}

/**
 * Open time on `day`: your open hours minus closed items (padded by `bufferMinutes`) and time
 * already past. `blocked` is [[startMs, endMs], ...]; returns the same shape, in order.
 */
export function openRanges(day, hours, blocked, now = Date.now()) {
  if (!hours.weekdays.includes(weekday(day)) || hours.endMinutes <= hours.startMinutes) return [];
  const buf = (hours.bufferMinutes || 0) * 60_000;
  let free = [[+dayAt(day, hours.startMinutes), +dayAt(day, hours.endMinutes)]];
  const cuts = blocked.map(([s, e]) => [s - buf, e + buf]);
  cuts.push([-Infinity, Math.ceil(now / 300_000) * 300_000]);   // the past, to the next 5 minutes
  for (const [cs, ce] of cuts) {
    free = free.flatMap(([fs, fe]) => ce <= fs || cs >= fe ? [[fs, fe]] : [...(cs > fs ? [[fs, cs]] : []), ...(ce < fe ? [[ce, fe]] : [])]);
  }
  return free.filter(([fs, fe]) => fe - fs >= 5 * 60_000);
}

/** Timed items by time; "any time" ones after them, higher priority first (same order as the apps). */
export function sortOccurrences(a, b) {
  const x = a.task.timeMinutes, y = b.task.timeMinutes;
  const p = priorityRank(a.task) - priorityRank(b.task);
  if (x != null && y != null) return x !== y ? x - y : p || a.task.title.localeCompare(b.task.title);
  if (x == null && y != null) return 1;
  if (x != null && y == null) return -1;
  return p || String(a.task.createdAt).localeCompare(String(b.task.createdAt));
}

// Follow-up (trigger) tasks: "after X, do Y" (Sources/Model/FollowUps.swift has the same rules).
export const AFTER_CHOICES = [0, 5, 10, 15, 30, 60, 120, 240];
export const afterLabel = m => (m ? `${fmtMinutes(m)} later` : 'Right away');
export const isWaiting = t => Boolean(t?.after && !t.armedAt);

// Bonus tasks (kind "bonus"): optional extras, listed but never required: no date to miss, no reminders, not in
// today's progress, never overdue. Each one finished during a focus session is worth extra points.
// They come around in rounds, each with a limit (bonusLimit: none = once, 0 = no limit); a second check-off the same
// day goes under "yyyy-MM-dd#2", and so on. Just once: one round from the start date. On a schedule (the habits'
// repeat rules): a new round on each repeat day, lasting until the next. After it's done, with a break (cycleGapDays,
// cycleTimes, like a task's): once a round is used up, a break, then the next. Same rules as Sources/Model/Bonus.swift.
export const BONUS_POINTS = 15;
export const BONUS_LIMITS = [1, 2, 3, 5, 10, 0];
export const bonusLimitLabel = n => (n <= 0 ? 'No limit' : n === 1 ? 'Once' : `${n} times`);
export const isBonus = t => t?.kind === 'bonus';
/** How many times each round can be checked off; null = no limit. */
export const bonusMax = t => (t.bonusLimit == null ? 1 : t.bonusLimit <= 0 ? null : t.bonusLimit);
export const isBonusCycle = t => isBonus(t) && t.cycleGapDays != null && bonusMax(t) != null;
export const bonusCount = t => Object.keys(t.completions || {}).length;
const bonusIndex = k => Number(String(k).split('#')[1]) || 1;
const bonusKeyOrder = (a, b) => (a.slice(0, 10) < b.slice(0, 10) ? -1 : a.slice(0, 10) > b.slice(0, 10) ? 1 : bonusIndex(a) - bonusIndex(b));
/** A cycle's rounds so far: finished ones ({ start, end: the day after its last check-off }), then the open or
 *  upcoming one (end null), unless all of them are done. */
export function bonusCycleRounds(t) {
  const max = bonusMax(t);
  if (max == null) return [{ start: startOfDay(new Date(t.startDate)), end: null }];
  const keys = Object.keys(t.completions || {}).sort(bonusKeyOrder), out = [];
  let start = startOfDay(new Date(t.startDate));
  for (let i = 0; i < Math.max(1, t.cycleTimes || 1); i++) {
    const from = dateKey(start), inRound = keys.filter(k => k.slice(0, 10) >= from);
    if (inRound.length < max) { out.push({ start, end: null }); break; }
    const last = parseKey(inRound[max - 1]);
    out.push({ start, end: addDays(last, 1) });
    start = addDays(last, Math.max(0, t.cycleGapDays || 0));
  }
  return out;
}
function nextBonusRepeat(t, day) {
  for (let c = addDays(startOfDay(day), 1), i = 0; i < 400; c = addDays(c, 1), i++) if (occursByPattern(t, c)) return c;
  return null;
}
/** The round `day` falls in: { start, end } (end = the day after it, or null = open-ended); null when there's no
 *  round then (before it starts, during a break, after the last one). */
export function bonusRound(t, day) {
  if (!isBonus(t)) return null;
  const d = startOfDay(day);
  if (isBonusCycle(t)) return bonusCycleRounds(t).find(r => d >= r.start && (!r.end || d < r.end)) ?? null;
  if ((t.recurrence?.frequency || 'none') !== 'none') {
    const s = repStartOn(t, d);
    if (!s) return null;
    let end = nextBonusRepeat(t, s);
    if (!end) {
      // The last one: it lasts one repeat (a day, a week…), and never past an end date.
      const n = Math.max(1, t.recurrence.interval || 1), f = t.recurrence.frequency;
      end = f === 'daily' ? addDays(s, n) : f === 'weekly' ? addDays(s, 7 * n) : addMonths(s, f === 'yearly' ? 12 * n : n);
      const e = endOf(t.recurrence);
      if (e.type === 'onDate') end = new Date(Math.min(+end, +addDays(startOfDay(e.date), 1)));
    }
    return d < end ? { start: s, end } : null;
  }
  const s = startOfDay(new Date(t.startDate));
  return d >= s ? { start: s, end: null } : null;
}
/** When the next round starts (for "back on Tue"). */
export function bonusNextRound(t, day) {
  const d = startOfDay(day);
  if (isBonusCycle(t)) return bonusCycleRounds(t).find(r => r.start > d)?.start ?? null;
  if ((t.recurrence?.frequency || 'none') !== 'none') return nextBonusRepeat(t, d);
  const s = startOfDay(new Date(t.startDate));
  return s > d ? s : null;
}
/** The check-offs in the round `day` falls in. */
export function bonusRoundKeys(t, day) {
  const r = bonusRound(t, day);
  if (!r) return [];
  const from = dateKey(r.start), to = r.end ? dateKey(r.end) : null;
  return Object.keys(t.completions || {}).filter(k => k.slice(0, 10) >= from && (!to || k.slice(0, 10) < to)).sort(bonusKeyOrder);
}
/** Check-offs left in the round on `day`; null = no limit; 0 when there's no round then. */
export function bonusLeft(t, day = new Date()) {
  if (!bonusRound(t, day)) return 0;
  const m = bonusMax(t);
  return m == null ? null : Math.max(0, m - bonusRoundKeys(t, day).length);
}
/** Nothing more to check off on `day` (used up, on a break, or not started). Never true for anything else. */
export const bonusUsedUp = (t, day = new Date()) => isBonus(t) && bonusLeft(t, day) === 0;
/** The check-offs made on `day`, in order. */
export function bonusKeysOn(t, day) {
  const base = dateKey(day);
  return Object.keys(t.completions || {}).filter(k => k === base || k.startsWith(`${base}#`)).sort(bonusKeyOrder);
}
/** The key the next check-off on `day` goes under. */
export function nextBonusKey(t, day) {
  const base = dateKey(day), c = t.completions || {};
  if (!c[base]) return base;
  let n = 2;
  while (c[`${base}#${n}`]) n++;
  return `${base}#${n}`;
}
/** For its row: the next free check-off, or once it's used up, the last one made that day (so it shows ticked). */
export function bonusKeyOn(t, day) {
  const keys = bonusUsedUp(t, day) ? bonusKeysOn(t, day) : [];
  return keys.length ? keys[keys.length - 1] : nextBonusKey(t, day);
}
/** On the bonus list that day: during a round, while it can still be checked off (or it was used up that day). */
export const bonusListed = (t, day) => isBonus(t) && !t.archived && Boolean(bonusRound(t, day))
  && (!bonusUsedUp(t, day) || bonusKeysOn(t, day).length > 0);
/** This round: "Once", "Done", "2 of 3 done", "Done 5 times · no limit". */
export function bonusSummary(t, day = new Date()) {
  const n = bonusRoundKeys(t, day).length, max = bonusMax(t);
  if (max == null) return n ? `Done ${n} time${n === 1 ? '' : 's'} · no limit` : 'No limit';
  if (max === 1) return n ? 'Done' : 'Once';
  return n ? `${Math.min(n, max)} of ${max} done` : `Up to ${max} times`;
}
/** How it comes back, or null: "Every day", "Back 3 days after it's done · round 2 of 5". */
export function bonusRepeatSummary(t) {
  if (isBonusCycle(t)) {
    const gap = t.cycleGapDays, rounds = bonusCycleRounds(t), times = Math.max(1, t.cycleTimes || 1);
    const g = gap > 0 && gap % 7 === 0 ? `${gap / 7} week${gap === 7 ? '' : 's'}` : `${gap} day${gap === 1 ? '' : 's'}`;
    if (rounds.length >= times && rounds[rounds.length - 1].end) return `All ${times} rounds done`;
    return `Back ${g} after it’s done · round ${rounds.length} of ${times}`;
  }
  if ((t.recurrence?.frequency || 'none') !== 'none') return recurrenceSummary(t.recurrence, new Date(t.startDate)) + (bonusMax(t) === 1 ? '' : ', each time');
  return null;
}
/** Finished for good: a once-only one used up, a cycle's last round done, or a schedule that has ended. */
export function bonusFinished(t, now = new Date()) {
  const d = startOfDay(now);
  if (bonusRound(t, d) && !bonusUsedUp(t, d)) return false;
  return !bonusNextRound(t, d) && d >= startOfDay(new Date(t.startDate));
}
/** Y once X is checked off at `now`: a one-off on the next whole minute after the delay, with its reminder. */
export function armFollowUp(f, triggerId, key, now = new Date()) {
  const raw = +now + Math.max(0, Number(f.afterMinutes) || 0) * 60_000;
  const when = new Date(Math.ceil(raw / 60_000) * 60_000), dk = dateKey(when);
  const next = { ...f, startDate: iso(startOfDay(when)), timeMinutes: when.getHours() * 60 + when.getMinutes(),
    recurrence: { frequency: 'none', interval: 1, weekdays: [], end: { never: {} } }, armedAt: iso(now), armedBy: `${triggerId}|${key}` };
  if (next.mode === 'longTerm') delete next.mode;
  delete next.cycleGapDays; delete next.cycleTimes; delete next.dueDate; delete next.timesDone;
  if (next.part) next.part = freshPart(next).part ?? {};
  // Kept until it's done, it's due the day it comes up (so it's on that day's list, not "Due later").
  if (isUntilDone(next)) next.dueDate = next.startDate;
  next.completions = { ...next.completions }; delete next.completions[dk];
  if (next.missed) { next.missed = { ...next.missed }; delete next.missed[dk]; }
  next.skipped = (next.skipped || []).filter(k => k !== dk);
  return next;
}
/** Tasks `id` could follow without making a loop. */
export function possibleTriggers(tasks, id) {
  const below = new Set([id]), frontier = [id];
  while (frontier.length) { const x = frontier.pop(); for (const f of tasks) if (f.after === x && !below.has(f.id)) { below.add(f.id); frontier.push(f.id); } }
  return tasks.filter(t => !below.has(t.id) && !isEvent(t) && !t.archived).sort((a, b) => a.title.localeCompare(b.title));
}

// Priority, hardness and how long things really take (Sources/Model/TaskStats.swift has the same rules).
/** Priority 1 (the highest) to 5, saved as "1"–"5". The old "high", "medium" and "low" read as 1, 3 and 5. */
export const PRIORITIES = [1, 2, 3, 4, 5];
export function priorityOf(t) {
  const v = String(t?.priority ?? '').toLowerCase(), n = { high: 1, medium: 3, low: 5 }[v] ?? Number(v);
  return Number.isInteger(n) && n >= 1 && n <= 5 ? n : null;
}
/** For sorting: 1 first, no priority after 5. */
export const priorityRank = t => (priorityOf(t) ?? 6) - 1;
/** 1 or 2: an important task (the focus game's "hard one first"). */
export const isHighPriority = t => (priorityOf(t) ?? 9) <= 2;
export const HARDNESS = ['Easy', 'Fairly easy', 'Medium', 'Hard', 'Very hard'];
export const hardnessOf = t => { const n = Math.round(Number(t?.hardness)); return n >= 1 ? Math.min(5, n) : null; };
/** Every recorded time (minutes), shortest first. */
export const takenTimes = t => Object.values(t?.timeTaken || {}).map(Number).filter(n => n > 0).sort((a, b) => a - b);
/** Every recorded time, latest first: by when it was checked off (or, without that, its day). */
export function takenHistory(t) {
  const at = k => Date.parse(t.completions?.[k]) || +parseKey(k) || 0;
  const n = k => Number(String(k).split('#')[1]) || 1;   // a bonus task's second check-off that day: "…#2"
  return Object.entries(t?.timeTaken || {}).map(([k, v]) => [k, Number(v)]).filter(([, v]) => v > 0)
    .sort(([a], [b]) => at(b) - at(a) || n(b) - n(a)).map(([, v]) => v);
}
/** How much each older time counts compared with the one after it. */
export const TIME_DECAY = 0.95;
/** Σ decayⁱ·xᵢ / Σ decayⁱ over values latest first (i = 0 for the latest), rounded to a whole minute. */
export function weightedAverage(latestFirst, decay = TIME_DECAY) {
  if (!latestFirst.length) return null;
  let sum = 0, weights = 0, w = 1;
  for (const x of latestFirst) { sum += w * x; weights += w; w *= decay; }
  return Math.round(sum / weights);
}
/** How long it takes: the average of your recorded times, weighted toward the latest like momentum (the latest
 * counts 1, the one before 0.95, then 0.95², …). null until it has been timed once. */
export const typicalMinutes = t => weightedAverage(takenHistory(t));
/** "45", "45m", "1:30", "1h 30m", "1.5h", "90 min" → minutes; null if it isn't a length. */
export function parseMinutes(text) {
  const s = String(text ?? '').trim().toLowerCase();
  if (!s) return null;
  const ok = n => (n > 0 && n < 1440 ? n : null);
  let m = s.match(/^(\d+):(\d{1,2})$/);
  if (m) return +m[2] < 60 ? ok(+m[1] * 60 + +m[2]) : null;
  m = s.match(/^(?:(\d+(?:\.\d+)?)\s*h[a-z]*)?\s*(?:(\d+(?:\.\d+)?)\s*(?:m[a-z]*)?)?$/);
  if (!m || (m[1] == null && m[2] == null)) return null;
  return ok(Math.round((m[1] ? +m[1] * 60 : 0) + (m[2] ? +m[2] : 0)));
}
/** Focus sprints, work sessions (Focus › Work) and study sessions overlapping a day, clipped to it, for the calendars.
 *  A study session is also saved as a focus session (same id, for points), so it's counted once, as study. */
export function focusBlocks(sessions, studyLogs, day) {
  const s = +startOfDay(day), e = +addDays(startOfDay(day), 1);
  const clip = (a, b) => { const x = Math.max(+new Date(a), s), y = Math.min(+new Date(b), e); return y - x >= 60_000 ? [x, y] : null; };
  const studyIds = new Set(studyLogs.map(l => l.id)), out = [];
  for (const f of sessions) {
    if (studyIds.has(f.id) || String(f.finishedTitles?.[0] || '').startsWith('Study: ')) continue;
    const work = f.mode === 'work', title = work ? f.title || 'Work' : f.mode === 'quick' ? quickTitle(f) : f.finished ? `${f.finished} of ${f.picked} done` : 'Focus sprint';
    // Pauses are gaps: one block per stretch of actual focus.
    focusSegments(f.startedAt, f.endedAt, f.pauses).forEach(([a, b], i) => {
      const c = clip(a, b);
      if (c) out.push({ id: i ? `f-${f.id}-${i}` : `f-${f.id}`, start: new Date(c[0]), end: new Date(c[1]), kind: work ? 'work' : 'focus', title });
    });
  }
  for (const l of studyLogs) {
    const c = clip(l.startedAt, l.endedAt);
    if (c) out.push({ id: `s-${l.id}`, start: new Date(c[0]), end: new Date(c[1]), kind: 'study', title: l.title || 'Study' });
  }
  return out.sort((a, b) => a.start - b.start);
}
/** `from`–`to` (ms or dates) with the pauses ([{ start, end }]) cut out: [[startMs, endMs], …]. Same as FocusPause.segments. */
export function focusSegments(from, to, pauses = []) {
  const out = [], end = +new Date(to);
  let s = +new Date(from);
  for (const p of [...(pauses || [])].sort((a, b) => new Date(a.start) - new Date(b.start))) {
    const ps = +new Date(p.start), pe = +new Date(p.end);
    if (pe <= s || ps >= end) continue;
    if (ps > s) out.push([s, ps]);
    s = Math.max(s, pe);
  }
  if (end > s) out.push([s, end]);
  return out;
}
export const blockMinutes = b => Math.max(1, Math.round((b.end - b.start) / 60_000));
export const FOCUS_KINDS = { work: 'Work', focus: 'Focus sprint', study: 'Study' };

/** 45 → "45 min", 90 → "1 hr 30 min". */
export const fmtMinutes = n => (n < 60 ? `${n} min` : n % 60 ? `${Math.floor(n / 60)} hr ${n % 60} min` : `${n / 60} hr`);

export function newTask(fields = {}) {
  const now = iso(new Date());
  return {
    id: uuid(), title: '', notes: '', startDate: iso(startOfDay(new Date())),
    durationMinutes: 30,
    recurrence: { frequency: 'none', interval: 1, weekdays: [], end: { never: {} } },
    reminderOffsets: [0], channels: ['notification', 'banner'], color: 'blue',
    completions: {}, skipped: [], createdAt: now,
    ...fields,
  };
}

// ---------- Lists: to-do lists for a topic, project or class, holding tasks and habits ----------
// A list is its own synced record ("list"). It keeps the IDs of its tasks and habits in the order they
// were added, so the tasks themselves don't change (and older apps that don't know about lists can't
// drop the link). A task or habit is in at most one list.
export function newList(fields = {}) {
  return { id: uuid(), title: '', color: 'blue', notes: '', taskIDs: [], createdAt: iso(new Date()), ...fields };
}

/** Where a task in a list stands: overdue, today, or the next day it comes up. null when nothing is left. */
export function listEntry(task, today = new Date()) {
  if (!task || task.archived || isEvent(task)) return null;
  const t0 = startOfDay(today);
  if (isBonus(task)) return bonusListed(task, t0) ? makeOccurrence(task, t0) : null;
  if (!isUntilDone(task) && task.recurrence.frequency === 'none' && !isOptional(task) && !isWaiting(task) && !hasHistory(task)
    && startOfDay(task.startDate) < t0) return makeOccurrence(task, task.startDate);
  const next = nextOccurrence(task, t0);
  return next ? makeOccurrence(task, next) : null;
}

/** The newest day it was checked off or marked as not done ("yyyy-MM-dd"), or ''. */
const lastSettled = t => [...Object.keys(t.completions || {}), ...Object.keys(t.missed || {})].map(k => k.slice(0, 10)).sort().pop() || '';

/**
 * A list's page: habits (with today's item if they come up today), open tasks (each once, at the day it
 * stands on, soonest first), tasks with no day yet (a follow-up still waiting), and finished ones.
 * `tasks` is a Map of id → task.
 */
export function listSections(list, tasks, today = new Date()) {
  const seen = new Set(), habits = [], open = [], waiting = [], done = [];
  const t0 = startOfDay(today);
  (list?.taskIDs || []).forEach((id, i) => {
    const t = tasks.get(id);
    if (!t || seen.has(id) || t.archived || isEvent(t)) return;
    seen.add(id);
    if (isHabit(t)) { habits.push({ task: t, occ: occurs(t, t0) ? makeOccurrence(t, t0) : null, i }); return; }
    const occ = listEntry(t, t0);
    if (occ) open.push({ task: t, occ, i });
    else if (hasHistory(t) || (isBonus(t) && bonusFinished(t, today))) done.push({ task: t, i, last: lastSettled(t) });
    else waiting.push({ task: t, i });
  });
  open.sort((a, b) => a.occ.day - b.occ.day || a.i - b.i);
  done.sort((a, b) => b.last.localeCompare(a.last) || a.i - b.i);
  return { habits, open, waiting, done };
}

/** How many items on a list are still to do: open tasks not checked off, and habits due today. */
export function listLeft(list, tasks, today = new Date()) {
  const s = listSections(list, tasks, today);
  return s.open.filter(e => !e.occ.resolved).length + s.habits.filter(h => h.occ && !h.occ.resolved).length;
}

/** The list a task is in (the first one, if a sync ever put it in two). `lists` is an array. */
export const listOfTask = (lists, taskId) => lists.find(l => !l.archived && (l.taskIDs || []).includes(taskId)) || null;

/** The lists after putting a task in `listId` (or in none): only the lists that changed are returned. */
export function moveToList(lists, taskId, listId) {
  const out = [];
  for (const l of lists) {
    const ids = l.taskIDs || [];
    const has = ids.includes(taskId), want = l.id === listId;
    if (has && !want) out.push({ ...l, taskIDs: ids.filter(x => x !== taskId) });
    else if (!has && want) out.push({ ...l, taskIDs: [...ids, taskId] });
  }
  return out;
}

// ---------- blocked and allowed websites (the Mac app does the blocking; same rules as SiteRules.swift) ----------
/** "https://www.YouTube.com/watch?v=1" → "youtube.com"; '' if it isn't a domain. */
export function siteDomain(raw) {
  let d = String(raw || '').trim().toLowerCase();
  try { d = new URL(d.includes('://') ? d : `https://${d}`).hostname; } catch { return ''; }
  d = d.replace(/^www\./, '');
  return d.includes('.') ? d : '';
}
const siteCovers = (site, host) => host === site || host.endsWith('.' + site);
/** The blocked site `host` falls under, unless an allowed site lets it through ('' if it isn't blocked). */
export function siteBlocked(host, blocked = [], allowed = []) {
  const h = String(host).toLowerCase(), clean = l => l.map(x => String(x).trim().toLowerCase()).filter(Boolean);
  const site = clean(blocked).find(s => siteCovers(s, h));
  return site && !clean(allowed).some(a => siteCovers(a, h)) ? site : '';
}

// ---------- settings (the synced subset; device-only settings live in localStorage) ----------
export const DEFAULT_SETTINGS = {
  nudgeEnabled: true, nudgeIntervalMinutes: 30, nudgeChannels: ['notification', 'banner'], nudgeOnlyWhenIncomplete: true,
  checkInOnLaunch: true, checkInOnWake: true, checkInOnUnlock: true, checkInOnlyWhenIncomplete: false,
  checkInChannels: ['checkIn', 'sound'],
  defaultChannels: ['notification', 'banner'], untimedReminderMinutes: 540, bannerAutoDismissSeconds: 0,
  // New tasks stay on the list until they're done (see isDayTask).
  defaultUntilDone: true,
  minReflectionWords: 20, showGoogleEvents: true, googleEventReminderMinutes: 0,
  autoImportCalendars: true, importDaysAhead: 14,
  availability: { weekdays: [2, 3, 4, 5, 6], startMinutes: 540, endMinutes: 1020, bufferMinutes: 10 },
  hiddenCalendars: [],
  // Habits tracker: the Atomic Habits scorecard (what you already do, rated good / bad / neutral).
  habitScorecard: [],
  // Focus & screen time: apps you count as distracting (names as the Mac shows them) and daily limits (0 = off).
  distractingApps: [],
  // Websites the Mac app blocks while a strict task is overdue (and during focus/study sessions if blockDuringFocus).
  blockedSites: [],
  // Always open, even inside a blocked site: block youtube.com and allow music.youtube.com (siteBlocked).
  allowedSites: [],
  blockDuringFocus: false,
  screenLimitMinutes: 0,
  distractingLimitMinutes: 0,
  focusMinutes: 25,
  // Today's ring: true = shows what's left (starts full, empties as you go); false = what's done (fills up).
  ringShowsLeft: true,
  // The length buttons on the Focus screen (minutes); add your own, remove any.
  focusLengths: [10, 15, 25, 45, 60],
  // The focus game (game.js): long-term goals [{id, title}], the one sessions are for now, and drives that are hidden.
  focusGoals: [],
  focusGoal: '',
  focusDrivesOff: [],
  // Music kept for focus sessions: YouTube links [{id, title, url}].
  focusMusic: [],
  // Time management: what takes your time [{id, name, minutes, per: 'day' | 'week' | 'month'}] (see timeSummary).
  timeTakers: [],
  // Pressure (see PRESSURE_MODES): the mode picked in onboarding or Settings, '' until one has been picked (which is
  // what shows the onboarding), 'custom' after skipping it. New tasks keep after you as defaultNag says.
  pressureMode: '',
  defaultNag: 'normal',
  defaultNagEvery: 10,
  // Project subtasks join today's list (and its progress ring) when due within this many days (0 = due today,
  // overdue included). -1 = only ones marked urgent. Urgent ones are always on.
  projectTodayDays: 0,
  syncGoogleTasks: true,
  // Task presets: saved combinations of conditions to start new tasks from. Dates are stored relative to the
  // start day (spanDays: repeat end / long-term end, dueDays: due date). Same shape as TaskPreset on the Mac.
  taskPresets: [
    { id: 'B0B0B0B0-0000-4000-8000-000000000001', name: 'Homework', kind: 'task', title: '', notes: '', durationMinutes: 60,
      recurrence: { frequency: 'none', interval: 1, weekdays: [], end: { never: {} } }, reminderOffsets: [0], channels: ['notification', 'banner'],
      color: 'orange', busy: false, mode: 'untilDone', dueDays: 2 },
    { id: 'B0B0B0B0-0000-4000-8000-000000000002', name: 'Daily habit', kind: 'task', title: '', notes: '', durationMinutes: 30,
      recurrence: { frequency: 'daily', interval: 1, weekdays: [], end: { never: {} } }, reminderOffsets: [0], channels: ['notification', 'banner'],
      color: 'green', busy: false },
    { id: 'B0B0B0B0-0000-4000-8000-000000000003', name: 'Weekly chore (until done)', kind: 'task', title: '', notes: '', durationMinutes: 30,
      recurrence: { frequency: 'weekly', interval: 1, weekdays: [], end: { never: {} } }, reminderOffsets: [0], channels: ['notification', 'banner'],
      color: 'teal', busy: false, mode: 'untilDone' },
    { id: 'B0B0B0B0-0000-4000-8000-000000000004', name: 'Meeting', kind: 'event', title: '', notes: '', timeMinutes: 600, durationMinutes: 30,
      recurrence: { frequency: 'none', interval: 1, weekdays: [], end: { never: {} } }, reminderOffsets: [10], channels: ['notification', 'banner'],
      color: 'purple', busy: true },
  ],
};

export const CHANNELS = [
  ['notification', 'Notification', 'Browser / system notification'],
  ['banner', 'On-screen banner', 'An Ostinary banner that stays until dismissed'],
  ['sound', 'Sound', 'Play a chime'],
  ['checkIn', 'Checklist window', 'Pop open the daily checklist'],
];

export const COLORS = {
  blue: '#0a84ff', teal: '#30b0c7', green: '#30d158', yellow: '#ffd60a', orange: '#ff9f0a',
  red: '#ff453a', pink: '#ff375f', purple: '#bf5af2', gray: '#8e8e93',
};

// ---------- focus sessions (time pressure) ----------
/** Points for a focus session: 10 per task finished in time, multiplied by how focused you stayed
 *  (time not spent away or in distracting apps), plus 20 for clearing everything you picked. */
export const FOCUS_MAX_MINUTES = 480;
export const clampFocus = m => Math.min(FOCUS_MAX_MINUTES, Math.max(1, Math.round(Number(m) || 25)));
/** A saved length list: valid, no repeats, shortest first, at most 8. */
export const focusLengths = list => [...new Set((Array.isArray(list) ? list : DEFAULT_SETTINGS.focusLengths).filter(m => Number(m) > 0).map(clampFocus))].sort((a, b) => a - b).slice(0, 8);
/** "25 min", "1h 30m", "2h". */
export const fmtFocusLength = m => m < 60 ? `${m} min` : m % 60 ? `${Math.floor(m / 60)}h ${m % 60}m` : `${m / 60}h`;
/** How much a paused second lowers the focus score, next to a second away or in a distracting app. */
export const PAUSE_WEIGHT = 0.5;
/** The focus score: the share of the session not lost. `elapsed` leaves pauses out; `lost` is time away; `paused` is every
 *  finished pause, the automatic ones too (all in the same unit). Same as Focus.percent on the Mac. */
export function focusScore({ elapsed, lost = 0, paused = 0 }) {
  const e = Math.max(1, elapsed);
  return Math.round(100 * (e - Math.min(e, Math.max(0, lost))) / (e + Math.max(0, paused) * PAUSE_WEIGHT));
}
export function focusMultiplier(percent) { return percent >= 90 ? 1.5 : percent >= 75 ? 1.25 : 1; }
/** `finished`/`picked`: the list (not bonus tasks); `bonus`: bonus tasks finished, 15 points each before the multiplier.
 *  `items`: how many different ones those are (a task done several times gives 10 points each time, but is one of the list). */
export function focusPoints({ finished, picked, focusPercent, bonus = 0, items = finished }) {
  return Math.round((finished * 10 + bonus * BONUS_POINTS) * focusMultiplier(focusPercent ?? 100) + (picked && items >= picked ? 20 : 0));
}
// Points for finishing something arrive when it's checked off (with its reflection), not when it's ticked in the
// session: until then it waits in the session's `pendingIds`. "I didn't finish it" and "didn't do it" take it out
// for good; unchecking puts it back to waiting. Same as FocusSession.move on the Mac and iPhone.
/** What a session's finished things (and its challenge) are worth. Time points are separate. */
/** Different things in a list of finished ids ("task|round#3" is one of "task|round"'s times). */
const baseId = id => id.split('#')[0];
/** How many of a session's finished things are finished for good: a task done several times isn't while some are left. */
export function finishedItems(s, isBonusId = () => false) {
  const items = new Set((s.finishedIds || []).filter(id => !isBonusId(id)).map(baseId)), open = new Set(s.partialIds || []);
  return [...items].filter(x => !open.has(x)).length;
}
export function finishScore(s, isBonusId = () => false) {
  const list = (s.finishedIds || []).filter(id => !isBonusId(id)), done = list.length;
  const bonus = (s.bonusIds || []).length + (s.finishedIds || []).length - done;
  const picked = s.mode === 'work' && s.occurrenceID && isBonusId(s.occurrenceID) ? 0 : s.picked || 0;
  return focusPoints({ finished: done, picked, focusPercent: s.focusPercent, bonus, items: finishedItems(s, isBonusId) }) + challengePoints(s);
}
/** The session with one thing moved: to 'finished' (checked off, under `as` if its key changed; several ids for a task
 *  done several times, with `partial` while some of them are left), 'pending' (under `as`) or 'dropped'. */
export function focusMove(s, id, to, { as = id, title = '', isBonusId = () => false, partial = false } = {}) {
  const names = [].concat(as);
  const without = (list, x) => { const a = [...(list || [])], i = a.indexOf(x); if (i >= 0) a.splice(i, 1); return a; };
  const n = { ...s, pendingIds: without(s.pendingIds, id), finishedIds: [...(s.finishedIds || [])], finishedTitles: [...(s.finishedTitles || [])],
    bonusIds: [...(s.bonusIds || [])], bonusTitles: [...(s.bonusTitles || [])] };
  const bonus = isBonusId(id), main = s.mode === 'work' && s.occurrenceID === id;
  if (n.finishedIds.includes(id)) { n.finishedIds = without(n.finishedIds, id); n.finishedTitles = without(n.finishedTitles, title); }
  if (n.bonusIds.includes(id)) { n.bonusIds = without(n.bonusIds, id); n.bonusTitles = without(n.bonusTitles, title); }
  const open = new Set(n.partialIds || []);
  if (to === 'finished') {
    for (const x of names) {
      if (main || !bonus) { n.finishedIds.push(x); if (title) n.finishedTitles.push(title); }
      else { n.bonusIds.push(x); if (title) n.bonusTitles.push(title); }
      if (partial) open.add(baseId(x)); else open.delete(baseId(x));
    }
  } else if (to === 'pending' && !n.pendingIds.includes(names[0])) n.pendingIds.push(names[0]);
  // One of a task's several times taken back: the rest of them still count.
  if (to !== 'finished' && !bonus && id.includes('#')) { if (n.finishedIds.some(x => baseId(x) === baseId(id))) open.add(baseId(id)); else open.delete(baseId(id)); }
  if (main && to !== 'dropped' && names.length === 1) n.occurrenceID = names[0];
  if (open.size) n.partialIds = [...open]; else delete n.partialIds;
  n.finished = finishedItems(n);
  if (n.bonusIds.length) n.bonus = n.bonusIds.length; else { delete n.bonus; delete n.bonusIds; delete n.bonusTitles; }
  if (!n.pendingIds.length) delete n.pendingIds;
  n.points = Math.max(0, (s.points || 0) + finishScore(n, isBonusId) - finishScore(s, isBonusId));
  return n;
}

// Quick focus: a session with no tasks in it, for work away from the keyboard. Only its time is scored, like study
// sessions. Same as FocusMedium on the Mac.
export const MEDIUMS = {
  paper: { title: 'On paper', detail: 'For writing or reading on paper. The clock stays on the screen. Being idle does not pause the session, and time in other tabs or apps is counted as away.' },
  offscreen: { title: 'Off screen', detail: 'For anything away from the screen. The page goes black. Using the computer is counted as away, except for the first 10 seconds each time.' },
};
/** "Essay outline (on paper)", or "On paper". */
export const quickTitle = s => { const m = MEDIUMS[s.medium]?.title ?? 'Quick focus'; return s.title ? `${s.title} (${m.toLowerCase()})` : m; };
/** Work and quick sessions score the time spent; sprints score what they finish. */
export const scoresTime = s => s.mode === 'work' || s.mode === 'quick';
/** Where a task is done, for focus sessions on it: null (at the computer), 'paper' (partly away from it: the
 *  computer can still be used) or 'offscreen' (using the computer counts as away). Older tasks only have offComputer. */
export const placeOf = t => (t?.place === 'paper' || t?.place === 'offscreen' ? t.place : t?.offComputer ? 'paper' : null);
export const PLACES = [
  [null, 'At the computer', 'A focus session on it pauses after 5 minutes without input, or when the computer sleeps, and resumes when you come back.'],
  ['paper', 'Partly away from it', 'For work on paper or in a book, with the computer now and then. A focus session on it keeps running while you are away from the keyboard or the computer sleeps, and using the computer, other tabs included, is not counted as away.'],
  ['offscreen', 'Off screen', 'For work away from the screen. A focus session on it turns the display off on the Mac (the page goes black on the web). Using the computer is counted as away, except for the first 10 seconds each time.'],
];

// Challenges (optional): a rule picked before a session starts, worth extra points if it's kept. Work-only ones need
// a single task. Same list as FocusChallenge on the Mac.
export const CHALLENGES = [
  { id: 'nopause', title: 'No pauses', points: 15, detail: 'Work for at least 25 minutes without pausing.' },
  { id: 'clean', title: 'Clean run', points: 20, detail: 'Work for at least 25 minutes with less than 1 minute away or in distracting apps.' },
  { id: 'long', title: 'Long haul', points: 25, detail: 'Work for at least 60 minutes and stay 90% focused.' },
  { id: 'hard', title: 'Hard one first', points: 15, work: true, detail: 'Work for at least 25 minutes on a task that is priority 1 or 2 or rated Hard.' },
  { id: 'estimate', title: 'Estimate', points: 20, work: true, detail: 'Guess how long the task takes. Finish it within 15% of the guess.' },
];
export const challengeOf = s => CHALLENGES.find(c => c.id === s?.challenge) ?? null;
export function challengeMet(s) {
  const m = s.actualMinutes || 0, lost = (s.awaySeconds || 0) + (s.distractingSeconds || 0);
  switch (s.challenge) {
    case 'nopause': return m >= 25 && !(s.pauses || []).length;
    case 'clean': return m >= 25 && lost < 60;
    case 'long': return m >= 60 && (s.focusPercent ?? 0) >= 90;
    case 'hard': return m >= 25 && Boolean(s.hard);
    case 'estimate': return s.mode === 'work' && (s.finishedIds || []).length > 0 && s.guess > 0 && Math.abs(m - s.guess) <= Math.max(2, Math.round(s.guess * 0.15));
    default: return false;
  }
}
export const challengePoints = s => (challengeMet(s) ? challengeOf(s).points : 0);

/** Levels: 2 at 100 points, 3 at 300, 4 at 600… (each level needs 100 more than the last). */
export const levelStart = level => 50 * (level - 1) * level;
export function focusLevel(points) {
  let level = 1;
  while (levelStart(level + 1) <= points) level++;
  return { level, into: points - levelStart(level), span: levelStart(level + 1) - levelStart(level) };
}
/** Days in a row (ending today or yesterday) with at least one focus session. */
export function focusStreak(sessions) {
  const days = new Set(sessions.map(s => dateKey(s.startedAt)));
  let d = startOfDay(new Date());
  if (!days.has(dateKey(d))) d = addDays(d, -1);
  let n = 0;
  while (days.has(dateKey(d))) { n++; d = addDays(d, -1); }
  return n;
}
export const fmtDuration = sec => { const m = Math.round(sec / 60), h = Math.floor(m / 60); return h ? `${h}h ${m % 60}m` : `${m}m`; };

// ---------- Habit steps ----------
// A habit can have steps (subtasks): a small checklist that starts fresh each time it comes around.
// task.steps = [{ id, title }], task.stepsDone = { occurrenceKey: [stepId…] }. Same as HabitStep on the Mac.
export const habitSteps = t => t.steps || [];
/** Steps ticked for one occurrence (all of them once the habit itself is checked off). */
export function stepsDoneFor(t, occ) {
  const ids = habitSteps(t).map(s => s.id);
  if (occ.done) return new Set(ids);
  const on = new Set(t.stepsDone?.[occ.key] || []);
  return new Set(ids.filter(id => on.has(id)));
}
/** Returns a copy of the task with one step ticked (or unticked) for `key`; days older than 60 are dropped. */
export function toggleStep(t, stepId, key, today = new Date()) {
  const map = { ...(t.stepsDone || {}) }, set = new Set(map[key] || []);
  if (set.has(stepId)) set.delete(stepId); else set.add(stepId);
  if (set.size) map[key] = habitSteps(t).map(s => s.id).filter(id => set.has(id)); else delete map[key];
  const cutoff = dateKey(addDays(today, -60));
  for (const k of Object.keys(map)) if (k < cutoff) delete map[k];
  const next = { ...t };
  if (Object.keys(map).length) next.stepsDone = map; else delete next.stepsDone;
  return next;
}

// ---------- Projects ----------
// A goal broken into subtasks, which can have their own subtasks, to any depth. Every level can have a start
// date and a deadline ("yyyy-MM-dd"). A subtask with subtasks is done when all of them are; progress counts the
// smallest pieces (leaves). Same shape and rules as Project / ProjectItem on the Mac.

export const newProject = (o = {}) => ({ id: uuid(), title: '', notes: '', color: 'purple', items: [], createdAt: iso(new Date()), ...o });
export const newProjectItem = (o = {}) => ({ id: uuid(), title: '', notes: '', items: [], ...o });

export const itemDone = i => (i.items?.length ? i.items.every(itemDone) : Boolean(i.doneAt));
export function itemProgress(i) {
  if (!i.items?.length) return { done: i.doneAt ? 1 : 0, total: 1 };
  return i.items.reduce((a, c) => { const p = itemProgress(c); return { done: a.done + p.done, total: a.total + p.total }; }, { done: 0, total: 0 });
}
export const projectProgress = p => (p.items || []).reduce((a, c) => { const x = itemProgress(c); return { done: a.done + x.done, total: a.total + x.total }; }, { done: 0, total: 0 });
export const projectDone = p => Boolean(p.items?.length) && p.items.every(itemDone);
export const projectStartKey = p => p.start || dateKey(new Date(p.createdAt || Date.now()));

/** Marks an item and everything under it done (or not). Mutates. */
export function setItemDone(i, done, now = iso(new Date())) {
  if (done) i.doneAt = i.doneAt || now; else delete i.doneAt;
  for (const c of i.items || []) setItemDone(c, done, now);
}
/** A parent follows its children: done once all are done. Mutates. */
export function settleItem(i) {
  for (const c of i.items || []) settleItem(c);
  if (i.items?.length) {
    if (i.items.every(itemDone)) i.doneAt = i.doneAt || i.items.map(c => c.doneAt).filter(Boolean).sort().pop();
    else delete i.doneAt;
  }
}
const settleAll = p => { for (const i of p.items) settleItem(i); return p; };

/** Finds an item anywhere in the tree: { item, list (its siblings), index, parent }. */
export function findItem(p, id) {
  const walk = (list, parent) => {
    for (let k = 0; k < list.length; k++) {
      if (list[k].id === id) return { item: list[k], list, index: k, parent };
      const r = walk(list[k].items || [], list[k]);
      if (r) return r;
    }
    return null;
  };
  return walk(p.items, null);
}
export function updateItem(p, id, fn) { const f = findItem(p, id); if (f) fn(f.item); return settleAll(p); }
export function insertItem(p, item, parentId = null, afterId = null) {
  const list = parentId ? findItem(p, parentId)?.item.items : p.items;
  if (!list) return p;
  const k = afterId ? list.findIndex(x => x.id === afterId) : -1;
  if (k >= 0) list.splice(k + 1, 0, item); else list.push(item);
  return settleAll(p);
}
export function removeItem(p, id) { const f = findItem(p, id); if (f) f.list.splice(f.index, 1); settleAll(p); return f?.item; }
export function moveItem(p, id, delta) {
  const f = findItem(p, id), j = f ? f.index + delta : -1;
  if (f && j >= 0 && j < f.list.length) [f.list[f.index], f.list[j]] = [f.list[j], f.list[f.index]];
  return p;
}
/** Makes an item a subtask of the sibling above it. */
export function indentItem(p, id) {
  const f = findItem(p, id);
  if (!f || f.index === 0) return p;
  const above = f.list[f.index - 1];
  f.list.splice(f.index, 1);
  (above.items ||= []).push(f.item);
  return settleAll(p);
}
/** Moves an item out one level, just after its old parent. */
export function outdentItem(p, id) {
  const f = findItem(p, id);
  if (!f?.parent) return p;
  const pf = findItem(p, f.parent.id);
  f.list.splice(f.index, 1);
  pf.list.splice(pf.index + 1, 0, f.item);
  return settleAll(p);
}

/**
 * The tree flattened in order. Each row carries the dates that apply to it: its own, or the nearest parent's
 * (then the project's). `limit` is the deadline it sits under; `conflict` means its own deadline is later.
 */
export function projectRows(p, collapsed = new Set()) {
  const out = [];
  const walk = (list, depth, parentId, start, due) => {
    for (const i of list) {
      const s = i.start || start, d = i.due || due;
      out.push({ item: i, depth, parentId, start: s, due: d, limit: due, conflict: Boolean(i.due && due && i.due > due) });
      if (!collapsed.has(i.id)) walk(i.items || [], depth + 1, i.id, s, d);
    }
  };
  walk(p.items || [], 0, null, projectStartKey(p), p.due || null);
  return out;
}

/** 'done' | 'overdue' | 'today' | 'soon' (within 3 days) | 'later' | 'none'. */
export function deadlineStatus(due, done, today = dateKey(new Date())) {
  if (done) return 'done';
  if (!due) return 'none';
  if (due < today) return 'overdue';
  if (due === today) return 'today';
  return due <= dateKey(addDays(parseKey(today), 3)) ? 'soon' : 'later';
}

/** The project's own deadline and every unfinished subtask's own deadline up to `days` ahead (and any overdue). */
export function projectDeadlines(p, days = 7, today = new Date()) {
  if (p.archived) return [];
  const limit = dateKey(addDays(startOfDay(today), days)), out = [];
  if (p.due && !projectDone(p) && p.due <= limit) out.push({ project: p, item: null, path: [], due: p.due, title: p.title });
  const titles = new Map(), parents = new Map();
  for (const r of projectRows(p)) {
    titles.set(r.item.id, r.item.title);
    if (r.parentId) parents.set(r.item.id, r.parentId);
    if (!r.item.due || itemDone(r.item) || r.item.due > limit) continue;
    const path = [];
    for (let q = r.parentId; q; q = parents.get(q)) path.unshift(titles.get(q) || '');
    out.push({ project: p, item: r.item, path, due: r.item.due, title: r.item.title });
  }
  return out;
}

/**
 * Subtasks for today's list, counted in today's progress ring: urgent ones, and ones whose own deadline is within
 * `window` days (overdue too). Ones finished today stay on so the ring fills up. `upcoming`: the rest due within
 * 7 days, plus the project's own deadline, shown apart and not counted. Same as Project.todayItems on the Mac.
 */
export function projectTodayItems(p, window = 0, today = new Date()) {
  if (p.archived) return { today: [], upcoming: [] };
  const t = startOfDay(today), limit = window >= 0 ? dateKey(addDays(t, window)) : '', week = dateKey(addDays(t, 7));
  const on = [], later = [], titles = new Map(), parents = new Map();
  for (const r of projectRows(p)) {
    titles.set(r.item.id, r.item.title);
    if (r.parentId) parents.set(r.item.id, r.parentId);
    const i = r.item, done = itemDone(i), doneToday = Boolean(i.doneAt) && sameDay(new Date(i.doneAt), t);
    const inWindow = window >= 0 && i.due && i.due <= limit;
    const entry = () => {
      const path = [];
      for (let q = r.parentId; q; q = parents.get(q)) path.unshift(titles.get(q) || '');
      return { project: p, item: i, path, due: i.due || null, title: i.title };
    };
    if (i.urgent || inWindow) { if (!done || doneToday) on.push(entry()); }
    else if (!done && i.due && i.due <= week) later.push(entry());
  }
  if (p.due && !projectDone(p) && p.due <= week) later.push({ project: p, item: null, path: [], due: p.due, title: p.title });
  return { today: on, upcoming: later };
}
export function deadlineOrder(a, b) {
  const ad = Boolean(a.item && itemDone(a.item)), bd = Boolean(b.item && itemDone(b.item));
  if (ad !== bd) return ad ? 1 : -1;
  return (a.due || '0000').localeCompare(b.due || '0000') || (a.title || '').localeCompare(b.title || '');
}

/**
 * Deletes a repeating item's occurrence: 'one' (its day is skipped; for an until-done task, the whole round),
 * 'fromHere' (the repeat ends the day before; past check-offs stay) or 'all'. Returns the changed task, or null
 * when the whole task should go. Same as Store.delete(_:scope:) on the Mac.
 */
export function deleteOccurrence(task, day, scope) {
  if (scope === 'all' || task.recurrence.frequency === 'none') return null;
  const d = (isUntilDone(task) ? repStartOn(task, heldOver(task, day)?.rep ?? day) : null) ?? startOfDay(day);
  const t = structuredClone(task);
  if (scope === 'one') { t.skipped = [...new Set([...(t.skipped || []), dateKey(d)])]; return t; }
  if (d <= startOfDay(new Date(task.startDate))) return null;
  t.recurrence = { ...t.recurrence, end: { onDate: { _0: iso(addDays(d, -1)) } } };
  return t;
}

/** "today", "tomorrow", "in 5 days", "2 days late". */
export function dueRelative(key, today = new Date()) {
  const n = Math.round((parseKey(key) - startOfDay(today)) / 86_400_000);
  return n === 0 ? 'today' : n === 1 ? 'tomorrow' : n === -1 ? '1 day late' : n < 0 ? `${-n} days late` : `in ${n} days`;
}
/** "Nov 20", or "Nov 20, 2027" outside this year. */
export function shortDay(key) {
  const d = parseKey(key);
  return d.toLocaleDateString(undefined, d.getFullYear() === new Date().getFullYear() ? { month: 'short', day: 'numeric' } : { month: 'short', day: 'numeric', year: 'numeric' });
}

/**
 * Tidy tree layout for the project map: leaves get their own row, a parent sits level with the middle of its
 * children. Returns nodes { id, item (null for the root), depth, y } and edges [fromId, toId]. Same as the Mac.
 */
export function projectMapLayout(p, collapsed = new Set()) {
  const nodes = [], edges = [];
  let next = 0;
  const place = (item, depth) => {
    const kids = item.items && !collapsed.has(item.id) ? item.items : [];
    if (!kids.length) { const n = { id: item.id, item, depth, y: next++ }; nodes.push(n); return n; }
    const ys = kids.map(k => { const c = place(k, depth + 1); edges.push([item.id, c.id]); return c.y; });
    const n = { id: item.id, item, depth, y: (ys[0] + ys[ys.length - 1]) / 2 };
    nodes.push(n);
    return n;
  };
  const root = place({ id: 'root', items: p.items || [] }, 0);
  root.item = null;
  return { nodes, edges, rows: Math.max(1, next), depth: Math.max(0, ...nodes.map(n => n.depth)) };
}

// ---------- Study ----------
// Three ways to run a session (timed rounds, a class-period cycle, or away from the computer), plus courses,
// flashcards and notes. Same shapes and rules as Sources/Model/Study.swift. Courses, logs and notes sync
// (kinds 'course', 'study', 'note'); a running session stays in this browser.

export const STUDY_MODES = {
  timed: { title: 'Timed', icon: 'timer', blurb: 'Study and break periods on a clock, for as many rounds as you choose.' },
  dynamic: { title: 'Intervals', icon: 'study', blurb: 'Run a preset of intervals, such as the class period, 25 minutes on and 5 off, or your own. Every length can be changed.' },
  offline: { title: 'No computer', icon: 'book', blurb: 'Put the computer away and study on paper. Ostinary keeps the time and records it if you use the computer during the session.' },
};
export const PHASES = ['reading', 'learning', 'understanding', 'testing'];
export const PHASE_INFO = {
  reading: { title: 'Reading', blurb: 'You have read the chapter but do not understand it yet.', rules: { homework: 'open', quiz: 'open' } },
  learning: { title: 'Learning', blurb: 'You are beginning to understand the chapter.', rules: { homework: 'open', quiz: 'closed' } },
  understanding: { title: 'Understanding', blurb: 'You understand the chapter, and the goal now is to remember it.', rules: { homework: 'open', quiz: 'closed' } },
  testing: { title: 'Testing', blurb: 'Test yourself in the same way the real test will.', rules: { homework: 'textbook', quiz: 'closed' } },
};
export const NOTE_RULES = { open: 'Open note', textbook: 'Textbook only', closed: 'Closed note' };
export const PERIOD_KINDS = {
  lecture: { title: 'Lecture', minutes: 30, blurb: 'Go through the whole chapter once. Read slowly enough to take in most of it, and leave the rest for later. Memorizing comes afterwards.' },
  questions: { title: 'Any questions?', minutes: 10, blurb: 'Work out what you did not understand. Ask AI or a partner, or look it up.' },
  homework: { title: 'Homework', minutes: 30, blurb: 'Solve as many problems as you can, checking answers with AI or the back of the textbook.' },
  officeHours: { title: 'Office hours', minutes: 15, blurb: 'Ask about the problems you got stuck on, whether to a friend studying the same thing, AI or a teacher.' },
  quiz: { title: 'Quiz', minutes: 15, blurb: 'Answer from memory. Write down what you got wrong, because the next session starts there.' },
  custom: { title: 'Your own period', minutes: 15, blurb: '' },
  study: { title: 'Study', minutes: 25, blurb: '' },
  breakTime: { title: 'Break', minutes: 5, blurb: 'Stand up, stretch, drink some water and look away from the screen.' },
};
export const STARTABLE_MODES = ['dynamic', 'offline'];
/** Built-in presets to start from. Same as Course.Template on the Mac. */
export const TEMPLATES = { classPeriod: 'Class period', pomodoro: '25 on / 5 off × 4', long: '50 on / 10 off × 3', deep: '90 on / 15 off × 2', blank: 'Blank' };
export function templateCourse(t) {
  const onOff = (on, off, n) => newCourse({ title: `${on} / ${off}`, color: 'teal', periods: [newPeriod('study', { minutes: on }), newPeriod('breakTime', { minutes: off })], repeats: n, autoAdvance: true, showPhase: false });
  if (t === 'pomodoro') return onOff(25, 5, 4);
  if (t === 'long') return onOff(50, 10, 3);
  if (t === 'deep') return onOff(90, 15, 2);
  if (t === 'blank') return newCourse({ title: 'New preset', periods: [newPeriod('study')], showPhase: false, autoAdvance: true });
  return newCourse({ title: 'Class period', color: 'purple' });
}
export const nextPhase = p => PHASES[PHASES.indexOf(p) + 1] || null;
export const newPeriod = (kind, o = {}) => ({ id: uuid(), kind, title: PERIOD_KINDS[kind].title, minutes: PERIOD_KINDS[kind].minutes, enabled: true, tasks: [], blurb: PERIOD_KINDS[kind].blurb, ...o });
export const classPeriod = () => ['lecture', 'questions', 'homework', 'officeHours', 'quiz'].map(k => newPeriod(k));
export const newCourse = (o = {}) => ({ id: uuid(), title: 'New preset', color: 'blue', chapter: '', phase: 'reading', taskBased: false, periods: classPeriod(), rules: {},
  mistakes: [], cards: [], repeats: 1, autoAdvance: false, showPhase: true, createdAt: iso(new Date()), ...o });
export const courseRules = (c, phase) => (c?.rules || {})[phase] || PHASE_INFO[phase].rules;
/** Which note rule applies in a period (lecture and questions are always open). */
export const periodRule = (kind, rules) => (kind === 'homework' || kind === 'officeHours' ? rules.homework : kind === 'quiz' ? rules.quiz : null);
export const openMistakes = c => (c.mistakes || []).filter(m => !m.resolvedAt);
export const activePeriods = c => (c.periods || []).filter(p => p.enabled !== false);
export const cardDue = (card, today = new Date()) => card.due <= dateKey(today);
export const dueCards = (c, today = new Date()) => (c.cards || []).filter(k => cardDue(k, today));
export const newCard = (front, back) => ({ id: uuid(), front, back, due: dateKey(new Date()), intervalDays: 0, ease: 2.5, reps: 0, createdAt: iso(new Date()) });

/** After a review. Again: back in the pile today. Hard / Good / Easy: further out each time. Same as Flashcard.review. */
export function reviewCard(card, grade, today = new Date()) {
  const c = { ...card };
  const i = c.intervalDays || 0, e = c.ease || 2.5;
  if (grade === 'again') { c.intervalDays = 0; c.ease = Math.max(1.3, e - 0.2); c.reps = 0; }
  else if (grade === 'hard') { c.intervalDays = Math.max(1, Math.round(i * 1.2)); c.ease = Math.max(1.3, e - 0.15); c.reps = (c.reps || 0) + 1; }
  else if (grade === 'good') { c.intervalDays = i === 0 ? 1 : i === 1 ? 3 : Math.round(i * e); c.reps = (c.reps || 0) + 1; }
  else { c.intervalDays = Math.max(4, Math.round(Math.max(1, i) * e * 1.3)); c.ease = e + 0.15; c.reps = (c.reps || 0) + 1; }
  c.due = dateKey(addDays(startOfDay(today), c.intervalDays));
  return c;
}

/** A running session (kept in this browser). Times are milliseconds. */
export function newRun(mode, course, title) {
  const now = Date.now();
  return {
    mode, courseId: course?.id ?? null, title: title || course?.title || STUDY_MODES[mode].title, startedAt: now, pausedAt: null, pausedMs: 0,
    studyMinutes: 25, breakMinutes: 5, rounds: 4,
    taskBased: Boolean(course?.taskBased), periods: structuredClone(course && activePeriods(course).length ? activePeriods(course) : classPeriod()),
    index: 0, periodStart: 0, checked: [], phase: course?.phase || 'reading', cycle: 1, wrapUp: false,
    repeats: course?.repeats || 1, autoAdvance: Boolean(course?.autoAdvance), showPhase: course ? course.showPhase !== false : true,
    plannedMinutes: 60, screenMs: 0, mistakes: [],
  };
}
export const runElapsed = (r, now = Date.now()) => Math.max(0, (r.pausedAt ?? now) - r.startedAt - r.pausedMs);
export function togglePause(r, now = Date.now()) {
  if (r.pausedAt) { r.pausedMs += now - r.pausedAt; r.pausedAt = null; } else r.pausedAt = now;
}
export function timedState(r, now = Date.now()) {
  const s = Math.max(1, r.studyMinutes) * 60_000, b = Math.max(0, r.breakMinutes) * 60_000;
  let t = runElapsed(r, now);
  for (let n = 1; n <= Math.max(1, r.rounds); n++) {
    if (t < s) return { round: n, onBreak: false, msLeft: s - t, finished: false };
    t -= s;
    if (n === r.rounds) break;
    if (t < b) return { round: n, onBreak: true, msLeft: b - t, finished: false };
    t -= b;
  }
  return { round: r.rounds, onBreak: false, msLeft: 0, finished: true };
}
export const runPeriod = r => r.periods[r.index] || null;
export const periodMsLeft = (r, now = Date.now()) => { const p = runPeriod(r); return p ? p.minutes * 60_000 - (runElapsed(r, now) - r.periodStart) : 0; };
export const isChecked = (r, p, i) => r.checked.includes(`${p.id}|${i}`);
export const periodTasksDone = (r, p) => p.tasks.length > 0 && p.tasks.every((_, i) => isChecked(r, p, i));
export function nextPeriod(r, now = Date.now()) {
  if (r.index + 1 < r.periods.length) { r.index++; r.periodStart = runElapsed(r, now); }
  else if (r.cycle < (r.repeats || 1)) repeatCycle(r, r.phase, now);
  else r.wrapUp = true;
}
/** Change the current interval's length (it keeps the time already spent). */
export function setMinutes(r, m) { const p = r.periods[r.index]; if (p) p.minutes = Math.min(480, Math.max(1, Math.round(Number(m) || 1))); }
export function repeatCycle(r, phase, now = Date.now()) {
  Object.assign(r, { phase, index: 0, cycle: r.cycle + 1, checked: [], wrapUp: false, periodStart: runElapsed(r, now) });
}
export const offlineMsLeft = (r, now = Date.now()) => (r.plannedMinutes > 0 ? r.plannedMinutes * 60_000 - runElapsed(r, now) : null);

/** The log saved when a session ends. Same as StudyRun.log() on the Mac. */
export function runLog(r, now = Date.now()) {
  const l = { id: uuid(), mode: r.mode, courseID: r.courseId, title: r.title, startedAt: iso(new Date(r.startedAt)), endedAt: iso(new Date(now)),
    minutes: Math.round(runElapsed(r, now) / 60_000), completed: 0, screenSeconds: 0, note: '' };
  if (r.mode === 'timed') { const st = timedState(r, now); l.completed = st.finished ? r.rounds : st.round - (st.onBreak ? 0 : 1); }
  if (r.mode === 'dynamic') { l.phase = r.phase; l.completed = (r.cycle - 1) * r.periods.length + (r.wrapUp ? r.periods.length : r.index); }
  if (r.mode === 'offline') l.screenSeconds = Math.round(r.screenMs / 1000);
  if (r.mistakes.length) l.note = `Got wrong: ${r.mistakes.join('; ')}`;
  return l;
}
/** 2 points per 5 minutes studied, times the focus multiplier. Same as Focus.studyPoints on the Mac. */
export const studyPoints = (minutes, percent) => Math.round(Math.floor(minutes / 5) * 2 * focusMultiplier(percent));
/** Focus › Work counts time the way study does, on top of the points for what it finished. Same as Focus.workPoints. */
export const workPoints = ({ minutes, focusPercent, finished, picked, bonus = 0 }) =>
  focusPoints({ finished, picked, focusPercent, bonus }) + studyPoints(minutes, focusPercent);

// Leaving the computer during a focus session (same rules as the Mac's FocusEngine): 5 minutes with no input on
// the page while it's in front, or the computer asleep (seen as a gap in the clock: timers don't run then), pauses
// it from when you left. It picks up again when you're back, unless you were gone more than an hour. Not for tasks
// done away from the computer (offComputer).
export const AWAY_MS = 5 * 60_000, AUTO_RESUME_MS = 60 * 60_000, SLEEP_GAP_MS = 3 * 60_000;
/** Whether to pause now, and from when: { at, reason: 'sleep' | 'away' }, or null to keep going. */
export function autoPauseAt({ now, lastTick, lastInput, inFront }) {
  if (lastTick && now - lastTick > SLEEP_GAP_MS) return { at: lastTick, reason: 'sleep' };
  if (inFront && now - lastInput >= AWAY_MS) return { at: lastInput, reason: 'away' };
  return null;
}
export const fmtStudyClock = ms => {
  const s = Math.round(Math.abs(ms) / 1000), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = String(s % 60).padStart(2, '0');
  return `${ms < 0 ? '+' : ''}${h ? `${h}:${String(m).padStart(2, '0')}` : m}:${x}`;
};
export const noteTitle = n => (n.title || '').trim() || (n.body || '').split('\n')[0].trim().slice(0, 60) || 'Untitled';

// ---------- custom reminders (same as CustomReminder.fireTimes / summary in Swift) ----------
export function reminderFireTimes(r, day) {
  if (!r || r.enabled === false) return [];
  const d = startOfDay(day), wd = weekday(d), days = r.weekdays || [];
  const kind = r.kind || 'times';
  if (kind === 'once') return r.at && sameDay(new Date(r.at), d) ? [new Date(r.at)] : [];
  if (days.length && !days.includes(wd)) return [];
  if (kind === 'times') return [...(r.times || [540])].sort((a, b) => a - b).map(m => dayAt(d, m));
  const every = Math.max(5, r.everyMinutes || 60), out = [];
  for (let m = r.fromMinutes ?? 540; m <= (r.toMinutes ?? 1020); m += every) out.push(dayAt(d, m));
  return out;
}
export function reminderSummary(r) {
  const w = new Set(r.weekdays || []);
  const days = !w.size || w.size === 7 ? 'Every day' : [2, 3, 4, 5, 6].every(x => w.has(x)) && w.size === 5 ? 'Weekdays'
    : w.size === 2 && w.has(1) && w.has(7) ? 'Weekends' : [...w].sort().map(x => WEEKDAY_SHORT[x - 1]).join(' ');
  const kind = r.kind || 'times';
  if (kind === 'once') return `Once, ${r.at ? `${fmtDay(new Date(r.at), { weekday: 'short', month: 'short', day: 'numeric' })} at ${fmtTime(r.at)}` : 'no time set'}`;
  if (kind === 'times') return `${days} at ${[...(r.times || [540])].sort((a, b) => a - b).map(fmtTimeMinutes).join(', ')}`;
  const e = r.everyMinutes || 60;
  return `${days}, every ${e % 60 === 0 ? `${e / 60}h` : `${e} min`} from ${fmtTimeMinutes(r.fromMinutes ?? 540)} to ${fmtTimeMinutes(r.toMinutes ?? 1020)}`;
}
export function nextReminderFire(r, now = new Date()) {
  for (let i = 0; i < 15; i++) { const t = reminderFireTimes(r, addDays(startOfDay(now), i)).find(x => x > now); if (t) return t; }
  return null;
}
export const newCustomReminder = (over = {}) => ({ id: uuid(), title: 'New reminder', body: '', kind: 'times', times: [540], weekdays: [],
  everyMinutes: 60, fromMinutes: 540, toMinutes: 1020, at: iso(addMinutes(new Date(), 60)), enabled: true,
  channels: ['notification', 'banner'], createdAt: iso(new Date()), ...over });


// ---------- for things you'd rather put off (same as NagLevel in Swift) ----------
export const NAG_LEVELS = [
  ['normal', 'Normal', 'One reminder at the times you choose.'],
  ['persistent', 'Persistent', 'The reminder comes back every few minutes until the task is checked off.'],
  ['pushy', 'Pushy', 'A window opens in the middle of the screen, again and again.'],
  ['strict', 'Strict', 'A window covers every screen, keeps other apps out of reach and asks for a reason when you put it off, and the Mac app blocks your distracting apps and sites until the task is done.'],
];
export const NAG_EVERY = [3, 5, 10, 15, 20, 30, 60];
/** A new task's nag fields from Settings: none for a silent task, an event, a habit or a bonus task. Same as
 *  PlanTask.applyNagDefault. */
export function nagDefaults(s, t = {}) {
  const level = s?.defaultNag;
  if (!['persistent', 'pushy', 'strict'].includes(level) || t.nag || isEvent(t) || isBonus(t) || isHabit(t)) return {};
  if (t.channels && !t.channels.length) return {};
  return { nag: level, nagEvery: Math.max(1, Number(s.defaultNagEvery) || 10) };
}

// ---------- pressure ----------
// How hard Cadence keeps after you. Onboarding asks four questions about how often you put things off and suggests
// one of four modes; Settings › Pressure changes it later. A mode is a set of ordinary settings, so changing any of
// them afterwards makes it "Custom". Same modes, wording and questions as Pressure.swift.
export const PRESSURE_MODES = [
  { id: 'light', title: 'Light', level: 0,
    who: 'For people who rarely put things off and want Ostinary to stay quiet.',
    does: ['Task reminders come once, as a notification.', 'There is no checklist reminder while you use your computer.',
      'A check-in opens when Ostinary starts, only if something is left.', 'New tasks remind you once and then leave it to you.'],
    preset: { nudgeEnabled: false, nudgeIntervalMinutes: 60, nudgeChannels: ['notification'], nudgeOnlyWhenIncomplete: true,
      checkInOnLaunch: true, checkInOnWake: false, checkInOnUnlock: false, checkInOnlyWhenIncomplete: true, checkInChannels: ['checkIn'],
      defaultChannels: ['notification'], defaultNag: 'normal', defaultNagEvery: 10, blockDuringFocus: false } },
  { id: 'steady', title: 'Steady', level: 1,
    who: 'For people who sometimes put things off. These are Ostinary’s usual settings.',
    does: ['Task reminders come as a notification and an on-screen banner.', 'A checklist reminder comes every 30 minutes while something is left.',
      'A check-in opens when you start, wake or unlock your computer.', 'New tasks remind you once and then leave it to you.'],
    preset: { nudgeEnabled: true, nudgeIntervalMinutes: 30, nudgeChannels: ['notification', 'banner'], nudgeOnlyWhenIncomplete: true,
      checkInOnLaunch: true, checkInOnWake: true, checkInOnUnlock: true, checkInOnlyWhenIncomplete: false, checkInChannels: ['checkIn', 'sound'],
      defaultChannels: ['notification', 'banner'], defaultNag: 'normal', defaultNagEvery: 10, blockDuringFocus: false } },
  { id: 'firm', title: 'Firm', level: 2,
    who: 'For people who often put things off and find reminders easy to ignore.',
    does: ['Task reminders come as a notification, a banner and a sound.', 'A checklist reminder comes every 20 minutes while something is left.',
      'A check-in opens when you start, wake or unlock your computer.', 'New tasks remind you again every 10 minutes until they are checked off (Persistent).'],
    preset: { nudgeEnabled: true, nudgeIntervalMinutes: 20, nudgeChannels: ['notification', 'banner'], nudgeOnlyWhenIncomplete: true,
      checkInOnLaunch: true, checkInOnWake: true, checkInOnUnlock: true, checkInOnlyWhenIncomplete: false, checkInChannels: ['checkIn', 'sound'],
      defaultChannels: ['notification', 'banner', 'sound'], defaultNag: 'persistent', defaultNagEvery: 10, blockDuringFocus: false } },
  { id: 'maximum', title: 'Maximum', level: 3,
    who: 'For people who put off most things and need reminders they can’t brush aside.',
    does: ['Task reminders come as a notification, a banner and a sound.', 'A checklist reminder comes every 15 minutes, with a sound, while something is left.',
      'A check-in opens when you start, wake or unlock your computer.', 'New tasks open a window in the middle of the screen every 5 minutes until they are checked off (Pushy).',
      'On the Mac, your distracting apps and sites are blocked during focus and study sessions.'],
    preset: { nudgeEnabled: true, nudgeIntervalMinutes: 15, nudgeChannels: ['notification', 'banner', 'sound'], nudgeOnlyWhenIncomplete: true,
      checkInOnLaunch: true, checkInOnWake: true, checkInOnUnlock: true, checkInOnlyWhenIncomplete: false, checkInChannels: ['checkIn', 'sound'],
      defaultChannels: ['notification', 'banner', 'sound'], defaultNag: 'pushy', defaultNagEvery: 5, blockDuringFocus: true } },
];
export const pressureMode = id => PRESSURE_MODES.find(m => m.id === id) || null;
/** What a mode decides, leaving out what doesn't matter: how often and how a nudge comes when nudges are off, and how
 *  often a task keeps after you when it doesn't. */
function pressureSignature(s) {
  const set = c => [...new Set(c || [])].sort().join(',');
  const nag = ['persistent', 'pushy', 'strict'].includes(s.defaultNag) ? s.defaultNag : 'normal';
  return [String(!!s.nudgeEnabled), s.nudgeEnabled ? `${s.nudgeIntervalMinutes} ${set(s.nudgeChannels)} ${!!s.nudgeOnlyWhenIncomplete}` : '',
    `${!!s.checkInOnLaunch} ${!!s.checkInOnWake} ${!!s.checkInOnUnlock} ${!!s.checkInOnlyWhenIncomplete} ${set(s.checkInChannels)}`,
    set(s.defaultChannels), nag, nag === 'normal' ? '' : String(s.defaultNagEvery), String(!!s.blockDuringFocus)].join('|');
}
/** The settings with a mode applied (and remembered as picked). Tasks you already have are not changed. */
export const applyPressure = (s, id) => ({ ...s, ...structuredClone(pressureMode(id).preset), pressureMode: id });
/** The mode the settings match now, or null if some of them were changed by hand ("Custom"). */
export const currentPressure = s => PRESSURE_MODES.find(m => pressureSignature(applyPressure(s, m.id)) === pressureSignature(s)) || null;

/** The onboarding questions. Each answer counts 0 to 3 (the first is the least prone to putting things off). */
export const PRESSURE_QUESTIONS = [
  { text: 'When something is due in a week, when do you usually start it?',
    answers: ['Within a day or two', 'A few days before it’s due', 'The day before', 'The night before, or after it’s due'] },
  { text: 'How often do you put off something you planned to do that day?', answers: ['Rarely', 'Sometimes', 'Often', 'Almost every day'] },
  { text: 'When a reminder goes off while you’re busy with something else, what usually happens?',
    answers: ['I do the task soon after', 'I get to it later that day', 'I forget about it until much later', 'I dismiss it and carry on'] },
  { text: 'Once you start scrolling, watching videos or gaming, how hard is it to stop?', answers: ['Easy', 'Usually fine', 'Hard', 'Very hard'] },
];
/** 0–2 Light, 3–5 Steady, 6–8 Firm, 9–12 Maximum. Unanswered questions count as the middle (1.5). */
export function pressureSuggestion(answers = []) {
  const total = PRESSURE_QUESTIONS.reduce((n, _, i) => n + (Number.isInteger(answers[i]) ? answers[i] : 1.5), 0);
  return total < 3 ? 'light' : total < 6 ? 'steady' : total < 9 ? 'firm' : 'maximum';
}
/** An optional task never keeps after you. */
export const nagLevel = t => (!isOptional(t) && ['persistent', 'pushy', 'strict'].includes(t?.nag) ? t.nag : 'normal');
export const nagMinutes = t => Math.max(1, Number(t?.nagEvery) || 10);
/** When a task starts keeping after you: its time on its day, or the untimed reminder time. Overdue ones already have. */
export function nagStart(o, untimedMinutes = 540, now = new Date()) {
  if (o.day < startOfDay(now) && !isUntilDone(o.task)) return o.day;
  const day = isUntilDone(o.task) ? startOfDay(now) : o.day;
  return dayAt(day, o.task.timeMinutes ?? untimedMinutes);
}
