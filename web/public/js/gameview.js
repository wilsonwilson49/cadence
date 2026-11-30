// What the focus game (game.js) looks like: the quests and pickers around a session, and Focus › Progress.
import * as M from './model.js';
import * as G from './game.js';

export function gameViews({ store, ui, ic, esc }) {
  const off = id => (store.settings.focusDrivesOff || []).includes(id);
  const goals = () => store.settings.focusGoals || [];
  const goalTitle = id => goals().find(g => g.id === id)?.title ?? '';
  const ICON = { meaning: 'pin', accomplishment: 'star', creativity: 'layers', ownership: 'music', social: 'people', scarcity: 'timer', curiosity: 'cards', avoidance: 'flame' };
  const dur = m => (m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m} min`);
  const plural = (n, w) => `${n} ${w}${n === 1 ? '' : 's'}`;
  const bar = (v, t, cls = '') => `<div class="progress ${cls}"><div style="width:${Math.round(100 * Math.min(1, v / Math.max(1, t)))}%"></div></div>`;

  /** Today's three quests. */
  function quests() {
    if (off('scarcity')) return '';
    const now = new Date(), q = G.questsOn(M.dateKey(now), store.focusSessions), h = 24 - now.getHours();
    return `<div class="card pad stack" style="gap:10px"><div class="section-title" style="margin:0">${ic('timer')}Today’s quests <span class="count">${q.done} of 3</span>
        <span class="small muted" style="font-weight:400">${q.done === 3 ? `all done · +${q.points} points` : `gone at midnight, in ${plural(h, 'hour')} · all three give +${G.QUEST_ALL}`}</span></div>
      <div class="quests">${q.quests.map(x => `<div class="quest ${x.done ? 'done' : ''}"><div class="row nowrap" style="gap:8px"><span class="grow">${x.done ? `${ic('check')} ` : ''}${x.title}</span><b>+${x.points}</b></div>
        ${bar(x.value, x.target, x.done ? 'ok' : '')}<div class="tiny muted">${x.value} of ${x.target}</div></div>`).join('')}</div></div>`;
  }

  /** The streak, for the level card, and what midnight would do to it. */
  function streakLine() {
    const st = G.streak(store.focusSessions);
    return off('avoidance') ? '' : `${plural(st.current, 'day')} in a row${st.rest ? ` · ${plural(st.rest, 'rest day')} kept` : ''}`;
  }
  function streakNotice() {
    const st = G.streak(store.focusSessions);
    if (off('avoidance') || !st.atRisk || new Date().getHours() < 17) return '';
    return `<div class="callout small"><span>${ic('flame')}</span><div class="grow">There is no session yet today. At midnight ${st.rest ? `a rest day is used, and the streak of ${plural(st.current, 'day')} goes on.` : `the streak of ${plural(st.current, 'day')} ends.`}</div></div>`;
  }

  /** Goal and challenge, picked before a session. `work`: one task (two more challenges fit). */
  function pickers(work) {
    const cur = store.settings.focusGoal || '', list = G.CHALLENGES.filter(c => work || !c.work);
    const goal = off('meaning') ? '' : `<label class="field" style="max-width:340px"><span>This session is for</span>
      <select class="input" data-game="goal"><option value="">No goal</option>${goals().map(g => `<option value="${esc(g.id)}" ${g.id === cur ? 'selected' : ''}>${esc(g.title)}</option>`).join('')}<option value="+">New goal…</option></select></label>`;
    const ch = off('creativity') ? '' : `<div><div class="small" style="font-weight:600;margin-bottom:6px">Challenge <span class="muted" style="font-weight:400">optional, for extra points</span></div>
      <div class="chips">${list.map(c => `<button type="button" class="btn sm ${ui.challenge === c.id ? 'primary' : ''}" data-act="game-challenge" data-id="${c.id}" title="${c.detail}" aria-pressed="${ui.challenge === c.id}">${c.title} +${c.points}</button>`).join('')}</div>
      ${ui.challenge && list.some(c => c.id === ui.challenge) ? `<div class="small muted" style="margin-top:6px">${list.find(c => c.id === ui.challenge).detail}
        ${ui.challenge === 'estimate' ? `<span class="row" style="gap:6px;margin-top:6px">Guess <input class="input" type="number" min="1" max="${M.FOCUS_MAX_MINUTES}" style="width:80px" value="${ui.guess || ''}" data-game="guess" placeholder="usual"> minutes <span class="tiny">(left empty, it is the time the task usually takes)</span></span>` : ''}</div>` : ''}</div>`;
    return goal || ch ? `<div class="card pad stack" style="gap:12px">${goal}${ch}</div>` : '';
  }

  /** While a session runs: what it's for, and how the challenge stands. */
  function running(f, state) {
    const c = G.CHALLENGES.find(x => x.id === f.challenge), t = goalTitle(f.goal);
    if (!t && !c) return '';
    const [st, words] = c ? G.challengeState(c.id, state) : [];
    return `<div class="row small" style="gap:14px">${t ? `<span>${ic('pin')} For <b>${esc(t)}</b></span>` : ''}
      ${c ? `<span class="ch-state ${st}" data-challenge>${ic(st === 'broken' ? 'x' : st === 'kept' ? 'check' : 'layers')} ${c.title} +${c.points}: ${words}</span>` : ''}</div>`;
  }

  /** After a session: the challenge, quests it finished, and what it turned up. */
  function outcome(r) {
    const out = [], c = M.challengeOf(r), sessions = store.focusSessions, key = M.dateKey(new Date(r.startedAt));
    if (c) out.push(M.challengeMet(r) ? `<div class="small green">${ic('check')} Challenge kept: ${c.title}, +${c.points} points</div>`
      : r.challenge === 'estimate' && (r.pendingIds || []).length ? `<div class="small muted">The estimate of ${dur(r.guess)} counts once the task is checked off (it took ${dur(r.actualMinutes)}).</div>`
        : `<div class="small muted">Challenge not kept: ${c.title}</div>`);
    if (!off('scarcity')) {
      const before = G.questsOn(key, sessions.filter(s => s.id !== r.id)).quests, after = G.questsOn(key, sessions).quests;
      for (const q of after) if (q.done && !before.find(b => b.id === q.id)?.done) out.push(`<div class="small green">${ic('check')} Quest done: ${q.title}, +${q.points} points</div>`);
    }
    const find = off('curiosity') ? null : G.findOf(r);
    if (find) out.push(ui.revealed?.has(r.id) ? cardTile(find, G.collection(sessions).get(find.id) || 1, true)
      : `<button class="btn sm" style="margin-top:6px" data-act="game-reveal" data-id="${esc(r.id)}">${ic('cards')} This session turned something up. Show it</button>`);
    return out.join('');
  }

  const cardTile = (c, n, big = false) => `<div class="gcard ${c.tier} ${n ? '' : 'missing'} ${big ? 'big' : ''}" title="${n ? esc(c.text) : 'Not found yet'}"><b>${n ? c.title : '?'}</b>
    <span class="tiny">${G.TIERS[c.tier].title}${G.TIERS[c.tier].points ? ` · +${G.TIERS[c.tier].points}` : ''}${n > 1 ? ` · ×${n}` : ''}</span>${big ? `<span class="small">${esc(c.text)}</span>` : ''}</div>`;

  // Octalysis order, clockwise from the top: the drives on top are about reward, the ones at the bottom about urgency.
  const RING = [0, 2, 4, 6, 7, 5, 3, 1];
  function octagon() {
    const levels = G.driveLevels(store.focusSessions), R = 96, pt = (i, r) => { const a = -Math.PI / 2 + (i * Math.PI) / 4; return [170 + r * Math.cos(a), 140 + r * Math.sin(a)]; };
    const poly = r => RING.map((_, i) => pt(i, typeof r === 'function' ? r(i) : r).map(x => x.toFixed(1)).join(',')).join(' ');
    return `<svg class="octagon" viewBox="0 0 340 280" role="img" aria-label="${RING.map(d => `${G.DRIVES[d].title} ${Math.round(levels[d] * 100)}%`).join(', ')}">
      ${[1, .66, .33].map(k => `<polygon class="grid" points="${poly(R * k)}"/>`).join('')}
      ${RING.map((_, i) => { const [x, y] = pt(i, R); return `<line class="grid" x1="170" y1="140" x2="${x}" y2="${y}"/>`; }).join('')}
      <polygon class="shape" points="${poly(i => (off(G.DRIVES[RING[i]].id) ? 0 : Math.max(4, R * levels[RING[i]])))}"/>
      ${RING.map((d, i) => { const [x, y] = pt(i, R + 16); return `<text x="${x}" y="${y + 4}" text-anchor="${Math.abs(x - 170) < 8 ? 'middle' : x < 170 ? 'end' : 'start'}" class="${off(G.DRIVES[d].id) ? 'off' : ''}">${G.DRIVES[d].title}</text>`; }).join('')}</svg>`;
  }

  /** The piece as a staff; long ones scroll sideways. */
  function staff(notes) {
    const y = step => 74 - step * 4.5, w = 30 + notes.reduce((n, x) => n + 16 + x.beats * 8, 0) + 14;
    let x = 30;
    const heads = notes.map((n, i) => {
      const cx = x, cy = y(n.step), open = n.beats >= 2, up = n.step < 6;
      x += 16 + n.beats * 8;
      const ledger = n.step <= 0 ? `<line class="ink thin" x1="${cx - 9}" y1="${y(0)}" x2="${cx + 9}" y2="${y(0)}"/>` : n.step >= 12 ? `<line class="ink thin" x1="${cx - 9}" y1="${y(12)}" x2="${cx + 9}" y2="${y(12)}"/>` : '';
      const stem = n.beats < 4 ? `<line class="ink" x1="${cx + (up ? 5 : -5)}" y1="${cy}" x2="${cx + (up ? 5 : -5)}" y2="${cy + (up ? -26 : 26)}"/>` : '';
      return `<g data-note="${i}" class="note">${ledger}<ellipse cx="${cx}" cy="${cy}" rx="5.6" ry="4" transform="rotate(-18 ${cx} ${cy})" class="${open ? 'open' : 'full'}"/>${stem}${n.beats === 3 ? `<circle cx="${cx + 10}" cy="${cy - 2}" r="1.6" class="full"/>` : ''}
        <title>${esc(M.fmtDay(new Date(n.at), { weekday: 'short', month: 'short', day: 'numeric' }))}</title></g>`;
    }).join('');
    return `<div class="staff-wrap"><svg class="staff" width="${w}" height="104" viewBox="0 0 ${w} 104">${[2, 4, 6, 8, 10].map(s => `<line class="ink thin" x1="4" y1="${y(s)}" x2="${w - 4}" y2="${y(s)}"/>`).join('')}
      <line class="ink" x1="4" y1="${y(10)}" x2="4" y2="${y(2)}"/><line class="ink" x1="${w - 4}" y1="${y(10)}" x2="${w - 4}" y2="${y(2)}"/>${heads}</svg></div>`;
  }

  let audio = null;
  /** Plays the piece, lighting up each note. A second press stops it. */
  function play(button) {
    if (audio) { audio.stop(); return; }
    const ctx = new (window.AudioContext || window.webkitAudioContext)(), notes = G.piece(store.focusSessions), timers = [];
    let t = ctx.currentTime + 0.06;
    const light = i => { document.querySelectorAll('.note.on').forEach(n => n.classList.remove('on')); const n = document.querySelector(`[data-note="${i}"]`); n?.classList.add('on');
      const w = n?.closest('.staff-wrap'); if (w) w.scrollLeft = Math.max(0, n.getBBox().x - w.clientWidth / 2); };
    const stop = () => { timers.forEach(clearTimeout); ctx.close(); audio = null; document.querySelectorAll('.note.on').forEach(n => n.classList.remove('on')); document.querySelectorAll('[data-act="game-play"]').forEach(b => { b.innerHTML = `${ic('play')} Play`; }); };
    notes.forEach((n, i) => {
      const len = n.beats * 0.26, o = ctx.createOscillator(), g = ctx.createGain();
      o.type = 'triangle'; o.frequency.value = 440 * 2 ** ((n.midi - 69) / 12);
      g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(0.22, t + 0.02); g.gain.exponentialRampToValueAtTime(0.001, t + len + 0.25);
      o.connect(g).connect(ctx.destination); o.start(t); o.stop(t + len + 0.3);
      timers.push(setTimeout(() => light(i), (t - ctx.currentTime) * 1000));
      t += len;
    });
    timers.push(setTimeout(stop, (t - ctx.currentTime + 0.4) * 1000));
    audio = { stop };
    button.innerHTML = `${ic('pause')} Stop`;
  }

  /** Focus › Progress: the octagon and one section per drive. */
  function progress() {
    const all = store.focusSessions, now = new Date(), levels = G.driveLevels(all, now);
    const section = (id, html) => {
      const i = G.DRIVES.findIndex(d => d.id === id), d = G.DRIVES[i];
      return off(id) ? '' : `<div class="card pad stack" style="gap:12px" id="drive-${id}"><div class="row nowrap" style="align-items:flex-start"><div class="grow"><div class="section-title" style="margin:0">${ic(ICON[id])}${d.thing}
          <span class="small muted" style="font-weight:400">${d.sub} · ${Math.round(levels[i] * 100)}%</span></div><div class="small muted">${d.text}</div></div>
        <button class="btn ghost sm" data-act="game-drive" data-id="${id}" title="Hide this part of the game">Hide</button></div>${html}</div>`;
    };
    const gm = G.goalMinutes(all), b = G.badges(all, now), col = G.collection(all), notes = G.piece(all), p = G.pace(all, now), st = G.streak(all, now);
    const diff = p.now - p.then, week = [...Array(7)].map((_, i) => { const d = M.addDays(now, i - 6), k = M.dateKey(d); return [d, k < G.GAME_SINCE ? { done: 0, points: 0 } : G.questsOn(k, all)]; });
    const days = new Set(all.map(s => M.dateKey(new Date(s.startedAt)))), rested = new Set(st.rested);
    const finds = all.map(s => [s, G.findOf(s)]).filter(x => x[1]).slice(0, 5);
    const hidden = G.DRIVES.filter(d => off(d.id));
    return `<div class="card pad game-top"><div>${octagon()}</div><div class="stack" style="gap:8px;min-width:0">
        <div class="section-title" style="margin:0">${ic('target')}Eight drives</div>
        <div class="small muted">The game follows the Octalysis framework by Yu-kai Chou, which sorts what keeps people going into eight drives. Each drive here has one feature, and the shape shows how much each has been in use over the last 30 days. The upper ones work by reward and the lower ones by urgency, so a shape that leans to the top is the one to aim for.</div>
        <div class="small muted">Everything is worked out from your sessions. Any part can be hidden.</div>
        ${hidden.length ? `<div class="chips">${hidden.map(d => `<button class="btn sm" data-act="game-drive" data-id="${d.id}">${ic('plus')} Show ${d.thing.toLowerCase()}</button>`).join('')}</div>` : ''}</div></div>
      ${section('meaning', `${goals().length ? goals().map(g => `<div class="row"><span class="grow ellipsis">${g.id === store.settings.focusGoal ? `${ic('pin')} ` : ''}${esc(g.title)}</span><b>${dur(gm.get(g.id) || 0)}</b>
          ${g.id === store.settings.focusGoal ? '<span class="tiny muted">current</span>' : `<button class="btn sm" data-act="game-goal" data-id="${esc(g.id)}">Make current</button>`}<button class="btn ghost sm icon" data-act="game-goal-del" data-id="${esc(g.id)}" title="Remove this goal (its sessions keep their time)">${ic('x')}</button></div>`).join('') : '<div class="small muted">There are no goals yet.</div>'}
          <form class="row nowrap" data-form="focus-goal"><input class="input grow" name="title" maxlength="80" placeholder="A goal, such as: get ready for the chemistry olympiad" autocomplete="off"><button class="btn">${ic('plus')} Add</button></form>`)}
      ${section('accomplishment', `<div class="badges">${b.map(x => `<div class="gbadge ${x.earned ? 'earned' : ''}" title="${esc(x.text)}"><span class="gb-ic">${ic(x.earned ? 'star-fill' : 'star')}</span><b>${x.title}</b><span class="tiny muted">${x.text}</span>${x.earned ? '<span class="tiny green">earned</span>' : `${bar(x.value, x.target)}<span class="tiny muted">${x.value} of ${x.target}</span>`}</div>`).join('')}</div>`)}
      ${section('creativity', `<div class="stack" style="gap:6px">${G.CHALLENGES.map(c => { const tried = all.filter(s => s.challenge === c.id); return `<div class="row"><span class="grow"><b>${c.title}</b> <span class="small muted">${c.detail}</span></span><span class="small">+${c.points} · kept ${tried.filter(M.challengeMet).length} of ${tried.length}</span></div>`; }).join('')}</div>`)}
      ${section('ownership', `${notes.length ? `${staff(notes)}<div class="row"><button class="btn sm" data-act="game-play">${ic('play')} Play</button><span class="small muted">The last ${plural(notes.length, 'session')}. The more focused a session, the higher its note, and the longer it lasted, the longer the note.</span></div>` : '<div class="small muted">The first session of 5 minutes or more writes the first note.</div>'}
          <div class="small" style="font-weight:600">Collection <span class="muted" style="font-weight:400">${col.size} of ${G.CARDS.length}</span></div><div class="gcards">${G.CARDS.map(c => cardTile(c, col.get(c.id) || 0)).join('')}</div>`)}
      ${section('social', `<div class="pace">${[['This week', p.now], ['Last week by now', p.then], ['All of last week', p.lastWeek]].map(([l, v]) => `<div class="row nowrap"><span class="small" style="width:130px">${l}</span><div class="grow">${bar(v, Math.max(p.now, p.lastWeek, 1), l === 'This week' ? 'ok' : '')}</div><b class="small" style="width:96px;text-align:right">${dur(v)}</b></div>`).join('')}</div>
          <div class="row"><span class="grow small">${diff === 0 ? 'You are level with last week.' : diff > 0 ? `You are ${dur(diff)} ahead of last week at this point.` : `You are ${dur(-diff)} behind last week at this point.`}</span><button class="btn sm" data-act="game-share">${ic('copy')} Copy summary</button></div>`)}
      ${section('scarcity', `<div class="qweek">${week.map(([d, q]) => `<div class="qday" title="${esc(M.fmtDay(d, { weekday: 'long', month: 'short', day: 'numeric' }))}: ${q.done} of 3 quests"><span class="tiny muted">${M.fmtDay(d, { weekday: 'short' })}</span><div class="qdots">${[0, 1, 2].map(i => `<i class="${i < q.done ? 'on' : ''}"></i>`).join('')}</div><span class="tiny muted">${q.points ? `+${q.points}` : ''}</span></div>`).join('')}</div>
          <div class="small muted">In all, quests have given ${G.questPoints(all)} points.</div>`)}
      ${section('curiosity', finds.length ? `${finds.map(([s, c]) => `<div class="row"><span class="gcard ${c.tier} mini"><b>${c.title}</b></span><span class="grow small muted">${esc(c.text)}</span><span class="small muted">${M.fmtDay(new Date(s.startedAt), { month: 'short', day: 'numeric' })}${G.TIERS[c.tier].points ? ` · +${G.TIERS[c.tier].points}` : ''}</span></div>`).join('')}
          <div class="small muted">About 3 of 4 sessions of 15 minutes at 75% focused turn something up. Of those, 3 in 10 are uncommon (+5) and 1 in 10 is rare (+15).</div>` : '<div class="small muted">Nothing yet. A session of 15 minutes or more, at least 75% focused, usually turns something up.</div>')}
      ${section('avoidance', `<div class="row" style="gap:22px"><span><b class="big-n">${st.current}</b> ${st.current === 1 ? 'day' : 'days'} in a row</span><span><b class="big-n">${st.best}</b> best</span><span><b class="big-n">${st.rest}</b> of ${G.MAX_REST} rest days</span></div>
          <div class="sdays">${[...Array(35)].map((_, i) => { const d = M.addDays(now, i - 34), k = M.dateKey(d); return `<i class="${days.has(k) ? 'on' : rested.has(k) ? 'rest' : ''}" title="${esc(M.fmtDay(d, { month: 'short', day: 'numeric' }))}${days.has(k) ? ': session' : rested.has(k) ? ': rest day used' : ''}"></i>`; }).join('')}</div>`)}`;
  }

  return { off, quests, streakLine, streakNotice, pickers, running, outcome, progress, play, goalTitle };
}
