#![forbid(unsafe_code)]
#![allow(
    clippy::missing_const_for_fn,
    clippy::return_self_not_must_use,
    clippy::needless_pass_by_value,
    clippy::suboptimal_flops,
    clippy::imprecise_flops,
    clippy::doc_markdown,
    clippy::should_implement_trait,
    clippy::needless_lifetimes,
    clippy::elidable_lifetime_names
)]

//! Pure-Rust arbitrary-precision numeric layer backed by `dashu` (`IBig`, `RBig`,
//! `FBig<HalfEven, 2>`, `CBig<HalfEven, 2>`) with zero unsafe code and zero C dependencies.

use std::cmp::Ordering;
use std::fmt;
use std::hash::Hash;
use std::ops::{
    Add, AddAssign, BitAnd, BitAndAssign, BitOr, BitOrAssign, BitXor, BitXorAssign, Div,
    DivAssign, Mul, MulAssign, Neg, Not, Rem, RemAssign, Shl, ShlAssign, Shr, ShrAssign, Sub,
    SubAssign,
};
use std::str::FromStr;

use dashu::base::{Abs, BitTest, EstimatedLog2, ExtendedGcd, Gcd, RemEuclid, Sign, SquareRoot, UnsignedAbs};
use dashu::complex::{CBig, Context as CContext};
use dashu::float::round::mode::HalfEven;
use dashu::float::{Context as FContext, DBig, FBig, FpError, FpResult};
use dashu::integer::{IBig, UBig};
use dashu::rational::RBig;

type BinFloat = FBig<HalfEven, 2>;
type BinComplex = CBig<HalfEven, 2>;

// ---------------------------------------------------------------------------
// Submodules matching expected paths
// ---------------------------------------------------------------------------

pub mod ops {
    pub trait Pow<Rhs> {
        type Output;
        fn pow(self, rhs: Rhs) -> Self::Output;
    }

    pub trait RemRounding<Rhs = Self> {
        type Output;
        fn rem_floor(self, rhs: Rhs) -> Self::Output;
        fn rem_ceil(self, rhs: Rhs) -> Self::Output;
        fn rem_euc(self, rhs: Rhs) -> Self::Output;
    }
}

pub mod integer {
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum IsPrime {
        No,
        Probably,
        Yes,
    }
}

pub mod float {
    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum Constant {
        Pi,
        Euler,
        Log2,
        Catalan,
    }

    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum Special {
        Zero,
        NegZero,
        Infinity,
        NegInfinity,
        Nan,
    }
}

pub mod rand {
    use std::marker::PhantomData;
    use std::time::{SystemTime, UNIX_EPOCH};

    use super::Integer;

    /// Pure-Rust xoshiro256** deterministic/seedable PRNG.
    #[derive(Debug, Clone)]
    pub struct RandState<'a> {
        s: [u64; 4],
        _marker: PhantomData<&'a ()>,
    }

    impl Default for RandState<'static> {
        fn default() -> Self {
            Self::new()
        }
    }

    fn splitmix64(x: &mut u64) -> u64 {
        *x = x.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = *x;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }

    impl RandState<'static> {
        pub fn new() -> Self {
            let mut seed = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map_or(0x5ca1_c202_7000_0001_u64, |d| d.as_nanos() as u64);
            if seed == 0 {
                seed = 0x5ca1_c202_7000_0001_u64;
            }
            Self::from_seed_u64(seed)
        }
    }

    impl RandState<'_> {
        pub fn from_seed_u64(mut seed: u64) -> Self {
            let s = [
                splitmix64(&mut seed),
                splitmix64(&mut seed),
                splitmix64(&mut seed),
                splitmix64(&mut seed),
            ];
            Self { s, _marker: PhantomData }
        }

        pub fn seed(&mut self, seed: &Integer) {
            let mut acc: u64 = 0x243f_6a88_85a3_08d3;
            let (sign, words) = seed.0.as_sign_words();
            if sign == dashu::base::Sign::Negative {
                acc ^= 0xffff_ffff_ffff_ffff;
            }
            for &w in words {
                acc = acc.rotate_left(13) ^ u64::from(w);
            }
            *self = Self::from_seed_u64(acc);
        }

        pub fn next_u64(&mut self) -> u64 {
            let result = self.s[1].wrapping_mul(5).rotate_left(7).wrapping_mul(9);
            let t = self.s[1] << 17;
            self.s[2] ^= self.s[0];
            self.s[3] ^= self.s[1];
            self.s[1] ^= self.s[2];
            self.s[0] ^= self.s[3];
            self.s[2] ^= t;
            self.s[3] = self.s[3].rotate_left(45);
            result
        }

        pub fn bits(&mut self, n: u32) -> u32 {
            if n == 0 {
                return 0;
            }
            let r = self.next_u64();
            if n >= 32 {
                (r >> 32) as u32
            } else {
                (r >> (64 - n)) as u32
            }
        }

        pub fn below(&mut self, bound: u32) -> u32 {
            if bound <= 1 {
                return 0;
            }
            let b = u64::from(bound);
            let zone = u64::MAX - (u64::MAX % b);
            loop {
                let r = self.next_u64();
                if r < zone {
                    return (r % b) as u32;
                }
            }
        }

        pub fn next_f64_unit(&mut self) -> f64 {
            ((self.next_u64() >> 11) as f64) * (1.0 / ((1u64 << 53) as f64))
        }
    }
}

// ---------------------------------------------------------------------------
// Integer (backed by dashu::integer::IBig)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Default)]
pub struct Integer(pub IBig);

impl Integer {
    pub fn new() -> Self {
        Self(IBig::ZERO)
    }

    pub fn from_str_radix(s: &str, radix: i32) -> Result<Self, String> {
        let r = u32::try_from(radix).map_err(|_| "invalid radix".to_string())?;
        IBig::from_str_radix(s.trim(), r)
            .map(Self)
            .map_err(|e| format!("{e}"))
    }

    pub fn to_string_radix(&self, radix: i32) -> String {
        let r = u8::try_from(radix).unwrap_or(10).clamp(2, 36);
        format!("{}", self.0.in_radix(r))
    }

    pub fn significant_bits(&self) -> u32 {
        (&self.0).unsigned_abs().bit_len() as u32
    }

    pub fn is_zero(&self) -> bool {
        self.0.is_zero()
    }

    pub fn is_negative(&self) -> bool {
        self.0.sign() == Sign::Negative
    }

    pub fn is_even(&self) -> bool {
        !self.0.bit(0)
    }

    pub fn is_odd(&self) -> bool {
        self.0.bit(0)
    }

    pub fn cmp0(&self) -> Ordering {
        if self.0.is_zero() {
            Ordering::Equal
        } else if self.0.sign() == Sign::Negative {
            Ordering::Less
        } else {
            Ordering::Greater
        }
    }

    pub fn abs(self) -> Self {
        Self(self.0.abs())
    }

    pub fn abs_ref(&self) -> Self {
        Self((&self.0).abs())
    }

    pub fn signum(self) -> Self {
        Self(self.0.signum())
    }

    pub fn to_i32(&self) -> Option<i32> {
        i32::try_from(&self.0).ok()
    }

    pub fn to_i64(&self) -> Option<i64> {
        i64::try_from(&self.0).ok()
    }

    pub fn to_i128(&self) -> Option<i128> {
        i128::try_from(&self.0).ok()
    }

    pub fn to_u8(&self) -> Option<u8> {
        u8::try_from(&self.0).ok()
    }

    pub fn to_u16(&self) -> Option<u16> {
        u16::try_from(&self.0).ok()
    }

    pub fn to_u32(&self) -> Option<u32> {
        u32::try_from(&self.0).ok()
    }

    pub fn to_u64(&self) -> Option<u64> {
        u64::try_from(&self.0).ok()
    }

    pub fn to_usize(&self) -> Option<usize> {
        usize::try_from(&self.0).ok()
    }

    pub fn to_isize(&self) -> Option<isize> {
        isize::try_from(&self.0).ok()
    }

    pub fn to_f64(&self) -> f64 {
        Float::with_val(64, self).to_f64()
    }

    pub fn gcd(self, other: &Self) -> Self {
        Self(IBig::from(self.0.unsigned_abs().gcd((&other.0).unsigned_abs())))
    }

    pub fn gcd_ref(&self, other: &Self) -> Self {
        Self(IBig::from((&self.0).unsigned_abs().gcd((&other.0).unsigned_abs())))
    }

    pub fn lcm(self, other: &Self) -> Self {
        if self.is_zero() || other.is_zero() {
            return Self::new();
        }
        let a = self.0.unsigned_abs();
        let b = (&other.0).unsigned_abs();
        let g = (&a).gcd(&b);
        Self(IBig::from((a / g) * b))
    }

    pub fn extended_gcd(self, other: Self, _t: Self) -> (Self, Self, Self) {
        let (g, x, y) = self.0.gcd_ext(other.0);
        (Self(IBig::from(g)), Self(x), Self(y))
    }

    pub fn sqrt(self) -> Self {
        if self.0.sign() == Sign::Negative {
            return Self::new();
        }
        Self(IBig::from(self.0.unsigned_abs().sqrt()))
    }

    pub fn sqrt_rem(self, _rem: Self) -> (Self, Self) {
        let mag = self.0.unsigned_abs();
        let s = mag.sqrt();
        let r = mag - (&s * &s);
        (Self(IBig::from(s)), Self(IBig::from(r)))
    }

    pub fn root_rem(self, _rem: Self, n: u32) -> (Self, Self) {
        if n == 0 {
            return (Self::new(), self);
        }
        let r = self.0.nth_root(n as usize);
        let rem = self.0 - r.pow(n as usize);
        (Self(r), Self(rem))
    }

    pub fn div_rem(self, rhs: Self) -> (Self, Self) {
        let q = &self.0 / &rhs.0;
        let r = &self.0 % &rhs.0;
        (Self(q), Self(r))
    }

    pub fn div_rem_ref(&self, rhs: &Self) -> (Self, Self) {
        let q = &self.0 / &rhs.0;
        let r = &self.0 % &rhs.0;
        (Self(q), Self(r))
    }

    pub fn div_rem_euc(self, rhs: Self) -> (Self, Self) {
        let r = IBig::from((&self.0).rem_euclid(&rhs.0));
        let q = (&self.0 - &r) / &rhs.0;
        (Self(q), Self(r))
    }

    pub fn div_rem_floor(self, rhs: Self) -> (Self, Self) {
        let q = &self.0 / &rhs.0;
        let r = &self.0 % &rhs.0;
        if !r.is_zero() && ((r.sign() == Sign::Negative) != (rhs.0.sign() == Sign::Negative)) {
            (Self(q - IBig::ONE), Self(r + rhs.0))
        } else {
            (Self(q), Self(r))
        }
    }

    pub fn is_divisible(&self, d: &Self) -> bool {
        if d.is_zero() {
            return self.is_zero();
        }
        (&self.0 % &d.0).is_zero()
    }

    pub fn pow_mod(self, exp: &Self, modulus: &Self) -> Result<Self, Self> {
        self.pow_mod_ref(exp, modulus)
    }

    pub fn pow_mod_ref(&self, exp: &Self, modulus: &Self) -> Result<Self, Self> {
        if modulus.is_zero() {
            return Err(Self::new());
        }
        let m = (&modulus.0).unsigned_abs();
        if m == UBig::ONE {
            return Ok(Self::new());
        }
        let (base_u, exp_u) = if exp.0.sign() == Sign::Negative {
            let inv = self.clone().invert(modulus).map_err(|_| Self::new())?;
            (inv.0.unsigned_abs() % &m, (&exp.0).unsigned_abs())
        } else {
            let rem = (&self.0).rem_euclid(IBig::from(m.clone()));
            (rem, (&exp.0).unsigned_abs())
        };
        let mut result = UBig::ONE;
        let mut base = base_u % &m;
        let mut e = exp_u;
        while !e.is_zero() {
            if e.bit(0) {
                result = (result * &base) % &m;
            }
            base = (&base * &base) % &m;
            e >>= 1;
        }
        Ok(Self(IBig::from(result)))
    }

    pub fn invert(self, modulus: &Self) -> Result<Self, Self> {
        if modulus.is_zero() {
            return Err(self);
        }
        let m = (&modulus.0).unsigned_abs();
        let m_i = IBig::from(m);
        let (g, x, _) = self.0.gcd_ext(&m_i);
        if g != UBig::ONE {
            return Err(Self(IBig::from(g)));
        }
        let inv = IBig::from(x.rem_euclid(m_i));
        Ok(Self(inv))
    }

    pub fn factorial(n: u32) -> Self {
        let mut acc = UBig::ONE;
        for k in 2..=n {
            acc *= UBig::from(k);
        }
        Self(IBig::from(acc))
    }

    pub fn fibonacci(n: u32) -> Self {
        if n == 0 {
            return Self::new();
        }
        // Fast doubling algorithm: O(log n) multiplications
        let mut a = UBig::ZERO;
        let mut b = UBig::ONE;
        let bits = 32 - n.leading_zeros();
        for i in (0..bits).rev() {
            let two_b_minus_a = (&b << 1) - &a;
            let c = &a * two_b_minus_a;
            let d = &a * &a + &b * &b;
            if (n >> i) & 1 == 1 {
                a.clone_from(&d);
                b = c + d;
            } else {
                a = c;
                b = d;
            }
        }
        Self(IBig::from(a))
    }

    pub fn lucas(n: u32) -> Self {
        if n == 0 {
            return Self::from(2);
        }
        if n == 1 {
            return Self::from(1);
        }
        // L_n = F_{n-1} + F_{n+1}
        let f_prev = Self::fibonacci(n - 1);
        let f_next = Self::fibonacci(n + 1);
        f_prev + f_next
    }

    pub fn binomial(self, k: u32) -> Self {
        self.binomial_ref(k)
    }

    pub fn binomial_ref(&self, k: u32) -> Self {
        if k == 0 {
            return Self::from(1);
        }
        // Generalized binomial coefficient C(n, k) = n*(n-1)*...*(n-k+1) / k!
        let mut num = IBig::ONE;
        let mut den = UBig::ONE;
        for i in 0..k {
            num *= &self.0 - IBig::from(i);
            den *= UBig::from(i + 1);
        }
        Self(num / IBig::from(den))
    }

    /// Kronecker / Jacobi / Legendre symbol `(self / n)`.
    pub fn kronecker(&self, n: &Self) -> i32 {
        let a = self.0.clone();
        let mut b = n.0.clone();
        if b.is_zero() {
            return i32::from(a == IBig::ONE || a == IBig::NEG_ONE);
        }
        if !a.bit(0) && !b.bit(0) {
            return 0;
        }
        let mut k: i32 = 1;
        // Handle sign of b
        if b.sign() == Sign::Negative {
            b = -b;
            if a.sign() == Sign::Negative {
                k = -k;
            }
        }
        // Remove factors of 2 from b
        let mut v: u32 = 0;
        while !b.bit(0) {
            b >>= 1;
            v += 1;
        }
        if v % 2 == 1 {
            let a_mod8 = u8::try_from(a.clone().rem_euclid(IBig::from(8))).unwrap_or(0);
            if a_mod8 == 3 || a_mod8 == 5 {
                k = -k;
            }
        }
        // Now b is odd and >= 1
        let mut bu = b.unsigned_abs();
        let mut au = a.rem_euclid(IBig::from(bu.clone()));
        while !au.is_zero() {
            let mut t: u32 = 0;
            while !au.bit(0) {
                au >>= 1;
                t += 1;
            }
            if t % 2 == 1 {
                let b_mod8 = u8::try_from(&bu % UBig::from(8u8)).unwrap_or(0);
                if b_mod8 == 3 || b_mod8 == 5 {
                    k = -k;
                }
            }
            if u8::try_from(&au % UBig::from(4u8)).unwrap_or(0) == 3
                && u8::try_from(&bu % UBig::from(4u8)).unwrap_or(0) == 3
            {
                k = -k;
            }
            let next_a = bu % &au;
            bu = au;
            au = next_a;
        }
        if bu == UBig::ONE { k } else { 0 }
    }

    pub fn is_probably_prime(&self, reps: u32) -> integer::IsPrime {
        use integer::IsPrime;
        if self.0 <= IBig::ONE {
            return IsPrime::No;
        }
        let n = (&self.0).unsigned_abs();
        let small_primes: [u64; 25] = [
            2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61, 67, 71, 73, 79,
            83, 89, 97,
        ];
        for p in small_primes {
            let pu = UBig::from(p);
            if n == pu {
                return IsPrime::Yes;
            }
            if (&n % &pu).is_zero() {
                return IsPrime::No;
            }
        }
        if n < UBig::from(10_000u64) {
            return IsPrime::Yes;
        }
        // Deterministic Miller-Rabin bases (exact for all n < 3.3e24, strong probable prime above)
        let n_minus_1 = &n - UBig::ONE;
        let mut d = n_minus_1.clone();
        let mut s: u32 = 0;
        while !d.bit(0) {
            d >>= 1;
            s += 1;
        }
        let bases: &[u64] = &[2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61];
        let count = (reps as usize).clamp(12, bases.len());
        let mod_i = Self(IBig::from(n.clone()));
        let exp_i = Self(IBig::from(d));
        for &a in &bases[..count] {
            let au = UBig::from(a);
            if au >= n {
                continue;
            }
            let Ok(x_i) = Self::from(a).pow_mod_ref(&exp_i, &mod_i) else {
                return IsPrime::No;
            };
            let mut x = x_i.0.unsigned_abs();
            if x == UBig::ONE || x == n_minus_1 {
                continue;
            }
            let mut composite = true;
            for _ in 1..s {
                x = (&x * &x) % &n;
                if x == n_minus_1 {
                    composite = false;
                    break;
                }
            }
            if composite {
                return IsPrime::No;
            }
        }
        if n.bit_len() <= 64 {
            IsPrime::Yes
        } else {
            IsPrime::Probably
        }
    }

    pub fn next_prime(self) -> Self {
        if self.0 < IBig::from(2) {
            return Self::from(2);
        }
        let mut cand = self.0 + IBig::ONE;
        if !cand.bit(0) && cand > IBig::from(2) {
            cand += IBig::ONE;
        }
        loop {
            let c = Self(cand.clone());
            if c.is_probably_prime(25) != integer::IsPrime::No {
                return c;
            }
            cand += IBig::from(2);
        }
    }

    pub fn get_bit(&self, index: u32) -> bool {
        self.0.bit(index as usize)
    }

    pub fn find_one(&self, start: u32) -> Option<u32> {
        let bits = self.significant_bits();
        for i in start..bits {
            if self.0.bit(i as usize) {
                return Some(i);
            }
        }
        if self.is_negative() {
            Some(bits.max(start))
        } else {
            None
        }
    }

    pub fn count_ones(&self) -> Option<u32> {
        if self.0.sign() == Sign::Negative {
            return None;
        }
        let (_, words) = self.0.as_sign_words();
        let total: u32 = words.iter().map(|w| w.count_ones()).sum();
        Some(total)
    }

    pub fn keep_bits(self, n: u32) -> Self {
        let mask = (IBig::ONE << (n as usize)) - IBig::ONE;
        Self(self.0 & mask)
    }

    pub fn random_below(self, rng: &mut rand::RandState<'_>) -> Self {
        if self.0 <= IBig::ONE {
            return Self::new();
        }
        let bound = (&self.0).unsigned_abs();
        let bits = bound.bit_len();
        let words_needed = bits.div_ceil(64);
        loop {
            let mut val = UBig::ZERO;
            for i in 0..words_needed {
                let w = rng.next_u64();
                val |= UBig::from(w) << (i * 64);
            }
            let extra = words_needed * 64 - bits;
            if extra > 0 {
                val >>= extra;
            }
            if val < bound {
                return Self(IBig::from(val));
            }
        }
    }
}

impl fmt::Display for Integer {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.0)
    }
}

impl FromStr for Integer {
    type Err = String;
    fn from_str(s: &str) -> Result<Self, Self::Err> {
        Self::from_str_radix(s, 10)
    }
}

macro_rules! impl_int_from {
    ($($t:ty),*) => {
        $(
            impl From<$t> for Integer {
                fn from(v: $t) -> Self {
                    Self(IBig::from(v))
                }
            }
            impl PartialEq<$t> for Integer {
                fn eq(&self, other: &$t) -> bool {
                    self.0 == IBig::from(*other)
                }
            }
            impl PartialEq<Integer> for $t {
                fn eq(&self, other: &Integer) -> bool {
                    IBig::from(*self) == other.0
                }
            }
            impl PartialOrd<$t> for Integer {
                fn partial_cmp(&self, other: &$t) -> Option<Ordering> {
                    Some(self.0.cmp(&IBig::from(*other)))
                }
            }
            impl PartialOrd<Integer> for $t {
                fn partial_cmp(&self, other: &Integer) -> Option<Ordering> {
                    Some(IBig::from(*self).cmp(&other.0))
                }
            }
        )*
    };
}

impl_int_from!(i8, i16, i32, i64, i128, isize, u8, u16, u32, u64, u128, usize);

impl From<IBig> for Integer {
    fn from(v: IBig) -> Self {
        Self(v)
    }
}

impl From<UBig> for Integer {
    fn from(v: UBig) -> Self {
        Self(IBig::from(v))
    }
}

impl From<&Integer> for Integer {
    fn from(v: &Integer) -> Self {
        v.clone()
    }
}

// Integer arithmetic & bitwise operators
macro_rules! impl_int_binop {
    ($trait:ident, $method:ident, $assign_trait:ident, $assign_method:ident) => {
        impl $trait for Integer {
            type Output = Integer;
            fn $method(self, rhs: Integer) -> Integer {
                Integer(self.0.$method(rhs.0))
            }
        }
        impl $trait<&Integer> for Integer {
            type Output = Integer;
            fn $method(self, rhs: &Integer) -> Integer {
                Integer(self.0.$method(&rhs.0))
            }
        }
        impl $trait<Integer> for &Integer {
            type Output = Integer;
            fn $method(self, rhs: Integer) -> Integer {
                Integer((&self.0).$method(rhs.0))
            }
        }
        impl $trait<&Integer> for &Integer {
            type Output = Integer;
            fn $method(self, rhs: &Integer) -> Integer {
                Integer((&self.0).$method(&rhs.0))
            }
        }
        impl $assign_trait for Integer {
            fn $assign_method(&mut self, rhs: Integer) {
                self.0.$assign_method(rhs.0);
            }
        }
        impl $assign_trait<&Integer> for Integer {
            fn $assign_method(&mut self, rhs: &Integer) {
                self.0.$assign_method(&rhs.0);
            }
        }
    };
}

impl_int_binop!(Add, add, AddAssign, add_assign);
impl_int_binop!(Sub, sub, SubAssign, sub_assign);
impl_int_binop!(Mul, mul, MulAssign, mul_assign);
impl_int_binop!(Div, div, DivAssign, div_assign);
impl_int_binop!(Rem, rem, RemAssign, rem_assign);
impl_int_binop!(BitAnd, bitand, BitAndAssign, bitand_assign);
impl_int_binop!(BitOr, bitor, BitOrAssign, bitor_assign);
impl_int_binop!(BitXor, bitxor, BitXorAssign, bitxor_assign);


macro_rules! impl_int_prim_ops {
    ($($t:ty),*) => {
        $(
            impl Add<$t> for Integer {
                type Output = Integer;
                fn add(self, rhs: $t) -> Integer { Integer(self.0 + IBig::from(rhs)) }
            }
            impl Add<$t> for &Integer {
                type Output = Integer;
                fn add(self, rhs: $t) -> Integer { Integer(&self.0 + IBig::from(rhs)) }
            }
            impl AddAssign<$t> for Integer {
                fn add_assign(&mut self, rhs: $t) { self.0 += IBig::from(rhs); }
            }
            impl Sub<$t> for Integer {
                type Output = Integer;
                fn sub(self, rhs: $t) -> Integer { Integer(self.0 - IBig::from(rhs)) }
            }
            impl Sub<$t> for &Integer {
                type Output = Integer;
                fn sub(self, rhs: $t) -> Integer { Integer(&self.0 - IBig::from(rhs)) }
            }
            impl SubAssign<$t> for Integer {
                fn sub_assign(&mut self, rhs: $t) { self.0 -= IBig::from(rhs); }
            }
            impl Mul<$t> for Integer {
                type Output = Integer;
                fn mul(self, rhs: $t) -> Integer { Integer(self.0 * IBig::from(rhs)) }
            }
            impl Mul<$t> for &Integer {
                type Output = Integer;
                fn mul(self, rhs: $t) -> Integer { Integer(&self.0 * IBig::from(rhs)) }
            }
            impl MulAssign<$t> for Integer {
                fn mul_assign(&mut self, rhs: $t) { self.0 *= IBig::from(rhs); }
            }
            impl Div<$t> for Integer {
                type Output = Integer;
                fn div(self, rhs: $t) -> Integer { Integer(self.0 / IBig::from(rhs)) }
            }
            impl Div<$t> for &Integer {
                type Output = Integer;
                fn div(self, rhs: $t) -> Integer { Integer(&self.0 / IBig::from(rhs)) }
            }
            impl Rem<$t> for Integer {
                type Output = Integer;
                fn rem(self, rhs: $t) -> Integer { Integer(self.0 % IBig::from(rhs)) }
            }
            impl Rem<$t> for &Integer {
                type Output = Integer;
                fn rem(self, rhs: $t) -> Integer { Integer(&self.0 % IBig::from(rhs)) }
            }
        )*
    };
}

impl_int_prim_ops!(i32, u32, i64, u64, usize, isize);

impl Neg for Integer {
    type Output = Integer;
    fn neg(self) -> Integer {
        Integer(-self.0)
    }
}
impl Neg for &Integer {
    type Output = Integer;
    fn neg(self) -> Integer {
        Integer(-&self.0)
    }
}
impl Not for Integer {
    type Output = Integer;
    fn not(self) -> Integer {
        Integer(!self.0)
    }
}
impl Not for &Integer {
    type Output = Integer;
    fn not(self) -> Integer {
        Integer(!&self.0)
    }
}

impl Shl<u32> for Integer {
    type Output = Integer;
    fn shl(self, rhs: u32) -> Integer {
        Integer(self.0 << (rhs as usize))
    }
}
impl Shl<u32> for &Integer {
    type Output = Integer;
    fn shl(self, rhs: u32) -> Integer {
        Integer(&self.0 << (rhs as usize))
    }
}
impl ShlAssign<u32> for Integer {
    fn shl_assign(&mut self, rhs: u32) {
        self.0 <<= rhs as usize;
    }
}
impl Shr<u32> for Integer {
    type Output = Integer;
    fn shr(self, rhs: u32) -> Integer {
        Integer(self.0 >> (rhs as usize))
    }
}
impl Shr<u32> for &Integer {
    type Output = Integer;
    fn shr(self, rhs: u32) -> Integer {
        Integer(&self.0 >> (rhs as usize))
    }
}
impl ShrAssign<u32> for Integer {
    fn shr_assign(&mut self, rhs: u32) {
        self.0 >>= rhs as usize;
    }
}

impl ops::Pow<u32> for Integer {
    type Output = Integer;
    fn pow(self, rhs: u32) -> Integer {
        Integer(self.0.pow(rhs as usize))
    }
}
impl ops::Pow<u32> for &Integer {
    type Output = Integer;
    fn pow(self, rhs: u32) -> Integer {
        Integer(self.0.pow(rhs as usize))
    }
}

impl ops::RemRounding<&Integer> for Integer {
    type Output = Integer;
    fn rem_floor(self, rhs: &Integer) -> Integer {
        self.div_rem_floor(rhs.clone()).1
    }
    fn rem_ceil(self, rhs: &Integer) -> Integer {
        let r = &self.0 % &rhs.0;
        if !r.is_zero() && ((r.sign() == Sign::Negative) == (rhs.0.sign() == Sign::Negative)) {
            Integer(r - &rhs.0)
        } else {
            Integer(r)
        }
    }
    fn rem_euc(self, rhs: &Integer) -> Integer {
        Integer(IBig::from(self.0.rem_euclid(&rhs.0)))
    }
}
impl ops::RemRounding<Integer> for Integer {
    type Output = Integer;
    fn rem_floor(self, rhs: Integer) -> Integer {
        self.div_rem_floor(rhs).1
    }
    fn rem_ceil(self, rhs: Integer) -> Integer {
        ops::RemRounding::rem_ceil(self, &rhs)
    }
    fn rem_euc(self, rhs: Integer) -> Integer {
        Integer(IBig::from(self.0.rem_euclid(rhs.0)))
    }
}

// ---------------------------------------------------------------------------
// Rational (normalized reduced fraction backed by dashu::rational::RBig)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct Rational {
    numer: Integer,
    denom: Integer, // strictly > 0, coprime with numer
}

impl Default for Rational {
    fn default() -> Self {
        Self::new()
    }
}

impl Rational {
    pub fn new() -> Self {
        Self { numer: Integer::from(0), denom: Integer::from(1) }
    }

    fn from_rbig(r: RBig) -> Self {
        let (n, d) = r.into_parts();
        Self { numer: Integer(n), denom: Integer(IBig::from(d)) }
    }

    fn to_rbig(&self) -> RBig {
        RBig::from_parts(self.numer.0.clone(), (&self.denom.0).unsigned_abs())
    }

    pub fn numer(&self) -> &Integer {
        &self.numer
    }

    pub fn denom(&self) -> &Integer {
        &self.denom
    }

    pub fn into_numer_denom(self) -> (Integer, Integer) {
        (self.numer, self.denom)
    }

    pub fn is_zero(&self) -> bool {
        self.numer.is_zero()
    }

    pub fn is_integer(&self) -> bool {
        self.denom == 1
    }

    pub fn cmp0(&self) -> Ordering {
        self.numer.cmp0()
    }

    pub fn abs(self) -> Self {
        Self { numer: self.numer.abs(), denom: self.denom }
    }

    pub fn recip(self) -> Self {
        Self::from((self.denom, self.numer))
    }

    pub fn floor(self) -> Self {
        let (q, _) = self.numer.div_rem_floor(self.denom);
        Self::from(q)
    }

    pub fn ceil(self) -> Self {
        let (q, r) = self.numer.div_rem_floor(self.denom);
        if r.is_zero() {
            Self::from(q)
        } else {
            Self::from(q + 1)
        }
    }

    pub fn trunc(self) -> Self {
        let q = self.numer / self.denom;
        Self::from(q)
    }

    pub fn round(self) -> Self {
        // Round half away from zero (matches rug/GMP Rational::round)
        let neg = self.numer.cmp0() == Ordering::Less;
        let abs_n = self.numer.abs();
        let (q, r) = abs_n.div_rem(self.denom.clone());
        let rounded = if (&r * 2) >= self.denom { q + 1 } else { q };
        Self::from(if neg { -rounded } else { rounded })
    }

    pub fn to_f64(&self) -> f64 {
        Float::with_val(64, self).to_f64()
    }

    pub fn from_f64(v: f64) -> Option<Self> {
        if !v.is_finite() {
            return None;
        }
        RBig::try_from(v).ok().map(Self::from_rbig)
    }
}

impl fmt::Display for Rational {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        if self.denom == 1 {
            write!(f, "{}", self.numer)
        } else {
            write!(f, "{}/{}", self.numer, self.denom)
        }
    }
}

impl Ord for Rational {
    fn cmp(&self, other: &Self) -> Ordering {
        (&self.numer * &other.denom).cmp(&(&other.numer * &self.denom))
    }
}

impl PartialOrd for Rational {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl From<Integer> for Rational {
    fn from(n: Integer) -> Self {
        Self { numer: n, denom: Integer::from(1) }
    }
}

impl From<&Integer> for Rational {
    fn from(n: &Integer) -> Self {
        Self { numer: n.clone(), denom: Integer::from(1) }
    }
}

impl From<(Integer, Integer)> for Rational {
    fn from((n, d): (Integer, Integer)) -> Self {
        Self::from_rbig(RBig::from_parts_signed(n.0, d.0))
    }
}

impl From<(&Integer, &Integer)> for Rational {
    fn from((n, d): (&Integer, &Integer)) -> Self {
        Self::from_rbig(RBig::from_parts_signed(n.0.clone(), d.0.clone()))
    }
}

impl From<(i64, i64)> for Rational {
    fn from((n, d): (i64, i64)) -> Self {
        Self::from_rbig(RBig::from_parts_signed(IBig::from(n), IBig::from(d)))
    }
}

impl From<(i128, i128)> for Rational {
    fn from((n, d): (i128, i128)) -> Self {
        Self::from_rbig(RBig::from_parts_signed(IBig::from(n), IBig::from(d)))
    }
}

impl From<(i32, i32)> for Rational {
    fn from((n, d): (i32, i32)) -> Self {
        Self::from_rbig(RBig::from_parts_signed(IBig::from(n), IBig::from(d)))
    }
}

impl From<(u64, u64)> for Rational {
    fn from((n, d): (u64, u64)) -> Self {
        Self::from_rbig(RBig::from_parts(IBig::from(n), UBig::from(d)))
    }
}

macro_rules! impl_rat_from_prim {
    ($($t:ty),*) => {
        $(
            impl From<$t> for Rational {
                fn from(v: $t) -> Self {
                    Self { numer: Integer::from(v), denom: Integer::from(1) }
                }
            }
            impl PartialEq<$t> for Rational {
                fn eq(&self, other: &$t) -> bool {
                    self.denom == 1 && self.numer == *other
                }
            }
            impl PartialOrd<$t> for Rational {
                fn partial_cmp(&self, other: &$t) -> Option<Ordering> {
                    Some(self.cmp(&Rational::from(*other)))
                }
            }
        )*
    };
}

impl_rat_from_prim!(i32, u32, i64, u64, i128, isize, usize);

impl Add for Rational {
    type Output = Rational;
    fn add(self, rhs: Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() + rhs.to_rbig())
    }
}
impl Add<&Rational> for Rational {
    type Output = Rational;
    fn add(self, rhs: &Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() + rhs.to_rbig())
    }
}
impl Add<Rational> for &Rational {
    type Output = Rational;
    fn add(self, rhs: Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() + rhs.to_rbig())
    }
}
impl Add<&Rational> for &Rational {
    type Output = Rational;
    fn add(self, rhs: &Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() + rhs.to_rbig())
    }
}
impl AddAssign for Rational {
    fn add_assign(&mut self, rhs: Rational) {
        *self = self.clone() + rhs;
    }
}
impl AddAssign<&Rational> for Rational {
    fn add_assign(&mut self, rhs: &Rational) {
        *self = &*self + rhs;
    }
}

impl Sub for Rational {
    type Output = Rational;
    fn sub(self, rhs: Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() - rhs.to_rbig())
    }
}
impl Sub<&Rational> for Rational {
    type Output = Rational;
    fn sub(self, rhs: &Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() - rhs.to_rbig())
    }
}
impl Sub<Rational> for &Rational {
    type Output = Rational;
    fn sub(self, rhs: Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() - rhs.to_rbig())
    }
}
impl Sub<&Rational> for &Rational {
    type Output = Rational;
    fn sub(self, rhs: &Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() - rhs.to_rbig())
    }
}
impl SubAssign for Rational {
    fn sub_assign(&mut self, rhs: Rational) {
        *self = self.clone() - rhs;
    }
}
impl SubAssign<&Rational> for Rational {
    fn sub_assign(&mut self, rhs: &Rational) {
        *self = &*self - rhs;
    }
}

impl Mul for Rational {
    type Output = Rational;
    fn mul(self, rhs: Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() * rhs.to_rbig())
    }
}
impl Mul<&Rational> for Rational {
    type Output = Rational;
    fn mul(self, rhs: &Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() * rhs.to_rbig())
    }
}
impl Mul<Rational> for &Rational {
    type Output = Rational;
    fn mul(self, rhs: Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() * rhs.to_rbig())
    }
}
impl Mul<&Rational> for &Rational {
    type Output = Rational;
    fn mul(self, rhs: &Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() * rhs.to_rbig())
    }
}
impl MulAssign for Rational {
    fn mul_assign(&mut self, rhs: Rational) {
        *self = self.clone() * rhs;
    }
}
impl MulAssign<&Rational> for Rational {
    fn mul_assign(&mut self, rhs: &Rational) {
        *self = &*self * rhs;
    }
}

impl Div for Rational {
    type Output = Rational;
    fn div(self, rhs: Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() / rhs.to_rbig())
    }
}
impl Div<&Rational> for Rational {
    type Output = Rational;
    fn div(self, rhs: &Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() / rhs.to_rbig())
    }
}
impl Div<Rational> for &Rational {
    type Output = Rational;
    fn div(self, rhs: Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() / rhs.to_rbig())
    }
}
impl Div<&Rational> for &Rational {
    type Output = Rational;
    fn div(self, rhs: &Rational) -> Rational {
        Rational::from_rbig(self.to_rbig() / rhs.to_rbig())
    }
}
impl DivAssign for Rational {
    fn div_assign(&mut self, rhs: Rational) {
        *self = self.clone() / rhs;
    }
}
impl DivAssign<&Rational> for Rational {
    fn div_assign(&mut self, rhs: &Rational) {
        *self = &*self / rhs;
    }
}

impl Neg for Rational {
    type Output = Rational;
    fn neg(self) -> Rational {
        Rational { numer: -self.numer, denom: self.denom }
    }
}
impl Neg for &Rational {
    type Output = Rational;
    fn neg(self) -> Rational {
        Rational { numer: -&self.numer, denom: self.denom.clone() }
    }
}

impl ops::Pow<i32> for Rational {
    type Output = Rational;
    fn pow(self, rhs: i32) -> Rational {
        if rhs == 0 {
            return Rational::from(1);
        }
        let e = rhs.unsigned_abs();
        if rhs > 0 {
            Rational { numer: ops::Pow::pow(self.numer, e), denom: ops::Pow::pow(self.denom, e) }
        } else {
            let inv = self.recip();
            Rational { numer: ops::Pow::pow(inv.numer, e), denom: ops::Pow::pow(inv.denom, e) }
        }
    }
}
impl ops::Pow<u32> for Rational {
    type Output = Rational;
    fn pow(self, rhs: u32) -> Rational {
        Rational { numer: ops::Pow::pow(self.numer, rhs), denom: ops::Pow::pow(self.denom, rhs) }
    }
}
impl ops::Pow<i32> for &Rational {
    type Output = Rational;
    fn pow(self, rhs: i32) -> Rational {
        ops::Pow::pow(self.clone(), rhs)
    }
}

// ---------------------------------------------------------------------------
// Float (arbitrary-precision binary float backed by dashu::float::FBig)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
enum FloatRepr {
    Finite(BinFloat),
    PosInf,
    NegInf,
    Nan,
}

#[derive(Debug, Clone)]
pub struct Float {
    repr: FloatRepr,
    prec: u32,
}

/// Intermediate parsed float literal (mirrors `rug::float::ParseFloat`).
#[derive(Debug, Clone)]
pub struct ParsedFloat {
    raw: String,
}

/// Intermediate uniform random token (mirrors `Float::random_cont`).
pub struct RandomCont<'a, 'b> {
    rng: &'a mut rand::RandState<'b>,
}

/// Intermediate normal random token (mirrors `Float::random_normal`).
pub struct RandomNormal<'a, 'b> {
    rng: &'a mut rand::RandState<'b>,
}

const EULER_GAMMA_DEC: &str = "0.5772156649015328606065120900824024310421593359399235988057672348848677267776646709369470632917467495146314472498070824809605040144865428362241739976449235362535003337429373377376739427925952582470949160087352039481656708532331517766115286211995015079847937450857057400299213547861466940296043254215190587755352673313992540129674205137541395491116851028079842348775872050384310939973613725530608893312676001724795378367592713515772261027349291394079843010341777177808815495706610750101619166334015227893586796549725203621287922655595366962817638879272680132431010476505963703947394957638906572967929601009015125195950922243501409349871228247949747195646976318506676129063811051824197444867836380861749455169892792301877391072945781554316005002182844096053772434203285478367015177394398700302370339518328690001558193988042707411542227819716523011073565833967348717650491941812300040654693142999297779569335";

const CATALAN_DEC: &str = "0.9159655941772190150546035149323841107741493742816721342664981196217630197762547694793565129261151062485744226191961995790358988033258590594315947374811584069953320287733194605190387274781640878659090247064841521630002287276409423882599577415088163974702524820115607076448838078733704899008647751132259971343407485407553230768565335768095835260219382323950801255217924695843912858867961968333769853272971329048436996003497468541559013834315226758038714855608253430185081905704224014326937803883467827166709627285053966089564751141740821244260587518674325060215364133610885738025496574351162205948272821576007978458752319291779925937110363010602460328430431731542382972364781448394170147683276131036518757050929357219112546590497049257828397240969354186259824912349593261306753610668400357823285346631676050603549730804462506361202863274410687368089265252489957363450753726921401760977196846478556099557532528551329717843696827029606319546704291367782940013880054759384245354336658644106311969262272621";

#[inline]
fn fctx(prec: u32) -> FContext<HalfEven> {
    FContext::<HalfEven>::new((prec as usize).max(2))
}

#[inline]
fn repr_is_zero(fb: &BinFloat) -> bool {
    fb.repr().significand().is_zero() && !fb.repr().is_infinite()
}

#[inline]
fn wrap_bin(fb: BinFloat, prec: u32) -> Float {
    if fb.repr().is_infinite() {
        if fb.sign() == Sign::Negative {
            Float { repr: FloatRepr::NegInf, prec }
        } else {
            Float { repr: FloatRepr::PosInf, prec }
        }
    } else {
        Float { repr: FloatRepr::Finite(fb), prec }
    }
}

#[inline]
fn wrap_res(res: FpResult<BinFloat>, prec: u32) -> Float {
    match res {
        Ok(rounded) => wrap_bin(rounded.value(), prec),
        Err(FpError::Overflow(sign)) => match sign {
            Sign::Positive => Float { repr: FloatRepr::PosInf, prec },
            Sign::Negative => Float { repr: FloatRepr::NegInf, prec },
        },
        Err(FpError::Underflow(_)) => Float::new(prec),
        Err(_) => Float { repr: FloatRepr::Nan, prec },
    }
}

fn fbig_from_str_prec(s: &str, prec: u32) -> Option<Float> {
    let trimmed = s.trim();
    if trimmed.eq_ignore_ascii_case("nan") {
        return Some(Float { repr: FloatRepr::Nan, prec });
    }
    if trimmed.eq_ignore_ascii_case("inf") || trimmed.eq_ignore_ascii_case("+inf") || trimmed.eq_ignore_ascii_case("infinity") {
        return Some(Float { repr: FloatRepr::PosInf, prec });
    }
    if trimmed.eq_ignore_ascii_case("-inf") || trimmed.eq_ignore_ascii_case("-infinity") {
        return Some(Float { repr: FloatRepr::NegInf, prec });
    }
    let db = DBig::from_str(trimmed).ok()?;
    let fb: BinFloat = db
        .with_base_and_precision::<2>((prec as usize).max(2))
        .value()
        .with_rounding::<HalfEven>();
    Some(wrap_bin(fb, prec))
}

pub trait IntoFloat {
    fn into_float(self, prec: u32) -> Float;
}

impl IntoFloat for Float {
    fn into_float(self, prec: u32) -> Float {
        match self.repr {
            FloatRepr::Finite(fb) => {
                if self.prec == prec {
                    Float { repr: FloatRepr::Finite(fb), prec }
                } else {
                    wrap_bin(fb.with_precision((prec as usize).max(2)).value(), prec)
                }
            }
            r => Float { repr: r, prec },
        }
    }
}

impl IntoFloat for &Float {
    fn into_float(self, prec: u32) -> Float {
        self.clone().into_float(prec)
    }
}

impl IntoFloat for Integer {
    fn into_float(self, prec: u32) -> Float {
        wrap_bin(fctx(prec).convert_int::<2>(self.0).value(), prec)
    }
}

impl IntoFloat for &Integer {
    fn into_float(self, prec: u32) -> Float {
        wrap_bin(fctx(prec).convert_int::<2>(self.0.clone()).value(), prec)
    }
}

impl IntoFloat for Rational {
    fn into_float(self, prec: u32) -> Float {
        (&self).into_float(prec)
    }
}

impl IntoFloat for &Rational {
    fn into_float(self, prec: u32) -> Float {
        if self.is_zero() {
            return Float::new(prec);
        }
        let ctx = fctx(prec);
        let n = FBig::<HalfEven, 2>::from_parts(self.numer.0.clone(), 0);
        let d = FBig::<HalfEven, 2>::from_parts(self.denom.0.clone(), 0);
        wrap_res(ctx.div(n.repr(), d.repr()), prec)
    }
}

macro_rules! impl_into_float_int {
    ($($t:ty),*) => {
        $(
            impl IntoFloat for $t {
                fn into_float(self, prec: u32) -> Float {
                    wrap_bin(fctx(prec).convert_int::<2>(IBig::from(self)).value(), prec)
                }
            }
        )*
    };
}

impl_into_float_int!(i8, i16, i32, i64, i128, isize, u8, u16, u32, u64, u128, usize);

impl IntoFloat for f64 {
    fn into_float(self, prec: u32) -> Float {
        if self.is_nan() {
            return Float { repr: FloatRepr::Nan, prec };
        }
        if self.is_infinite() {
            return Float {
                repr: if self.is_sign_negative() { FloatRepr::NegInf } else { FloatRepr::PosInf },
                prec,
            };
        }
        if let Ok(fb) = BinFloat::try_from(self) {
            wrap_bin(fb.with_precision((prec as usize).max(2)).value(), prec)
        } else {
            Float { repr: FloatRepr::Nan, prec }
        }
    }
}

impl IntoFloat for f32 {
    fn into_float(self, prec: u32) -> Float {
        f64::from(self).into_float(prec)
    }
}

static PI_256: std::sync::OnceLock<Float> = std::sync::OnceLock::new();
static E_256: std::sync::OnceLock<Float> = std::sync::OnceLock::new();

/// Cached 256-bit Euler's number `e` (fast path for any `prec <= 256`, computes at `prec` otherwise).
pub fn const_e(prec: u32) -> Float {
    if prec <= 256 {
        let e256 = E_256.get_or_init(|| Float::with_val(256, 1).exp());
        if prec == 256 {
            return e256.clone();
        }
        return Float::with_val(prec, e256);
    }
    Float::with_val(prec, 1).exp()
}

impl IntoFloat for float::Constant {
    fn into_float(self, prec: u32) -> Float {
        match self {
            float::Constant::Pi => {
                if prec <= 256 {
                    let pi256 = PI_256.get_or_init(|| wrap_bin(BinFloat::pi(256), 256));
                    if prec == 256 {
                        return pi256.clone();
                    }
                    return Float::with_val(prec, pi256);
                }
                wrap_bin(BinFloat::pi((prec as usize).max(2)), prec)
            }
            float::Constant::Log2 => {
                let two = Float::with_val(prec.saturating_add(16), 2);
                Float::with_val(prec, two.ln())
            }
            float::Constant::Euler => fbig_from_str_prec(EULER_GAMMA_DEC, prec)
                .unwrap_or_else(|| Float::with_val(prec, 0.577_215_664_901_532_9_f64)),
            float::Constant::Catalan => fbig_from_str_prec(CATALAN_DEC, prec)
                .unwrap_or_else(|| Float::with_val(prec, 0.915_965_594_177_219_f64)),
        }
    }
}

impl IntoFloat for float::Special {
    fn into_float(self, prec: u32) -> Float {
        match self {
            float::Special::Zero => Float::new(prec),
            float::Special::NegZero => Float::with_val(prec, -0.0_f64),
            float::Special::Infinity => Float { repr: FloatRepr::PosInf, prec },
            float::Special::NegInfinity => Float { repr: FloatRepr::NegInf, prec },
            float::Special::Nan => Float { repr: FloatRepr::Nan, prec },
        }
    }
}

impl IntoFloat for ParsedFloat {
    fn into_float(self, prec: u32) -> Float {
        fbig_from_str_prec(&self.raw, prec).unwrap_or(Float { repr: FloatRepr::Nan, prec })
    }
}

impl IntoFloat for RandomCont<'_, '_> {
    fn into_float(self, prec: u32) -> Float {
        let bits = (prec as usize).max(53);
        let words = bits.div_ceil(64);
        let mut mant = UBig::ZERO;
        for i in 0..words {
            mant |= UBig::from(self.rng.next_u64()) << (i * 64);
        }
        let extra = words * 64 - bits;
        if extra > 0 {
            mant >>= extra;
        }
        let fb = BinFloat::from_parts(IBig::from(mant), -(bits as isize));
        wrap_bin(fb.with_precision((prec as usize).max(2)).value(), prec)
    }
}

impl IntoFloat for RandomNormal<'_, '_> {
    fn into_float(self, prec: u32) -> Float {
        let wp = prec.saturating_add(16);
        let mut u1 = self.rng.next_f64_unit();
        if u1 <= 1e-300 {
            u1 = 1e-300;
        }
        let u2 = self.rng.next_f64_unit();
        let z = (-2.0 * u1.ln()).sqrt() * (2.0 * std::f64::consts::PI * u2).cos();
        let _ = wp;
        Float::with_val(prec, z)
    }
}

impl Float {
    pub fn new(prec: u32) -> Self {
        let fb = BinFloat::from_parts(IBig::ZERO, 0)
            .with_precision((prec as usize).max(2))
            .value();
        Self { repr: FloatRepr::Finite(fb), prec }
    }

    pub fn with_val<T: IntoFloat>(prec: u32, val: T) -> Self {
        val.into_float(prec)
    }

    pub fn parse(s: &str) -> Result<ParsedFloat, String> {
        let trimmed = s.trim();
        if trimmed.eq_ignore_ascii_case("nan")
            || trimmed.eq_ignore_ascii_case("inf")
            || trimmed.eq_ignore_ascii_case("+inf")
            || trimmed.eq_ignore_ascii_case("-inf")
        {
            return Ok(ParsedFloat { raw: trimmed.to_string() });
        }
        DBig::from_str(trimmed).map_err(|e| format!("{e}"))?;
        Ok(ParsedFloat { raw: trimmed.to_string() })
    }

    pub fn random_cont<'a, 'b>(rng: &'a mut rand::RandState<'b>) -> RandomCont<'a, 'b> {
        RandomCont { rng }
    }

    pub fn random_normal<'a, 'b>(rng: &'a mut rand::RandState<'b>) -> RandomNormal<'a, 'b> {
        RandomNormal { rng }
    }

    pub fn prec(&self) -> u32 {
        self.prec
    }

    pub fn is_nan(&self) -> bool {
        matches!(self.repr, FloatRepr::Nan)
    }

    pub fn is_infinite(&self) -> bool {
        matches!(self.repr, FloatRepr::PosInf | FloatRepr::NegInf)
    }

    pub fn is_finite(&self) -> bool {
        matches!(self.repr, FloatRepr::Finite(_))
    }

    pub fn is_zero(&self) -> bool {
        matches!(&self.repr, FloatRepr::Finite(fb) if repr_is_zero(fb))
    }

    pub fn is_sign_negative(&self) -> bool {
        match &self.repr {
            FloatRepr::NegInf => true,
            FloatRepr::Finite(fb) => fb.sign() == Sign::Negative,
            _ => false,
        }
    }

    pub fn is_sign_positive(&self) -> bool {
        !self.is_sign_negative() && !self.is_nan()
    }

    pub fn is_integer(&self) -> bool {
        match &self.repr {
            FloatRepr::Finite(fb) => repr_is_zero(fb) || fb.repr().exponent() >= 0,
            _ => false,
        }
    }

    pub fn to_f64(&self) -> f64 {
        match &self.repr {
            FloatRepr::Nan => f64::NAN,
            FloatRepr::PosInf => f64::INFINITY,
            FloatRepr::NegInf => f64::NEG_INFINITY,
            FloatRepr::Finite(fb) => fb.to_f64().value(),
        }
    }

    pub fn to_f32(&self) -> f32 {
        match &self.repr {
            FloatRepr::Nan => f32::NAN,
            FloatRepr::PosInf => f32::INFINITY,
            FloatRepr::NegInf => f32::NEG_INFINITY,
            FloatRepr::Finite(fb) => fb.to_f32().value(),
        }
    }

    pub fn to_integer(&self) -> Option<Integer> {
        match &self.repr {
            FloatRepr::Finite(fb) => Some(Integer(fb.to_int().value())),
            _ => None,
        }
    }

    pub fn to_rational(&self) -> Option<Rational> {
        match &self.repr {
            FloatRepr::Finite(fb) => {
                if repr_is_zero(fb) {
                    return Some(Rational::new());
                }
                let sig = fb.repr().significand().clone();
                let exp = fb.repr().exponent();
                if exp >= 0 {
                    Some(Rational::from(Integer(sig << (exp as usize))))
                } else {
                    let den = Integer(IBig::ONE << ((-exp) as usize));
                    Some(Rational::from((Integer(sig), den)))
                }
            }
            _ => None,
        }
    }

    pub fn to_string_radix(&self, radix: i32, num_digits: Option<usize>) -> String {
        match &self.repr {
            FloatRepr::Nan => "NaN".to_string(),
            FloatRepr::PosInf => "inf".to_string(),
            FloatRepr::NegInf => "-inf".to_string(),
            FloatRepr::Finite(fb) => {
                if repr_is_zero(fb) {
                    return "0".to_string();
                }
                let (neg, digits, exp_opt) = self.to_sign_string_exp(radix, num_digits);
                let Some(exp) = exp_opt else {
                    return "0".to_string();
                };
                let trimmed = digits.trim_end_matches('0');
                let d = if trimmed.is_empty() { "0" } else { trimmed };
                let sign = if neg { "-" } else { "" };
                let sci = exp - 1;
                if d.len() == 1 {
                    format!("{sign}{d}e{sci}")
                } else {
                    format!("{sign}{}.{}e{sci}", &d[..1], &d[1..])
                }
            }
        }
    }

    /// Format as `(is_neg, significant_digits_in_radix, Some(exp))` matching MPFR `to_sign_string_exp`:
    /// value = `(-1)^neg * 0.<digits> * radix^exp`.
    pub fn to_sign_string_exp(&self, radix: i32, num_digits: Option<usize>) -> (bool, String, Option<i32>) {
        match &self.repr {
            FloatRepr::Nan => (false, "NaN".to_string(), None),
            FloatRepr::PosInf => (false, "inf".to_string(), None),
            FloatRepr::NegInf => (true, "inf".to_string(), None),
            FloatRepr::Finite(fb) => {
                if repr_is_zero(fb) {
                    return (fb.sign() == Sign::Negative, "0".to_string(), None);
                }
                let neg = fb.sign() == Sign::Negative;
                let req = num_digits
                    .unwrap_or_else(|| (f64::from(self.prec) * std::f64::consts::LOG10_2).ceil() as usize + 2)
                    .max(1);
                if radix == 10 {
                    if let Some((digits, exp10)) = try_format_dec_f64_fast(fb, req) {
                        return (neg, digits, Some(exp10));
                    }
                    return format_dec_dashu(fb, neg, req);
                }
                let s = format!("{:.*}e", req.saturating_sub(1), self.to_f64().abs());
                let (m, e) = s.split_once('e').unwrap_or((&s, "0"));
                let digits: String = m.chars().filter(|c| *c != '.').collect();
                let exp = e.parse::<i32>().unwrap_or(0) + 1;
                (neg, digits, Some(exp))
            }
        }
    }

    /// Reference base-10 conversion directly through `dashu::FBig::<HalfEven, 10>` (for parity testing).
    #[doc(hidden)]
    pub fn to_sign_string_exp_dashu(&self, num_digits: Option<usize>) -> (bool, String, Option<i32>) {
        match &self.repr {
            FloatRepr::Nan => (false, "NaN".to_string(), None),
            FloatRepr::PosInf => (false, "inf".to_string(), None),
            FloatRepr::NegInf => (true, "inf".to_string(), None),
            FloatRepr::Finite(fb) => {
                if repr_is_zero(fb) {
                    return (fb.sign() == Sign::Negative, "0".to_string(), None);
                }
                let neg = fb.sign() == Sign::Negative;
                let req = num_digits
                    .unwrap_or_else(|| (f64::from(self.prec) * std::f64::consts::LOG10_2).ceil() as usize + 2)
                    .max(1);
                format_dec_dashu(fb, neg, req)
            }
        }
    }

    pub fn abs(self) -> Self {
        match self.repr {
            FloatRepr::NegInf => Float { repr: FloatRepr::PosInf, prec: self.prec },
            FloatRepr::Finite(fb) => Float { repr: FloatRepr::Finite(fb.abs()), prec: self.prec },
            r => Float { repr: r, prec: self.prec },
        }
    }

    pub fn recip(self) -> Self {
        Float::with_val(self.prec, 1) / self
    }

    pub fn square(self) -> Self {
        let p = self.prec;
        Float::with_val(p, &self * &self)
    }

    pub fn sqrt(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan | FloatRepr::NegInf => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::Finite(fb) => {
                if repr_is_zero(&fb) {
                    return Float::new(p);
                }
                if fb.sign() == Sign::Negative {
                    return Float { repr: FloatRepr::Nan, prec: p };
                }
                wrap_res(fctx(p).sqrt(fb.repr()), p)
            }
        }
    }

    pub fn cbrt(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::NegInf => Float { repr: FloatRepr::NegInf, prec: p },
            FloatRepr::Finite(fb) => wrap_res(fctx(p).cbrt(fb.repr()), p),
        }
    }

    pub fn hypot(self, other: &Self) -> Self {
        let p = self.prec.max(other.prec);
        match (&self.repr, &other.repr) {
            (FloatRepr::PosInf | FloatRepr::NegInf, _) | (_, FloatRepr::PosInf | FloatRepr::NegInf) => {
                Float { repr: FloatRepr::PosInf, prec: p }
            }
            (FloatRepr::Nan, _) | (_, FloatRepr::Nan) => Float { repr: FloatRepr::Nan, prec: p },
            (FloatRepr::Finite(a), FloatRepr::Finite(b)) => wrap_res(fctx(p).hypot(a.repr(), b.repr()), p),
        }
    }

    pub fn exp(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::NegInf => Float::new(p),
            FloatRepr::Finite(fb) => wrap_res(fctx(p).exp(fb.repr(), None), p),
        }
    }

    pub fn exp2(self) -> Self {
        let p = self.prec;
        let base = Float::with_val(p, 2);
        ops::Pow::pow(base, self)
    }

    pub fn exp10(self) -> Self {
        let p = self.prec;
        let base = Float::with_val(p, 10);
        ops::Pow::pow(base, self)
    }

    pub fn exp_m1(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::NegInf => Float::with_val(p, -1),
            FloatRepr::Finite(fb) => wrap_res(fctx(p).exp_m1(fb.repr(), None), p),
        }
    }

    pub fn ln(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan | FloatRepr::NegInf => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::Finite(fb) => {
                if repr_is_zero(&fb) {
                    return Float { repr: FloatRepr::NegInf, prec: p };
                }
                if fb.sign() == Sign::Negative {
                    return Float { repr: FloatRepr::Nan, prec: p };
                }
                wrap_res(fctx(p).ln(fb.repr(), None), p)
            }
        }
    }

    pub fn ln_1p(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan | FloatRepr::NegInf => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::Finite(fb) => wrap_res(fctx(p).ln_1p(fb.repr(), None), p),
        }
    }

    pub fn log2(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan | FloatRepr::NegInf => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::Finite(fb) => {
                if repr_is_zero(&fb) {
                    return Float { repr: FloatRepr::NegInf, prec: p };
                }
                if fb.sign() == Sign::Negative {
                    return Float { repr: FloatRepr::Nan, prec: p };
                }
                wrap_res(fctx(p).log2(fb.repr(), None), p)
            }
        }
    }

    pub fn log10(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan | FloatRepr::NegInf => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::Finite(fb) => {
                if repr_is_zero(&fb) {
                    return Float { repr: FloatRepr::NegInf, prec: p };
                }
                if fb.sign() == Sign::Negative {
                    return Float { repr: FloatRepr::Nan, prec: p };
                }
                wrap_res(fctx(p).log10(fb.repr(), None), p)
            }
        }
    }

    pub fn sin(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).sin(fb.repr(), None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn cos(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).cos(fb.repr(), None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn tan(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).tan(fb.repr(), None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn sin_u(self, u: u32) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).sin_unit(fb.repr(), u as usize, None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn cos_u(self, u: u32) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).cos_unit(fb.repr(), u as usize, None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn tan_u(self, u: u32) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).tan_unit(fb.repr(), u as usize, None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn asin_u(self, u: u32) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).asin_unit(fb.repr(), u as usize, None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn acos_u(self, u: u32) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).acos_unit(fb.repr(), u as usize, None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn atan_u(self, u: u32) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).atan_unit(fb.repr(), u as usize, None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn atan2_u(self, x: &Self, u: u32) -> Self {
        let p = self.prec.max(x.prec);
        match (&self.repr, &x.repr) {
            (FloatRepr::Finite(yf), FloatRepr::Finite(xf)) => {
                if repr_is_zero(yf) && repr_is_zero(xf) {
                    return Float::new(p);
                }
                wrap_res(fctx(p).atan2_unit(yf.repr(), xf.repr(), u as usize, None), p)
            }
            _ => Float::with_val(p, self.to_f64().atan2(x.to_f64()) * f64::from(u) / (2.0 * std::f64::consts::PI)),
        }
    }

    pub fn sin_cos(self, _cos_out: Self) -> (Self, Self) {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => {
                let (s, c) = fctx(p).sin_cos(fb.repr(), None);
                (wrap_res(s, p), wrap_res(c, p))
            }
            _ => (Float { repr: FloatRepr::Nan, prec: p }, Float { repr: FloatRepr::Nan, prec: p }),
        }
    }

    pub fn asin(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).asin(fb.repr(), None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn acos(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).acos(fb.repr(), None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn atan(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float::with_val(p, float::Constant::Pi) / 2,
            FloatRepr::NegInf => -Float::with_val(p, float::Constant::Pi) / 2,
            FloatRepr::Finite(fb) => wrap_res(fctx(p).atan(fb.repr(), None), p),
        }
    }

    pub fn atan2(self, x: &Self) -> Self {
        let p = self.prec.max(x.prec);
        match (&self.repr, &x.repr) {
            (FloatRepr::Finite(yf), FloatRepr::Finite(xf)) => {
                if repr_is_zero(yf) && repr_is_zero(xf) {
                    return Float::new(p);
                }
                wrap_res(fctx(p).atan2(yf.repr(), xf.repr(), None), p)
            }
            _ => Float::with_val(p, self.to_f64().atan2(x.to_f64())),
        }
    }

    pub fn sinh(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::NegInf => Float { repr: FloatRepr::NegInf, prec: p },
            FloatRepr::Finite(fb) => wrap_res(fctx(p).sinh(fb.repr(), None), p),
        }
    }

    pub fn cosh(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf | FloatRepr::NegInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::Finite(fb) => wrap_res(fctx(p).cosh(fb.repr(), None), p),
        }
    }

    pub fn tanh(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float::with_val(p, 1),
            FloatRepr::NegInf => Float::with_val(p, -1),
            FloatRepr::Finite(fb) => wrap_res(fctx(p).tanh(fb.repr(), None), p),
        }
    }

    pub fn sech(self) -> Self {
        let p = self.prec;
        Float::with_val(p, 1) / self.cosh()
    }

    pub fn csch(self) -> Self {
        let p = self.prec;
        Float::with_val(p, 1) / self.sinh()
    }

    pub fn coth(self) -> Self {
        let s = self.clone().sinh();
        let c = self.cosh();
        c / s
    }

    pub fn agm(self, other: &Self) -> Self {
        let p = self.prec.max(other.prec);
        if !self.is_finite() || !other.is_finite() || self < 0 || *other < 0 {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        if self.is_zero() || other.is_zero() {
            return Float::new(p);
        }
        let wp = p.saturating_add(32);
        let mut a = Float::with_val(wp, &self);
        let mut g = Float::with_val(wp, other);
        let eps = Float::with_val(wp, 1) >> (wp as i32 - 16);
        for _ in 0..128 {
            let next_a = (&a + &g) / 2i32;
            let next_g = (&a * &g).sqrt();
            let diff = (&next_a - &next_g).abs();
            a = next_a;
            g = next_g;
            if diff <= &a * &eps {
                break;
            }
        }
        Float::with_val(p, a)
    }

    pub fn asinh(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::NegInf => Float { repr: FloatRepr::NegInf, prec: p },
            FloatRepr::Finite(fb) => wrap_res(fctx(p).asinh(fb.repr(), None), p),
        }
    }

    pub fn acosh(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan | FloatRepr::NegInf => Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => Float { repr: FloatRepr::PosInf, prec: p },
            FloatRepr::Finite(fb) => wrap_res(fctx(p).acosh(fb.repr(), None), p),
        }
    }

    pub fn atanh(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).atanh(fb.repr(), None), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn floor(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_bin(fb.floor(), p),
            r => Float { repr: r, prec: p },
        }
    }

    pub fn ceil(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_bin(fb.ceil(), p),
            r => Float { repr: r, prec: p },
        }
    }

    pub fn trunc(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_bin(fb.trunc(), p),
            r => Float { repr: r, prec: p },
        }
    }

    pub fn round(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_bin(fb.round(), p),
            r => Float { repr: r, prec: p },
        }
    }

    pub fn round_even(self) -> Self {
        self.round()
    }

    pub fn fract(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_bin(fb.fract(), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }

    pub fn signum(self) -> Self {
        let p = self.prec;
        if self.is_nan() {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        if self.is_sign_negative() {
            Float::with_val(p, -1)
        } else {
            Float::with_val(p, 1)
        }
    }

    pub fn clamp(self, min: &Self, max: &Self) -> Self {
        if self < *min {
            min.clone()
        } else if self > *max {
            max.clone()
        } else {
            self
        }
    }

    pub fn min(self, other: &Self) -> Self {
        if self.is_nan() {
            other.clone()
        } else if other.is_nan() || self <= *other {
            self
        } else {
            other.clone()
        }
    }

    pub fn max(self, other: &Self) -> Self {
        if self.is_nan() {
            other.clone()
        } else if other.is_nan() || self >= *other {
            self
        } else {
            other.clone()
        }
    }

    pub fn to_f64_exp(&self) -> (f64, i32) {
        match &self.repr {
            FloatRepr::Finite(fb) => {
                if repr_is_zero(fb) {
                    return (0.0, 0);
                }
                let e = fb.repr().log2_est().floor() as i32;
                let scaled = self.clone() >> e;
                (scaled.to_f64(), e)
            }
            _ => (self.to_f64(), 0),
        }
    }

    // -----------------------------------------------------------------------
    // Pure-Rust High-Precision Special Functions (zero C dependencies)
    // -----------------------------------------------------------------------

    /// Real Gamma function `Γ(x)` via Spouge's approximation + reflection formula.
    pub fn gamma(self) -> Self {
        let p = self.prec;
        if !self.is_finite() {
            return if matches!(self.repr, FloatRepr::PosInf) {
                Float { repr: FloatRepr::PosInf, prec: p }
            } else {
                Float { repr: FloatRepr::Nan, prec: p }
            };
        }
        let (lg, sign) = self.ln_abs_gamma();
        let val = lg.exp();
        if sign == Ordering::Less {
            -val
        } else {
            val
        }
    }

    /// `(ln |Γ(x)|, sign(Γ(x)))` via Spouge's arbitrary-precision formula + Euler reflection.
    pub fn ln_abs_gamma(self) -> (Self, Ordering) {
        let p = self.prec;
        if !self.is_finite() {
            return (Float { repr: FloatRepr::Nan, prec: p }, Ordering::Equal);
        }
        let wp = p.saturating_add(48);
        let x = Float::with_val(wp, &self);
        if x.is_integer() && x <= 0 {
            return (Float { repr: FloatRepr::PosInf, prec: p }, Ordering::Greater);
        }
        if x < Float::with_val(wp, 0.5_f64) {
            // Reflection: Γ(x) = π / (sin(πx) * Γ(1 - x))
            let pi = Float::with_val(wp, float::Constant::Pi);
            let one_m_x = Float::with_val(wp, 1) - &x;
            let (lg1, _) = spouge_ln_gamma(&one_m_x, wp);
            let sin_px = (pi.clone() * &x).sin();
            let sign = if sin_px < 0 { Ordering::Less } else { Ordering::Greater };
            let res = pi.ln() - sin_px.abs().ln() - lg1;
            return (Float::with_val(p, res), sign);
        }
        let (lg, sign) = spouge_ln_gamma(&x, wp);
        (Float::with_val(p, lg), sign)
    }

    /// Digamma `ψ(x) = Γ'(x)/Γ(x)` via recurrence + asymptotic Bernoulli expansion.
    pub fn digamma(self) -> Self {
        const B_NUM: [i128; 12] = [1, -1, 1, -1, 5, -691, 7, -3617, 43_867, -174_611, 854_513, -236_364_091];
        const B_DEN: [i128; 12] = [12, 120, 252, 240, 132, 32_760, 12, 8_160, 14_364, 6_600, 1_380, 273_000];
        let p = self.prec;
        if !self.is_finite() {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        let wp = p.saturating_add(32);
        let mut x = Float::with_val(wp, &self);
        let mut acc = Float::new(wp);
        if x <= 0 {
            if x.is_integer() {
                return Float { repr: FloatRepr::Nan, prec: p };
            }
            // Reflection: ψ(x) = ψ(1 - x) - π cot(π x)
            let pi = Float::with_val(wp, float::Constant::Pi);
            let px = &pi * &x;
            let cot = px.clone().cos() / px.sin();
            let refl = (Float::with_val(wp, 1) - x).digamma() - pi * cot;
            return Float::with_val(p, refl);
        }
        let min_x = (f64::from(wp) * 0.25).clamp(12.0, 80.0);
        let threshold = Float::with_val(wp, min_x);
        while x < threshold {
            acc -= Float::with_val(wp, 1) / &x;
            x += 1;
        }
        let inv_x = Float::with_val(wp, 1) / &x;
        let inv_x2 = &inv_x * &inv_x;
        let mut sum: Float = x.ln() - (&inv_x / 2i32);
        let mut pow_inv = inv_x2.clone();
        for (&bn, &bd) in B_NUM.iter().zip(B_DEN.iter()) {
            let coeff = Float::with_val(wp, Rational::from((bn, bd)));
            let term = coeff * &pow_inv;
            sum -= &term;
            pow_inv *= &inv_x2;
        }
        Float::with_val(p, acc + sum)
    }

    /// Riemann zeta `ζ(s)` via Borwein's alternating eta acceleration + functional equation.
    pub fn zeta(self) -> Self {
        let p = self.prec;
        if !self.is_finite() {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        let wp = p.saturating_add(48);
        let s = Float::with_val(wp, &self);
        if s == 1 {
            return Float { repr: FloatRepr::PosInf, prec: p };
        }
        if s.is_zero() {
            return Float::with_val(p, -0.5_f64);
        }
        if s < Float::with_val(wp, 0.5_f64) {
            // Functional equation: ζ(s) = 2^s π^{s-1} sin(πs/2) Γ(1-s) ζ(1-s)
            let pi = Float::with_val(wp, float::Constant::Pi);
            let one_m_s = Float::with_val(wp, 1) - &s;
            let z1 = borwein_zeta(&one_m_s, wp);
            let two_s = ops::Pow::pow(Float::with_val(wp, 2), &s);
            let pi_sm1 = ops::Pow::pow(pi.clone(), Float::with_val(wp, &s - 1i32));
            let sin_part = (pi * &s / 2i32).sin();
            let gam = one_m_s.gamma();
            return Float::with_val(p, two_s * pi_sm1 * sin_part * gam * z1);
        }
        Float::with_val(p, borwein_zeta(&s, wp))
    }

    /// Error function `erf(x)` via Maclaurin series (|x| <= 4) and continued fraction for `erfc`.
    pub fn erf(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => return Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => return Float::with_val(p, 1),
            FloatRepr::NegInf => return Float::with_val(p, -1),
            FloatRepr::Finite(_) => {}
        }
        let wp = p.saturating_add(32);
        let x = Float::with_val(wp, &self);
        if x.is_zero() {
            return Float::new(p);
        }
        let neg = x < 0;
        let ax = x.abs();
        let val = if ax <= Float::with_val(wp, 4) {
            erf_series(&ax, wp)
        } else {
            Float::with_val(wp, 1) - erfc_cf(&ax, wp)
        };
        let out = if neg { -val } else { val };
        Float::with_val(p, out)
    }

    /// Complementary error function `erfc(x) = 1 - erf(x)`.
    pub fn erfc(self) -> Self {
        let p = self.prec;
        match self.repr {
            FloatRepr::Nan => return Float { repr: FloatRepr::Nan, prec: p },
            FloatRepr::PosInf => return Float::new(p),
            FloatRepr::NegInf => return Float::with_val(p, 2),
            FloatRepr::Finite(_) => {}
        }
        let wp = p.saturating_add(32);
        let x = Float::with_val(wp, &self);
        if x < 0 {
            let pos = (-x).erfc();
            return Float::with_val(p, Float::with_val(wp, 2) - pos);
        }
        let val = if x <= Float::with_val(wp, 4) {
            Float::with_val(wp, 1) - erf_series(&x, wp)
        } else {
            erfc_cf(&x, wp)
        };
        Float::with_val(p, val)
    }

    /// Upper incomplete gamma `Γ(a, x)` via series (x < a + 1) and Lentz continued fraction (x >= a + 1).
    pub fn gamma_inc(self, x: &Self) -> Self {
        let p = self.prec.max(x.prec);
        let wp = p.saturating_add(48);
        let a = Float::with_val(wp, &self);
        let xv = Float::with_val(wp, x);
        if xv.is_zero() {
            return Float::with_val(p, a.gamma());
        }
        let eps = Float::with_val(wp, 1) >> (wp as i32 - 20);
        if xv < &a + 1 {
            // Lower incomplete gamma series: γ(a,x) = x^a e^{-x} Σ x^k / (a(a+1)...(a+k))
            let mut ap = a.clone();
            let mut term = Float::with_val(wp, 1) / &a;
            let mut sum = term.clone();
            for _ in 0..4000 {
                ap += 1;
                term = term * &xv / &ap;
                sum += &term;
                if term.clone().abs() < sum.clone().abs() * &eps {
                    break;
                }
            }
            let pref = (a.clone() * xv.clone().ln() - &xv).exp();
            let lower = pref * sum;
            Float::with_val(p, a.gamma() - lower)
        } else {
            // Upper incomplete gamma continued fraction (Lentz)
            let tiny = Float::with_val(wp, 1) >> (wp as i32 - 16);
            let mut b = &xv + 1 - &a;
            let mut c = Float::with_val(wp, 1) / &tiny;
            let mut d = Float::with_val(wp, 1) / &b;
            let mut h = d.clone();
            for i in 1..=4000i64 {
                let an = Float::with_val(wp, -i) * (Float::with_val(wp, i) - &a);
                b += 2;
                d = &an * &d + &b;
                if d.clone().abs() < tiny {
                    d.clone_from(&tiny);
                }
                c = &b + &an / &c;
                if c.clone().abs() < tiny {
                    c.clone_from(&tiny);
                }
                d = Float::with_val(wp, 1) / d;
                let del = &d * &c;
                h *= &del;
                if (&del - 1i32).abs() < eps {
                    break;
                }
            }
            let pref = (a * xv.clone().ln() - &xv).exp();
            Float::with_val(p, pref * h)
        }
    }

    /// Bessel J_n(x) via power series (|x| <= 25) and Hankel asymptotic expansion for large |x|.
    pub fn jn(self, n: i32) -> Self {
        let p = self.prec;
        if !self.is_finite() {
            return Float::new(p);
        }
        if n < 0 {
            let v = self.jn(-n);
            return if (-n) % 2 == 1 { -v } else { v };
        }
        let wp = p.saturating_add(48);
        let x = Float::with_val(wp, &self);
        if x.clone().abs() <= Float::with_val(wp, 25) {
            Float::with_val(p, bessel_j_series(&x, n as u32, wp))
        } else {
            // Hankel asymptotic expansion for large |x|
            let neg = x < 0;
            let ax = x.abs();
            let val = bessel_j_asymp(&ax, n as u32, wp);
            let out = if neg && (n % 2 == 1) { -val } else { val };
            Float::with_val(p, out)
        }
    }

    pub fn j0(self) -> Self {
        self.jn(0)
    }

    pub fn j1(self) -> Self {
        self.jn(1)
    }

    /// Bessel Y_0(x) via series / Hankel asymptotic.
    pub fn y0(self) -> Self {
        let p = self.prec;
        if !self.is_finite() || self <= 0 {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        let wp = p.saturating_add(48);
        let x = Float::with_val(wp, &self);
        if x <= Float::with_val(wp, 20) {
            Float::with_val(p, bessel_y0_series(&x, wp))
        } else {
            Float::with_val(p, bessel_y_asymp(&x, 0, wp))
        }
    }

    /// Bessel Y_1(x) via series / Wronskian / Hankel asymptotic.
    pub fn y1(self) -> Self {
        let p = self.prec;
        if !self.is_finite() || self <= 0 {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        let wp = p.saturating_add(48);
        let x = Float::with_val(wp, &self);
        if x <= Float::with_val(wp, 20) {
            Float::with_val(p, bessel_y1_series(&x, wp))
        } else {
            Float::with_val(p, bessel_y_asymp(&x, 1, wp))
        }
    }

    /// Bessel Y_n(x) via upward recurrence from Y_0, Y_1.
    pub fn yn(self, n: i32) -> Self {
        let p = self.prec;
        if !self.is_finite() || self <= 0 {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        if n < 0 {
            let v = self.yn(-n);
            return if (-n) % 2 == 1 { -v } else { v };
        }
        if n == 0 {
            return self.y0();
        }
        if n == 1 {
            return self.y1();
        }
        let wp = p.saturating_add(48);
        let x = Float::with_val(wp, &self);
        let mut ym1 = x.clone().y0();
        let mut y0 = x.clone().y1();
        for k in 1..n {
            let next = (Float::with_val(wp, 2 * k) / &x) * &y0 - &ym1;
            ym1 = y0;
            y0 = next;
        }
        Float::with_val(p, y0)
    }

    /// Airy function Ai(x) via Maclaurin series (|x| <= 8) and asymptotic expansion.
    pub fn ai(self) -> Self {
        let p = self.prec;
        if !self.is_finite() {
            return Float::new(p);
        }
        let wp = p.saturating_add(48);
        let x = Float::with_val(wp, &self);
        if x.clone().abs() <= Float::with_val(wp, 8) {
            // Ai(x) = c1 * f(x) - c2 * g(x)
            // c1 = 1 / (3^{2/3} Γ(2/3)), c2 = 1 / (3^{1/3} Γ(1/3))
            let three = Float::with_val(wp, 3);
            let third = Float::with_val(wp, 1) / &three;
            let two_third = Float::with_val(wp, 2) / &three;
            let c1 = Float::with_val(wp, 1) / (ops::Pow::pow(three.clone(), &two_third) * two_third.gamma());
            let c2 = Float::with_val(wp, 1) / (ops::Pow::pow(three, &third) * third.gamma());
            let x3 = &x * &x * &x;
            let eps = Float::with_val(wp, 1) >> (wp as i32 - 20);
            let mut f_sum = Float::with_val(wp, 1);
            let mut f_term = Float::with_val(wp, 1);
            let mut g_sum = x.clone();
            let mut g_term = x.clone();
            for k in 1..=200i64 {
                f_term = f_term * &x3 / Float::with_val(wp, (3 * k) * (3 * k - 1));
                f_sum += &f_term;
                g_term = g_term * &x3 / Float::with_val(wp, (3 * k + 1) * (3 * k));
                g_sum += &g_term;
                if f_term.clone().abs() < eps && g_term.clone().abs() < eps {
                    break;
                }
            }
            Float::with_val(p, c1 * f_sum - c2 * g_sum)
        } else if x > 0 {
            let pi = Float::with_val(wp, float::Constant::Pi);
            let z = (Float::with_val(wp, 2) / 3i32) * x.clone().sqrt() * &x;
            let pref = (-&z).exp() / (Float::with_val(wp, 2) * pi.sqrt() * ops::Pow::pow(x, Float::with_val(wp, 0.25_f64)));
            Float::with_val(p, pref)
        } else {
            let ax = x.abs();
            let pi = Float::with_val(wp, float::Constant::Pi);
            let z = (Float::with_val(wp, 2) / 3i32) * ax.clone().sqrt() * &ax;
            let pref = Float::with_val(wp, 1) / (pi.clone().sqrt() * ops::Pow::pow(ax, Float::with_val(wp, 0.25_f64)));
            Float::with_val(p, pref * (z + pi / 4i32).sin())
        }
    }

    /// Exponential integral `Ei(x)` via power series + asymptotic expansion.
    pub fn eint(self) -> Self {
        let p = self.prec;
        if !self.is_finite() || self.is_zero() {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        let wp = p.saturating_add(48);
        let x = Float::with_val(wp, &self);
        let eps = Float::with_val(wp, 1) >> (wp as i32 - 20);
        if x.clone().abs() <= Float::with_val(wp, 35) {
            let gamma = Float::with_val(wp, float::Constant::Euler);
            let mut sum = gamma + x.clone().abs().ln();
            let mut term = x.clone();
            sum += &term;
            for k in 2..=600i64 {
                term = term * &x / Float::with_val(wp, k);
                let add = &term / Float::with_val(wp, k);
                sum += &add;
                if add.clone().abs() < sum.clone().abs() * &eps {
                    break;
                }
            }
            Float::with_val(p, sum)
        } else {
            let mut sum = Float::with_val(wp, 1);
            let mut term = Float::with_val(wp, 1);
            for k in 1..=60i64 {
                let next = &term * Float::with_val(wp, k) / &x;
                if next.clone().abs() > term.clone().abs() {
                    break;
                }
                term = next;
                sum += &term;
            }
            Float::with_val(p, x.clone().exp() / x * sum)
        }
    }

    /// Real dilogarithm `Li_2(x)` for `x <= 1` via Landen/Euler functional identities + power series.
    pub fn li2(self) -> Self {
        let p = self.prec;
        if !self.is_finite() {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        let wp = p.saturating_add(48);
        let x = Float::with_val(wp, &self);
        if x > 1 {
            return Float { repr: FloatRepr::Nan, prec: p };
        }
        if x.is_zero() {
            return Float::new(p);
        }
        let pi = Float::with_val(wp, float::Constant::Pi);
        let pi2_6 = &pi * &pi / 6;
        if x == 1 {
            return Float::with_val(p, pi2_6);
        }
        if x < Float::with_val(wp, -1) {
            // Li_2(x) = -Li_2(1/x) - pi^2/6 - 0.5 ln(-x)^2
            let l = (-&x).ln();
            let inv = (Float::with_val(wp, 1) / &x).li2();
            return Float::with_val(p, -inv - pi2_6 - (&l * &l / 2));
        }
        if x > Float::with_val(wp, 0.5_f64) {
            // Li_2(x) = pi^2/6 - ln(x) ln(1-x) - Li_2(1-x)
            let omx = Float::with_val(wp, 1) - &x;
            let rest = li2_series(&omx, wp);
            return Float::with_val(p, pi2_6 - x.ln() * omx.ln() - rest);
        }
        if x < Float::with_val(wp, -0.5_f64) {
            // Li_2(x) = -Li_2(x/(x-1)) - 0.5 ln(1-x)^2
            let y = &x / (&x - 1i32);
            let l = (Float::with_val(wp, 1) - &x).ln();
            return Float::with_val(p, -li2_series(&y, wp) - (&l * &l / 2i32));
        }
        Float::with_val(p, li2_series(&x, wp))
    }
}

fn spouge_ln_gamma(z: &Float, wp: u32) -> (Float, Ordering) {
    // Spouge's approximation with a chosen for wp bits of precision
    let a = (f64::from(wp) * 0.35).ceil().clamp(12.0, 90.0) as usize;
    let pi = Float::with_val(wp, float::Constant::Pi);
    let mut sum = (Float::with_val(wp, 2) * &pi).sqrt();
    let mut fact = Float::with_val(wp, 1);
    let af = Float::with_val(wp, a);
    for k in 1..a {
        let kf = Float::with_val(wp, k);
        let amk = &af - &kf;
        let ck = ops::Pow::pow(amk.clone(), Float::with_val(wp, k) - Float::with_val(wp, 0.5_f64))
            * amk.exp()
            / &fact;
        let term = ck / (z + Float::with_val(wp, k - 1));
        if k % 2 == 1 {
            sum += term;
        } else {
            sum -= term;
        }
        fact *= &kf;
    }
    let zp = z + Float::with_val(wp, a) - Float::with_val(wp, 1);
    let lg = (z - Float::with_val(wp, 0.5_f64)) * zp.clone().ln() - zp + sum.clone().abs().ln();
    let sign = if sum < 0 { Ordering::Less } else { Ordering::Greater };
    (lg, sign)
}

fn borwein_zeta(s: &Float, wp: u32) -> Float {
    // Borwein's Algorithm 2 for Dirichlet eta η(s), then ζ(s) = η(s) / (1 - 2^{1-s})
    let n = (f64::from(wp) * 0.40).ceil().clamp(24.0, 96.0) as usize;
    // Compute d_k = n * Σ_{i=0..k} (n+i-1)! 4^i / ((n-i)! (2i)!)
    let mut d = Vec::with_capacity(n + 1);
    let mut acc = Float::new(wp);
    let mut term = Float::with_val(wp, 1); // i = 0: n * (n-1)! / n! = 1
    for i in 0..=n {
        if i > 0 {
            let num = Float::with_val(wp, (n + i - 1) as u64)
                * Float::with_val(wp, (n - i + 1) as u64)
                * 4;
            let den = Float::with_val(wp, (2 * i - 1) as u64) * Float::with_val(wp, (2 * i) as u64);
            term = term * num / den;
        }
        acc += &term;
        d.push(acc.clone());
    }
    let dn = d[n].clone();
    let mut sum = Float::new(wp);
    for (k, dk) in d.iter().take(n).enumerate() {
        let coeff = dk - &dn;
        let base = Float::with_val(wp, (k + 1) as u64);
        let ks = ops::Pow::pow(base, s);
        let t = coeff / ks;
        if k % 2 == 0 {
            sum -= t;
        } else {
            sum += t;
        }
    }
    let eta = sum / dn;
    let denom = Float::with_val(wp, 1) - ops::Pow::pow(Float::with_val(wp, 2), Float::with_val(wp, 1) - s);
    eta / denom
}

fn erf_series(x: &Float, wp: u32) -> Float {
    let pi = Float::with_val(wp, float::Constant::Pi);
    let x2 = x * x;
    let eps = Float::with_val(wp, 1) >> (wp as i32 - 20);
    let mut sum = x.clone();
    let mut term = x.clone();
    for n in 1..=1000i64 {
        term = -term * &x2 / Float::with_val(wp, n);
        let add = &term / Float::with_val(wp, 2 * n + 1);
        sum += &add;
        if add.clone().abs() < sum.clone().abs() * &eps {
            break;
        }
    }
    (Float::with_val(wp, 2) / pi.sqrt()) * sum
}

fn erfc_cf(x: &Float, wp: u32) -> Float {
    let pi = Float::with_val(wp, float::Constant::Pi);
    let eps = Float::with_val(wp, 1) >> (wp as i32 - 20);
    let tiny = Float::with_val(wp, 1) >> (wp as i32 - 16);
    let x2 = x * x;
    let mut b = &x2 + Float::with_val(wp, 0.5_f64);
    let mut c = Float::with_val(wp, 1) / &tiny;
    let mut d = Float::with_val(wp, 1) / &b;
    let mut h = d.clone();
    for i in 1..=2000i64 {
        let an = Float::with_val(wp, -i) * (Float::with_val(wp, i) - Float::with_val(wp, 0.5_f64));
        b += 2;
        d = &an * &d + &b;
        if d.clone().abs() < tiny {
            d.clone_from(&tiny);
        }
        c = &b + &an / &c;
        if c.clone().abs() < tiny {
            c.clone_from(&tiny);
        }
        d = Float::with_val(wp, 1) / d;
        let del = &d * &c;
        h *= &del;
        if (&del - 1i32).abs() < eps {
            break;
        }
    }
    ((-&x2).exp() * x / pi.sqrt()) * h
}

fn bessel_j_series(x: &Float, n: u32, wp: u32) -> Float {
    let half_x = x / 2i32;
    let x2_4 = &half_x * &half_x;
    let eps = Float::with_val(wp, 1) >> (wp as i32 - 20);
    let mut term = ops::Pow::pow(half_x, n) / Float::with_val(wp, Integer::factorial(n));
    let mut sum = term.clone();
    for k in 1..=400u32 {
        term = -term * &x2_4 / (Float::with_val(wp, k) * Float::with_val(wp, k + n));
        sum += &term;
        if term.clone().abs() < sum.clone().abs() * &eps {
            break;
        }
    }
    sum
}

fn bessel_j_asymp(x: &Float, n: u32, wp: u32) -> Float {
    let pi = Float::with_val(wp, float::Constant::Pi);
    let phase = x - (Float::with_val(wp, 2 * n + 1) * &pi / 4i32);
    let mu = Float::with_val(wp, 4 * u64::from(n) * u64::from(n));
    let mut p_sum = Float::with_val(wp, 1);
    let mut q_sum = Float::new(wp);
    let mut term = Float::with_val(wp, 1);
    let eight_x = x * 8i32;
    for k in 1..=30u64 {
        let factor = (&mu - Float::with_val(wp, (2 * k - 1) * (2 * k - 1)))
            / (Float::with_val(wp, k) * &eight_x);
        let next = &term * factor;
        if next.clone().abs() > term.clone().abs() {
            break;
        }
        term = next;
        match k % 4 {
            1 => q_sum += &term,
            2 => p_sum -= &term,
            3 => q_sum -= &term,
            _ => p_sum += &term,
        }
    }
    let amp = (Float::with_val(wp, 2) / (&pi * x)).sqrt();
    amp * (p_sum * phase.clone().cos() - q_sum * phase.sin())
}

fn bessel_y0_series(x: &Float, wp: u32) -> Float {
    let pi = Float::with_val(wp, float::Constant::Pi);
    let gamma = Float::with_val(wp, float::Constant::Euler);
    let half_x = x / 2i32;
    let x2_4 = &half_x * &half_x;
    let j0 = bessel_j_series(x, 0, wp);
    let eps = Float::with_val(wp, 1) >> (wp as i32 - 20);
    let mut term = Float::with_val(wp, 1);
    let mut h_k = Float::new(wp);
    let mut sum = Float::new(wp);
    for k in 1..=400u32 {
        h_k += Float::with_val(wp, 1) / Float::with_val(wp, k);
        term = -term * &x2_4 / Float::with_val(wp, u64::from(k) * u64::from(k));
        let add = &term * &h_k;
        sum += &add;
        if add.clone().abs() < eps {
            break;
        }
    }
    (Float::with_val(wp, 2) / pi) * ((half_x.ln() + gamma) * j0 - sum)
}

fn bessel_y1_series(x: &Float, wp: u32) -> Float {
    let j0 = bessel_j_series(x, 0, wp);
    let j1 = bessel_j_series(x, 1, wp);
    let y0 = bessel_y0_series(x, wp);
    let pi = Float::with_val(wp, float::Constant::Pi);
    if j0.clone().abs() > Float::with_val(wp, 0.1_f64) {
        return (j1 * y0 - Float::with_val(wp, 2) / (pi * x)) / j0;
    }
    let gamma = Float::with_val(wp, float::Constant::Euler);
    let half_x = x / 2i32;
    let x2_4 = &half_x * &half_x;
    let eps = Float::with_val(wp, 1) >> (wp as i32 - 20);
    let mut h_k = Float::new(wp);
    let mut term = half_x.clone();
    let mut sum = term.clone();
    for k in 1..=400u32 {
        h_k += Float::with_val(wp, 1) / Float::with_val(wp, k);
        let h_kp1 = &h_k + Float::with_val(wp, 1) / Float::with_val(wp, k + 1);
        term = -term * &x2_4 / (Float::with_val(wp, k) * Float::with_val(wp, k + 1));
        let add = &term * (&h_k + h_kp1);
        sum += &add;
        if add.clone().abs() < eps {
            break;
        }
    }
    (Float::with_val(wp, 2) / pi) * ((half_x.ln() + gamma) * j1 - (Float::with_val(wp, 1) / x) - sum / 2)
}

fn bessel_y_asymp(x: &Float, n: u32, wp: u32) -> Float {
    let pi = Float::with_val(wp, float::Constant::Pi);
    let phase = x - (Float::with_val(wp, 2 * n + 1) * &pi / 4i32);
    let mu = Float::with_val(wp, 4 * u64::from(n) * u64::from(n));
    let mut p_sum = Float::with_val(wp, 1);
    let mut q_sum = Float::new(wp);
    let mut term = Float::with_val(wp, 1);
    let eight_x = x * 8i32;
    for k in 1..=30u64 {
        let factor = (&mu - Float::with_val(wp, (2 * k - 1) * (2 * k - 1)))
            / (Float::with_val(wp, k) * &eight_x);
        let next = &term * factor;
        if next.clone().abs() > term.clone().abs() {
            break;
        }
        term = next;
        match k % 4 {
            1 => q_sum += &term,
            2 => p_sum -= &term,
            3 => q_sum -= &term,
            _ => p_sum += &term,
        }
    }
    let amp = (Float::with_val(wp, 2) / (&pi * x)).sqrt();
    amp * (p_sum * phase.clone().sin() + q_sum * phase.cos())
}

fn li2_series(x: &Float, wp: u32) -> Float {
    let eps = Float::with_val(wp, 1) >> (wp as i32 - 20);
    let mut sum = Float::new(wp);
    let mut pow = x.clone();
    for k in 1..=1000u64 {
        let term = &pow / Float::with_val(wp, k * k);
        sum += &term;
        if term.clone().abs() < eps {
            break;
        }
        pow *= x;
    }
    sum
}

// Float comparisons & exact cross-type comparisons
impl PartialEq for Float {
    fn eq(&self, other: &Self) -> bool {
        self.partial_cmp(other) == Some(Ordering::Equal)
    }
}

impl PartialOrd for Float {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        match (&self.repr, &other.repr) {
            (FloatRepr::Nan, _) | (_, FloatRepr::Nan) => None,
            (FloatRepr::PosInf, FloatRepr::PosInf) | (FloatRepr::NegInf, FloatRepr::NegInf) => Some(Ordering::Equal),
            (FloatRepr::PosInf, _) | (_, FloatRepr::NegInf) => Some(Ordering::Greater),
            (FloatRepr::NegInf, _) | (_, FloatRepr::PosInf) => Some(Ordering::Less),
            (FloatRepr::Finite(a), FloatRepr::Finite(b)) => Some(a.cmp(b)),
        }
    }
}

impl PartialEq<Integer> for Float {
    fn eq(&self, other: &Integer) -> bool {
        self.partial_cmp(other) == Some(Ordering::Equal)
    }
}

impl PartialOrd<Integer> for Float {
    fn partial_cmp(&self, other: &Integer) -> Option<Ordering> {
        match &self.repr {
            FloatRepr::Nan => None,
            FloatRepr::PosInf => Some(Ordering::Greater),
            FloatRepr::NegInf => Some(Ordering::Less),
            FloatRepr::Finite(fb) => {
                // Exact binary float vs integer comparison: sig * 2^exp vs other
                if repr_is_zero(fb) {
                    return Some(IBig::ZERO.cmp(&other.0));
                }
                let sig = fb.repr().significand();
                let exp = fb.repr().exponent();
                if exp >= 0 {
                    let exact = sig << (exp as usize);
                    Some(exact.cmp(&other.0))
                } else {
                    let shift = (-exp) as usize;
                    let rhs_scaled = &other.0 << shift;
                    Some(sig.cmp(&rhs_scaled))
                }
            }
        }
    }
}

impl PartialEq<Rational> for Float {
    fn eq(&self, other: &Rational) -> bool {
        self.partial_cmp(other) == Some(Ordering::Equal)
    }
}

impl PartialOrd<Rational> for Float {
    fn partial_cmp(&self, other: &Rational) -> Option<Ordering> {
        match &self.repr {
            FloatRepr::Nan => None,
            FloatRepr::PosInf => Some(Ordering::Greater),
            FloatRepr::NegInf => Some(Ordering::Less),
            FloatRepr::Finite(fb) => {
                // Exact comparison: sig * 2^exp vs numer / denom  <=>  sig * denom * 2^exp vs numer
                if repr_is_zero(fb) {
                    return Some(IBig::ZERO.cmp(&other.numer.0));
                }
                let sig = fb.repr().significand();
                let exp = fb.repr().exponent();
                let lhs = sig * &other.denom.0;
                if exp >= 0 {
                    Some((lhs << (exp as usize)).cmp(&other.numer.0))
                } else {
                    Some(lhs.cmp(&(&other.numer.0 << ((-exp) as usize))))
                }
            }
        }
    }
}

macro_rules! impl_float_cmp_prim {
    ($($t:ty),*) => {
        $(
            impl PartialEq<$t> for Float {
                fn eq(&self, other: &$t) -> bool {
                    self.partial_cmp(&Integer::from(*other)) == Some(Ordering::Equal)
                }
            }
            impl PartialOrd<$t> for Float {
                fn partial_cmp(&self, other: &$t) -> Option<Ordering> {
                    self.partial_cmp(&Integer::from(*other))
                }
            }
            impl PartialEq<Float> for $t {
                fn eq(&self, other: &Float) -> bool {
                    other == self
                }
            }
            impl PartialOrd<Float> for $t {
                fn partial_cmp(&self, other: &Float) -> Option<Ordering> {
                    other.partial_cmp(self).map(Ordering::reverse)
                }
            }
        )*
    };
}

impl_float_cmp_prim!(i32, u32, i64, u64, isize, usize);

impl PartialEq<f64> for Float {
    fn eq(&self, other: &f64) -> bool {
        self.partial_cmp(&Float::with_val(self.prec.max(64), *other)) == Some(Ordering::Equal)
    }
}
impl PartialOrd<f64> for Float {
    fn partial_cmp(&self, other: &f64) -> Option<Ordering> {
        self.partial_cmp(&Float::with_val(self.prec.max(64), *other))
    }
}

// Float arithmetic
fn float_add(a: &Float, b: &Float) -> Float {
    let p = a.prec.max(b.prec);
    match (&a.repr, &b.repr) {
        (FloatRepr::Nan, _) | (_, FloatRepr::Nan) => Float { repr: FloatRepr::Nan, prec: p },
        (FloatRepr::PosInf, FloatRepr::NegInf) | (FloatRepr::NegInf, FloatRepr::PosInf) => {
            Float { repr: FloatRepr::Nan, prec: p }
        }
        (FloatRepr::PosInf, _) | (_, FloatRepr::PosInf) => Float { repr: FloatRepr::PosInf, prec: p },
        (FloatRepr::NegInf, _) | (_, FloatRepr::NegInf) => Float { repr: FloatRepr::NegInf, prec: p },
        (FloatRepr::Finite(x), FloatRepr::Finite(y)) => wrap_res(fctx(p).add(x.repr(), y.repr()), p),
    }
}

fn float_sub(a: &Float, b: &Float) -> Float {
    let p = a.prec.max(b.prec);
    match (&a.repr, &b.repr) {
        (FloatRepr::Nan, _) | (_, FloatRepr::Nan) => Float { repr: FloatRepr::Nan, prec: p },
        (FloatRepr::PosInf, FloatRepr::PosInf) | (FloatRepr::NegInf, FloatRepr::NegInf) => {
            Float { repr: FloatRepr::Nan, prec: p }
        }
        (FloatRepr::PosInf, _) | (_, FloatRepr::NegInf) => Float { repr: FloatRepr::PosInf, prec: p },
        (FloatRepr::NegInf, _) | (_, FloatRepr::PosInf) => Float { repr: FloatRepr::NegInf, prec: p },
        (FloatRepr::Finite(x), FloatRepr::Finite(y)) => wrap_res(fctx(p).sub(x.repr(), y.repr()), p),
    }
}

fn float_mul(a: &Float, b: &Float) -> Float {
    let p = a.prec.max(b.prec);
    match (&a.repr, &b.repr) {
        (FloatRepr::Nan, _) | (_, FloatRepr::Nan) => Float { repr: FloatRepr::Nan, prec: p },
        (FloatRepr::PosInf | FloatRepr::NegInf, FloatRepr::Finite(y)) if repr_is_zero(y) => {
            Float { repr: FloatRepr::Nan, prec: p }
        }
        (FloatRepr::Finite(x), FloatRepr::PosInf | FloatRepr::NegInf) if repr_is_zero(x) => {
            Float { repr: FloatRepr::Nan, prec: p }
        }
        (FloatRepr::PosInf | FloatRepr::NegInf, _) | (_, FloatRepr::PosInf | FloatRepr::NegInf) => {
            let neg = a.is_sign_negative() ^ b.is_sign_negative();
            Float { repr: if neg { FloatRepr::NegInf } else { FloatRepr::PosInf }, prec: p }
        }
        (FloatRepr::Finite(x), FloatRepr::Finite(y)) => wrap_res(fctx(p).mul(x.repr(), y.repr()), p),
    }
}

fn float_div(a: &Float, b: &Float) -> Float {
    let p = a.prec.max(b.prec);
    match (&a.repr, &b.repr) {
        (FloatRepr::Nan, _) | (_, FloatRepr::Nan) => Float { repr: FloatRepr::Nan, prec: p },
        (FloatRepr::PosInf | FloatRepr::NegInf, FloatRepr::PosInf | FloatRepr::NegInf) => {
            Float { repr: FloatRepr::Nan, prec: p }
        }
        (FloatRepr::Finite(_), FloatRepr::PosInf | FloatRepr::NegInf) => Float::new(p),
        (FloatRepr::PosInf | FloatRepr::NegInf, FloatRepr::Finite(_)) => {
            let neg = a.is_sign_negative() ^ b.is_sign_negative();
            Float { repr: if neg { FloatRepr::NegInf } else { FloatRepr::PosInf }, prec: p }
        }
        (FloatRepr::Finite(x), FloatRepr::Finite(y)) => {
            if repr_is_zero(y) {
                if repr_is_zero(x) {
                    Float { repr: FloatRepr::Nan, prec: p }
                } else {
                    let neg = a.is_sign_negative() ^ b.is_sign_negative();
                    Float { repr: if neg { FloatRepr::NegInf } else { FloatRepr::PosInf }, prec: p }
                }
            } else {
                wrap_res(fctx(p).div(x.repr(), y.repr()), p)
            }
        }
    }
}

fn float_rem(a: &Float, b: &Float) -> Float {
    let p = a.prec.max(b.prec);
    if !a.is_finite() || !b.is_finite() || b.is_zero() {
        return Float { repr: FloatRepr::Nan, prec: p };
    }
    let q = (a / b).trunc();
    a - &(q * b)
}

macro_rules! impl_float_binop {
    ($trait:ident, $method:ident, $assign_trait:ident, $assign_method:ident, $func:ident) => {
        impl $trait for Float {
            type Output = Float;
            fn $method(self, rhs: Float) -> Float { $func(&self, &rhs) }
        }
        impl $trait<&Float> for Float {
            type Output = Float;
            fn $method(self, rhs: &Float) -> Float { $func(&self, rhs) }
        }
        impl $trait<Float> for &Float {
            type Output = Float;
            fn $method(self, rhs: Float) -> Float { $func(self, &rhs) }
        }
        impl $trait<&Float> for &Float {
            type Output = Float;
            fn $method(self, rhs: &Float) -> Float { $func(self, rhs) }
        }
        impl $assign_trait for Float {
            fn $assign_method(&mut self, rhs: Float) { *self = $func(self, &rhs); }
        }
        impl $assign_trait<&Float> for Float {
            fn $assign_method(&mut self, rhs: &Float) { *self = $func(self, rhs); }
        }
    };
}

impl_float_binop!(Add, add, AddAssign, add_assign, float_add);
impl_float_binop!(Sub, sub, SubAssign, sub_assign, float_sub);
impl_float_binop!(Mul, mul, MulAssign, mul_assign, float_mul);
impl_float_binop!(Div, div, DivAssign, div_assign, float_div);
impl_float_binop!(Rem, rem, RemAssign, rem_assign, float_rem);

macro_rules! impl_float_prim_ops {
    ($($t:ty),*) => {
        $(
            impl Add<$t> for Float {
                type Output = Float;
                fn add(self, rhs: $t) -> Float { let p = self.prec; float_add(&self, &Float::with_val(p, rhs)) }
            }
            impl Add<$t> for &Float {
                type Output = Float;
                fn add(self, rhs: $t) -> Float { let p = self.prec; float_add(self, &Float::with_val(p, rhs)) }
            }
            impl Add<Float> for $t {
                type Output = Float;
                fn add(self, rhs: Float) -> Float { let p = rhs.prec; float_add(&Float::with_val(p, self), &rhs) }
            }
            impl Add<&Float> for $t {
                type Output = Float;
                fn add(self, rhs: &Float) -> Float { let p = rhs.prec; float_add(&Float::with_val(p, self), rhs) }
            }
            impl AddAssign<$t> for Float {
                fn add_assign(&mut self, rhs: $t) { let p = self.prec; *self = float_add(self, &Float::with_val(p, rhs)); }
            }
            impl Sub<$t> for Float {
                type Output = Float;
                fn sub(self, rhs: $t) -> Float { let p = self.prec; float_sub(&self, &Float::with_val(p, rhs)) }
            }
            impl Sub<$t> for &Float {
                type Output = Float;
                fn sub(self, rhs: $t) -> Float { let p = self.prec; float_sub(self, &Float::with_val(p, rhs)) }
            }
            impl Sub<Float> for $t {
                type Output = Float;
                fn sub(self, rhs: Float) -> Float { let p = rhs.prec; float_sub(&Float::with_val(p, self), &rhs) }
            }
            impl Sub<&Float> for $t {
                type Output = Float;
                fn sub(self, rhs: &Float) -> Float { let p = rhs.prec; float_sub(&Float::with_val(p, self), rhs) }
            }
            impl SubAssign<$t> for Float {
                fn sub_assign(&mut self, rhs: $t) { let p = self.prec; *self = float_sub(self, &Float::with_val(p, rhs)); }
            }
            impl Mul<$t> for Float {
                type Output = Float;
                fn mul(self, rhs: $t) -> Float { let p = self.prec; float_mul(&self, &Float::with_val(p, rhs)) }
            }
            impl Mul<$t> for &Float {
                type Output = Float;
                fn mul(self, rhs: $t) -> Float { let p = self.prec; float_mul(self, &Float::with_val(p, rhs)) }
            }
            impl Mul<Float> for $t {
                type Output = Float;
                fn mul(self, rhs: Float) -> Float { let p = rhs.prec; float_mul(&Float::with_val(p, self), &rhs) }
            }
            impl Mul<&Float> for $t {
                type Output = Float;
                fn mul(self, rhs: &Float) -> Float { let p = rhs.prec; float_mul(&Float::with_val(p, self), rhs) }
            }
            impl MulAssign<$t> for Float {
                fn mul_assign(&mut self, rhs: $t) { let p = self.prec; *self = float_mul(self, &Float::with_val(p, rhs)); }
            }
            impl Div<$t> for Float {
                type Output = Float;
                fn div(self, rhs: $t) -> Float { let p = self.prec; float_div(&self, &Float::with_val(p, rhs)) }
            }
            impl Div<$t> for &Float {
                type Output = Float;
                fn div(self, rhs: $t) -> Float { let p = self.prec; float_div(self, &Float::with_val(p, rhs)) }
            }
            impl Div<Float> for $t {
                type Output = Float;
                fn div(self, rhs: Float) -> Float { let p = rhs.prec; float_div(&Float::with_val(p, self), &rhs) }
            }
            impl Div<&Float> for $t {
                type Output = Float;
                fn div(self, rhs: &Float) -> Float { let p = rhs.prec; float_div(&Float::with_val(p, self), rhs) }
            }
            impl DivAssign<$t> for Float {
                fn div_assign(&mut self, rhs: $t) { let p = self.prec; *self = float_div(self, &Float::with_val(p, rhs)); }
            }
        )*
    };
}

impl_float_prim_ops!(i32, u32, i64, u64, usize, f64);

impl Neg for Float {
    type Output = Float;
    fn neg(self) -> Float {
        let repr = match self.repr {
            FloatRepr::Finite(fb) => FloatRepr::Finite(-fb),
            FloatRepr::PosInf => FloatRepr::NegInf,
            FloatRepr::NegInf => FloatRepr::PosInf,
            FloatRepr::Nan => FloatRepr::Nan,
        };
        Float { repr, prec: self.prec }
    }
}
impl Neg for &Float {
    type Output = Float;
    fn neg(self) -> Float {
        -self.clone()
    }
}

impl Shl<i32> for Float {
    type Output = Float;
    fn shl(self, rhs: i32) -> Float {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => {
                if repr_is_zero(&fb) {
                    return Float::new(p);
                }
                let sig = fb.repr().significand().clone();
                let exp = fb.repr().exponent().saturating_add(rhs as isize);
                wrap_bin(BinFloat::from_parts(sig, exp).with_precision((p as usize).max(2)).value(), p)
            }
            r => Float { repr: r, prec: p },
        }
    }
}
impl Shr<i32> for Float {
    type Output = Float;
    #[allow(clippy::suspicious_arithmetic_impl)]
    fn shr(self, rhs: i32) -> Float {
        self << rhs.saturating_neg()
    }
}
impl Shl<u32> for Float {
    type Output = Float;
    fn shl(self, rhs: u32) -> Float {
        self << (rhs as i32)
    }
}
impl Shr<u32> for Float {
    type Output = Float;
    fn shr(self, rhs: u32) -> Float {
        self >> (rhs as i32)
    }
}

impl ops::Pow<i32> for Float {
    type Output = Float;
    fn pow(self, rhs: i32) -> Float {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).powi(fb.repr(), IBig::from(rhs)), p),
            FloatRepr::PosInf => match rhs.cmp(&0) {
                Ordering::Greater => Float { repr: FloatRepr::PosInf, prec: p },
                Ordering::Equal => Float::with_val(p, 1),
                Ordering::Less => Float::new(p),
            },
            FloatRepr::NegInf => match rhs.cmp(&0) {
                Ordering::Greater => Float {
                    repr: if rhs % 2 == 0 { FloatRepr::PosInf } else { FloatRepr::NegInf },
                    prec: p,
                },
                Ordering::Equal => Float::with_val(p, 1),
                Ordering::Less => Float::new(p),
            },
            FloatRepr::Nan => Float { repr: FloatRepr::Nan, prec: p },
        }
    }
}
impl ops::Pow<i32> for &Float {
    type Output = Float;
    fn pow(self, rhs: i32) -> Float {
        ops::Pow::pow(self.clone(), rhs)
    }
}
impl ops::Pow<u32> for Float {
    type Output = Float;
    fn pow(self, rhs: u32) -> Float {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).powi(fb.repr(), IBig::from(rhs)), p),
            _ => ops::Pow::pow(self, rhs as i32),
        }
    }
}
impl ops::Pow<u32> for &Float {
    type Output = Float;
    fn pow(self, rhs: u32) -> Float {
        ops::Pow::pow(self.clone(), rhs)
    }
}
impl ops::Pow<&Integer> for Float {
    type Output = Float;
    fn pow(self, rhs: &Integer) -> Float {
        let p = self.prec;
        match self.repr {
            FloatRepr::Finite(fb) => wrap_res(fctx(p).powi(fb.repr(), rhs.0.clone()), p),
            _ => Float { repr: FloatRepr::Nan, prec: p },
        }
    }
}
impl ops::Pow<&Float> for Float {
    type Output = Float;
    fn pow(self, rhs: &Float) -> Float {
        let p = self.prec.max(rhs.prec);
        match (&self.repr, &rhs.repr) {
            (FloatRepr::Finite(a), FloatRepr::Finite(b)) => wrap_res(fctx(p).powf(a.repr(), b.repr(), None), p),
            _ => Float::with_val(p, self.to_f64().powf(rhs.to_f64())),
        }
    }
}
impl ops::Pow<Float> for Float {
    type Output = Float;
    fn pow(self, rhs: Float) -> Float {
        ops::Pow::pow(self, &rhs)
    }
}
impl ops::Pow<&Float> for &Float {
    type Output = Float;
    fn pow(self, rhs: &Float) -> Float {
        ops::Pow::pow(self.clone(), rhs)
    }
}
impl ops::Pow<Float> for &Float {
    type Output = Float;
    fn pow(self, rhs: Float) -> Float {
        ops::Pow::pow(self.clone(), &rhs)
    }
}
impl ops::Pow<f64> for Float {
    type Output = Float;
    fn pow(self, rhs: f64) -> Float {
        let p = self.prec;
        ops::Pow::pow(self, Float::with_val(p, rhs))
    }
}
impl ops::Pow<f64> for &Float {
    type Output = Float;
    fn pow(self, rhs: f64) -> Float {
        let p = self.prec;
        ops::Pow::pow(self.clone(), Float::with_val(p, rhs))
    }
}

impl fmt::Display for Float {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match &self.repr {
            FloatRepr::Nan => write!(f, "NaN"),
            FloatRepr::PosInf => write!(f, "inf"),
            FloatRepr::NegInf => write!(f, "-inf"),
            FloatRepr::Finite(fb) => write!(f, "{fb}"),
        }
    }
}

// ---------------------------------------------------------------------------
// Complex (arbitrary-precision complex backed by dashu::complex::CBig)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq)]
pub struct Complex {
    re: Float,
    im: Float,
}

pub trait IntoComplex {
    fn into_complex(self, prec: u32) -> Complex;
}

impl IntoComplex for Complex {
    fn into_complex(self, prec: u32) -> Complex {
        Complex {
            re: Float::with_val(prec, self.re),
            im: Float::with_val(prec, self.im),
        }
    }
}

impl IntoComplex for &Complex {
    fn into_complex(self, prec: u32) -> Complex {
        Complex {
            re: Float::with_val(prec, &self.re),
            im: Float::with_val(prec, &self.im),
        }
    }
}

impl<R: IntoFloat, I: IntoFloat> IntoComplex for (R, I) {
    fn into_complex(self, prec: u32) -> Complex {
        Complex {
            re: Float::with_val(prec, self.0),
            im: Float::with_val(prec, self.1),
        }
    }
}

impl IntoComplex for Float {
    fn into_complex(self, prec: u32) -> Complex {
        Complex { re: Float::with_val(prec, self), im: Float::new(prec) }
    }
}
impl IntoComplex for &Float {
    fn into_complex(self, prec: u32) -> Complex {
        Complex { re: Float::with_val(prec, self), im: Float::new(prec) }
    }
}
impl IntoComplex for Integer {
    fn into_complex(self, prec: u32) -> Complex {
        Complex { re: Float::with_val(prec, self), im: Float::new(prec) }
    }
}
impl IntoComplex for &Integer {
    fn into_complex(self, prec: u32) -> Complex {
        Complex { re: Float::with_val(prec, self), im: Float::new(prec) }
    }
}
impl IntoComplex for Rational {
    fn into_complex(self, prec: u32) -> Complex {
        Complex { re: Float::with_val(prec, self), im: Float::new(prec) }
    }
}
impl IntoComplex for &Rational {
    fn into_complex(self, prec: u32) -> Complex {
        Complex { re: Float::with_val(prec, self), im: Float::new(prec) }
    }
}
impl IntoComplex for i32 {
    fn into_complex(self, prec: u32) -> Complex {
        Complex { re: Float::with_val(prec, self), im: Float::new(prec) }
    }
}
impl IntoComplex for f64 {
    fn into_complex(self, prec: u32) -> Complex {
        Complex { re: Float::with_val(prec, self), im: Float::new(prec) }
    }
}

#[inline]
fn cctx(prec: u32) -> CContext<HalfEven> {
    CContext::<HalfEven>::new((prec as usize).max(2))
}

impl Complex {
    pub fn new(prec: u32) -> Self {
        Self { re: Float::new(prec), im: Float::new(prec) }
    }

    pub fn with_val<T: IntoComplex>(prec: u32, val: T) -> Self {
        val.into_complex(prec)
    }

    pub fn prec(&self) -> (u32, u32) {
        (self.re.prec, self.im.prec)
    }

    pub fn real(&self) -> &Float {
        &self.re
    }

    pub fn imag(&self) -> &Float {
        &self.im
    }

    pub fn mut_real(&mut self) -> &mut Float {
        &mut self.re
    }

    pub fn mut_imag(&mut self) -> &mut Float {
        &mut self.im
    }

    pub fn into_real_imag(self) -> (Float, Float) {
        (self.re, self.im)
    }

    fn to_cbig(&self, prec: u32) -> Option<BinComplex> {
        match (&self.re.repr, &self.im.repr) {
            (FloatRepr::Finite(r), FloatRepr::Finite(i)) => Some(BinComplex::from_parts(
                r.clone().with_precision((prec as usize).max(2)).value(),
                i.clone().with_precision((prec as usize).max(2)).value(),
            )),
            _ => None,
        }
    }

    fn from_cbig(c: BinComplex, prec: u32) -> Self {
        let (r, i) = c.into_parts();
        Self { re: wrap_bin(r, prec), im: wrap_bin(i, prec) }
    }

    fn from_cfp(res: dashu::complex::CfpResult<HalfEven, 2>, prec: u32) -> Self {
        match res {
            Ok(cr) => Self::from_cbig(cr.value(), prec),
            Err(_) => Self {
                re: Float { repr: FloatRepr::Nan, prec },
                im: Float { repr: FloatRepr::Nan, prec },
            },
        }
    }

    pub fn conj(self) -> Self {
        Self { re: self.re, im: -self.im }
    }

    pub fn abs(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let r = self.re.hypot(&self.im);
        Self { re: r, im: Float::new(p) }
    }

    pub fn norm(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let r = &self.re * &self.re + &self.im * &self.im;
        Self { re: r, im: Float::new(p) }
    }

    pub fn arg(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let theta = self.im.atan2(&self.re);
        Self { re: theta, im: Float::new(p) }
    }

    pub fn square(self) -> Self {
        let c = self.clone();
        self * c
    }

    pub fn recip(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        Complex::with_val(p, 1) / self
    }

    pub fn sqrt(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).sqrt(&cb), p)
    }

    pub fn exp(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).exp(&cb, None), p)
    }

    pub fn ln(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).log(&cb, None), p)
    }

    pub fn log10(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let ln10 = Float::with_val(p, 10).ln();
        self.ln() / ln10
    }

    pub fn sin(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).sin(&cb, None), p)
    }

    pub fn cos(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).cos(&cb, None), p)
    }

    pub fn tan(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).tan(&cb, None), p)
    }

    pub fn asin(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).asin(&cb, None), p)
    }

    pub fn acos(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).acos(&cb, None), p)
    }

    pub fn atan(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).atan(&cb, None), p)
    }

    pub fn sinh(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).sinh(&cb, None), p)
    }

    pub fn cosh(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).cosh(&cb, None), p)
    }

    pub fn tanh(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).tanh(&cb, None), p)
    }

    pub fn asinh(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).asinh(&cb, None), p)
    }

    pub fn acosh(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).acosh(&cb, None), p)
    }

    pub fn atanh(self) -> Self {
        let p = self.re.prec.max(self.im.prec);
        let Some(cb) = self.to_cbig(p) else {
            return Self { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Self::from_cfp(cctx(p).atanh(&cb, None), p)
    }
}

fn c_add(a: &Complex, b: &Complex) -> Complex {
    Complex { re: &a.re + &b.re, im: &a.im + &b.im }
}
fn c_sub(a: &Complex, b: &Complex) -> Complex {
    Complex { re: &a.re - &b.re, im: &a.im - &b.im }
}
fn c_mul(a: &Complex, b: &Complex) -> Complex {
    Complex {
        re: &a.re * &b.re - &a.im * &b.im,
        im: &a.re * &b.im + &a.im * &b.re,
    }
}
fn c_div(a: &Complex, b: &Complex) -> Complex {
    let denom = &b.re * &b.re + &b.im * &b.im;
    Complex {
        re: (&a.re * &b.re + &a.im * &b.im) / &denom,
        im: (&a.im * &b.re - &a.re * &b.im) / &denom,
    }
}

macro_rules! impl_complex_binop {
    ($trait:ident, $method:ident, $assign_trait:ident, $assign_method:ident, $func:ident) => {
        impl $trait for Complex {
            type Output = Complex;
            fn $method(self, rhs: Complex) -> Complex { $func(&self, &rhs) }
        }
        impl $trait<&Complex> for Complex {
            type Output = Complex;
            fn $method(self, rhs: &Complex) -> Complex { $func(&self, rhs) }
        }
        impl $trait<Complex> for &Complex {
            type Output = Complex;
            fn $method(self, rhs: Complex) -> Complex { $func(self, &rhs) }
        }
        impl $trait<&Complex> for &Complex {
            type Output = Complex;
            fn $method(self, rhs: &Complex) -> Complex { $func(self, rhs) }
        }
        impl $assign_trait for Complex {
            fn $assign_method(&mut self, rhs: Complex) { *self = $func(self, &rhs); }
        }
        impl $assign_trait<&Complex> for Complex {
            fn $assign_method(&mut self, rhs: &Complex) { *self = $func(self, rhs); }
        }
    };
}

impl_complex_binop!(Add, add, AddAssign, add_assign, c_add);
impl_complex_binop!(Sub, sub, SubAssign, sub_assign, c_sub);
impl_complex_binop!(Mul, mul, MulAssign, mul_assign, c_mul);
impl_complex_binop!(Div, div, DivAssign, div_assign, c_div);

impl Mul<&Float> for Complex {
    type Output = Complex;
    fn mul(self, rhs: &Float) -> Complex {
        Complex { re: self.re * rhs, im: self.im * rhs }
    }
}
impl Mul<Float> for Complex {
    type Output = Complex;
    fn mul(self, rhs: Float) -> Complex {
        Complex { re: self.re * &rhs, im: self.im * &rhs }
    }
}
impl Mul<&Float> for &Complex {
    type Output = Complex;
    fn mul(self, rhs: &Float) -> Complex {
        Complex { re: &self.re * rhs, im: &self.im * rhs }
    }
}
impl Div<&Float> for Complex {
    type Output = Complex;
    fn div(self, rhs: &Float) -> Complex {
        Complex { re: self.re / rhs, im: self.im / rhs }
    }
}
impl Div<Float> for Complex {
    type Output = Complex;
    fn div(self, rhs: Float) -> Complex {
        Complex { re: self.re / &rhs, im: self.im / &rhs }
    }
}
impl MulAssign<Float> for Complex {
    fn mul_assign(&mut self, rhs: Float) {
        self.re *= &rhs;
        self.im *= rhs;
    }
}
impl MulAssign<&Float> for Complex {
    fn mul_assign(&mut self, rhs: &Float) {
        self.re *= rhs;
        self.im *= rhs;
    }
}
impl DivAssign<Float> for Complex {
    fn div_assign(&mut self, rhs: Float) {
        self.re /= &rhs;
        self.im /= rhs;
    }
}
impl DivAssign<&Float> for Complex {
    fn div_assign(&mut self, rhs: &Float) {
        self.re /= rhs;
        self.im /= rhs;
    }
}
impl Mul<i32> for Complex {
    type Output = Complex;
    fn mul(self, rhs: i32) -> Complex {
        Complex { re: self.re * rhs, im: self.im * rhs }
    }
}
impl Div<i32> for Complex {
    type Output = Complex;
    fn div(self, rhs: i32) -> Complex {
        Complex { re: self.re / rhs, im: self.im / rhs }
    }
}

impl Neg for Complex {
    type Output = Complex;
    fn neg(self) -> Complex {
        Complex { re: -self.re, im: -self.im }
    }
}
impl Neg for &Complex {
    type Output = Complex;
    fn neg(self) -> Complex {
        Complex { re: -&self.re, im: -&self.im }
    }
}

impl ops::Pow<&Complex> for Complex {
    type Output = Complex;
    fn pow(self, rhs: &Complex) -> Complex {
        let p = self.re.prec.max(self.im.prec).max(rhs.re.prec);
        if self.re.is_zero() && self.im.is_zero() {
            if rhs.re.is_zero() && rhs.im.is_zero() {
                return Complex::with_val(p, 1);
            }
            return Complex::new(p);
        }
        let (Some(a), Some(b)) = (self.to_cbig(p), rhs.to_cbig(p)) else {
            return Complex { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Complex::from_cfp(cctx(p).powf(&a, &b, None), p)
    }
}
impl ops::Pow<Complex> for Complex {
    type Output = Complex;
    fn pow(self, rhs: Complex) -> Complex {
        ops::Pow::pow(self, &rhs)
    }
}
impl ops::Pow<&Float> for Complex {
    type Output = Complex;
    fn pow(self, rhs: &Float) -> Complex {
        let p = self.re.prec.max(rhs.prec);
        ops::Pow::pow(self, &Complex::with_val(p, rhs))
    }
}
impl ops::Pow<Float> for Complex {
    type Output = Complex;
    fn pow(self, rhs: Float) -> Complex {
        let p = self.re.prec.max(rhs.prec);
        ops::Pow::pow(self, &Complex::with_val(p, rhs))
    }
}
impl ops::Pow<i32> for Complex {
    type Output = Complex;
    fn pow(self, rhs: i32) -> Complex {
        let p = self.re.prec.max(self.im.prec);
        let Some(a) = self.to_cbig(p) else {
            return Complex { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Complex::from_cfp(cctx(p).powi(&a, IBig::from(rhs)), p)
    }
}
impl ops::Pow<u32> for Complex {
    type Output = Complex;
    fn pow(self, rhs: u32) -> Complex {
        let p = self.re.prec.max(self.im.prec);
        let Some(a) = self.to_cbig(p) else {
            return Complex { re: Float { repr: FloatRepr::Nan, prec: p }, im: Float { repr: FloatRepr::Nan, prec: p } };
        };
        Complex::from_cfp(cctx(p).powi(&a, IBig::from(rhs)), p)
    }
}

struct StackStr {
    buf: [u8; 32],
    len: usize,
}

impl StackStr {
    const fn new() -> Self {
        Self { buf: [0; 32], len: 0 }
    }
}

impl std::fmt::Write for StackStr {
    fn write_str(&mut self, s: &str) -> std::fmt::Result {
        let bytes = s.as_bytes();
        if self.len + bytes.len() > self.buf.len() {
            return Err(std::fmt::Error);
        }
        self.buf[self.len..self.len + bytes.len()].copy_from_slice(bytes);
        self.len += bytes.len();
        Ok(())
    }
}

/// Guarded native IEEE-754 `f64` fast path for base-10 rounding to `req` (`1..=15`) significant
/// digits. Returns `None` near a halfway decimal rounding tie or outside normal `f64` range so
/// the caller falls back to exact `dashu::FBig::<HalfEven, 10>` conversion.
fn try_format_dec_f64_fast(fb: &BinFloat, req: usize) -> Option<(String, i32)> {
    use std::fmt::Write as _;

    const MARGIN: u64 = 16;

    if req == 0 || req > 15 {
        return None;
    }
    let abs_x = fb.to_f64().value().abs();
    if !abs_x.is_finite() || !(1e-290..=1e290).contains(&abs_x) {
        return None;
    }

    let mut sbuf = StackStr::new();
    if write!(&mut sbuf, "{abs_x:.16e}").is_err() {
        return None;
    }
    let bytes = &sbuf.buf[..sbuf.len];
    if bytes.len() < 20 || bytes[1] != b'.' || bytes[18] != b'e' {
        return None;
    }
    if !(b'1'..=b'9').contains(&bytes[0]) {
        return None;
    }

    let mut digs = [0u8; 17];
    digs[0] = bytes[0];
    digs[1..17].copy_from_slice(&bytes[2..18]);
    if !digs[1..17].iter().all(u8::is_ascii_digit) {
        return None;
    }

    let exp_str = std::str::from_utf8(&bytes[19..]).ok()?;
    let sci_exp: i32 = exp_str.parse().ok()?;

    // Error between exact `fb` and 17-digit formatted `abs_x` is strictly < 11.61 units of digs[16].
    // Guard a ±16 band around the halfway midpoint so rounding matches `dashu` HalfEven bit-for-bit.
    let mut tail_val: u64 = 0;
    for &b in &digs[req..17] {
        tail_val = tail_val * 10 + u64::from(b - b'0');
    }
    let tail_len = (17 - req) as u32;
    let half = 5_u64 * 10_u64.pow(tail_len - 1);

    if tail_val >= half - MARGIN && tail_val <= half + MARGIN {
        return None;
    }

    let mut exp10 = sci_exp.checked_add(1)?;
    if tail_val > half + MARGIN {
        let mut carry = true;
        for i in (0..req).rev() {
            if digs[i] < b'9' {
                digs[i] += 1;
                carry = false;
                break;
            }
            digs[i] = b'0';
        }
        if carry {
            digs[0] = b'1';
            exp10 = exp10.checked_add(1)?;
        }
    }

    let digits = std::str::from_utf8(&digs[..req]).ok()?.to_string();
    Some((digits, exp10))
}

fn format_dec_dashu(fb: &BinFloat, neg: bool, req: usize) -> (bool, String, Option<i32>) {
    // Note: `dashu-float`'s `with_base_and_precision::<10>(p)` uses an internal working precision
    // of `2 * p` when `|exponent| > 38` (true for 256-bit floats), which loses accuracy for small
    // `p` (e.g. `p <= 6`). For `req < 12`, convert at 16 decimal digits (working precision 32) and
    // round once using the exact `Approximation` direction so there is zero double-rounding.
    if req < 12 {
        const WORK_PREC: usize = 16;
        let approx = fb.clone().abs().with_base_and_precision::<10>(WORK_PREC);
        let (dec, rounded_dir) = match approx {
            dashu::base::Approximation::Exact(v) => (v, Ordering::Equal),
            dashu::base::Approximation::Inexact(v, r) => {
                // For positive `v`: `NoOp` means `|fb| > v`; `AddOne` means `|fb| < v`.
                let ord = match r {
                    dashu::float::round::Rounding::AddOne => Ordering::Less,
                    dashu::float::round::Rounding::SubOne | dashu::float::round::Rounding::NoOp => {
                        Ordering::Greater
                    }
                };
                (v, ord)
            }
        };
        let sig_u = dec.repr().significand().unsigned_abs();
        if sig_u.is_zero() {
            return (neg, "0".to_string(), None);
        }
        let mut digits = sig_u.to_string();
        let dec_exp = dec.repr().exponent();
        let mut exp10 = (dec_exp as i64 + digits.len() as i64)
            .clamp(i64::from(i32::MIN), i64::from(i32::MAX)) as i32;
        while digits.len() < WORK_PREC {
            digits.push('0');
        }
        let b = digits.as_bytes();
        let tail = &b[req..WORK_PREC];
        let cmp_half = match tail[0].cmp(&b'5') {
            Ordering::Less => Ordering::Less,
            Ordering::Greater => Ordering::Greater,
            Ordering::Equal => {
                if tail[1..].iter().any(|&c| c != b'0') {
                    Ordering::Greater
                } else {
                    Ordering::Equal
                }
            }
        };
        let round_up = match cmp_half {
            Ordering::Greater => true,
            Ordering::Less => false,
            Ordering::Equal => match rounded_dir {
                Ordering::Greater => true,
                Ordering::Less => false,
                Ordering::Equal => ((b[req - 1] - b'0') % 2) == 1,
            },
        };
        let mut out = b[..req].to_vec();
        if round_up {
            let mut carry = true;
            for d in out.iter_mut().rev() {
                if *d < b'9' {
                    *d += 1;
                    carry = false;
                    break;
                }
                *d = b'0';
            }
            if carry {
                out[0] = b'1';
                exp10 = exp10.saturating_add(1);
            }
        }
        let out_str = String::from_utf8(out).unwrap_or_else(|_| "0".to_string());
        return (neg, out_str, Some(exp10));
    }

    let dec: FBig<HalfEven, 10> = fb
        .clone()
        .with_base_and_precision::<10>(req)
        .value();
    let sig_u = dec.repr().significand().unsigned_abs();
    if sig_u.is_zero() {
        return (neg, "0".to_string(), None);
    }
    let mut digits = sig_u.to_string();
    let dec_exp = dec.repr().exponent();
    // Value is sig_u * 10^dec_exp = 0.<digits> * 10^(dec_exp + digits.len())
    let exp10 = (dec_exp as i64 + digits.len() as i64)
        .clamp(i64::from(i32::MIN), i64::from(i32::MAX)) as i32;
    while digits.len() < req {
        digits.push('0');
    }
    if digits.len() > req {
        digits.truncate(req);
    }
    (neg, digits, Some(exp10))
}

// Keep Hash unused warning away if needed
#[allow(dead_code)]
fn _assert_hash<T: Hash>() {}
