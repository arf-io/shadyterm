// Ridgelines: a music scene from Velvet Audiophilia, ported from Metal.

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

// Ridgelines: eighty spectrum lines stacked into the distance, the newest in
// front and about six seconds of music behind. Each line is an opaque dark
// ribbon under a bright ridge, so nearer ranges hide the ones behind them.
// Velvet draws the ribbons far to near with alpha blending; here each pixel
// walks the lines near to far and composites front to back, stopping once a
// ribbon's fill covers it.
vec3 ridgelinesEye(MusicInputs music) {
    return vec3(music.sway * 0.12, 1.2 + music.drop * 0.25, -1.7 - music.kick * 0.05);
}
const vec3 ridgelinesTarget = vec3(0.0, 0.3, 5.0);
const float ridgelinesFov = 0.9;
// Share of a one-pixel span [d - 0.5, d + 0.5] inside [lo, hi].
float ridgelinesCover(float d, float lo, float hi) {
    return saturate(min(d + 0.5, hi) - max(d - 0.5, lo));
}

vec4 musicScene(vec2 uv, MusicInputs music) {
    vec3 key = musicHSV(music.keyHue + 0.5, 0.7, 1.0);
    float horizon = exp(-abs(uv.y - 0.66) * 9.0);
    vec3 sky = mix(vec3(0.003, 0.002, 0.01), vec3(0.012, 0.004, 0.03), uv.y);
    sky += key * horizon * (0.03 + 0.12 * music.loudness + 0.5 * music.drop);

    vec3 eye = ridgelinesEye(music);
    vec3 fw = normalize(ridgelinesTarget - eye), rt = normalize(cross(fw, vec3(0.0, 1.0, 0.0))), up = cross(rt, fw);
    float k = 1.0 / tan(ridgelinesFov * 0.5) / velvetNarrow();
    vec3 d = fw + (rt * (uv.x - 0.5) + up * (uv.y - 0.5)) * 2.0 / k;
    float pix = 2.0 / k / max(1.0, min(iResolution.x, iResolution.y));
    // Output pixels per Velvet pixel (the originals are drawn at 720 lines).
    float velvetPx = max(1.0, min(iResolution.x, iResolution.y)) / 720.0;
    if (d.z <= 0.0) return vec4(sky, 1.0);

    const float lines = 80.0, pad = 0.035, bottom = -0.6;
    // No ridge can rise above this, whatever the data: 0.015 + 1.44 * 1.15 * 1.15, plus pad.
    const float ceiling = 1.98;
    float shape = 1.15 * (0.85 + 0.3 * music.build);
    float now = 0.15 + 0.85 * smoothstep(0.12, 0.6, music.loudness);
    vec3 acc = vec3(0.0), haze = vec3(0.0);
    float through = 1.0;
    for (int n = 0; n < 80; n++) {
        float age = float(n) / (lines - 1.0);
        float z = 0.6 + age * 11.0;
        float tau = (z - eye.z) / d.z;
        vec3 p = eye + d * tau;
        if (p.y > ceiling) {
            if (d.y >= 0.0) break;   // rising and already above every ridge
            continue;
        }
        if (p.y < bottom) {
            if (d.y <= 0.0) break;   // below every ribbon from here on
            continue;
        }
        float x = p.x / 4.2;
        if (abs(x) >= 1.0) continue;

        float f = 0.03 + abs(x) * 0.92;
        float h0 = musicHistory(f, age * 0.97), h1 = musicHistory(f + 0.012, age * 0.97);
        float e = 0.5 * (h0 + h1), de = (h1 - h0) / 0.012;
        if (age < 0.03) {
            float f0 = musicFast(f), f1 = musicFast(f + 0.012);
            float a = smoothstep(0.0, 0.03, age);
            e = mix(0.5 * (f0 + f1), e, a);
            de = mix((f1 - f0) / 0.012, de, a);
        }
        float lift = 0.9 + 0.3 * abs(x);
        de = de * 0.92 * lift + e * 0.3;   // d(e)/d|x|
        e *= lift;
        float edge = smoothstep(1.0, 0.82, abs(x));
        float h = (0.015 + e * e * shape) * edge;
        // Slope of the ridge in world units, along x.
        float dh = (2.0 * e * de * shape * edge) * sign(x) / 4.2;

        // How far y - h moves on this line's plane for a one-pixel step.
        vec3 su = tau * pix * (up - d * (up.z / d.z));
        vec3 sr = tau * pix * (rt - d * (rt.z / d.z));
        float fwid = abs(su.y - dh * su.x) + abs(sr.y - dh * sr.x);
        float dPx = (p.y - h) / max(fwid, 1e-6);           // output pixels above the ridge
        float dV = dPx / velvetPx;                         // Velvet pixels above the ridge

        float fade = smoothstep(1.0, 0.45, age);
        vec3 hue = musicHSV(music.chordHue + age * 0.18 + abs(x) * 0.08, 0.85 - 0.3 * e, 1.0);
        float dim = mix(1.0, now, smoothstep(0.0, 0.2, age));
        float fresh = 1.0 - smoothstep(0.0, 0.12, age);
        float glow = (0.08 + e * e * 2.3 + (music.kick * 0.9 + music.drop * 1.5) * fresh * (0.3 + e)) * fade * dim;
        vec3 col = hue * glow;

        // The ridge line, Velvet's width in Velvet pixels, box-filtered to ours.
        float halfW = (0.55 + e * 1.1 + 0.5) * velvetPx;
        float padPx = pad / max(fwid, 1e-6);
        float line = ridgelinesCover(dPx, -halfW, min(halfW, padPx));
        // Below the ridge: an opaque dark fill with a faint lit edge.
        float body = ridgelinesCover(dPx, (bottom - p.y) / max(fwid, 1e-6), 0.0);
        float dB = min(dV, 0.0);
        float rim = exp(dB * 0.12) * 0.1 + exp(dB * 0.025) * 0.05;
        vec3 fill = col * (0.012 + rim) * fade;

        // A soft halo above the bright ridges stands in for Velvet's bloom.
        // Measured straight up, so steep flanks do not smear it skyward.
        float rise = (p.y - h) / max(abs(su.y) + abs(sr.y), 1e-6) / velvetPx;
        float halo = rise > 0.0 ? exp(-rise * 0.08) * 0.22 * (1.0 - line) : 0.0;
        // The brightest halo counts, so far rows do not stack into fog.
        haze = max(haze, through * col * halo);
        vec3 rgb = col * line + fill * body * (1.0 - line);
        float alpha = line + body * (1.0 - line);
        acc += through * rgb;
        through *= 1.0 - alpha;
        if (through < 0.004) break;
    }
    return vec4(acc + haze + sky * through, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
