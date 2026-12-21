#![forbid(unsafe_code)]

//! Core exact/MPFR/MPC arithmetic, uncertainty propagation (GUM), dimensional quantity arithmetic,
//! trig/hyperbolic (with exact special angles), roots/logs/powers, rounding, and bitwise/IEEE-754.

use crate::engine::big::ops::Pow;
use crate::engine::big::{Float, Integer, Rational};

use crate::engine::dim::{DimVec, UnitTag};
use crate::engine::limits::MAX_MPZ_BITS;
use crate::engine::span::{Diagnostic, EvalResult, Span};
use crate::engine::units::ScaleVal;
use crate::engine::value::{AngleMode, ComplexVal, MatrixVal, Quantity, UncVal, Val};

#[derive(Debug, Clone, Copy)]
pub struct NumCtx {
    pub prec: u32,
    pub exact_mode: bool,
    pub angle_mode: AngleMode,
}

// ---------------------------------------------------------------------------
// Core Arithmetic (+, -, *, /, neg) with Units, GUM Uncertainty, Complex, Vec/Mat
// ---------------------------------------------------------------------------

pub fn add_vals(a: &Val, b: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    match (a, b) {
        (Val::Vec(xs), Val::Vec(ys)) => vec_binop(xs, ys, |x, y| add_vals(x, y, ctx, span), span),
        (Val::Matrix(ma), Val::Matrix(mb)) => mat_binop(ma, mb, |x, y| add_vals(x, y, ctx, span), span),
        (Val::Date(d), Val::Qty(q)) | (Val::Qty(q), Val::Date(d)) => date_add_qty(*d, q, true, ctx, span),
        (Val::Date(d), Val::Int(n)) | (Val::Int(n), Val::Date(d)) => {
            let delta = n.to_i64().ok_or_else(|| Diagnostic::overflow(span, "Date day offset out of range"))?;
            Ok(Val::Date(d.checked_add(delta).ok_or_else(|| Diagnostic::overflow(span, "Date overflow"))?))
        }
        (Val::Date(_), other) | (other, Val::Date(_)) => Err(Diagnostic::type_err(
            span,
            format!("Cannot add date and '{}'; use a time duration (e.g. 90d, 2wk) or integer days", other.type_name()),
        )),
        (Val::Qty(qa), Val::Qty(qb)) => qty_add_sub(qa, qb, true, ctx, span),
        (Val::Qty(qa), _) | (_, Val::Qty(qa)) => Err(Diagnostic::dimension(
            span,
            format!("Incompatible units: cannot add quantity [{}] and dimensionless scalar", qa.disp_pretty),
        )),
        (Val::Unc(ua), Val::Unc(ub)) => {
            let val = Float::with_val(ctx.prec, &ua.val) + Float::with_val(ctx.prec, &ub.val);
            let err = Float::with_val(ctx.prec, &ua.err).hypot(&Float::with_val(ctx.prec, &ub.err));
            Ok(Val::Unc(Box::new(UncVal { val, err })))
        }
        (Val::Unc(ua), other) => {
            let bf = other.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected real number"))?;
            Ok(Val::Unc(Box::new(UncVal { val: Float::with_val(ctx.prec, &ua.val) + bf, err: ua.err.clone() })))
        }
        (other, Val::Unc(ub)) => add_vals(&Val::Unc(ub.clone()), other, ctx, span),
        (Val::Int(x), Val::Int(y)) => {
            let v = Val::Int(Integer::from(x + y));
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Int(x), Val::Rat(y)) => {
            let v = Val::rat_normalized(Rational::from(x.clone()) + y);
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Rat(x), Val::Int(y)) => {
            let v = Val::rat_normalized(x + Rational::from(y.clone()));
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Rat(x), Val::Rat(y)) => {
            let v = Val::rat_normalized(Rational::from(x + y));
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Complex(ca), Val::Complex(cb))
            if matches!((ca.as_ref(), cb.as_ref()), (ComplexVal::Exact(_, _), ComplexVal::Exact(_, _))) =>
        {
            let (ComplexVal::Exact(ar, ai), ComplexVal::Exact(br, bi)) = (ca.as_ref(), cb.as_ref()) else {
                unreachable!()
            };
            let v = Val::complex_exact(Rational::from(ar + br), Rational::from(ai + bi));
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Complex(ca), b) if b.is_exact() && matches!(ca.as_ref(), ComplexVal::Exact(_, _)) => {
            let ComplexVal::Exact(ar, ai) = ca.as_ref() else { unreachable!() };
            let br = b.to_rational().unwrap();
            let v = Val::complex_exact(ar + br, ai.clone());
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (a, Val::Complex(cb)) if a.is_exact() && matches!(cb.as_ref(), ComplexVal::Exact(_, _)) => {
            let ComplexVal::Exact(br, bi) = cb.as_ref() else { unreachable!() };
            let ar = a.to_rational().unwrap();
            let v = Val::complex_exact(ar + br, bi.clone());
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Complex(_), _) | (_, Val::Complex(_)) => {
            let za = a.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in '+'"))?;
            let zb = b.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in '+'"))?;
            Ok(Val::complex_float(za + zb))
        }
        _ => {
            let fa = a.to_float(ctx.prec).ok_or_else(|| {
                Diagnostic::type_err(span, format!("'+' expects numbers, got '{}' and '{}'", a.type_name(), b.type_name()))
            })?;
            let fb = b.to_float(ctx.prec).ok_or_else(|| {
                Diagnostic::type_err(span, format!("'+' expects numbers, got '{}' and '{}'", a.type_name(), b.type_name()))
            })?;
            Ok(Val::Float(fa + fb))
        }
    }
}

pub fn neg_val(a: &Val, span: Span) -> EvalResult<Val> {
    match a {
        Val::Int(x) => Ok(Val::Int(-x.clone())),
        Val::Rat(r) => Ok(Val::Rat(-r.clone())),
        Val::Float(f) => Ok(Val::Float(-f.clone())),
        Val::Complex(c) => match c.as_ref() {
            ComplexVal::Exact(re, im) => Ok(Val::complex_exact(-re.clone(), -im.clone())),
            ComplexVal::Float(z) => Ok(Val::complex_float(-z.clone())),
        },
        Val::Unc(u) => Ok(Val::Unc(Box::new(UncVal { val: -u.val.clone(), err: u.err.clone() }))),
        Val::Qty(q) => {
            if q.tag == UnitTag::TempAbs && q.disp_offset.is_some() {
                return Err(Diagnostic::dimension(
                    span,
                    "Cannot negate an absolute Celsius/Fahrenheit temperature; use delta 'dC'/'dF' or convert to K",
                ));
            }
            let mut out = q.clone();
            out.mag = Box::new(neg_val(&q.mag, span)?);
            Ok(Val::Qty(out))
        }
        Val::Vec(xs) => {
            let mut out = Vec::with_capacity(xs.len());
            for x in xs {
                out.push(neg_val(x, span)?);
            }
            Ok(Val::Vec(out))
        }
        Val::Matrix(m) => {
            let mut data = Vec::with_capacity(m.data.len());
            for x in &m.data {
                data.push(neg_val(x, span)?);
            }
            Ok(Val::Matrix(MatrixVal { rows: m.rows, cols: m.cols, data }))
        }
        _ => Err(Diagnostic::type_err(span, format!("Cannot negate '{}'", a.type_name()))),
    }
}

pub fn sub_vals(a: &Val, b: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    match (a, b) {
        (Val::Date(d1), Val::Date(d2)) => {
            let diff = d1.checked_sub(*d2).ok_or_else(|| Diagnostic::overflow(span, "Date difference overflow"))?;
            return Ok(make_days_qty(diff));
        }
        (Val::Date(d), Val::Qty(q)) => return date_add_qty(*d, q, false, ctx, span),
        (Val::Date(d), Val::Int(n)) => {
            let delta = n.to_i64().ok_or_else(|| Diagnostic::overflow(span, "Date day offset out of range"))?;
            return Ok(Val::Date(d.checked_sub(delta).ok_or_else(|| Diagnostic::overflow(span, "Date overflow"))?));
        }
        (Val::Date(_), other) | (other, Val::Date(_)) => {
            return Err(Diagnostic::type_err(
                span,
                format!("Cannot subtract '{}' with a date", other.type_name()),
            ));
        }
        (Val::Qty(qa), Val::Qty(qb)) => return qty_add_sub(qa, qb, false, ctx, span),
        _ => {}
    }
    let nb = neg_val(b, span)?;
    add_vals(a, &nb, ctx, span)
}

/// Construct an exact `Quantity` measured in days (`day`).
pub fn make_days_qty(days: i64) -> Val {
    Val::Qty(Box::new(Quantity {
        mag: Box::new(Val::Int(Integer::from(days) * Integer::from(86_400))),
        dim: DimVec::TIME,
        tag: UnitTag::None,
        disp_scale: ScaleVal::Exact(Rational::from(86_400)),
        disp_offset: None,
        disp_ascii: "day".to_string(),
        disp_pretty: "day".to_string(),
    }))
}

fn date_add_qty(days: i64, q: &Quantity, is_add: bool, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if q.dim != DimVec::TIME {
        return Err(Diagnostic::dimension(
            span,
            format!("Date arithmetic requires a Time duration (e.g. 90d, 2wk), got [{}]", q.disp_pretty),
        ));
    }
    let secs = q
        .mag
        .to_float(ctx.prec)
        .ok_or_else(|| Diagnostic::type_err(span, "Date duration must have real magnitude"))?;
    let days_f = secs.to_f64() / 86_400.0;
    if !days_f.is_finite() || days_f.abs() > 1e12 {
        return Err(Diagnostic::overflow(span, "Date duration out of supported range"));
    }
    let delta = days_f.round() as i64;
    let res = if is_add { days.checked_add(delta) } else { days.checked_sub(delta) }
        .ok_or_else(|| Diagnostic::overflow(span, "Date overflow"))?;
    Ok(Val::Date(res))
}

pub fn mul_vals(a: &Val, b: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    match (a, b) {
        (Val::Vec(_), Val::Vec(_)) => Err(Diagnostic::type_err(
            span,
            "Cannot multiply two vectors directly with '*' — use '(dot u v)' for inner product or '(map * u v)' for elementwise product",
        )),
        (Val::Matrix(ma), Val::Matrix(mb)) => crate::engine::linalg::mat_mul(ma, mb, ctx, span),
        (Val::Matrix(ma), Val::Vec(vb)) => crate::engine::linalg::mat_vec_mul(ma, vb, ctx, span),
        (Val::Vec(xs), s) | (s, Val::Vec(xs)) => {
            let mut out = Vec::with_capacity(xs.len());
            for x in xs {
                out.push(mul_vals(x, s, ctx, span)?);
            }
            Ok(Val::Vec(out))
        }
        (Val::Matrix(m), s) | (s, Val::Matrix(m)) => {
            let mut data = Vec::with_capacity(m.data.len());
            for x in &m.data {
                data.push(mul_vals(x, s, ctx, span)?);
            }
            Ok(Val::Matrix(MatrixVal { rows: m.rows, cols: m.cols, data }))
        }
        (Val::Qty(qa), Val::Qty(qb)) => qty_mul_div(qa, qb, true, ctx, span),
        (Val::Qty(qa), s) | (s, Val::Qty(qa)) => {
            if qa.tag == UnitTag::TempAbs && qa.disp_offset.is_some() {
                return Err(Diagnostic::dimension(
                    span,
                    "Cannot multiply offset temperature (°C/°F); convert with '(to T K)' or use delta 'dC'/'dF'",
                ));
            }
            let mag = mul_vals(&qa.mag, s, ctx, span)?;
            let mut out = qa.clone();
            out.mag = Box::new(mag);
            Ok(Val::Qty(out))
        }
        (Val::Unc(ua), Val::Unc(ub)) => {
            let fa = Float::with_val(ctx.prec, &ua.val);
            let fb = Float::with_val(ctx.prec, &ub.val);
            let val = Float::with_val(ctx.prec, &fa * &fb);
            let t1 = Float::with_val(ctx.prec, &fb * &ua.err);
            let t2 = Float::with_val(ctx.prec, &fa * &ub.err);
            Ok(Val::Unc(Box::new(UncVal { val, err: t1.hypot(&t2) })))
        }
        (Val::Unc(ua), other) | (other, Val::Unc(ua)) => {
            let bf = other.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected real number"))?;
            let val = Float::with_val(ctx.prec, &ua.val) * &bf;
            let err = Float::with_val(ctx.prec, &ua.err) * bf.abs();
            Ok(Val::Unc(Box::new(UncVal { val, err })))
        }
        (Val::Int(x), Val::Int(y)) => {
            if x.significant_bits().saturating_add(y.significant_bits()) > MAX_MPZ_BITS + 1 {
                return Err(Diagnostic::overflow(span, format!("Integer product exceeds {MAX_MPZ_BITS}-bit limit")));
            }
            Ok(Val::Int(Integer::from(x * y)))
        }
        (Val::Int(x), Val::Rat(y)) => {
            let v = Val::rat_normalized(Rational::from(x.clone()) * y);
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Rat(x), Val::Int(y)) => {
            let v = Val::rat_normalized(x * Rational::from(y.clone()));
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Rat(x), Val::Rat(y)) => {
            let v = Val::rat_normalized(Rational::from(x * y));
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Complex(ca), Val::Complex(cb))
            if matches!((ca.as_ref(), cb.as_ref()), (ComplexVal::Exact(_, _), ComplexVal::Exact(_, _))) =>
        {
            let (ComplexVal::Exact(ar, ai), ComplexVal::Exact(br, bi)) = (ca.as_ref(), cb.as_ref()) else {
                unreachable!()
            };
            let re = Rational::from(ar * br) - Rational::from(ai * bi);
            let im = Rational::from(ar * bi) + Rational::from(ai * br);
            let v = Val::complex_exact(re, im);
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Complex(ca), b) if b.is_exact() && matches!(ca.as_ref(), ComplexVal::Exact(_, _)) => {
            let ComplexVal::Exact(ar, ai) = ca.as_ref() else { unreachable!() };
            let br = b.to_rational().unwrap();
            let v = Val::complex_exact(Rational::from(ar * &br), Rational::from(ai * &br));
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (a, Val::Complex(cb)) if a.is_exact() && matches!(cb.as_ref(), ComplexVal::Exact(_, _)) => {
            let ComplexVal::Exact(br, bi) = cb.as_ref() else { unreachable!() };
            let ar = a.to_rational().unwrap();
            let v = Val::complex_exact(Rational::from(&ar * br), Rational::from(&ar * bi));
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Complex(_), _) | (_, Val::Complex(_)) => {
            let za = a.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in '*'"))?;
            let zb = b.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in '*'"))?;
            Ok(Val::complex_float(za * zb))
        }
        _ => {
            let fa = a.to_float(ctx.prec).ok_or_else(|| {
                Diagnostic::type_err(span, format!("'*' expects numbers, got '{}' and '{}'", a.type_name(), b.type_name()))
            })?;
            let fb = b.to_float(ctx.prec).ok_or_else(|| {
                Diagnostic::type_err(span, format!("'*' expects numbers, got '{}' and '{}'", a.type_name(), b.type_name()))
            })?;
            Ok(Val::Float(fa * fb))
        }
    }
}

pub fn div_vals(a: &Val, b: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    match (a, b) {
        (Val::Vec(xs), s) => {
            let mut out = Vec::with_capacity(xs.len());
            for x in xs {
                out.push(div_vals(x, s, ctx, span)?);
            }
            Ok(Val::Vec(out))
        }
        (Val::Matrix(m), s) => {
            let mut data = Vec::with_capacity(m.data.len());
            for x in &m.data {
                data.push(div_vals(x, s, ctx, span)?);
            }
            Ok(Val::Matrix(MatrixVal { rows: m.rows, cols: m.cols, data }))
        }
        (Val::Qty(qa), Val::Qty(qb)) => qty_mul_div(qa, qb, false, ctx, span),
        (Val::Qty(qa), s) => {
            if qa.tag == UnitTag::TempAbs && qa.disp_offset.is_some() {
                return Err(Diagnostic::dimension(
                    span,
                    "Cannot divide offset temperature (°C/°F); convert with '(to T K)' or use delta 'dC'/'dF'",
                ));
            }
            let mag = div_vals(&qa.mag, s, ctx, span)?;
            let mut out = qa.clone();
            out.mag = Box::new(mag);
            Ok(Val::Qty(out))
        }
        (s, Val::Qty(qb)) => {
            if qb.tag == UnitTag::TempAbs && qb.disp_offset.is_some() {
                return Err(Diagnostic::dimension(
                    span,
                    "Cannot divide by offset temperature (°C/°F); convert with '(to T K)' or use delta 'dC'/'dF'",
                ));
            }
            let mag = div_vals(s, &qb.mag, ctx, span)?;
            let dim = DimVec::ZERO.div(qb.dim, span)?;
            Ok(crate::engine::value::make_si_quantity(
                mag,
                dim,
                &dim.format_si_base(false),
                &dim.format_si_base(true),
            ))
        }
        (Val::Unc(ua), Val::Unc(ub)) => {
            if ub.val.is_zero() {
                return Err(Diagnostic::div_zero(span));
            }
            let fa = Float::with_val(ctx.prec, &ua.val);
            let fb = Float::with_val(ctx.prec, &ub.val);
            let val = Float::with_val(ctx.prec, &fa / &fb);
            let t1 = Float::with_val(ctx.prec, &ua.err / &fb);
            let fb2 = Float::with_val(ctx.prec, &fb * &fb);
            let t2 = Float::with_val(ctx.prec, &fa * &ub.err) / fb2;
            Ok(Val::Unc(Box::new(UncVal { val, err: t1.hypot(&t2) })))
        }
        (Val::Unc(ua), other) => {
            let bf = other.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected real number"))?;
            if bf.is_zero() {
                return Err(Diagnostic::div_zero(span));
            }
            let val = Float::with_val(ctx.prec, &ua.val) / &bf;
            let err = Float::with_val(ctx.prec, &ua.err) / bf.abs();
            Ok(Val::Unc(Box::new(UncVal { val, err })))
        }
        (other, Val::Unc(ub)) => {
            if ub.val.is_zero() {
                return Err(Diagnostic::div_zero(span));
            }
            let af = other.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected real number"))?;
            let fb = Float::with_val(ctx.prec, &ub.val);
            let val = Float::with_val(ctx.prec, &af / &fb);
            let err = (af.abs() * &ub.err) / (Float::with_val(ctx.prec, &fb * &fb));
            Ok(Val::Unc(Box::new(UncVal { val, err })))
        }
        (Val::Int(x), Val::Int(y)) => {
            if *y == 0 {
                return Err(Diagnostic::div_zero(span));
            }
            if ctx.exact_mode {
                let v = Val::rat_normalized(Rational::from((x.clone(), y.clone())));
                v.check_bit_guard(span)?;
                Ok(v)
            } else {
                Ok(Val::Float(Float::with_val(ctx.prec, x) / Float::with_val(ctx.prec, y)))
            }
        }
        (Val::Int(x), Val::Rat(y)) => {
            if *y == 0 {
                return Err(Diagnostic::div_zero(span));
            }
            if ctx.exact_mode {
                let v = Val::rat_normalized(Rational::from(x.clone()) / y);
                v.check_bit_guard(span)?;
                Ok(v)
            } else {
                Ok(Val::Float(Float::with_val(ctx.prec, x) / Float::with_val(ctx.prec, y)))
            }
        }
        (Val::Rat(x), Val::Int(y)) => {
            if *y == 0 {
                return Err(Diagnostic::div_zero(span));
            }
            if ctx.exact_mode {
                let v = Val::rat_normalized(x / Rational::from(y.clone()));
                v.check_bit_guard(span)?;
                Ok(v)
            } else {
                Ok(Val::Float(Float::with_val(ctx.prec, x) / Float::with_val(ctx.prec, y)))
            }
        }
        (Val::Rat(x), Val::Rat(y)) => {
            if *y == 0 {
                return Err(Diagnostic::div_zero(span));
            }
            if ctx.exact_mode {
                let v = Val::rat_normalized(Rational::from(x / y));
                v.check_bit_guard(span)?;
                Ok(v)
            } else {
                Ok(Val::Float(Float::with_val(ctx.prec, x) / Float::with_val(ctx.prec, y)))
            }
        }
        (Val::Complex(ca), Val::Complex(cb))
            if ctx.exact_mode
                && matches!((ca.as_ref(), cb.as_ref()), (ComplexVal::Exact(_, _), ComplexVal::Exact(_, _))) =>
        {
            let (ComplexVal::Exact(ar, ai), ComplexVal::Exact(br, bi)) = (ca.as_ref(), cb.as_ref()) else {
                unreachable!()
            };
            let norm2 = Rational::from(br * br) + Rational::from(bi * bi);
            if norm2 == 0 {
                return Err(Diagnostic::div_zero(span));
            }
            let re = (Rational::from(ar * br) + Rational::from(ai * bi)) / &norm2;
            let im = (Rational::from(ai * br) - Rational::from(ar * bi)) / &norm2;
            let v = Val::complex_exact(re, im);
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Complex(ca), b)
            if b.is_exact() && ctx.exact_mode && matches!(ca.as_ref(), ComplexVal::Exact(_, _)) =>
        {
            let ComplexVal::Exact(ar, ai) = ca.as_ref() else { unreachable!() };
            let br = b.to_rational().unwrap();
            if br == 0 {
                return Err(Diagnostic::div_zero(span));
            }
            let v = Val::complex_exact(Rational::from(ar / &br), Rational::from(ai / &br));
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (a, Val::Complex(cb))
            if a.is_exact() && ctx.exact_mode && matches!(cb.as_ref(), ComplexVal::Exact(_, _)) =>
        {
            let ComplexVal::Exact(br, bi) = cb.as_ref() else { unreachable!() };
            let ar = a.to_rational().unwrap();
            let norm2 = Rational::from(br * br) + Rational::from(bi * bi);
            if norm2 == 0 {
                return Err(Diagnostic::div_zero(span));
            }
            let re = Rational::from(&ar * br) / &norm2;
            let im = -Rational::from(&ar * bi) / &norm2;
            let v = Val::complex_exact(re, im);
            v.check_bit_guard(span)?;
            Ok(v)
        }
        (Val::Complex(_), _) | (_, Val::Complex(_)) => {
            let za = a.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in '/'"))?;
            let zb = b.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in '/'"))?;
            if zb.real().is_zero() && zb.imag().is_zero() {
                return Err(Diagnostic::div_zero(span));
            }
            Ok(Val::complex_float(za / zb))
        }
        _ => {
            let fa = a.to_float(ctx.prec).ok_or_else(|| {
                Diagnostic::type_err(span, format!("'/' expects numbers, got '{}' and '{}'", a.type_name(), b.type_name()))
            })?;
            let fb = b.to_float(ctx.prec).ok_or_else(|| {
                Diagnostic::type_err(span, format!("'/' expects numbers, got '{}' and '{}'", a.type_name(), b.type_name()))
            })?;
            if fb.is_zero() {
                return Err(Diagnostic::div_zero(span));
            }
            Ok(Val::Float(fa / fb))
        }
    }
}

fn vec_binop<F: Fn(&Val, &Val) -> EvalResult<Val>>(xs: &[Val], ys: &[Val], f: F, span: Span) -> EvalResult<Val> {
    if xs.len() != ys.len() {
        return Err(Diagnostic::shape(
            span,
            format!("Vector length mismatch: {} vs {}", xs.len(), ys.len()),
        ));
    }
    let mut out = Vec::with_capacity(xs.len());
    for (x, y) in xs.iter().zip(ys.iter()) {
        out.push(f(x, y)?);
    }
    Ok(Val::Vec(out))
}

fn mat_binop<F: Fn(&Val, &Val) -> EvalResult<Val>>(
    ma: &MatrixVal,
    mb: &MatrixVal,
    f: F,
    span: Span,
) -> EvalResult<Val> {
    if ma.rows != mb.rows || ma.cols != mb.cols {
        return Err(Diagnostic::shape(
            span,
            format!("Matrix shape mismatch: {}×{} vs {}×{}", ma.rows, ma.cols, mb.rows, mb.cols),
        ));
    }
    let mut data = Vec::with_capacity(ma.data.len());
    for (x, y) in ma.data.iter().zip(mb.data.iter()) {
        data.push(f(x, y)?);
    }
    Ok(Val::Matrix(MatrixVal { rows: ma.rows, cols: ma.cols, data }))
}

fn qty_add_sub(qa: &Quantity, qb: &Quantity, is_add: bool, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    // Allow inline `<num>m` (e.g. `45m` in `2h30m + 45m` or `45m + 2h30m`) to resolve as minutes
    // when combined with a Time quantity, while keeping explicit `(u 45 m)` strictly Length!
    let qa_owned;
    let qb_owned;
    let (qa, qb) = if qa.dim == DimVec::TIME && qb.tag == UnitTag::InlineMeterOrMin {
        qb_owned = coerce_inline_m_to_minutes(qb, ctx, span)?;
        (qa, &qb_owned)
    } else if qa.tag == UnitTag::InlineMeterOrMin && qb.dim == DimVec::TIME {
        qa_owned = coerce_inline_m_to_minutes(qa, ctx, span)?;
        (&qa_owned, qb)
    } else {
        (qa, qb)
    };

    if qa.dim != qb.dim {
        let op = if is_add { "add" } else { "subtract" };
        return Err(Diagnostic::dimension(
            span,
            format!(
                "Incompatible units: cannot {op} [{}] and [{}]",
                qa.disp_pretty, qb.disp_pretty
            ),
        ));
    }

    // Angle deg <-> rad conversion when adding/subtracting mixed angle tags
    if matches!((qa.tag, qb.tag), (UnitTag::AngleDeg, UnitTag::AngleRad) | (UnitTag::AngleRad, UnitTag::AngleDeg)) {
        let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
        let b_in_a = if qa.tag == UnitTag::AngleDeg {
            mul_vals(&qb.mag, &Val::Float(Float::with_val(ctx.prec, 180) / &pi), ctx, span)?
        } else {
            mul_vals(&qb.mag, &Val::Float(&pi / Float::with_val(ctx.prec, 180)), ctx, span)?
        };
        let mag = if is_add {
            add_vals(&qa.mag, &b_in_a, ctx, span)?
        } else {
            sub_vals(&qa.mag, &b_in_a, ctx, span)?
        };
        let mut out = qa.clone();
        out.mag = Box::new(mag);
        return Ok(Val::Qty(Box::new(out)));
    }

    // Affine temperature safety
    match (qa.tag, qb.tag, is_add) {
        (UnitTag::TempAbs, UnitTag::TempAbs, true) => {
            return Err(Diagnostic::dimension(
                span,
                "Incompatible units: cannot add two absolute temperatures (use 'dC'/'dF'/'dK' for temperature offsets)",
            ));
        }
        (UnitTag::TempAbs, UnitTag::TempAbs, false) => {
            let diff = sub_vals(&qa.mag, &qb.mag, ctx, span)?;
            let (disp_ascii, disp_pretty, disp_scale) = match qa.disp_ascii.as_str() {
                "degC" => ("dC", "Δ°C", ScaleVal::one()),
                "degF" => ("dF", "Δ°F", ScaleVal::Exact(Rational::from((5, 9)))),
                "degR" => ("dR", "Δ°R", ScaleVal::Exact(Rational::from((5, 9)))),
                _ => ("dK", "ΔK", ScaleVal::one()),
            };
            return Ok(Val::Qty(Box::new(Quantity {
                mag: Box::new(diff),
                dim: DimVec::TEMP,
                tag: UnitTag::TempDelta,
                disp_scale,
                disp_offset: None,
                disp_ascii: disp_ascii.to_string(),
                disp_pretty: disp_pretty.to_string(),
            })));
        }
        (UnitTag::TempDelta, UnitTag::TempAbs, false) => {
            return Err(Diagnostic::dimension(
                span,
                "Cannot subtract an absolute temperature from a temperature difference",
            ));
        }
        (UnitTag::TempDelta, UnitTag::TempAbs, true) => {
            let sum = add_vals(&qa.mag, &qb.mag, ctx, span)?;
            let mut out = qb.clone();
            out.mag = Box::new(sum);
            return Ok(Val::Qty(Box::new(out)));
        }
        _ => {}
    }

    let mag = if is_add {
        add_vals(&qa.mag, &qb.mag, ctx, span)?
    } else {
        sub_vals(&qa.mag, &qb.mag, ctx, span)?
    };
    let mut out = qa.clone();
    out.mag = Box::new(mag);
    Ok(Val::Qty(Box::new(out)))
}

/// Reinterpret an inline `<num>m` literal (stored as meters with `UnitTag::InlineMeterOrMin`)
/// as minutes (`min`, 60 s) when combined with a Time quantity or converted to a Time unit.
pub fn coerce_inline_m_to_minutes(q: &Quantity, ctx: NumCtx, span: Span) -> EvalResult<Quantity> {
    let mag_sec = mul_vals(&q.mag, &Val::Int(Integer::from(60)), ctx, span)?;
    Ok(Quantity {
        mag: Box::new(mag_sec),
        dim: DimVec::TIME,
        tag: UnitTag::None,
        disp_scale: ScaleVal::Exact(Rational::from(60)),
        disp_offset: None,
        disp_ascii: "min".to_string(),
        disp_pretty: "min".to_string(),
    })
}

fn qty_mul_div(qa: &Quantity, qb: &Quantity, is_mul: bool, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if (qa.tag == UnitTag::TempAbs && qa.disp_offset.is_some())
        || (qb.tag == UnitTag::TempAbs && qb.disp_offset.is_some())
    {
        return Err(Diagnostic::dimension(
            span,
            "Cannot multiply or divide offset temperature (°C/°F); convert with '(to T K)' or use delta 'dC'/'dF'",
        ));
    }

    // Convert AngleDeg to radians when combined with physical dimensions (e.g. omega * r)
    let mut mag_a = (*qa.mag).clone();
    let mut mag_b = (*qb.mag).clone();
    if qa.tag == UnitTag::AngleDeg && qb.tag != UnitTag::AngleDeg {
        let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
        mag_a = mul_vals(&mag_a, &Val::Float(pi / 180), ctx, span)?;
    }
    if qb.tag == UnitTag::AngleDeg && qa.tag != UnitTag::AngleDeg {
        let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
        mag_b = mul_vals(&mag_b, &Val::Float(pi / 180), ctx, span)?;
    }

    let mag = if is_mul {
        mul_vals(&mag_a, &mag_b, ctx, span)?
    } else {
        div_vals(&mag_a, &mag_b, ctx, span)?
    };
    let dim = if is_mul {
        qa.dim.mul(qb.dim, span)?
    } else {
        qa.dim.div(qb.dim, span)?
    };

    // Collapse dimensionless non-angle results cleanly back to plain scalars
    if dim.is_zero() {
        return Ok(mag);
    }

    let ascii = dim.format_si_base(false);
    let pretty = dim.format_si_base(true);
    Ok(crate::engine::value::make_si_quantity(mag, dim, &ascii, &pretty))
}

// ---------------------------------------------------------------------------
// Powers, Roots, Exponentials, Logs, Trig, Hyperbolic, Rounding
// ---------------------------------------------------------------------------

pub fn pow_vals(base: &Val, exp: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if let Val::Qty(q) = base {
        if q.tag == UnitTag::TempAbs && q.disp_offset.is_some() {
            return Err(Diagnostic::dimension(
                span,
                "Cannot raise offset temperature (°C/°F) to a power; convert to K first",
            ));
        }
        if matches!(exp, Val::Qty(_)) {
            return Err(Diagnostic::dimension(span, "Exponent must be dimensionless"));
        }
        let r = exp.to_rational().ok_or_else(|| {
            Diagnostic::dimension(span, "Unit exponent must be an exact integer or rational")
        })?;
        let num = r.numer().to_i32().ok_or_else(|| Diagnostic::overflow(span, "Unit exponent too large"))?;
        let den = r.denom().to_i32().ok_or_else(|| Diagnostic::overflow(span, "Unit exponent too large"))?;
        let new_dim = q.dim.pow_rat(num, den, span)?;
        let new_mag = pow_vals(&q.mag, exp, ctx, span)?;
        if new_dim.is_zero() {
            return Ok(new_mag);
        }
        return Ok(crate::engine::value::make_si_quantity(
            new_mag,
            new_dim,
            &new_dim.format_si_base(false),
            &new_dim.format_si_base(true),
        ));
    }

    if let Val::Unc(u) = base {
        let e = exp.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected real exponent"))?;
        let x = Float::with_val(ctx.prec, &u.val);
        let val = x.clone().pow(&e);
        let deriv = e.clone() * x.pow(Float::with_val(ctx.prec, &e - 1));
        let err = deriv.abs() * &u.err;
        return Ok(Val::Unc(Box::new(UncVal { val, err })));
    }

    // Exact exponent 0
    if matches!(exp, Val::Int(n) if *n == 0) {
        return Ok(if base.is_exact() {
            Val::Int(Integer::from(1))
        } else {
            Val::Float(Float::with_val(ctx.prec, 1))
        });
    }

    // Exact integer exponent on exact base
    if let Val::Int(e) = exp
        && base.is_exact()
    {
        let e_i32 = e.to_i32().ok_or_else(|| Diagnostic::overflow(span, "Exponent out of range"))?;
        return pow_exact_int(base, e_i32, ctx, span);
    }

    // Exact rational exponent `p/q` when base is an exact perfect q-th power
    if let Val::Rat(r) = exp
        && base.is_exact()
        && base.is_real()
        && let (Some(p), Some(q)) = (r.numer().to_i32(), r.denom().to_u32())
        && q <= 64
        && let Some(exact_root) = try_exact_rat_root(base, q)
    {
        return pow_exact_int(&exact_root, p, ctx, span);
    }

    // Complex or negative base with fractional exponent -> principal branch in `rug::Complex`
    let needs_complex = matches!(base, Val::Complex(_))
        || matches!(exp, Val::Complex(_))
        || (base.to_float(ctx.prec).is_some_and(|f| f.is_sign_negative() && !f.is_zero())
            && !matches!(exp, Val::Int(_)));

    if needs_complex {
        let zb = base.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in 'expt'"))?;
        let ze = exp.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in 'expt'"))?;
        if zb.real().is_zero() && zb.imag().is_zero() && ze.real().is_sign_negative() {
            return Err(Diagnostic::div_zero(span));
        }
        return Ok(Val::complex_float(zb.pow(ze)));
    }

    let fb = base.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in 'expt'"))?;
    let fe = exp.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in 'expt'"))?;
    if fb.is_zero() && fe.is_sign_negative() {
        return Err(Diagnostic::div_zero(span));
    }
    Ok(Val::Float(fb.pow(fe)))
}

fn pow_exact_int(base: &Val, exp: i32, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if exp == 0 {
        return Ok(Val::Int(Integer::from(1)));
    }
    match base {
        Val::Int(n) => {
            if *n == 0 {
                if exp < 0 {
                    return Err(Diagnostic::div_zero(span));
                }
                return Ok(Val::Int(Integer::from(0)));
            }
            let abs_e = exp.unsigned_abs();
            let bits = n.significant_bits().saturating_mul(abs_e);
            if *n != 1 && *n != -1 && bits > MAX_MPZ_BITS + 16 {
                return Err(Diagnostic::overflow(
                    span,
                    format!("Exact power exceeds {MAX_MPZ_BITS}-bit limit (use '(inexact ...)')"),
                ));
            }
            let p = n.clone().pow(abs_e);
            if exp > 0 {
                Ok(Val::Int(p))
            } else {
                Ok(Val::rat_normalized(Rational::from((Integer::from(1), p))))
            }
        }
        Val::Rat(r) => {
            if *r == 0 {
                if exp < 0 {
                    return Err(Diagnostic::div_zero(span));
                }
                return Ok(Val::Int(Integer::from(0)));
            }
            let abs_e = exp.unsigned_abs();
            let max_bits = r.numer().significant_bits().max(r.denom().significant_bits());
            if max_bits.saturating_mul(abs_e) > MAX_MPZ_BITS + 16 {
                return Err(Diagnostic::overflow(
                    span,
                    format!("Exact rational power exceeds {MAX_MPZ_BITS}-bit limit"),
                ));
            }
            let (n, d) = if exp > 0 {
                (r.numer().clone().pow(abs_e), r.denom().clone().pow(abs_e))
            } else {
                (r.denom().clone().pow(abs_e), r.numer().clone().pow(abs_e))
            };
            Ok(Val::rat_normalized(Rational::from((n, d))))
        }
        Val::Complex(c) if matches!(c.as_ref(), ComplexVal::Exact(_, _)) => {
            let mut acc = Val::Int(Integer::from(1));
            let mut b = if exp < 0 {
                div_vals(&Val::Int(Integer::from(1)), base, ctx, span)?
            } else {
                base.clone()
            };
            let mut e = exp.unsigned_abs();
            while e > 0 {
                if (e & 1) == 1 {
                    acc = mul_vals(&acc, &b, ctx, span)?;
                }
                e >>= 1;
                if e > 0 {
                    b = mul_vals(&b, &b, ctx, span)?;
                }
            }
            Ok(acc)
        }
        _ => Err(Diagnostic::type_err(span, "Expected exact value")),
    }
}

fn try_exact_rat_root(v: &Val, q: u32) -> Option<Val> {
    let r = v.to_rational()?;
    if r < 0 {
        if q == 2 {
            let abs_r = -r;
            return try_exact_pos_rat_root(&abs_r, 2)
                .map(|root| Val::complex_exact(Rational::from(0), root));
        }
        if q % 2 == 1 {
            let abs_r = -r;
            if let Some(root) = try_exact_pos_rat_root(&abs_r, q) {
                return Some(Val::rat_normalized(-root));
            }
        }
        return None;
    }
    try_exact_pos_rat_root(&r, q).map(Val::rat_normalized)
}

fn try_exact_pos_rat_root(r: &Rational, q: u32) -> Option<Rational> {
    let n = r.numer().clone();
    let d = r.denom().clone();
    let (nr, nrem) = n.root_rem(Integer::new(), q);
    if nrem != 0 {
        return None;
    }
    let (dr, drem) = d.root_rem(Integer::new(), q);
    if drem != 0 {
        return None;
    }
    Some(Rational::from((nr, dr)))
}

pub fn sqrt_val(v: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if let Val::Qty(_) = v {
        return pow_vals(v, &Val::Rat(Rational::from((1, 2))), ctx, span);
    }
    if let Val::Unc(u) = v {
        if u.val.is_sign_negative() {
            return Err(Diagnostic::domain(span, "'sqrt' of negative uncertainty value is undefined"));
        }
        let val = Float::with_val(ctx.prec, &u.val).sqrt();
        let err = if val.is_zero() {
            Float::with_val(ctx.prec, 0)
        } else {
            Float::with_val(ctx.prec, &u.err) / (Float::with_val(ctx.prec, 2) * &val)
        };
        return Ok(Val::Unc(Box::new(UncVal { val, err })));
    }
    if v.is_exact() && v.is_real()
        && let Some(exact) = try_exact_rat_root(v, 2)
    {
        return Ok(exact);
    }
    if matches!(v, Val::Complex(_))
        || v.to_float(ctx.prec).is_some_and(|f| f.is_sign_negative() && !f.is_zero())
    {
        let z = v.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in 'sqrt'"))?;
        return Ok(Val::complex_float(z.sqrt()));
    }
    let f = v.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in 'sqrt'"))?;
    Ok(Val::Float(f.sqrt()))
}

pub fn cbrt_val(v: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if let Val::Qty(_) = v {
        return pow_vals(v, &Val::Rat(Rational::from((1, 3))), ctx, span);
    }
    if v.is_exact() && v.is_real()
        && let Some(exact) = try_exact_rat_root(v, 3)
    {
        return Ok(exact);
    }
    if matches!(v, Val::Complex(_)) {
        return pow_vals(v, &Val::Rat(Rational::from((1, 3))), ctx, span);
    }
    let f = v.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in 'cbrt'"))?;
    Ok(Val::Float(f.cbrt()))
}

pub fn abs_val(v: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    match v {
        Val::Int(n) => Ok(Val::Int(n.clone().abs())),
        Val::Rat(r) => Ok(Val::Rat(r.clone().abs())),
        Val::Float(f) => Ok(Val::Float(f.clone().abs())),
        Val::Unc(u) => Ok(Val::Unc(Box::new(UncVal { val: u.val.clone().abs(), err: u.err.clone() }))),
        Val::Complex(c) => match c.as_ref() {
            ComplexVal::Exact(re, im) => {
                let norm2 = Rational::from(re * re) + Rational::from(im * im);
                if let Some(root) = try_exact_pos_rat_root(&norm2, 2) {
                    Ok(Val::rat_normalized(root))
                } else {
                    Ok(Val::Float(Float::with_val(ctx.prec, norm2).sqrt()))
                }
            }
            ComplexVal::Float(z) => Ok(Val::Float(z.clone().abs().real().clone())),
        },
        Val::Qty(q) => {
            let mut out = q.clone();
            out.mag = Box::new(abs_val(&q.mag, ctx, span)?);
            Ok(Val::Qty(out))
        }
        _ => Err(Diagnostic::type_err(span, format!("'abs' expects a number or quantity, got '{}'", v.type_name()))),
    }
}

pub fn exp_val(v: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if matches!(v, Val::Int(n) if *n == 0) {
        return Ok(Val::Int(Integer::from(1)));
    }
    if let Val::Unc(u) = v {
        let val = Float::with_val(ctx.prec, &u.val).exp();
        let err = Float::with_val(ctx.prec, &val) * &u.err;
        return Ok(Val::Unc(Box::new(UncVal { val, err })));
    }
    if matches!(v, Val::Complex(_)) {
        let z = v.to_complex(ctx.prec).unwrap();
        return Ok(Val::complex_float(z.exp()));
    }
    let f = v.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in 'exp'"))?;
    Ok(Val::Float(f.exp()))
}

pub fn ln_val(v: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if matches!(v, Val::Int(n) if *n == 1) {
        return Ok(Val::Int(Integer::from(0)));
    }
    if let Val::Unc(u) = v {
        if u.val <= 0 {
            return Err(Diagnostic::domain(span, "'ln' requires a positive value"));
        }
        let val = Float::with_val(ctx.prec, &u.val).ln();
        let err = Float::with_val(ctx.prec, &u.err) / Float::with_val(ctx.prec, &u.val).abs();
        return Ok(Val::Unc(Box::new(UncVal { val, err })));
    }
    if matches!(v, Val::Complex(_))
        || v.to_float(ctx.prec).is_some_and(|f| f.is_sign_negative() && !f.is_zero())
    {
        let z = v.to_complex(ctx.prec).unwrap();
        if z.real().is_zero() && z.imag().is_zero() {
            return Err(Diagnostic::domain(span, "'ln' of 0 is undefined"));
        }
        return Ok(Val::complex_float(z.ln()));
    }
    let f = v.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "Expected number in 'ln'"))?;
    if f.is_zero() {
        return Err(Diagnostic::domain(span, "'ln' of 0 is undefined"));
    }
    Ok(Val::Float(f.ln()))
}

/// Trig evaluator handling exact special angles (multiples of 30°, 45°, 90°),
/// `ANGLE_DEG`/`ANGLE_RAD` quantities (overriding global Rad/Deg mode), GUM uncertainties, and Complex!
pub fn trig_val(op: &str, v: &Val, force_deg: bool, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    // Unwrap angular Quantity
    let (inner, use_deg) = match v {
        Val::Qty(q) if q.tag == UnitTag::AngleDeg => (q.mag.as_ref(), true),
        Val::Qty(q) if q.tag == UnitTag::AngleRad => (q.mag.as_ref(), false),
        Val::Qty(q) => {
            return Err(Diagnostic::dimension(
                span,
                format!("'{op}' expects a dimensionless angle or angular unit (rad/deg), got [{}]", q.disp_pretty),
            ));
        }
        _ => (v, force_deg || ctx.angle_mode == AngleMode::Deg),
    };

    // Exact special angles in degrees
    if use_deg && inner.is_exact() && inner.is_real()
        && let Some(exact) = try_exact_deg_trig(op, &inner.to_rational().unwrap(), span)?
    {
        return Ok(exact);
    }

    // Exact 0 in radians
    if !use_deg && matches!(inner, Val::Int(n) if *n == 0) {
        match op {
            "sin" | "tan" => return Ok(Val::Int(Integer::from(0))),
            "cos" => return Ok(Val::Int(Integer::from(1))),
            _ => {}
        }
    }

    // GUM uncertainty propagation
    if let Val::Unc(u) = inner {
        let scale = if use_deg {
            Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi) / 180
        } else {
            Float::with_val(ctx.prec, 1)
        };
        let x = Float::with_val(ctx.prec, &u.val) * &scale;
        let dx = Float::with_val(ctx.prec, &u.err) * &scale;
        let (val, deriv) = match op {
            "sin" => (x.clone().sin(), x.cos()),
            "cos" => (x.clone().cos(), -x.sin()),
            "tan" => {
                let c = x.clone().cos();
                if c.is_zero() {
                    return Err(Diagnostic::domain(span, "'tan' pole encountered"));
                }
                (x.tan(), Float::with_val(ctx.prec, 1) / (Float::with_val(ctx.prec, &c * &c)))
            }
            _ => return Err(Diagnostic::domain(span, format!("Uncertainty not supported for '{op}'"))),
        };
        return Ok(Val::Unc(Box::new(UncVal { val, err: deriv.abs() * dx })));
    }

    // Complex trig via `rug::Complex`
    if matches!(inner, Val::Complex(_)) {
        let mut z = inner.to_complex(ctx.prec).unwrap();
        if use_deg {
            let factor = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi) / 180;
            z *= factor;
        }
        let res = match op {
            "sin" => z.sin(),
            "cos" => z.cos(),
            "tan" => z.tan(),
            _ => return Err(Diagnostic::domain(span, format!("Unknown trig op '{op}'"))),
        };
        return Ok(Val::complex_float(res));
    }

    let f = inner.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, format!("'{op}' expects a number")))?;
    let res = if use_deg {
        match op {
            "sin" => f.sin_u(360),
            "cos" => f.cos_u(360),
            "tan" => {
                // Check exact odd multiple of 90 degrees
                let rem = Float::with_val(ctx.prec, &f / 90);
                if rem.is_integer() && (rem.to_integer().is_some_and(|n| n.is_odd())) {
                    return Err(Diagnostic::domain(span, "'tan' is undefined at odd multiples of 90°"));
                }
                f.tan_u(360)
            }
            _ => return Err(Diagnostic::domain(span, format!("Unknown trig op '{op}'"))),
        }
    } else {
        match op {
            "sin" => f.sin(),
            "cos" => f.cos(),
            "tan" => f.tan(),
            _ => return Err(Diagnostic::domain(span, format!("Unknown trig op '{op}'"))),
        }
    };
    Ok(Val::Float(res))
}

fn try_exact_deg_trig(op: &str, deg: &Rational, span: Span) -> EvalResult<Option<Val>> {
    if *deg.denom() != 1 {
        return Ok(None);
    }
    let m = (deg.numer() % Integer::from(360)).to_i32().unwrap_or(0).rem_euclid(360);
    match op {
        "sin" => match m {
            0 | 180 => Ok(Some(Val::Int(Integer::from(0)))),
            90 => Ok(Some(Val::Int(Integer::from(1)))),
            270 => Ok(Some(Val::Int(Integer::from(-1)))),
            30 | 150 => Ok(Some(Val::Rat(Rational::from((1, 2))))),
            210 | 330 => Ok(Some(Val::Rat(Rational::from((-1, 2))))),
            _ => Ok(None),
        },
        "cos" => match m {
            90 | 270 => Ok(Some(Val::Int(Integer::from(0)))),
            0 => Ok(Some(Val::Int(Integer::from(1)))),
            180 => Ok(Some(Val::Int(Integer::from(-1)))),
            60 | 300 => Ok(Some(Val::Rat(Rational::from((1, 2))))),
            120 | 240 => Ok(Some(Val::Rat(Rational::from((-1, 2))))),
            _ => Ok(None),
        },
        "tan" => match m {
            0 | 180 => Ok(Some(Val::Int(Integer::from(0)))),
            45 | 225 => Ok(Some(Val::Int(Integer::from(1)))),
            135 | 315 => Ok(Some(Val::Int(Integer::from(-1)))),
            90 | 270 => Err(Diagnostic::domain(span, "'tan' is undefined at odd multiples of 90°")),
            _ => Ok(None),
        },
        _ => Ok(None),
    }
}

pub fn inv_trig_val(op: &str, v: &Val, force_deg: bool, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    let use_deg = force_deg || ctx.angle_mode == AngleMode::Deg;
    let needs_complex = matches!(v, Val::Complex(_))
        || (matches!(op, "asin" | "acos")
            && v.to_float(ctx.prec).is_some_and(|f| f.clone().abs() > 1));

    if needs_complex {
        let z = v.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, format!("'{op}' expects a number")))?;
        let mut res = match op {
            "asin" => z.asin(),
            "acos" => z.acos(),
            "atan" => z.atan(),
            _ => return Err(Diagnostic::domain(span, format!("Unknown inverse trig op '{op}'"))),
        };
        if use_deg {
            let factor = Float::with_val(ctx.prec, 180) / Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
            res *= factor;
        }
        return Ok(Val::complex_float(res));
    }

    let f = v.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, format!("'{op}' expects a number")))?;
    let res = if use_deg {
        match op {
            "asin" => f.asin_u(360),
            "acos" => f.acos_u(360),
            "atan" => f.atan_u(360),
            _ => return Err(Diagnostic::domain(span, format!("Unknown inverse trig op '{op}'"))),
        }
    } else {
        match op {
            "asin" => f.asin(),
            "acos" => f.acos(),
            "atan" => f.atan(),
            _ => return Err(Diagnostic::domain(span, format!("Unknown inverse trig op '{op}'"))),
        }
    };
    Ok(Val::Float(res))
}

pub fn round_int_val(op: &str, v: &Val, span: Span) -> EvalResult<Val> {
    match v {
        Val::Int(n) => Ok(Val::Int(n.clone())),
        Val::Rat(r) => {
            let res = match op {
                "floor" => r.clone().floor(),
                "ceil" => r.clone().ceil(),
                "trunc" => r.clone().trunc(),
                "round" => r.clone().round(),
                _ => return Err(Diagnostic::domain(span, format!("Unknown rounding op '{op}'"))),
            };
            Ok(Val::Int(res.numer().clone()))
        }
        Val::Float(f) => {
            if !f.is_finite() {
                return Err(Diagnostic::domain(span, format!("'{op}' requires a finite real number")));
            }
            let r = match op {
                "floor" => f.clone().floor(),
                "ceil" => f.clone().ceil(),
                "trunc" => f.clone().trunc(),
                "round" => f.clone().round_even(),
                _ => return Err(Diagnostic::domain(span, format!("Unknown rounding op '{op}'"))),
            };
            let n = r.to_integer().ok_or_else(|| Diagnostic::domain(span, "Cannot convert float to integer"))?;
            Ok(Val::Int(n))
        }
        Val::Qty(q) => {
            let mut out = q.clone();
            out.mag = Box::new(round_int_val(op, &q.mag, span)?);
            Ok(Val::Qty(out))
        }
        _ => Err(Diagnostic::type_err(span, format!("'{op}' expects a finite real number, got '{}'", v.type_name()))),
    }
}

/// Rationalize float `x` within tolerance `tol` via bounded Stern-Brocot / continued fraction.
pub fn rationalize_float(x: &Float, tol: &Float, prec: u32, span: Span) -> EvalResult<Val> {
    if !x.is_finite() {
        return Err(Diagnostic::domain(span, "'rationalize' requires a finite number"));
    }
    let neg = x.is_sign_negative();
    let ax = x.clone().abs();
    let atol = tol.clone().abs();
    let mut rem = ax.clone();
    let mut p0 = Integer::from(0);
    let mut p1 = Integer::from(1);
    let mut q0 = Integer::from(1);
    let mut q1 = Integer::from(0);

    for _ in 0..128 {
        let a = rem.clone().floor().to_integer().unwrap_or_default();
        let p2 = Integer::from(&a * &p1) + &p0;
        let q2 = Integer::from(&a * &q1) + &q0;
        let approx = Float::with_val(prec, &p2) / Float::with_val(prec, &q2);
        let diff = (Float::with_val(prec, &ax) - approx).abs();
        p0 = p1;
        p1 = p2;
        q0 = q1;
        q1 = q2;
        if diff <= atol {
            break;
        }
        let frac = rem - Float::with_val(prec, &a);
        if frac.is_zero() {
            break;
        }
        rem = Float::with_val(prec, 1) / frac;
    }

    let mut r = Rational::from((p1, q1));
    if neg {
        r = -r;
    }
    Ok(Val::rat_normalized(r))
}

/// Convert float to IEEE-754 unsigned integer bit pattern (`'f64`, `'f32`, `'f16`).
pub fn ieee754_bits(x: &Float, fmt: &str, span: Span) -> EvalResult<Val> {
    match fmt {
        "f64" => Ok(Val::Int(Integer::from(x.to_f64().to_bits()))),
        "f32" => Ok(Val::Int(Integer::from(x.to_f32().to_bits()))),
        "f16" => Ok(Val::Int(Integer::from(f32_to_f16_bits(x.to_f32())))),
        _ => Err(Diagnostic::domain(span, format!("Unsupported IEEE-754 format '{fmt}' (use 'f64, 'f32, or 'f16)"))),
    }
}

pub fn bits_to_ieee754(bits: &Integer, fmt: &str, prec: u32, span: Span) -> EvalResult<Val> {
    match fmt {
        "f64" => {
            let u = bits.to_u64().ok_or_else(|| Diagnostic::domain(span, "'f64' bits must fit in unsigned 64-bit integer"))?;
            Ok(Val::Float(Float::with_val(prec, f64::from_bits(u))))
        }
        "f32" => {
            let u = bits.to_u32().ok_or_else(|| Diagnostic::domain(span, "'f32' bits must fit in unsigned 32-bit integer"))?;
            Ok(Val::Float(Float::with_val(prec, f32::from_bits(u))))
        }
        "f16" => {
            let u = bits.to_u16().ok_or_else(|| Diagnostic::domain(span, "'f16' bits must fit in unsigned 16-bit integer"))?;
            Ok(Val::Float(Float::with_val(prec, f16_bits_to_f32(u))))
        }
        _ => Err(Diagnostic::domain(span, format!("Unsupported IEEE-754 format '{fmt}' (use 'f64, 'f32, or 'f16)"))),
    }
}

fn f32_to_f16_bits(v: f32) -> u16 {
    let b = v.to_bits();
    let sign = ((b >> 16) & 0x8000) as u16;
    let exp = ((b >> 23) & 0xFF) as i32 - 127 + 15;
    let frac = b & 0x007F_FFFF;
    if exp <= 0 {
        if exp < -10 {
            return sign;
        }
        let m = (frac | 0x0080_0000) >> (14 - exp);
        sign | (m as u16)
    } else if exp >= 31 {
        if ((b >> 23) & 0xFF) == 0xFF && frac != 0 {
            sign | 0x7E00 | ((frac >> 13) as u16)
        } else {
            sign | 0x7C00
        }
    } else {
        sign | ((exp as u16) << 10) | ((frac >> 13) as u16)
    }
}

fn f16_bits_to_f32(h: u16) -> f32 {
    let sign = u32::from(h & 0x8000) << 16;
    let exp = u32::from((h >> 10) & 0x1F);
    let frac = u32::from(h & 0x03FF);
    let bits = if exp == 0 {
        if frac == 0 {
            sign
        } else {
            let mut m = frac;
            let mut e = 127 - 14;
            while (m & 0x0400) == 0 {
                m <<= 1;
                e -= 1;
            }
            m &= 0x03FF;
            sign | (e << 23) | (m << 13)
        }
    } else if exp == 31 {
        sign | 0x7F80_0000 | (frac << 13)
    } else {
        sign | ((exp + 127 - 15) << 23) | (frac << 13)
    };
    f32::from_bits(bits)
}
