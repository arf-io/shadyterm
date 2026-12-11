// Spiral swarm: a music scene from Velvet Audiophilia, ported from Metal.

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

// Spiral swarm: a four-armed spiral of 65,536 points with light trails.
// Velvet draws every point and keeps the last frame (@trail 0.02). Here each
// pixel's ray meets a few thin sheets of the swarm, one per lift layer. In
// coordinates that turn with the arms the points stand still, so a hash grid
// there finds the one point near the pixel. Trails come from re-evaluating
// the sheets as they stood a few moments ago (earlier spin, kick and bass),
// keeping the brightest, faded by 0.02 per second as the original does.
uint spiralSwarmMix(uint x) {
    x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
    return x;
}
float spiralSwarmRand(uint x) { return float(spiralSwarmMix(x) & 0xffffffu) / 16777216.0; }

const int spiralSwarmLayers = 4;
const int spiralSwarmTrail = 5;
const float spiralSwarmCell = 0.034;

// Trail sample k's age in seconds. The ages are dithered per pixel so a
// sheet that jumps on a kick leaves a hairy smear, not a few hard copies.
float spiralSwarmAge(int k, float dither) {
    return k == 0 ? 0.0 : 0.28 * pow((float(k) - dither) / float(spiralSwarmTrail - 1), 1.4);
}

vec4 musicScene(vec2 uv, MusicInputs music) {
    float r0 = length(uv - 0.5);
    vec3 c = musicHSV(music.keyHue + 0.5, 0.6, 1.0) * exp(-r0 * 5.0) * 0.03;

    float orbit = music.travel * 0.07;
    vec3 eye = vec3(sin(orbit) * 3.2, 1.3 + sin(orbit * 0.7) * 0.6, cos(orbit) * 3.2);
    vec3 d = musicRay(uv, eye, vec3(0.0), 0.9);
    float dy = d.y < 0.0 ? min(d.y, -1e-4) : -1e-4;
    float hit = step(d.y, -1e-4);
    float scale = min(iResolution.x, iResolution.y) / 720.0;

    // How the music stood a moment ago: spin runs at a steady rate plus a
    // step on each kick; kick and bass decay from the last hit.
    // Playing while kicks keep landing; the breakdown has none.
    float play = 1.0 - smoothstep(0.8, 1.5, music.sinceKick);
    float spinRate = 0.25 + 0.35 * play;
    float doneNow = 1.0 - saturate(music.kick / 0.9);
    vec2 pixel = floor(uv * min(iResolution.x, iResolution.y));
    float dither = spiralSwarmRand(uint(int(pixel.x) + 8192) * 0x2c1b3c6du + uint(int(pixel.y) + 8192) * 0x297a2d39u);

    for (int j = 0; j < spiralSwarmLayers; j++) {
        // Each layer holds a slice of the points' random lift. Every pixel
        // looks at a random height within the slice, so the slices fill the
        // slab instead of showing as a few separate sheets.
        float hj = (float(j) + 0.5) / float(spiralSwarmLayers) - 0.5;
        float lift0 = hj * 0.12 * (1.0 + 3.0 * music.bass);
        vec3 p = eye + d * ((lift0 - eye.y) / dy);
        float swell0 = 1.0 + music.kick * 0.12 + music.drop * 0.3;
        float radius0 = length(p.xz) / swell0;
        float hjPixel = hj + (fract(dither * 7.31 + float(j) * 0.618) - 0.5) / float(spiralSwarmLayers);
        float f = saturate(radius0 / 1.75);
        float s = musicFast(0.02 + f * 0.9);
        // Meet the sheet again, with the spectrum's wave in it.
        float waveShape = 0.25 * sin(atan(p.z, p.x) * 3.0 + music.travel);
        lift0 = hj * 0.12 * (1.0 + 3.0 * music.bass);
        p = eye + d * ((lift0 + s * waveShape - eye.y) / dy);
        // Pixels per world unit across the sheet, from screen derivatives.
        mat2 jac = mat2(dFdx(p.xz), dFdy(p.xz));
        float det = jac[0][0] * jac[1][1] - jac[0][1] * jac[1][0];
        mat2 toPixels = abs(det) > 1e-12 ? inverse(jac) : mat2(0.0);

        // A point's light grows with its area; the drawn spot is at least a
        // pixel across so it does not shimmer.
        float size = 1.0 + s * 2.5 + music.kick;
        float sigma = max(size * scale * 0.4, 0.6);
        float energy = size * size * 0.36 / (sigma * sigma);

        float best = 0.0, haze = 0.0, halo = 0.0, arm = 0.0;
        for (int k = 0; k < spiralSwarmTrail; k++) {
            float age = spiralSwarmAge(k, dither);
            bool sameKick = music.sinceKick >= age;
            float kickThen = sameKick ? min(music.kick * exp(22.0 * age), 0.9) : 0.0;
            float fresh = saturate(music.kick - kickThen);
            float dk = doneNow - (sameKick ? 1.0 - kickThen / 0.9 : 0.0);
            float spinK = music.spin - spinRate * age - 0.15 * dk;
            float bassK = max(music.bass - 0.4 * fresh, 0.0);
            // Before a fresh kick the low bands were quieter: less wave, less swell.
            float sK = s * mix(1.0, 0.55, fresh * (1.0 - f));
            float liftK = hjPixel * 0.12 * (1.0 + 3.0 * bassK) + sK * waveShape;
            vec2 q = (eye + d * ((liftK - eye.y) / dy)).xz;
            float swellK = 1.0 + sK * 0.22 + kickThen * 0.12 + music.drop * 0.3;
            float radius = length(q) / swellK;
            float fk = saturate(radius / 1.75);
            float phi = atan(q.y, q.x) - radius * 2.6 - spinK * (1.1 - 0.6 * fk);
            float n = floor(phi / 1.5707963 + 0.5);
            float sigmaA = phi - n * 1.5707963;
            float armN = mod(n, 4.0);
            if (k == 0) {
                // Velvet's points are far denser than the ones drawn here; the
                // rest read as a faint haze filling the arm.
                float halfW = 0.5 * (0.5 - 0.2 * fk) * radius;
                haze = smoothstep(halfW + 0.04, halfW - 0.04, abs(sigmaA) * radius)
                     * smoothstep(0.1, 0.3, radius) * smoothstep(1.85, 1.6, radius);
                // Velvet blooms the bright core; a soft wider arm stands in.
                halo = smoothstep(halfW + 0.25, halfW - 0.05, abs(sigmaA) * radius)
                     * smoothstep(0.0, 0.3, radius) * smoothstep(2.2, 1.5, radius);
                arm = armN;
            }
            // Cells in (radius, distance across the arm). Each column's rows are
            // staggered, so points spinning along their radius do not line up
            // into rings.
            float column = floor(sigmaA * radius / spiralSwarmCell);
            float stagger = spiralSwarmRand(uint(int(column) + 4096) * 0x165667b1u + uint(j) * 0x9e3779b9u);
            vec2 cell = vec2(floor(radius / spiralSwarmCell + stagger), column);
            uint seed = uint(j) * 0x9e3779b9u + uint(armN) * 0x85ebca6bu
                      + uint(int(cell.x) + 4096) * 0x27d4eb2fu + uint(int(cell.y) + 4096) * 0x165667b1u;
            vec2 jit = vec2(spiralSwarmRand(seed), spiralSwarmRand(seed + 1u));
            vec2 pc = (cell + 0.1 + 0.8 * jit - vec2(stagger, 0.0)) * spiralSwarmCell;
            float rp = pc.x, sp = pc.y / max(pc.x, 1e-3);
            float fp = saturate(rp / 1.75);
            // Points thin out toward the centre, as Velvet's sqrt radius makes them.
            float there = step(0.15, rp) * step(rp, 1.75) * step(abs(sp), 0.5 * (0.5 - 0.2 * fp))
                        * step(spiralSwarmRand(seed + 2u), (rp - 0.15) / rp * 1.3);
            float thp = n * 1.5707963 + sp + rp * 2.6 + spinK * (1.1 - 0.6 * fp);
            vec2 pp = vec2(cos(thp), sin(thp)) * rp * swellK;
            vec2 off = toPixels * (pp - q);
            best = max(best, there * exp(-dot(off, off) / (2.0 * sigma * sigma)) * pow(0.02, age));
        }
        vec3 tint = musicHSV(mix(music.keyHue, music.chordHue, f) + f * 0.45 + arm * 0.02, 0.8 - s * 0.4, 1.0);
        float bright = (0.012 + s * s * 0.35 + music.beat * 0.02) * (0.35 + 0.65 * f);
        // Narrower arms near the rim pack their points closer.
        float crowd = 0.4 / (0.5 - 0.2 * f);
        c += tint * bright * crowd * hit * (12.0 * energy * best + 0.6 * size * size * haze + 4.0 * bright * halo);
    }
    return vec4(c, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
