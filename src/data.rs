//! Values for uniforms a shader declares itself, read from a file that another
//! program keeps up to date.
//!
//! Each line is a uniform's name and its values, separated by spaces or
//! commas: `level 0.4` or `spectrum 0.1 0.3 0.2 0.05`. Blank lines and lines
//! starting with `#` are skipped. Names the shader doesn't use are ignored, so
//! one file can feed any shader.

use std::path::PathBuf;
use std::time::SystemTime;

use anyhow::{Context, Result};

use crate::gpu::Renderer;

pub struct DataFile {
    path: PathBuf,
    modified: Option<SystemTime>,
}

impl DataFile {
    pub fn new(path: PathBuf) -> Self {
        Self {
            path,
            modified: None,
        }
    }

    /// Reads the file and sets its values if it changed since the last read.
    pub fn refresh(&mut self, renderer: &mut Renderer) -> Result<()> {
        let modified = std::fs::metadata(&self.path)
            .and_then(|m| m.modified())
            .with_context(|| format!("could not read {}", self.path.display()))?;
        if self.modified == Some(modified) {
            return Ok(());
        }
        let text = std::fs::read_to_string(&self.path)
            .with_context(|| format!("could not read {}", self.path.display()))?;
        for (number, line) in text.lines().enumerate() {
            let context = || format!("{} line {}", self.path.display(), number + 1);
            if let Some((name, values)) = parse_line(line).with_context(context)? {
                renderer.set_data(name, &values).with_context(context)?;
            }
        }
        self.modified = Some(modified);
        Ok(())
    }
}

fn parse_line(line: &str) -> Result<Option<(&str, Vec<f32>)>> {
    let line = line.trim();
    if line.is_empty() || line.starts_with('#') {
        return Ok(None);
    }
    let mut fields = line
        .split(|c: char| c.is_whitespace() || c == ',')
        .filter(|field| !field.is_empty());
    let name = fields.next().unwrap_or_default();
    let values = fields
        .map(|field| {
            let value: f32 = field
                .parse()
                .with_context(|| format!("{field:?} is not a number"))?;
            anyhow::ensure!(value.is_finite(), "{field:?} is not finite");
            Ok(value)
        })
        .collect::<Result<Vec<_>>>()?;
    anyhow::ensure!(!values.is_empty(), "{name} has no values");
    Ok(Some((name, values)))
}

#[cfg(test)]
mod tests {
    use super::parse_line;

    #[test]
    fn parses_names_and_values() {
        assert_eq!(parse_line("  # a comment").unwrap(), None);
        assert_eq!(parse_line("").unwrap(), None);
        assert_eq!(
            parse_line("music.bass 0.5").unwrap(),
            Some(("music.bass", vec![0.5]))
        );
        assert_eq!(
            parse_line("spectrum 0.1, 0.2,0.3 0.4").unwrap(),
            Some(("spectrum", vec![0.1, 0.2, 0.3, 0.4]))
        );
    }

    #[test]
    fn rejects_bad_values() {
        assert!(parse_line("level").is_err());
        assert!(parse_line("level loud").is_err());
        assert!(parse_line("level inf").is_err());
    }
}
