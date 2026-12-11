// Pulse sphere: a music scene from Velvet Audiophilia, ported from Metal.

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

// Pulse sphere: an iridescent ball whose surface is pushed out by the
// spectrum, bass at the poles and treble at the equator, with the last
// moments of the spectrum carried around it as ridges. Ray marched, as in
// Velvet, in at most 44 steps; Velvet's bloom becomes an analytic halo.
vec3 pulseSphereRotate(vec3 p, float yaw, float tilt) {
    float cy = cos(yaw), sy = sin(yaw), ct = cos(tilt), st = sin(tilt);
    p = vec3(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy);
    return vec3(p.x, p.y * ct - p.z * st, p.y * st + p.z * ct);
}
// Spectrum over latitude; longitude carries the recent spectrum as ridges.
float pulseSphereDisplace(vec3 q, MusicInputs music, out float band) {
    vec3 n = normalize(q);
    float lat = asin(clamp(n.y, -1.0, 1.0));
    float lon = atan(n.z, n.x);
    float x = 1.0 - abs(lat) * 0.63661977;
    // Eighteen rings from pole to equator, blended smoothly so the march holds.
    float xb = x * 17.0, i0 = floor(xb), fr = smoothstep(0.0, 1.0, xb - i0);
    float f0 = 0.03 + i0 / 17.0 * 0.9, f1 = 0.03 + min(i0 + 1.0, 17.0) / 17.0 * 0.9;
    float age = (0.5 + 0.5 * sin(lon * 2.0 + lat)) * 0.3;
    float now = mix(musicFast(f0), musicFast(f1), fr);
    float past = mix(musicHistory(f0, age), musicHistory(f1, age), fr);
    float s = mix(now, past, 0.35) * (0.65 + 0.85 * x);
    float ridges = 0.6 + 0.4 * cos(lon * 7.0 + lat * 4.0);
    s = pow(s, 1.5) * ridges;
    band = x;
    return min(s, 0.9);
}
float pulseSphereField(vec3 p, float radius, float amp, float yaw, float tilt, MusicInputs music, out float band, out float disp) {
    vec3 q = pulseSphereRotate(p, yaw, tilt);
    disp = pulseSphereDisplace(q, music, band);
    return length(p) - radius - disp * amp;
}

vec4 musicScene(vec2 uv, MusicInputs music) {
    vec2 p = (uv - 0.5) * 2.0;
    float energy = saturate((music.bass + music.mid + music.treble) * 0.6);
    vec3 key = musicHSV(music.keyHue, 0.7, 1.0);
    vec3 chord = musicHSV(music.chordHue, 0.65, 1.0);
    // Background: a faint key-coloured haze that swells with the bass.
    float rr = length(p);
    vec3 c = vec3(0.003, 0.002, 0.008) + key * exp(-rr * 1.6) * (0.015 + 0.08 * music.bass * energy);

    float radius = 0.78 + 0.14 * music.kick * music.kick + 0.22 * music.drop + 0.05 * music.level * energy;
    float amp = 0.36 + 0.18 * music.drop;
    float yaw = music.spin * 0.5, tilt = 0.35 + 0.15 * sin(music.travel * 0.07);
    vec3 ro = vec3(0.0, 0.0, -2.7);
    vec3 rd = normalize(vec3(p, 1.55));
    float bound = radius + amp;
    float b = dot(ro, rd), cc = dot(ro, ro) - bound * bound, h = b * b - cc;
    float glow = 0.0, nearest = 10.0;
    bool hit = false;
    if (h > 0.0) {
        float tt = -b - sqrt(h), tEnd = -b + sqrt(h);
        float band = 0.0, disp = 0.0;
        for (int i = 0; i < 44; i++) {
            float d = pulseSphereField(ro + rd * tt, radius, amp, yaw, tilt, music, band, disp);
            nearest = min(nearest, d);
            if (d < 0.002) { hit = true; break; }
            tt += d * 0.62;
            if (tt > tEnd) break;
        }
        glow = hit ? 0.0 : exp(-max(nearest, 0.0) * 16.0);
        if (hit) {
            vec3 pos = ro + rd * tt;
            // Four-tap normal instead of Velvet's six.
            const float e = 0.004;
            const vec2 k = vec2(1.0, -1.0);
            float b1, d1;
            vec3 n = normalize(
                k.xyy * pulseSphereField(pos + k.xyy * e, radius, amp, yaw, tilt, music, b1, d1) +
                k.yyx * pulseSphereField(pos + k.yyx * e, radius, amp, yaw, tilt, music, b1, d1) +
                k.yxy * pulseSphereField(pos + k.yxy * e, radius, amp, yaw, tilt, music, b1, d1) +
                k.xxx * pulseSphereField(pos + k.xxx * e, radius, amp, yaw, tilt, music, b1, d1));
            float ndv = saturate(dot(n, -rd));
            float fres = pow(1.0 - ndv, 3.0);
            vec3 light = normalize(vec3(-0.6, 0.8, -0.5));
            float diff = saturate(dot(n, light));
            float spec = pow(saturate(dot(reflect(rd, n), light)), 24.0);
            // Iridescence: hue slides with the viewing angle between key and chord.
            float hue = mix(music.keyHue, music.chordHue, saturate(fres * 1.5 + disp)) + ndv * 0.45 + band * 0.2;
            vec3 film = musicHSV(hue, 0.75, 1.0);
            float lit = 0.03 + 0.1 * energy + 0.25 * music.beat * energy;
            c = film * (0.012 + diff * lit);
            c += musicHSV(hue + 0.15, 0.6, 1.0) * disp * (0.3 + 1.0 * energy + 0.9 * music.kick);
            c += vec3(1.0) * spec * (0.12 + 0.7 * energy);
            // Contour lines along latitude, each lit by its own band of the spectrum.
            float xb = band * 12.0;
            float line = exp(-abs(fract(xb) - 0.5) * 2.0 * 5.0);
            float level = smoothstep(0.03, 0.45, musicFast(0.03 + band * 0.9) * (0.8 + 0.6 * band));
            c += musicHSV(music.chordHue + band * 0.4, 0.7, 1.0) * line * level * (0.45 + 1.0 * energy + 0.9 * music.kick) * (0.4 + 0.6 * ndv);
            c += chord * fres * (0.3 + 1.3 * energy + 1.0 * music.drop);
        }
    }
    // Rim halo hugging the silhouette.
    c += chord * glow * (0.03 + 0.25 * energy + 0.5 * music.kick * energy + 0.6 * music.drop);
    // Stand-in for Velvet's bloom: a wider, softer halo outside the ball,
    // strong only on kicks and the drop.
    if (!hit) {
        float rv = radius + amp * 0.3;
        float edge = max(rr - 1.55 * rv / sqrt(7.29 - rv * rv), 0.0);
        c += mix(chord, vec3(1.0), 0.3) * exp(-edge * 9.0) * (0.01 + 0.12 * music.kick * energy + 0.5 * music.drop);
    }
    return vec4(c, 1.0);
}

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec3 c = max(musicScene(velvetUV(fragCoord), musicInputs()).rgb, 0.0);
    fragColor = vec4(velvetFilmic(c), 1.0);
}
