#![forbid(unsafe_code)]

//! Unified built-in function registry (metadata + dispatch) for `scalk`.
//! Single source of truth powering runtime evaluation, `(doc ...)`, `(apropos ...)`,
//! live Eldoc, and the `?` / `F1` Help overlay.

use std::cmp::Ordering;

use crate::engine::big::ops::{Pow, RemRounding};
use crate::engine::big::rand::RandState;
use crate::engine::big::{Complex, Float, Integer};

use crate::engine::chem::{lookup_element_by_name_or_sym, lookup_element_by_z, parse_formula_counts};
use crate::engine::constants::lookup_phys_const;
use crate::engine::dim::{DimVec, UnitTag};
use crate::engine::dsp::{convolve_or_correlate, fft_vec};
use crate::engine::limits::{MAX_AMORT_MONTHS, MAX_INVEST_YEARS, MAX_LIST_LEN, MAX_MPZ_BITS};
use crate::engine::linalg;
use crate::engine::num::{
    NumCtx, abs_val, add_vals, bits_to_ieee754, cbrt_val, div_vals, exp_val, ieee754_bits,
    inv_trig_val, ln_val, mul_vals, neg_val, pow_vals, rationalize_float, round_int_val, sqrt_val,
    sub_vals, trig_val,
};
use crate::engine::poly::poly_roots;
use crate::engine::span::{Diagnostic, EvalResult, Span};
use crate::engine::special;
use crate::engine::units::{coherent_si_symbol, parse_unit_expr};
use crate::engine::value::{
    AngleMode, ComplexVal, FormatMode, FormatOpts, MatrixVal, Quantity, TableVal, UncVal, Val,
    format_eng_quantity, format_float_str, make_exact_val, make_inexact_val, make_si_quantity,
    quantity_display_magnitude,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DocCat {
    Keys,
    Math,
    SymStats,
    Eng,
    Units,
    ConstElem,
}

#[derive(Debug, Clone, Copy)]
pub struct BuiltinDoc {
    pub name: &'static str,
    pub sig: &'static str,
    pub summary: &'static str,
    pub cat: DocCat,
}

pub const BUILTIN_DOCS: &[BuiltinDoc] = &[
    // Special forms & Session
    BuiltinDoc { name: "define", sig: "(define x expr) | (define (f a ...) body...)", summary: "Bind a variable or function in current scope", cat: DocCat::Math },
    BuiltinDoc { name: "defun", sig: "(defun name (params...) [\"doc\"] body...)", summary: "Define a named function (supports . rest and &rest)", cat: DocCat::Math },
    BuiltinDoc { name: "setq", sig: "(setq x e1 y e2 ...)", summary: "Elisp-style multi-pair assignment", cat: DocCat::Math },
    BuiltinDoc { name: "set!", sig: "(set! x expr)", summary: "Mutate an existing binding", cat: DocCat::Math },
    BuiltinDoc { name: "lambda", sig: "(lambda (params...) body...)", summary: "Create an anonymous closure (aliases: fn, λ)", cat: DocCat::Math },
    BuiltinDoc { name: "let", sig: "(let ((x e) ...) body...) | (let loop ((i 0)) ...)", summary: "Lexical bindings or named tail-recursive loop", cat: DocCat::Math },
    BuiltinDoc { name: "let*", sig: "(let* ((x e1) (y e2)) body...)", summary: "Sequential lexical bindings", cat: DocCat::Math },
    BuiltinDoc { name: "if", sig: "(if cond then [else])", summary: "Conditional branch", cat: DocCat::Math },
    BuiltinDoc { name: "cond", sig: "(cond (test body...) ... (else body...))", summary: "Multi-branch conditional (supports t and else)", cat: DocCat::Math },
    BuiltinDoc { name: "when", sig: "(when cond body...)", summary: "Evaluate body if cond is truthy", cat: DocCat::Math },
    BuiltinDoc { name: "unless", sig: "(unless cond body...)", summary: "Evaluate body if cond is falsy", cat: DocCat::Math },
    BuiltinDoc { name: "and", sig: "(and e1 e2 ...)", summary: "Short-circuit logical AND", cat: DocCat::Math },
    BuiltinDoc { name: "or", sig: "(or e1 e2 ...)", summary: "Short-circuit logical OR", cat: DocCat::Math },
    BuiltinDoc { name: "begin", sig: "(begin e1 e2 ...)", summary: "Evaluate forms sequentially (alias: progn)", cat: DocCat::Math },
    BuiltinDoc { name: "quote", sig: "(quote expr) | 'expr", summary: "Return unevaluated S-expression", cat: DocCat::SymStats },
    BuiltinDoc { name: "eval", sig: "(eval expr)", summary: "Evaluate a quoted S-expression in live scope", cat: DocCat::SymStats },
    BuiltinDoc { name: "doc", sig: "(doc sym) | (doc 'sym)", summary: "Show signature and documentation for a symbol", cat: DocCat::Keys },
    BuiltinDoc { name: "apropos", sig: "(apropos \"substr\")", summary: "Search functions, constants, and units by substring", cat: DocCat::Keys },
    BuiltinDoc { name: "env", sig: "(env ['all|'prelude|'builtins|'phys])", summary: "List user bindings (or specified scope)", cat: DocCat::Keys },
    BuiltinDoc { name: "hist", sig: "(hist n)", summary: "Return n-th most recent evaluation result (1 = ans)", cat: DocCat::Keys },
    BuiltinDoc { name: "reset!", sig: "(reset!)", summary: "Reset session environment and history", cat: DocCat::Keys },
    BuiltinDoc { name: "load", sig: "(load \"path.scalk\")", summary: "Load and evaluate a .scalk/.lisp file into the live session", cat: DocCat::Keys },
    BuiltinDoc { name: "import", sig: "(import \"path.scalk\")", summary: "Alias for load: import definitions from a .scalk/.lisp file", cat: DocCat::Keys },
    BuiltinDoc { name: "import-csv", sig: "(import-csv \"path.csv\" [delim])", summary: "Parse RFC 4180 CSV/TSV into a matrix or vector of rows", cat: DocCat::SymStats },
    BuiltinDoc { name: "export-csv", sig: "(export-csv \"path.csv\" val)", summary: "Atomically write a matrix, vector, or scalar to RFC 4180 CSV", cat: DocCat::SymStats },
    BuiltinDoc { name: "export-json", sig: "(export-json \"path.json\" val)", summary: "Atomically write any value with exactness & unit metadata to RFC 8259 JSON", cat: DocCat::SymStats },
    BuiltinDoc { name: "undef", sig: "(undef sym)", summary: "Remove a user binding from session scope", cat: DocCat::Keys },
    BuiltinDoc { name: "precision", sig: "(precision [bits])", summary: "Get or set MPFR working precision [53..4096]", cat: DocCat::Math },
    BuiltinDoc { name: "digits", sig: "(digits [n])", summary: "Get or set display significant digits [1..1000]", cat: DocCat::Math },
    BuiltinDoc { name: "angle-mode", sig: "(angle-mode ['rad|'deg])", summary: "Get or set global angle mode for bare trig calls", cat: DocCat::Math },
    BuiltinDoc { name: "exact-mode", sig: "(exact-mode ['exact|'float|#t|#f])", summary: "Get or set exact rational vs float division mode", cat: DocCat::Math },
    BuiltinDoc { name: "format-mode", sig: "(format-mode ['auto|'fixed|'sci|'eng])", summary: "Get or set default floating-point notation", cat: DocCat::Math },
    // Arithmetic & Comparisons
    BuiltinDoc { name: "+", sig: "(+ a b ...)", summary: "Sum numbers, vectors, matrices, quantities, or uncertainties", cat: DocCat::Math },
    BuiltinDoc { name: "-", sig: "(- x) | (- a b ...)", summary: "Negate or subtract values", cat: DocCat::Math },
    BuiltinDoc { name: "*", sig: "(* a b ...)", summary: "Multiply scalars, matrices, mat*vec, or quantities", cat: DocCat::Math },
    BuiltinDoc { name: "/", sig: "(/ x) | (/ a b ...)", summary: "Reciprocal or divide (exact rational in Exact mode)", cat: DocCat::Math },
    BuiltinDoc { name: "quot", sig: "(quot a b)", summary: "Truncated integer quotient", cat: DocCat::Math },
    BuiltinDoc { name: "rem", sig: "(rem a b)", summary: "Truncated remainder", cat: DocCat::Math },
    BuiltinDoc { name: "mod", sig: "(mod a b)", summary: "Euclidean modulo (non-negative for b > 0)", cat: DocCat::Math },
    BuiltinDoc { name: "abs", sig: "(abs x)", summary: "Absolute value / complex modulus (preserves units)", cat: DocCat::Math },
    BuiltinDoc { name: "sign", sig: "(sign x)", summary: "Sign of real number (-1, 0, or 1)", cat: DocCat::Math },
    BuiltinDoc { name: "min", sig: "(min a b ...)", summary: "Minimum of real numbers or quantities", cat: DocCat::Math },
    BuiltinDoc { name: "max", sig: "(max a b ...)", summary: "Maximum of real numbers or quantities", cat: DocCat::Math },
    BuiltinDoc { name: "clamp", sig: "(clamp x lo hi)", summary: "Clamp x to [lo, hi]", cat: DocCat::Math },
    BuiltinDoc { name: "=", sig: "(= a b ...)", summary: "Exact cross-type mathematical equality (chained)", cat: DocCat::Math },
    BuiltinDoc { name: "<", sig: "(< a b ...)", summary: "Strictly increasing comparison (chained)", cat: DocCat::Math },
    BuiltinDoc { name: "<=", sig: "(<= a b ...)", summary: "Non-decreasing comparison (chained)", cat: DocCat::Math },
    BuiltinDoc { name: ">", sig: "(> a b ...)", summary: "Strictly decreasing comparison (chained)", cat: DocCat::Math },
    BuiltinDoc { name: ">=", sig: "(>= a b ...)", summary: "Non-increasing comparison (chained)", cat: DocCat::Math },
    BuiltinDoc { name: "!=", sig: "(!= a b ...)", summary: "Pairwise distinct check (alias: /=)", cat: DocCat::Math },
    BuiltinDoc { name: "equal?", sig: "(equal? a b)", summary: "Structural and exactness equality", cat: DocCat::Math },
    BuiltinDoc { name: "eq?", sig: "(eq? a b)", summary: "Identity equality for symbols, bools, nil", cat: DocCat::Math },
    BuiltinDoc { name: "not", sig: "(not x)", summary: "Logical negation (#f and '() are falsy)", cat: DocCat::Math },
    // Powers, Roots, Logs, Trig, Hyperbolic, Rounding
    BuiltinDoc { name: "expt", sig: "(expt base exp) | (^ base exp)", summary: "Exponentiation (aliases: pow, ^; exact on perfect powers)", cat: DocCat::Math },
    BuiltinDoc { name: "sqrt", sig: "(sqrt x)", summary: "Square root (exact on squares, complex on negatives)", cat: DocCat::Math },
    BuiltinDoc { name: "cbrt", sig: "(cbrt x)", summary: "Real cube root", cat: DocCat::Math },
    BuiltinDoc { name: "nth-root", sig: "(nth-root x n)", summary: "Principal n-th root", cat: DocCat::Math },
    BuiltinDoc { name: "exp", sig: "(exp x)", summary: "Natural exponential e^x (real or complex)", cat: DocCat::Math },
    BuiltinDoc { name: "exp2", sig: "(exp2 x)", summary: "Base-2 exponential 2^x", cat: DocCat::Math },
    BuiltinDoc { name: "exp10", sig: "(exp10 x)", summary: "Base-10 exponential 10^x", cat: DocCat::Math },
    BuiltinDoc { name: "expm1", sig: "(expm1 x)", summary: "Accurate e^x - 1 near zero", cat: DocCat::Math },
    BuiltinDoc { name: "ln", sig: "(ln x)", summary: "Natural logarithm (complex principal branch for x < 0)", cat: DocCat::Math },
    BuiltinDoc { name: "log", sig: "(log x [base])", summary: "Natural log (1 arg) or log base b (2 args)", cat: DocCat::Math },
    BuiltinDoc { name: "log10", sig: "(log10 x)", summary: "Base-10 logarithm", cat: DocCat::Math },
    BuiltinDoc { name: "log2", sig: "(log2 x)", summary: "Base-2 logarithm", cat: DocCat::Math },
    BuiltinDoc { name: "log1p", sig: "(log1p x)", summary: "Accurate ln(1 + x) near zero", cat: DocCat::Math },
    BuiltinDoc { name: "hypot", sig: "(hypot x y)", summary: "Euclidean distance sqrt(x^2 + y^2)", cat: DocCat::Math },
    BuiltinDoc { name: "sin", sig: "(sin x)", summary: "Sine (respects angle mode & angular units)", cat: DocCat::Math },
    BuiltinDoc { name: "cos", sig: "(cos x)", summary: "Cosine (respects angle mode & angular units)", cat: DocCat::Math },
    BuiltinDoc { name: "tan", sig: "(tan x)", summary: "Tangent (respects angle mode & angular units)", cat: DocCat::Math },
    BuiltinDoc { name: "sind", sig: "(sind deg)", summary: "Sine in degrees (exact at multiples of 30°/90°)", cat: DocCat::Math },
    BuiltinDoc { name: "cosd", sig: "(cosd deg)", summary: "Cosine in degrees (exact at multiples of 60°/90°)", cat: DocCat::Math },
    BuiltinDoc { name: "tand", sig: "(tand deg)", summary: "Tangent in degrees (exact at multiples of 45°)", cat: DocCat::Math },
    BuiltinDoc { name: "asin", sig: "(asin x)", summary: "Inverse sine (complex when |x| > 1)", cat: DocCat::Math },
    BuiltinDoc { name: "acos", sig: "(acos x)", summary: "Inverse cosine (complex when |x| > 1)", cat: DocCat::Math },
    BuiltinDoc { name: "atan", sig: "(atan x)", summary: "Inverse tangent", cat: DocCat::Math },
    BuiltinDoc { name: "atan2", sig: "(atan2 y x)", summary: "Two-argument quadrant-aware arctangent", cat: DocCat::Math },
    BuiltinDoc { name: "asind", sig: "(asind x)", summary: "Inverse sine in degrees", cat: DocCat::Math },
    BuiltinDoc { name: "acosd", sig: "(acosd x)", summary: "Inverse cosine in degrees", cat: DocCat::Math },
    BuiltinDoc { name: "atand", sig: "(atand x)", summary: "Inverse tangent in degrees", cat: DocCat::Math },
    BuiltinDoc { name: "atan2d", sig: "(atan2d y x)", summary: "Two-argument arctangent in degrees", cat: DocCat::Math },
    BuiltinDoc { name: "csc", sig: "(csc x)", summary: "Cosecant 1/sin(x)", cat: DocCat::Math },
    BuiltinDoc { name: "sec", sig: "(sec x)", summary: "Secant 1/cos(x)", cat: DocCat::Math },
    BuiltinDoc { name: "cot", sig: "(cot x)", summary: "Cotangent 1/tan(x)", cat: DocCat::Math },
    BuiltinDoc { name: "sinh", sig: "(sinh x)", summary: "Hyperbolic sine", cat: DocCat::Math },
    BuiltinDoc { name: "cosh", sig: "(cosh x)", summary: "Hyperbolic cosine", cat: DocCat::Math },
    BuiltinDoc { name: "tanh", sig: "(tanh x)", summary: "Hyperbolic tangent", cat: DocCat::Math },
    BuiltinDoc { name: "asinh", sig: "(asinh x)", summary: "Inverse hyperbolic sine", cat: DocCat::Math },
    BuiltinDoc { name: "acosh", sig: "(acosh x)", summary: "Inverse hyperbolic cosine", cat: DocCat::Math },
    BuiltinDoc { name: "atanh", sig: "(atanh x)", summary: "Inverse hyperbolic tangent", cat: DocCat::Math },
    BuiltinDoc { name: "deg->rad", sig: "(deg->rad d)", summary: "Convert degrees to radians", cat: DocCat::Math },
    BuiltinDoc { name: "rad->deg", sig: "(rad->deg r)", summary: "Convert radians to degrees", cat: DocCat::Math },
    BuiltinDoc { name: "floor", sig: "(floor x)", summary: "Floor to exact integer", cat: DocCat::Math },
    BuiltinDoc { name: "ceil", sig: "(ceil x)", summary: "Ceiling to exact integer", cat: DocCat::Math },
    BuiltinDoc { name: "trunc", sig: "(trunc x)", summary: "Truncate toward zero to exact integer", cat: DocCat::Math },
    BuiltinDoc { name: "round", sig: "(round x [dp])", summary: "Round to exact integer (or dp decimal places)", cat: DocCat::Math },
    BuiltinDoc { name: "frac", sig: "(frac x)", summary: "Fractional part x - trunc(x)", cat: DocCat::Math },
    BuiltinDoc { name: "exact", sig: "(exact x)", summary: "Convert float to exact rational", cat: DocCat::Math },
    BuiltinDoc { name: "inexact", sig: "(inexact x)", summary: "Convert exact number to MPFR float (alias: float)", cat: DocCat::Math },
    BuiltinDoc { name: "rationalize", sig: "(rationalize x [tol])", summary: "Simplest rational within tol (default 1e-12)", cat: DocCat::Math },
    // Complex
    BuiltinDoc { name: "rect", sig: "(rect re im)", summary: "Construct rectangular complex number re + im*i", cat: DocCat::Math },
    BuiltinDoc { name: "polar", sig: "(polar r theta)", summary: "Construct complex number from polar coordinates", cat: DocCat::Math },
    BuiltinDoc { name: "re", sig: "(re z)", summary: "Real part (preserves units)", cat: DocCat::Math },
    BuiltinDoc { name: "im", sig: "(im z)", summary: "Imaginary part (preserves units)", cat: DocCat::Math },
    BuiltinDoc { name: "conj", sig: "(conj z)", summary: "Complex conjugate (preserves units)", cat: DocCat::Math },
    BuiltinDoc { name: "arg", sig: "(arg z)", summary: "Complex phase angle in (-π, π] or (-180°, 180°]", cat: DocCat::Math },
    // Special Functions & PRNG
    BuiltinDoc { name: "gamma", sig: "(gamma x)", summary: "Euler Gamma function Γ(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "lgamma", sig: "(lgamma x)", summary: "Log-gamma ln|Γ(x)|", cat: DocCat::SymStats },
    BuiltinDoc { name: "beta", sig: "(beta a b)", summary: "Euler Beta function B(a, b)", cat: DocCat::SymStats },
    BuiltinDoc { name: "lbeta", sig: "(lbeta a b)", summary: "Log-beta ln B(a, b)", cat: DocCat::SymStats },
    BuiltinDoc { name: "digamma", sig: "(digamma x)", summary: "Digamma function ψ(x) = Γ'(x)/Γ(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "zeta", sig: "(zeta s)", summary: "Riemann zeta function ζ(s)", cat: DocCat::SymStats },
    BuiltinDoc { name: "erf", sig: "(erf x)", summary: "Gauss error function", cat: DocCat::SymStats },
    BuiltinDoc { name: "erfc", sig: "(erfc x)", summary: "Complementary error function 1 - erf(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "erfinv", sig: "(erfinv y)", summary: "Inverse error function", cat: DocCat::SymStats },
    BuiltinDoc { name: "erfcinv", sig: "(erfcinv p)", summary: "Inverse complementary error function", cat: DocCat::SymStats },
    BuiltinDoc { name: "j0", sig: "(j0 x)", summary: "Bessel function of the first kind J_0(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "j1", sig: "(j1 x)", summary: "Bessel function of the first kind J_1(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "jn", sig: "(jn n x)", summary: "Bessel function of the first kind J_n(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "y0", sig: "(y0 x)", summary: "Bessel function of the second kind Y_0(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "y1", sig: "(y1 x)", summary: "Bessel function of the second kind Y_1(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "yn", sig: "(yn n x)", summary: "Bessel function of the second kind Y_n(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "ai", sig: "(ai x)", summary: "Airy function Ai(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "eint", sig: "(eint x)", summary: "Exponential integral Ei(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "li2", sig: "(li2 x)", summary: "Dilogarithm Li_2(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "agm", sig: "(agm a b)", summary: "Arithmetic-geometric mean", cat: DocCat::SymStats },
    BuiltinDoc { name: "gamma-inc", sig: "(gamma-inc a x)", summary: "Upper incomplete gamma Γ(a, x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "reg-gamma-p", sig: "(reg-gamma-p a x)", summary: "Regularized lower incomplete gamma P(a, x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "reg-gamma-q", sig: "(reg-gamma-q a x)", summary: "Regularized upper incomplete gamma Q(a, x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "reg-beta-i", sig: "(reg-beta-i x a b)", summary: "Regularized incomplete beta I_x(a, b)", cat: DocCat::SymStats },
    BuiltinDoc { name: "lambert-w", sig: "(lambert-w x [k])", summary: "Lambert W function W_0(x) or W_-1(x)", cat: DocCat::SymStats },
    BuiltinDoc { name: "seed!", sig: "(seed! n)", summary: "Seed deterministic PRNG", cat: DocCat::SymStats },
    BuiltinDoc { name: "rand", sig: "(rand [a b])", summary: "Uniform random float in [0,1) or [a,b)", cat: DocCat::SymStats },
    BuiltinDoc { name: "randn", sig: "(randn [mu sigma])", summary: "Standard normal random float N(mu, sigma^2)", cat: DocCat::SymStats },
    BuiltinDoc { name: "rand-int", sig: "(rand-int n) | (rand-int lo hi)", summary: "Random integer in [0,n) or [lo,hi]", cat: DocCat::SymStats },
    // Number Theory & Combinatorics
    BuiltinDoc { name: "gcd", sig: "(gcd a b ...)", summary: "Greatest common divisor", cat: DocCat::Math },
    BuiltinDoc { name: "lcm", sig: "(lcm a b ...)", summary: "Least common multiple", cat: DocCat::Math },
    BuiltinDoc { name: "egcd", sig: "(egcd a b)", summary: "Extended Euclidean algorithm -> [g x y] with ax+by=g", cat: DocCat::Math },
    BuiltinDoc { name: "factorial", sig: "(factorial n) | (! n)", summary: "Exact integer factorial n!", cat: DocCat::Math },
    BuiltinDoc { name: "binomial", sig: "(binomial n k) | (ncr n k)", summary: "Exact binomial coefficient C(n, k)", cat: DocCat::Math },
    BuiltinDoc { name: "npr", sig: "(npr n k)", summary: "Exact permutations P(n, k)", cat: DocCat::Math },
    BuiltinDoc { name: "fib", sig: "(fib n)", summary: "Exact n-th Fibonacci number", cat: DocCat::Math },
    BuiltinDoc { name: "lucas", sig: "(lucas n)", summary: "Exact n-th Lucas number", cat: DocCat::Math },
    BuiltinDoc { name: "prime?", sig: "(prime? n)", summary: "Primality test", cat: DocCat::Math },
    BuiltinDoc { name: "next-prime", sig: "(next-prime n)", summary: "Smallest prime strictly greater than n", cat: DocCat::Math },
    BuiltinDoc { name: "prev-prime", sig: "(prev-prime n)", summary: "Largest prime strictly less than n", cat: DocCat::Math },
    BuiltinDoc { name: "primes-up-to", sig: "(primes-up-to n)", summary: "Vector of all primes <= n (n <= 100000)", cat: DocCat::Math },
    BuiltinDoc { name: "prime-pi", sig: "(prime-pi n)", summary: "Prime-counting function π(n)", cat: DocCat::Math },
    BuiltinDoc { name: "factor", sig: "(factor n)", summary: "Prime factorization -> [[p e] ...]", cat: DocCat::Math },
    BuiltinDoc { name: "mod-expt", sig: "(mod-expt a e m)", summary: "Fast modular exponentiation a^e mod m", cat: DocCat::Math },
    BuiltinDoc { name: "mod-inv", sig: "(mod-inv a m)", summary: "Modular multiplicative inverse a^-1 mod m", cat: DocCat::Math },
    BuiltinDoc { name: "isqrt", sig: "(isqrt n)", summary: "Exact integer floor square root", cat: DocCat::Math },
    BuiltinDoc { name: "kronecker", sig: "(kronecker a b)", summary: "Kronecker/Jacobi/Legendre symbol (a|b)", cat: DocCat::Math },
    BuiltinDoc { name: "cfrac", sig: "(cfrac x [max-terms])", summary: "Continued fraction expansion [a0 a1 ...]", cat: DocCat::Math },
    BuiltinDoc { name: "partitions", sig: "(partitions n)", summary: "Exact integer partition count p(n)", cat: DocCat::Math },
    // Statistics
    BuiltinDoc { name: "sum", sig: "(sum seq)", summary: "Sum of list or vector", cat: DocCat::SymStats },
    BuiltinDoc { name: "prod", sig: "(prod seq)", summary: "Product of list or vector", cat: DocCat::SymStats },
    BuiltinDoc { name: "mean", sig: "(mean seq)", summary: "Arithmetic mean", cat: DocCat::SymStats },
    BuiltinDoc { name: "median", sig: "(median seq)", summary: "Median of real sequence", cat: DocCat::SymStats },
    BuiltinDoc { name: "variance", sig: "(variance seq)", summary: "Sample variance (n - 1 denominator)", cat: DocCat::SymStats },
    BuiltinDoc { name: "pvariance", sig: "(pvariance seq)", summary: "Population variance (n denominator)", cat: DocCat::SymStats },
    BuiltinDoc { name: "stdev", sig: "(stdev seq)", summary: "Sample standard deviation", cat: DocCat::SymStats },
    BuiltinDoc { name: "pstdev", sig: "(pstdev seq)", summary: "Population standard deviation", cat: DocCat::SymStats },
    BuiltinDoc { name: "percentile", sig: "(percentile seq p)", summary: "p-th percentile (0..100, linear interpolation)", cat: DocCat::SymStats },
    BuiltinDoc { name: "cov", sig: "(cov xs ys)", summary: "Sample covariance", cat: DocCat::SymStats },
    BuiltinDoc { name: "corr", sig: "(corr xs ys)", summary: "Pearson correlation coefficient r", cat: DocCat::SymStats },
    BuiltinDoc { name: "linreg", sig: "(linreg xs ys)", summary: "OLS linear regression -> ((slope m) (intercept b) (r2 r2) (r r))", cat: DocCat::SymStats },
    // Linear Algebra
    BuiltinDoc { name: "dot", sig: "(dot u v)", summary: "Hermitian vector dot product", cat: DocCat::Math },
    BuiltinDoc { name: "cross", sig: "(cross u v)", summary: "3D vector cross product", cat: DocCat::Math },
    BuiltinDoc { name: "norm", sig: "(norm v [p])", summary: "Vector Lp norm (default p=2; supports inf)", cat: DocCat::Math },
    BuiltinDoc { name: "mat-mul", sig: "(mat-mul A B)", summary: "Matrix-matrix or matrix-vector product", cat: DocCat::Math },
    BuiltinDoc { name: "transpose", sig: "(transpose A)", summary: "Matrix transpose A^T", cat: DocCat::Math },
    BuiltinDoc { name: "trace", sig: "(trace A)", summary: "Trace (sum of diagonal entries)", cat: DocCat::Math },
    BuiltinDoc { name: "eye", sig: "(eye n)", summary: "n×n identity matrix", cat: DocCat::Math },
    BuiltinDoc { name: "det", sig: "(det A)", summary: "Matrix determinant (exact on rationals)", cat: DocCat::Math },
    BuiltinDoc { name: "inv", sig: "(inv A)", summary: "Matrix inverse A^-1", cat: DocCat::Math },
    BuiltinDoc { name: "solve", sig: "solve(lhs = rhs, x [, [lo hi]]) | (solve A b)", summary: "Solve algebraic/nonlinear equation or linear system A*x = b", cat: DocCat::Math },
    BuiltinDoc { name: "rank", sig: "(rank A)", summary: "Matrix rank via RREF", cat: DocCat::Math },
    BuiltinDoc { name: "rref", sig: "(rref A)", summary: "Reduced row echelon form", cat: DocCat::Math },
    BuiltinDoc { name: "lu", sig: "(lu A)", summary: "LU decomposition with partial pivoting -> ((L L) (U U) (P P) (sign s))", cat: DocCat::Math },
    BuiltinDoc { name: "qr", sig: "(qr A)", summary: "Householder QR decomposition -> ((Q Q) (R R))", cat: DocCat::Math },
    BuiltinDoc { name: "chol", sig: "(chol A)", summary: "Cholesky factor L (A = L*L^T) for SPD matrix", cat: DocCat::Math },
    BuiltinDoc { name: "eig", sig: "(eig A)", summary: "Eigenvalues & eigenvectors -> ((values [...]) (vectors V))", cat: DocCat::Math },
    BuiltinDoc { name: "svd", sig: "(svd A)", summary: "Singular value decomposition -> ((U U) (S [...]) (Vt Vt))", cat: DocCat::Math },
    BuiltinDoc { name: "mat-ref", sig: "(mat-ref A r c)", summary: "0-indexed matrix element A[r, c]", cat: DocCat::Math },
    BuiltinDoc { name: "mat-rows", sig: "(mat-rows A)", summary: "Number of rows in matrix A", cat: DocCat::Math },
    BuiltinDoc { name: "mat-cols", sig: "(mat-cols A)", summary: "Number of columns in matrix A", cat: DocCat::Math },
    BuiltinDoc { name: "mat-from-rows", sig: "(mat-from-rows rows)", summary: "Construct matrix from list/vector of row vectors", cat: DocCat::Math },
    // Numerical Calculus, ODEs, DSP, Polynomials
    BuiltinDoc { name: "deriv", sig: "(deriv f x [h])", summary: "Numerical derivative via 4-step Richardson extrapolation", cat: DocCat::SymStats },
    BuiltinDoc { name: "integrate", sig: "(integrate f a b [tol])", summary: "Adaptive Gauss-Kronrod G7-K15 definite integral", cat: DocCat::SymStats },
    BuiltinDoc { name: "newton", sig: "(newton f x0 [df] [tol])", summary: "Damped Newton-Raphson root finder", cat: DocCat::SymStats },
    BuiltinDoc { name: "root", sig: "(root f a b [tol])", summary: "Bracketed Brent root finder on [a, b]", cat: DocCat::SymStats },
    BuiltinDoc { name: "ode-rk4", sig: "(ode-rk4 f y0 t0 t1 [steps])", summary: "Classical RK4 ODE solver (scalar or vector y0)", cat: DocCat::SymStats },
    BuiltinDoc { name: "ode-solve", sig: "(ode-solve f y0 t0 t1 [tol])", summary: "Adaptive Dormand-Prince RK45 ODE solver (scalar or vector)", cat: DocCat::SymStats },
    BuiltinDoc { name: "poly-roots", sig: "(poly-roots [a_n ... a_0])", summary: "All real & complex polynomial roots (Aberth-Ehrlich)", cat: DocCat::SymStats },
    BuiltinDoc { name: "fft", sig: "(fft vec)", summary: "Discrete Fourier transform (radix-2 / Bluestein, N <= 4096)", cat: DocCat::Eng },
    BuiltinDoc { name: "ifft", sig: "(ifft vec)", summary: "Inverse discrete Fourier transform", cat: DocCat::Eng },
    BuiltinDoc { name: "convolve", sig: "(convolve a b ['full|'same|'valid])", summary: "1D discrete convolution (preserves exact rationals)", cat: DocCat::Eng },
    BuiltinDoc { name: "correlate", sig: "(correlate a b ['full|'same|'valid])", summary: "1D discrete cross-correlation", cat: DocCat::Eng },
    // Units, Uncertainty & Chemistry
    BuiltinDoc { name: "pct-change", sig: "(pct-change a b)", summary: "Percentage change (b - a) / |a| × 100%", cat: DocCat::Math },
    BuiltinDoc { name: "pct-diff", sig: "(pct-diff a b)", summary: "Symmetric percentage difference |a - b| / mean(|a|, |b|) × 100%", cat: DocCat::Math },
    BuiltinDoc { name: "par", sig: "(par z1 z2 ...) | z1 || z2", summary: "Parallel combination 1 / sum(1/z_i) (unit-aware, 0-safe)", cat: DocCat::Eng },
    BuiltinDoc { name: "e12", sig: "(e12 x)", summary: "Nearest IEC 60063 E12 standard resistor value (unit-aware)", cat: DocCat::Eng },
    BuiltinDoc { name: "e24", sig: "(e24 x)", summary: "Nearest IEC 60063 E24 standard resistor value (unit-aware)", cat: DocCat::Eng },
    BuiltinDoc { name: "e96", sig: "(e96 x)", summary: "Nearest IEC 60063 E96 standard resistor value (unit-aware)", cat: DocCat::Eng },
    BuiltinDoc { name: "r-pair", sig: "(r-pair target)", summary: "Best E24 series or parallel resistor pair matching target", cat: DocCat::Eng },
    BuiltinDoc { name: "colebrook", sig: "(colebrook Re rel-rough)", summary: "Darcy-Weisbach friction factor via Colebrook-White equation", cat: DocCat::Eng },
    BuiltinDoc { name: "dew-point", sig: "(dew-point T RH)", summary: "HVAC dew-point temperature (unit-aware for degF/degC/K)", cat: DocCat::Eng },
    BuiltinDoc { name: "wet-bulb", sig: "(wet-bulb T RH)", summary: "HVAC psychrometric wet-bulb temperature (unit-aware)", cat: DocCat::Eng },
    BuiltinDoc { name: "air-enthalpy", sig: "(air-enthalpy T RH [P])", summary: "HVAC moist-air specific enthalpy (kJ/kg or BTU/lb)", cat: DocCat::Eng },
    BuiltinDoc { name: "table", sig: "table(f, start, end, step) | table([f, g], xs)", summary: "Parametric function evaluation table", cat: DocCat::SymStats },
    BuiltinDoc { name: "amort", sig: "amort(principal, rate, months [, extra])", summary: "Loan amortization schedule table with payment, principal, interest & savings", cat: DocCat::Eng },
    BuiltinDoc { name: "invest", sig: "invest(initial, monthly, rate, years)", summary: "Compound investment growth schedule table by year", cat: DocCat::Eng },
    BuiltinDoc { name: "subtotal", sig: "subtotal | (subtotal)", summary: "Running sum of values since last '; ---' section divider", cat: DocCat::Math },
    BuiltinDoc { name: "u", sig: "(u expr unit) | (qty expr unit)", summary: "Attach physical unit (e.g. (u 9.81 m/s^2))", cat: DocCat::Units },
    BuiltinDoc { name: "to", sig: "(to qty unit)", summary: "Convert quantity to compatible unit", cat: DocCat::Units },
    BuiltinDoc { name: "cv", sig: "(cv val from [to] target) | (cv qty target)", summary: "Short alias for conv/convert — convert units (fpm/cfm/gpm/psi/inH2O, compound & English names)", cat: DocCat::Units },
    BuiltinDoc { name: "conv", sig: "(conv val from [to] target) | (conv qty target)", summary: "Convert units (supports SI, Imperial, fpm/cfm/gpm/psi/inH2O, compound & English names)", cat: DocCat::Units },
    BuiltinDoc { name: "convert", sig: "(convert val from [to] target) | (convert qty target)", summary: "Full alias for conv/cv — convert quantities across units", cat: DocCat::Units },
    BuiltinDoc { name: "defunit", sig: "(defunit name val unit) | (defunit name qty)", summary: "Define a custom session unit (e.g. (defunit smoot 1.7018 m))", cat: DocCat::Units },
    BuiltinDoc { name: "si", sig: "(si qty)", summary: "Reduce quantity to coherent SI unit", cat: DocCat::Units },
    BuiltinDoc { name: "si-base", sig: "(si-base qty)", summary: "Reduce quantity strictly to SI base units", cat: DocCat::Units },
    BuiltinDoc { name: "mag", sig: "(mag qty [unit])", summary: "Extract scalar magnitude (optionally converting first)", cat: DocCat::Units },
    BuiltinDoc { name: "dim", sig: "(dim qty)", summary: "Dimensional exponent signature (e.g. L M T^-2)", cat: DocCat::Units },
    BuiltinDoc { name: "same-dim?", sig: "(same-dim? q1 q2)", summary: "Check whether two quantities have matching dimensions", cat: DocCat::Units },
    BuiltinDoc { name: "+-", sig: "(+- val err)", summary: "Create value with first-order GUM Gaussian uncertainty", cat: DocCat::Units },
    BuiltinDoc { name: "val", sig: "(val x)", summary: "Central value of an uncertainty", cat: DocCat::Units },
    BuiltinDoc { name: "err", sig: "(err x)", summary: "Absolute uncertainty ±err", cat: DocCat::Units },
    BuiltinDoc { name: "rel-err", sig: "(rel-err x)", summary: "Relative uncertainty |err / val|", cat: DocCat::Units },
    BuiltinDoc { name: "element", sig: "(element Z|'Sym|\"Name\")", summary: "IUPAC 2021 periodic table lookup (1..118)", cat: DocCat::ConstElem },
    BuiltinDoc { name: "molar-mass", sig: "(molar-mass \"H2SO4\")", summary: "Molar mass in g/mol (supports (), [], hydrates ·)", cat: DocCat::ConstElem },
    BuiltinDoc { name: "formula-counts", sig: "(formula-counts \"Fe2(SO4)3\")", summary: "Element atom counts alist from chemical formula", cat: DocCat::ConstElem },
    BuiltinDoc { name: "const-info", sig: "(const-info 'phys:G)", summary: "CODATA 2022 constant value, unit, and uncertainty", cat: DocCat::ConstElem },
    BuiltinDoc { name: "today", sig: "today | (today)", summary: "Current UTC Gregorian calendar date", cat: DocCat::Eng },
    BuiltinDoc { name: "date-diff", sig: "(date-diff d1 d2)", summary: "Exact days between two Gregorian calendar dates", cat: DocCat::Eng },
    BuiltinDoc { name: "date?", sig: "(date? x)", summary: "True if x is a Gregorian calendar date", cat: DocCat::Math },
    // Bitwise, Radix & Formatting
    BuiltinDoc { name: "bit-and", sig: "(bit-and a b ...)", summary: "Bitwise AND on integers", cat: DocCat::Eng },
    BuiltinDoc { name: "bit-or", sig: "(bit-or a b ...)", summary: "Bitwise OR on integers", cat: DocCat::Eng },
    BuiltinDoc { name: "bit-xor", sig: "(bit-xor a b ...) | a xor b", summary: "Bitwise XOR on integers (alias: xor)", cat: DocCat::Eng },
    BuiltinDoc { name: "bit-not", sig: "(bit-not a) | ~a", summary: "Bitwise NOT (~a = -a - 1)", cat: DocCat::Eng },
    BuiltinDoc { name: "bit-shl", sig: "(bit-shl a k) | a << k", summary: "Left bit shift a << k", cat: DocCat::Eng },
    BuiltinDoc { name: "bit-shr", sig: "(bit-shr a k) | a >> k", summary: "Arithmetic right bit shift a >> k", cat: DocCat::Eng },
    BuiltinDoc { name: "u8", sig: "(u8 n)", summary: "Wrap integer to unsigned 8-bit [0..255]", cat: DocCat::Eng },
    BuiltinDoc { name: "i8", sig: "(i8 n)", summary: "Wrap & sign-extend integer to signed 8-bit [-128..127]", cat: DocCat::Eng },
    BuiltinDoc { name: "u16", sig: "(u16 n)", summary: "Wrap integer to unsigned 16-bit [0..65535]", cat: DocCat::Eng },
    BuiltinDoc { name: "i16", sig: "(i16 n)", summary: "Wrap & sign-extend integer to signed 16-bit", cat: DocCat::Eng },
    BuiltinDoc { name: "u32", sig: "(u32 n)", summary: "Wrap integer to unsigned 32-bit", cat: DocCat::Eng },
    BuiltinDoc { name: "i32", sig: "(i32 n)", summary: "Wrap & sign-extend integer to signed 32-bit", cat: DocCat::Eng },
    BuiltinDoc { name: "u64", sig: "(u64 n)", summary: "Wrap integer to unsigned 64-bit", cat: DocCat::Eng },
    BuiltinDoc { name: "i64", sig: "(i64 n)", summary: "Wrap & sign-extend integer to signed 64-bit", cat: DocCat::Eng },
    BuiltinDoc { name: "bswap", sig: "(bswap n [bits])", summary: "Reverse byte order of 16-, 32-, or 64-bit integer", cat: DocCat::Eng },
    BuiltinDoc { name: "popcount", sig: "(popcount n [bits])", summary: "Count set 1-bits (unsigned mask if bits given; alias: popcnt)", cat: DocCat::Eng },
    BuiltinDoc { name: "bit-len", sig: "(bit-len n)", summary: "Minimum bit length of integer", cat: DocCat::Eng },
    BuiltinDoc { name: "ctz", sig: "(ctz n [bits])", summary: "Count trailing zero bits", cat: DocCat::Eng },
    BuiltinDoc { name: "ieee754-bits", sig: "(ieee754-bits x ['f64|'f32|'f16])", summary: "IEEE-754 unsigned bit pattern of float", cat: DocCat::Eng },
    BuiltinDoc { name: "bits->ieee754", sig: "(bits->ieee754 u ['f64|'f32|'f16])", summary: "Reconstruct float from IEEE-754 bit pattern", cat: DocCat::Eng },
    BuiltinDoc { name: "hex", sig: "(hex n [bits])", summary: "Format integer in hexadecimal (0x...)", cat: DocCat::Eng },
    BuiltinDoc { name: "bin", sig: "(bin n [bits])", summary: "Format integer in binary (0b...)", cat: DocCat::Eng },
    BuiltinDoc { name: "oct", sig: "(oct n [bits])", summary: "Format integer in octal (0o...)", cat: DocCat::Eng },
    BuiltinDoc { name: "radix", sig: "(radix n base [bits])", summary: "Format integer in base 2..36", cat: DocCat::Eng },
    BuiltinDoc { name: "sci", sig: "(sci x)", summary: "Format value in scientific notation", cat: DocCat::Eng },
    BuiltinDoc { name: "eng", sig: "(eng x)", summary: "Format in engineering notation (10^3n or SI prefix)", cat: DocCat::Eng },
    BuiltinDoc { name: "fix", sig: "(fix x dp)", summary: "Format value with fixed decimal places", cat: DocCat::Eng },
    // Collections, HOFs & Predicates
    BuiltinDoc { name: "list", sig: "(list a b ...)", summary: "Construct a list", cat: DocCat::Math },
    BuiltinDoc { name: "vec", sig: "(vec a b ...) | [a b ...]", summary: "Construct a vector (or matrix if nested equal-length rows)", cat: DocCat::Math },
    BuiltinDoc { name: "cons", sig: "(cons head tail)", summary: "Prepend head to list", cat: DocCat::Math },
    BuiltinDoc { name: "car", sig: "(car seq) | (first seq)", summary: "First element of list or vector", cat: DocCat::Math },
    BuiltinDoc { name: "cdr", sig: "(cdr seq) | (rest seq)", summary: "All elements after the first", cat: DocCat::Math },
    BuiltinDoc { name: "nth", sig: "(nth seq i)", summary: "0-indexed element access", cat: DocCat::Math },
    BuiltinDoc { name: "last", sig: "(last seq)", summary: "Last element of list or vector", cat: DocCat::Math },
    BuiltinDoc { name: "len", sig: "(len seq) | (length seq)", summary: "Length of list, vector, or string", cat: DocCat::Math },
    BuiltinDoc { name: "assoc", sig: "(assoc key alist)", summary: "Find (key val) entry in association list", cat: DocCat::Math },
    BuiltinDoc { name: "append", sig: "(append seq1 seq2 ...)", summary: "Concatenate lists or vectors (alias: concat)", cat: DocCat::Math },
    BuiltinDoc { name: "reverse", sig: "(reverse seq)", summary: "Reverse a list or vector", cat: DocCat::Math },
    BuiltinDoc { name: "range", sig: "(range end) | (range start end [step])", summary: "Generate numeric sequence vector", cat: DocCat::Math },
    BuiltinDoc { name: "linspace", sig: "(linspace a b n)", summary: "n evenly spaced points from a to b", cat: DocCat::Math },
    BuiltinDoc { name: "map", sig: "(map fn seq ...)", summary: "Apply fn elementwise across 1+ sequences", cat: DocCat::Math },
    BuiltinDoc { name: "filter", sig: "(filter pred seq)", summary: "Keep elements where pred is truthy", cat: DocCat::Math },
    BuiltinDoc { name: "fold", sig: "(fold fn init seq)", summary: "Left fold (alias: foldl)", cat: DocCat::Math },
    BuiltinDoc { name: "reduce", sig: "(reduce fn seq) | (reduce fn init seq)", summary: "Reduce sequence with binary fn", cat: DocCat::Math },
    BuiltinDoc { name: "apply", sig: "(apply fn arg... seq)", summary: "Call fn with unpacked sequence arguments", cat: DocCat::Math },
    BuiltinDoc { name: "zip", sig: "(zip seq1 seq2 ...)", summary: "Zip sequences into list of tuples", cat: DocCat::Math },
    BuiltinDoc { name: "sort", sig: "(sort seq [cmp])", summary: "Sort sequence ascending or by comparator", cat: DocCat::Math },
    BuiltinDoc { name: "any?", sig: "(any? pred seq)", summary: "True if pred holds for any element", cat: DocCat::Math },
    BuiltinDoc { name: "all?", sig: "(all? pred seq)", summary: "True if pred holds for all elements", cat: DocCat::Math },
];

pub fn lookup_builtin_doc(name: &str) -> Option<&'static BuiltinDoc> {
    let canonical = match name {
        "pow" | "^" => "expt",
        "!" => "factorial",
        "ncr" => "binomial",
        "float" => "inexact",
        "fn" | "λ" => "lambda",
        "progn" => "begin",
        "qty" => "u",
        "first" => "car",
        "rest" => "cdr",
        "length" => "len",
        "concat" => "append",
        "foldl" => "fold",
        "/=" => "!=",
        "jacobi" | "legendre" => "kronecker",
        _ => name,
    };
    BUILTIN_DOCS.iter().find(|d| d.name == canonical)
}

/// Pure non-HOF builtin dispatcher (HOFs & numerical callbacks are handled iteratively in `eval.rs`).
pub fn call_builtin(
    name: &str,
    args: &[Val],
    ctx: NumCtx,
    fmt_opts: FormatOpts,
    rng: &mut RandState<'static>,
    span: Span,
) -> EvalResult<Val> {
    match name {
        "+" => {
            if args.is_empty() { return Ok(Val::Int(Integer::from(0))); }
            let mut acc = args[0].clone();
            for a in &args[1..] { acc = add_vals(&acc, a, ctx, span)?; }
            Ok(acc)
        }
        "-" => {
            if args.is_empty() { return Err(Diagnostic::arity(span, "-", "at least 1", 0)); }
            if args.len() == 1 { return neg_val(&args[0], span); }
            let mut acc = args[0].clone();
            for a in &args[1..] { acc = sub_vals(&acc, a, ctx, span)?; }
            Ok(acc)
        }
        "*" => {
            if args.is_empty() { return Ok(Val::Int(Integer::from(1))); }
            let mut acc = args[0].clone();
            for a in &args[1..] { acc = mul_vals(&acc, a, ctx, span)?; }
            Ok(acc)
        }
        "/" => {
            if args.is_empty() { return Err(Diagnostic::arity(span, "/", "at least 1", 0)); }
            if args.len() == 1 {
                return div_vals(&Val::Int(Integer::from(1)), &args[0], ctx, span);
            }
            let mut acc = args[0].clone();
            for a in &args[1..] { acc = div_vals(&acc, a, ctx, span)?; }
            Ok(acc)
        }
        "quot" | "rem" | "mod" => eval_int_div_op(name, args, ctx, span),
        "abs" => { check_arity(name, args, 1, span)?; abs_val(&args[0], ctx, span) }
        "sign" => {
            check_arity(name, args, 1, span)?;
            let ord = args[0].cmp_real(&Val::Int(Integer::from(0)), span)?;
            Ok(match ord {
                Some(Ordering::Greater) => Val::Int(Integer::from(1)),
                Some(Ordering::Less) => Val::Int(Integer::from(-1)),
                _ => Val::Int(Integer::from(0)),
            })
        }
        "min" | "max" => {
            if args.is_empty() { return Err(Diagnostic::arity(span, name, "at least 1", 0)); }
            let want_less = name == "min";
            let mut best = &args[0];
            for a in &args[1..] {
                let ord = a.cmp_real(best, span)?;
                if (want_less && ord == Some(Ordering::Less)) || (!want_less && ord == Some(Ordering::Greater)) {
                    best = a;
                }
            }
            Ok(best.clone())
        }
        "clamp" => {
            check_arity(name, args, 3, span)?;
            if args[0].cmp_real(&args[1], span)? == Some(Ordering::Less) {
                Ok(args[1].clone())
            } else if args[0].cmp_real(&args[2], span)? == Some(Ordering::Greater) {
                Ok(args[2].clone())
            } else {
                Ok(args[0].clone())
            }
        }
        "=" | "<" | "<=" | ">" | ">=" => eval_chained_cmp(name, args, span),
        "!=" | "/=" => {
            if args.len() < 2 { return Err(Diagnostic::arity(span, name, "at least 2", args.len())); }
            for i in 0..args.len() {
                for j in (i + 1)..args.len() {
                    if args[i].math_eq(&args[j], span)? {
                        return Ok(Val::Bool(false));
                    }
                }
            }
            Ok(Val::Bool(true))
        }
        "equal?" => { check_arity(name, args, 2, span)?; Ok(Val::Bool(args[0].structural_eq(&args[1]))) }
        "eq?" => { check_arity(name, args, 2, span)?; Ok(Val::Bool(eval_eq_identity(&args[0], &args[1]))) }
        "not" => { check_arity(name, args, 1, span)?; Ok(Val::Bool(!args[0].is_truthy())) }
        // Powers, Roots, Exponentials, Logs
        "expt" | "pow" | "^" => { check_arity(name, args, 2, span)?; pow_vals(&args[0], &args[1], ctx, span) }
        "sqrt" => { check_arity(name, args, 1, span)?; sqrt_val(&args[0], ctx, span) }
        "cbrt" => { check_arity(name, args, 1, span)?; cbrt_val(&args[0], ctx, span) }
        "nth-root" => {
            check_arity(name, args, 2, span)?;
            let inv_n = div_vals(&Val::Int(Integer::from(1)), &args[1], NumCtx { exact_mode: true, ..ctx }, span)?;
            pow_vals(&args[0], &inv_n, ctx, span)
        }
        "exp" => { check_arity(name, args, 1, span)?; exp_val(&args[0], ctx, span) }
        "exp2" => { check_arity(name, args, 1, span)?; Ok(Val::Float(expect_float(&args[0], ctx.prec, name, span)?.exp2())) }
        "exp10" => { check_arity(name, args, 1, span)?; Ok(Val::Float(expect_float(&args[0], ctx.prec, name, span)?.exp10())) }
        "expm1" => { check_arity(name, args, 1, span)?; Ok(Val::Float(expect_float(&args[0], ctx.prec, name, span)?.exp_m1())) }
        "ln" => { check_arity(name, args, 1, span)?; ln_val(&args[0], ctx, span) }
        "log" => {
            if args.len() == 1 {
                ln_val(&args[0], ctx, span)
            } else if args.len() == 2 {
                let lx = ln_val(&args[0], ctx, span)?;
                let lb = ln_val(&args[1], ctx, span)?;
                if matches!(&lb, Val::Int(n) if *n == 0) || lb.to_float(ctx.prec).is_some_and(|f| f.is_zero()) {
                    return Err(Diagnostic::domain(span, "'log' base cannot be 1"));
                }
                div_vals(&lx, &lb, NumCtx { exact_mode: false, ..ctx }, span)
            } else {
                Err(Diagnostic::arity(span, "log", "1 or 2", args.len()))
            }
        }
        "log10" => {
            check_arity(name, args, 1, span)?;
            if let Val::Unc(u) = &args[0] {
                if u.val <= 0 { return Err(Diagnostic::domain(span, "'log10' requires positive value")); }
                let val = Float::with_val(ctx.prec, &u.val).log10();
                let ln10 = Float::with_val(ctx.prec, 10).ln();
                let err = Float::with_val(ctx.prec, &u.err) / (Float::with_val(ctx.prec, &u.val).abs() * ln10);
                return Ok(Val::Unc(Box::new(UncVal { val, err })));
            }
            let f = expect_float(&args[0], ctx.prec, name, span)?;
            if f <= 0 {
                let lx = ln_val(&args[0], ctx, span)?;
                let ln10 = Val::Float(Float::with_val(ctx.prec, 10).ln());
                return div_vals(&lx, &ln10, ctx, span);
            }
            Ok(Val::Float(f.log10()))
        }
        "log2" => {
            check_arity(name, args, 1, span)?;
            let f = expect_float(&args[0], ctx.prec, name, span)?;
            if f <= 0 {
                let lx = ln_val(&args[0], ctx, span)?;
                let ln2 = Val::Float(Float::with_val(ctx.prec, 2).ln());
                return div_vals(&lx, &ln2, ctx, span);
            }
            Ok(Val::Float(f.log2()))
        }
        "log1p" => {
            check_arity(name, args, 1, span)?;
            let f = expect_float(&args[0], ctx.prec, name, span)?;
            if f <= -1 { return Err(Diagnostic::domain(span, "'log1p' requires x > -1")); }
            Ok(Val::Float(f.ln_1p()))
        }
        "hypot" => {
            check_arity(name, args, 2, span)?;
            let x = expect_float(&args[0], ctx.prec, name, span)?;
            let y = expect_float(&args[1], ctx.prec, name, span)?;
            Ok(Val::Float(x.hypot(&y)))
        }
        // Trig & Hyperbolic
        "sin" | "cos" | "tan" => { check_arity(name, args, 1, span)?; trig_val(name, &args[0], false, ctx, span) }
        "sind" => { check_arity(name, args, 1, span)?; trig_val("sin", &args[0], true, ctx, span) }
        "cosd" => { check_arity(name, args, 1, span)?; trig_val("cos", &args[0], true, ctx, span) }
        "tand" => { check_arity(name, args, 1, span)?; trig_val("tan", &args[0], true, ctx, span) }
        "csc" => { check_arity(name, args, 1, span)?; let s = trig_val("sin", &args[0], false, ctx, span)?; div_vals(&Val::Int(Integer::from(1)), &s, ctx, span) }
        "sec" => { check_arity(name, args, 1, span)?; let c = trig_val("cos", &args[0], false, ctx, span)?; div_vals(&Val::Int(Integer::from(1)), &c, ctx, span) }
        "cot" => { check_arity(name, args, 1, span)?; let t = trig_val("tan", &args[0], false, ctx, span)?; div_vals(&Val::Int(Integer::from(1)), &t, ctx, span) }
        "asin" | "acos" | "atan" => { check_arity(name, args, 1, span)?; inv_trig_val(name, &args[0], false, ctx, span) }
        "asind" => { check_arity(name, args, 1, span)?; inv_trig_val("asin", &args[0], true, ctx, span) }
        "acosd" => { check_arity(name, args, 1, span)?; inv_trig_val("acos", &args[0], true, ctx, span) }
        "atand" => { check_arity(name, args, 1, span)?; inv_trig_val("atan", &args[0], true, ctx, span) }
        "atan2" | "atan2d" => {
            check_arity(name, args, 2, span)?;
            let (y, x) = match (&args[0], &args[1]) {
                (Val::Qty(qa), Val::Qty(qb)) => {
                    if qa.dim != qb.dim {
                        return Err(Diagnostic::dimension(span, "'atan2' requires two quantities of the same dimension"));
                    }
                    (expect_float(&qa.mag, ctx.prec, name, span)?, expect_float(&qb.mag, ctx.prec, name, span)?)
                }
                _ => (expect_float(&args[0], ctx.prec, name, span)?, expect_float(&args[1], ctx.prec, name, span)?),
            };
            let use_deg = name == "atan2d" || ctx.angle_mode == AngleMode::Deg;
            let res = if use_deg { y.atan2_u(&x, 360) } else { y.atan2(&x) };
            Ok(Val::Float(res))
        }
        "sinh" | "cosh" | "tanh" | "sech" | "csch" | "coth" | "asinh" | "acosh" | "atanh" => {
            eval_hyperbolic(name, args, ctx, span)
        }
        "deg->rad" => {
            check_arity(name, args, 1, span)?;
            let f = expect_float(&args[0], ctx.prec, name, span)?;
            let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
            Ok(Val::Float(f * pi / 180))
        }
        "rad->deg" => {
            check_arity(name, args, 1, span)?;
            let f = expect_float(&args[0], ctx.prec, name, span)?;
            let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
            Ok(Val::Float(f * 180 / pi))
        }
        // Rounding & Exactness
        "floor" | "ceil" | "trunc" => { check_arity(name, args, 1, span)?; round_int_val(name, &args[0], span) }
        "round" => {
            if args.len() == 1 {
                round_int_val("round", &args[0], span)
            } else if args.len() == 2 {
                let dp = expect_i32(&args[1], "round", span)?;
                let f = expect_float(&args[0], ctx.prec, "round", span)?;
                let scale = Float::with_val(ctx.prec, 10).pow(dp);
                Ok(Val::Float((f * &scale).round_even() / scale))
            } else {
                Err(Diagnostic::arity(span, "round", "1 or 2", args.len()))
            }
        }
        "frac" => {
            check_arity(name, args, 1, span)?;
            let tr = round_int_val("trunc", &args[0], span)?;
            sub_vals(&args[0], &tr, ctx, span)
        }
        "exact" => { check_arity(name, args, 1, span)?; make_exact_val(args[0].clone(), span) }
        "inexact" | "float" => { check_arity(name, args, 1, span)?; make_inexact_val(args[0].clone(), ctx.prec, span) }
        "rationalize" => {
            if args.is_empty() || args.len() > 2 {
                return Err(Diagnostic::arity(span, "rationalize", "1 or 2", args.len()));
            }
            let x = expect_float(&args[0], ctx.prec, "rationalize", span)?;
            let tol = if args.len() == 2 {
                expect_float(&args[1], ctx.prec, "rationalize", span)?
            } else {
                Float::with_val(ctx.prec, 1e-12)
            };
            rationalize_float(&x, &tol, ctx.prec, span)
        }
        // Complex (unit-aware unwrap/rewrap)
        "rect" => {
            check_arity(name, args, 2, span)?;
            if args[0].is_exact() && args[1].is_exact() && args[0].is_real() && args[1].is_real() {
                Ok(Val::complex_exact(args[0].to_rational().unwrap(), args[1].to_rational().unwrap()))
            } else {
                let re = expect_float(&args[0], ctx.prec, "rect", span)?;
                let im = expect_float(&args[1], ctx.prec, "rect", span)?;
                Ok(Val::complex_float(Complex::with_val(ctx.prec, (re, im))))
            }
        }
        "polar" => {
            check_arity(name, args, 2, span)?;
            let (angle_rad, exact_quadrant) = match &args[1] {
                Val::Qty(q) if q.tag == UnitTag::AngleDeg => {
                    let deg = q.mag.to_float(ctx.prec).ok_or_else(|| {
                        Diagnostic::type_err(span, "'polar' angle must be real")
                    })?;
                    let quad = exact_deg_quadrant(&deg);
                    let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
                    (deg * pi / 180, quad)
                }
                Val::Qty(q) if q.tag == UnitTag::AngleRad => {
                    let rad = q.mag.to_float(ctx.prec).ok_or_else(|| {
                        Diagnostic::type_err(span, "'polar' angle must be real")
                    })?;
                    (rad, None)
                }
                Val::Qty(q) => {
                    return Err(Diagnostic::dimension(
                        span,
                        format!("'polar' angle expects angle unit (°/deg/rad), got [{}]", q.disp_pretty),
                    ));
                }
                other => {
                    let mut th = expect_float(other, ctx.prec, "polar", span)?;
                    let quad = if ctx.angle_mode == AngleMode::Deg {
                        let q = exact_deg_quadrant(&th);
                        let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
                        th = th * pi / 180;
                        q
                    } else {
                        None
                    };
                    (th, quad)
                }
            };
            let (cos_v, sin_v) = match exact_quadrant {
                Some(0) => (Float::with_val(ctx.prec, 1), Float::with_val(ctx.prec, 0)),
                Some(1) => (Float::with_val(ctx.prec, 0), Float::with_val(ctx.prec, 1)),
                Some(2) => (Float::with_val(ctx.prec, -1), Float::with_val(ctx.prec, 0)),
                Some(3) => (Float::with_val(ctx.prec, 0), Float::with_val(ctx.prec, -1)),
                _ => (angle_rad.clone().cos(), angle_rad.sin()),
            };
            if let Val::Qty(q) = &args[0] {
                let r = q.mag.to_float(ctx.prec).ok_or_else(|| {
                    Diagnostic::type_err(span, "'polar' magnitude must be real")
                })?;
                let mut out = q.clone();
                out.mag = Box::new(Val::complex_float(Complex::with_val(
                    ctx.prec,
                    (&r * cos_v, &r * sin_v),
                )));
                return Ok(Val::Qty(out));
            }
            let r = expect_float(&args[0], ctx.prec, "polar", span)?;
            Ok(Val::complex_float(Complex::with_val(
                ctx.prec,
                (&r * cos_v, &r * sin_v),
            )))
        }
        "re" | "im" | "conj" | "arg" => eval_complex_accessor(name, args, ctx, span),
        // Special Functions & PRNG
        "gamma" | "lgamma" | "digamma" | "zeta" | "erf" | "erfc" | "erfinv" | "erfcinv"
        | "j0" | "j1" | "y0" | "y1" | "ai" | "eint" | "li2" => {
            check_arity(name, args, 1, span)?;
            let f = expect_float(&args[0], ctx.prec, name, span)?;
            special::eval_mpfr_unary_special(name, f, ctx.prec, span)
        }
        "jn" | "yn" => {
            check_arity(name, args, 2, span)?;
            let n = expect_i32(&args[0], name, span)?;
            if n.unsigned_abs() > 10_000 {
                return Err(Diagnostic::domain(span, format!("'{name}' order |n| must be <= 10000")));
            }
            let x = expect_float(&args[1], ctx.prec, name, span)?;
            if name == "yn" && x <= 0 {
                return Err(Diagnostic::domain(span, "'yn' requires x > 0"));
            }
            Ok(Val::Float(if name == "jn" { x.jn(n) } else { x.yn(n) }))
        }
        "beta" => {
            check_arity(name, args, 2, span)?;
            let a = expect_float(&args[0], ctx.prec, name, span)?;
            let b = expect_float(&args[1], ctx.prec, name, span)?;
            Ok(Val::Float(special::beta_mpfr(&a, &b, ctx.prec, span)?))
        }
        "lbeta" => {
            check_arity(name, args, 2, span)?;
            let a = expect_float(&args[0], ctx.prec, name, span)?;
            let b = expect_float(&args[1], ctx.prec, name, span)?;
            Ok(Val::Float(special::lbeta_mpfr(a, b, ctx.prec, span)?))
        }
        "agm" => {
            check_arity(name, args, 2, span)?;
            let a = expect_float(&args[0], ctx.prec, name, span)?;
            let b = expect_float(&args[1], ctx.prec, name, span)?;
            if a < 0 || b < 0 { return Err(Diagnostic::domain(span, "'agm' requires non-negative reals")); }
            Ok(Val::Float(a.agm(&b)))
        }
        "gamma-inc" => {
            check_arity(name, args, 2, span)?;
            let a = expect_float(&args[0], ctx.prec, name, span)?;
            let x = expect_float(&args[1], ctx.prec, name, span)?;
            Ok(Val::Float(special::gamma_inc_mpfr(a, &x, ctx.prec, span)?))
        }
        "reg-gamma-p" | "reg-gamma-q" => {
            check_arity(name, args, 2, span)?;
            let a = expect_float(&args[0], ctx.prec, name, span)?;
            let x = expect_float(&args[1], ctx.prec, name, span)?;
            Ok(Val::Float(special::reg_gamma_pq(&a, &x, name == "reg-gamma-p", ctx.prec, span)?))
        }
        "reg-beta-i" => {
            check_arity(name, args, 3, span)?;
            let x = expect_float(&args[0], ctx.prec, name, span)?;
            let a = expect_float(&args[1], ctx.prec, name, span)?;
            let b = expect_float(&args[2], ctx.prec, name, span)?;
            Ok(Val::Float(special::reg_beta_i(&x, &a, &b, ctx.prec, span)?))
        }
        "lambert-w" => {
            if args.is_empty() || args.len() > 2 {
                return Err(Diagnostic::arity(span, "lambert-w", "1 or 2", args.len()));
            }
            let x = expect_float(&args[0], ctx.prec, name, span)?;
            let k = if args.len() == 2 { expect_i32(&args[1], name, span)? } else { 0 };
            Ok(Val::Float(special::lambert_w_mpfr(&x, k, ctx.prec, span)?))
        }
        "seed!" => {
            check_arity(name, args, 1, span)?;
            let n = expect_int(&args[0], name, span)?;
            rng.seed(n);
            Ok(Val::Int(n.clone()))
        }
        "rand" => {
            let u = Float::with_val(ctx.prec, Float::random_cont(rng));
            if args.is_empty() {
                Ok(Val::Float(u))
            } else if args.len() == 2 {
                let a = expect_float(&args[0], ctx.prec, "rand", span)?;
                let b = expect_float(&args[1], ctx.prec, "rand", span)?;
                Ok(Val::Float(&a + u * (b - &a)))
            } else {
                Err(Diagnostic::arity(span, "rand", "0 or 2", args.len()))
            }
        }
        "randn" => {
            let z = Float::with_val(ctx.prec, Float::random_normal(rng));
            if args.is_empty() {
                Ok(Val::Float(z))
            } else if args.len() == 2 {
                let mu = expect_float(&args[0], ctx.prec, "randn", span)?;
                let sigma = expect_float(&args[1], ctx.prec, "randn", span)?;
                Ok(Val::Float(mu + z * sigma))
            } else {
                Err(Diagnostic::arity(span, "randn", "0 or 2", args.len()))
            }
        }
        "rand-int" => {
            if args.len() == 1 {
                let n = expect_int(&args[0], "rand-int", span)?;
                if *n <= 0 { return Err(Diagnostic::domain(span, "'rand-int' bound must be positive")); }
                Ok(Val::Int(n.clone().random_below(rng)))
            } else if args.len() == 2 {
                let lo = expect_int(&args[0], "rand-int", span)?;
                let hi = expect_int(&args[1], "rand-int", span)?;
                if hi < lo { return Err(Diagnostic::domain(span, "'rand-int' requires lo <= hi")); }
                let width: Integer = Integer::from(hi - lo) + 1;
                Ok(Val::Int(lo + width.random_below(rng)))
            } else {
                Err(Diagnostic::arity(span, "rand-int", "1 or 2", args.len()))
            }
        }
        // Number Theory & Combinatorics
        "gcd" => {
            if args.is_empty() { return Ok(Val::Int(Integer::from(0))); }
            let mut acc = expect_int(&args[0], "gcd", span)?.clone().abs();
            for a in &args[1..] { acc = acc.gcd(expect_int(a, "gcd", span)?); }
            Ok(Val::Int(acc))
        }
        "lcm" => {
            if args.is_empty() { return Ok(Val::Int(Integer::from(1))); }
            let mut acc = expect_int(&args[0], "lcm", span)?.clone().abs();
            for a in &args[1..] { acc = acc.lcm(expect_int(a, "lcm", span)?); }
            let v = Val::Int(acc);
            v.check_bit_guard(span)?;
            Ok(v)
        }
        "egcd" => {
            check_arity(name, args, 2, span)?;
            let a = expect_int(&args[0], "egcd", span)?;
            let b = expect_int(&args[1], "egcd", span)?;
            let (g, x, y) = a.clone().extended_gcd(b.clone(), Integer::new());
            Ok(Val::Vec(vec![Val::Int(g), Val::Int(x), Val::Int(y)]))
        }
        "factorial" | "!" => {
            check_arity(name, args, 1, span)?;
            Ok(Val::Int(special::factorial_int(expect_int(&args[0], name, span)?, span)?))
        }
        "binomial" | "ncr" => {
            check_arity(name, args, 2, span)?;
            Ok(Val::Int(special::binomial_int(expect_int(&args[0], name, span)?, expect_int(&args[1], name, span)?, span)?))
        }
        "npr" => {
            check_arity(name, args, 2, span)?;
            let n = expect_int(&args[0], "npr", span)?;
            let k = expect_int(&args[1], "npr", span)?;
            if *k < 0 || *n < 0 || k > n { return Ok(Val::Int(Integer::from(0))); }
            let c = special::binomial_int(n, k, span)?;
            let kf = special::factorial_int(k, span)?;
            let res = Val::Int(c * kf);
            res.check_bit_guard(span)?;
            Ok(res)
        }
        "fib" => { check_arity(name, args, 1, span)?; Ok(Val::Int(special::fib_int(expect_int(&args[0], "fib", span)?, span)?)) }
        "lucas" => { check_arity(name, args, 1, span)?; Ok(Val::Int(special::lucas_int(expect_int(&args[0], "lucas", span)?, span)?)) }
        "prime?" => { check_arity(name, args, 1, span)?; Ok(Val::Bool(special::is_prime_int(expect_int(&args[0], "prime?", span)?))) }
        "next-prime" => { check_arity(name, args, 1, span)?; Ok(Val::Int(special::next_prime_int(expect_int(&args[0], "next-prime", span)?))) }
        "prev-prime" => { check_arity(name, args, 1, span)?; Ok(Val::Int(special::prev_prime_int(expect_int(&args[0], "prev-prime", span)?, span)?)) }
        "primes-up-to" => {
            check_arity(name, args, 1, span)?;
            let lim = args[0].as_usize().ok_or_else(|| Diagnostic::domain(span, "'primes-up-to' expects non-negative integer"))?;
            let ps = special::primes_up_to(lim, span)?;
            Ok(Val::Vec(ps.into_iter().map(|p| Val::Int(Integer::from(p))).collect()))
        }
        "prime-pi" => {
            check_arity(name, args, 1, span)?;
            let lim = args[0].as_usize().ok_or_else(|| Diagnostic::domain(span, "'prime-pi' expects non-negative integer"))?;
            let ps = special::primes_up_to(lim, span)?;
            Ok(Val::Int(Integer::from(ps.len())))
        }
        "factor" => {
            check_arity(name, args, 1, span)?;
            let fs = special::factor_int(expect_int(&args[0], "factor", span)?, span)?;
            Ok(Val::Vec(fs.into_iter().map(|(p, e)| Val::Vec(vec![Val::Int(p), Val::Int(Integer::from(e))])).collect()))
        }
        "mod-expt" => {
            check_arity(name, args, 3, span)?;
            let a = expect_int(&args[0], "mod-expt", span)?;
            let e = expect_int(&args[1], "mod-expt", span)?;
            let m = expect_int(&args[2], "mod-expt", span)?;
            if *m <= 0 { return Err(Diagnostic::domain(span, "'mod-expt' modulus must be positive")); }
            let res = a.clone().pow_mod(e, m).map_err(|_| {
                Diagnostic::domain(span, "'mod-expt': base is not invertible modulo m for negative exponent")
            })?;
            Ok(Val::Int(res))
        }
        "mod-inv" => {
            check_arity(name, args, 2, span)?;
            let a = expect_int(&args[0], "mod-inv", span)?;
            let m = expect_int(&args[1], "mod-inv", span)?;
            if *m <= 0 { return Err(Diagnostic::domain(span, "'mod-inv' modulus must be positive")); }
            let res = a.clone().invert(m).map_err(|_| {
                Diagnostic::domain(span, "'mod-inv': inverse does not exist (gcd(a, m) != 1)")
            })?;
            Ok(Val::Int(res))
        }
        "isqrt" => {
            check_arity(name, args, 1, span)?;
            let n = expect_int(&args[0], "isqrt", span)?;
            if *n < 0 { return Err(Diagnostic::domain(span, "'isqrt' requires a non-negative integer")); }
            Ok(Val::Int(n.clone().sqrt()))
        }
        "kronecker" | "jacobi" | "legendre" => {
            check_arity(name, args, 2, span)?;
            let a = expect_int(&args[0], name, span)?;
            let b = expect_int(&args[1], name, span)?;
            Ok(Val::Int(Integer::from(a.kronecker(b))))
        }
        "cfrac" => {
            if args.is_empty() || args.len() > 2 { return Err(Diagnostic::arity(span, "cfrac", "1 or 2", args.len())); }
            let max_t = if args.len() == 2 { args[1].as_usize().unwrap_or(20) } else { 20 };
            let cf = special::continued_fraction(&args[0], max_t, ctx.prec, span)?;
            Ok(Val::Vec(cf.into_iter().map(Val::Int).collect()))
        }
        "partitions" => {
            check_arity(name, args, 1, span)?;
            let n = args[0].as_usize().ok_or_else(|| Diagnostic::domain(span, "'partitions' expects non-negative integer"))?;
            Ok(Val::Int(special::partitions_int(n, span)?))
        }
        // Statistics
        "sum" | "prod" | "mean" | "median" | "variance" | "pvariance" | "stdev" | "pstdev"
        | "percentile" | "cov" | "corr" | "linreg" => eval_stats(name, args, ctx, span),
        // Linear Algebra
        "dot" => {
            check_arity(name, args, 2, span)?;
            linalg::dot_product(expect_seq(&args[0], "dot", span)?, expect_seq(&args[1], "dot", span)?, ctx, span)
        }
        "cross" => {
            check_arity(name, args, 2, span)?;
            linalg::cross_product(expect_seq(&args[0], "cross", span)?, expect_seq(&args[1], "cross", span)?, ctx, span)
        }
        "norm" => {
            if args.is_empty() || args.len() > 2 { return Err(Diagnostic::arity(span, "norm", "1 or 2", args.len())); }
            linalg::vec_norm(expect_seq(&args[0], "norm", span)?, args.get(1), ctx, span)
        }
        "mat-mul" => {
            check_arity(name, args, 2, span)?;
            match (&args[0], &args[1]) {
                (Val::Matrix(a), Val::Matrix(b)) => linalg::mat_mul(a, b, ctx, span),
                (Val::Matrix(a), Val::Vec(b)) => linalg::mat_vec_mul(a, b, ctx, span),
                _ => Err(Diagnostic::type_err(span, "'mat-mul' expects (Matrix, Matrix) or (Matrix, Vec)")),
            }
        }
        "transpose" => { check_arity(name, args, 1, span)?; Ok(Val::Matrix(linalg::transpose(expect_matrix(&args[0], "transpose", span)?))) }
        "trace" => { check_arity(name, args, 1, span)?; linalg::trace(expect_matrix(&args[0], "trace", span)?, ctx, span) }
        "eye" => {
            check_arity(name, args, 1, span)?;
            let n = args[0].as_usize().ok_or_else(|| Diagnostic::domain(span, "'eye' expects positive integer"))?;
            Ok(Val::Matrix(linalg::eye(n, span)?))
        }
        "det" => { check_arity(name, args, 1, span)?; linalg::det(expect_matrix(&args[0], "det", span)?, ctx, span) }
        "inv" => { check_arity(name, args, 1, span)?; Ok(Val::Matrix(linalg::inv(expect_matrix(&args[0], "inv", span)?, ctx, span)?)) }
        "solve" => {
            check_arity(name, args, 2, span)?;
            let a = expect_matrix(&args[0], "solve", span)?;
            match &args[1] {
                Val::Vec(b) | Val::List(b) => Ok(Val::Vec(linalg::solve_vec(a, b, ctx, span)?)),
                Val::Matrix(b) => Ok(Val::Matrix(linalg::solve_mat(a, b, ctx, span, "solve")?)),
                _ => Err(Diagnostic::type_err(span, "'solve' RHS must be a vector or matrix")),
            }
        }
        "rank" => {
            check_arity(name, args, 1, span)?;
            let (_, r) = linalg::rref(expect_matrix(&args[0], "rank", span)?, ctx, span)?;
            Ok(Val::Int(Integer::from(r)))
        }
        "rref" => {
            check_arity(name, args, 1, span)?;
            let (m, _) = linalg::rref(expect_matrix(&args[0], "rref", span)?, ctx, span)?;
            Ok(Val::Matrix(m))
        }
        "lu" => { check_arity(name, args, 1, span)?; linalg::lu_decomp(expect_matrix(&args[0], "lu", span)?, ctx, span) }
        "qr" => { check_arity(name, args, 1, span)?; linalg::qr_decomp(expect_matrix(&args[0], "qr", span)?, ctx, span) }
        "chol" => { check_arity(name, args, 1, span)?; Ok(Val::Matrix(linalg::cholesky(expect_matrix(&args[0], "chol", span)?, ctx, span)?)) }
        "eig" => { check_arity(name, args, 1, span)?; linalg::eig(expect_matrix(&args[0], "eig", span)?, ctx, span) }
        "svd" => { check_arity(name, args, 1, span)?; linalg::svd(expect_matrix(&args[0], "svd", span)?, ctx, span) }
        "mat-ref" => {
            check_arity(name, args, 3, span)?;
            let m = expect_matrix(&args[0], "mat-ref", span)?;
            let r = args[1].as_usize().ok_or_else(|| Diagnostic::domain(span, "Invalid row index"))?;
            let c = args[2].as_usize().ok_or_else(|| Diagnostic::domain(span, "Invalid col index"))?;
            if r >= m.rows || c >= m.cols {
                return Err(Diagnostic::domain(span, format!("Index ({r}, {c}) out of bounds for {}×{} matrix", m.rows, m.cols)));
            }
            Ok(m.data[r * m.cols + c].clone())
        }
        "mat-rows" => { check_arity(name, args, 1, span)?; Ok(Val::Int(Integer::from(expect_matrix(&args[0], "mat-rows", span)?.rows))) }
        "mat-cols" => { check_arity(name, args, 1, span)?; Ok(Val::Int(Integer::from(expect_matrix(&args[0], "mat-cols", span)?.cols))) }
        "mat-from-rows" => {
            check_arity(name, args, 1, span)?;
            let rows_seq = expect_seq(&args[0], "mat-from-rows", span)?;
            if rows_seq.is_empty() { return Err(Diagnostic::shape(span, "Cannot construct empty matrix")); }
            let cols = expect_seq(&rows_seq[0], "mat-from-rows", span)?.len();
            let mut data = Vec::with_capacity(rows_seq.len() * cols);
            for r in rows_seq {
                let rs = expect_seq(r, "mat-from-rows", span)?;
                if rs.len() != cols { return Err(Diagnostic::shape(span, "All matrix rows must have equal length")); }
                data.extend_from_slice(rs);
            }
            Ok(Val::Matrix(linalg::make_matrix(rows_seq.len(), cols, data, span)?))
        }
        // DSP & Polynomials
        "fft" | "ifft" => {
            check_arity(name, args, 1, span)?;
            let seq = expect_seq(&args[0], name, span)?;
            Ok(Val::Vec(fft_vec(seq, name == "ifft", ctx.prec, span)?))
        }
        "convolve" | "correlate" => {
            if args.len() < 2 || args.len() > 3 { return Err(Diagnostic::arity(span, name, "2 or 3", args.len())); }
            let a = expect_seq(&args[0], name, span)?;
            let b = expect_seq(&args[1], name, span)?;
            let mode = match args.get(2) {
                None => "full",
                Some(Val::Sym(s) | Val::Str(s)) => s.as_str(),
                _ => return Err(Diagnostic::type_err(span, "Mode must be 'full, 'same, or 'valid")),
            };
            Ok(Val::Vec(convolve_or_correlate(a, b, mode, name == "correlate", ctx, span)?))
        }
        "poly-roots" => {
            check_arity(name, args, 1, span)?;
            let seq = expect_seq(&args[0], "poly-roots", span)?;
            Ok(Val::Vec(poly_roots(seq, ctx, span)?))
        }
        "date-diff" => {
            check_arity(name, args, 2, span)?;
            let (Val::Date(d1), Val::Date(d2)) = (&args[0], &args[1]) else {
                return Err(Diagnostic::type_err(
                    span,
                    "'date-diff' expects two calendar dates (e.g. date-diff(@2026-01-01, @2026-12-31))",
                ));
            };
            let diff = d2
                .checked_sub(*d1)
                .ok_or_else(|| Diagnostic::overflow(span, "Date difference overflow"))?;
            Ok(crate::engine::num::make_days_qty(diff))
        }
        // Units, Uncertainty, Chemistry, Constants, Percentage & Field Engineering
        "si" | "si-base" | "dim" | "same-dim?" | "+-" | "val" | "err" | "rel-err"
        | "element" | "molar-mass" | "formula-counts" | "const-info" => {
            eval_science_builtins(name, args, ctx, fmt_opts, span)
        }
        "__pct" | "__add_pct" | "__sub_pct" | "__unc_pct" | "pct-change" | "pct-diff" => {
            eval_pct_builtins(name, args, ctx, span)
        }
        "par" | "e12" | "e24" | "e96" | "r-pair" | "colebrook" | "dew-point" | "wet-bulb"
        | "air-enthalpy" => eval_field_eng_builtins(name, args, ctx, span),
        "amort" | "invest" => eval_finance_table_builtins(name, args, ctx, span),
        // Bitwise, Fixed-Width Casts, Radix & Formatting
        "bit-and" | "&" | "bit-or" | "|" | "bit-xor" | "xor" | "bit-not" | "~"
        | "bit-shl" | "<<" | "bit-shr" | ">>"
        | "u8" | "i8" | "u16" | "i16" | "u32" | "i32" | "u64" | "i64" | "bswap"
        | "popcount" | "popcnt" | "bit-len" | "ctz" | "ieee754-bits" | "bits->ieee754"
        | "hex" | "bin" | "oct" | "radix" | "sci" | "eng" | "fix" => {
            eval_bitwise_and_format(name, args, ctx, fmt_opts, span)
        }
        "error" => {
            check_arity(name, args, 1, span)?;
            let msg = match &args[0] {
                Val::Str(s) | Val::Sym(s) => s.clone(),
                other => other.format_full(fmt_opts).primary,
            };
            Err(Diagnostic::domain(span, msg))
        }
        // Collections, Strings & Predicates
        _ => eval_collections_and_preds(name, args, ctx, span),
    }
}

fn check_arity(name: &str, args: &[Val], expected: usize, span: Span) -> EvalResult<()> {
    if args.len() != expected {
        return Err(Diagnostic::arity(span, name, &expected.to_string(), args.len()));
    }
    Ok(())
}

fn expect_int<'a>(v: &'a Val, name: &str, span: Span) -> EvalResult<&'a Integer> {
    match v {
        Val::Int(n) => Ok(n),
        _ => Err(Diagnostic::type_err(span, format!("'{name}' expects an exact integer, got '{}'", v.type_name()))),
    }
}

fn expect_i32(v: &Val, name: &str, span: Span) -> EvalResult<i32> {
    v.as_i64()
        .and_then(|x| i32::try_from(x).ok())
        .ok_or_else(|| Diagnostic::type_err(span, format!("'{name}' expects a small integer")))
}

fn expect_float(v: &Val, prec: u32, name: &str, span: Span) -> EvalResult<Float> {
    v.to_float(prec).ok_or_else(|| {
        Diagnostic::type_err(span, format!("'{name}' expects a real number, got '{}'", v.type_name()))
    })
}

fn expect_seq<'a>(v: &'a Val, name: &str, span: Span) -> EvalResult<&'a [Val]> {
    match v {
        Val::List(xs) | Val::Vec(xs) => Ok(xs.as_slice()),
        _ => Err(Diagnostic::type_err(span, format!("'{name}' expects a list or vector, got '{}'", v.type_name()))),
    }
}

fn expect_matrix<'a>(v: &'a Val, name: &str, span: Span) -> EvalResult<&'a MatrixVal> {
    match v {
        Val::Matrix(m) => Ok(m),
        _ => Err(Diagnostic::type_err(span, format!("'{name}' expects a matrix, got '{}'", v.type_name()))),
    }
}

fn eval_eq_identity(a: &Val, b: &Val) -> bool {
    match (a, b) {
        (Val::Nil, Val::Nil) => true,
        (Val::Bool(x), Val::Bool(y)) => x == y,
        (Val::Sym(x), Val::Sym(y)) => x == y,
        (Val::Int(x), Val::Int(y)) => x == y,
        (Val::List(x), Val::List(y)) if x.is_empty() && y.is_empty() => true,
        _ => false,
    }
}

fn eval_chained_cmp(op: &str, args: &[Val], span: Span) -> EvalResult<Val> {
    if args.len() < 2 {
        return Err(Diagnostic::arity(span, op, "at least 2", args.len()));
    }
    for pair in args.windows(2) {
        let ok = if op == "=" {
            pair[0].math_eq(&pair[1], span)?
        } else {
            let ord = pair[0].cmp_real(&pair[1], span)?;
            matches!(
                (op, ord),
                ("<", Some(Ordering::Less))
                    | ("<=", Some(Ordering::Less | Ordering::Equal))
                    | (">", Some(Ordering::Greater))
                    | (">=", Some(Ordering::Greater | Ordering::Equal))
            )
        };
        if !ok {
            return Ok(Val::Bool(false));
        }
    }
    Ok(Val::Bool(true))
}

fn eval_int_div_op(op: &str, args: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    check_arity(op, args, 2, span)?;
    if let (Val::Int(a), Val::Int(b)) = (&args[0], &args[1]) {
        if *b == 0 { return Err(Diagnostic::div_zero(span)); }
        return Ok(Val::Int(match op {
            "quot" => Integer::from(a / b),
            "rem" => Integer::from(a % b),
            "mod" => a.clone().rem_euc(b),
            _ => unreachable!(),
        }));
    }
    let a = expect_float(&args[0], ctx.prec, op, span)?;
    let b = expect_float(&args[1], ctx.prec, op, span)?;
    if b.is_zero() { return Err(Diagnostic::div_zero(span)); }
    let res = match op {
        "quot" => (a / b).trunc(),
        "rem" => a.clone() - (a / &b).trunc() * b,
        "mod" => {
            let mut r = a.clone() - (a / &b).floor() * &b;
            if b > 0 && r < 0 { r += b; }
            r
        }
        _ => unreachable!(),
    };
    Ok(Val::Float(res))
}

fn eval_hyperbolic(op: &str, args: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    check_arity(op, args, 1, span)?;
    let needs_complex = matches!(args[0], Val::Complex(_))
        || (op == "acosh" && args[0].to_float(ctx.prec).is_some_and(|f| f < 1))
        || (op == "atanh" && args[0].to_float(ctx.prec).is_some_and(|f| f.clone().abs() >= 1));

    if needs_complex {
        let z = args[0].to_complex(ctx.prec).ok_or_else(|| Diagnostic::type_err(span, format!("'{op}' expects number")))?;
        let res = match op {
            "sinh" => z.sinh(),
            "cosh" => z.cosh(),
            "tanh" => z.tanh(),
            "sech" => Complex::with_val(ctx.prec, 1) / z.cosh(),
            "csch" => Complex::with_val(ctx.prec, 1) / z.sinh(),
            "coth" => Complex::with_val(ctx.prec, 1) / z.tanh(),
            "asinh" => z.asinh(),
            "acosh" => z.acosh(),
            "atanh" => z.atanh(),
            _ => unreachable!(),
        };
        return Ok(Val::complex_float(res));
    }
    let f = expect_float(&args[0], ctx.prec, op, span)?;
    let res = match op {
        "sinh" => f.sinh(),
        "cosh" => f.cosh(),
        "tanh" => f.tanh(),
        "sech" => f.sech(),
        "csch" => { if f.is_zero() { return Err(Diagnostic::div_zero(span)); } f.csch() }
        "coth" => { if f.is_zero() { return Err(Diagnostic::div_zero(span)); } f.coth() }
        "asinh" => f.asinh(),
        "acosh" => f.acosh(),
        "atanh" => f.atanh(),
        _ => unreachable!(),
    };
    Ok(Val::Float(res))
}

fn eval_complex_accessor(op: &str, args: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    check_arity(op, args, 1, span)?;
    // Unwrap/rewrap Quantity containing Complex (e.g. `(abs (u 3+4i Ohm)) => 5 Ohm`)
    if let Val::Qty(q) = &args[0] {
        if op == "arg" {
            return eval_complex_accessor("arg", &[(*q.mag).clone()], ctx, span);
        }
        let inner = eval_complex_accessor(op, &[(*q.mag).clone()], ctx, span)?;
        let mut out = q.clone();
        out.mag = Box::new(inner);
        return Ok(Val::Qty(out));
    }
    match (op, &args[0]) {
        ("re", Val::Complex(c)) => match c.as_ref() {
            ComplexVal::Exact(re, _) => Ok(Val::rat_normalized(re.clone())),
            ComplexVal::Float(z) => Ok(Val::Float(z.real().clone())),
        },
        ("im", Val::Complex(c)) => match c.as_ref() {
            ComplexVal::Exact(_, im) => Ok(Val::rat_normalized(im.clone())),
            ComplexVal::Float(z) => Ok(Val::Float(z.imag().clone())),
        },
        ("im", v) if v.is_real() => Ok(Val::Int(Integer::from(0))),
        ("conj", Val::Complex(c)) => match c.as_ref() {
            ComplexVal::Exact(re, im) => Ok(Val::complex_exact(re.clone(), -im.clone())),
            ComplexVal::Float(z) => Ok(Val::complex_float(z.clone().conj())),
        },
        ("re" | "conj", v) if v.is_real() => Ok(v.clone()),
        ("arg", v) if v.is_number() => {
            let z = v.to_complex(ctx.prec).unwrap();
            let mut a = z.arg().real().clone();
            if ctx.angle_mode == AngleMode::Deg {
                let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
                a = a * 180 / pi;
            }
            Ok(Val::Float(a))
        }
        _ => Err(Diagnostic::type_err(span, format!("'{op}' expects a number or quantity"))),
    }
}

fn eval_stats(op: &str, args: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    match op {
        "sum" => {
            check_arity(op, args, 1, span)?;
            let seq = expect_seq(&args[0], "sum", span)?;
            if seq.is_empty() { return Ok(Val::Int(Integer::from(0))); }
            let mut acc = seq[0].clone();
            for x in &seq[1..] { acc = add_vals(&acc, x, ctx, span)?; }
            Ok(acc)
        }
        "prod" => {
            check_arity(op, args, 1, span)?;
            let seq = expect_seq(&args[0], "prod", span)?;
            if seq.is_empty() { return Ok(Val::Int(Integer::from(1))); }
            let mut acc = seq[0].clone();
            for x in &seq[1..] { acc = mul_vals(&acc, x, ctx, span)?; }
            Ok(acc)
        }
        "mean" => {
            check_arity(op, args, 1, span)?;
            let seq = expect_seq(&args[0], "mean", span)?;
            if seq.is_empty() { return Err(Diagnostic::domain(span, "'mean' requires a non-empty sequence")); }
            let s = eval_stats("sum", args, ctx, span)?;
            div_vals(&s, &Val::Int(Integer::from(seq.len())), ctx, span)
        }
        "median" => {
            check_arity(op, args, 1, span)?;
            let mut xs = expect_seq(&args[0], "median", span)?.to_vec();
            if xs.is_empty() { return Err(Diagnostic::domain(span, "'median' requires a non-empty sequence")); }
            sort_reals(&mut xs, span)?;
            let n = xs.len();
            if n % 2 == 1 {
                Ok(xs[n / 2].clone())
            } else {
                let sum = add_vals(&xs[n / 2 - 1], &xs[n / 2], ctx, span)?;
                div_vals(&sum, &Val::Int(Integer::from(2)), ctx, span)
            }
        }
        "variance" | "pvariance" | "stdev" | "pstdev" => {
            check_arity(op, args, 1, span)?;
            let seq = expect_seq(&args[0], op, span)?;
            let sample = matches!(op, "variance" | "stdev");
            let min_n = if sample { 2 } else { 1 };
            if seq.len() < min_n {
                return Err(Diagnostic::domain(span, format!("'{op}' requires at least {min_n} value(s)")));
            }
            let mu = eval_stats("mean", args, ctx, span)?;
            let mut acc = Val::Int(Integer::from(0));
            for x in seq {
                let d = sub_vals(x, &mu, ctx, span)?;
                let sq = mul_vals(&d, &d, ctx, span)?;
                acc = add_vals(&acc, &sq, ctx, span)?;
            }
            let denom = if sample { seq.len() - 1 } else { seq.len() };
            let var = div_vals(&acc, &Val::Int(Integer::from(denom)), ctx, span)?;
            if matches!(op, "stdev" | "pstdev") {
                sqrt_val(&var, ctx, span)
            } else {
                Ok(var)
            }
        }
        "percentile" => {
            check_arity(op, args, 2, span)?;
            let mut xs = expect_seq(&args[0], "percentile", span)?.to_vec();
            if xs.is_empty() { return Err(Diagnostic::domain(span, "'percentile' requires non-empty sequence")); }
            let p = expect_float(&args[1], ctx.prec, "percentile", span)?;
            if !(0..=100).contains(&p) { return Err(Diagnostic::domain(span, "'percentile' p must be in [0, 100]")); }
            sort_reals(&mut xs, span)?;
            let idx_f = Float::with_val(ctx.prec, p / 100) * Float::with_val(ctx.prec, (xs.len() - 1) as u64);
            let lo = idx_f.clone().floor().to_integer().and_then(|i| i.to_usize()).unwrap_or(0);
            let hi = idx_f.clone().ceil().to_integer().and_then(|i| i.to_usize()).unwrap_or(lo).min(xs.len() - 1);
            if lo == hi {
                return Ok(xs[lo].clone());
            }
            let frac = idx_f - Float::with_val(ctx.prec, lo as u64);
            let diff = sub_vals(&xs[hi], &xs[lo], ctx, span)?;
            let step = mul_vals(&diff, &Val::Float(frac), ctx, span)?;
            add_vals(&xs[lo], &step, ctx, span)
        }
        "cov" | "corr" | "linreg" => {
            check_arity(op, args, 2, span)?;
            let xs = expect_seq(&args[0], op, span)?;
            let ys = expect_seq(&args[1], op, span)?;
            if xs.len() != ys.len() || xs.len() < 2 {
                return Err(Diagnostic::shape(span, format!("'{op}' requires two equal-length sequences with >= 2 points")));
            }
            let mx = eval_stats("mean", &[Val::Vec(xs.to_vec())], ctx, span)?;
            let my = eval_stats("mean", &[Val::Vec(ys.to_vec())], ctx, span)?;
            let mut sxx = Val::Int(Integer::from(0));
            let mut syy = Val::Int(Integer::from(0));
            let mut sxy = Val::Int(Integer::from(0));
            for (x, y) in xs.iter().zip(ys.iter()) {
                let dx = sub_vals(x, &mx, ctx, span)?;
                let dy = sub_vals(y, &my, ctx, span)?;
                sxx = add_vals(&sxx, &mul_vals(&dx, &dx, ctx, span)?, ctx, span)?;
                syy = add_vals(&syy, &mul_vals(&dy, &dy, ctx, span)?, ctx, span)?;
                sxy = add_vals(&sxy, &mul_vals(&dx, &dy, ctx, span)?, ctx, span)?;
            }
            if op == "cov" {
                return div_vals(&sxy, &Val::Int(Integer::from(xs.len() - 1)), ctx, span);
            }
            let denom = sqrt_val(&mul_vals(&sxx, &syy, ctx, span)?, ctx, span)?;
            let r = div_vals(&sxy, &denom, ctx, span)?;
            if op == "corr" {
                return Ok(r);
            }
            let slope = div_vals(&sxy, &sxx, ctx, span)?;
            let intercept = sub_vals(&my, &mul_vals(&slope, &mx, ctx, span)?, ctx, span)?;
            let r2 = mul_vals(&r, &r, ctx, span)?;
            Ok(Val::List(vec![
                Val::List(vec![Val::Sym("slope".to_string()), slope]),
                Val::List(vec![Val::Sym("intercept".to_string()), intercept]),
                Val::List(vec![Val::Sym("r2".to_string()), r2]),
                Val::List(vec![Val::Sym("r".to_string()), r]),
            ]))
        }
        _ => unreachable!(),
    }
}

fn sort_reals(xs: &mut [Val], span: Span) -> EvalResult<()> {
    if xs.len() <= 1 {
        return Ok(());
    }
    // Validate comparability upfront so `sort_by` always sees a total weak ordering.
    for x in xs.iter() {
        x.cmp_real(&xs[0], span)?;
    }
    xs.sort_by(|a, b| a.cmp_real(b, span).ok().flatten().unwrap_or(Ordering::Equal));
    Ok(())
}

fn eval_science_builtins(
    op: &str,
    args: &[Val],
    ctx: NumCtx,
    fmt_opts: FormatOpts,
    span: Span,
) -> EvalResult<Val> {
    match op {
        "si" | "si-base" => {
            check_arity(op, args, 1, span)?;
            let Val::Qty(q) = &args[0] else {
                return Ok(args[0].clone());
            };
            let ascii = if op == "si" {
                coherent_si_symbol(q.dim, false)
            } else {
                q.dim.format_si_base(false)
            };
            let pretty = if op == "si" {
                coherent_si_symbol(q.dim, true)
            } else {
                q.dim.format_si_base(true)
            };
            Ok(make_si_quantity((*q.mag).clone(), q.dim, &ascii, &pretty))
        }
        "dim" => {
            check_arity(op, args, 1, span)?;
            match &args[0] {
                Val::Qty(q) => Ok(Val::Str(q.dim.format_signature())),
                v if v.is_number() => Ok(Val::Str("1".to_string())),
                other => Err(Diagnostic::type_err(span, format!("'dim' expects quantity or number, got '{}'", other.type_name()))),
            }
        }
        "same-dim?" => {
            check_arity(op, args, 2, span)?;
            let d1 = match &args[0] { Val::Qty(q) => q.dim, _ => DimVec::ZERO };
            let d2 = match &args[1] { Val::Qty(q) => q.dim, _ => DimVec::ZERO };
            Ok(Val::Bool(d1 == d2))
        }
        "+-" => {
            check_arity(op, args, 2, span)?;
            if let (Val::Qty(qa), Val::Qty(qb)) = (&args[0], &args[1]) {
                if qa.dim != qb.dim {
                    return Err(Diagnostic::dimension(span, "Uncertainty value and error must have matching units"));
                }
                let vf = expect_float(&qa.mag, ctx.prec, "+-", span)?;
                let ef = expect_float(&qb.mag, ctx.prec, "+-", span)?.abs();
                let mut out = qa.clone();
                out.mag = Box::new(Val::Unc(Box::new(UncVal { val: vf, err: ef })));
                Ok(Val::Qty(out))
            } else {
                let vf = expect_float(&args[0], ctx.prec, "+-", span)?;
                let ef = expect_float(&args[1], ctx.prec, "+-", span)?.abs();
                Ok(Val::Unc(Box::new(UncVal { val: vf, err: ef })))
            }
        }
        "val" | "err" | "rel-err" => {
            check_arity(op, args, 1, span)?;
            match &args[0] {
                Val::Unc(u) => match op {
                    "val" => Ok(Val::Float(u.val.clone())),
                    "err" => Ok(Val::Float(u.err.clone())),
                    "rel-err" => {
                        if u.val.is_zero() { return Err(Diagnostic::div_zero(span)); }
                        Ok(Val::Float(Float::with_val(ctx.prec, &u.err) / u.val.clone().abs()))
                    }
                    _ => unreachable!(),
                },
                Val::Qty(q) => {
                    if let Val::Unc(u) = q.mag.as_ref() {
                        if op == "rel-err" {
                            if u.val.is_zero() { return Err(Diagnostic::div_zero(span)); }
                            return Ok(Val::Float(Float::with_val(ctx.prec, &u.err) / u.val.clone().abs()));
                        }
                        let mut out = q.clone();
                        out.mag = Box::new(Val::Float(if op == "val" { u.val.clone() } else { u.err.clone() }));
                        if op == "err" { out.disp_offset = None; }
                        return Ok(Val::Qty(out));
                    }
                    Err(Diagnostic::type_err(span, format!("'{op}' expects an uncertainty value '(+- v e)'")))
                }
                _ => Err(Diagnostic::type_err(span, format!("'{op}' expects an uncertainty value '(+- v e)'"))),
            }
        }
        "element" => {
            check_arity(op, args, 1, span)?;
            let el_def = match &args[0] {
                Val::Int(z) => {
                    let zu = z.to_u8().ok_or_else(|| Diagnostic::domain(span, "Atomic number must be 1..118"))?;
                    lookup_element_by_z(zu).ok_or_else(|| Diagnostic::domain(span, "Atomic number must be 1..118"))?
                }
                Val::Sym(s) | Val::Str(s) => lookup_element_by_name_or_sym(s)
                    .map_err(|msg| Diagnostic::domain(span, msg))?,
                other => return Err(Diagnostic::type_err(span, format!("'element' expects atomic number, symbol, or name, got '{}'", other.type_name()))),
            };
            let pu = parse_unit_expr("g/mol", ctx.prec, span)?;
            let mass_q = crate::engine::value::make_quantity_from_unit(
                Val::Float(Float::with_val(ctx.prec, el_def.mass_u)),
                &pu,
                ctx.prec,
            );
            let eneg_v = match el_def.eneg {
                Some(e) => Val::Float(Float::with_val(ctx.prec, e)),
                None => Val::Nil,
            };
            Ok(Val::List(vec![
                Val::List(vec![Val::Sym("Z".to_string()), Val::Int(Integer::from(el_def.z))]),
                Val::List(vec![Val::Sym("sym".to_string()), Val::Str(el_def.sym.to_string())]),
                Val::List(vec![Val::Sym("name".to_string()), Val::Str(el_def.name.to_string())]),
                Val::List(vec![Val::Sym("mass".to_string()), mass_q]),
                Val::List(vec![Val::Sym("eneg".to_string()), eneg_v]),
                Val::List(vec![Val::Sym("group".to_string()), Val::Int(Integer::from(el_def.group))]),
                Val::List(vec![Val::Sym("period".to_string()), Val::Int(Integer::from(el_def.period))]),
                Val::List(vec![Val::Sym("category".to_string()), Val::Str(el_def.category.to_string())]),
            ]))
        }
        "molar-mass" => {
            check_arity(op, args, 1, span)?;
            let formula = match &args[0] {
                Val::Str(s) | Val::Sym(s) => s.as_str(),
                _ => return Err(Diagnostic::type_err(span, "'molar-mass' expects a chemical formula string like \"H2SO4\"")),
            };
            let counts = parse_formula_counts(formula, span)?;
            let mut total = Float::with_val(ctx.prec, 0);
            for (el_def, cnt) in counts {
                total += Float::with_val(ctx.prec, el_def.mass_u) * Float::with_val(ctx.prec, cnt);
            }
            let pu = parse_unit_expr("g/mol", ctx.prec, span)?;
            Ok(crate::engine::value::make_quantity_from_unit(Val::Float(total), &pu, ctx.prec))
        }
        "formula-counts" => {
            check_arity(op, args, 1, span)?;
            let formula = match &args[0] {
                Val::Str(s) | Val::Sym(s) => s.as_str(),
                _ => return Err(Diagnostic::type_err(span, "'formula-counts' expects a chemical formula string")),
            };
            let counts = parse_formula_counts(formula, span)?;
            Ok(Val::List(
                counts
                    .into_iter()
                    .map(|(e, c)| Val::List(vec![Val::Sym(e.sym.to_string()), Val::Int(Integer::from(c))]))
                    .collect(),
            ))
        }
        "const-info" => {
            check_arity(op, args, 1, span)?;
            let sym = match &args[0] {
                Val::Sym(s) | Val::Str(s) => s.as_str(),
                _ => return Err(Diagnostic::type_err(span, "'const-info' expects a constant symbol like 'phys:G")),
            };
            let c = lookup_phys_const(sym).ok_or_else(|| {
                Diagnostic::domain(span, format!("Unknown physical constant '{sym}' (use e.g. 'phys:G, 'phys:h)"))
            })?;
            let _ = fmt_opts;
            Ok(Val::List(vec![
                Val::List(vec![Val::Sym("sym".to_string()), Val::Sym(c.sym.to_string())]),
                Val::List(vec![Val::Sym("name".to_string()), Val::Str(c.name.to_string())]),
                Val::List(vec![Val::Sym("unit".to_string()), Val::Str(c.unit_pretty.to_string())]),
                Val::List(vec![Val::Sym("uncertainty".to_string()), Val::Str(c.uncertainty.to_string())]),
            ]))
        }
        _ => unreachable!(),
    }
}

fn eval_bitwise_and_format(
    op: &str,
    args: &[Val],
    ctx: NumCtx,
    fmt_opts: FormatOpts,
    span: Span,
) -> EvalResult<Val> {
    match op {
        "bit-and" | "&" => {
            if args.is_empty() { return Ok(Val::Int(Integer::from(-1))); }
            let mut acc = expect_int(&args[0], op, span)?.clone();
            for a in &args[1..] { acc &= expect_int(a, op, span)?; }
            Ok(Val::Int(acc))
        }
        "bit-or" | "|" => {
            if args.is_empty() { return Ok(Val::Int(Integer::from(0))); }
            let mut acc = expect_int(&args[0], op, span)?.clone();
            for a in &args[1..] { acc |= expect_int(a, op, span)?; }
            Ok(Val::Int(acc))
        }
        "bit-xor" | "xor" => {
            if args.is_empty() { return Ok(Val::Int(Integer::from(0))); }
            let mut acc = expect_int(&args[0], op, span)?.clone();
            for a in &args[1..] { acc ^= expect_int(a, op, span)?; }
            Ok(Val::Int(acc))
        }
        "bit-not" | "~" => {
            check_arity(op, args, 1, span)?;
            Ok(Val::Int(!expect_int(&args[0], op, span)?.clone()))
        }
        "bit-shl" | "<<" => {
            check_arity(op, args, 2, span)?;
            let a = expect_int(&args[0], op, span)?;
            let k = expect_i32(&args[1], op, span)?;
            if k < 0 { return Err(Diagnostic::domain(span, "'bit-shl' shift count must be non-negative")); }
            if a.significant_bits().saturating_add(k as u32) > MAX_MPZ_BITS {
                return Err(Diagnostic::overflow(span, format!("Bit shift exceeds {MAX_MPZ_BITS}-bit limit")));
            }
            Ok(Val::Int(a.clone() << (k as u32)))
        }
        "bit-shr" | ">>" => {
            check_arity(op, args, 2, span)?;
            let a = expect_int(&args[0], op, span)?;
            let k = expect_i32(&args[1], op, span)?;
            if k < 0 { return Err(Diagnostic::domain(span, "'bit-shr' shift count must be non-negative")); }
            Ok(Val::Int(a.clone() >> (k as u32)))
        }
        "u8" | "i8" | "u16" | "i16" | "u32" | "i32" | "u64" | "i64" => {
            check_arity(op, args, 1, span)?;
            let n = expect_int(&args[0], op, span)?;
            let (bits, signed): (u32, bool) = match op {
                "u8" => (8, false),
                "i8" => (8, true),
                "u16" => (16, false),
                "i16" => (16, true),
                "u32" => (32, false),
                "i32" => (32, true),
                "u64" => (64, false),
                "i64" => (64, true),
                _ => unreachable!(),
            };
            let modulus = Integer::from(1) << bits;
            let mask = modulus.clone() - 1;
            let wrapped = n.clone() & mask;
            if signed {
                let sign_bit = Integer::from(1) << (bits - 1);
                if wrapped >= sign_bit {
                    return Ok(Val::Int(wrapped - modulus));
                }
            }
            Ok(Val::Int(wrapped))
        }
        "bswap" => {
            if args.is_empty() || args.len() > 2 {
                return Err(Diagnostic::arity(span, "bswap", "1 or 2", args.len()));
            }
            let n = expect_int(&args[0], "bswap", span)?;
            let bits = if let Some(b) = args.get(1) {
                expect_i32(b, "bswap", span)?
            } else {
                32
            };
            if !matches!(bits, 16 | 32 | 64) {
                return Err(Diagnostic::domain(
                    span,
                    "'bswap' bit width must be 16, 32, or 64",
                ));
            }
            let mask: Integer = (Integer::from(1) << (bits as u32)) - 1;
            let masked: Integer = n.clone() & mask;
            let low = masked
                .to_u64()
                .ok_or_else(|| Diagnostic::domain(span, "'bswap' width must be 16, 32, or 64"))?;
            let swapped: u64 = match bits {
                16 => u64::from((low as u16).swap_bytes()),
                32 => u64::from((low as u32).swap_bytes()),
                _ => low.swap_bytes(),
            };
            Ok(Val::Int(Integer::from(swapped)))
        }
        "popcount" | "popcnt" => {
            if args.is_empty() || args.len() > 2 { return Err(Diagnostic::arity(span, op, "1 or 2", args.len())); }
            let mut n = expect_int(&args[0], op, span)?.clone();
            if let Some(bv) = args.get(1) {
                let bits = expect_i32(bv, op, span)?;
                if bits <= 0 || bits > 4096 { return Err(Diagnostic::domain(span, "Bit width must be 1..4096")); }
                let mask = (Integer::from(1) << (bits as u32)) - 1;
                n &= mask;
            } else if n < 0 {
                return Err(Diagnostic::domain(span, "'popcount' of negative integer requires explicit bit width"));
            }
            Ok(Val::Int(Integer::from(n.count_ones().unwrap_or(0))))
        }
        "bit-len" => {
            check_arity(op, args, 1, span)?;
            let n = expect_int(&args[0], op, span)?;
            Ok(Val::Int(Integer::from(n.significant_bits())))
        }
        "ctz" => {
            if args.is_empty() || args.len() > 2 { return Err(Diagnostic::arity(span, op, "1 or 2", args.len())); }
            let n = expect_int(&args[0], op, span)?;
            if *n == 0 {
                if let Some(bv) = args.get(1) {
                    return Ok(Val::Int(Integer::from(expect_i32(bv, op, span)?)));
                }
                return Err(Diagnostic::domain(span, "'ctz' of 0 requires explicit bit width"));
            }
            Ok(Val::Int(Integer::from(n.find_one(0).unwrap_or(0))))
        }
        "ieee754-bits" => {
            if args.is_empty() || args.len() > 2 { return Err(Diagnostic::arity(span, op, "1 or 2", args.len())); }
            let f = expect_float(&args[0], ctx.prec, op, span)?;
            let fmt = match args.get(1) {
                None => "f64",
                Some(Val::Sym(s) | Val::Str(s)) => s.as_str(),
                _ => return Err(Diagnostic::type_err(span, "Format must be 'f64, 'f32, or 'f16")),
            };
            ieee754_bits(&f, fmt, span)
        }
        "bits->ieee754" => {
            if args.is_empty() || args.len() > 2 { return Err(Diagnostic::arity(span, op, "1 or 2", args.len())); }
            let u = expect_int(&args[0], op, span)?;
            let fmt = match args.get(1) {
                None => "f64",
                Some(Val::Sym(s) | Val::Str(s)) => s.as_str(),
                _ => return Err(Diagnostic::type_err(span, "Format must be 'f64, 'f32, or 'f16")),
            };
            bits_to_ieee754(u, fmt, ctx.prec, span)
        }
        "hex" | "bin" | "oct" | "radix" => {
            let (base, bits_arg) = if op == "radix" {
                if args.len() < 2 || args.len() > 3 { return Err(Diagnostic::arity(span, "radix", "2 or 3", args.len())); }
                let b = expect_i32(&args[1], "radix", span)?;
                if !(2..=36).contains(&b) { return Err(Diagnostic::domain(span, "'radix' base must be in 2..=36")); }
                (b, args.get(2))
            } else {
                if args.is_empty() || args.len() > 2 { return Err(Diagnostic::arity(span, op, "1 or 2", args.len())); }
                let b = match op { "hex" => 16, "bin" => 2, _ => 8 };
                (b, args.get(1))
            };
            let mut n = expect_int(&args[0], op, span)?.clone();
            if let Some(bv) = bits_arg {
                let bits = expect_i32(bv, op, span)?;
                if bits <= 0 || bits > 4096 { return Err(Diagnostic::domain(span, "Bit width must be 1..4096")); }
                let mask = (Integer::from(1) << (bits as u32)) - 1;
                n &= mask;
            }
            let prefix = match op { "hex" => "0x", "bin" => "0b", "oct" => "0o", _ => "" };
            let neg = n < 0;
            let body = n.abs().to_string_radix(base);
            Ok(Val::Str(if neg { format!("-{prefix}{body}") } else { format!("{prefix}{body}") }))
        }
        "sci" => {
            check_arity(op, args, 1, span)?;
            let o = FormatOpts { mode: FormatMode::Sci, ..fmt_opts };
            let v = make_inexact_val(args[0].clone(), ctx.prec, span).unwrap_or_else(|_| args[0].clone());
            Ok(Val::Str(v.format_full(o).primary))
        }
        "eng" => {
            check_arity(op, args, 1, span)?;
            if let Val::Qty(q) = &args[0] {
                return Ok(Val::Str(format_eng_quantity(q, fmt_opts)));
            }
            let f = expect_float(&args[0], ctx.prec, "eng", span)?;
            Ok(Val::Str(format_float_str(&f, FormatOpts { mode: FormatMode::Eng, ..fmt_opts })))
        }
        "fix" => {
            check_arity(op, args, 2, span)?;
            let dp = args[1].as_usize().unwrap_or(2).min(100);
            let f = expect_float(&args[0], ctx.prec, "fix", span)?;
            Ok(Val::Str(format_float_str(&f, FormatOpts { mode: FormatMode::Fixed, display_digits: dp, ..fmt_opts })))
        }
        _ => unreachable!(),
    }
}

/// Detect exact multiples of 90° (`0°`, `90°`, `180°`, `270°`, `-90°`, etc.) so phasor literals
/// like `120∠0°` and `10∠90°` produce exact zeros without `1e-77` trig rounding residue.
fn exact_deg_quadrant(deg: &Float) -> Option<u8> {
    if !deg.is_finite() {
        return None;
    }
    let f = deg.to_f64();
    if f.abs() > 1e12 {
        return None;
    }
    let r = f.round();
    if (f - r).abs() > 1e-13 {
        return None;
    }
    let iv = r as i64;
    if iv % 90 != 0 {
        return None;
    }
    if *deg != Float::with_val(deg.prec(), iv) {
        return None;
    }
    Some(((iv / 90).rem_euclid(4)) as u8)
}

fn eval_collections_and_preds(op: &str, args: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    match op {
        "list" => Ok(Val::List(args.to_vec())),
        "vec" => {
            // Auto-promote rectangular vector of equal-length non-empty vectors into a Matrix!
            if !args.is_empty() && args.iter().all(|v| matches!(v, Val::Vec(row) if !row.is_empty())) {
                let cols = if let Val::Vec(r0) = &args[0] { r0.len() } else { 0 };
                let all_same = args.iter().all(|v| matches!(v, Val::Vec(r) if r.len() == cols));
                let all_numeric = args.iter().all(|v| {
                    matches!(v, Val::Vec(r) if r.iter().all(|x| x.is_number() || matches!(x, Val::Qty(_))))
                });
                if all_same && all_numeric && args.len() <= crate::engine::limits::MAX_MATRIX_DIM && cols <= crate::engine::limits::MAX_MATRIX_DIM {
                    let mut data = Vec::with_capacity(args.len() * cols);
                    for v in args {
                        if let Val::Vec(r) = v { data.extend_from_slice(r); }
                    }
                    return Ok(Val::Matrix(MatrixVal { rows: args.len(), cols, data }));
                }
            }
            Ok(Val::Vec(args.to_vec()))
        }
        "cons" => {
            check_arity(op, args, 2, span)?;
            let mut out = vec![args[0].clone()];
            match &args[1] {
                Val::Nil => {}
                Val::List(xs) => out.extend_from_slice(xs),
                other => out.push(other.clone()),
            }
            Ok(Val::List(out))
        }
        "car" | "first" => {
            check_arity(op, args, 1, span)?;
            let seq = expect_seq(&args[0], op, span)?;
            seq.first().cloned().ok_or_else(|| Diagnostic::domain(span, format!("'{op}' called on empty sequence")))
        }
        "cdr" | "rest" => {
            check_arity(op, args, 1, span)?;
            match &args[0] {
                Val::List(xs) => Ok(if xs.len() <= 1 { Val::List(Vec::new()) } else { Val::List(xs[1..].to_vec()) }),
                Val::Vec(xs) => Ok(if xs.len() <= 1 { Val::Vec(Vec::new()) } else { Val::Vec(xs[1..].to_vec()) }),
                Val::Nil => Ok(Val::List(Vec::new())),
                _ => Err(Diagnostic::type_err(span, format!("'{op}' expects a list or vector"))),
            }
        }
        "cadr" | "second" => {
            check_arity(op, args, 1, span)?;
            let seq = expect_seq(&args[0], op, span)?;
            seq.get(1).cloned().ok_or_else(|| Diagnostic::domain(span, format!("'{op}' requires at least 2 elements")))
        }
        "nth" => {
            check_arity(op, args, 2, span)?;
            let idx = args[1].as_usize().ok_or_else(|| Diagnostic::domain(span, "'nth' index must be non-negative integer"))?;
            if let Val::Table(t) = &args[0] {
                return t
                    .rows
                    .get(idx)
                    .cloned()
                    .map(Val::Vec)
                    .ok_or_else(|| Diagnostic::domain(span, format!("Row index {idx} out of bounds (rows {})", t.rows.len())));
            }
            let seq = expect_seq(&args[0], op, span)?;
            seq.get(idx).cloned().ok_or_else(|| Diagnostic::domain(span, format!("Index {idx} out of bounds (length {})", seq.len())))
        }
        "last" => {
            check_arity(op, args, 1, span)?;
            let seq = expect_seq(&args[0], op, span)?;
            seq.last().cloned().ok_or_else(|| Diagnostic::domain(span, "'last' called on empty sequence"))
        }
        "len" | "length" => {
            check_arity(op, args, 1, span)?;
            let n = match &args[0] {
                Val::Nil => 0,
                Val::List(xs) | Val::Vec(xs) => xs.len(),
                Val::Str(s) => s.chars().count(),
                Val::Matrix(m) => m.rows,
                Val::Table(t) => t.rows.len(),
                other => return Err(Diagnostic::type_err(span, format!("'{op}' expects sequence or string, got '{}'", other.type_name()))),
            };
            Ok(Val::Int(Integer::from(n)))
        }
        "assoc" => {
            check_arity(op, args, 2, span)?;
            let seq = expect_seq(&args[1], "assoc", span)?;
            for item in seq {
                if let Val::List(pair) | Val::Vec(pair) = item
                    && !pair.is_empty()
                    && pair[0].structural_eq(&args[0])
                {
                    return Ok(item.clone());
                }
            }
            Ok(Val::Bool(false))
        }
        "append" | "concat" => {
            let is_vec = matches!(args.first(), Some(Val::Vec(_)));
            let mut out = Vec::new();
            for a in args {
                if matches!(a, Val::Nil) { continue; }
                out.extend_from_slice(expect_seq(a, op, span)?);
                if out.len() > MAX_LIST_LEN {
                    return Err(Diagnostic::overflow(span, format!("Sequence exceeds cap of {MAX_LIST_LEN}")));
                }
            }
            Ok(if is_vec { Val::Vec(out) } else { Val::List(out) })
        }
        "reverse" => {
            check_arity(op, args, 1, span)?;
            match &args[0] {
                Val::List(xs) => { let mut o = xs.clone(); o.reverse(); Ok(Val::List(o)) }
                Val::Vec(xs) => { let mut o = xs.clone(); o.reverse(); Ok(Val::Vec(o)) }
                Val::Nil => Ok(Val::List(Vec::new())),
                _ => Err(Diagnostic::type_err(span, "'reverse' expects list or vector")),
            }
        }
        "take" => {
            check_arity(op, args, 2, span)?;
            let n = args[0].as_usize().ok_or_else(|| Diagnostic::domain(span, "'take' count must be non-negative"))?;
            match &args[1] {
                Val::List(xs) => Ok(Val::List(xs[..n.min(xs.len())].to_vec())),
                Val::Vec(xs) => Ok(Val::Vec(xs[..n.min(xs.len())].to_vec())),
                _ => Err(Diagnostic::type_err(span, "'take' expects list or vector")),
            }
        }
        "drop" => {
            check_arity(op, args, 2, span)?;
            let n = args[0].as_usize().ok_or_else(|| Diagnostic::domain(span, "'drop' count must be non-negative"))?;
            match &args[1] {
                Val::List(xs) => Ok(Val::List(xs[n.min(xs.len())..].to_vec())),
                Val::Vec(xs) => Ok(Val::Vec(xs[n.min(xs.len())..].to_vec())),
                _ => Err(Diagnostic::type_err(span, "'drop' expects list or vector")),
            }
        }
        "slice" => {
            check_arity(op, args, 3, span)?;
            let s = args[1].as_usize().unwrap_or(0);
            let e = args[2].as_usize().unwrap_or(0);
            match &args[0] {
                Val::List(xs) => { let s = s.min(xs.len()); let e = e.min(xs.len()).max(s); Ok(Val::List(xs[s..e].to_vec())) }
                Val::Vec(xs) => { let s = s.min(xs.len()); let e = e.min(xs.len()).max(s); Ok(Val::Vec(xs[s..e].to_vec())) }
                _ => Err(Diagnostic::type_err(span, "'slice' expects list or vector")),
            }
        }
        "range" => {
            if args.is_empty() || args.len() > 3 { return Err(Diagnostic::arity(span, "range", "1 to 3", args.len())); }
            let (start, end, step) = if args.len() == 1 {
                (Val::Int(Integer::from(0)), args[0].clone(), Val::Int(Integer::from(1)))
            } else if args.len() == 2 {
                (args[0].clone(), args[1].clone(), Val::Int(Integer::from(1)))
            } else {
                (args[0].clone(), args[1].clone(), args[2].clone())
            };
            let step_ord = step.cmp_real(&Val::Int(Integer::from(0)), span)?;
            if step_ord == Some(Ordering::Equal) { return Err(Diagnostic::domain(span, "'range' step cannot be 0")); }
            let pos = step_ord == Some(Ordering::Greater);
            let mut out = Vec::new();
            let mut cur = start;
            for _ in 0..MAX_LIST_LEN {
                let cmp = cur.cmp_real(&end, span)?;
                let cont = if pos { cmp == Some(Ordering::Less) } else { cmp == Some(Ordering::Greater) };
                if !cont { break; }
                out.push(cur.clone());
                cur = add_vals(&cur, &step, ctx, span)?;
            }
            Ok(Val::Vec(out))
        }
        "linspace" => {
            check_arity(op, args, 3, span)?;
            let n = args[2].as_usize().ok_or_else(|| Diagnostic::domain(span, "'linspace' n must be non-negative integer"))?;
            if n > MAX_LIST_LEN { return Err(Diagnostic::overflow(span, format!("'linspace' exceeds cap of {MAX_LIST_LEN}"))); }
            if n == 0 { return Ok(Val::Vec(Vec::new())); }
            if n == 1 { return Ok(Val::Vec(vec![args[0].clone()])); }
            let diff = sub_vals(&args[1], &args[0], ctx, span)?;
            let step = div_vals(&diff, &Val::Int(Integer::from(n - 1)), ctx, span)?;
            let mut out = Vec::with_capacity(n);
            for i in 0..n {
                let offset = mul_vals(&step, &Val::Int(Integer::from(i)), ctx, span)?;
                out.push(add_vals(&args[0], &offset, ctx, span)?);
            }
            Ok(Val::Vec(out))
        }
        "zip" => {
            if args.is_empty() { return Ok(Val::List(Vec::new())); }
            let mut seqs = Vec::with_capacity(args.len());
            let mut min_len = usize::MAX;
            for a in args {
                let s = expect_seq(a, "zip", span)?;
                min_len = min_len.min(s.len());
                seqs.push(s);
            }
            let mut out = Vec::with_capacity(min_len);
            for i in 0..min_len {
                out.push(Val::List(seqs.iter().map(|s| s[i].clone()).collect()));
            }
            Ok(Val::List(out))
        }
        "list->vec" => { check_arity(op, args, 1, span)?; Ok(Val::Vec(expect_seq(&args[0], op, span)?.to_vec())) }
        "vec->list" => { check_arity(op, args, 1, span)?; Ok(Val::List(expect_seq(&args[0], op, span)?.to_vec())) }
        "vec-set" => {
            check_arity(op, args, 3, span)?;
            let mut v = expect_seq(&args[0], "vec-set", span)?.to_vec();
            let idx = args[1].as_usize().ok_or_else(|| Diagnostic::domain(span, "'vec-set' index invalid"))?;
            if idx >= v.len() { return Err(Diagnostic::domain(span, "Index out of bounds in 'vec-set'")); }
            v[idx] = args[2].clone();
            Ok(Val::Vec(v))
        }
        "symbol<?" => {
            check_arity(op, args, 2, span)?;
            match (&args[0], &args[1]) {
                (Val::Sym(a), Val::Sym(b)) => Ok(Val::Bool(a < b)),
                _ => Err(Diagnostic::type_err(span, "'symbol<?' expects two symbols")),
            }
        }
        "str-len" => {
            check_arity(op, args, 1, span)?;
            let Val::Str(s) = &args[0] else { return Err(Diagnostic::type_err(span, "'str-len' expects string")); };
            Ok(Val::Int(Integer::from(s.chars().count())))
        }
        "str-ref" => {
            check_arity(op, args, 2, span)?;
            let Val::Str(s) = &args[0] else { return Err(Diagnostic::type_err(span, "'str-ref' expects string")); };
            let idx = args[1].as_usize().ok_or_else(|| Diagnostic::domain(span, "Invalid index"))?;
            let ch = s.chars().nth(idx).ok_or_else(|| Diagnostic::domain(span, "String index out of bounds"))?;
            Ok(Val::Str(ch.to_string()))
        }
        "substr" => {
            check_arity(op, args, 3, span)?;
            let Val::Str(s) = &args[0] else { return Err(Diagnostic::type_err(span, "'substr' expects string")); };
            let start = args[1].as_usize().unwrap_or(0);
            let end = args[2].as_usize().unwrap_or(0);
            let chars: Vec<char> = s.chars().collect();
            let a = start.min(chars.len());
            let b = end.min(chars.len()).max(a);
            Ok(Val::Str(chars[a..b].iter().collect()))
        }
        "str-concat" => {
            let mut out = String::new();
            for a in args {
                match a {
                    Val::Str(s) => out.push_str(s),
                    other => out.push_str(&other.format_full(FormatOpts::default()).primary),
                }
            }
            Ok(Val::Str(out))
        }
        // Predicates
        "number?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].is_number())) }
        "integer?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Int(_)))) }
        "rational?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Int(_) | Val::Rat(_)))) }
        "real?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].is_real())) }
        "complex?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Complex(_)))) }
        "exact?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].is_exact())) }
        "inexact?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].is_number() && !args[0].is_exact())) }
        "qty?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Qty(_)))) }
        "unc?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Unc(_)))) }
        "date?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Date(_)))) }
        "list?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::List(_) | Val::Nil))) }
        "pair?" | "cons?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(&args[0], Val::List(xs) if !xs.is_empty()))) }
        "empty?" | "null?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(&args[0], Val::Nil) || matches!(&args[0], Val::List(xs) | Val::Vec(xs) if xs.is_empty()))) }
        "vec?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Vec(_)))) }
        "mat?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Matrix(_)))) }
        "table?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Table(_)))) }
        "string?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Str(_)))) }
        "symbol?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Sym(_)))) }
        "bool?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Bool(_)))) }
        "fn?" | "procedure?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(matches!(args[0], Val::Builtin(_) | Val::Closure(_)))) }
        "finite?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].to_float(ctx.prec).is_some_and(|f| f.is_finite()))) }
        "infinite?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].to_float(ctx.prec).is_some_and(|f| f.is_infinite()))) }
        "nan?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].to_float(ctx.prec).is_some_and(|f| f.is_nan()))) }
        "zero?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].math_eq(&Val::Int(Integer::from(0)), span).unwrap_or(false))) }
        "positive?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].cmp_real(&Val::Int(Integer::from(0)), span)? == Some(Ordering::Greater))) }
        "negative?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(args[0].cmp_real(&Val::Int(Integer::from(0)), span)? == Some(Ordering::Less))) }
        "even?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(expect_int(&args[0], "even?", span)?.is_even())) }
        "odd?" => { check_arity(op, args, 1, span)?; Ok(Val::Bool(expect_int(&args[0], "odd?", span)?.is_odd())) }
        _ => Err(Diagnostic::unbound(span, format!("Unknown builtin '{op}'"))),
    }
}

// ---------------------------------------------------------------------------
// Percentage & Relative Tolerance Builtins
// ---------------------------------------------------------------------------

fn make_pct_qty(scalar: Val) -> Val {
    Val::Qty(Box::new(Quantity {
        mag: Box::new(scalar),
        dim: DimVec::ZERO,
        tag: UnitTag::None,
        disp_scale: crate::engine::units::ScaleVal::Exact(crate::engine::big::Rational::from((1, 100))),
        disp_offset: None,
        disp_ascii: "pct".to_string(),
        disp_pretty: "%".to_string(),
    }))
}

fn eval_pct_builtins(op: &str, args: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    match op {
        "__pct" => {
            check_arity(op, args, 1, span)?;
            let f = expect_float(&args[0], ctx.prec, "%", span)?;
            Ok(Val::Float(f / 100))
        }
        "__add_pct" | "__sub_pct" => {
            check_arity(op, args, 2, span)?;
            let frac = div_vals(&args[1], &Val::Int(Integer::from(100)), ctx, span)?;
            let delta = mul_vals(&args[0], &frac, ctx, span)?;
            if op == "__add_pct" {
                add_vals(&args[0], &delta, ctx, span)
            } else {
                sub_vals(&args[0], &delta, ctx, span)
            }
        }
        "__unc_pct" => {
            check_arity(op, args, 2, span)?;
            let pf = expect_float(&args[1], ctx.prec, "+-", span)?.abs() / 100;
            if let Val::Qty(q) = &args[0] {
                let vf = expect_float(&q.mag, ctx.prec, "+-", span)?;
                let ef = vf.clone().abs() * pf;
                let mut out = q.clone();
                out.mag = Box::new(Val::Unc(Box::new(UncVal { val: vf, err: ef })));
                Ok(Val::Qty(out))
            } else {
                let vf = expect_float(&args[0], ctx.prec, "+-", span)?;
                let ef = vf.clone().abs() * pf;
                Ok(Val::Unc(Box::new(UncVal { val: vf, err: ef })))
            }
        }
        "pct-change" => {
            check_arity(op, args, 2, span)?;
            let diff = sub_vals(&args[1], &args[0], ctx, span)?;
            let denom = abs_val(&args[0], ctx, span)?;
            let ratio = div_vals(&diff, &denom, ctx, span)?;
            let scalar = match ratio {
                Val::Qty(q) if q.dim.is_zero() => *q.mag,
                other => other,
            };
            Ok(make_pct_qty(scalar))
        }
        "pct-diff" => {
            check_arity(op, args, 2, span)?;
            let diff = abs_val(&sub_vals(&args[0], &args[1], ctx, span)?, ctx, span)?;
            let sum_abs = add_vals(&abs_val(&args[0], ctx, span)?, &abs_val(&args[1], ctx, span)?, ctx, span)?;
            let avg = div_vals(&sum_abs, &Val::Int(Integer::from(2)), ctx, span)?;
            let ratio = div_vals(&diff, &avg, ctx, span)?;
            let scalar = match ratio {
                Val::Qty(q) if q.dim.is_zero() => *q.mag,
                other => other,
            };
            Ok(make_pct_qty(scalar))
        }
        _ => unreachable!(),
    }
}

// ---------------------------------------------------------------------------
// Field Engineering Pack: Parallel `par`, E12/E24/E96, `r-pair`, Colebrook, HVAC Psychrometrics
// ---------------------------------------------------------------------------

const E12_SERIES: &[f64] = &[1.0, 1.2, 1.5, 1.8, 2.2, 2.7, 3.3, 3.9, 4.7, 5.6, 6.8, 8.2];
const E24_SERIES: &[f64] = &[
    1.0, 1.1, 1.2, 1.3, 1.5, 1.6, 1.8, 2.0, 2.2, 2.4, 2.7, 3.0,
    3.3, 3.6, 3.9, 4.3, 4.7, 5.1, 5.6, 6.2, 6.8, 7.5, 8.2, 9.1,
];
const E96_SERIES: &[f64] = &[
    1.00, 1.02, 1.05, 1.07, 1.10, 1.13, 1.15, 1.18, 1.21, 1.24, 1.27, 1.30,
    1.33, 1.37, 1.40, 1.43, 1.47, 1.50, 1.54, 1.58, 1.62, 1.65, 1.69, 1.74,
    1.78, 1.82, 1.87, 1.91, 1.96, 2.00, 2.05, 2.10, 2.15, 2.21, 2.26, 2.32,
    2.37, 2.43, 2.49, 2.55, 2.61, 2.67, 2.74, 2.80, 2.87, 2.94, 3.01, 3.09,
    3.16, 3.24, 3.32, 3.40, 3.48, 3.57, 3.65, 3.74, 3.83, 3.92, 4.02, 4.12,
    4.22, 4.32, 4.42, 4.53, 4.64, 4.75, 4.87, 4.99, 5.11, 5.23, 5.36, 5.49,
    5.62, 5.76, 5.90, 6.04, 6.19, 6.34, 6.49, 6.65, 6.81, 6.98, 7.15, 7.32,
    7.50, 7.68, 7.87, 8.06, 8.25, 8.45, 8.66, 8.87, 9.09, 9.31, 9.53, 9.76,
];

fn nearest_e_series(val: f64, series: &[f64]) -> f64 {
    let exp = val.log10().floor();
    let decade = 10.0_f64.powf(exp);
    let mut best = series[0] * decade;
    let mut best_err = (val - best).abs();
    for &shift in &[-1.0_f64, 0.0, 1.0] {
        let d = 10.0_f64.powf(exp + shift);
        for &m in series {
            let cand = m * d;
            let err = (val - cand).abs();
            if err < best_err {
                best_err = err;
                best = cand;
            }
        }
    }
    // Eliminate binary float noise like `4699.999999999999`
    let sig_scale = 10.0_f64.powf(3.0 - best.log10().floor());
    (best * sig_scale).round() / sig_scale
}

fn clean_e_val(x: f64, prec: u32) -> Val {
    let r = x.round();
    if (x - r).abs() <= 1e-9 * x.abs().max(1.0) && r.abs() < 1e15 {
        Val::Int(Integer::from(r as i64))
    } else {
        Val::Float(Float::with_val(prec, x))
    }
}

fn val_is_zero_numeric(v: &Val) -> bool {
    match v {
        Val::Int(n) => *n == 0,
        Val::Rat(r) => *r == 0,
        Val::Float(f) => f.is_zero(),
        Val::Qty(q) => val_is_zero_numeric(&q.mag),
        _ => false,
    }
}

fn extract_temp_c(v: &Val, prec: u32, op: &str, span: Span) -> EvalResult<(f64, Option<String>)> {
    match v {
        Val::Qty(q) => {
            if q.dim != (DimVec { e: [0, 0, 0, 0, 1, 0, 0, 0, 0] }) {
                return Err(Diagnostic::dimension(
                    span,
                    format!("'{op}' expects a temperature (degC, degF, K) or bare °C number, got [{}]", q.disp_pretty),
                ));
            }
            let k = q
                .mag
                .to_float(prec)
                .ok_or_else(|| Diagnostic::type_err(span, format!("'{op}' temperature must be real")))?
                .to_f64();
            let tc = k - 273.15;
            Ok((tc, Some(q.disp_ascii.clone())))
        }
        other => {
            let tc = expect_float(other, prec, op, span)?.to_f64();
            Ok((tc, None))
        }
    }
}

fn wrap_temp_c(tc: f64, unit_opt: Option<&str>, prec: u32, span: Span) -> EvalResult<Val> {
    let Some(u_str) = unit_opt else {
        return Ok(Val::Float(Float::with_val(prec, tc)));
    };
    let (val_in_u, target_u) = match u_str {
        "degF" => (tc * 9.0 / 5.0 + 32.0, "degF"),
        "K" => (tc + 273.15, "K"),
        "degR" => ((tc + 273.15) * 9.0 / 5.0, "degR"),
        _ => (tc, "degC"),
    };
    let pu = parse_unit_expr(target_u, prec, span)?;
    Ok(crate::engine::value::make_quantity_from_unit(
        Val::Float(Float::with_val(prec, val_in_u)),
        &pu,
        prec,
    ))
}

fn extract_rh_pct(v: &Val, prec: u32, op: &str, span: Span) -> EvalResult<f64> {
    let rh = match v {
        Val::Qty(q) if q.dim.is_zero() => {
            quantity_display_magnitude(q, prec)
                .to_float(prec)
                .ok_or_else(|| Diagnostic::type_err(span, format!("'{op}' RH must be real")))?
                .to_f64()
        }
        other => expect_float(other, prec, op, span)?.to_f64(),
    };
    if !rh.is_finite() || rh <= 0.0 || rh > 100.0 {
        return Err(Diagnostic::domain(
            span,
            format!("'{op}' relative humidity RH must be in (0, 100]%"),
        ));
    }
    Ok(rh)
}

fn eval_field_eng_builtins(op: &str, args: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Val> {
    match op {
        "par" => {
            if args.is_empty() {
                return Err(Diagnostic::arity(span, "par", "at least 1", 0));
            }
            if args.len() == 1 {
                return Ok(args[0].clone());
            }
            if let Val::Qty(first_q) = &args[0] {
                for a in &args[1..] {
                    match a {
                        Val::Qty(q) if q.dim == first_q.dim => {}
                        Val::Qty(q) => {
                            return Err(Diagnostic::dimension(
                                span,
                                format!(
                                    "Incompatible units in parallel '||': [{}] and [{}]",
                                    first_q.disp_pretty, q.disp_pretty
                                ),
                            ));
                        }
                        _ => {
                            return Err(Diagnostic::dimension(
                                span,
                                format!(
                                    "Incompatible units in parallel '||': [{}] and dimensionless scalar",
                                    first_q.disp_pretty
                                ),
                            ));
                        }
                    }
                }
                if args.iter().any(val_is_zero_numeric) {
                    let mut out = first_q.clone();
                    out.mag = Box::new(Val::Int(Integer::from(0)));
                    return Ok(Val::Qty(out));
                }
                let one = Val::Int(Integer::from(1));
                let mut inv_sum = Val::Int(Integer::from(0));
                for a in args {
                    if let Val::Qty(q) = a {
                        let recip = div_vals(&one, &q.mag, ctx, span)?;
                        inv_sum = add_vals(&inv_sum, &recip, ctx, span)?;
                    }
                }
                let res_mag = div_vals(&one, &inv_sum, ctx, span)?;
                let mut out = first_q.clone();
                out.mag = Box::new(res_mag);
                return Ok(Val::Qty(out));
            }
            if args.iter().any(val_is_zero_numeric) {
                return Ok(Val::Int(Integer::from(0)));
            }
            let one = Val::Int(Integer::from(1));
            let mut inv_sum = Val::Int(Integer::from(0));
            for a in args {
                let recip = div_vals(&one, a, ctx, span)?;
                inv_sum = add_vals(&inv_sum, &recip, ctx, span)?;
            }
            div_vals(&one, &inv_sum, ctx, span)
        }
        "e12" | "e24" | "e96" => {
            check_arity(op, args, 1, span)?;
            let series = match op {
                "e12" => E12_SERIES,
                "e24" => E24_SERIES,
                _ => E96_SERIES,
            };
            if let Val::Qty(q) = &args[0] {
                let disp = quantity_display_magnitude(q, ctx.prec)
                    .to_float(ctx.prec)
                    .ok_or_else(|| Diagnostic::type_err(span, format!("'{op}' expects a real number")))?
                    .to_f64();
                if !disp.is_finite() || disp <= 0.0 {
                    return Err(Diagnostic::domain(span, format!("'{op}' expects a positive value")));
                }
                let snapped_disp = nearest_e_series(disp, series);
                let pu = parse_unit_expr(&q.disp_ascii, ctx.prec, span)?;
                return Ok(crate::engine::value::make_quantity_from_unit(
                    clean_e_val(snapped_disp, ctx.prec),
                    &pu,
                    ctx.prec,
                ));
            }
            let x = expect_float(&args[0], ctx.prec, op, span)?.to_f64();
            if !x.is_finite() || x <= 0.0 {
                return Err(Diagnostic::domain(span, format!("'{op}' expects a positive value")));
            }
            Ok(clean_e_val(nearest_e_series(x, series), ctx.prec))
        }
        "r-pair" => {
            check_arity(op, args, 1, span)?;
            let target = match &args[0] {
                Val::Qty(q) => q
                    .mag
                    .to_float(ctx.prec)
                    .ok_or_else(|| Diagnostic::type_err(span, "'r-pair' expects a real resistance"))?
                    .to_f64(),
                other => expect_float(other, ctx.prec, op, span)?.to_f64(),
            };
            if !target.is_finite() || target <= 0.0 {
                return Err(Diagnostic::domain(span, "'r-pair' requires a positive target resistance"));
            }
            let base_exp = target.log10().floor() as i32;
            let mut cands = Vec::with_capacity(E24_SERIES.len() * 5);
            for dec in (base_exp - 2)..=(base_exp + 2) {
                let scale = 10.0_f64.powi(dec);
                for &m in E24_SERIES {
                    cands.push(m * scale);
                }
            }
            let mut best_err = f64::INFINITY;
            let mut best_r1 = 0.0_f64;
            let mut best_r2 = 0.0_f64;
            let mut best_val = 0.0_f64;
            let mut best_parallel = false;
            for (i, &r1) in cands.iter().enumerate() {
                for &r2 in &cands[i..] {
                    let s_val = r1 + r2;
                    let s_err = (s_val - target).abs() / target;
                    if s_err < best_err {
                        best_err = s_err;
                        best_r1 = r1;
                        best_r2 = r2;
                        best_val = s_val;
                        best_parallel = false;
                    }
                    let p_val = (r1 * r2) / (r1 + r2);
                    let p_err = (p_val - target).abs() / target;
                    if p_err < best_err {
                        best_err = p_err;
                        best_r1 = r1;
                        best_r2 = r2;
                        best_val = p_val;
                        best_parallel = true;
                    }
                }
            }
            let fmt_r = |r: f64| {
                let rounded = r.round();
                if (r - rounded).abs() <= 1e-6 * r.abs().max(1.0) {
                    format!("{}", rounded as i64)
                } else {
                    format!("{r:.4}")
                }
            };
            let kind = if best_parallel { "parallel" } else { "series" };
            let sym = if best_parallel { "||" } else { "+" };
            Ok(Val::Str(format!(
                "{} {sym} {} = {} ({kind}, err {:.3}%)",
                fmt_r(best_r1),
                fmt_r(best_r2),
                fmt_r(best_val),
                best_err * 100.0
            )))
        }
        "colebrook" => {
            check_arity(op, args, 2, span)?;
            let re = expect_float(&args[0], ctx.prec, op, span)?.to_f64();
            let rel_rough = expect_float(&args[1], ctx.prec, op, span)?.to_f64();
            if !re.is_finite() || re <= 0.0 {
                return Err(Diagnostic::domain(span, "'colebrook' Reynolds number Re must be positive"));
            }
            if !rel_rough.is_finite() || rel_rough < 0.0 {
                return Err(Diagnostic::domain(span, "'colebrook' relative roughness must be non-negative"));
            }
            if re < 2300.0 {
                return Ok(Val::Float(Float::with_val(ctx.prec, 64.0 / re)));
            }
            // Haaland initial guess, then bounded fixed-point / Halley iterations
            let inv_sqrt_init =
                -1.8 * ((rel_rough / 3.7).powf(1.11) + 6.9 / re).log10();
            let mut inv_sqrt = if inv_sqrt_init.is_finite() && inv_sqrt_init > 0.0 {
                inv_sqrt_init
            } else {
                7.0
            };
            for _ in 0..64 {
                let next = -2.0 * (rel_rough / 3.7 + 2.51 * inv_sqrt / re).log10();
                if !next.is_finite() {
                    break;
                }
                if (next - inv_sqrt).abs() < 1e-14 * next.abs().max(1.0) {
                    inv_sqrt = next;
                    break;
                }
                inv_sqrt = next;
            }
            let f = 1.0 / (inv_sqrt * inv_sqrt);
            Ok(Val::Float(Float::with_val(ctx.prec, f)))
        }
        "dew-point" => {
            check_arity(op, args, 2, span)?;
            let (tc, unit_opt) = extract_temp_c(&args[0], ctx.prec, op, span)?;
            let rh = extract_rh_pct(&args[1], ctx.prec, op, span)?;
            if !(-100.0..=150.0).contains(&tc) {
                return Err(Diagnostic::domain(span, "'dew-point' temperature out of physical range"));
            }
            let a = 17.625_f64;
            let b = 243.04_f64;
            let alpha = (rh / 100.0).ln() + (a * tc) / (b + tc);
            let td_c = (b * alpha) / (a - alpha);
            wrap_temp_c(td_c, unit_opt.as_deref(), ctx.prec, span)
        }
        "wet-bulb" => {
            check_arity(op, args, 2, span)?;
            let (tc, unit_opt) = extract_temp_c(&args[0], ctx.prec, op, span)?;
            let rh = extract_rh_pct(&args[1], ctx.prec, op, span)?;
            if !(-50.0..=100.0).contains(&tc) {
                return Err(Diagnostic::domain(span, "'wet-bulb' temperature out of physical range"));
            }
            // Stull (2011) empirical wet-bulb formula
            let tw_c = tc * (0.151_977 * (rh + 8.313_659).sqrt()).atan()
                + (tc + rh).atan()
                - (rh - 1.676_331).atan()
                + 0.003_918_38 * rh.powf(1.5) * (0.023_101 * rh).atan()
                - 4.686_035;
            wrap_temp_c(tw_c, unit_opt.as_deref(), ctx.prec, span)
        }
        "air-enthalpy" => {
            if args.len() < 2 || args.len() > 3 {
                return Err(Diagnostic::arity(span, "air-enthalpy", "2 or 3", args.len()));
            }
            let (tc, unit_opt) = extract_temp_c(&args[0], ctx.prec, op, span)?;
            let rh = extract_rh_pct(&args[1], ctx.prec, op, span)?;
            let p_kpa = if let Some(p_arg) = args.get(2) {
                match p_arg {
                    Val::Qty(q) => {
                        if q.dim != (DimVec { e: [-1, 1, -2, 0, 0, 0, 0, 0, 0] }) {
                            return Err(Diagnostic::dimension(span, "'air-enthalpy' 3rd argument must be Pressure"));
                        }
                        q.mag
                            .to_float(ctx.prec)
                            .ok_or_else(|| Diagnostic::type_err(span, "'air-enthalpy' pressure must be real"))?
                            .to_f64()
                            / 1000.0
                    }
                    other => expect_float(other, ctx.prec, op, span)?.to_f64(),
                }
            } else {
                101.325
            };
            let p_ws = 0.610_94 * (17.625 * tc / (tc + 243.04)).exp();
            let p_w = (rh / 100.0) * p_ws;
            if p_kpa <= p_w {
                return Err(Diagnostic::domain(span, "'air-enthalpy' pressure must exceed vapor pressure"));
            }
            let w = 0.621_945 * p_w / (p_kpa - p_w);
            match unit_opt.as_deref() {
                Some("degF" | "degR") => {
                    let tf = tc * 9.0 / 5.0 + 32.0;
                    let h_btu_lb = 0.240 * tf + w * (1061.0 + 0.444 * tf);
                    let pu = parse_unit_expr("BTU/lb", ctx.prec, span)?;
                    Ok(crate::engine::value::make_quantity_from_unit(
                        Val::Float(Float::with_val(ctx.prec, h_btu_lb)),
                        &pu,
                        ctx.prec,
                    ))
                }
                Some(_) => {
                    let h_kj_kg = 1.006 * tc + w * (2501.0 + 1.86 * tc);
                    let pu = parse_unit_expr("kJ/kg", ctx.prec, span)?;
                    Ok(crate::engine::value::make_quantity_from_unit(
                        Val::Float(Float::with_val(ctx.prec, h_kj_kg)),
                        &pu,
                        ctx.prec,
                    ))
                }
                None => {
                    let h_kj_kg = 1.006 * tc + w * (2501.0 + 1.86 * tc);
                    Ok(Val::Float(Float::with_val(ctx.prec, h_kj_kg)))
                }
            }
        }
        _ => unreachable!(),
    }
}

// ---------------------------------------------------------------------------
// Financial Schedule Tables: `amort` & `invest`
// ---------------------------------------------------------------------------

fn clean_money_zero(x: f64) -> f64 {
    if x.abs() < 1e-11 { 0.0 } else { x }
}

fn extract_money_f64(
    v: &Val,
    ref_currency: Option<&Quantity>,
    prec: u32,
    op: &str,
    arg_label: &str,
    span: Span,
) -> EvalResult<f64> {
    match v {
        Val::Qty(q) => {
            if q.dim != DimVec::CURRENCY {
                return Err(Diagnostic::dimension(
                    span,
                    format!(
                        "'{op}' {arg_label} must be a scalar or currency, got [{}]",
                        q.disp_pretty
                    ),
                ));
            }
            let mag_val = if let Some(ref_q) = ref_currency {
                let converted = Quantity {
                    mag: q.mag.clone(),
                    dim: q.dim,
                    tag: ref_q.tag,
                    disp_scale: ref_q.disp_scale.clone(),
                    disp_offset: None,
                    disp_ascii: ref_q.disp_ascii.clone(),
                    disp_pretty: ref_q.disp_pretty.clone(),
                };
                quantity_display_magnitude(&converted, prec)
            } else {
                quantity_display_magnitude(q, prec)
            };
            let f = mag_val
                .to_float(prec)
                .ok_or_else(|| Diagnostic::type_err(span, format!("'{op}' {arg_label} must be real")))?
                .to_f64();
            if !f.is_finite() {
                return Err(Diagnostic::domain(span, format!("'{op}' {arg_label} must be finite")));
            }
            Ok(f)
        }
        other => {
            let f = expect_float(other, prec, op, span)?.to_f64();
            if !f.is_finite() {
                return Err(Diagnostic::domain(span, format!("'{op}' {arg_label} must be finite")));
            }
            Ok(f)
        }
    }
}

fn extract_rate_f64(v: &Val, prec: u32, op: &str, span: Span) -> EvalResult<f64> {
    let f = match v {
        Val::Qty(q) if q.dim.is_zero() => q
            .mag
            .to_float(prec)
            .ok_or_else(|| Diagnostic::type_err(span, format!("'{op}' annual rate must be real")))?
            .to_f64(),
        Val::Qty(q) => {
            return Err(Diagnostic::dimension(
                span,
                format!(
                    "'{op}' annual rate must be dimensionless or percent, got [{}]",
                    q.disp_pretty
                ),
            ));
        }
        other => expect_float(other, prec, op, span)?.to_f64(),
    };
    if !f.is_finite() {
        return Err(Diagnostic::domain(span, format!("'{op}' annual rate must be finite")));
    }
    Ok(f)
}

fn extract_bounded_count(
    v: &Val,
    min: usize,
    max: usize,
    prec: u32,
    op: &str,
    label: &str,
    span: Span,
) -> EvalResult<usize> {
    if let Some(n) = v.as_usize() {
        if (min..=max).contains(&n) {
            return Ok(n);
        }
        return Err(Diagnostic::domain(
            span,
            format!("'{op}' {label} must be an integer in {min}..={max}, got {n}"),
        ));
    }
    let f = expect_float(v, prec, op, span)?.to_f64();
    if f.is_finite() && (f - f.round()).abs() < 1e-9 && f >= min as f64 && f <= max as f64 {
        return Ok(f.round() as usize);
    }
    Err(Diagnostic::domain(
        span,
        format!("'{op}' {label} must be an integer in {min}..={max}"),
    ))
}

fn simulate_amort_totals(
    principal: f64,
    monthly_rate: f64,
    months: usize,
    base_pmt: f64,
) -> (f64, usize) {
    let mut balance = principal;
    let mut total_interest = 0.0_f64;
    let mut actual_months = 0usize;
    let limit = months.min(MAX_AMORT_MONTHS);
    for mo in 1..=limit {
        if balance <= 1e-9 {
            break;
        }
        let interest = balance * monthly_rate;
        let desired_principal = base_pmt - interest;
        if mo == limit || desired_principal >= balance - 1e-9 {
            total_interest += interest;
            actual_months = mo;
            break;
        }
        balance -= desired_principal;
        total_interest += interest;
        actual_months = mo;
    }
    (clean_money_zero(total_interest), actual_months)
}

fn eval_finance_table_builtins(
    op: &str,
    args: &[Val],
    ctx: NumCtx,
    span: Span,
) -> EvalResult<Val> {
    match op {
        "amort" => {
            if args.len() < 3 || args.len() > 4 {
                return Err(Diagnostic::arity(span, "amort", "3 or 4", args.len()));
            }
            let ref_cur = match &args[0] {
                Val::Qty(q) if q.dim == DimVec::CURRENCY => Some(q.as_ref()),
                _ => None,
            };
            let principal = extract_money_f64(&args[0], None, ctx.prec, "amort", "principal", span)?;
            if principal <= 0.0 {
                return Err(Diagnostic::domain(span, "'amort' principal must be positive"));
            }
            let annual_rate = extract_rate_f64(&args[1], ctx.prec, "amort", span)?;
            if annual_rate < 0.0 {
                return Err(Diagnostic::domain(span, "'amort' annual rate must be non-negative"));
            }
            let months =
                extract_bounded_count(&args[2], 1, MAX_AMORT_MONTHS, ctx.prec, "amort", "months", span)?;
            let extra_pmt = if let Some(extra_arg) = args.get(3) {
                let extra =
                    extract_money_f64(extra_arg, ref_cur, ctx.prec, "amort", "extra_pmt", span)?;
                if extra < 0.0 {
                    return Err(Diagnostic::domain(
                        span,
                        "'amort' extra_pmt must be non-negative",
                    ));
                }
                extra
            } else {
                0.0
            };

            let monthly_rate = annual_rate / 12.0;
            let base_pmt = if monthly_rate == 0.0 {
                principal / (months as f64)
            } else {
                let factor = (1.0 + monthly_rate).powi(months as i32);
                if !factor.is_finite() || factor <= 1.0 {
                    return Err(Diagnostic::overflow(
                        span,
                        "'amort' interest rate and term overflowed",
                    ));
                }
                principal * (monthly_rate * factor) / (factor - 1.0)
            };
            if !base_pmt.is_finite() {
                return Err(Diagnostic::overflow(span, "'amort' payment overflowed"));
            }

            let limit = months.min(MAX_AMORT_MONTHS);
            let mut rows = Vec::with_capacity(limit);
            let mut balance = principal;
            let mut total_interest = 0.0_f64;

            for mo in 1..=limit {
                if balance <= 1e-9 {
                    break;
                }
                let interest = balance * monthly_rate;
                let desired_principal = (base_pmt - interest) + extra_pmt;
                let (payment, principal_paid) = if mo == limit || desired_principal >= balance - 1e-9
                {
                    let p_paid = balance;
                    balance = 0.0;
                    (p_paid + interest, p_paid)
                } else {
                    balance -= desired_principal;
                    (base_pmt + extra_pmt, desired_principal)
                };
                total_interest += interest;
                rows.push(vec![
                    Val::Int(Integer::from(mo)),
                    Val::Float(Float::with_val(ctx.prec, clean_money_zero(payment))),
                    Val::Float(Float::with_val(ctx.prec, clean_money_zero(principal_paid))),
                    Val::Float(Float::with_val(ctx.prec, clean_money_zero(interest))),
                    Val::Float(Float::with_val(ctx.prec, clean_money_zero(balance))),
                ]);
                if balance == 0.0 {
                    break;
                }
            }

            let total_interest = clean_money_zero(total_interest);
            let summary = if extra_pmt > 0.0 {
                let (base_interest, base_months) =
                    simulate_amort_totals(principal, monthly_rate, limit, base_pmt);
                let interest_saved = clean_money_zero((base_interest - total_interest).max(0.0));
                let months_saved = base_months.saturating_sub(rows.len());
                format!(
                    "Pmt: {base_pmt:.2} · Int: {total_interest:.2} · Saved: {interest_saved:.2} ({months_saved} mo)"
                )
            } else {
                format!("Pmt: {base_pmt:.2} · Int: {total_interest:.2}")
            };

            Ok(Val::Table(Box::new(TableVal {
                headers: vec![
                    "Mo".to_string(),
                    "Payment".to_string(),
                    "Principal".to_string(),
                    "Interest".to_string(),
                    "Balance".to_string(),
                ],
                rows,
                summary: Some(summary),
                fixed_decimals: Some(2),
            })))
        }
        "invest" => {
            check_arity(op, args, 4, span)?;
            let ref_cur = match &args[0] {
                Val::Qty(q) if q.dim == DimVec::CURRENCY => Some(q.as_ref()),
                _ => None,
            };
            let initial = extract_money_f64(&args[0], None, ctx.prec, "invest", "initial", span)?;
            if initial < 0.0 {
                return Err(Diagnostic::domain(span, "'invest' initial amount must be non-negative"));
            }
            let monthly_contrib =
                extract_money_f64(&args[1], ref_cur, ctx.prec, "invest", "monthly_contrib", span)?;
            if monthly_contrib < 0.0 {
                return Err(Diagnostic::domain(
                    span,
                    "'invest' monthly contribution must be non-negative",
                ));
            }
            let annual_rate = extract_rate_f64(&args[2], ctx.prec, "invest", span)?;
            if annual_rate < -1.0 {
                return Err(Diagnostic::domain(
                    span,
                    "'invest' annual rate must be >= -100%",
                ));
            }
            let years = extract_bounded_count(
                &args[3],
                1,
                MAX_INVEST_YEARS,
                ctx.prec,
                "invest",
                "years",
                span,
            )?;

            let monthly_rate = annual_rate / 12.0;
            let limit = years.min(MAX_INVEST_YEARS);
            let mut rows = Vec::with_capacity(limit);
            let mut balance = initial;
            let mut contributed = initial;

            for yr in 1..=limit {
                for _ in 0..12 {
                    balance = balance * (1.0 + monthly_rate) + monthly_contrib;
                    contributed += monthly_contrib;
                }
                if !balance.is_finite() {
                    return Err(Diagnostic::overflow(span, "'invest' balance overflowed"));
                }
                let growth = clean_money_zero(balance - contributed);
                rows.push(vec![
                    Val::Int(Integer::from(yr)),
                    Val::Float(Float::with_val(ctx.prec, clean_money_zero(contributed))),
                    Val::Float(Float::with_val(ctx.prec, growth)),
                    Val::Float(Float::with_val(ctx.prec, clean_money_zero(balance))),
                ]);
            }

            let final_bal = clean_money_zero(balance);
            let total_gain = clean_money_zero(balance - contributed);
            let gain_str = if total_gain >= 0.0 {
                format!("+{total_gain:.2}")
            } else {
                format!("{total_gain:.2}")
            };
            let summary = format!("Final: {final_bal:.2} · Gain: {gain_str}");

            Ok(Val::Table(Box::new(TableVal {
                headers: vec![
                    "Yr".to_string(),
                    "Contributed".to_string(),
                    "Growth".to_string(),
                    "Balance".to_string(),
                ],
                rows,
                summary: Some(summary),
                fixed_decimals: Some(2),
            })))
        }
        _ => unreachable!(),
    }
}
