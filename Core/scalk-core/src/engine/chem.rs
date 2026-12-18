#![forbid(unsafe_code)]
#![allow(clippy::unreadable_literal, clippy::too_many_arguments)]

//! IUPAC 2021 Periodic Table (all 118 elements) and iterative bounded chemical formula parser
//! powering `(element ...)`, `(molar-mass "CuSO4·5H2O")`, and `(formula-counts "H2SO4")`.

use crate::engine::limits::{MAX_CHEM_DEPTH, MAX_FORMULA_LEN};
use crate::engine::span::{Diagnostic, EvalResult, Span};

#[derive(Debug, Clone, Copy)]
pub struct ElementDef {
    pub z: u8,
    pub sym: &'static str,
    pub name: &'static str,
    pub mass_u: f64,
    pub eneg: Option<f64>,
    pub group: u8,
    pub period: u8,
    pub category: &'static str,
}

const fn el(
    z: u8,
    sym: &'static str,
    name: &'static str,
    mass_u: f64,
    eneg: Option<f64>,
    group: u8,
    period: u8,
    category: &'static str,
) -> ElementDef {
    ElementDef { z, sym, name, mass_u, eneg, group, period, category }
}

pub const PERIODIC_TABLE: &[ElementDef; 118] = &[
    el(1, "H", "Hydrogen", 1.008, Some(2.20), 1, 1, "nonmetal"),
    el(2, "He", "Helium", 4.002602, None, 18, 1, "noble-gas"),
    el(3, "Li", "Lithium", 6.94, Some(0.98), 1, 2, "alkali-metal"),
    el(4, "Be", "Beryllium", 9.0121831, Some(1.57), 2, 2, "alkaline-earth"),
    el(5, "B", "Boron", 10.81, Some(2.04), 13, 2, "metalloid"),
    el(6, "C", "Carbon", 12.011, Some(2.55), 14, 2, "nonmetal"),
    el(7, "N", "Nitrogen", 14.007, Some(3.04), 15, 2, "nonmetal"),
    el(8, "O", "Oxygen", 15.999, Some(3.44), 16, 2, "nonmetal"),
    el(9, "F", "Fluorine", 18.998403162, Some(3.98), 17, 2, "halogen"),
    el(10, "Ne", "Neon", 20.1797, None, 18, 2, "noble-gas"),
    el(11, "Na", "Sodium", 22.98976928, Some(0.93), 1, 3, "alkali-metal"),
    el(12, "Mg", "Magnesium", 24.305, Some(1.31), 2, 3, "alkaline-earth"),
    el(13, "Al", "Aluminum", 26.9815384, Some(1.61), 13, 3, "post-transition"),
    el(14, "Si", "Silicon", 28.085, Some(1.90), 14, 3, "metalloid"),
    el(15, "P", "Phosphorus", 30.973761998, Some(2.19), 15, 3, "nonmetal"),
    el(16, "S", "Sulfur", 32.06, Some(2.58), 16, 3, "nonmetal"),
    el(17, "Cl", "Chlorine", 35.45, Some(3.16), 17, 3, "halogen"),
    el(18, "Ar", "Argon", 39.95, None, 18, 3, "noble-gas"),
    el(19, "K", "Potassium", 39.0983, Some(0.82), 1, 4, "alkali-metal"),
    el(20, "Ca", "Calcium", 40.078, Some(1.00), 2, 4, "alkaline-earth"),
    el(21, "Sc", "Scandium", 44.955907, Some(1.36), 3, 4, "transition-metal"),
    el(22, "Ti", "Titanium", 47.867, Some(1.54), 4, 4, "transition-metal"),
    el(23, "V", "Vanadium", 50.9415, Some(1.63), 5, 4, "transition-metal"),
    el(24, "Cr", "Chromium", 51.9961, Some(1.66), 6, 4, "transition-metal"),
    el(25, "Mn", "Manganese", 54.938043, Some(1.55), 7, 4, "transition-metal"),
    el(26, "Fe", "Iron", 55.845, Some(1.83), 8, 4, "transition-metal"),
    el(27, "Co", "Cobalt", 58.933194, Some(1.88), 9, 4, "transition-metal"),
    el(28, "Ni", "Nickel", 58.6934, Some(1.91), 10, 4, "transition-metal"),
    el(29, "Cu", "Copper", 63.546, Some(1.90), 11, 4, "transition-metal"),
    el(30, "Zn", "Zinc", 65.38, Some(1.65), 12, 4, "transition-metal"),
    el(31, "Ga", "Gallium", 69.723, Some(1.81), 13, 4, "post-transition"),
    el(32, "Ge", "Germanium", 72.630, Some(2.01), 14, 4, "metalloid"),
    el(33, "As", "Arsenic", 74.921595, Some(2.18), 15, 4, "metalloid"),
    el(34, "Se", "Selenium", 78.971, Some(2.55), 16, 4, "nonmetal"),
    el(35, "Br", "Bromine", 79.904, Some(2.96), 17, 4, "halogen"),
    el(36, "Kr", "Krypton", 83.798, Some(3.00), 18, 4, "noble-gas"),
    el(37, "Rb", "Rubidium", 85.4678, Some(0.82), 1, 5, "alkali-metal"),
    el(38, "Sr", "Strontium", 87.62, Some(0.95), 2, 5, "alkaline-earth"),
    el(39, "Y", "Yttrium", 88.905838, Some(1.22), 3, 5, "transition-metal"),
    el(40, "Zr", "Zirconium", 91.224, Some(1.33), 4, 5, "transition-metal"),
    el(41, "Nb", "Niobium", 92.90637, Some(1.60), 5, 5, "transition-metal"),
    el(42, "Mo", "Molybdenum", 95.95, Some(2.16), 6, 5, "transition-metal"),
    el(43, "Tc", "Technetium", 97.0, Some(1.90), 7, 5, "transition-metal"),
    el(44, "Ru", "Ruthenium", 101.07, Some(2.20), 8, 5, "transition-metal"),
    el(45, "Rh", "Rhodium", 102.90549, Some(2.28), 9, 5, "transition-metal"),
    el(46, "Pd", "Palladium", 106.42, Some(2.20), 10, 5, "transition-metal"),
    el(47, "Ag", "Silver", 107.8682, Some(1.93), 11, 5, "transition-metal"),
    el(48, "Cd", "Cadmium", 112.414, Some(1.69), 12, 5, "transition-metal"),
    el(49, "In", "Indium", 114.818, Some(1.78), 13, 5, "post-transition"),
    el(50, "Sn", "Tin", 118.710, Some(1.96), 14, 5, "post-transition"),
    el(51, "Sb", "Antimony", 121.760, Some(2.05), 15, 5, "metalloid"),
    el(52, "Te", "Tellurium", 127.60, Some(2.10), 16, 5, "metalloid"),
    el(53, "I", "Iodine", 126.90447, Some(2.66), 17, 5, "halogen"),
    el(54, "Xe", "Xenon", 131.293, Some(2.60), 18, 5, "noble-gas"),
    el(55, "Cs", "Cesium", 132.90545196, Some(0.79), 1, 6, "alkali-metal"),
    el(56, "Ba", "Barium", 137.327, Some(0.89), 2, 6, "alkaline-earth"),
    el(57, "La", "Lanthanum", 138.90547, Some(1.10), 0, 6, "lanthanide"),
    el(58, "Ce", "Cerium", 140.116, Some(1.12), 0, 6, "lanthanide"),
    el(59, "Pr", "Praseodymium", 140.90766, Some(1.13), 0, 6, "lanthanide"),
    el(60, "Nd", "Neodymium", 144.242, Some(1.14), 0, 6, "lanthanide"),
    el(61, "Pm", "Promethium", 145.0, Some(1.13), 0, 6, "lanthanide"),
    el(62, "Sm", "Samarium", 150.36, Some(1.17), 0, 6, "lanthanide"),
    el(63, "Eu", "Europium", 151.964, Some(1.20), 0, 6, "lanthanide"),
    el(64, "Gd", "Gadolinium", 157.25, Some(1.20), 0, 6, "lanthanide"),
    el(65, "Tb", "Terbium", 158.925354, Some(1.20), 0, 6, "lanthanide"),
    el(66, "Dy", "Dysprosium", 162.500, Some(1.22), 0, 6, "lanthanide"),
    el(67, "Ho", "Holmium", 164.930329, Some(1.23), 0, 6, "lanthanide"),
    el(68, "Er", "Erbium", 167.259, Some(1.24), 0, 6, "lanthanide"),
    el(69, "Tm", "Thulium", 168.934219, Some(1.25), 0, 6, "lanthanide"),
    el(70, "Yb", "Ytterbium", 173.045, Some(1.10), 0, 6, "lanthanide"),
    el(71, "Lu", "Lutetium", 174.9668, Some(1.27), 3, 6, "lanthanide"),
    el(72, "Hf", "Hafnium", 178.486, Some(1.30), 4, 6, "transition-metal"),
    el(73, "Ta", "Tantalum", 180.94788, Some(1.50), 5, 6, "transition-metal"),
    el(74, "W", "Tungsten", 183.84, Some(2.36), 6, 6, "transition-metal"),
    el(75, "Re", "Rhenium", 186.207, Some(1.90), 7, 6, "transition-metal"),
    el(76, "Os", "Osmium", 190.23, Some(2.20), 8, 6, "transition-metal"),
    el(77, "Ir", "Iridium", 192.217, Some(2.20), 9, 6, "transition-metal"),
    el(78, "Pt", "Platinum", 195.084, Some(2.28), 10, 6, "transition-metal"),
    el(79, "Au", "Gold", 196.966570, Some(2.54), 11, 6, "transition-metal"),
    el(80, "Hg", "Mercury", 200.592, Some(2.00), 12, 6, "transition-metal"),
    el(81, "Tl", "Thallium", 204.38, Some(1.62), 13, 6, "post-transition"),
    el(82, "Pb", "Lead", 207.2, Some(2.33), 14, 6, "post-transition"),
    el(83, "Bi", "Bismuth", 208.98040, Some(2.02), 15, 6, "post-transition"),
    el(84, "Po", "Polonium", 209.0, Some(2.00), 16, 6, "post-transition"),
    el(85, "At", "Astatine", 210.0, Some(2.20), 17, 6, "halogen"),
    el(86, "Rn", "Radon", 222.0, Some(2.20), 18, 6, "noble-gas"),
    el(87, "Fr", "Francium", 223.0, Some(0.70), 1, 7, "alkali-metal"),
    el(88, "Ra", "Radium", 226.0, Some(0.90), 2, 7, "alkaline-earth"),
    el(89, "Ac", "Actinium", 227.0, Some(1.10), 0, 7, "actinide"),
    el(90, "Th", "Thorium", 232.0377, Some(1.30), 0, 7, "actinide"),
    el(91, "Pa", "Protactinium", 231.03588, Some(1.50), 0, 7, "actinide"),
    el(92, "U", "Uranium", 238.02891, Some(1.38), 0, 7, "actinide"),
    el(93, "Np", "Neptunium", 237.0, Some(1.36), 0, 7, "actinide"),
    el(94, "Pu", "Plutonium", 244.0, Some(1.28), 0, 7, "actinide"),
    el(95, "Am", "Americium", 243.0, Some(1.30), 0, 7, "actinide"),
    el(96, "Cm", "Curium", 247.0, Some(1.30), 0, 7, "actinide"),
    el(97, "Bk", "Berkelium", 247.0, Some(1.30), 0, 7, "actinide"),
    el(98, "Cf", "Californium", 251.0, Some(1.30), 0, 7, "actinide"),
    el(99, "Es", "Einsteinium", 252.0, Some(1.30), 0, 7, "actinide"),
    el(100, "Fm", "Fermium", 257.0, Some(1.30), 0, 7, "actinide"),
    el(101, "Md", "Mendelevium", 258.0, Some(1.30), 0, 7, "actinide"),
    el(102, "No", "Nobelium", 259.0, Some(1.30), 0, 7, "actinide"),
    el(103, "Lr", "Lawrencium", 266.0, Some(1.30), 3, 7, "actinide"),
    el(104, "Rf", "Rutherfordium", 267.0, None, 4, 7, "transition-metal"),
    el(105, "Db", "Dubnium", 268.0, None, 5, 7, "transition-metal"),
    el(106, "Sg", "Seaborgium", 269.0, None, 6, 7, "transition-metal"),
    el(107, "Bh", "Bohrium", 270.0, None, 7, 7, "transition-metal"),
    el(108, "Hs", "Hassium", 277.0, None, 8, 7, "transition-metal"),
    el(109, "Mt", "Meitnerium", 278.0, None, 9, 7, "transition-metal"),
    el(110, "Ds", "Darmstadtium", 281.0, None, 10, 7, "transition-metal"),
    el(111, "Rg", "Roentgenium", 282.0, None, 11, 7, "transition-metal"),
    el(112, "Cn", "Copernicium", 285.0, None, 12, 7, "transition-metal"),
    el(113, "Nh", "Nihonium", 286.0, None, 13, 7, "post-transition"),
    el(114, "Fl", "Flerovium", 289.0, None, 14, 7, "post-transition"),
    el(115, "Mc", "Moscovium", 290.0, None, 15, 7, "post-transition"),
    el(116, "Lv", "Livermorium", 293.0, None, 16, 7, "post-transition"),
    el(117, "Ts", "Tennessine", 294.0, None, 17, 7, "halogen"),
    el(118, "Og", "Oganesson", 294.0, None, 18, 7, "noble-gas"),
];

pub fn lookup_element_by_z(z: u8) -> Option<&'static ElementDef> {
    if (1..=118).contains(&z) {
        Some(&PERIODIC_TABLE[(z - 1) as usize])
    } else {
        None
    }
}

pub fn lookup_element_by_sym(sym: &str) -> Option<&'static ElementDef> {
    PERIODIC_TABLE.iter().find(|e| e.sym == sym)
}

pub fn lookup_element_by_name_or_sym(query: &str) -> Result<&'static ElementDef, String> {
    if let Some(e) = lookup_element_by_sym(query) {
        return Ok(e);
    }
    let lower = query.to_ascii_lowercase();
    if let Some(e) = PERIODIC_TABLE.iter().find(|e| e.name.to_ascii_lowercase() == lower) {
        return Ok(e);
    }
    if let Some(e) = PERIODIC_TABLE.iter().find(|e| e.sym.to_ascii_lowercase() == lower) {
        return Err(format!("Unknown element '{query}' — did you mean '{}' ({})?", e.sym, e.name));
    }
    Err(format!("Unknown chemical element '{query}'"))
}

/// Iterative bounded chemical formula parser (`H2SO4`, `Fe2(SO4)3`, `CuSO4·5H2O`, `[Cu(NH3)4]SO4`).
/// Returns ordered list of `(ElementDef, count)`.
pub fn parse_formula_counts(formula: &str, span: Span) -> EvalResult<Vec<(&'static ElementDef, u64)>> {
    let trimmed = formula.trim();
    if trimmed.is_empty() || trimmed.len() > MAX_FORMULA_LEN {
        return Err(Diagnostic::domain(
            span,
            format!("Chemical formula must be 1..{MAX_FORMULA_LEN} characters"),
        ));
    }

    let mut totals: Vec<(&'static ElementDef, u64)> = Vec::new();
    // Split on hydrate separators `.` or `·`
    for segment in trimmed.split(['.', '·']) {
        let seg = segment.trim();
        if seg.is_empty() {
            continue;
        }
        let bytes = seg.as_bytes();
        let mut idx = 0;
        let seg_mult = read_digits(bytes, &mut idx).unwrap_or(1);
        let seg_counts = parse_formula_segment(&seg[idx..], span)?;
        for (el_def, cnt) in seg_counts {
            let scaled = cnt
                .checked_mul(seg_mult)
                .ok_or_else(|| Diagnostic::overflow(span, "Chemical formula atom count overflow"))?;
            add_count(&mut totals, el_def, scaled, span)?;
        }
    }

    if totals.is_empty() {
        return Err(Diagnostic::domain(span, format!("No elements found in formula '{formula}'")));
    }
    Ok(totals)
}

fn parse_formula_segment(seg: &str, span: Span) -> EvalResult<Vec<(&'static ElementDef, u64)>> {
    let bytes = seg.as_bytes();
    let mut stack: Vec<(Vec<(&'static ElementDef, u64)>, u8)> = vec![(Vec::new(), 0)];
    let mut i = 0;

    while i < bytes.len() {
        let b = bytes[i];
        match b {
            b' ' | b'\t' => i += 1,
            b'(' | b'[' => {
                if stack.len() > MAX_CHEM_DEPTH {
                    return Err(Diagnostic::depth_limit(span, MAX_CHEM_DEPTH));
                }
                stack.push((Vec::new(), b));
                i += 1;
            }
            b')' | b']' => {
                let Some((group_counts, opener)) = stack.pop() else {
                    return Err(Diagnostic::syntax(span, "Unmatched closing bracket in chemical formula"));
                };
                if stack.is_empty() || (opener == b'(' && b != b')') || (opener == b'[' && b != b']') {
                    return Err(Diagnostic::syntax(span, "Mismatched brackets in chemical formula"));
                }
                i += 1;
                let mult = read_digits(bytes, &mut i).unwrap_or(1);
                let parent = &mut stack.last_mut().unwrap().0;
                for (el_def, cnt) in group_counts {
                    let scaled = cnt
                        .checked_mul(mult)
                        .ok_or_else(|| Diagnostic::overflow(span, "Chemical formula count overflow"))?;
                    add_count(parent, el_def, scaled, span)?;
                }
            }
            b'A'..=b'Z' => {
                let start = i;
                i += 1;
                while i < bytes.len() && bytes[i].is_ascii_lowercase() {
                    i += 1;
                }
                let sym = &seg[start..i];
                let el_def = lookup_element_by_sym(sym).ok_or_else(|| {
                    Diagnostic::domain(span, format!("Unknown element '{sym}' in chemical formula '{seg}'"))
                })?;
                let mult = read_digits(bytes, &mut i).unwrap_or(1);
                let top = &mut stack.last_mut().unwrap().0;
                add_count(top, el_def, mult, span)?;
            }
            _ => {
                return Err(Diagnostic::syntax(
                    span,
                    format!("Unexpected character '{}' in chemical formula '{seg}'", b as char),
                ));
            }
        }
    }

    if stack.len() != 1 {
        return Err(Diagnostic::syntax(span, "Unclosed group in chemical formula"));
    }
    Ok(stack.pop().unwrap().0)
}

fn read_digits(bytes: &[u8], i: &mut usize) -> Option<u64> {
    let start = *i;
    while *i < bytes.len() && bytes[*i].is_ascii_digit() {
        *i += 1;
    }
    if *i == start {
        return None;
    }
    std::str::from_utf8(&bytes[start..*i]).ok()?.parse::<u64>().ok()
}

fn add_count(
    list: &mut Vec<(&'static ElementDef, u64)>,
    el_def: &'static ElementDef,
    cnt: u64,
    span: Span,
) -> EvalResult<()> {
    for (existing, n) in list.iter_mut() {
        if existing.z == el_def.z {
            *n = n
                .checked_add(cnt)
                .ok_or_else(|| Diagnostic::overflow(span, "Chemical formula atom count overflow"))?;
            return Ok(());
        }
    }
    list.push((el_def, cnt));
    Ok(())
}
