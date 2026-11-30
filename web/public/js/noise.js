// Coloured noise for focus sessions, made on the device: random phases with the colour's spectrum, turned into sound by
// an inverse FFT. The result repeats exactly, so it loops without a seam. Same recipes as Sources/Shared/Noise.swift.
export const NOISES = [
  { id: 'red', title: 'Red', dot: '#d9534f', text: 'Power falls by 6 dB per octave, a deep rumble. Red and brown are two names for the same noise.' },
  { id: 'green', title: 'Green', dot: '#4caf6d', text: 'The middle frequencies around 500 Hz, like wind or distant water.' },
  { id: 'blue', title: 'Blue', dot: '#4a86e8', text: 'Power rises by 3 dB per octave, a fine hiss.' },
  { id: 'purple', title: 'Purple', dot: '#9b59d0', text: 'Power rises by 6 dB per octave, the sharpest hiss. Purple and violet are two names for the same noise.' },
  { id: 'pink', title: 'Pink', dot: '#f28cb1', text: 'Power falls by 3 dB per octave, like steady rain.' },
  { id: 'brown', title: 'Brown', dot: '#96613c', text: 'Power falls by 6 dB per octave, a deep rumble. Red and brown are two names for the same noise.' },
  { id: 'black', title: 'Black', dot: '#111111', text: 'Power falls by 9 dB per octave, so almost only the lowest rumble is left.' },
  { id: 'white', title: 'White', dot: '#ffffff', text: 'The same power at every frequency, like an untuned radio.' },
  { id: 'violet', title: 'Violet', dot: '#7a4be0', text: 'Power rises by 6 dB per octave, the sharpest hiss. Purple and violet are two names for the same noise.' },
  { id: 'grey', title: 'Grey', dot: '#9a9a9a', text: 'Shaped so that every frequency sounds equally loud to the ear.' },
];

/** A-weighting (how loud the ear finds a frequency), as an amplitude; 1 at 1 kHz. */
export function aWeight(f) {
  const f2 = f * f, n = 12194 ** 2 * f2 * f2, d = (f2 + 20.6 ** 2) * Math.sqrt((f2 + 107.7 ** 2) * (f2 + 737.9 ** 2)) * (f2 + 12194 ** 2);
  return (n / d) * 1.2589;
}
/** The colour's amplitude at a frequency. Nothing outside what can be heard. */
export function shape(id, f) {
  if (f < 20 || f > 20000) return 0;
  switch (id) {
    case 'red': case 'brown': return 1 / f;
    case 'pink': return 1 / Math.sqrt(f);
    case 'black': return f ** -1.5;
    case 'blue': return Math.sqrt(f);
    case 'purple': case 'violet': return f;
    case 'green': return Math.exp(-(Math.log2(f / 500) ** 2) / (2 * 1.1 ** 2)) / Math.sqrt(f);
    case 'grey': return 1 / Math.max(aWeight(f), 0.05);   // (no more than 26 dB of lift at the ends)
    default: return 1;
  }
}

/** In-place inverse FFT (radix 2), without the 1/n. */
export function ifft(re, im) {
  const n = re.length;
  for (let i = 1, j = 0; i < n; i++) {
    let bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j |= bit;
    if (i < j) { let t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
  }
  for (let len = 2; len <= n; len <<= 1) {
    const half = len >> 1;
    for (let k = 0; k < half; k++) {
      const a = (2 * Math.PI * k) / len, wr = Math.cos(a), wi = Math.sin(a);
      for (let i = k; i < n; i += len) {
        const j = i + half, xr = re[j] * wr - im[j] * wi, xi = re[j] * wi + im[j] * wr;
        re[j] = re[i] - xr; im[j] = im[i] - xi; re[i] += xr; im[i] += xi;
      }
    }
  }
}

/** Two channels of `2 ** bits` samples. One complex transform gives both: its real and imaginary parts are two
 *  independent noises of the same colour. Levelled by loudness, and never clipping. */
export function makeNoise(id, rate = 44100, bits = 19, random = Math.random) {
  const n = 2 ** bits, re = new Float64Array(n), im = new Float64Array(n);
  let power = 0, heard = 0;
  for (let k = 1; k < n; k++) {
    const f = (Math.min(k, n - k) * rate) / n, a = shape(id, f);
    if (!a) continue;
    const p = 2 * Math.PI * random(), w = a * aWeight(f);
    re[k] = a * Math.cos(p); im[k] = a * Math.sin(p);
    power += a * a; heard += w * w;
  }
  ifft(re, im);
  const rms = Math.sqrt(power / 2), gain = Math.min(0.05 / (rms * Math.sqrt(heard / power)), 0.2 / rms);
  const out = [new Float32Array(n), new Float32Array(n)];
  for (let i = 0; i < n; i++) { out[0][i] = Math.max(-0.98, Math.min(0.98, re[i] * gain)); out[1][i] = Math.max(-0.98, Math.min(0.98, im[i] * gain)); }
  return out;
}

/** Plays one colour at a time, fading in and out. */
export class NoisePlayer {
  #ctx = null; #gain = null; #source = null; #made = null; #asked = null;
  kind = null;
  get playing() { return Boolean(this.kind); }
  /** Needs a click or key press first (browsers don't let pages make sound on their own). */
  async start(kind, volume) {
    if (this.kind === kind) { this.setVolume(volume); return true; }
    this.stop();
    const asked = this.#asked = {};   // (a later start or stop while waiting wins)
    this.#ctx ??= new (window.AudioContext || window.webkitAudioContext)();
    const ctx = this.#ctx;
    if (ctx.state !== 'running') await Promise.race([ctx.resume(), new Promise(r => setTimeout(r, 400))]);
    if (this.#asked !== asked) return true;
    if (ctx.state !== 'running') return false;
    if (this.#made?.kind !== kind) {
      const [l, r] = makeNoise(kind, ctx.sampleRate), buffer = ctx.createBuffer(2, l.length, ctx.sampleRate);
      buffer.copyToChannel(l, 0); buffer.copyToChannel(r, 1);
      this.#made = { kind, buffer };
    }
    const g = ctx.createGain(), s = ctx.createBufferSource();
    g.gain.setValueAtTime(0, ctx.currentTime); g.gain.linearRampToValueAtTime(NoisePlayer.level(volume), ctx.currentTime + 0.8);
    s.buffer = this.#made.buffer; s.loop = true; s.connect(g).connect(ctx.destination); s.start();
    this.#gain = g; this.#source = s; this.kind = kind;
    return true;
  }
  stop() {
    this.#asked = null;
    if (!this.kind) return;
    const g = this.#gain, s = this.#source, t = this.#ctx.currentTime;
    g.gain.cancelScheduledValues(t); g.gain.setValueAtTime(g.gain.value, t); g.gain.linearRampToValueAtTime(0, t + 0.5);
    s.stop(t + 0.55);
    this.kind = null; this.#gain = this.#source = null;
  }
  setVolume(v) { if (this.#gain) { const t = this.#ctx.currentTime; this.#gain.gain.cancelScheduledValues(t); this.#gain.gain.setTargetAtTime(NoisePlayer.level(v), t, 0.05); } }
  /** The slider (0…100) is squared, so it feels even. */
  static level(v) { return (Math.max(0, Math.min(100, Number(v) || 0)) / 100) ** 2 * 1.3; }
}

// ---------- YouTube ----------
/** What a YouTube link points at: { video, list } (either may be null), or null if it isn't one. */
export function parseYouTube(text) {
  const t = String(text || '').trim();
  if (/^[\w-]{11}$/.test(t)) return { video: t, list: null };
  let u;
  try { u = new URL(/^https?:\/\//i.test(t) ? t : `https://${t}`); } catch { return null; }
  const host = u.hostname.toLowerCase().replace(/^(www|m|music)\./, ''), ok = v => (/^[\w-]{11}$/.test(v || '') ? v : null), list = /^[\w-]{10,60}$/.test(u.searchParams.get('list') || '') ? u.searchParams.get('list') : null;
  let video = null;
  if (host === 'youtu.be') video = ok(u.pathname.split('/')[1]);
  else if (host === 'youtube.com' || host === 'youtube-nocookie.com') {
    const [, a, b] = u.pathname.split('/');
    video = ok(u.searchParams.get('v')) ?? (['embed', 'live', 'shorts', 'v'].includes(a) ? ok(b) : null);
  } else return null;
  return video || list ? { video, list } : null;
}
/** The player's address. It never starts by itself. */
export function embedURL({ video, list }) {
  const q = new URLSearchParams({ autoplay: '0', rel: '0', playsinline: '1', ...(list ? { list } : {}) });
  return `https://www.youtube-nocookie.com/embed/${video || 'videoseries'}?${q}`;
}
