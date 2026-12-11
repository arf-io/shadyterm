# Velvet music scenes

These are the music scenes from Velvet Audiophilia, ported from Metal to Shadertoy-style
GLSL. Each file is self-contained.

```sh
shadyterm shaders/velvet/ring-tunnel.glsl                     # built-in 120 BPM track
shadyterm --data music.txt shaders/velvet/ring-tunnel.glsl    # driven by your own data
```

Without data, each scene follows a synthetic track: kick on every beat, snare on two and
four, hats on eighths, a breakdown from 16 to 20 s and a drop at 20 s, repeating every 24 s.

## Inputs

The inputs are ordinary uniforms, set by name. Music is one possible source; any data with
the same names will drive the scenes. With shadyterm, `--data FILE` reads lines such as:

```
musicFeed 1
music.bass 0.62
music.kick 0.9
music.travel 184.3
spectrum 0.21 0.34 0.40 ...        # 32 values
```

The file is read again whenever it changes, so another program can rewrite it as the music
plays. Write it to a temporary file and rename it over the old one. Set `musicFeed 1` to
switch a scene from the synthetic track to your data. A scene ignores names it doesn't use.

| Uniform | Meaning |
| --- | --- |
| `musicFeed` | 1 while a host supplies the inputs below; 0 uses the synthetic track |
| `spectrum` | 32 floats: the smoothed spectrum, log-spaced from 30 Hz to 16 kHz |
| `spectrumPeak` | 32 floats: falling peak caps for the same bands |
| `spectrumHistory` | 192 floats: 12 rows, half a second apart and newest first, of 16 bands each |
| `music.sub, bass, lowMid, mid, highMid, treble` | Band levels: 20–60 Hz, 60–250, 250–500, 500–2k, 2k–6k, 6k–20k |
| `music.level` | Overall loudness, fast attack and 120 ms release |
| `music.loudness` | Loudness over the last 0.4 s |
| `music.beatPhase` | 0→1 between beats |
| `music.beat` | Pulse at each beat, falling over the beat |
| `music.onset` | Any new sound starting |
| `music.tempo` | Beats per minute (not 0–1); 0 until found |
| `music.kick, snare, hat` | Low, mid and high hits: jump to about 0.9 and fall over about 0.1 s |
| `music.barPhase` | 0→1 over four beats |
| `music.brightness` | Spectral centroid: dull 0, bright 1 |
| `music.noisiness` | Noise-like 1, tonal 0 |
| `music.harmonicity` | One clear chord or note 1, everything at once 0 |
| `music.keyHue` | Hue of the key, moving slowly around the circle of fifths |
| `music.chordHue` | The same for the current chord, moving within a second |
| `music.build` | 0.5 when steady; rises as the music swells, falls in a breakdown |
| `music.drop` | 1 when the bass returns after two seconds of quiet, falling over about a second |
| `music.width` | Stereo width |
| `music.beatCount` | Beats so far (keeps growing) |
| `music.hasAudio` | 1 while something is heard |
| `music.confidence` | How sure the tempo is |
| `music.chroma` | 12 floats: pitch classes C, C#, … B |
| `music.sinceOnset, sinceKick, sinceBeat` | Seconds since each |
| `music.frameTime` | Seconds since the last frame |
| `music.travel` | Distance that only grows, faster with energy and on kicks |
| `music.spin` | Angle that only grows, faster with mids and onsets |
| `music.kickCount` | Kicks so far |
| `music.sway` | −1…1, swinging once every two beats |
| `music.songCount` | Songs started so far: changes exactly at a song border |
| `music.songSeed` | 0–1, fixed for a song: scenes pick their form from it |

All values are 0–1 unless the table says otherwise, and they fall to 0 in silence.

## Changes from the originals

Velvet draws some scenes with instanced geometry, adds bloom, and keeps the previous frame
for light trails. A single fragment shader can do none of that. Geometry is traced per pixel
instead, trails come from re-sampling the frame at earlier offsets, and glows are drawn
directly. Every file opens with the same block of inputs and helpers. Change that block in
all of them together.

Pelagic glass comes from Velvet's older visuals. It moves with time rather than the music,
and reads only `music.level`, `bass`, `mid`, `treble` and `keyHue`.
