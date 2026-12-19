#![forbid(unsafe_code)]

//! Compact 8-byte dimensional exponent vector (`L, M, T, I, Θ, N, J, B`) and unit tags.

use crate::engine::limits::{MAX_EXP_DIM, MIN_EXP_DIM};
use crate::engine::span::{Diagnostic, EvalResult, Span};

/// SI 7 base dimensions plus `B` (information bits) and `$` (currency, canonical base USD)
/// so `bit`/`B`/`KiB` and `USD`/`EUR`/`JPY` never collapse into dimensionless scalars.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub struct DimVec {
    /// `[L (m), M (kg), T (s), I (A), Θ (K), N (mol), J (cd), B (bit), $ (USD)]`
    pub e: [i8; 9],
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum UnitTag {
    #[default]
    None,
    AngleDeg,
    AngleRad,
    SolidAngle,
    TempAbs,
    TempDelta,
    PowerDbm,
    FuelConsumption,
    /// Inline `<num>m` literal: meters by default, coerces to minutes when combined with Time.
    InlineMeterOrMin,
}

pub const DIM_NAMES: [&str; 9] = ["L", "M", "T", "I", "Θ", "N", "J", "B", "$"];
pub const SI_BASE_SYMS: [&str; 9] = ["m", "kg", "s", "A", "K", "mol", "cd", "bit", "USD"];

impl DimVec {
    pub const ZERO: Self = Self { e: [0; 9] };
    pub const LENGTH: Self = Self { e: [1, 0, 0, 0, 0, 0, 0, 0, 0] };
    pub const MASS: Self = Self { e: [0, 1, 0, 0, 0, 0, 0, 0, 0] };
    pub const TIME: Self = Self { e: [0, 0, 1, 0, 0, 0, 0, 0, 0] };
    pub const CURRENT: Self = Self { e: [0, 0, 0, 1, 0, 0, 0, 0, 0] };
    pub const TEMP: Self = Self { e: [0, 0, 0, 0, 1, 0, 0, 0, 0] };
    pub const AMOUNT: Self = Self { e: [0, 0, 0, 0, 0, 1, 0, 0, 0] };
    pub const LUMINOUS: Self = Self { e: [0, 0, 0, 0, 0, 0, 1, 0, 0] };
    pub const INFO: Self = Self { e: [0, 0, 0, 0, 0, 0, 0, 1, 0] };
    pub const CURRENCY: Self = Self { e: [0, 0, 0, 0, 0, 0, 0, 0, 1] };

    pub const fn is_zero(self) -> bool {
        let mut i = 0;
        while i < 9 {
            if self.e[i] != 0 {
                return false;
            }
            i += 1;
        }
        true
    }

    pub fn mul(self, rhs: Self, span: Span) -> EvalResult<Self> {
        let mut out = [0i8; 9];
        for i in 0..9 {
            let sum = i16::from(self.e[i]) + i16::from(rhs.e[i]);
            if sum > i16::from(MAX_EXP_DIM) || sum < i16::from(MIN_EXP_DIM) {
                return Err(Diagnostic::overflow(span, "Unit exponent out of supported range"));
            }
            out[i] = sum as i8;
        }
        Ok(Self { e: out })
    }

    pub fn div(self, rhs: Self, span: Span) -> EvalResult<Self> {
        let mut out = [0i8; 9];
        for i in 0..9 {
            let diff = i16::from(self.e[i]) - i16::from(rhs.e[i]);
            if diff > i16::from(MAX_EXP_DIM) || diff < i16::from(MIN_EXP_DIM) {
                return Err(Diagnostic::overflow(span, "Unit exponent out of supported range"));
            }
            out[i] = diff as i8;
        }
        Ok(Self { e: out })
    }

    pub fn pow_int(self, exp: i32, span: Span) -> EvalResult<Self> {
        let mut out = [0i8; 9];
        for i in 0..9 {
            let prod = i64::from(self.e[i]) * i64::from(exp);
            if prod > i64::from(MAX_EXP_DIM) || prod < i64::from(MIN_EXP_DIM) {
                return Err(Diagnostic::overflow(span, "Unit exponent out of supported range"));
            }
            out[i] = prod as i8;
        }
        Ok(Self { e: out })
    }

    pub fn pow_rat(self, num: i32, den: i32, span: Span) -> EvalResult<Self> {
        debug_assert!(den > 0);
        let mut out = [0i8; 9];
        for i in 0..9 {
            let prod = i64::from(self.e[i]) * i64::from(num);
            if prod % i64::from(den) != 0 {
                return Err(Diagnostic::dimension(
                    span,
                    format!(
                        "Cannot take rational power {num}/{den} of dimension [{}]",
                        self.format_si_base(false)
                    ),
                ));
            }
            let q = prod / i64::from(den);
            if q > i64::from(MAX_EXP_DIM) || q < i64::from(MIN_EXP_DIM) {
                return Err(Diagnostic::overflow(span, "Unit exponent out of supported range"));
            }
            out[i] = q as i8;
        }
        Ok(Self { e: out })
    }

    pub fn format_signature(self) -> String {
        let mut parts = Vec::new();
        for i in 0..9 {
            let v = self.e[i];
            if v == 1 {
                parts.push(DIM_NAMES[i].to_string());
            } else if v != 0 {
                parts.push(format!("{}^{v}", DIM_NAMES[i]));
            }
        }
        if parts.is_empty() {
            "1".to_string()
        } else {
            parts.join(" ")
        }
    }

    pub fn format_si_base(self, pretty: bool) -> String {
        let mut num = Vec::new();
        let mut den = Vec::new();
        for i in 0..9 {
            let v = self.e[i];
            if v > 0 {
                num.push(format_unit_power(SI_BASE_SYMS[i], v, pretty));
            } else if v < 0 {
                den.push(format_unit_power(SI_BASE_SYMS[i], -v, pretty));
            }
        }
        let mul = if pretty { "·" } else { "*" };
        match (num.is_empty(), den.is_empty()) {
            (true, true) => "1".to_string(),
            (false, true) => num.join(mul),
            (true, false) => {
                if den.len() == 1 {
                    format!("1/{}", den[0])
                } else {
                    format!("1/({})", den.join(mul))
                }
            }
            (false, false) => {
                if den.len() == 1 {
                    format!("{}/{}", num.join(mul), den[0])
                } else {
                    format!("{}/({})", num.join(mul), den.join(mul))
                }
            }
        }
    }
}

pub fn format_unit_power(sym: &str, exp: i8, pretty: bool) -> String {
    if exp == 1 {
        return sym.to_string();
    }
    if pretty {
        format!("{sym}{}", to_superscript(exp))
    } else {
        format!("{sym}^{exp}")
    }
}

pub fn to_superscript(n: i8) -> String {
    let s = n.to_string();
    let mut out = String::with_capacity(s.len() * 3);
    for ch in s.chars() {
        match ch {
            '-' => out.push('⁻'),
            '0' => out.push('⁰'),
            '1' => out.push('¹'),
            '2' => out.push('²'),
            '3' => out.push('³'),
            '4' => out.push('⁴'),
            '5' => out.push('⁵'),
            '6' => out.push('⁶'),
            '7' => out.push('⁷'),
            '8' => out.push('⁸'),
            '9' => out.push('⁹'),
            _ => out.push(ch),
        }
    }
    out
}
