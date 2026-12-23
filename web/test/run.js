// Mirrors the Mac app's recurrence checks so both platforms agree.
import { occurs, countWords, rrule, newTask, parseKey, iso, startOfDay, recurrenceSummary, openRanges, isBusy, dayAt, addDays, dateKey, nextOccurrence, planSummary, cycleStatus, isHabit, habitStats, focusPoints, focusLevel, taskFromGoogleTask, stableUUID, isUntilDone, calendarKeyOf, heldOver, focusLengths, clampFocus, fmtFocusLength, newProject, newProjectItem, projectRows, projectProgress, updateItem, setItemDone, indentItem, outdentItem, insertItem, findItem, itemDone, projectDeadlines, deadlineStatus, projectMapLayout, projectTodayItems, toggleStep, stepsDoneFor, makeOccurrence, countsToday, untilDoneDeadline, deleteOccurrence, newRun, timedState, reviewCard, newCard, runLog, nextPeriod, repeatCycle, periodMsLeft, newCourse, courseRules, togglePause, runElapsed } from '../public/js/model.js';
let fail = 0;
const check = (ok, msg) => { console.log(ok ? 'PASS' : 'FAIL', msg); if (!ok) fail++; };
const d = parseKey;
const task = (start, recurrence) => newTask({ startDate: iso(startOfDay(d(start))), recurrence: { interval: 1, weekdays: [], end: { never: {} }, ...recurrence } });

let t = task('2026-09-02', { frequency: 'weekly', weekdays: [2, 4, 6] });
check(occurs(t, d('2026-09-30')), 'weekly Wed');
check(!occurs(t, d('2026-09-29')), 'weekly not Tue');
check(!occurs(t, d('2026-08-31')), 'not before start');
t.recurrence.interval = 2;
check(!occurs(t, d('2026-09-09')) && !occurs(t, d('2026-09-07')) && occurs(t, d('2026-09-14')) && occurs(t, d('2026-09-16')), 'biweekly week parity');
const u = task('2026-09-01', { frequency: 'daily', interval: 3, end: { afterCount: { _0: 4 } } });
check(occurs(u, d('2026-09-10')) && !occurs(u, d('2026-09-13')) && !occurs(u, d('2026-09-11')), 'daily/3 count 4');
const m = task('2026-01-31', { frequency: 'monthly' });
check(occurs(m, d('2026-03-31')) && !occurs(m, d('2026-02-28')), 'monthly 31st');
m.recurrence.end = { onDate: { _0: iso(d('2026-05-01')) } };
check(!occurs(m, d('2026-05-31')), 'until date');
const s = task('2026-09-01', { frequency: 'daily' }); s.skipped = ['2026-09-05'];
check(!occurs(s, d('2026-09-05')) && occurs(s, d('2026-09-06')), 'skip');
check(countWords('Hello, world -- this is 3 words? ...') === 6, 'word count');
check(rrule(t.recurrence, t.startDate) === 'RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE,FR', 'rrule weekly');
check(rrule(u.recurrence, u.startDate) === 'RRULE:FREQ=DAILY;INTERVAL=3;COUNT=4', 'rrule count');
check(recurrenceSummary({ frequency: 'weekly', interval: 1, weekdays: [2, 3, 4, 5, 6], end: { never: {} } }, new Date()) === 'Every weekday', 'summary');
check(!iso(new Date()).includes('.'), 'ISO has no milliseconds (Swift-compatible)');
check(isBusy({ kind: 'event' }) && !isBusy({}) && isBusy({ source: 'google' }) && !isBusy({ kind: 'event', busy: false }) && isBusy({ busy: true }), 'open/closed defaults');
// Open time: Thu 2026-10-01, open 9–17, 10-minute buffer, a closed 10:00–11:00 and an all-past morning cut at 12:02.
const thu = d('2026-10-01'), hrs = { weekdays: [2, 3, 4, 5, 6], startMinutes: 540, endMinutes: 1020, bufferMinutes: 10 };
const fmtR = r => r.map(([a, b]) => `${new Date(a).getHours()}:${new Date(a).getMinutes()}-${new Date(b).getHours()}:${new Date(b).getMinutes()}`).join(',');
check(fmtR(openRanges(thu, hrs, [[+dayAt(thu, 600), +dayAt(thu, 660)]], 0)) === '9:0-9:50,11:10-17:0', 'open ranges with buffer');
check(fmtR(openRanges(thu, hrs, [], +dayAt(thu, 722))) === '12:5-17:0', 'open ranges skip the past');
check(openRanges(d('2026-10-03'), hrs, [], 0).length === 0, 'no open time on days off');
check(openRanges(thu, hrs, [[+thu, +dayAt(thu, 1440)]], 0).length === 0, 'closed all-day blocks the day');
// Until done: every day from the start until the first check-off; past days keep only what happened.
const today = startOfDay(new Date()), k = n => dateKey(addDays(today, n));
const ud = newTask({ mode: 'untilDone', startDate: iso(addDays(today, -3)) });
check(occurs(ud, today) && occurs(ud, addDays(today, 5)) && !occurs(ud, addDays(today, -1)), 'until done: today and future, not empty past days');
ud.completions = { [k(0)]: iso(new Date()) };
check(occurs(ud, today) && !occurs(ud, addDays(today, 1)) && nextOccurrence(ud, addDays(today, 1)) === null, 'until done: gone after it is checked off');
const um = newTask({ mode: 'untilDone', startDate: iso(addDays(today, -3)), missed: { [k(-1)]: iso(new Date()) } });
check(occurs(um, addDays(today, -1)) && !occurs(um, today), 'until done: "didn\'t do it" ends it too');
// Repeating + until done: weekly from 3 days ago, so the next one arrives in 4 days.
const uw = newTask({ mode: 'untilDone', startDate: iso(addDays(today, -3)), recurrence: { frequency: 'weekly', interval: 1, weekdays: [], end: { never: {} } } });
check(occurs(uw, today) && occurs(uw, addDays(today, 3)) && occurs(uw, addDays(today, 4)), 'repeating until done: carries over until the next one');
uw.completions = { [k(0)]: iso(new Date()) };
check(occurs(uw, today) && !occurs(uw, addDays(today, 1)) && !occurs(uw, addDays(today, 3)) && occurs(uw, addDays(today, 4)) && occurs(uw, addDays(today, 6)),
  'repeating until done: finished one disappears, the next repeat comes back');
// Handoff at the new one's time: a weekly 4:30 PM one stays until 4:30 PM on the day the next one starts.
const hw = newTask({ mode: 'untilDone', timeMinutes: 990, startDate: iso(addDays(today, -7)), recurrence: { frequency: 'weekly', interval: 1, weekdays: [], end: { never: {} } } });
const at2 = dayAt(today, 840), at5 = dayAt(today, 1020);
const st = (now, n) => habitStats(hw, now).grid.find(g => dateKey(g.day) === k(n)).state;
check(heldOver(hw, today, at2)?.key === k(-1) && !heldOver(hw, today, at5), 'handoff: last week\'s stays until 4:30 PM, then the new one');
check(st(at2, -7) === 'open' && st(at5, -7) === 'lapsed', 'handoff: open until the new one\'s time, lapsed after');
hw.completions = { [k(-1)]: iso(at2) };            // checked off at 2 PM on handoff day → counts for last week's
check(heldOver(hw, today, at2) && st(at2, -7) === 'done' && st(at2, 0) === 'open' && st(at5, -7) === 'done' && habitStats(hw, at2).streak === 1,
  'handoff: a check-off before the new one\'s time counts for the old one');
check(!heldOver({ ...hw, timeMinutes: null, completions: {} }, today, at2), 'handoff: no time means it switches at midnight');
const lt = newTask({ mode: 'longTerm', startDate: iso(today), recurrence: { frequency: 'daily', interval: 1, weekdays: [], end: { onDate: { _0: iso(addDays(today, 10)) } } } });
check(occurs(lt, addDays(today, 10)) && !occurs(lt, addDays(today, 11)) && planSummary(lt).includes('10 days left'), 'long-term: every day through the end date');
// After it's done, with a break: 3 rounds, 7-day break.
const cy = newTask({ mode: 'untilDone', startDate: iso(addDays(today, -10)), cycleGapDays: 7, cycleTimes: 3 });
check(occurs(cy, today) && cycleStatus(cy).round === 1, 'cycle: round 1 stays until done');
cy.completions = { [k(-8)]: iso(new Date()) };   // round 1 done 8 days ago → round 2 started yesterday
check(occurs(cy, today) && cycleStatus(cy).round === 2 && !occurs(cy, addDays(today, -3)), 'cycle: comes back after the break');
cy.completions[k(0)] = iso(new Date());          // round 2 done today → break → round 3 in 7 days
check(!occurs(cy, addDays(today, 3)) && occurs(cy, addDays(today, 7)) && cycleStatus(cy).nextStart && cycleStatus(cy).round === 3, 'cycle: hidden during the break');
cy.missed = { [k(7)]: iso(new Date()) };         // round 3 settled → finished for good
check(!occurs(cy, addDays(today, 20)) && !occurs(cy, addDays(today, 60)) && cycleStatus(cy, addDays(today, 8)).finished, 'cycle: finished after the set number of times');
// Habits: repeating things are habits; streaks, rate, never miss twice.
const hab = newTask({ startDate: iso(addDays(today, -10)), recurrence: { frequency: 'daily', interval: 1, weekdays: [], end: { never: {} } } });
check(isHabit(hab) && !isHabit(newTask({})) && isHabit(newTask({ kind: 'habit' })) && calendarKeyOf(hab) === 'habits', 'habits: repeating items are habits');
hab.completions = { [k(-1)]: 'x', [k(-2)]: 'x', [k(-4)]: 'x' };
let hs = habitStats(hab);
check(hs.streak === 2 && hs.best === 2 && hs.rate === 30 && hs.votes === 3 && !hs.missTwice && hs.today === 'open', 'habits: streak, best, rate, votes');
hab.completions = { [k(-2)]: 'x' };
check(habitStats(hab).missTwice && habitStats(hab).streak === 0, 'habits: never miss twice after a miss');
// Focus scoring and levels.
check(focusPoints({ finished: 3, picked: 3, focusPercent: 95 }) === 65 && focusPoints({ finished: 2, picked: 5, focusPercent: 60 }) === 20, 'focus: points');
check(focusLevel(0).level === 1 && focusLevel(100).level === 2 && focusLevel(299).level === 2 && focusLevel(300).level === 3, 'focus: levels');
// Custom focus lengths: cleaned up, capped at 8 hours, labelled like the Mac.
check(focusLengths([90, 25, 25, 0, 999]).join() === '25,90,480' && focusLengths(undefined).join() === '10,15,25,45,60' && clampFocus('75') === 75, 'focus: custom lengths');
check(fmtFocusLength(45) === '45 min' && fmtFocusLength(90) === '1h 30m' && fmtFocusLength(120) === '2h', 'focus: length labels');
// Projects: nested subtasks, rolled-up progress, inherited deadlines, conflicts, deadlines list, map layout.
{
  const leaf = (title, o) => newProjectItem({ title, ...o });
  const pr = newProject({ title: 'Essay', start: '2026-11-01', due: '2026-11-20', items: [
    leaf('Research', { due: '2026-11-05', items: [leaf('Read sources', { due: '2026-11-03' }), leaf('Take notes')] }),
    leaf('Draft', { due: '2026-11-25' }),
    leaf('Edit'),
  ] });
  const rows = projectRows(pr);
  check(rows.map(r => `${r.depth}${r.item.title[0]}`).join() === '0R,1R,1T,0D,0E', 'projects: rows in order with depth');
  check(rows[2].due === '2026-11-05' && rows[4].due === '2026-11-20' && rows[1].start === '2026-11-01', 'projects: dates passed down');
  check(rows[3].conflict && !rows[1].conflict, 'projects: deadline later than the parent is flagged');
  check(projectProgress(pr).done === 0 && projectProgress(pr).total === 4, 'projects: progress counts leaves');
  const research = pr.items[0];
  updateItem(pr, research.items[0].id, i => setItemDone(i, true));
  check(!itemDone(research) && projectProgress(pr).done === 1, 'projects: one leaf done');
  updateItem(pr, research.items[1].id, i => setItemDone(i, true));
  check(itemDone(research) && research.doneAt, 'projects: parent done when all children are');
  updateItem(pr, research.items[1].id, i => setItemDone(i, false));
  check(!itemDone(research) && !research.doneAt, 'projects: parent reopens');
  indentItem(pr, pr.items[2].id);   // Edit goes under Draft
  check(pr.items.length === 2 && pr.items[1].items[0].title === 'Edit', 'projects: indent');
  outdentItem(pr, pr.items[1].items[0].id);
  check(pr.items.length === 3 && pr.items[2].title === 'Edit', 'projects: outdent');
  insertItem(pr, leaf('Outline'), research.id);
  check(findItem(pr, research.items[2].id).parent.id === research.id, 'projects: insert under a parent');
  updateItem(pr, research.items[0].id, i => setItemDone(i, false));
  const dl = projectDeadlines(pr, 7, d('2026-11-01'));
  check(dl.map(x => x.title).join() === 'Research,Read sources' && dl[1].path.join() === 'Research', 'projects: deadlines within a week, with path');
  check(deadlineStatus('2026-10-31', false, '2026-11-01') === 'overdue' && deadlineStatus('2026-11-03', false, '2026-11-01') === 'soon'
    && deadlineStatus('2026-11-09', false, '2026-11-01') === 'later' && deadlineStatus('2026-10-31', true, '2026-11-01') === 'done', 'projects: deadline status');
  // Today's list: due today (and overdue) or urgent count; due later shows apart; done today stays on.
  const tp = newProject({ title: 'T', due: '2026-11-30', items: [leaf('Due today', { due: '2026-11-01' }), leaf('Late', { due: '2026-10-30' }),
    leaf('Tomorrow', { due: '2026-11-02' }), leaf('Urgent', { urgent: true }), leaf('Next month', { due: '2026-12-01' }),
    leaf('Done earlier', { due: '2026-11-01', doneAt: iso(d('2026-10-29')) }), leaf('Done today', { due: '2026-11-01', doneAt: iso(new Date(2026, 10, 1, 9)) })] });
  const ti = projectTodayItems(tp, 0, new Date(2026, 10, 1, 12));
  check(ti.today.map(x => x.title).join() === 'Due today,Late,Urgent,Done today' && ti.upcoming.map(x => x.title).join() === 'Tomorrow', 'projects: today list (due today, overdue, urgent)');
  check(projectTodayItems(tp, 1, new Date(2026, 10, 1, 12)).today.some(x => x.title === 'Tomorrow')
    && projectTodayItems(tp, -1, new Date(2026, 10, 1, 12)).today.map(x => x.title).join() === 'Urgent', 'projects: today window setting');
  const lay = projectMapLayout(pr);
  const root = lay.nodes.find(n => n.id === 'root'), res = lay.nodes.find(n => n.id === research.id);
  check(lay.rows === 5 && lay.depth === 2 && res.y === 1 && root.y === 2.5 && lay.edges.length === 6, 'projects: map layout');
}
// Habit steps: ticked per occurrence, fresh each time, all shown done once the habit is checked off.
{
  let h = task('2026-10-01', { frequency: 'daily' });
  h.steps = [{ id: 'A', title: 'Stretch' }, { id: 'B', title: 'Journal' }];
  const o1 = makeOccurrence(h, d('2026-11-02'));
  h = toggleStep(h, 'B', o1.key, d('2026-11-02'));
  check(stepsDoneFor(h, makeOccurrence(h, d('2026-11-02'))).size === 1 && stepsDoneFor(h, makeOccurrence(h, d('2026-11-03'))).size === 0, 'habit steps: per occurrence');
  h = toggleStep(h, 'B', o1.key, d('2026-11-02'));
  check(!h.stepsDone, 'habit steps: untick clears');
  h = toggleStep(h, 'A', '2026-08-01', d('2026-11-02'));
  check(!h.stepsDone, 'habit steps: old days dropped');
  h.completions = { '2026-11-02': iso(new Date()) };
  check(stepsDoneFor(h, makeOccurrence(h, d('2026-11-02'))).size === 2, 'habit steps: all done once checked off');
}
// Until-done items not due yet stay out of today's ring ("Due later") unless urgent or due within the window.
{
  const now = new Date(); now.setHours(20, 0, 0, 0);   // tonight, 8 PM
  const dueDay = addDays(startOfDay(now), 3);
  const hw = task(dateKey(addDays(dueDay, -7)), { frequency: 'weekly', weekdays: [dueDay.getDay() + 1] });   // weekly, 3 days from now, at noon
  hw.mode = 'untilDone'; hw.timeMinutes = 720;
  const o = makeOccurrence(hw, now);
  const due = untilDoneDeadline(hw, now, now);
  check(due && dateKey(due) === dateKey(dueDay) && due.getHours() === 12, 'due later: weekly deadline is the next handoff');
  check(!countsToday(o, 0, now) && countsToday(o, 3, now), 'due later: not counted today, counted within 3 days');
  hw.urgent = true;
  check(countsToday(makeOccurrence(hw, now), 0, now), 'due later: urgent counts today');
  const one = newTask({ startDate: iso(addDays(startOfDay(now), -1)), mode: 'untilDone', dueDate: iso(startOfDay(now)) });
  check(countsToday(makeOccurrence(one, now), 0, now), 'due later: due today counts');
  check(countsToday(makeOccurrence(task('2026-10-01', { frequency: 'daily' }), now), 0, now), 'due later: regular items always count');
}
// Deleting a repeat: only this one, this and later ones, or all.
{
  const daily = task('2026-11-01', { frequency: 'daily' });
  const one = deleteOccurrence(daily, d('2026-12-03'), 'one');
  check(!occurs(one, d('2026-12-03')) && occurs(one, d('2026-12-04')) && occurs(one, d('2026-12-02')), 'delete repeat: only this one');
  const later = deleteOccurrence(daily, d('2026-12-03'), 'fromHere');
  check(!occurs(later, d('2026-12-03')) && !occurs(later, d('2026-12-20')) && occurs(later, d('2026-12-02')), 'delete repeat: this and later');
  check(deleteOccurrence(daily, d('2026-12-03'), 'all') === null && deleteOccurrence(daily, d('2026-11-01'), 'fromHere') === null, 'delete repeat: all (or from its first day)');
  // Until done, weekly on Thursdays: deleting a future round hides that round without bringing back the one before.
  // (From next Thursday on: rounds in the past are carried to today.)
  const thu = n => { const t = startOfDay(new Date()); return addDays(t, ((4 - t.getDay() + 7) % 7) + 7 * n); };
  const hw = task(dateKey(thu(0)), { frequency: 'weekly', weekdays: [5] }); hw.mode = 'untilDone';
  const gone = deleteOccurrence(hw, thu(1), 'one');
  check(!occurs(gone, addDays(thu(1), 1)) && !occurs(gone, thu(1)) && occurs(gone, thu(2)), 'delete repeat: until-done round');
}
// Study: timed rounds, class periods, pauses, logs, flashcard spacing.
{
  const t0 = 1_000_000_000_000, min = 60_000;
  const r = newRun('timed', null, 'Math'); r.startedAt = t0; r.studyMinutes = 25; r.breakMinutes = 5; r.rounds = 3;
  const at = m => timedState(r, t0 + m * min);
  check(at(10).round === 1 && !at(10).onBreak && at(26).onBreak && at(31).round === 2 && !at(31).onBreak && at(85).finished, 'study: timed rounds and breaks');
  check(runLog(r, t0 + 31 * min).completed === 1 && runLog(r, t0 + 85 * min).completed === 3, 'study: rounds finished in the log');
  const p = newRun('timed', null, 'x'); p.startedAt = t0; togglePause(p, t0 + 10 * min); togglePause(p, t0 + 20 * min);
  check(runElapsed(p, t0 + 30 * min) === 20 * min, 'study: pauses left out');
  const c = newCourse({ title: 'Chem', phase: 'learning' });
  const d = newRun('dynamic', c, 'Chem'); d.startedAt = t0;
  check(d.periods.length === 5 && periodMsLeft(d, t0 + 10 * min) === 20 * min, 'study: class period clock');
  nextPeriod(d, t0 + 30 * min);
  check(d.index === 1 && periodMsLeft(d, t0 + 35 * min) === 5 * min, 'study: next period starts its own clock');
  for (let i = 0; i < 4; i++) nextPeriod(d, t0 + 60 * min);
  check(d.wrapUp && runLog(d, t0 + 60 * min).completed === 5, 'study: wrap up after the quiz');
  repeatCycle(d, 'understanding', t0 + 61 * min);
  check(d.cycle === 2 && d.index === 0 && d.phase === 'understanding' && !d.wrapUp, 'study: repeat and move on a phase');
  check(courseRules(c, 'testing').homework === 'textbook' && courseRules(c, 'learning').quiz === 'closed', 'study: phase note rules');
  let k = newCard('q', 'a'); const today = new Date(2026, 10, 8);
  k = reviewCard(k, 'good', today); const k1 = k.intervalDays; k = reviewCard(k, 'good', today); const k2 = k.intervalDays; k = reviewCard(k, 'good', today);
  check(k1 === 1 && k2 === 3 && k.intervalDays === 8 && k.due === '2026-11-16', 'flashcards: good spaces out 1, 3, 8 days');
  check(reviewCard(k, 'again', today).intervalDays === 0 && reviewCard(k, 'again', today).due === '2026-11-08', 'flashcards: again comes back today');
}
// Google Tasks become until-done tasks with a stable ID (same on the Mac).
const gtask = await taskFromGoogleTask({ id: 'abc', listId: 'L1', title: 'Return books', notes: 'n', due: '2026-11-02' });
check(gtask.id === await stableUUID('gtasks:abc') && gtask.kind === 'task' && isUntilDone(gtask) && gtask.source === 'gtasks' && gtask.sourceCalendar === 'L1'
  && dateKey(gtask.dueDate) === '2026-11-02' && !gtask.channels.length && calendarKeyOf(gtask) === 'gtasks', 'google tasks: mapping');
// Things you'd rather put off: levels, interval, and when they start keeping after you.
{
  const M2 = await import('../public/js/model.js');
  const now = new Date(2026, 10, 21, 15, 0);
  const base = { id: 'n1', title: 'Essay', startDate: new Date(2026, 10, 21).toISOString(), recurrence: { frequency: 'none', interval: 1, weekdays: [] }, reminderOffsets: [0], channels: [] };
  check(M2.nagLevel({ nag: 'strict' }) === 'strict' && M2.nagLevel({ nag: 'bogus' }) === 'normal' && M2.nagLevel({}) === 'normal', 'nag: levels');
  check(M2.nagMinutes({}) === 10 && M2.nagMinutes({ nagEvery: 3 }) === 3, 'nag: interval defaults to 10 min');
  const timed = { task: { ...base, timeMinutes: 14 * 60 }, day: new Date(2026, 10, 21) };
  check(+M2.nagStart(timed, 540, now) === +new Date(2026, 10, 21, 14, 0), 'nag: starts at the task time');
  const untimed = { task: base, day: new Date(2026, 10, 21) };
  check(+M2.nagStart(untimed, 540, now) === +new Date(2026, 10, 21, 9, 0), 'nag: untimed starts at the reminder time');
  const overdue = { task: base, day: new Date(2026, 10, 18) };
  check(+M2.nagStart(overdue, 540, now) === +new Date(2026, 10, 18), 'nag: overdue already started');
  const until = { task: { ...base, mode: 'untilDone', timeMinutes: 600 }, day: new Date(2026, 10, 18) };
  check(+M2.nagStart(until, 540, now) === +new Date(2026, 10, 21, 10, 0), 'nag: until-done starts at its time each day');
}
// Priority, hardness and time taken.
{
  const M2 = await import('../public/js/model.js');
  const parse = ['45', '45m', '1:30', '1h 30m', '1.5h', '90 min', '2 hours', '', 'soon', '0', '1:75'].map(M2.parseMinutes);
  check(JSON.stringify(parse) === JSON.stringify([45, 45, 90, 90, 90, 90, 120, null, null, null, null]), 'time taken: parsing lengths');
  check(M2.weightedAverage([10]) === 10 && M2.weightedAverage([20, 10]) === 15 && M2.weightedAverage([]) === null
    && M2.weightedAverage([10, 100, 100]) === 68 && M2.weightedAverage([100, 100, 10]) === 72, 'time taken: weights 1, 0.95, 0.95², … from the latest');
  // Latest by check-off time, then by day; zeros ignored.
  const tt = { timeTaken: { '2026-11-01': 100, '2026-11-02': 100, '2026-11-03': 10, '2026-11-04': 0 } };
  check(M2.takenHistory(tt).join() === '10,100,100' && M2.typicalMinutes(tt) === 68, 'time taken: latest day first, zeros ignored');
  const late = { ...tt, completions: { '2026-11-01': '2026-11-20T10:00:00Z' } };   // checked off long after its day
  check(M2.takenHistory(late).join() === '100,10,100', 'time taken: ordered by when it was checked off');
  const same = { timeTaken: { '2026-11-03': 30, '2026-11-03#2': 60 } };
  check(M2.takenHistory(same).join() === '60,30', 'time taken: a second check-off the same day is later');
  const many = { timeTaken: Object.fromEntries(Array.from({ length: 40 }, (_, i) => [M2.dateKey(M2.addDays(new Date(2026, 0, 1), i)), i < 30 ? 60 : 30])) };
  check(M2.typicalMinutes(many) === 46, 'time taken: follows a recent change (10 times at 30 after 30 at 60: 46, where the old 60% mark said 60)');
  check(M2.fmtMinutes(45) === '45 min' && M2.fmtMinutes(90) === '1 hr 30 min' && M2.fmtMinutes(120) === '2 hr', 'time taken: formatting');
  check(M2.priorityOf({ priority: '2' }) === 2 && M2.priorityOf({ priority: 'urgent' }) === null && M2.priorityOf({ priority: '7' }) === null && M2.hardnessOf({ hardness: 9 }) === 5 && M2.hardnessOf({}) === null, 'priority and hardness: values');
  const occ = (title, priority, timeMinutes, createdAt) => ({ task: { title, priority, timeMinutes, createdAt } });
  const order = [occ('none', undefined, null, '1'), occ('low', 'low', null, '2'), occ('high', 'high', null, '3'), occ('timed', undefined, 600, '4'), occ('timed high', 'high', 600, '5')]
    .sort(M2.sortOccurrences).map(o => o.task.title);
  check(order.join(',') === 'timed high,timed,high,low,none', 'priority: sorts any-time items and ties');
}
// Focus time on the calendar.
{
  const M2 = await import('../public/js/model.js');
  const day = new Date(2026, 10, 22), at = (h, m = 0) => new Date(2026, 10, 22, h, m).toISOString();
  const sessions = [
    { id: 'w', startedAt: at(7), endedAt: at(7, 50), mode: 'work', title: 'Lab report', finished: 1, picked: 1 },
    { id: 'f', startedAt: at(10, 30), endedAt: at(10, 55), finished: 2, picked: 3 },
    { id: 's1', startedAt: at(13), endedAt: at(14, 10), finished: 1, picked: 1, finishedTitles: ['Study: Chemistry'] },
    { id: 'late', startedAt: new Date(2026, 10, 22, 23, 30).toISOString(), endedAt: new Date(2026, 10, 23, 0, 30).toISOString(), finished: 0, picked: 1 },
  ];
  const logs = [{ id: 's1', title: 'Chemistry', startedAt: at(13), endedAt: at(14, 10) }];
  const b = M2.focusBlocks(sessions, logs, day);
  check(b.map(x => x.kind).join(',') === 'work,focus,study,focus' && b[0].title === 'Lab report', 'focus time: kinds, study counted once');
  check(M2.blockMinutes(b[3]) === 30 && M2.blockMinutes(b[2]) === 70, 'focus time: clipped to the day');
}
// Follow-up (trigger) tasks.
{
  const M2 = await import('../public/js/model.js');
  const rec = { frequency: 'none', interval: 1, weekdays: [], end: { never: {} } };
  const x = { id: 'x', title: 'Gym', startDate: new Date(2026, 10, 22).toISOString(), recurrence: { ...rec, frequency: 'daily' }, completions: {} };
  const y = { id: 'y', title: 'Shake', startDate: new Date(2026, 10, 1).toISOString(), recurrence: rec, after: 'x', afterMinutes: 30, completions: {} };
  check(!M2.occurs(y, new Date(2026, 10, 22)) && M2.isWaiting(y), 'follow-up: waits off every list');
  const armed = M2.armFollowUp(y, 'x', '2026-11-22', new Date(2026, 10, 22, 9, 10, 20));
  check(M2.occurs(armed, new Date(2026, 10, 22)) && armed.timeMinutes === 9 * 60 + 41 && armed.armedBy === 'x|2026-11-22', 'follow-up: comes up 30 min after, on the next minute');
  const z = { id: 'z', title: 'Stretch', after: 'y', completions: {} };
  check(M2.possibleTriggers([x, y, z], 'x').map(t => t.id).join() === '', 'follow-up: no loops (x can\'t follow what follows it)');
  check(M2.possibleTriggers([x, y, z], 'z').map(t => t.id).join() === 'x,y', 'follow-up: can follow anything else');
}
// Bonus tasks: optional, never on a day's list, checked off up to a limit (several times a day), extra focus points.
{
  const M2 = await import('../public/js/model.js');
  const rec = { frequency: 'none', interval: 1, weekdays: [], end: { never: {} } };
  const day = new Date(2026, 10, 23), later = new Date(2026, 10, 30);
  const once = { id: 'b1', kind: 'bonus', title: 'Clean desk', startDate: new Date(2026, 10, 20).toISOString(), recurrence: rec, completions: {} };
  check(!M2.occurs(once, day) && M2.bonusListed(once, day) && !M2.makeOccurrence(once, new Date(2026, 10, 21)).overdue, 'bonus: not on day lists, listed, never overdue');
  check(!M2.bonusListed(once, new Date(2026, 10, 19)), 'bonus: not before its start date');
  const onceDone = { ...once, completions: { '2026-11-23': 'x' } };
  check(M2.bonusUsedUp(onceDone) && M2.bonusListed(onceDone, day) && M2.makeOccurrence(onceDone, day).done && !M2.bonusListed(onceDone, later), 'bonus: once, shown ticked that day, then gone');
  const three = { ...once, id: 'b3', bonusLimit: 3, completions: { '2026-11-23': 'x', '2026-11-23#2': 'x' } };
  check(M2.nextBonusKey(three, day) === '2026-11-23#3' && M2.bonusKeysOn(three, day).join() === '2026-11-23,2026-11-23#2', 'bonus: second and third the same day get their own keys');
  check(M2.bonusLeft(three) === 1 && M2.bonusSummary(three) === '2 of 3 done' && !M2.makeOccurrence(three, day).done, 'bonus: counts toward its limit');
  const many = { ...once, id: 'bn', bonusLimit: 0, startDate: new Date(2026, 10, 1).toISOString(), completions: Object.fromEntries([...Array(12)].map((_, i) => [`2026-11-${10 + i}`, 'x'])) };
  check(M2.bonusLeft(many) == null && M2.bonusListed(many, later) && M2.bonusSummary(many) === 'Done 12 times · no limit', 'bonus: no limit');
  check(M2.parseKey('2026-11-23#2').getDate() === 23 && M2.makeOccurrence(three, day, '2026-11-23#2').done, 'bonus: keys with #n read as their day');
  const habit = { id: 'h', kind: 'habit', title: 'Read', startDate: day.toISOString(), recurrence: { ...rec, frequency: 'daily' }, completions: { '2026-11-22': 'x' } };
  check(!M2.bonusUsedUp(habit), 'bonus: "used up" never applies to other tasks');
  check(M2.focusPoints({ finished: 2, picked: 2, focusPercent: 95, bonus: 2 }) === 95 && M2.focusPoints({ finished: 0, picked: 0, focusPercent: 50, bonus: 1 }) === 15,
    'bonus: 15 points each, multiplied, not part of clearing the list');
}
// Repeating bonus tasks: a fresh round each time it comes around (schedule), or after a break (cycle).
{
  const M2 = await import('../public/js/model.js');
  const rec = { frequency: 'none', interval: 1, weekdays: [], end: { never: {} } }, D = (m, d) => new Date(2026, m, d);
  const daily = { id: 'd', kind: 'bonus', title: 'Push-ups', startDate: D(10, 20).toISOString(), recurrence: { ...rec, frequency: 'daily' }, bonusLimit: 2,
    completions: { '2026-11-23': 'x', '2026-11-23#2': 'x', '2026-11-22': 'x' } };
  check(!M2.isHabit(daily) && !M2.occurs(daily, D(10, 23)), 'bonus repeat: not a habit, not on day lists');
  check(M2.bonusUsedUp(daily, D(10, 23)) && M2.bonusListed(daily, D(10, 23)) && M2.makeOccurrence(daily, D(10, 23)).done, 'bonus repeat: used up today, shown ticked');
  check(M2.bonusLeft(daily, D(10, 22)) === 1 && M2.bonusLeft(daily, D(10, 24)) === 2 && M2.bonusListed(daily, D(10, 24)), 'bonus repeat: each day starts fresh, nothing carries over');
  check(M2.bonusNextRound(daily, D(10, 23)).getDate() === 24 && M2.bonusRepeatSummary(daily) === 'Every day, each time', 'bonus repeat: next round, summary');
  const weekly = { ...daily, id: 'w', bonusLimit: undefined, recurrence: { ...rec, frequency: 'weekly', weekdays: [2] }, completions: { '2026-11-25': 'x' } };   // Mondays
  const r = M2.bonusRound(weekly, D(10, 25));
  check(M2.dateKey(r.start) === '2026-11-23' && M2.dateKey(r.end) === '2026-11-30' && M2.bonusUsedUp(weekly, D(10, 27)) && !M2.bonusListed(weekly, D(10, 27)) && M2.bonusListed(weekly, D(10, 30)),
    'bonus repeat: weekly round lasts until the next Monday');
  const ending = { ...daily, id: 'e', completions: {}, recurrence: { ...rec, frequency: 'daily', end: { onDate: { _0: D(10, 25).toISOString() } } } };
  check(M2.bonusListed(ending, D(10, 25)) && !M2.bonusListed(ending, D(10, 26)) && M2.bonusFinished(ending, D(10, 26)), 'bonus repeat: stops after its end date');
  const cyc = { id: 'c', kind: 'bonus', title: 'Deep clean', startDate: D(10, 1).toISOString(), recurrence: rec, bonusLimit: 2, cycleGapDays: 7, cycleTimes: 3,
    completions: { '2026-11-03': 'x', '2026-11-05': 'x' } };
  check(M2.bonusListed(cyc, D(10, 5)) && !M2.bonusListed(cyc, D(10, 8)) && M2.bonusListed(cyc, D(10, 12)) && M2.bonusLeft(cyc, D(10, 12)) === 2,
    'bonus cycle: used up, 7-day break, then a fresh round');
  check(M2.bonusRepeatSummary(cyc) === 'Back 1 week after it’s done · round 2 of 3' && !M2.bonusFinished(cyc, D(10, 8)), 'bonus cycle: summary');
  const all = { ...cyc, cycleTimes: 1 };
  check(M2.bonusFinished(all, D(10, 9)) && !M2.bonusListed(all, D(10, 20)), 'bonus cycle: done for good after its last round');
}
// Pausing a focus session: the breaks are gaps on the calendar and left out of the minutes.
{
  const M2 = await import('../public/js/model.js');
  const at = (h, m = 0) => new Date(2026, 10, 24, h, m).toISOString();
  const s = { id: 'p', mode: 'work', title: 'Essay', startedAt: at(9), endedAt: at(10, 30), finished: 1, picked: 1,
    pauses: [{ start: at(9, 20), end: at(9, 35) }, { start: at(10), end: at(10, 10) }] };
  const b = M2.focusBlocks([s], [], new Date(2026, 10, 24));
  check(b.length === 3 && b.map(M2.blockMinutes).join() === '20,25,20' && b[1].id === 'f-p-1', 'pause: gaps on the calendar, 65 of 90 minutes');
  check(M2.focusSegments(0, 100, [{ start: 0, end: 30 }, { start: 90, end: 120 }]).map(x => x.join('-')).join() === '30-90', 'pause: breaks at the edges are trimmed');
}
// Work sessions count time like study sessions, on top of completing the task.
{
  const M2 = await import('../public/js/model.js');
  check(M2.workPoints({ minutes: 47, focusPercent: 95, finished: 1, picked: 1 }) === 35 + 27 && M2.workPoints({ minutes: 30, focusPercent: 60, finished: 0, picked: 1 }) === 12
    && M2.workPoints({ minutes: 4, focusPercent: 100, finished: 0, picked: 1 }) === 0, 'work: 2 points per 5 minutes × multiplier, plus completing it');
}
// Leaving the computer: 5 minutes with no input (while the page is in front) or a gap from sleep pauses it.
{
  const M2 = await import('../public/js/model.js');
  const now = 10_000_000, min = 60_000;
  const sc = (elapsed, lost, paused) => M2.focusScore({ elapsed: elapsed * 60, lost: lost * 60, paused: paused * 60 });
  check([[40, 0, 0], [40, 0, 5], [40, 0, 10], [30, 0, 30], [40, 4, 0], [40, 4, 10], [10, 20, 0], [0, 0, 5]].map(x => sc(...x)).join() === '100,94,89,67,90,80,0,1',
    'focus score: a pause lowers it, half as much as time away');
  const a = M2.autoPauseAt({ now, lastTick: now - 1000, lastInput: now - 5 * min, inFront: true });
  const b = M2.autoPauseAt({ now, lastTick: now - 1000, lastInput: now - 4 * min, inFront: true });
  const c = M2.autoPauseAt({ now, lastTick: now - 1000, lastInput: now - 20 * min, inFront: false });
  const z = M2.autoPauseAt({ now, lastTick: now - 40 * min, lastInput: now - 41 * min, inFront: true });
  const th = M2.autoPauseAt({ now, lastTick: now - 61_000, lastInput: now - 61_000, inFront: false });
  check(a?.reason === 'away' && a.at === now - 5 * min && !b && !c, 'away: 5 minutes with no input on the page in front pauses it, from the last input');
  check(z?.reason === 'sleep' && z.at === now - 40 * min && !th, 'sleep: a long gap in the clock pauses it from the last tick (a throttled background tab does not)');
}
// Points for finishing something in a focus session come when it's checked off, and go if it wasn't finished.
{
  const M2 = await import('../public/js/model.js');
  const B = id => id.startsWith('B');
  const work = { mode: 'work', occurrenceID: 'A|2026-11-29', picked: 1, finished: 0, finishedIds: [], finishedTitles: [], pendingIds: ['A|2026-11-29'], actualMinutes: 20, focusPercent: 95 };
  work.points = M2.studyPoints(20, 95) + M2.finishScore(work, B);
  check(work.points === 12, 'focus points: ticked but not checked off earns only the time');
  const done = M2.focusMove(work, 'A|2026-11-29', 'finished', { title: 'Essay', isBonusId: B });
  check(done.points === 12 + 15 + 20 && done.finished === 1 && !done.pendingIds && done.finishedTitles[0] === 'Essay', 'focus points: checking it off adds completing it');
  const back = M2.focusMove(done, 'A|2026-11-29', 'pending', { title: 'Essay', isBonusId: B });
  check(back.points === 12 && back.finished === 0 && back.pendingIds.length === 1 && !back.finishedTitles.length, 'focus points: unchecking takes them back');
  check(M2.focusMove(done, 'A|2026-11-29', 'finished', { isBonusId: B }).points === 47, 'focus points: crediting twice changes nothing');
  const no = M2.focusMove(work, 'A|2026-11-29', 'dropped', { isBonusId: B });
  check(no.points === 12 && !no.pendingIds && no.finished === 0, 'focus points: "I didn’t finish it" leaves only the time');
  // A sprint of two plus a bonus task: +20 for the list only once both are checked off.
  const sp = { picked: 2, finished: 0, finishedIds: [], finishedTitles: [], pendingIds: ['A|d', 'C|d', 'B|d'], actualMinutes: 25, focusPercent: 80, points: 0 };
  const a = M2.focusMove(sp, 'A|d', 'finished', { isBonusId: B }), c = M2.focusMove(a, 'C|d', 'finished', { isBonusId: B }), b = M2.focusMove(c, 'B|d', 'finished', { as: 'B|d#2', isBonusId: B });
  check(a.points === 13 && c.points === 45 && b.points === Math.round(35 * 1.25) + 20 && b.bonusIds[0] === 'B|d#2' && b.bonus === 1, 'focus points: sprint list bonus and bonus tasks follow the check-offs');
  // Old sessions keep their own base: only what moved changes.
  const old = { mode: 'work', occurrenceID: 'A|d', picked: 1, finished: 1, finishedIds: ['A|d'], finishedTitles: ['x'], actualMinutes: 60, focusPercent: 100, points: 35 };
  check(M2.focusMove(old, 'A|d', 'dropped', { title: 'x', isBonusId: B }).points === 0, 'focus points: an older session loses exactly what finishing gave');
  const est = { ...work, challenge: 'estimate', guess: 22, pendingIds: ['A|2026-11-29'] };
  check(M2.challengePoints(est) === 0 && M2.focusMove(est, 'A|2026-11-29', 'finished', { isBonusId: B }).points === 47 + 20, 'challenge: the estimate counts once the task is checked off');
  check(M2.challengeMet({ challenge: 'nopause', actualMinutes: 25, pauses: [] }) && !M2.challengeMet({ challenge: 'nopause', actualMinutes: 30, pauses: [{}] })
    && M2.challengeMet({ challenge: 'clean', actualMinutes: 30, awaySeconds: 59 }) && !M2.challengeMet({ challenge: 'clean', actualMinutes: 30, awaySeconds: 40, distractingSeconds: 20 })
    && !M2.challengeMet({ challenge: 'long', actualMinutes: 59, focusPercent: 99 }) && M2.challengeMet({ challenge: 'hard', hard: true, actualMinutes: 25 }), 'challenges: the rules');
}
// The focus game: quests, streak with rest days, finds, pace.
{
  const G2 = await import('../public/js/game.js'), M2 = await import('../public/js/model.js');
  const at = (day, h = 10) => iso(new Date(`${day}T${String(h).padStart(2, '0')}:00:00`));
  const ses = (day, o = {}) => ({ id: `${day}-${o.n || 0}`, startedAt: at(day, o.h), endedAt: at(day, o.h), actualMinutes: 30, focusPercent: 95, points: 10, picked: 1, finished: 0, finishedIds: [], ...o });
  check(G2.hash('abc') === 0x1a47e90b, 'game: FNV-1a hash');
  const ids = k => G2.questsOn(k, []).quests.map(q => q.id).join();
  check(ids('2026-11-29') === 'm60,t3,np' && ids('2026-11-30') === 'm60,s3,p90', 'game: a day’s quests are the same everywhere');
  const day = [ses('2026-11-30', { n: 1 }), ses('2026-11-30', { n: 2 }), ses('2026-11-30', { n: 3 })], q = G2.questsOn('2026-11-30', day);
  check(q.done === 3 && q.points === 15 + 15 + 15 + 15 && G2.questPoints(day) === 60, 'game: quests and the bonus for all three');
  check(G2.questPoints([ses('2026-11-20'), ses('2026-11-20', { n: 1 }), ses('2026-11-20', { n: 2 })]) === 0, 'game: no quest points from before the game');
  const run = (...days) => days.map(d => ses(`2026-12-${String(d).padStart(2, '0')}`)), on = d => new Date(`2026-12-${d}T20:00:00`);
  const a = G2.streak(run(1, 2, 3, 4, 5, 6, 7), on('08'));
  check(a.current === 7 && a.rest === 1 && a.atRisk && !a.doneToday, 'game: seven days earn a rest day');
  const b = G2.streak(run(1, 2, 3, 4, 5, 6, 7, 9), on('09'));
  check(b.current === 8 && b.rest === 0 && b.rested.join() === '2026-12-08' && b.doneToday, 'game: a missed day uses the rest day');
  const c = G2.streak(run(1, 2, 3, 4, 5, 6, 7, 10), on('10'));
  check(c.current === 1 && c.best === 7, 'game: two missed days end it');
  check(G2.findOf(ses('2026-12-01', { actualMinutes: 14 })) === null && G2.findOf(ses('2026-12-01', { focusPercent: 70 })) === null && G2.findOf(ses('2026-11-28')) === null, 'game: finds need 15 focused minutes');
  const got = Array.from({ length: 4000 }, (_, i) => G2.findOf(ses('2026-12-01', { id: `S${i}` }))), share = f => got.filter(f).length / 4000;
  check(Math.abs(share(x => x) - .75) < .03 && Math.abs(share(x => x?.tier === 'rare') - .08) < .02 && Math.abs(share(x => x?.tier === 'uncommon') - .22) < .03, 'game: how often finds come up');
  const p = G2.pace([ses('2026-12-07'), ses('2026-11-30', { n: 1 }), ses('2026-12-05', { n: 2 })], new Date('2026-12-07T12:00:00'));   // Monday
  check(p.now === 30 && p.then === 30 && p.lastWeek === 60, 'game: pace against last week at the same point');
  check(G2.badges([]).every(x => !x.earned) && G2.piece([]).length === 0, 'game: empty history');
  check(G2.challengeState('clean', { minutes: 10, lost: 61 })[0] === 'broken' && G2.challengeState('nopause', { minutes: 26, paused: false })[0] === 'kept' && G2.challengeState('estimate', { minutes: 40, guess: 30 })[0] === 'broken', 'game: challenge status');
  check(G2.DRIVES.length === 8 && new Set(G2.CARDS.map(x => x.id)).size === 24, 'game: eight parts, 24 terms');
}
// Focus sound: the noise colours' spectra, and YouTube links.
{
  const N = await import('../public/js/noise.js');
  const slope = id => { // dB per octave between 250 Hz and 4 kHz, measured from the samples
    const bits = 16, n = 2 ** bits, [l] = N.makeNoise(id, 44100, bits), re = Float64Array.from(l), im = new Float64Array(n);
    N.ifft(re, im);
    const at = c => { let p = 0, w = 0; for (let k = 1; k < n / 2; k++) { const f = (k * 44100) / n; if (f >= c / Math.SQRT2 && f < c * Math.SQRT2) { p += re[k] ** 2 + im[k] ** 2; w++; } } return 10 * Math.log10(p / w); };
    return (at(4000) - at(250)) / 4;
  };
  const want = { white: 0, pink: -3, red: -6, brown: -6, black: -9, blue: 3, purple: 6, violet: 6 };
  check(Object.entries(want).every(([id, x]) => Math.abs(slope(id) - x) < 0.5), 'noise: each colour falls or rises as it should');
  check(['red', 'green', 'blue', 'purple', 'pink', 'brown', 'black', 'white', 'violet', 'grey'].every((x, i) => N.NOISES[i].id === x), 'noise: the ten colours');
  check(Math.abs(20 * Math.log10(N.shape('grey', 63) / N.shape('grey', 1000)) - 26.2) < 0.4 && N.shape('green', 500) > N.shape('green', 4000) * 10 && N.shape('white', 10) === 0, 'noise: grey and green');
  check(N.NOISES.every(({ id }) => N.makeNoise(id, 44100, 15).every(ch => ch.every(x => Math.abs(x) < 0.98))), 'noise: never clips');
  const yt = x => { const y = N.parseYouTube(x); return y && `${y.video}/${y.list}`; }, v = 'M7lc1UVf-VE';
  check([`https://www.youtube.com/watch?v=${v}`, `youtu.be/${v}?si=abc`, `https://youtube.com/live/${v}`, `https://m.youtube.com/shorts/${v}`, `https://music.youtube.com/watch?v=${v}&feature=share`, v, `https://www.youtube-nocookie.com/embed/${v}`].every(x => yt(x) === `${v}/null`)
    && yt('https://www.youtube.com/playlist?list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI') === 'null/PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI' && yt(`https://youtube.com/watch?v=${v}&list=RDabcdefghijk`) === `${v}/RDabcdefghijk`
    && ['', 'hello', 'https://vimeo.com/1', 'https://youtube.com/', 'https://evil.com/watch?v=' + v, 'https://youtube.com.evil.com/watch?v=' + v].every(x => yt(x) === null), 'music: YouTube links');
  check(N.embedURL({ video: v, list: null }).startsWith(`https://www.youtube-nocookie.com/embed/${v}?autoplay=0`) && N.embedURL({ video: null, list: 'PL1234567890' }).includes('/embed/videoseries?') , 'music: the player never starts by itself');
}
// Done several times ("×5"): one reflection each, kept as one entry; the last time checks it off. Same as Times.swift.
{
  const M3 = await import('../public/js/model.js');
  globalThis.window ??= globalThis; globalThis.localStorage ??= { getItem: () => null, setItem() {}, removeItem() {} };
  const { store: st } = await import('../public/js/store.js');
  const words = n => Array.from({ length: n }, (_, i) => `word${i}`).join(' '), t0 = M3.startOfDay(new Date()), dk = M3.dateKey(t0), day = n => M3.addDays(t0, n);
  const put = f => { const t = M3.newTask({ title: 'Problems', ...f }); st.upsertTask(t); return t.id; };
  const occ = (id, x = t0) => M3.makeOccurrence(st.tasks.get(id), x), refl = id => [...st.reflections.values()].filter(r => r.taskID === id);
  const a = put({ times: 5, ...M3.untilDoneFrom(t0) });
  check(occ(a).times === 5 && occ(a).unitsDone === 0 && M3.timesOf({ ...st.tasks.get(a), kind: 'event' }) === 1 && M3.timesOf({ ...st.tasks.get(a), kind: 'bonus' }) === 1, 'times: 5, and never for events or bonus tasks');
  check(!st.completeSome(occ(a), [words(20), words(19)]) && occ(a).unitsDone === 0, 'times: every box needs enough words');
  check(st.completeSome(occ(a), [words(20), words(21)], 30) && occ(a).unitsDone === 2 && !occ(a).done && st.tasks.get(a).timesDone.once === 2, 'times: two at once');
  check(refl(a).length === 1 && refl(a)[0].text.startsWith('1 of 5: word0') && refl(a)[0].text.includes('\n\n2 of 5: word0') && refl(a)[0].units.length === 2, 'times: both in one reflection');
  check(st.tasks.get(a).timeTaken[`${dk}#1`] === 15 && st.tasks.get(a).timeTaken[`${dk}#2`] === 15 && M3.typicalMinutes(st.tasks.get(a)) === 15, 'times: the time is split evenly');
  check(st.complete(occ(a), words(20)) && occ(a).unitsDone === 3 && refl(a).length === 1 && refl(a)[0].text.includes('3 of 5:'), 'times: a plain check-off is one of them');
  check(JSON.stringify(M3.dayCount([occ(a), { times: 1, unitsDone: 1 }, { times: 2, unitsDone: 0, missed: true }])) === '{"done":4,"settled":6,"total":8,"part":0}', 'times: counted with multiplicity');
  st.upsertTask({ ...st.tasks.get(a), startDate: M3.iso(day(2)), dueDate: M3.iso(day(2)) });
  check(occ(a, day(2)).unitsDone === 3, 'times: moving it to another day keeps the count');
  st.upsertTask({ ...st.tasks.get(a), startDate: M3.iso(t0), dueDate: M3.iso(t0) });
  check(st.completeSome(occ(a), [words(20), words(20), words(20)]) && occ(a).done && occ(a).unitsDone === 5 && !st.tasks.get(a).timesDone && refl(a)[0].occurrenceKey === dk && st.reflectionFor(occ(a)) === refl(a)[0], 'times: the last one checks it off (never past the number)');
  check(!st.completeSome(occ(a), [words(20)]), 'times: nothing left to do');
  st.uncomplete(occ(a));
  check(!occ(a).done && occ(a).unitsDone === 4 && refl(a).length === 1, 'times: unchecking takes back the last one');
  st.miss(occ(a), words(20)); check(occ(a).missed && M3.dayCount([occ(a)]).settled === 5, 'times: “didn’t do it” settles the rest'); st.unmiss(occ(a));
  // A repeating habit: each day starts over. An until-done repeat: the count goes with the round, not the day.
  const h = put({ kind: 'habit', times: 3, startDate: M3.iso(day(-3)), recurrence: { frequency: 'daily', interval: 1, weekdays: [], end: { never: {} } } });
  st.complete(occ(h), words(20));
  check(occ(h).unitsDone === 1 && occ(h, day(-1)).unitsDone === 0 && st.tasks.get(h).timesDone[dk] === 1, 'times: a habit starts over each day');
  const w = put({ mode: 'untilDone', times: 3, startDate: M3.iso(day(-2)), recurrence: { frequency: 'daily', interval: 7, weekdays: [], end: { never: {} } } });
  st.complete(occ(w), words(20));
  check(st.tasks.get(w).timesDone[M3.dateKey(day(-2))] === 1 && occ(w).unitsDone === 1 && M3.roundKey(st.tasks.get(w), day(1)) === M3.dateKey(day(-2)), 'times: an until-done round keeps its count from day to day');
  // Focus: 10 points for each time, one of the list, and the +20 only once all of them are done.
  const B = () => false, base = { id: 'S1', startedAt: M3.iso(new Date(Date.now() - 4e6)), endedAt: M3.iso(new Date()), actualMinutes: 25, picked: 1, finished: 0, finishedIds: [], finishedTitles: [], focusPercent: 100, points: 0 };
  const f = put({ times: 3, ...M3.untilDoneFrom(t0) }), ses = id => st.focus.get(id);
  st.saveFocusSession({ ...base, pendingIds: [occ(f).id] });
  st.saveFocusSession({ ...base, id: 'S2', startedAt: M3.iso(new Date()), pendingIds: [occ(f).id] });
  st.completeSome(occ(f), [words(20)]);
  check(ses('S2').points === 15 && ses('S2').finishedIds[0] === `${f}|once#1` && ses('S2').finished === 0 && ses('S2').partialIds.length === 1 && ses('S1').points === 0 && ses('S1').pendingIds.length === 1, 'times: one time done is credited once, to the newest session');
  st.completeSome(occ(f), [words(20), words(20)]);
  check(ses('S1').finishedIds.length === 2 && ses('S1').points === 50 && ses('S1').finished === 1 && !ses('S1').pendingIds, 'times: the session that finishes it gets the +20');
  st.uncomplete(occ(f));
  check(ses('S1').points === 15 && ses('S1').finished === 0 && ses('S1').pendingIds[0] === occ(f).id && ses('S1').partialIds[0] === `${f}|once`, 'times: taking one back takes its points back');
  st.complete(occ(f), words(20)); check(ses('S1').points === 50 && ses('S1').finishedIds.length === 2 && !ses('S1').partialIds, 'times: and doing it again gives them back');
  // An ordinary task waiting in two sessions is credited once.
  const one = put({}); st.saveFocusSession({ ...base, id: 'S3', pendingIds: [occ(one).id] }); st.saveFocusSession({ ...base, id: 'S4', startedAt: M3.iso(new Date()), pendingIds: [occ(one).id] });
  st.complete(occ(one), words(20));
  check(ses('S4').points === 35 && ses('S3').points === 0 && !ses('S3').pendingIds, 'focus points: waiting in two sessions, credited once');
  st.uncomplete(occ(one)); check(ses('S4').points === 0 && ses('S4').pendingIds.length === 1, 'focus points: unchecking puts it back to waiting');
  check(st.reflectionStreak >= 1, 'times: the streak counts each day something was written');

  // Until done by default: due on its day, carried over after it, and not drawn on the days ahead.
  const day0 = M3.newTask({ title: 'x', ...M3.untilDoneFrom(t0) }), late = M3.newTask({ title: 'x', ...M3.untilDoneFrom(day(-2)), startDate: M3.iso(day(-2)) });
  const o0 = M3.makeOccurrence(day0, t0), oL = M3.makeOccurrence(late, t0);
  check(M3.isDayTask(day0) && M3.occurs(day0, t0) && !M3.occurs(day0, day(1)) && M3.countsToday(o0, 0) && !M3.isOngoing(o0) && M3.planSummary(day0) === 'Until done', 'default: an ordinary task on its day');
  check(M3.occurs(late, t0) && M3.countsToday(oL, 0) && M3.isOngoing(oL) && M3.pastDue(late) && !M3.occurs(late, day(1)) && !M3.occurs(late, day(-1)), 'default: carried over, past due, and counted today');
  const ahead = M3.newTask({ ...M3.untilDoneFrom(day(3)), startDate: M3.iso(day(3)) });
  check(!M3.occurs(ahead, t0) && M3.occurs(ahead, day(3)) && !M3.occurs(ahead, day(4)) && M3.untilDoneWeekDay(M3.makeOccurrence(ahead, day(3))), 'default: a later one is on its own day only');
  check(!M3.isDayTask({ ...day0, dueDate: M3.iso(day(4)) }) && !M3.isDayTask(M3.newTask({ mode: 'untilDone' })) && !M3.isDayTask(h && st.tasks.get(w)), 'default: other until-done tasks stay as they were');
  const fu = M3.armFollowUp(M3.newTask({ after: 'Z', mode: 'untilDone', timesDone: { once: 2 } }), 'Z', dk);
  check(fu.dueDate === fu.startDate && !fu.timesDone && M3.countsToday(M3.makeOccurrence(fu, new Date(fu.startDate)), 1), 'default: a follow-up is due the day it comes up');
  check(M3.DEFAULT_SETTINGS.defaultUntilDone === true, 'default: on');

  // Quick focus
  check(M3.quickTitle({ medium: 'paper' }) === 'On paper' && M3.quickTitle({ medium: 'offscreen', title: 'Walk' }) === 'Walk (off screen)' && M3.scoresTime({ mode: 'quick' }) && !M3.scoresTime({ mode: 'sprint' }), 'quick: titles, and its time is scored');
  const q = { ...base, id: 'Q', mode: 'quick', medium: 'paper', picked: 0 }, blocks = M3.focusBlocks([{ ...q, startedAt: M3.iso(M3.dayAt(t0, 600)), endedAt: M3.iso(M3.dayAt(t0, 640)) }], [], t0);
  check(M3.finishScore(q, B) === 0 && blocks[0].title === 'On paper' && blocks[0].kind === 'focus', 'quick: nothing to finish, and on the calendar as focus');
}
// Quick add, tags and moving a task. Same cases as the Swift check (QuickAdd.swift).
{
  const M4 = await import('../public/js/model.js');
  const now = new Date(2026, 11, 1, 10, 0);   // Tuesday, December 1, 2026
  const q = t => { const p = M4.parseQuickAdd(t, now); return [p.title, p.day && M4.dateKey(p.day), p.timeMinutes, p.durationMinutes, p.priority, p.times, p.tags.join(','), ...(p.optional ? ['opt'] : []), ...(p.noDeadline ? ['nd'] : [])].join('|'); };
  const cases = [
    ['Essay outline tomorrow 3pm for 45m !high x3 #school', 'Essay outline|2026-12-02|900|45|1|3|school'],
    ['Call mom at 5', 'Call mom||1020||||'],
    ['Read chapter 3', 'Read chapter 3||||||'],
    ['Lab report friday 9:30am p2 #Chem #lab', 'Lab report|2026-12-04|570||2||chem,lab'],
    ['Pay rent on 12/15', 'Pay rent|2026-12-15|||||'],
    ['Dentist jan 5 at 14:30 for 1h30m', 'Dentist|2027-01-05|870|90|||'],
    ['Plan trip in 3 days !!!', 'Plan trip|2026-12-04|||1||'],
    ['Problems 5x tonight', 'Problems|2026-12-01|1200|||5|'],
    ['Weekly review next week', 'Weekly review|2026-12-07|||||'],
    ['Gym tuesday 7am', 'Gym|2026-12-08|420||||'],
    ['Lunch with Sam at noon today', 'Lunch with Sam|2026-12-01|720||||'],
    ['Do 5x5 squats', 'Do 5x5 squats||||||'],
    ['Submit by 3 dec', 'Submit|2026-12-03|||||'],
    ['Fix bug #42', 'Fix bug||||||42'],
    ['Read Dune someday optional', 'Read Dune|||||||opt|nd'], ['Stretch tomorrow (optional)', 'Stretch|2026-12-02||||||opt'],
    ['Clean garage no deadline #home', 'Clean garage||||||home|nd'],
    ['Report !4', 'Report||||4||'], ['Notes !low', 'Notes||||5||'], ['Draft p5', 'Draft||||5||'], ['Call !medium', 'Call||||3||'],
  ];
  for (const [t, want] of cases) check(q(t) === want, `quick add: ${t} → ${q(t)}`);
  check(M4.parseQuickAdd('Essay tomorrow 3pm !high x3 #school', now).parts.join(' · ') === 'Wed, Dec 2 · 3:00 PM · Priority 1 · 3 times · #school', 'quick add: what it understood');
  check(JSON.stringify(M4.parseTags('school, Lab #reading lab')) === '["school","lab","reading"]' && M4.allTags([{ tags: ['a', 'b'] }, { tags: ['b'] }, { tags: ['c'], archived: true }]).join() === 'b,a', 'tags');
  const day = M4.newTask({ title: 'x', ...M4.untilDoneFrom(now), startDate: M4.iso(M4.startOfDay(now)) }), moved = M4.moveTask(day, M4.addDays(now, 1));
  check(M4.isDayTask(moved) && M4.dateKey(moved.startDate) === '2026-12-02' && M4.dateKey(moved.dueDate) === '2026-12-02' && M4.canMove(day) && !M4.canMove({ ...day, kind: 'habit', recurrence: { frequency: 'daily' } }), 'move: an ordinary task and its due date');
  check(M4.dateKey(M4.nextWeekStart(now)) === '2026-12-07' && M4.dateKey(M4.nextWeekStart(new Date(2026, 11, 7))) === '2026-12-14', 'move: next week starts on Monday');

  // Optional tasks and tasks with no deadline (same cases as the Swift test).
  const t0 = M4.startOfDay(new Date()), on = (d, f) => M4.newTask({ title: 'x', startDate: M4.iso(M4.addDays(t0, d)), ...f });
  const op = on(0, { mode: 'untilDone', dueDate: M4.iso(t0), optional: true, nag: 'strict' });
  check(M4.isOptional(op) && !M4.countsToday(M4.makeOccurrence(op, t0), 0) && M4.nagLevel(op) === 'normal', 'optional: not counted, never nags');
  const opOld = on(-1, { mode: 'untilDone', dueDate: M4.iso(M4.addDays(t0, -1)), optional: true });
  check(!M4.occurs(opOld, t0) && !M4.pastDue(opOld) && !M4.makeOccurrence(opOld, M4.addDays(t0, -1)).overdue && !M4.untilDoneActive(opOld, t0), 'optional: leaves the list after its day');
  const opLater = on(-1, { mode: 'untilDone', dueDate: M4.iso(M4.addDays(t0, 2)), optional: true });
  check(M4.occurs(opLater, t0) && M4.occurs(opLater, M4.addDays(t0, 2)) && !M4.occurs(opLater, M4.addDays(t0, 3)), 'optional: until its due date');
  check(!M4.isOptional(on(0, { kind: 'habit', recurrence: { frequency: 'daily', interval: 1, weekdays: [], end: { never: {} } }, optional: true })), 'habits aren’t optional');
  const nd = on(-3, { mode: 'untilDone' });
  check(M4.isNoDeadline(nd) && M4.occurs(nd, t0) && !M4.countsToday(M4.makeOccurrence(nd, t0), 0) && M4.countsToday(M4.makeOccurrence({ ...nd, urgent: true }, t0), 0), 'no deadline: on the list, counted only if urgent');
  check(M4.planSummary(nd) === 'No deadline' && !M4.pastDue(nd) && !M4.isDayTask(nd), 'no deadline: summary');
  const ndDone = { ...nd, completions: { [M4.dateKey(t0)]: new Date().toISOString() } };
  check(M4.planSummary(ndDone) === 'No deadline · finished' && !M4.occurs(ndDone, M4.addDays(t0, 1)), 'no deadline: done');
  check(M4.parseQuickAdd('Read Dune someday', now).parts.join(' · ') === 'No deadline' && M4.quickAddFields(M4.parseQuickAdd('Stretch optional', now)).optional === true, 'quick add: optional and someday');
}
// Priority 1–5, reminders that fade for tasks with no deadline, and time management (same cases as the Swift test).
{
  const M5 = await import('../public/js/model.js');
  check([['high', 1], ['medium', 3], ['low', 5], ['1', 1], ['4', 4], [undefined, null], ['0', null]].every(([v, n]) => M5.priorityOf({ priority: v }) === n), 'priority: old high, medium and low read as 1, 3 and 5');
  check(M5.isHighPriority({ priority: '2' }) && M5.isHighPriority({ priority: 'high' }) && !M5.isHighPriority({ priority: '3' }) && !M5.isHighPriority({}), 'priority: 1 and 2 are important');
  check(M5.priorityRank({ priority: '1' }) < M5.priorityRank({ priority: 'medium' }) && M5.priorityRank({ priority: 'low' }) < M5.priorityRank({}), 'priority: sort order');

  const t0 = M5.startOfDay(new Date(2026, 0, 5)), nd = M5.newTask({ title: 'x', mode: 'untilDone', startDate: M5.iso(t0) });
  const days = []; for (let d = 0; d <= 60; d++) if (M5.remindsOn(nd, M5.addDays(t0, d))) days.push(d);
  check(days.join() === '0,1,2,3,5,7,9,12,15,19,24,30,37,44,52,60', `fading reminders: the days (${days.join()})`);
  check(M5.fadingGap(30) === 7 && M5.fadingGap(90) === 11 && M5.fadingGap(180) === 17, 'fading reminders: weekly at a month, then slower');
  check(M5.dateKey(M5.fadingReminderDay(nd, M5.addDays(t0, 31))) === M5.dateKey(M5.addDays(t0, 37)) && !M5.remindsOn(nd, M5.addDays(t0, -1)), 'fading reminders: the next one');
  check(M5.remindsOn({ ...nd, urgent: true }, M5.addDays(t0, 4)) && M5.remindsOn({ ...nd, dueDate: M5.iso(M5.addDays(t0, 9)) }, M5.addDays(t0, 4)), 'fading reminders: urgent ones and ones with a deadline remind every day');

  const takers = [{ name: 'Sleep', minutes: 480, per: 'day' }, { name: 'School', minutes: 2100, per: 'week' }, { name: 'Club', minutes: 520, per: 'month' }];
  const dec = new Date(2026, 11, 1), wk = M5.timeSummary(takers, 'week', dec), mo = M5.timeSummary(takers, 'month', dec);
  check(wk.total === 10080 && wk.taken === 3360 + 2100 + 120 && wk.left === 10080 - 5580 && wk.days === 7, 'time: a week');
  check(mo.total === 31 * 1440 && mo.taken === 480 * 31 + 2100 * 31 / 7 + 520 && M5.periodDays('month', new Date(2027, 1, 3)) === 28, 'time: a month has its own number of days');
  check(M5.fmtHours(90) === '1 h 30 min' && M5.fmtHours(-120) === '2 h' && M5.fmtHours(45) === '45 min' && M5.parseHours('1,5') === 90 && M5.parseHours('0') === null && M5.parseHours('x') === null && M5.hoursText(90) === '1.5', 'time: formatting and typing hours');
}
// Pressure modes and onboarding (same cases as the Swift test).
{
  const M6 = await import('../public/js/model.js');
  const d = structuredClone(M6.DEFAULT_SETTINGS);
  check(M6.currentPressure(d)?.id === 'steady' && d.pressureMode === '' && d.defaultNag === 'normal', 'pressure: the defaults are Steady');
  check(M6.PRESSURE_MODES.every(m => M6.currentPressure(M6.applyPressure(d, m.id))?.id === m.id && M6.applyPressure(d, m.id).pressureMode === m.id), 'pressure: each mode matches itself');
  check(M6.currentPressure({ ...M6.applyPressure(d, 'firm'), nudgeIntervalMinutes: 45 }) === null, 'pressure: changed by hand is Custom');
  check(M6.currentPressure({ ...M6.applyPressure(d, 'light'), nudgeIntervalMinutes: 90 })?.id === 'light' && M6.currentPressure({ ...d, defaultNagEvery: 30 })?.id === 'steady', 'pressure: settings that don’t apply are ignored');
  check(M6.currentPressure({ ...M6.applyPressure(d, 'firm'), nudgeChannels: ['banner', 'notification'] })?.id === 'firm', 'pressure: channel order doesn’t matter');
  const max = M6.applyPressure({ ...d, minReflectionWords: 40, blockedSites: ['youtube.com'], defaultUntilDone: false }, 'maximum');
  check(max.minReflectionWords === 40 && max.blockedSites.join() === 'youtube.com' && max.defaultUntilDone === false && max.blockDuringFocus && max.defaultNag === 'pushy' && max.defaultNagEvery === 5, 'pressure: a mode changes only its own settings');
  check([[[0, 0, 0, 0], 'light'], [[1, 1, 0, 0], 'light'], [[1, 1, 1, 0], 'steady'], [[2, 1, 1, 1], 'steady'], [[2, 2, 2, 0], 'firm'], [[2, 2, 2, 2], 'firm'], [[3, 3, 3, 0], 'maximum'], [[3, 3, 3, 3], 'maximum'], [[], 'firm']]
    .every(([a, id]) => M6.pressureSuggestion(a) === id) && M6.PRESSURE_QUESTIONS.every(q => q.answers.length === 4), 'pressure: the questions suggest a mode');
  const firm = M6.applyPressure(d, 'firm');
  check(M6.nagDefaults(firm).nag === 'persistent' && M6.nagDefaults(firm).nagEvery === 10 && !M6.nagDefaults(d).nag, 'pressure: new tasks keep after you as the mode says');
  check(!M6.nagDefaults(firm, { kind: 'event' }).nag && !M6.nagDefaults(firm, { kind: 'habit' }).nag && !M6.nagDefaults(firm, { channels: [] }).nag && !M6.nagDefaults(firm, { nag: 'strict' }).nag, 'pressure: not for events, habits, silent tasks or a level already chosen');
  check(M6.nagLevel(M6.newTask({ title: 'x', ...M6.nagDefaults(M6.applyPressure(d, 'maximum')) })) === 'pushy', 'pressure: a new task under Maximum is Pushy');
}
// To-do lists: a list holds tasks and habits by ID (same cases as the Swift test).
{
  const M7 = await import('../public/js/model.js');
  const today = M7.startOfDay(new Date()), day = n => M7.iso(M7.addDays(today, n)), key = n => M7.dateKey(M7.addDays(today, n));
  const daily = { frequency: 'daily', interval: 1, weekdays: [], end: { never: {} } };
  const mk = f => M7.newTask({ kind: 'task', ...f });
  const late = mk({ title: 'Late', startDate: day(-2) }), now = mk({ title: 'Now', startDate: day(0) }), soon = mk({ title: 'Soon', startDate: day(3) });
  const ongoing = mk({ title: 'Ongoing', startDate: day(-1), mode: 'untilDone' });
  const finished = mk({ title: 'Finished', startDate: day(-1), completions: { [key(-1)]: M7.iso(new Date()) } });
  const waiting = mk({ title: 'Waiting', after: now.id });
  const habit = mk({ title: 'Practice', kind: 'habit', habit: { style: 'build' }, recurrence: daily, startDate: day(-5) });
  const weekly = mk({ title: 'Weekly', kind: 'habit', habit: { style: 'build' }, recurrence: { ...daily, frequency: 'weekly', weekdays: [M7.weekday(M7.addDays(today, 2))] }, startDate: day(-10) });
  const event = mk({ title: 'Class', kind: 'event', startDate: day(0), timeMinutes: 600 });
  const tasks = new Map([late, now, soon, ongoing, finished, waiting, habit, weekly, event].map(t => [t.id, t]));
  const list = M7.newList({ title: 'Chemistry', taskIDs: [soon.id, habit.id, now.id, 'GONE', late.id, event.id, ongoing.id, finished.id, waiting.id, weekly.id, now.id] });
  const s = M7.listSections(list, tasks);
  check(s.habits.map(h => h.task.title).join() === 'Practice,Weekly' && s.habits[0].occ && M7.sameDay(s.habits[0].occ.day, today) && s.habits[1].occ === null, 'lists: habits, with today’s item when they come up today');
  check(s.open.map(e => e.task.title).join() === 'Late,Now,Ongoing,Soon' && s.open[0].occ.overdue && M7.sameDay(s.open[2].occ.day, today) && M7.sameDay(s.open[3].occ.day, M7.addDays(today, 3)), 'lists: open tasks once each, overdue first, then by day');
  check(s.done.map(e => e.task.title).join() === 'Finished' && s.waiting.map(e => e.task.title).join() === 'Waiting', 'lists: finished and not-yet-scheduled tasks');
  check(![...s.habits, ...s.open, ...s.done, ...s.waiting].some(e => e.task.kind === 'event'), 'lists: events and missing tasks are left out');
  check(M7.listLeft(list, tasks) === 5, 'lists: what is left (4 open tasks and 1 habit due today)');
  const done = { ...habit, completions: { [key(0)]: M7.iso(new Date()) } };
  check(M7.listLeft(list, new Map([...tasks, [habit.id, done]])) === 4, 'lists: a habit done today is not left');
  const a = M7.newList({ title: 'A', taskIDs: [now.id, soon.id] }), b = M7.newList({ title: 'B', taskIDs: [late.id] });
  const moved = M7.moveToList([a, b], now.id, b.id);
  check(moved.length === 2 && moved.find(l => l.id === a.id).taskIDs.join() === soon.id && moved.find(l => l.id === b.id).taskIDs.join() === `${late.id},${now.id}`, 'lists: moving a task takes it out of the other list');
  check(M7.moveToList([a, b], now.id, a.id).length === 0 && M7.moveToList([a, b], now.id, null).map(l => l.id).join() === a.id, 'lists: no change, and taking it out of every list');
  check(M7.listOfTask([a, b], late.id)?.id === b.id && M7.listOfTask([{ ...b, archived: true }], late.id) === null && M7.listOfTask([a, b], 'X') === null, 'lists: which list a task is in');
}
{ // Blocked and allowed websites (same cases as SiteRules in the Swift tests)
  const M8 = await import('../public/js/model.js');
  for (const [host, b, a, want, name] of [
  ['youtube.com', ['youtube.com'], [], 'youtube.com', 'a blocked site'],
  ['m.youtube.com', ['youtube.com'], [], 'youtube.com', 'its subdomains are blocked too'],
  ['music.youtube.com', ['youtube.com'], ['music.youtube.com'], '', 'an allowed subdomain opens'],
  ['www.music.youtube.com', ['youtube.com'], ['music.youtube.com'], '', 'and its own subdomains'],
  ['youtube.com', ['youtube.com'], ['music.youtube.com'], 'youtube.com', 'the rest of the site stays blocked'],
  ['notyoutube.com', ['youtube.com'], [], '', 'a different site that ends the same way is not blocked'],
  ['YouTube.com', [' YouTube.com '], [], 'youtube.com', 'capitals and spaces'],
  ['reddit.com', ['youtube.com'], ['reddit.com'], '', 'an allowed site that was never blocked'],
]) check(M8.siteBlocked(host, b, a) === want, `sites: ${name}`);
  check(M8.siteDomain('https://www.Music.YouTube.com/watch?v=1') === 'music.youtube.com' && M8.siteDomain('hello') === '' && M8.siteDomain('music.youtube.com') === 'music.youtube.com', 'sites: a domain from what was typed');
  // Habits that haven't come up in over a month are left off the Habits page (yearly and the like never are).
  const T = d('2026-12-17'), hab = (start, rec, extra = {}) => Object.assign(task(start, rec), extra);
  const until = day => ({ onDate: { _0: iso(d(day)) } });
  for (const [h, want, name] of [
    [hab('2026-10-01', { frequency: 'daily' }), false, 'a daily habit still going'],
    [hab('2026-09-01', { frequency: 'daily', end: until('2026-10-31') }), true, 'one that ended over a month ago'],
    [hab('2026-09-01', { frequency: 'daily', end: until('2026-11-20') }), false, 'one that ended within the month'],
    [hab('2026-10-01', { frequency: 'none' }, { kind: 'habit' }), true, 'a one-time habit from over a month ago'],
    [hab('2026-12-01', { frequency: 'none' }, { kind: 'habit' }), false, 'a one-time habit from this month'],
    [hab('2025-03-01', { frequency: 'yearly' }), false, 'a yearly habit'],
    [hab('2026-01-05', { frequency: 'monthly', interval: 2, end: until('2026-06-01') }), false, 'every 2 months counts as less often than monthly'],
    [hab('2026-09-01', { frequency: 'daily', end: until('2026-10-31') }, { completions: { '2026-12-01': iso(T) } }), false, 'checked off within the month'],
    [hab('2026-11-02', { frequency: 'weekly', weekdays: [2] }, { skipped: ['2026-11-23', '2026-11-30', '2026-12-07', '2026-12-14'] }), false, 'skipped days still count as coming up'],
    [hab('2026-09-01', { frequency: 'daily' }, { kind: 'bonus' }), false, 'a bonus task is never a habit'],
  ]) check(M8.habitDormant(h, T) === want, `quiet habits: ${name}`);
  const endOn = day => hab('2026-01-01', { frequency: 'daily', end: until(day) });
  check(!M8.habitDormant(endOn('2026-02-28'), d('2026-03-31')) && M8.habitDormant(endOn('2026-02-27'), d('2026-03-31')), 'quiet habits: a month before Mar 31 is Feb 28');
}
// Partly done: a longer task done a part at a time, each with its own reflection, kept as one entry. Same as Parts.swift.
{
  const M9 = await import('../public/js/model.js'), { store: st } = await import('../public/js/store.js');
  const words = Array.from({ length: 20 }, (_, i) => `word${i}`).join(' '), t0 = M9.startOfDay(new Date()), dk = M9.dateKey(t0), day = n => M9.addDays(t0, n);
  const put = f => { const t = M9.newTask({ title: 'Calculus', ...f }); st.upsertTask(t); return t.id; };
  const get = id => st.tasks.get(id), occ = (id, x = t0) => M9.makeOccurrence(get(id), x), refl = id => [...st.reflections.values()].filter(r => r.taskID === id);
  const daily = { frequency: 'daily', interval: 1, weekdays: [], end: { never: {} } }, today = M9.untilDoneFrom(t0);
  const size = { of: 24, unit: 'problems' }, a = put({ ...today });
  check(M9.canDoPart(get(a)) && !M9.canDoPart({ ...get(a), kind: 'event' }) && !M9.canDoPart({ ...get(a), kind: 'bonus' }) && !M9.canDoPart({ ...get(a), times: 3 }), 'parts: tasks and habits, not events, bonus tasks or ×N');
  check(M9.progressLabel(occ(a)) === null && !st.completePart(occ(a), 40, {}, 'too short') && !st.completePart(occ(a), 0, {}, words) && !get(a).part, 'parts: needs a reflection and a number');
  check(st.completePart(occ(a), 40, {}, words, 25) && occ(a).partDone === 40 && !occ(a).done && M9.progressLabel(occ(a)) === '40%' && M9.partAt(get(a), t0) instanceof Date, 'parts: 40% done and still open');
  check(refl(a).length === 1 && refl(a)[0].text === `40%: ${words}` && refl(a)[0].inParts && refl(a)[0].outcome === 'part' && !M9.hasHistory(get(a)), 'parts: a reflection of its own');
  const n = M9.dayCount([occ(a), { times: 1, unitsDone: 1, resolved: true }]);
  check(n.done === 1 && n.total === 2 && n.settled === 1 && Math.abs(n.part - 0.4) < 1e-9, 'parts: the ring moves, the counts do not');
  check(st.completePart(occ(a), 12, size, words, 40) && occ(a).partDone === 12 && M9.progressLabel(occ(a)) === '12 of 24 problems' && get(a).part.done.once.join() === '10,12' && M9.partMinutes(get(a), t0) === 65, 'parts: from a percentage to a count');
  check(refl(a).length === 1 && refl(a)[0].text === `40%: ${words}\n\n12 of 24 problems: ${words}` && refl(a)[0].units.length === 2, 'parts: kept as one entry');
  check(!occ(a, day(1)).done && occ(a, day(1)).partDone === 12, 'parts: an until-done task keeps its progress from day to day');
  st.takeBackPart(occ(a));
  check(occ(a).partDone === 10 && M9.partMinutes(get(a), t0) === 25 && M9.partAt(get(a), t0) === null && refl(a)[0].units.length === 2, 'parts: taking the last one back');
  check(st.completePart(occ(a), 8, size, words) && occ(a).partDone === 8, 'parts: a lower number than before is allowed');
  check(st.completePart(occ(a), 24, size, words, 15) && occ(a).done && get(a).timeTaken[dk] === 40 && refl(a).length === 1 && !refl(a)[0].outcome && refl(a)[0].inParts && refl(a)[0].text.endsWith(`\n\nThe rest: ${words}`) && refl(a)[0].occurrenceKey === dk, 'parts: all of it checks it off, with the times added up');
  check(M9.progressLabel(occ(a)) === null && M9.dayCount([occ(a)]).part === 0, 'parts: nothing left to show once done');
  st.uncomplete(occ(a)); check(!occ(a).done && occ(a).partDone === 8 && get(a).part, 'parts: unchecking goes back to partly done');
  const b = put({ ...today }); st.completePart(occ(b), 50, {}, words, 30); st.complete(occ(b), words, 20);
  check(occ(b).done && get(b).timeTaken[dk] === 50 && refl(b).length === 1 && refl(b)[0].text === `50%: ${words}\n\nThe rest: ${words}`, 'parts: a plain check-off finishes the rest');
  // A habit starts over each day.
  const h = put({ kind: 'habit', startDate: M9.iso(day(-3)), recurrence: daily }); st.completePart(occ(h), 30, {}, words);
  check(occ(h).partDone === 30 && occ(h, day(-1)).partDone === 0, 'parts: a habit starts over each day');
  // How much there is.
  const p = (t, of, unit) => M9.setPartSize(t, of, unit).part, some = { part: { done: { once: [30, 60] } } };
  check(p({}, null) === undefined && p({}, 1) === undefined && JSON.stringify(p({}, 24, ' pages ')) === '{"of":24,"unit":"pages"}' && JSON.stringify(p({ part: { of: 24, unit: 'pages' } }, null)) === '{}' && p({}, 1e6).of === M9.MAX_PART, 'parts: setting how much there is');
  check(p(some, 24).done.once.join() === '7,14' && p({ part: { of: 24, done: { once: [6, 12] } } }, null).done.once.join() === '25,50' && p({ part: { of: 24, done: { once: [6, 12] } } }, 10).done.once.join() === '6,9', 'parts: progress carries over');
  check(M9.partGuess(100, 0) === 50 && M9.partGuess(100, 40) === 70 && M9.partGuess(24, 12) === 18 && M9.partGuess(24, 23) === 23 && M9.partGuess(2, 0) === 1 && M9.rescalePart(1, 100, 24) === 1 && M9.rescalePart(99, 100, 24) === 23, 'parts: where the form starts');
  const old = M9.addPart({ ...M9.newTask({ kind: 'habit', recurrence: daily }), part: { done: { '2020-01-01': [10] }, at: { '2020-01-01': 'x' } } }, t0, 20);
  check(Object.keys(old.part.done).join() === dk && Object.keys(old.part.at).join() === dk, 'parts: old rounds are dropped');
  const f = M9.armFollowUp({ ...get(a), after: 'Z' }, 'Z', dk);
  check(JSON.stringify(f.part) === '{"of":24,"unit":"problems"}' && JSON.stringify(M9.armFollowUp({ ...get(b), after: 'Z' }, 'Z', dk).part) === '{}' && M9.freshPart(get(b)).part === undefined, 'parts: a follow-up or a copy starts with nothing done');
  // Reminders rest until tomorrow after a part of something that isn't due today.
  const later = M9.newTask({ mode: 'untilDone', startDate: M9.iso(day(-2)), dueDate: M9.iso(day(5)) }), did = (t, at = new Date()) => M9.addPart(t, t0, 30, null, at);
  check(M9.remindsOn(later, t0) && !M9.remindsOn(did(later), t0) && M9.remindsOn(did(later), day(1)) && M9.remindsOn(did(later, day(-1)), t0), 'parts: reminders rest for the day');
  check(M9.remindsOn(did(M9.newTask({ ...today })), t0) && M9.remindsOn(did({ ...later, urgent: true }), t0), 'parts: but not for something due today or urgent');
  // Focus: the points for finishing it come when it is finished.
  const g = put({ ...today }), now = new Date();
  st.saveFocusSession({ id: 'P1', startedAt: M9.iso(new Date(+now - 4e6)), endedAt: M9.iso(now), actualMinutes: 25, picked: 1, finished: 0, finishedIds: [], finishedTitles: [], focusPercent: 100, points: 0, pendingIds: [occ(g).id] });
  st.completePart(occ(g), 50, {}, words); const s1 = st.focus.get('P1');
  check(!s1.pendingIds?.length && !s1.finishedIds.length && s1.finished === 0, 'parts: a part does not finish it in a focus session');
}
// The server puts back progress that an app from before parts leaves out.
{
  const { mkdtempSync, rmSync } = await import('node:fs'), { tmpdir } = await import('node:os'), { join } = await import('node:path'), { spawnSync } = await import('node:child_process');
  const dir = mkdtempSync(join(tmpdir(), 'cadence-parts-'));
  const code = `import * as D from ${JSON.stringify(new URL('../server/db.js', import.meta.url).href)};
    await D.ready();
    await D.db.execute({ sql: 'INSERT INTO users (id, username, password_hash, created_at) VALUES (?, ?, ?, 0)', args: ['u1', 'u1', 'x'] });
    const id = 'AAAAAAAA-0000-4000-8000-000000000001', at = Date.now(), save = async (n, data, extra) => { await D.sync('u1', 0, [{ kind: 'task', id, updatedAt: at + n, data, ...extra }]); const r = await D.sync('u1', 0, []); return r.changes.find(c => c.id === id); };
    const part = { of: 24, done: { once: [12] } }, out = [];
    await save(0, { id, title: 'A', part });
    out.push((await save(1, { id, title: 'B' })).data);
    out.push((await save(2, { id, title: 'C', part: {} })).data);
    out.push((await save(3, { id, title: 'D' })).data);
    out.push(Boolean((await save(4, null, { deleted: true })).deleted));
    console.log('RESULT' + JSON.stringify(out));`;
  const r = spawnSync(process.execPath, ['--input-type=module', '-e', code], { cwd: dir, encoding: 'utf8', env: { ...process.env, TURSO_DATABASE_URL: `file:${join(dir, 't.db')}`, TURSO_AUTH_TOKEN: '' } });
  const out = JSON.parse(r.stdout.match(/RESULT(.*)/)?.[1] ?? 'null');
  if (!out) console.log((r.stderr || r.stdout).slice(0, 800));
  check(out?.[0].title === 'B' && out[0].part?.done.once[0] === 12 && JSON.stringify(out[1].part) === '{}' && out[2].title === 'D' && JSON.stringify(out[2].part) === '{}' && out[3], 'parts: an older app does not wipe the progress');
  rmSync(dir, { recursive: true, force: true });
}
console.log(fail ? `${fail} failed` : 'all passed');
process.exit(fail ? 1 : 0);
