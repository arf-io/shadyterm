// Aurora: a music scene from Velvet Audiophilia, ported from Metal.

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

// Aurora: nine folded curtains of light over a starry sky and a dark ridge of
// hills. Each curtain's height along its length is one frequency band's last
// six seconds. Velvet draws the curtains as additive triangle strips; here
// each pixel's ray is intersected with every curtain's folded wall (a curve
// in the ground plane, extruded upward), and each wall it passes through adds
// its light.
float auroraHash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float auroraRidge(float x) {
    return 0.27 + 0.05 * sin(x * 5.0 + 1.3) + 0.025 * sin(x * 13.0 + 0.4) + 0.008 * sin(x * 41.0);
}
// Depth of curtain i's fold at position s along it.
float auroraFold(float s, float i, float drift) {
    return 3.5 + i * 0.9 + sin(s * 5.0 + i * 1.7 + drift) * 1.8 + sin(s * 11.0 - i + drift * 0.6) * 0.5;
}

vec3 auroraSky(vec2 uv, MusicInputs music) {
    vec3 key = musicHSV(music.keyHue + 0.33, 0.7, 1.0);
    vec3 sky = mix(vec3(0.004, 0.006, 0.014), vec3(0.001, 0.001, 0.005), saturate(uv.y));
    // Air near the horizon lit faintly by the curtains.
    sky += key * exp(-max(uv.y - 0.3, 0.0) * 14.0) * (0.006 + 0.025 * music.loudness + 0.06 * music.drop);
    // Stars on a hash grid, twinkling individually with the hats.
    vec2 g = uv * 90.0;
    vec2 cell = floor(g);
    float n = auroraHash(cell);
    vec2 off = vec2(auroraHash(cell + 3.1), auroraHash(cell + 7.7)) - 0.5;
    float d = length(g - cell - 0.5 - off * 0.7);
    float star = step(0.88, n) * smoothstep(0.16, 0.0, d) * (0.15 + 0.85 * fract(n * 37.0));
    float twinkle = 1.0 + music.hat * 1.4 * step(0.5, fract(n * 91.0 + floor(music.spin * 3.0) * 0.37));
    sky += vec3(0.8, 0.85, 1.0) * star * 0.55 * twinkle * smoothstep(0.2, 0.4, uv.y);
    // Dark ridge of hills along the bottom.
    float ridge = auroraRidge(uv.x);
    sky *= smoothstep(ridge - 0.004, ridge + 0.004, uv.y);
    return sky;
}

// Light where the ray meets curtain i at position s, height y. `soft` is
// the world length of about ten of Velvet's pixels at that distance.
vec3 auroraCurtain(MusicInputs music, float i, float s, float y, float drift, float swell, float soft) {
    if (s <= 0.0 || s >= 1.0) return vec3(0.0);
    float band = 0.05 + i / 8.0 * 0.85;
    // Newest sound enters at one end and flows along; alternate directions.
    float along = mod(i, 2.0) < 0.5 ? s : 1.0 - s;
    float base = 1.9 + i * 0.22 + 0.45 * sin(s * 4.0 + i * 0.9 + drift * 0.3);
    if (y < base - 8.0 * soft) return vec3(0.0);
    float hm = musicHistory(band, along * 0.9);
    float height = (0.5 + 3.4 * pow(hm, 1.2)) * swell;
    float v = (y - base) / height;
    if (v > 1.0) return vec3(0.0);
    float now = musicSpectrum(band);
    vec3 low = musicHSV(music.keyHue + 0.33 + i * 0.025, 0.85, 1.0);
    float ends = smoothstep(0.0, 0.15, s) * smoothstep(1.0, 0.85, s);
    float energy = (0.05 + 0.75 * hm * hm) * (0.35 + 1.6 * now) * (0.6 + 0.4 * swell) * ends;
    vec3 color = low * energy;
    // Bright lower hem, soft fade to the top.
    float profile = exp(-v * 5.0) * 1.3 + 0.5 * pow(1.0 - v, 1.5);
    profile *= smoothstep(0.0, 0.04, v);
    // Below the hem, its light spills a few pixels down, as Velvet's bloom
    // spreads it, so a bright hem has no hard lower edge.
    float spill = 1.8 * 0.4 * exp(-abs(y - base) / soft);
    profile = v < 0.0 ? spill : max(profile, spill);
    // Upper reaches turn toward the chord's colour.
    float lum = max(max(color.r, color.g), color.b);
    vec3 high = musicHSV(music.chordHue + 0.72, 0.75, 1.0) * lum;
    vec3 c = mix(color, high, smoothstep(0.08, 0.55, v));
    // Vertical rays that shimmer with the hats and slide with the music's spin.
    float x = s * 256.0;
    float rays = 0.55 + 0.25 * sin(x * 0.29 + sin(x * 0.05) * 3.0 + music.spin * 0.5)
               + 0.15 * sin(x * 0.83 - music.spin * 0.8 + v * 1.5) + 0.08 * sin(x * 2.9 + sin(x * 0.13) * 5.0);
    rays *= 1.0 + music.hat * 0.7 * sin(x * 1.9 + sin(x * 0.21) * 3.0 + music.spin * 4.0);
    return c * profile * max(rays, 0.0);
}

vec4 musicScene(vec2 uv, MusicInputs music) {
    vec3 c = auroraSky(uv, music);

    vec3 eye = vec3(sin(music.travel * 0.02) * 0.6, 0.0, -2.5);
    vec3 d = musicRay(uv, eye, vec3(0.0, 2.9, 6.0), 1.25);
    // One of Velvet's pixels (720 lines) as an angle, for screen-sized softening.
    float pixel = 2.0 * tan(1.25 * 0.5) * velvetNarrow() / 720.0;
    if (d.z <= 1e-3) return vec4(c, 1.0);
    float drift = music.travel * 0.15;
    float swell = 1.0 + 2.0 * max(music.build - 0.5, 0.0) + 1.3 * music.drop;
    const int samples = 6;
    for (int ii = 0; ii < 9; ii++) {
        float i = float(ii);
        float width = 16.0 + i * 2.0;
        // The fold keeps the wall within 2.3 of its mean depth.
        float mid = 3.5 + i * 0.9;
        float ta = (mid - 2.3 - eye.z) / d.z, tb = (mid + 2.3 - eye.z) / d.z;
        float gPrev = 0.0, tPrev = 0.0;
        for (int j = 0; j <= samples; j++) {
            float t = mix(ta, tb, float(j) / float(samples));
            vec3 p = eye + d * t;
            float s = p.x / width + 0.5;
            float g = p.z - auroraFold(s, i, drift);
            if (j > 0 && (g > 0.0) != (gPrev > 0.0)) {
                // Two secant steps onto the wall.
                float t0 = tPrev, t1 = t, g0 = gPrev, g1 = g;
                for (int r = 0; r < 2; r++) {
                    float tm = t0 - g0 * (t1 - t0) / (g1 - g0);
                    vec3 pm = eye + d * tm;
                    float gm = pm.z - auroraFold(pm.x / width + 0.5, i, drift);
                    if ((gm > 0.0) == (g0 > 0.0)) { t0 = tm; g0 = gm; } else { t1 = tm; g1 = gm; }
                }
                float th = t0 - g0 * (t1 - t0) / (g1 - g0);
                vec3 ph = eye + d * th;
                float soft = th * pixel * 10.0;
                c += auroraCurtain(music, i, ph.x / width + 0.5, ph.y, drift, swell, soft);
            }
            gPrev = g; tPrev = t;
        }
    }
    return vec4(c, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
