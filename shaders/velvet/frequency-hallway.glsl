// Frequency hallway: a music scene from Velvet Audiophilia, ported from Metal.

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

// Frequency hallway: a corridor of spectrum bars rushing toward the camera,
// bass on the floor, up the walls, treble on the ceiling; a gate of light
// runs down the hall on every beat. Velvet draws the bars as instanced boxes;
// here each pixel's ray visits the few slices where it runs close to a wall
// and tests the front face (at the slice's plane) and the inner face (at the
// bar's height) of the bar it passes, as Spectrum bars does.
const float hallW = 1.6, hallH = 1.0, hallDz = 0.7, hallSlices = 32.0, hallFov = 1.1;
const float hallBand = 0.72, hallLen = 0.28;

vec3 hallEye(MusicInputs music) { return vec3(music.sway * 0.12, -0.05, 0.0); }
vec3 hallTarget(MusicInputs music) { return vec3(music.sway * 0.05, -0.02, 10.0); }

// World size of one pixel per unit of depth.
float hallPixel() { return 2.0 * tan(hallFov * 0.5) * velvetNarrow() / min(iResolution.x, iResolution.y); }

// Velvet's neon rim is two 720p pixels wide; at lower resolution it becomes
// a one-pixel line dimmed by how much of the pixel it would cover.
float hallRim(vec2 edgeWorld, vec2 pixelWorld) {
    vec2 line = pixelWorld * iResolution.y / 720.0 * 1.6;
    vec2 width = max(line, pixelWorld);
    vec2 r = smoothstep(width, width * 0.4, edgeWorld) * line / width;
    return max(r.x, r.y);
}

// Bar i (0..19, bass in the middle of the floor) in slice at z0: its height,
// live level and colour.
void hallBar(float i, float z0, MusicInputs music, out float h, out vec3 col, out float edge) {
    float depth = saturate(z0 / (hallSlices * hallDz));
    float x = 0.03 + i / 19.0 * 0.92;
    float liveS = musicFast(x);
    float s = depth < 0.08 ? mix(liveS, musicHistory(x, depth * 0.55), smoothstep(0.0, 0.08, depth))
                           : musicHistory(x, depth * 0.55);
    float e = saturate(s * (0.85 + 0.8 * x));
    h = 0.015 + pow(e, 1.5) * 0.6 * (0.85 + 0.3 * music.build);
    float fog = exp(-z0 * 0.15) * smoothstep(0.1, 1.6, z0);
    float lit = saturate(liveS * (0.85 + 0.8 * x));
    lit *= lit;
    vec3 tint = musicHSV(music.keyHue + x * 0.55 - depth * 0.1, 0.85 - 0.3 * lit, 1.0);
    col = tint * (0.12 + lit * 2.4 + music.kick * 0.2 + music.drop * 0.6) * fog;
    edge = 0.04 + 0.3 * lit;
}

// One bar seen along the ray. `a0`/`a1` are the ray's coordinate across the
// bar's lane and `n0`/`n1` its distance in from the surface, at the slice's
// front (z0) and at the far end of the bar (z0 + len). `centre` and `w` give
// the lane; `perp` is the eye's distance from the surface.
vec3 hallFaces(float i, float z0, float a0, float n0, float a1, float n1, float centre, float w,
               float perp, vec3 eye, vec3 d, MusicInputs music) {
    if (min(n0, n1) > hallBand) return vec3(0.0);
    float h, edge;
    vec3 col;
    hallBar(i, z0, music, h, col, edge);
    vec3 c = vec3(0.0);
    float px = hallPixel();
    // Front face: in the plane z = z0, from the surface in to height h.
    float across = abs(a0 - centre);
    if (z0 > 0.05 && across <= w * 0.5 && n0 >= 0.0 && n0 <= h) {
        vec2 edgeW = vec2(w * 0.5 - across, min(n0, h - n0));
        float rim = hallRim(edgeW, vec2(px * z0));
        c += col * max(edge, rim);
    }
    // Inner face: the plane at height h, from z0 to z0 + len.
    if (n0 > h && n1 <= h) {
        float f = (n0 - h) / max(n0 - n1, 1e-5);
        float z = z0 + f * hallLen;
        float ac = abs(mix(a0, a1, f) - centre);
        if (z > 0.05 && ac <= w * 0.5) {
            float pz = px * z;
            vec2 edgeW = vec2(w * 0.5 - ac, min(z - z0, z0 + hallLen - z));
            vec2 pixelW = vec2(pz, pz * z / max(perp - h, 0.05));
            float rim = hallRim(edgeW, pixelW);
            c += col * 0.6 * max(edge, rim);
        }
    }
    return c;
}

// Ray z at which |coordinate| reaches `limit` (eye inside the hall).
float hallReach(float e, float slope, float limit) {
    return abs(slope) < 1e-5 ? 1e5 : (sign(slope) * limit - e) / slope;
}

// Fraction of a pixel of width `p` centred at v that lies in [lo, hi].
float hallCover(float v, float p, float lo, float hi) {
    return saturate((min(v + 0.5 * p, hi) - max(v - 0.5 * p, lo)) / p);
}

vec4 musicScene(vec2 uv, MusicInputs music) {
    vec3 eye = hallEye(music), target = hallTarget(music);
    // Glow at the vanishing point.
    vec2 vp = musicProject(vec3(0.0, 0.0, 40.0), eye, target, hallFov).xy;
    float r = length(uv - vp);
    vec3 hot = musicHSV(music.chordHue, 0.45, 1.0);
    vec3 haze = musicHSV(music.keyHue + 0.6, 0.8, 1.0);
    vec3 c = hot * exp(-r * 22.0) * (0.25 + 0.9 * music.level + 1.5 * music.drop + 0.4 * music.beat);
    c += haze * exp(-r * 5.0) * (0.02 + 0.06 * music.loudness + 0.2 * music.drop);

    vec3 d = musicRay(uv, eye, target, hallFov);
    if (d.z <= 1e-4) return vec4(c, 1.0);
    vec2 slope = d.xy / d.z;
    // The stretch of the hall where the ray is close enough to a surface to
    // meet a bar, and where it leaves the hall.
    float zExit = min(hallReach(eye.x, slope.x, hallW), hallReach(eye.y, slope.y, hallH));
    float zEnter = min(hallReach(eye.x, slope.x, hallW - hallBand), hallReach(eye.y, slope.y, hallH - hallBand));
    float moved = music.travel * 4.0 / hallDz, fr = fract(moved);
    float first = max(0.0, ceil((zEnter - hallLen - 0.4) / hallDz + fr));
    float last = min(hallSlices - 1.0, floor((zExit - 0.4) / hallDz + fr));
    float wH = hallW / 6.0 * 0.78, wV = 2.0 * hallH / 8.0 * 0.78;
    for (int n = 0; n < 24; n++) {
        float s = first + float(n);
        if (s > last) break;
        float z0 = (s - fr) * hallDz + 0.4;
        vec2 p0 = eye.xy + slope * z0, p1 = p0 + slope * hallLen;
        float sx = p0.x < 0.0 ? -1.0 : 1.0, sy = p0.y < 0.0 ? -1.0 : 1.0;
        // Floor or ceiling: lanes run out from the middle.
        float j = clamp(floor(abs(p0.x) / (hallW / 6.0)), 0.0, 5.0);
        float iH = sy < 0.0 ? j : 19.0 - j;
        c += hallFaces(iH, z0, abs(p0.x), hallH - sy * p0.y, sx * p1.x, hallH - sy * p1.y,
                       (j + 0.5) * hallW / 6.0, wH, hallH - sy * eye.y, eye, d, music);
        // Wall: lanes run up from the floor.
        float jv = clamp(floor((p0.y + hallH) / (2.0 * hallH / 8.0)), 0.0, 7.0);
        c += hallFaces(6.0 + jv, z0, p0.y, hallW - sx * p0.x, p1.y, hallW - sx * p1.x,
                       -hallH + (jv + 0.5) * 2.0 * hallH / 8.0, wV, hallW - sx * eye.x, eye, d, music);
    }

    // Beat gates: a frame of light for this beat and the last, rushing in.
    float beatLength = 60.0 / max(music.tempo, 60.0);
    vec3 gateColor = musicHSV(music.chordHue + 0.08, 0.35, 1.0) * 1.4;
    for (int g = 0; g < 2; g++) {
        float since = music.sinceBeat + float(g) * beatLength;
        float z = max(9.0 - since * 14.0, 0.05);
        float strength = exp(-since * 1.6) * smoothstep(0.2, 1.2, z) * saturate(music.confidence + 0.3);
        if (strength < 1e-3) continue;
        vec2 p = eye.xy + slope * z;
        float pw = hallPixel() * z, t = 0.03;
        // Four bars, each overlapping its neighbours at the corners.
        float k = hallCover(p.x, pw, -hallW - t, hallW + t) * (hallCover(p.y, pw, -hallH, -hallH + t) + hallCover(p.y, pw, hallH - t, hallH))
                + hallCover(p.y, pw, -hallH - t, hallH + t) * (hallCover(p.x, pw, -hallW, -hallW + t) + hallCover(p.x, pw, hallW - t, hallW));
        c += gateColor * strength * k;
    }
    return vec4(c, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
