// Focus as a game, after Yu-kai Chou's Octalysis framework: eight core drives, one thing for each. Everything is worked
// out from the focus sessions themselves (nothing else is stored, except goals and which drives are hidden), so every
// device agrees and nothing can be won by anything but sessions. Same rules as Sources/Model/FocusGame.swift.
import { addDays, dateKey, parseKey, startOfDay, startOfWeek, challengeMet, CHALLENGES, focusLevel } from './model.js';

/** Quests, finds and their points start here; sessions before it count for badges, streaks and the piece. */
export const GAME_SINCE = '2026-11-29';

export const DRIVES = [
  { id: 'meaning', title: 'Meaning', sub: 'Epic meaning and calling', thing: 'Goals', text: 'A session can be for a long-term goal. The hours add up toward it.' },
  { id: 'accomplishment', title: 'Accomplishment', sub: 'Development and accomplishment', thing: 'Badges', text: 'Badges are for totals and records in your sessions.' },
  { id: 'creativity', title: 'Creativity', sub: 'Empowerment of creativity and feedback', thing: 'Challenges', text: 'You choose a challenge for a session, and see during it whether it still holds.' },
  { id: 'ownership', title: 'Ownership', sub: 'Ownership and possession', thing: 'Your piece', text: 'Each session writes a note of a piece of music, and the terms you find are kept in a collection.' },
  { id: 'social', title: 'Social', sub: 'Social influence and relatedness', thing: 'Pace', text: 'This week is compared with your last week at the same point, and a summary can be copied to share.' },
  { id: 'scarcity', title: 'Scarcity', sub: 'Scarcity and impatience', thing: 'Daily quests', text: 'Three quests a day, gone at midnight.' },
  { id: 'curiosity', title: 'Curiosity', sub: 'Unpredictability and curiosity', thing: 'Finds', text: 'A focused session of 15 minutes or more may turn up a musical term.' },
  { id: 'avoidance', title: 'Avoidance', sub: 'Loss and avoidance', thing: 'Streak', text: 'Days in a row with a session. Every 7 days earns a rest day, which covers a missed day.' },
];

/** 32-bit FNV-1a of a string: the same on every device, so "random" picks agree everywhere. */
export function hash(str) {
  let h = 0x811c9dc5;
  for (const b of new TextEncoder().encode(str)) { h ^= b; h = Math.imul(h, 0x01000193) >>> 0; }
  return h >>> 0;
}

const dayOf = s => dateKey(new Date(s.startedAt));
const mins = list => list.reduce((n, s) => n + (s.actualMinutes || 0), 0);
const tasksIn = s => (s.finishedIds || []).length;
const byStart = list => [...list].sort((a, b) => new Date(a.startedAt) - new Date(b.startedAt));

// ---------- 6. Scarcity: daily quests ----------
const QUESTS = [
  [{ id: 'm25', title: 'Focus for 25 minutes', points: 10, target: 25, value: mins },
    { id: 'm60', title: 'Focus for 60 minutes', points: 15, target: 60, value: mins },
    { id: 'm120', title: 'Focus for 2 hours', points: 25, target: 120, value: mins }],
  [{ id: 's2', title: 'Do 2 sessions of 15 minutes or more', points: 10, target: 2, value: l => l.filter(s => s.actualMinutes >= 15).length },
    { id: 's3', title: 'Do 3 sessions of 15 minutes or more', points: 15, target: 3, value: l => l.filter(s => s.actualMinutes >= 15).length },
    { id: 't1', title: 'Finish a task in a session', points: 10, target: 1, value: l => l.reduce((n, s) => n + tasksIn(s), 0) },
    { id: 't3', title: 'Finish 3 tasks in sessions', points: 20, target: 3, value: l => l.reduce((n, s) => n + tasksIn(s), 0) }],
  [{ id: 'p90', title: 'Stay 90% focused for 25 minutes', points: 15, target: 1, value: l => l.filter(s => s.actualMinutes >= 25 && s.focusPercent >= 90).length },
    { id: 'am', title: 'Start a session of 15 minutes before noon', points: 10, target: 1, value: l => l.filter(s => s.actualMinutes >= 15 && new Date(s.startedAt).getHours() < 12).length },
    { id: 'np', title: 'Focus for 25 minutes without a pause', points: 10, target: 1, value: l => l.filter(s => s.actualMinutes >= 25 && !(s.pauses || []).length).length },
    { id: 'ch', title: 'Keep a challenge', points: 15, target: 1, value: l => l.filter(challengeMet).length }],
];
export const QUEST_ALL = 15;
/** The three quests of a day ("yyyy-MM-dd"), with how far along that day's sessions are. */
export function questsOn(key, sessions) {
  const list = sessions.filter(s => dayOf(s) === key);
  const quests = QUESTS.map((group, i) => group[hash(`${key}|quest|${i}`) % group.length]).map(q => {
    const value = q.value(list);
    return { id: q.id, title: q.title, points: q.points, target: q.target, value: Math.min(value, q.target), done: value >= q.target };
  });
  const done = quests.filter(q => q.done).length;
  return { key, quests, done, points: key >= GAME_SINCE ? quests.reduce((n, q) => n + (q.done ? q.points : 0), 0) + (done === 3 ? QUEST_ALL : 0) : 0 };
}
export function questPoints(sessions) {
  const days = new Map();
  for (const s of sessions) { const k = dayOf(s); if (k >= GAME_SINCE) days.set(k, [...(days.get(k) || []), s]); }
  return [...days].reduce((n, [k, l]) => n + questsOn(k, l).points, 0);
}

// ---------- 7. Curiosity and 4. Ownership: finds ----------
export const TIERS = { common: { title: 'Common', points: 0 }, uncommon: { title: 'Uncommon', points: 5 }, rare: { title: 'Rare', points: 15 } };
export const CARDS = [
  ['largo', 'Largo', 'common', 'Very slow and broad.'], ['adagio', 'Adagio', 'common', 'Slow and at ease.'], ['andante', 'Andante', 'common', 'At a walking pace.'],
  ['moderato', 'Moderato', 'common', 'At a moderate speed.'], ['allegro', 'Allegro', 'common', 'Fast and bright.'], ['presto', 'Presto', 'common', 'Very fast.'],
  ['legato', 'Legato', 'common', 'Notes joined smoothly.'], ['staccato', 'Staccato', 'common', 'Notes short and separate.'], ['piano', 'Piano', 'common', 'Soft.'],
  ['forte', 'Forte', 'common', 'Loud.'], ['crescendo', 'Crescendo', 'common', 'Gradually louder.'], ['diminuendo', 'Diminuendo', 'common', 'Gradually softer.'],
  ['rubato', 'Rubato', 'uncommon', 'Time taken freely from one note and given to another.'], ['sforzando', 'Sforzando', 'uncommon', 'A sudden strong accent.'],
  ['fermata', 'Fermata', 'uncommon', 'A note held longer than written.'], ['arpeggio', 'Arpeggio', 'uncommon', 'A chord played one note at a time.'],
  ['ostinato', 'Ostinato', 'uncommon', 'A short pattern repeated throughout.'], ['glissando', 'Glissando', 'uncommon', 'A slide from one pitch to another.'],
  ['tremolo', 'Tremolo', 'uncommon', 'A note repeated very quickly.'], ['cantabile', 'Cantabile', 'uncommon', 'In a singing style.'],
  ['cadence', 'Cadence', 'rare', 'The close of a phrase, where the harmony comes to rest.'], ['coda', 'Coda', 'rare', 'The passage that ends a piece.'],
  ['dacapo', 'Da capo', 'rare', 'From the beginning once more.'], ['opus', 'Opus', 'rare', 'A finished work, numbered by its composer.'],
].map(([id, title, tier, text]) => ({ id, title, tier, text }));
/** What a session turned up, or null. Decided by the session's id, so it's the same everywhere and can't be rerolled. */
export function findOf(s) {
  if (dayOf(s) < GAME_SINCE || (s.actualMinutes || 0) < 15 || (s.focusPercent ?? 100) < 75) return null;
  const id = String(s.id).toUpperCase(), roll = hash(`${id}|find`) % 100;
  const tier = roll < 8 ? 'rare' : roll < 30 ? 'uncommon' : roll < 75 ? 'common' : null;
  if (!tier) return null;
  const pool = CARDS.filter(c => c.tier === tier);
  return pool[hash(`${id}|card`) % pool.length];
}
export const findPoints = sessions => sessions.reduce((n, s) => { const c = findOf(s); return n + (c ? TIERS[c.tier].points : 0); }, 0);
/** Card id → how many times it was found. */
export function collection(sessions) {
  const out = new Map();
  for (const s of sessions) { const c = findOf(s); if (c) out.set(c.id, (out.get(c.id) || 0) + 1); }
  return out;
}

/** All points: the sessions' own, plus quests and finds. */
export const totalPoints = sessions => sessions.reduce((n, s) => n + (s.points || 0), 0) + questPoints(sessions) + findPoints(sessions);

// ---------- 8. Avoidance: streak with rest days ----------
export const MAX_REST = 2;
/** Days in a row with a session. Every 7 earns a rest day (2 at most), and a missed day uses one up instead of ending it. */
export function streak(sessions, now = new Date()) {
  const days = new Set(sessions.map(dayOf)), today = dateKey(now);
  let current = 0, best = 0, rest = 0;
  const rested = [];
  if (days.size) {
    for (let d = parseKey([...days].sort()[0]); dateKey(d) <= today; d = addDays(d, 1)) {
      const k = dateKey(d);
      if (days.has(k)) { current++; best = Math.max(best, current); if (current % 7 === 0 && rest < MAX_REST) rest++; }
      else if (k === today) break;   // not over yet
      else if (current && rest > 0) { rest--; rested.push(k); }
      else { current = 0; rest = 0; }
    }
  }
  const doneToday = days.has(today);
  return { current, best, rest, rested, doneToday, atRisk: current > 0 && !doneToday };
}

// ---------- 1. Meaning: goals ----------
export function goalMinutes(sessions) {
  const out = new Map();
  for (const s of sessions) if (s.goal) out.set(s.goal, (out.get(s.goal) || 0) + (s.actualMinutes || 0));
  return out;
}

// ---------- 2. Accomplishment: badges ----------
export function badges(sessions, now = new Date()) {
  const h = Math.floor(mins(sessions) / 60), n = sessions.filter(s => (s.actualMinutes || 0) >= 1).length;
  const best = streak(sessions, now).best, tasks = sessions.reduce((a, s) => a + tasksIn(s), 0);
  const deep = sessions.filter(s => s.actualMinutes >= 25 && s.focusPercent >= 90).length;
  const cleared = sessions.filter(s => s.mode !== 'work' && s.picked >= 3 && s.finished >= s.picked).length;
  const kept = sessions.filter(challengeMet).length, bonus = sessions.reduce((a, s) => a + (s.bonus || 0), 0);
  const early = sessions.filter(s => s.actualMinutes >= 15 && new Date(s.startedAt).getHours() < 8).length;
  const long = Math.max(0, ...sessions.filter(s => s.focusPercent >= 90).map(s => s.actualMinutes || 0));
  const days = [...new Set(sessions.map(dayOf))].filter(k => k >= GAME_SINCE), full = days.filter(k => questsOn(k, sessions).done === 3).length;
  return [
    ['first', 'First session', 'Finish a session.', n, 1], ['n25', '25 sessions', 'Finish 25 sessions.', n, 25], ['n100', '100 sessions', 'Finish 100 sessions.', n, 100],
    ['h10', '10 hours', 'Focus for 10 hours in all.', h, 10], ['h50', '50 hours', 'Focus for 50 hours in all.', h, 50], ['h200', '200 hours', 'Focus for 200 hours in all.', h, 200],
    ['streak7', 'One week', 'Keep a streak of 7 days.', best, 7], ['streak30', 'One month', 'Keep a streak of 30 days.', best, 30],
    ['deep10', 'Steady', 'Do 10 sessions of 25 minutes at 90% focused.', deep, 10], ['long90', 'Long haul', 'Focus for 90 minutes in one session at 90%.', long, 90],
    ['clear5', 'Cleared', 'Finish every task of a sprint of 3 or more, 5 times.', cleared, 5], ['tasks50', '50 tasks', 'Finish 50 tasks in sessions.', tasks, 50],
    ['kept10', 'As agreed', 'Keep 10 challenges.', kept, 10], ['bonus10', 'Extra', 'Finish 10 bonus tasks in sessions.', bonus, 10],
    ['early5', 'Early', 'Start 5 sessions before 8 in the morning.', early, 5], ['quest10', 'Full days', 'Finish all three quests on 10 days.', full, 10],
  ].map(([id, title, text, value, target]) => ({ id, title, text, value: Math.min(value, target), target, earned: value >= target }));
}

// ---------- 3. Creativity: how the chosen challenge stands while a session runs ----------
/** 'kept' (it can't be lost any more, or only by what comes later), 'on' or 'broken', with a few words. */
export function challengeState(id, { minutes = 0, lost = 0, percent = 100, paused = false, hard = false, guess = 0 }) {
  const left = n => `${n - minutes} more minute${n - minutes === 1 ? '' : 's'}`;
  switch (id) {
    case 'nopause': return paused ? ['broken', 'The session was paused.'] : minutes >= 25 ? ['kept', 'Kept so far.'] : ['on', `${left(25)} without a pause.`];
    case 'clean': return lost >= 60 ? ['broken', 'More than 1 minute was away or distracted.'] : minutes >= 25 ? ['kept', 'Kept so far.'] : ['on', `${left(25)}, with ${60 - lost} seconds to spare.`];
    case 'long': return minutes < 60 ? ['on', `${left(60)}, now ${percent}% focused.`] : percent >= 90 ? ['kept', 'Kept so far.'] : ['on', `Now ${percent}% focused. It needs 90%.`];
    case 'hard': return !hard ? ['broken', 'This task is not high priority or rated Hard.'] : minutes >= 25 ? ['kept', 'Kept.'] : ['on', `${left(25)} on it.`];
    case 'estimate': {
      const slack = Math.max(2, Math.round(guess * 0.15));
      return minutes > guess + slack ? ['broken', `Past the guess of ${guess} minutes.`] : ['on', `Complete it between ${Math.max(1, guess - slack)} and ${guess + slack} minutes.`];
    }
    default: return null;
  }
}

// ---------- 5. Social: your own pace ----------
/** Minutes this week so far, last week by this same point, and all of last week. */
export function pace(sessions, now = new Date()) {
  const week = startOfWeek(now), last = addDays(week, -7), same = new Date(+now - 7 * 86_400_000);
  const between = (a, b) => mins(sessions.filter(s => { const t = new Date(s.startedAt); return t >= a && t < b; }));
  return { now: between(week, new Date(+now + 1)), then: between(last, same), lastWeek: between(last, week) };
}

// ---------- 4. Ownership: your piece ----------
const SCALE = [[60, 0], [62, 1], [64, 2], [67, 4], [69, 5], [72, 7], [74, 8], [76, 9], [79, 11], [81, 12]];   // C pentatonic: MIDI note, staff step from C4
/** One note per session of 5 minutes or more, oldest first: the more focused, the higher; the longer, the longer. */
export function piece(sessions, max = 48) {
  return byStart(sessions).filter(s => (s.actualMinutes || 0) >= 5).slice(-max).map(s => {
    const p = s.focusPercent ?? 100, m = s.actualMinutes;
    const [midi, step] = SCALE[hash(`${String(s.id).toUpperCase()}|note`) % 5 + (p >= 90 ? 5 : p >= 75 ? 2 : 0)];
    return { midi, step, beats: m < 20 ? 1 : m < 45 ? 2 : m < 75 ? 3 : 4, id: s.id, at: s.startedAt };
  });
}

// ---------- the octagon ----------
/** How much each drive has been at work lately, 0…1, in DRIVES order. */
export function driveLevels(sessions, now = new Date()) {
  const since = addDays(startOfDay(now), -30), recent = sessions.filter(s => new Date(s.startedAt) >= since);
  const b = badges(sessions, now), p = pace(sessions, now), st = streak(sessions, now);
  let quests = 0;
  for (let i = 0; i < 7; i++) { const k = dateKey(addDays(now, -i)); if (k >= GAME_SINCE) quests += questsOn(k, sessions).done; }
  const clamp = x => Math.max(0, Math.min(1, x));
  return [
    recent.length ? recent.filter(s => s.goal).length / recent.length : 0,
    b.filter(x => x.earned).length / b.length,
    clamp(recent.filter(challengeMet).length / 8),
    collection(sessions).size / CARDS.length,
    p.lastWeek ? clamp(p.now / Math.max(1, p.then || p.lastWeek)) : 0,
    clamp(quests / 21),
    clamp(recent.filter(findOf).length / 12),
    clamp(st.current / 14),
  ];
}

/** A few lines about the week, to copy and share. */
export function summary(sessions, now = new Date()) {
  const p = pace(sessions, now), st = streak(sessions, now), wk = sessions.filter(s => new Date(s.startedAt) >= startOfWeek(now));
  const dur = m => (m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m} min`);
  return `My focus this week: ${dur(p.now)} in ${wk.length} session${wk.length === 1 ? '' : 's'}, ${wk.reduce((n, s) => n + tasksIn(s), 0)} tasks finished.\n`
    + `Last week: ${dur(p.lastWeek)}. Streak: ${st.current} day${st.current === 1 ? '' : 's'}. Level ${focusLevel(totalPoints(sessions)).level}.`;
}
export { CHALLENGES };
