#![forbid(unsafe_code)]

//! Iterative polynomial root finder (`poly-roots [a_n ... a_1 a_0]`, descending powers):
//! exact closed form for deg 1–2, iterative Aberth-Ehrlich in `rug::Complex` for deg 3–32.

use std::cmp::Ordering;

use crate::engine::big::{Complex, Float, Integer};

use crate::engine::limits::{MAX_ABERTH_ITERS, MAX_POLY_DEG};
use crate::engine::num::{NumCtx, add_vals, div_vals, mul_vals, neg_val, sqrt_val, sub_vals};
use crate::engine::span::{Diagnostic, EvalResult, Span};
use crate::engine::value::Val;

pub fn poly_roots(coeffs: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Vec<Val>> {
    // Strip leading zeros
    let mut start = 0usize;
    while start < coeffs.len() && is_zero_val(&coeffs[start]) {
        start += 1;
    }
    let trimmed = &coeffs[start..];
    if trimmed.len() <= 1 {
        return Ok(Vec::new());
    }
    let deg = trimmed.len() - 1;
    if deg > MAX_POLY_DEG {
        return Err(Diagnostic::overflow(
            span,
            format!("Polynomial degree {deg} exceeds cap of {MAX_POLY_DEG}"),
        ));
    }

    // Degree 1: a*x + b = 0 -> -b/a
    if deg == 1 {
        let neg_b = neg_val(&trimmed[1], span)?;
        return Ok(vec![div_vals(&neg_b, &trimmed[0], ctx, span)?]);
    }

    // Degree 2: a*x^2 + b*x + c = 0 (exact when sqrt(disc) is exact!)
    if deg == 2 {
        let a = &trimmed[0];
        let b = &trimmed[1];
        let c = &trimmed[2];
        let b2 = mul_vals(b, b, ctx, span)?;
        let four_ac = mul_vals(&Val::Int(Integer::from(4)), &mul_vals(a, c, ctx, span)?, ctx, span)?;
        let disc = sub_vals(&b2, &four_ac, ctx, span)?;
        let sd = sqrt_val(&disc, ctx, span)?;
        let neg_b = neg_val(b, span)?;
        let two_a = mul_vals(&Val::Int(Integer::from(2)), a, ctx, span)?;
        let r1 = div_vals(&sub_vals(&neg_b, &sd, ctx, span)?, &two_a, ctx, span)?;
        let r2 = div_vals(&add_vals(&neg_b, &sd, ctx, span)?, &two_a, ctx, span)?;
        return Ok(vec![r1, r2]);
    }

    // Strip exact trailing zeros (roots at 0)
    let mut zero_roots = 0usize;
    let mut end = trimmed.len();
    while end > 1 && is_zero_val(&trimmed[end - 1]) {
        zero_roots += 1;
        end -= 1;
    }
    let core = &trimmed[..end];
    let core_deg = core.len() - 1;

    let mut out = vec![Val::Int(Integer::from(0)); zero_roots];
    if core_deg == 0 {
        return Ok(out);
    }
    if core_deg <= 2 {
        out.extend(poly_roots(core, ctx, span)?);
        return Ok(out);
    }

    let wp = ctx.prec.saturating_add(32);
    let all_real = core.iter().all(Val::is_real);
    let mut p: Vec<Complex> = Vec::with_capacity(core.len());
    for c in core {
        p.push(c.to_complex(wp).ok_or_else(|| Diagnostic::type_err(span, "'poly-roots' expects numeric coefficients"))?);
    }
    // Normalize to monic
    let lead = p[0].clone();
    for c in &mut p {
        *c /= &lead;
    }

    // Cauchy radius bound `1 + max |a_k|`
    let mut max_c = Float::with_val(wp, 0);
    for c in p.iter().skip(1) {
        let a = c.clone().abs().real().clone();
        if a > max_c { max_c = a; }
    }
    let radius = Float::with_val(wp, 1) + max_c;

    // Asymmetric circle initialization (prevents symmetric stagnation)
    let two_pi = Float::with_val(wp, 2) * Float::with_val(wp, crate::engine::big::float::Constant::Pi);
    let mut roots = Vec::with_capacity(core_deg);
    for k in 0..core_deg {
        let theta = (Float::with_val(wp, &two_pi * (k as u32)) / (core_deg as u32)) + Float::with_val(wp, 0.123_456_7);
        roots.push(Complex::with_val(wp, (&radius * theta.clone().cos(), &radius * theta.sin())));
    }

    let tol = Float::with_val(wp, 1) >> (ctx.prec as i32 + 8);

    // Aberth-Ehrlich iteration
    for _ in 0..MAX_ABERTH_ITERS {
        let mut max_step = Float::with_val(wp, 0);
        for k in 0..core_deg {
            let z = roots[k].clone();
            // Horner evaluate p(z) and p'(z)
            let mut pv = p[0].clone();
            let mut dpv = Complex::with_val(wp, (0, 0));
            for coeff in p.iter().skip(1) {
                dpv = dpv * &z + &pv;
                pv = pv * &z + coeff;
            }
            if pv.clone().abs().real() <= &tol {
                continue;
            }
            if dpv.real().is_zero() && dpv.imag().is_zero() {
                continue;
            }
            let newton = pv / dpv;
            let mut sum = Complex::with_val(wp, (0, 0));
            for (j, rj) in roots.iter().enumerate() {
                if j == k { continue; }
                let diff = Complex::with_val(wp, &z - rj);
                if !diff.real().is_zero() || !diff.imag().is_zero() {
                    sum += Complex::with_val(wp, (1, 0)) / diff;
                }
            }
            let denom = Complex::with_val(wp, (1, 0)) - Complex::with_val(wp, &newton * &sum);
            if denom.real().is_zero() && denom.imag().is_zero() {
                continue;
            }
            let w = newton / denom;
            let step_mag = w.clone().abs().real().clone();
            if step_mag > max_step { max_step = step_mag; }
            roots[k] -= w;
        }
        if max_step <= tol {
            break;
        }
    }

    let snap_eps = Float::with_val(ctx.prec, 1) >> (ctx.prec as i32 - 32);
    let mut converted: Vec<Complex> = roots
        .into_iter()
        .map(|z| {
            let re = Float::with_val(ctx.prec, z.real());
            let mut im = Float::with_val(ctx.prec, z.imag());
            if all_real && im.clone().abs() <= Float::with_val(ctx.prec, &snap_eps * re.clone().abs().max(&Float::with_val(ctx.prec, 1))) {
                im = Float::with_val(ctx.prec, 0);
            }
            Complex::with_val(ctx.prec, (re, im))
        })
        .collect();

    // Deterministic sort: real roots first ascending, then complex by (re, im)
    converted.sort_by(|a, b| {
        let a_real = a.imag().is_zero();
        let b_real = b.imag().is_zero();
        match (a_real, b_real) {
            (true, false) => Ordering::Less,
            (false, true) => Ordering::Greater,
            _ => a
                .real()
                .partial_cmp(b.real())
                .unwrap_or(Ordering::Equal)
                .then_with(|| a.imag().partial_cmp(b.imag()).unwrap_or(Ordering::Equal)),
        }
    });

    for z in converted {
        if z.imag().is_zero() {
            out.push(Val::Float(z.real().clone()));
        } else {
            out.push(Val::complex_float(z));
        }
    }
    Ok(out)
}

fn is_zero_val(v: &Val) -> bool {
    match v {
        Val::Int(n) => *n == 0,
        Val::Rat(r) => *r == 0,
        Val::Float(f) => f.is_zero(),
        Val::Complex(c) => match c.as_ref() {
            crate::engine::value::ComplexVal::Exact(re, im) => *re == 0 && *im == 0,
            crate::engine::value::ComplexVal::Float(z) => z.real().is_zero() && z.imag().is_zero(),
        },
        _ => false,
    }
}
