// Equalizer rings: a music scene from Velvet Audiophilia, ported from Metal.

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

// Equalizer rings: nine rings of spectrum bars around a glowing core, bass
// inside and treble outside, each bar with a falling peak cap and a dim
// reflection in the floor. Velvet draws 1152 camera-facing bars; here each
// pixel's ray meets every ring's cylinder, finds the bar at that angle and
// intersects that bar's own camera-facing plane (and its neighbours').
const float ringsCount = 9.0, ringsBars = 128.0, ringsFov = 0.95;
const vec3 ringsTarget = vec3(0.0, 0.05, 0.0);

vec3 ringsEye(MusicInputs music) {
    float around = music.travel * 0.035 + music.sway * 0.05;
    float rise = 1.75 + 0.3 * sin(music.travel * 0.021) - music.drop * 0.35;
    float back = 3.7 - music.drop * 0.4;
    return vec3(sin(around) * back, rise, -cos(around) * back);
}

// Fraction of a pixel of width `p` centred at v that lies in [lo, hi].
float ringsCover(float v, float p, float lo, float hi) {
    return saturate((min(v + 0.5 * p, hi) - max(v - 0.5 * p, lo)) / p);
}

vec3 ringsBackdrop(vec2 uv, vec3 eye, vec3 ray, MusicInputs music) {
    vec2 core = musicProject(vec3(0.0, 0.18, 0.0), eye, ringsTarget, ringsFov).xy;
    vec2 d = uv - core;
    float r = length(d * vec2(1.0, 1.25));
    float lowEnd = music.sub * 0.5 + music.bass * 0.5;
    float flare = music.kick * 0.8 + music.drop * 1.6;
    vec3 hot = musicHSV(music.chordHue, 0.35, 1.0);
    vec3 halo = musicHSV(music.keyHue + 0.08, 0.75, 1.0);
    vec3 col = hot * exp(-r * (22.0 - 8.0 * flare)) * (0.6 + 1.6 * lowEnd + 2.0 * flare);
    col += halo * exp(-r * 6.0) * (0.03 + 0.12 * lowEnd + 0.3 * flare);
    // Floor glow: a flattened ellipse under the core.
    float floorGlow = exp(-length(d * vec2(0.9, 3.2)) * 5.0);
    col += halo * floorGlow * (0.02 + 0.06 * music.level);
    col += vec3(0.004, 0.003, 0.012) * (1.0 - uv.y * 0.5);
    // Kick shockwave across the floor.
    if (ray.y < -0.01) {
        vec3 hit = eye + ray * (-eye.y / ray.y);
        float rr = length(hit.xz);
        float front = 0.6 + music.sinceKick * 5.5;
        float wave = exp(-abs(rr - front) * 9.0) * exp(-music.sinceKick * 2.2) * (0.25 + 0.75 * music.bass);
        float fade = exp(-max(0.0, rr - 1.0) * 0.45);
        col += halo * wave * fade * 0.55;
    }
    return col;
}

// One ring met by the ray at distance t: the bar there and its neighbours.
vec3 ringsAt(float ring, float t, vec3 eye, vec3 ray, MusicInputs music, float pixel) {
    vec3 hit = eye + ray * t;
    float f = ring / (ringsCount - 1.0);
    float dir = mod(ring, 2.0) < 0.5 ? 1.0 : -1.0;
    float offset = music.spin * dir * (0.55 - 0.3 * f) + ring * 0.37;
    float pulse = music.kick * 0.07 * (1.0 - f) + music.drop * 0.25;
    float radius = (0.95 + ring * 0.25) * (1.0 + pulse);
    float width = radius * 6.2831853 / ringsBars * 0.55;
    float gain = (0.55 + 0.9 * f) * (0.85 + 0.3 * music.build);
    float centre = floor((atan(hit.z, hit.x) - offset) / 6.2831853 * ringsBars - 0.5 + 0.5);

    // Frequency changes by a hair between neighbours, so they share it.
    float bar = mod(centre, ringsBars);
    float along = abs(bar / ringsBars * 2.0 - 1.0);
    float x = saturate((ring + along) / ringsCount) * 0.94 + 0.03;
    float s = musicFast(x);
    float h = 0.03 + pow(s, 1.6) * gain;
    // The cap needs the peak only when the ray passes above the bar.
    float pk = 0.0, peakH = -10.0;
    if (hit.y > h - 0.1) {
        pk = musicPeak(x);
        peakH = 0.03 + pow(pk, 1.6) * gain;
    }
    float capH = 0.018 + 0.01 * f;
    vec3 tint = musicHSV(mix(music.keyHue, music.chordHue, f) + f * 0.6 + along * 0.05, 0.85 - 0.3 * s, 1.0);
    vec3 capColor = mix(tint, vec3(1.0), 0.5) * (0.04 + pk * pk * (1.0 + 1.4 * f));
    float lit = 0.025 + s * s * (0.7 + 1.1 * f) + music.beat * 0.04;

    vec3 c = vec3(0.0);
    for (int k = -1; k <= 1; k++) {
        float angle = (centre + float(k) + 0.5) / ringsBars * 6.2831853 + offset;
        vec3 base = vec3(cos(angle), 0.0, sin(angle)) * radius;
        vec3 toEye = eye - base;
        // The bar turns to face the camera: its plane holds `side` and up.
        vec3 normal = normalize(vec3(toEye.x, 0.0, toEye.z));
        vec3 side = vec3(normal.z, 0.0, -normal.x);
        float den = dot(ray, normal);
        if (abs(den) < 1e-4) continue;
        float tp = dot(base - eye, normal) / den;
        if (tp <= 0.0) continue;
        vec3 p = eye + ray * tp;
        float u = dot(p - base, side);
        float pw = pixel * tp;
        float cu = ringsCover(u, pw, -0.5 * width, 0.5 * width);
        if (cu > 0.0) {
            // Bar, brightening toward its top, and its reflection below the floor.
            float cb = ringsCover(p.y, pw, 0.0, h);
            c += tint * lit * mix(0.12, 1.0, saturate(p.y / h)) * cu * cb;
            float cr = ringsCover(p.y, pw, -h * 0.55, 0.0);
            c += tint * (0.01 + s * s * 0.3) * (1.0 - saturate(-p.y / (h * 0.55))) * cu * cr;
        }
        // Peak cap, a little wider than the bar, with a soft glow standing in for bloom.
        float cc = ringsCover(u, pw, -0.575 * width, 0.575 * width);
        if (cc > 0.0 && peakH > -1.0) {
            float y0 = peakH + 0.015;
            float cy = ringsCover(p.y, pw, y0, y0 + capH);
            float glow = exp(-abs(p.y - y0 - 0.5 * capH) / 0.03) * 0.12;
            c += capColor * cc * (cy + glow);
        }
    }
    return c;
}

vec4 musicScene(vec2 uv, MusicInputs music) {
    vec3 eye = ringsEye(music);
    vec3 ray = musicRay(uv, eye, ringsTarget, ringsFov);
    vec3 c = ringsBackdrop(uv, eye, ray, music);
    float pixel = 2.0 * tan(ringsFov * 0.5) * velvetNarrow() / min(iResolution.x, iResolution.y);
    float a = dot(ray.xz, ray.xz), b = dot(eye.xz, ray.xz), e2 = dot(eye.xz, eye.xz);
    for (int i = 0; i < 9; i++) {
        float ring = float(i);
        float f = ring / (ringsCount - 1.0);
        float pulse = music.kick * 0.07 * (1.0 - f) + music.drop * 0.25;
        float radius = (0.95 + ring * 0.25) * (1.0 + pulse);
        // Both crossings of the ring's cylinder: the drawing is additive, so
        // the far side shows through. Inside the cylinder only one is ahead.
        float disc = b * b - a * (e2 - radius * radius);
        if (disc < 0.0) continue;
        float q = sqrt(disc);
        float t0 = (-b - q) / a, t1 = (-b + q) / a;
        float top = 1.9;
        if (t0 > 0.0) {
            float y = eye.y + ray.y * t0;
            if (y > -1.0 && y < top) c += ringsAt(ring, t0, eye, ray, music, pixel);
        }
        if (t1 > 0.0) {
            float y = eye.y + ray.y * t1;
            if (y > -1.0 && y < top) c += ringsAt(ring, t1, eye, ray, music, pixel);
        }
    }
    return vec4(c, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
