#![forbid(unsafe_code)]

//! Single-pass iterative UTF-8 lexer for `scalk` S-expressions, bare prefix math,
//! PEMDAS algebraic grouping, complex/rational/radix literals, and Unicode math/unit symbols.

use crate::engine::limits::{MAX_COMMENT_DEPTH, MAX_INPUT_BYTES, MAX_TOKENS};
use crate::engine::span::{Diagnostic, EvalResult, Span};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TokKind {
    LParen,
    RParen,
    LBracket,
    RBracket,
    VecStart,      // #(
    Quote,         // '
    Quasiquote,    // `
    Unquote,       // ,
    UnquoteSplice, // ,@
    Dot,           // . (dotted parameter lists)
    Bool(bool),    // #t, #f
    Num(String),   // integer, rational, float, radix, complex, #e/#i prefixed
    Str(String),
    Sym(String),
    Comment,        // ; ... / # ... / // ... (emitted when `include_comments` is true)
    CommentHeading, // ;; ... / ## ... / /// ... section heading comments
    ResultComment,  // ; => ... or ;    ... continuation
    ErrorComment,   // ; !! ...
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Token {
    pub kind: TokKind,
    pub span: Span,
}

/// Tokenize `src` iteratively with zero recursion.
/// If `include_comments` is true, comment tokens are emitted (used by the GTK4 syntax highlighter).
pub fn tokenize(src: &str, include_comments: bool) -> EvalResult<Vec<Token>> {
    if src.len() > MAX_INPUT_BYTES {
        return Err(Diagnostic::overflow(
            Span::new(0, src.len().min(32), 1, 1),
            format!("Input exceeds maximum size of {MAX_INPUT_BYTES} bytes"),
        ));
    }

    let bytes = src.as_bytes();
    let mut i: usize = 0;
    let mut line: u32 = 1;
    let mut col: u32 = 1;
    let mut tokens = Vec::with_capacity((src.len() / 4).min(4096));
    let mut prev_was_result_comment = false;

    while i < bytes.len() {
        if tokens.len() >= MAX_TOKENS {
            return Err(Diagnostic::overflow(
                Span::new(i, 1, line, col),
                format!("Input exceeds maximum token count of {MAX_TOKENS}"),
            ));
        }

        let b = bytes[i];

        // Whitespace
        if b == b' ' || b == b'\t' || b == b'\r' || b == b'\n' {
            if b == b'\n' {
                line = line.saturating_add(1);
                col = 1;
            } else {
                col = col.saturating_add(1);
            }
            i += 1;
            continue;
        }

        // Line comment `; ...`
        if b == b';' {
            let start = i;
            let start_col = col;
            while i < bytes.len() && bytes[i] != b'\n' {
                let ch_len = utf8_char_len(bytes[i]);
                i = (i + ch_len).min(bytes.len());
                col = col.saturating_add(1);
            }
            let text = &src[start..i];
            let kind = if text.starts_with("; =>") {
                prev_was_result_comment = true;
                TokKind::ResultComment
            } else if text.starts_with("; !!") {
                prev_was_result_comment = true;
                TokKind::ErrorComment
            } else if prev_was_result_comment && text.starts_with(";    ") {
                TokKind::ResultComment
            } else if text.starts_with(";;") {
                prev_was_result_comment = false;
                TokKind::CommentHeading
            } else {
                prev_was_result_comment = false;
                TokKind::Comment
            };
            if include_comments {
                tokens.push(Token {
                    kind,
                    span: Span::new(start, i - start, line, start_col),
                });
            }
            continue;
        }

        prev_was_result_comment = false;

        // Line comment `// ...` or section heading `/// ...`
        if b == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
            let start = i;
            let start_col = col;
            let is_heading = i + 2 < bytes.len() && bytes[i + 2] == b'/';
            while i < bytes.len() && bytes[i] != b'\n' {
                let ch_len = utf8_char_len(bytes[i]);
                i = (i + ch_len).min(bytes.len());
                col = col.saturating_add(1);
            }
            if include_comments {
                tokens.push(Token {
                    kind: if is_heading { TokKind::CommentHeading } else { TokKind::Comment },
                    span: Span::new(start, i - start, line, start_col),
                });
            }
            continue;
        }

        // Block comment `#| ... |#` (nestable, bounded)
        if b == b'#' && i + 1 < bytes.len() && bytes[i + 1] == b'|' {
            let start = i;
            let start_line = line;
            let start_col = col;
            i += 2;
            col = col.saturating_add(2);
            let mut depth: usize = 1;
            while i < bytes.len() && depth > 0 {
                if bytes[i] == b'#' && i + 1 < bytes.len() && bytes[i + 1] == b'|' {
                    depth += 1;
                    if depth > MAX_COMMENT_DEPTH {
                        return Err(Diagnostic::depth_limit(
                            Span::new(i, 2, line, col),
                            MAX_COMMENT_DEPTH,
                        ));
                    }
                    i += 2;
                    col = col.saturating_add(2);
                } else if bytes[i] == b'|' && i + 1 < bytes.len() && bytes[i + 1] == b'#' {
                    depth -= 1;
                    i += 2;
                    col = col.saturating_add(2);
                } else if bytes[i] == b'\n' {
                    line = line.saturating_add(1);
                    col = 1;
                    i += 1;
                } else {
                    let ch_len = utf8_char_len(bytes[i]);
                    i = (i + ch_len).min(bytes.len());
                    col = col.saturating_add(1);
                }
            }
            if depth > 0 {
                return Err(Diagnostic::syntax(
                    Span::new(start, 2, start_line, start_col),
                    format!("Unclosed block comment '#|' opened at line {start_line}, col {start_col}"),
                ));
            }
            if include_comments {
                tokens.push(Token {
                    kind: TokKind::Comment,
                    span: Span::new(start, i - start, start_line, start_col),
                });
            }
            continue;
        }

        // Single-char delimiters
        match b {
            b'(' => {
                tokens.push(Token { kind: TokKind::LParen, span: Span::new(i, 1, line, col) });
                i += 1;
                col += 1;
                continue;
            }
            b')' => {
                tokens.push(Token { kind: TokKind::RParen, span: Span::new(i, 1, line, col) });
                i += 1;
                col += 1;
                continue;
            }
            b'[' => {
                tokens.push(Token { kind: TokKind::LBracket, span: Span::new(i, 1, line, col) });
                i += 1;
                col += 1;
                continue;
            }
            b']' => {
                tokens.push(Token { kind: TokKind::RBracket, span: Span::new(i, 1, line, col) });
                i += 1;
                col += 1;
                continue;
            }
            b'\'' => {
                let adj_num = tokens
                    .last()
                    .is_some_and(|t| matches!(t.kind, TokKind::Num(_)) && t.span.end() == i);
                if adj_num {
                    tokens.push(Token {
                        kind: TokKind::Sym("'".to_string()),
                        span: Span::new(i, 1, line, col),
                    });
                } else {
                    tokens.push(Token { kind: TokKind::Quote, span: Span::new(i, 1, line, col) });
                }
                i += 1;
                col += 1;
                continue;
            }
            b'~' => {
                tokens.push(Token {
                    kind: TokKind::Sym("~".to_string()),
                    span: Span::new(i, 1, line, col),
                });
                i += 1;
                col += 1;
                continue;
            }
            b'`' => {
                tokens.push(Token { kind: TokKind::Quasiquote, span: Span::new(i, 1, line, col) });
                i += 1;
                col += 1;
                continue;
            }
            b',' => {
                if i + 1 < bytes.len() && bytes[i + 1] == b'@' {
                    tokens.push(Token {
                        kind: TokKind::UnquoteSplice,
                        span: Span::new(i, 2, line, col),
                    });
                    i += 2;
                    col += 2;
                } else {
                    tokens.push(Token { kind: TokKind::Unquote, span: Span::new(i, 1, line, col) });
                    i += 1;
                    col += 1;
                }
                continue;
            }
            b'"' => {
                let adj_num = tokens
                    .last()
                    .is_some_and(|t| matches!(t.kind, TokKind::Num(_)) && t.span.end() == i);
                if adj_num {
                    tokens.push(Token {
                        kind: TokKind::Sym("\"".to_string()),
                        span: Span::new(i, 1, line, col),
                    });
                    i += 1;
                    col += 1;
                } else {
                    let tok = lex_string(src, &mut i, &mut line, &mut col)?;
                    tokens.push(tok);
                }
                continue;
            }
            b'#' => {
                if i + 1 < bytes.len() && bytes[i + 1] == b'(' {
                    tokens.push(Token {
                        kind: TokKind::VecStart,
                        span: Span::new(i, 2, line, col),
                    });
                    i += 2;
                    col += 2;
                    continue;
                }
                // First-class `# ...` / `## ...` line comment (never conflicts with #t/#f/#x/#b/#o/#e/#i/#(/#|)
                let next_is_hash_comment = i + 1 >= bytes.len()
                    || matches!(bytes[i + 1], b' ' | b'\t' | b'\r' | b'\n' | b'#');
                if next_is_hash_comment {
                    let start = i;
                    let start_col = col;
                    let is_heading = i + 1 < bytes.len() && bytes[i + 1] == b'#';
                    while i < bytes.len() && bytes[i] != b'\n' {
                        let ch_len = utf8_char_len(bytes[i]);
                        i = (i + ch_len).min(bytes.len());
                        col = col.saturating_add(1);
                    }
                    if include_comments {
                        tokens.push(Token {
                            kind: if is_heading { TokKind::CommentHeading } else { TokKind::Comment },
                            span: Span::new(start, i - start, line, start_col),
                        });
                    }
                    continue;
                }
                let start = i;
                let start_col = col;
                advance_atom(src, &mut i, &mut col);
                let atom = &src[start..i];
                let span = Span::new(start, i - start, line, start_col);
                if atom == "#t" || atom == "#true" {
                    tokens.push(Token { kind: TokKind::Bool(true), span });
                } else if atom == "#f" || atom == "#false" {
                    tokens.push(Token { kind: TokKind::Bool(false), span });
                } else if atom.starts_with("#x")
                    || atom.starts_with("#X")
                    || atom.starts_with("#b")
                    || atom.starts_with("#B")
                    || atom.starts_with("#o")
                    || atom.starts_with("#O")
                    || atom.starts_with("#e")
                    || atom.starts_with("#E")
                    || atom.starts_with("#i")
                    || atom.starts_with("#I")
                {
                    tokens.push(Token { kind: TokKind::Num(atom.to_string()), span });
                } else {
                    return Err(Diagnostic::syntax(
                        span,
                        format!("Unknown '#' syntax '{atom}'"),
                    ));
                }
                continue;
            }
            _ => {}
        }

        // Unicode operator `±` (U+00B1) -> `+-` (GUM uncertainty)
        if b == 0xC2 && i + 1 < bytes.len() && bytes[i + 1] == 0xB1 {
            tokens.push(Token {
                kind: TokKind::Sym("+-".to_string()),
                span: Span::new(i, 2, line, col),
            });
            i += 2;
            col = col.saturating_add(1);
            continue;
        }

        // Unicode square root `√` (U+221A) -> `sqrt`
        if b == 0xE2 && i + 2 < bytes.len() && bytes[i + 1] == 0x88 && bytes[i + 2] == 0x9A {
            tokens.push(Token {
                kind: TokKind::Sym("sqrt".to_string()),
                span: Span::new(i, 3, line, col),
            });
            i += 3;
            col = col.saturating_add(1);
            continue;
        }

        // Unicode phasor angle operator `∠` (U+2220)
        if b == 0xE2 && i + 2 < bytes.len() && bytes[i + 1] == 0x88 && bytes[i + 2] == 0xA0 {
            tokens.push(Token {
                kind: TokKind::Sym("∠".to_string()),
                span: Span::new(i, 3, line, col),
            });
            i += 3;
            col = col.saturating_add(1);
            continue;
        }

        // Unicode right arrow `→` (U+2192) -> `->` (inline unit conversion)
        if b == 0xE2 && i + 2 < bytes.len() && bytes[i + 1] == 0x86 && bytes[i + 2] == 0x92 {
            tokens.push(Token {
                kind: TokKind::Sym("->".to_string()),
                span: Span::new(i, 3, line, col),
            });
            i += 3;
            col = col.saturating_add(1);
            continue;
        }

        // Unicode prime `′` (U+2032 -> `'`) and double prime `″` (U+2033 -> `"`) after numbers
        if b == 0xE2
            && i + 2 < bytes.len()
            && bytes[i + 1] == 0x80
            && (bytes[i + 2] == 0xB2 || bytes[i + 2] == 0xB3)
            && tokens
                .last()
                .is_some_and(|t| matches!(t.kind, TokKind::Num(_)) && t.span.end() == i)
        {
            let sym = if bytes[i + 2] == 0xB2 { "'" } else { "\"" };
            tokens.push(Token {
                kind: TokKind::Sym(sym.to_string()),
                span: Span::new(i, 3, line, col),
            });
            i += 3;
            col = col.saturating_add(1);
            continue;
        }

        // ISO calendar date literal `@YYYY-MM-DD` vs standalone phasor `@` operator
        if b == b'@' {
            if is_iso_date_at(bytes, i) {
                let start = i;
                let start_col = col;
                i += 11;
                col = col.saturating_add(11);
                tokens.push(Token {
                    kind: TokKind::Sym(src[start..i].to_string()),
                    span: Span::new(start, 11, line, start_col),
                });
                continue;
            }
            tokens.push(Token {
                kind: TokKind::Sym("@".to_string()),
                span: Span::new(i, 1, line, col),
            });
            i += 1;
            col = col.saturating_add(1);
            continue;
        }

        // Atom (number or symbol or dot)
        let start = i;
        let start_col = col;
        advance_atom(src, &mut i, &mut col);
        let raw_atom = &src[start..i];
        let atom = normalize_unicode_ops(raw_atom);
        let span = Span::new(start, i - start, line, start_col);

        if atom.as_ref() == "." {
            tokens.push(Token { kind: TokKind::Dot, span });
        } else if looks_like_number(atom.as_ref()) {
            tokens.push(Token { kind: TokKind::Num(atom.into_owned()), span });
        } else {
            tokens.push(Token { kind: TokKind::Sym(atom.into_owned()), span });
        }
    }

    Ok(tokens)
}

fn lex_string(src: &str, i: &mut usize, line: &mut u32, col: &mut u32) -> EvalResult<Token> {
    let bytes = src.as_bytes();
    let start = *i;
    let start_line = *line;
    let start_col = *col;
    *i += 1;
    *col += 1;
    let mut out = String::new();

    while *i < bytes.len() {
        let b = bytes[*i];
        if b == b'"' {
            *i += 1;
            *col += 1;
            return Ok(Token {
                kind: TokKind::Str(out),
                span: Span::new(start, *i - start, start_line, start_col),
            });
        }
        if b == b'\\' {
            *i += 1;
            *col += 1;
            if *i >= bytes.len() {
                break;
            }
            let esc = bytes[*i];
            match esc {
                b'n' => { out.push('\n'); *i += 1; *col += 1; }
                b't' => { out.push('\t'); *i += 1; *col += 1; }
                b'r' => { out.push('\r'); *i += 1; *col += 1; }
                b'\\' => { out.push('\\'); *i += 1; *col += 1; }
                b'"' => { out.push('"'); *i += 1; *col += 1; }
                b'u' => {
                    *i += 1;
                    *col += 1;
                    if *i < bytes.len() && bytes[*i] == b'{' {
                        *i += 1;
                        *col += 1;
                        let hex_start = *i;
                        while *i < bytes.len() && bytes[*i] != b'}' && (*i - hex_start) <= 8 {
                            *i += 1;
                            *col += 1;
                        }
                        if *i >= bytes.len() || bytes[*i] != b'}' {
                            return Err(Diagnostic::syntax(
                                Span::new(hex_start, 1, *line, *col),
                                "Invalid Unicode escape sequence in string",
                            ));
                        }
                        let hex = &src[hex_start..*i];
                        *i += 1;
                        *col += 1;
                        let cp = u32::from_str_radix(hex, 16).map_err(|_| {
                            Diagnostic::syntax(
                                Span::new(hex_start, hex.len(), *line, *col),
                                format!("Invalid hex Unicode code point '{hex}'"),
                            )
                        })?;
                        let ch = char::from_u32(cp).ok_or_else(|| {
                            Diagnostic::syntax(
                                Span::new(hex_start, hex.len(), *line, *col),
                                format!("Invalid Unicode scalar value U+{cp:04X}"),
                            )
                        })?;
                        out.push(ch);
                    } else {
                        out.push('u');
                    }
                }
                _ => {
                    let ch = src[*i..].chars().next().unwrap_or('?');
                    out.push(ch);
                    *i += ch.len_utf8();
                    *col += 1;
                }
            }
            continue;
        }
        if b == b'\n' {
            out.push('\n');
            *i += 1;
            *line = line.saturating_add(1);
            *col = 1;
            continue;
        }
        let ch = src[*i..].chars().next().unwrap_or(' ');
        out.push(ch);
        *i += ch.len_utf8();
        *col += 1;
    }

    Err(Diagnostic::syntax(
        Span::new(start, 1, start_line, start_col),
        format!("Unclosed string literal opened at line {start_line}, col {start_col}"),
    ))
}

fn advance_atom(src: &str, i: &mut usize, col: &mut u32) {
    let bytes = src.as_bytes();
    while *i < bytes.len() {
        let b = bytes[*i];
        if is_delimiter(b) {
            break;
        }
        if b == b'/' && *i + 1 < bytes.len() && bytes[*i + 1] == b'/' {
            break;
        }
        // Stop before standalone operators `~`, `@`, `±` (U+00B1), `√` (U+221A), `∠` (U+2220), `→` (U+2192), `′` (U+2032), `″` (U+2033)
        if b == b'@' || b == b'~' {
            break;
        }
        if b == 0xC2 && *i + 1 < bytes.len() && bytes[*i + 1] == 0xB1 {
            break;
        }
        if b == 0xE2 && *i + 2 < bytes.len() {
            let b1 = bytes[*i + 1];
            let b2 = bytes[*i + 2];
            if (b1 == 0x88 && (b2 == 0x9A || b2 == 0xA0))
                || (b1 == 0x86 && b2 == 0x92)
                || (b1 == 0x80 && (b2 == 0xB2 || b2 == 0xB3))
            {
                break;
            }
        }
        let ch_len = utf8_char_len(b);
        *i = (*i + ch_len).min(bytes.len());
        *col = col.saturating_add(1);
    }
}

/// Normalize Unicode arithmetic operators (`×` -> `*`, `÷` -> `/`, `−`/`–` -> `-`)
/// inside atom tokens with zero allocation on pure ASCII inputs.
fn normalize_unicode_ops(raw: &str) -> std::borrow::Cow<'_, str> {
    if raw.is_ascii() {
        return std::borrow::Cow::Borrowed(raw);
    }
    let mut needs = false;
    for ch in raw.chars() {
        if matches!(ch, '×' | '÷' | '−' | '–') {
            needs = true;
            break;
        }
    }
    if !needs {
        return std::borrow::Cow::Borrowed(raw);
    }
    let mut out = String::with_capacity(raw.len());
    for ch in raw.chars() {
        match ch {
            '×' => out.push('*'),
            '÷' => out.push('/'),
            '−' | '–' => out.push('-'),
            other => out.push(other),
        }
    }
    std::borrow::Cow::Owned(out)
}

/// Returns true when `bytes[pos..]` starts with an exact 11-byte ISO date literal `@YYYY-MM-DD`
/// followed by end-of-input or a delimiter/operator (never matching `@2026-05-01extra`).
fn is_iso_date_at(bytes: &[u8], pos: usize) -> bool {
    if pos + 11 > bytes.len() || bytes[pos] != b'@' {
        return false;
    }
    let d = &bytes[pos + 1..pos + 11];
    let ok_fmt = d[0].is_ascii_digit()
        && d[1].is_ascii_digit()
        && d[2].is_ascii_digit()
        && d[3].is_ascii_digit()
        && d[4] == b'-'
        && d[5].is_ascii_digit()
        && d[6].is_ascii_digit()
        && d[7] == b'-'
        && d[8].is_ascii_digit()
        && d[9].is_ascii_digit();
    if !ok_fmt {
        return false;
    }
    if pos + 11 == bytes.len() {
        return true;
    }
    let next = bytes[pos + 11];
    is_delimiter(next) || matches!(next, b'+' | b'-' | b'*' | b'/' | b'=' | b'<' | b'>' | b'!')
}

pub const fn is_delimiter(b: u8) -> bool {
    matches!(
        b,
        b' ' | b'\t' | b'\r' | b'\n' | b'(' | b')' | b'[' | b']' | b'"' | b';' | b'\'' | b'`' | b','
    )
}

const fn utf8_char_len(first_byte: u8) -> usize {
    if first_byte < 0x80 {
        1
    } else if (first_byte & 0xE0) == 0xC0 {
        2
    } else if (first_byte & 0xF0) == 0xE0 {
        3
    } else {
        4
    }
}

/// Determines whether an atom token should be parsed as a numeric literal
/// (integer, rational, float/sci, radix, or rectangular complex literal like `3i`, `-i`, `3+4i`).
pub fn looks_like_number(s: &str) -> bool {
    if s.is_empty() {
        return false;
    }
    if s == "+i" || s == "-i" {
        return true;
    }
    let b = s.as_bytes();
    // Prefix radix `0x`, `0b`, `0o`, or signed `-0x`, `+0x`
    let unsigned = if b[0] == b'+' || b[0] == b'-' {
        if b.len() < 2 {
            return false;
        }
        &s[1..]
    } else {
        s
    };
    let ub = unsigned.as_bytes();
    if ub.len() >= 2 && ub[0] == b'0' && matches!(ub[1], b'x' | b'X' | b'b' | b'B' | b'o' | b'O') {
        return true;
    }
    // Starts with ASCII digit or `.digit`
    if ub[0].is_ascii_digit() {
        return true;
    }
    if ub[0] == b'.' && ub.len() >= 2 && ub[1].is_ascii_digit() {
        return true;
    }
    false
}
