#![forbid(unsafe_code)]

//! Iterative bounded DSP engine (`MAX_FFT_LEN = 4096`):
//! - `fft` / `ifft`: Cooley-Tukey radix-2 DIT for power-of-2 `N` + Bluestein chirp-z for arbitrary `N`.
//! - `convolve` / `correlate`: exact-preserving (`Int`/`Rat`) or `Float`/`Complex` with `'full`/`'same`/`'valid`.

use crate::engine::big::{Complex, Float, Integer};

use crate::engine::limits::MAX_FFT_LEN;
use crate::engine::num::{NumCtx, add_vals, mul_vals};
use crate::engine::span::{Diagnostic, EvalResult, Span};
use crate::engine::value::{ComplexVal, Val};

pub fn fft_vec(input: &[Val], inverse: bool, prec: u32, span: Span) -> EvalResult<Vec<Val>> {
    let n = input.len();
    if n == 0 {
        return Ok(Vec::new());
    }
    if n > MAX_FFT_LEN {
        return Err(Diagnostic::overflow(
            span,
            format!("FFT length {n} exceeds cap of {MAX_FFT_LEN}"),
        ));
    }
    let mut data = Vec::with_capacity(n);
    for v in input {
        let z = v.to_complex(prec).ok_or_else(|| {
            Diagnostic::type_err(span, "'fft' / 'ifft' requires a numeric vector")
        })?;
        data.push(z);
    }

    let result = if n.is_power_of_two() {
        radix2_fft(data, inverse, prec)
    } else {
        bluestein_fft(&data, inverse, prec)
    };

    Ok(result.into_iter().map(Val::complex_float).collect())
}

fn radix2_fft(mut a: Vec<Complex>, inverse: bool, prec: u32) -> Vec<Complex> {
    let n = a.len();
    // Bit-reversal permutation
    let mut j = 0usize;
    for i in 1..n {
        let mut bit = n >> 1;
        while (j & bit) != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if i < j {
            a.swap(i, j);
        }
    }

    let pi = Float::with_val(prec, crate::engine::big::float::Constant::Pi);
    let sign = if inverse { 2i32 } else { -2i32 };
    let mut len = 2usize;
    while len <= n {
        let angle = Float::with_val(prec, &pi * sign) / (len as u32);
        let wlen = Complex::with_val(prec, (angle.clone().cos(), angle.sin()));
        let half = len / 2;
        let mut i = 0;
        while i < n {
            let mut w = Complex::with_val(prec, (1, 0));
            for k in 0..half {
                let u = a[i + k].clone();
                let v = Complex::with_val(prec, &a[i + k + half] * &w);
                a[i + k] = Complex::with_val(prec, &u + &v);
                a[i + k + half] = Complex::with_val(prec, &u - &v);
                w *= &wlen;
            }
            i += len;
        }
        len <<= 1;
    }

    if inverse {
        let nf = Float::with_val(prec, n as u32);
        for z in &mut a {
            *z /= &nf;
        }
    }
    a
}

fn bluestein_fft(input: &[Complex], inverse: bool, prec: u32) -> Vec<Complex> {
    let n = input.len();
    let m = (2 * n - 1).next_power_of_two();
    let pi = Float::with_val(prec, crate::engine::big::float::Constant::Pi);
    let sign = if inverse { 1i32 } else { -1i32 };

    let mut chirp = Vec::with_capacity(n);
    for k in 0..n {
        let k2 = (k as u64) * (k as u64) % (2 * n as u64);
        let angle = Float::with_val(prec, &pi * sign) * Float::with_val(prec, k2) / (n as u32);
        chirp.push(Complex::with_val(prec, (angle.clone().cos(), angle.sin())));
    }

    let mut a = vec![Complex::with_val(prec, (0, 0)); m];
    let mut b = vec![Complex::with_val(prec, (0, 0)); m];
    for k in 0..n {
        a[k] = Complex::with_val(prec, &input[k] * &chirp[k]);
        b[k] = chirp[k].clone().conj();
        if k > 0 {
            let bk = b[k].clone();
            b[m - k] = bk;
        }
    }

    let fa = radix2_fft(a, false, prec);
    let fb = radix2_fft(b, false, prec);
    let prod: Vec<Complex> = fa
        .into_iter()
        .zip(fb)
        .map(|(x, y)| x * y)
        .collect();
    let conv = radix2_fft(prod, true, prec);

    let mut out = Vec::with_capacity(n);
    let nf = Float::with_val(prec, n as u32);
    for k in 0..n {
        let mut z = Complex::with_val(prec, &conv[k] * &chirp[k]);
        if inverse {
            z /= &nf;
        }
        out.push(z);
    }
    out
}

pub fn convolve_or_correlate(
    a: &[Val],
    b: &[Val],
    mode: &str,
    correlate: bool,
    ctx: NumCtx,
    span: Span,
) -> EvalResult<Vec<Val>> {
    if a.is_empty() || b.is_empty() {
        return Ok(Vec::new());
    }
    let full_len = a.len() + b.len() - 1;
    if full_len > MAX_FFT_LEN {
        return Err(Diagnostic::overflow(
            span,
            format!("Convolution output length {full_len} exceeds cap of {MAX_FFT_LEN}"),
        ));
    }
    let mut full = vec![Val::Int(Integer::from(0)); full_len];
    for (i, ai) in a.iter().enumerate() {
        for (j, bj) in b.iter().enumerate() {
            let (idx, b_eff) = if correlate {
                let rev_j = b.len() - 1 - j;
                let cj = match &b[rev_j] {
                    Val::Complex(c) => match c.as_ref() {
                        ComplexVal::Exact(re, im) => Val::complex_exact(re.clone(), -im.clone()),
                        ComplexVal::Float(z) => Val::complex_float(z.clone().conj()),
                    },
                    other => other.clone(),
                };
                (i + j, cj)
            } else {
                (i + j, bj.clone())
            };
            let prod = mul_vals(ai, &b_eff, ctx, span)?;
            full[idx] = add_vals(&full[idx], &prod, ctx, span)?;
        }
    }

    match mode {
        "full" => Ok(full),
        "same" => {
            let target = a.len().max(b.len());
            let start = (full_len - target) / 2;
            Ok(full[start..start + target].to_vec())
        }
        "valid" => {
            let min_l = a.len().min(b.len());
            let max_l = a.len().max(b.len());
            let valid_len = max_l - min_l + 1;
            let start = min_l - 1;
            Ok(full[start..start + valid_len].to_vec())
        }
        _ => Err(Diagnostic::domain(
            span,
            format!("Invalid mode '{mode}' (use 'full, 'same, or 'valid)"),
        )),
    }
}
