#![forbid(unsafe_code)]

//! Pure-Rust arbitrary-precision math, CAS, dimensional analysis, chemistry,
//! and Lisp-1 evaluation engine for `scalk-ios` (zero unsafe code, zero C math deps).

pub mod big;
pub mod builtins;
pub mod chem;
pub mod constants;
pub mod dim;
pub mod docs;
pub mod dsp;
pub mod eval;
pub mod io_export;
pub mod lexer;
pub mod limits;
pub mod linalg;
pub mod num;
pub mod parser;
pub mod poly;
pub mod prelude;
pub mod span;
pub mod special;
pub mod units;
pub mod value;
