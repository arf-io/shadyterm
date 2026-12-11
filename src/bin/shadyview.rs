use std::path::{Path, PathBuf};
use std::time::Duration;

use anyhow::{Context, Result};
use clap::Parser;
use crossterm::event::{self, Event, KeyCode, KeyEventKind, KeyModifiers, MouseEventKind};
use image::imageops::{self, FilterType};
use image::{DynamicImage, ImageDecoder, ImageReader, Rgba, RgbaImage};

use shadyterm::terminal::{self, Screen, StyleArgs};
use shadyterm::text::{Encoder, Style};

const ZOOM_STEP: f32 = 1.25;
const MAX_ZOOM: f32 = 64.0;

/// How far the arrow keys move, as a fraction of what's visible.
const PAN_STEP: f32 = 0.15;

/// View images in the terminal.
///
/// Keys: q or Esc quits, n and p go to the next and previous image. + and - or the
/// mouse wheel zoom, the arrow keys move around, and 0 fits the image to the window.
///
/// Each character cell uses whatever fits best: blocks, diagonals or braille. The
/// terminal needs to support Unicode 16 octants; if it doesn't, use --braille.
#[derive(Parser)]
#[command(name = "shadyview", version)]
struct Args {
    /// Images to view
    #[arg(required = true)]
    images: Vec<PathBuf>,

    #[command(flatten)]
    style: StyleArgs,

    /// Print the images, then exit
    #[arg(long)]
    print: bool,
}

fn main() -> Result<()> {
    let args = Args::parse();
    let style = args.style.style();
    if args.print {
        return args.images.iter().try_for_each(|path| print(path, style));
    }
    browse(args.images, style)
}

fn print(path: &Path, style: Style) -> Result<()> {
    let image = load(path)?;
    let (cols, max_rows) = terminal::print_size();
    // Only use as many rows as the image needs.
    let (width, cell_height) = style.image_size(cols, 1);
    let height = width as f32 * image.height() as f32 / image.width() as f32;
    let rows = ((height / cell_height as f32).ceil() as usize).clamp(1, max_rows);

    let (width, height) = style.image_size(cols, rows);
    let pixels = View::default().render(&image, width as u32, height as u32);
    terminal::print(&Encoder::new(style), &pixels, cols, rows)
}

fn browse(mut paths: Vec<PathBuf>, style: Style) -> Result<()> {
    let mut screen = None;
    let mut index = 0;
    loop {
        let image = match load(&paths[index]) {
            Ok(image) => image,
            Err(error) if paths.len() == 1 => return Err(error),
            // Skip it, so that `shadyview *` works in any directory.
            Err(_) => {
                paths.remove(index);
                index %= paths.len();
                continue;
            }
        };
        let screen = match &mut screen {
            Some(screen) => screen,
            None => screen.insert(Screen::enter(Encoder::new(style))?),
        };
        index = match show(&image, screen, style)? {
            Action::Quit => return Ok(()),
            Action::Next => (index + 1) % paths.len(),
            Action::Previous => (index + paths.len() - 1) % paths.len(),
        };
    }
}

enum Action {
    Quit,
    Next,
    Previous,
}

/// Shows one image until it's time to do something else.
fn show(image: &RgbaImage, screen: &mut Screen, style: Style) -> Result<Action> {
    let mut view = View::default();
    loop {
        let (cols, rows) = terminal::size()?;
        let (width, height) = style.image_size(cols, rows);
        screen.draw(&view.render(image, width as u32, height as u32), cols, rows)?;

        // Handle everything that happened in the meantime before drawing again.
        loop {
            match event::read()? {
                Event::Key(key) if key.kind != KeyEventKind::Release => match key.code {
                    KeyCode::Char('q') | KeyCode::Esc => return Ok(Action::Quit),
                    KeyCode::Char('c') if key.modifiers.contains(KeyModifiers::CONTROL) => {
                        return Ok(Action::Quit);
                    }
                    KeyCode::Char('n' | ' ') | KeyCode::PageDown => return Ok(Action::Next),
                    KeyCode::Char('p') | KeyCode::PageUp => return Ok(Action::Previous),
                    KeyCode::Char('+' | '=') => view.zoom_by(ZOOM_STEP),
                    KeyCode::Char('-') => view.zoom_by(1.0 / ZOOM_STEP),
                    KeyCode::Char('0') => view = View::default(),
                    KeyCode::Left => view.pan(-PAN_STEP, 0.0),
                    KeyCode::Right => view.pan(PAN_STEP, 0.0),
                    KeyCode::Up => view.pan(0.0, -PAN_STEP),
                    KeyCode::Down => view.pan(0.0, PAN_STEP),
                    _ => {}
                },
                Event::Mouse(mouse) => match mouse.kind {
                    MouseEventKind::ScrollUp => view.zoom_by(ZOOM_STEP),
                    MouseEventKind::ScrollDown => view.zoom_by(1.0 / ZOOM_STEP),
                    _ => {}
                },
                _ => {}
            }
            if !event::poll(Duration::ZERO)? {
                break;
            }
        }
    }
}

/// Which part of an image is visible.
struct View {
    /// 1 fits the whole image.
    zoom: f32,
    /// The center, as a fraction of the image's width and height.
    center: [f32; 2],
    /// How much is visible, in the same units. Updated by `render`.
    visible: [f32; 2],
}

impl Default for View {
    fn default() -> Self {
        Self {
            zoom: 1.0,
            center: [0.5; 2],
            visible: [1.0; 2],
        }
    }
}

impl View {
    fn zoom_by(&mut self, factor: f32) {
        self.zoom = (self.zoom * factor).clamp(1.0, MAX_ZOOM);
    }

    fn pan(&mut self, x: f32, y: f32) {
        for (axis, distance) in [x, y].into_iter().enumerate() {
            // Stop at the edges.
            let margin = self.visible[axis] / 2.0;
            self.center[axis] = (self.center[axis] + distance * self.visible[axis])
                .min(1.0 - margin)
                .max(margin);
        }
    }

    /// Draws the visible part on black. The result is RGBA8 with the bottom row
    /// first, as the encoder expects.
    fn render(&mut self, image: &RgbaImage, width: u32, height: u32) -> Vec<u8> {
        let source = [image.width(), image.height()];
        let target = [width, height];
        let fit = |axis: usize| target[axis] as f32 / source[axis] as f32;
        let scale = fit(0).min(fit(1)) * self.zoom;

        let mut start = [0; 2];
        let mut length = [0; 2];
        let mut scaled = [0; 2];
        for axis in 0..2 {
            let total = source[axis] as f32;
            self.visible[axis] = (target[axis] as f32 / scale / total).min(1.0);
            length[axis] = ((self.visible[axis] * total).round() as u32).clamp(1, source[axis]);
            scaled[axis] = ((length[axis] as f32 * scale).round() as u32).clamp(1, target[axis]);
        }
        self.pan(0.0, 0.0); // back inside the edges, after zooming out
        for axis in 0..2 {
            let left = (self.center[axis] - self.visible[axis] / 2.0) * source[axis] as f32;
            start[axis] = (left.round() as u32).min(source[axis] - length[axis]);
        }

        let part = imageops::crop_imm(image, start[0], start[1], length[0], length[1]);
        let part = imageops::resize(&*part, scaled[0], scaled[1], FilterType::Triangle);
        let mut canvas = RgbaImage::from_pixel(width, height, Rgba([0, 0, 0, 255]));
        imageops::replace(
            &mut canvas,
            &part,
            i64::from((width - scaled[0]) / 2),
            i64::from((height - scaled[1]) / 2),
        );
        imageops::flip_vertical_in_place(&mut canvas);
        canvas.into_raw()
    }
}

/// Loads an image the right way up, with black behind any transparent parts.
fn load(path: &Path) -> Result<RgbaImage> {
    let decode = || -> Result<DynamicImage> {
        let reader = ImageReader::open(path)?.with_guessed_format()?;
        let mut decoder = reader.into_decoder()?;
        let orientation = decoder.orientation()?;
        let mut image = DynamicImage::from_decoder(decoder)?;
        image.apply_orientation(orientation);
        Ok(image)
    };
    let mut image = decode()
        .with_context(|| format!("could not open {}", path.display()))?
        .into_rgba8();
    for Rgba([r, g, b, a]) in image.pixels_mut() {
        for value in [r, g, b] {
            *value = (u16::from(*value) * u16::from(*a) / 255) as u8;
        }
        *a = 255;
    }
    Ok(image)
}
