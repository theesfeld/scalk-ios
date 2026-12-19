//! Strictly isolated C FFI boundary for `scalk-core` (`ScalkCore.xcframework`).
//!
//! All math, parsing, evaluation, CAS, dimensional analysis, chemistry, and export
//! logic lives under `crate::engine` which enforces `#![forbid(unsafe_code)]`.
//! Every `unsafe` block in this file carries an explicit `// SAFETY:` invariant,
//! guards against null pointers, and prevents Rust panics from unwinding across C FFI.

use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;
use std::sync::OnceLock;

use serde::Serialize;

use crate::engine::builtins::{BUILTIN_DOCS, DocCat};
use crate::engine::chem::PERIODIC_TABLE;
use crate::engine::constants::CODATA_TABLE;
use crate::engine::dim::{DimVec, UnitTag};
use crate::engine::eval::Engine;
use crate::engine::io_export::{
    export_session_csv, export_session_json, export_session_markdown,
};
use crate::engine::lexer::{TokKind, tokenize};
use crate::engine::limits::{MAX_DISPLAY_DIGITS, MAX_SAMPLE_POINTS, MIN_DISPLAY_DIGITS};
use crate::engine::parser::toggle_comment_lines;
use crate::engine::span::{DiagKind, Diagnostic, Span};
use crate::engine::units::UNIT_TABLE;
use crate::engine::value::{AngleMode, FormatMode, Val};

/// Opaque engine handle exposed across the C ABI.
pub struct ScalkEngine {
    inner: Engine,
}

// ---------------------------------------------------------------------------
// JSON Response Models (matching locked Swift 6 contract)
// ---------------------------------------------------------------------------

#[derive(Clone, Serialize)]
struct EvalOkJson {
    ok: bool,
    primary: String,
    copy_ascii: String,
    copy_scalar: String,
    secondary: Option<String>,
    tertiary: Option<String>,
    secondary_is_exact: bool,
    #[serde(rename = "type")]
    type_name: &'static str,
    exact: bool,
}

#[derive(Serialize)]
struct EvalErrJson {
    ok: bool,
    error: String,
    kind: &'static str,
}

#[derive(Serialize)]
#[serde(untagged)]
enum EvalResultJson {
    Ok(EvalOkJson),
    Err(EvalErrJson),
}

#[derive(Serialize)]
struct BufferEntryJson {
    line: u32,
    source: String,
    is_comment: bool,
    result: Option<EvalResultJson>,
}

#[derive(Serialize)]
struct EvalBufferJson {
    ok: bool,
    entries: Vec<BufferEntryJson>,
    ans: Option<EvalOkJson>,
}

#[derive(Serialize)]
struct CatalogUnitJson {
    id: String,
    name: String,
    symbol: String,
    pretty: String,
    dimension: String,
    category: &'static str,
    signature: String,
    summary: String,
    snippet: String,
}

#[derive(Serialize)]
struct CatalogFnJson {
    id: String,
    name: String,
    signature: String,
    category: &'static str,
    summary: String,
    snippet: String,
}

#[derive(Serialize)]
struct CatalogConstJson {
    id: String,
    name: String,
    symbol: String,
    unit: String,
    uncertainty: String,
    category: &'static str,
    signature: String,
    summary: String,
    snippet: String,
}

#[derive(Serialize)]
struct CatalogElementJson {
    number: u8,
    symbol: String,
    name: String,
    mass: f64,
    category: String,
    group: u8,
    period: u8,
}

#[derive(Serialize)]
struct CatalogJson {
    units: Vec<CatalogUnitJson>,
    functions: Vec<CatalogFnJson>,
    constants: Vec<CatalogConstJson>,
    elements: Vec<CatalogElementJson>,
}

#[derive(Serialize)]
struct UserBindingJson {
    name: String,
    kind: &'static str,
    signature: String,
    preview: String,
}

#[derive(Serialize)]
struct FnPointJson {
    x: f64,
    y: f64,
}

#[derive(Serialize)]
struct FnExtremumJson {
    x: f64,
    y: f64,
    kind: &'static str,
}

#[derive(Serialize)]
struct FnAnalysisJson {
    ok: bool,
    roots: Vec<FnPointJson>,
    extrema: Vec<FnExtremumJson>,
    y_intercept: Option<f64>,
    integral: Option<f64>,
    deriv_samples: Vec<FnPointJson>,
}

#[derive(Serialize)]
struct ToggleCommentJson {
    text: String,
    cursor_byte: usize,
    commented: bool,
    replace_start: usize,
    replace_end: usize,
    replacement: String,
}

// ---------------------------------------------------------------------------
// Internal Helpers (Safe Rust)
// ---------------------------------------------------------------------------

fn val_type_slug(val: &Val) -> &'static str {
    match val {
        Val::Nil => "nil",
        Val::Bool(_) => "bool",
        Val::Int(_) => "int",
        Val::Rat(_) => "rat",
        Val::Float(_) => "float",
        Val::Complex(_) => "complex",
        Val::Unc(_) => "unc",
        Val::Qty(_) => "qty",
        Val::Date(_) => "date",
        Val::Sym(_) => "sym",
        Val::Str(_) => "str",
        Val::List(_) => "list",
        Val::Vec(_) => "vec",
        Val::Matrix(_) => "matrix",
        Val::Table(_) => "table",
        Val::Builtin(_) | Val::Closure(_) => "fn",
    }
}

fn diag_kind_slug(kind: DiagKind) -> &'static str {
    match kind {
        DiagKind::Syntax => "syntax",
        DiagKind::Arity => "arity",
        DiagKind::Type | DiagKind::Shape => "type",
        DiagKind::Dimension => "dimension",
        DiagKind::Domain | DiagKind::DivZero | DiagKind::Singular | DiagKind::Convergence => "domain",
        DiagKind::Overflow | DiagKind::StepLimit | DiagKind::DepthLimit => "overflow",
        DiagKind::Unbound | DiagKind::Internal => "eval",
    }
}

fn format_ok(engine: &Engine, val: &Val) -> EvalOkJson {
    let opts = engine.format_opts();
    let fmt = val.format_full(opts);
    EvalOkJson {
        ok: true,
        primary: fmt.primary,
        copy_ascii: fmt.copy_ascii,
        copy_scalar: fmt.copy_scalar,
        secondary: fmt.secondary,
        tertiary: fmt.tertiary,
        secondary_is_exact: fmt.secondary_is_exact,
        type_name: val_type_slug(val),
        exact: val.is_exact(),
    }
}

fn format_err(diag: &Diagnostic) -> EvalErrJson {
    EvalErrJson {
        ok: false,
        error: diag.message.clone(),
        kind: diag_kind_slug(diag.kind),
    }
}

fn unit_category(dim: DimVec, tag: UnitTag) -> &'static str {
    if matches!(tag, UnitTag::TempAbs | UnitTag::TempDelta) {
        return "Temperature";
    }
    if matches!(tag, UnitTag::AngleRad | UnitTag::AngleDeg) {
        return "Angle";
    }
    if tag == UnitTag::PowerDbm {
        return "Power";
    }
    if tag == UnitTag::FuelConsumption {
        return "Fuel Economy";
    }
    match dim.e {
        [1, 0, 0, 0, 0, 0, 0, 0, 0] => "Length",
        [2, 0, 0, 0, 0, 0, 0, 0, 0] => "Area",
        [-2, 0, 0, 0, 0, 0, 0, 0, 0] => "Fuel Economy",
        [3, 0, 0, 0, 0, 0, 0, 0, 0] => "Volume",
        [0, 1, 0, 0, 0, 0, 0, 0, 0] => "Mass",
        [0, 0, 1, 0, 0, 0, 0, 0, 0] => "Time",
        [1, 0, -1, 0, 0, 0, 0, 0, 0] => "Velocity",
        [1, 0, -2, 0, 0, 0, 0, 0, 0] => "Acceleration",
        [3, 0, -1, 0, 0, 0, 0, 0, 0] => "Flow",
        [1, 1, -2, 0, 0, 0, 0, 0, 0] => "Force",
        [-1, 1, -2, 0, 0, 0, 0, 0, 0] => "Pressure",
        [2, 1, -2, 0, 0, 0, 0, 0, 0] => "Energy",
        [2, 1, -3, 0, 0, 0, 0, 0, 0] => "Power",
        [0, 0, -1, 0, 0, 0, 0, 0, 0] => "Frequency",
        [0, 0, 0 | -1, 0, 0, 0, 0, 1, 0] => "Data",
        [0, 0, 0, 0, 0, 0, 0, 0, 1] => "Currency",
        [_, _, _, i, _, _, _, _, _] if i != 0 => "Electrical",
        _ => "Other",
    }
}

fn doc_cat_label(cat: DocCat) -> &'static str {
    match cat {
        DocCat::Keys => "Keys",
        DocCat::Math => "Math",
        DocCat::SymStats => "Sym",
        DocCat::Eng => "Eng",
        DocCat::Units => "Units",
        DocCat::ConstElem => "Sci",
    }
}

fn build_catalog_json(engine: &Engine) -> String {
    let units: Vec<CatalogUnitJson> = UNIT_TABLE
        .iter()
        .map(|u| CatalogUnitJson {
            id: u.sym.to_string(),
            name: u.name.to_string(),
            symbol: u.sym.to_string(),
            pretty: u.pretty.to_string(),
            dimension: u.dim.format_signature(),
            category: unit_category(u.dim, u.tag),
            signature: format!("(u 1 {})", u.sym),
            summary: format!("{} (ASCII: {})", u.name, u.sym),
            snippet: u.sym.to_string(),
        })
        .collect();

    let mut seen_fns = std::collections::HashSet::new();
    let mut functions = Vec::with_capacity(BUILTIN_DOCS.len() + 64);
    for d in BUILTIN_DOCS {
        if seen_fns.insert(d.name.to_string()) {
            functions.push(CatalogFnJson {
                id: d.name.to_string(),
                name: d.name.to_string(),
                signature: d.sig.to_string(),
                category: doc_cat_label(d.cat),
                summary: d.summary.to_string(),
                snippet: format!("{} ", d.name),
            });
        }
    }
    for (name, full_doc, cat) in engine.prelude_docs() {
        if seen_fns.insert(name.clone()) {
            let (sig, summary) = match full_doc.split_once(" — ") {
                Some((s, d)) => (s.to_string(), d.to_string()),
                None => (format!("({name} ...)"), full_doc),
            };
            functions.push(CatalogFnJson {
                id: name.clone(),
                name: name.clone(),
                signature: sig,
                category: doc_cat_label(cat),
                summary,
                snippet: format!("{name} "),
            });
        }
    }

    let constants: Vec<CatalogConstJson> = CODATA_TABLE
        .iter()
        .map(|c| {
            let sig = if c.unit_pretty.is_empty() {
                format!("{} ({})", c.sym, c.uncertainty)
            } else {
                format!("{} [{}] ({})", c.sym, c.unit_pretty, c.uncertainty)
            };
            CatalogConstJson {
                id: c.sym.to_string(),
                name: c.name.to_string(),
                symbol: c.sym.to_string(),
                unit: c.unit_pretty.to_string(),
                uncertainty: c.uncertainty.to_string(),
                category: "CODATA",
                signature: sig,
                summary: c.name.to_string(),
                snippet: c.sym.to_string(),
            }
        })
        .collect();

    let elements: Vec<CatalogElementJson> = PERIODIC_TABLE
        .iter()
        .map(|e| CatalogElementJson {
            number: e.z,
            symbol: e.sym.to_string(),
            name: e.name.to_string(),
            mass: e.mass_u,
            category: e.category.to_string(),
            group: e.group,
            period: e.period,
        })
        .collect();

    let payload = CatalogJson { units, functions, constants, elements };
    serde_json::to_string(&payload).unwrap_or_else(|_| {
        r#"{"units":[],"functions":[],"constants":[],"elements":[]}"#.to_string()
    })
}

fn eval_single_json(engine: &mut Engine, expr: &str) -> String {
    match engine.eval_live(expr) {
        Ok(val) => serde_json::to_string(&format_ok(engine, &val))
            .unwrap_or_else(|_| r#"{"ok":false,"error":"Serialization error","kind":"eval"}"#.to_string()),
        Err(diag) => serde_json::to_string(&format_err(&diag))
            .unwrap_or_else(|_| r#"{"ok":false,"error":"Evaluation error","kind":"eval"}"#.to_string()),
    }
}

fn eval_preview_single_json(engine: &mut Engine, expr: &str) -> String {
    match engine.eval_preview(expr) {
        Ok(val) => serde_json::to_string(&format_ok(engine, &val))
            .unwrap_or_else(|_| r#"{"ok":false,"error":"Serialization error","kind":"eval"}"#.to_string()),
        Err(diag) => serde_json::to_string(&format_err(&diag))
            .unwrap_or_else(|_| r#"{"ok":false,"error":"Evaluation error","kind":"eval"}"#.to_string()),
    }
}

fn build_user_bindings_json(engine: &Engine) -> String {
    let opts = engine.format_opts();
    let list: Vec<UserBindingJson> = engine
        .user_bindings()
        .into_iter()
        .map(|(name, val)| match &val {
            Val::Closure(cl) => {
                let mut params = cl.params.join(", ");
                if let Some(rest) = &cl.rest_param {
                    if !params.is_empty() {
                        params.push_str(", ");
                    }
                    params.push_str("...");
                    params.push_str(rest);
                }
                let signature = format!("{name}({params})");
                let preview = cl
                    .doc
                    .clone()
                    .unwrap_or_else(|| format!("λ({params})"));
                UserBindingJson {
                    name,
                    kind: "function",
                    signature,
                    preview,
                }
            }
            Val::Builtin(b) => UserBindingJson {
                name: name.clone(),
                kind: "function",
                signature: format!("{name}(...)"),
                preview: format!("#<builtin {b}>"),
            },
            _ => {
                let fmt = val.format_full(opts);
                let preview = fmt.echo_summary.unwrap_or(fmt.primary);
                UserBindingJson {
                    name: name.clone(),
                    kind: "variable",
                    signature: name,
                    preview,
                }
            }
        })
        .collect();
    serde_json::to_string(&list).unwrap_or_else(|_| "[]".to_string())
}

fn eval_buffer_json(engine: &mut Engine, buffer: &str) -> String {
    // Single tokenization pass shared between comment extraction and parser (zero double-lexing).
    let tokens = match tokenize(buffer, true) {
        Ok(toks) => toks,
        Err(diag) => {
            let entry = BufferEntryJson {
                line: diag.primary.line.max(1),
                source: buffer.trim().to_string(),
                is_comment: false,
                result: Some(EvalResultJson::Err(format_err(&diag))),
            };
            let payload = EvalBufferJson { ok: false, entries: vec![entry], ans: None };
            return serde_json::to_string(&payload)
                .unwrap_or_else(|_| r#"{"ok":false,"entries":[],"ans":null}"#.to_string());
        }
    };

    let mut combined: Vec<(usize, BufferEntryJson)> = Vec::new();
    for t in &tokens {
        if matches!(t.kind, TokKind::Comment | TokKind::CommentHeading) {
            let end = t.span.end().min(buffer.len());
            let start = t.span.off.min(end);
            if let Some(slice) = buffer.get(start..end) {
                let txt = slice.trim();
                // Skip managed result comments `; => ` / `; !! `
                if !txt.starts_with("; =>") && !txt.starts_with("; !!") {
                    combined.push((
                        start,
                        BufferEntryJson {
                            line: t.span.line,
                            source: txt.to_string(),
                            is_comment: true,
                            result: None,
                        },
                    ));
                }
            }
        }
    }

    let mut last_ok: Option<EvalOkJson> = None;
    match engine.eval_buffer_fresh_with_src_tokens(buffer, &tokens) {
        Ok(outcomes) => {
            for oc in outcomes {
                let end = oc.span.end().min(buffer.len());
                let start = oc.span.off.min(end);
                let src = buffer.get(start..end).unwrap_or("").trim().to_string();
                let res = match oc.result {
                    Ok(ref val) => {
                        let ok = format_ok(engine, val);
                        last_ok = Some(ok.clone());
                        EvalResultJson::Ok(ok)
                    }
                    Err(ref diag) => EvalResultJson::Err(format_err(diag)),
                };
                combined.push((
                    start,
                    BufferEntryJson {
                        line: oc.span.line,
                        source: src,
                        is_comment: false,
                        result: Some(res),
                    },
                ));
            }
            combined.sort_by_key(|(off, _)| *off);
            let entries = combined.into_iter().map(|(_, e)| e).collect();
            let payload = EvalBufferJson { ok: true, entries, ans: last_ok };
            serde_json::to_string(&payload)
                .unwrap_or_else(|_| r#"{"ok":true,"entries":[],"ans":null}"#.to_string())
        }
        Err(diag) => {
            combined.push((
                diag.primary.off,
                BufferEntryJson {
                    line: diag.primary.line.max(1),
                    source: buffer.trim().to_string(),
                    is_comment: false,
                    result: Some(EvalResultJson::Err(format_err(&diag))),
                },
            ));
            combined.sort_by_key(|(off, _)| *off);
            let entries = combined.into_iter().map(|(_, e)| e).collect();
            let payload = EvalBufferJson { ok: false, entries, ans: None };
            serde_json::to_string(&payload)
                .unwrap_or_else(|_| r#"{"ok":false,"entries":[],"ans":null}"#.to_string())
        }
    }
}

static CATALOG_JSON_CACHE: OnceLock<CString> = OnceLock::new();

fn to_c_string(s: String) -> *mut c_char {
    // Strip any interior NUL bytes so CString::new never fails.
    let clean = if s.as_bytes().contains(&0) {
        s.replace('\0', "")
    } else {
        s
    };
    CString::new(clean).map_or(std::ptr::null_mut(), CString::into_raw)
}

fn read_c_str<'a>(ptr: *const c_char) -> Option<&'a str> {
    if ptr.is_null() {
        return None;
    }
    // SAFETY: Caller guarantees `ptr` is a valid, NUL-terminated C string for this FFI call.
    let cstr = unsafe { CStr::from_ptr(ptr) }; // SAFETY: `ptr` checked non-null above.
    cstr.to_str().ok()
}

// ---------------------------------------------------------------------------
// Public C ABI Exports (15 Functions)
// ---------------------------------------------------------------------------

// SAFETY: Exported C ABI symbol name `scalk_engine_new` is unique across linked objects.
#[unsafe(no_mangle)]
pub extern "C" fn scalk_engine_new() -> *mut ScalkEngine {
    match catch_unwind(|| Box::new(ScalkEngine { inner: Engine::new() })) {
        Ok(boxed) => Box::into_raw(boxed),
        Err(_) => std::ptr::null_mut(),
    }
}

/// # Safety
/// `eng` must be either null or a valid pointer previously returned by `scalk_engine_new`
/// that has not yet been freed.
// SAFETY: Exported C ABI symbol `scalk_engine_free`; caller obeys pointer ownership contract.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_engine_free(eng: *mut ScalkEngine) { // SAFETY: FFI entry guarded by null check + catch_unwind.
    if eng.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `eng` was created by `scalk_engine_new` via `Box::into_raw` and is non-null.
        let _ = unsafe { Box::from_raw(eng) }; // SAFETY: dropped exactly once.
    }));
}

/// # Safety
/// `eng` must be either null or a valid, exclusively-borrowed pointer from `scalk_engine_new`.
// SAFETY: Exported C ABI symbol `scalk_engine_reset`; caller ensures unique handle access.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_engine_reset(eng: *mut ScalkEngine) { // SAFETY: FFI entry guarded by null check + catch_unwind.
    if eng.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &mut *eng };
        engine.inner.reset_session();
    }));
}

/// # Safety
/// `eng` must be either null or a valid, exclusively-borrowed pointer from `scalk_engine_new`.
// SAFETY: Exported C ABI symbol `scalk_engine_configure`; caller ensures unique handle access.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_engine_configure( // SAFETY: FFI entry guarded by null check + catch_unwind.
    eng: *mut ScalkEngine,
    exact_mode: bool,
    deg_mode: bool,
    display_digits: u32,
    format_mode: u8,
    pretty_units: bool,
) {
    if eng.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &mut *eng };
        engine.inner.exact_mode = exact_mode;
        engine.inner.angle_mode = if deg_mode { AngleMode::Deg } else { AngleMode::Rad };
        engine.inner.display_digits =
            (display_digits as usize).clamp(MIN_DISPLAY_DIGITS, MAX_DISPLAY_DIGITS);
        engine.inner.format_mode = match format_mode {
            1 => FormatMode::Fixed,
            2 => FormatMode::Sci,
            3 => FormatMode::Eng,
            _ => FormatMode::Auto,
        };
        engine.inner.pretty_units = pretty_units;
    }));
}

/// # Safety
/// `eng` must be null or valid from `scalk_engine_new`; `expr` must be null or a valid NUL-terminated UTF-8 C string.
// SAFETY: Exported C ABI symbol `scalk_eval_json`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_eval_json(eng: *mut ScalkEngine, expr: *const c_char) -> *mut c_char { // SAFETY: FFI contract documented above.
    let out = catch_unwind(AssertUnwindSafe(|| {
        if eng.is_null() {
            return r#"{"ok":false,"error":"Null engine handle","kind":"eval"}"#.to_string();
        }
        let Some(src) = read_c_str(expr) else {
            return r#"{"ok":false,"error":"Invalid UTF-8 or null expression","kind":"syntax"}"#.to_string();
        };
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &mut *eng };
        eval_single_json(&mut engine.inner, src)
    }))
    .unwrap_or_else(|_| r#"{"ok":false,"error":"Internal panic during evaluation","kind":"eval"}"#.to_string());
    to_c_string(out)
}

/// # Safety
/// `eng` must be null or valid from `scalk_engine_new`; `buffer` must be null or a valid NUL-terminated UTF-8 C string.
// SAFETY: Exported C ABI symbol `scalk_eval_buffer_json`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_eval_buffer_json( // SAFETY: FFI contract documented above.
    eng: *mut ScalkEngine,
    buffer: *const c_char,
) -> *mut c_char {
    let out = catch_unwind(AssertUnwindSafe(|| {
        if eng.is_null() {
            return r#"{"ok":false,"entries":[],"ans":null}"#.to_string();
        }
        let Some(src) = read_c_str(buffer) else {
            return r#"{"ok":false,"entries":[],"ans":null}"#.to_string();
        };
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &mut *eng };
        eval_buffer_json(&mut engine.inner, src)
    }))
    .unwrap_or_else(|_| r#"{"ok":false,"entries":[],"ans":null}"#.to_string());
    to_c_string(out)
}

/// # Safety
/// `eng` must be null or valid from `scalk_engine_new`; `buffer` and `source_name` must be null or valid NUL-terminated UTF-8 C strings.
// SAFETY: Exported C ABI symbol `scalk_export_markdown`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_export_markdown( // SAFETY: FFI contract documented above.
    eng: *mut ScalkEngine,
    buffer: *const c_char,
    source_name: *const c_char,
) -> *mut c_char {
    let out = catch_unwind(AssertUnwindSafe(|| {
        if eng.is_null() {
            return String::new();
        }
        let src = read_c_str(buffer).unwrap_or("");
        let name = read_c_str(source_name).filter(|s| !s.is_empty());
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &mut *eng };
        let outcomes = engine.inner.eval_buffer_fresh(src).unwrap_or_default();
        export_session_markdown(src, name.map(Path::new), &outcomes, &engine.inner)
    }))
    .unwrap_or_default();
    to_c_string(out)
}

/// # Safety
/// `eng` must be null or valid from `scalk_engine_new`; `buffer` and `source_name` must be null or valid NUL-terminated UTF-8 C strings.
// SAFETY: Exported C ABI symbol `scalk_export_session_json`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_export_session_json( // SAFETY: FFI contract documented above.
    eng: *mut ScalkEngine,
    buffer: *const c_char,
    source_name: *const c_char,
) -> *mut c_char {
    let out = catch_unwind(AssertUnwindSafe(|| {
        if eng.is_null() {
            return r#"{"error":"Null engine handle"}"#.to_string();
        }
        let src = read_c_str(buffer).unwrap_or("");
        let name = read_c_str(source_name).filter(|s| !s.is_empty());
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &mut *eng };
        let outcomes = engine.inner.eval_buffer_fresh(src).unwrap_or_default();
        export_session_json(src, name.map(Path::new), &outcomes, &engine.inner, Span::default())
            .unwrap_or_else(|d| format!(r#"{{"error":{}}}"#, serde_json::to_string(&d.message).unwrap_or_else(|_| "\"export failed\"".to_string())))
    }))
    .unwrap_or_else(|_| r#"{"error":"Internal panic during JSON export"}"#.to_string());
    to_c_string(out)
}

/// # Safety
/// `eng` must be null or valid from `scalk_engine_new`; `buffer` must be null or a valid NUL-terminated UTF-8 C string.
// SAFETY: Exported C ABI symbol `scalk_export_csv`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_export_csv( // SAFETY: FFI contract documented above.
    eng: *mut ScalkEngine,
    buffer: *const c_char,
) -> *mut c_char {
    let out = catch_unwind(AssertUnwindSafe(|| {
        if eng.is_null() {
            return String::new();
        }
        let src = read_c_str(buffer).unwrap_or("");
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &mut *eng };
        let outcomes = engine.inner.eval_buffer_fresh(src).unwrap_or_default();
        export_session_csv(src, &outcomes, &engine.inner)
    }))
    .unwrap_or_default();
    to_c_string(out)
}

/// # Safety
/// `eng` must be null or a valid shared pointer from `scalk_engine_new`.
// SAFETY: Exported C ABI symbol `scalk_catalog_json`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_catalog_json(eng: *const ScalkEngine) -> *mut c_char { // SAFETY: FFI contract documented above.
    let res = catch_unwind(AssertUnwindSafe(|| {
        if eng.is_null() {
            return to_c_string(
                r#"{"units":[],"functions":[],"constants":[],"elements":[]}"#.to_string(),
            );
        }
        // SAFETY: `eng` is a valid shared pointer returned by `scalk_engine_new` for this call.
        let engine = unsafe { &*eng };
        let cached = CATALOG_JSON_CACHE.get_or_init(|| {
            let s = build_catalog_json(&engine.inner);
            let clean = if s.as_bytes().contains(&0) {
                s.replace('\0', "")
            } else {
                s
            };
            CString::new(clean).unwrap_or_else(|_| {
                CString::new(r#"{"units":[],"functions":[],"constants":[],"elements":[]}"#)
                    .unwrap_or_default()
            })
        });
        cached.clone().into_raw()
    }));
    res.unwrap_or_else(|_| {
        to_c_string(r#"{"units":[],"functions":[],"constants":[],"elements":[]}"#.to_string())
    })
}

/// # Safety
/// `eng` must be null or valid from `scalk_engine_new`; `expr` must be null or a valid NUL-terminated UTF-8 C string.
// SAFETY: Exported C ABI symbol `scalk_eval_preview_json`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_eval_preview_json( // SAFETY: FFI contract documented above.
    eng: *mut ScalkEngine,
    expr: *const c_char,
) -> *mut c_char {
    let out = catch_unwind(AssertUnwindSafe(|| {
        if eng.is_null() {
            return r#"{"ok":false,"error":"Null engine handle","kind":"eval"}"#.to_string();
        }
        let Some(src) = read_c_str(expr) else {
            return r#"{"ok":false,"error":"Invalid UTF-8 or null expression","kind":"syntax"}"#.to_string();
        };
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &mut *eng };
        eval_preview_single_json(&mut engine.inner, src)
    }))
    .unwrap_or_else(|_| {
        r#"{"ok":false,"error":"Internal panic during preview evaluation","kind":"eval"}"#.to_string()
    });
    to_c_string(out)
}

/// # Safety
/// `eng` must be null or a valid, exclusively-borrowed pointer from `scalk_engine_new`.
// SAFETY: Exported C ABI symbol `scalk_list_user_bindings_json`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_list_user_bindings_json(eng: *mut ScalkEngine) -> *mut c_char { // SAFETY: FFI contract documented above.
    let out = catch_unwind(AssertUnwindSafe(|| {
        if eng.is_null() {
            return "[]".to_string();
        }
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &*eng };
        build_user_bindings_json(&engine.inner)
    }))
    .unwrap_or_else(|_| "[]".to_string());
    to_c_string(out)
}

/// # Safety
/// `eng` must be null or valid from `scalk_engine_new`; `expr` and `var_name` must be null or valid
/// NUL-terminated UTF-8 C strings; `out_y` must be null or point to writable storage for at least
/// `count.min(512)` `double` values.
// SAFETY: Exported C ABI symbol `scalk_sample_fn_f64`; null-checked, bounded, and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_sample_fn_f64( // SAFETY: FFI contract documented above.
    eng: *mut ScalkEngine,
    expr: *const c_char,
    var_name: *const c_char,
    x_min: f64,
    x_max: f64,
    count: usize,
    out_y: *mut f64,
) -> usize {
    catch_unwind(AssertUnwindSafe(|| {
        if eng.is_null() || expr.is_null() || out_y.is_null() || count == 0 {
            return 0;
        }
        let Some(src) = read_c_str(expr) else {
            return 0;
        };
        let var = read_c_str(var_name).unwrap_or("x");
        let n = count.min(MAX_SAMPLE_POINTS);
        // SAFETY: `eng` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let engine = unsafe { &mut *eng };
        // SAFETY: `out_y` is non-null and caller guarantees capacity for at least `n <= count` `f64`s.
        let out_slice = unsafe { std::slice::from_raw_parts_mut(out_y, n) };
        engine.inner.sample_fn_f64(src, var, x_min, x_max, out_slice)
    }))
    .unwrap_or(0)
}

/// # Safety
/// `engine` must be null or valid from `scalk_engine_new`; `expr` and `var` must be null or valid
/// NUL-terminated UTF-8 C strings. The returned string must be freed with `scalk_string_free`.
// SAFETY: Exported C ABI symbol `scalk_analyze_fn_opts_json`; null-checked, bounded, and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_analyze_fn_opts_json( // SAFETY: FFI contract documented above.
    engine: *mut ScalkEngine,
    expr: *const c_char,
    var: *const c_char,
    x_min: f64,
    x_max: f64,
    sample_count: usize,
    include_integral: bool,
    include_deriv: bool,
) -> *mut c_char {
    const EMPTY_ERR: &str = r#"{"ok":false,"roots":[],"extrema":[],"y_intercept":null,"integral":null,"deriv_samples":[]}"#;
    let out = catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() || expr.is_null() {
            return EMPTY_ERR.to_string();
        }
        let Some(src) = read_c_str(expr) else {
            return EMPTY_ERR.to_string();
        };
        let var_name = read_c_str(var).unwrap_or("x");
        // SAFETY: `engine` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let eng = unsafe { &mut *engine };
        let res = eng.inner.analyze_fn_opts(
            src,
            var_name,
            x_min,
            x_max,
            sample_count,
            include_integral,
            include_deriv,
        );
        let payload = FnAnalysisJson {
            ok: res.ok,
            roots: res.roots.into_iter().map(|p| FnPointJson { x: p.x, y: p.y }).collect(),
            extrema: res
                .extrema
                .into_iter()
                .map(|e| FnExtremumJson { x: e.x, y: e.y, kind: e.kind })
                .collect(),
            y_intercept: res.y_intercept,
            integral: res.integral,
            deriv_samples: res
                .deriv_samples
                .into_iter()
                .map(|p| FnPointJson { x: p.x, y: p.y })
                .collect(),
        };
        serde_json::to_string(&payload).unwrap_or_else(|_| EMPTY_ERR.to_string())
    }))
    .unwrap_or_else(|_| EMPTY_ERR.to_string());
    to_c_string(out)
}

/// # Safety
/// `engine` must be null or valid from `scalk_engine_new`; `expr` and `var` must be null or valid
/// NUL-terminated UTF-8 C strings. The returned string must be freed with `scalk_string_free`.
// SAFETY: Exported C ABI symbol `scalk_analyze_fn_json`; null-checked, bounded, and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_analyze_fn_json( // SAFETY: FFI contract documented above.
    engine: *mut ScalkEngine,
    expr: *const c_char,
    var: *const c_char,
    x_min: f64,
    x_max: f64,
    sample_count: usize,
) -> *mut c_char {
    // SAFETY: Forwards validated pointers to `scalk_analyze_fn_opts_json` with full analysis enabled.
    unsafe { scalk_analyze_fn_opts_json(engine, expr, var, x_min, x_max, sample_count, true, true) }
}

/// # Safety
/// `engine` must be null or valid from `scalk_engine_new`; `rates_json` must be null or a valid
/// NUL-terminated UTF-8 JSON object mapping 3-letter ISO currency codes to positive rates per 1 USD.
// SAFETY: Exported C ABI symbol `scalk_set_fx_rates_json`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_set_fx_rates_json( // SAFETY: FFI contract documented above.
    engine: *mut ScalkEngine,
    rates_json: *const c_char,
) -> bool {
    catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() {
            return false;
        }
        let Some(src) = read_c_str(rates_json) else {
            return false;
        };
        // SAFETY: `engine` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let eng = unsafe { &mut *engine };
        eng.inner.set_fx_rates_json(src)
    }))
    .unwrap_or(false)
}

/// # Safety
/// `engine` must be null or a valid, exclusively-borrowed pointer from `scalk_engine_new`.
// SAFETY: Exported C ABI symbol `scalk_reset_fx_rates`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_reset_fx_rates(engine: *mut ScalkEngine) { // SAFETY: FFI contract documented above.
    if engine.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `engine` is a valid, uniquely accessed pointer returned by `scalk_engine_new`.
        let eng = unsafe { &mut *engine };
        eng.inner.reset_fx_rates();
    }));
}

/// # Safety
/// `buffer` must be null or a valid NUL-terminated UTF-8 C string.
// SAFETY: Exported C ABI symbol `scalk_toggle_comment`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_toggle_comment( // SAFETY: FFI contract documented above.
    buffer: *const c_char,
    sel_start: usize,
    sel_end: usize,
) -> *mut c_char {
    let out = catch_unwind(|| {
        let src = read_c_str(buffer).unwrap_or("");
        let edit = toggle_comment_lines(src, sel_start, sel_end);
        let mut text = String::with_capacity(src.len() + edit.replacement.len());
        let rs = edit.replace_start.min(src.len());
        let re = edit.replace_end.min(src.len()).max(rs);
        text.push_str(&src[..rs]);
        text.push_str(&edit.replacement);
        text.push_str(&src[re..]);
        let payload = ToggleCommentJson {
            text,
            cursor_byte: edit.cursor_byte,
            commented: edit.commented,
            replace_start: rs,
            replace_end: re,
            replacement: edit.replacement,
        };
        serde_json::to_string(&payload).unwrap_or_else(|_| {
            r#"{"text":"","cursor_byte":0,"commented":false,"replace_start":0,"replace_end":0,"replacement":""}"#.to_string()
        })
    })
    .unwrap_or_else(|_| {
        r#"{"text":"","cursor_byte":0,"commented":false,"replace_start":0,"replace_end":0,"replacement":""}"#.to_string()
    });
    to_c_string(out)
}

/// # Safety
/// `s` must be null or a pointer previously allocated by this library and not yet freed.
// SAFETY: Exported C ABI symbol `scalk_string_free`; null-checked and panic-guarded.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn scalk_string_free(s: *mut c_char) { // SAFETY: FFI contract documented above.
    if s.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `s` was allocated by `CString::into_raw` inside this library and is non-null.
        let _ = unsafe { CString::from_raw(s) };
    }));
}
