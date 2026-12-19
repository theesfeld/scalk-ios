#![forbid(unsafe_code)]

//! Exact-rational SI, IEC binary, Imperial, astronomical, and affine temperature units engine.
//! Iterative bounded unit expression parser (`m/s^2`, `(/ J (* mol K))`, `"J/(mol*K)"`) with
//! Unicode round-trip normalization (`² ³ ⁴ ⁻ · Ω μ µ ° Å`).

use std::collections::HashMap;
use std::sync::OnceLock;

use crate::engine::big::{Float, Integer, Rational};

use crate::engine::dim::{DimVec, UnitTag};
use crate::engine::limits::{MAX_UNIT_DEPTH, MAX_UNIT_TOKENS};
use crate::engine::span::{Diagnostic, EvalResult, Span};

#[derive(Debug, Clone, Copy)]
pub struct PrefixDef {
    pub sym: &'static str,
    pub pretty: &'static str,
    pub name: &'static str,
    pub pow10: i32,
    pub pow2: u32, // non-zero for IEC binary prefixes Ki..Ei
}

pub const PREFIX_TABLE: &[PrefixDef] = &[
    PrefixDef { sym: "Q", pretty: "Q", name: "quetta", pow10: 30, pow2: 0 },
    PrefixDef { sym: "R", pretty: "R", name: "ronna", pow10: 27, pow2: 0 },
    PrefixDef { sym: "Y", pretty: "Y", name: "yotta", pow10: 24, pow2: 0 },
    PrefixDef { sym: "Z", pretty: "Z", name: "zetta", pow10: 21, pow2: 0 },
    PrefixDef { sym: "E", pretty: "E", name: "exa", pow10: 18, pow2: 0 },
    PrefixDef { sym: "P", pretty: "P", name: "peta", pow10: 15, pow2: 0 },
    PrefixDef { sym: "T", pretty: "T", name: "tera", pow10: 12, pow2: 0 },
    PrefixDef { sym: "G", pretty: "G", name: "giga", pow10: 9, pow2: 0 },
    PrefixDef { sym: "M", pretty: "M", name: "mega", pow10: 6, pow2: 0 },
    PrefixDef { sym: "k", pretty: "k", name: "kilo", pow10: 3, pow2: 0 },
    PrefixDef { sym: "h", pretty: "h", name: "hecto", pow10: 2, pow2: 0 },
    PrefixDef { sym: "da", pretty: "da", name: "deca", pow10: 1, pow2: 0 },
    PrefixDef { sym: "d", pretty: "d", name: "deci", pow10: -1, pow2: 0 },
    PrefixDef { sym: "c", pretty: "c", name: "centi", pow10: -2, pow2: 0 },
    PrefixDef { sym: "m", pretty: "m", name: "milli", pow10: -3, pow2: 0 },
    PrefixDef { sym: "u", pretty: "μ", name: "micro", pow10: -6, pow2: 0 },
    PrefixDef { sym: "n", pretty: "n", name: "nano", pow10: -9, pow2: 0 },
    PrefixDef { sym: "p", pretty: "p", name: "pico", pow10: -12, pow2: 0 },
    PrefixDef { sym: "f", pretty: "f", name: "femto", pow10: -15, pow2: 0 },
    PrefixDef { sym: "a", pretty: "a", name: "atto", pow10: -18, pow2: 0 },
    PrefixDef { sym: "z", pretty: "z", name: "zepto", pow10: -21, pow2: 0 },
    PrefixDef { sym: "y", pretty: "y", name: "yocto", pow10: -24, pow2: 0 },
    PrefixDef { sym: "r", pretty: "r", name: "ronto", pow10: -27, pow2: 0 },
    PrefixDef { sym: "q", pretty: "q", name: "quecto", pow10: -30, pow2: 0 },
    // IEC Binary Prefixes
    PrefixDef { sym: "Ki", pretty: "Ki", name: "kibi", pow10: 0, pow2: 10 },
    PrefixDef { sym: "Mi", pretty: "Mi", name: "mebi", pow10: 0, pow2: 20 },
    PrefixDef { sym: "Gi", pretty: "Gi", name: "gibi", pow10: 0, pow2: 30 },
    PrefixDef { sym: "Ti", pretty: "Ti", name: "tebi", pow10: 0, pow2: 40 },
    PrefixDef { sym: "Pi", pretty: "Pi", name: "pebi", pow10: 0, pow2: 50 },
    PrefixDef { sym: "Ei", pretty: "Ei", name: "exbi", pow10: 0, pow2: 60 },
];

#[derive(Debug, Clone, Copy)]
pub enum UnitScale {
    /// Exact rational `(num / den) * 10^pow10`
    Rat(i64, i64, i32),
    /// Exact rational parsed from decimal/fraction string (for >64-bit exact SI-2019 factors)
    RatStr(&'static str, &'static str),
    /// Pi-based factor: `(num / den) * pi` (for `rad` <-> `deg` or `pc`)
    PiMul(i64, i64),
    /// Parsec = `648000 / pi * AU`
    Parsec,
}

#[derive(Debug, Clone, Copy)]
pub struct UnitDef {
    pub sym: &'static str,
    pub pretty: &'static str,
    pub name: &'static str,
    pub dim: DimVec,
    pub scale: UnitScale,
    pub tag: UnitTag,
    pub offset: Option<(i64, i64)>, // exact rational offset to K: T_K = (T + off) * scale
    pub prefixable: bool,
    pub binary_prefixable: bool,
}

#[allow(clippy::too_many_arguments)]
const fn d(l: i8, m: i8, t: i8, i: i8, th: i8, n: i8, j: i8, b: i8) -> DimVec {
    DimVec { e: [l, m, t, i, th, n, j, b, 0] }
}

const fn u_curr(sym: &'static str, name: &'static str, scale: UnitScale) -> UnitDef {
    UnitDef {
        sym,
        pretty: sym,
        name,
        dim: DimVec::CURRENCY,
        scale,
        tag: UnitTag::None,
        offset: None,
        prefixable: false,
        binary_prefixable: false,
    }
}

const fn u_si(
    sym: &'static str,
    pretty: &'static str,
    name: &'static str,
    dim: DimVec,
    scale: UnitScale,
    prefixable: bool,
) -> UnitDef {
    UnitDef {
        sym,
        pretty,
        name,
        dim,
        scale,
        tag: UnitTag::None,
        offset: None,
        prefixable,
        binary_prefixable: false,
    }
}

pub const UNIT_TABLE: &[UnitDef] = &[
    // SI Base Units
    u_si("m", "m", "meter", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("g", "g", "gram", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, -3), true),
    u_si("kg", "kg", "kilogram", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), false),
    u_si("s", "s", "second", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("A", "A", "ampere", d(0, 0, 0, 1, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    UnitDef {
        sym: "K", pretty: "K", name: "kelvin", dim: d(0, 0, 0, 0, 1, 0, 0, 0),
        scale: UnitScale::Rat(1, 1, 0), tag: UnitTag::TempAbs, offset: None,
        prefixable: true, binary_prefixable: false,
    },
    u_si("mol", "mol", "mole", d(0, 0, 0, 0, 0, 1, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("cd", "cd", "candela", d(0, 0, 0, 0, 0, 0, 1, 0), UnitScale::Rat(1, 1, 0), true),
    // Information & Data Rate (Dim B)
    UnitDef {
        sym: "bit", pretty: "bit", name: "bit", dim: d(0, 0, 0, 0, 0, 0, 0, 1),
        scale: UnitScale::Rat(1, 1, 0), tag: UnitTag::None, offset: None,
        prefixable: true, binary_prefixable: true,
    },
    UnitDef {
        sym: "B", pretty: "B", name: "byte", dim: d(0, 0, 0, 0, 0, 0, 0, 1),
        scale: UnitScale::Rat(8, 1, 0), tag: UnitTag::None, offset: None,
        prefixable: true, binary_prefixable: true,
    },
    UnitDef {
        sym: "bps", pretty: "bps", name: "bits per second", dim: d(0, 0, -1, 0, 0, 0, 0, 1),
        scale: UnitScale::Rat(1, 1, 0), tag: UnitTag::None, offset: None,
        prefixable: true, binary_prefixable: true,
    },
    UnitDef {
        sym: "Bps", pretty: "Bps", name: "bytes per second", dim: d(0, 0, -1, 0, 0, 0, 0, 1),
        scale: UnitScale::Rat(8, 1, 0), tag: UnitTag::None, offset: None,
        prefixable: true, binary_prefixable: true,
    },
    // SI Derived Units
    u_si("Hz", "Hz", "hertz", d(0, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("N", "N", "newton", d(1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("Pa", "Pa", "pascal", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("J", "J", "joule", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("W", "W", "watt", d(2, 1, -3, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("C", "C", "coulomb", d(0, 0, 1, 1, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("V", "V", "volt", d(2, 1, -3, -1, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("F", "F", "farad", d(-2, -1, 4, 2, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("Ohm", "Ω", "ohm", d(2, 1, -3, -2, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("S", "S", "siemens", d(-2, -1, 3, 2, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("Wb", "Wb", "weber", d(2, 1, -2, -1, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("T", "T", "tesla", d(0, 1, -2, -1, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("H", "H", "henry", d(2, 1, -2, -2, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("lm", "lm", "lumen", d(0, 0, 0, 0, 0, 0, 1, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("lx", "lx", "lux", d(-2, 0, 0, 0, 0, 0, 1, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("Bq", "Bq", "becquerel", d(0, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("Gy", "Gy", "gray", d(2, 0, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("Sv", "Sv", "sievert", d(2, 0, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    u_si("kat", "kat", "katal", d(0, 0, -1, 0, 0, 1, 0, 0), UnitScale::Rat(1, 1, 0), true),
    // Angles
    UnitDef {
        sym: "rad", pretty: "rad", name: "radian", dim: DimVec::ZERO,
        scale: UnitScale::Rat(1, 1, 0), tag: UnitTag::AngleRad, offset: None,
        prefixable: true, binary_prefixable: false,
    },
    UnitDef {
        sym: "sr", pretty: "sr", name: "steradian", dim: DimVec::ZERO,
        scale: UnitScale::Rat(1, 1, 0), tag: UnitTag::SolidAngle, offset: None,
        prefixable: true, binary_prefixable: false,
    },
    UnitDef {
        sym: "deg", pretty: "°", name: "degree", dim: DimVec::ZERO,
        scale: UnitScale::Rat(1, 1, 0), tag: UnitTag::AngleDeg, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "arcmin", pretty: "′", name: "arcminute", dim: DimVec::ZERO,
        scale: UnitScale::Rat(1, 60, 0), tag: UnitTag::AngleDeg, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "arcsec", pretty: "″", name: "arcsecond", dim: DimVec::ZERO,
        scale: UnitScale::Rat(1, 3600, 0), tag: UnitTag::AngleDeg, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "grad", pretty: "grad", name: "gradian", dim: DimVec::ZERO,
        scale: UnitScale::Rat(9, 10, 0), tag: UnitTag::AngleDeg, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "rev", pretty: "rev", name: "revolution", dim: DimVec::ZERO,
        scale: UnitScale::Rat(360, 1, 0), tag: UnitTag::AngleDeg, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    // Affine & Delta Temperatures
    UnitDef {
        sym: "degC", pretty: "°C", name: "degree Celsius", dim: d(0, 0, 0, 0, 1, 0, 0, 0),
        scale: UnitScale::Rat(1, 1, 0), tag: UnitTag::TempAbs, offset: Some((5463, 20)),
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "degF", pretty: "°F", name: "degree Fahrenheit", dim: d(0, 0, 0, 0, 1, 0, 0, 0),
        scale: UnitScale::Rat(5, 9, 0), tag: UnitTag::TempAbs, offset: Some((45967, 100)),
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "degR", pretty: "°R", name: "degree Rankine", dim: d(0, 0, 0, 0, 1, 0, 0, 0),
        scale: UnitScale::Rat(5, 9, 0), tag: UnitTag::TempAbs, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "dK", pretty: "ΔK", name: "kelvin delta", dim: d(0, 0, 0, 0, 1, 0, 0, 0),
        scale: UnitScale::Rat(1, 1, 0), tag: UnitTag::TempDelta, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "dC", pretty: "Δ°C", name: "Celsius delta", dim: d(0, 0, 0, 0, 1, 0, 0, 0),
        scale: UnitScale::Rat(1, 1, 0), tag: UnitTag::TempDelta, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "dF", pretty: "Δ°F", name: "Fahrenheit delta", dim: d(0, 0, 0, 0, 1, 0, 0, 0),
        scale: UnitScale::Rat(5, 9, 0), tag: UnitTag::TempDelta, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    UnitDef {
        sym: "dR", pretty: "Δ°R", name: "Rankine delta", dim: d(0, 0, 0, 0, 1, 0, 0, 0),
        scale: UnitScale::Rat(5, 9, 0), tag: UnitTag::TempDelta, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    // Length (Imperial / Astro / Microscopic / Surveying)
    u_si("in", "in", "inch", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(254, 10_000, 0), false),
    u_si("ft", "ft", "foot", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(3048, 10_000, 0), false),
    u_si("yd", "yd", "yard", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(9144, 10_000, 0), false),
    u_si("mi", "mi", "mile", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(1_609_344, 1_000, 0), false),
    u_si("nmi", "nmi", "nautical mile", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(1852, 1, 0), false),
    u_si("mil", "mil", "thou / mil", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(254, 10_000_000, 0), false),
    u_si("fathom", "ftm", "fathom (6 ft)", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(18_288, 10_000, 0), false),
    u_si("rod", "rod", "rod (16.5 ft)", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(50_292, 10_000, 0), false),
    u_si("chain", "ch", "chain (66 ft)", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(201_168, 10_000, 0), false),
    u_si("furlong", "fur", "furlong (660 ft)", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(2_011_680, 10_000, 0), false),
    u_si("angstrom", "Å", "angstrom", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, -10), false),
    u_si("au", "au", "astronomical unit", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(149_597_870_700, 1, 0), false),
    u_si("ly", "ly", "light-year", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(9_460_730_472_580_800, 1, 0), false),
    u_si("pc", "pc", "parsec", d(1, 0, 0, 0, 0, 0, 0, 0), UnitScale::Parsec, true),
    // Area & Volume
    u_si("ha", "ha", "hectare", d(2, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(10_000, 1, 0), false),
    u_si("acre", "acre", "acre", d(2, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(40_468_564_224, 10_000_000, 0), false),
    u_si("barn", "b", "barn (10^-28 m^2)", d(2, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, -28), true),
    u_si("L", "L", "liter", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, -3), true),
    u_si("gal", "gal", "US gallon", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(3_785_411_784, 1_000_000_000_000, 0), false),
    u_si("qt", "qt", "US quart", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(946_352_946, 1_000_000_000_000, 0), false),
    u_si("pt", "pt", "US pint", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(473_176_473, 1_000_000_000_000, 0), false),
    u_si("cup", "cup", "US cup", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(2_365_882_365, 10_000_000_000_000, 0), false),
    u_si("floz", "fl oz", "US fluid ounce", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(295_735_295_625, 10_000_000_000_000_000, 0), false),
    u_si("tbsp", "tbsp", "US tablespoon", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::RatStr("1478676478125", "100000000000000000"), false),
    u_si("tsp", "tsp", "US teaspoon", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::RatStr("492892159375", "100000000000000000"), false),
    u_si("ukgal", "ukgal", "Imperial gallon", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(454_609, 100_000_000, 0), false),
    u_si("ukpt", "ukpt", "Imperial pint", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(454_609, 800_000_000, 0), false),
    u_si("ukfloz", "ukfloz", "Imperial fluid ounce", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(454_609, 16_000_000_000, 0), false),
    u_si("bbl", "bbl", "oil barrel", d(3, 0, 0, 0, 0, 0, 0, 0), UnitScale::Rat(158_987_294_928, 1_000_000_000_000, 0), false),
    // Mass
    u_si("t", "t", "metric tonne", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(1_000, 1, 0), false),
    u_si("lb", "lb", "pound", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(45_359_237, 100_000_000, 0), false),
    u_si("oz", "oz", "ounce", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(45_359_237, 1_600_000_000, 0), false),
    u_si("ozt", "ozt", "troy ounce", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(311_034_768, 10_000_000_000, 0), false),
    u_si("st", "st", "stone (14 lb)", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(635_029_318, 100_000_000, 0), false),
    u_si("slug", "slug", "slug (lbf*s^2/ft)", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::RatStr("444822161526050", "30480000000000"), false),
    u_si("gr", "gr", "grain", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(6_479_891, 100_000_000_000, 0), false),
    u_si("ct", "ct", "metric carat", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(2, 10_000, 0), false),
    u_si("ton", "ton", "US short ton (2000 lb)", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(90_718_474, 100_000, 0), false),
    u_si("longton", "longton", "Imperial long ton (2240 lb)", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::Rat(10_160_469_088, 10_000_000, 0), false),
    u_si("Da", "Da", "dalton / amu", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::RatStr("166053906892", "100000000000000000000000000000000000000"), true),
    u_si("amu", "u", "atomic mass unit", d(0, 1, 0, 0, 0, 0, 0, 0), UnitScale::RatStr("166053906892", "100000000000000000000000000000000000000"), false),
    // Time, Speed & Acceleration
    u_si("min", "min", "minute", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(60, 1, 0), false),
    u_si("h", "h", "hour", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(3600, 1, 0), false),
    u_si("day", "day", "day", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(86_400, 1, 0), false),
    u_si("wk", "wk", "week", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(604_800, 1, 0), false),
    u_si("fortnight", "fortnight", "fortnight (14 days)", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(1_209_600, 1, 0), false),
    u_si("mo", "mo", "mean Julian month", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(2_629_800, 1, 0), false),
    u_si("yr", "yr", "Julian year", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(31_557_600, 1, 0), false),
    u_si("decade", "decade", "decade (10 yr)", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(315_576_000, 1, 0), false),
    u_si("century", "century", "century (100 yr)", d(0, 0, 1, 0, 0, 0, 0, 0), UnitScale::Rat(3_155_760_000, 1, 0), false),
    u_si("mph", "mph", "miles per hour", d(1, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1_609_344, 3_600_000, 0), false),
    u_si("kph", "km/h", "km per hour", d(1, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1_000, 3_600, 0), false),
    u_si("fpm", "fpm", "feet per minute", d(1, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(3048, 600_000, 0), false),
    u_si("fps", "fps", "feet per second", d(1, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(3048, 10_000, 0), false),
    u_si("ipm", "ipm", "inches per minute", d(1, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(254, 600_000, 0), false),
    u_si("ips", "ips", "inches per second", d(1, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(254, 10_000, 0), false),
    u_si("knot", "kn", "knot", d(1, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1852, 3600, 0), false),
    u_si("mach", "Mach", "Mach (ISA sea level 340.29 m/s)", d(1, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(34_029, 100, 0), false),
    u_si("c0", "c", "speed of light", d(1, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(299_792_458, 1, 0), false),
    u_si("rpm", "rpm", "revolutions per minute", d(0, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1, 60, 0), false),
    u_si("g0", "g₀", "standard gravity (9.80665 m/s^2)", d(1, 0, -2, 0, 0, 0, 0, 0), UnitScale::Rat(980_665, 100_000, 0), false),
    u_si("Gal", "Gal", "gal (0.01 m/s^2)", d(1, 0, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 100, 0), true),
    // Volumetric Flow Rates
    u_si("cfm", "cfm", "cubic feet per minute", d(3, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(28_316_846_592, 60_000_000_000_000, 0), false),
    u_si("cfs", "cfs", "cubic feet per second", d(3, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(28_316_846_592, 1_000_000_000_000, 0), false),
    u_si("gpm", "gpm", "US gallons per minute", d(3, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(3_785_411_784, 60_000_000_000_000, 0), false),
    u_si("gph", "gph", "US gallons per hour", d(3, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(3_785_411_784, 3_600_000_000_000_000, 0), false),
    u_si("lpm", "L/min", "liters per minute", d(3, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1, 60_000, 0), false),
    u_si("lps", "L/s", "liters per second", d(3, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1_000, 0), false),
    // Force, Pressure, Energy, Power, Viscosity & EM
    u_si("lbf", "lbf", "pound-force", d(1, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("44482216152605", "10000000000000"), false),
    u_si("ozf", "ozf", "ounce-force", d(1, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("44482216152605", "160000000000000"), false),
    u_si("kip", "kip", "kilopound-force (1000 lbf)", d(1, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("44482216152605", "10000000000"), false),
    u_si("kgf", "kgf", "kilogram-force", d(1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(980_665, 100_000, 0), false),
    u_si("gf", "gf", "gram-force", d(1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(980_665, 100_000_000, 0), false),
    u_si("pdl", "pdl", "poundal (lb*ft/s^2)", d(1, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("138254954376", "1000000000000"), false),
    u_si("dyne", "dyn", "dyne", d(1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, -5), false),
    u_si("atm", "atm", "standard atmosphere", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(101_325, 1, 0), false),
    u_si("bar", "bar", "bar", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(100_000, 1, 0), true),
    u_si("psi", "psi", "pounds per sq inch", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("444822161526050000000", "64516000000000000"), false),
    u_si("ksi", "ksi", "kilopounds per sq inch", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("444822161526050000000000", "64516000000000000"), false),
    u_si("Torr", "Torr", "torr", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(101_325, 760, 0), false),
    u_si("mmHg", "mmHg", "mm of mercury", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(133_322_387_415, 1_000_000_000, 0), false),
    u_si("inHg", "inHg", "inch of mercury", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("3386388640341", "1000000000"), false),
    u_si("inH2O", "inH₂O", "inch of water column", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(24_908_891, 100_000, 0), false),
    u_si("mmH2O", "mmH₂O", "mm of water column", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(980_665, 100_000, 0), false),
    u_si("ftH2O", "ftH₂O", "foot of water column", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(298_906_692, 100_000, 0), false),
    u_si("barye", "Ba", "barye (0.1 Pa)", d(-1, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 10, 0), false),
    u_si("eV", "eV", "electronvolt", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("1602176634", "10000000000000000000000000000"), true),
    u_si("erg", "erg", "erg", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, -7), false),
    u_si("cal", "cal", "thermochemical calorie", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(4184, 1_000, 0), true),
    u_si("kcal", "kcal", "kilocalorie", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(4184, 1, 0), false),
    u_si("Cal", "Cal", "food Calorie (kcal)", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(4184, 1, 0), false),
    u_si("BTU", "BTU", "British thermal unit (IT)", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("105505585262", "100000000"), false),
    u_si("therm", "therm", "therm (100000 BTU)", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::RatStr("10550558526200000", "100000000"), false),
    u_si("Wh", "Wh", "watt-hour", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(3600, 1, 0), true),
    u_si("kWh", "kWh", "kilowatt-hour", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(3_600_000, 1, 0), false),
    u_si("Nm", "N·m", "newton-meter", d(2, 1, -2, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), false),
    u_si("hp", "hp", "mechanical horsepower", d(2, 1, -3, 0, 0, 0, 0, 0), UnitScale::RatStr("74569987158227022", "100000000000000"), false),
    u_si("PS", "PS", "metric horsepower", d(2, 1, -3, 0, 0, 0, 0, 0), UnitScale::Rat(73_549_875, 100_000, 0), false),
    u_si("TR", "TR", "ton of refrigeration (12000 BTU/h)", d(2, 1, -3, 0, 0, 0, 0, 0), UnitScale::RatStr("1055055852620000", "300000000000"), false),
    u_si("VA", "VA", "volt-ampere", d(2, 1, -3, 0, 0, 0, 0, 0), UnitScale::Rat(1, 1, 0), true),
    UnitDef {
        sym: "dBm", pretty: "dBm", name: "decibel-milliwatt", dim: d(2, 1, -3, 0, 0, 0, 0, 0),
        scale: UnitScale::Rat(1, 1, -3), tag: UnitTag::PowerDbm, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    // Fuel Economy & Consumption
    u_si("mpg", "mpg", "miles per US gallon", d(-2, 0, 0, 0, 0, 0, 0, 0), UnitScale::RatStr("1609344000000000", "3785411784"), false),
    UnitDef {
        sym: "L/100km", pretty: "L/100km", name: "liters per 100 km", dim: d(2, 0, 0, 0, 0, 0, 0, 0),
        scale: UnitScale::Rat(1, 1, -8), tag: UnitTag::FuelConsumption, offset: None,
        prefixable: false, binary_prefixable: false,
    },
    u_si("P", "P", "poise (0.1 Pa*s)", d(-1, 1, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1, 10, 0), true),
    u_si("St", "St", "stokes (10^-4 m^2/s)", d(2, 0, -1, 0, 0, 0, 0, 0), UnitScale::Rat(1, 10_000, 0), true),
    u_si("G", "G", "gauss (10^-4 T)", d(0, 1, -2, -1, 0, 0, 0, 0), UnitScale::Rat(1, 10_000, 0), true),
    u_si("Mx", "Mx", "maxwell (10^-8 Wb)", d(2, 1, -2, -1, 0, 0, 0, 0), UnitScale::Rat(1, 1, -8), false),
    u_si("Ah", "Ah", "ampere-hour (3600 C)", d(0, 0, 1, 1, 0, 0, 0, 0), UnitScale::Rat(3600, 1, 0), true),
    // Dimensionless ratios
    u_si("pct", "%", "percent", DimVec::ZERO, UnitScale::Rat(1, 100, 0), false),
    u_si("ppm", "ppm", "parts per million", DimVec::ZERO, UnitScale::Rat(1, 1, -6), false),
    u_si("ppb", "ppb", "parts per billion", DimVec::ZERO, UnitScale::Rat(1, 1, -9), false),
    // Offline-First Currencies (30 ISO 4217 codes; USD canonical base = 1.0, live-overridable via FFI)
    u_curr("USD", "US dollar", UnitScale::Rat(1, 1, 0)),
    u_curr("EUR", "euro", UnitScale::Rat(100, 92, 0)),
    u_curr("GBP", "British pound", UnitScale::Rat(100, 79, 0)),
    u_curr("JPY", "Japanese yen", UnitScale::Rat(1, 150, 0)),
    u_curr("CAD", "Canadian dollar", UnitScale::Rat(100, 136, 0)),
    u_curr("CHF", "Swiss franc", UnitScale::Rat(100, 88, 0)),
    u_curr("AUD", "Australian dollar", UnitScale::Rat(100, 153, 0)),
    u_curr("NZD", "New Zealand dollar", UnitScale::Rat(100, 166, 0)),
    u_curr("CNY", "Chinese yuan", UnitScale::Rat(100, 724, 0)),
    u_curr("HKD", "Hong Kong dollar", UnitScale::Rat(100, 782, 0)),
    u_curr("SGD", "Singapore dollar", UnitScale::Rat(100, 134, 0)),
    u_curr("SEK", "Swedish krona", UnitScale::Rat(100, 1050, 0)),
    u_curr("NOK", "Norwegian krone", UnitScale::Rat(100, 1075, 0)),
    u_curr("DKK", "Danish krone", UnitScale::Rat(100, 687, 0)),
    u_curr("MXN", "Mexican peso", UnitScale::Rat(100, 1720, 0)),
    u_curr("BRL", "Brazilian real", UnitScale::Rat(100, 515, 0)),
    u_curr("INR", "Indian rupee", UnitScale::Rat(100, 8350, 0)),
    u_curr("KRW", "South Korean won", UnitScale::Rat(1, 1360, 0)),
    u_curr("PLN", "Polish zloty", UnitScale::Rat(100, 398, 0)),
    u_curr("CZK", "Czech koruna", UnitScale::Rat(100, 2320, 0)),
    u_curr("ZAR", "South African rand", UnitScale::Rat(100, 1850, 0)),
    u_curr("TRY", "Turkish lira", UnitScale::Rat(100, 3250, 0)),
    u_curr("ILS", "Israeli new shekel", UnitScale::Rat(100, 370, 0)),
    u_curr("AED", "UAE dirham", UnitScale::Rat(10_000, 36_725, 0)),
    u_curr("SAR", "Saudi riyal", UnitScale::Rat(100, 375, 0)),
    u_curr("THB", "Thai baht", UnitScale::Rat(100, 3620, 0)),
    u_curr("TWD", "New Taiwan dollar", UnitScale::Rat(100, 3210, 0)),
    u_curr("PHP", "Philippine peso", UnitScale::Rat(100, 5750, 0)),
    u_curr("IDR", "Indonesian rupiah", UnitScale::Rat(1, 16_000, 0)),
    u_curr("MYR", "Malaysian ringgit", UnitScale::Rat(100, 470, 0)),
];

/// Parsed unit factor (either exact rational or irrational MPFR factor for `pc`/`rad`-`deg`).
#[derive(Debug, Clone)]
pub enum ScaleVal {
    Exact(Rational),
    Inexact(Float),
}

impl ScaleVal {
    pub fn one() -> Self {
        Self::Exact(Rational::from(1))
    }

    #[must_use]
    pub fn mul(&self, rhs: &Self, prec: u32) -> Self {
        match (self, rhs) {
            (Self::Exact(a), Self::Exact(b)) => Self::Exact(Rational::from(a * b)),
            (a, b) => Self::Inexact(a.to_float(prec) * b.to_float(prec)),
        }
    }

    #[must_use]
    pub fn div(&self, rhs: &Self, prec: u32) -> Self {
        match (self, rhs) {
            (Self::Exact(a), Self::Exact(b)) => Self::Exact(Rational::from(a / b)),
            (a, b) => Self::Inexact(a.to_float(prec) / b.to_float(prec)),
        }
    }

    #[must_use]
    pub fn pow_int(&self, exp: i32, _prec: u32) -> Self {
        match self {
            Self::Exact(a) => {
                if exp >= 0 {
                    let p = exp as u32;
                    let n = a.numer().clone();
                    let d = a.denom().clone();
                    let num_p = pow_int_u32(n, p);
                    let den_p = pow_int_u32(d, p);
                    Self::Exact(Rational::from((num_p, den_p)))
                } else {
                    let p = exp.unsigned_abs();
                    let n = a.numer().clone();
                    let d = a.denom().clone();
                    let num_p = pow_int_u32(d, p);
                    let den_p = pow_int_u32(n, p);
                    Self::Exact(Rational::from((num_p, den_p)))
                }
            }
            Self::Inexact(f) => Self::Inexact(crate::engine::big::ops::Pow::pow(f.clone(), exp)),
        }
    }

    pub fn to_float(&self, prec: u32) -> Float {
        match self {
            Self::Exact(r) => Float::with_val(prec, r),
            Self::Inexact(f) => Float::with_val(prec, f),
        }
    }
}

fn pow_int_u32(mut base: Integer, mut exp: u32) -> Integer {
    let mut acc = Integer::from(1);
    while exp > 0 {
        if (exp & 1) == 1 {
            acc *= &base;
        }
        exp >>= 1;
        if exp > 0 {
            let sq = Integer::from(&base * &base);
            base = sq;
        }
    }
    acc
}

fn pow10_rat(exp: i32) -> Rational {
    let p = pow_int_u32(Integer::from(10), exp.unsigned_abs());
    if exp >= 0 {
        Rational::from(p)
    } else {
        Rational::from((Integer::from(1), p))
    }
}

#[derive(Debug, Clone)]
pub struct ParsedUnit {
    pub dim: DimVec,
    pub scale: ScaleVal,
    pub tag: UnitTag,
    pub offset: Option<Rational>,
    pub ascii_label: String,
    pub pretty_label: String,
}

/// Normalize Unicode unit syntax (`² ³ ⁴ ⁻ · Ω μ µ ° Å`) into ASCII parseable unit expression.
pub fn normalize_unit_str(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len() + 8);
    let chars: Vec<char> = raw.chars().collect();
    let mut idx = 0;
    while idx < chars.len() {
        let ch = chars[idx];
        match ch {
            'Ω' | 'Ω' => out.push_str("Ohm"),
            'μ' | 'µ' => out.push('u'),
            'Å' | 'Å' => out.push_str("angstrom"),
            '·' | '×' => out.push('*'),
            '%' => out.push_str("pct"),
            '°' => {
                if idx + 1 < chars.len() && matches!(chars[idx + 1], 'C' | 'F' | 'R') {
                    out.push_str("deg");
                    out.push(chars[idx + 1]);
                    idx += 1;
                } else {
                    out.push_str("deg");
                }
            }
            'Δ' => {
                if idx + 1 < chars.len() && chars[idx + 1] == '°' && idx + 2 < chars.len() {
                    out.push('d');
                    out.push(chars[idx + 2]);
                    idx += 2;
                } else if idx + 1 < chars.len() && matches!(chars[idx + 1], 'K' | 'C' | 'F' | 'R') {
                    out.push('d');
                    out.push(chars[idx + 1]);
                    idx += 1;
                } else {
                    out.push('d');
                }
            }
            '⁻' | '⁰' | '¹' | '²' | '³' | '⁴' | '⁵' | '⁶' | '⁷' | '⁸' | '⁹' => {
                out.push('^');
                while idx < chars.len() {
                    let mapped = match chars[idx] {
                        '⁻' => Some('-'),
                        '⁰' => Some('0'),
                        '¹' => Some('1'),
                        '²' => Some('2'),
                        '³' => Some('3'),
                        '⁴' => Some('4'),
                        '⁵' => Some('5'),
                        '⁶' => Some('6'),
                        '⁷' => Some('7'),
                        '⁸' => Some('8'),
                        '⁹' => Some('9'),
                        _ => None,
                    };
                    if let Some(m) = mapped {
                        out.push(m);
                        idx += 1;
                    } else {
                        break;
                    }
                }
                continue;
            }
            _ => out.push(ch),
        }
        idx += 1;
    }
    out
}

static UNIT_BY_SYM: OnceLock<HashMap<&'static str, &'static UnitDef>> = OnceLock::new();

fn unit_table_map() -> &'static HashMap<&'static str, &'static UnitDef> {
    UNIT_BY_SYM.get_or_init(|| {
        let mut map = HashMap::with_capacity(UNIT_TABLE.len() * 2);
        for u in UNIT_TABLE {
            map.entry(u.sym).or_insert(u);
        }
        map
    })
}

/// Look up a single unit token (custom session units, then O(1) exact table match, then prefix splitting).
fn lookup_atom_unit_inner<S: std::hash::BuildHasher, S2: std::hash::BuildHasher>(
    tok: &str,
    custom: Option<&HashMap<String, ParsedUnit, S>>,
    fx_rates: Option<&HashMap<String, f64, S2>>,
    prec: u32,
    span: Span,
    allow_alias: bool,
) -> EvalResult<ParsedUnit> {
    if tok == "1" {
        return Ok(ParsedUnit {
            dim: DimVec::ZERO,
            scale: ScaleVal::one(),
            tag: UnitTag::None,
            offset: None,
            ascii_label: "1".to_string(),
            pretty_label: "1".to_string(),
        });
    }
    if tok == "kkg" {
        return Err(Diagnostic::dimension(span, "Double-prefixed unit 'kkg' is invalid; use 't' or 'Mg'"));
    }

    // 0. Session custom units defined via `(defunit ...)`
    if let Some(cu) = custom.and_then(|m| m.get(tok)) {
        return Ok(cu.clone());
    }

    let table = unit_table_map();

    // 1. O(1) Exact lookup first (`min` = minute, `pc` = parsec, `Pa` = pascal, `kg` = kilogram, `Nm` = N·m, `L/100km`, currencies)
    if let Some(u) = table.get(tok) {
        return Ok(unit_def_to_parsed(u, None, fx_rates, prec));
    }

    // 2. Prefix + base lookup in O(1) per matching prefix (2-char prefixes like `da`, `Ki`..`Ei`, then 1-char)
    for pref in PREFIX_TABLE {
        if let Some(rest) = tok.strip_prefix(pref.sym)
            && !rest.is_empty()
        {
            // Support lowercase liter `ml`, `cl`, `dl`, `ul`, `kl` without duplicating `l` in UNIT_TABLE
            let base_key = if rest == "l" { "L" } else { rest };
            if let Some(u) = table.get(base_key) {
                let ok = if pref.pow2 > 0 { u.binary_prefixable } else { u.prefixable };
                if ok {
                    return Ok(unit_def_to_parsed(u, Some(pref), fx_rates, prec));
                }
            }
        }
    }

    // 3. Friendly compound aliases & case-insensitive English unit names / plurals
    if allow_alias && let Some(canon) = lookup_alias_expr(tok) {
        let mut parsed = parse_unit_expr_inner(canon, custom, fx_rates, prec, span, false)?;
        // Keep clean display label (use canonical pretty label for English words, or user shorthand for e.g. `sqft`/`psf`)
        if is_compact_shorthand_alias(tok) {
            parsed.ascii_label = tok.to_string();
            parsed.pretty_label = prettify_unit_label(tok);
        }
        return Ok(parsed);
    }

    Err(Diagnostic::dimension(span, format!("Unknown unit '{tok}'")))
}

fn is_compact_shorthand_alias(tok: &str) -> bool {
    matches!(
        tok,
        "mps" | "mpm" | "kmh" | "kn" | "kt" | "kts" | "scfm" | "sqft" | "sqin" | "sqyd" | "sqmi"
        | "sqm" | "sqcm" | "sqmm" | "sqkm" | "cuft" | "cuin" | "cuyd" | "cum" | "cc" | "psf"
        | "inWC" | "BTUh" | "ftlb" | "inlb" | "Nm" | "rps" | "cpm" | "bpm"
    )
}

/// Map common compound shorthands and English unit names/plurals to canonical unit expressions.
fn lookup_alias_expr(tok: &str) -> Option<&'static str> {
    // Case-sensitive shorthands that would otherwise collide with SI prefixes (e.g. `Nm` vs `nm`)
    match tok {
        "Nm" => return Some("N*m"),
        "Lpm" => return Some("L/min"),
        "Lps" => return Some("L/s"),
        "Tbsp" => return Some("tbsp"),
        "inWC" => return Some("inH2O"),
        "BTUh" => return Some("BTU/h"),
        _ => {}
    }
    let lower = tok.to_ascii_lowercase();
    match lower.as_str() {
        // Speed & rate aliases
        "mps" => Some("m/s"),
        "mpm" => Some("m/min"),
        "kmh" => Some("km/h"),
        "kn" | "kt" | "kts" | "knots" => Some("knot"),
        "l/100km" => Some("L/100km"),
        "dbm" => Some("dBm"),
        "va" => Some("VA"),
        "kva" => Some("kVA"),
        "mva" => Some("MVA"),
        "scfm" => Some("cfm"),
        "rps" | "hertz" => Some("Hz"),
        "cpm" | "bpm" => Some("rpm"),
        "gn" => Some("g0"),
        // Area & volume shorthands
        "sqft" | "ft2" => Some("ft^2"),
        "sqin" | "in2" => Some("in^2"),
        "sqyd" | "yd2" => Some("yd^2"),
        "sqmi" | "mi2" => Some("mi^2"),
        "sqm" | "m2" => Some("m^2"),
        "sqcm" | "cm2" => Some("cm^2"),
        "sqmm" | "mm2" => Some("mm^2"),
        "sqkm" | "km2" => Some("km^2"),
        "cuft" | "ft3" => Some("ft^3"),
        "cuin" | "in3" => Some("in^3"),
        "cuyd" | "yd3" => Some("yd^3"),
        "cum" | "m3" => Some("m^3"),
        "cc" | "cm3" => Some("cm^3"),
        "mm3" => Some("mm^3"),
        "km3" => Some("km^3"),
        "fl_oz" => Some("floz"),
        "impgal" => Some("ukgal"),
        "imppt" => Some("ukpt"),
        // Pressure, torque, power & HVAC shorthands
        "psf" => Some("lbf/ft^2"),
        "inwc" | "inh2o" => Some("inH2O"),
        "inhg" => Some("inHg"),
        "mmhg" => Some("mmHg"),
        "mmh2o" => Some("mmH2O"),
        "fth2o" => Some("ftH2O"),
        "torr" => Some("Torr"),
        "btu" => Some("BTU"),
        "btuh" => Some("BTU/h"),
        "ftlb" | "ftlbf" => Some("ft*lbf"),
        "inlb" | "inlbf" => Some("in*lbf"),
        "ton_ref" => Some("TR"),
        "hp_metric" => Some("PS"),
        "kwh" => Some("kWh"),
        "mwh" => Some("MWh"),
        "gwh" => Some("GWh"),
        "wh" => Some("Wh"),
        "mah" => Some("mAh"),
        "ah" => Some("Ah"),
        "ev" | "electronvolt" | "electronvolts" => Some("eV"),
        "kev" => Some("keV"),
        "mev" => Some("MeV"),
        "gev" => Some("GeV"),
        "tev" => Some("TeV"),
        // English length names & plurals
        "meter" | "meters" | "metre" | "metres" => Some("m"),
        "kilometer" | "kilometers" | "kilometre" | "kilometres" => Some("km"),
        "centimeter" | "centimeters" | "centimetre" | "centimetres" => Some("cm"),
        "millimeter" | "millimeters" | "millimetre" | "millimetres" => Some("mm"),
        "micrometer" | "micrometers" | "micrometre" | "micrometres" | "micron" | "microns" => Some("um"),
        "nanometer" | "nanometers" | "nanometre" | "nanometres" => Some("nm"),
        "picometer" | "picometers" => Some("pm"),
        "foot" | "feet" => Some("ft"),
        "inch" | "inches" => Some("in"),
        "yard" | "yards" => Some("yd"),
        "mile" | "miles" => Some("mi"),
        "nautical_mile" | "nautical_miles" => Some("nmi"),
        "thou" => Some("mil"),
        "fathoms" => Some("fathom"),
        "furlongs" => Some("furlong"),
        "chains" => Some("chain"),
        "rods" => Some("rod"),
        "lightyear" | "lightyears" | "light_year" | "light_years" => Some("ly"),
        "parsec" | "parsecs" => Some("pc"),
        "angstroms" => Some("angstrom"),
        // English area & volume names
        "acre" | "acres" => Some("acre"),
        "hectare" | "hectares" => Some("ha"),
        "l" | "liter" | "liters" | "litre" | "litres" => Some("L"),
        "milliliter" | "milliliters" | "millilitre" | "millilitres" => Some("mL"),
        "gallon" | "gallons" => Some("gal"),
        "quart" | "quarts" => Some("qt"),
        "pint" | "pints" => Some("pt"),
        "cups" => Some("cup"),
        "tablespoon" | "tablespoons" => Some("tbsp"),
        "teaspoon" | "teaspoons" => Some("tsp"),
        "barrel" | "barrels" => Some("bbl"),
        // English mass names
        "gram" | "grams" => Some("g"),
        "kilogram" | "kilograms" | "kilo" | "kilos" => Some("kg"),
        "milligram" | "milligrams" => Some("mg"),
        "microgram" | "micrograms" => Some("ug"),
        "pound" | "pounds" | "lbs" | "lbm" => Some("lb"),
        "ounce" | "ounces" => Some("oz"),
        "stone" | "stones" => Some("st"),
        "slugs" => Some("slug"),
        "grain" | "grains" => Some("gr"),
        "carat" | "carats" => Some("ct"),
        "tons" | "shortton" => Some("ton"),
        "tonne" | "tonnes" | "metric_ton" | "metric_tons" => Some("t"),
        "ukton" | "longtons" => Some("longton"),
        // English time names
        "sec" | "secs" | "second" | "seconds" => Some("s"),
        "msec" | "millisecond" | "milliseconds" => Some("ms"),
        "usec" | "microsecond" | "microseconds" => Some("us"),
        "nsec" | "nanosecond" | "nanoseconds" => Some("ns"),
        "mins" | "minute" | "minutes" => Some("min"),
        "hr" | "hrs" | "hour" | "hours" => Some("h"),
        "d" | "days" => Some("day"),
        "wks" | "week" | "weeks" => Some("wk"),
        "month" | "months" => Some("mo"),
        "yrs" | "year" | "years" => Some("yr"),
        "decades" => Some("decade"),
        "centuries" => Some("century"),
        // Temperature & angles
        "celsius" | "degc" => Some("degC"),
        "fahrenheit" | "degf" => Some("degF"),
        "kelvin" => Some("K"),
        "rankine" | "degr" => Some("degR"),
        "degree" | "degrees" => Some("deg"),
        "radian" | "radians" => Some("rad"),
        "arcminute" | "arcminutes" => Some("arcmin"),
        "arcsecond" | "arcseconds" => Some("arcsec"),
        "gradian" | "gradians" => Some("grad"),
        "revolution" | "revolutions" | "turn" | "turns" => Some("rev"),
        // Mechanics, thermo, EM, computing
        "newton" | "newtons" => Some("N"),
        "kilonewton" | "kilonewtons" => Some("kN"),
        "pascal" | "pascals" => Some("Pa"),
        "kilopascal" | "kilopascals" => Some("kPa"),
        "megapascal" | "megapascals" => Some("MPa"),
        "gigapascal" | "gigapascals" => Some("GPa"),
        "bars" => Some("bar"),
        "millibar" | "millibars" => Some("mbar"),
        "atmosphere" | "atmospheres" => Some("atm"),
        "joule" | "joules" => Some("J"),
        "kilojoule" | "kilojoules" => Some("kJ"),
        "megajoule" | "megajoules" => Some("MJ"),
        "watt" | "watts" => Some("W"),
        "kilowatt" | "kilowatts" => Some("kW"),
        "megawatt" | "megawatts" => Some("MW"),
        "gigawatt" | "gigawatts" => Some("GW"),
        "milliwatt" | "milliwatts" => Some("mW"),
        "horsepower" => Some("hp"),
        "calorie" | "calories" => Some("cal"),
        "kilocalorie" | "kilocalories" => Some("kcal"),
        "volt" | "volts" => Some("V"),
        "millivolt" | "millivolts" => Some("mV"),
        "kilovolt" | "kilovolts" => Some("kV"),
        "amp" | "amps" | "ampere" | "amperes" => Some("A"),
        "milliamp" | "milliamps" => Some("mA"),
        "ohm" | "ohms" => Some("Ohm"),
        "kilohm" | "kiloohm" | "kilohms" => Some("kOhm"),
        "megohm" | "megaohm" | "megohms" => Some("MOhm"),
        "farad" | "farads" => Some("F"),
        "henry" | "henries" => Some("H"),
        "coulomb" | "coulombs" => Some("C"),
        "tesla" | "teslas" => Some("T"),
        "weber" | "webers" => Some("Wb"),
        "siemens" => Some("S"),
        "kilohertz" => Some("kHz"),
        "megahertz" => Some("MHz"),
        "gigahertz" => Some("GHz"),
        "bits" => Some("bit"),
        "byte" | "bytes" => Some("B"),
        "kilobyte" | "kilobytes" => Some("kB"),
        "megabyte" | "megabytes" => Some("MB"),
        "gigabyte" | "gigabytes" => Some("GB"),
        "terabyte" | "terabytes" => Some("TB"),
        "kibibyte" | "kibibytes" => Some("KiB"),
        "mebibyte" | "mebibytes" => Some("MiB"),
        "gibibyte" | "gibibytes" => Some("GiB"),
        "tebibyte" | "tebibytes" => Some("TiB"),
        "percent" => Some("pct"),
        "mole" | "moles" => Some("mol"),
        "candela" | "candelas" => Some("cd"),
        "lumen" | "lumens" => Some("lm"),
        "lux" => Some("lx"),
        "poise" => Some("P"),
        "centipoise" => Some("cP"),
        "stokes" => Some("St"),
        "centistokes" => Some("cSt"),
        "gauss" => Some("G"),
        "maxwell" | "maxwells" => Some("Mx"),
        "mach" => Some("mach"),
        // Case-insensitive ISO currency codes
        "usd" | "dollar" | "dollars" => Some("USD"),
        "eur" | "euro" | "euros" => Some("EUR"),
        "gbp" => Some("GBP"),
        "jpy" | "yen" => Some("JPY"),
        "cad" => Some("CAD"),
        "chf" => Some("CHF"),
        "aud" => Some("AUD"),
        "nzd" => Some("NZD"),
        "cny" => Some("CNY"),
        "hkd" => Some("HKD"),
        "sgd" => Some("SGD"),
        "sek" => Some("SEK"),
        "nok" => Some("NOK"),
        "dkk" => Some("DKK"),
        "mxn" => Some("MXN"),
        "brl" => Some("BRL"),
        "inr" => Some("INR"),
        "krw" => Some("KRW"),
        "pln" => Some("PLN"),
        "czk" => Some("CZK"),
        "zar" => Some("ZAR"),
        "try" => Some("TRY"),
        "ils" => Some("ILS"),
        "aed" => Some("AED"),
        "sar" => Some("SAR"),
        "thb" => Some("THB"),
        "twd" => Some("TWD"),
        "php" => Some("PHP"),
        "idr" => Some("IDR"),
        "myr" => Some("MYR"),
        _ => None,
    }
}

fn unit_def_to_parsed<S2: std::hash::BuildHasher>(
    u: &UnitDef,
    pref: Option<&PrefixDef>,
    fx_rates: Option<&HashMap<String, f64, S2>>,
    prec: u32,
) -> ParsedUnit {
    // Check per-engine live FX rate override for currencies (`rates[code]` = units per 1 USD,
    // so canonical USD value of 1 unit is `1 / rate`).
    if u.dim == DimVec::CURRENCY
        && pref.is_none()
        && let Some(&rate_per_usd) = fx_rates.and_then(|m| m.get(u.sym))
        && rate_per_usd.is_finite()
        && rate_per_usd > 0.0
    {
        let scale = ScaleVal::Inexact(Float::with_val(prec, 1) / Float::with_val(prec, rate_per_usd));
        return ParsedUnit {
            dim: u.dim,
            scale,
            tag: u.tag,
            offset: None,
            ascii_label: u.sym.to_string(),
            pretty_label: u.pretty.to_string(),
        };
    }

    let base_scale = match u.scale {
        UnitScale::Rat(n, den, p10) => {
            let mut r = Rational::from((n, den));
            if p10 != 0 {
                r *= pow10_rat(p10);
            }
            ScaleVal::Exact(r)
        }
        UnitScale::RatStr(ns, ds) => {
            let n = ns.parse::<Integer>().unwrap_or_else(|_| Integer::from(1));
            let d = ds.parse::<Integer>().unwrap_or_else(|_| Integer::from(1));
            ScaleVal::Exact(Rational::from((n, d)))
        }
        UnitScale::PiMul(n, den) => {
            let pi = Float::with_val(prec, crate::engine::big::float::Constant::Pi);
            ScaleVal::Inexact(pi * n / den)
        }
        UnitScale::Parsec => {
            let pi = Float::with_val(prec, crate::engine::big::float::Constant::Pi);
            let au = Float::with_val(prec, 149_597_870_700i64);
            ScaleVal::Inexact(au * 648_000 / pi)
        }
    };

    let (scale, ascii_label, pretty_label) = if let Some(p) = pref {
        let pf = if p.pow2 > 0 {
            let mut v = Integer::from(1);
            v <<= p.pow2;
            ScaleVal::Exact(Rational::from(v))
        } else {
            ScaleVal::Exact(pow10_rat(p.pow10))
        };
        (
            base_scale.mul(&pf, prec),
            format!("{}{}", p.sym, u.sym),
            format!("{}{}", p.pretty, u.pretty),
        )
    } else {
        (base_scale, u.sym.to_string(), u.pretty.to_string())
    };

    ParsedUnit {
        dim: u.dim,
        scale,
        tag: u.tag,
        offset: u.offset.map(|(n, d)| Rational::from((n, d))),
        ascii_label,
        pretty_label,
    }
}

#[derive(Debug, Clone)]
enum UTok {
    Atom(String),
    Int(i32),
    Star,
    Slash,
    Caret,
    LParen,
    RParen,
}

/// Iterative bounded unit expression parser supporting `m/s^2`, `kg*m^2/s^2`, `J/(mol*K)`, `m^-2`,
/// shorthands (`fpm`, `cfm`, `gpm`, `sqft`, `inH2O`), and English phrases (`"feet per minute"`).
pub fn parse_unit_expr(raw: &str, prec: u32, span: Span) -> EvalResult<ParsedUnit> {
    parse_unit_expr_inner::<std::collections::hash_map::RandomState, std::collections::hash_map::RandomState>(
        raw, None, None, prec, span, true,
    )
}

/// Unit expression parser that also resolves session-defined custom units from `(defunit ...)`
/// and optional per-engine live FX currency rate overrides.
pub fn parse_unit_expr_with_custom<S: std::hash::BuildHasher>(
    raw: &str,
    custom: &HashMap<String, ParsedUnit, S>,
    prec: u32,
    span: Span,
) -> EvalResult<ParsedUnit> {
    parse_unit_expr_inner::<S, std::collections::hash_map::RandomState>(
        raw,
        Some(custom),
        None,
        prec,
        span,
        true,
    )
}

pub fn parse_unit_expr_with_custom_and_fx<S: std::hash::BuildHasher, S2: std::hash::BuildHasher>(
    raw: &str,
    custom: &HashMap<String, ParsedUnit, S>,
    fx_rates: &HashMap<String, f64, S2>,
    prec: u32,
    span: Span,
) -> EvalResult<ParsedUnit> {
    let fx_opt = if fx_rates.is_empty() { None } else { Some(fx_rates) };
    parse_unit_expr_inner(raw, Some(custom), fx_opt, prec, span, true)
}

fn parse_unit_expr_inner<S: std::hash::BuildHasher, S2: std::hash::BuildHasher>(
    raw: &str,
    custom: Option<&HashMap<String, ParsedUnit, S>>,
    fx_rates: Option<&HashMap<String, f64, S2>>,
    prec: u32,
    span: Span,
    allow_alias: bool,
) -> EvalResult<ParsedUnit> {
    // Support human-readable `"feet per minute"` / `"meters per second"` inside quoted strings
    let collapsed = raw.trim().replace(" per ", "/").replace(" PER ", "/");
    let norm = normalize_unit_str(&collapsed);
    if norm.is_empty() {
        return Err(Diagnostic::dimension(span, "Empty unit expression"));
    }

    // Fast path for exact compound unit literals like `L/100km` or custom units
    if let Some(cu) = custom.and_then(|m| m.get(norm.as_str())) {
        return Ok(cu.clone());
    }
    if let Some(u) = unit_table_map().get(norm.as_str()) {
        return Ok(unit_def_to_parsed(u, None, fx_rates, prec));
    }
    if allow_alias
        && norm.eq_ignore_ascii_case("l/100km")
        && let Some(u) = unit_table_map().get("L/100km")
    {
        return Ok(unit_def_to_parsed(u, None, fx_rates, prec));
    }

    // Tokenize unit expression
    let mut toks: Vec<UTok> = Vec::new();
    let bytes = norm.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if toks.len() >= MAX_UNIT_TOKENS {
            return Err(Diagnostic::overflow(span, "Unit expression too long"));
        }
        let b = bytes[i];
        match b {
            b' ' | b'\t' => i += 1,
            b'*' => { toks.push(UTok::Star); i += 1; }
            b'/' => { toks.push(UTok::Slash); i += 1; }
            b'^' => { toks.push(UTok::Caret); i += 1; }
            b'(' => { toks.push(UTok::LParen); i += 1; }
            b')' => { toks.push(UTok::RParen); i += 1; }
            b'-' | b'0'..=b'9' => {
                let start = i;
                if b == b'-' { i += 1; }
                while i < bytes.len() && bytes[i].is_ascii_digit() {
                    i += 1;
                }
                let num_s = &norm[start..i];
                let v: i32 = num_s.parse().map_err(|_| {
                    Diagnostic::dimension(span, format!("Invalid exponent '{num_s}' in unit '{raw}'"))
                })?;
                if matches!(toks.last(), Some(UTok::Caret)) {
                    toks.push(UTok::Int(v));
                } else if v == 1 {
                    toks.push(UTok::Atom("1".to_string()));
                } else {
                    return Err(Diagnostic::dimension(
                        span,
                        format!("Unexpected number '{num_s}' in unit '{raw}'"),
                    ));
                }
            }
            _ => {
                let start = i;
                while i < bytes.len()
                    && !matches!(bytes[i], b' ' | b'\t' | b'*' | b'/' | b'^' | b'(' | b')')
                {
                    i += 1;
                }
                toks.push(UTok::Atom(norm[start..i].to_string()));
            }
        }
    }

    // Check if it's a single simple unit (preserves exact label & affine tag)
    if toks.len() == 1
        && let UTok::Atom(a) = &toks[0]
    {
        return lookup_atom_unit_inner(a, custom, fx_rates, prec, span, allow_alias);
    }

    // Iterative shunting-yard over `*`, `/`, `^`, `(`, `)` with bounded paren depth
    let mut vals: Vec<ParsedUnit> = Vec::new();
    let mut ops: Vec<UTok> = Vec::new();
    let mut depth: usize = 0;
    let mut idx = 0;

    while idx < toks.len() {
        match &toks[idx] {
            UTok::Atom(a) => {
                let mut u = lookup_atom_unit_inner(a, custom, fx_rates, prec, span, allow_alias)?;
                if idx + 2 < toks.len() && matches!(toks[idx + 1], UTok::Caret) {
                    if let UTok::Int(exp) = toks[idx + 2] {
                        u = pow_parsed_unit(&u, exp, prec, span)?;
                        idx += 3;
                        vals.push(u);
                        continue;
                    }
                    return Err(Diagnostic::dimension(span, format!("Expected integer exponent after '^' in '{raw}'")));
                }
                vals.push(u);
            }
            UTok::LParen => {
                depth += 1;
                if depth > MAX_UNIT_DEPTH {
                    return Err(Diagnostic::depth_limit(span, MAX_UNIT_DEPTH));
                }
                ops.push(UTok::LParen);
            }
            UTok::RParen => {
                if depth == 0 {
                    return Err(Diagnostic::dimension(span, format!("Unmatched ')' in unit '{raw}'")));
                }
                depth -= 1;
                while let Some(op) = ops.pop() {
                    if matches!(op, UTok::LParen) {
                        break;
                    }
                    apply_unit_op(&mut vals, &op, prec, span)?;
                }
                if idx + 2 < toks.len() && matches!(toks[idx + 1], UTok::Caret) {
                    if let UTok::Int(exp) = toks[idx + 2] {
                        let u = vals.pop().ok_or_else(|| Diagnostic::dimension(span, "Malformed unit"))?;
                        vals.push(pow_parsed_unit(&u, exp, prec, span)?);
                        idx += 3;
                        continue;
                    }
                    return Err(Diagnostic::dimension(span, format!("Expected integer exponent after '^' in '{raw}'")));
                }
            }
            UTok::Star | UTok::Slash => {
                while let Some(top) = ops.last() {
                    if matches!(top, UTok::Star | UTok::Slash) {
                        let op = ops.pop().unwrap();
                        apply_unit_op(&mut vals, &op, prec, span)?;
                    } else {
                        break;
                    }
                }
                ops.push(toks[idx].clone());
            }
            UTok::Caret | UTok::Int(_) => {
                return Err(Diagnostic::dimension(span, format!("Unexpected exponent token in unit '{raw}'")));
            }
        }
        idx += 1;
    }

    if depth != 0 {
        return Err(Diagnostic::dimension(span, format!("Unclosed '(' in unit '{raw}'")));
    }
    while let Some(op) = ops.pop() {
        apply_unit_op(&mut vals, &op, prec, span)?;
    }

    if vals.len() != 1 {
        return Err(Diagnostic::dimension(span, format!("Malformed unit expression '{raw}'")));
    }

    let mut res = vals.pop().unwrap();
    // Preserve clean user-provided display label for compound expressions
    res.ascii_label.clone_from(&norm);
    res.pretty_label = prettify_unit_label(&norm);
    Ok(res)
}

fn pow_parsed_unit(u: &ParsedUnit, exp: i32, prec: u32, span: Span) -> EvalResult<ParsedUnit> {
    if u.offset.is_some() {
        return Err(Diagnostic::dimension(
            span,
            "Cannot raise offset temperature unit (°C/°F) to a power; use K or dC/dF",
        ));
    }
    if u.tag == UnitTag::PowerDbm {
        return Err(Diagnostic::dimension(
            span,
            "Cannot raise logarithmic unit 'dBm' to a power; convert to W or mW first",
        ));
    }
    let dim = u.dim.pow_int(exp, span)?;
    let scale = u.scale.pow_int(exp, prec);
    Ok(ParsedUnit {
        dim,
        scale,
        tag: UnitTag::None,
        offset: None,
        ascii_label: format!("{}^{exp}", u.ascii_label),
        pretty_label: format!("{}^{exp}", u.pretty_label),
    })
}

fn apply_unit_op(vals: &mut Vec<ParsedUnit>, op: &UTok, prec: u32, span: Span) -> EvalResult<()> {
    let rhs = vals.pop().ok_or_else(|| Diagnostic::dimension(span, "Malformed compound unit"))?;
    let lhs = vals.pop().ok_or_else(|| Diagnostic::dimension(span, "Malformed compound unit"))?;
    if lhs.offset.is_some() || rhs.offset.is_some() {
        return Err(Diagnostic::dimension(
            span,
            "Cannot multiply or divide offset temperature units (°C/°F); use K or dC/dF",
        ));
    }
    if lhs.tag == UnitTag::PowerDbm || rhs.tag == UnitTag::PowerDbm {
        return Err(Diagnostic::dimension(
            span,
            "Cannot combine logarithmic unit 'dBm' in a compound unit; use W or mW",
        ));
    }
    let (dim, scale) = match op {
        UTok::Star => (lhs.dim.mul(rhs.dim, span)?, lhs.scale.mul(&rhs.scale, prec)),
        UTok::Slash => (lhs.dim.div(rhs.dim, span)?, lhs.scale.div(&rhs.scale, prec)),
        _ => return Err(Diagnostic::dimension(span, "Invalid unit operator")),
    };
    vals.push(ParsedUnit {
        dim,
        scale,
        tag: UnitTag::None,
        offset: None,
        ascii_label: String::new(),
        pretty_label: String::new(),
    });
    Ok(())
}

fn is_unit_token_boundary(s: &str, idx: usize) -> bool {
    if idx == 0 {
        return true;
    }
    s[..idx]
        .chars()
        .next_back()
        .is_some_and(|ch| matches!(ch, '/' | '(' | ' ' | '·' | '*'))
}

/// Convert clean ASCII unit label (`m/s^2`, `kOhm`, `uF`, `degC`) to pretty Unicode (`m/s²`, `kΩ`, `μF`, `°C`).
pub fn prettify_unit_label(ascii: &str) -> String {
    let s = ascii
        .replace("Ohm", "Ω")
        .replace("degC", "°C")
        .replace("degF", "°F")
        .replace("degR", "°R")
        .replace("angstrom", "Å")
        .replace('*', "·");
    let bytes = s.as_bytes();
    let mut out = String::with_capacity(s.len() + 8);
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'^' && i + 1 < bytes.len() {
            let start = i + 1;
            let mut j = start;
            if bytes[j] == b'-' {
                j += 1;
            }
            while j < bytes.len() && bytes[j].is_ascii_digit() {
                j += 1;
            }
            if j > start
                && let Ok(exp) = s[start..j].parse::<i8>()
            {
                out.push_str(&crate::engine::dim::to_superscript(exp));
                i = j;
                continue;
            }
        }
        // Replace SI micro prefix `u` with `μ` ONLY when it prefixes a real prefixable unit
        // (e.g., `uF` -> `μF`, `um` -> `μm`, `uΩ` -> `μΩ`), NEVER mangling standalone units
        // like `ukgal`, `ukpt`, `ukfloz`, or `unit`.
        if bytes[i] == b'u' && is_unit_token_boundary(&s, i) && i + 1 < bytes.len() {
            let mut end = i + 1;
            while end < bytes.len() {
                let ch = s[end..].chars().next().unwrap_or(' ');
                if ch.is_ascii_alphabetic() || ch == 'Ω' {
                    end += ch.len_utf8();
                } else {
                    break;
                }
            }
            let tok_str = &s[i..end];
            let rest_str = &s[i + 1..end];
            let rest_lookup = if rest_str == "Ω" { "Ohm" } else if rest_str == "l" { "L" } else { rest_str };
            let table = unit_table_map();
            if !table.contains_key(tok_str)
                && table.get(rest_lookup).is_some_and(|u| u.prefixable)
            {
                out.push('μ');
                i += 1;
                continue;
            }
        }
        let ch = s[i..].chars().next().unwrap_or(' ');
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

/// Fast check whether `raw` parses as a valid built-in unit expression (used by parser
/// to recognize compound inline units like `25m/s`, `9.8m/s^2`, `100km/h`, `10m^2`).
pub fn is_valid_unit_str(raw: &str) -> bool {
    parse_unit_expr(raw, 64, Span::default()).is_ok()
}

/// Returns true when a quantity's display unit is an SI (or SI-prefixed) unit suitable
/// for automatic SI prefix scaling in global Engineering mode (`FormatMode::Eng`).
pub fn is_si_eng_scalable(disp_ascii: &str, dim: DimVec, tag: UnitTag) -> bool {
    if !matches!(tag, UnitTag::None | UnitTag::AngleRad | UnitTag::InlineMeterOrMin) {
        return false;
    }
    if dim == DimVec::CURRENCY || dim.e[8] != 0 {
        return false;
    }
    if dim.is_zero() && tag != UnitTag::AngleRad {
        return false;
    }
    let si_base = coherent_si_symbol(dim, false);
    if si_base.contains('/') || si_base.contains('*') || si_base.contains('^') {
        return false;
    }
    // Check if disp_ascii is empty, matches SI base, matches coherent SI symbol, or is an SI-prefixed variant of it
    if disp_ascii.is_empty()
        || disp_ascii == si_base
        || disp_ascii == dim.format_si_base(false)
    {
        return true;
    }
    let target_base = if dim == DimVec::MASS { "g" } else { si_base.as_str() };
    if disp_ascii == target_base {
        return true;
    }
    let norm = normalize_unit_str(disp_ascii);
    if norm == target_base || norm == si_base {
        return true;
    }
    for pref in PREFIX_TABLE {
        if pref.pow2 == 0
            && let Some(rest) = norm.strip_prefix(pref.sym)
            && rest == target_base
        {
            return true;
        }
    }
    false
}

/// Find the best coherent SI derived unit name for a given dimension (used by `(si qty)`).
pub fn coherent_si_symbol(dim: DimVec, pretty: bool) -> String {
    for u in UNIT_TABLE {
        if u.dim == dim
            && matches!(u.scale, UnitScale::Rat(1, 1, 0))
            && matches!(u.tag, UnitTag::None | UnitTag::TempAbs)
            && u.sym != "m"
            && u.sym != "kg"
            && u.sym != "s"
            && u.sym != "A"
            && u.sym != "K"
            && u.sym != "mol"
            && u.sym != "cd"
            && u.sym != "bit"
            && u.sym != "Bq"
            && u.sym != "Sv"
            && u.sym != "lm"
            && u.sym != "USD"
        {
            return if pretty { u.pretty.to_string() } else { u.sym.to_string() };
        }
    }
    dim.format_si_base(pretty)
}
