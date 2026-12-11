//! Turns RGBA pixels into colored text.
//!
//! Each terminal cell shows a 2x4 block of pixels, but can only have two colors.
//! [`Style`] lists the ways to make the most of that.

use std::io::Write;

pub const DOTS_X: usize = 2;
pub const DOTS_Y: usize = 4;
const DOTS: usize = DOTS_X * DOTS_Y;

/// Unicode braille bit for each dot, row by row.
const BITS: [u8; DOTS] = [0x01, 0x08, 0x02, 0x10, 0x04, 0x20, 0x40, 0x80];

/// The 2x4 block characters that aren't in Unicode's main octant range, because
/// they are elsewhere. Sorted by mask, where bit 0 is the top left pixel, bit 1
/// the top right one, and so on.
const OTHER_OCTANTS: [(u8, char); 26] = [
    (0x00, ' '),
    (0x01, '\u{1CEA8}'),
    (0x02, '\u{1CEAB}'),
    (0x03, '\u{1FB82}'),
    (0x05, '\u{2598}'),
    (0x0A, '\u{259D}'),
    (0x0F, '\u{2580}'),
    (0x14, '\u{1FBE6}'),
    (0x28, '\u{1FBE7}'),
    (0x3F, '\u{1FB85}'),
    (0x40, '\u{1CEA3}'),
    (0x50, '\u{2596}'),
    (0x55, '\u{258C}'),
    (0x5A, '\u{259E}'),
    (0x5F, '\u{259B}'),
    (0x80, '\u{1CEA0}'),
    (0xA0, '\u{2597}'),
    (0xA5, '\u{259A}'),
    (0xAA, '\u{2590}'),
    (0xAF, '\u{259C}'),
    (0xC0, '\u{2582}'),
    (0xF0, '\u{2584}'),
    (0xF5, '\u{2599}'),
    (0xFA, '\u{259F}'),
    (0xFC, '\u{2586}'),
    (0xFF, '\u{2588}'),
];

/// Order in which dots light up as a cell gets brighter, row by row.
const RANKS: [u8; DOTS] = [0, 4, 6, 2, 1, 5, 7, 3];

/// How bright the background of the Hedon style is, in linear light.
const GLOW: f32 = 0.12;

/// How much the Hedon style exaggerates differences in brightness between a pixel
/// and its surroundings, which reach this many pixels in each direction.
const SHARPNESS: f32 = 2.0;
const SHARPEN_RADIUS: usize = 4;

/// The shapes style looks at this many samples per cell.
const SAMPLES_X: usize = 4;
const SAMPLES_Y: usize = 8;
const SAMPLES: usize = SAMPLES_X * SAMPLES_Y;

/// The shapes style uses braille where the rarer color has at most this many of a
/// cell's 32 samples. Higher means more dots along edges, but blockier ones. At 16,
/// everything is braille.
const BRAILLE_LIMIT: u32 = 8;

/// How much the shapes style exaggerates the color of braille dots, which are
/// smaller than what they stand for.
const DOT_CONTRAST: f32 = 1.5;

/// Characters with a diagonal edge, starting at U+1FB3C, as the samples they
/// cover. Bit 0 is the top left sample, bit 1 the one to its right, and so on.
const WEDGES: [u32; 44] = [
    0x3100_0000,
    0x7300_0000,
    0x3111_0000,
    0xF731_1000,
    0x3311_1100,
    0xFFFF_FFEC,
    0xFFFF_FFC8,
    0xFFFF_EEEC,
    0xFFFE_EC80,
    0xFFEE_EECC,
    0xFFFE_8000,
    0xC800_0000,
    0xEC00_0000,
    0xC888_0000,
    0xFEC8_8000,
    0xCC88_8800,
    0xFFFF_FF73,
    0xFFFF_FF31,
    0xFFFF_7773,
    0xFFF7_7310,
    0xFF77_7733,
    0xFFF7_1000,
    0xCEFF_FFFF,
    0x8CFF_FFFF,
    0xCEEE_FFFF,
    0x08CE_EFFF,
    0xCCEE_EEFF,
    0x0000_0013,
    0x0000_0037,
    0x0000_1113,
    0x0001_137F,
    0x0011_1133,
    0x0001_7FFF,
    0x37FF_FFFF,
    0x13FF_FFFF,
    0x3777_FFFF,
    0x0137_7FFF,
    0x3377_77FF,
    0x0000_008C,
    0x0000_00CE,
    0x0000_888C,
    0x0008_8CEF,
    0x0088_88CC,
    0x0008_EFFF,
];

/// More characters for the shapes style, in the same format.
const OTHER_SHAPES: [(char, u32); 8] = [
    ('◢', 0xFEEC_C880),
    ('◣', 0xF773_3110),
    ('▁', 0xF000_0000),
    ('▃', 0xFFF0_0000),
    ('▅', 0xFFFF_F000),
    ('▇', 0xFFFF_FFF0),
    ('▎', 0x1111_1111),
    ('▊', 0x7777_7777),
];

/// Enough steps to turn every sRGB value into linear light and back unchanged.
const LINEAR_STEPS: usize = 4096;

type Color = [u8; 3];

const BLACK: Color = [0; 3];

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Style {
    /// Dithered braille on black. Ordered dithering picks which dots are lit, then
    /// the color is scaled up to make up for the unlit ones.
    Dithered,
    /// Full braille cells on black.
    Solid,
    /// Dithered braille on a dim, blurred copy of the image. The dots are
    /// sharpened, to stand out from it.
    Hedon,
    /// Octants: block characters with the same 2x4 grid as braille, but without
    /// gaps between the dots. Each cell gets the two colors that suit it best.
    TwoColor,
    /// Like `TwoColor`, but each cell uses whichever character fits it best:
    /// octants, diagonals for slanted edges, or braille for small details and the
    /// fringes of edges.
    Shapes,
}

impl Style {
    /// The width and height of the image that fills this many columns and rows.
    pub fn image_size(self, cols: usize, rows: usize) -> (usize, usize) {
        match self {
            Style::Shapes => (cols * SAMPLES_X, rows * SAMPLES_Y),
            _ => (cols * DOTS_X, rows * DOTS_Y),
        }
    }

    /// Largest per-channel color difference that isn't worth sending. Color
    /// changes are most of the output, and terminals struggle to keep up. But
    /// on large areas of color, even small differences are visible.
    fn tolerance(self) -> u8 {
        match self {
            Style::Dithered | Style::Solid => 8,
            Style::Hedon | Style::TwoColor | Style::Shapes => 2,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Cell {
    /// Index into `Encoder::glyphs`. Zero is blank. Except for the shapes style,
    /// this is also the mask of foreground pixels, as braille bits.
    glyph: u16,
    fg: Color,
    bg: Color,
}

impl Cell {
    /// Whether the two would look the same. Without dots, the foreground is moot.
    fn looks_like(&self, other: &Self, tolerance: u8) -> bool {
        self.glyph == other.glyph
            && similar(self.bg, other.bg, tolerance)
            && (self.glyph == 0 || similar(self.fg, other.fg, tolerance))
    }
}

/// The colors the terminal is currently set to draw with, if known.
struct Pen {
    tolerance: u8,
    fg: Option<Color>,
    bg: Option<Color>,
}

pub struct Encoder {
    style: Style,
    glyphs: Vec<char>,
    /// For the shapes style, the samples covered by each glyph that isn't braille.
    coverage: Vec<u32>,
    to_linear: [f32; 256],
    to_srgb: Vec<u8>,
    /// What the terminal currently displays, if known.
    shown: Vec<Option<Cell>>,
    shown_size: (usize, usize),
}

impl Encoder {
    pub fn new(style: Style) -> Self {
        let to_linear = std::array::from_fn(|i| {
            let c = i as f32 / 255.0;
            if c <= 0.04045 {
                c / 12.92
            } else {
                ((c + 0.055) / 1.055).powf(2.4)
            }
        });
        let to_srgb = (0..LINEAR_STEPS)
            .map(|i| linear_to_srgb(i as f32 / (LINEAR_STEPS - 1) as f32))
            .collect();
        let (glyphs, coverage) = match style {
            Style::Dithered | Style::Solid | Style::Hedon => (braille().to_vec(), Vec::new()),
            Style::TwoColor => (octants().to_vec(), Vec::new()),
            Style::Shapes => shapes(),
        };
        Self {
            style,
            glyphs,
            coverage,
            to_linear,
            to_srgb,
            shown: Vec::new(),
            shown_size: (0, 0),
        }
    }

    /// Appends the text that turns the previous frame into this one.
    /// `pixels` is RGBA8 with the bottom row first, as OpenGL returns it, and has the
    /// size given by [`Style::image_size`].
    pub fn encode_frame(&mut self, pixels: &[u8], cols: usize, rows: usize, out: &mut Vec<u8>) {
        if self.shown_size != (cols, rows) {
            self.shown_size = (cols, rows);
            self.shown = vec![None; cols * rows];
        }
        let cells = self.encode_cells(pixels, cols, rows);
        let mut pen = self.pen();
        let mut cursor = None;
        for row in 0..rows {
            for col in 0..cols {
                let cell = cells[row * cols + col];
                let shown = self.shown[row * cols + col];
                if shown.is_some_and(|shown| shown.looks_like(&cell, self.style.tolerance())) {
                    continue;
                }
                if cursor != Some((col, row)) {
                    write!(out, "\x1b[{};{}H", row + 1, col + 1)
                        .expect("writing to a Vec cannot fail");
                }
                self.shown[row * cols + col] = Some(self.push_cell(cell, &mut pen, out));
                cursor = Some((col + 1, row));
            }
        }
    }

    /// Appends a whole frame as plain lines, for output that isn't full-screen.
    pub fn encode_lines(&self, pixels: &[u8], cols: usize, rows: usize, out: &mut Vec<u8>) {
        for row in self.encode_cells(pixels, cols, rows).chunks(cols) {
            let mut pen = self.pen();
            for &cell in row {
                self.push_cell(cell, &mut pen, out);
            }
            out.extend_from_slice(b"\x1b[0m\n");
        }
    }

    /// The pen at the start of a frame. Braille on black never changes the
    /// background, so there it can rely on it being right already.
    fn pen(&self) -> Pen {
        Pen {
            tolerance: self.style.tolerance(),
            fg: None,
            bg: match self.style {
                Style::Dithered | Style::Solid => Some(BLACK),
                Style::Hedon | Style::TwoColor | Style::Shapes => None,
            },
        }
    }

    /// Encodes a whole frame, row by row from the top.
    fn encode_cells(&self, pixels: &[u8], cols: usize, rows: usize) -> Vec<Cell> {
        if self.style == Style::Shapes {
            return (0..cols * rows)
                .map(|i| self.encode_shape(&read_samples(pixels, cols, rows, i % cols, i / cols)))
                .collect();
        }
        let read_blocks = |pixels: &[u8]| -> Vec<_> {
            (0..cols * rows)
                .map(|i| read_cell(pixels, cols, rows, i % cols, i / cols))
                .collect()
        };
        let encode = |blocks: &[_]| blocks.iter().map(|block| self.encode_cell(block)).collect();
        let blocks = read_blocks(pixels);
        if self.style != Style::Hedon {
            return encode(&blocks);
        }
        let mut cells: Vec<Cell> = encode(&read_blocks(&sharpen(pixels, cols * DOTS_X)));
        for (cell, bg) in cells.iter_mut().zip(self.glow(&blocks, cols)) {
            cell.bg = bg;
        }
        cells
    }

    fn encode_cell(&self, cell: &[Color; DOTS]) -> Cell {
        match self.style {
            Style::TwoColor => self.encode_two_color(cell),
            _ => self.encode_on_black(cell),
        }
    }

    /// The dim background of each cell, blurred to soften the edges between them.
    fn glow(&self, blocks: &[[Color; DOTS]], cols: usize) -> Vec<Color> {
        let averages: Vec<[f32; 3]> = blocks
            .iter()
            .map(|block| {
                let mut total = [0.0; 3];
                for px in block {
                    for channel in 0..3 {
                        total[channel] += self.to_linear[usize::from(px[channel])];
                    }
                }
                total.map(|total| total / DOTS as f32)
            })
            .collect();
        // Cells are twice as tall as they are wide, so blur less vertically.
        let blurred = blur(&averages, cols, 1, &[1.0, 4.0, 1.0]);
        let blurred = blur(&blurred, cols, cols, &[1.0, 6.0, 1.0]);
        blurred
            .into_iter()
            .map(|color| color.map(|linear| self.to_srgb(linear * GLOW)))
            .collect()
    }

    /// Splits the samples into two groups, then picks the character whose shape is
    /// closest to theirs.
    fn encode_shape(&self, samples: &[Color; SAMPLES]) -> Cell {
        let (channel, middle) = split(samples);
        let mut bright = 0_u32;
        let mut totals = [[0.0; 3]; 2];
        for (i, px) in samples.iter().enumerate() {
            let group = usize::from(px[channel] > middle);
            bright |= (group as u32) << i;
            for channel in 0..3 {
                totals[group][channel] += self.to_linear[usize::from(px[channel])];
            }
        }
        let count = bright.count_ones() as f32;
        let average = |total: [f32; 3], count: f32| total.map(|total| self.to_srgb(total / count));
        let blank = || Cell {
            glyph: 0,
            fg: BLACK,
            bg: average(
                std::array::from_fn(|i| totals[0][i] + totals[1][i]),
                SAMPLES as f32,
            ),
        };
        if bright == 0 {
            return blank();
        }
        let fg = average(totals[1], count);
        let bg = average(totals[0], SAMPLES as f32 - count);
        if similar(fg, bg, self.style.tolerance()) {
            return blank();
        }

        // Where one color barely appears, draw it as braille dots.
        let (group, dots, rest) = if bright.count_ones() <= SAMPLES as u32 / 2 {
            (bright, fg, bg)
        } else {
            (!bright, bg, fg)
        };
        if group.count_ones() <= BRAILLE_LIMIT {
            let mask: u8 = (0..DOTS)
                .filter(|&dot| group & samples_behind(dot) != 0)
                .map(|dot| BITS[dot])
                .sum();
            return Cell {
                // Braille comes after all the glyphs with a known coverage.
                glyph: self.coverage.len() as u16 + u16::from(mask),
                fg: std::array::from_fn(|channel| {
                    let (dot, rest) = (f32::from(dots[channel]), f32::from(rest[channel]));
                    // Converting to an integer also clamps it.
                    (rest + DOT_CONTRAST * (dot - rest) + 0.5) as u8
                }),
                bg: rest,
            };
        }

        // The best octant can be found directly. Only the rest need a search.
        let octant = nearest_octant(bright);
        let distance = |&glyph: &usize| {
            let wrong = (self.coverage[glyph] ^ bright).count_ones();
            wrong.min(SAMPLES as u32 - wrong)
        };
        let glyph = std::iter::once(octant)
            .chain(256..self.coverage.len())
            .min_by_key(distance)
            .expect("there is an octant");
        if glyph == 0 || glyph == 0xFF {
            return blank();
        }
        // The colors are swapped if the shape fits the dark part better.
        let wrong = (self.coverage[glyph] ^ bright).count_ones();
        let (fg, bg) = if wrong > SAMPLES as u32 / 2 {
            (bg, fg)
        } else {
            (fg, bg)
        };
        Cell {
            glyph: glyph as u16,
            fg,
            bg,
        }
    }

    /// Splits the pixels into two groups, each drawn in its average color.
    fn encode_two_color(&self, cell: &[Color; DOTS]) -> Cell {
        let (channel, middle) = split(cell);
        let mut mask = 0;
        let mut totals = [[0.0; 3]; 2];
        for (px, bit) in cell.iter().zip(BITS) {
            let group = usize::from(px[channel] > middle);
            mask |= bit * group as u8;
            for channel in 0..3 {
                totals[group][channel] += self.to_linear[usize::from(px[channel])];
            }
        }
        let lit = mask.count_ones() as f32;
        let unlit = DOTS as f32 - lit;
        let [dark, bright] = totals;
        if mask != 0 {
            let fg = bright.map(|total| self.to_srgb(total / lit));
            let bg = dark.map(|total| self.to_srgb(total / unlit));
            if !similar(fg, bg, self.style.tolerance()) {
                return Cell {
                    glyph: mask.into(),
                    fg,
                    bg,
                };
            }
        }
        Cell {
            glyph: 0,
            fg: BLACK,
            bg: std::array::from_fn(|i| self.to_srgb((dark[i] + bright[i]) / DOTS as f32)),
        }
    }

    /// `linear_to_srgb`, but from a table, because `powf` is slow.
    fn to_srgb(&self, linear: f32) -> u8 {
        let step = (linear * (LINEAR_STEPS - 1) as f32 + 0.5) as usize;
        self.to_srgb[step.min(LINEAR_STEPS - 1)]
    }

    /// Appends one character, changing the pen colors only if the difference
    /// would be visible. Returns the cell as it was actually drawn.
    fn push_cell(&self, mut cell: Cell, pen: &mut Pen, out: &mut Vec<u8>) -> Cell {
        cell.bg = set_color(b"48", cell.bg, &mut pen.bg, pen.tolerance, out);
        if cell.glyph != 0 {
            cell.fg = set_color(b"38", cell.fg, &mut pen.fg, pen.tolerance, out);
        }
        let glyph = self.glyphs[usize::from(cell.glyph)];
        out.extend_from_slice(glyph.encode_utf8(&mut [0; 4]).as_bytes());
        cell
    }

    /// Picks the lit dots and their color for one cell with a black background.
    fn encode_on_black(&self, cell: &[Color; DOTS]) -> Cell {
        let brightness = cell.map(|[r, g, b]| r.max(g).max(b));
        let brightest = (0..DOTS)
            .max_by_key(|&i| (brightness[i], std::cmp::Reverse(RANKS[i])))
            .expect("cell is not empty");
        if brightness[brightest] == 0 {
            return Cell {
                glyph: 0,
                fg: BLACK,
                bg: BLACK,
            };
        }

        let mut mask = 0xFF;
        if self.style != Style::Solid {
            // Always light one dot, so that dark areas fade out smoothly.
            mask = BITS[brightest];
            for i in 0..DOTS {
                let threshold = (f32::from(RANKS[i]) + 0.5) / DOTS as f32;
                if f32::from(brightness[i]) / 255.0 > threshold {
                    mask |= BITS[i];
                }
            }
        }

        let lit = mask.count_ones() as f32;
        let fg = std::array::from_fn(|channel| {
            let total: f32 = cell
                .iter()
                .map(|px| self.to_linear[usize::from(px[channel])])
                .sum();
            self.to_srgb(total / lit)
        });
        Cell {
            glyph: mask.into(),
            fg,
            bg: BLACK,
        }
    }
}

/// Switches to a color unless the current one is close enough. `code` is "38" for
/// the foreground and "48" for the background. Returns the color now in use.
fn set_color(
    code: &[u8; 2],
    color: Color,
    current: &mut Option<Color>,
    tolerance: u8,
    out: &mut Vec<u8>,
) -> Color {
    if let Some(current) = *current
        && similar(current, color, tolerance)
    {
        return current;
    }
    out.extend_from_slice(b"\x1b[");
    out.extend_from_slice(code);
    out.extend_from_slice(b";2");
    for value in color {
        out.push(b';');
        push_number(value, out);
    }
    out.push(b'm');
    *current = Some(color);
    color
}

/// Appends a number in decimal. Much faster than `write!`, which adds up here.
fn push_number(value: u8, out: &mut Vec<u8>) {
    if value >= 100 {
        out.push(b'0' + value / 100);
    }
    if value >= 10 {
        out.push(b'0' + value / 10 % 10);
    }
    out.push(b'0' + value % 10);
}

fn braille() -> [char; 256] {
    std::array::from_fn(|mask| char::from_u32(0x2800 + mask as u32).expect("valid braille"))
}

fn octants() -> [char; 256] {
    let mut glyphs = [' '; 256];
    let mut main_range = '\u{1CD00}'..='\u{1CDE5}';
    for mask in 0..=0xFF_u8 {
        let glyph = match OTHER_OCTANTS.binary_search_by_key(&mask, |&(mask, _)| mask) {
            Ok(i) => OTHER_OCTANTS[i].1,
            Err(_) => main_range.next().expect("there are 230 other masks"),
        };
        let braille_mask: u8 = (0..DOTS)
            .filter(|i| mask & (1 << i) != 0)
            .map(|i| BITS[i])
            .sum();
        glyphs[usize::from(braille_mask)] = glyph;
    }
    glyphs
}

/// The channel that varies the most, and the value halfway along it.
fn split(pixels: &[Color]) -> (usize, u8) {
    let (mut min, mut max) = (pixels[0], pixels[0]);
    for px in &pixels[1..] {
        for channel in 0..3 {
            min[channel] = min[channel].min(px[channel]);
            max[channel] = max[channel].max(px[channel]);
        }
    }
    let channel = [1, 0, 2]
        .into_iter()
        .max_by_key(|&channel| max[channel] - min[channel])
        .expect("there are three channels");
    (channel, min[channel].midpoint(max[channel]))
}

/// Every character the shapes style can use: octants, other shapes, and braille.
/// Also returns the samples that all but the braille cover.
fn shapes() -> (Vec<char>, Vec<u32>) {
    let octants = octants().into_iter().zip(0..=0xFF_u8).map(|(glyph, mask)| {
        let coverage = (0..DOTS)
            .filter(|&dot| mask & BITS[dot] != 0)
            .map(samples_behind)
            .sum();
        (glyph, coverage)
    });
    let wedges = ('\u{1FB3C}'..).zip(WEDGES);
    let (mut glyphs, coverage): (Vec<_>, Vec<_>) =
        octants.chain(wedges).chain(OTHER_SHAPES).unzip();
    glyphs.extend(braille());
    (glyphs, coverage)
}

/// The 2x2 samples in the place of one octant pixel or braille dot.
fn samples_behind(dot: usize) -> u32 {
    0x33 << (dot / DOTS_X * 2 * SAMPLES_X + dot % DOTS_X * 2)
}

/// The mask of the octant that is closest to a group of samples.
fn nearest_octant(group: u32) -> usize {
    // Ties go to whichever color is rarer, so that thin lines survive.
    let needed = if group.count_ones() <= SAMPLES as u32 / 2 {
        2
    } else {
        3
    };
    (0..DOTS)
        .filter(|&dot| (group & samples_behind(dot)).count_ones() >= needed)
        .map(|dot| usize::from(BITS[dot]))
        .sum()
}

/// Exaggerates local contrast in an RGBA8 image, without changing any hues.
fn sharpen(pixels: &[u8], width: usize) -> Vec<u8> {
    let height = pixels.len() / 4 / width;
    let brightness = |px: &[u8]| px[0].max(px[1]).max(px[2]);

    // Total brightness of everything below and left of each point, which gives the
    // total of any rectangle from just its corners.
    let stride = width + 1;
    let mut totals = vec![0_u32; stride * (height + 1)];
    for y in 0..height {
        let mut row = 0;
        for x in 0..width {
            row += u32::from(brightness(&pixels[(y * width + x) * 4..]));
            totals[(y + 1) * stride + x + 1] = totals[y * stride + x + 1] + row;
        }
    }

    let mut sharpened = pixels.to_vec();
    for (i, px) in sharpened.as_chunks_mut::<4>().0.iter_mut().enumerate() {
        let own = f32::from(brightness(px));
        if own == 0.0 {
            continue;
        }
        let (x, y) = (i % width, i / width);
        let (left, right) = (
            x.saturating_sub(SHARPEN_RADIUS),
            (x + SHARPEN_RADIUS + 1).min(width),
        );
        let (bottom, top) = (
            y.saturating_sub(SHARPEN_RADIUS) * stride,
            (y + SHARPEN_RADIUS + 1).min(height) * stride,
        );
        let total = totals[top + right] + totals[bottom + left]
            - totals[top + left]
            - totals[bottom + right];
        let area = (right - left) * ((top - bottom) / stride);
        let average = total as f32 / area as f32;
        let gain = (own + SHARPNESS * (own - average)).clamp(0.0, 255.0) / own;
        for value in &mut px[..3] {
            *value = (f32::from(*value) * gain + 0.5) as u8; // `round` is slow
        }
    }
    sharpened
}

/// Blurs along one axis. `stride` is 1 to blur rows, or `cols` to blur columns.
fn blur(cells: &[[f32; 3]], cols: usize, stride: usize, kernel: &[f32]) -> Vec<[f32; 3]> {
    let (count, rows) = (cells.len(), cells.len() / cols);
    let radius = kernel.len() / 2;
    (0..count)
        .map(|i| {
            let (position, length) = if stride == 1 {
                (i % cols, cols)
            } else {
                (i / cols, rows)
            };
            let mut total = [0.0; 3];
            let mut weights = 0.0;
            for (k, weight) in kernel.iter().enumerate() {
                // Skip whatever is past the edge of the screen.
                if position + k < radius || position + k - radius >= length {
                    continue;
                }
                let cell = cells[i + k * stride - radius * stride];
                for channel in 0..3 {
                    total[channel] += cell[channel] * weight;
                }
                weights += weight;
            }
            total.map(|total| total / weights)
        })
        .collect()
}

fn similar(a: Color, b: Color, tolerance: u8) -> bool {
    a.iter().zip(b).all(|(&a, b)| a.abs_diff(b) <= tolerance)
}

/// The 2x4 block of pixels behind one terminal cell, row by row from the top.
fn read_cell(pixels: &[u8], cols: usize, rows: usize, col: usize, row: usize) -> [Color; DOTS] {
    let (width, height) = (cols * DOTS_X, rows * DOTS_Y);
    std::array::from_fn(|dot| {
        let x = col * DOTS_X + dot % DOTS_X;
        let y = height - 1 - (row * DOTS_Y + dot / DOTS_X);
        let i = (y * width + x) * 4;
        [pixels[i], pixels[i + 1], pixels[i + 2]]
    })
}

/// The 4x8 block of samples behind one terminal cell, row by row from the top.
fn read_samples(
    pixels: &[u8],
    cols: usize,
    rows: usize,
    col: usize,
    row: usize,
) -> [Color; SAMPLES] {
    let (width, height) = (cols * SAMPLES_X, rows * SAMPLES_Y);
    std::array::from_fn(|i| {
        let x = col * SAMPLES_X + i % SAMPLES_X;
        let y = height - 1 - (row * SAMPLES_Y + i / SAMPLES_X);
        let i = (y * width + x) * 4;
        [pixels[i], pixels[i + 1], pixels[i + 2]]
    })
}

fn linear_to_srgb(c: f32) -> u8 {
    let c = if c <= 0.003_130_8 {
        c * 12.92
    } else {
        1.055 * c.powf(1.0 / 2.4) - 0.055
    };
    (c * 255.0).round() as u8
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn solid_cells() {
        let encoder = Encoder::new(Style::Dithered);
        assert_eq!(encoder.encode_cell(&[BLACK; 8]).glyph, 0);
        let white = encoder.encode_cell(&[[255; 3]; 8]);
        assert_eq!((white.glyph, white.fg), (0xFF, [255; 3]));
    }

    #[test]
    fn flat_cells_are_all_background() {
        let encoder = Encoder::new(Style::TwoColor);
        for level in 0..=255 {
            let cell = encoder.encode_cell(&[[level, 40, 90]; 8]);
            assert_eq!((cell.glyph, cell.bg), (0, [level, 40, 90]));
        }
    }

    #[test]
    fn two_colors_are_kept_exactly() {
        let encoder = Encoder::new(Style::TwoColor);
        let mut pixels = [[0, 0, 250]; 8];
        pixels[3] = [200, 0, 0];
        let cell = encoder.encode_cell(&pixels);
        let (dot, rest) = if cell.glyph == u16::from(BITS[3]) {
            (cell.fg, cell.bg)
        } else {
            assert_eq!(cell.glyph, u16::from(!BITS[3]));
            (cell.bg, cell.fg)
        };
        assert_eq!((dot, rest), ([200, 0, 0], [0, 0, 250]));
    }

    #[test]
    fn hedon_background_is_a_dim_copy() {
        let encoder = Encoder::new(Style::Hedon);
        let (cols, rows) = (7, 4);
        let pixels = vec![255; cols * rows * DOTS * 4];
        let expected = [linear_to_srgb(GLOW); 3];
        for cell in encoder.encode_cells(&pixels, cols, rows) {
            assert_eq!((cell.glyph, cell.fg), (0xFF, [255; 3]));
            assert!(similar(cell.bg, expected, 1));
        }
    }

    #[test]
    fn shapes_use_braille_for_tiny_details() {
        let encoder = Encoder::new(Style::Shapes);
        for (dot, rest) in [(255, 0), (0, 255)] {
            let mut samples = [[rest; 3]; SAMPLES];
            samples[0] = [dot; 3];
            let cell = encoder.encode_shape(&samples);
            assert_eq!(encoder.glyphs[usize::from(cell.glyph)], '⠁');
            assert_eq!((cell.fg, cell.bg), ([dot; 3], [rest; 3]));
        }
    }

    #[test]
    fn shapes_follow_diagonal_edges() {
        let encoder = Encoder::new(Style::Shapes);
        let samples = std::array::from_fn(|i| {
            let (x, y) = (i % SAMPLES_X, i / SAMPLES_X);
            // The bottom right half is white.
            [if x * 2 + y >= 7 { 255 } else { 0 }; 3]
        });
        let cell = encoder.encode_shape(&samples);
        assert_eq!(encoder.glyphs[usize::from(cell.glyph)], '◢');
        assert!(cell.fg[0] > cell.bg[0]);
    }

    #[test]
    fn octants_match_their_unicode_names() {
        let glyphs = octants();
        let glyph = |dots: &[usize]| {
            let mask: u8 = dots.iter().map(|dot| BITS[dot - 1]).sum();
            glyphs[usize::from(mask)]
        };
        assert_eq!(glyph(&[3]), '\u{1CD00}'); // BLOCK OCTANT-3
        assert_eq!(glyph(&[2, 3, 4, 5, 6, 7, 8]), '\u{1CDE5}'); // BLOCK OCTANT-2345678
        assert_eq!(glyph(&[1, 3, 5, 7]), '▌');
        assert_eq!(glyph(&[5, 6, 7, 8]), '▄');
    }

    #[test]
    fn dithering_preserves_total_light() {
        let encoder = Encoder::new(Style::Dithered);
        for level in 1..=255_u8 {
            let Cell {
                glyph: mask,
                fg: [r, ..],
                ..
            } = encoder.encode_cell(&[[level; 3]; 8]);
            let shown = encoder.to_linear[usize::from(r)] * mask.count_ones() as f32 / 8.0;
            let wanted = encoder.to_linear[usize::from(level)];
            assert!(
                (shown - wanted).abs() < 0.005,
                "level {level}: {shown} vs {wanted}"
            );
        }
    }

    #[test]
    fn dots_match_pixel_positions() {
        // One cell, with only the top-left pixel white. The top row is last in memory.
        let mut pixels = [0_u8; 8 * 4];
        pixels[6 * 4..6 * 4 + 3].fill(255);
        let mut out = Vec::new();
        Encoder::new(Style::TwoColor).encode_frame(&pixels, 1, 1, &mut out);
        assert!(String::from_utf8(out).unwrap().ends_with('\u{1CEA8}'));
    }

    #[test]
    fn unchanged_frames_send_nothing() {
        let pixels = [200_u8; 2 * 8 * 4];
        let mut encoder = Encoder::new(Style::TwoColor);
        let mut out = Vec::new();
        encoder.encode_frame(&pixels, 2, 1, &mut out);
        assert!(!out.is_empty());
        out.clear();
        encoder.encode_frame(&pixels, 2, 1, &mut out);
        assert!(out.is_empty());
    }
}
