#![forbid(unsafe_code)]

//! Algebraic value representation (`Val`) covering exact integers/rationals, arbitrary-precision
//! MPFR floats, homogeneous exact/MPFR complex numbers, GUM uncertainties, dimensional quantities,
//! vectors/matrices, lists, closures with docstrings, and rich dual-preview formatters.

use std::cmp::Ordering;
use std::sync::Arc;

use crate::engine::big::{Complex, Float, Integer, Rational};
use crate::engine::big::ops::Pow;

use crate::engine::dim::{DimVec, UnitTag};
use crate::engine::limits::{DEFAULT_DISPLAY_DIGITS, DEFAULT_MPFR_PREC, MAX_MPZ_BITS};
use crate::engine::parser::Expr;
use crate::engine::span::{Diagnostic, EvalResult, Span};
use crate::engine::units::{
    ParsedUnit, ScaleVal, coherent_si_symbol, is_si_eng_scalable, prettify_unit_label,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AngleMode {
    Rad,
    Deg,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FormatMode {
    Auto,
    Fixed,
    Sci,
    Eng,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CopyFormat {
    Ascii,
    Pretty,
    Number,
}

#[derive(Debug, Clone, Copy)]
pub struct FormatOpts {
    pub display_digits: usize,
    pub mode: FormatMode,
    pub angle_mode: AngleMode,
    pub pretty_units: bool,
    pub precision: u32,
}

impl Default for FormatOpts {
    fn default() -> Self {
        Self {
            display_digits: DEFAULT_DISPLAY_DIGITS,
            mode: FormatMode::Auto,
            angle_mode: AngleMode::Rad,
            pretty_units: true,
            precision: DEFAULT_MPFR_PREC,
        }
    }
}

/// Homogeneous exactness complex value: either Gaussian rational `Q[i]` or arbitrary-precision `MPC`.
#[derive(Debug, Clone)]
pub enum ComplexVal {
    Exact(Rational, Rational),
    Float(Complex),
}

/// Real GUM first-order Gaussian uncertainty `val ± err`.
#[derive(Debug, Clone)]
pub struct UncVal {
    pub val: Float,
    pub err: Float,
}

/// Dimensional physical quantity wrapping canonical SI (or degree-canonical for `AngleDeg`) magnitude.
#[derive(Debug, Clone)]
pub struct Quantity {
    /// Magnitude stored in canonical unit (SI base for physical dims; degrees for `AngleDeg`;
    /// kelvin for `TempAbs`/`TempDelta`).
    pub mag: Box<Val>,
    pub dim: DimVec,
    pub tag: UnitTag,
    /// Preferred display unit (factor from canonical to display: `display_val = mag / disp_scale - disp_offset`).
    pub disp_scale: ScaleVal,
    pub disp_offset: Option<Rational>,
    pub disp_ascii: String,
    pub disp_pretty: String,
}

#[derive(Debug, Clone)]
pub struct MatrixVal {
    pub rows: usize,
    pub cols: usize,
    pub data: Vec<Val>,
}

#[derive(Debug, Clone)]
pub struct TableVal {
    pub headers: Vec<String>,
    pub rows: Vec<Vec<Val>>,
    pub summary: Option<String>,
    pub fixed_decimals: Option<usize>,
}

#[derive(Debug, Clone)]
pub struct Closure {
    pub name: Option<String>,
    pub params: Vec<String>,
    pub rest_param: Option<String>,
    pub body: Vec<Expr>,
    pub env_id: usize,
    pub doc: Option<String>,
}

#[derive(Debug, Clone)]
pub enum Val {
    Nil,
    Bool(bool),
    Int(Integer),
    Rat(Rational),
    Float(Float),
    Complex(Box<ComplexVal>),
    Unc(Box<UncVal>),
    Qty(Box<Quantity>),
    /// Exact proleptic Gregorian calendar date stored as signed days since 1970-01-01.
    Date(i64),
    Sym(String),
    Str(String),
    List(Vec<Val>),
    Vec(Vec<Val>),
    Matrix(MatrixVal),
    Table(Box<TableVal>),
    Builtin(&'static str),
    Closure(Arc<Closure>),
}

/// Dual-preview formatted strings for the GUI Echo Bar and interactive CLI.
#[derive(Debug, Clone)]
pub struct FormattedValue {
    /// Primary display text (pretty Unicode if enabled).
    pub primary: String,
    /// Clean re-parseable ASCII copy text.
    pub copy_ascii: String,
    /// Bare numeric scalar copy text (unit stripped).
    pub copy_scalar: String,
    /// Optional secondary preview chip (e.g. `= 2.5`, `≈ 3.14159...`, `0xff`, `5 ∠ 53.13°`).
    pub secondary: Option<String>,
    /// Clean copy string for secondary chip.
    pub secondary_copy: Option<String>,
    /// Optional tertiary preview chip (e.g. `0b11111111` for small ints).
    pub tertiary: Option<String>,
    pub tertiary_copy: Option<String>,
    /// True if secondary preview is an exact decimal (`=`) vs approximation (`≈`).
    pub secondary_is_exact: bool,
    /// Compact 1-line summary for Echo Bar when primary is multi-line (matrices/large vectors).
    pub echo_summary: Option<String>,
}

impl Val {
    pub fn rat_normalized(r: Rational) -> Self {
        if *r.denom() == 1 {
            Self::Int(r.numer().clone())
        } else {
            Self::Rat(r)
        }
    }

    pub fn complex_exact(re: Rational, im: Rational) -> Self {
        if im == 0 {
            Self::rat_normalized(re)
        } else {
            Self::Complex(Box::new(ComplexVal::Exact(re, im)))
        }
    }

    pub fn complex_float(c: Complex) -> Self {
        Self::Complex(Box::new(ComplexVal::Float(c)))
    }

    pub const fn is_truthy(&self) -> bool {
        !matches!(self, Self::Bool(false) | Self::Nil)
            && !matches!(self, Self::List(items) if items.is_empty())
    }

    pub fn is_number(&self) -> bool {
        matches!(self, Self::Int(_) | Self::Rat(_) | Self::Float(_) | Self::Complex(_) | Self::Unc(_))
    }

    pub fn is_real(&self) -> bool {
        match self {
            Self::Int(_) | Self::Rat(_) | Self::Float(_) | Self::Unc(_) => true,
            Self::Complex(c) => match c.as_ref() {
                ComplexVal::Exact(_, im) => *im == 0,
                ComplexVal::Float(z) => z.imag().is_zero(),
            },
            _ => false,
        }
    }

    pub fn is_exact(&self) -> bool {
        match self {
            Self::Int(_) | Self::Rat(_) | Self::Date(_) => true,
            Self::Complex(c) => matches!(c.as_ref(), ComplexVal::Exact(_, _)),
            Self::Qty(q) => q.mag.is_exact(),
            _ => false,
        }
    }

    pub fn type_name(&self) -> &'static str {
        match self {
            Self::Nil => "nil",
            Self::Bool(_) => "bool",
            Self::Int(_) => "integer",
            Self::Rat(_) => "rational",
            Self::Float(_) => "float",
            Self::Complex(_) => "complex",
            Self::Unc(_) => "uncertainty",
            Self::Qty(_) => "quantity",
            Self::Date(_) => "date",
            Self::Sym(_) => "symbol",
            Self::Str(_) => "string",
            Self::List(_) => "list",
            Self::Vec(_) => "vector",
            Self::Matrix(_) => "matrix",
            Self::Table(_) => "table",
            Self::Builtin(_) | Self::Closure(_) => "function",
        }
    }

    pub fn to_rational(&self) -> Option<Rational> {
        match self {
            Self::Int(n) => Some(Rational::from(n.clone())),
            Self::Rat(r) => Some(r.clone()),
            _ => None,
        }
    }

    pub fn to_float(&self, prec: u32) -> Option<Float> {
        match self {
            Self::Int(n) => Some(Float::with_val(prec, n)),
            Self::Rat(r) => Some(Float::with_val(prec, r)),
            Self::Float(f) => Some(Float::with_val(prec, f)),
            Self::Unc(u) => Some(Float::with_val(prec, &u.val)),
            Self::Complex(c) => match c.as_ref() {
                ComplexVal::Exact(re, im) if *im == 0 => Some(Float::with_val(prec, re)),
                ComplexVal::Float(z) if z.imag().is_zero() => Some(Float::with_val(prec, z.real())),
                _ => None,
            },
            _ => None,
        }
    }

    pub fn to_complex(&self, prec: u32) -> Option<Complex> {
        match self {
            Self::Int(n) => Some(Complex::with_val(prec, n)),
            Self::Rat(r) => Some(Complex::with_val(prec, r)),
            Self::Float(f) => Some(Complex::with_val(prec, f)),
            Self::Unc(u) => Some(Complex::with_val(prec, &u.val)),
            Self::Complex(c) => match c.as_ref() {
                ComplexVal::Exact(re, im) => {
                    Some(Complex::with_val(prec, (Float::with_val(prec, re), Float::with_val(prec, im))))
                }
                ComplexVal::Float(z) => Some(Complex::with_val(prec, z)),
            },
            _ => None,
        }
    }

    pub fn as_i64(&self) -> Option<i64> {
        match self {
            Self::Int(n) => n.to_i64(),
            Self::Rat(r) if *r.denom() == 1 => r.numer().to_i64(),
            _ => None,
        }
    }

    pub fn as_usize(&self) -> Option<usize> {
        match self {
            Self::Int(n) => n.to_usize(),
            Self::Rat(r) if *r.denom() == 1 => r.numer().to_usize(),
            _ => None,
        }
    }

    pub fn check_bit_guard(&self, span: Span) -> EvalResult<()> {
        match self {
            Self::Int(n) if n.significant_bits() > MAX_MPZ_BITS => Err(Diagnostic::overflow(
                span,
                format!("Integer exceeds {MAX_MPZ_BITS}-bit limit (use '(inexact ...)' or Float mode)"),
            )),
            Self::Rat(r)
                if r.numer().significant_bits() > MAX_MPZ_BITS
                    || r.denom().significant_bits() > MAX_MPZ_BITS =>
            {
                Err(Diagnostic::overflow(
                    span,
                    format!("Exact rational exceeds {MAX_MPZ_BITS}-bit limit (use '(inexact ...)' or Float mode)"),
                ))
            }
            Self::Complex(c) => {
                if let ComplexVal::Exact(re, im) = c.as_ref()
                    && (re.numer().significant_bits() > MAX_MPZ_BITS
                        || re.denom().significant_bits() > MAX_MPZ_BITS
                        || im.numer().significant_bits() > MAX_MPZ_BITS
                        || im.denom().significant_bits() > MAX_MPZ_BITS)
                {
                    return Err(Diagnostic::overflow(
                        span,
                        format!("Exact complex rational exceeds {MAX_MPZ_BITS}-bit limit"),
                    ));
                }
                Ok(())
            }
            _ => Ok(()),
        }
    }

    /// Exact mathematical comparison between real scalars (using MPFR's exact `Float::partial_cmp`
    /// with `Integer`/`Rational` so `(= 1/2 0.5)` is `#t` and `(= 1/3 0.3333333333333333)` is `#f`).
    pub fn cmp_real(&self, rhs: &Self, span: Span) -> EvalResult<Option<Ordering>> {
        match (self, rhs) {
            (Self::Int(a), Self::Int(b)) => Ok(Some(a.cmp(b))),
            (Self::Int(a), Self::Rat(b)) => Ok(Some(Rational::from(a.clone()).cmp(b))),
            (Self::Rat(a), Self::Int(b)) => Ok(Some(a.cmp(&Rational::from(b.clone())))),
            (Self::Rat(a), Self::Rat(b)) => Ok(Some(a.cmp(b))),
            (Self::Float(a), Self::Int(b)) => Ok(a.partial_cmp(b)),
            (Self::Int(a), Self::Float(b)) => Ok(b.partial_cmp(a).map(Ordering::reverse)),
            (Self::Float(a), Self::Rat(b)) => Ok(a.partial_cmp(b)),
            (Self::Rat(a), Self::Float(b)) => Ok(b.partial_cmp(a).map(Ordering::reverse)),
            (Self::Float(a), Self::Float(b)) => Ok(a.partial_cmp(b)),
            (Self::Unc(a), b) => Self::Float(a.val.clone()).cmp_real(b, span),
            (a, Self::Unc(b)) => a.cmp_real(&Self::Float(b.val.clone()), span),
            (Self::Date(a), Self::Date(b)) => Ok(Some(a.cmp(b))),
            (Self::Qty(a), Self::Qty(b)) => {
                if a.dim != b.dim {
                    return Err(Diagnostic::dimension(
                        span,
                        format!(
                            "Incompatible units: cannot compare [{}] and [{}]",
                            a.disp_pretty, b.disp_pretty
                        ),
                    ));
                }
                if matches!((a.tag, b.tag), (UnitTag::TempAbs, UnitTag::TempDelta) | (UnitTag::TempDelta, UnitTag::TempAbs)) {
                    return Err(Diagnostic::dimension(
                        span,
                        "Cannot compare absolute temperature with temperature difference",
                    ));
                }
                a.mag.cmp_real(&b.mag, span)
            }
            _ => Err(Diagnostic::type_err(
                span,
                format!("Cannot order values of types '{}' and '{}'", self.type_name(), rhs.type_name()),
            )),
        }
    }

    /// Mathematical equality `=` (exact cross-type for numbers & quantities).
    pub fn math_eq(&self, rhs: &Self, span: Span) -> EvalResult<bool> {
        match (self, rhs) {
            (Self::Complex(a), Self::Complex(b)) => Ok(complex_math_eq(a, b)),
            (Self::Complex(a), b) if b.is_real() => Ok(complex_eq_real(a, b)),
            (a, Self::Complex(b)) if a.is_real() => Ok(complex_eq_real(b, a)),
            (a, b) if (a.is_real() && b.is_real()) || matches!((a, b), (Self::Qty(_), Self::Qty(_))) => {
                Ok(a.cmp_real(b, span)? == Some(Ordering::Equal))
            }
            _ => Ok(self.structural_eq(rhs)),
        }
    }

    /// Structural + exactness equality (`equal?`): `(equal? 2 2.0)` => `#f`.
    pub fn structural_eq(&self, rhs: &Self) -> bool {
        match (self, rhs) {
            (Self::Nil, Self::Nil) => true,
            (Self::Bool(a), Self::Bool(b)) => a == b,
            (Self::Int(a), Self::Int(b)) => a == b,
            (Self::Rat(a), Self::Rat(b)) => a == b,
            (Self::Float(a), Self::Float(b)) => !a.is_nan() && !b.is_nan() && a == b,
            (Self::Complex(a), Self::Complex(b)) => match (a.as_ref(), b.as_ref()) {
                (ComplexVal::Exact(ar, ai), ComplexVal::Exact(br, bi)) => ar == br && ai == bi,
                (ComplexVal::Float(za), ComplexVal::Float(zb)) => za == zb,
                _ => false,
            },
            (Self::Sym(a), Self::Sym(b)) | (Self::Str(a), Self::Str(b)) => a == b,
            (Self::Builtin(a), Self::Builtin(b)) => a == b,
            (Self::List(a), Self::List(b)) | (Self::Vec(a), Self::Vec(b)) => {
                a.len() == b.len() && a.iter().zip(b.iter()).all(|(x, y)| x.structural_eq(y))
            }
            (Self::Matrix(a), Self::Matrix(b)) => {
                a.rows == b.rows
                    && a.cols == b.cols
                    && a.data.iter().zip(b.data.iter()).all(|(x, y)| x.structural_eq(y))
            }
            (Self::Table(a), Self::Table(b)) => {
                a.headers == b.headers
                    && a.rows.len() == b.rows.len()
                    && a.rows.iter().zip(b.rows.iter()).all(|(ra, rb)| {
                        ra.len() == rb.len() && ra.iter().zip(rb.iter()).all(|(x, y)| x.structural_eq(y))
                    })
            }
            (Self::Date(a), Self::Date(b)) => a == b,
            (Self::Qty(a), Self::Qty(b)) => {
                let tag_eq = a.tag == b.tag
                    || matches!(
                        (a.tag, b.tag),
                        (UnitTag::None, UnitTag::InlineMeterOrMin)
                            | (UnitTag::InlineMeterOrMin, UnitTag::None)
                    );
                a.dim == b.dim && tag_eq && a.mag.structural_eq(&b.mag)
            }
            _ => false,
        }
    }

    /// Format this value with full dual-preview metadata for GUI Echo Bar, inline `; => `, and CLI.
    pub fn format_full(&self, opts: FormatOpts) -> FormattedValue {
        match self {
            Self::Nil => simple_fmt("()"),
            Self::Bool(b) => simple_fmt(if *b { "#t" } else { "#f" }),
            Self::Sym(s) => simple_fmt(s),
            Self::Str(s) => FormattedValue {
                primary: format_string_literal(s),
                copy_ascii: s.clone(),
                copy_scalar: s.clone(),
                secondary: None,
                secondary_copy: None,
                tertiary: None,
                tertiary_copy: None,
                secondary_is_exact: false,
                echo_summary: None,
            },
            Self::Builtin(name) => simple_fmt(&format!("#<builtin {name}>")),
            Self::Closure(c) => {
                let label = c.name.as_deref().unwrap_or("lambda");
                simple_fmt(&format!("#<fn {label}>"))
            }
            Self::Int(n) => format_int(n),
            Self::Rat(r) => format_rat(r, opts),
            Self::Float(f) => format_float_val(f, opts),
            Self::Complex(c) => format_complex(c, opts),
            Self::Unc(u) => format_unc(u, opts),
            Self::Qty(q) => format_qty(q, opts),
            Self::Date(days) => format_date(*days),
            Self::List(items) => format_seq(items, "(", ")", opts),
            Self::Vec(items) => format_seq(items, "[", "]", opts),
            Self::Matrix(m) => format_matrix(m, opts),
            Self::Table(t) => format_table(t, opts),
        }
    }
}

fn complex_math_eq(a: &ComplexVal, b: &ComplexVal) -> bool {
    match (a, b) {
        (ComplexVal::Exact(ar, ai), ComplexVal::Exact(br, bi)) => ar == br && ai == bi,
        (ComplexVal::Float(a), ComplexVal::Float(b)) => a == b,
        (ComplexVal::Exact(ar, ai), ComplexVal::Float(b))
        | (ComplexVal::Float(b), ComplexVal::Exact(ar, ai)) => {
            b.real().partial_cmp(ar) == Some(Ordering::Equal)
                && b.imag().partial_cmp(ai) == Some(Ordering::Equal)
        }
    }
}

fn complex_eq_real(c: &ComplexVal, r: &Val) -> bool {
    match c {
        ComplexVal::Exact(re, im) => {
            *im == 0 && Val::Rat(re.clone()).cmp_real(r, Span::default()).ok() == Some(Some(Ordering::Equal))
        }
        ComplexVal::Float(z) => {
            z.imag().is_zero()
                && Val::Float(z.real().clone()).cmp_real(r, Span::default()).ok() == Some(Some(Ordering::Equal))
        }
    }
}

fn simple_fmt(s: &str) -> FormattedValue {
    FormattedValue {
        primary: s.to_string(),
        copy_ascii: s.to_string(),
        copy_scalar: s.to_string(),
        secondary: None,
        secondary_copy: None,
        tertiary: None,
        tertiary_copy: None,
        secondary_is_exact: false,
        echo_summary: None,
    }
}

fn format_string_literal(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\t' => out.push_str("\\t"),
            '\r' => out.push_str("\\r"),
            _ => out.push(ch),
        }
    }
    out.push('"');
    out
}

fn format_int(n: &Integer) -> FormattedValue {
    let s = n.to_string();
    let (secondary, secondary_copy, tertiary, tertiary_copy) = if let Some(v) = n.to_i64() {
        let hex = if v < 0 {
            format!("-0x{:x}", v.unsigned_abs())
        } else {
            format!("0x{v:x}")
        };
        let (bin, bin_copy) = if v.unsigned_abs() <= 65_535 {
            let b = if v < 0 {
                format!("-0b{:b}", v.unsigned_abs())
            } else {
                format!("0b{v:b}")
            };
            (Some(b.clone()), Some(b))
        } else {
            (None, None)
        };
        (Some(hex.clone()), Some(hex), bin, bin_copy)
    } else {
        (None, None, None, None)
    };
    FormattedValue {
        primary: s.clone(),
        copy_ascii: s.clone(),
        copy_scalar: s,
        secondary,
        secondary_copy,
        tertiary,
        tertiary_copy,
        secondary_is_exact: true,
        echo_summary: None,
    }
}

/// Exact O(log q) check: returns `Some(decimal_places)` if `q = 2^a * 5^b` and `max(a,b) <= max_dp`.
pub fn terminating_decimal_places(den: &Integer, max_dp: usize) -> Option<usize> {
    let mut q = den.clone();
    let mut c2 = 0usize;
    let mut c5 = 0usize;
    while q.is_even() {
        q >>= 1u32;
        c2 += 1;
        if c2 > max_dp {
            return None;
        }
    }
    let five = Integer::from(5);
    let mut rem = Integer::new();
    while q > 1 {
        let (quot, r) = q.div_rem_ref(&five).into();
        rem = r;
        if rem != 0 {
            return None;
        }
        q = quot;
        c5 += 1;
        if c5 > max_dp {
            return None;
        }
    }
    let _ = rem;
    Some(c2.max(c5))
}

/// Format an improper exact rational (`|num| > den > 1`) with small denominator (`<= 10_000`)
/// as a clean mixed fraction (`5/2` -> `"2 1/2"`, `-7/3` -> `"-2 1/3"`).
fn format_mixed_fraction(r: &Rational) -> Option<String> {
    let den = r.denom();
    if *den <= 1 || *den > 10_000 {
        return None;
    }
    let num = r.numer();
    let abs_num = num.clone().abs();
    if abs_num <= *den {
        return None;
    }
    let (whole, rem): (Integer, Integer) = abs_num.div_rem_ref(den).into();
    if rem == 0 {
        return None;
    }
    let sign = if *num < 0 { "-" } else { "" };
    Some(format!("{sign}{whole} {rem}/{den}"))
}

fn format_rat(r: &Rational, opts: FormatOpts) -> FormattedValue {
    let primary = format!("{}/{}", r.numer(), r.denom());
    let f = Float::with_val(opts.precision, r);
    let dec = format_float_str(&f, opts);
    let exact_dec = terminating_decimal_places(r.denom(), opts.display_digits).is_some();
    let prefix = if exact_dec {
        "= "
    } else if opts.pretty_units {
        "≈ "
    } else {
        "~= "
    };
    let mixed = format_mixed_fraction(r);
    FormattedValue {
        primary: primary.clone(),
        copy_ascii: primary.clone(),
        copy_scalar: primary,
        secondary: Some(format!("{prefix}{dec}")),
        secondary_copy: Some(dec),
        tertiary: mixed.clone(),
        tertiary_copy: mixed,
        secondary_is_exact: exact_dec,
        echo_summary: None,
    }
}

fn format_float_val(f: &Float, opts: FormatOpts) -> FormattedValue {
    let s = format_float_str(f, opts);
    FormattedValue {
        primary: s.clone(),
        copy_ascii: s.clone(),
        copy_scalar: s,
        secondary: None,
        secondary_copy: None,
        tertiary: None,
        tertiary_copy: None,
        secondary_is_exact: false,
        echo_summary: None,
    }
}

pub fn format_float_str(f: &Float, opts: FormatOpts) -> String {
    if f.is_nan() {
        return "nan".to_string();
    }
    if f.is_infinite() {
        return if f.is_sign_negative() { "-inf".to_string() } else { "inf".to_string() };
    }
    if f.is_zero() {
        return if opts.mode == FormatMode::Fixed {
            format!("0.{}", "0".repeat(opts.display_digits.min(20)))
        } else {
            "0.0".to_string()
        };
    }

    let sig = opts.display_digits.clamp(1, 1000);
    if opts.mode == FormatMode::Fixed {
        return format_fixed_mpfr(f, sig);
    }
    let (neg, digits, exp10_opt) = f.to_sign_string_exp(10, Some(sig));
    let Some(exp10) = exp10_opt else {
        return "0.0".to_string();
    };
    // `digits` has value `0.<digits> * 10^exp10`, so leading digit is at `10^(exp10 - 1)`.
    let sci_exp = exp10 - 1;
    let sign = if neg { "-" } else { "" };

    match opts.mode {
        FormatMode::Sci => format_sci_parts(sign, &digits, sci_exp),
        FormatMode::Eng => format_eng_parts(sign, &digits, sci_exp),
        FormatMode::Fixed => unreachable!(),
        FormatMode::Auto => {
            if (-4..12).contains(&sci_exp) {
                format_plain_decimal(sign, &digits, sci_exp)
            } else {
                format_sci_parts(sign, &digits, sci_exp)
            }
        }
    }
}

fn format_fixed_mpfr(f: &Float, dp: usize) -> String {
    let (_, _, exp10_opt) = f.to_sign_string_exp(10, Some(2));
    let Some(exp10) = exp10_opt else {
        return format!("0.{}", "0".repeat(dp));
    };
    let needed = exp10 + (dp as i32);
    if needed < 0 {
        return format!("0.{}", "0".repeat(dp));
    }
    if needed == 0 {
        // Exactly at the rounding boundary `0.5 * 10^(-dp)`
        let wp = f.prec().max(128);
        let half_ulp = Float::with_val(wp, 5) * Float::with_val(wp, 10).pow(-(dp as i32) - 1);
        let abs_f = f.clone().abs();
        if abs_f >= half_ulp {
            let sign = if f.is_sign_negative() { "-" } else { "" };
            return format!("{sign}0.{}1", "0".repeat(dp.saturating_sub(1)));
        }
        return format!("0.{}", "0".repeat(dp));
    }
    let req_sig = (needed as usize).min(2000);
    let (mut neg, mut digits, mut e_opt) = f.to_sign_string_exp(10, Some(req_sig));
    if let Some(e10) = e_opt
        && e10 < exp10
    {
        let exact_needed = e10 + (dp as i32);
        if exact_needed <= 0 {
            return format!("0.{}", "0".repeat(dp));
        }
        (neg, digits, e_opt) = f.to_sign_string_exp(10, Some((exact_needed as usize).min(2000)));
    }
    let Some(e10) = e_opt else {
        return format!("0.{}", "0".repeat(dp));
    };
    let sign = if neg { "-" } else { "" };
    let sci_exp = e10 - 1;
    if sci_exp < 0 {
        let zeros = (-sci_exp - 1) as usize;
        let mut frac = format!("{}{digits}", "0".repeat(zeros));
        if frac.len() > dp {
            frac.truncate(dp);
        } else if frac.len() < dp {
            frac.push_str(&"0".repeat(dp - frac.len()));
        }
        format!("{sign}0.{frac}")
    } else {
        let int_len = (sci_exp + 1) as usize;
        if int_len >= digits.len() {
            format!("{sign}{digits}{}.{}", "0".repeat(int_len - digits.len()), "0".repeat(dp))
        } else {
            let int_part = &digits[..int_len];
            let mut frac = digits[int_len..].to_string();
            if frac.len() > dp {
                frac.truncate(dp);
            } else if frac.len() < dp {
                frac.push_str(&"0".repeat(dp - frac.len()));
            }
            format!("{sign}{int_part}.{frac}")
        }
    }
}

fn trim_trailing_zeros(s: &str) -> &str {
    s.trim_end_matches('0')
}

fn format_plain_decimal(sign: &str, digits: &str, sci_exp: i32) -> String {
    let trimmed = trim_trailing_zeros(digits);
    let d = if trimmed.is_empty() { "0" } else { trimmed };
    if sci_exp < 0 {
        let zeros = (-sci_exp - 1) as usize;
        format!("{sign}0.{}{d}", "0".repeat(zeros))
    } else {
        let int_len = (sci_exp + 1) as usize;
        if int_len >= d.len() {
            format!("{sign}{d}{}.0", "0".repeat(int_len - d.len()))
        } else {
            format!("{sign}{}.{}", &d[..int_len], &d[int_len..])
        }
    }
}

fn format_sci_parts(sign: &str, digits: &str, sci_exp: i32) -> String {
    let trimmed = trim_trailing_zeros(digits);
    let d = if trimmed.is_empty() { "0" } else { trimmed };
    if d.len() == 1 {
        format!("{sign}{d}e{sci_exp}")
    } else {
        format!("{sign}{}.{}e{sci_exp}", &d[..1], &d[1..])
    }
}

fn format_eng_parts(sign: &str, digits: &str, sci_exp: i32) -> String {
    let eng_exp = sci_exp.div_euclid(3) * 3;
    let shift = (sci_exp - eng_exp) as usize; // 0, 1, or 2
    let trimmed = trim_trailing_zeros(digits);
    let d = if trimmed.is_empty() { "0" } else { trimmed };
    let int_len = shift + 1;
    let mantissa = if int_len >= d.len() {
        format!("{d}{}", "0".repeat(int_len - d.len()))
    } else {
        format!("{}.{}", &d[..int_len], &d[int_len..])
    };
    if eng_exp == 0 {
        format!("{sign}{mantissa}")
    } else {
        format!("{sign}{mantissa}e{eng_exp}")
    }
}

fn format_complex(c: &ComplexVal, opts: FormatOpts) -> FormattedValue {
    let primary = match c {
        ComplexVal::Exact(re, im) => format_complex_exact(re, im),
        ComplexVal::Float(z) => format_complex_float(z, opts),
    };
    let zf = match c {
        ComplexVal::Exact(re, im) => Complex::with_val(
            opts.precision,
            (Float::with_val(opts.precision, re), Float::with_val(opts.precision, im)),
        ),
        ComplexVal::Float(z) => z.clone(),
    };
    let r = zf.clone().abs().real().clone();
    let mut theta = zf.arg().real().clone();
    let unit = if opts.angle_mode == AngleMode::Deg {
        let pi = Float::with_val(opts.precision, crate::engine::big::float::Constant::Pi);
        theta *= 180;
        theta /= pi;
        if opts.pretty_units { "°" } else { " deg" }
    } else {
        " rad"
    };
    let polar_opts = FormatOpts { display_digits: opts.display_digits.min(8), ..opts };
    let angle_sep = if opts.pretty_units { " ∠ " } else { " < " };
    let polar = format!("{}{angle_sep}{}{}", format_float_str(&r, polar_opts), format_float_str(&theta, polar_opts), unit);
    FormattedValue {
        primary: primary.clone(),
        copy_ascii: primary.clone(),
        copy_scalar: primary,
        secondary: Some(polar.clone()),
        secondary_copy: Some(polar),
        tertiary: None,
        tertiary_copy: None,
        secondary_is_exact: false,
        echo_summary: None,
    }
}

fn format_complex_exact(re: &Rational, im: &Rational) -> String {
    let fmt_r = |r: &Rational| {
        if *r.denom() == 1 {
            r.numer().to_string()
        } else {
            format!("{}/{}", r.numer(), r.denom())
        }
    };
    if *re == 0 {
        if *im == 1 {
            return "i".to_string();
        }
        if *im == -1 {
            return "-i".to_string();
        }
        return format!("{}i", fmt_r(im));
    }
    let im_abs = im.clone().abs();
    let sign = if *im < 0 { "-" } else { "+" };
    if im_abs == 1 {
        format!("{}{sign}i", fmt_r(re))
    } else {
        format!("{}{sign}{}i", fmt_r(re), fmt_r(&im_abs))
    }
}

fn format_complex_float(z: &Complex, opts: FormatOpts) -> String {
    let re_s = format_float_str(z.real(), opts);
    let im_neg = z.imag().is_sign_negative();
    let im_abs = z.imag().clone().abs();
    let im_s = format_float_str(&im_abs, opts);
    if z.real().is_zero() {
        if im_neg {
            format!("-{im_s}i")
        } else {
            format!("{im_s}i")
        }
    } else {
        let sign = if im_neg { "-" } else { "+" };
        format!("{re_s}{sign}{im_s}i")
    }
}

fn format_unc(u: &UncVal, opts: FormatOpts) -> FormattedValue {
    let vs = format_float_str(&u.val, opts);
    let es = format_float_str(&u.err, FormatOpts { display_digits: opts.display_digits.min(6), ..opts });
    let primary = if opts.pretty_units {
        format!("{vs} ± {es}")
    } else {
        format!("(+- {vs} {es})")
    };
    let copy_ascii = format!("(+- {vs} {es})");
    let (secondary, secondary_copy) = if !u.val.is_zero() && u.val.is_finite() && u.err.is_finite() {
        let rel_pct = (u.err.clone().abs() / u.val.clone().abs()) * Float::with_val(opts.precision, 100);
        let raw_pct = format_float_str(
            &rel_pct,
            FormatOpts {
                display_digits: opts.display_digits.clamp(1, 3),
                mode: FormatMode::Auto,
                ..opts
            },
        );
        let pct_clean = if raw_pct.ends_with(".0") && !raw_pct.contains('e') {
            raw_pct.trim_end_matches(".0").to_string()
        } else {
            raw_pct
        };
        let sym = if opts.pretty_units { "±" } else { "+-" };
        (Some(format!("{sym}{pct_clean}%")), Some(format!("{pct_clean}%")))
    } else {
        (None, None)
    };
    FormattedValue {
        primary,
        copy_ascii,
        copy_scalar: vs,
        secondary,
        secondary_copy,
        tertiary: None,
        tertiary_copy: None,
        secondary_is_exact: false,
        echo_summary: None,
    }
}

/// Auto-scale an SI quantity to clean engineering prefixes (`250 μs`, `4.7 kΩ`, `1.5 kW`, `5 g`).
pub fn format_eng_quantity(q: &Quantity, opts: FormatOpts) -> String {
    format_qty_eng_parts(q, opts).0
}

fn format_qty_eng_parts(q: &Quantity, opts: FormatOpts) -> (String, String, String) {
    let is_mass = q.dim == DimVec::MASS;
    let base_sym = if is_mass {
        "g".to_string()
    } else {
        coherent_si_symbol(q.dim, false)
    };
    let mut mag_f = quantity_display_magnitude(
        &Quantity {
            disp_scale: ScaleVal::one(),
            disp_offset: None,
            ..q.clone()
        },
        opts.precision,
    )
    .to_float(opts.precision)
    .unwrap_or_else(|| Float::with_val(opts.precision, 0));

    if is_mass {
        mag_f *= Float::with_val(opts.precision, 1000);
    }

    let abs_m = mag_f.clone().abs();
    if abs_m.is_zero()
        || !abs_m.is_finite()
        || base_sym.contains('/')
        || base_sym.contains('*')
        || base_sym.contains('^')
    {
        let num_s = if abs_m.is_zero() {
            "0".to_string()
        } else {
            format_float_str(&mag_f, FormatOpts { mode: FormatMode::Eng, ..opts })
        };
        let u_pretty = prettify_unit_label(&base_sym);
        let u_shown = if opts.pretty_units { &u_pretty } else { &base_sym };
        let prim = format!("{num_s} {u_shown}");
        let ascii = format!("{num_s} {base_sym}");
        return (prim, ascii, num_s);
    }

    let sig = opts.display_digits.clamp(1, 1000);
    let (_, _, exp10_opt) = abs_m.to_sign_string_exp(10, Some(sig));
    let sci_exp = exp10_opt.map_or(0, |e| e - 1);
    let eng_exp = sci_exp.div_euclid(3) * 3;
    let prefix = match eng_exp {
        15 => Some(("P", "P")),
        12 => Some(("T", "T")),
        9 => Some(("G", "G")),
        6 => Some(("M", "M")),
        3 => Some(("k", "k")),
        0 => Some(("", "")),
        -3 => Some(("m", "m")),
        -6 => Some(("u", "μ")),
        -9 => Some(("n", "n")),
        -12 => Some(("p", "p")),
        -15 => Some(("f", "f")),
        _ => None,
    };
    if let Some((pa, pp)) = prefix {
        let scaled = mag_f / Float::with_val(opts.precision, 10).pow(eng_exp);
        let raw_num = format_float_str(&scaled, FormatOpts { mode: FormatMode::Auto, ..opts });
        let num_s = if raw_num.ends_with(".0") && !raw_num.contains('e') {
            raw_num.trim_end_matches(".0").to_string()
        } else {
            raw_num
        };
        let u_pretty = prettify_unit_label(&base_sym);
        let p_shown = if opts.pretty_units { pp } else { pa };
        let u_shown = if opts.pretty_units { &u_pretty } else { &base_sym };
        let prim = format!("{num_s} {p_shown}{u_shown}");
        let ascii = format!("{num_s} {pa}{base_sym}");
        (prim, ascii, num_s)
    } else {
        let num_s = format_float_str(&mag_f, FormatOpts { mode: FormatMode::Eng, ..opts });
        let u_pretty = prettify_unit_label(&base_sym);
        let u_shown = if opts.pretty_units { &u_pretty } else { &base_sym };
        (format!("{num_s} {u_shown}"), format!("{num_s} {base_sym}"), num_s)
    }
}

/// Format a Time quantity's canonical seconds into a clean `Hh Mm Ss` chip when helpful
/// (e.g. `150 min` -> `"2h 30m"`, `4530 s` -> `"1h 15m 30s"`, `3.25 h` -> `"3h 15m"`).
fn format_duration_hms(q: &Quantity, opts: FormatOpts) -> Option<String> {
    if q.dim != DimVec::TIME {
        return None;
    }
    let secs_f = q.mag.to_float(opts.precision.min(64))?.to_f64();
    if !secs_f.is_finite() {
        return None;
    }
    let neg = secs_f < 0.0;
    let abs_s = secs_f.abs();
    // Skip sub-minute or >100-year spans where Hh Mm Ss is unhelpful
    if !(60.0..3_155_760_000.0).contains(&abs_s) {
        return None;
    }
    let mut days = (abs_s / 86_400.0).floor() as u64;
    let mut rem = abs_s - (days as f64) * 86_400.0;
    let mut hours = (rem / 3_600.0).floor() as u64;
    rem -= (hours as f64) * 3_600.0;
    let mut mins = (rem / 60.0).floor() as u64;
    rem -= (mins as f64) * 60.0;

    let mut whole_s = rem.round() as u64;
    let is_near_int = (rem - (whole_s as f64)).abs() < 1e-6;
    if is_near_int && whole_s >= 60 {
        whole_s = 0;
        mins += 1;
        if mins >= 60 {
            mins = 0;
            hours += 1;
            if hours >= 24 {
                hours = 0;
                days += 1;
            }
        }
    }

    let mut parts: Vec<String> = Vec::with_capacity(4);
    if days > 0 {
        parts.push(format!("{days}d"));
    }
    if hours > 0 {
        parts.push(format!("{hours}h"));
    }
    if mins > 0 {
        parts.push(format!("{mins}m"));
    }
    if is_near_int {
        if whole_s > 0 {
            parts.push(format!("{whole_s}s"));
        }
    } else if rem > 1e-6 {
        let s_txt = format!("{rem:.3}");
        let s_clean = s_txt.trim_end_matches('0').trim_end_matches('.');
        if !s_clean.is_empty() && s_clean != "0" {
            parts.push(format!("{s_clean}s"));
        }
    }
    if parts.is_empty() {
        return None;
    }
    // Suppress redundant single-component chips that duplicate the primary display
    if parts.len() == 1 {
        let only = &parts[0];
        let u = q.disp_ascii.as_str();
        if (only.ends_with('m') && u == "min")
            || (only.ends_with('h') && u == "h")
            || (only.ends_with('d') && u == "day")
            || (only.ends_with('s') && u == "s")
        {
            return None;
        }
    }
    let joined = parts.join(" ");
    Some(if neg { format!("-{joined}") } else { joined })
}

/// Format an imperial length quantity (`ft` / `in`) snapped to the nearest `1/16"` tape-measure
/// readout (e.g. `535/96 ft` -> `"5' 6 7/8\""`, `66.875 in` -> `"5' 6 7/8\""`).
fn format_imperial_tape_snap(q: &Quantity, opts: FormatOpts) -> Option<String> {
    if q.dim != DimVec::LENGTH || !matches!(q.disp_ascii.as_str(), "ft" | "in") {
        return None;
    }
    let meters = q.mag.to_float(opts.precision.min(64))?.to_f64();
    if !meters.is_finite() {
        return None;
    }
    let total_in = meters / 0.0254;
    let abs_in = total_in.abs();
    if !(1e-6..120_000.0).contains(&abs_in) {
        return None;
    }
    let sixteenths = (abs_in * 16.0).round() as u64;
    if sixteenths == 0 {
        return None;
    }
    let feet = sixteenths / 192;
    let rem16 = sixteenths % 192;
    let whole_in = rem16 / 16;
    let frac16 = rem16 % 16;

    // Suppress redundant single-unit integer chips (`5 ft` -> `5'`, `7 in` -> `7"`)
    if frac16 == 0 {
        if q.disp_ascii == "ft" && whole_in == 0 && (abs_in / 12.0 - (feet as f64)).abs() < 1e-9 {
            return None;
        }
        if q.disp_ascii == "in" && feet == 0 && (abs_in - (whole_in as f64)).abs() < 1e-9 {
            return None;
        }
    }

    let frac_str = if frac16 == 0 {
        String::new()
    } else {
        let mut a = frac16;
        let mut b = 16u64;
        while b != 0 {
            let t = a % b;
            a = b;
            b = t;
        }
        format!("{}/{}", frac16 / a, 16 / a)
    };

    let body = match (feet > 0, whole_in > 0, !frac_str.is_empty()) {
        (true, true, true) => format!("{feet}' {whole_in} {frac_str}\""),
        (true, true, false) => format!("{feet}' {whole_in}\""),
        (true, false, true) => format!("{feet}' 0 {frac_str}\""),
        (true, false, false) => format!("{feet}'"),
        (false, true, true) => format!("{whole_in} {frac_str}\""),
        (false, true, false) => format!("{whole_in}\""),
        (false, false, true) => format!("{frac_str}\""),
        (false, false, false) => return None,
    };
    let exact_16th = (abs_in * 16.0 - (sixteenths as f64)).abs() < 1e-6;
    let sign = if total_in < 0.0 { "-" } else { "" };
    if exact_16th {
        Some(format!("{sign}{body}"))
    } else {
        let approx = if opts.pretty_units { "≈ " } else { "~= " };
        Some(format!("{approx}{sign}{body}"))
    }
}

fn format_qty(q: &Quantity, opts: FormatOpts) -> FormattedValue {
    let u_pretty = if q.disp_pretty.is_empty() {
        q.dim.format_si_base(true)
    } else {
        q.disp_pretty.clone()
    };
    let u_ascii = if q.disp_ascii.is_empty() {
        q.dim.format_si_base(false)
    } else {
        q.disp_ascii.clone()
    };

    // Global Engineering mode (`format_mode == 3`): auto-scale SI quantities to clean SI prefixes (`250 μs`, `4.7 kΩ`)
    if opts.mode == FormatMode::Eng
        && q.disp_offset.is_none()
        && is_si_eng_scalable(&u_ascii, q.dim, q.tag)
        && !matches!(q.mag.as_ref(), Val::Complex(_) | Val::Unc(_))
    {
        let (primary, copy_ascii, copy_scalar) = format_qty_eng_parts(q, opts);
        let hms = format_duration_hms(q, opts);
        return FormattedValue {
            primary,
            copy_ascii,
            copy_scalar,
            secondary: hms.clone(),
            secondary_copy: hms,
            tertiary: None,
            tertiary_copy: None,
            secondary_is_exact: false,
            echo_summary: None,
        };
    }

    // Convert canonical magnitude back into preferred display unit
    let disp_val = quantity_display_magnitude(q, opts.precision);
    let inner = disp_val.format_full(opts);
    let u_shown = if opts.pretty_units { &u_pretty } else { &u_ascii };
    let primary = if u_shown.is_empty() || u_shown == "1" {
        inner.primary.clone()
    } else if u_shown == "%" {
        format!("{}{u_shown}", inner.primary)
    } else {
        format!("{} {u_shown}", inner.primary)
    };
    let copy_ascii = if u_ascii.is_empty() || u_ascii == "1" {
        inner.copy_ascii.clone()
    } else {
        format!("{} {u_ascii}", inner.copy_ascii)
    };
    let is_unc = matches!(disp_val, Val::Unc(_));
    let (mut secondary, mut secondary_copy) =
        if let (Some(sec), Some(sec_c)) = (inner.secondary, inner.secondary_copy) {
            if is_unc || u_shown.is_empty() || u_shown == "1" {
                (Some(sec), Some(sec_c))
            } else if u_shown == "%" {
                (Some(format!("{sec}%")), Some(format!("{sec_c} pct")))
            } else {
                (Some(format!("{sec} {u_shown}")), Some(format!("{sec_c} {u_ascii}")))
            }
        } else {
            (None, None)
        };
    let mut tertiary = None;
    let mut tertiary_copy = None;
    if let Some(hms) = format_duration_hms(q, opts) {
        // For integer time quantities (e.g. `150 min`, `4530 s`), promote `Hh Mm Ss` to the
        // primary secondary chip instead of a hex chip like `0x96 min`!
        if secondary.is_none() || matches!(disp_val, Val::Int(_)) {
            secondary = Some(hms.clone());
            secondary_copy = Some(hms);
        } else {
            tertiary = Some(hms.clone());
            tertiary_copy = Some(hms);
        }
    } else if let Some(tape) = format_imperial_tape_snap(q, opts) {
        let tape_copy = tape.trim_start_matches("≈ ").trim_start_matches("~= ").to_string();
        if secondary.is_none() || matches!(disp_val, Val::Int(_)) {
            secondary = Some(tape);
            secondary_copy = Some(tape_copy);
        } else {
            tertiary = Some(tape);
            tertiary_copy = Some(tape_copy);
        }
    } else if let (Some(t), Some(tc)) = (inner.tertiary, inner.tertiary_copy)
        && matches!(disp_val, Val::Rat(_))
    {
        if u_shown.is_empty() || u_shown == "1" {
            tertiary = Some(t);
            tertiary_copy = Some(tc);
        } else if u_shown == "%" {
            tertiary = Some(format!("{t}%"));
            tertiary_copy = Some(format!("{tc} pct"));
        } else {
            tertiary = Some(format!("{t} {u_shown}"));
            tertiary_copy = Some(format!("{tc} {u_ascii}"));
        }
    }
    FormattedValue {
        primary,
        copy_ascii,
        copy_scalar: inner.copy_scalar,
        secondary,
        secondary_copy,
        tertiary,
        tertiary_copy,
        secondary_is_exact: inner.secondary_is_exact,
        echo_summary: None,
    }
}

// ---------------------------------------------------------------------------
// Zero-Crate Exact Gregorian Calendar Arithmetic (Howard Hinnant Algorithm)
// ---------------------------------------------------------------------------

/// Exact proleptic Gregorian days since Unix epoch `1970-01-01` (Howard Hinnant algorithm).
pub const fn days_from_civil(year: i64, month: u8, day: u8) -> i64 {
    let y = year - if month <= 2 { 1 } else { 0 };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = (y - era * 400) as u64;
    let m = month as u64;
    let d = day as u64;
    let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + (doe as i64) - 719_468
}

/// Exact proleptic Gregorian `(year, month, day)` from days since `1970-01-01`.
pub const fn civil_from_days(z: i64) -> (i64, u8, u8) {
    let z = z + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = y + if m <= 2 { 1 } else { 0 };
    (year, m as u8, d as u8)
}

pub const fn weekday_short(days: i64) -> &'static str {
    match (days + 4).rem_euclid(7) {
        0 => "Sun",
        1 => "Mon",
        2 => "Tue",
        3 => "Wed",
        4 => "Thu",
        5 => "Fri",
        _ => "Sat",
    }
}

const fn month_short(month: u8) -> &'static str {
    match month {
        1 => "Jan",
        2 => "Feb",
        3 => "Mar",
        4 => "Apr",
        5 => "May",
        6 => "Jun",
        7 => "Jul",
        8 => "Aug",
        9 => "Sep",
        10 => "Oct",
        11 => "Nov",
        _ => "Dec",
    }
}

/// Parse an ISO date literal `@YYYY-MM-DD` (or `YYYY-MM-DD`) into exact days since `1970-01-01`,
/// validating Gregorian leap years and month day counts.
pub fn parse_iso_date(raw: &str, span: Span) -> EvalResult<i64> {
    let s = raw.strip_prefix('@').unwrap_or(raw);
    let bytes = s.as_bytes();
    if bytes.len() != 10 || bytes[4] != b'-' || bytes[7] != b'-' {
        return Err(Diagnostic::syntax(span, format!("Invalid ISO date literal '{raw}' (expected @YYYY-MM-DD)")));
    }
    let y: i64 = s[0..4].parse().map_err(|_| Diagnostic::syntax(span, format!("Invalid year in date '{raw}'")))?;
    let m: u8 = s[5..7].parse().map_err(|_| Diagnostic::syntax(span, format!("Invalid month in date '{raw}'")))?;
    let d: u8 = s[8..10].parse().map_err(|_| Diagnostic::syntax(span, format!("Invalid day in date '{raw}'")))?;
    if !(1..=12).contains(&m) || !(1..=31).contains(&d) {
        return Err(Diagnostic::domain(span, format!("Out-of-range calendar date '{raw}'")));
    }
    let days = days_from_civil(y, m, d);
    if civil_from_days(days) != (y, m, d) {
        return Err(Diagnostic::domain(span, format!("Invalid Gregorian calendar date '{raw}'")));
    }
    Ok(days)
}

/// Format days since `1970-01-01` as `YYYY-MM-DD`.
pub fn format_date_iso(days: i64) -> String {
    let (y, m, d) = civil_from_days(days);
    format!("{y:04}-{m:02}-{d:02}")
}

/// Current UTC calendar date as days since `1970-01-01` using `std::time::SystemTime`.
pub fn current_utc_date_days() -> i64 {
    match std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH) {
        Ok(dur) => (dur.as_secs() / 86_400) as i64,
        Err(err) => -((err.duration().as_secs().div_ceil(86_400)) as i64),
    }
}

fn format_date(days: i64) -> FormattedValue {
    let (y, m, d) = civil_from_days(days);
    let iso = format!("{y:04}-{m:02}-{d:02}");
    let pretty = format!("{}, {} {d}, {y}", weekday_short(days), month_short(m));
    FormattedValue {
        primary: iso.clone(),
        copy_ascii: format!("@{iso}"),
        copy_scalar: iso,
        secondary: Some(pretty.clone()),
        secondary_copy: Some(pretty),
        tertiary: None,
        tertiary_copy: None,
        secondary_is_exact: true,
        echo_summary: None,
    }
}

pub fn quantity_display_magnitude(q: &Quantity, prec: u32) -> Val {
    if q.tag == UnitTag::PowerDbm {
        // Logarithmic power in dBm: `10 * log10(P_W / 1 mW) = 10 * log10(P_W) + 30`
        let Some(p_w) = q.mag.to_float(prec) else {
            return Val::Float(Float::with_val(prec, crate::engine::big::float::Special::Nan));
        };
        if p_w <= 0 {
            return Val::Float(Float::with_val(prec, crate::engine::big::float::Special::Nan));
        }
        let p_mw = p_w * Float::with_val(prec, 1000);
        return Val::Float(Float::with_val(prec, 10) * p_mw.log10());
    }
    // canonical -> display: `(mag / disp_scale) - disp_offset`
    let scaled = scale_val_div(&q.mag, &q.disp_scale, prec);
    if let Some(off) = &q.disp_offset {
        sub_rat_from_val(&scaled, off, prec)
    } else {
        scaled
    }
}

pub fn scale_val_mul(v: &Val, s: &ScaleVal, prec: u32) -> Val {
    match (v, s) {
        (Val::Int(n), ScaleVal::Exact(r)) => Val::rat_normalized(Rational::from(n.clone()) * r),
        (Val::Rat(a), ScaleVal::Exact(r)) => Val::rat_normalized(Rational::from(a * r)),
        (Val::Complex(c), ScaleVal::Exact(r)) if matches!(c.as_ref(), ComplexVal::Exact(_, _)) => {
            let ComplexVal::Exact(re, im) = c.as_ref() else { unreachable!() };
            Val::complex_exact(Rational::from(re * r), Rational::from(im * r))
        }
        (Val::Unc(u), s) => {
            let sf = s.to_float(prec);
            let abs_sf = sf.clone().abs();
            Val::Unc(Box::new(UncVal {
                val: Float::with_val(prec, &u.val) * sf,
                err: Float::with_val(prec, &u.err) * abs_sf,
            }))
        }
        (Val::Complex(_), s) => {
            let z = v.to_complex(prec).unwrap_or_else(|| Complex::new(prec));
            Val::complex_float(z * s.to_float(prec))
        }
        (v, s) => {
            let f = v.to_float(prec).unwrap_or_else(|| Float::new(prec));
            Val::Float(f * s.to_float(prec))
        }
    }
}

pub fn scale_val_div(v: &Val, s: &ScaleVal, prec: u32) -> Val {
    match (v, s) {
        (Val::Int(n), ScaleVal::Exact(r)) => Val::rat_normalized(Rational::from(n.clone()) / r),
        (Val::Rat(a), ScaleVal::Exact(r)) => Val::rat_normalized(Rational::from(a / r)),
        (Val::Complex(c), ScaleVal::Exact(r)) if matches!(c.as_ref(), ComplexVal::Exact(_, _)) => {
            let ComplexVal::Exact(re, im) = c.as_ref() else { unreachable!() };
            Val::complex_exact(Rational::from(re / r), Rational::from(im / r))
        }
        (Val::Unc(u), s) => {
            let sf = s.to_float(prec);
            let abs_sf = sf.clone().abs();
            Val::Unc(Box::new(UncVal {
                val: Float::with_val(prec, &u.val) / sf,
                err: Float::with_val(prec, &u.err) / abs_sf,
            }))
        }
        (Val::Complex(_), s) => {
            let z = v.to_complex(prec).unwrap_or_else(|| Complex::new(prec));
            Val::complex_float(z / s.to_float(prec))
        }
        (v, s) => {
            let f = v.to_float(prec).unwrap_or_else(|| Float::new(prec));
            Val::Float(f / s.to_float(prec))
        }
    }
}

pub fn add_rat_to_val(v: &Val, off: &Rational, prec: u32) -> Val {
    match v {
        Val::Int(n) => Val::rat_normalized(Rational::from(n.clone()) + off),
        Val::Rat(r) => Val::rat_normalized(Rational::from(r + off)),
        Val::Unc(u) => Val::Unc(Box::new(UncVal {
            val: Float::with_val(prec, &u.val) + Float::with_val(prec, off),
            err: u.err.clone(),
        })),
        _ => {
            let f = v.to_float(prec).unwrap_or_else(|| Float::new(prec));
            Val::Float(f + Float::with_val(prec, off))
        }
    }
}

pub fn sub_rat_from_val(v: &Val, off: &Rational, prec: u32) -> Val {
    let neg = -off.clone();
    add_rat_to_val(v, &neg, prec)
}

pub fn make_quantity_from_unit(val: Val, pu: &ParsedUnit, prec: u32) -> Val {
    let canonical = if pu.tag == UnitTag::PowerDbm {
        // dBm -> canonical SI Watts: `10^((dBm - 30) / 10)` W
        let dbm = val.to_float(prec).unwrap_or_else(|| Float::with_val(prec, 0));
        let exp = (dbm - Float::with_val(prec, 30)) / 10;
        Val::Float(Float::with_val(prec, 10).pow(exp))
    } else {
        let shifted = if let Some(off) = &pu.offset {
            add_rat_to_val(&val, off, prec)
        } else {
            val
        };
        scale_val_mul(&shifted, &pu.scale, prec)
    };
    Val::Qty(Box::new(Quantity {
        mag: Box::new(canonical),
        dim: pu.dim,
        tag: pu.tag,
        disp_scale: pu.scale.clone(),
        disp_offset: pu.offset.clone(),
        disp_ascii: pu.ascii_label.clone(),
        disp_pretty: pu.pretty_label.clone(),
    }))
}

pub fn make_si_quantity(mag: Val, dim: DimVec, unit_ascii: &str, unit_pretty: &str) -> Val {
    if dim.is_zero() && unit_ascii.is_empty() {
        return mag;
    }
    Val::Qty(Box::new(Quantity {
        mag: Box::new(mag),
        dim,
        tag: if dim == DimVec::TEMP && unit_ascii == "K" {
            UnitTag::TempAbs
        } else {
            UnitTag::None
        },
        disp_scale: ScaleVal::one(),
        disp_offset: None,
        disp_ascii: unit_ascii.to_string(),
        disp_pretty: if unit_pretty.is_empty() {
            prettify_unit_label(unit_ascii)
        } else {
            unit_pretty.to_string()
        },
    }))
}

fn format_seq(items: &[Val], open: &str, close: &str, opts: FormatOpts) -> FormattedValue {
    let mut parts = Vec::with_capacity(items.len());
    let mut ascii_parts = Vec::with_capacity(items.len());
    for item in items {
        let f = item.format_full(opts);
        parts.push(f.primary);
        ascii_parts.push(f.copy_ascii);
    }
    let primary = format!("{open}{}{close}", parts.join(" "));
    let copy_ascii = format!("{open}{}{close}", ascii_parts.join(" "));
    let echo_summary = if primary.len() > 72 {
        let kind = if open == "[" { "vec" } else { "list" };
        Some(format!("[{}-item {kind}]", items.len()))
    } else {
        None
    };
    FormattedValue {
        primary,
        copy_ascii: copy_ascii.clone(),
        copy_scalar: copy_ascii,
        secondary: None,
        secondary_copy: None,
        tertiary: None,
        tertiary_copy: None,
        secondary_is_exact: false,
        echo_summary,
    }
}

fn format_matrix(m: &MatrixVal, opts: FormatOpts) -> FormattedValue {
    let mut grid: Vec<Vec<String>> = Vec::with_capacity(m.rows);
    let mut widths = vec![0usize; m.cols];
    for r in 0..m.rows {
        let mut row = Vec::with_capacity(m.cols);
        for c in 0..m.cols {
            let s = m.data[r * m.cols + c].format_full(opts).primary;
            widths[c] = widths[c].max(s.chars().count());
            row.push(s);
        }
        grid.push(row);
    }
    let mut lines = Vec::with_capacity(m.rows);
    for (r, row) in grid.iter().enumerate() {
        let cells: Vec<String> = row
            .iter()
            .enumerate()
            .map(|(c, s)| format!("{s:>width$}", width = widths[c]))
            .collect();
        let prefix = if r == 0 { "[[" } else { " [" };
        let suffix = if r + 1 == m.rows { "]]" } else { "]" };
        lines.push(format!("{prefix}{}{suffix}", cells.join(" ")));
    }
    let primary = lines.join("\n");
    let flat_rows: Vec<String> = grid
        .iter()
        .map(|row| format!("[{}]", row.join(" ")))
        .collect();
    let copy_ascii = format!("[{}]", flat_rows.join(" "));
    FormattedValue {
        primary,
        copy_ascii: copy_ascii.clone(),
        copy_scalar: copy_ascii,
        secondary: None,
        secondary_copy: None,
        tertiary: None,
        tertiary_copy: None,
        secondary_is_exact: false,
        echo_summary: Some(format!("[{}×{} matrix]", m.rows, m.cols)),
    }
}

fn format_table(t: &TableVal, opts: FormatOpts) -> FormattedValue {
    let cell_opts = match t.fixed_decimals {
        Some(dp) => FormatOpts {
            mode: FormatMode::Fixed,
            display_digits: dp,
            ..opts
        },
        None => opts,
    };
    let ncols = t.headers.len();
    let mut widths: Vec<usize> = t.headers.iter().map(|h| h.chars().count()).collect();
    let mut grid: Vec<Vec<String>> = Vec::with_capacity(t.rows.len());
    for row in &t.rows {
        let mut cells = Vec::with_capacity(ncols);
        for (c, v) in row.iter().enumerate() {
            let s = v.format_full(cell_opts).primary;
            if c < widths.len() {
                widths[c] = widths[c].max(s.chars().count());
            }
            cells.push(s);
        }
        grid.push(cells);
    }
    let mut lines = Vec::with_capacity(t.rows.len() + 2);
    let header_cells: Vec<String> = t
        .headers
        .iter()
        .enumerate()
        .map(|(c, h)| format!("{h:>width$}", width = widths[c]))
        .collect();
    lines.push(header_cells.join(" | "));
    let sep_cells: Vec<String> = widths.iter().map(|&w| "-".repeat(w.max(1))).collect();
    lines.push(sep_cells.join("-+-"));
    for row in &grid {
        let cells: Vec<String> = row
            .iter()
            .enumerate()
            .map(|(c, s)| format!("{s:>width$}", width = widths.get(c).copied().unwrap_or(1)))
            .collect();
        lines.push(cells.join(" | "));
    }
    let primary = lines.join("\n");
    let mut csv_lines = Vec::with_capacity(t.rows.len() + 1);
    csv_lines.push(t.headers.join(","));
    for row in &grid {
        csv_lines.push(row.join(","));
    }
    let copy_csv = csv_lines.join("\n");
    FormattedValue {
        primary,
        copy_ascii: copy_csv.clone(),
        copy_scalar: copy_csv,
        secondary: t.summary.clone(),
        secondary_copy: t.summary.clone(),
        tertiary: None,
        tertiary_copy: None,
        secondary_is_exact: false,
        echo_summary: Some(
            t.summary
                .clone()
                .unwrap_or_else(|| format!("[{}×{} table]", t.rows.len(), ncols)),
        ),
    }
}

// ---------------------------------------------------------------------------
// Numeric Literal Parser (int, radix, `_`, rat, float/sci, `#e`/`#i`, complex)
// ---------------------------------------------------------------------------

pub fn parse_number_literal(raw: &str, prec: u32, span: Span) -> EvalResult<Val> {
    let clean = raw.replace('_', "");
    let s = clean.as_str();

    // Exactness override prefixes `#e` / `#i`
    if let Some(rest) = s.strip_prefix("#e").or_else(|| s.strip_prefix("#E")) {
        let v = parse_number_literal(rest, prec, span)?;
        return make_exact_val(v, span);
    }
    if let Some(rest) = s.strip_prefix("#i").or_else(|| s.strip_prefix("#I")) {
        let v = parse_number_literal(rest, prec, span)?;
        return make_inexact_val(v, prec, span);
    }

    // Complex literal ending in `i` (e.g. `+i`, `-i`, `3i`, `1/2i`, `3+4i`, `1.5e-2-2i`)
    if let Some(without_i) = s.strip_suffix('i') {
        return parse_complex_literal(without_i, prec, span);
    }

    parse_real_literal(s, prec, span)
}

fn parse_complex_literal(body: &str, prec: u32, span: Span) -> EvalResult<Val> {
    if body.is_empty() || body == "+" {
        return Ok(Val::complex_exact(Rational::from(0), Rational::from(1)));
    }
    if body == "-" {
        return Ok(Val::complex_exact(Rational::from(0), Rational::from(-1)));
    }
    // Find split point (`+` or `-` not at index 0 and not immediately after `e`/`E`)
    let bytes = body.as_bytes();
    let mut split: Option<usize> = None;
    for i in 1..bytes.len() {
        if (bytes[i] == b'+' || bytes[i] == b'-') && !matches!(bytes[i - 1], b'e' | b'E') {
            split = Some(i);
        }
    }
    let (re_val, im_val) = if let Some(pos) = split {
        let re_s = &body[..pos];
        let im_s = &body[pos..];
        let re = parse_real_literal(re_s, prec, span)?;
        let im = if im_s == "+" {
            Val::Int(Integer::from(1))
        } else if im_s == "-" {
            Val::Int(Integer::from(-1))
        } else {
            parse_real_literal(im_s, prec, span)?
        };
        (re, im)
    } else {
        (Val::Int(Integer::from(0)), parse_real_literal(body, prec, span)?)
    };

    if re_val.is_exact() && im_val.is_exact() {
        let re_r = re_val.to_rational().unwrap_or_default();
        let im_r = im_val.to_rational().unwrap_or_default();
        Ok(Val::complex_exact(re_r, im_r))
    } else {
        let re_f = re_val.to_float(prec).unwrap_or_else(|| Float::new(prec));
        let im_f = im_val.to_float(prec).unwrap_or_else(|| Float::new(prec));
        Ok(Val::complex_float(Complex::with_val(prec, (re_f, im_f))))
    }
}

fn parse_real_literal(s: &str, prec: u32, span: Span) -> EvalResult<Val> {
    // Radix literals: #x / 0x / #b / 0b / #o / 0o (with optional leading sign)
    let (neg, rest) = if let Some(r) = s.strip_prefix('-') {
        (true, r)
    } else if let Some(r) = s.strip_prefix('+') {
        (false, r)
    } else {
        (false, s)
    };
    if let Some((radix, digits)) = strip_radix_prefix(rest) {
        if digits.is_empty() {
            return Err(Diagnostic::syntax(span, format!("Invalid base-{radix} literal '{s}'")));
        }
        let mut n = Integer::from_str_radix(digits, radix).map_err(|_| {
            Diagnostic::syntax(span, format!("Invalid base-{radix} integer '{s}'"))
        })?;
        if neg {
            n = -n;
        }
        let v = Val::Int(n);
        v.check_bit_guard(span)?;
        return Ok(v);
    }

    // Exact rational `p/q`
    if let Some((num_s, den_s)) = s.split_once('/') {
        let num = num_s.parse::<Integer>().map_err(|_| {
            Diagnostic::syntax(span, format!("Invalid rational numerator in '{s}'"))
        })?;
        let den = den_s.parse::<Integer>().map_err(|_| {
            Diagnostic::syntax(span, format!("Invalid rational denominator in '{s}'"))
        })?;
        if den == 0 {
            return Err(Diagnostic::div_zero(span));
        }
        let v = Val::rat_normalized(Rational::from((num, den)));
        v.check_bit_guard(span)?;
        return Ok(v);
    }

    // Float / scientific notation
    if s.contains('.') || s.contains('e') || s.contains('E') {
        let parsed = Float::parse(s).map_err(|_| {
            Diagnostic::syntax(span, format!("Invalid floating-point literal '{s}'"))
        })?;
        return Ok(Val::Float(Float::with_val(prec, parsed)));
    }

    // Exact integer
    let n = s.parse::<Integer>().map_err(|_| {
        Diagnostic::syntax(span, format!("Invalid number literal '{s}'"))
    })?;
    let v = Val::Int(n);
    v.check_bit_guard(span)?;
    Ok(v)
}

fn strip_radix_prefix(s: &str) -> Option<(i32, &str)> {
    if let Some(d) = s
        .strip_prefix("0x")
        .or_else(|| s.strip_prefix("0X"))
        .or_else(|| s.strip_prefix("#x"))
        .or_else(|| s.strip_prefix("#X"))
    {
        Some((16, d))
    } else if let Some(d) = s
        .strip_prefix("0b")
        .or_else(|| s.strip_prefix("0B"))
        .or_else(|| s.strip_prefix("#b"))
        .or_else(|| s.strip_prefix("#B"))
    {
        Some((2, d))
    } else if let Some(d) = s
        .strip_prefix("0o")
        .or_else(|| s.strip_prefix("0O"))
        .or_else(|| s.strip_prefix("#o"))
        .or_else(|| s.strip_prefix("#O"))
    {
        Some((8, d))
    } else {
        None
    }
}

pub fn make_exact_val(v: Val, span: Span) -> EvalResult<Val> {
    match v {
        Val::Int(_) | Val::Rat(_) => Ok(v),
        Val::Float(f) => {
            let r = f.to_rational().ok_or_else(|| {
                Diagnostic::domain(span, "Cannot convert non-finite float to exact rational")
            })?;
            Ok(Val::rat_normalized(r))
        }
        Val::Complex(c) => match *c {
            ComplexVal::Exact(_, _) => Ok(Val::Complex(c)),
            ComplexVal::Float(z) => {
                let re = z.real().to_rational().ok_or_else(|| {
                    Diagnostic::domain(span, "Cannot convert non-finite complex to exact")
                })?;
                let im = z.imag().to_rational().ok_or_else(|| {
                    Diagnostic::domain(span, "Cannot convert non-finite complex to exact")
                })?;
                Ok(Val::complex_exact(re, im))
            }
        },
        Val::Qty(mut q) => {
            q.mag = Box::new(make_exact_val(*q.mag, span)?);
            Ok(Val::Qty(q))
        }
        other => Err(Diagnostic::type_err(
            span,
            format!("'exact' expects a number or quantity, got {}", other.type_name()),
        )),
    }
}

pub fn make_inexact_val(v: Val, prec: u32, span: Span) -> EvalResult<Val> {
    match v {
        Val::Int(n) => Ok(Val::Float(Float::with_val(prec, n))),
        Val::Rat(r) => Ok(Val::Float(Float::with_val(prec, r))),
        Val::Float(f) => Ok(Val::Float(Float::with_val(prec, f))),
        Val::Complex(c) => match *c {
            ComplexVal::Exact(re, im) => Ok(Val::complex_float(Complex::with_val(
                prec,
                (Float::with_val(prec, re), Float::with_val(prec, im)),
            ))),
            ComplexVal::Float(z) => Ok(Val::complex_float(Complex::with_val(prec, z))),
        },
        Val::Unc(_) => Ok(v),
        Val::Qty(mut q) => {
            q.mag = Box::new(make_inexact_val(*q.mag, prec, span)?);
            Ok(Val::Qty(q))
        }
        other => Err(Diagnostic::type_err(
            span,
            format!("'inexact' expects a number or quantity, got {}", other.type_name()),
        )),
    }
}
