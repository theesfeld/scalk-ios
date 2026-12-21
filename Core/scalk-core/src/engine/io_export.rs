#![forbid(unsafe_code)]

//! RFC 8259 JSON, RFC 4180 CSV, Markdown notebook, and `.scalk` import/export engine.
//!
//! Strictly `#![forbid(unsafe_code)]`, zero external serialization crates, zero recursion
//! in JSON value traversal (iterative work-stack bounded by `MAX_JSON_DEPTH`, `MAX_JSON_NODES`,
//! and `MAX_JSON_BYTES`), zero PII leakage, and atomic sibling-temp file writes.

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::Path;
use std::process;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::engine::big::ops::Pow;

use crate::engine::dim::UnitTag;
use crate::engine::eval::{Engine, FormEvalOutcome};
use crate::engine::lexer::{TokKind, tokenize};
use crate::engine::limits::{
    MAX_CSV_COLS, MAX_CSV_ROWS, MAX_INPUT_BYTES, MAX_JSON_BYTES, MAX_JSON_DEPTH,
    MAX_JSON_EXACT_DEC_DP, MAX_JSON_NODES,
};
use crate::engine::span::{DiagKind, Diagnostic, EvalResult, Span};
use crate::engine::units::ScaleVal;
use crate::engine::value::{
    AngleMode, ComplexVal, FormatMode, FormatOpts, FormattedValue, MatrixVal, Val,
    parse_number_literal, quantity_display_magnitude, terminating_decimal_places,
};

pub const EXPORT_SCHEMA_VERSION: &str = "1.0.0";

// ---------------------------------------------------------------------------
// Pure-Rust RFC 6234 SHA-256 & RFC 3339 UTC Timestamp (Zero External Crates)
// ---------------------------------------------------------------------------

#[allow(clippy::unreadable_literal)]
const SHA256_K: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

/// Compute lowercase 64-hex RFC 6234 SHA-256 digest of `data`.
#[allow(clippy::unreadable_literal)]
pub fn sha256_hex(data: &[u8]) -> String {
    let mut h: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    let bit_len = (data.len() as u64).wrapping_mul(8);
    let mut msg = Vec::with_capacity(data.len() + 72);
    msg.extend_from_slice(data);
    msg.push(0x80);
    while (msg.len() % 64) != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bit_len.to_be_bytes());

    for chunk in msg.as_chunks::<64>().0 {
        let mut w = [0u32; 64];
        for i in 0..16 {
            w[i] = u32::from_be_bytes([
                chunk[4 * i],
                chunk[4 * i + 1],
                chunk[4 * i + 2],
                chunk[4 * i + 3],
            ]);
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16].wrapping_add(s0).wrapping_add(w[i - 7]).wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh] = h;
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let t1 = hh.wrapping_add(s1).wrapping_add(ch).wrapping_add(SHA256_K[i]).wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let t2 = s0.wrapping_add(maj);
            hh = g;
            g = f;
            f = e;
            e = d.wrapping_add(t1);
            d = c;
            c = b;
            b = a;
            a = t1.wrapping_add(t2);
        }
        let vals = [a, b, c, d, e, f, g, hh];
        for (dst, v) in h.iter_mut().zip(vals) {
            *dst = dst.wrapping_add(v);
        }
    }

    let mut out = String::with_capacity(64);
    for word in h {
        let _ = std::fmt::Write::write_fmt(&mut out, format_args!("{word:08x}"));
    }
    out
}

/// Pure-Rust RFC 3339 UTC timestamp (`YYYY-MM-DDTHH:MM:SS.ffffffZ`) using Hinnant civil-from-days.
/// Returns `None` if the system clock predates Unix epoch (never fabricates a fake date).
pub fn utc_now_rfc3339() -> Option<String> {
    let dur = SystemTime::now().duration_since(UNIX_EPOCH).ok()?;
    let secs = dur.as_secs();
    let micros = dur.subsec_micros();
    let days = (secs / 86_400) as i64;
    let rem = secs % 86_400;
    let hour = rem / 3600;
    let min = (rem % 3600) / 60;
    let sec = rem % 60;

    // Howard Hinnant civil_from_days algorithm (exact proleptic Gregorian)
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = if month <= 2 { y + 1 } else { y };

    Some(format!("{year:04}-{month:02}-{day:02}T{hour:02}:{min:02}:{sec:02}.{micros:06}Z"))
}

// ---------------------------------------------------------------------------
// Safe Path & Atomic File Write Helpers
// ---------------------------------------------------------------------------

pub fn validate_file_path(raw: &str, span: Span) -> EvalResult<&Path> {
    if raw.is_empty() || raw.contains('\0') {
        return Err(Diagnostic::domain(span, "File path must be a non-empty valid path"));
    }
    Ok(Path::new(raw))
}

/// Read a UTF-8 file enforcing `MAX_INPUT_BYTES` (never OOMs on huge binary files).
pub fn read_bounded_utf8(path: &Path, span: Span) -> EvalResult<String> {
    let meta = fs::metadata(path).map_err(|e| {
        Diagnostic::domain(span, format!("Cannot open '{}': {}", path.display(), friendly_io_err(&e)))
    })?;
    if meta.len() > MAX_INPUT_BYTES as u64 {
        return Err(Diagnostic::overflow(
            span,
            format!(
                "Cannot import '{}': exceeds {} KiB limit",
                path.file_name().and_then(|n| n.to_str()).unwrap_or("file"),
                MAX_INPUT_BYTES / 1024
            ),
        ));
    }
    let bytes = fs::read(path).map_err(|e| {
        Diagnostic::domain(span, format!("Cannot read '{}': {}", path.display(), friendly_io_err(&e)))
    })?;
    if bytes.len() > MAX_INPUT_BYTES {
        return Err(Diagnostic::overflow(
            span,
            format!("File exceeds {} KiB size limit", MAX_INPUT_BYTES / 1024),
        ));
    }
    String::from_utf8(bytes).map_err(|_| {
        Diagnostic::domain(
            span,
            format!(
                "Cannot import '{}': not valid UTF-8 text",
                path.file_name().and_then(|n| n.to_str()).unwrap_or("file")
            ),
        )
    })
}

/// Atomically write `content` to `dest` via unique sibling temp file + `sync_all` + `rename`.
pub fn atomic_write_export(dest: &Path, content: &str, span: Span) -> EvalResult<()> {
    let parent = dest
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    if !parent.exists() {
        fs::create_dir_all(parent).map_err(|e| {
            Diagnostic::domain(span, format!("Cannot create directory '{}': {}", parent.display(), friendly_io_err(&e)))
        })?;
    }
    let ts = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_nanos());
    let pid = process::id();
    let fname = dest.file_name().and_then(|n| n.to_str()).unwrap_or("scalk_export");
    let tmp = parent.join(format!(".{fname}.tmp.{pid}.{ts}"));

    let write_res = (|| -> std::io::Result<()> {
        let mut f = OpenOptions::new().write(true).create_new(true).open(&tmp)?;
        f.write_all(content.as_bytes())?;
        f.flush()?;
        f.sync_all()?;
        Ok(())
    })();

    if let Err(e) = write_res {
        let _ = fs::remove_file(&tmp);
        return Err(Diagnostic::domain(
            span,
            format!("Could not export '{}': {}", dest.display(), friendly_io_err(&e)),
        ));
    }
    if let Err(e) = fs::rename(&tmp, dest) {
        let _ = fs::remove_file(&tmp);
        return Err(Diagnostic::domain(
            span,
            format!("Could not finalize '{}': {}", dest.display(), friendly_io_err(&e)),
        ));
    }
    Ok(())
}

fn friendly_io_err(e: &std::io::Error) -> &'static str {
    match e.kind() {
        std::io::ErrorKind::NotFound => "file not found",
        std::io::ErrorKind::PermissionDenied => "permission denied",
        std::io::ErrorKind::IsADirectory => "path is a directory",
        std::io::ErrorKind::InvalidInput => "invalid path",
        _ => "I/O error",
    }
}

/// Sanitize a file path into a PII-free basename (`None` if missing or empty).
pub fn sanitize_source_basename(path: Option<&Path>) -> Option<String> {
    let name = path?.file_name()?.to_str()?;
    if name.is_empty() { None } else { Some(name.to_string()) }
}

// ---------------------------------------------------------------------------
// Zero-Recursion, Bounded RFC 8259 JSON Writer
// ---------------------------------------------------------------------------

struct JsonBuf {
    out: String,
    depth: usize,
    nodes: usize,
    span: Span,
}

impl JsonBuf {
    fn new(span: Span) -> Self {
        Self { out: String::with_capacity(2048), depth: 0, nodes: 0, span }
    }

    fn push_str(&mut self, s: &str) -> EvalResult<()> {
        if self.out.len().saturating_add(s.len()) > MAX_JSON_BYTES {
            return Err(Diagnostic::overflow(
                self.span,
                format!("JSON export exceeded maximum size of {} MiB", MAX_JSON_BYTES / (1024 * 1024)),
            ));
        }
        self.out.push_str(s);
        Ok(())
    }

    fn push_char(&mut self, c: char) -> EvalResult<()> {
        if self.out.len().saturating_add(c.len_utf8()) > MAX_JSON_BYTES {
            return Err(Diagnostic::overflow(self.span, "JSON export exceeded size limit"));
        }
        self.out.push(c);
        Ok(())
    }

    fn tick_node(&mut self) -> EvalResult<()> {
        self.nodes += 1;
        if self.nodes > MAX_JSON_NODES {
            return Err(Diagnostic::overflow(
                self.span,
                format!("JSON export exceeded maximum node limit of {MAX_JSON_NODES}"),
            ));
        }
        Ok(())
    }

    fn indent(&mut self) -> EvalResult<()> {
        for _ in 0..self.depth {
            self.push_str("  ")?;
        }
        Ok(())
    }

    fn open_obj(&mut self) -> EvalResult<()> {
        if self.depth >= MAX_JSON_DEPTH {
            return Err(Diagnostic::depth_limit(self.span, MAX_JSON_DEPTH));
        }
        self.tick_node()?;
        self.push_char('{')?;
        self.depth += 1;
        Ok(())
    }

    fn close_obj(&mut self, empty: bool) -> EvalResult<()> {
        self.depth = self.depth.saturating_sub(1);
        if !empty {
            self.push_char('\n')?;
            self.indent()?;
        }
        self.push_char('}')
    }

    fn open_arr(&mut self) -> EvalResult<()> {
        if self.depth >= MAX_JSON_DEPTH {
            return Err(Diagnostic::depth_limit(self.span, MAX_JSON_DEPTH));
        }
        self.tick_node()?;
        self.push_char('[')?;
        self.depth += 1;
        Ok(())
    }

    fn close_arr(&mut self, empty: bool) -> EvalResult<()> {
        self.depth = self.depth.saturating_sub(1);
        if !empty {
            self.push_char('\n')?;
            self.indent()?;
        }
        self.push_char(']')
    }

    fn key(&mut self, k: &str, first: bool) -> EvalResult<()> {
        if !first {
            self.push_char(',')?;
        }
        self.push_char('\n')?;
        self.indent()?;
        self.write_str(k)?;
        self.push_str(": ")
    }

    fn arr_sep(&mut self, first: bool) -> EvalResult<()> {
        if !first {
            self.push_char(',')?;
        }
        self.push_char('\n')?;
        self.indent()
    }

    fn write_null(&mut self) -> EvalResult<()> {
        self.tick_node()?;
        self.push_str("null")
    }

    fn write_bool(&mut self, b: bool) -> EvalResult<()> {
        self.tick_node()?;
        self.push_str(if b { "true" } else { "false" })
    }

    fn write_u64(&mut self, n: u64) -> EvalResult<()> {
        self.tick_node()?;
        self.push_str(&n.to_string())
    }

    fn write_i64(&mut self, n: i64) -> EvalResult<()> {
        self.tick_node()?;
        self.push_str(&n.to_string())
    }

    fn write_opt_f64(&mut self, v: Option<f64>) -> EvalResult<()> {
        match v {
            Some(f) if f.is_finite() => {
                self.tick_node()?;
                let norm = if f == 0.0 { 0.0 } else { f };
                let s = if norm != 0.0 && (norm.abs() < 1e-6 || norm.abs() >= 1e15) {
                    format!("{norm:e}")
                } else {
                    format!("{norm}")
                };
                self.push_str(&s)
            }
            _ => self.write_null(),
        }
    }

    fn write_str(&mut self, s: &str) -> EvalResult<()> {
        self.tick_node()?;
        self.push_char('"')?;
        for ch in s.chars() {
            match ch {
                '"' => self.push_str("\\\"")?,
                '\\' => self.push_str("\\\\")?,
                '\x08' => self.push_str("\\b")?,
                '\x0c' => self.push_str("\\f")?,
                '\n' => self.push_str("\\n")?,
                '\r' => self.push_str("\\r")?,
                '\t' => self.push_str("\\t")?,
                c if (c as u32) < 0x20 => {
                    self.push_str(&format!("\\u{:04x}", c as u32))?;
                }
                c => self.push_char(c)?,
            }
        }
        self.push_char('"')
    }

    fn write_opt_str(&mut self, s: Option<&str>) -> EvalResult<()> {
        match s {
            Some(v) => self.write_str(v),
            None => self.write_null(),
        }
    }
}

enum JsonTask {
    Val(Val),
    OpenArr,
    CloseObj { empty: bool },
    CloseArr { empty: bool },
    Key(&'static str, bool),
    ArrSep(bool),
    RawNull,
}

/// Strictly iterative (zero Rust call-stack recursion) RFC 8259 serializer for any `Val`.
fn write_val_iterative(jb: &mut JsonBuf, root: Val, prec: u32) -> EvalResult<()> {
    let mut stack: Vec<JsonTask> = vec![JsonTask::Val(root)];

    while let Some(task) = stack.pop() {
        match task {
            JsonTask::OpenArr => jb.open_arr()?,
            JsonTask::CloseObj { empty } => jb.close_obj(empty)?,
            JsonTask::CloseArr { empty } => jb.close_arr(empty)?,
            JsonTask::Key(k, first) => jb.key(k, first)?,
            JsonTask::ArrSep(first) => jb.arr_sep(first)?,
            JsonTask::RawNull => jb.write_null()?,
            JsonTask::Val(v) => match v {
                Val::Nil => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("nil")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("value", false)?;
                    jb.write_null()?;
                    jb.close_obj(false)?;
                }
                Val::Bool(b) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("bool")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("value", false)?;
                    jb.write_bool(b)?;
                    jb.close_obj(false)?;
                }
                Val::Int(n) => {
                    let f = n.to_f64();
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("integer")?;
                    jb.key("exact", false)?;
                    jb.write_bool(true)?;
                    jb.key("decimal", false)?;
                    jb.write_str(&n.to_string())?;
                    jb.key("bit_length", false)?;
                    jb.write_u64(u64::from(n.significant_bits()))?;
                    jb.key("exact_i64", false)?;
                    if let Some(i) = n.to_i64() {
                        jb.write_i64(i)?;
                    } else {
                        jb.write_null()?;
                    }
                    jb.key("approx_f64", false)?;
                    jb.write_opt_f64(f.is_finite().then_some(f))?;
                    jb.close_obj(false)?;
                }
                Val::Rat(r) => {
                    let f = r.to_f64();
                    let exact_dec = terminating_decimal_places(r.denom(), MAX_JSON_EXACT_DEC_DP)
                        .map(|dp| format_terminating_rat_exact(&r, dp));
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("rational")?;
                    jb.key("exact", false)?;
                    jb.write_bool(true)?;
                    jb.key("numer", false)?;
                    jb.write_str(&r.numer().to_string())?;
                    jb.key("denom", false)?;
                    jb.write_str(&r.denom().to_string())?;
                    jb.key("exact_decimal", false)?;
                    jb.write_opt_str(exact_dec.as_deref())?;
                    jb.key("approx_f64", false)?;
                    jb.write_opt_f64(f.is_finite().then_some(f))?;
                    jb.close_obj(false)?;
                }
                Val::Float(f) => {
                    let special = if f.is_nan() {
                        Some("nan")
                    } else if f.is_infinite() {
                        Some(if f.is_sign_negative() { "neg_inf" } else { "pos_inf" })
                    } else {
                        None
                    };
                    let dec = if special.is_none() {
                        Some(f.to_string_radix(10, None))
                    } else {
                        None
                    };
                    let approx = if special.is_none() {
                        let v = f.to_f64();
                        v.is_finite().then_some(v)
                    } else {
                        None
                    };
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("float")?;
                    jb.key("exact", false)?;
                    jb.write_bool(false)?;
                    jb.key("precision_bits", false)?;
                    jb.write_u64(u64::from(f.prec()))?;
                    jb.key("special", false)?;
                    jb.write_opt_str(special)?;
                    jb.key("decimal", false)?;
                    jb.write_opt_str(dec.as_deref())?;
                    jb.key("approx_f64", false)?;
                    jb.write_opt_f64(approx)?;
                    jb.close_obj(false)?;
                }
                Val::Complex(c) => {
                    let (is_exact, prec_bits, re_val, im_val) = match *c {
                        ComplexVal::Exact(re, im) => (
                            true,
                            None,
                            Val::rat_normalized(re),
                            Val::rat_normalized(im),
                        ),
                        ComplexVal::Float(z) => (
                            false,
                            Some(z.prec().0),
                            Val::Float(z.real().clone()),
                            Val::Float(z.imag().clone()),
                        ),
                    };
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("complex")?;
                    jb.key("exact", false)?;
                    jb.write_bool(is_exact)?;
                    jb.key("precision_bits", false)?;
                    if let Some(p) = prec_bits {
                        jb.write_u64(u64::from(p))?;
                    } else {
                        jb.write_null()?;
                    }
                    stack.push(JsonTask::CloseObj { empty: false });
                    stack.push(JsonTask::Val(im_val));
                    stack.push(JsonTask::Key("im", false));
                    stack.push(JsonTask::Val(re_val));
                    stack.push(JsonTask::Key("re", false));
                }
                Val::Unc(u) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("uncertainty")?;
                    jb.key("exact", false)?;
                    jb.write_bool(false)?;
                    jb.key("precision_bits", false)?;
                    jb.write_u64(u64::from(u.val.prec()))?;
                    jb.key("uncertainty_model", false)?;
                    jb.write_str("gum_1sigma")?;
                    stack.push(JsonTask::CloseObj { empty: false });
                    stack.push(JsonTask::Val(Val::Float(u.err)));
                    stack.push(JsonTask::Key("err", false));
                    stack.push(JsonTask::Val(Val::Float(u.val)));
                    stack.push(JsonTask::Key("val", false));
                }
                Val::Qty(q) => {
                    let is_exact = q.mag.is_exact();
                    let disp_mag = quantity_display_magnitude(&q, prec);
                    let canon_mag = *q.mag;
                    let si_ascii = q.dim.format_si_base(false);
                    let si_pretty = q.dim.format_si_base(true);
                    let u_ascii = if q.disp_ascii.is_empty() { si_ascii.clone() } else { q.disp_ascii.clone() };
                    let u_pretty = if q.disp_pretty.is_empty() { si_pretty.clone() } else { q.disp_pretty.clone() };
                    let scale_val = match q.disp_scale {
                        ScaleVal::Exact(r) => Val::rat_normalized(r),
                        ScaleVal::Inexact(f) => Val::Float(f),
                    };
                    let offset_task = match q.disp_offset {
                        Some(off) => JsonTask::Val(Val::rat_normalized(off)),
                        None => JsonTask::RawNull,
                    };

                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("quantity")?;
                    jb.key("exact", false)?;
                    jb.write_bool(is_exact)?;
                    jb.key("unit", false)?;
                    jb.open_obj()?;
                    jb.key("ascii", true)?;
                    jb.write_str(&u_ascii)?;
                    jb.key("pretty", false)?;
                    jb.write_str(&u_pretty)?;
                    jb.key("si_base_ascii", false)?;
                    jb.write_str(&si_ascii)?;
                    jb.key("si_base_pretty", false)?;
                    jb.write_str(&si_pretty)?;
                    jb.key("dimension_signature", false)?;
                    jb.write_str(&q.dim.format_signature())?;
                    jb.key("dim_exponents", false)?;
                    jb.open_obj()?;
                    let dim_keys = [
                        ("length_m", q.dim.e[0]),
                        ("mass_kg", q.dim.e[1]),
                        ("time_s", q.dim.e[2]),
                        ("current_a", q.dim.e[3]),
                        ("temp_k", q.dim.e[4]),
                        ("amount_mol", q.dim.e[5]),
                        ("luminous_cd", q.dim.e[6]),
                        ("info_bit", q.dim.e[7]),
                    ];
                    for (idx, (dk, dv)) in dim_keys.iter().enumerate() {
                        jb.key(dk, idx == 0)?;
                        jb.write_i64(i64::from(*dv))?;
                    }
                    jb.close_obj(false)?;
                    jb.key("tag", false)?;
                    jb.write_str(unit_tag_slug(q.tag))?;

                    // Stack executes LIFO: finish `unit` object, then `display_magnitude`, `canonical_magnitude`, then close outer qty object
                    stack.push(JsonTask::CloseObj { empty: false });
                    stack.push(JsonTask::Val(canon_mag));
                    stack.push(JsonTask::Key("canonical_magnitude", false));
                    stack.push(JsonTask::Val(disp_mag));
                    stack.push(JsonTask::Key("display_magnitude", false));
                    stack.push(JsonTask::CloseObj { empty: false });
                    stack.push(offset_task);
                    stack.push(JsonTask::Key("offset_to_canonical", false));
                    stack.push(JsonTask::Val(scale_val));
                    stack.push(JsonTask::Key("scale_to_canonical", false));
                }
                Val::Str(s) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("string")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("value", false)?;
                    jb.write_str(&s)?;
                    jb.close_obj(false)?;
                }
                Val::Date(days) => {
                    let iso = crate::engine::value::format_date_iso(days);
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("date")?;
                    jb.key("iso", false)?;
                    jb.write_str(&iso)?;
                    jb.key("days_since_epoch", false)?;
                    jb.write_i64(days)?;
                    jb.close_obj(false)?;
                }
                Val::Sym(s) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("symbol")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("name", false)?;
                    jb.write_str(&s)?;
                    jb.close_obj(false)?;
                }
                Val::Vec(items) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("vector")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("length", false)?;
                    jb.write_u64(items.len() as u64)?;
                    jb.key("items", false)?;
                    let empty = items.is_empty();
                    jb.open_arr()?;
                    stack.push(JsonTask::CloseObj { empty: false });
                    stack.push(JsonTask::CloseArr { empty });
                    for (idx, item) in items.into_iter().enumerate().rev() {
                        stack.push(JsonTask::Val(item));
                        stack.push(JsonTask::ArrSep(idx == 0));
                    }
                }
                Val::List(items) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("list")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("length", false)?;
                    jb.write_u64(items.len() as u64)?;
                    jb.key("items", false)?;
                    let empty = items.is_empty();
                    jb.open_arr()?;
                    stack.push(JsonTask::CloseObj { empty: false });
                    stack.push(JsonTask::CloseArr { empty });
                    for (idx, item) in items.into_iter().enumerate().rev() {
                        stack.push(JsonTask::Val(item));
                        stack.push(JsonTask::ArrSep(idx == 0));
                    }
                }
                Val::Table(t) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("table")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("headers", false)?;
                    jb.open_arr()?;
                    for (idx, h) in t.headers.iter().enumerate() {
                        if idx > 0 {
                            jb.push_char(',')?;
                        }
                        jb.write_str(h)?;
                    }
                    jb.close_arr(t.headers.is_empty())?;
                    jb.key("rows", false)?;
                    let empty_rows = t.rows.is_empty();
                    jb.open_arr()?;
                    stack.push(JsonTask::CloseObj { empty: false });
                    stack.push(JsonTask::CloseArr { empty: empty_rows });
                    for (r_idx, row) in t.rows.into_iter().enumerate().rev() {
                        let empty_cols = row.is_empty();
                        stack.push(JsonTask::CloseArr { empty: empty_cols });
                        for (c_idx, cell) in row.into_iter().enumerate().rev() {
                            stack.push(JsonTask::Val(cell));
                            stack.push(JsonTask::ArrSep(c_idx == 0));
                        }
                        stack.push(JsonTask::OpenArr);
                        stack.push(JsonTask::ArrSep(r_idx == 0));
                    }
                }
                Val::Matrix(m) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("matrix")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("rows", false)?;
                    jb.write_u64(m.rows as u64)?;
                    jb.key("cols", false)?;
                    jb.write_u64(m.cols as u64)?;
                    jb.key("data", false)?;
                    let empty_rows = m.rows == 0;
                    jb.open_arr()?;
                    stack.push(JsonTask::CloseObj { empty: false });
                    stack.push(JsonTask::CloseArr { empty: empty_rows });
                    // Push rows in reverse so row 0 prints first
                    let mut rows_vec: Vec<Vec<Val>> = Vec::with_capacity(m.rows);
                    let mut iter = m.data.into_iter();
                    for _ in 0..m.rows {
                        let mut row = Vec::with_capacity(m.cols);
                        for _ in 0..m.cols {
                            if let Some(cell) = iter.next() {
                                row.push(cell);
                            }
                        }
                        rows_vec.push(row);
                    }
                    for (r_idx, row) in rows_vec.into_iter().enumerate().rev() {
                        let empty_cols = row.is_empty();
                        stack.push(JsonTask::CloseArr { empty: empty_cols });
                        for (c_idx, cell) in row.into_iter().enumerate().rev() {
                            stack.push(JsonTask::Val(cell));
                            stack.push(JsonTask::ArrSep(c_idx == 0));
                        }
                        stack.push(JsonTask::OpenArr);
                        stack.push(JsonTask::ArrSep(r_idx == 0));
                    }
                }
                Val::Builtin(name) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("builtin")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("name", false)?;
                    jb.write_str(name)?;
                    jb.close_obj(false)?;
                }
                Val::Closure(c) => {
                    jb.open_obj()?;
                    jb.key("type", true)?;
                    jb.write_str("closure")?;
                    jb.key("exact", false)?;
                    jb.write_null()?;
                    jb.key("name", false)?;
                    jb.write_opt_str(c.name.as_deref())?;
                    jb.key("params", false)?;
                    let empty = c.params.is_empty();
                    jb.open_arr()?;
                    for (idx, p) in c.params.iter().enumerate() {
                        jb.arr_sep(idx == 0)?;
                        jb.write_str(p)?;
                    }
                    jb.close_arr(empty)?;
                    jb.key("rest_param", false)?;
                    jb.write_opt_str(c.rest_param.as_deref())?;
                    jb.key("doc", false)?;
                    jb.write_opt_str(c.doc.as_deref())?;
                    jb.close_obj(false)?;
                }
            },
        }
    }
    Ok(())
}

fn format_terminating_rat_exact(r: &crate::engine::big::Rational, dp: usize) -> String {
    use crate::engine::big::Integer;
    let neg = r.numer().is_negative();
    let num = r.numer().clone().abs();
    let den = r.denom().clone();
    let scale = Integer::from(10u32).pow(dp as u32);
    let scaled = (num * scale) / den;
    let mut digits = scaled.to_string();
    if dp == 0 {
        return if neg { format!("-{digits}") } else { digits };
    }
    if digits.len() <= dp {
        let pad = "0".repeat(dp + 1 - digits.len());
        digits = format!("{pad}{digits}");
    }
    let split = digits.len() - dp;
    let frac = digits[split..].trim_end_matches('0');
    let sign = if neg { "-" } else { "" };
    if frac.is_empty() {
        format!("{sign}{}", &digits[..split])
    } else {
        format!("{sign}{}.{frac}", &digits[..split])
    }
}

const fn unit_tag_slug(tag: UnitTag) -> &'static str {
    match tag {
        UnitTag::None | UnitTag::InlineMeterOrMin => "none",
        UnitTag::AngleDeg => "angle_deg",
        UnitTag::AngleRad => "angle_rad",
        UnitTag::SolidAngle => "solid_angle",
        UnitTag::TempAbs => "temp_abs",
        UnitTag::TempDelta => "temp_delta",
        UnitTag::PowerDbm => "power_dbm",
        UnitTag::FuelConsumption => "fuel_consumption",
    }
}

const fn diag_kind_slug(kind: DiagKind) -> &'static str {
    match kind {
        DiagKind::Syntax => "syntax",
        DiagKind::Unbound => "unbound",
        DiagKind::Arity => "arity",
        DiagKind::Type => "type",
        DiagKind::Domain => "domain",
        DiagKind::DivZero => "div_zero",
        DiagKind::Dimension => "dimension",
        DiagKind::Shape => "shape",
        DiagKind::Singular => "singular",
        DiagKind::Overflow => "overflow",
        DiagKind::Convergence => "convergence",
        DiagKind::StepLimit => "step_limit",
        DiagKind::DepthLimit => "depth_limit",
        DiagKind::Internal => "internal",
    }
}

const fn angle_slug(mode: AngleMode) -> &'static str {
    match mode {
        AngleMode::Rad => "rad",
        AngleMode::Deg => "deg",
    }
}

const fn format_slug(mode: FormatMode) -> &'static str {
    match mode {
        FormatMode::Auto => "auto",
        FormatMode::Fixed => "fixed",
        FormatMode::Sci => "sci",
        FormatMode::Eng => "eng",
    }
}

fn write_generator_and_context(
    jb: &mut JsonBuf,
    export_kind: &str,
    source_name: Option<&str>,
    source_sha256: Option<&str>,
    engine: &Engine,
) -> EvalResult<()> {
    jb.key("schema_version", true)?;
    jb.write_str(EXPORT_SCHEMA_VERSION)?;
    jb.key("export_kind", false)?;
    jb.write_str(export_kind)?;
    jb.key("generator", false)?;
    jb.open_obj()?;
    jb.key("name", true)?;
    jb.write_str("scalk")?;
    jb.key("version", false)?;
    jb.write_str(env!("CARGO_PKG_VERSION"))?;
    jb.close_obj(false)?;
    jb.key("exported_at", false)?;
    let ts = utc_now_rfc3339();
    jb.write_opt_str(ts.as_deref())?;
    jb.key("source_name", false)?;
    jb.write_opt_str(source_name)?;
    jb.key("source_sha256", false)?;
    jb.write_opt_str(source_sha256)?;
    jb.key("math_context", false)?;
    jb.open_obj()?;
    jb.key("exact_mode", true)?;
    jb.write_bool(engine.exact_mode)?;
    jb.key("angle_mode", false)?;
    jb.write_str(angle_slug(engine.angle_mode))?;
    jb.key("mpfr_precision_bits", false)?;
    jb.write_u64(u64::from(engine.prec))?;
    jb.key("display_digits", false)?;
    jb.write_u64(engine.display_digits as u64)?;
    jb.key("display_format", false)?;
    jb.write_str(format_slug(engine.format_mode))?;
    jb.key("pretty_units", false)?;
    jb.write_bool(engine.pretty_units)?;
    jb.close_obj(false)
}

fn write_formatted_obj(jb: &mut JsonBuf, fmt: &FormattedValue) -> EvalResult<()> {
    jb.open_obj()?;
    jb.key("primary", true)?;
    jb.write_str(&fmt.primary)?;
    jb.key("copy_ascii", false)?;
    jb.write_str(&fmt.copy_ascii)?;
    jb.key("copy_scalar", false)?;
    jb.write_str(&fmt.copy_scalar)?;
    jb.key("secondary", false)?;
    jb.write_opt_str(fmt.secondary.as_deref())?;
    jb.key("secondary_is_exact", false)?;
    jb.write_bool(fmt.secondary_is_exact)?;
    jb.key("tertiary", false)?;
    jb.write_opt_str(fmt.tertiary.as_deref())?;
    jb.close_obj(false)
}

fn write_span_obj(jb: &mut JsonBuf, sp: Span) -> EvalResult<()> {
    if sp.line == 0 && sp.len == 0 {
        return jb.write_null();
    }
    jb.open_obj()?;
    jb.key("offset", true)?;
    jb.write_u64(sp.off as u64)?;
    jb.key("length", false)?;
    jb.write_u64(sp.len as u64)?;
    jb.key("line", false)?;
    jb.write_u64(u64::from(sp.line))?;
    jb.key("col", false)?;
    jb.write_u64(u64::from(sp.col))?;
    jb.close_obj(false)
}

fn write_diagnostic_obj(jb: &mut JsonBuf, diag: &Diagnostic) -> EvalResult<()> {
    jb.open_obj()?;
    jb.key("kind", true)?;
    jb.write_str(diag_kind_slug(diag.kind))?;
    jb.key("message", false)?;
    jb.write_str(&diag.message)?;
    jb.key("primary_span", false)?;
    write_span_obj(jb, diag.primary)?;
    jb.key("secondary_span", false)?;
    match diag.secondary {
        Some(sp) => write_span_obj(jb, sp)?,
        None => jb.write_null()?,
    }
    jb.key("trace", false)?;
    let empty = diag.trace.is_empty();
    jb.open_arr()?;
    for (idx, frame) in diag.trace.iter().enumerate() {
        jb.arr_sep(idx == 0)?;
        jb.write_str(frame)?;
    }
    jb.close_arr(empty)?;
    jb.close_obj(false)
}

/// Export a single `Val` as a canonical RFC 8259 JSON document (`(export-json "path" val)`).
pub fn export_value_json(val: &Val, engine: &Engine, span: Span) -> EvalResult<String> {
    let mut jb = JsonBuf::new(span);
    let fmt = val.format_full(engine.format_opts());
    jb.open_obj()?;
    write_generator_and_context(&mut jb, "value", None, None, engine)?;
    jb.key("formatted", false)?;
    write_formatted_obj(&mut jb, &fmt)?;
    jb.key("value", false)?;
    write_val_iterative(&mut jb, val.clone(), engine.prec)?;
    jb.close_obj(false)?;
    jb.push_char('\n')?;
    Ok(jb.out)
}

/// Export an entire scratchpad session as a canonical RFC 8259 JSON document.
pub fn export_session_json(
    buffer_text: &str,
    source_path: Option<&Path>,
    outcomes: &[FormEvalOutcome],
    engine: &Engine,
    span: Span,
) -> EvalResult<String> {
    let mut jb = JsonBuf::new(span);
    let source_name = sanitize_source_basename(source_path);
    let source_sha = sha256_hex(buffer_text.as_bytes());
    let opts = engine.format_opts();

    let comments: Vec<(Span, String)> = tokenize(buffer_text, true)
        .unwrap_or_default()
        .into_iter()
        .filter(|t| matches!(t.kind, TokKind::Comment | TokKind::CommentHeading))
        .map(|t| {
            let end = t.span.end().min(buffer_text.len());
            let start = t.span.off.min(end);
            (t.span, buffer_text[start..end].to_string())
        })
        .collect();

    let bindings = engine.user_bindings();
    let ok_count = outcomes.iter().filter(|o| o.result.is_ok()).count();
    let error_count = outcomes.len().saturating_sub(ok_count);

    jb.open_obj()?;
    write_generator_and_context(&mut jb, "session", source_name.as_deref(), Some(&source_sha), engine)?;

    jb.key("summary", false)?;
    jb.open_obj()?;
    jb.key("entry_count", true)?;
    jb.write_u64(outcomes.len() as u64)?;
    jb.key("ok_count", false)?;
    jb.write_u64(ok_count as u64)?;
    jb.key("error_count", false)?;
    jb.write_u64(error_count as u64)?;
    jb.key("has_errors", false)?;
    jb.write_bool(error_count > 0)?;
    jb.key("comment_count", false)?;
    jb.write_u64(comments.len() as u64)?;
    jb.key("binding_count", false)?;
    jb.write_u64(bindings.len() as u64)?;
    jb.close_obj(false)?;

    jb.key("buffer_text", false)?;
    jb.write_str(buffer_text)?;

    jb.key("comments", false)?;
    let empty_c = comments.is_empty();
    jb.open_arr()?;
    for (idx, (sp, txt)) in comments.iter().enumerate() {
        jb.arr_sep(idx == 0)?;
        jb.open_obj()?;
        jb.key("line", true)?;
        jb.write_u64(u64::from(sp.line))?;
        jb.key("col", false)?;
        jb.write_u64(u64::from(sp.col))?;
        jb.key("offset", false)?;
        jb.write_u64(sp.off as u64)?;
        jb.key("length", false)?;
        jb.write_u64(sp.len as u64)?;
        jb.key("text", false)?;
        jb.write_str(txt)?;
        jb.close_obj(false)?;
    }
    jb.close_arr(empty_c)?;

    jb.key("entries", false)?;
    let empty_e = outcomes.is_empty();
    jb.open_arr()?;
    let mut hist_idx = 0usize;
    for (idx, oc) in outcomes.iter().enumerate() {
        jb.arr_sep(idx == 0)?;
        let end = oc.span.end().min(buffer_text.len());
        let start = oc.span.off.min(end);
        let src_slice = &buffer_text[start..end];
        jb.open_obj()?;
        jb.key("index", true)?;
        jb.write_u64((idx + 1) as u64)?;
        match &oc.result {
            Ok(val) => {
                hist_idx += 1;
                let fmt = val.format_full(opts);
                jb.key("history_ref", false)?;
                jb.write_str(&format!("${hist_idx}"))?;
                jb.key("status", false)?;
                jb.write_str("ok")?;
                jb.key("span", false)?;
                write_span_obj(&mut jb, oc.span)?;
                jb.key("source", false)?;
                jb.write_str(src_slice)?;
                jb.key("formatted", false)?;
                write_formatted_obj(&mut jb, &fmt)?;
                jb.key("value", false)?;
                write_val_iterative(&mut jb, val.clone(), engine.prec)?;
                jb.key("diagnostic", false)?;
                jb.write_null()?;
            }
            Err(diag) => {
                jb.key("history_ref", false)?;
                jb.write_null()?;
                jb.key("status", false)?;
                jb.write_str("error")?;
                jb.key("span", false)?;
                write_span_obj(&mut jb, oc.span)?;
                jb.key("source", false)?;
                jb.write_str(src_slice)?;
                jb.key("formatted", false)?;
                jb.write_null()?;
                jb.key("value", false)?;
                jb.write_null()?;
                jb.key("diagnostic", false)?;
                write_diagnostic_obj(&mut jb, diag)?;
            }
        }
        jb.close_obj(false)?;
    }
    jb.close_arr(empty_e)?;

    jb.key("bindings", false)?;
    let empty_b = bindings.is_empty();
    jb.open_arr()?;
    for (idx, (name, val)) in bindings.into_iter().enumerate() {
        jb.arr_sep(idx == 0)?;
        jb.open_obj()?;
        jb.key("name", true)?;
        jb.write_str(&name)?;
        jb.key("value", false)?;
        write_val_iterative(&mut jb, val, engine.prec)?;
        jb.close_obj(false)?;
    }
    jb.close_arr(empty_b)?;

    jb.key("ans", false)?;
    match &engine.ans {
        Some(v) => write_val_iterative(&mut jb, v.clone(), engine.prec)?,
        None => jb.write_null()?,
    }

    jb.close_obj(false)?;
    jb.push_char('\n')?;
    Ok(jb.out)
}

// ---------------------------------------------------------------------------
// RFC 4180 CSV Import & Export
// ---------------------------------------------------------------------------

/// Escape a single CSV cell per RFC 4180 §2.
pub fn csv_escape_field(field: &str, delim: char) -> String {
    if field.contains(delim) || field.contains('"') || field.contains('\n') || field.contains('\r') {
        let mut out = String::with_capacity(field.len() + 2);
        out.push('"');
        for ch in field.chars() {
            if ch == '"' {
                out.push('"');
            }
            out.push(ch);
        }
        out.push('"');
        out
    } else {
        field.to_string()
    }
}

/// Parse RFC 4180 CSV/TSV text into a `Val::Matrix` (when all cells are rectangular numbers)
/// or a `Val::Vec` of row `Val::Vec`s (when mixed/string cells or ragged rows).
pub fn parse_csv_to_val(src: &str, delim: char, prec: u32, span: Span) -> EvalResult<Val> {
    let mut rows: Vec<Vec<String>> = Vec::new();
    let mut cur_row: Vec<String> = Vec::new();
    let mut cur_cell = String::new();
    let mut chars = src.chars().peekable();
    let mut in_quotes = false;
    let mut cell_started = false;

    while let Some(ch) = chars.next() {
        if in_quotes {
            if ch == '"' {
                if chars.peek() == Some(&'"') {
                    let _ = chars.next();
                    cur_cell.push('"');
                } else {
                    in_quotes = false;
                }
            } else {
                cur_cell.push(ch);
            }
        } else if !cell_started && ch == '"' {
            in_quotes = true;
            cell_started = true;
        } else if ch == delim {
            if cur_row.len() >= MAX_CSV_COLS {
                return Err(Diagnostic::overflow(span, format!("CSV exceeds {MAX_CSV_COLS} columns")));
            }
            cur_row.push(std::mem::take(&mut cur_cell));
            cell_started = false;
        } else if ch == '\r' {
            if chars.peek() == Some(&'\n') {
                let _ = chars.next();
            }
            cur_row.push(std::mem::take(&mut cur_cell));
            if rows.len() >= MAX_CSV_ROWS {
                return Err(Diagnostic::overflow(span, format!("CSV exceeds {MAX_CSV_ROWS} rows")));
            }
            rows.push(std::mem::take(&mut cur_row));
            cell_started = false;
        } else if ch == '\n' {
            cur_row.push(std::mem::take(&mut cur_cell));
            if rows.len() >= MAX_CSV_ROWS {
                return Err(Diagnostic::overflow(span, format!("CSV exceeds {MAX_CSV_ROWS} rows")));
            }
            rows.push(std::mem::take(&mut cur_row));
            cell_started = false;
        } else {
            cur_cell.push(ch);
            cell_started = true;
        }
    }
    if in_quotes {
        return Err(Diagnostic::syntax(span, "Unclosed quoted field in CSV"));
    }
    if cell_started || !cur_row.is_empty() {
        cur_row.push(cur_cell);
        if rows.len() >= MAX_CSV_ROWS {
            return Err(Diagnostic::overflow(span, format!("CSV exceeds {MAX_CSV_ROWS} rows")));
        }
        rows.push(cur_row);
    }

    // Drop trailing completely empty line if present
    while rows.last().is_some_and(|r| r.len() == 1 && r[0].is_empty()) {
        rows.pop();
    }

    let mut val_rows: Vec<Vec<Val>> = Vec::with_capacity(rows.len());
    let mut all_numeric = !rows.is_empty();
    let expected_cols = rows.first().map_or(0, Vec::len);
    let mut rectangular = expected_cols > 0;

    for row in rows {
        if row.len() != expected_cols {
            rectangular = false;
        }
        let mut vrow = Vec::with_capacity(row.len());
        for cell in row {
            let t = cell.trim();
            if !t.is_empty()
                && crate::engine::lexer::looks_like_number(t)
                && let Ok(num) = parse_number_literal(t, prec, span)
            {
                vrow.push(num);
                continue;
            }
            all_numeric = false;
            vrow.push(Val::Str(cell));
        }
        val_rows.push(vrow);
    }

    if all_numeric && rectangular && val_rows.len() <= crate::engine::limits::MAX_MATRIX_DIM && expected_cols <= crate::engine::limits::MAX_MATRIX_DIM {
        let mut flat = Vec::with_capacity(val_rows.len() * expected_cols);
        for r in val_rows {
            flat.extend(r);
        }
        Ok(Val::Matrix(MatrixVal { rows: flat.len() / expected_cols, cols: expected_cols, data: flat }))
    } else {
        Ok(Val::Vec(val_rows.into_iter().map(Val::Vec).collect()))
    }
}

/// Format a `scalk` `Val` (Matrix, Vec of Vecs, Vec, List, or scalar) as strict RFC 4180 CSV.
pub fn format_val_csv(val: &Val, opts: FormatOpts) -> String {
    let mut out = String::new();
    match val {
        Val::Table(t) => {
            let cell_opts = match t.fixed_decimals {
                Some(dp) => FormatOpts {
                    mode: crate::engine::value::FormatMode::Fixed,
                    display_digits: dp,
                    ..opts
                },
                None => opts,
            };
            for (c, h) in t.headers.iter().enumerate() {
                if c > 0 {
                    out.push(',');
                }
                out.push_str(&csv_escape_field(h, ','));
            }
            out.push('\n');
            for row in &t.rows {
                for (c, cell) in row.iter().enumerate() {
                    if c > 0 {
                        out.push(',');
                    }
                    let s = cell.format_full(cell_opts).copy_ascii;
                    out.push_str(&csv_escape_field(&s, ','));
                }
                out.push('\n');
            }
        }
        Val::Matrix(m) => {
            for r in 0..m.rows {
                for c in 0..m.cols {
                    if c > 0 {
                        out.push(',');
                    }
                    let cell = m.data[r * m.cols + c].format_full(opts).copy_ascii;
                    out.push_str(&csv_escape_field(&cell, ','));
                }
                out.push('\n');
            }
        }
        Val::Vec(items) | Val::List(items) => {
            let is_2d = items.iter().all(|v| matches!(v, Val::Vec(_) | Val::List(_)));
            if is_2d && !items.is_empty() {
                for row in items {
                    let cells = match row {
                        Val::Vec(v) | Val::List(v) => v.as_slice(),
                        _ => &[],
                    };
                    for (c, cell) in cells.iter().enumerate() {
                        if c > 0 {
                            out.push(',');
                        }
                        let s = match cell {
                            Val::Str(txt) => txt.clone(),
                            other => other.format_full(opts).copy_ascii,
                        };
                        out.push_str(&csv_escape_field(&s, ','));
                    }
                    out.push('\n');
                }
            } else {
                for item in items {
                    let s = match item {
                        Val::Str(txt) => txt.clone(),
                        other => other.format_full(opts).copy_ascii,
                    };
                    out.push_str(&csv_escape_field(&s, ','));
                    out.push('\n');
                }
            }
        }
        other => {
            let s = match other {
                Val::Str(txt) => txt.clone(),
                v => v.format_full(opts).copy_ascii,
            };
            out.push_str(&csv_escape_field(&s, ','));
            out.push('\n');
        }
    }
    out
}

/// Export an evaluated scratchpad session as an RFC 4180 CSV worksheet table.
pub fn export_session_csv(buffer_text: &str, outcomes: &[FormEvalOutcome], engine: &Engine) -> String {
    let opts = engine.format_opts();
    let mut out = String::from(
        "index,line,col,status,type,exact,expression,result_ascii,result_pretty,unit_ascii,dim_signature,error_kind,error_message\n",
    );
    for (idx, oc) in outcomes.iter().enumerate() {
        let end = oc.span.end().min(buffer_text.len());
        let start = oc.span.off.min(end);
        let expr_src = buffer_text[start..end].trim();
        let line = oc.span.line.to_string();
        let col = oc.span.col.to_string();
        let row: [String; 13] = match &oc.result {
            Ok(val) => {
                let fmt = val.format_full(opts);
                let exact_str = if val.is_number() || matches!(val, Val::Qty(_)) {
                    if val.is_exact() { "true".to_string() } else { "false".to_string() }
                } else {
                    String::new()
                };
                let (u_ascii, dim_sig) = if let Val::Qty(q) = val {
                    let ua = if q.disp_ascii.is_empty() {
                        q.dim.format_si_base(false)
                    } else {
                        q.disp_ascii.clone()
                    };
                    (ua, q.dim.format_signature())
                } else {
                    (String::new(), String::new())
                };
                [
                    (idx + 1).to_string(),
                    line,
                    col,
                    "ok".to_string(),
                    val.type_name().to_string(),
                    exact_str,
                    expr_src.to_string(),
                    fmt.copy_ascii,
                    fmt.primary,
                    u_ascii,
                    dim_sig,
                    String::new(),
                    String::new(),
                ]
            }
            Err(diag) => [
                (idx + 1).to_string(),
                line,
                col,
                "error".to_string(),
                String::new(),
                String::new(),
                expr_src.to_string(),
                String::new(),
                String::new(),
                String::new(),
                String::new(),
                diag_kind_slug(diag.kind).to_string(),
                diag.message.clone(),
            ],
        };
        for (i, cell) in row.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            out.push_str(&csv_escape_field(cell, ','));
        }
        out.push('\n');
    }
    out
}

// ---------------------------------------------------------------------------
// Publication-Grade Markdown Notebook & `.scalk` Script Export
// ---------------------------------------------------------------------------

fn md_escape_cell(s: &str) -> String {
    s.replace('|', "\\|").replace('\n', " ")
}

struct MdRow {
    idx: usize,
    line: u32,
    expr: String,
    res: String,
    sec: Option<String>,
    badge: &'static str,
}

/// Export an evaluated scratchpad as a clean GitHub-Flavored Markdown math notebook
/// with YAML provenance frontmatter, right-aligned GFM results table, and reproducible Lisp transcript.
pub fn export_session_markdown(
    buffer_text: &str,
    source_path: Option<&Path>,
    outcomes: &[FormEvalOutcome],
    engine: &Engine,
) -> String {
    use std::fmt::Write as _;
    let opts = engine.format_opts();
    let ts = utc_now_rfc3339();
    let src_name = sanitize_source_basename(source_path);
    let ok_count = outcomes.iter().filter(|o| o.result.is_ok()).count();
    let err_count = outcomes.len().saturating_sub(ok_count);

    let mut out = String::with_capacity(buffer_text.len() + 1024);
    out.push_str("---\n");
    let _ = writeln!(out, "generator: scalk {}", env!("CARGO_PKG_VERSION"));
    let _ = writeln!(out, "schema_version: \"{EXPORT_SCHEMA_VERSION}\"");
    if let Some(ref t) = ts {
        let _ = writeln!(out, "exported_at: {t}");
    }
    if let Some(ref name) = src_name {
        let _ = writeln!(out, "source_name: {name}");
    }
    let _ = writeln!(out, "math_mode: {}", if engine.exact_mode { "exact" } else { "float" });
    let _ = writeln!(out, "angle_mode: {}", angle_slug(engine.angle_mode));
    let _ = writeln!(out, "mpfr_precision_bits: {}", engine.prec);
    let _ = writeln!(out, "display_digits: {}", engine.display_digits);
    let _ = writeln!(out, "display_format: {}", format_slug(engine.format_mode));
    let _ = writeln!(out, "entries_total: {}", outcomes.len());
    let _ = writeln!(out, "entries_ok: {ok_count}");
    let _ = writeln!(out, "entries_error: {err_count}");
    out.push_str("---\n\n# scalk Math Notebook\n\n");
    let _ = writeln!(
        out,
        "> **scalk v{}** · Mode: {} · Angle: {} · Precision: {} digits ({}-bit MPFR){}\n",
        env!("CARGO_PKG_VERSION"),
        if engine.exact_mode { "Exact" } else { "Float" },
        if engine.angle_mode == AngleMode::Rad { "Rad" } else { "Deg" },
        engine.display_digits,
        engine.prec,
        ts.as_deref().map_or(String::new(), |t| format!(" · Exported `{t}`")),
    );

    if !outcomes.is_empty() {
        let formatted_rows: Vec<MdRow> = outcomes
            .iter()
            .enumerate()
            .map(|(i, oc)| {
                let end = oc.span.end().min(buffer_text.len());
                let start = oc.span.off.min(end);
                let expr = md_escape_cell(buffer_text[start..end].trim());
                match &oc.result {
                    Ok(val) => {
                        let fmt = val.format_full(opts);
                        let res = fmt.echo_summary.as_deref().unwrap_or(&fmt.primary);
                        let badge = if val.is_number() || matches!(val, Val::Qty(_)) {
                            if val.is_exact() { "exact" } else { "approx" }
                        } else {
                            val.type_name()
                        };
                        MdRow {
                            idx: i + 1,
                            line: oc.span.line,
                            expr,
                            res: md_escape_cell(res),
                            sec: fmt.secondary.map(|s| md_escape_cell(&s)),
                            badge,
                        }
                    }
                    Err(diag) => MdRow {
                        idx: i + 1,
                        line: oc.span.line,
                        expr,
                        res: format!("**Error** (`{}`): {}", diag_kind_slug(diag.kind), md_escape_cell(&diag.message)),
                        sec: None,
                        badge: "error",
                    },
                }
            })
            .collect();

        let has_secondary = formatted_rows.iter().any(|r| r.sec.is_some());
        out.push_str("## Results Summary\n\n");
        if has_secondary {
            out.push_str("| # | Line | Expression | Result | Approx / Alt | Kind |\n");
            out.push_str("|---:|---:|:---|---:|---:|:---:|\n");
            for r in formatted_rows {
                let sec_cell = r.sec.map_or_else(String::new, |s| format!("`{s}`"));
                let res_cell = if r.badge == "error" { r.res } else { format!("`{}`", r.res) };
                let _ = writeln!(
                    out,
                    "| {} | L{} | `{}` | {} | {} | {} |",
                    r.idx, r.line, r.expr, res_cell, sec_cell, r.badge
                );
            }
        } else {
            out.push_str("| # | Line | Expression | Result | Kind |\n");
            out.push_str("|---:|---:|:---|---:|:---:|\n");
            for r in formatted_rows {
                let res_cell = if r.badge == "error" { r.res } else { format!("`{}`", r.res) };
                let _ = writeln!(out, "| {} | L{} | `{}` | {} | {} |", r.idx, r.line, r.expr, res_cell, r.badge);
            }
        }
        out.push('\n');
    }

    out.push_str("## Reproducible Transcript\n\n```lisp\n");
    out.push_str(buffer_text);
    if !buffer_text.ends_with('\n') {
        out.push('\n');
    }
    out.push_str("```\n");
    out
}

/// Export scratchpad as a reproducible `.scalk` script with a lightweight provenance header comment.
pub fn export_session_script(buffer_text: &str, engine: &Engine) -> String {
    let ts = utc_now_rfc3339().unwrap_or_else(|| "unknown-time".to_string());
    let header = format!(
        ";; Exported by scalk v{} | {} | mode={} angle={} prec={}b\n",
        env!("CARGO_PKG_VERSION"),
        ts,
        if engine.exact_mode { "exact" } else { "float" },
        angle_slug(engine.angle_mode),
        engine.prec,
    );
    if buffer_text.starts_with(";; Exported by scalk ")
        && let Some(nl) = buffer_text.find('\n')
    {
        return format!("{header}{}", &buffer_text[nl + 1..]);
    }
    format!("{header}{buffer_text}{}", if buffer_text.ends_with('\n') { "" } else { "\n" })
}
