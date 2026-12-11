// Mirror warp: a music scene from Velvet Audiophilia, ported from Metal.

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

// Mirror warp: a kaleidoscope of the spectrum, three orbs and a kick shock
// ring, streaming outward through its own echoes. Velvet feeds the last frame
// back every frame (folded, zoomed in, turned and rippled); here the warp is
// followed back through eight steps of 0.12 s, the shapes are drawn as they
// were at each step, and the steps are laid over each other oldest first.
vec2 mirrorWarpFold(vec2 p, float sector) {
    float r = length(p), a = atan(p.y, p.x);
    a = abs(mod(a + 100.0 * sector, sector) - 0.5 * sector);
    return vec2(cos(a), sin(a)) * r;
}

// The shapes in one wedge (q already folded), `back` seconds ago. Velvet
// streams them out a frame at a time; one step here covers many frames, so
// each shape is smeared along the path the step's warp carries it
// (outward by `grow`, turned back by `turn`), fading by `keep` along it.
vec3 mirrorWarpShapes(vec2 q, float wedgeAngle, float back, float dt, float grow, float turn, float keep, MusicInputs music, float energy) {
    float r = length(q), a = atan(q.y, q.x);
    float across = a / wedgeAngle;
    vec3 shapes = vec3(0.0);
    float f = 0.03 + across * 0.9;
    float s = musicFast(f);
    // Hits back then: the kick from its own clock, the others as they are now.
    float beatLength = 60.0 / max(music.tempo, 40.0);
    float sinceKick = music.sinceKick - back;
    if (sinceKick < 0.0) sinceKick = mod(sinceKick, beatLength);
    float kick = back > 0.0 ? 0.9 * exp(-22.0 * sinceKick) * step(music.sinceKick, 4.0 * beatLength) : music.kick;
    float beatPhase = fract(music.beatPhase - back / beatLength);
    float rr = 0.1 + 0.05 * kick + 0.2 * s;
    vec3 tone = musicHSV(music.chordHue + across * 0.12, 0.8, 1.0);
    float band = clamp((r - rr) / (rr * (grow - 1.0)), 0.0, 1.0);
    float dBand = abs(r - rr * mix(1.0, grow, band));
    shapes += tone * exp(-dBand / 0.003) * (0.2 + 2.6 * s * s) * pow(keep, band);
    // Three orbs: bass, mids and treble, riding the beat inside the wedge.
    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float level = i == 0 ? music.bass : (i == 1 ? music.mid : music.treble);
        float hit = i == 0 ? kick : (i == 1 ? music.snare : music.hat);
        float orbit = 0.12 + 0.11 * fi + 0.04 * sin(beatPhase * 6.2831853 + fi * 2.0);
        float oa = wedgeAngle * (0.3 + 0.4 * fi / 2.0);
        vec2 o = vec2(cos(oa), sin(oa)) * orbit;
        vec2 o2 = vec2(cos(oa - turn), sin(oa - turn)) * orbit * grow;
        vec2 seg = o2 - o;
        float along = clamp(dot(q - o, seg) / dot(seg, seg), 0.0, 1.0);
        float size = 0.006 + 0.012 * level + 0.012 * hit;
        vec3 oc = musicHSV(music.chordHue - 0.08 + 0.08 * fi, 0.5, 1.0);
        shapes += oc * exp(-length(q - o - seg * along) / size) * (0.2 + 1.8 * level * level + 1.5 * hit * energy) * pow(keep, along);
    }
    // Kick shock ring running outward, drawn as it was at three moments
    // through the step, each carried outward as far as the warp has taken it.
    vec3 ringTone = musicHSV(music.keyHue + 0.5, 0.5, 1.0) * (0.4 + 1.2 * energy);
    float ringLight = 0.0;
    for (int j = 0; j < 3; j++) {
        float part = float(j) / 3.0;
        float since = sinceKick - part * dt;
        float lit = kick;
        if (j > 0) {
            if (since < 0.0) since = mod(since, beatLength);
            lit = 0.9 * exp(-22.0 * since) * step(music.sinceKick, 4.0 * beatLength);
        }
        float ring = (0.03 + since * 0.9) * pow(grow, part);
        ringLight = max(ringLight, exp(-abs(r - ring) / 0.006) * lit * pow(keep, part));
    }
    shapes += ringTone * ringLight;
    return shapes;
}

// Stand-in for Velvet's bloom: a soft halo around this frame's orbs.
vec3 mirrorWarpHalo(vec2 q, float wedgeAngle, MusicInputs music, float energy) {
    vec3 halo = vec3(0.0);
    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float level = i == 0 ? music.bass : (i == 1 ? music.mid : music.treble);
        float hit = i == 0 ? music.kick : (i == 1 ? music.snare : music.hat);
        float orbit = 0.12 + 0.11 * fi + 0.04 * sin(music.beatPhase * 6.2831853 + fi * 2.0);
        float oa = wedgeAngle * (0.3 + 0.4 * fi / 2.0);
        vec2 o = vec2(cos(oa), sin(oa)) * orbit;
        float bright = 1.8 * level * level + 1.5 * hit * energy;
        halo += musicHSV(music.chordHue - 0.08 + 0.08 * fi, 0.5, 1.0) * exp(-length(q - o) / 0.03) * 0.12 * bright;
    }
    return halo;
}

vec4 musicScene(vec2 uv, MusicInputs music) {
    // Symmetry holds for the whole song and changes at the song border.
    // Stepping by 5 of 8 visits every count and never repeats the previous song's.
    const float counts[8] = float[8](4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 12.0);
    float n = counts[int(mod(music.songCount * 5.0 + 2.0, 8.0))];
    float sector = 6.2831853 / n, wedgeAngle = 0.5 * sector;
    float energy = saturate((music.bass + music.mid + music.treble) * 0.6);
    vec2 span = iResolution.xy / max(1.0, min(iResolution.x, iResolution.y));

    // Per step of the feedback, as Velvet applies it per frame of dt seconds.
    const int steps = 8;
    const float dt = 0.12;
    float zoomPerSecond = 0.6 - 0.3 * energy - 0.35 * music.drop;
    float zoom = pow(max(zoomPerSecond, 0.15), dt);
    float turn = (0.25 * music.sway + 0.4 * music.mid + 0.3 * music.onset) * dt;
    float keep = pow(0.12, dt), swap = saturate(0.6 * dt);
    // Travel advances about 0.35 a second when quiet and 1.5 with the band.
    float travelRate = 0.35 + 1.15 * saturate((music.loudness - 0.25) / 0.35);

    // Follow the pixel back: where each earlier frame was sampled, and what
    // the shapes there looked like then.
    // `drop` is 1 when the bass returns after quiet and falls over about a
    // second, so while it is high the steps from before it were the quiet
    // part: draw those dim instead of as loud as now.
    float sinceDrop = music.drop > 0.03 ? -log(music.drop) / 2.5 : 100.0;
    vec3 shapes[steps + 1];
    float inside[steps + 1];
    vec2 p = uv - 0.5;
    inside[0] = 1.0;
    for (int k = 0; k <= steps; k++) {
        float back = float(k) * dt;
        vec2 q = mirrorWarpFold(p, sector);
        shapes[k] = mirrorWarpShapes(q, wedgeAngle, back, dt, 1.0 / zoom, turn, keep, music, energy);
        if (back > sinceDrop) shapes[k] *= 0.15;
        if (k == steps) break;
        float travel = music.travel - travelRate * back;
        vec2 w = vec2(q.x * cos(turn) - q.y * sin(turn), q.x * sin(turn) + q.y * cos(turn)) * zoom;
        w += 0.02 * dt * vec2(sin(q.y * 14.0 + travel), cos(q.x * 14.0 - travel));
        // Fade what would be sampled off the frame instead of smearing its edges.
        vec2 edge = 0.5 * span - abs(w);
        inside[k + 1] = smoothstep(0.0, 0.04, min(edge.x, edge.y));
        p = w;
    }
    // Oldest first: each step replaces the faded echo where its shapes are
    // bright; nothing is ever added.
    vec3 c = shapes[steps] * saturate(max(shapes[steps].r, max(shapes[steps].g, shapes[steps].b)) * 2.5);
    for (int k = steps - 1; k >= 0; k--) {
        vec3 prev = c * keep * inside[k + 1];
        // Echoes drift through the hues as they stream out (a channel swap).
        prev = mix(prev, prev.gbr, swap);
        float alpha = saturate(max(shapes[k].r, max(shapes[k].g, shapes[k].b)) * 2.5);
        c = mix(prev, shapes[k], alpha);
    }
    c += mirrorWarpHalo(mirrorWarpFold(uv - 0.5, sector), wedgeAngle, music, energy);
    return vec4(c, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
