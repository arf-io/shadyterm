mod braille;
mod glsl;
mod gpu;

use std::io::{self, Write};
use std::path::PathBuf;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result};
use clap::Parser;
use crossterm::event::{
    self, DisableMouseCapture, EnableMouseCapture, Event, KeyCode, KeyEventKind, KeyModifiers,
    MouseButton, MouseEventKind,
};
use crossterm::terminal::{
    self, BeginSynchronizedUpdate, EndSynchronizedUpdate, EnterAlternateScreen,
    LeaveAlternateScreen,
};
use crossterm::{cursor, execute, queue, style};

use braille::{DOTS_X, DOTS_Y, Encoder, Style};
use gpu::{Inputs, Renderer, Sampling};

/// Render Shadertoy fragment shaders in the terminal.
///
/// Each character cell uses whatever fits best: blocks, diagonals or braille. The
/// terminal needs to support Unicode 16 octants; if it doesn't, use --braille.
///
/// Keys: q or Esc quits, Space pauses, r restarts. Drag the mouse to drive iMouse.
#[derive(Parser)]
#[command(version)]
struct Args {
    /// GLSL file containing a Shadertoy mainImage() function
    shader: PathBuf,

    /// Maximum frames per second
    #[arg(long, default_value_t = 60, value_parser = clap::value_parser!(u32).range(1..))]
    fps: u32,

    /// Draw dithered braille on black. Works in any terminal, and is the fastest
    #[arg(long, group = "style")]
    braille: bool,

    /// Like --braille, but light every dot instead of dithering
    #[arg(long, group = "style")]
    no_dither: bool,

    /// Only use two-color block characters
    #[arg(long, group = "style")]
    use_background: bool,

    /// Draw dithered braille on a soft glow, as suggested by Pup Hedon
    #[arg(long, group = "style")]
    hedon: bool,

    /// Print a single frame at this iTime, then exit
    #[arg(long, value_name = "SECONDS")]
    snapshot: Option<f32>,
}

fn main() -> Result<()> {
    let args = Args::parse();
    let source = std::fs::read_to_string(&args.shader)
        .with_context(|| format!("could not read {}", args.shader.display()))?;
    let style = if args.braille {
        Style::Dithered
    } else if args.no_dither {
        Style::Solid
    } else if args.use_background {
        Style::TwoColor
    } else if args.hedon {
        Style::Hedon
    } else {
        Style::Shapes
    };
    let sampling = match style {
        Style::Dithered | Style::Solid => Sampling::Single,
        Style::Hedon | Style::TwoColor => Sampling::Antialiased,
        Style::Shapes => Sampling::Double,
    };
    let mut renderer = Renderer::new(&source, sampling)?;
    let mut encoder = Encoder::new(style);

    match args.snapshot {
        Some(time) => snapshot(&mut renderer, &encoder, time),
        None => {
            let _screen = Screen::enter()?;
            play(
                &mut renderer,
                &mut encoder,
                Duration::from_secs(1) / args.fps,
            )
        }
    }
}

fn snapshot(renderer: &mut Renderer, encoder: &Encoder, time: f32) -> Result<()> {
    let (cols, rows) = terminal_size().unwrap_or((80, 24));
    let rows = rows.saturating_sub(1).max(1); // leave room for the prompt
    let inputs = Inputs {
        time,
        date: date(),
        ..Default::default()
    };
    let pixels = renderer.render(cols * DOTS_X, rows * DOTS_Y, &inputs)?;
    let mut out = Vec::new();
    encoder.encode_lines(pixels, cols, rows, &mut out);
    io::stdout().write_all(&out)?;
    Ok(())
}

fn play(renderer: &mut Renderer, encoder: &mut Encoder, frame_time: Duration) -> Result<()> {
    let mut inputs = Inputs::default();
    // tmux redraws the whole pane after a synchronized update, which is so much
    // output that it ends up dropping most frames.
    let sync = std::env::var_os("TMUX").is_none();
    let mut paused = false;
    let mut last = Instant::now();
    let mut out = Vec::new();

    loop {
        let start = Instant::now();
        let delta = (start - last).as_secs_f32();
        last = start;
        if !paused {
            inputs.time += delta;
            inputs.time_delta = delta;
        }
        inputs.date = date();

        let (cols, rows) = terminal_size()?;
        let pixels = renderer.render(cols * DOTS_X, rows * DOTS_Y, &inputs)?;
        out.clear();
        if sync {
            queue!(out, BeginSynchronizedUpdate)?;
        }
        encoder.encode_frame(pixels, cols, rows, &mut out);
        if sync {
            queue!(out, EndSynchronizedUpdate)?;
        }
        let mut stdout = io::stdout().lock();
        stdout.write_all(&out)?;
        stdout.flush()?;

        if !paused {
            inputs.frame += 1;
        }
        // Shadertoy keeps iMouse.w positive only for the frame of the click.
        inputs.mouse[3] = -inputs.mouse[3].abs();

        // Handle input until the next frame is due, and at least once per frame.
        while event::poll(frame_time.saturating_sub(start.elapsed()))? {
            match event::read()? {
                Event::Key(key) if key.kind == KeyEventKind::Press => match key.code {
                    KeyCode::Char('q') | KeyCode::Esc => return Ok(()),
                    KeyCode::Char('c') if key.modifiers.contains(KeyModifiers::CONTROL) => {
                        return Ok(());
                    }
                    KeyCode::Char(' ') => paused = !paused,
                    KeyCode::Char('r') => (inputs.time, inputs.frame) = (0.0, 0),
                    _ => {}
                },
                Event::Mouse(mouse) => {
                    // Center of the cell under the pointer, with y pointing up.
                    let x = (usize::from(mouse.column) * DOTS_X + DOTS_X / 2) as f32;
                    let y = (rows * DOTS_Y) as f32
                        - (usize::from(mouse.row) * DOTS_Y + DOTS_Y / 2) as f32;
                    match mouse.kind {
                        MouseEventKind::Down(MouseButton::Left) => inputs.mouse = [x, y, x, y],
                        MouseEventKind::Drag(MouseButton::Left) => {
                            (inputs.mouse[0], inputs.mouse[1]) = (x, y);
                        }
                        MouseEventKind::Up(MouseButton::Left) => {
                            inputs.mouse[2] = -inputs.mouse[2].abs();
                        }
                        _ => {}
                    }
                }
                _ => {}
            }
        }
    }
}

fn terminal_size() -> Result<(usize, usize)> {
    let (cols, rows) = terminal::size()?;
    Ok((usize::from(cols.max(1)), usize::from(rows.max(1))))
}

/// The iDate uniform: year, month (from 0), day, seconds since midnight. In UTC.
fn date() -> [f32; 4] {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default();
    let days = (now.as_secs() / 86_400) as i64;
    let seconds = (now.as_secs() % 86_400) as f32 + now.subsec_millis() as f32 / 1000.0;

    // Days to civil date, with years counted from March so leap days come last.
    let z = days + 719_468;
    let era = z / 146_097;
    let day_of_era = z % 146_097;
    let year_of_era =
        (day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let shifted_month = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * shifted_month + 2) / 5 + 1;
    let month = (shifted_month + 2) % 12;
    let year = year_of_era + era * 400 + i64::from(month < 2);
    [year as f32, month as f32, day as f32, seconds]
}

/// Puts the terminal into full-screen mode, and restores it when dropped.
struct Screen;

impl Screen {
    fn enter() -> Result<Self> {
        terminal::enable_raw_mode().context("shadyterm needs an interactive terminal")?;
        let screen = Self;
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
