//! Turns RGBA pixels into colored braille text.
//!
//! Each terminal cell shows a 2x4 block of pixels, but can only have one
//! foreground color. Ordered dithering picks which dots are lit, then the color
//! is scaled up to make up for the unlit ones. Dot density carries the
//! detail, and the 24-bit color keeps gradients smooth.

use std::io::Write;

pub const DOTS_X: usize = 2;
pub const DOTS_Y: usize = 4;
const DOTS: usize = DOTS_X * DOTS_Y;

/// Unicode braille bit for each dot, row by row.
const BITS: [u8; DOTS] = [0x01, 0x08, 0x02, 0x10, 0x04, 0x20, 0x40, 0x80];

/// Order in which dots light up as a cell gets brighter, row by row.
const RANKS: [u8; DOTS] = [0, 4, 6, 2, 1, 5, 7, 3];

/// Largest per-channel color difference that isn't worth sending. Color changes
/// are most of the output, and terminals (tmux above all) struggle to keep up.
const TOLERANCE: u8 = 8;

type Color = [u8; 3];

pub struct Encoder {
    dither: bool,
    to_linear: [f32; 256],
    /// What the terminal currently displays, if known.
    shown: Vec<Option<(u8, Color)>>,
    shown_size: (usize, usize),
}

impl Encoder {
    pub fn new(dither: bool) -> Self {
        let to_linear = std::array::from_fn(|i| {
            let c = i as f32 / 255.0;
            if c <= 0.04045 {
                c / 12.92
            } else {
                ((c + 0.055) / 1.055).powf(2.4)
            }
        });
        Self {
            dither,
            to_linear,
            shown: Vec::new(),
            shown_size: (0, 0),
        }
    }

    /// Appends the text that turns the previous frame into this one.
    /// `pixels` is RGBA8 with the bottom row first, as OpenGL returns it.
    pub fn encode_frame(&mut self, pixels: &[u8], cols: usize, rows: usize, out: &mut Vec<u8>) {
        if self.shown_size != (cols, rows) {
            self.shown_size = (cols, rows);
            self.shown = vec![None; cols * rows];
        }
        let mut pen = None;
        let mut cursor = None;
        for row in 0..rows {
            for col in 0..cols {
                let (mask, color) = self.encode_cell(&read_cell(pixels, cols, rows, col, row));
                let shown = self.shown[row * cols + col];
                if shown.is_some_and(|(m, c)| m == mask && similar(c, color)) {
                    continue;
                }
                if cursor != Some((col, row)) {
                    write!(out, "\x1b[{};{}H", row + 1, col + 1)
                        .expect("writing to a Vec cannot fail");
                }
                let drawn = push_cell(mask, color, &mut pen, out);
                self.shown[row * cols + col] = Some((mask, drawn));
                cursor = Some((col + 1, row));
            }
        }
    }

    /// Appends a whole frame as plain lines, for output that isn't full-screen.
    pub fn encode_lines(&self, pixels: &[u8], cols: usize, rows: usize, out: &mut Vec<u8>) {
        for row in 0..rows {
            let mut pen = None;
            for col in 0..cols {
                let (mask, color) = self.encode_cell(&read_cell(pixels, cols, rows, col, row));
                push_cell(mask, color, &mut pen, out);
            }
            out.extend_from_slice(b"\x1b[0m\n");
        }
    }

    /// Picks the lit dots and the foreground color for one cell.
    fn encode_cell(&self, cell: &[[u8; 3]; DOTS]) -> (u8, [u8; 3]) {
        let brightness = cell.map(|[r, g, b]| r.max(g).max(b));
        let brightest = (0..DOTS)
            .max_by_key(|&i| (brightness[i], std::cmp::Reverse(RANKS[i])))
            .expect("cell is not empty");
        if brightness[brightest] == 0 {
            return (0, [0; 3]);
        }

        let mut mask = 0xFF;
        if self.dither {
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
        let color = std::array::from_fn(|channel| {
            let total: f32 = cell
                .iter()
                .map(|px| self.to_linear[usize::from(px[channel])])
                .sum();
            to_srgb(total / lit)
        });
        (mask, color)
    }
}

/// Appends one glyph, changing the pen color only if the difference would
/// be visible. Returns the color it was drawn in.
fn push_cell(mask: u8, color: Color, pen: &mut Option<Color>, out: &mut Vec<u8>) -> Color {
    let drawn = match *pen {
        _ if mask == 0 => color,
        Some(current) if similar(current, color) => current,
        _ => {
            let [r, g, b] = color;
            write!(out, "\x1b[38;2;{r};{g};{b}m").expect("writing to a Vec cannot fail");
            *pen = Some(color);
            color
        }
    };
    let glyph = char::from_u32(0x2800 + u32::from(mask)).expect("valid braille");
    out.extend_from_slice(glyph.encode_utf8(&mut [0; 4]).as_bytes());
    drawn
}

fn similar(a: Color, b: Color) -> bool {
    a.iter().zip(b).all(|(&a, b)| a.abs_diff(b) <= TOLERANCE)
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

fn to_srgb(linear: f32) -> u8 {
    let c = linear.min(1.0);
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
        let encoder = Encoder::new(true);
        assert_eq!(encoder.encode_cell(&[[0; 3]; 8]), (0, [0; 3]));
        assert_eq!(encoder.encode_cell(&[[255; 3]; 8]), (0xFF, [255; 3]));
    }

    #[test]
    fn dithering_preserves_total_light() {
        let encoder = Encoder::new(true);
        for level in 1..=255_u8 {
            let (mask, [r, ..]) = encoder.encode_cell(&[[level; 3]; 8]);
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
        Encoder::new(true).encode_frame(&pixels, 1, 1, &mut out);
        assert!(String::from_utf8(out).unwrap().ends_with('⠁'));
    }

    #[test]
    fn unchanged_frames_send_nothing() {
        let pixels = [200_u8; 2 * 8 * 4];
        let mut encoder = Encoder::new(true);
        let mut out = Vec::new();
        encoder.encode_frame(&pixels, 2, 1, &mut out);
        assert!(!out.is_empty());
        out.clear();
        encoder.encode_frame(&pixels, 2, 1, &mut out);
        assert!(out.is_empty());
    }
}
