// Particle storm: a music scene from Velvet Audiophilia, ported from Metal.

// ---- Velvet music inputs: begin (identical in every shader here) ----
// Inputs are plain uniforms, set by name by whatever drives the shader: with
// shadyterm, `--data FILE` lines such as `music.bass 0.6` or
// `spectrum 0.2 0.4 ...`. Music is one source; any data can feed these.
// Fields are 0–1 unless noted; README.md lists what each means. Until a host
// sets musicFeed to 1, a built-in 120 BPM track drives everything from iTime.
struct MusicInputs {
    float sub, bass, lowMid, mid, highMid, treble, level, loudness;
    float beatPhase, beat, onset, tempo, kick, snare, hat, barPhase;
    float brightness, noisiness, harmonicity, keyHue, chordHue, build, drop, width;
    float beatCount, hasAudio, confidence;
    vec4 chroma[3];
    float sinceOnset, sinceKick, sinceBeat, frameTime;
    float travel, spin, kickCount, sway, songCount, songSeed;
};
uniform MusicInputs music;
uniform float musicFeed;
// Smoothed spectrum: 32 bands, log-spaced from 30 Hz to 16 kHz, four per vec4.
uniform vec4 spectrum[8];
// Falling peak caps for the same 32 bands.
uniform vec4 spectrumPeak[8];
// The last six seconds of spectrum: 12 rows half a second apart, newest
// first, each row 16 bands (four vec4s).
uniform vec4 spectrumHistory[48];

float saturate(float x) { return clamp(x, 0.0, 1.0); }
vec2 saturate(vec2 x) { return clamp(x, 0.0, 1.0); }
vec3 saturate(vec3 x) { return clamp(x, 0.0, 1.0); }

// The built-in track: 120 BPM, kick on every beat, snare on two and four,
// hats on eighths, A minor, F, C, G. Bars 9–10 of every 24 s are a breakdown
// and the drop lands at 20 s. Each 24 s counts as a new song.
float velvetSong(float t) { return mod(max(t, 0.0), 24.0); }
float velvetPlaying(float s) { return 1.0 - step(16.0, s) * step(s, 20.0); }
// Seconds of full band so far, which drives travel and spin.
float velvetPlayed(float t) {
    float s = velvetSong(t);
    return floor(max(t, 0.0) / 24.0) * 20.0 + s - clamp(s - 16.0, 0.0, 4.0);
}
// Kicks so far, rising smoothly through each kick.
float velvetKicks(float t) {
    float s = velvetSong(t), b = floor(s / 0.5), inBeat = s - b * 0.5;
    float kicks = b - clamp(b - 32.0, 0.0, 8.0) + velvetPlaying(s) * (1.0 - exp(-inBeat * 20.0));
    return floor(max(t, 0.0) / 24.0) * 40.0 + kicks;
}
float velvetChordRoot(float bar) { float i = mod(bar, 4.0); return i < 1.0 ? 9.0 : i < 2.0 ? 5.0 : i < 3.0 ? 0.0 : 7.0; }
// Velvet's chord hue (circle of fifths, weighted by chroma) for Am, F, C and G.
float velvetChordHue(float bar) { float i = mod(bar, 4.0); return i < 1.0 ? 0.231 : i < 2.0 ? 0.974 : i < 3.0 ? 0.058 : 0.141; }
// After the drop the band sounds louder than before the breakdown, as
// Velvet's analyser, normalised to the track, reports it.
float velvetLift(float s) { return smoothstep(19.95, 20.2, s) * exp(-max(s - 20.0, 0.0) / 4.0); }
float velvetBump(float x, float at, float width) { float d = (x - at) / width; return exp(-d * d); }

float velvetSynthSpectrum(float x, float t) {
    // Silence before the track starts, so history early on is quiet.
    if (t < 0.0) return 0.0;
    float s = velvetSong(t), play = velvetPlaying(s);
    float inBeat = mod(s, 0.5), odd = mod(floor(s / 0.5), 2.0);
    // Hits fall over about 140 ms, like Velvet's smoothed spectrum.
    float kick = 0.9 * exp(-inBeat * 7.0), snare = odd * 0.8 * exp(-inBeat * 7.0);
    float hat = 0.7 * exp(-mod(s, 0.25) * 9.0), swell = 0.5 + 0.5 * sin(6.2831853 * s / 4.0);
    float step16 = floor(mod(s / 0.125, 8.0));
    float v = 0.03 + 0.02 * sin(x * 40.0 + t * 0.7);
    v += play * (0.3 + 0.6 * kick) * velvetBump(x, 0.1, 0.07);
    v += play * 0.35 * velvetBump(x, 0.2, 0.06);
    v += (0.2 + 0.15 * swell) * velvetBump(x, 0.42, 0.1) * (0.8 + 0.2 * sin(x * 90.0));
    v += play * snare * 0.5 * velvetBump(x, 0.55, 0.14);
    v += play * 0.3 * velvetBump(x, 0.48 + step16 * 0.02, 0.025);
    v += play * hat * 0.55 * velvetBump(x, 0.85, 0.09);
    float lift = velvetLift(s);
    // Lift quiet bands more than loud ones, so the drop fills out without clipping.
    return saturate(v + lift * (0.22 + 0.25 * (1.0 - v)) * (0.6 + 0.4 * velvetBump(x, 0.5, 0.45)));
}

MusicInputs velvetSynth(float t) {
    MusicInputs m;
    float s = velvetSong(t), play = velvetPlaying(s);
    float b = floor(s / 0.5), inBeat = s - b * 0.5, bar = floor(s / 2.0);
    float swell = 0.5 + 0.5 * sin(6.2831853 * s / 4.0);
    // Ease in and out of the breakdown over 0.4 s, as loudness would.
    float full = 1.0 - smoothstep(16.0, 16.4, s) * (1.0 - smoothstep(20.0, 20.1, s));
    m.beatPhase = inBeat / 0.5;
    m.kick = play * 0.9 * exp(-inBeat * 22.0);
    m.snare = play * mod(b, 2.0) * 0.9 * exp(-inBeat * 22.0);
    m.hat = play * 0.85 * exp(-mod(s, 0.25) * 28.0);
    m.onset = max(max(m.kick, m.snare), m.hat * 0.7);
    m.beat = play * exp(-m.beatPhase * 3.0);
    m.tempo = 120.0;
    m.barPhase = fract(s / 2.0);
    // Levels follow Velvet's readings of this track: quieter before the
    // breakdown, louder after the drop.
    float lift = velvetLift(s);
    m.sub = play * (0.2 + 0.5 * m.kick) * (1.0 + 2.0 * lift);
    m.bass = play * (0.22 + 0.35 * m.kick) * (1.0 + 1.6 * lift) + (1.0 - play) * 0.08;
    m.lowMid = 0.1 + 0.06 * swell + play * 0.06 + 0.2 * lift;
    m.mid = 0.07 + 0.05 * swell + play * 0.08 + 0.3 * lift;
    m.highMid = 0.02 + play * (0.1 + 0.15 * m.hat) + 0.3 * lift;
    m.treble = play * (0.08 + 0.15 * m.hat) + 0.5 * lift;
    m.level = mix(0.24, 0.22 + 0.25 * m.kick, full) + 0.45 * lift;
    m.loudness = mix(0.24, 0.3, full) + 0.35 * lift;
    m.brightness = 0.3 + play * 0.25 * m.hat;
    m.noisiness = 0.1 + play * 0.3 * m.hat;
    m.harmonicity = mix(0.85, 0.45, full);
    float since = s - bar * 2.0;
    float previous = velvetChordHue(bar - 1.0), current = velvetChordHue(bar);
    float turn = fract(current - previous + 0.5) - 0.5;
    m.chordHue = fract(previous + turn * smoothstep(0.0, 0.6, since));
    m.keyHue = fract(0.096 + 0.01 * sin(t * 0.05));
    m.build = 0.62 - 0.17 * (1.0 - full) + 0.1 * lift;
    m.drop = step(20.0, s) * exp(-(s - 20.0) * 0.82);
    m.width = 0.4 + 0.2 * swell;
    m.beatCount = floor(max(t, 0.0) / 0.5) + m.beatPhase;
    m.hasAudio = 1.0;
    m.confidence = mix(0.6, 1.0, full);
    float root = velvetChordRoot(bar);
    for (int i = 0; i < 3; i++) {
        vec4 c;
        for (int j = 0; j < 4; j++) {
            float pitch = float(i * 4 + j), d = mod(pitch - root + 12.0, 12.0);
            c[j] = d == 0.0 ? 0.9 : (d == 3.0 || d == 4.0 || d == 7.0) ? 0.6 : 0.08;
        }
        m.chroma[i] = c;
    }
    m.sinceBeat = inBeat;
    m.sinceKick = play > 0.5 ? inBeat : s - 15.5;
    m.sinceOnset = play > 0.5 ? mod(s, 0.25) : inBeat;
    m.frameTime = iTimeDelta > 0.0 ? iTimeDelta : 1.0 / 60.0;
    float kicks = velvetKicks(t), played = velvetPlayed(t);
    m.travel = 0.35 * t + 0.45 * played + 0.35 * kicks;
    m.spin = 0.25 * t + 0.35 * played + 0.15 * kicks;
    m.kickCount = floor(kicks);
    m.sway = sin(3.14159265 * m.beatCount);
    m.songCount = floor(max(t, 0.0) / 24.0);
    m.songSeed = fract(sin(m.songCount * 12.9898 + 4.1) * 43758.5453);
    return m;
}

bool musicFed() { return musicFeed > 0.5; }
MusicInputs musicInputs() { return musicFed() ? music : velvetSynth(iTime); }

float velvetBand(int i) { i = clamp(i, 0, 31); return spectrum[i / 4][i % 4]; }
float velvetPeakBand(int i) { i = clamp(i, 0, 31); return spectrumPeak[i / 4][i % 4]; }
float velvetHistoryCell(int band, int row) {
    int i = clamp(row, 0, 11) * 16 + clamp(band, 0, 15);
    return spectrumHistory[i / 4][i % 4];
}
// Spectrum at x (0 = 30 Hz, 1 = 16 kHz, log-spaced).
float musicSpectrum(float x) {
    if (!musicFed()) return velvetSynthSpectrum(x, iTime);
    float f = saturate(x) * 31.0;
    int i = int(floor(f));
    return mix(velvetBand(i), velvetBand(i + 1), f - float(i));
}
// Velvet also has a snappier and a raw spectrum; here they are the same one.
float musicFast(float x) { return musicSpectrum(x); }
float musicRaw(float x) { return musicSpectrum(x); }
float musicPeak(float x) {
    if (!musicFed()) {
        float v = 0.0;
        for (int k = 0; k < 4; k++) v = max(v, velvetSynthSpectrum(x, iTime - 0.1 * float(k)) - 0.05 * float(k));
        return v;
    }
    float f = saturate(x) * 31.0;
    int i = int(floor(f));
    return mix(velvetPeakBand(i), velvetPeakBand(i + 1), f - float(i));
}
// The spectrum `age` ago: 0 now, 1 about six seconds back.
float musicHistory(float x, float age) {
    age = saturate(age);
    if (!musicFed()) return velvetSynthSpectrum(x, iTime - age * 6.0);
    float f = saturate(x) * 15.0, r = age * 11.0;
    int i = int(floor(f)), j = int(floor(r));
    float near = mix(velvetHistoryCell(i, j), velvetHistoryCell(i + 1, j), f - float(i));
    float far = mix(velvetHistoryCell(i, j + 1), velvetHistoryCell(i + 1, j + 1), f - float(i));
    return mix(near, far, r - float(j));
}
float musicChroma(MusicInputs m, int pitchClass) { int i = clamp(pitchClass, 0, 11); return m.chroma[i / 4][i % 4]; }
vec3 musicHSV(float h, float s, float v) {
    vec3 k = clamp(abs(fract(h + vec3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
    return v * mix(vec3(1.0), k, s);
}
vec3 musicCosine(float t, vec3 a, vec3 b, vec3 c, vec3 d) { return a + b * cos(6.2831853 * (c * t + d)); }
// Width over height, capped at 1: a portrait screen narrows the view.
float velvetNarrow() { return min(iResolution.x / max(1.0, iResolution.y), 1.0); }
// A world point seen from `eye` looking at `target`: x and y in the same
// square uv space as musicScene's (y up), z the distance in front of the
// eye (0 or less is behind it). fovY is the vertical field of view.
vec3 musicProject(vec3 p, vec3 eye, vec3 target, float fovY) {
    vec3 f = normalize(target - eye), r = normalize(cross(f, vec3(0.0, 1.0, 0.0))), u = cross(r, f);
    vec3 q = p - eye;
    vec3 v = vec3(dot(q, r), dot(q, u), dot(q, f));
    float k = 1.0 / tan(fovY * 0.5) / velvetNarrow();
    return vec3(0.5 + 0.5 * v.xy * k / max(v.z, 1e-4), v.z);
}
// The ray from `eye` through a musicScene uv, matching musicProject.
vec3 musicRay(vec2 uv, vec3 eye, vec3 target, float fovY) {
    vec3 f = normalize(target - eye), r = normalize(cross(f, vec3(0.0, 1.0, 0.0))), u = cross(r, f);
    float k = 1.0 / tan(fovY * 0.5) / velvetNarrow();
    return normalize(f + (r * (uv.x - 0.5) + u * (uv.y - 0.5)) * 2.0 / k);
}
// The scene's uv: the shorter side spans 0–1, centred; the longer shows more.
vec2 velvetUV(vec2 fragCoord) {
    vec2 aspect = iResolution.xy / max(1.0, min(iResolution.x, iResolution.y));
    return 0.5 + (fragCoord / iResolution.xy - 0.5) * aspect;
}
// Velvet's filmic curve: bright light rolls off to white instead of clipping.
vec3 velvetFilmic(vec3 c) { return clamp((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14), 0.0, 1.0); }
// ---- Velvet music inputs: end ----

// Particle storm: about 154k points in three tilted vortices around a core,
// with light trails (@trail 0.012). Velvet computes every point from a hash.
// Here each pixel's ray meets each vortex's disc. A few burst layers stand
// for the points' random outward spray. In coordinates that turn with the
// arms the points stand still, so a hash grid there finds the point near the
// pixel. Trails come from re-evaluating at a few earlier moments (spin,
// travel and burst as they were), keeping the brightest, faded by 0.012 per
// second as Velvet's trail does. The core is a soft ball with grain.
uint particleStormMix(uint x) {
    x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
    return x;
}
float particleStormRand(uint x) { return float(particleStormMix(x) & 0xffffffu) / 16777216.0; }
vec3 particleStormRotate(vec3 p, vec3 axis, float a) {
    float c = cos(a), s = sin(a);
    return p * c + cross(axis, p) * s + axis * dot(axis, p) * (1.0 - c);
}
vec2 particleStormTurn(vec2 p, float a) {
    float c = cos(a), s = sin(a);
    return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}
// Velvet's flow field: space curls, so points ride smooth streams.
vec3 particleStormFlow(vec3 p, float flow, float energy) {
    vec3 w = p * 2.2;
    return 0.05 * (0.4 + energy) * vec3(sin(w.y + flow), sin(w.z + flow * 1.3), sin(w.x - flow * 0.9))
         + 0.025 * vec3(sin(w.z * 2.3 - flow), sin(w.x * 2.1 + flow), sin(w.y * 2.7 + flow * 0.7));
}

const int particleStormLayers = 3;
const int particleStormTrail = 4;
const float particleStormCell = 0.03;

vec4 musicScene(vec2 uv, MusicInputs music) {
    float r0 = length(uv - 0.5);
    vec3 c = musicHSV(music.chordHue + 0.5, 0.7, 1.0) * exp(-r0 * 4.5) * (0.012 + 0.05 * music.bass + 0.12 * music.drop);

    float orbit = music.travel * 0.04;
    vec3 eye = vec3(sin(orbit) * 3.1, 0.8 + sin(orbit * 0.8) * 0.6, cos(orbit) * 3.1);
    vec3 d = musicRay(uv, eye, vec3(0.0), 0.95);
    float energy = saturate(music.level * 0.6 + music.bass * 0.6);
    float scale = min(iResolution.x, iResolution.y) / 720.0;
    float flow = music.travel * 0.35;
    vec2 pixel = floor(uv * min(iResolution.x, iResolution.y));
    float dither = particleStormRand(uint(int(pixel.x) + 8192) * 0x2c1b3c6du + uint(int(pixel.y) + 8192) * 0x297a2d39u);

    // How the music stood a moment ago: steady spin and travel plus a step on
    // each kick; kick, snare, onset and drop decay from their last hit. The
    // ages are dithered per pixel so a jump leaves a smear, not hard copies.
    // Playing while kicks keep landing; the breakdown has none.
    float play = 1.0 - smoothstep(0.8, 1.5, music.sinceKick);
    float doneNow = 1.0 - saturate(music.kick / 0.9);
    float spinK[particleStormTrail], travelK[particleStormTrail], burstK[particleStormTrail], fadeK[particleStormTrail];
    for (int k = 0; k < particleStormTrail; k++) {
        float age = k == 0 ? 0.0 : 0.32 * pow((float(k) - dither) / float(particleStormTrail - 1), 1.3);
        bool sameKick = music.sinceKick >= age;
        float kickThen = sameKick ? min(music.kick * exp(22.0 * age), 0.9) : 0.0;
        float snareThen = sameKick ? min(music.snare * exp(22.0 * age), 0.9) : 0.0;
        float onsetThen = 0.22 * exp(-7.0 * (music.sinceOnset >= age ? music.sinceOnset - age : 0.25)) * music.hasAudio;
        float dropThen = music.drop > 0.01 ? min(music.drop * exp(2.5 * age), 1.0) : 0.0;
        float dk = doneNow - (sameKick ? 1.0 - kickThen / 0.9 : 0.0);
        spinK[k] = music.spin - (0.25 + 0.35 * play) * age - 0.15 * dk;
        travelK[k] = music.travel - (0.35 + 0.45 * play) * age - 0.35 * dk;
        burstK[k] = onsetThen + 0.35 * snareThen + dropThen + 0.08 * kickThen;
        fadeK[k] = pow(0.012, age);
    }
    float burst = burstK[0];

    // Core: a ball that thickens with the bass, seen as a soft glow with grain.
    {
        float radiusCore = (0.12 + 0.3 * music.bass + 0.1 * music.sub) * (1.0 + burst * 0.55);
        float tc = -dot(eye, d);
        vec3 near = eye + d * tc;
        float b = length(near) / radiusCore;
        float column = sqrt(saturate(1.0 - b * b)) * (1.0 + 1.5 * saturate(1.0 - b));
        vec3 turned = near;
        turned.xz = particleStormTurn(near.xz, -music.spin * 0.9);
        vec3 cell = floor(turned / (particleStormCell * 0.7));
        float grain = particleStormRand(uint(int(cell.x) + 4096) * 0x9e3779b9u + uint(int(cell.y) + 4096) * 0x85ebca6bu + uint(int(cell.z) + 4096) * 0x27d4eb2fu);
        float f = saturate(length(near) * 0.6 / 1.7);
        vec3 tint = musicHSV(music.chordHue + f * 0.42 + grain * 0.05, 0.95 - 0.25 * music.brightness - 0.15 * (1.0 - f), 1.0);
        float glow = (0.012 + 0.06 * music.bass) * (0.7 + 0.6 * music.brightness) * (1.0 + 1.5 * burst);
        // Velvet's bloom spreads the dense core; a soft falloff stands in.
        float halo = exp(-max(b - 0.6, 0.0) * 2.2);
        c += tint * glow * (column * (0.3 + 1.4 * grain * grain) * 2.5 + halo * 0.6);
    }

    for (int gi = 1; gi <= 3; gi++) {
        float g = float(gi);
        vec3 axis = normalize(vec3(sin(g * 2.1), 1.2, cos(g * 1.7)));
        vec3 tiltAxis = normalize(cross(axis, vec3(0.0, 1.0, 0.0)) + 1e-3);
        float tilt = 0.55 * (g - 2.0) + sin(music.travel * 0.05 + g) * 0.25;
        float sgn = gi == 2 ? -1.0 : 1.0;
        // Into the vortex's own frame, where its disc is the plane y = 0.
        vec3 eL = particleStormRotate(particleStormRotate(eye, vec3(0.0, 1.0, 0.0), -music.spin * 0.12 * g), tiltAxis, -tilt);
        vec3 dL = particleStormRotate(particleStormRotate(d, vec3(0.0, 1.0, 0.0), -music.spin * 0.12 * g), tiltAxis, -tilt);
        float dy = abs(dL.y) > 1e-4 ? dL.y : 1e-4;
        float t0 = -eL.y / dy;
        vec3 l0 = eL + dL * t0;
        // The arms' spiral wave lifts the disc; meet it once more.
        float rr0 = min(length(l0.xz), 1.8);
        float waveY = sin(atan(l0.z, l0.x) * 2.0 + rr0 * 5.0 - music.travel * 0.8 + g) * 0.08 * rr0 * (0.4 + energy);
        float t = (waveY - eL.y) / dy;
        // Only rays that meet the disc in front of the eye, both times.
        float hit = step(0.0, t0) * step(0.0, t);
        vec3 lw = eL + dL * t;
        // Points scatter through the disc's thickness: each pixel looks at a
        // random depth within it, so an edge-on disc is a haze, not a line.
        float thick = (fract(dither * 3.7 + g * 0.31) - 0.5) * (0.04 + 0.1 * rr0) * (1.0 + 1.5 * music.bass);
        vec3 w = eye + d * ((waveY + thick - eL.y) / dy);
        mat2 jac = mat2(dFdx(lw.xz), dFdy(lw.xz));
        float det = jac[0][0] * jac[1][1] - jac[0][1] * jac[1][0];
        mat2 toPixels = abs(det) > 1e-12 ? inverse(jac) : mat2(0.0);

        for (int j = 0; j < particleStormLayers; j++) {
            // Each layer holds a slice of the points' burst spread; each pixel
            // looks at a random point in the slice, so the spray is a smear.
            float h3 = (float(j) + fract(dither * 5.3 + float(j) * 0.618)) / float(particleStormLayers);
            float spreadW = 0.5 * (0.35 + 0.5 * h3);
            float m0 = 1.0 + burst * (0.25 + 1.1 * h3 * h3);
            vec3 back = particleStormFlow(w / m0, flow, energy);
            float size = 1.0 + 0.8 * 0.33 * energy;
            float sigma = max(size * scale * 0.4, 0.6);
            float best = 0.0, haze = 0.0, halo = 0.0, rrPix = 0.0, spark = 0.0;
            for (int k = 0; k < particleStormTrail; k++) {
                float m = 1.0 + burstK[k] * (0.25 + 1.1 * h3 * h3);
                vec3 pw = w / m - back;
                pw.xz = particleStormTurn(pw.xz, -spinK[k] * 0.12 * g);
                vec2 q = particleStormRotate(pw, tiltAxis, -tilt).xz;
                float rr = length(q);
                float turn = spinK[k] * 0.9 + (0.9 / (0.35 + rr)) * sin(spinK[k] * 0.35) * 1.3;
                float phi = atan(q.y, q.x) - turn * sgn - travelK[k] * 0.12 - rr * 3.2;
                float n = floor(phi / 3.1415927 + 0.5);
                float spread = phi - n * 3.1415927;
                if (k == 0) {
                    rrPix = rr;
                    haze = smoothstep(spreadW * rr + 0.05, spreadW * rr - 0.05, abs(spread) * rr)
                         * smoothstep(0.15, 0.3, rr) * smoothstep(1.8, 1.55, rr);
                    halo = smoothstep(spreadW * rr + 0.3, spreadW * rr - 0.05, abs(spread) * rr)
                         * smoothstep(0.0, 0.3, rr) * smoothstep(2.2, 1.4, rr);
                }
                // Cells in (radius, distance across the arm); rows staggered per column.
                float column = floor(spread * rr / particleStormCell);
                float stagger = particleStormRand(uint(int(column) + 4096) * 0x165667b1u + uint(gi * 8 + j) * 0x9e3779b9u);
                vec2 cell = vec2(floor(rr / particleStormCell + stagger), column);
                uint seed = uint(gi * 8 + j) * 0x9e3779b9u + uint(mod(n, 2.0)) * 0x85ebca6bu
                          + uint(int(cell.x) + 4096) * 0x27d4eb2fu + uint(int(cell.y) + 4096) * 0x165667b1u;
                vec2 jit = vec2(particleStormRand(seed), particleStormRand(seed + 1u));
                vec2 pc = (cell + 0.1 + 0.8 * jit - vec2(stagger, 0.0)) * particleStormCell;
                float rp = pc.x, sp = pc.y / max(pc.x, 1e-3);
                float there = step(0.25, rp) * step(rp, 1.7) * step(abs(sp), spreadW)
                            * step(particleStormRand(seed + 2u), 0.75);
                float turnP = spinK[k] * 0.9 + (0.9 / (0.35 + rp)) * sin(spinK[k] * 0.35) * 1.3;
                float ap = n * 3.1415927 + rp * 3.2 + sp + turnP * sgn + travelK[k] * 0.12;
                vec2 off = toPixels * ((vec2(cos(ap), sin(ap)) * rp - q) * m);
                float v = there * exp(-dot(off, off) / (2.0 * sigma * sigma)) * fadeK[k];
                // A few points flash white on the hats.
                float sparkle = step(particleStormRand(seed + 3u), 0.06) * music.hat
                              * step(0.5, particleStormRand(seed + 4u + uint(music.spin * 6.0)));
                best = max(best, v);
                spark = max(spark, v * sparkle);
            }
            float f = saturate(rrPix / 1.7);
            vec3 tint = musicHSV(music.chordHue + f * 0.42 + g * 0.11 + h3 * 0.05, 0.95 - 0.25 * music.brightness - 0.15 * (1.0 - f), 1.0);
            float glow = (0.018 + 0.13 * energy * (1.0 - 0.4 * f)) * (0.7 + 0.6 * music.brightness) * (1.0 + 1.5 * burst);
            // Points spread thinner as the burst throws them outward.
            float thin = 1.0 / (m0 * m0);
            // Velvet's points are below a pixel and dim; the filmic toe and the
            // bloom threshold make faint passages much darker than loud ones.
            // Dimming the quiet passages by their own glow stands in for that.
            float toe = min(glow / 0.045, 1.0);
            // The halo grows with the square of the glow: Velvet blooms only
            // what passes its threshold, so loud passages swell and quiet ones stay dark.
            c += hit * thin * (tint * glow * toe * (6.0 * best + 0.25 * haze + 10.0 * glow * halo) + mix(tint, vec3(1.0), 0.45) * spark * 0.8);
        }
    }
    return vec4(c, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
