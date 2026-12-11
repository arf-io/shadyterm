mod data;
mod glsl;
mod gpu;

use std::path::PathBuf;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result};
use clap::Parser;
use crossterm::event::{
    self, Event, KeyCode, KeyEventKind, KeyModifiers, MouseButton, MouseEventKind,
};

use data::DataFile;
use gpu::{Inputs, Renderer, Sampling};
use shadyterm::terminal::{self, Screen, StyleArgs};
use shadyterm::text::{DOTS_X, DOTS_Y, Encoder, Style};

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

    #[command(flatten)]
    style: StyleArgs,

    /// Scale shader RGB values (0 for black, 1 for normal brightness)
    #[arg(long, default_value_t = 1.0, value_name = "FACTOR", value_parser = parse_nonnegative_factor)]
    brightness: f32,

    /// Adjust midtones (above 1 lightens, below 1 darkens)
    #[arg(long, default_value_t = 1.0, value_name = "FACTOR", value_parser = parse_gamma)]
    gamma: f32,

    /// Scale contrast around middle gray (0 for flat gray, 1 for normal contrast)
    #[arg(long, default_value_t = 1.0, value_name = "FACTOR", value_parser = parse_nonnegative_factor)]
    contrast: f32,

    /// Print a single frame at this iTime, then exit
    #[arg(long, value_name = "SECONDS")]
    snapshot: Option<f32>,

    /// Set uniforms that the shader declares itself from a file of `name value...`
    /// lines, such as `level 0.4`. The file is read again whenever it changes.
    #[arg(long, value_name = "FILE")]
    data: Option<PathBuf>,
}

fn parse_nonnegative_factor(value: &str) -> Result<f32> {
    let factor: f32 = value.parse()?;
    anyhow::ensure!(
        factor.is_finite() && factor >= 0.0,
        "expected a finite, non-negative factor"
    );
    Ok(factor)
}

fn parse_gamma(value: &str) -> Result<f32> {
    let factor: f32 = value.parse()?;
    anyhow::ensure!(
        factor.is_finite() && factor > 0.0,
        "expected a finite, positive factor"
    );
    Ok(factor)
}

fn main() -> Result<()> {
    let args = Args::parse();
    let source = std::fs::read_to_string(&args.shader)
        .with_context(|| format!("could not read {}", args.shader.display()))?;
    let style = args.style.style();
    let sampling = match style {
        Style::Dithered | Style::Solid => Sampling::Single,
        Style::Glow | Style::TwoColor => Sampling::Antialiased,
        Style::Shapes => Sampling::Double,
    };
    let adjustments = gpu::ColorAdjustments {
        brightness: args.brightness,
        gamma: args.gamma,
        contrast: args.contrast,
    };
    let mut renderer = Renderer::new(&source, sampling, adjustments)?;
    let encoder = Encoder::new(style);
    let mut data = args.data.map(DataFile::new);
    if let Some(data) = &mut data {
        data.refresh(&mut renderer)?;
    }

    match args.snapshot {
        Some(time) => snapshot(&mut renderer, &encoder, time),
        None => {
            let mut screen = Screen::enter(encoder)?;
            play(
                &mut renderer,
                &mut screen,
                data.as_mut(),
                Duration::from_secs(1) / args.fps,
            )
        }
    }
}

fn snapshot(renderer: &mut Renderer, encoder: &Encoder, time: f32) -> Result<()> {
    let (cols, rows) = terminal::print_size();
    let inputs = Inputs {
        time,
        date: date(),
        ..Default::default()
    };
    let pixels = renderer.render(cols * DOTS_X, rows * DOTS_Y, &inputs)?;
    terminal::print(encoder, pixels, cols, rows)
}

fn play(
    renderer: &mut Renderer,
    screen: &mut Screen,
    mut data: Option<&mut DataFile>,
    frame_time: Duration,
) -> Result<()> {
    let mut inputs = Inputs::default();
    let mut paused = false;
    let mut last = Instant::now();

    loop {
        let start = Instant::now();
        let delta = (start - last).as_secs_f32();
        last = start;
        if !paused {
            inputs.time += delta;
            inputs.time_delta = delta;
        }
        inputs.date = date();
        if let Some(data) = data.as_deref_mut() {
            // A writer may be partway through the file. Keep the last values
            // and read it again on the next frame.
            let _ = data.refresh(renderer);
        }

        let (cols, rows) = terminal::size()?;
        let pixels = renderer.render(cols * DOTS_X, rows * DOTS_Y, &inputs)?;
        screen.draw(pixels, cols, rows)?;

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
