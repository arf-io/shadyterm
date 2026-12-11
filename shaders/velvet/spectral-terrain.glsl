// Spectral terrain: a music scene from Velvet Audiophilia, ported from Metal.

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

// Spectral terrain: the last six seconds of spectrum as a wireframe height
// field, bass along the middle, treble at the edges. Velvet draws 180 rows of
// triangle strips additively; here each pixel's ray is marched through the
// rows from front to back, and every place it crosses the sheet adds that
// patch's colour and its wire grid.
vec3 spectralTerrainEye(MusicInputs music) {
    return vec3(sin(music.travel * 0.05) * 0.6, 1.5 + music.kick * 0.12 + music.drop * 0.4, -2.2);
}
const vec3 spectralTerrainTarget = vec3(0.0, 0.35, 7.0);
const float spectralTerrainFov = 1.0;
// Height before the 1.7 world scale; x 0..1 across, age 0 now .. 1 oldest.
float spectralTerrainHeight(MusicInputs music, float x, float age) {
    float f = abs(x - 0.5) * 2.0;
    float h = musicHistory(0.04 + f * 0.92, age * 0.98);
    return h * h * (0.8 + 0.5 * music.build);
}
vec3 spectralTerrainColor(MusicInputs music, float h, float age) {
    vec3 low = musicHSV(music.keyHue + 0.55, 0.85, 1.0), high = musicHSV(music.chordHue + 0.05, 0.6, 1.0);
    float fade = smoothstep(1.0, 0.55, age) * smoothstep(0.0, 0.03, age);
    return mix(low, high, saturate(h * 1.4)) * (0.06 + 0.9 * h) * fade;
}
// Share of a pixel `fw` wide (in grid units) covered by wires `w` wide,
// centred where fract(l) = 0.5: Velvet's fwidth wire, box-filtered.
float spectralTerrainWire(float l, float fw, float w) {
    if (fw >= 1.0) return saturate(w);
    float dist = abs(fract(l) - 0.5);
    float lo = max(dist - 0.5 * fw, -0.5 * w), hi = min(dist + 0.5 * fw, 0.5 * w);
    float near = max(hi - lo, 0.0);
    // The next wire over, when the pixel reaches past the cell edge.
    float d2 = 1.0 - dist;
    near += max(min(d2 + 0.5 * fw, 0.5 * w) - max(d2 - 0.5 * fw, -0.5 * w), 0.0);
    return saturate(near / fw);
}

vec4 musicScene(vec2 uv, MusicInputs music) {
    vec3 key = musicHSV(music.keyHue, 0.65, 1.0);
    float horizon = exp(-abs(uv.y - 0.62) * 10.0);
    vec3 c = mix(vec3(0.004, 0.002, 0.014), vec3(0.02, 0.006, 0.05), uv.y);
    c += key * horizon * (0.05 + 0.35 * music.bass + 0.6 * music.drop);

    vec3 eye = spectralTerrainEye(music);
    vec3 fw = normalize(spectralTerrainTarget - eye), rt = normalize(cross(fw, vec3(0.0, 1.0, 0.0))), up = cross(rt, fw);
    float k = 1.0 / tan(spectralTerrainFov * 0.5) / velvetNarrow();
    // Unnormalised ray, so a pixel step moves it by exactly `pix` along rt or up.
    vec3 d = fw + (rt * (uv.x - 0.5) + up * (uv.y - 0.5)) * 2.0 / k;
    float pix = 2.0 / k / max(1.0, min(iResolution.x, iResolution.y));
    // Velvet's wires are about two pixels wide at 720 lines.
    float velvetPx = max(1.0, min(iResolution.x, iResolution.y)) / 720.0;
    if (d.z <= 0.0) return vec4(c, 1.0);

    // Rows lie between z 0.4 and 16.4; the sheet between y 0 and 1.7 * 1.3.
    const float zNear = 0.4, zFar = 16.4, yTop = 2.21;
    float slope = d.y / d.z;
    float za = zNear, zb = zFar;
    if (abs(slope) > 1e-5) {
        float zTop = eye.z + (yTop - eye.y) / slope, zBottom = eye.z + (0.0 - eye.y) / slope;
        za = max(za, min(zTop, zBottom));
        zb = min(zb, max(zTop, zBottom));
    } else if (eye.y > yTop || eye.y < 0.0) {
        zb = za - 1.0;
    }
    if (zb <= za) return vec4(c, 1.0);

    // Samples on one fixed grid of depths shared by every pixel, spaced evenly
    // in perspective (dense near, sparse far). Each ray walks only the part
    // of the grid inside its range. A grid chosen per ray would catch a thin
    // ridge in one pixel and miss it in the next, which smears it into
    // streaks; a shared grid keeps neighbouring pixels in agreement, as
    // Velvet's fixed rows do.
    const int steps = 64;
    float base = zNear - eye.z, ratio = log((zFar - eye.z) / base) / float(steps);
    int ia = int(floor(log((za - eye.z) / base) / ratio));
    int ib = int(ceil(log((zb - eye.z) / base) / ratio));
    ia = clamp(ia, 0, steps);
    ib = clamp(ib, 0, steps);
    float zPrev = 0.0, gPrev = 0.0, hPrev = 0.0;
    vec3 terrain = vec3(0.0), glow = vec3(0.0);
    // The haze is weighted by each sample's share of the ray, so it does not
    // depend on how many samples the ray gets.
    float glowStep = ratio * (2.2 + 5.0 * music.drop);
    for (int j = 0; j <= steps; j++) {
        int i = ia + j;
        if (i > ib) break;
        float z = eye.z + base * exp(ratio * float(i));
        float tau = (z - eye.z) / d.z;
        vec3 p = eye + d * tau;
        float x = p.x / 9.0 + 0.5;
        float age = (z - zNear) / (zFar - zNear);
        float h = spectralTerrainHeight(music, saturate(x), age);
        float g = p.y - h * 1.7;
        // A faint haze above the loud ridges stands in for Velvet's bloom.
        // It fades out before the ray leaves the range, so it has no edge.
        if (g > 0.0 && abs(x - 0.5) < 0.5)
            glow += spectralTerrainColor(music, h, age) * h * exp(-g * 5.0) * glowStep * saturate((yTop - p.y) / 0.6);
        if (j > 0 && (g > 0.0) != (gPrev > 0.0)) {
            float f = gPrev / (gPrev - g);
            float zc = mix(zPrev, z, f);
            float tc = (zc - eye.z) / d.z;
            vec3 pc = eye + d * tc;
            float xc = pc.x / 9.0 + 0.5;
            if (xc >= 0.0 && xc <= 1.0) {
                float ac = (zc - zNear) / (zFar - zNear);
                float hc = mix(hPrev, h, f);
                // Surface normal from the height's slope along and across.
                float hz = (h - hPrev) * 1.7 / max(z - zPrev, 1e-4);
                float hx = (spectralTerrainHeight(music, saturate(xc + 0.004), ac) - hc) * 1.7 / (0.004 * 9.0);
                vec3 n = vec3(-hx, 1.0, -hz);
                float nd = dot(n, d);
                nd = sign(nd) * max(abs(nd), 1e-3);
                // How far the crossing slides on the sheet for a one-pixel step.
                vec3 su = tc * pix * up - d * (tc * pix * dot(n, up) / nd);
                vec3 sr = tc * pix * rt - d * (tc * pix * dot(n, rt) / nd);
                vec2 lc = vec2(xc * 96.0, ac * 90.0);
                vec2 scale = vec2(96.0 / 9.0, 90.0 / (zFar - zNear));
                vec2 lw = abs(vec2(su.x, su.z) * scale) + abs(vec2(sr.x, sr.z) * scale);
                lw = min(lw, vec2(8.0));
                float wx = spectralTerrainWire(lc.x, lw.x, 2.0 * lw.x * velvetPx);
                float wy = spectralTerrainWire(lc.y, lw.y, 2.0 * lw.y * velvetPx);
                float wire = 1.0 - (1.0 - wx) * (1.0 - wy);
                terrain += spectralTerrainColor(music, hc, ac) * (0.04 + wire * (1.0 + music.hat * 0.5));
            }
        }
        zPrev = z; gPrev = g; hPrev = h;
    }
    c += terrain + glow;
    return vec4(c, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
