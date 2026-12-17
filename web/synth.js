// 120 BPM. One step = a sixteenth, 16 steps = a bar, four bars per harmony.
const rate = sampleRate;
const stepFrames = rate / 8;
const tau = 2 * Math.PI;
const pitch = note => 440 * 2 ** ((note - 69) / 12) / rate;
const decay = seconds => Math.exp(-1 / (seconds * rate));
const lowpass = hz => 1 - Math.exp(-tau * hz / rate);

// Sub and five independent voices, low to high. Keep the ninth out of the mud.
const fm = [29, 48, 56, 63, 67, 72];
const eb = [27, 48, 55, 58, 65, 70];
const db = [37, 48, 53, 56, 63, 68];
const bb = [34, 48, 53, 56, 61, 68];
const cm = [36, 51, 55, 58, 65, 67];
const ab = [32, 48, 55, 58, 63, 68];
const glass = [37, 48, 53, 60, 67, 68];
// Keep a low F under changing upper structures for the opening 16 bars.
// The first real bass change then has weight, even on a quiet system.
const suspension = [29, 48, 55, 58, 63, 70];
const dusk = [29, 49, 53, 56, 63, 68];
const harmony = [fm, suspension, dusk, fm, bb, ab, glass, eb, fm, dusk, bb, db, cm, bb, fm, suspension];

// [step, chord voice] pairs. The phrases drift against the harmony cycle.
const calls = [
  [22, 4, 28, 3, 42, 2],
  [6, 3, 13, 4, 30, 2, 50, 1],
  [],
  [10, 5, 16, 4, 27, 3, 46, 4, 52, 2],
  [2, 2, 30, 3, 40, 4],
  [14, 4, 20, 2, 27, 1, 54, 2],
  [38, 3, 44, 5],
];
// Chord degrees, not fixed notes. 0 is a rest, 1 the bass octave.
const sequences = [
  [0, 1, 2, 0, 0, 1, 3, 2, 0, 1, 2, 0, 0, 4, 0, 2],
  [0, 1, 2, 0, 0, 3, 0, 2, 0, 1, 2, 4, 0, 0, 3, 0],
  [0, 1, 0, 3, 0, 0, 2, 0, 0, 1, 0, 4, 0, 0, 2, 3],
  [0, 0, 2, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 3, 0],
];
const accents = [0, 0.51, 1, 0.76, 0, 0.58, 0.91, 0.64, 0, 0.45, 1, 0.82, 0, 0.74, 0.91, 0.54];

// Periodic, band-limited at these registers. The pad table rolls off more
// gently than a triangle, without the buzz of a hard sawtooth.
const size = 4096;
const sine = new Float32Array(size + 1);
const silk = new Float32Array(size + 1);
for (let i = 0; i < size; i++) {
  const angle = tau * i / size;
  sine[i] = Math.sin(angle);
  for (let h = 1; h <= 14; h++) silk[i] += Math.sin(angle * h) / h ** 1.45;
}
function wave(table, phase) {
  const x = phase * size;
  const i = x | 0;
  const j = i & (size - 1);
  return table[j] + (table[j + 1] - table[j]) * (x - i);
}

// One kick and its keyed gain envelope, sample-aligned even at odd rates.
const kick = new Float32Array(Math.ceil(rate / 2));
const duck = new Float32Array(kick.length);
for (let i = 0; i < kick.length; i++) {
  const t = i / rate;
  const phase = 47 * t + 1.65 * (1 - Math.exp(-t / 0.047)) + 0.65 * (1 - Math.exp(-t / 0.003));
  const body = Math.sin(tau * phase) + 0.21 * Math.sin(2 * tau * phase);
  const end = Math.min(1, (0.5 - t) * 40);
  const click = Math.sin(5 * tau * phase) * Math.exp(-t / 0.008);
  kick[i] = (body * Math.exp(-t / 0.128) + 0.33 * click) * (1 - Math.exp(-t / 0.001)) * end;
  duck[i] = (1 - Math.exp(-t / 0.003)) * Math.exp(-t / 0.175) * end;
}

const weights = [0.85, 1, 0.8, 0.56, 0.38];
class Pad {
  constructor() {
    this.phase = new Float64Array(10);
    this.inc = new Float64Array(10);
    this.base = new Float64Array(5);
    for (let i = 0; i < 10; i++) this.phase[i] = (i * 0.618) % 1;
    this.start = -Infinity;
    this.left = this.right = this.gain = 0;
  }
  strike(chord, now) {
    this.start = now;
    for (let i = 0; i < 5; i++) this.base[i] = pitch(chord[i + 1]);
  }
  tune(now) {
    const t = now / rate;
    const age = (now - this.start) / rate;
    const fade = Math.max(0, Math.min(1, age / 3, (11 - age) / 3));
    this.target = 0.041 * Math.sin(fade * Math.PI / 2);
    for (let i = 0; i < 5; i++) {
      const drift = 0.0025 + 0.0016 * Math.sin(t * (0.33 + 0.11 * i) + 3 * i);
      this.inc[i] = this.base[i] * (1 - drift);
      this.inc[i + 5] = this.base[i] * (1 + drift);
    }
  }
  render() {
    if (!this.target && this.gain < 1e-6) {
      this.left = this.right = this.gain = 0;
      return;
    }
    this.gain += padSlew * (this.target - this.gain);
    let l = 0, r = 0;
    for (let i = 0; i < 10; i++) {
      const p = this.phase[i] + this.inc[i];
      this.phase[i] = p >= 1 ? p - 1 : p;
      if (i < 5) l += weights[i] * wave(silk, p);
      else r += weights[i - 5] * wave(silk, p);
    }
    this.left = l * this.gain;
    this.right = r * this.gain;
  }
}

// A soft tine: upper partials fall away before the fundamental.
const tineAttack = 1 - decay(0.012), tineDecay = decay(0.82), tineColor = decay(0.18);
class Tine {
  constructor() {
    this.level = this.phase = this.env = this.inc = 0;
  }
  strike(note, level) {
    this.inc = pitch(note);
    this.level = level;
    this.env = this.phase = 0;
    this.color = 1;
  }
  render() {
    if (this.level < 1e-5) return 0;
    this.env += (this.level - this.env) * tineAttack;
    this.level *= tineDecay;
    this.color *= tineColor;
    this.phase += this.inc;
    if (this.phase >= 1) this.phase--;
    const p = this.phase;
    return this.env * (wave(sine, p) + (0.1 + 0.28 * this.color) * wave(sine, 2 * p)
      + 0.23 * this.color * wave(sine, 5 * p));
  }
}

// Two overlapping voices avoid hard cuts on consecutive sixteenths. A fast
// harmonic envelope brightens the pick, leaving a hollow, darker sustain.
const pickAttack = 1 - decay(0.004), pickDecay = decay(0.106), pickTone = decay(0.039);
class Pulse {
  constructor() {
    this.phase = this.inc = this.env = this.level = this.tone = 0;
  }
  strike(note, strength, brightness) {
    this.inc = pitch(note);
    this.level = strength;
    this.tone = brightness;
  }
  render() {
    this.level *= pickDecay;
    this.env += pickAttack * (this.level - this.env);
    if (this.env < 1e-6) return 0;
    this.phase += this.inc;
    if (this.phase >= 1) this.phase--;
    const p = this.phase;
    this.tone *= pickTone;
    const edge = wave(silk, 2 * p) + 0.41 * wave(sine, 5 * p);
    return this.env * (wave(silk, p) + this.tone * edge);
  }
}

// A short pitched shell and three staggered bursts of filtered noise. Build
// the transient once rather than running the pitch sweep for every sample.
const snare = new Float32Array(Math.round(rate * 0.31));
{
  let seed = 539, band = 0, low = 0;
  const hp = lowpass(1070), lp = lowpass(9100);
  for (let i = 0; i < snare.length; ++i) {
    seed = (Math.imul(seed, 1664525) + 1013904223) | 0;
    band += lp * (seed / 2147483648 - band);
    low += hp * (band - low);
    const t = i / rate;
    const snap = Math.exp(-t / 0.009)
      + (t > 0.011 ? 0.73 * Math.exp(-(t - 0.011) / 0.008) : 0)
      + (t > 0.023 ? 0.58 * Math.exp(-(t - 0.023) / 0.049) : 0);
    const shell = Math.sin(tau * (176 * t + 0.89 * (1 - Math.exp(-t / 0.013))));
    snare[i] = 0.39 * shell * Math.exp(-t / 0.046) + 1.68 * snap * (band - low);
  }
}

class Delay {
  constructor(seconds) {
    this.buffer = new Float32Array(Math.round(rate * seconds));
    this.index = 0;
  }
  tick(input, feedback = 0) {
    const old = this.buffer[this.index];
    const out = old - feedback * input;
    this.buffer[this.index] = input + feedback * out;
    if (++this.index === this.buffer.length) this.index = 0;
    return out;
  }
}

// Two cross-fed tanks. Three all-pass stages per side spread each return;
// damping removes a little more top end on each trip through the room.
const damping = lowpass(2650), rumble = lowpass(145);
class Tank {
  constructor(a, b, c, d) {
    this.a = new Delay(a);
    this.b = new Delay(b);
    this.c = new Delay(c);
    this.d = new Delay(d);
    this.low = this.tail = 0;
  }
  tick(send, cross) {
    this.low += rumble * (send - this.low);
    const a = this.a.tick(send - this.low + cross * 0.78, 0.68);
    const b = this.b.tick(a, 0.64);
    const c = this.c.tick(b, -0.57);
    this.tail += damping * (this.d.tick(c) - this.tail);
    return this.tail;
  }
}

const padSlew = 1 - decay(0.02), bassSlew = 1 - decay(0.019), bassDecay = decay(0.81);
const glide = 1 - decay(0.033), open = decay(0.096), closed = decay(0.027);
const air = lowpass(10400), mid = lowpass(4200), body = lowpass(810);
const filterSlew = 1 - decay(0.007);
const echoCut = lowpass(1800);
function soften(x) { return x / Math.sqrt(1 + x * x); }

class Nightfall extends AudioWorkletProcessor {
  constructor() {
    super();
    this.frame = this.step = this.next = this.beat = 0;
    this.pads = [new Pad(), new Pad()];
    this.tines = [new Tine(), new Tine(), new Tine(), new Tine()];
    this.voice = 0;
    this.pulses = [new Pulse(), new Pulse()];
    this.pick = 0;
    this.pulseL = this.pulseR = 0;
    this.snareIndex = snare.length;
    this.snareVolume = 0;
    this.roomNoise = new Delay(0.043);
    this.echoL = new Delay(0.375);
    this.echoR = new Delay(0.5);
    this.roomL = new Tank(0.0097, 0.0211, 0.0499, 0.0613);
    this.roomR = new Tank(0.0131, 0.0277, 0.0413, 0.0731);
    this.padL = this.padR = this.tapL = this.tapR = 0;
    this.bassPhase = this.bass = this.bassTarget = 0;
    this.bassPitch = this.targetPitch = pitch(29);
    this.detune = this.buzz = this.buzzFilter = this.buzzTarget = 0;
    this.hat = this.high = this.mid = this.low = this.hatPan = 0;
    this.hatDecay = closed;
    this.seed = 7139;
  }

  trigger() {
    const s = this.step++;
    this.next = Math.round(this.step * stepFrames);
    const bar = Math.floor(s / 16), section = Math.floor(bar / 4);
    const pos = s % 16, local = s % 64;
    if (this.hat < 1e-7) this.hat = 0;
    const chord = harmony[section % harmony.length];
    if (local === 0) {
      this.pads[section % 2].strike(chord, this.frame);
      this.notes = calls[section % calls.length];
      this.note = 0;
    }
    if (local === this.notes[this.note]) {
      const degree = this.notes[this.note + 1];
      const octave = degree <= 2 || section % 5 === 3 ? 12 : 0;
      const level = 0.054 + 0.014 * Math.sin(s * 5.3);
      this.tines[this.voice++ % 4].strike(chord[degree] + octave, level);
      this.note += 2;
    }
    // A sixteen-bar arc: establish the riff, widen it, leave a gap before
    // the downbeat. Drop to half density for the fourth arc of each movement.
    const passage = bar % 64;
    const sparse = (passage >= 24 && passage < 28) || (passage >= 56 && passage < 62);
    const turn = bar % 16 === 15;
    const lift = bar % 16 >= 8 && !sparse;
    if (pos % 4 === 0) {
      this.beat = 0;
      this.kickLevel = (sparse ? 0.32 : 0.49) * (pos === 0 ? 1 : 0.94);
      this.targetPitch = pitch(chord[0]);
      this.bassTarget = sparse ? 0.162 : 0.308;
    }
    const pattern = sparse || turn ? 3 : (Math.floor(section / 2) + (bar % 4 === 3 ? 1 : 0)) % 3;
    const degree = sequences[pattern][pos];
    const strength = accents[pos];
    this.buzzTarget = lowpass(132 + strength * (lift ? 480 : 302));
    if (degree && !(turn && pos > 10)) {
      const note = degree === 1 ? chord[0] + 12 : chord[degree - 1];
      const high = lift && bar % 4 === 2 && pos > 8;
      this.pulses[this.pick++ % 2].strike(note + (high ? 12 : 0),
        strength * (sparse ? 0.051 : 0.092), 0.47 + 0.24 * Math.sin(s * 0.067));
    }
    if (pos === 12 || (pos === 4 && !sparse)) {
      this.snareIndex = 0;
      this.snareVolume = sparse ? 0.071 : 0.167;
    }
    const offbeat = pos % 4 === 2;
    const ghost = lift && (pos === 3 || pos === 9 || (pos === 15 && bar % 2));
    if ((!sparse && offbeat) || ghost || (sparse && pos === 6)) {
      this.hat = (ghost ? 0.027 : 0.067) * (1 + 0.17 * Math.sin(s * 4.7));
      this.hatDecay = pos === 10 && bar % 2 ? open : closed;
      this.hatPan = 0.26 * Math.sin(s * 1.4);
    }
  }

  process(_, outputs) {
    if (!this.frame) this.port.postMessage(currentFrame / rate);
    const left = outputs[0][0], right = outputs[0][1];
    const a = this.pads[0], b = this.pads[1];
    const seconds = this.frame / rate;
    const cutoff = lowpass(960 + 385 * Math.sin(seconds * 0.17) + 227 * Math.sin(seconds * 0.47));
    const sequenceCut = lowpass(830 + 410 * Math.sin(seconds * 0.23) + 180 * Math.cos(seconds * 0.371));
    const swell = (seconds % 32) / 32;
    const wash = 0.004 + 0.049 * swell ** 10 * Math.min(1, (1 - swell) * 36);
    for (let i = 0; i < left.length; i++, this.frame++) {
      if (this.frame === this.next) this.trigger();
      if (i === 0 || this.beat === 0) {
        a.tune(this.frame);
        b.tune(this.frame);
      }
      const pump = duck[this.beat];
      const thud = kick[this.beat++] * this.kickLevel;
      this.bass += bassSlew * (this.bassTarget - this.bass);
      this.bassTarget *= bassDecay;
      this.bassPitch += glide * (this.targetPitch - this.bassPitch);
      this.bassPhase += this.bassPitch;
      this.detune += this.bassPitch * 2.011;
      if (this.bassPhase >= 1) this.bassPhase--;
      if (this.detune >= 1) this.detune--;
      // Mono fundamental below the moving, slightly detuned octave. Only the
      // octave is saturated; the sub stays round and clear of the kick.
      const octaves = wave(silk, 2 * this.bassPhase) + 0.56 * wave(silk, this.detune);
      this.buzzFilter += filterSlew * (this.buzzTarget - this.buzzFilter);
      this.buzz += this.buzzFilter * (soften(1.7 * octaves) - this.buzz);
      const sub = this.bass * (1 - 0.97 * pump) * (wave(sine, this.bassPhase) + 0.48 * this.buzz);

      this.seed = (Math.imul(this.seed, 1664525) + 1013904223) | 0;
      this.high += air * (this.seed / 2147483648 - this.high);
      this.mid += mid * (this.high - this.mid);
      this.low += body * (this.mid - this.low);
      const hat = this.hat * (this.high - this.mid);
      const backbeat = this.snareIndex < snare.length ? this.snareVolume * snare[this.snareIndex++] : 0;
      const wind = (this.mid - this.low) * wash;
      const distant = this.roomNoise.tick(wind);
      this.hat *= this.hatDecay;

      a.render();
      b.render();
      this.padL += cutoff * (a.left + b.left - this.padL);
      this.padR += cutoff * (a.right + b.right - this.padR);
      const pluck = this.tines[0].render() + this.tines[1].render() + this.tines[2].render() + this.tines[3].render();
      const pickL = this.pulses[0].render(), pickR = this.pulses[1].render();
      this.pulseL += sequenceCut * (pickL + 0.57 * pickR - this.pulseL);
      this.pulseR += sequenceCut * (pickR + 0.57 * pickL - this.pulseR);
      this.tapL += echoCut * (this.echoL.tick(pluck + 0.43 * this.pulseR + 0.51 * this.tapR) - this.tapL);
      this.tapR += echoCut * (this.echoR.tick(this.tapL + 0.4 * this.pulseL) - this.tapR);
      const l = this.padL + 0.16 * this.padR + this.pulseL + 0.55 * this.tapL + wind;
      const r = this.padR + 0.16 * this.padL + this.pulseR + 0.52 * this.tapR + distant;
      const send = pluck + backbeat * 0.62 + hat * 0.23;
      const cross = this.roomL.tail;
      const wetL = this.roomL.tick(l + send, this.roomR.tail);
      const wetR = this.roomR.tick(r + send, -cross);
      const center = sub + thud + backbeat + pluck;
      const fade = Math.min(1, this.frame / (rate * 4));
      const gain = 1.55 * fade * fade * (3 - 2 * fade);
      const bed = 1 - 0.61 * pump;
      left[i] = soften(gain * (center + bed * (l + 0.46 * wetL) + hat * (1 - this.hatPan)));
      right[i] = soften(gain * (center + bed * (r + 0.46 * wetR) + hat * (1 + this.hatPan)));
    }
    return true;
  }
}
registerProcessor('nightfall', Nightfall);
