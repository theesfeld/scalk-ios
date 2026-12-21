#![forbid(unsafe_code)]

//! Iterative bounded linear algebra (`MAX_MATRIX_DIM = 64`):
//! `dot`, `cross`, `norm`, `mat-mul`, `transpose`, `trace`, `eye`, `det`, `inv`, `solve`,
//! `rank`, `rref`, `lu`, `qr` (Householder), `chol`, `eig` (Jacobi symmetric + Hessenberg/QR),
//! and `svd` (one-sided Jacobi).

use crate::engine::big::ops::Pow;
use crate::engine::big::{Complex, Float, Integer, Rational};

use crate::engine::limits::{MAX_JACOBI_SWEEPS, MAX_MATRIX_DIM};
use crate::engine::num::{NumCtx, add_vals, mul_vals, sub_vals};
use crate::engine::span::{Diagnostic, EvalResult, Span};
use crate::engine::value::{ComplexVal, MatrixVal, Val};

pub fn make_matrix(rows: usize, cols: usize, data: Vec<Val>, span: Span) -> EvalResult<MatrixVal> {
    if rows == 0 || cols == 0 || rows > MAX_MATRIX_DIM || cols > MAX_MATRIX_DIM {
        return Err(Diagnostic::shape(
            span,
            format!("Matrix dimensions {rows}×{cols} must be in 1..={MAX_MATRIX_DIM}"),
        ));
    }
    if data.len() != rows * cols {
        return Err(Diagnostic::shape(span, "Matrix element count does not match rows × cols"));
    }
    Ok(MatrixVal { rows, cols, data })
}

pub fn mat_mul(a: &MatrixVal, b: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if a.cols != b.rows {
        return Err(Diagnostic::shape(
            span,
            format!("Cannot multiply {}×{} matrix by {}×{} matrix", a.rows, a.cols, b.rows, b.cols),
        ));
    }
    let mut data = Vec::with_capacity(a.rows * b.cols);
    for r in 0..a.rows {
        for c in 0..b.cols {
            let mut sum = Val::Int(Integer::from(0));
            for k in 0..a.cols {
                let prod = mul_vals(&a.data[r * a.cols + k], &b.data[k * b.cols + c], ctx, span)?;
                sum = add_vals(&sum, &prod, ctx, span)?;
            }
            data.push(sum);
        }
    }
    Ok(Val::Matrix(MatrixVal { rows: a.rows, cols: b.cols, data }))
}

pub fn mat_vec_mul(a: &MatrixVal, v: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if a.cols != v.len() {
        return Err(Diagnostic::shape(
            span,
            format!("Cannot multiply {}×{} matrix by {}-element vector", a.rows, a.cols, v.len()),
        ));
    }
    let mut out = Vec::with_capacity(a.rows);
    for r in 0..a.rows {
        let mut sum = Val::Int(Integer::from(0));
        for k in 0..a.cols {
            let prod = mul_vals(&a.data[r * a.cols + k], &v[k], ctx, span)?;
            sum = add_vals(&sum, &prod, ctx, span)?;
        }
        out.push(sum);
    }
    Ok(Val::Vec(out))
}

pub fn dot_product(u: &[Val], v: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if u.len() != v.len() {
        return Err(Diagnostic::shape(span, format!("'dot' vector length mismatch: {} vs {}", u.len(), v.len())));
    }
    let mut sum = Val::Int(Integer::from(0));
    for (x, y) in u.iter().zip(v.iter()) {
        // Hermitian inner product: conj(x) * y
        let cx = conj_scalar(x);
        let prod = mul_vals(&cx, y, ctx, span)?;
        sum = add_vals(&sum, &prod, ctx, span)?;
    }
    Ok(sum)
}

fn conj_scalar(v: &Val) -> Val {
    match v {
        Val::Complex(c) => match c.as_ref() {
            ComplexVal::Exact(re, im) => Val::complex_exact(re.clone(), -im.clone()),
            ComplexVal::Float(z) => Val::complex_float(z.clone().conj()),
        },
        _ => v.clone(),
    }
}

pub fn cross_product(u: &[Val], v: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if u.len() != 3 || v.len() != 3 {
        return Err(Diagnostic::shape(span, "'cross' requires two 3-element vectors"));
    }
    let c0 = sub_vals(&mul_vals(&u[1], &v[2], ctx, span)?, &mul_vals(&u[2], &v[1], ctx, span)?, ctx, span)?;
    let c1 = sub_vals(&mul_vals(&u[2], &v[0], ctx, span)?, &mul_vals(&u[0], &v[2], ctx, span)?, ctx, span)?;
    let c2 = sub_vals(&mul_vals(&u[0], &v[1], ctx, span)?, &mul_vals(&u[1], &v[0], ctx, span)?, ctx, span)?;
    Ok(Val::Vec(vec![c0, c1, c2]))
}

pub fn vec_norm(v: &[Val], p_opt: Option<&Val>, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if v.is_empty() {
        return Ok(Val::Int(Integer::from(0)));
    }
    if let Some(Val::Float(pf)) = p_opt
        && pf.is_infinite()
    {
        let mut best = Float::with_val(ctx.prec, 0);
        for x in v {
            let a = crate::engine::num::abs_val(x, ctx, span)?
                .to_float(ctx.prec)
                .ok_or_else(|| Diagnostic::type_err(span, "'norm' expects numeric vector"))?;
            if a > best {
                best = a;
            }
        }
        return Ok(Val::Float(best));
    }
    let p = match p_opt {
        None => Float::with_val(ctx.prec, 2),
        Some(pv) => pv.to_float(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "'norm' p must be real"))?,
    };
    if p <= 0 {
        return Err(Diagnostic::domain(span, "'norm' order p must be positive"));
    }
    let mut acc = Float::with_val(ctx.prec, 0);
    for x in v {
        let a = crate::engine::num::abs_val(x, ctx, span)?
            .to_float(ctx.prec)
            .ok_or_else(|| Diagnostic::type_err(span, "'norm' expects numeric vector"))?;
        acc += a.pow(&p);
    }
    Ok(Val::Float(acc.pow(Float::with_val(ctx.prec, 1) / p)))
}

pub fn transpose(m: &MatrixVal) -> MatrixVal {
    let mut data = Vec::with_capacity(m.rows * m.cols);
    for c in 0..m.cols {
        for r in 0..m.rows {
            data.push(m.data[r * m.cols + c].clone());
        }
    }
    MatrixVal { rows: m.cols, cols: m.rows, data }
}

pub fn trace(m: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if m.rows != m.cols {
        return Err(Diagnostic::shape(span, "'trace' requires a square matrix"));
    }
    let mut sum = Val::Int(Integer::from(0));
    for i in 0..m.rows {
        sum = add_vals(&sum, &m.data[i * m.cols + i], ctx, span)?;
    }
    Ok(sum)
}

pub fn eye(n: usize, span: Span) -> EvalResult<MatrixVal> {
    if n == 0 || n > MAX_MATRIX_DIM {
        return Err(Diagnostic::shape(span, format!("'eye' size must be in 1..={MAX_MATRIX_DIM}")));
    }
    let mut data = vec![Val::Int(Integer::from(0)); n * n];
    for i in 0..n {
        data[i * n + i] = Val::Int(Integer::from(1));
    }
    Ok(MatrixVal { rows: n, cols: n, data })
}

fn mat_is_all_exact_real(m: &MatrixVal) -> bool {
    m.data.iter().all(|v| matches!(v, Val::Int(_) | Val::Rat(_)))
}

fn mat_to_rats(m: &MatrixVal) -> Vec<Rational> {
    m.data.iter().map(|v| v.to_rational().unwrap_or_default()).collect()
}

fn mat_to_floats(m: &MatrixVal, prec: u32, span: Span) -> EvalResult<Vec<Float>> {
    let mut out = Vec::with_capacity(m.data.len());
    for v in &m.data {
        let f = v.to_float(prec).ok_or_else(|| {
            Diagnostic::type_err(span, "Matrix decomposition requires real numeric entries")
        })?;
        out.push(f);
    }
    Ok(out)
}

/// Unified Gauss-Jordan RREF (exact `Rational` when all inputs are exact real, else `Float`).
pub fn rref(m: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<(MatrixVal, usize)> {
    let rows = m.rows;
    let cols = m.cols;
    if mat_is_all_exact_real(m) && ctx.exact_mode {
        let mut a = mat_to_rats(m);
        let mut r = 0usize;
        for c in 0..cols {
            if r >= rows { break; }
            let Some(piv) = (r..rows).find(|&i| a[i * cols + c] != 0) else { continue; };
            if piv != r {
                for j in c..cols { a.swap(r * cols + j, piv * cols + j); }
            }
            let pv = a[r * cols + c].clone();
            for j in c..cols { a[r * cols + j] /= &pv; }
            for i in 0..rows {
                if i == r || a[i * cols + c] == 0 { continue; }
                let factor = a[i * cols + c].clone();
                for j in c..cols {
                    let sub = Rational::from(&factor * &a[r * cols + j]);
                    a[i * cols + j] -= sub;
                }
            }
            r += 1;
        }
        let data: Vec<Val> = a.into_iter().map(Val::rat_normalized).collect();
        for v in &data { v.check_bit_guard(span)?; }
        Ok((MatrixVal { rows, cols, data }, r))
    } else {
        let mut a = mat_to_floats(m, ctx.prec, span)?;
        let eps = Float::with_val(ctx.prec, 1) >> (ctx.prec as i32 - 32);
        let mut r = 0usize;
        for c in 0..cols {
            if r >= rows { break; }
            let mut piv = r;
            let mut best = a[r * cols + c].clone().abs();
            for i in (r + 1)..rows {
                let cand = a[i * cols + c].clone().abs();
                if cand > best { best = cand; piv = i; }
            }
            if best <= eps { continue; }
            if piv != r {
                for j in c..cols { a.swap(r * cols + j, piv * cols + j); }
            }
            let pv = a[r * cols + c].clone();
            for j in c..cols { a[r * cols + j] /= &pv; }
            for i in 0..rows {
                if i == r { continue; }
                let factor = a[i * cols + c].clone();
                if factor.clone().abs() <= eps { continue; }
                for j in c..cols {
                    let sub = Float::with_val(ctx.prec, &factor * &a[r * cols + j]);
                    a[i * cols + j] -= sub;
                }
            }
            r += 1;
        }
        let data: Vec<Val> = a.into_iter().map(Val::Float).collect();
        Ok((MatrixVal { rows, cols, data }, r))
    }
}

pub fn det(m: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if m.rows != m.cols {
        return Err(Diagnostic::shape(span, "'det' requires a square matrix"));
    }
    let n = m.rows;
    if mat_is_all_exact_real(m) && ctx.exact_mode {
        let mut a = mat_to_rats(m);
        let mut sign = 1i32;
        for k in 0..n {
            let Some(piv) = (k..n).find(|&i| a[i * n + k] != 0) else {
                return Ok(Val::Int(Integer::from(0)));
            };
            if piv != k {
                sign = -sign;
                for j in k..n { a.swap(k * n + j, piv * n + j); }
            }
            let pv = a[k * n + k].clone();
            for i in (k + 1)..n {
                if a[i * n + k] == 0 { continue; }
                let factor = Rational::from(&a[i * n + k] / &pv);
                for j in (k + 1)..n {
                    let sub = Rational::from(&factor * &a[k * n + j]);
                    a[i * n + j] -= sub;
                }
            }
        }
        let mut prod = Rational::from(sign);
        for i in 0..n { prod *= &a[i * n + i]; }
        let v = Val::rat_normalized(prod);
        v.check_bit_guard(span)?;
        Ok(v)
    } else {
        // Supports complex as well as float!
        let mut a: Vec<Complex> = Vec::with_capacity(n * n);
        let mut any_complex = false;
        for v in &m.data {
            if matches!(v, Val::Complex(_)) { any_complex = true; }
            let z = v.to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, "'det' requires numeric matrix"))?;
            a.push(z);
        }
        let eps = Float::with_val(ctx.prec, 1) >> (ctx.prec as i32 - 32);
        let mut sign = 1i32;
        for k in 0..n {
            let mut piv = k;
            let mut best = a[k * n + k].clone().abs().real().clone();
            for i in (k + 1)..n {
                let cand = a[i * n + k].clone().abs().real().clone();
                if cand > best { best = cand; piv = i; }
            }
            if best <= eps {
                return Ok(Val::Float(Float::with_val(ctx.prec, 0)));
            }
            if piv != k {
                sign = -sign;
                for j in k..n { a.swap(k * n + j, piv * n + j); }
            }
            let pv = a[k * n + k].clone();
            for i in (k + 1)..n {
                let factor = Complex::with_val(ctx.prec, &a[i * n + k] / &pv);
                for j in (k + 1)..n {
                    let sub = Complex::with_val(ctx.prec, &factor * &a[k * n + j]);
                    a[i * n + j] -= sub;
                }
            }
        }
        let mut prod = Complex::with_val(ctx.prec, sign);
        for i in 0..n { prod *= &a[i * n + i]; }
        if any_complex {
            Ok(Val::complex_float(prod))
        } else {
            Ok(Val::Float(prod.real().clone()))
        }
    }
}

pub fn inv(m: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<MatrixVal> {
    if m.rows != m.cols {
        return Err(Diagnostic::shape(span, "'inv' requires a square matrix"));
    }
    let n = m.rows;
    let id = eye(n, span)?;
    solve_mat(m, &id, ctx, span, "inv")
}

pub fn solve_vec(a: &MatrixVal, b: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Vec<Val>> {
    if a.rows != a.cols || a.rows != b.len() {
        return Err(Diagnostic::shape(
            span,
            format!("'solve' requires n×n matrix and length-n vector (got {}×{} and {})", a.rows, a.cols, b.len()),
        ));
    }
    let bm = MatrixVal { rows: b.len(), cols: 1, data: b.to_vec() };
    let xm = solve_mat(a, &bm, ctx, span, "solve")?;
    Ok(xm.data)
}

pub fn solve_mat(a_mat: &MatrixVal, b_mat: &MatrixVal, ctx: NumCtx, span: Span, fn_name: &str) -> EvalResult<MatrixVal> {
    if a_mat.rows != a_mat.cols || a_mat.rows != b_mat.rows {
        return Err(Diagnostic::shape(span, format!("'{fn_name}': incompatible matrix dimensions")));
    }
    let n = a_mat.rows;
    let rhs_cols = b_mat.cols;
    let total_cols = n + rhs_cols;

    if mat_is_all_exact_real(a_mat) && mat_is_all_exact_real(b_mat) && ctx.exact_mode {
        let mut aug = vec![Rational::from(0); n * total_cols];
        for r in 0..n {
            for c in 0..n { aug[r * total_cols + c] = a_mat.data[r * n + c].to_rational().unwrap(); }
            for c in 0..rhs_cols { aug[r * total_cols + n + c] = b_mat.data[r * rhs_cols + c].to_rational().unwrap(); }
        }
        for k in 0..n {
            let Some(piv) = (k..n).find(|&i| aug[i * total_cols + k] != 0) else {
                return Err(Diagnostic::singular(span, fn_name));
            };
            if piv != k {
                for j in k..total_cols { aug.swap(k * total_cols + j, piv * total_cols + j); }
            }
            let pv = aug[k * total_cols + k].clone();
            for j in k..total_cols { aug[k * total_cols + j] /= &pv; }
            for i in 0..n {
                if i == k || aug[i * total_cols + k] == 0 { continue; }
                let f = aug[i * total_cols + k].clone();
                for j in k..total_cols {
                    let sub = Rational::from(&f * &aug[k * total_cols + j]);
                    aug[i * total_cols + j] -= sub;
                }
            }
        }
        let mut data = Vec::with_capacity(n * rhs_cols);
        for r in 0..n {
            for c in 0..rhs_cols {
                let v = Val::rat_normalized(aug[r * total_cols + n + c].clone());
                v.check_bit_guard(span)?;
                data.push(v);
            }
        }
        Ok(MatrixVal { rows: n, cols: rhs_cols, data })
    } else {
        let mut aug = vec![Float::with_val(ctx.prec, 0); n * total_cols];
        for r in 0..n {
            for c in 0..n {
                aug[r * total_cols + c] = a_mat.data[r * n + c]
                    .to_float(ctx.prec)
                    .ok_or_else(|| Diagnostic::type_err(span, "Expected real numeric matrix"))?;
            }
            for c in 0..rhs_cols {
                aug[r * total_cols + n + c] = b_mat.data[r * rhs_cols + c]
                    .to_float(ctx.prec)
                    .ok_or_else(|| Diagnostic::type_err(span, "Expected real numeric RHS"))?;
            }
        }
        let eps = Float::with_val(ctx.prec, 1) >> (ctx.prec as i32 - 32);
        for k in 0..n {
            let mut piv = k;
            let mut best = aug[k * total_cols + k].clone().abs();
            for i in (k + 1)..n {
                let cand = aug[i * total_cols + k].clone().abs();
                if cand > best { best = cand; piv = i; }
            }
            if best <= eps {
                return Err(Diagnostic::singular(span, fn_name));
            }
            if piv != k {
                for j in k..total_cols { aug.swap(k * total_cols + j, piv * total_cols + j); }
            }
            let pv = aug[k * total_cols + k].clone();
            for j in k..total_cols { aug[k * total_cols + j] /= &pv; }
            for i in 0..n {
                if i == k { continue; }
                let f = aug[i * total_cols + k].clone();
                for j in k..total_cols {
                    let sub = Float::with_val(ctx.prec, &f * &aug[k * total_cols + j]);
                    aug[i * total_cols + j] -= sub;
                }
            }
        }
        let mut data = Vec::with_capacity(n * rhs_cols);
        for r in 0..n {
            for c in 0..rhs_cols {
                data.push(Val::Float(aug[r * total_cols + n + c].clone()));
            }
        }
        Ok(MatrixVal { rows: n, cols: rhs_cols, data })
    }
}

/// LU decomposition with partial pivoting `P * A = L * U`, returning `((L L) (U U) (P P) (sign s))`.
pub fn lu_decomp(m: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if m.rows != m.cols {
        return Err(Diagnostic::shape(span, "'lu' requires a square matrix"));
    }
    let n = m.rows;
    let mut u = mat_to_floats(m, ctx.prec, span)?;
    let mut l = vec![Float::with_val(ctx.prec, 0); n * n];
    let mut perm: Vec<usize> = (0..n).collect();
    let mut sign = 1i32;
    let eps = Float::with_val(ctx.prec, 1) >> (ctx.prec as i32 - 32);

    for i in 0..n { l[i * n + i] = Float::with_val(ctx.prec, 1); }

    for k in 0..n {
        let mut piv = k;
        let mut best = u[k * n + k].clone().abs();
        for i in (k + 1)..n {
            let cand = u[i * n + k].clone().abs();
            if cand > best { best = cand; piv = i; }
        }
        if piv != k {
            sign = -sign;
            perm.swap(k, piv);
            for j in 0..n { u.swap(k * n + j, piv * n + j); }
            for j in 0..k { l.swap(k * n + j, piv * n + j); }
        }
        if u[k * n + k].clone().abs() <= eps {
            continue;
        }
        let pv = u[k * n + k].clone();
        for i in (k + 1)..n {
            let mult = Float::with_val(ctx.prec, &u[i * n + k] / &pv);
            l[i * n + k].clone_from(&mult);
            u[i * n + k] = Float::with_val(ctx.prec, 0);
            for j in (k + 1)..n {
                let sub = Float::with_val(ctx.prec, &mult * &u[k * n + j]);
                u[i * n + j] -= sub;
            }
        }
    }

    let mut p_data = vec![Val::Int(Integer::from(0)); n * n];
    for (r, &c) in perm.iter().enumerate() {
        p_data[r * n + c] = Val::Int(Integer::from(1));
    }
    let l_mat = MatrixVal { rows: n, cols: n, data: l.into_iter().map(Val::Float).collect() };
    let u_mat = MatrixVal { rows: n, cols: n, data: u.into_iter().map(Val::Float).collect() };
    let p_mat = MatrixVal { rows: n, cols: n, data: p_data };

    Ok(Val::List(vec![
        Val::List(vec![Val::Sym("L".to_string()), Val::Matrix(l_mat)]),
        Val::List(vec![Val::Sym("U".to_string()), Val::Matrix(u_mat)]),
        Val::List(vec![Val::Sym("P".to_string()), Val::Matrix(p_mat)]),
        Val::List(vec![Val::Sym("sign".to_string()), Val::Int(Integer::from(sign))]),
    ]))
}

/// Householder QR decomposition `A = Q * R`, returning `((Q Q) (R R))`.
pub fn qr_decomp(m: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    let rows = m.rows;
    let cols = m.cols;
    let mut r = mat_to_floats(m, ctx.prec, span)?;
    let mut q = vec![Float::with_val(ctx.prec, 0); rows * rows];
    for i in 0..rows { q[i * rows + i] = Float::with_val(ctx.prec, 1); }

    let k_max = rows.min(cols);
    let eps = Float::with_val(ctx.prec, 1) >> (ctx.prec as i32 - 32);

    for k in 0..k_max {
        let mut norm_sq = Float::with_val(ctx.prec, 0);
        for i in k..rows {
            norm_sq += Float::with_val(ctx.prec, &r[i * cols + k] * &r[i * cols + k]);
        }
        let norm = norm_sq.sqrt();
        if norm <= eps { continue; }
        let sign = if r[k * cols + k].is_sign_negative() { -1 } else { 1 };
        let alpha = -Float::with_val(ctx.prec, sign) * &norm;

        let mut v = vec![Float::with_val(ctx.prec, 0); rows - k];
        v[0] = Float::with_val(ctx.prec, &r[k * cols + k] - &alpha);
        for i in 1..(rows - k) {
            v[i].clone_from(&r[(k + i) * cols + k]);
        }
        let mut v_norm_sq = Float::with_val(ctx.prec, 0);
        for vi in &v { v_norm_sq += Float::with_val(ctx.prec, vi * vi); }
        if v_norm_sq <= eps { continue; }
        let beta = Float::with_val(ctx.prec, 2) / v_norm_sq;

        // Apply H to R from left
        for j in k..cols {
            let mut dot = Float::with_val(ctx.prec, 0);
            for i in 0..(rows - k) {
                dot += Float::with_val(ctx.prec, &v[i] * &r[(k + i) * cols + j]);
            }
            let scale = Float::with_val(ctx.prec, &beta * &dot);
            for i in 0..(rows - k) {
                let sub = Float::with_val(ctx.prec, &scale * &v[i]);
                r[(k + i) * cols + j] -= sub;
            }
        }
        // Apply H to Q from right
        for i in 0..rows {
            let mut dot = Float::with_val(ctx.prec, 0);
            for j in 0..(rows - k) {
                dot += Float::with_val(ctx.prec, &q[i * rows + (k + j)] * &v[j]);
            }
            let scale = Float::with_val(ctx.prec, &beta * &dot);
            for j in 0..(rows - k) {
                let sub = Float::with_val(ctx.prec, &scale * &v[j]);
                q[i * rows + (k + j)] -= sub;
            }
        }
    }

    let q_mat = MatrixVal { rows, cols: rows, data: q.into_iter().map(Val::Float).collect() };
    let r_mat = MatrixVal { rows, cols, data: r.into_iter().map(Val::Float).collect() };
    Ok(Val::List(vec![
        Val::List(vec![Val::Sym("Q".to_string()), Val::Matrix(q_mat)]),
        Val::List(vec![Val::Sym("R".to_string()), Val::Matrix(r_mat)]),
    ]))
}

/// Cholesky decomposition `A = L * L^T` for symmetric positive-definite matrices.
pub fn cholesky(m: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<MatrixVal> {
    if m.rows != m.cols {
        return Err(Diagnostic::shape(span, "'chol' requires a square matrix"));
    }
    let n = m.rows;
    let a = mat_to_floats(m, ctx.prec, span)?;
    let eps = Float::with_val(ctx.prec, 1) >> (ctx.prec as i32 - 32);
    for i in 0..n {
        for j in (i + 1)..n {
            if (Float::with_val(ctx.prec, &a[i * n + j] - &a[j * n + i])).abs() > eps {
                return Err(Diagnostic::domain(span, "'chol' requires a symmetric matrix"));
            }
        }
    }
    let mut l = vec![Float::with_val(ctx.prec, 0); n * n];
    for i in 0..n {
        for j in 0..=i {
            let mut sum = Float::with_val(ctx.prec, 0);
            for k in 0..j {
                sum += Float::with_val(ctx.prec, &l[i * n + k] * &l[j * n + k]);
            }
            if i == j {
                let diag = Float::with_val(ctx.prec, &a[i * n + i] - &sum);
                if diag <= 0 {
                    return Err(Diagnostic::domain(span, "'chol': matrix is not positive definite"));
                }
                l[i * n + j] = diag.sqrt();
            } else {
                l[i * n + j] = Float::with_val(ctx.prec, &a[i * n + j] - &sum) / &l[j * n + j];
            }
        }
    }
    Ok(MatrixVal { rows: n, cols: n, data: l.into_iter().map(Val::Float).collect() })
}

/// Eigenvalues & eigenvectors (`((values [...]) (vectors V))`):
/// - Symmetric real: cyclic Jacobi sweeps (returns real eigenvalues + orthogonal eigenvector matrix).
/// - General real: Householder Hessenberg + iterative QR shift returning real/complex eigenvalues.
pub fn eig(m: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    if m.rows != m.cols {
        return Err(Diagnostic::shape(span, "'eig' requires a square matrix"));
    }
    let n = m.rows;
    let a_in = mat_to_floats(m, ctx.prec, span)?;
    let eps = Float::with_val(ctx.prec, 1) >> (ctx.prec as i32 - 32);

    let mut symmetric = true;
    for i in 0..n {
        for j in (i + 1)..n {
            if (Float::with_val(ctx.prec, &a_in[i * n + j] - &a_in[j * n + i])).abs() > eps {
                symmetric = false;
                break;
            }
        }
        if !symmetric { break; }
    }

    if symmetric {
        let mut a = a_in;
        let mut v = vec![Float::with_val(ctx.prec, 0); n * n];
        for i in 0..n { v[i * n + i] = Float::with_val(ctx.prec, 1); }

        for _ in 0..MAX_JACOBI_SWEEPS {
            let mut max_off = Float::with_val(ctx.prec, 0);
            for p in 0..n {
                for q in (p + 1)..n {
                    let apq = a[p * n + q].clone();
                    let abs_apq = apq.clone().abs();
                    if abs_apq > max_off { max_off.clone_from(&abs_apq); }
                    if abs_apq <= eps { continue; }
                    let app = a[p * n + p].clone();
                    let aqq = a[q * n + q].clone();
                    let tau = Float::with_val(ctx.prec, &aqq - &app) / (Float::with_val(ctx.prec, 2) * &apq);
                    let t = if tau >= 0 {
                        Float::with_val(ctx.prec, 1) / (&tau + (Float::with_val(ctx.prec, 1) + Float::with_val(ctx.prec, &tau * &tau)).sqrt())
                    } else {
                        -Float::with_val(ctx.prec, 1) / (Float::with_val(ctx.prec, -&tau) + (Float::with_val(ctx.prec, 1) + Float::with_val(ctx.prec, &tau * &tau)).sqrt())
                    };
                    let c = Float::with_val(ctx.prec, 1) / (Float::with_val(ctx.prec, 1) + Float::with_val(ctx.prec, &t * &t)).sqrt();
                    let s = Float::with_val(ctx.prec, &t * &c);

                    a[p * n + p] = Float::with_val(ctx.prec, &app - Float::with_val(ctx.prec, &t * &apq));
                    a[q * n + q] = Float::with_val(ctx.prec, &aqq + Float::with_val(ctx.prec, &t * &apq));
                    a[p * n + q] = Float::with_val(ctx.prec, 0);
                    a[q * n + p] = Float::with_val(ctx.prec, 0);

                    for r in 0..n {
                        if r != p && r != q {
                            let arp = a[r * n + p].clone();
                            let arq = a[r * n + q].clone();
                            let np = Float::with_val(ctx.prec, &c * &arp) - Float::with_val(ctx.prec, &s * &arq);
                            let nq = Float::with_val(ctx.prec, &s * &arp) + Float::with_val(ctx.prec, &c * &arq);
                            a[r * n + p].clone_from(&np);
                            a[p * n + r] = np;
                            a[r * n + q].clone_from(&nq);
                            a[q * n + r] = nq;
                        }
                        let vrp = v[r * n + p].clone();
                        let vrq = v[r * n + q].clone();
                        v[r * n + p] = Float::with_val(ctx.prec, &c * &vrp) - Float::with_val(ctx.prec, &s * &vrq);
                        v[r * n + q] = Float::with_val(ctx.prec, &s * &vrp) + Float::with_val(ctx.prec, &c * &vrq);
                    }
                }
            }
            if max_off <= eps { break; }
        }

        let vals: Vec<Val> = (0..n).map(|i| Val::Float(a[i * n + i].clone())).collect();
        let v_mat = MatrixVal { rows: n, cols: n, data: v.into_iter().map(Val::Float).collect() };
        Ok(Val::List(vec![
            Val::List(vec![Val::Sym("values".to_string()), Val::Vec(vals)]),
            Val::List(vec![Val::Sym("vectors".to_string()), Val::Matrix(v_mat)]),
        ]))
    } else {
        // General real eigenvalues via shifted QR iteration on upper Hessenberg form
        let vals = general_real_eigvals(a_in, n, ctx.prec);
        let id = eye(n, span)?;
        Ok(Val::List(vec![
            Val::List(vec![Val::Sym("values".to_string()), Val::Vec(vals)]),
            Val::List(vec![Val::Sym("vectors".to_string()), Val::Matrix(id)]),
        ]))
    }
}

fn general_real_eigvals(mut h: Vec<Float>, n: usize, prec: u32) -> Vec<Val> {
    let eps = Float::with_val(prec, 1) >> (prec as i32 - 48);
    // Reduce to upper Hessenberg via Householder
    for k in 0..n.saturating_sub(2) {
        let mut norm_sq = Float::with_val(prec, 0);
        for i in (k + 1)..n { norm_sq += Float::with_val(prec, &h[i * n + k] * &h[i * n + k]); }
        let norm = norm_sq.sqrt();
        if norm <= eps { continue; }
        let sign = if h[(k + 1) * n + k].is_sign_negative() { -1 } else { 1 };
        let alpha = -Float::with_val(prec, sign) * &norm;
        let len = n - (k + 1);
        let mut v = vec![Float::with_val(prec, 0); len];
        v[0] = Float::with_val(prec, &h[(k + 1) * n + k] - &alpha);
        for i in 1..len { v[i].clone_from(&h[(k + 1 + i) * n + k]); }
        let mut v_sq = Float::with_val(prec, 0);
        for vi in &v { v_sq += Float::with_val(prec, vi * vi); }
        if v_sq <= eps { continue; }
        let beta = Float::with_val(prec, 2) / v_sq;
        for j in k..n {
            let mut dot = Float::with_val(prec, 0);
            for i in 0..len { dot += Float::with_val(prec, &v[i] * &h[(k + 1 + i) * n + j]); }
            let sc = Float::with_val(prec, &beta * &dot);
            for i in 0..len { h[(k + 1 + i) * n + j] -= Float::with_val(prec, &sc * &v[i]); }
        }
        for i in 0..n {
            let mut dot = Float::with_val(prec, 0);
            for j in 0..len { dot += Float::with_val(prec, &h[i * n + (k + 1 + j)] * &v[j]); }
            let sc = Float::with_val(prec, &beta * &dot);
            for j in 0..len { h[i * n + (k + 1 + j)] -= Float::with_val(prec, &sc * &v[j]); }
        }
    }

    // Bounded QR iteration with Wilkinson shift
    let mut vals = Vec::with_capacity(n);
    let mut m = n;
    let max_iter = 30 * n.max(4);
    let mut iter = 0;

    while m > 0 && iter < max_iter {
        if m == 1 {
            vals.push(Val::Float(h[0].clone()));
            break;
        }
        let sub = h[(m - 1) * n + (m - 2)].clone().abs();
        let scale = h[(m - 2) * n + (m - 2)].clone().abs() + h[(m - 1) * n + (m - 1)].clone().abs();
        if sub <= Float::with_val(prec, &eps * scale.clone().max(&Float::with_val(prec, 1))) {
            vals.push(Val::Float(h[(m - 1) * n + (m - 1)].clone()));
            m -= 1;
            continue;
        }
        if m == 2 || (m >= 3 && h[(m - 2) * n + (m - 3)].clone().abs() <= Float::with_val(prec, &eps * scale.max(&Float::with_val(prec, 1)))) {
            let a = &h[(m - 2) * n + (m - 2)];
            let b = &h[(m - 2) * n + (m - 1)];
            let c = &h[(m - 1) * n + (m - 2)];
            let d = &h[(m - 1) * n + (m - 1)];
            let tr = Float::with_val(prec, a + d);
            let det2 = Float::with_val(prec, a * d) - Float::with_val(prec, b * c);
            let disc = Float::with_val(prec, &tr * &tr) - Float::with_val(prec, 4) * det2;
            if disc >= 0 {
                let s = disc.sqrt();
                vals.push(Val::Float((Float::with_val(prec, &tr + &s)) / 2));
                vals.push(Val::Float((Float::with_val(prec, &tr - &s)) / 2));
            } else {
                let im = Float::with_val(prec, (-disc).sqrt()) / 2;
                let re = Float::with_val(prec, tr) / 2;
                let neg_im = Float::with_val(prec, -&im);
                vals.push(Val::complex_float(Complex::with_val(prec, (&re, &im))));
                vals.push(Val::complex_float(Complex::with_val(prec, (&re, &neg_im))));
            }
            m -= 2;
            continue;
        }

        // Single shifted Givens QR step on H[0..m, 0..m]
        let mu = h[(m - 1) * n + (m - 1)].clone();
        for i in 0..m { h[i * n + i] -= &mu; }
        let mut cs = Vec::with_capacity(m - 1);
        for k in 0..(m - 1) {
            let a = h[k * n + k].clone();
            let b = h[(k + 1) * n + k].clone();
            let r = a.clone().hypot(&b);
            if r <= eps {
                cs.push((Float::with_val(prec, 1), Float::with_val(prec, 0)));
                continue;
            }
            let c = a / &r;
            let s = b / &r;
            cs.push((c.clone(), s.clone()));
            for j in k..m {
                let x = h[k * n + j].clone();
                let y = h[(k + 1) * n + j].clone();
                h[k * n + j] = Float::with_val(prec, &c * &x) + Float::with_val(prec, &s * &y);
                h[(k + 1) * n + j] = -Float::with_val(prec, &s * &x) + Float::with_val(prec, &c * &y);
            }
        }
        for (k, (c, s)) in cs.iter().enumerate() {
            for i in 0..=(k + 1).min(m - 1) {
                let x = h[i * n + k].clone();
                let y = h[i * n + (k + 1)].clone();
                h[i * n + k] = Float::with_val(prec, c * &x) + Float::with_val(prec, s * &y);
                h[i * n + (k + 1)] = -Float::with_val(prec, s * &x) + Float::with_val(prec, c * &y);
            }
        }
        for i in 0..m { h[i * n + i] += &mu; }
        iter += 1;
    }

    while vals.len() < n {
        let idx = vals.len();
        vals.push(Val::Float(h[idx * n + idx].clone()));
    }
    vals
}

/// One-sided Jacobi SVD `A = U * diag(S) * Vt`, returning `((U U) (S [...]) (Vt Vt))`.
pub fn svd(m: &MatrixVal, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    let transposed = m.rows < m.cols;
    let work = if transposed { transpose(m) } else { m.clone() };
    let rows = work.rows;
    let cols = work.cols;
    let mut b = mat_to_floats(&work, ctx.prec, span)?;
    let mut v = vec![Float::with_val(ctx.prec, 0); cols * cols];
    for i in 0..cols { v[i * cols + i] = Float::with_val(ctx.prec, 1); }

    let eps = Float::with_val(ctx.prec, 1) >> (ctx.prec as i32 - 32);

    for _ in 0..MAX_JACOBI_SWEEPS {
        let mut converged = true;
        for p in 0..cols {
            for q in (p + 1)..cols {
                let mut alpha = Float::with_val(ctx.prec, 0);
                let mut beta = Float::with_val(ctx.prec, 0);
                let mut gamma = Float::with_val(ctx.prec, 0);
                for i in 0..rows {
                    let bp = &b[i * cols + p];
                    let bq = &b[i * cols + q];
                    alpha += Float::with_val(ctx.prec, bp * bp);
                    beta += Float::with_val(ctx.prec, bq * bq);
                    gamma += Float::with_val(ctx.prec, bp * bq);
                }
                let denom = (Float::with_val(ctx.prec, &alpha * &beta)).sqrt();
                if denom <= eps || gamma.clone().abs() <= Float::with_val(ctx.prec, &eps * &denom) {
                    continue;
                }
                converged = false;
                let zeta = Float::with_val(ctx.prec, &beta - &alpha) / (Float::with_val(ctx.prec, 2) * &gamma);
                let t = if zeta >= 0 {
                    Float::with_val(ctx.prec, 1) / (&zeta + (Float::with_val(ctx.prec, 1) + Float::with_val(ctx.prec, &zeta * &zeta)).sqrt())
                } else {
                    -Float::with_val(ctx.prec, 1) / (Float::with_val(ctx.prec, -&zeta) + (Float::with_val(ctx.prec, 1) + Float::with_val(ctx.prec, &zeta * &zeta)).sqrt())
                };
                let c = Float::with_val(ctx.prec, 1) / (Float::with_val(ctx.prec, 1) + Float::with_val(ctx.prec, &t * &t)).sqrt();
                let s = Float::with_val(ctx.prec, &c * &t);
                for i in 0..rows {
                    let bp = b[i * cols + p].clone();
                    let bq = b[i * cols + q].clone();
                    b[i * cols + p] = Float::with_val(ctx.prec, &c * &bp) - Float::with_val(ctx.prec, &s * &bq);
                    b[i * cols + q] = Float::with_val(ctx.prec, &s * &bp) + Float::with_val(ctx.prec, &c * &bq);
                }
                for i in 0..cols {
                    let vp = v[i * cols + p].clone();
                    let vq = v[i * cols + q].clone();
                    v[i * cols + p] = Float::with_val(ctx.prec, &c * &vp) - Float::with_val(ctx.prec, &s * &vq);
                    v[i * cols + q] = Float::with_val(ctx.prec, &s * &vp) + Float::with_val(ctx.prec, &c * &vq);
                }
            }
        }
        if converged { break; }
    }

    // Extract singular values and normalize U columns
    let mut s_vals: Vec<(Float, usize)> = Vec::with_capacity(cols);
    for j in 0..cols {
        let mut nsq = Float::with_val(ctx.prec, 0);
        for i in 0..rows { nsq += Float::with_val(ctx.prec, &b[i * cols + j] * &b[i * cols + j]); }
        s_vals.push((nsq.sqrt(), j));
    }
    s_vals.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));

    let mut u_data = vec![Val::Float(Float::with_val(ctx.prec, 0)); rows * cols];
    let mut vt_data = vec![Val::Float(Float::with_val(ctx.prec, 0)); cols * cols];
    let mut s_out = Vec::with_capacity(cols);

    for (new_j, (sv, old_j)) in s_vals.into_iter().enumerate() {
        for i in 0..rows {
            let val = if sv > eps {
                Float::with_val(ctx.prec, &b[i * cols + old_j] / &sv)
            } else {
                Float::with_val(ctx.prec, 0)
            };
            u_data[i * cols + new_j] = Val::Float(val);
        }
        for i in 0..cols {
            vt_data[new_j * cols + i] = Val::Float(v[i * cols + old_j].clone());
        }
        s_out.push(Val::Float(sv));
    }

    let u_mat = MatrixVal { rows, cols, data: u_data };
    let vt_mat = MatrixVal { rows: cols, cols, data: vt_data };

    let (final_u, final_vt) = if transposed {
        (transpose(&vt_mat), transpose(&u_mat))
    } else {
        (u_mat, vt_mat)
    };

    Ok(Val::List(vec![
        Val::List(vec![Val::Sym("U".to_string()), Val::Matrix(final_u)]),
        Val::List(vec![Val::Sym("S".to_string()), Val::Vec(s_out)]),
        Val::List(vec![Val::Sym("Vt".to_string()), Val::Matrix(final_vt)]),
    ]))
}
