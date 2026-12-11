//! What the programs have in common: style options and full-screen drawing.

use std::io::{self, Write};

use anyhow::{Context, Result};
use clap::Args;
use crossterm::event::{DisableMouseCapture, EnableMouseCapture};
use crossterm::terminal::{
    self, BeginSynchronizedUpdate, EndSynchronizedUpdate, EnterAlternateScreen,
    LeaveAlternateScreen,
};
use crossterm::{cursor, execute, queue, style};

use crate::text::{Encoder, Style};

// Not a doc comment, because clap would use it as the description of the program.
// By default, each character cell uses whatever fits best.
#[derive(Args)]
pub struct StyleArgs {
    /// Draw dithered braille on black. Works in any terminal, and is the fastest
    #[arg(long, group = "style")]
    braille: bool,

    /// Like --braille, but light every dot instead of dithering
    #[arg(long, group = "style")]
    no_dither: bool,

    /// Only use two-color block characters
    #[arg(long, group = "style")]
    blocks: bool,

    /// Draw dithered braille on a soft glow, as suggested by Pup Hedon
    #[arg(long, group = "style")]
    hedon: bool,
}

impl StyleArgs {
    pub fn style(&self) -> Style {
        if self.braille {
            Style::Dithered
        } else if self.no_dither {
            Style::Solid
        } else if self.blocks {
            Style::TwoColor
        } else if self.hedon {
            Style::Hedon
        } else {
            Style::Shapes
        }
    }
}

/// Columns and rows.
pub fn size() -> Result<(usize, usize)> {
    let (cols, rows) = terminal::size()?;
    Ok((usize::from(cols.max(1)), usize::from(rows.max(1))))
}

/// The size for output that isn't full-screen, which leaves room for the prompt.
pub fn print_size() -> (usize, usize) {
    let (cols, rows) = size().unwrap_or((80, 24));
    (cols, rows.saturating_sub(1).max(1))
}

/// Prints an image as plain lines.
pub fn print(encoder: &Encoder, pixels: &[u8], cols: usize, rows: usize) -> Result<()> {
    let mut out = Vec::new();
    encoder.encode_lines(pixels, cols, rows, &mut out);
    io::stdout().write_all(&out)?;
    Ok(())
}

/// Puts the terminal into full-screen mode, and restores it when dropped.
pub struct Screen {
    encoder: Encoder,
    sync: bool,
    out: Vec<u8>,
}

impl Screen {
    pub fn enter(encoder: Encoder) -> Result<Self> {
        terminal::enable_raw_mode().context("this needs an interactive terminal")?;
        let screen = Self {
            encoder,
            // tmux redraws the whole pane after a synchronized update, which is so
            // much output that it ends up dropping most frames.
            sync: std::env::var_os("TMUX").is_none(),
            out: Vec::new(),
        };
        execute!(
            io::stdout(),
            EnterAlternateScreen,
            EnableMouseCapture,
            cursor::Hide,
            terminal::DisableLineWrap,
            style::SetBackgroundColor(style::Color::Rgb { r: 0, g: 0, b: 0 }),
        )?;
        Ok(screen)
    }

    /// Fills the screen with an image. See [`Encoder::encode_frame`].
    pub fn draw(&mut self, pixels: &[u8], cols: usize, rows: usize) -> Result<()> {
        self.out.clear();
        if self.sync {
            queue!(self.out, BeginSynchronizedUpdate)?;
        }
        self.encoder.encode_frame(pixels, cols, rows, &mut self.out);
        if self.sync {
            queue!(self.out, EndSynchronizedUpdate)?;
        }
        let mut stdout = io::stdout().lock();
        stdout.write_all(&self.out)?;
        stdout.flush()?;
        Ok(())
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        let _ = execute!(
            io::stdout(),
            style::ResetColor,
            terminal::EnableLineWrap,
            cursor::Show,
            DisableMouseCapture,
            LeaveAlternateScreen,
        );
        let _ = terminal::disable_raw_mode();
    }
}
