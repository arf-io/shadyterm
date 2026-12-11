//! Headless OpenGL ES 3 renderer that speaks Shadertoy's conventions.

use std::collections::HashMap;

use anyhow::{Context as _, Result, anyhow, bail};
use glow::HasContext;
use khronos_egl as egl;

type Egl = egl::DynamicInstance<egl::EGL1_5>;

const PLATFORM_SURFACELESS_MESA: egl::Enum = 0x31DD;
const NOISE_SIZE: i32 = 256;

const VERTEX_SHADER: &str = "#version 300 es
void main() {
    // One triangle that covers the whole viewport.
    vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
    gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
}";

const HEADER: &str = "#version 300 es
precision highp float;
precision highp int;
precision highp sampler2D;
uniform vec3 iResolution;
uniform float iTime;
uniform float iTimeDelta;
uniform float iFrameRate;
uniform int iFrame;
uniform float iChannelTime[4];
uniform vec3 iChannelResolution[4];
uniform vec4 iMouse;
uniform vec4 iDate;
uniform float iSampleRate;
uniform sampler2D iChannel0;
uniform sampler2D iChannel1;
uniform sampler2D iChannel2;
uniform sampler2D iChannel3;
uniform float shadyterm_Scale;
uniform vec3 shadyterm_ColorAdjustments;
out vec4 shadyterm_FragColor;
#line 1
";

const FOOTER: &str = "
void main() {
    vec4 color = vec4(0.0, 0.0, 0.0, 1.0);
    mainImage(color, gl_FragCoord.xy / shadyterm_Scale);
    vec3 rgb = clamp(color.rgb, 0.0, 1.0);
    float gammaExponent = shadyterm_ColorAdjustments.y;
    float contrast = shadyterm_ColorAdjustments.z;
    if (gammaExponent != 1.0) {
        rgb = pow(rgb, vec3(gammaExponent));
    }
    if (contrast != 1.0) {
        rgb = clamp((rgb - 0.5) * contrast + 0.5, 0.0, 1.0);
    }
    shadyterm_FragColor = vec4(rgb * shadyterm_ColorAdjustments.x, 1.0);
}";

/// Per-frame shader inputs, named after the Shadertoy uniforms they feed.
#[derive(Clone, Copy, Default)]
pub struct Inputs {
    pub time: f32,
    pub time_delta: f32,
    pub frame: i32,
    pub mouse: [f32; 4],
    pub date: [f32; 4],
}

pub struct Renderer {
    gl: glow::Context,
    program: glow::Program,
    /// What the shader draws to, `scale` times as large as it thinks.
    canvas: Target,
    /// Where the canvas is scaled down to, when antialiasing.
    downscaled: Option<Target>,
    scale: i32,
    width: i32,
    height: i32,
    pixels: Vec<u8>,
    /// Uniforms the shader declares itself, by name, that `set_data` can set.
    data: HashMap<String, DataUniform>,
    // Keeps libEGL loaded for as long as the context is in use.
    _egl: Egl,
}

/// A float or int uniform, or an array of them, that the shader declares.
struct DataUniform {
    location: glow::UniformLocation,
    /// GL type, such as FLOAT_VEC4.
    kind: u32,
    /// Array length, or 1.
    length: usize,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Sampling {
    Single,
    /// Four samples per pixel, averaged.
    Antialiased,
    /// Four samples per pixel, returned as an image that is twice as large.
    Double,
}

pub struct ColorAdjustments {
    pub brightness: f32,
    pub gamma: f32,
    pub contrast: f32,
}

struct Target {
    framebuffer: glow::Framebuffer,
    texture: glow::Texture,
}

impl Renderer {
    pub fn new(shader: &str, sampling: Sampling, adjustments: ColorAdjustments) -> Result<Self> {
        let egl = unsafe { Egl::load_required() }.context("could not load libEGL 1.5")?;
        create_context(&egl)?;
        // SAFETY: a GLES 3 context was just made current on this thread, and
        // it stays current for the life of the process.
        unsafe {
            let gl = glow::Context::from_loader_function(|name| {
                egl.get_proc_address(name)
                    .map_or(std::ptr::null(), |f| f as *const _)
            });
            let program = link_program(&gl, shader)?;

            // Everything below is bound once and never changes.
            let vao = gl.create_vertex_array().map_err(|e| anyhow!(e))?;
            gl.bind_vertex_array(Some(vao));
            gl.use_program(Some(program));
            bind_noise_channels(&gl, program)?;

            let scale = if sampling == Sampling::Single { 1 } else { 2 };
            gl.uniform_1_f32(
                gl.get_uniform_location(program, "shadyterm_Scale").as_ref(),
                scale as f32,
            );
            // Keep pow's exponent finite and positive even for extreme gamma values.
            let gamma_exponent = adjustments.gamma.recip().clamp(f32::MIN_POSITIVE, f32::MAX);
            gl.uniform_3_f32(
                gl.get_uniform_location(program, "shadyterm_ColorAdjustments").as_ref(),
                adjustments.brightness,
                gamma_exponent,
                adjustments.contrast,
            );
            let canvas = Target::new(&gl)?;
            let downscaled = (sampling == Sampling::Antialiased)
                .then(|| Target::new(&gl))
                .transpose()?;
            gl.disable(glow::DITHER);
            let data = data_uniforms(&gl, program);

            Ok(Self {
                gl,
                program,
                canvas,
                downscaled,
                scale,
                width: 0,
                height: 0,
                pixels: Vec::new(),
                data,
                _egl: egl,
            })
        }
    }

    /// Renders one frame and returns it as RGBA8, bottom row first.
    pub fn render(&mut self, width: usize, height: usize, inputs: &Inputs) -> Result<&[u8]> {
        let (w, h) = (width as i32, height as i32);
        if (w, h) != (self.width, self.height) {
            self.resize(w, h)?;
        }
        let gl = &self.gl;
        // SAFETY: the context is current and `pixels` has room for exactly
        // as many RGBA8 texels as are read.
        unsafe {
            let loc = |name: &str| gl.get_uniform_location(self.program, name);
            let rate = if inputs.time_delta > 0.0 {
                1.0 / inputs.time_delta
            } else {
                60.0
            };
            let [mx, my, mz, mw] = inputs.mouse;
            let [year, month, day, seconds] = inputs.date;
            gl.uniform_3_f32(loc("iResolution").as_ref(), w as f32, h as f32, 1.0);
            gl.uniform_1_f32(loc("iTime").as_ref(), inputs.time);
            gl.uniform_1_f32(loc("iTimeDelta").as_ref(), inputs.time_delta);
            gl.uniform_1_f32(loc("iFrameRate").as_ref(), rate);
            gl.uniform_1_i32(loc("iFrame").as_ref(), inputs.frame);
            gl.uniform_1_f32_slice(loc("iChannelTime").as_ref(), &[inputs.time; 4]);
            gl.uniform_4_f32(loc("iMouse").as_ref(), mx, my, mz, mw);
            gl.uniform_4_f32(loc("iDate").as_ref(), year, month, day, seconds);

            gl.bind_framebuffer(glow::FRAMEBUFFER, Some(self.canvas.framebuffer));
            gl.draw_arrays(glow::TRIANGLES, 0, 3);
            if let Some(downscaled) = &self.downscaled {
                gl.bind_framebuffer(glow::DRAW_FRAMEBUFFER, Some(downscaled.framebuffer));
                // At exactly half the size, linear filtering averages 2x2 pixels.
                gl.blit_framebuffer(
                    0,
                    0,
                    w * self.scale,
                    h * self.scale,
                    0,
                    0,
                    w,
                    h,
                    glow::COLOR_BUFFER_BIT,
                    glow::LINEAR,
                );
                gl.bind_framebuffer(glow::READ_FRAMEBUFFER, Some(downscaled.framebuffer));
            }
            gl.read_pixels(
                0,
                0,
                w * self.output_scale(),
                h * self.output_scale(),
                glow::RGBA,
                glow::UNSIGNED_BYTE,
                glow::PixelPackData::Slice(Some(&mut self.pixels)),
            );
            match gl.get_error() {
                glow::NO_ERROR => Ok(&self.pixels),
                code => bail!("OpenGL error 0x{code:04x} while rendering"),
            }
        }
    }

    /// Sets a uniform that the shader declares itself, such as `level`,
    /// `music.bass` or `spectrum`. Arrays and vectors take their components in
    /// order; fewer values leave the rest unchanged. Returns false if the
    /// shader doesn't use the name, so one set of values can feed any shader.
    pub fn set_data(&mut self, name: &str, values: &[f32]) -> Result<bool> {
        let Some(uniform) = self.data.get(name) else {
            return Ok(false);
        };
        let components = match uniform.kind {
            glow::FLOAT | glow::INT => 1,
            glow::FLOAT_VEC2 | glow::INT_VEC2 => 2,
            glow::FLOAT_VEC3 | glow::INT_VEC3 => 3,
            _ => 4,
        };
        let count = values.len() / components;
        anyhow::ensure!(
            values.len().is_multiple_of(components) && (1..=uniform.length).contains(&count),
            "{name} takes up to {} values, in groups of {components}",
            components * uniform.length,
        );
        let loc = Some(&uniform.location);
        let ints: Vec<i32> = values.iter().map(|v| v.round() as i32).collect();
        let gl = &self.gl;
        // SAFETY: the context is current and the program is always in use.
        unsafe {
            match uniform.kind {
                glow::FLOAT => gl.uniform_1_f32_slice(loc, values),
                glow::FLOAT_VEC2 => gl.uniform_2_f32_slice(loc, values),
                glow::FLOAT_VEC3 => gl.uniform_3_f32_slice(loc, values),
                glow::FLOAT_VEC4 => gl.uniform_4_f32_slice(loc, values),
                glow::INT => gl.uniform_1_i32_slice(loc, &ints),
                glow::INT_VEC2 => gl.uniform_2_i32_slice(loc, &ints),
                glow::INT_VEC3 => gl.uniform_3_i32_slice(loc, &ints),
                _ => gl.uniform_4_i32_slice(loc, &ints),
            }
        }
        Ok(true)
    }

    /// How much larger the returned image is than what was asked for.
    fn output_scale(&self) -> i32 {
        match self.downscaled {
            Some(_) => 1,
            None => self.scale,
        }
    }

    fn resize(&mut self, w: i32, h: i32) -> Result<()> {
        let (canvas_w, canvas_h) = (w * self.scale, h * self.scale);
        // SAFETY: the context is current.
        unsafe {
            self.canvas.resize(&self.gl, canvas_w, canvas_h)?;
            if let Some(downscaled) = &self.downscaled {
                downscaled.resize(&self.gl, w, h)?;
            }
            self.gl.viewport(0, 0, canvas_w, canvas_h);
        }
        let (out_w, out_h) = (w * self.output_scale(), h * self.output_scale());
        self.pixels.resize((out_w * out_h * 4) as usize, 0);
        (self.width, self.height) = (w, h);
        Ok(())
    }
}

impl Target {
    unsafe fn new(gl: &glow::Context) -> Result<Self> {
        unsafe {
            Ok(Self {
                framebuffer: gl.create_framebuffer().map_err(|e| anyhow!(e))?,
                texture: gl.create_texture().map_err(|e| anyhow!(e))?,
            })
        }
    }

    unsafe fn resize(&self, gl: &glow::Context, w: i32, h: i32) -> Result<()> {
        unsafe {
            // Unit 4, so that the iChannel bindings on units 0-3 are left alone.
            gl.active_texture(glow::TEXTURE4);
            gl.bind_texture(glow::TEXTURE_2D, Some(self.texture));
            gl.tex_image_2d(
                glow::TEXTURE_2D,
                0,
                glow::RGBA8 as i32,
                w,
                h,
                0,
                glow::RGBA,
                glow::UNSIGNED_BYTE,
                glow::PixelUnpackData::Slice(None),
            );
            gl.bind_framebuffer(glow::FRAMEBUFFER, Some(self.framebuffer));
            gl.framebuffer_texture_2d(
                glow::FRAMEBUFFER,
                glow::COLOR_ATTACHMENT0,
                glow::TEXTURE_2D,
                Some(self.texture),
                0,
            );
            if gl.check_framebuffer_status(glow::FRAMEBUFFER) != glow::FRAMEBUFFER_COMPLETE {
                bail!("could not create a {w}x{h} framebuffer");
            }
        }
        Ok(())
    }
}

/// Makes a GLES 3 context current without needing a window or display server.
fn create_context(egl: &Egl) -> Result<()> {
    // SAFETY: both calls accept the default display handle.
    let displays = unsafe {
        [
            egl.get_platform_display(
                PLATFORM_SURFACELESS_MESA,
                egl::DEFAULT_DISPLAY,
                &[egl::ATTRIB_NONE],
            )
            .ok(),
            egl.get_display(egl::DEFAULT_DISPLAY),
        ]
    };
    let mut last_error = anyhow!("no EGL display available");
    for display in displays.into_iter().flatten() {
        match create_context_on(egl, display) {
            Ok(()) => return Ok(()),
            Err(e) => last_error = e,
        }
    }
    Err(last_error.context("could not create an OpenGL ES 3 context"))
}

fn create_context_on(egl: &Egl, display: egl::Display) -> Result<()> {
    egl.initialize(display)?;
    egl.bind_api(egl::OPENGL_ES_API)?;
    let config = egl
        .choose_first_config(
            display,
            &[
                egl::SURFACE_TYPE,
                egl::PBUFFER_BIT,
                egl::RENDERABLE_TYPE,
                egl::OPENGL_ES3_BIT,
                egl::NONE,
            ],
        )?
        .context("no suitable EGL config")?;
    let context = egl.create_context(
        display,
        config,
        None,
        &[egl::CONTEXT_MAJOR_VERSION, 3, egl::NONE],
    )?;
    egl.make_current(display, None, None, Some(context))?;
    Ok(())
}

unsafe fn link_program(gl: &glow::Context, shader: &str) -> Result<glow::Program> {
    unsafe {
        let program = gl.create_program().map_err(|e| anyhow!(e))?;
        let shader = crate::glsl::zero_initialize(shader);
        let fragment = format!("{HEADER}{shader}{FOOTER}");
        for (kind, source) in [
            (glow::VERTEX_SHADER, VERTEX_SHADER),
            (glow::FRAGMENT_SHADER, &fragment),
        ] {
            let stage = gl.create_shader(kind).map_err(|e| anyhow!(e))?;
            gl.shader_source(stage, source);
            gl.compile_shader(stage);
            if !gl.get_shader_compile_status(stage) {
                bail!(
                    "shader failed to compile:\n{}",
                    gl.get_shader_info_log(stage).trim()
                );
            }
            gl.attach_shader(program, stage);
        }
        gl.link_program(program);
        if !gl.get_program_link_status(program) {
            bail!(
                "shader failed to link:\n{}",
                gl.get_program_info_log(program).trim()
            );
        }
        Ok(program)
    }
}

/// The float and int uniforms that the shader adds to Shadertoy's, by the
/// name a data file uses: `level`, `music.bass`, or `spectrum` for an array.
unsafe fn data_uniforms(
    gl: &glow::Context,
    program: glow::Program,
) -> HashMap<String, DataUniform> {
    const SHADERTOY: [&str; 10] = [
        "iResolution",
        "iTime",
        "iTimeDelta",
        "iFrameRate",
        "iFrame",
        "iChannelTime",
        "iChannelResolution",
        "iMouse",
        "iDate",
        "iSampleRate",
    ];
    const KINDS: [u32; 8] = [
        glow::FLOAT,
        glow::FLOAT_VEC2,
        glow::FLOAT_VEC3,
        glow::FLOAT_VEC4,
        glow::INT,
        glow::INT_VEC2,
        glow::INT_VEC3,
        glow::INT_VEC4,
    ];
    let mut data = HashMap::new();
    unsafe {
        for index in 0..gl.get_active_uniforms(program) {
            let Some(active) = gl.get_active_uniform(program, index) else {
                continue;
            };
            let name = active.name.strip_suffix("[0]").unwrap_or(&active.name);
            if SHADERTOY.contains(&name)
                || name.starts_with("shadyterm_")
                || !KINDS.contains(&active.utype)
            {
                continue;
            }
            if let Some(location) = gl.get_uniform_location(program, &active.name) {
                data.insert(
                    name.to_owned(),
                    DataUniform {
                        location,
                        kind: active.utype,
                        length: active.size.max(1) as usize,
                    },
                );
            }
        }
    }
    data
}

/// Binds one RGBA noise texture to all four channels. Shadertoy's own textures
/// aren't available here, and noise is what most shaders want from a channel.
unsafe fn bind_noise_channels(gl: &glow::Context, program: glow::Program) -> Result<()> {
    let mut state = 0x9E37_79B9_u32;
    let noise: Vec<u8> = (0..NOISE_SIZE * NOISE_SIZE * 4)
        .map(|_| {
            // xorshift32
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            (state >> 24) as u8
        })
        .collect();
    unsafe {
        let texture = gl.create_texture().map_err(|e| anyhow!(e))?;
        for unit in 0..4 {
            gl.active_texture(glow::TEXTURE0 + unit);
            gl.bind_texture(glow::TEXTURE_2D, Some(texture));
            let name = format!("iChannel{unit}");
            gl.uniform_1_i32(
                gl.get_uniform_location(program, &name).as_ref(),
                unit as i32,
            );
        }
        gl.tex_image_2d(
            glow::TEXTURE_2D,
            0,
            glow::RGBA8 as i32,
            NOISE_SIZE,
            NOISE_SIZE,
            0,
            glow::RGBA,
            glow::UNSIGNED_BYTE,
            glow::PixelUnpackData::Slice(Some(&noise)),
        );
        gl.generate_mipmap(glow::TEXTURE_2D);
        gl.tex_parameter_i32(
            glow::TEXTURE_2D,
            glow::TEXTURE_MIN_FILTER,
            glow::LINEAR_MIPMAP_LINEAR as i32,
        );
        let size = NOISE_SIZE as f32;
        gl.uniform_3_f32_slice(
            gl.get_uniform_location(program, "iChannelResolution")
                .as_ref(),
            &[size, size, 1.0].repeat(4),
        );
    }
    Ok(())
}
