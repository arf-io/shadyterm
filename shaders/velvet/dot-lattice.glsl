// Dot lattice: a music scene from Velvet Audiophilia, ported from Metal.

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

// Dot lattice: a 320 x 320 lattice of dots whose height is the spectrum from
// the past, older farther out, in six mirrored petals; every kick launches a
// ring wave. Velvet draws it as triangle strips with a dot at every vertex;
// here each pixel's ray marches the same height field to its first crossing,
// and the dots are drawn there from the lattice coordinates, fading to their
// average glow where cells shrink below a few pixels, as Velvet does.
const float latticeSide = 320.0, latticeExtent = 4.2, latticeFov = 0.9;
const vec3 latticeTarget = vec3(0.0, 0.2, 0.0);

vec3 latticeEye(MusicInputs music) {
    float around = music.travel * 0.03 + 0.6;
    float rise = 2.6 + 0.4 * sin(music.travel * 0.017) - music.drop * 0.5;
    return vec3(sin(around) * 5.4, rise, cos(around) * 5.4);
}

// The lattice at ground point g: x is height, y the level e, z the ring wave,
// w the petal (0 low in the middle, 1 high at the edges).
vec4 latticeField(vec2 g, MusicInputs music) {
    float r = length(g);
    float age = saturate(r / latticeExtent);
    float angle = atan(g.y, g.x) + music.spin * 0.12;
    float petal = abs(fract(angle * 0.95492966) * 2.0 - 1.0);
    float x = 0.03 + petal * 0.9;
    float hist = musicHistory(x, age);
    // Older music dims with the present loudness, so a breakdown goes quiet.
    float old = hist * (0.35 + 0.65 * music.loudness);
    float e = age < 0.08 ? mix(musicFast(x), old, smoothstep(0.0, 0.08, age)) : old;
    e = saturate(e * (0.8 + 0.7 * x));
    float front = music.sinceKick * 6.0;
    float ringWave = exp(-pow((r - front) * 2.2, 2.0)) * exp(-music.sinceKick * 1.6);
    float h = e * e * (0.6 + 0.4 * music.build) + ringWave * (0.35 + 0.5 * music.bass);
    return vec4(h, e, ringWave, petal);
}

vec4 musicScene(vec2 uv, MusicInputs music) {
    float rb = length((uv - vec2(0.5, 0.58)) * vec2(0.8, 2.2));
    vec3 key = musicHSV(music.keyHue + 0.55, 0.7, 1.0);
    vec3 c = key * exp(-rb * 3.0) * (0.015 + 0.05 * music.bass + 0.15 * music.drop);
    c += vec3(0.002, 0.002, 0.008);

    vec3 eye = latticeEye(music);
    vec3 d = musicRay(uv, eye, latticeTarget, latticeFov);
    // A soft glow around the kick ring, standing in for Velvet's bloom: the
    // ray meets the plane halfway up the ring and the glow falls off with
    // the distance from the ring's crest.
    float ringAmp = exp(-music.sinceKick * 1.6);
    float ringTop = ringAmp * (0.35 + 0.5 * music.bass);
    if (d.y < -1e-3 && ringAmp > 0.02) {
        vec3 m = eye + d * ((0.5 * ringTop - eye.y) / d.y);
        float off = abs(length(m.xz) - music.sinceKick * 6.0);
        float inside = smoothstep(latticeExtent, latticeExtent * 0.8, length(m.xz));
        vec3 glowHue = mix(musicHSV(mix(music.keyHue, music.chordHue, 0.5) + 0.2, 0.6, 1.0), vec3(1.0), 0.4);
        c += glowHue * exp(-off * 2.5) * ringAmp * ringAmp * 0.06 * inside;
    }
    // The slab the lattice can reach: from its highest possible point down
    // to the ground, inside the disc where the dots are visible.
    float top = (0.6 + 0.4 * music.build) + (0.35 + 0.5 * music.bass) * exp(-music.sinceKick * 1.6) + 0.02;
    bool hit = false;
    vec3 p = vec3(0.0);
    vec4 field = vec4(0.0);
    if (d.y < -1e-3) {
        float t0 = max((top - eye.y) / d.y, 0.0), t1 = -eye.y / d.y;
        // Clip to the cylinder r <= extent.
        float a = dot(d.xz, d.xz), b = dot(eye.xz, d.xz), cc = dot(eye.xz, eye.xz) - latticeExtent * latticeExtent;
        float disc = b * b - a * cc;
        if (disc > 0.0) {
            float q = sqrt(disc);
            t0 = max(t0, (-b - q) / a);
            t1 = min(t1, (-b + q) / a);
        }
        if (disc > 0.0 && t1 > t0) {
            const int steps = 40;
            float dt = (t1 - t0) / float(steps);
            float prevT = t0, prevGap = eye.y + d.y * t0 - latticeField(eye.xz + d.xz * t0, music).x;
            for (int i = 1; i <= steps; i++) {
                float t = t0 + dt * float(i);
                vec3 q3 = eye + d * t;
                vec4 f = latticeField(q3.xz, music);
                float gap = q3.y - f.x;
                if (gap < 0.0) {
                    // One secant step between the last two samples.
                    float tt = mix(prevT, t, prevGap / max(prevGap - gap, 1e-5));
                    p = eye + d * tt;
                    field = latticeField(p.xz, music);
                    hit = true;
                    break;
                }
                prevT = t;
                prevGap = gap;
            }
        }
    }

    // Dots: lattice coordinates at the hit, so fwidth sees the cell size.
    vec2 local = (p.xz / latticeExtent + 1.0) * 0.5 * (latticeSide - 1.0);
    vec2 w = max(fwidth(local), 1e-4);
    if (!hit) return vec4(c, 1.0);

    float r = length(p.xz);
    float age = saturate(r / latticeExtent);
    float e = field.y, ringWave = field.z, petal = field.w;
    float dist = length(p - eye);
    float fog = exp(-max(0.0, dist - 4.0) * 0.18) * smoothstep(1.0, 0.82, age);
    vec3 col = musicHSV(mix(music.keyHue, music.chordHue, 0.5) + petal * 0.42 + age * 0.22, 0.9 - e * 0.35, 1.0);
    float lit = 0.04 + e * e * (0.5 + 0.9 * e) + ringWave * 1.2 + music.drop * 0.08;
    lit *= 0.35 + 0.65 * smoothstep(0.0, 0.12, age);
    col = mix(col, vec3(1.0), ringWave * 0.4);
    float radius = (0.55 + e * 0.9 + ringWave * 0.9) * (6.0 / dist) * iResolution.y / 720.0;

    vec2 px = (local - floor(local + 0.5)) / w;
    float cell = 1.0 / max(w.x, w.y);
    float rad = min(radius, cell * 0.42);
    float disc = saturate(rad + 0.5 - length(px));
    // Where cells shrink below a few pixels, fade to their average glow. The
    // average is what Velvet shows at 720p (sharp dots where cells are wide
    // there, its own flat glow where they are not), so it does not depend on
    // the resolution here.
    float to720 = 720.0 / iResolution.y;
    float rad720 = min(radius, cell * 0.42) * to720, cell720 = max(cell * to720, 1.0);
    float area = rad720 >= 0.5 ? 3.14159 * rad720 * rad720 + 0.2618 : 1.0472 * pow(rad720 + 0.5, 3.0);
    float even = saturate(mix(area, 3.14 * rad720 * rad720, smoothstep(2.5, 1.2, cell720)) / (cell720 * cell720));
    float k = mix(disc, even, smoothstep(2.5, 1.2, cell));
    c += col * lit * fog * k;
    return vec4(c, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
