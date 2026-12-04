//! Gives uninitialized GLSL variables a value of zero.
//!
//! WebGL guarantees this and many Shadertoy shaders rely on it, but plain
//! OpenGL leaves such variables undefined. Arrays, structs and declarations
//! inside macros are left alone.

/// Returns `source` with zero initializers added. Line numbers don't change.
pub fn zero_initialize(source: &str) -> String {
    let tokens = tokenize(source);
    // Positions of the tokens that aren't whitespace, comments or directives.
    let code: Vec<usize> = (0..tokens.len())
        .filter(|&i| !is_trivia(tokens[i]))
        .collect();
    let at = |i: usize| code.get(i).map_or("", |&t| tokens[t]);
    let mut suffixes = vec![String::new(); tokens.len()];

    let mut statement_start = true;
    let mut in_struct = false;
    let mut out_params = String::new();
    let mut i = 0;
    while i < code.len() {
        match at(i) {
            "struct" => in_struct = true,
            "}" => in_struct = false,
            "out" => {
                let ty = if is_precision(at(i + 1)) {
                    i + 2
                } else {
                    i + 1
                };
                if is_basic_type(at(ty))
                    && matches!(at(ty + 1), name if is_word(name))
                    && at(ty + 2) != "["
                {
                    out_params += &format!("{}={}(0);", at(ty + 1), at(ty));
                }
            }
            // A function body starts here if there are parameters waiting for one.
            "{" => suffixes[code[i]] += &std::mem::take(&mut out_params),
            ";" => out_params.clear(),
            ty if statement_start && !in_struct && is_basic_type(ty) => {
                // Walk the declarators: `float a, b = f(1, 2), c;`
                let mut name = i + 1;
                while is_word(at(name)) {
                    let mut end = name + 1;
                    match at(end) {
                        "," | ";" => suffixes[code[name]] += &format!("={ty}(0)"),
                        "=" | "[" => {
                            let mut depth = 0;
                            while end < code.len() && (depth > 0 || !matches!(at(end), "," | ";")) {
                                match at(end) {
                                    "(" | "[" | "{" => depth += 1,
                                    ")" | "]" | "}" => depth -= 1,
                                    _ => {}
                                }
                                end += 1;
                            }
                        }
                        _ => break, // a function, not a variable
                    }
                    if at(end) != "," {
                        break;
                    }
                    name = end + 1;
                }
            }
            _ => {}
        }
        statement_start = match at(i) {
            ";" | "{" | "}" => true,
            "(" => i > 0 && at(i - 1) == "for",
            token => statement_start && is_precision(token),
        };
        i += 1;
    }
    tokens
        .iter()
        .zip(&suffixes)
        .flat_map(|(token, suffix)| [*token, suffix])
        .collect()
}

fn tokenize(source: &str) -> Vec<&str> {
    let mut tokens = Vec::new();
    let mut rest = source;
    while let Some(first) = rest.chars().next() {
        let len = if rest.starts_with("//") {
            rest.find('\n').unwrap_or(rest.len())
        } else if let Some(comment) = rest.strip_prefix("/*") {
            comment.find("*/").map_or(rest.len(), |end| end + 4)
        } else if first == '#' {
            directive_len(rest)
        } else if is_word_char(first) {
            rest.find(|c| !is_word_char(c)).unwrap_or(rest.len())
        } else {
            first.len_utf8()
        };
        let (token, tail) = rest.split_at(len);
        tokens.push(token);
        rest = tail;
    }
    tokens
}

/// Length of a preprocessor directive, including any continuation lines.
fn directive_len(source: &str) -> usize {
    source
        .match_indices('\n')
        .map(|(end, _)| end)
        .find(|&end| !source[..end].trim_end_matches('\r').ends_with('\\'))
        .unwrap_or(source.len())
}

fn is_trivia(token: &str) -> bool {
    token.trim().is_empty()
        || token.starts_with('#')
        || token.starts_with("//")
        || token.starts_with("/*")
}

fn is_word_char(c: char) -> bool {
    c.is_ascii_alphanumeric() || c == '_'
}

fn is_word(token: &str) -> bool {
    token.starts_with(is_word_char)
}

fn is_precision(token: &str) -> bool {
    matches!(token, "lowp" | "mediump" | "highp")
}

#[rustfmt::skip]
fn is_basic_type(token: &str) -> bool {
    matches!(
        token,
        "float" | "int" | "uint" | "bool"
            | "vec2" | "vec3" | "vec4" | "ivec2" | "ivec3" | "ivec4"
            | "uvec2" | "uvec3" | "uvec4" | "bvec2" | "bvec3" | "bvec4"
            | "mat2" | "mat3" | "mat4" | "mat2x2" | "mat2x3" | "mat2x4"
            | "mat3x2" | "mat3x3" | "mat3x4" | "mat4x2" | "mat4x3" | "mat4x4"
    )
}

#[cfg(test)]
mod tests {
    use super::zero_initialize;

    #[test]
    fn initializes_variables() {
        for (source, expected) in [
            (
                "float i, z, d;",
                "float i=float(0), z=float(0), d=float(0);",
            ),
            ("vec3 a = f(1, 2), b;", "vec3 a = f(1, 2), b=vec3(0);"),
            (
                "for (int i; i < 3; i++) {}",
                "for (int i=int(0); i < 3; i++) {}",
            ),
            ("highp float x;", "highp float x=float(0);"),
            (
                "void f(out vec4 O, vec2 I) { }",
                "void f(out vec4 O, vec2 I) {O=vec4(0); }",
            ),
        ] {
            assert_eq!(zero_initialize(source), expected);
        }
    }

    #[test]
    fn leaves_everything_else_alone() {
        for source in [
            "float f(float a, vec2 b) { return a; }",
            "void f(out vec4 a); void g() { }",
            "void f(inout vec4 a) { }",
            "struct S { float a; vec3 b; };",
            "const float x = 1.; float a[3];",
            "precision highp float;",
            "#define D float a; \\\n float b;\n// float c;\n/* float d; */",
        ] {
            assert_eq!(zero_initialize(source), source);
        }
    }
}
