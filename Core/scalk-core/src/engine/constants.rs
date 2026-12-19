#![forbid(unsafe_code)]

//! CODATA 2022 + IAU 2012/2015 physical constants (`phys:*`) with exact SI-2019 definitions,
//! dimensional vectors, and measurement uncertainty metadata.

use crate::engine::dim::DimVec;

#[derive(Debug, Clone, Copy)]
pub enum ConstValSpec {
    /// Exact rational string `num / den`
    ExactRat(&'static str, &'static str),
    /// Exact formula in terms of exact constants and `pi`
    Hbar,
    Sigma,
    Z0,
    Ke,
    /// Measured CODATA 2022 value as high-precision decimal string
    Measured(&'static str),
}

#[derive(Debug, Clone, Copy)]
pub struct PhysConstDef {
    pub sym: &'static str,
    pub name: &'static str,
    pub spec: ConstValSpec,
    pub unit_ascii: &'static str,
    pub unit_pretty: &'static str,
    pub dim: DimVec,
    pub uncertainty: &'static str, // "exact" or e.g. "1.5e-15"
}

#[allow(clippy::too_many_arguments)]
const fn d(l: i8, m: i8, t: i8, i: i8, th: i8, n: i8, j: i8, b: i8) -> DimVec {
    DimVec { e: [l, m, t, i, th, n, j, b, 0] }
}

pub const CODATA_TABLE: &[PhysConstDef] = &[
    // Exact SI 2019 / Standard definitions
    PhysConstDef {
        sym: "phys:c", name: "Speed of light in vacuum",
        spec: ConstValSpec::ExactRat("299792458", "1"),
        unit_ascii: "m/s", unit_pretty: "m/s", dim: d(1, 0, -1, 0, 0, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:h", name: "Planck constant",
        spec: ConstValSpec::ExactRat("662607015", "1000000000000000000000000000000000000000000"),
        unit_ascii: "J*s", unit_pretty: "J·s", dim: d(2, 1, -1, 0, 0, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:hbar", name: "Reduced Planck constant (h / 2π)",
        spec: ConstValSpec::Hbar,
        unit_ascii: "J*s", unit_pretty: "J·s", dim: d(2, 1, -1, 0, 0, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:e", name: "Elementary charge",
        spec: ConstValSpec::ExactRat("1602176634", "10000000000000000000000000000"),
        unit_ascii: "C", unit_pretty: "C", dim: d(0, 0, 1, 1, 0, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:kB", name: "Boltzmann constant",
        spec: ConstValSpec::ExactRat("1380649", "100000000000000000000000000000"),
        unit_ascii: "J/K", unit_pretty: "J/K", dim: d(2, 1, -2, 0, -1, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:NA", name: "Avogadro constant",
        spec: ConstValSpec::ExactRat("602214076000000000000000", "1"),
        unit_ascii: "1/mol", unit_pretty: "1/mol", dim: d(0, 0, 0, 0, 0, -1, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:R", name: "Molar gas constant (NA * kB)",
        spec: ConstValSpec::ExactRat("831446261815324", "100000000000000"),
        unit_ascii: "J/(mol*K)", unit_pretty: "J/(mol·K)", dim: d(2, 1, -2, 0, -1, -1, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:F", name: "Faraday constant (NA * e)",
        spec: ConstValSpec::ExactRat("964853321233100184", "10000000000000"),
        unit_ascii: "C/mol", unit_pretty: "C/mol", dim: d(0, 0, 1, 1, 0, -1, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:g0", name: "Standard acceleration of gravity",
        spec: ConstValSpec::ExactRat("980665", "100000"),
        unit_ascii: "m/s^2", unit_pretty: "m/s²", dim: d(1, 0, -2, 0, 0, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:atm", name: "Standard atmosphere",
        spec: ConstValSpec::ExactRat("101325", "1"),
        unit_ascii: "Pa", unit_pretty: "Pa", dim: d(-1, 1, -2, 0, 0, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:T0", name: "Ice point temperature (0 °C in K)",
        spec: ConstValSpec::ExactRat("5463", "20"),
        unit_ascii: "K", unit_pretty: "K", dim: d(0, 0, 0, 0, 1, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:Kcd", name: "Luminous efficacy of 540 THz radiation",
        spec: ConstValSpec::ExactRat("683", "1"),
        unit_ascii: "lm/W", unit_pretty: "lm/W", dim: d(-2, -1, 3, 0, 0, 0, 1, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:sigma", name: "Stefan-Boltzmann constant",
        spec: ConstValSpec::Sigma,
        unit_ascii: "W/(m^2*K^4)", unit_pretty: "W/(m²·K⁴)", dim: d(0, 1, -3, 0, -4, 0, 0, 0), uncertainty: "exact",
    },
    // CODATA 2022 Measured Constants
    PhysConstDef {
        sym: "phys:G", name: "Newtonian constant of gravitation",
        spec: ConstValSpec::Measured("6.67430e-11"),
        unit_ascii: "m^3/(kg*s^2)", unit_pretty: "m³/(kg·s²)", dim: d(3, -1, -2, 0, 0, 0, 0, 0), uncertainty: "1.5e-15",
    },
    PhysConstDef {
        sym: "phys:me", name: "Electron mass",
        spec: ConstValSpec::Measured("9.1093837139e-31"),
        unit_ascii: "kg", unit_pretty: "kg", dim: d(0, 1, 0, 0, 0, 0, 0, 0), uncertainty: "2.8e-40",
    },
    PhysConstDef {
        sym: "phys:mp", name: "Proton mass",
        spec: ConstValSpec::Measured("1.67262192595e-27"),
        unit_ascii: "kg", unit_pretty: "kg", dim: d(0, 1, 0, 0, 0, 0, 0, 0), uncertainty: "5.2e-37",
    },
    PhysConstDef {
        sym: "phys:mn", name: "Neutron mass",
        spec: ConstValSpec::Measured("1.67492750056e-27"),
        unit_ascii: "kg", unit_pretty: "kg", dim: d(0, 1, 0, 0, 0, 0, 0, 0), uncertainty: "8.5e-37",
    },
    PhysConstDef {
        sym: "phys:amu", name: "Atomic mass constant (unified amu)",
        spec: ConstValSpec::Measured("1.66053906892e-27"),
        unit_ascii: "kg", unit_pretty: "kg", dim: d(0, 1, 0, 0, 0, 0, 0, 0), uncertainty: "5.2e-37",
    },
    PhysConstDef {
        sym: "phys:alpha", name: "Fine-structure constant",
        spec: ConstValSpec::Measured("7.2973525643e-3"),
        unit_ascii: "", unit_pretty: "", dim: DimVec::ZERO, uncertainty: "1.1e-12",
    },
    PhysConstDef {
        sym: "phys:eps0", name: "Vacuum electric permittivity",
        spec: ConstValSpec::Measured("8.8541878188e-12"),
        unit_ascii: "F/m", unit_pretty: "F/m", dim: d(-3, -1, 4, 2, 0, 0, 0, 0), uncertainty: "1.4e-21",
    },
    PhysConstDef {
        sym: "phys:mu0", name: "Vacuum magnetic permeability",
        spec: ConstValSpec::Measured("1.25663706127e-6"),
        unit_ascii: "N/A^2", unit_pretty: "N/A²", dim: d(1, 1, -2, -2, 0, 0, 0, 0), uncertainty: "2.0e-16",
    },
    PhysConstDef {
        sym: "phys:Z0", name: "Characteristic impedance of vacuum (μ₀·c)",
        spec: ConstValSpec::Z0,
        unit_ascii: "Ohm", unit_pretty: "Ω", dim: d(2, 1, -3, -2, 0, 0, 0, 0), uncertainty: "6.0e-8",
    },
    PhysConstDef {
        sym: "phys:ke", name: "Coulomb constant (1 / 4πε₀)",
        spec: ConstValSpec::Ke,
        unit_ascii: "N*m^2/C^2", unit_pretty: "N·m²/C²", dim: d(3, 1, -4, -2, 0, 0, 0, 0), uncertainty: "1.4",
    },
    PhysConstDef {
        sym: "phys:a0", name: "Bohr radius",
        spec: ConstValSpec::Measured("5.29177210544e-11"),
        unit_ascii: "m", unit_pretty: "m", dim: d(1, 0, 0, 0, 0, 0, 0, 0), uncertainty: "8.2e-21",
    },
    PhysConstDef {
        sym: "phys:Rinf", name: "Rydberg constant",
        spec: ConstValSpec::Measured("10973731.568157"),
        unit_ascii: "1/m", unit_pretty: "1/m", dim: d(-1, 0, 0, 0, 0, 0, 0, 0), uncertainty: "1.2e-5",
    },
    PhysConstDef {
        sym: "phys:muB", name: "Bohr magneton",
        spec: ConstValSpec::Measured("9.2740100657e-24"),
        unit_ascii: "J/T", unit_pretty: "J/T", dim: d(2, 0, 0, 1, 0, 0, 0, 0), uncertainty: "2.9e-33",
    },
    // IAU 2012/2015 Nominal Astronomical Constants
    PhysConstDef {
        sym: "phys:Msun", name: "Solar mass (nominal)",
        spec: ConstValSpec::Measured("1.988416e30"),
        unit_ascii: "kg", unit_pretty: "kg", dim: d(0, 1, 0, 0, 0, 0, 0, 0), uncertainty: "1.0e25",
    },
    PhysConstDef {
        sym: "phys:Rsun", name: "Solar radius (IAU 2015 nominal)",
        spec: ConstValSpec::ExactRat("695700000", "1"),
        unit_ascii: "m", unit_pretty: "m", dim: d(1, 0, 0, 0, 0, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:Lsun", name: "Solar luminosity (IAU 2015 nominal)",
        spec: ConstValSpec::ExactRat("382800000000000000000000000", "1"),
        unit_ascii: "W", unit_pretty: "W", dim: d(2, 1, -3, 0, 0, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:Mearth", name: "Earth mass (nominal)",
        spec: ConstValSpec::Measured("5.972168e24"),
        unit_ascii: "kg", unit_pretty: "kg", dim: d(0, 1, 0, 0, 0, 0, 0, 0), uncertainty: "6.0e20",
    },
    PhysConstDef {
        sym: "phys:Rearth", name: "Earth equatorial radius (IAU 2015 nominal)",
        spec: ConstValSpec::ExactRat("6378100", "1"),
        unit_ascii: "m", unit_pretty: "m", dim: d(1, 0, 0, 0, 0, 0, 0, 0), uncertainty: "exact",
    },
    PhysConstDef {
        sym: "phys:AU", name: "Astronomical unit (IAU 2012 exact)",
        spec: ConstValSpec::ExactRat("149597870700", "1"),
        unit_ascii: "m", unit_pretty: "m", dim: d(1, 0, 0, 0, 0, 0, 0, 0), uncertainty: "exact",
    },
];

pub fn lookup_phys_const(sym: &str) -> Option<&'static PhysConstDef> {
    CODATA_TABLE.iter().find(|c| c.sym == sym)
}

/// Suggest `phys:<name>` when a user types an unbound bare CODATA constant name like `hbar` or `kB`.
pub fn suggest_phys_const(bare: &str) -> Option<&'static PhysConstDef> {
    CODATA_TABLE.iter().find(|c| c.sym.strip_prefix("phys:") == Some(bare))
}
