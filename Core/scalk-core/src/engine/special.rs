#![forbid(unsafe_code)]

//! Special mathematical functions (MPFR 4.2 native + iterative Halley/Lentz routines)
//! and exact arbitrary-precision number theory / combinatorics (GMP 6.3).

use crate::engine::big::integer::IsPrime;
use crate::engine::big::{Float, Integer};

use crate::engine::limits::{
    MAX_FACTOR_ITERS, MAX_FACTORIAL_N, MAX_FIB_N, MAX_MPZ_BITS, MAX_PARTITIONS_N, MAX_SIEVE_N,
    MAX_SPECIAL_ITERS,
};
use crate::engine::span::{Diagnostic, EvalResult, Span};
use crate::engine::value::Val;

// ---------------------------------------------------------------------------
// Special Functions (MPFR 4.2 + Iterative Halley & Lentz CF)
// ---------------------------------------------------------------------------

pub fn eval_mpfr_unary_special(op: &str, f: Float, prec: u32, span: Span) -> EvalResult<Val> {
    let res = match op {
        "gamma" => {
            if f.is_integer() && f <= 0 {
                return Err(Diagnostic::domain(span, "'gamma' is undefined at non-positive integers"));
            }
            f.gamma()
        }
        "lgamma" => {
            if f.is_integer() && f <= 0 {
                return Err(Diagnostic::domain(span, "'lgamma' is undefined at non-positive integers"));
            }
            f.ln_abs_gamma().0
        }
        "digamma" => {
            if f.is_integer() && f <= 0 {
                return Err(Diagnostic::domain(span, "'digamma' is undefined at non-positive integers"));
            }
            f.digamma()
        }
        "zeta" => {
            if f == 1 {
                return Err(Diagnostic::domain(span, "'zeta' has a pole at 1"));
            }
            f.zeta()
        }
        "erf" => f.erf(),
        "erfc" => f.erfc(),
        "j0" => f.j0(),
        "j1" => f.j1(),
        "y0" => {
            if f <= 0 {
                return Err(Diagnostic::domain(span, "'y0' requires x > 0"));
            }
            f.y0()
        }
        "y1" => {
            if f <= 0 {
                return Err(Diagnostic::domain(span, "'y1' requires x > 0"));
            }
            f.y1()
        }
        "ai" => f.ai(),
        "eint" => {
            if f.is_zero() {
                return Err(Diagnostic::domain(span, "'eint' is undefined at 0"));
            }
            f.eint()
        }
        "li2" => f.li2(),
        "erfinv" => return Ok(Val::Float(erfinv_mpfr(&f, prec, span)?)),
        "erfcinv" => return Ok(Val::Float(erfcinv_mpfr(&f, prec, span)?)),
        _ => return Err(Diagnostic::domain(span, format!("Unknown special function '{op}'"))),
    };
    Ok(Val::Float(res))
}

pub fn beta_mpfr(a: &Float, b: &Float, prec: u32, span: Span) -> EvalResult<Float> {
    if (a.is_integer() && *a <= 0) || (b.is_integer() && *b <= 0) {
        return Err(Diagnostic::domain(span, "'beta' requires non-pole arguments"));
    }
    let wp = prec.saturating_add(64);
    let aw = Float::with_val(wp, a);
    let bw = Float::with_val(wp, b);
    let ab = Float::with_val(wp, &aw + &bw);
    let (la, sa) = aw.ln_abs_gamma();
    let (lb, sb) = bw.ln_abs_gamma();
    let (lab, sab) = ab.ln_abs_gamma();
    let mut val = (la + lb - lab).exp();
    let neg = (sa == std::cmp::Ordering::Less)
        ^ (sb == std::cmp::Ordering::Less)
        ^ (sab == std::cmp::Ordering::Less);
    if neg {
        val = -val;
    }
    Ok(Float::with_val(prec, val))
}

pub fn lbeta_mpfr(a: Float, b: Float, prec: u32, span: Span) -> EvalResult<Float> {
    if a <= 0 || b <= 0 {
        return Err(Diagnostic::domain(span, "'lbeta' requires positive arguments"));
    }
    let ab = Float::with_val(prec, &a + &b);
    Ok(a.ln_abs_gamma().0 + b.ln_abs_gamma().0 - ab.ln_abs_gamma().0)
}

/// Upper incomplete gamma `Γ(a, x)` via MPFR `gamma_inc`.
pub fn gamma_inc_mpfr(a: Float, x: &Float, prec: u32, span: Span) -> EvalResult<Float> {
    if *x < 0 {
        return Err(Diagnostic::domain(span, "'gamma-inc' requires x >= 0"));
    }
    Ok(Float::with_val(prec, a).gamma_inc(x))
}

/// Regularized upper incomplete gamma `Q(a, x) = Γ(a, x) / Γ(a)` and lower `P(a, x) = 1 - Q(a, x)`.
pub fn reg_gamma_pq(a: &Float, x: &Float, lower: bool, prec: u32, span: Span) -> EvalResult<Float> {
    if *a <= 0 || *x < 0 {
        return Err(Diagnostic::domain(span, "Regularized incomplete gamma requires a > 0 and x >= 0"));
    }
    if x.is_zero() {
        return Ok(Float::with_val(prec, i32::from(!lower)));
    }
    let wp = prec.saturating_add(64);
    let aw = Float::with_val(wp, a);
    let xw = Float::with_val(wp, x);
    let q = aw.clone().gamma_inc(&xw) / aw.gamma();
    if lower {
        let mut p = Float::with_val(wp, 1) - q;
        if p < 0 {
            p = Float::with_val(wp, 0);
        }
        Ok(Float::with_val(prec, p))
    } else {
        Ok(Float::with_val(prec, q))
    }
}

/// Regularized incomplete beta `I_x(a, b)` via Lentz continued fraction + symmetry reflection.
pub fn reg_beta_i(x: &Float, a: &Float, b: &Float, prec: u32, span: Span) -> EvalResult<Float> {
    if *a <= 0 || *b <= 0 || !(0..=1).contains(x) {
        return Err(Diagnostic::domain(
            span,
            "'reg-beta-i' requires 0 <= x <= 1, a > 0, and b > 0",
        ));
    }
    if x.is_zero() {
        return Ok(Float::with_val(prec, 0));
    }
    if *x == 1 {
        return Ok(Float::with_val(prec, 1));
    }

    let wp = prec.saturating_add(64);
    let xw = Float::with_val(wp, x);
    let aw = Float::with_val(wp, a);
    let bw = Float::with_val(wp, b);

    let ab2 = Float::with_val(wp, &aw + &bw) + 2;
    let thresh = Float::with_val(wp, &aw + 1) / ab2;
    if xw > thresh {
        let one_minus_x = Float::with_val(wp, 1) - &xw;
        let sym = betacf_lentz(&one_minus_x, &bw, &aw, wp);
        return Ok(Float::with_val(prec, Float::with_val(wp, 1) - sym));
    }
    let val = betacf_lentz(&xw, &aw, &bw, wp);
    Ok(Float::with_val(prec, val))
}

fn betacf_lentz(x: &Float, a: &Float, b: &Float, wp: u32) -> Float {
    let ab = Float::with_val(wp, a + b);
    let lbeta = a.clone().ln_abs_gamma().0 + b.clone().ln_abs_gamma().0 - ab.clone().ln_abs_gamma().0;
    let one_m_x = Float::with_val(wp, 1) - x;
    let front = (a.clone() * x.clone().ln() + b.clone() * one_m_x.ln() - lbeta).exp() / a;

    let tiny = Float::with_val(wp, 1) >> (wp as i32 - 16);
    let eps = Float::with_val(wp, 1) >> (wp as i32 - 32);

    let qab = Float::with_val(wp, a + b);
    let qap = Float::with_val(wp, a + 1);
    let qam = Float::with_val(wp, a - 1);

    let mut c = Float::with_val(wp, 1);
    let mut d = Float::with_val(wp, 1) - (qab.clone() * x / &qap);
    if d.clone().abs() < tiny {
        d.clone_from(&tiny);
    }
    d = Float::with_val(wp, 1) / d;
    let mut h = d.clone();

    for m in 1..=MAX_SPECIAL_ITERS {
        let mf = Float::with_val(wp, m);
        let m2 = Float::with_val(wp, 2 * m);

        // Even step
        let aa_even = (&mf * (Float::with_val(wp, b - &mf)) * x)
            / ((Float::with_val(wp, &qam + &m2)) * (Float::with_val(wp, a + &m2)));
        d = Float::with_val(wp, 1) + &aa_even * &d;
        if d.clone().abs() < tiny { d.clone_from(&tiny); }
        c = Float::with_val(wp, 1) + Float::with_val(wp, &aa_even / &c);
        if c.clone().abs() < tiny { c.clone_from(&tiny); }
        d = Float::with_val(wp, 1) / d;
        h *= Float::with_val(wp, &d * &c);

        // Odd step
        let aa_odd = -((Float::with_val(wp, a + &mf)) * (Float::with_val(wp, &qab + &mf)) * x)
            / ((Float::with_val(wp, a + &m2)) * (Float::with_val(wp, &qap + &m2)));
        d = Float::with_val(wp, 1) + &aa_odd * &d;
        if d.clone().abs() < tiny { d.clone_from(&tiny); }
        c = Float::with_val(wp, 1) + Float::with_val(wp, &aa_odd / &c);
        if c.clone().abs() < tiny { c.clone_from(&tiny); }
        d = Float::with_val(wp, 1) / d;
        let del = Float::with_val(wp, &d * &c);
        h *= &del;

        if Float::with_val(wp, &del - 1).abs() < eps {
            return front * h;
        }
    }
    front * h
}

/// Real Lambert W function `W_k(x)` for branches `k = 0` (`x >= -1/e`) and `k = -1` (`-1/e <= x < 0`).
pub fn lambert_w_mpfr(x: &Float, branch: i32, prec: u32, span: Span) -> EvalResult<Float> {
    if branch != 0 && branch != -1 {
        return Err(Diagnostic::domain(span, "'lambert-w' branch must be 0 or -1"));
    }
    let wp = prec.saturating_add(64);
    let xw = Float::with_val(wp, x);
    let neg_inv_e = -Float::with_val(wp, 1) / Float::with_val(wp, 1).exp();
    if xw < neg_inv_e {
        return Err(Diagnostic::domain(span, "'lambert-w' requires x >= -1/e for real branches"));
    }
    if branch == -1 && xw >= 0 {
        return Err(Diagnostic::domain(span, "'lambert-w' branch -1 requires -1/e <= x < 0"));
    }
    if xw.is_zero() {
        return Ok(Float::with_val(prec, 0));
    }

    // Initial guess
    let mut w = if branch == 0 {
        if xw < 1 {
            let inner = Float::with_val(wp, Float::with_val(wp, 1).exp() * &xw) + 1;
            let p = Float::with_val(wp, Float::with_val(wp, 2) * inner).sqrt();
            if p.is_zero() {
                return Ok(Float::with_val(prec, -1));
            }
            Float::with_val(wp, -1) + &p - Float::with_val(wp, &p * &p) / 3
        } else if xw < 3 {
            Float::with_val(wp, &xw + 1).ln() * Float::with_val(wp, 0.75_f64)
        } else {
            let l1 = xw.clone().ln();
            let l2 = l1.clone().ln();
            l1 - l2
        }
    } else {
        let l1 = (-xw.clone()).ln();
        let l2 = (-l1.clone()).ln();
        l1 - l2
    };

    let eps = Float::with_val(wp, 1) >> (prec as i32 + 16);
    for _ in 0..64 {
        let ew = w.clone().exp();
        let wew = Float::with_val(wp, &w * &ew);
        let f = Float::with_val(wp, &wew - &xw);
        let wp1 = Float::with_val(wp, &w + 1);
        let denom = Float::with_val(wp, &ew * &wp1)
            - ((Float::with_val(wp, &w + 2) * &f) / (Float::with_val(wp, 2) * &wp1));
        if denom.is_zero() {
            break;
        }
        let step = Float::with_val(wp, &f / &denom);
        w -= &step;
        if step.abs() <= Float::with_val(wp, &eps * w.clone().abs().max(&Float::with_val(wp, 1))) {
            break;
        }
    }
    Ok(Float::with_val(prec, w))
}

/// Inverse error function `erfinv(y)` for `-1 < y < 1` via Halley iteration at full MPFR precision.
pub fn erfinv_mpfr(y: &Float, prec: u32, span: Span) -> EvalResult<Float> {
    if *y <= -1 || *y >= 1 {
        return Err(Diagnostic::domain(span, "'erfinv' requires -1 < y < 1"));
    }
    if y.is_zero() {
        return Ok(Float::with_val(prec, 0));
    }
    let wp = prec.saturating_add(64);
    let yw = Float::with_val(wp, y);
    let neg = yw.is_sign_negative();
    let ay = yw.abs();
    // Winitzki initial approximation
    let a = Float::with_val(wp, 0.147);
    let ln1my2 = (Float::with_val(wp, 1) - Float::with_val(wp, &ay * &ay)).ln();
    let t1 = Float::with_val(wp, 2) / (Float::with_val(wp, crate::engine::big::float::Constant::Pi) * &a) + Float::with_val(wp, &ln1my2 / 2);
    let radicand = Float::with_val(wp, Float::with_val(wp, &t1 * &t1) - Float::with_val(wp, &ln1my2 / &a));
    let mut x = Float::with_val(wp, radicand.sqrt() - t1).sqrt();

    let two_over_sqrt_pi = Float::with_val(wp, 2) / Float::with_val(wp, crate::engine::big::float::Constant::Pi).sqrt();
    let eps = Float::with_val(wp, 1) >> (prec as i32 + 16);

    for _ in 0..48 {
        let f = x.clone().erf() - &ay;
        let df = &two_over_sqrt_pi * (-Float::with_val(wp, &x * &x)).exp();
        if df.is_zero() {
            break;
        }
        let u = f / df;
        let step = &u / (Float::with_val(wp, 1) + &x * &u);
        x -= &step;
        if step.abs() <= Float::with_val(wp, &eps * x.clone().abs().max(&Float::with_val(wp, 1))) {
            break;
        }
    }
    if neg {
        x = -x;
    }
    Ok(Float::with_val(prec, x))
}

/// Inverse complementary error function `erfcinv(p)` for `0 < p < 2`, accurate even at `p = 1e-50`.
pub fn erfcinv_mpfr(p: &Float, prec: u32, span: Span) -> EvalResult<Float> {
    if *p <= 0 || *p >= 2 {
        return Err(Diagnostic::domain(span, "'erfcinv' requires 0 < p < 2"));
    }
    if *p == 1 {
        return Ok(Float::with_val(prec, 0));
    }
    let wp = prec.saturating_add(64);
    let pw = Float::with_val(wp, p);
    let mirror = pw > 1;
    let q = if mirror { Float::with_val(wp, 2) - &pw } else { pw };
    // Initial guess: asymptotic tail sqrt(-ln(q * sqrt(pi))) when q is tiny, else erfinv(1-q)
    let mut x = if q < 1e-3 {
        let t = (-q.clone().ln()).sqrt();
        let l = (Float::with_val(wp, crate::engine::big::float::Constant::Pi).sqrt() * &t).ln();
        (t.clone() * &t - l).max(&Float::with_val(wp, 1)).sqrt()
    } else {
        erfinv_mpfr(&(Float::with_val(wp, 1) - &q), wp, span)?
    };

    let two_over_sqrt_pi = Float::with_val(wp, 2) / Float::with_val(wp, crate::engine::big::float::Constant::Pi).sqrt();
    let eps = Float::with_val(wp, 1) >> (prec as i32 + 16);

    for _ in 0..64 {
        let f = x.clone().erfc() - &q;
        let df = Float::with_val(wp, -&two_over_sqrt_pi) * (-Float::with_val(wp, &x * &x)).exp();
        if df.is_zero() {
            break;
        }
        let u = f / df;
        let step = &u / (Float::with_val(wp, 1) + &x * &u);
        x -= &step;
        if step.abs() <= Float::with_val(wp, &eps * x.clone().abs().max(&Float::with_val(wp, 1))) {
            break;
        }
    }
    if mirror {
        x = -x;
    }
    Ok(Float::with_val(prec, x))
}

// ---------------------------------------------------------------------------
// Number Theory & Combinatorics (Exact GMP, Strictly Bounded)
// ---------------------------------------------------------------------------

pub fn factorial_int(n: &Integer, span: Span) -> EvalResult<Integer> {
    if *n < 0 {
        return Err(Diagnostic::domain(span, "'factorial' requires a non-negative integer"));
    }
    let nu = n.to_u32().filter(|&v| v <= MAX_FACTORIAL_N).ok_or_else(|| {
        Diagnostic::overflow(span, format!("'factorial' argument exceeds cap of {MAX_FACTORIAL_N}"))
    })?;
    let res = Integer::from(Integer::factorial(nu));
    if res.significant_bits() > MAX_MPZ_BITS {
        return Err(Diagnostic::overflow(span, format!("Factorial result exceeds {MAX_MPZ_BITS}-bit limit")));
    }
    Ok(res)
}

pub fn binomial_int(n: &Integer, k: &Integer, span: Span) -> EvalResult<Integer> {
    if *k < 0 {
        return Ok(Integer::from(0));
    }
    let ku = k.to_u32().ok_or_else(|| Diagnostic::overflow(span, "'binomial' k out of range"))?;
    let res = Integer::from(n.binomial_ref(ku));
    if res.significant_bits() > MAX_MPZ_BITS {
        return Err(Diagnostic::overflow(span, format!("Binomial result exceeds {MAX_MPZ_BITS}-bit limit")));
    }
    Ok(res)
}

pub fn fib_int(n: &Integer, span: Span) -> EvalResult<Integer> {
    let neg = *n < 0;
    let abs_n = n.clone().abs();
    let nu = abs_n.to_u32().filter(|&v| v <= MAX_FIB_N).ok_or_else(|| {
        Diagnostic::overflow(span, format!("'fib' index exceeds cap of {MAX_FIB_N}"))
    })?;
    let mut f = Integer::from(Integer::fibonacci(nu));
    if neg && nu % 2 == 0 {
        f = -f;
    }
    Ok(f)
}

pub fn lucas_int(n: &Integer, span: Span) -> EvalResult<Integer> {
    let neg = *n < 0;
    let abs_n = n.clone().abs();
    let nu = abs_n.to_u32().filter(|&v| v <= MAX_FIB_N).ok_or_else(|| {
        Diagnostic::overflow(span, format!("'lucas' index exceeds cap of {MAX_FIB_N}"))
    })?;
    let mut l = Integer::from(Integer::lucas(nu));
    if neg && nu % 2 == 1 {
        l = -l;
    }
    Ok(l)
}

pub fn is_prime_int(n: &Integer) -> bool {
    if *n <= 1 {
        return false;
    }
    n.is_probably_prime(40) != IsPrime::No
}

pub fn next_prime_int(n: &Integer) -> Integer {
    if *n < 2 {
        return Integer::from(2);
    }
    n.clone().next_prime()
}

pub fn prev_prime_int(n: &Integer, span: Span) -> EvalResult<Integer> {
    if *n <= 2 {
        return Err(Diagnostic::domain(span, "'prev-prime' requires n > 2"));
    }
    if *n == 3 {
        return Ok(Integer::from(2));
    }
    let mut cur = Integer::from(n - 1);
    if cur.is_even() {
        cur -= 1;
    }
    for _ in 0..MAX_FACTOR_ITERS {
        if is_prime_int(&cur) {
            return Ok(cur);
        }
        cur -= 2;
        if cur < 2 {
            break;
        }
    }
    Ok(Integer::from(2))
}

pub fn primes_up_to(limit: usize, span: Span) -> EvalResult<Vec<usize>> {
    if limit > MAX_SIEVE_N {
        return Err(Diagnostic::overflow(
            span,
            format!("'primes-up-to' limit exceeds cap of {MAX_SIEVE_N}"),
        ));
    }
    if limit < 2 {
        return Ok(Vec::new());
    }
    let mut is_comp = vec![false; limit + 1];
    let mut p = 2usize;
    while p * p <= limit {
        if !is_comp[p] {
            let mut m = p * p;
            while m <= limit {
                is_comp[m] = true;
                m += p;
            }
        }
        p += 1;
    }
    let mut out = Vec::new();
    for (num, &comp) in is_comp.iter().enumerate().skip(2) {
        if !comp {
            out.push(num);
        }
    }
    Ok(out)
}

/// Iterative integer factorization via trial division + Brent Pollard-rho (zero recursion, bounded).
pub fn factor_int(n_in: &Integer, span: Span) -> EvalResult<Vec<(Integer, u32)>> {
    if *n_in <= 1 {
        if *n_in < 0 {
            return Err(Diagnostic::domain(span, "'factor' requires a positive integer"));
        }
        return Ok(Vec::new());
    }

    let mut n = n_in.clone();
    let mut raw_factors: Vec<Integer> = Vec::new();

    // Trial division up to 1000
    let mut d = Integer::from(2);
    while d <= 1000 && Integer::from(&d * &d) <= n {
        while n.is_divisible(&d) {
            raw_factors.push(d.clone());
            n /= &d;
        }
        if d == 2 {
            d = Integer::from(3);
        } else {
            d += 2;
        }
    }

    // Iterative work stack for composite remainders (zero recursion!)
    let mut work: Vec<Integer> = Vec::new();
    if n > 1 {
        work.push(n);
    }

    let mut budget = MAX_FACTOR_ITERS;
    while let Some(cur) = work.pop() {
        if cur <= 1 {
            continue;
        }
        if is_prime_int(&cur) {
            raw_factors.push(cur);
            continue;
        }
        let divisor = pollard_rho_brent(&cur, &mut budget, span)?;
        let other = Integer::from(&cur / &divisor);
        work.push(divisor);
        work.push(other);
    }

    raw_factors.sort();
    let mut grouped: Vec<(Integer, u32)> = Vec::new();
    for f in raw_factors {
        if let Some((last_p, last_e)) = grouped.last_mut()
            && *last_p == f
        {
            *last_e += 1;
            continue;
        }
        grouped.push((f, 1));
    }
    Ok(grouped)
}

fn pollard_rho_brent(n: &Integer, budget: &mut usize, span: Span) -> EvalResult<Integer> {
    if n.is_even() {
        return Ok(Integer::from(2));
    }
    for c_val in 1u32..64 {
        let c = Integer::from(c_val);
        let mut y = Integer::from(2);
        let mut r: usize = 1;
        let mut q = Integer::from(1);
        let mut g = Integer::from(1);
        let mut ys = y.clone();
        let mut x = y.clone();
        let m: usize = 128;

        while g == 1 {
            x.clone_from(&y);
            for _ in 0..r {
                y = (Integer::from(&y * &y) + &c) % n;
            }
            let mut k: usize = 0;
            while k < r && g == 1 {
                ys.clone_from(&y);
                let lim = m.min(r - k);
                for _ in 0..lim {
                    if *budget == 0 {
                        return Err(Diagnostic::convergence(
                            span,
                            "Factorization iteration limit exceeded on large composite",
                        ));
                    }
                    *budget -= 1;
                    y = (Integer::from(&y * &y) + &c) % n;
                    let diff = Integer::from(&x - &y).abs();
                    q = (q * diff) % n;
                }
                g = q.clone().gcd(n);
                k += lim;
            }
            r <<= 1;
        }

        if g == *n {
            loop {
                if *budget == 0 {
                    return Err(Diagnostic::convergence(span, "Factorization iteration limit exceeded"));
                }
                *budget -= 1;
                ys = (Integer::from(&ys * &ys) + &c) % n;
                let diff = Integer::from(&x - &ys).abs();
                g = diff.gcd(n);
                if g > 1 {
                    break;
                }
            }
        }
        if g > 1 && g < *n {
            return Ok(g);
        }
    }
    Err(Diagnostic::convergence(span, "Failed to split composite number"))
}

/// Exact integer partition count `p(n)` via Euler's pentagonal number theorem (`n <= 1000`).
pub fn partitions_int(n: usize, span: Span) -> EvalResult<Integer> {
    if n > MAX_PARTITIONS_N {
        return Err(Diagnostic::overflow(
            span,
            format!("'partitions' argument exceeds cap of {MAX_PARTITIONS_N}"),
        ));
    }
    let mut p = vec![Integer::from(0); n + 1];
    p[0] = Integer::from(1);
    for i in 1..=n {
        let mut sum = Integer::from(0);
        let mut k: i64 = 1;
        loop {
            let g1 = (k * (3 * k - 1) / 2) as usize;
            if g1 > i {
                break;
            }
            let sign_pos = (k % 2) != 0;
            if sign_pos {
                sum += &p[i - g1];
            } else {
                sum -= &p[i - g1];
            }
            let g2 = (k * (3 * k + 1) / 2) as usize;
            if g2 <= i {
                if sign_pos {
                    sum += &p[i - g2];
                } else {
                    sum -= &p[i - g2];
                }
            }
            k += 1;
        }
        p[i] = sum;
    }
    Ok(p.pop().unwrap())
}

/// Continued fraction expansion `[a0 a1 ...]`. Exact terminating Euclidean loop on `Int`/`Rat`,
/// bounded `max_terms` (default 20, cap 64) on `Float`.
pub fn continued_fraction(v: &Val, max_terms: usize, prec: u32, span: Span) -> EvalResult<Vec<Integer>> {
    let cap = max_terms.clamp(1, 64);
    let mut out = Vec::new();
    match v {
        Val::Int(n) => {
            out.push(n.clone());
            Ok(out)
        }
        Val::Rat(r) => {
            let mut num = r.numer().clone();
            let mut den = r.denom().clone();
            for _ in 0..cap {
                let (q, rem) = num.div_rem_euc(den.clone());
                out.push(q);
                if rem == 0 {
                    break;
                }
                num = den;
                den = rem;
            }
            Ok(out)
        }
        Val::Float(f) => {
            if !f.is_finite() {
                return Err(Diagnostic::domain(span, "'cfrac' requires a finite real number"));
            }
            let mut cur = Float::with_val(prec, f);
            let eps = Float::with_val(prec, 1) >> (prec as i32 - 32);
            for _ in 0..cap {
                let fl = cur.clone().floor();
                let a = fl.to_integer().unwrap_or_default();
                out.push(a.clone());
                let frac = cur - Float::with_val(prec, &a);
                if frac.clone().abs() <= eps {
                    break;
                }
                cur = Float::with_val(prec, 1) / frac;
            }
            Ok(out)
        }
        _ => Err(Diagnostic::type_err(span, "'cfrac' expects a real number")),
    }
}
