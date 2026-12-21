#![forbid(unsafe_code)]

//! Iterative zero-recursion CEK evaluator for `scalk` with mandatory TCO, bounded fuel counter,
//! immutable `Root+Prelude` base environment for O(1) `eval-buffer`, HOFs, numerical calculus,
//! ODE solvers, runtime introspection (`doc`/`apropos`/`env`), and interactive history (`ans`/`$1`).

use std::cmp::Ordering;
use std::collections::HashMap;
use std::sync::{Arc, OnceLock};

use crate::engine::big::ops::Pow;
use crate::engine::big::rand::RandState;
use crate::engine::big::{Float, Integer, Rational, const_e};

use crate::engine::builtins::{BUILTIN_DOCS, DocCat, call_builtin, lookup_builtin_doc};
use crate::engine::constants::{CODATA_TABLE, ConstValSpec, lookup_phys_const, suggest_phys_const};
use crate::engine::dim::{DimVec, UnitTag};
use crate::engine::lexer::{TokKind, Token, tokenize};
use crate::engine::limits::{
    DEFAULT_DISPLAY_DIGITS, DEFAULT_MPFR_PREC, MAX_AST_DEPTH, MAX_BRENT_ITERS, MAX_CALL_DEPTH,
    MAX_DISPLAY_DIGITS, MAX_EVAL_STEPS, MAX_HISTORY, MAX_IMPORT_DEPTH, MAX_MPFR_PREC,
    MAX_NEWTON_ITERS, MAX_ODE_STEPS, MAX_POLY_DEG, MAX_PRELUDE_STEPS, MAX_QUAD_PANELS,
    MAX_SAMPLE_POINTS, MIN_DISPLAY_DIGITS, MIN_MPFR_PREC, PREVIEW_EVAL_STEPS,
};
use crate::engine::num::{
    NumCtx, add_vals, coerce_inline_m_to_minutes, div_vals, mul_vals, neg_val, sub_vals,
};
use crate::engine::poly::poly_roots;
use crate::engine::parser::{
    Expr, ExprKind, parse_preview_program, parse_program, parse_program_with_tokens,
    parse_strict_lisp,
};
use crate::engine::prelude::PRELUDE_SRC;
use crate::engine::span::{Diagnostic, EvalResult, Span};
use crate::engine::units::{ParsedUnit, ScaleVal, parse_unit_expr_with_custom_and_fx};
use crate::engine::value::{
    AngleMode, Closure, FormatMode, FormatOpts, MatrixVal, Quantity, TableVal, Val,
    add_rat_to_val, make_quantity_from_unit, make_si_quantity, quantity_display_magnitude,
    scale_val_div, sub_rat_from_val,
};

#[derive(Debug, Clone)]
struct EnvFrame {
    parent: Option<usize>,
    bindings: HashMap<String, Val>,
}

#[derive(Debug, Clone)]
enum EnvSlot {
    Shared(Arc<EnvFrame>),
    Owned(EnvFrame),
}

impl EnvSlot {
    #[inline]
    fn frame(&self) -> &EnvFrame {
        match self {
            Self::Shared(arc) => arc,
            Self::Owned(f) => f,
        }
    }

    #[inline]
    fn frame_mut(&mut self) -> &mut EnvFrame {
        match self {
            Self::Owned(f) => f,
            Self::Shared(arc) => {
                let owned = (**arc).clone();
                *self = Self::Owned(owned);
                match self {
                    Self::Owned(f) => f,
                    Self::Shared(_) => unreachable!(),
                }
            }
        }
    }
}

static BASE_ENV_CACHE: OnceLock<(Arc<EnvFrame>, Arc<EnvFrame>)> = OnceLock::new();

fn cached_root_and_prelude() -> &'static (Arc<EnvFrame>, Arc<EnvFrame>) {
    BASE_ENV_CACHE.get_or_init(|| {
        let mut eng = Engine {
            envs: Vec::with_capacity(16),
            root_env: 0,
            prelude_env: 1,
            session_env: 1,
            custom_units: HashMap::new(),
            fx_rates: HashMap::new(),
            block_results: Vec::new(),
            prec: DEFAULT_MPFR_PREC,
            display_digits: DEFAULT_DISPLAY_DIGITS,
            exact_mode: true,
            angle_mode: AngleMode::Rad,
            format_mode: FormatMode::Auto,
            pretty_units: true,
            history: Vec::new(),
            ans: None,
            import_depth: 0,
            read_only_preview: false,
            env_escape_mark: 0,
            env_escaped: false,
            rng: RandState::new(),
            cont_stack: Vec::new(),
        };

        // Frame 0: Immutable root builtins & constants
        let mut root_map = HashMap::with_capacity(384);
        for &name in ALL_BUILTIN_NAMES {
            root_map.insert(name.to_string(), Val::Builtin(name));
        }
        root_map.insert("true".to_string(), Val::Bool(true));
        root_map.insert("false".to_string(), Val::Bool(false));
        root_map.insert("t".to_string(), Val::Bool(true));
        root_map.insert("nil".to_string(), Val::Nil);
        eng.envs.push(EnvSlot::Owned(EnvFrame { parent: None, bindings: root_map }));

        // Frame 1: Immutable prelude functions (parsed & evaluated ONCE per process!)
        eng.envs.push(EnvSlot::Owned(EnvFrame {
            parent: Some(0),
            bindings: HashMap::with_capacity(200),
        }));

        if let Ok(forms) = parse_strict_lisp(PRELUDE_SRC) {
            for form in forms {
                let _ = eng.eval_expr_with_budget(form, 1, MAX_PRELUDE_STEPS);
            }
        }

        let mut iter = eng.envs.into_iter();
        let root_frame = match iter.next().unwrap() {
            EnvSlot::Owned(f) => Arc::new(f),
            EnvSlot::Shared(a) => a,
        };
        let prelude_frame = match iter.next().unwrap() {
            EnvSlot::Owned(f) => Arc::new(f),
            EnvSlot::Shared(a) => a,
        };
        (root_frame, prelude_frame)
    })
}

/// Complete self-contained `scalk` evaluation engine.
pub struct Engine {
    envs: Vec<EnvSlot>,
    root_env: usize,
    prelude_env: usize,
    session_env: usize,
    custom_units: HashMap<String, ParsedUnit>,
    fx_rates: HashMap<String, f64>,
    block_results: Vec<Val>,
    pub prec: u32,
    pub display_digits: usize,
    pub exact_mode: bool,
    pub angle_mode: AngleMode,
    pub format_mode: FormatMode,
    pub pretty_units: bool,
    pub history: Vec<Val>,
    pub ans: Option<Val>,
    import_depth: usize,
    read_only_preview: bool,
    env_escape_mark: usize,
    env_escaped: bool,
    rng: RandState<'static>,
    cont_stack: Vec<Cont>,
}

/// Result of evaluating an entire buffer (`C-c C-b`) or region (`C-c C-r`).
#[derive(Debug, Clone)]
pub struct FormEvalOutcome {
    pub span: Span,
    pub result: EvalResult<Val>,
}

/// 2D point for smart inline plot analysis.
#[derive(Debug, Clone, Copy)]
pub struct FnPoint {
    pub x: f64,
    pub y: f64,
}

/// Local extremum (`"min"` or `"max"`) for smart inline plot analysis.
#[derive(Debug, Clone, Copy)]
pub struct FnExtremum {
    pub x: f64,
    pub y: f64,
    pub kind: &'static str,
}

/// Complete mathematical analysis of a 1D real function over `[x_min, x_max]`.
#[derive(Debug, Clone)]
pub struct FnAnalysis {
    pub ok: bool,
    pub roots: Vec<FnPoint>,
    pub extrema: Vec<FnExtremum>,
    pub y_intercept: Option<f64>,
    pub integral: Option<f64>,
    pub deriv_samples: Vec<FnPoint>,
}

impl FnAnalysis {
    pub const fn empty_err() -> Self {
        Self {
            ok: false,
            roots: Vec::new(),
            extrema: Vec::new(),
            y_intercept: None,
            integral: None,
            deriv_samples: Vec::new(),
        }
    }
}

// ---------------------------------------------------------------------------
// CEK Machine Control & Continuation Frames (Strictly Iterative, Zero Recursion)
// ---------------------------------------------------------------------------

enum Control {
    Eval(Expr, usize),
    Apply(Val),
    CallFn { func: Val, args: Vec<Val>, span: Span },
}

struct LetBindState {
    bindings: Vec<(String, Expr)>,
    vals: Vec<Val>,
    idx: usize,
    sequential: bool,
    loop_name: Option<String>,
    body: Vec<Expr>,
    parent_env: usize,
    work_env: usize,
    span: Span,
}

struct SortStepState {
    cmp: Val,
    items: Vec<Val>,
    width: usize,
    left: usize,
    mid: usize,
    right: usize,
    i: usize,
    j: usize,
    merged: Vec<Val>,
    next_buf: Vec<Val>,
    is_vec: bool,
    span: Span,
}

enum Cont {
    If { then_e: Expr, else_e: Option<Expr>, env: usize },
    Cond { clauses: Vec<Expr>, idx: usize, env: usize, span: Span },
    WhenUnless { is_when: bool, body: Vec<Expr>, env: usize },
    AndOr { is_and: bool, rest: Vec<Expr>, idx: usize, env: usize },
    Begin { body: Vec<Expr>, idx: usize, env: usize },
    Define { name: String, env: usize },
    Setq { pairs: Vec<(String, Expr)>, idx: usize, env: usize, span: Span },
    SetBang { name: String, env: usize, span: Span },
    LetBind(Box<LetBindState>),
    EvalVec { elems: Vec<Expr>, done: Vec<Val>, idx: usize, env: usize, span: Span },
    CallHead { arg_exprs: Vec<Expr>, env: usize, span: Span },
    CallArgs { func: Val, arg_exprs: Vec<Expr>, done: Vec<Val>, idx: usize, env: usize, span: Span },
    UnitAttach { unit_expr: Expr, span: Span },
    UnitConvert { to_expr: Expr, span: Span },
    UnitConvert3 { from_expr: Expr, to_expr: Expr, span: Span },
    UnitMag { unit_expr: Option<Expr>, span: Span },
    DefUnit { name: String, unit_expr: Option<Expr>, span: Span },
    NumSuffix { suffix: String, env: usize, span: Span },
    QuasiquoteBuild { items: Vec<Expr>, done: Vec<Val>, idx: usize, is_vec: bool, env: usize, span: Span },
    QuasiquoteSplice { items: Vec<Expr>, done: Vec<Val>, idx: usize, is_vec: bool, env: usize, span: Span },
    // Iterative HOF Continuations (zero Rust stack recursion!)
    MapLoop { func: Val, seqs: Vec<Vec<Val>>, is_vec: bool, idx: usize, out: Vec<Val>, span: Span },
    FilterLoop { pred: Val, items: Vec<Val>, is_vec: bool, idx: usize, out: Vec<Val>, span: Span },
    FoldLoop { func: Val, items: Vec<Val>, idx: usize, span: Span },
    AnyAllLoop { pred: Val, is_all: bool, items: Vec<Val>, idx: usize, span: Span },
    SortStep(Box<SortStepState>),
    // Numerical callback state machine (deriv, integrate, newton, root, ode-rk4, ode-solve)
    NumCallback(Box<NumCbState>),
}

enum NumCbState {
    Deriv {
        func: Val,
        x: Float,
        h: Float,
        stage: usize, // 0..8 (4 central differences: +/- h, h/2, h/4, h/8)
        samples: Box<[Float; 8]>,
        span: Span,
    },
    Integrate {
        func: Val,
        tol: Float,
        panels: Vec<(Float, Float)>,
        cur_a: Float,
        cur_b: Float,
        pt_idx: usize,
        fvals: Box<[Float; 15]>,
        acc: Float,
        eval_count: usize,
        span: Span,
    },
    Newton {
        func: Val,
        df_opt: Option<Val>,
        x: Float,
        tol: Float,
        iter: usize,
        phase: u8, // 0=got fx, 1=got dfx (explicit), 2=got f(x+h), 3=got f(x-h)
        fx: Float,
        f_plus: Float,
        h: Float,
        span: Span,
    },
    Brent {
        func: Val,
        a: Float,
        b: Float,
        c: Float,
        d: Float,
        e: Float,
        fa: Float,
        fb: Float,
        fc: Float,
        s: Float,
        tol: Float,
        iter: usize,
        phase: u8, // 0=init a, 1=init b, 2=iter s
        span: Span,
    },
    OdeRk4 {
        func: Val,
        y: Vec<Float>,
        is_vec: bool,
        t: Float,
        dt: Float,
        step: usize,
        total_steps: usize,
        stage: u8, // 0=k1, 1=k2, 2=k3, 3=k4
        k1: Vec<Float>,
        k2: Vec<Float>,
        k3: Vec<Float>,
        span: Span,
    },
    OdeRk45 {
        func: Val,
        y: Vec<Float>,
        is_vec: bool,
        t: Float,
        t1: Float,
        h: Float,
        tol: Float,
        steps: usize,
        stage: u8, // 0..6 for k1..k7
        ks: [Vec<Float>; 7],
        span: Span,
    },
}

// Gauss-Kronrod G7-K15 nodes & weights on [-1, 1]
const GK15_NODES: [f64; 15] = [
    -0.991_455_371_120_812_6,
    -0.949_107_912_342_758_5,
    -0.864_864_423_359_769_1,
    -0.741_531_185_599_394_5,
    -0.586_087_235_467_691_1,
    -0.405_845_151_377_397_2,
    -0.207_784_955_007_898_5,
    0.0,
    0.207_784_955_007_898_5,
    0.405_845_151_377_397_2,
    0.586_087_235_467_691_1,
    0.741_531_185_599_394_5,
    0.864_864_423_359_769_1,
    0.949_107_912_342_758_5,
    0.991_455_371_120_812_6,
];

const GK15_WK: [f64; 15] = [
    0.022_935_322_010_529_224,
    0.063_092_092_629_978_56,
    0.104_790_010_322_250_19,
    0.140_653_259_715_525_92,
    0.169_004_726_639_267_9,
    0.190_350_578_064_785_42,
    0.204_432_940_075_298_89,
    0.209_482_141_084_727_82,
    0.204_432_940_075_298_89,
    0.190_350_578_064_785_42,
    0.169_004_726_639_267_9,
    0.140_653_259_715_525_92,
    0.104_790_010_322_250_19,
    0.063_092_092_629_978_56,
    0.022_935_322_010_529_224,
];

const GK15_WG: [f64; 7] = [
    0.129_484_966_168_869_7,
    0.279_705_391_489_276_64,
    0.381_830_050_505_118_9,
    0.417_959_183_673_469_4,
    0.381_830_050_505_118_9,
    0.279_705_391_489_276_64,
    0.129_484_966_168_869_7,
];

const ALL_BUILTIN_NAMES: &[&str] = &[
    "+", "-", "*", "/", "quot", "rem", "mod", "abs", "sign", "min", "max", "clamp",
    "=", "<", "<=", ">", ">=", "!=", "/=", "equal?", "eq?", "not",
    "expt", "pow", "^", "sqrt", "cbrt", "nth-root", "exp", "exp2", "exp10", "expm1",
    "ln", "log", "log10", "log2", "log1p", "hypot",
    "sin", "cos", "tan", "sind", "cosd", "tand", "csc", "sec", "cot",
    "asin", "acos", "atan", "atan2", "asind", "acosd", "atand", "atan2d",
    "sinh", "cosh", "tanh", "sech", "csch", "coth", "asinh", "acosh", "atanh",
    "deg->rad", "rad->deg", "floor", "ceil", "trunc", "round", "frac",
    "exact", "inexact", "float", "rationalize",
    "rect", "polar", "re", "im", "conj", "arg",
    "gamma", "lgamma", "beta", "lbeta", "digamma", "zeta", "erf", "erfc", "erfinv", "erfcinv",
    "j0", "j1", "jn", "y0", "y1", "yn", "ai", "eint", "li2", "agm",
    "gamma-inc", "reg-gamma-p", "reg-gamma-q", "reg-beta-i", "lambert-w",
    "seed!", "rand", "randn", "rand-int",
    "gcd", "lcm", "egcd", "factorial", "!", "binomial", "ncr", "npr",
    "fib", "lucas", "prime?", "next-prime", "prev-prime", "primes-up-to", "prime-pi",
    "factor", "mod-expt", "mod-inv", "isqrt", "kronecker", "jacobi", "legendre",
    "cfrac", "partitions",
    "sum", "prod", "mean", "median", "variance", "pvariance", "stdev", "pstdev",
    "percentile", "cov", "corr", "linreg",
    "dot", "cross", "norm", "mat-mul", "transpose", "trace", "eye",
    "det", "inv", "solve", "rank", "rref", "lu", "qr", "chol", "eig", "svd",
    "mat-ref", "mat-rows", "mat-cols", "mat-from-rows",
    "fft", "ifft", "convolve", "correlate", "poly-roots",
    "si", "si-base", "dim", "same-dim?", "+-", "val", "err", "rel-err",
    "__pct", "__add_pct", "__sub_pct", "__unc_pct", "pct-change", "pct-diff",
    "par", "e12", "e24", "e96", "r-pair", "colebrook", "dew-point", "wet-bulb", "air-enthalpy",
    "amort", "invest",
    "date-diff",
    "element", "molar-mass", "formula-counts", "const-info",
    "bit-and", "&", "bit-or", "|", "bit-xor", "xor", "bit-not", "~", "bit-shl", "<<", "bit-shr", ">>",
    "u8", "i8", "u16", "i16", "u32", "i32", "u64", "i64", "bswap",
    "popcount", "popcnt", "bit-len", "ctz", "ieee754-bits", "bits->ieee754",
    "hex", "bin", "oct", "radix", "sci", "eng", "fix",
    "list", "vec", "cons", "car", "first", "cdr", "rest", "cadr", "second",
    "nth", "last", "len", "length", "assoc", "append", "concat", "reverse",
    "take", "drop", "slice", "range", "linspace", "zip",
    "list->vec", "vec->list", "vec-set", "symbol<?",
    "str-len", "str-ref", "substr", "str-concat",
    "number?", "integer?", "rational?", "real?", "complex?", "exact?", "inexact?",
    "qty?", "unc?", "date?", "list?", "pair?", "cons?", "empty?", "null?", "vec?", "mat?", "table?",
    "string?", "symbol?", "bool?", "fn?", "procedure?",
    "finite?", "infinite?", "nan?", "zero?", "positive?", "negative?", "even?", "odd?",
    // HOFs, Numerical Callbacks, Session & Mode Builtins handled directly in Engine
    "map", "filter", "fold", "foldl", "reduce", "apply", "sort", "any?", "all?",
    "deriv", "integrate", "newton", "root", "ode-rk4", "ode-solve",
    "eval", "error", "hist", "precision", "digits", "angle-mode", "exact-mode", "format-mode",
    "load", "import", "import-csv", "export-csv", "export-json",
];

impl Default for Engine {
    fn default() -> Self {
        Self::new()
    }
}

impl Engine {
    pub fn new() -> Self {
        let (root_arc, prelude_arc) = cached_root_and_prelude();
        let mut envs = Vec::with_capacity(32);
        envs.push(EnvSlot::Shared(Arc::clone(root_arc)));
        envs.push(EnvSlot::Shared(Arc::clone(prelude_arc)));
        // Frame 2: Mutable live user session overlay
        envs.push(EnvSlot::Owned(EnvFrame { parent: Some(1), bindings: HashMap::new() }));

        Self {
            envs,
            root_env: 0,
            prelude_env: 1,
            session_env: 2,
            custom_units: HashMap::new(),
            fx_rates: HashMap::new(),
            block_results: Vec::new(),
            prec: DEFAULT_MPFR_PREC,
            display_digits: DEFAULT_DISPLAY_DIGITS,
            exact_mode: true,
            angle_mode: AngleMode::Rad,
            format_mode: FormatMode::Auto,
            pretty_units: true,
            history: Vec::new(),
            ans: None,
            import_depth: 0,
            read_only_preview: false,
            env_escape_mark: 0,
            env_escaped: false,
            rng: RandState::new(),
            cont_stack: Vec::with_capacity(32),
        }
    }

    pub fn set_fx_rates_json(&mut self, rates_json: &str) -> bool {
        let Ok(parsed) = serde_json::from_str::<serde_json::Value>(rates_json) else {
            return false;
        };
        let obj = if let Some(inner) = parsed.get("rates").and_then(serde_json::Value::as_object) {
            inner
        } else if let Some(top) = parsed.as_object() {
            top
        } else {
            return false;
        };
        let mut applied = 0usize;
        for (k, v) in obj {
            let Some(rate) = v.as_f64() else {
                continue;
            };
            if rate.is_finite() && rate > 0.0 {
                let code = k.trim().to_ascii_uppercase();
                if code.len() == 3 && code.bytes().all(|b| b.is_ascii_uppercase()) {
                    if code == "USD" {
                        self.fx_rates.insert(code, 1.0);
                    } else {
                        self.fx_rates.insert(code, rate);
                    }
                    applied += 1;
                }
            }
        }
        applied > 0
    }

    /// Clear runtime live FX overrides and restore bundled offline reference currency rates.
    pub fn reset_fx_rates(&mut self) {
        self.fx_rates.clear();
    }

    pub const fn num_ctx(&self) -> NumCtx {
        NumCtx {
            prec: self.prec,
            exact_mode: self.exact_mode,
            angle_mode: self.angle_mode,
        }
    }

    pub const fn format_opts(&self) -> FormatOpts {
        FormatOpts {
            display_digits: self.display_digits,
            mode: self.format_mode,
            angle_mode: self.angle_mode,
            pretty_units: self.pretty_units,
            precision: self.prec,
        }
    }

    /// O(1) session reset — discards user session bindings while keeping `Root+Prelude` hot!
    pub fn reset_session(&mut self) {
        self.envs.truncate(2);
        self.envs.push(EnvSlot::Owned(EnvFrame { parent: Some(1), bindings: HashMap::new() }));
        self.session_env = 2;
        self.custom_units.clear();
        self.block_results.clear();
        self.history.clear();
        self.ans = None;
    }

    /// Number of allocated environment frames (used to verify zero heap leaks).
    pub fn env_frame_count(&self) -> usize {
        self.envs.len()
    }

    /// Evaluate a snippet (single expression, bare line `* 5 6`, PEMDAS `2 + 3 * 4`, or block)
    /// in the live session environment.
    pub fn eval_live(&mut self, src: &str) -> EvalResult<Val> {
        let tokens = tokenize(src, true)?;
        let divider_offs = collect_section_divider_offsets(src, &tokens);
        let forms = parse_program_with_tokens(&tokens)?;
        if forms.is_empty() {
            if !divider_offs.is_empty() {
                self.block_results.clear();
            }
            return Ok(Val::Nil);
        }
        let mut last = Val::Nil;
        let mut prev_end = 0usize;
        for form in forms {
            if divider_offs.iter().any(|&off| off >= prev_end && off < form.span.off) {
                self.block_results.clear();
            }
            let is_sub = is_subtotal_expr(&form);
            let form_end = form.span.end();
            last = self.eval_expr_with_budget(form, self.session_env, MAX_EVAL_STEPS)?;
            self.record_history(last.clone());
            if !is_sub {
                self.record_block_result(&last);
            }
            prev_end = form_end;
        }
        if divider_offs.iter().any(|&off| off >= prev_end) {
            self.block_results.clear();
        }
        Ok(last)
    }

    /// Evaluate a region/block returning per-form outcomes in the live session environment.
    pub fn eval_region_live(&mut self, src: &str) -> EvalResult<Vec<FormEvalOutcome>> {
        let tokens = tokenize(src, true)?;
        let divider_offs = collect_section_divider_offsets(src, &tokens);
        let forms = parse_program_with_tokens(&tokens)?;
        let mut outcomes = Vec::with_capacity(forms.len());
        let mut prev_end = 0usize;
        for form in forms {
            if divider_offs.iter().any(|&off| off >= prev_end && off < form.span.off) {
                self.block_results.clear();
            }
            let sp = form.span;
            let is_sub = is_subtotal_expr(&form);
            match self.eval_expr_with_budget(form, self.session_env, MAX_EVAL_STEPS) {
                Ok(v) => {
                    self.record_history(v.clone());
                    if !is_sub {
                        self.record_block_result(&v);
                    }
                    outcomes.push(FormEvalOutcome { span: sp, result: Ok(v) });
                    prev_end = sp.end();
                }
                Err(e) => {
                    outcomes.push(FormEvalOutcome { span: sp, result: Err(e) });
                    break;
                }
            }
        }
        Ok(outcomes)
    }

    /// Clean-slate reproducible whole-buffer evaluation (`C-c C-b`).
    /// Runs top-to-bottom in a fresh session frame over immutable `Root+Prelude`, truncating
    /// prior session frames so repeated buffer evaluations never leak `EnvFrame` heap memory.
    pub fn eval_buffer_fresh(&mut self, src: &str) -> EvalResult<Vec<FormEvalOutcome>> {
        let tokens = tokenize(src, true)?;
        self.eval_buffer_fresh_with_src_tokens(src, &tokens)
    }

    /// Whole-buffer evaluation from an already-tokenized slice (eliminates double lexing in FFI).
    pub fn eval_buffer_fresh_tokens(&mut self, tokens: &[Token]) -> EvalResult<Vec<FormEvalOutcome>> {
        let forms = parse_program_with_tokens(tokens)?;
        Ok(self.eval_buffer_fresh_forms(forms, &[]))
    }

    /// Whole-buffer evaluation with source text & pre-lexed tokens (tracks `; ---` dividers for `subtotal`).
    pub fn eval_buffer_fresh_with_src_tokens(
        &mut self,
        src: &str,
        tokens: &[Token],
    ) -> EvalResult<Vec<FormEvalOutcome>> {
        let divider_offs = collect_section_divider_offsets(src, tokens);
        let forms = parse_program_with_tokens(tokens)?;
        Ok(self.eval_buffer_fresh_forms(forms, &divider_offs))
    }

    fn eval_buffer_fresh_forms(
        &mut self,
        forms: Vec<Expr>,
        divider_offs: &[usize],
    ) -> Vec<FormEvalOutcome> {
        let saved_history = std::mem::take(&mut self.history);
        let saved_ans = self.ans.take();
        // Truncate prior session frames (keeping immutable root=0 and prelude=1 hot)
        self.envs.truncate(2);
        self.envs.push(EnvSlot::Owned(EnvFrame {
            parent: Some(self.prelude_env),
            bindings: HashMap::new(),
        }));
        self.session_env = 2;
        self.custom_units.clear();
        self.block_results.clear();

        let mut outcomes = Vec::with_capacity(forms.len());
        let mut had_error = false;
        let mut prev_end = 0usize;
        for form in forms {
            if divider_offs.iter().any(|&off| off >= prev_end && off < form.span.off) {
                self.block_results.clear();
            }
            let sp = form.span;
            let is_sub = is_subtotal_expr(&form);
            match self.eval_expr_with_budget(form, self.session_env, MAX_EVAL_STEPS) {
                Ok(v) => {
                    self.record_history(v.clone());
                    if !is_sub {
                        self.record_block_result(&v);
                    }
                    outcomes.push(FormEvalOutcome { span: sp, result: Ok(v) });
                    prev_end = sp.end();
                }
                Err(e) => {
                    had_error = true;
                    outcomes.push(FormEvalOutcome { span: sp, result: Err(e) });
                    break;
                }
            }
        }
        if divider_offs.iter().any(|&off| off >= prev_end) {
            self.block_results.clear();
        }

        // Keep fresh env live (full swap on success; partial 1..k-1 committed on error for debugging!)
        if had_error && outcomes.len() == 1 && self.ans.is_none() {
            // Only restore saved_ans/history values that do not hold closures from truncated session frames
            if let Some(prev_ans) = saved_ans
                && !val_contains_closure_ge(&prev_ans, 2)
            {
                self.ans = Some(prev_ans);
            }
            if self.history.is_empty() {
                self.history = saved_history
                    .into_iter()
                    .filter(|v| !val_contains_closure_ge(v, 2))
                    .collect();
            }
        }
        outcomes
    }

    /// Non-mutating live preview evaluation in a discarded read-only overlay frame.
    /// Rejects mutating forms (`define`, `defun`, `setq`, `set!`, `undef`, `reset!`, `defunit`,
    /// `load`, `import*`, `export-*`, `seed!`, mode setters), enforces a tight 25,000-step fuel
    /// cap, auto-closes unbalanced delimiters, and ignores dangling trailing binary operators.
    pub fn eval_preview(&mut self, src: &str) -> EvalResult<Val> {
        let forms = parse_preview_program(src)?;
        if forms.is_empty() {
            return Err(Diagnostic::syntax(Span::default(), "Empty preview expression"));
        }
        for form in &forms {
            check_preview_safe_ast(form)?;
        }
        let overlay_mark = self.envs.len();
        let overlay_env = self.alloc_env(self.session_env);
        let prev_ro = self.read_only_preview;
        self.read_only_preview = true;

        let mut last = Val::Nil;
        let mut res = Ok(());
        for form in forms {
            match self.eval_expr_with_budget(form, overlay_env, PREVIEW_EVAL_STEPS) {
                Ok(v) => last = v,
                Err(e) => {
                    res = Err(e);
                    break;
                }
            }
        }

        self.read_only_preview = prev_ro;
        self.envs.truncate(overlay_mark);
        res.map(|()| last)
    }

    /// Sample `expr` at `out_y.len().min(512)` evenly spaced points in `[x_min, x_max]` inside a
    /// discarded read-only overlay frame. If `expr` is a bare callable symbol (user closure or
    /// builtin), calls `(expr x)`; otherwise evaluates `expr` with `var_name` bound to `x`.
    /// Writes `f64::NAN` on domain error/asymptote/complex output and returns samples written.
    pub fn sample_fn_f64(
        &mut self,
        expr: &str,
        var_name: &str,
        x_min: f64,
        x_max: f64,
        out_y: &mut [f64],
    ) -> usize {
        let n = out_y.len().min(MAX_SAMPLE_POINTS);
        if n == 0 || !x_min.is_finite() || !x_max.is_finite() {
            return 0;
        }
        let Ok(forms) = parse_program(expr) else {
            return 0;
        };
        let Some(form) = forms.into_iter().last() else {
            return 0;
        };
        let var = if var_name.is_empty() { "x" } else { var_name };
        let eval_form = if let ExprKind::Sym(ref fname) = form.kind
            && matches!(
                self.lookup_env(self.session_env, fname),
                Some(Val::Closure(_) | Val::Builtin(_))
            )
        {
            let sp = form.span;
            Expr::new(
                ExprKind::List(vec![form, Expr::new(ExprKind::Sym(var.to_string()), sp)]),
                sp,
            )
        } else {
            form
        };
        if check_preview_safe_ast(&eval_form).is_err() {
            for slot in &mut out_y[..n] {
                *slot = f64::NAN;
            }
            return n;
        }

        let mut overlay = FastPlotOverlay::new(self, &eval_form, var);
        for (i, slot) in out_y[..n].iter_mut().enumerate() {
            let x = if n == 1 {
                x_min
            } else {
                x_min + (x_max - x_min) * (i as f64) / ((n - 1) as f64)
            };
            *slot = overlay.eval(self, x);
        }
        overlay.finish(self);
        n
    }

    /// Analyze a 1D real function over `[x_min, x_max]` for smart inline plots (full analysis).
    pub fn analyze_fn(
        &mut self,
        expr: &str,
        var_name: &str,
        x_min: f64,
        x_max: f64,
        sample_count: usize,
    ) -> FnAnalysis {
        self.analyze_fn_opts(expr, var_name, x_min, x_max, sample_count, true, true)
    }

    /// Analyze a 1D real function over `[x_min, x_max]` with opt-in integral and derivative
    /// computation, reusing the primary sample grid for bracketing and Simpson endpoints.
    /// All loops are strictly bounded (Power of 10); runs in a discarded read-only overlay frame.
    #[allow(clippy::too_many_arguments)]
    pub fn analyze_fn_opts(
        &mut self,
        expr: &str,
        var_name: &str,
        x_min: f64,
        x_max: f64,
        sample_count: usize,
        include_integral: bool,
        include_deriv: bool,
    ) -> FnAnalysis {
        const MAX_FEATURES: usize = 32;
        const BISECT_ITERS: usize = 60;
        const GOLDEN_ITERS: usize = 50;
        const MAX_SIMPSON_DEPTH: usize = 12;
        const MAX_SIMPSON_PANELS: usize = 128;

        struct SimpsonPanel {
            a: f64,
            b: f64,
            fa: f64,
            fm: f64,
            fb: f64,
            whole: f64,
            tol: f64,
            depth: usize,
        }

        if !x_min.is_finite() || !x_max.is_finite() || x_max <= x_min {
            return FnAnalysis::empty_err();
        }
        let Ok(forms) = parse_program(expr) else {
            return FnAnalysis::empty_err();
        };
        let Some(form) = forms.into_iter().last() else {
            return FnAnalysis::empty_err();
        };
        let var = if var_name.is_empty() { "x" } else { var_name };
        let eval_form = if let ExprKind::Sym(ref fname) = form.kind
            && matches!(
                self.lookup_env(self.session_env, fname),
                Some(Val::Closure(_) | Val::Builtin(_))
            )
        {
            let sp = form.span;
            Expr::new(
                ExprKind::List(vec![form, Expr::new(ExprKind::Sym(var.to_string()), sp)]),
                sp,
            )
        } else {
            form
        };
        if check_preview_safe_ast(&eval_form).is_err() {
            return FnAnalysis::empty_err();
        }

        let n_deriv = sample_count.clamp(2, MAX_SAMPLE_POINTS);
        let scan_n = sample_count.clamp(96, 256);
        let span_x = x_max - x_min;

        let mut overlay = FastPlotOverlay::new(self, &eval_form, var);

        // 1. Dense grid scan
        let mut xs = Vec::with_capacity(scan_n);
        let mut ys = Vec::with_capacity(scan_n);
        let mut any_finite = false;
        for i in 0..scan_n {
            let x = x_min + span_x * (i as f64) / ((scan_n - 1) as f64);
            let y = overlay.eval(self, x);
            if y.is_finite() {
                any_finite = true;
            }
            xs.push(x);
            ys.push(y);
        }
        if !any_finite {
            overlay.finish(self);
            return FnAnalysis::empty_err();
        }

        // 2. Real roots via grid zero hits + sign-change bisection/secant refinement
        let mut roots: Vec<FnPoint> = Vec::new();
        let root_dedup = (span_x * 1e-4).max(1e-9);
        for i in 0..scan_n {
            if roots.len() >= MAX_FEATURES {
                break;
            }
            if ys[i].is_finite() && ys[i].abs() <= 1e-11 {
                let rx = snap_f64_zero(xs[i]);
                if !roots.iter().any(|p| (p.x - rx).abs() < root_dedup) {
                    roots.push(FnPoint { x: rx, y: 0.0 });
                }
            }
            if i + 1 < scan_n
                && ys[i].is_finite()
                && ys[i + 1].is_finite()
                && ((ys[i] < 0.0 && ys[i + 1] > 0.0) || (ys[i] > 0.0 && ys[i + 1] < 0.0))
            {
                let mut a = xs[i];
                let mut b = xs[i + 1];
                let mut fa = ys[i];
                let mut fb = ys[i + 1];
                let edge_scale = fa.abs().min(fb.abs()).max(1.0);
                for _ in 0..BISECT_ITERS {
                    if (b - a).abs() <= 1e-12 * (1.0 + a.abs().max(b.abs())) {
                        break;
                    }
                    // Illinois-style safeguarded secant / midpoint step
                    let mid = f64::midpoint(a, b);
                    let cand = if (fb - fa).abs() > 1e-30 {
                        let s = b - fb * (b - a) / (fb - fa);
                        if s > a + 0.1 * (b - a) && s < b - 0.1 * (b - a) { s } else { mid }
                    } else {
                        mid
                    };
                    let fc = overlay.eval(self, cand);
                    if !fc.is_finite() {
                        fa = f64::NAN;
                        break;
                    }
                    if fc.abs() <= 1e-13 {
                        a = cand;
                        b = cand;
                        fa = fc;
                        fb = fc;
                        break;
                    }
                    if (fa < 0.0 && fc > 0.0) || (fa > 0.0 && fc < 0.0) {
                        b = cand;
                        fb = fc;
                    } else {
                        a = cand;
                        fa = fc;
                    }
                }
                if fa.is_finite() && fb.is_finite() {
                    let rx = f64::midpoint(a, b);
                    let ry = overlay.eval(self, rx);
                    // Pole guard: reject vertical asymptotes (`1/x`, `tan(x)`) where |f(r)| is large
                    if ry.is_finite() && ry.abs() <= 1e-5 * edge_scale && ry.abs() <= 1e-4 {
                        let rx_clean = snap_f64_zero(rx);
                        let ry_clean = snap_f64_zero(ry);
                        if !roots.iter().any(|p| (p.x - rx_clean).abs() < root_dedup) {
                            roots.push(FnPoint { x: rx_clean, y: ry_clean });
                        }
                    }
                }
            }
        }

        // 3. Local extrema via interior peak/trough detection + bounded Golden-Section refinement
        let inv_phi = 0.618_033_988_749_894_9_f64;
        let mut extrema: Vec<FnExtremum> = Vec::new();
        let ext_dedup = (span_x * 1e-3).max(1e-7);
        for i in 1..scan_n.saturating_sub(1) {
            if extrema.len() >= MAX_FEATURES {
                break;
            }
            let (yl, ym, yr) = (ys[i - 1], ys[i], ys[i + 1]);
            if !yl.is_finite() || !ym.is_finite() || !yr.is_finite() {
                continue;
            }
            let is_max = ym >= yl && ym >= yr && (ym > yl || ym > yr);
            let is_min = ym <= yl && ym <= yr && (ym < yl || ym < yr);
            if !is_max && !is_min {
                continue;
            }
            let mut a = xs[i - 1];
            let mut b = xs[i + 1];
            let mut c = b - inv_phi * (b - a);
            let mut d = a + inv_phi * (b - a);
            let mut fc = overlay.eval(self, c);
            let mut fd = overlay.eval(self, d);
            let mut valid = fc.is_finite() && fd.is_finite();
            for _ in 0..GOLDEN_ITERS {
                if !valid || (b - a).abs() <= 1e-10 * (1.0 + a.abs().max(b.abs())) {
                    break;
                }
                let take_left = if is_max { fc > fd } else { fc < fd };
                if take_left {
                    b = d;
                    d = c;
                    fd = fc;
                    c = b - inv_phi * (b - a);
                    fc = overlay.eval(self, c);
                    if !fc.is_finite() {
                        valid = false;
                    }
                } else {
                    a = c;
                    c = d;
                    fc = fd;
                    d = a + inv_phi * (b - a);
                    fd = overlay.eval(self, d);
                    if !fd.is_finite() {
                        valid = false;
                    }
                }
            }
            if !valid {
                continue;
            }
            let ex = f64::midpoint(a, b);
            let ey = overlay.eval(self, ex);
            if !ey.is_finite() {
                continue;
            }
            // Reject false extrema right on domain boundary or discontinuous pole spikes
            if ex <= x_min + span_x * 1e-6 || ex >= x_max - span_x * 1e-6 {
                continue;
            }
            let ex_clean = snap_f64_zero(ex);
            let ey_clean = snap_f64_zero(ey);
            let kind = if is_max { "max" } else { "min" };
            if !extrema.iter().any(|p| (p.x - ex_clean).abs() < ext_dedup) {
                extrema.push(FnExtremum { x: ex_clean, y: ey_clean, kind });
            }
            // Also capture even-multiplicity touch roots (e.g. `x^2` touching 0)
            if ey_clean.abs() <= 1e-7
                && roots.len() < MAX_FEATURES
                && !roots.iter().any(|p| (p.x - ex_clean).abs() < root_dedup)
            {
                roots.push(FnPoint { x: ex_clean, y: 0.0 });
            }
        }
        roots.sort_by(|a, b| a.x.total_cmp(&b.x));
        extrema.sort_by(|a, b| a.x.total_cmp(&b.x));

        // 4. Y-intercept if 0 lies in [x_min, x_max] (reuse exact grid hit if present)
        let y_intercept = if x_min <= 0.0 && 0.0 <= x_max {
            let y0 = xs
                .iter()
                .zip(ys.iter())
                .find(|&(&gx, _)| gx.abs() <= 1e-15)
                .map_or_else(|| overlay.eval(self, 0.0), |(_, &gy)| gy);
            y0.is_finite().then(|| snap_f64_zero(y0))
        } else {
            None
        };

        // 5. Definite integral over [x_min, x_max] via bounded iterative Adaptive Simpson's Rule
        // (skipped completely when `include_integral == false`; reuses grid endpoints `ys[0]` / `ys[scan_n - 1]`)
        let integral = if include_integral {
            let fa = ys[0];
            let fb = ys[scan_n - 1];
            let mid0 = f64::midpoint(x_min, x_max);
            let fm0 = if scan_n % 2 == 1 { ys[scan_n / 2] } else { overlay.eval(self, mid0) };
            if fa.is_finite() && fb.is_finite() && fm0.is_finite() {
                let s0 = (x_max - x_min) * (fa + 4.0 * fm0 + fb) / 6.0;
                let mut stack: Vec<SimpsonPanel> = Vec::with_capacity(32);
                stack.push(SimpsonPanel {
                    a: x_min,
                    b: x_max,
                    fa,
                    fm: fm0,
                    fb,
                    whole: s0,
                    tol: 1e-8,
                    depth: 0,
                });
                let mut acc = 0.0_f64;
                let mut ok_int = true;
                let mut panels = 0usize;
                while let Some(p) = stack.pop() {
                    panels += 1;
                    if panels > MAX_SIMPSON_PANELS {
                        acc += p.whole;
                        continue;
                    }
                    let m = f64::midpoint(p.a, p.b);
                    let lm = f64::midpoint(p.a, m);
                    let rm = f64::midpoint(m, p.b);
                    let flm = overlay.eval(self, lm);
                    let frm = overlay.eval(self, rm);
                    if !flm.is_finite() || !frm.is_finite() {
                        ok_int = false;
                        break;
                    }
                    let left = (m - p.a) * (p.fa + 4.0 * flm + p.fm) / 6.0;
                    let right = (p.b - m) * (p.fm + 4.0 * frm + p.fb) / 6.0;
                    let delta = left + right - p.whole;
                    if p.depth >= MAX_SIMPSON_DEPTH || delta.abs() <= 15.0 * p.tol {
                        acc += left + right + delta / 15.0;
                    } else {
                        stack.push(SimpsonPanel {
                            a: m,
                            b: p.b,
                            fa: p.fm,
                            fm: frm,
                            fb: p.fb,
                            whole: right,
                            tol: p.tol * 0.5,
                            depth: p.depth + 1,
                        });
                        stack.push(SimpsonPanel {
                            a: p.a,
                            b: m,
                            fa: p.fa,
                            fm: flm,
                            fb: p.fm,
                            whole: left,
                            tol: p.tol * 0.5,
                            depth: p.depth + 1,
                        });
                    }
                }
                if ok_int && acc.is_finite() {
                    Some(snap_f64_zero(acc))
                } else {
                    None
                }
            } else {
                None
            }
        } else {
            None
        };

        // 6. Central-difference derivative samples (skipped completely when `include_deriv == false`)
        let deriv_samples = if include_deriv {
            let h = (span_x * 1e-5).clamp(1e-8, 1e-4);
            let mut out = Vec::with_capacity(n_deriv);
            for i in 0..n_deriv {
                let x = x_min + span_x * (i as f64) / ((n_deriv - 1) as f64);
                let fp = overlay.eval(self, x + h);
                let fm = overlay.eval(self, x - h);
                let dy = if fp.is_finite() && fm.is_finite() {
                    (fp - fm) / (2.0 * h)
                } else {
                    let fc = ys
                        .get(i)
                        .copied()
                        .filter(|_| n_deriv == scan_n)
                        .unwrap_or_else(|| overlay.eval(self, x));
                    if fc.is_finite() && fp.is_finite() {
                        (fp - fc) / h
                    } else if fc.is_finite() && fm.is_finite() {
                        (fc - fm) / h
                    } else {
                        f64::NAN
                    }
                };
                if dy.is_finite() {
                    out.push(FnPoint {
                        x: snap_f64_zero(x),
                        y: snap_f64_zero(dy),
                    });
                }
            }
            out
        } else {
            Vec::new()
        };

        overlay.finish(self);

        FnAnalysis {
            ok: true,
            roots,
            extrema,
            y_intercept,
            integral,
            deriv_samples,
        }
    }

    fn record_history(&mut self, v: Val) {
        self.ans = Some(v.clone());
        if self.history.len() >= MAX_HISTORY {
            self.history.remove(0);
        }
        self.history.push(v);
    }

    pub fn user_bindings(&self) -> Vec<(String, Val)> {
        let mut pairs: Vec<(String, Val)> = self.envs[self.session_env]
            .frame()
            .bindings
            .iter()
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect();
        pairs.sort_by(|a, b| a.0.cmp(&b.0));
        pairs
    }

    pub fn prelude_docs(&self) -> Vec<(String, String, DocCat)> {
        let mut out = Vec::new();
        for (name, val) in &self.envs[self.prelude_env].frame().bindings {
            if let Val::Closure(cl) = val {
                let raw_doc = cl.doc.as_deref().unwrap_or("");
                let (cat, summary) = parse_doc_category(raw_doc);
                let mut sig = format!("({name}");
                for p in &cl.params {
                    sig.push(' ');
                    sig.push_str(p);
                }
                if let Some(r) = &cl.rest_param {
                    sig.push_str(" . ");
                    sig.push_str(r);
                }
                sig.push(')');
                let full = if summary.is_empty() { sig } else { format!("{sig} — {summary}") };
                out.push((name.clone(), full, cat));
            }
        }
        out.sort_by(|a, b| a.0.cmp(&b.0));
        out
    }

    pub fn describe_symbol(&self, sym: &str) -> Option<String> {
        if let Some(d) = lookup_builtin_doc(sym) {
            return Some(format!("{} — {}", d.sig, d.summary));
        }
        if let Some(c) = lookup_phys_const(sym) {
            return Some(format!("{} [{}] ({}) — {}", c.sym, c.unit_pretty, c.uncertainty, c.name));
        }
        if let Some(Val::Closure(cl)) = self.lookup_env(self.session_env, sym) {
            let mut sig = format!("({sym}");
            for p in &cl.params {
                sig.push(' ');
                sig.push_str(p);
            }
            if let Some(r) = &cl.rest_param {
                sig.push_str(" . ");
                sig.push_str(r);
            }
            sig.push(')');
            if let Some(doc) = &cl.doc {
                let (_, clean) = parse_doc_category(doc);
                return Some(format!("{sig} — {clean}"));
            }
            return Some(sig);
        }
        None
    }

    pub fn all_symbol_names(&self) -> Vec<String> {
        let mut names: Vec<String> = Vec::with_capacity(420);
        for d in BUILTIN_DOCS {
            names.push(d.name.to_string());
        }
        for c in CODATA_TABLE {
            names.push(c.sym.to_string());
        }
        for k in self.envs[self.prelude_env].frame().bindings.keys() {
            names.push(k.clone());
        }
        for k in self.envs[self.session_env].frame().bindings.keys() {
            names.push(k.clone());
        }
        for m in ["pi", "tau", "e", "phi", "euler-gamma", "i", "inf", "nan", "ans"] {
            names.push(m.to_string());
        }
        names.sort();
        names.dedup();
        names
    }

    fn alloc_env(&mut self, parent: usize) -> usize {
        let id = self.envs.len();
        self.envs.push(EnvSlot::Owned(EnvFrame { parent: Some(parent), bindings: HashMap::new() }));
        id
    }

    fn lookup_env(&self, mut env_id: usize, name: &str) -> Option<Val> {
        for _ in 0..MAX_CALL_DEPTH {
            let frame = self.envs.get(env_id)?.frame();
            if let Some(v) = frame.bindings.get(name) {
                return Some(v.clone());
            }
            if let Some(p) = frame.parent {
                env_id = p;
            } else {
                break;
            }
        }
        None
    }

    /// Lookup a symbol strictly in lexical/session frames (ignoring immutable root & prelude frames).
    /// Used so user variables (`k = 5`, `f(t) = 2t + 1`) shadow units/SI suffixes while root builtins
    /// (`min`, `t`) never shadow inline units (`5min`, `5t`).
    fn lookup_user_or_local_env(&self, mut env_id: usize, name: &str) -> Option<Val> {
        for _ in 0..MAX_CALL_DEPTH {
            if env_id == self.root_env || env_id == self.prelude_env {
                break;
            }
            let frame = self.envs.get(env_id)?.frame();
            if let Some(v) = frame.bindings.get(name) {
                return Some(v.clone());
            }
            if let Some(p) = frame.parent {
                env_id = p;
            } else {
                break;
            }
        }
        None
    }

    fn bind_env_val(&mut self, env_id: usize, name: String, val: Val) {
        if env_id < self.env_escape_mark && val_contains_closure_ge(&val, self.env_escape_mark) {
            self.env_escaped = true;
        }
        self.envs[env_id].frame_mut().bindings.insert(name, val);
    }

    fn set_existing_env(&mut self, mut env_id: usize, name: &str, val: Val) -> bool {
        for _ in 0..MAX_CALL_DEPTH {
            if env_id == self.root_env || env_id == self.prelude_env {
                return false; // Never mutate immutable base frames!
            }
            if self.envs[env_id].frame().bindings.contains_key(name) {
                self.bind_env_val(env_id, name.to_string(), val);
                return true;
            }
            if let Some(p) = self.envs[env_id].frame().parent {
                env_id = p;
            } else {
                break;
            }
        }
        false
    }

    fn eval_dynamic_const(&self, name: &str) -> Option<Val> {
        let canonical = match name {
            "π" | "math:pi" => "pi",
            "τ" | "math:tau" => "tau",
            "φ" | "math:phi" => "phi",
            "∞" | "math:inf" => "inf",
            "math:e" => "e",
            "math:i" => "i",
            "math:euler-gamma" => "euler-gamma",
            "math:nan" => "nan",
            other => other,
        };
        match canonical {
            "pi" => Some(Val::Float(Float::with_val(self.prec, crate::engine::big::float::Constant::Pi))),
            "tau" => Some(Val::Float(Float::with_val(self.prec, crate::engine::big::float::Constant::Pi) * 2)),
            "e" => Some(Val::Float(const_e(self.prec))),
            "phi" => Some(Val::Float((Float::with_val(self.prec, 5).sqrt() + 1) / 2)),
            "euler-gamma" => Some(Val::Float(Float::with_val(self.prec, crate::engine::big::float::Constant::Euler))),
            "i" => Some(Val::complex_exact(Rational::from(0), Rational::from(1))),
            "inf" => Some(Val::Float(Float::with_val(self.prec, crate::engine::big::float::Special::Infinity))),
            "-inf" => Some(Val::Float(Float::with_val(self.prec, crate::engine::big::float::Special::NegInfinity))),
            "nan" => Some(Val::Float(Float::with_val(self.prec, crate::engine::big::float::Special::Nan))),
            _ => None,
        }
    }

    fn eval_phys_const(&self, name: &str) -> Option<Val> {
        let def = lookup_phys_const(name)?;
        let mag = match def.spec {
            ConstValSpec::ExactRat(ns, ds) => {
                let n = ns.parse::<Integer>().ok()?;
                let d = ds.parse::<Integer>().ok()?;
                Val::rat_normalized(Rational::from((n, d)))
            }
            ConstValSpec::Measured(s) => {
                let parsed = Float::parse(s).ok()?;
                Val::Float(Float::with_val(self.prec, parsed))
            }
            ConstValSpec::Hbar => {
                let h = Float::with_val(self.prec, Float::parse("6.62607015e-34").ok()?);
                let two_pi = Float::with_val(self.prec, crate::engine::big::float::Constant::Pi) * 2;
                Val::Float(h / two_pi)
            }
            ConstValSpec::Sigma => {
                let pi = Float::with_val(self.prec, crate::engine::big::float::Constant::Pi);
                let kb = Float::with_val(self.prec, Float::parse("1.380649e-23").ok()?);
                let h = Float::with_val(self.prec, Float::parse("6.62607015e-34").ok()?);
                let hbar = &h / (Float::with_val(self.prec, 2) * &pi);
                let c = Float::with_val(self.prec, 299_792_458i64);
                let num = pi.pow(2) * kb.pow(4);
                let den = Float::with_val(self.prec, 60) * hbar.pow(3) * c.pow(2);
                Val::Float(num / den)
            }
            ConstValSpec::Z0 => {
                let mu0 = Float::with_val(self.prec, Float::parse("1.25663706127e-6").ok()?);
                let c = Float::with_val(self.prec, 299_792_458i64);
                Val::Float(mu0 * c)
            }
            ConstValSpec::Ke => {
                let eps0 = Float::with_val(self.prec, Float::parse("8.8541878188e-12").ok()?);
                let four_pi = Float::with_val(self.prec, crate::engine::big::float::Constant::Pi) * 4;
                Val::Float(Float::with_val(self.prec, 1) / (four_pi * eps0))
            }
        };
        Some(make_si_quantity(mag, def.dim, def.unit_ascii, def.unit_pretty))
    }

    fn resolve_symbol(&self, env_id: usize, name: &str, span: Span) -> EvalResult<Val> {
        // 0. ISO Gregorian calendar date literal `@YYYY-MM-DD`
        if name.starts_with('@') {
            return Ok(Val::Date(crate::engine::value::parse_iso_date(name, span)?));
        }
        // 1. Lexical & session bindings (allows shadowing `pi`, `e`, `i`, `t`, `ans`, `today`, etc.)
        if let Some(v) = self.lookup_env(env_id, name) {
            return Ok(v);
        }
        // 1b. Dynamic current UTC calendar date (`today`) & block running sum (`subtotal`)
        if name == "today" {
            return Ok(Val::Date(crate::engine::value::current_utc_date_days()));
        }
        if name == "subtotal" {
            return self.eval_block_subtotal(span);
        }
        // 2. Interactive history bindings (`ans`, `_`, `$1`..`$N`)
        if name == "ans" || name == "_" {
            return self.ans.clone().ok_or_else(|| {
                Diagnostic::unbound(span, format!("'{name}' is not set yet (evaluate an expression first)"))
            });
        }
        if let Some(rest) = name.strip_prefix('$')
            && let Ok(idx) = rest.parse::<usize>()
            && idx >= 1
        {
            return self.history.get(idx - 1).cloned().ok_or_else(|| {
                Diagnostic::unbound(span, format!("History entry '${idx}' does not exist yet"))
            });
        }
        // 3. Dynamic-precision math constants
        if let Some(v) = self.eval_dynamic_const(name) {
            return Ok(v);
        }
        // 4. CODATA 2022 + IAU physical constants (`phys:*`)
        if let Some(v) = self.eval_phys_const(name) {
            return Ok(v);
        }
        // 5. Helpful natural-language suggestion (CODATA hint or 1-edit match!)
        if let Some(c) = suggest_phys_const(name) {
            return Err(Diagnostic::unbound(
                span,
                format!("Unknown symbol '{name}' — did you mean '{}' ({})?", c.sym, c.name),
            ));
        }
        if let Some(closest) = self.suggest_closest_symbol(name) {
            return Err(Diagnostic::unbound(
                span,
                format!("Unknown symbol '{name}' — did you mean '{closest}'?"),
            ));
        }
        Err(Diagnostic::unbound(span, format!("Unknown symbol '{name}'")))
    }

    fn suggest_closest_symbol(&self, query: &str) -> Option<String> {
        let mut best: Option<(usize, String)> = None;
        for cand in self.all_symbol_names() {
            let d = edit_distance_bounded(query, &cand, 2);
            if (d <= 1 || (query.len() >= 4 && d == 2))
                && best.as_ref().is_none_or(|(bd, _)| d < *bd)
            {
                best = Some((d, cand));
            }
        }
        best.map(|(_, s)| s)
    }

    // -----------------------------------------------------------------------
    // Core Iterative CEK Loop (Zero Recursion, Strict Fuel & Depth Bounds)
    // -----------------------------------------------------------------------

    fn eval_expr_with_budget(&mut self, root: Expr, start_env: usize, step_budget: usize) -> EvalResult<Val> {
        let prev_mark = self.env_escape_mark;
        let prev_escaped = self.env_escaped;
        let mark = self.envs.len();
        self.env_escape_mark = mark;
        self.env_escaped = false;

        let mut ctrl = Control::Eval(root, start_env);
        let mut stack = std::mem::take(&mut self.cont_stack);
        stack.clear();
        let mut steps: usize = 0;

        let result = loop {
            steps += 1;
            if steps > step_budget {
                break Err(Diagnostic::step_limit(Span::default(), step_budget));
            }
            if stack.len() > MAX_CALL_DEPTH {
                break Err(Diagnostic::depth_limit(Span::default(), MAX_CALL_DEPTH));
            }

            match ctrl {
                Control::Eval(expr, env) => match self.step_eval(expr, env, &mut stack) {
                    Ok(c) => ctrl = c,
                    Err(e) => break Err(e),
                },
                Control::Apply(val) => {
                    let Some(cont) = stack.pop() else {
                        break Ok(val);
                    };
                    match self.step_cont(cont, val, &mut stack) {
                        Ok(c) => ctrl = c,
                        Err(e) => break Err(e),
                    }
                }
                Control::CallFn { func, args, span } => {
                    match self.step_call_fn(func, args, span, &mut stack) {
                        Ok(c) => ctrl = c,
                        Err(e) => break Err(e),
                    }
                }
            }
        };

        stack.clear();
        if stack.capacity() > self.cont_stack.capacity() && stack.capacity() <= 256 {
            self.cont_stack = stack;
        }

        let result_escaped = result
            .as_ref()
            .is_ok_and(|v| val_contains_closure_ge(v, mark));
        let any_escaped = self.env_escaped || result_escaped;
        if !any_escaped && self.envs.len() > mark {
            self.envs.truncate(mark);
        }
        self.env_escape_mark = prev_mark;
        self.env_escaped = prev_escaped || any_escaped;
        result
    }

    fn step_eval(&mut self, expr: Expr, env: usize, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        let span = expr.span;
        match expr.kind {
            ExprKind::Bool(b) => Ok(Control::Apply(Val::Bool(b))),
            ExprKind::Str(s) => Ok(Control::Apply(Val::Str(s))),
            ExprKind::Num(raw) => Ok(Control::Apply(crate::engine::value::parse_number_literal(&raw, self.prec, span)?)),
            ExprKind::Sym(s) => Ok(Control::Apply(self.resolve_symbol(env, &s, span)?)),
            ExprKind::Quote(inner) => Ok(Control::Apply(expr_to_datum(&inner, self.prec, span)?)),
            ExprKind::Quasiquote(inner) => self.start_quasiquote(*inner, env, stack),
            ExprKind::Unquote(_) | ExprKind::UnquoteSplice(_) => {
                Err(Diagnostic::syntax(span, "Unquote ',' / ',@' is only valid inside quasiquote '`'"))
            }
            ExprKind::LitVec(items) => {
                let mut vals = Vec::with_capacity(items.len());
                for it in &items {
                    vals.push(expr_to_datum(it, self.prec, span)?);
                }
                Ok(Control::Apply(Val::Vec(vals)))
            }
            ExprKind::EvalVec(elems) => {
                if elems.is_empty() {
                    return Ok(Control::Apply(Val::Vec(Vec::new())));
                }
                let first = elems[0].clone();
                stack.push(Cont::EvalVec { elems, done: Vec::new(), idx: 1, env, span });
                Ok(Control::Eval(first, env))
            }
            ExprKind::DottedList(_, _) => {
                Err(Diagnostic::syntax(span, "Dotted pair cannot be evaluated directly (quote it with ')"))
            }
            ExprKind::List(items) => {
                if items.is_empty() {
                    return Ok(Control::Apply(Val::Nil));
                }
                if let ExprKind::Sym(head) = &items[0].kind
                    && let Some(ctrl) = self.try_special_form(head, &items[1..], env, span, stack)?
                {
                    return Ok(ctrl);
                }
                let head = items[0].clone();
                let arg_exprs = items[1..].to_vec();
                stack.push(Cont::CallHead { arg_exprs, env, span });
                Ok(Control::Eval(head, env))
            }
        }
    }

    fn try_special_form(
        &mut self,
        head: &str,
        rest: &[Expr],
        env: usize,
        span: Span,
        stack: &mut Vec<Cont>,
    ) -> EvalResult<Option<Control>> {
        match head {
            "quote" => {
                if rest.len() != 1 { return Err(Diagnostic::arity(span, "quote", "1", rest.len())); }
                Ok(Some(Control::Apply(expr_to_datum(&rest[0], self.prec, span)?)))
            }
            "if" => {
                if rest.len() < 2 || rest.len() > 3 {
                    return Err(Diagnostic::arity(span, "if", "2 or 3", rest.len()));
                }
                stack.push(Cont::If {
                    then_e: rest[1].clone(),
                    else_e: rest.get(2).cloned(),
                    env,
                });
                Ok(Some(Control::Eval(rest[0].clone(), env)))
            }
            "cond" => {
                if rest.is_empty() { return Ok(Some(Control::Apply(Val::Nil))); }
                let clauses = rest.to_vec();
                Ok(Some(Self::start_cond_clause(clauses, 0, env, span, stack)?))
            }
            "when" | "unless" => {
                if rest.len() < 2 { return Err(Diagnostic::arity(span, head, "at least 2", rest.len())); }
                stack.push(Cont::WhenUnless {
                    is_when: head == "when",
                    body: rest[1..].to_vec(),
                    env,
                });
                Ok(Some(Control::Eval(rest[0].clone(), env)))
            }
            "and" | "or" => {
                let is_and = head == "and";
                if rest.is_empty() {
                    return Ok(Some(Control::Apply(Val::Bool(is_and))));
                }
                if rest.len() == 1 {
                    return Ok(Some(Control::Eval(rest[0].clone(), env)));
                }
                stack.push(Cont::AndOr { is_and, rest: rest.to_vec(), idx: 1, env });
                Ok(Some(Control::Eval(rest[0].clone(), env)))
            }
            "begin" | "progn" => {
                if rest.is_empty() { return Ok(Some(Control::Apply(Val::Nil))); }
                if rest.len() == 1 { return Ok(Some(Control::Eval(rest[0].clone(), env))); }
                stack.push(Cont::Begin { body: rest.to_vec(), idx: 1, env });
                Ok(Some(Control::Eval(rest[0].clone(), env)))
            }
            "lambda" | "fn" | "λ" => {
                if rest.len() < 2 { return Err(Diagnostic::arity(span, head, "at least 2", rest.len())); }
                let (params, rest_param) = parse_param_list(&rest[0])?;
                let (doc, body) = extract_doc_and_body(&rest[1..]);
                let cl = Closure { name: None, params, rest_param, body, env_id: env, doc };
                Ok(Some(Control::Apply(Val::Closure(Arc::new(cl)))))
            }
            "define" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'define' is disabled in read-only preview"));
                }
                if rest.len() < 2 { return Err(Diagnostic::arity(span, "define", "at least 2", rest.len())); }
                match &rest[0].kind {
                    ExprKind::Sym(name) => {
                        if rest.len() != 2 { return Err(Diagnostic::arity(span, "define", "2", rest.len())); }
                        stack.push(Cont::Define { name: name.clone(), env });
                        Ok(Some(Control::Eval(rest[1].clone(), env)))
                    }
                    ExprKind::List(sig) if !sig.is_empty() => {
                        let ExprKind::Sym(fname) = &sig[0].kind else {
                            return Err(Diagnostic::syntax(sig[0].span, "Function name must be a symbol"));
                        };
                        let (params, rest_param) = parse_param_slice(&sig[1..], None, rest[0].span)?;
                        let (doc, body) = extract_doc_and_body(&rest[1..]);
                        let cl = Val::Closure(Arc::new(Closure {
                            name: Some(fname.clone()),
                            params,
                            rest_param,
                            body,
                            env_id: env,
                            doc,
                        }));
                        self.bind_env_val(env, fname.clone(), cl.clone());
                        Ok(Some(Control::Apply(cl)))
                    }
                    ExprKind::DottedList(sig, tail) if !sig.is_empty() => {
                        let ExprKind::Sym(fname) = &sig[0].kind else {
                            return Err(Diagnostic::syntax(sig[0].span, "Function name must be a symbol"));
                        };
                        let ExprKind::Sym(rname) = &tail.kind else {
                            return Err(Diagnostic::syntax(tail.span, "Rest parameter must be a symbol"));
                        };
                        let (params, rest_param) = parse_param_slice(&sig[1..], Some(rname.clone()), rest[0].span)?;
                        let (doc, body) = extract_doc_and_body(&rest[1..]);
                        let cl = Val::Closure(Arc::new(Closure {
                            name: Some(fname.clone()),
                            params,
                            rest_param,
                            body,
                            env_id: env,
                            doc,
                        }));
                        self.bind_env_val(env, fname.clone(), cl.clone());
                        Ok(Some(Control::Apply(cl)))
                    }
                    _ => Err(Diagnostic::syntax(rest[0].span, "Invalid target in 'define'")),
                }
            }
            "defun" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'defun' is disabled in read-only preview"));
                }
                if rest.len() < 3 { return Err(Diagnostic::arity(span, "defun", "at least 3", rest.len())); }
                let ExprKind::Sym(fname) = &rest[0].kind else {
                    return Err(Diagnostic::syntax(rest[0].span, "'defun' name must be a symbol"));
                };
                let (params, rest_param) = parse_param_list(&rest[1])?;
                let (doc, body) = extract_doc_and_body(&rest[2..]);
                let cl = Val::Closure(Arc::new(Closure {
                    name: Some(fname.clone()),
                    params,
                    rest_param,
                    body,
                    env_id: env,
                    doc,
                }));
                self.bind_env_val(env, fname.clone(), cl.clone());
                Ok(Some(Control::Apply(cl)))
            }
            "setq" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'setq' is disabled in read-only preview"));
                }
                if rest.is_empty() || !rest.len().is_multiple_of(2) {
                    return Err(Diagnostic::arity(span, "setq", "even number of name/value arguments", rest.len()));
                }
                let mut pairs = Vec::with_capacity(rest.len() / 2);
                for chunk in rest.chunks(2) {
                    let ExprKind::Sym(name) = &chunk[0].kind else {
                        return Err(Diagnostic::syntax(chunk[0].span, "'setq' target must be a symbol"));
                    };
                    pairs.push((name.clone(), chunk[1].clone()));
                }
                let first_expr = pairs[0].1.clone();
                stack.push(Cont::Setq { pairs, idx: 0, env, span });
                Ok(Some(Control::Eval(first_expr, env)))
            }
            "set!" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'set!' is disabled in read-only preview"));
                }
                if rest.len() != 2 { return Err(Diagnostic::arity(span, "set!", "2", rest.len())); }
                let ExprKind::Sym(name) = &rest[0].kind else {
                    return Err(Diagnostic::syntax(rest[0].span, "'set!' target must be a symbol"));
                };
                stack.push(Cont::SetBang { name: name.clone(), env, span });
                Ok(Some(Control::Eval(rest[1].clone(), env)))
            }
            "let" | "let*" => {
                let sequential = head == "let*";
                let (loop_name, bind_expr, body_slice) = if !sequential && rest.len() >= 3 && matches!(rest[0].kind, ExprKind::Sym(_)) {
                    let ExprKind::Sym(lname) = &rest[0].kind else { unreachable!() };
                    (Some(lname.clone()), &rest[1], &rest[2..])
                } else {
                    if rest.len() < 2 { return Err(Diagnostic::arity(span, head, "at least 2", rest.len())); }
                    (None, &rest[0], &rest[1..])
                };
                let bindings = parse_let_bindings(bind_expr)?;
                let body = body_slice.to_vec();
                let work_env = self.alloc_env(env);
                if bindings.is_empty() {
                    if let Some(lname) = loop_name {
                        let cl = Val::Closure(Arc::new(Closure {
                            name: Some(lname.clone()),
                            params: Vec::new(),
                            rest_param: None,
                            body: body.clone(),
                            env_id: work_env,
                            doc: None,
                        }));
                        self.envs[work_env].frame_mut().bindings.insert(lname, cl);
                    }
                    return Ok(Some(Self::eval_body_seq(body, work_env, stack)));
                }
                let first_val_expr = bindings[0].1.clone();
                let eval_env = if sequential { work_env } else { env };
                stack.push(Cont::LetBind(Box::new(LetBindState {
                    bindings,
                    vals: Vec::new(),
                    idx: 0,
                    sequential,
                    loop_name,
                    body,
                    parent_env: env,
                    work_env,
                    span,
                })));
                Ok(Some(Control::Eval(first_val_expr, eval_env)))
            }
            // Dedicated Unit, Inline Suffix, Duration, Calendar, Table, Subtotal & Equation Solver Special Forms
            "today" => {
                if !rest.is_empty() {
                    return Err(Diagnostic::arity(span, "today", "0", rest.len()));
                }
                Ok(Some(Control::Apply(Val::Date(
                    crate::engine::value::current_utc_date_days(),
                ))))
            }
            "subtotal" => {
                if !rest.is_empty() {
                    return Err(Diagnostic::arity(span, "subtotal", "0", rest.len()));
                }
                Ok(Some(Control::Apply(self.eval_block_subtotal(span)?)))
            }
            "table" => {
                let tbl = self.eval_parametric_table(rest, env, span)?;
                Ok(Some(Control::Apply(tbl)))
            }
            "__num-suffix" => {
                if rest.len() != 2 {
                    return Err(Diagnostic::arity(span, "__num-suffix", "2", rest.len()));
                }
                let ExprKind::Sym(suffix) = &rest[1].kind else {
                    return Err(Diagnostic::syntax(rest[1].span, "Expected suffix identifier"));
                };
                stack.push(Cont::NumSuffix { suffix: suffix.clone(), env, span });
                Ok(Some(Control::Eval(rest[0].clone(), env)))
            }
            "__num-unit-or-math" => {
                if rest.len() != 3 {
                    return Err(Diagnostic::arity(span, "__num-unit-or-math", "3", rest.len()));
                }
                let ExprKind::Str(unit_str) = &rest[1].kind else {
                    return Err(Diagnostic::syntax(rest[1].span, "Expected unit string"));
                };
                if unit_expr_has_bound_ident(self, env, unit_str) {
                    return Ok(Some(Control::Eval(rest[2].clone(), env)));
                }
                let pu = parse_unit_expr_with_custom_and_fx(unit_str, &self.custom_units, &self.fx_rates, self.prec, span)?;
                stack.push(Cont::UnitAttach { unit_expr: rest[1].clone(), span });
                let _ = pu;
                Ok(Some(Control::Eval(rest[0].clone(), env)))
            }
            "__duration" => {
                let qty = self.eval_compound_duration(rest, span)?;
                Ok(Some(Control::Apply(qty)))
            }
            "solve" if Self::is_system_solve_call(rest) => {
                let res = self.eval_system_solve(rest, env, span)?;
                Ok(Some(Control::Apply(res)))
            }
            "solve" if self.is_equation_solve_call(rest, env) => {
                let res = self.eval_equation_solve(rest, env, span)?;
                Ok(Some(Control::Apply(res)))
            }
            "u" | "qty" => {
                if rest.len() != 2 { return Err(Diagnostic::arity(span, head, "2", rest.len())); }
                stack.push(Cont::UnitAttach { unit_expr: rest[1].clone(), span });
                Ok(Some(Control::Eval(rest[0].clone(), env)))
            }
            "to" => {
                if rest.len() != 2 { return Err(Diagnostic::arity(span, "to", "2", rest.len())); }
                stack.push(Cont::UnitConvert { to_expr: rest[1].clone(), span });
                Ok(Some(Control::Eval(rest[0].clone(), env)))
            }
            "convert" | "conv" | "cv" => {
                match rest.len() {
                    // `(conv qty to-unit)` e.g. `conv ans m/s`
                    2 => {
                        stack.push(Cont::UnitConvert { to_expr: rest[1].clone(), span });
                        Ok(Some(Control::Eval(rest[0].clone(), env)))
                    }
                    // `(conv val from to)` e.g. `conv 100 fpm m/s`
                    3 => {
                        stack.push(Cont::UnitConvert3 {
                            from_expr: rest[1].clone(),
                            to_expr: rest[2].clone(),
                            span,
                        });
                        Ok(Some(Control::Eval(rest[0].clone(), env)))
                    }
                    // `(conv val from to|in|-> target)` e.g. `conv 100 fpm to m/s`
                    4 => {
                        let is_conn = matches!(
                            &rest[2].kind,
                            ExprKind::Sym(s) if matches!(s.as_str(), "to" | "in" | "->" | "=>")
                        );
                        if !is_conn {
                            return Err(Diagnostic::arity(span, head, "2 or 3 (or 4 with 'to'/'in'/'->')", rest.len()));
                        }
                        stack.push(Cont::UnitConvert3 {
                            from_expr: rest[1].clone(),
                            to_expr: rest[3].clone(),
                            span,
                        });
                        Ok(Some(Control::Eval(rest[0].clone(), env)))
                    }
                    _ => Err(Diagnostic::arity(span, head, "2 or 3 (or 4 with 'to'/'in'/'->')", rest.len())),
                }
            }
            "mag" => {
                if rest.is_empty() || rest.len() > 2 {
                    return Err(Diagnostic::arity(span, "mag", "1 or 2", rest.len()));
                }
                stack.push(Cont::UnitMag { unit_expr: rest.get(1).cloned(), span });
                Ok(Some(Control::Eval(rest[0].clone(), env)))
            }
            "defunit" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'defunit' is disabled in read-only preview"));
                }
                if rest.len() != 2 && rest.len() != 3 {
                    return Err(Diagnostic::arity(span, "defunit", "2 or 3", rest.len()));
                }
                let name = extract_sym_or_quoted(&rest[0])?;
                if name.is_empty() {
                    return Err(Diagnostic::syntax(rest[0].span, "'defunit' name cannot be empty"));
                }
                stack.push(Cont::DefUnit {
                    name,
                    unit_expr: rest.get(2).cloned(),
                    span,
                });
                Ok(Some(Control::Eval(rest[1].clone(), env)))
            }
            // Session & Introspection Special Forms
            "undef" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'undef' is disabled in read-only preview"));
                }
                if rest.len() != 1 { return Err(Diagnostic::arity(span, "undef", "1", rest.len())); }
                let ExprKind::Sym(name) = &rest[0].kind else {
                    return Err(Diagnostic::syntax(rest[0].span, "'undef' expects a symbol"));
                };
                let removed = self.envs[self.session_env].frame_mut().bindings.remove(name).is_some();
                Ok(Some(Control::Apply(Val::Bool(removed))))
            }
            "reset!" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'reset!' is disabled in read-only preview"));
                }
                self.reset_session();
                Ok(Some(Control::Apply(Val::Bool(true))))
            }
            "doc" => {
                if rest.len() != 1 { return Err(Diagnostic::arity(span, "doc", "1", rest.len())); }
                let sym = extract_sym_or_quoted(&rest[0])?;
                let txt = self.describe_symbol(&sym).unwrap_or_else(|| {
                    format!("No documentation found for '{sym}'")
                });
                Ok(Some(Control::Apply(Val::Str(txt))))
            }
            "apropos" => {
                if rest.len() != 1 { return Err(Diagnostic::arity(span, "apropos", "1", rest.len())); }
                let q = match &rest[0].kind {
                    ExprKind::Str(s) | ExprKind::Sym(s) => s.to_ascii_lowercase(),
                    ExprKind::Quote(inner) => match &inner.kind {
                        ExprKind::Sym(s) | ExprKind::Str(s) => s.to_ascii_lowercase(),
                        _ => return Err(Diagnostic::type_err(span, "'apropos' expects a string or symbol")),
                    },
                    _ => return Err(Diagnostic::type_err(span, "'apropos' expects a string or symbol")),
                };
                let mut matches = Vec::new();
                for d in BUILTIN_DOCS {
                    if d.name.to_ascii_lowercase().contains(&q) || d.summary.to_ascii_lowercase().contains(&q) {
                        matches.push((d.name.to_string(), d.summary.to_string()));
                    }
                }
                for (name, summary, _) in self.prelude_docs() {
                    if name.to_ascii_lowercase().contains(&q) || summary.to_ascii_lowercase().contains(&q) {
                        matches.push((name, summary));
                    }
                }
                for c in CODATA_TABLE {
                    if c.sym.to_ascii_lowercase().contains(&q) || c.name.to_ascii_lowercase().contains(&q) {
                        matches.push((c.sym.to_string(), c.name.to_string()));
                    }
                }
                matches.sort_by(|a, b| a.0.cmp(&b.0));
                matches.dedup_by(|a, b| a.0 == b.0);
                let out: Vec<Val> = matches
                    .into_iter()
                    .map(|(n, s)| Val::List(vec![Val::Sym(n), Val::Str(s)]))
                    .collect();
                Ok(Some(Control::Apply(Val::List(out))))
            }
            "env" => {
                let scope = match rest.first() {
                    None => "user".to_string(),
                    Some(e) => extract_sym_or_quoted(e)?,
                };
                let list: Vec<Val> = match scope.as_str() {
                    "user" => self
                        .user_bindings()
                        .into_iter()
                        .map(|(k, v)| Val::List(vec![Val::Sym(k), v]))
                        .collect(),
                    "prelude" => self
                        .prelude_docs()
                        .into_iter()
                        .map(|(k, _, _)| Val::Sym(k))
                        .collect(),
                    "builtins" => BUILTIN_DOCS.iter().map(|d| Val::Sym(d.name.to_string())).collect(),
                    "phys" => CODATA_TABLE.iter().map(|c| Val::Sym(c.sym.to_string())).collect(),
                    "all" => self.all_symbol_names().into_iter().map(Val::Sym).collect(),
                    _ => return Err(Diagnostic::domain(span, "Unknown scope for 'env' (use 'user, 'prelude, 'builtins, 'phys, or 'all)")),
                };
                Ok(Some(Control::Apply(Val::List(list))))
            }
            _ => Ok(None),
        }
    }

    fn eval_body_seq(body: Vec<Expr>, env: usize, stack: &mut Vec<Cont>) -> Control {
        if body.is_empty() {
            return Control::Apply(Val::Nil);
        }
        if body.len() == 1 {
            return Control::Eval(body[0].clone(), env);
        }
        let first = body[0].clone();
        stack.push(Cont::Begin { body, idx: 1, env });
        Control::Eval(first, env)
    }

    fn start_cond_clause(
        clauses: Vec<Expr>,
        idx: usize,
        env: usize,
        span: Span,
        stack: &mut Vec<Cont>,
    ) -> EvalResult<Control> {
        if idx >= clauses.len() {
            return Ok(Control::Apply(Val::Nil));
        }
        let ExprKind::List(items) = &clauses[idx].kind else {
            return Err(Diagnostic::syntax(clauses[idx].span, "'cond' clause must be a list (test body...)"));
        };
        if items.is_empty() {
            return Err(Diagnostic::syntax(clauses[idx].span, "Empty 'cond' clause"));
        }
        if matches!(&items[0].kind, ExprKind::Sym(s) if s == "else") {
            return Ok(Self::eval_body_seq(items[1..].to_vec(), env, stack));
        }
        let test = items[0].clone();
        stack.push(Cont::Cond { clauses, idx, env, span });
        Ok(Control::Eval(test, env))
    }

    fn start_quasiquote(&self, expr: Expr, env: usize, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        let span = expr.span;
        match expr.kind {
            ExprKind::Unquote(inner) => Ok(Control::Eval(*inner, env)),
            ExprKind::UnquoteSplice(_) => Err(Diagnostic::syntax(span, "Unquote-splicing ',@' must appear inside a list or vector")),
            ExprKind::List(items) if !items.is_empty() => {
                let first = items[0].clone();
                self.advance_quasiquote(items, Vec::new(), 0, false, env, span, stack, Some(first))
            }
            ExprKind::EvalVec(items) if !items.is_empty() => {
                let first = items[0].clone();
                self.advance_quasiquote(items, Vec::new(), 0, true, env, span, stack, Some(first))
            }
            _ => Ok(Control::Apply(expr_to_datum(&expr, self.prec, span)?)),
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn advance_quasiquote(
        &self,
        items: Vec<Expr>,
        mut done: Vec<Val>,
        mut idx: usize,
        is_vec: bool,
        env: usize,
        span: Span,
        stack: &mut Vec<Cont>,
        _first: Option<Expr>,
    ) -> EvalResult<Control> {
        while idx < items.len() {
            match &items[idx].kind {
                ExprKind::Unquote(inner) => {
                    let e = (**inner).clone();
                    stack.push(Cont::QuasiquoteBuild { items, done, idx: idx + 1, is_vec, env, span });
                    return Ok(Control::Eval(e, env));
                }
                ExprKind::UnquoteSplice(inner) => {
                    let e = (**inner).clone();
                    stack.push(Cont::QuasiquoteSplice { items, done, idx: idx + 1, is_vec, env, span });
                    return Ok(Control::Eval(e, env));
                }
                ExprKind::List(sub) if contains_unquote(sub) => {
                    let sub_expr = items[idx].clone();
                    stack.push(Cont::QuasiquoteBuild { items, done, idx: idx + 1, is_vec, env, span });
                    return self.start_quasiquote(sub_expr, env, stack);
                }
                ExprKind::EvalVec(sub) if contains_unquote(sub) => {
                    let sub_expr = items[idx].clone();
                    stack.push(Cont::QuasiquoteBuild { items, done, idx: idx + 1, is_vec, env, span });
                    return self.start_quasiquote(sub_expr, env, stack);
                }
                _ => {
                    done.push(expr_to_datum(&items[idx], self.prec, span)?);
                    idx += 1;
                }
            }
        }
        Ok(Control::Apply(if is_vec { Val::Vec(done) } else { Val::List(done) }))
    }

    fn step_cont(&mut self, cont: Cont, val: Val, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        match cont {
            Cont::If { then_e, else_e, env } => {
                if val.is_truthy() {
                    Ok(Control::Eval(then_e, env))
                } else if let Some(el) = else_e {
                    Ok(Control::Eval(el, env))
                } else {
                    Ok(Control::Apply(Val::Nil))
                }
            }
            Cont::Cond { clauses, idx, env, span } => {
                if val.is_truthy() {
                    let ExprKind::List(items) = &clauses[idx].kind else { unreachable!() };
                    if items.len() == 1 {
                        Ok(Control::Apply(val))
                    } else {
                        Ok(Self::eval_body_seq(items[1..].to_vec(), env, stack))
                    }
                } else {
                    Self::start_cond_clause(clauses, idx + 1, env, span, stack)
                }
            }
            Cont::WhenUnless { is_when, body, env } => {
                let run = if is_when { val.is_truthy() } else { !val.is_truthy() };
                if run {
                    Ok(Self::eval_body_seq(body, env, stack))
                } else {
                    Ok(Control::Apply(Val::Nil))
                }
            }
            Cont::AndOr { is_and, rest, idx, env } => {
                let short = if is_and { !val.is_truthy() } else { val.is_truthy() };
                if short || idx >= rest.len() {
                    return Ok(Control::Apply(val));
                }
                if idx + 1 == rest.len() {
                    return Ok(Control::Eval(rest[idx].clone(), env));
                }
                let next = rest[idx].clone();
                stack.push(Cont::AndOr { is_and, rest, idx: idx + 1, env });
                Ok(Control::Eval(next, env))
            }
            Cont::Begin { body, idx, env } => {
                if idx + 1 == body.len() {
                    // Tail position: no new stack frame!
                    return Ok(Control::Eval(body[idx].clone(), env));
                }
                let next = body[idx].clone();
                stack.push(Cont::Begin { body, idx: idx + 1, env });
                Ok(Control::Eval(next, env))
            }
            Cont::Define { name, env } => {
                self.bind_env_val(env, name, val.clone());
                Ok(Control::Apply(val))
            }
            Cont::Setq { pairs, idx, env, span } => {
                let name = &pairs[idx].0;
                if !self.set_existing_env(env, name, val.clone()) {
                    let target = if env == self.root_env || env == self.prelude_env {
                        self.session_env
                    } else {
                        env
                    };
                    self.bind_env_val(target, name.clone(), val.clone());
                }
                let next_idx = idx + 1;
                if next_idx >= pairs.len() {
                    return Ok(Control::Apply(val));
                }
                let next_expr = pairs[next_idx].1.clone();
                stack.push(Cont::Setq { pairs, idx: next_idx, env, span });
                Ok(Control::Eval(next_expr, env))
            }
            Cont::SetBang { name, env, span } => {
                if self.set_existing_env(env, &name, val.clone()) {
                    Ok(Control::Apply(val))
                } else {
                    Err(Diagnostic::unbound(span, format!("Cannot mutate unbound variable '{name}' with 'set!'")))
                }
            }
            Cont::LetBind(lb) => {
                let LetBindState {
                    bindings,
                    mut vals,
                    idx,
                    sequential,
                    loop_name,
                    body,
                    parent_env,
                    work_env,
                    span,
                } = *lb;
                if sequential {
                    self.envs[work_env].frame_mut().bindings.insert(bindings[idx].0.clone(), val);
                } else {
                    vals.push(val);
                }
                let next_idx = idx + 1;
                if next_idx < bindings.len() {
                    let next_expr = bindings[next_idx].1.clone();
                    let eval_env = if sequential { work_env } else { parent_env };
                    stack.push(Cont::LetBind(Box::new(LetBindState {
                        bindings,
                        vals,
                        idx: next_idx,
                        sequential,
                        loop_name,
                        body,
                        parent_env,
                        work_env,
                        span,
                    })));
                    return Ok(Control::Eval(next_expr, eval_env));
                }
                if !sequential {
                    for ((k, _), v) in bindings.iter().zip(vals) {
                        self.envs[work_env].frame_mut().bindings.insert(k.clone(), v);
                    }
                }
                if let Some(lname) = loop_name {
                    let params: Vec<String> = bindings.iter().map(|(k, _)| k.clone()).collect();
                    let cl = Val::Closure(Arc::new(Closure {
                        name: Some(lname.clone()),
                        params,
                        rest_param: None,
                        body: body.clone(),
                        env_id: work_env,
                        doc: None,
                    }));
                    self.envs[work_env].frame_mut().bindings.insert(lname, cl);
                }
                Ok(Self::eval_body_seq(body, work_env, stack))
            }
            Cont::EvalVec { elems, mut done, idx, env, span } => {
                done.push(val);
                if idx >= elems.len() {
                    let v = call_builtin("vec", &done, self.num_ctx(), self.format_opts(), &mut self.rng, span)?;
                    return Ok(Control::Apply(v));
                }
                let next = elems[idx].clone();
                stack.push(Cont::EvalVec { elems, done, idx: idx + 1, env, span });
                Ok(Control::Eval(next, env))
            }
            Cont::CallHead { arg_exprs, env, span } => {
                if arg_exprs.is_empty() {
                    return Ok(Control::CallFn { func: val, args: Vec::new(), span });
                }
                let first = arg_exprs[0].clone();
                stack.push(Cont::CallArgs {
                    func: val,
                    arg_exprs,
                    done: Vec::new(),
                    idx: 1,
                    env,
                    span,
                });
                Ok(Control::Eval(first, env))
            }
            Cont::CallArgs { func, arg_exprs, mut done, idx, env, span } => {
                done.push(val);
                if idx >= arg_exprs.len() {
                    return Ok(Control::CallFn { func, args: done, span });
                }
                let next = arg_exprs[idx].clone();
                stack.push(Cont::CallArgs { func, arg_exprs, done, idx: idx + 1, env, span });
                Ok(Control::Eval(next, env))
            }
            Cont::UnitAttach { unit_expr, span } => {
                let pu = self.parse_unit_from_ast(&unit_expr, span)?;
                if !val.is_number() {
                    return Err(Diagnostic::type_err(span, "'u' expects a numeric magnitude"));
                }
                Ok(Control::Apply(make_quantity_from_unit(val, &pu, self.prec)))
            }
            Cont::UnitConvert { to_expr, span } => {
                let pu = self.parse_unit_from_ast(&to_expr, span)?;
                let converted = convert_quantity_to(&val, &pu, self.num_ctx(), span)?;
                Ok(Control::Apply(converted))
            }
            Cont::UnitConvert3 { from_expr, to_expr, span } => {
                let from_u = self.parse_unit_from_ast(&from_expr, span)?;
                let to_u = self.parse_unit_from_ast(&to_expr, span)?;
                let q = make_quantity_from_unit(val, &from_u, self.prec);
                let converted = convert_quantity_to(&q, &to_u, self.num_ctx(), span)?;
                Ok(Control::Apply(converted))
            }
            Cont::UnitMag { unit_expr, span } => {
                let v = if let Some(ue) = unit_expr {
                    let pu = self.parse_unit_from_ast(&ue, span)?;
                    convert_quantity_to(&val, &pu, self.num_ctx(), span)?
                } else {
                    val
                };
                match v {
                    Val::Qty(q) => Ok(Control::Apply(quantity_display_magnitude(&q, self.prec))),
                    other if other.is_number() => Ok(Control::Apply(other)),
                    other => Err(Diagnostic::type_err(span, format!("'mag' expects a quantity or number, got '{}'", other.type_name()))),
                }
            }
            Cont::DefUnit { name, unit_expr, span } => {
                let pu = if let Some(ue) = unit_expr {
                    let base = self.parse_unit_from_ast(&ue, span)?;
                    if base.offset.is_some() || base.tag == UnitTag::PowerDbm {
                        return Err(Diagnostic::dimension(
                            span,
                            "'defunit' cannot scale an offset temperature or logarithmic dBm unit",
                        ));
                    }
                    let factor = if let Some(r) = val.to_rational() {
                        if r == 0 {
                            return Err(Diagnostic::domain(span, "'defunit' scale factor cannot be 0"));
                        }
                        ScaleVal::Exact(r)
                    } else if let Some(f) = val.to_float(self.prec) {
                        if f.is_zero() || !f.is_finite() {
                            return Err(Diagnostic::domain(span, "'defunit' scale factor must be finite and non-zero"));
                        }
                        ScaleVal::Inexact(f)
                    } else {
                        return Err(Diagnostic::type_err(span, "'defunit' scale factor must be real"));
                    };
                    ParsedUnit {
                        dim: base.dim,
                        scale: base.scale.mul(&factor, self.prec),
                        tag: base.tag,
                        offset: None,
                        ascii_label: name.clone(),
                        pretty_label: name.clone(),
                    }
                } else {
                    let Val::Qty(q) = val else {
                        return Err(Diagnostic::type_err(
                            span,
                            "'defunit' expects (defunit name qty) or (defunit name factor unit)",
                        ));
                    };
                    if q.disp_offset.is_some() || q.tag == UnitTag::PowerDbm {
                        return Err(Diagnostic::dimension(
                            span,
                            "'defunit' cannot alias an offset temperature or logarithmic dBm unit",
                        ));
                    }
                    let scale = if let Some(r) = q.mag.to_rational() {
                        if r == 0 {
                            return Err(Diagnostic::domain(span, "'defunit' magnitude cannot be 0"));
                        }
                        ScaleVal::Exact(r)
                    } else if let Some(f) = q.mag.to_float(self.prec) {
                        if f.is_zero() || !f.is_finite() {
                            return Err(Diagnostic::domain(span, "'defunit' magnitude must be finite and non-zero"));
                        }
                        ScaleVal::Inexact(f)
                    } else {
                        return Err(Diagnostic::type_err(span, "'defunit' quantity must have real magnitude"));
                    };
                    ParsedUnit {
                        dim: q.dim,
                        scale,
                        tag: q.tag,
                        offset: None,
                        ascii_label: name.clone(),
                        pretty_label: name.clone(),
                    }
                };
                let one = make_quantity_from_unit(Val::Int(Integer::from(1)), &pu, self.prec);
                self.custom_units.insert(name, pu);
                Ok(Control::Apply(one))
            }
            Cont::NumSuffix { suffix, env, span } => {
                let resolved = self.resolve_num_suffix(val, &suffix, env, span)?;
                Ok(Control::Apply(resolved))
            }
            Cont::QuasiquoteBuild { items, mut done, idx, is_vec, env, span } => {
                done.push(val);
                self.advance_quasiquote(items, done, idx, is_vec, env, span, stack, None)
            }
            Cont::QuasiquoteSplice { items, mut done, idx, is_vec, env, span } => {
                match val {
                    Val::Nil => {}
                    Val::List(xs) | Val::Vec(xs) => done.extend(xs),
                    _ => return Err(Diagnostic::type_err(span, "Unquote-splicing ',@' requires a list or vector")),
                }
                self.advance_quasiquote(items, done, idx, is_vec, env, span, stack, None)
            }
            Cont::MapLoop { func, seqs, is_vec, idx, mut out, span } => {
                out.push(val);
                let len = seqs.iter().map(Vec::len).min().unwrap_or(0);
                if idx >= len {
                    return Ok(Control::Apply(if is_vec { Val::Vec(out) } else { Val::List(out) }));
                }
                let call_args: Vec<Val> = seqs.iter().map(|s| s[idx].clone()).collect();
                let f = func.clone();
                stack.push(Cont::MapLoop { func, seqs, is_vec, idx: idx + 1, out, span });
                Ok(Control::CallFn { func: f, args: call_args, span })
            }
            Cont::FilterLoop { pred, items, is_vec, idx, mut out, span } => {
                if val.is_truthy() {
                    out.push(items[idx - 1].clone());
                }
                if idx >= items.len() {
                    return Ok(Control::Apply(if is_vec { Val::Vec(out) } else { Val::List(out) }));
                }
                let next_arg = items[idx].clone();
                let p = pred.clone();
                stack.push(Cont::FilterLoop { pred, items, is_vec, idx: idx + 1, out, span });
                Ok(Control::CallFn { func: p, args: vec![next_arg], span })
            }
            Cont::FoldLoop { func, items, idx, span } => {
                if idx >= items.len() {
                    return Ok(Control::Apply(val));
                }
                let next_item = items[idx].clone();
                let f = func.clone();
                stack.push(Cont::FoldLoop { func, items, idx: idx + 1, span });
                Ok(Control::CallFn { func: f, args: vec![val, next_item], span })
            }
            Cont::AnyAllLoop { pred, is_all, items, idx, span } => {
                let truthy = val.is_truthy();
                if is_all && !truthy {
                    return Ok(Control::Apply(Val::Bool(false)));
                }
                if !is_all && truthy {
                    return Ok(Control::Apply(Val::Bool(true)));
                }
                if idx >= items.len() {
                    return Ok(Control::Apply(Val::Bool(is_all)));
                }
                let next_item = items[idx].clone();
                let p = pred.clone();
                stack.push(Cont::AnyAllLoop { pred, is_all, items, idx: idx + 1, span });
                Ok(Control::CallFn { func: p, args: vec![next_item], span })
            }
            Cont::SortStep(st) => {
                let SortStepState {
                    cmp,
                    items,
                    width,
                    left,
                    mid,
                    right,
                    mut i,
                    mut j,
                    mut merged,
                    next_buf,
                    is_vec,
                    span,
                } = *st;
                if val.is_truthy() {
                    merged.push(items[i].clone());
                    i += 1;
                } else {
                    merged.push(items[j].clone());
                    j += 1;
                }
                Self::advance_sort(cmp, items, width, left, mid, right, i, j, merged, next_buf, is_vec, span, stack)
            }
            Cont::NumCallback(state) => self.step_num_cb(*state, &val, stack),
        }
    }

    fn step_call_fn(&mut self, func: Val, args: Vec<Val>, span: Span, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        match func {
            Val::Closure(cl) => {
                if cl.rest_param.is_some() {
                    if args.len() < cl.params.len() {
                        return Err(Diagnostic::arity(
                            span,
                            cl.name.as_deref().unwrap_or("lambda"),
                            &format!("at least {}", cl.params.len()),
                            args.len(),
                        ));
                    }
                } else if args.len() != cl.params.len() {
                    return Err(Diagnostic::arity(
                        span,
                        cl.name.as_deref().unwrap_or("lambda"),
                        &cl.params.len().to_string(),
                        args.len(),
                    ));
                }
                let call_env = self.alloc_env(cl.env_id);
                for (p, a) in cl.params.iter().zip(args.iter()) {
                    self.envs[call_env].frame_mut().bindings.insert(p.clone(), a.clone());
                }
                if let Some(rp) = &cl.rest_param {
                    let rest_vals = args[cl.params.len()..].to_vec();
                    self.envs[call_env].frame_mut().bindings.insert(rp.clone(), Val::List(rest_vals));
                }
                Ok(Self::eval_body_seq(cl.body.clone(), call_env, stack))
            }
            Val::Builtin(name) => self.dispatch_builtin_or_hof(name, args, span, stack),
            other => Err(Diagnostic::type_err(
                span,
                format!("Cannot call value of type '{}' as a function", other.type_name()),
            )),
        }
    }

    fn dispatch_builtin_or_hof(
        &mut self,
        name: &str,
        args: Vec<Val>,
        span: Span,
        stack: &mut Vec<Cont>,
    ) -> EvalResult<Control> {
        match name {
            "eval" => {
                if args.len() != 1 { return Err(Diagnostic::arity(span, "eval", "1", args.len())); }
                let expr = datum_to_expr(&args[0], span, 0)?;
                Ok(Control::Eval(expr, self.session_env))
            }
            "hist" => {
                if args.len() != 1 { return Err(Diagnostic::arity(span, "hist", "1", args.len())); }
                let n = args[0].as_usize().filter(|&x| x >= 1).ok_or_else(|| {
                    Diagnostic::domain(span, "'hist' expects a positive integer index (1 = ans)")
                })?;
                if n > self.history.len() {
                    return Err(Diagnostic::domain(span, format!("History only has {} entry(ies)", self.history.len())));
                }
                Ok(Control::Apply(self.history[self.history.len() - n].clone()))
            }
            "precision" => {
                if args.is_empty() { return Ok(Control::Apply(Val::Int(Integer::from(self.prec)))); }
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "Setting 'precision' is disabled in read-only preview"));
                }
                if args.len() != 1 { return Err(Diagnostic::arity(span, "precision", "0 or 1", args.len())); }
                let bits = args[0].as_usize().ok_or_else(|| Diagnostic::domain(span, "Precision must be integer bits"))? as u32;
                if !(MIN_MPFR_PREC..=MAX_MPFR_PREC).contains(&bits) {
                    return Err(Diagnostic::domain(span, format!("Precision must be in {MIN_MPFR_PREC}..={MAX_MPFR_PREC} bits")));
                }
                self.prec = bits;
                Ok(Control::Apply(Val::Int(Integer::from(bits))))
            }
            "digits" => {
                if args.is_empty() { return Ok(Control::Apply(Val::Int(Integer::from(self.display_digits)))); }
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "Setting 'digits' is disabled in read-only preview"));
                }
                if args.len() != 1 { return Err(Diagnostic::arity(span, "digits", "0 or 1", args.len())); }
                let d = args[0].as_usize().ok_or_else(|| Diagnostic::domain(span, "Display digits must be positive integer"))?;
                if !(MIN_DISPLAY_DIGITS..=MAX_DISPLAY_DIGITS).contains(&d) {
                    return Err(Diagnostic::domain(span, format!("Display digits must be in {MIN_DISPLAY_DIGITS}..={MAX_DISPLAY_DIGITS}")));
                }
                self.display_digits = d;
                let needed_bits = ((d as f64) * std::f64::consts::LOG2_10).ceil() as u32 + 64;
                if needed_bits > self.prec {
                    self.prec = needed_bits.min(MAX_MPFR_PREC);
                }
                Ok(Control::Apply(Val::Int(Integer::from(d))))
            }
            "angle-mode" => {
                if args.is_empty() {
                    let s = if self.angle_mode == AngleMode::Rad { "rad" } else { "deg" };
                    return Ok(Control::Apply(Val::Sym(s.to_string())));
                }
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "Setting 'angle-mode' is disabled in read-only preview"));
                }
                if args.len() != 1 { return Err(Diagnostic::arity(span, "angle-mode", "0 or 1", args.len())); }
                match &args[0] {
                    Val::Sym(s) | Val::Str(s) if s == "rad" => { self.angle_mode = AngleMode::Rad; Ok(Control::Apply(Val::Sym("rad".to_string()))) }
                    Val::Sym(s) | Val::Str(s) if s == "deg" => { self.angle_mode = AngleMode::Deg; Ok(Control::Apply(Val::Sym("deg".to_string()))) }
                    _ => Err(Diagnostic::domain(span, "'angle-mode' expects 'rad or 'deg")),
                }
            }
            "exact-mode" => {
                if args.is_empty() {
                    return Ok(Control::Apply(Val::Sym(if self.exact_mode { "exact" } else { "float" }.to_string())));
                }
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "Setting 'exact-mode' is disabled in read-only preview"));
                }
                if args.len() != 1 { return Err(Diagnostic::arity(span, "exact-mode", "0 or 1", args.len())); }
                match &args[0] {
                    Val::Bool(b) => { self.exact_mode = *b; }
                    Val::Sym(s) | Val::Str(s) if s == "exact" => { self.exact_mode = true; }
                    Val::Sym(s) | Val::Str(s) if s == "float" => { self.exact_mode = false; }
                    _ => return Err(Diagnostic::domain(span, "'exact-mode' expects 'exact, 'float, #t, or #f")),
                }
                Ok(Control::Apply(Val::Sym(if self.exact_mode { "exact" } else { "float" }.to_string())))
            }
            "format-mode" => {
                if args.is_empty() {
                    let s = match self.format_mode {
                        FormatMode::Auto => "auto",
                        FormatMode::Fixed => "fixed",
                        FormatMode::Sci => "sci",
                        FormatMode::Eng => "eng",
                    };
                    return Ok(Control::Apply(Val::Sym(s.to_string())));
                }
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "Setting 'format-mode' is disabled in read-only preview"));
                }
                if args.len() != 1 { return Err(Diagnostic::arity(span, "format-mode", "0 or 1", args.len())); }
                match &args[0] {
                    Val::Sym(s) | Val::Str(s) if s == "auto" => self.format_mode = FormatMode::Auto,
                    Val::Sym(s) | Val::Str(s) if s == "fixed" || s == "fix" => self.format_mode = FormatMode::Fixed,
                    Val::Sym(s) | Val::Str(s) if s == "sci" => self.format_mode = FormatMode::Sci,
                    Val::Sym(s) | Val::Str(s) if s == "eng" => self.format_mode = FormatMode::Eng,
                    _ => return Err(Diagnostic::domain(span, "'format-mode' expects 'auto, 'fixed, 'sci, or 'eng")),
                }
                Ok(Control::Apply(args[0].clone()))
            }
            "load" | "import" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, format!("'{name}' is disabled in read-only preview")));
                }
                if args.len() != 1 { return Err(Diagnostic::arity(span, name, "1", args.len())); }
                let Val::Str(ref raw_path) = args[0] else {
                    return Err(Diagnostic::type_err(span, format!("'{name}' expects a file path string")));
                };
                if self.import_depth >= MAX_IMPORT_DEPTH {
                    return Err(Diagnostic::depth_limit(span, MAX_IMPORT_DEPTH));
                }
                let path = crate::engine::io_export::validate_file_path(raw_path, span)?;
                let content = crate::engine::io_export::read_bounded_utf8(path, span)?;
                let forms = parse_program(&content)?;
                self.import_depth += 1;
                let mut last = Val::Nil;
                let mut run_err = None;
                for form in forms {
                    match self.eval_expr_with_budget(form, self.session_env, MAX_EVAL_STEPS) {
                        Ok(v) => last = v,
                        Err(e) => {
                            run_err = Some(e);
                            break;
                        }
                    }
                }
                self.import_depth = self.import_depth.saturating_sub(1);
                if let Some(e) = run_err {
                    return Err(e);
                }
                Ok(Control::Apply(last))
            }
            "import-csv" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'import-csv' is disabled in read-only preview"));
                }
                if args.is_empty() || args.len() > 2 {
                    return Err(Diagnostic::arity(span, "import-csv", "1 or 2", args.len()));
                }
                let Val::Str(ref raw_path) = args[0] else {
                    return Err(Diagnostic::type_err(span, "'import-csv' expects a file path string"));
                };
                let delim = if args.len() == 2 {
                    let Val::Str(ref ds) = args[1] else {
                        return Err(Diagnostic::type_err(span, "'import-csv' delimiter must be a single-character string"));
                    };
                    let mut chars = ds.chars();
                    match (chars.next(), chars.next()) {
                        (Some(c), None) => c,
                        _ => return Err(Diagnostic::domain(span, "'import-csv' delimiter must be a single character")),
                    }
                } else {
                    ','
                };
                let path = crate::engine::io_export::validate_file_path(raw_path, span)?;
                let content = crate::engine::io_export::read_bounded_utf8(path, span)?;
                let val = crate::engine::io_export::parse_csv_to_val(&content, delim, self.prec, span)?;
                Ok(Control::Apply(val))
            }
            "export-csv" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'export-csv' is disabled in read-only preview"));
                }
                if args.len() != 2 { return Err(Diagnostic::arity(span, "export-csv", "2", args.len())); }
                let (raw_path, val) = match (&args[0], &args[1]) {
                    (Val::Str(p), v) | (v, Val::Str(p)) => (p.as_str(), v),
                    _ => return Err(Diagnostic::type_err(span, "'export-csv' expects (export-csv \"path.csv\" value)")),
                };
                let path = crate::engine::io_export::validate_file_path(raw_path, span)?;
                let csv = crate::engine::io_export::format_val_csv(val, self.format_opts());
                crate::engine::io_export::atomic_write_export(path, &csv, span)?;
                Ok(Control::Apply(Val::Str(path.display().to_string())))
            }
            "export-json" => {
                if self.read_only_preview {
                    return Err(Diagnostic::domain(span, "'export-json' is disabled in read-only preview"));
                }
                if args.len() != 2 { return Err(Diagnostic::arity(span, "export-json", "2", args.len())); }
                let (raw_path, val) = match (&args[0], &args[1]) {
                    (Val::Str(p), v) | (v, Val::Str(p)) => (p.as_str(), v),
                    _ => return Err(Diagnostic::type_err(span, "'export-json' expects (export-json \"path.json\" value)")),
                };
                let path = crate::engine::io_export::validate_file_path(raw_path, span)?;
                let json = crate::engine::io_export::export_value_json(val, self, span)?;
                crate::engine::io_export::atomic_write_export(path, &json, span)?;
                Ok(Control::Apply(Val::Str(path.display().to_string())))
            }
            // Iterative Higher-Order Functions
            "apply" => {
                if args.len() < 2 { return Err(Diagnostic::arity(span, "apply", "at least 2", args.len())); }
                let func = args[0].clone();
                let mut call_args = args[1..args.len() - 1].to_vec();
                match &args[args.len() - 1] {
                    Val::List(xs) | Val::Vec(xs) => call_args.extend_from_slice(xs),
                    Val::Nil => {}
                    _ => return Err(Diagnostic::type_err(span, "Last argument to 'apply' must be a list or vector")),
                }
                Ok(Control::CallFn { func, args: call_args, span })
            }
            "map" => {
                if args.len() < 2 { return Err(Diagnostic::arity(span, "map", "at least 2", args.len())); }
                let func = args[0].clone();
                let is_vec = matches!(args[1], Val::Vec(_));
                let mut seqs = Vec::with_capacity(args.len() - 1);
                for a in &args[1..] {
                    match a {
                        Val::List(xs) | Val::Vec(xs) => seqs.push(xs.clone()),
                        Val::Nil => seqs.push(Vec::new()),
                        _ => return Err(Diagnostic::type_err(span, "'map' expects list or vector sequences")),
                    }
                }
                let len = seqs.iter().map(Vec::len).min().unwrap_or(0);
                if len == 0 {
                    return Ok(Control::Apply(if is_vec { Val::Vec(Vec::new()) } else { Val::List(Vec::new()) }));
                }
                let first_args: Vec<Val> = seqs.iter().map(|s| s[0].clone()).collect();
                let f = func.clone();
                stack.push(Cont::MapLoop { func, seqs, is_vec, idx: 1, out: Vec::with_capacity(len), span });
                Ok(Control::CallFn { func: f, args: first_args, span })
            }
            "filter" => {
                if args.len() != 2 { return Err(Diagnostic::arity(span, "filter", "2", args.len())); }
                let pred = args[0].clone();
                let (items, is_vec) = match &args[1] {
                    Val::List(xs) => (xs.clone(), false),
                    Val::Vec(xs) => (xs.clone(), true),
                    Val::Nil => (Vec::new(), false),
                    _ => return Err(Diagnostic::type_err(span, "'filter' expects list or vector")),
                };
                if items.is_empty() {
                    return Ok(Control::Apply(if is_vec { Val::Vec(Vec::new()) } else { Val::List(Vec::new()) }));
                }
                let first = items[0].clone();
                let p = pred.clone();
                stack.push(Cont::FilterLoop { pred, items, is_vec, idx: 1, out: Vec::new(), span });
                Ok(Control::CallFn { func: p, args: vec![first], span })
            }
            "fold" | "foldl" => {
                if args.len() != 3 { return Err(Diagnostic::arity(span, name, "3", args.len())); }
                let func = args[0].clone();
                let init = args[1].clone();
                let items = match &args[2] {
                    Val::List(xs) | Val::Vec(xs) => xs.clone(),
                    Val::Nil => Vec::new(),
                    _ => return Err(Diagnostic::type_err(span, "'fold' expects list or vector")),
                };
                if items.is_empty() { return Ok(Control::Apply(init)); }
                let first = items[0].clone();
                let f = func.clone();
                stack.push(Cont::FoldLoop { func, items, idx: 1, span });
                Ok(Control::CallFn { func: f, args: vec![init, first], span })
            }
            "reduce" => {
                if args.len() == 3 {
                    return self.dispatch_builtin_or_hof("fold", args, span, stack);
                }
                if args.len() != 2 { return Err(Diagnostic::arity(span, "reduce", "2 or 3", args.len())); }
                let func = args[0].clone();
                let items = match &args[1] {
                    Val::List(xs) | Val::Vec(xs) => xs.clone(),
                    _ => return Err(Diagnostic::type_err(span, "'reduce' expects non-empty list or vector")),
                };
                if items.is_empty() { return Err(Diagnostic::domain(span, "'reduce' called on empty sequence")); }
                if items.len() == 1 { return Ok(Control::Apply(items[0].clone())); }
                let init = items[0].clone();
                let second = items[1].clone();
                let f = func.clone();
                stack.push(Cont::FoldLoop { func, items, idx: 2, span });
                Ok(Control::CallFn { func: f, args: vec![init, second], span })
            }
            "any?" | "all?" => {
                if args.len() != 2 { return Err(Diagnostic::arity(span, name, "2", args.len())); }
                let is_all = name == "all?";
                let pred = args[0].clone();
                let items = match &args[1] {
                    Val::List(xs) | Val::Vec(xs) => xs.clone(),
                    Val::Nil => Vec::new(),
                    _ => return Err(Diagnostic::type_err(span, format!("'{name}' expects list or vector"))),
                };
                if items.is_empty() { return Ok(Control::Apply(Val::Bool(is_all))); }
                let first = items[0].clone();
                let p = pred.clone();
                stack.push(Cont::AnyAllLoop { pred, is_all, items, idx: 1, span });
                Ok(Control::CallFn { func: p, args: vec![first], span })
            }
            "sort" => {
                if args.is_empty() || args.len() > 2 { return Err(Diagnostic::arity(span, "sort", "1 or 2", args.len())); }
                let (mut items, is_vec) = match &args[0] {
                    Val::List(xs) => (xs.clone(), false),
                    Val::Vec(xs) => (xs.clone(), true),
                    Val::Nil => return Ok(Control::Apply(Val::List(Vec::new()))),
                    _ => return Err(Diagnostic::type_err(span, "'sort' expects list or vector")),
                };
                if items.len() <= 1 {
                    return Ok(Control::Apply(if is_vec { Val::Vec(items) } else { Val::List(items) }));
                }
                if args.len() == 1 {
                    // Direct O(n log n) ascending sort for reals/symbols/strings
                    let all_syms = items.iter().all(|v| matches!(v, Val::Sym(_)));
                    let all_strs = items.iter().all(|v| matches!(v, Val::Str(_)));
                    if all_syms {
                        items.sort_by(|a, b| match (a, b) {
                            (Val::Sym(x), Val::Sym(y)) => x.cmp(y),
                            _ => Ordering::Equal,
                        });
                    } else if all_strs {
                        items.sort_by(|a, b| match (a, b) {
                            (Val::Str(x), Val::Str(y)) => x.cmp(y),
                            _ => Ordering::Equal,
                        });
                    } else {
                        for item in &items {
                            item.cmp_real(&items[0], span)?;
                        }
                        items.sort_by(|a, b| a.cmp_real(b, span).ok().flatten().unwrap_or(Ordering::Equal));
                    }
                    return Ok(Control::Apply(if is_vec { Val::Vec(items) } else { Val::List(items) }));
                }
                let cmp = args[1].clone();
                let n = items.len();
                let mid = 1.min(n);
                let right = 2.min(n);
                Self::advance_sort(cmp, items, 1, 0, mid, right, 0, mid, Vec::new(), Vec::new(), is_vec, span, stack)
            }
            // Numerical Calculus & ODE Callbacks (Zero Rust Recursion!)
            "deriv" => self.start_deriv(&args, span, stack),
            "integrate" => self.start_integrate(&args, span, stack),
            "newton" => self.start_newton(&args, span, stack),
            "root" => self.start_brent(&args, span, stack),
            "ode-rk4" => self.start_ode_rk4(&args, span, stack),
            "ode-solve" => self.start_ode_rk45(&args, span, stack),
            _ => {
                if self.read_only_preview && name == "seed!" {
                    return Err(Diagnostic::domain(span, "'seed!' is disabled in read-only preview"));
                }
                let res = call_builtin(name, &args, self.num_ctx(), self.format_opts(), &mut self.rng, span)?;
                Ok(Control::Apply(res))
            }
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn advance_sort(
        cmp: Val,
        mut items: Vec<Val>,
        mut width: usize,
        mut left: usize,
        mut mid: usize,
        mut right: usize,
        mut i: usize,
        mut j: usize,
        mut merged: Vec<Val>,
        mut next_buf: Vec<Val>,
        is_vec: bool,
        span: Span,
        stack: &mut Vec<Cont>,
    ) -> EvalResult<Control> {
        let n = items.len();
        loop {
            if i < mid && j < right {
                let a = items[i].clone();
                let b = items[j].clone();
                let c = cmp.clone();
                stack.push(Cont::SortStep(Box::new(SortStepState {
                    cmp,
                    items,
                    width,
                    left,
                    mid,
                    right,
                    i,
                    j,
                    merged,
                    next_buf,
                    is_vec,
                    span,
                })));
                return Ok(Control::CallFn { func: c, args: vec![a, b], span });
            }
            while i < mid { merged.push(items[i].clone()); i += 1; }
            while j < right { merged.push(items[j].clone()); j += 1; }
            next_buf.append(&mut merged);
            left += 2 * width;
            if left < n {
                mid = (left + width).min(n);
                right = (left + 2 * width).min(n);
                i = left;
                j = mid;
            } else {
                items = next_buf;
                next_buf = Vec::with_capacity(n);
                width *= 2;
                if width >= n {
                    return Ok(Control::Apply(if is_vec { Val::Vec(items) } else { Val::List(items) }));
                }
                left = 0;
                mid = width.min(n);
                right = (2 * width).min(n);
                i = 0;
                j = mid;
            }
        }
    }

    // -----------------------------------------------------------------------
    // Numerical Calculus & ODE State Machines (Richardson, G7-K15, Newton, Brent, RK4, RK45)
    // -----------------------------------------------------------------------

    fn start_deriv(&self, args: &[Val], span: Span, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        if args.len() < 2 || args.len() > 3 { return Err(Diagnostic::arity(span, "deriv", "2 or 3", args.len())); }
        let func = args[0].clone();
        let x = args[1].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'deriv' x must be real"))?;
        let h = if args.len() == 3 {
            args[2].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'deriv' h must be real"))?.abs()
        } else {
            Float::with_val(self.prec, 1e-4) * x.clone().abs().max(&Float::with_val(self.prec, 1))
        };
        let x0 = Float::with_val(self.prec, &x + &h);
        let f = func.clone();
        stack.push(Cont::NumCallback(Box::new(NumCbState::Deriv {
            func,
            x,
            h,
            stage: 0,
            samples: Box::new(std::array::from_fn(|_| Float::with_val(self.prec, 0))),
            span,
        })));
        Ok(Control::CallFn { func: f, args: vec![Val::Float(x0)], span })
    }

    fn start_integrate(&self, args: &[Val], span: Span, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        if args.len() < 3 || args.len() > 4 { return Err(Diagnostic::arity(span, "integrate", "3 or 4", args.len())); }
        let func = args[0].clone();
        let a = args[1].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'integrate' a must be real"))?;
        let b = args[2].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'integrate' b must be real"))?;
        if a == b { return Ok(Control::Apply(Val::Float(Float::with_val(self.prec, 0)))); }
        let tol = if args.len() == 4 {
            args[3].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'integrate' tol must be real"))?.abs()
        } else {
            // GK15 nodes/weights are f64 precision (~1e-16); cap default tol at 1e-12 so quadrature converges cleanly
            let d = self.display_digits.min(12) as i32;
            Float::with_val(self.prec, 10).pow(-d)
        };
        let mid = (Float::with_val(self.prec, &a + &b)) / 2;
        let half = (Float::with_val(self.prec, &b - &a)) / 2;
        let x0 = mid + half * Float::with_val(self.prec, GK15_NODES[0]);
        let f = func.clone();
        stack.push(Cont::NumCallback(Box::new(NumCbState::Integrate {
            func,
            tol,
            panels: Vec::new(),
            cur_a: a,
            cur_b: b,
            pt_idx: 0,
            fvals: Box::new(std::array::from_fn(|_| Float::with_val(self.prec, 0))),
            acc: Float::with_val(self.prec, 0),
            eval_count: 1,
            span,
        })));
        Ok(Control::CallFn { func: f, args: vec![Val::Float(x0)], span })
    }

    fn start_newton(&self, args: &[Val], span: Span, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        if args.len() < 2 || args.len() > 4 { return Err(Diagnostic::arity(span, "newton", "2 to 4", args.len())); }
        let func = args[0].clone();
        let x = args[1].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'newton' x0 must be real"))?;
        let (df_opt, tol) = match args.len() {
            2 => (None, Float::with_val(self.prec, 10).pow(-((self.display_digits.min(40) + 4) as i32))),
            3 => {
                if matches!(args[2], Val::Closure(_) | Val::Builtin(_)) {
                    (Some(args[2].clone()), Float::with_val(self.prec, 10).pow(-((self.display_digits.min(40) + 4) as i32)))
                } else {
                    let t = args[2].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "Invalid 3rd arg to 'newton'"))?.abs();
                    (None, t)
                }
            }
            _ => (
                Some(args[2].clone()),
                args[3].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'newton' tol must be real"))?.abs(),
            ),
        };
        let f = func.clone();
        let x_arg = x.clone();
        stack.push(Cont::NumCallback(Box::new(NumCbState::Newton {
            func,
            df_opt,
            x,
            tol,
            iter: 0,
            phase: 0,
            fx: Float::with_val(self.prec, 0),
            f_plus: Float::with_val(self.prec, 0),
            h: Float::with_val(self.prec, 1e-7),
            span,
        })));
        Ok(Control::CallFn { func: f, args: vec![Val::Float(x_arg)], span })
    }

    fn start_brent(&self, args: &[Val], span: Span, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        if args.len() < 3 || args.len() > 4 { return Err(Diagnostic::arity(span, "root", "3 or 4", args.len())); }
        let func = args[0].clone();
        let a = args[1].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'root' a must be real"))?;
        let b = args[2].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'root' b must be real"))?;
        let tol = if args.len() == 4 {
            args[3].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'root' tol must be real"))?.abs()
        } else {
            Float::with_val(self.prec, 10).pow(-((self.display_digits.min(40) + 4) as i32))
        };
        let f = func.clone();
        let a_arg = a.clone();
        stack.push(Cont::NumCallback(Box::new(NumCbState::Brent {
            func,
            a,
            b,
            c: Float::with_val(self.prec, 0),
            d: Float::with_val(self.prec, 0),
            e: Float::with_val(self.prec, 0),
            fa: Float::with_val(self.prec, 0),
            fb: Float::with_val(self.prec, 0),
            fc: Float::with_val(self.prec, 0),
            s: Float::with_val(self.prec, 0),
            tol,
            iter: 0,
            phase: 0,
            span,
        })));
        Ok(Control::CallFn { func: f, args: vec![Val::Float(a_arg)], span })
    }

    fn start_ode_rk4(&self, args: &[Val], span: Span, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        if args.len() < 4 || args.len() > 5 { return Err(Diagnostic::arity(span, "ode-rk4", "4 or 5", args.len())); }
        let func = args[0].clone();
        let (y, is_vec) = val_to_state_vec(&args[1], self.prec, span)?;
        let t0 = args[2].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'ode-rk4' t0 must be real"))?;
        let t1 = args[3].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'ode-rk4' t1 must be real"))?;
        let steps = if args.len() == 5 {
            args[4].as_usize().filter(|s| (1..=MAX_ODE_STEPS).contains(s)).ok_or_else(|| {
                Diagnostic::domain(span, format!("'ode-rk4' steps must be in 1..={MAX_ODE_STEPS}"))
            })?
        } else {
            100
        };
        let dt = (Float::with_val(self.prec, &t1 - &t0)) / (steps as u64);
        let y_arg = state_vec_to_val(&y, is_vec);
        let t_arg = t0.clone();
        let f = func.clone();
        stack.push(Cont::NumCallback(Box::new(NumCbState::OdeRk4 {
            func,
            y,
            is_vec,
            t: t0,
            dt,
            step: 0,
            total_steps: steps,
            stage: 0,
            k1: Vec::new(),
            k2: Vec::new(),
            k3: Vec::new(),
            span,
        })));
        Ok(Control::CallFn { func: f, args: vec![Val::Float(t_arg), y_arg], span })
    }

    fn start_ode_rk45(&self, args: &[Val], span: Span, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        if args.len() < 4 || args.len() > 5 { return Err(Diagnostic::arity(span, "ode-solve", "4 or 5", args.len())); }
        let func = args[0].clone();
        let (y, is_vec) = val_to_state_vec(&args[1], self.prec, span)?;
        let t0 = args[2].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'ode-solve' t0 must be real"))?;
        let t1 = args[3].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'ode-solve' t1 must be real"))?;
        if t0 == t1 { return Ok(Control::Apply(state_vec_to_val(&y, is_vec))); }
        let tol = if args.len() == 5 {
            args[4].to_float(self.prec).ok_or_else(|| Diagnostic::type_err(span, "'ode-solve' tol must be real"))?.abs()
        } else {
            Float::with_val(self.prec, 1e-9)
        };
        let h = (Float::with_val(self.prec, &t1 - &t0)) / 32;
        let y_arg = state_vec_to_val(&y, is_vec);
        let t_arg = t0.clone();
        let f = func.clone();
        stack.push(Cont::NumCallback(Box::new(NumCbState::OdeRk45 {
            func,
            y,
            is_vec,
            t: t0,
            t1,
            h,
            tol,
            steps: 0,
            stage: 0,
            ks: std::array::from_fn(|_| Vec::new()),
            span,
        })));
        Ok(Control::CallFn { func: f, args: vec![Val::Float(t_arg), y_arg], span })
    }

    fn step_num_cb(&self, state: NumCbState, val: &Val, stack: &mut Vec<Cont>) -> EvalResult<Control> {
        let prec = self.prec;
        match state {
            NumCbState::Deriv { func, x, h, stage, mut samples, span } => {
                samples[stage] = val.to_float(prec).ok_or_else(|| Diagnostic::type_err(span, "'deriv' function must return real"))?;
                let next = stage + 1;
                if next < 8 {
                    let level = next / 2;
                    let step_h = Float::with_val(prec, &h) / (1u32 << level);
                    let x_eval = if next % 2 == 0 { Float::with_val(prec, &x + &step_h) } else { Float::with_val(prec, &x - &step_h) };
                    let f = func.clone();
                    stack.push(Cont::NumCallback(Box::new(NumCbState::Deriv { func, x, h, stage: next, samples, span })));
                    return Ok(Control::CallFn { func: f, args: vec![Val::Float(x_eval)], span });
                }
                // 4-step Richardson extrapolation on central differences
                let mut d = [
                    (Float::with_val(prec, &samples[0] - &samples[1])) / (Float::with_val(prec, 2) * &h),
                    (Float::with_val(prec, &samples[2] - &samples[3])) / (Float::with_val(prec, &h)),
                    (Float::with_val(prec, &samples[4] - &samples[5])) / (Float::with_val(prec, &h) / 2),
                    (Float::with_val(prec, &samples[6] - &samples[7])) / (Float::with_val(prec, &h) / 4),
                ];
                let mut pow4 = 4u32;
                for m in 1..4 {
                    for i in (m..4).rev() {
                        d[i] = (Float::with_val(prec, pow4) * &d[i] - &d[i - 1]) / (pow4 - 1);
                    }
                    pow4 *= 4;
                }
                Ok(Control::Apply(Val::Float(d[3].clone())))
            }
            NumCbState::Integrate { func, tol, mut panels, mut cur_a, mut cur_b, pt_idx, mut fvals, mut acc, eval_count, span } => {
                fvals[pt_idx] = val.to_float(prec).ok_or_else(|| Diagnostic::type_err(span, "'integrate' integrand must return real"))?;
                let next_pt = pt_idx + 1;
                if next_pt < 15 {
                    let mid = Float::with_val(prec, Float::with_val(prec, &cur_a + &cur_b) / 2);
                    let half = (Float::with_val(prec, &cur_b - &cur_a)) / 2;
                    let x = mid + half * Float::with_val(prec, GK15_NODES[next_pt]);
                    let f = func.clone();
                    stack.push(Cont::NumCallback(Box::new(NumCbState::Integrate {
                        func, tol, panels, cur_a, cur_b, pt_idx: next_pt, fvals, acc, eval_count: eval_count + 1, span,
                    })));
                    return Ok(Control::CallFn { func: f, args: vec![Val::Float(x)], span });
                }
                // Evaluate G7 and K15 sums on [cur_a, cur_b]
                let half = (Float::with_val(prec, &cur_b - &cur_a)) / 2;
                let mut k15 = Float::with_val(prec, 0);
                for i in 0..15 { k15 += Float::with_val(prec, GK15_WK[i]) * &fvals[i]; }
                k15 *= &half;
                let mut g7 = Float::with_val(prec, 0);
                for j in 0..7 { g7 += Float::with_val(prec, GK15_WG[j]) * &fvals[2 * j + 1]; }
                g7 *= &half;

                let err = (Float::with_val(prec, &k15 - &g7)).abs();
                let local_tol = Float::with_val(prec, &tol) * (Float::with_val(prec, 1) + k15.clone().abs());
                if err <= local_tol || panels.len() >= MAX_QUAD_PANELS || eval_count >= MAX_QUAD_PANELS * 15 {
                    acc += k15;
                    let Some((na, nb)) = panels.pop() else {
                        return Ok(Control::Apply(Val::Float(acc)));
                    };
                    cur_a = na;
                    cur_b = nb;
                } else {
                    let mid = Float::with_val(prec, Float::with_val(prec, &cur_a + &cur_b) / 2);
                    panels.push((mid.clone(), cur_b));
                    cur_b = mid;
                }
                let mid = (Float::with_val(prec, &cur_a + &cur_b)) / 2;
                let half = (Float::with_val(prec, &cur_b - &cur_a)) / 2;
                let x0 = mid + half * Float::with_val(prec, GK15_NODES[0]);
                let f = func.clone();
                stack.push(Cont::NumCallback(Box::new(NumCbState::Integrate {
                    func, tol, panels, cur_a, cur_b, pt_idx: 0, fvals, acc, eval_count: eval_count + 1, span,
                })));
                Ok(Control::CallFn { func: f, args: vec![Val::Float(x0)], span })
            }
            NumCbState::Newton { func, df_opt, mut x, tol, iter, phase, mut fx, mut f_plus, mut h, span } => {
                let fv = val.to_float(prec).ok_or_else(|| Diagnostic::type_err(span, "'newton' function must return real"))?;
                if phase == 0 {
                    fx = fv;
                    if fx.clone().abs() <= tol {
                        return Ok(Control::Apply(Val::Float(x)));
                    }
                    if iter >= MAX_NEWTON_ITERS {
                        return Err(Diagnostic::convergence(span, "'newton' failed to converge within iteration limit"));
                    }
                    if let Some(df) = &df_opt {
                        let d = df.clone();
                        let xa = x.clone();
                        stack.push(Cont::NumCallback(Box::new(NumCbState::Newton { func, df_opt, x, tol, iter, phase: 1, fx, f_plus, h, span })));
                        return Ok(Control::CallFn { func: d, args: vec![Val::Float(xa)], span });
                    }
                    h = Float::with_val(prec, 1e-7) * x.clone().abs().max(&Float::with_val(prec, 1));
                    let xp = Float::with_val(prec, &x + &h);
                    let f = func.clone();
                    stack.push(Cont::NumCallback(Box::new(NumCbState::Newton { func, df_opt, x, tol, iter, phase: 2, fx, f_plus, h, span })));
                    return Ok(Control::CallFn { func: f, args: vec![Val::Float(xp)], span });
                }
                if phase == 2 {
                    f_plus = fv;
                    let xm = Float::with_val(prec, &x - &h);
                    let f = func.clone();
                    stack.push(Cont::NumCallback(Box::new(NumCbState::Newton { func, df_opt, x, tol, iter, phase: 3, fx, f_plus, h, span })));
                    return Ok(Control::CallFn { func: f, args: vec![Val::Float(xm)], span });
                }
                let dfx = if phase == 1 {
                    fv
                } else {
                    (Float::with_val(prec, &f_plus - &fv)) / (Float::with_val(prec, 2) * &h)
                };
                if dfx.is_zero() {
                    return Err(Diagnostic::convergence(span, "'newton' encountered zero derivative"));
                }
                let step = Float::with_val(prec, &fx / &dfx);
                x -= &step;
                if step.abs() <= Float::with_val(prec, &tol * x.clone().abs().max(&Float::with_val(prec, 1))) {
                    return Ok(Control::Apply(Val::Float(x)));
                }
                let f = func.clone();
                let xa = x.clone();
                stack.push(Cont::NumCallback(Box::new(NumCbState::Newton { func, df_opt, x, tol, iter: iter + 1, phase: 0, fx, f_plus, h, span })));
                Ok(Control::CallFn { func: f, args: vec![Val::Float(xa)], span })
            }
            NumCbState::Brent { func, mut a, mut b, mut c, mut d, mut e, mut fa, mut fb, mut fc, mut s, tol, iter, phase, span } => {
                let fv = val.to_float(prec).ok_or_else(|| Diagnostic::type_err(span, "'root' function must return real"))?;
                if phase == 0 {
                    fa = fv;
                    let f = func.clone();
                    let ba = b.clone();
                    stack.push(Cont::NumCallback(Box::new(NumCbState::Brent { func, a, b, c, d, e, fa, fb, fc, s, tol, iter, phase: 1, span })));
                    return Ok(Control::CallFn { func: f, args: vec![Val::Float(ba)], span });
                }
                if phase == 1 {
                    fb = fv;
                    if (fa > 0 && fb > 0) || (fa < 0 && fb < 0) {
                        return Err(Diagnostic::domain(span, "'root' requires f(a) and f(b) to have opposite signs"));
                    }
                    c.clone_from(&a);
                    fc.clone_from(&fa);
                    d = Float::with_val(prec, &b - &a);
                    e.clone_from(&d);
                } else {
                    let fs = fv;
                    if (fa < 0 && fs < 0) || (fa > 0 && fs > 0) {
                        a.clone_from(&s);
                        fa = fs;
                    } else {
                        b.clone_from(&s);
                        fb = fs;
                    }
                    if fa.clone().abs() < fb.clone().abs() {
                        std::mem::swap(&mut a, &mut b);
                        std::mem::swap(&mut fa, &mut fb);
                    }
                }
                if fb.is_zero() || (Float::with_val(prec, &b - &a)).abs() <= tol || iter >= MAX_BRENT_ITERS {
                    return Ok(Control::Apply(Val::Float(b)));
                }
                if fa.clone().abs() < fb.clone().abs() {
                    c.clone_from(&b); fc.clone_from(&fb);
                    b.clone_from(&a); fb.clone_from(&fa);
                    a.clone_from(&c); fa.clone_from(&fc);
                }
                let xm = Float::with_val(prec, Float::with_val(prec, &a - &b) / 2);
                let mut use_bisect = true;
                if e.clone().abs() >= tol && fa.clone().abs() > fb.clone().abs() {
                    let sc = Float::with_val(prec, &fb / &fa);
                    let (mut p, mut q) = if a == c {
                        (Float::with_val(prec, 2) * &xm * &sc, Float::with_val(prec, 1) - &sc)
                    } else {
                        let q0 = Float::with_val(prec, &fa / &fc);
                        let r0 = Float::with_val(prec, &fb / &fc);
                        let t_a = Float::with_val(prec, 2) * &xm * &q0 * Float::with_val(prec, &q0 - &r0);
                        let t_b = Float::with_val(prec, &b - &a) * Float::with_val(prec, &r0 - 1);
                        let p0 = Float::with_val(prec, &sc * Float::with_val(prec, t_a - t_b));
                        let q1 = Float::with_val(prec, &q0 - 1) * Float::with_val(prec, &r0 - 1) * Float::with_val(prec, &sc - 1);
                        (p0, q1)
                    };
                    if p > 0 { q = -q; }
                    p = p.abs();
                    let min1 = Float::with_val(prec, Float::with_val(prec, 3) * &xm * &q) - (Float::with_val(prec, &tol * &q)).abs();
                    let min2 = (Float::with_val(prec, &e * &q)).abs();
                    if Float::with_val(prec, 2) * &p < min1.min(&min2) {
                        e.clone_from(&d);
                        d = p / q;
                        use_bisect = false;
                    }
                }
                if use_bisect {
                    d.clone_from(&xm);
                    e.clone_from(&d);
                }
                c.clone_from(&b);
                fc.clone_from(&fb);
                s = if d.clone().abs() > tol {
                    Float::with_val(prec, &b + &d)
                } else if xm > 0 {
                    Float::with_val(prec, &b + &tol)
                } else {
                    Float::with_val(prec, &b - &tol)
                };
                let f = func.clone();
                let sa = s.clone();
                stack.push(Cont::NumCallback(Box::new(NumCbState::Brent {
                    func, a, b, c, d, e, fa, fb, fc, s, tol, iter: iter + 1, phase: 2, span,
                })));
                Ok(Control::CallFn { func: f, args: vec![Val::Float(sa)], span })
            }
            NumCbState::OdeRk4 { func, mut y, is_vec, mut t, dt, mut step, total_steps, stage, mut k1, mut k2, mut k3, span } => {
                let (kv, _) = val_to_state_vec(val, prec, span)?;
                if kv.len() != y.len() {
                    return Err(Diagnostic::shape(span, "'ode-rk4' derivative dimension mismatch"));
                }
                let half_dt = Float::with_val(prec, &dt) / 2;
                let (next_t, next_y, next_stage) = match stage {
                    0 => {
                        k1 = kv;
                        let y2: Vec<Float> = y.iter().zip(k1.iter()).map(|(yi, ki)| Float::with_val(prec, yi) + Float::with_val(prec, &half_dt * ki)).collect();
                        (Float::with_val(prec, &t + &half_dt), y2, 1)
                    }
                    1 => {
                        k2 = kv;
                        let y3: Vec<Float> = y.iter().zip(k2.iter()).map(|(yi, ki)| Float::with_val(prec, yi) + Float::with_val(prec, &half_dt * ki)).collect();
                        (Float::with_val(prec, &t + &half_dt), y3, 2)
                    }
                    2 => {
                        k3 = kv;
                        let y4: Vec<Float> = y.iter().zip(k3.iter()).map(|(yi, ki)| Float::with_val(prec, yi) + Float::with_val(prec, &dt * ki)).collect();
                        (Float::with_val(prec, &t + &dt), y4, 3)
                    }
                    _ => {
                        let k4 = kv;
                        for i in 0..y.len() {
                            let slope = (Float::with_val(prec, &k1[i]) + Float::with_val(prec, 2) * &k2[i] + Float::with_val(prec, 2) * &k3[i] + &k4[i]) / 6;
                            y[i] += Float::with_val(prec, &dt * slope);
                        }
                        t += &dt;
                        step += 1;
                        if step >= total_steps {
                            return Ok(Control::Apply(state_vec_to_val(&y, is_vec)));
                        }
                        (t.clone(), y.clone(), 0)
                    }
                };
                let f = func.clone();
                let y_arg = state_vec_to_val(&next_y, is_vec);
                stack.push(Cont::NumCallback(Box::new(NumCbState::OdeRk4 {
                    func, y, is_vec, t, dt, step, total_steps, stage: next_stage, k1, k2, k3, span,
                })));
                Ok(Control::CallFn { func: f, args: vec![Val::Float(next_t), y_arg], span })
            }
            NumCbState::OdeRk45 { func, mut y, is_vec, mut t, t1, mut h, tol, mut steps, stage, mut ks, span } => {
                let (kv, _) = val_to_state_vec(val, prec, span)?;
                if kv.len() != y.len() {
                    return Err(Diagnostic::shape(span, "'ode-solve' derivative dimension mismatch"));
                }
                ks[stage as usize] = kv;
                let dim = y.len();
                let combine = |coeffs: &[(usize, i64, i64)]| -> Vec<Float> {
                    (0..dim)
                        .map(|i| {
                            let mut s = y[i].clone();
                            for &(idx, num, den) in coeffs {
                                let term = (Float::with_val(prec, &h) * &ks[idx][i] * num) / den;
                                s += term;
                            }
                            s
                        })
                        .collect()
                };
                let (next_t, next_y, next_stage) = match stage {
                    0 => (Float::with_val(prec, &t) + (Float::with_val(prec, &h) / 5), combine(&[(0, 1, 5)]), 1),
                    1 => (Float::with_val(prec, &t) + (Float::with_val(prec, &h) * 3) / 10, combine(&[(0, 3, 40), (1, 9, 40)]), 2),
                    2 => (Float::with_val(prec, &t) + (Float::with_val(prec, &h) * 4) / 5, combine(&[(0, 44, 45), (1, -56, 15), (2, 32, 9)]), 3),
                    3 => (Float::with_val(prec, &t) + (Float::with_val(prec, &h) * 8) / 9, combine(&[(0, 19_372, 6_561), (1, -25_360, 2_187), (2, 64_448, 6_561), (3, -212, 729)]), 4),
                    4 => (Float::with_val(prec, &t + &h), combine(&[(0, 9_017, 3_168), (1, -355, 33), (2, 46_732, 5_247), (3, 49, 176), (4, -5_103, 18_656)]), 5),
                    5 => (Float::with_val(prec, &t + &h), combine(&[(0, 35, 384), (2, 500, 1_113), (3, 125, 192), (4, -2_187, 6_784), (5, 11, 84)]), 6),
                    _ => {
                        let y5 = combine(&[(0, 35, 384), (2, 500, 1_113), (3, 125, 192), (4, -2_187, 6_784), (5, 11, 84)]);
                        let y4 = combine(&[(0, 5_179, 57_600), (2, 7_571, 16_695), (3, 393, 640), (4, -92_097, 339_200), (5, 187, 2_100), (6, 1, 40)]);
                        let mut err = Float::with_val(prec, 0);
                        for i in 0..dim {
                            let scale = Float::with_val(prec, &tol) * (Float::with_val(prec, 1) + y5[i].clone().abs());
                            let e_i = (Float::with_val(prec, &y5[i] - &y4[i])).abs() / scale;
                            if e_i > err { err = e_i; }
                        }
                        steps += 1;
                        if err <= 1 || steps >= MAX_ODE_STEPS {
                            t += &h;
                            y = y5;
                            let rem = Float::with_val(prec, &t1 - &t);
                            let end_eps = (Float::with_val(prec, &tol) / 1000_i32).min(&Float::with_val(prec, 1e-14));
                            if rem.clone().abs() <= end_eps * t1.clone().abs().max(&Float::with_val(prec, 1)) || steps >= MAX_ODE_STEPS {
                                return Ok(Control::Apply(state_vec_to_val(&y, is_vec)));
                            }
                            let factor = if err.is_zero() {
                                Float::with_val(prec, 2.0)
                            } else {
                                Float::with_val(prec, Float::with_val(prec, 0.9) * err.pow(-0.2))
                                    .clamp(&Float::with_val(prec, 0.2), &Float::with_val(prec, 5.0))
                            };
                            h *= factor;
                            if h.clone().abs() > rem.clone().abs() {
                                h = rem;
                            }
                        } else {
                            let factor = Float::with_val(prec, Float::with_val(prec, 0.9) * err.pow(-0.25))
                                .clamp(&Float::with_val(prec, 0.1), &Float::with_val(prec, 0.5));
                            h *= factor;
                        }
                        (t.clone(), y.clone(), 0)
                    }
                };
                let f = func.clone();
                let y_arg = state_vec_to_val(&next_y, is_vec);
                stack.push(Cont::NumCallback(Box::new(NumCbState::OdeRk45 {
                    func, y, is_vec, t, t1, h, tol, steps, stage: next_stage, ks, span,
                })));
                Ok(Control::CallFn { func: f, args: vec![Val::Float(next_t), y_arg], span })
            }
        }
    }
    fn parse_unit_from_ast(&self, expr: &Expr, span: Span) -> EvalResult<ParsedUnit> {
        let raw = unit_ast_to_str(expr, span)?;
        parse_unit_expr_with_custom_and_fx(&raw, &self.custom_units, &self.fx_rates, self.prec, span)
    }
}

// ---------------------------------------------------------------------------
// Helpers (Zero Recursion or Strictly Bounded)
// ---------------------------------------------------------------------------

/// Iterative check for whether `root` contains any closure capturing a frame `>= min_env`.
fn val_contains_closure_ge(root: &Val, min_env: usize) -> bool {
    let mut stack = vec![root];
    while let Some(v) = stack.pop() {
        match v {
            Val::Closure(cl) if cl.env_id >= min_env => return true,
            Val::List(xs) | Val::Vec(xs) => {
                for x in xs {
                    stack.push(x);
                }
            }
            Val::Matrix(m) => {
                for x in &m.data {
                    stack.push(x);
                }
            }
            Val::Table(t) => {
                for row in &t.rows {
                    for x in row {
                        stack.push(x);
                    }
                }
            }
            Val::Qty(q) => stack.push(&q.mag),
            _ => {}
        }
    }
    false
}

/// Iterative AST pre-check rejecting mutating/I/O/mode-setter forms in read-only preview.
fn check_preview_safe_ast(root: &Expr) -> EvalResult<()> {
    let mut stack = vec![root];
    while let Some(e) = stack.pop() {
        match &e.kind {
            ExprKind::List(items) if !items.is_empty() => {
                if let ExprKind::Sym(head) = &items[0].kind {
                    if matches!(
                        head.as_str(),
                        "define"
                            | "defun"
                            | "setq"
                            | "set!"
                            | "undef"
                            | "reset!"
                            | "defunit"
                            | "load"
                            | "import"
                            | "import-csv"
                            | "export-csv"
                            | "export-json"
                            | "seed!"
                    ) {
                        return Err(Diagnostic::domain(
                            e.span,
                            format!("'{head}' is disabled in read-only preview"),
                        ));
                    }
                    if matches!(
                        head.as_str(),
                        "precision" | "digits" | "angle-mode" | "exact-mode" | "format-mode"
                    ) && items.len() > 1
                    {
                        return Err(Diagnostic::domain(
                            e.span,
                            format!("Setting '{head}' is disabled in read-only preview"),
                        ));
                    }
                    // Quoted data is never evaluated as code
                    if head == "quote" {
                        continue;
                    }
                }
                for it in items {
                    stack.push(it);
                }
            }
            ExprKind::EvalVec(items) => {
                for it in items {
                    stack.push(it);
                }
            }
            ExprKind::Quasiquote(inner) | ExprKind::Unquote(inner) | ExprKind::UnquoteSplice(inner) => {
                stack.push(inner);
            }
            _ => {}
        }
    }
    Ok(())
}

fn val_to_sample_f64(val: &Val, prec: u32) -> f64 {
    match val {
        Val::Qty(q) => {
            let mag = quantity_display_magnitude(q, prec);
            mag.to_float(prec).map_or(f64::NAN, |f| f.to_f64())
        }
        other => other.to_float(prec).map_or(f64::NAN, |f| f.to_f64()),
    }
}

fn val_to_state_vec(v: &Val, prec: u32, span: Span) -> EvalResult<(Vec<Float>, bool)> {
    match v {
        Val::Vec(xs) | Val::List(xs) => {
            if xs.is_empty() || xs.len() > crate::engine::limits::MAX_MATRIX_DIM {
                return Err(Diagnostic::shape(span, "ODE state vector must have 1..=64 elements"));
            }
            let mut out = Vec::with_capacity(xs.len());
            for x in xs {
                out.push(x.to_float(prec).ok_or_else(|| Diagnostic::type_err(span, "ODE state elements must be real"))?);
            }
            Ok((out, true))
        }
        other => {
            let f = other.to_float(prec).ok_or_else(|| Diagnostic::type_err(span, "ODE state must be real or vector"))?;
            Ok((vec![f], false))
        }
    }
}

fn state_vec_to_val(y: &[Float], is_vec: bool) -> Val {
    if is_vec {
        Val::Vec(y.iter().cloned().map(Val::Float).collect())
    } else {
        Val::Float(y[0].clone())
    }
}

fn convert_quantity_to(val: &Val, target: &ParsedUnit, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    let Val::Qty(q_raw) = val else {
        return Err(Diagnostic::dimension(span, "'to' expects a quantity with units (use '(u val unit)' or '(convert val from to)')"));
    };
    // Allow inline `<num>m` (e.g. `45m -> s`, `45m -> h`) to convert as minutes when target is Time
    let q_coerced;
    let q = if q_raw.tag == UnitTag::InlineMeterOrMin && target.dim == DimVec::TIME {
        q_coerced = coerce_inline_m_to_minutes(q_raw, ctx, span)?;
        &q_coerced
    } else {
        q_raw
    };
    let mut mag = (*q.mag).clone();

    // Fuel economy (`mpg`, `km/L`: L^-2) <-> fuel consumption (`L/100km`: L^2) reciprocal conversion
    let fuel_econ_dim = DimVec { e: [-2, 0, 0, 0, 0, 0, 0, 0, 0] };
    let is_fuel_recip = (q.dim == fuel_econ_dim && target.tag == UnitTag::FuelConsumption)
        || (q.tag == UnitTag::FuelConsumption && target.dim == fuel_econ_dim);
    if is_fuel_recip {
        mag = div_vals(&Val::Int(Integer::from(1)), &mag, ctx, span)?;
    } else if q.dim != target.dim {
        return Err(Diagnostic::dimension(
            span,
            format!(
                "Incompatible units: cannot convert [{}] (dim {}) to [{}] (dim {})",
                q.disp_pretty,
                q.dim.format_signature(),
                target.pretty_label,
                target.dim.format_signature()
            ),
        ));
    }
    // Logarithmic dBm guard: requires strictly positive power
    if target.tag == UnitTag::PowerDbm
        && !mag.to_float(ctx.prec).is_some_and(|f| f > 0 && f.is_finite())
    {
        return Err(Diagnostic::domain(span, "'dBm' conversion requires strictly positive power"));
    }
    // Angle deg <-> rad conversion
    if q.tag == UnitTag::AngleDeg && target.tag == UnitTag::AngleRad {
        let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
        mag = mul_vals(&mag, &Val::Float(pi / 180), ctx, span)?;
    } else if q.tag == UnitTag::AngleRad && target.tag == UnitTag::AngleDeg {
        let pi = Float::with_val(ctx.prec, crate::engine::big::float::Constant::Pi);
        mag = mul_vals(&mag, &Val::Float(Float::with_val(ctx.prec, 180) / pi), ctx, span)?;
    }
    // Affine temperature guard: delta cannot convert to abs directly
    if matches!((q.tag, target.tag), (UnitTag::TempDelta, UnitTag::TempAbs) | (UnitTag::TempAbs, UnitTag::TempDelta)) {
        return Err(Diagnostic::dimension(
            span,
            "Cannot convert between absolute temperature (°C/°F/K) and temperature difference (dC/dF/dK)",
        ));
    }

    Ok(Val::Qty(Box::new(Quantity {
        mag: Box::new(mag),
        dim: target.dim,
        tag: target.tag,
        disp_scale: target.scale.clone(),
        disp_offset: target.offset.clone(),
        disp_ascii: target.ascii_label.clone(),
        disp_pretty: target.pretty_label.clone(),
    })))
}

fn unit_ast_to_str(expr: &Expr, span: Span) -> EvalResult<String> {
    match &expr.kind {
        ExprKind::Sym(s) | ExprKind::Str(s) | ExprKind::Num(s) => Ok(s.clone()),
        ExprKind::Quote(inner) => unit_ast_to_str(inner, span),
        ExprKind::List(items) if items.len() >= 2 => {
            let ExprKind::Sym(op) = &items[0].kind else {
                return Err(Diagnostic::dimension(span, "Invalid prefix unit expression"));
            };
            let mut parts = Vec::with_capacity(items.len() - 1);
            for item in &items[1..] {
                parts.push(unit_ast_to_str(item, span)?);
            }
            match op.as_str() {
                "*" => Ok(format!("({})", parts.join("*"))),
                "/" if parts.len() == 2 => Ok(format!("({}/{})", parts[0], parts[1])),
                "^" | "expt" if parts.len() == 2 => Ok(format!("({})^{}", parts[0], parts[1])),
                _ => Err(Diagnostic::dimension(span, format!("Unsupported unit operator '{op}'"))),
            }
        }
        _ => Err(Diagnostic::dimension(span, "Expected unit symbol (e.g. m/s^2), prefix form, or string")),
    }
}

fn parse_param_list(expr: &Expr) -> EvalResult<(Vec<String>, Option<String>)> {
    match &expr.kind {
        ExprKind::List(items) => parse_param_slice(items, None, expr.span),
        ExprKind::DottedList(items, tail) => {
            let ExprKind::Sym(r) = &tail.kind else {
                return Err(Diagnostic::syntax(tail.span, "Rest parameter must be a symbol"));
            };
            parse_param_slice(items, Some(r.clone()), expr.span)
        }
        ExprKind::Sym(s) => Ok((Vec::new(), Some(s.clone()))),
        _ => Err(Diagnostic::syntax(expr.span, "Parameter list must be a list of symbols")),
    }
}

fn parse_param_slice(
    items: &[Expr],
    mut rest_param: Option<String>,
    span: Span,
) -> EvalResult<(Vec<String>, Option<String>)> {
    let mut params = Vec::new();
    let mut idx = 0;
    while idx < items.len() {
        let ExprKind::Sym(s) = &items[idx].kind else {
            return Err(Diagnostic::syntax(items[idx].span, "Parameter must be a symbol"));
        };
        if s == "&rest" {
            if idx + 1 >= items.len() || idx + 2 != items.len() {
                return Err(Diagnostic::syntax(span, "'&rest' must be followed by a single parameter name"));
            }
            let ExprKind::Sym(r) = &items[idx + 1].kind else {
                return Err(Diagnostic::syntax(items[idx + 1].span, "Rest parameter must be a symbol"));
            };
            rest_param = Some(r.clone());
            break;
        }
        params.push(s.clone());
        idx += 1;
    }
    Ok((params, rest_param))
}

fn parse_let_bindings(expr: &Expr) -> EvalResult<Vec<(String, Expr)>> {
    let ExprKind::List(items) = &expr.kind else {
        return Err(Diagnostic::syntax(expr.span, "'let' bindings must be a list of (name expr) pairs"));
    };
    let mut out = Vec::with_capacity(items.len());
    for item in items {
        let ExprKind::List(pair) = &item.kind else {
            return Err(Diagnostic::syntax(item.span, "Each 'let' binding must be (name expr)"));
        };
        if pair.len() != 2 {
            return Err(Diagnostic::syntax(item.span, "Each 'let' binding must have exactly 2 items"));
        }
        let ExprKind::Sym(name) = &pair[0].kind else {
            return Err(Diagnostic::syntax(pair[0].span, "Binding name must be a symbol"));
        };
        out.push((name.clone(), pair[1].clone()));
    }
    Ok(out)
}

fn extract_doc_and_body(slice: &[Expr]) -> (Option<String>, Vec<Expr>) {
    if slice.len() >= 2
        && let ExprKind::Str(doc) = &slice[0].kind
    {
        return (Some(doc.clone()), slice[1..].to_vec());
    }
    (None, slice.to_vec())
}

fn extract_sym_or_quoted(expr: &Expr) -> EvalResult<String> {
    match &expr.kind {
        ExprKind::Sym(s) | ExprKind::Str(s) => Ok(s.clone()),
        ExprKind::Quote(inner) => match &inner.kind {
            ExprKind::Sym(s) | ExprKind::Str(s) => Ok(s.clone()),
            _ => Err(Diagnostic::type_err(expr.span, "Expected a symbol")),
        },
        _ => Err(Diagnostic::type_err(expr.span, "Expected a symbol")),
    }
}

fn contains_unquote(items: &[Expr]) -> bool {
    let mut work: Vec<&Expr> = items.iter().collect();
    while let Some(e) = work.pop() {
        match &e.kind {
            ExprKind::Unquote(_) | ExprKind::UnquoteSplice(_) => return true,
            ExprKind::List(xs) | ExprKind::EvalVec(xs) => work.extend(xs.iter()),
            _ => {}
        }
    }
    false
}

/// Iterative AST -> quoted `Val` datum conversion (zero recursion!).
fn expr_to_datum(root: &Expr, prec: u32, span: Span) -> EvalResult<Val> {
    enum Task<'a> {
        Visit(&'a Expr),
        FinishList(usize),
        FinishVec(usize),
        WrapSym(&'static str),
    }
    let mut tasks = vec![Task::Visit(root)];
    let mut out: Vec<Val> = Vec::new();
    while let Some(t) = tasks.pop() {
        match t {
            Task::Visit(e) => match &e.kind {
                ExprKind::Bool(b) => out.push(Val::Bool(*b)),
                ExprKind::Str(s) => out.push(Val::Str(s.clone())),
                ExprKind::Sym(s) => out.push(Val::Sym(s.clone())),
                ExprKind::Num(s) => out.push(crate::engine::value::parse_number_literal(s, prec, e.span)?),
                ExprKind::List(xs) => {
                    tasks.push(Task::FinishList(xs.len()));
                    for x in xs.iter().rev() { tasks.push(Task::Visit(x)); }
                }
                ExprKind::EvalVec(xs) | ExprKind::LitVec(xs) => {
                    tasks.push(Task::FinishVec(xs.len()));
                    for x in xs.iter().rev() { tasks.push(Task::Visit(x)); }
                }
                ExprKind::Quote(inner) => {
                    tasks.push(Task::WrapSym("quote"));
                    tasks.push(Task::Visit(inner));
                }
                ExprKind::Quasiquote(inner) => {
                    tasks.push(Task::WrapSym("quasiquote"));
                    tasks.push(Task::Visit(inner));
                }
                ExprKind::Unquote(inner) => {
                    tasks.push(Task::WrapSym("unquote"));
                    tasks.push(Task::Visit(inner));
                }
                ExprKind::UnquoteSplice(inner) => {
                    tasks.push(Task::WrapSym("unquote-splicing"));
                    tasks.push(Task::Visit(inner));
                }
                ExprKind::DottedList(xs, tail) => {
                    tasks.push(Task::FinishList(xs.len() + 1));
                    tasks.push(Task::Visit(tail));
                    for x in xs.iter().rev() { tasks.push(Task::Visit(x)); }
                }
            },
            Task::FinishList(n) => {
                let start = out.len().saturating_sub(n);
                let elems = out.split_off(start);
                out.push(Val::List(elems));
            }
            Task::FinishVec(n) => {
                let start = out.len().saturating_sub(n);
                let elems = out.split_off(start);
                out.push(Val::Vec(elems));
            }
            Task::WrapSym(sym) => {
                let v = out.pop().unwrap_or(Val::Nil);
                out.push(Val::List(vec![Val::Sym(sym.to_string()), v]));
            }
        }
    }
    let _ = span;
    Ok(out.pop().unwrap_or(Val::Nil))
}

/// Convert a runtime `Val` S-expression into an `Expr` for `(eval expr)` (bounded iterative).
fn datum_to_expr(root: &Val, span: Span, _depth: usize) -> EvalResult<Expr> {
    enum Task<'a> {
        Visit(&'a Val, usize),
        FinishList(usize),
        FinishVec(usize),
    }
    let mut tasks = vec![Task::Visit(root, 0)];
    let mut out: Vec<Expr> = Vec::new();
    while let Some(t) = tasks.pop() {
        match t {
            Task::Visit(v, d) => {
                if d > MAX_AST_DEPTH {
                    return Err(Diagnostic::depth_limit(span, MAX_AST_DEPTH));
                }
                match v {
                    Val::Nil => out.push(Expr::new(ExprKind::List(Vec::new()), span)),
                    Val::Bool(b) => out.push(Expr::new(ExprKind::Bool(*b), span)),
                    Val::Int(n) => out.push(Expr::new(ExprKind::Num(n.to_string()), span)),
                    Val::Rat(r) => out.push(Expr::new(ExprKind::Num(format!("{}/{}", r.numer(), r.denom())), span)),
                    Val::Float(f) => out.push(Expr::new(ExprKind::Num(f.to_string_radix(10, None)), span)),
                    Val::Sym(s) => out.push(Expr::new(ExprKind::Sym(s.clone()), span)),
                    Val::Str(s) => out.push(Expr::new(ExprKind::Str(s.clone()), span)),
                    Val::List(xs) => {
                        tasks.push(Task::FinishList(xs.len()));
                        for x in xs.iter().rev() { tasks.push(Task::Visit(x, d + 1)); }
                    }
                    Val::Vec(xs) => {
                        tasks.push(Task::FinishVec(xs.len()));
                        for x in xs.iter().rev() { tasks.push(Task::Visit(x, d + 1)); }
                    }
                    other => {
                        return Err(Diagnostic::type_err(
                            span,
                            format!("Cannot evaluate datum of type '{}' with 'eval'", other.type_name()),
                        ));
                    }
                }
            }
            Task::FinishList(n) => {
                let start = out.len().saturating_sub(n);
                let elems = out.split_off(start);
                out.push(Expr::new(ExprKind::List(elems), span));
            }
            Task::FinishVec(n) => {
                let start = out.len().saturating_sub(n);
                let elems = out.split_off(start);
                out.push(Expr::new(ExprKind::EvalVec(elems), span));
            }
        }
    }
    Ok(out.pop().unwrap_or_else(|| Expr::new(ExprKind::List(Vec::new()), span)))
}

fn parse_doc_category(raw: &str) -> (DocCat, &str) {
    if let Some(rest) = raw.strip_prefix("[sym]").or_else(|| raw.strip_prefix("[stats]")) {
        (DocCat::SymStats, rest.trim())
    } else if let Some(rest) = raw.strip_prefix("[eng]") {
        (DocCat::Eng, rest.trim())
    } else if let Some(rest) = raw.strip_prefix("[sci]") {
        (DocCat::ConstElem, rest.trim())
    } else if let Some(rest) = raw.strip_prefix("[math]") {
        (DocCat::Math, rest.trim())
    } else {
        (DocCat::Math, raw.trim())
    }
}

fn edit_distance_bounded(a: &str, b: &str, max_d: usize) -> usize {
    let ab: Vec<char> = a.chars().collect();
    let bb: Vec<char> = b.chars().collect();
    if ab.len().abs_diff(bb.len()) > max_d {
        return max_d + 1;
    }
    let mut prev: Vec<usize> = (0..=bb.len()).collect();
    let mut cur = vec![0usize; bb.len() + 1];
    for (i, &ac) in ab.iter().enumerate() {
        cur[0] = i + 1;
        let mut row_min = cur[0];
        for (j, &bc) in bb.iter().enumerate() {
            let cost = usize::from(ac != bc);
            cur[j + 1] = (prev[j + 1] + 1).min(cur[j] + 1).min(prev[j] + cost);
            row_min = row_min.min(cur[j + 1]);
        }
        if row_min > max_d {
            return max_d + 1;
        }
        std::mem::swap(&mut prev, &mut cur);
    }
    prev[bb.len()]
}

fn snap_f64_zero(v: f64) -> f64 {
    if v.abs() < 1e-12 { 0.0 } else { v }
}

fn unit_expr_has_bound_ident(eng: &Engine, env: usize, unit_str: &str) -> bool {
    let bytes = unit_str.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i].is_ascii_alphabetic() {
            let start = i;
            while i < bytes.len() && bytes[i].is_ascii_alphabetic() {
                i += 1;
            }
            if eng.lookup_user_or_local_env(env, &unit_str[start..i]).is_some() {
                return true;
            }
        } else {
            i += 1;
        }
    }
    false
}

/// Iterative check whether `root` mentions symbol `target` as a free identifier.
fn expr_mentions_sym(root: &Expr, target: &str) -> bool {
    let mut stack = vec![root];
    while let Some(e) = stack.pop() {
        match &e.kind {
            ExprKind::Sym(s) if s == target => return true,
            ExprKind::List(xs) => {
                if let Some(Expr { kind: ExprKind::Sym(h), .. }) = xs.first() {
                    if h == "quote" {
                        continue;
                    }
                    if h == "__num-suffix" && xs.len() == 3 {
                        if matches!(&xs[2].kind, ExprKind::Sym(s) if s == target) {
                            return true;
                        }
                        stack.push(&xs[1]);
                        continue;
                    }
                    if h == "__num-unit-or-math" && xs.len() == 4 {
                        stack.push(&xs[3]);
                        continue;
                    }
                }
                for x in xs {
                    stack.push(x);
                }
            }
            ExprKind::EvalVec(xs) => {
                for x in xs {
                    stack.push(x);
                }
            }
            ExprKind::DottedList(xs, tail) => {
                for x in xs {
                    stack.push(x);
                }
                stack.push(tail);
            }
            ExprKind::Quasiquote(inner) | ExprKind::Unquote(inner) | ExprKind::UnquoteSplice(inner) => {
                stack.push(inner);
            }
            _ => {}
        }
    }
    false
}

#[derive(Debug, Clone)]
struct RatPoly {
    /// Ascending powers: `num[0] + num[1]*x + ... + num[d]*x^d`.
    num: Vec<Val>,
    den: Vec<Val>,
}

impl RatPoly {
    fn constant(v: Val) -> Self {
        Self { num: vec![v], den: vec![Val::Int(Integer::from(1))] }
    }

    fn var_x() -> Self {
        Self {
            num: vec![Val::Int(Integer::from(0)), Val::Int(Integer::from(1))],
            den: vec![Val::Int(Integer::from(1))],
        }
    }
}

fn poly_is_zero_coeff(v: &Val) -> bool {
    match v {
        Val::Int(n) => *n == 0,
        Val::Rat(r) => *r == 0,
        Val::Float(f) => f.is_zero(),
        Val::Complex(c) => match c.as_ref() {
            crate::engine::value::ComplexVal::Exact(re, im) => *re == 0 && *im == 0,
            crate::engine::value::ComplexVal::Float(z) => {
                z.real().is_zero() && z.imag().is_zero()
            }
        },
        Val::Qty(q) => poly_is_zero_coeff(&q.mag),
        _ => false,
    }
}

fn poly_trim(mut p: Vec<Val>) -> Vec<Val> {
    while p.len() > 1 && poly_is_zero_coeff(p.last().unwrap()) {
        p.pop();
    }
    if p.is_empty() {
        p.push(Val::Int(Integer::from(0)));
    }
    p
}

fn poly_add_raw(a: &[Val], b: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Vec<Val>> {
    let n = a.len().max(b.len());
    let mut out = Vec::with_capacity(n);
    for i in 0..n {
        let v = match (a.get(i), b.get(i)) {
            (Some(x), Some(y)) => {
                if poly_is_zero_coeff(x) {
                    y.clone()
                } else if poly_is_zero_coeff(y) {
                    x.clone()
                } else {
                    add_vals(x, y, ctx, span)?
                }
            }
            (Some(x), None) => x.clone(),
            (None, Some(y)) => y.clone(),
            (None, None) => Val::Int(Integer::from(0)),
        };
        out.push(v);
    }
    Ok(poly_trim(out))
}

fn poly_neg_raw(a: &[Val], span: Span) -> EvalResult<Vec<Val>> {
    let mut out = Vec::with_capacity(a.len());
    for c in a {
        out.push(if poly_is_zero_coeff(c) {
            c.clone()
        } else {
            neg_val(c, span)?
        });
    }
    Ok(out)
}

fn poly_mul_raw(a: &[Val], b: &[Val], ctx: NumCtx, span: Span) -> EvalResult<Vec<Val>> {
    let deg_a = a.len().saturating_sub(1);
    let deg_b = b.len().saturating_sub(1);
    if deg_a + deg_b > MAX_POLY_DEG {
        return Err(Diagnostic::overflow(span, "Polynomial degree exceeds solver cap"));
    }
    let mut out = vec![Val::Int(Integer::from(0)); deg_a + deg_b + 1];
    for (i, ca) in a.iter().enumerate() {
        if poly_is_zero_coeff(ca) {
            continue;
        }
        for (j, cb) in b.iter().enumerate() {
            if poly_is_zero_coeff(cb) {
                continue;
            }
            let prod = mul_vals(ca, cb, ctx, span)?;
            out[i + j] = if poly_is_zero_coeff(&out[i + j]) {
                prod
            } else {
                add_vals(&out[i + j], &prod, ctx, span)?
            };
        }
    }
    Ok(poly_trim(out))
}

fn poly_pow_raw(base: &[Val], exp: u32, ctx: NumCtx, span: Span) -> EvalResult<Vec<Val>> {
    if exp == 0 {
        return Ok(vec![Val::Int(Integer::from(1))]);
    }
    let deg = base.len().saturating_sub(1);
    if (deg as u64) * u64::from(exp) > MAX_POLY_DEG as u64 {
        return Err(Diagnostic::overflow(span, "Polynomial exponent exceeds solver cap"));
    }
    let mut acc = vec![Val::Int(Integer::from(1))];
    let mut cur = base.to_vec();
    let mut e = exp;
    while e > 0 {
        if (e & 1) == 1 {
            acc = poly_mul_raw(&acc, &cur, ctx, span)?;
        }
        e >>= 1;
        if e > 0 {
            cur = poly_mul_raw(&cur, &cur, ctx, span)?;
        }
    }
    Ok(acc)
}

fn poly_eval_horner(coeffs_asc: &[Val], x: &Val, ctx: NumCtx, span: Span) -> EvalResult<Val> {
    let mut acc = Val::Int(Integer::from(0));
    for c in coeffs_asc.iter().rev() {
        acc = if poly_is_zero_coeff(&acc) {
            c.clone()
        } else {
            let t = mul_vals(&acc, x, ctx, span)?;
            if poly_is_zero_coeff(c) { t } else { add_vals(&t, c, ctx, span)? }
        };
    }
    Ok(acc)
}

fn rat_poly_add(a: &RatPoly, b: &RatPoly, ctx: NumCtx, span: Span) -> EvalResult<RatPoly> {
    let a_den_one = a.den.len() == 1 && matches!(&a.den[0], Val::Int(n) if *n == 1);
    let b_den_one = b.den.len() == 1 && matches!(&b.den[0], Val::Int(n) if *n == 1);
    if a_den_one && b_den_one {
        return Ok(RatPoly {
            num: poly_add_raw(&a.num, &b.num, ctx, span)?,
            den: vec![Val::Int(Integer::from(1))],
        });
    }
    let lhs = poly_mul_raw(&a.num, &b.den, ctx, span)?;
    let rhs = poly_mul_raw(&b.num, &a.den, ctx, span)?;
    let num = poly_add_raw(&lhs, &rhs, ctx, span)?;
    let den = poly_mul_raw(&a.den, &b.den, ctx, span)?;
    Ok(RatPoly { num, den })
}

fn rat_poly_mul(a: &RatPoly, b: &RatPoly, ctx: NumCtx, span: Span) -> EvalResult<RatPoly> {
    let num = poly_mul_raw(&a.num, &b.num, ctx, span)?;
    let den = poly_mul_raw(&a.den, &b.den, ctx, span)?;
    Ok(RatPoly { num, den })
}

fn rat_poly_div(a: &RatPoly, b: &RatPoly, ctx: NumCtx, span: Span) -> EvalResult<RatPoly> {
    if b.num.len() == 1 && poly_is_zero_coeff(&b.num[0]) {
        return Err(Diagnostic::div_zero(span));
    }
    let num = poly_mul_raw(&a.num, &b.den, ctx, span)?;
    let den = poly_mul_raw(&a.den, &b.num, ctx, span)?;
    Ok(RatPoly { num, den })
}

impl Engine {
    /// Resolve `(__num-suffix val suffix)` at runtime:
    /// 1. User/lexical variable shadowing (`x = 4; 3x`, `k = 5; 4k`, `f(t) = 2t + 1`)
    /// 2. Dynamic math constants (`2pi`, `2π`, `2e`, `2tau`, `2phi`)
    /// 3. Physical unit attachment (`5ft`, `120V`, `4.7kOhm`, `100nF`, `60mph`, `212°F`, `90°`, custom `defunit`)
    /// 4. Unambiguous bare EE SI suffixes (`4.7k`, `10M`, `22u`/`22μ`, `100n`, `100p`)
    /// 5. Standard symbol lookup fallback (helpful diagnostic if unbound).
    fn resolve_num_suffix(&self, val: Val, suffix: &str, env: usize, span: Span) -> EvalResult<Val> {
        let ctx = self.num_ctx();
        // 1. User session / lexical parameter binding shadows units & SI suffixes!
        if let Some(bound) = self.lookup_user_or_local_env(env, suffix) {
            return mul_vals(&val, &bound, ctx, span);
        }
        // 2. Dynamic math constants (`2pi`, `2π`, `2e`, `2tau`, `2phi`, `2i`)
        if let Some(mc) = self.eval_dynamic_const(suffix) {
            return mul_vals(&val, &mc, ctx, span);
        }
        // 3. Built-in or custom session unit
        if val.is_number()
            && let Ok(pu) = parse_unit_expr_with_custom_and_fx(suffix, &self.custom_units, &self.fx_rates, self.prec, span)
        {
            let mut qty = make_quantity_from_unit(val, &pu, self.prec);
            if suffix == "m"
                && let Val::Qty(ref mut q) = qty
            {
                q.tag = UnitTag::InlineMeterOrMin;
            }
            return Ok(qty);
        }
        // 4. Unambiguous bare EE SI suffixes (`k`, `M`, `u`/`μ`/`µ`, `n`, `p`)
        if val.is_number() {
            match suffix {
                "k" => return mul_vals(&val, &Val::Int(Integer::from(1_000)), ctx, span),
                "M" => return mul_vals(&val, &Val::Int(Integer::from(1_000_000)), ctx, span),
                "u" | "μ" | "µ" => {
                    let f = val.to_float(self.prec).ok_or_else(|| {
                        Diagnostic::type_err(span, "SI suffix requires real magnitude")
                    })?;
                    return Ok(Val::Float(f * Float::with_val(self.prec, 10).pow(-6)));
                }
                "n" => {
                    let f = val.to_float(self.prec).ok_or_else(|| {
                        Diagnostic::type_err(span, "SI suffix requires real magnitude")
                    })?;
                    return Ok(Val::Float(f * Float::with_val(self.prec, 10).pow(-9)));
                }
                "p" => {
                    let f = val.to_float(self.prec).ok_or_else(|| {
                        Diagnostic::type_err(span, "SI suffix requires real magnitude")
                    })?;
                    return Ok(Val::Float(f * Float::with_val(self.prec, 10).pow(-12)));
                }
                _ => {}
            }
        }
        // 5. Fallback to standard symbol resolution
        let sym_val = self.resolve_symbol(env, suffix, span)?;
        mul_vals(&val, &sym_val, ctx, span)
    }

    /// Evaluate compound duration AST `(__duration sign n1 u1 n2 u2 ...)` into an exact Time `Val::Qty`.
    fn eval_compound_duration(&self, rest: &[Expr], span: Span) -> EvalResult<Val> {
        if rest.len() < 5 || !(rest.len() - 1).is_multiple_of(2) {
            return Err(Diagnostic::syntax(span, "Malformed compound duration literal"));
        }
        let sign = match &rest[0].kind {
            ExprKind::Num(s) if s == "-1" => -1i64,
            _ => 1i64,
        };
        let ctx = self.num_ctx();
        let mut total_sec = Val::Int(Integer::from(0));
        let mut last_unit = "s";
        for pair in rest[1..].chunks(2) {
            let ExprKind::Num(num_s) = &pair[0].kind else {
                return Err(Diagnostic::syntax(pair[0].span, "Expected numeric duration component"));
            };
            let ExprKind::Sym(unit_s) = &pair[1].kind else {
                return Err(Diagnostic::syntax(pair[1].span, "Expected unit in duration literal"));
            };
            let v = crate::engine::value::parse_number_literal(num_s, self.prec, pair[0].span)?;
            let pu = parse_unit_expr_with_custom_and_fx(unit_s, &self.custom_units, &self.fx_rates, self.prec, pair[1].span)?;
            let q = make_quantity_from_unit(v, &pu, self.prec);
            let Val::Qty(q_inner) = q else {
                return Err(Diagnostic::dimension(pair[1].span, "Invalid duration unit"));
            };
            total_sec = add_vals(&total_sec, &q_inner.mag, ctx, span)?;
            last_unit = unit_s.as_str();
        }
        if sign < 0 {
            total_sec = neg_val(&total_sec, span)?;
        }
        let disp_pu = parse_unit_expr_with_custom_and_fx(last_unit, &self.custom_units, &self.fx_rates, self.prec, span)?;
        Ok(Val::Qty(Box::new(Quantity {
            mag: Box::new(total_sec),
            dim: DimVec::TIME,
            tag: UnitTag::None,
            disp_scale: disp_pu.scale,
            disp_offset: None,
            disp_ascii: disp_pu.ascii_label,
            disp_pretty: disp_pu.pretty_label,
        })))
    }

    /// Disambiguate equation `solve(lhs = rhs, x [, [lo hi]])` from matrix `(solve A b)`.
    fn is_equation_solve_call(&self, rest: &[Expr], env: usize) -> bool {
        if rest.len() < 2 || rest.len() > 3 {
            return false;
        }
        // Explicitly `lhs = rhs` equation form
        if let ExprKind::List(items) = &rest[0].kind
            && items.len() == 3
            && matches!(&items[0].kind, ExprKind::Sym(s) if s == "=")
        {
            return true;
        }
        // 3-arg form with bracket `[lo hi]` is always equation solve
        if rest.len() == 3 {
            return true;
        }
        // Quoted variable `'x` is always equation solve
        if let ExprKind::Quote(inner) = &rest[1].kind
            && matches!(inner.kind, ExprKind::Sym(_))
        {
            return true;
        }
        // 2-arg `(solve expr x)` without `=`: only treat as equation if `x` is a symbol NOT bound
        // to a vector/matrix/list AND `expr` mentions `x`.
        if let ExprKind::Sym(v) = &rest[1].kind {
            if matches!(
                self.lookup_env(env, v),
                Some(Val::Vec(_) | Val::Matrix(_) | Val::List(_))
            ) {
                return false;
            }
            return expr_mentions_sym(&rest[0], v);
        }
        false
    }

    /// Unified equation solver:
    /// 1. Exact polynomial / rational clearing (linear, quadratic, higher-degree polynomial, rational EE equations)
    /// 2. Auto-bracketing multi-scale Brent + Newton fallback for general nonlinear transcendental equations.
    fn eval_equation_solve(&mut self, rest: &[Expr], env: usize, span: Span) -> EvalResult<Val> {
        let var = match &rest[1].kind {
            ExprKind::Sym(s) => s.clone(),
            ExprKind::Quote(inner) => match &inner.kind {
                ExprKind::Sym(s) => s.clone(),
                _ => return Err(Diagnostic::syntax(rest[1].span, "'solve' variable must be a symbol")),
            },
            _ => return Err(Diagnostic::syntax(rest[1].span, "'solve' variable must be a symbol")),
        };

        // Optional `[lo hi]` bracket
        let bracket: Option<(f64, f64)> = if rest.len() == 3 {
            let bv = self.eval_expr_with_budget(rest[2].clone(), env, PREVIEW_EVAL_STEPS)?;
            let elems = match &bv {
                Val::Vec(xs) | Val::List(xs) if xs.len() == 2 => xs,
                _ => {
                    return Err(Diagnostic::type_err(
                        rest[2].span,
                        "'solve' bracket must be a 2-element vector [lo hi]",
                    ));
                }
            };
            let lo = elems[0]
                .to_float(self.prec)
                .ok_or_else(|| Diagnostic::type_err(rest[2].span, "'solve' bracket bounds must be real"))?
                .to_f64();
            let hi = elems[1]
                .to_float(self.prec)
                .ok_or_else(|| Diagnostic::type_err(rest[2].span, "'solve' bracket bounds must be real"))?
                .to_f64();
            if !lo.is_finite() || !hi.is_finite() || (lo - hi).abs() <= f64::EPSILON {
                return Err(Diagnostic::domain(rest[2].span, "'solve' bracket [lo hi] must be finite with lo != hi"));
            }
            Some(if lo < hi { (lo, hi) } else { (hi, lo) })
        } else {
            None
        };

        // Build residual expression `lhs - rhs`
        let diff_expr = if let ExprKind::List(items) = &rest[0].kind
            && items.len() == 3
            && matches!(&items[0].kind, ExprKind::Sym(s) if s == "=")
        {
            Expr::new(
                ExprKind::List(vec![
                    Expr::new(ExprKind::Sym("-".to_string()), rest[0].span),
                    items[1].clone(),
                    items[2].clone(),
                ]),
                rest[0].span,
            )
        } else {
            rest[0].clone()
        };

        // Phase 1: Exact rational / polynomial extraction & root solving
        if let Some(rp) = self.try_extract_rational_poly(&diff_expr, &var, env, span) {
            let num = poly_trim(rp.num);
            let deg = num.len().saturating_sub(1);
            if deg == 0 {
                return Err(Diagnostic::domain(
                    span,
                    format!("Equation has no unique solution for '{var}'"),
                ));
            }
            let ctx = self.num_ctx();
            let raw_roots: Vec<Val> = if deg == 1 {
                // Linear exact solve (also works seamlessly with dimensional quantities!)
                let neg_b = neg_val(&num[0], span)?;
                vec![div_vals(&neg_b, &num[1], ctx, span)?]
            } else {
                let mut desc = num;
                desc.reverse();
                poly_roots(&desc, ctx, span)?
            };

            // Filter out poles where denominator Q(root) == 0, and apply optional [lo hi] bracket
            let mut valid_roots: Vec<Val> = Vec::with_capacity(raw_roots.len());
            for r in raw_roots {
                if rp.den.len() > 1
                    && let Ok(q_val) = poly_eval_horner(&rp.den, &r, ctx, span)
                    && poly_is_zero_coeff(&q_val)
                {
                    continue;
                }
                if let Some((lo, hi)) = bracket {
                    let Some(rf) = r.to_float(self.prec.min(64)) else {
                        continue;
                    };
                    let rv = rf.to_f64();
                    let pad = 1e-9 * (hi - lo).abs().max(1.0);
                    if !rv.is_finite() || rv < lo - pad || rv > hi + pad {
                        continue;
                    }
                }
                valid_roots.push(r);
            }
            if valid_roots.is_empty() {
                return Err(Diagnostic::convergence(
                    span,
                    format!("No solution found for '{var}' in the specified domain"),
                ));
            }
            if valid_roots.len() == 1 {
                return Ok(valid_roots.pop().unwrap());
            }
            return Ok(Val::Vec(valid_roots));
        }

        // Phase 2: General nonlinear equation solver (auto-bracketing multi-scale Brent + Newton)
        self.solve_nonlinear_numeric(&diff_expr, &var, env, bracket, span)
    }

    /// Iteratively extract `expr` as a rational univariate function `P(var) / Q(var)` (zero recursion).
    fn try_extract_rational_poly(
        &mut self,
        root: &Expr,
        var: &str,
        env: usize,
        span: Span,
    ) -> Option<RatPoly> {
        enum Task<'a> {
            Visit(&'a Expr),
            Add(usize),
            Sub(usize),
            Mul(usize),
            Par(usize),
            Div,
            Pow(i32),
        }
        let ctx = self.num_ctx();
        let mut tasks = vec![Task::Visit(root)];
        let mut stack: Vec<RatPoly> = Vec::new();
        let mut steps = 0usize;

        while let Some(task) = tasks.pop() {
            steps += 1;
            if steps > 2_048 {
                return None;
            }
            match task {
                Task::Visit(e) => {
                    if !expr_mentions_sym(e, var) {
                        let val = self.eval_expr_with_budget(e.clone(), env, PREVIEW_EVAL_STEPS).ok()?;
                        if !val.is_number() && !matches!(val, Val::Qty(_)) {
                            return None;
                        }
                        stack.push(RatPoly::constant(val));
                        continue;
                    }
                    match &e.kind {
                        ExprKind::Sym(s) if s == var => stack.push(RatPoly::var_x()),
                        ExprKind::List(items) if !items.is_empty() => {
                            let ExprKind::Sym(op) = &items[0].kind else {
                                return None;
                            };
                            let args = &items[1..];
                            match op.as_str() {
                                "__num-suffix" if args.len() == 2 => {
                                    if matches!(&args[1].kind, ExprKind::Sym(s) if s == var) {
                                        let coeff = self
                                            .eval_expr_with_budget(args[0].clone(), env, PREVIEW_EVAL_STEPS)
                                            .ok()?;
                                        stack.push(RatPoly {
                                            num: vec![Val::Int(Integer::from(0)), coeff],
                                            den: vec![Val::Int(Integer::from(1))],
                                        });
                                    } else {
                                        return None;
                                    }
                                }
                                "__num-unit-or-math" if args.len() == 3 => {
                                    tasks.push(Task::Visit(&args[2]));
                                }
                                "+" if !args.is_empty() => {
                                    tasks.push(Task::Add(args.len()));
                                    for a in args.iter().rev() {
                                        tasks.push(Task::Visit(a));
                                    }
                                }
                                "-" if !args.is_empty() => {
                                    tasks.push(Task::Sub(args.len()));
                                    for a in args.iter().rev() {
                                        tasks.push(Task::Visit(a));
                                    }
                                }
                                "*" if !args.is_empty() => {
                                    tasks.push(Task::Mul(args.len()));
                                    for a in args.iter().rev() {
                                        tasks.push(Task::Visit(a));
                                    }
                                }
                                "par" if !args.is_empty() => {
                                    tasks.push(Task::Par(args.len()));
                                    for a in args.iter().rev() {
                                        tasks.push(Task::Visit(a));
                                    }
                                }
                                "/" if args.len() == 2 => {
                                    tasks.push(Task::Div);
                                    tasks.push(Task::Visit(&args[1]));
                                    tasks.push(Task::Visit(&args[0]));
                                }
                                "expt" | "^" | "pow" if args.len() == 2 => {
                                    if expr_mentions_sym(&args[1], var) {
                                        return None;
                                    }
                                    let ev = self
                                        .eval_expr_with_budget(args[1].clone(), env, PREVIEW_EVAL_STEPS)
                                        .ok()?;
                                    let exp_i = ev.as_i64().and_then(|x| i32::try_from(x).ok())?;
                                    if exp_i.unsigned_abs() > MAX_POLY_DEG as u32 {
                                        return None;
                                    }
                                    tasks.push(Task::Pow(exp_i));
                                    tasks.push(Task::Visit(&args[0]));
                                }
                                _ => return None,
                            }
                        }
                        _ => return None,
                    }
                }
                Task::Add(n) => {
                    let start = stack.len().checked_sub(n)?;
                    let elems: Vec<RatPoly> = stack.drain(start..).collect();
                    let mut acc = elems[0].clone();
                    for item in elems.iter().skip(1) {
                        acc = rat_poly_add(&acc, item, ctx, span).ok()?;
                    }
                    stack.push(acc);
                }
                Task::Sub(n) => {
                    let start = stack.len().checked_sub(n)?;
                    let elems: Vec<RatPoly> = stack.drain(start..).collect();
                    if elems.len() == 1 {
                        let neg_num = poly_neg_raw(&elems[0].num, span).ok()?;
                        stack.push(RatPoly { num: neg_num, den: elems[0].den.clone() });
                    } else {
                        let mut acc = elems[0].clone();
                        for item in elems.iter().skip(1) {
                            let neg_item = RatPoly {
                                num: poly_neg_raw(&item.num, span).ok()?,
                                den: item.den.clone(),
                            };
                            acc = rat_poly_add(&acc, &neg_item, ctx, span).ok()?;
                        }
                        stack.push(acc);
                    }
                }
                Task::Mul(n) => {
                    let start = stack.len().checked_sub(n)?;
                    let elems: Vec<RatPoly> = stack.drain(start..).collect();
                    let mut acc = elems[0].clone();
                    for item in elems.iter().skip(1) {
                        acc = rat_poly_mul(&acc, item, ctx, span).ok()?;
                    }
                    stack.push(acc);
                }
                Task::Par(n) => {
                    let start = stack.len().checked_sub(n)?;
                    let elems: Vec<RatPoly> = stack.drain(start..).collect();
                    let mut acc = elems[0].clone();
                    for item in elems.iter().skip(1) {
                        let prod = rat_poly_mul(&acc, item, ctx, span).ok()?;
                        let sum = rat_poly_add(&acc, item, ctx, span).ok()?;
                        acc = rat_poly_div(&prod, &sum, ctx, span).ok()?;
                    }
                    stack.push(acc);
                }
                Task::Div => {
                    let rhs = stack.pop()?;
                    let lhs = stack.pop()?;
                    stack.push(rat_poly_div(&lhs, &rhs, ctx, span).ok()?);
                }
                Task::Pow(exp_i) => {
                    let base = stack.pop()?;
                    let res = if exp_i >= 0 {
                        let p = exp_i as u32;
                        RatPoly {
                            num: poly_pow_raw(&base.num, p, ctx, span).ok()?,
                            den: poly_pow_raw(&base.den, p, ctx, span).ok()?,
                        }
                    } else {
                        let p = exp_i.unsigned_abs();
                        RatPoly {
                            num: poly_pow_raw(&base.den, p, ctx, span).ok()?,
                            den: poly_pow_raw(&base.num, p, ctx, span).ok()?,
                        }
                    };
                    stack.push(res);
                }
            }
        }
        if stack.len() == 1 { stack.pop() } else { None }
    }

    /// Bounded multi-scale auto-bracketing + full-precision Brent + damped Newton fallback
    /// for general nonlinear equations `diff_expr(var) = 0`.
    fn solve_nonlinear_numeric(
        &mut self,
        diff_expr: &Expr,
        var: &str,
        env: usize,
        bracket: Option<(f64, f64)>,
        span: Span,
    ) -> EvalResult<Val> {
        const MAX_ROOTS: usize = 16;

        let overlay_mark = self.envs.len();
        let overlay_env = self.alloc_env(env);
        let prev_ro = self.read_only_preview;
        self.read_only_preview = true;

        // Build probe grid (strictly bounded)
        let mut grid: Vec<f64> = Vec::with_capacity(200);
        if let Some((lo, hi)) = bracket {
            let n = 64usize;
            for i in 0..=n {
                grid.push(lo + (hi - lo) * (i as f64) / (n as f64));
            }
        } else {
            grid.push(0.0);
            for exp in -12..=-1 {
                let v = 10.0_f64.powi(exp);
                grid.push(v);
                grid.push(-v);
            }
            for k in -40..=40 {
                if k != 0 {
                    grid.push(f64::from(k) * 0.25);
                }
            }
            for &v in &[15.0, 20.0, 30.0, 50.0, 100.0, 300.0, 1000.0, 1e4, 1e6, 1e9] {
                grid.push(v);
                grid.push(-v);
            }
            grid.sort_by(f64::total_cmp);
            grid.dedup();
        }

        // Fast 64-bit scan to find brackets
        let saved_prec = self.prec;
        self.prec = saved_prec.min(64);
        let mut fvals: Vec<f64> = Vec::with_capacity(grid.len());
        self.envs[overlay_env]
            .frame_mut()
            .bindings
            .insert(var.to_string(), Val::Float(Float::with_val(self.prec, 0.0)));
        for &x in &grid {
            if let Some(binding) = self.envs[overlay_env].frame_mut().bindings.get_mut(var) {
                *binding = Val::Float(Float::with_val(self.prec, x));
            }
            let y = match self.eval_expr_with_budget(diff_expr.clone(), overlay_env, PREVIEW_EVAL_STEPS) {
                Ok(v) => val_to_sample_f64(&v, self.prec),
                Err(_) => f64::NAN,
            };
            self.envs.truncate(overlay_env + 1);
            fvals.push(if y.is_finite() { y } else { f64::NAN });
        }
        self.prec = saved_prec;

        let mut candidates: Vec<(f64, f64)> = Vec::new();
        let mut exact_hits: Vec<f64> = Vec::new();
        for i in 0..grid.len() {
            if fvals[i].is_finite() && fvals[i].abs() <= 1e-13 {
                exact_hits.push(grid[i]);
            }
            if i + 1 < grid.len()
                && fvals[i].is_finite()
                && fvals[i + 1].is_finite()
                && ((fvals[i] < 0.0 && fvals[i + 1] > 0.0) || (fvals[i] > 0.0 && fvals[i + 1] < 0.0))
            {
                candidates.push((grid[i], grid[i + 1]));
            }
        }
        // Prioritize brackets closest to 0 if there are many (e.g. periodic trig equations)
        candidates.sort_by(|a, b| {
            let ma = f64::midpoint(a.0, a.1).abs();
            let mb = f64::midpoint(b.0, b.1).abs();
            ma.total_cmp(&mb)
        });
        candidates.truncate(MAX_ROOTS);

        let tol_digits = (self.display_digits.min(36) + 4) as i32;
        let tol = Float::with_val(self.prec, 10).pow(-tol_digits);
        let mut roots: Vec<Float> = Vec::new();

        for x0 in exact_hits {
            let xf = Float::with_val(self.prec, x0);
            if !roots.iter().any(|r| (Float::with_val(self.prec, r - &xf)).abs() < 1e-9) {
                roots.push(xf);
            }
        }

        // Full-precision Brent refinement on each sign-change bracket
        for (a0, b0) in candidates {
            if roots.len() >= MAX_ROOTS {
                break;
            }
            if let Some(r) = self.brent_refine_expr(diff_expr, var, overlay_env, a0, b0, &tol)
                && !roots.iter().any(|e| (Float::with_val(self.prec, e - &r)).abs() < 1e-9)
            {
                roots.push(r);
            }
        }

        // Fallback: damped Newton-Raphson for even-multiplicity tangent roots (e.g. `1 - cos(x) = 0`)
        if roots.is_empty() {
            let seeds: Vec<f64> = if let Some((lo, hi)) = bracket {
                vec![f64::midpoint(lo, hi), lo + 0.25 * (hi - lo), lo + 0.75 * (hi - lo)]
            } else {
                vec![0.0, 1.0, -1.0, 0.5, -0.5, 2.0, 10.0]
            };
            for seed in seeds {
                if let Some(r) = self.newton_refine_expr(diff_expr, var, overlay_env, seed, &tol) {
                    let rf = r.to_f64();
                    let in_bracket = bracket.is_none_or(|(lo, hi)| rf >= lo - 1e-9 && rf <= hi + 1e-9);
                    if in_bracket && !roots.iter().any(|e| (Float::with_val(self.prec, e - &r)).abs() < 1e-9) {
                        roots.push(r);
                        break;
                    }
                }
            }
        }

        self.read_only_preview = prev_ro;
        self.envs.truncate(overlay_mark);

        if roots.is_empty() {
            return Err(Diagnostic::convergence(
                span,
                format!("No real solution found for '{var}' (try passing a bracket [lo hi])"),
            ));
        }
        roots.sort_by(|a, b| a.partial_cmp(b).unwrap_or(Ordering::Equal));
        if roots.len() == 1 {
            Ok(Val::Float(roots.pop().unwrap()))
        } else {
            Ok(Val::Vec(roots.into_iter().map(Val::Float).collect()))
        }
    }

    fn eval_residual_float(&mut self, expr: &Expr, var: &str, overlay_env: usize, x: &Float) -> Option<Float> {
        let bindings = &mut self.envs[overlay_env].frame_mut().bindings;
        if let Some(slot) = bindings.get_mut(var) {
            *slot = Val::Float(x.clone());
        } else {
            bindings.insert(var.to_string(), Val::Float(x.clone()));
        }
        let res = match self.eval_expr_with_budget(expr.clone(), overlay_env, PREVIEW_EVAL_STEPS) {
            Ok(val) => match val {
                Val::Qty(q) => quantity_display_magnitude(&q, self.prec).to_float(self.prec),
                other => other.to_float(self.prec),
            },
            Err(_) => None,
        };
        self.envs.truncate(overlay_env + 1);
        res.filter(Float::is_finite)
    }

    fn brent_refine_expr(
        &mut self,
        expr: &Expr,
        var: &str,
        overlay_env: usize,
        a0: f64,
        b0: f64,
        tol: &Float,
    ) -> Option<Float> {
        let prec = self.prec;
        let mut a = Float::with_val(prec, a0);
        let mut b = Float::with_val(prec, b0);
        let mut fa = self.eval_residual_float(expr, var, overlay_env, &a)?;
        let mut fb = self.eval_residual_float(expr, var, overlay_env, &b)?;
        let edge_scale = fa.clone().abs().min(&fb.clone().abs()).max(&Float::with_val(prec, 1));
        if fa.is_zero() {
            return Some(a);
        }
        if fb.is_zero() {
            return Some(b);
        }
        if fa.is_sign_negative() == fb.is_sign_negative() {
            return None;
        }
        let mut c = b.clone();
        let mut fc = fb.clone();
        let mut d = Float::with_val(prec, &b - &a);
        let mut e = d.clone();

        for _ in 0..MAX_BRENT_ITERS {
            if (fb > 0 && fc > 0) || (fb < 0 && fc < 0) {
                c = a.clone();
                fc = fa.clone();
                d = Float::with_val(prec, &b - &a);
                e = d.clone();
            }
            if fc.clone().abs() < fb.clone().abs() {
                a = b.clone();
                b = c.clone();
                c = a.clone();
                fa = fb.clone();
                fb = fc.clone();
                fc = fa.clone();
            }
            let tol1 = Float::with_val(prec, tol) * Float::with_val(prec, 2) * b.clone().abs().max(&Float::with_val(prec, 1));
            let xm: Float = Float::with_val(prec, &c - &b) / 2;
            if xm.clone().abs() <= tol1 || fb.clone().abs() <= *tol {
                break;
            }
            if e.clone().abs() >= tol1 && fa.clone().abs() > fb.clone().abs() {
                let s = Float::with_val(prec, &fb / &fa);
                let (mut p, mut q) = if a == c {
                    let p = Float::with_val(prec, 2) * &xm * &s;
                    let q = Float::with_val(prec, 1) - &s;
                    (p, q)
                } else {
                    let q1 = Float::with_val(prec, &fa / &fc);
                    let r1 = Float::with_val(prec, &fb / &fc);
                    let p = &s
                        * (Float::with_val(prec, 2) * &xm * &q1 * (Float::with_val(prec, &q1 - &r1))
                            - (Float::with_val(prec, &b - &a)) * (Float::with_val(prec, &r1 - 1)));
                    let q = (Float::with_val(prec, &q1 - 1))
                        * (Float::with_val(prec, &r1 - 1))
                        * (Float::with_val(prec, &s - 1));
                    (p, q)
                };
                if p > 0 {
                    q = -q;
                } else {
                    p = -p;
                }
                let cond1 = Float::with_val(prec, 2) * &p
                    < Float::with_val(prec, 3) * &xm * &q - (Float::with_val(prec, &tol1 * &q)).abs();
                let cond2 = Float::with_val(prec, 2) * &p < (Float::with_val(prec, &e * &q)).abs();
                if cond1 && cond2 && !q.is_zero() {
                    e = d.clone();
                    d = p / q;
                } else {
                    d = xm.clone();
                    e = d.clone();
                }
            } else {
                d = xm.clone();
                e = d.clone();
            }
            a = b.clone();
            fa = fb.clone();
            if d.clone().abs() > tol1 {
                b += &d;
            } else if xm > 0 {
                b += &tol1;
            } else {
                b -= &tol1;
            }
            fb = self.eval_residual_float(expr, var, overlay_env, &b)?;
        }

        // Pole guard: reject vertical asymptote discontinuities where residual stays large
        let res_abs = fb.abs();
        if res_abs > Float::with_val(prec, 1e-6) * edge_scale || res_abs > Float::with_val(prec, 1e-5) {
            return None;
        }
        Some(b)
    }

    fn newton_refine_expr(
        &mut self,
        expr: &Expr,
        var: &str,
        overlay_env: usize,
        x0: f64,
        tol: &Float,
    ) -> Option<Float> {
        let prec = self.prec;
        let mut x = Float::with_val(prec, x0);
        for _ in 0..MAX_NEWTON_ITERS {
            let fx = self.eval_residual_float(expr, var, overlay_env, &x)?;
            if fx.clone().abs() <= *tol {
                return Some(x);
            }
            let h = Float::with_val(prec, 1e-7) * x.clone().abs().max(&Float::with_val(prec, 1));
            let fp = self.eval_residual_float(expr, var, overlay_env, &(Float::with_val(prec, &x + &h)))?;
            let fm = self.eval_residual_float(expr, var, overlay_env, &(Float::with_val(prec, &x - &h)))?;
            let df = (fp - fm) / (Float::with_val(prec, 2) * &h);
            if df.is_zero() || !df.is_finite() {
                return None;
            }
            let step = &fx / &df;
            x -= &step;
            if step.abs() <= Float::with_val(prec, tol) * x.clone().abs().max(&Float::with_val(prec, 1)) {
                let f_final = self.eval_residual_float(expr, var, overlay_env, &x)?;
                if f_final.abs() <= Float::with_val(prec, 1e-8) {
                    return Some(x);
                }
                return None;
            }
        }
        None
    }

    // -----------------------------------------------------------------------
    // Block Subtotal (`subtotal`) Tracking
    // -----------------------------------------------------------------------

    fn record_block_result(&mut self, val: &Val) {
        if val.is_number() || matches!(val, Val::Qty(_)) {
            if self.block_results.len() >= 4096 {
                self.block_results.remove(0);
            }
            self.block_results.push(val.clone());
        }
    }

    fn eval_block_subtotal(&self, span: Span) -> EvalResult<Val> {
        let Some(last) = self.block_results.last() else {
            return Ok(Val::Int(Integer::from(0)));
        };
        let ctx = self.num_ctx();
        if let Val::Qty(last_q) = last {
            let target_dim = last_q.dim;
            let mut acc: Option<Val> = None;
            for v in &self.block_results {
                if let Val::Qty(q) = v
                    && q.dim == target_dim
                {
                    acc = Some(match acc {
                        None => v.clone(),
                        Some(cur) => add_vals(&cur, v, ctx, span)?,
                    });
                }
            }
            Ok(acc.unwrap_or_else(|| Val::Int(Integer::from(0))))
        } else {
            let mut acc: Option<Val> = None;
            for v in &self.block_results {
                if v.is_number() {
                    acc = Some(match acc {
                        None => v.clone(),
                        Some(cur) => add_vals(&cur, v, ctx, span)?,
                    });
                }
            }
            Ok(acc.unwrap_or_else(|| Val::Int(Integer::from(0))))
        }
    }

    // -----------------------------------------------------------------------
    // Simultaneous Systems of Equations (`solve([eq1, eq2, ...], [x, y, ...])`)
    // -----------------------------------------------------------------------

    fn is_system_solve_call(rest: &[Expr]) -> bool {
        if rest.len() < 2 || rest.len() > 3 {
            return false;
        }
        let ExprKind::EvalVec(eqs) = &rest[0].kind else {
            return false;
        };
        let ExprKind::EvalVec(vars) = &rest[1].kind else {
            return false;
        };
        if eqs.is_empty() || eqs.len() != vars.len() {
            return false;
        }
        let all_var_syms = vars.iter().all(|v| match &v.kind {
            ExprKind::Sym(_) => true,
            ExprKind::Quote(inner) => matches!(inner.kind, ExprKind::Sym(_)),
            _ => false,
        });
        if !all_var_syms {
            return false;
        }
        let has_eq_sign = eqs.iter().any(|e| {
            matches!(
                &e.kind,
                ExprKind::List(xs) if xs.len() == 3 && matches!(&xs[0].kind, ExprKind::Sym(s) if s == "=")
            )
        });
        if has_eq_sign {
            return true;
        }
        vars.iter().any(|v| {
            let name = match &v.kind {
                ExprKind::Sym(s) => s.as_str(),
                ExprKind::Quote(inner) => match &inner.kind {
                    ExprKind::Sym(s) => s.as_str(),
                    _ => return false,
                },
                _ => return false,
            };
            eqs.iter().any(|eq| expr_mentions_sym(eq, name))
        })
    }

    fn eval_system_solve(&mut self, rest: &[Expr], env: usize, span: Span) -> EvalResult<Val> {
        const MAX_SYS_VARS: usize = 16;

        let ExprKind::EvalVec(eq_exprs) = &rest[0].kind else {
            return Err(Diagnostic::type_err(rest[0].span, "'solve' system expects a vector of equations"));
        };
        let ExprKind::EvalVec(var_exprs) = &rest[1].kind else {
            return Err(Diagnostic::type_err(rest[1].span, "'solve' system expects a vector of variables"));
        };
        let n = eq_exprs.len();
        if n == 0 || n != var_exprs.len() {
            return Err(Diagnostic::shape(span, "'solve' system requires equal number of equations and variables"));
        }
        if n > MAX_SYS_VARS {
            return Err(Diagnostic::overflow(
                span,
                format!("'solve' system supports at most {MAX_SYS_VARS} variables"),
            ));
        }

        let mut vars: Vec<String> = Vec::with_capacity(n);
        for ve in var_exprs {
            let name = match &ve.kind {
                ExprKind::Sym(s) => s.clone(),
                ExprKind::Quote(inner) => match &inner.kind {
                    ExprKind::Sym(s) => s.clone(),
                    _ => return Err(Diagnostic::syntax(ve.span, "'solve' variable must be a symbol")),
                },
                _ => return Err(Diagnostic::syntax(ve.span, "'solve' variable must be a symbol")),
            };
            if vars.contains(&name) {
                return Err(Diagnostic::syntax(ve.span, format!("Duplicate variable '{name}' in 'solve'")));
            }
            vars.push(name);
        }

        // Optional 3rd arg: initial guess vector `[x0, y0, ...]`
        let custom_guess: Option<Vec<f64>> = if rest.len() == 3 {
            let gv = self.eval_expr_with_budget(rest[2].clone(), env, PREVIEW_EVAL_STEPS)?;
            let elems = match &gv {
                Val::Vec(xs) | Val::List(xs) if xs.len() == n => xs,
                _ => {
                    return Err(Diagnostic::shape(
                        rest[2].span,
                        format!("'solve' initial guess must be a {n}-element vector"),
                    ));
                }
            };
            let mut g = Vec::with_capacity(n);
            for el in elems {
                let f = el
                    .to_float(self.prec)
                    .ok_or_else(|| Diagnostic::type_err(rest[2].span, "'solve' initial guess must be real"))?
                    .to_f64();
                if !f.is_finite() {
                    return Err(Diagnostic::domain(rest[2].span, "'solve' initial guess must be finite"));
                }
                g.push(f);
            }
            Some(g)
        } else {
            None
        };

        // Build residual expressions `lhs - rhs`
        let mut residuals: Vec<Expr> = Vec::with_capacity(n);
        for eq in eq_exprs {
            if let ExprKind::List(items) = &eq.kind
                && items.len() == 3
                && matches!(&items[0].kind, ExprKind::Sym(s) if s == "=")
            {
                residuals.push(Expr::new(
                    ExprKind::List(vec![
                        Expr::new(ExprKind::Sym("-".to_string()), eq.span),
                        items[1].clone(),
                        items[2].clone(),
                    ]),
                    eq.span,
                ));
            } else {
                residuals.push(eq.clone());
            }
        }

        // Phase 1: Exact affine-linear extraction -> exact rational `linalg::solve_vec(A, b)`
        let mut linear_rows: Vec<(Vec<Val>, Val)> = Vec::with_capacity(n);
        let mut all_linear = true;
        for res_e in &residuals {
            if let Some(af) = self.try_extract_affine_form(res_e, &vars, env, span) {
                linear_rows.push(af);
            } else {
                all_linear = false;
                break;
            }
        }
        if all_linear {
            let mut a_data = Vec::with_capacity(n * n);
            let mut b_vec = Vec::with_capacity(n);
            for (coeffs, constant) in linear_rows {
                a_data.extend(coeffs);
                b_vec.push(neg_val(&constant, span)?);
            }
            let a_mat = MatrixVal { rows: n, cols: n, data: a_data };
            let sol = crate::engine::linalg::solve_vec(&a_mat, &b_vec, self.num_ctx(), span)?;
            return Ok(Val::Vec(sol));
        }

        // Phase 2: Damped multi-D Newton-Raphson with finite-difference Jacobian
        self.solve_nonlinear_system_newton(&residuals, &vars, env, custom_guess, span)
    }

    /// Iteratively extract `expr` as an affine linear form `sum_j c_j * vars[j] + constant` (zero recursion).
    fn try_extract_affine_form(
        &mut self,
        root: &Expr,
        vars: &[String],
        env: usize,
        span: Span,
    ) -> Option<(Vec<Val>, Val)> {
        enum Task<'a> {
            Visit(&'a Expr),
            Add(usize),
            Sub(usize),
            Mul(usize),
            Div,
            Pow(i32),
        }

        let n = vars.len();
        let ctx = self.num_ctx();
        let zero_coeffs = || vec![Val::Int(Integer::from(0)); n];
        let is_const = |coeffs: &[Val]| coeffs.iter().all(poly_is_zero_coeff);

        let mut tasks = vec![Task::Visit(root)];
        let mut stack: Vec<(Vec<Val>, Val)> = Vec::new();
        let mut steps = 0usize;

        while let Some(task) = tasks.pop() {
            steps += 1;
            if steps > 2_048 {
                return None;
            }
            match task {
                Task::Visit(e) => {
                    let mentions_any = vars.iter().any(|v| expr_mentions_sym(e, v));
                    if !mentions_any {
                        let val = self.eval_expr_with_budget(e.clone(), env, PREVIEW_EVAL_STEPS).ok()?;
                        if !val.is_number() {
                            return None;
                        }
                        stack.push((zero_coeffs(), val));
                        continue;
                    }
                    match &e.kind {
                        ExprKind::Sym(s) => {
                            let idx = vars.iter().position(|v| v == s)?;
                            let mut c = zero_coeffs();
                            c[idx] = Val::Int(Integer::from(1));
                            stack.push((c, Val::Int(Integer::from(0))));
                        }
                        ExprKind::List(items) if !items.is_empty() => {
                            let ExprKind::Sym(op) = &items[0].kind else {
                                return None;
                            };
                            let args = &items[1..];
                            match op.as_str() {
                                "__num-suffix" if args.len() == 2 => {
                                    let ExprKind::Sym(s) = &args[1].kind else {
                                        return None;
                                    };
                                    let idx = vars.iter().position(|v| v == s)?;
                                    let coeff = self
                                        .eval_expr_with_budget(args[0].clone(), env, PREVIEW_EVAL_STEPS)
                                        .ok()?;
                                    if !coeff.is_number() {
                                        return None;
                                    }
                                    let mut c = zero_coeffs();
                                    c[idx] = coeff;
                                    stack.push((c, Val::Int(Integer::from(0))));
                                }
                                "__num-unit-or-math" if args.len() == 3 => {
                                    tasks.push(Task::Visit(&args[2]));
                                }
                                "+" if !args.is_empty() => {
                                    tasks.push(Task::Add(args.len()));
                                    for a in args.iter().rev() {
                                        tasks.push(Task::Visit(a));
                                    }
                                }
                                "-" if !args.is_empty() => {
                                    tasks.push(Task::Sub(args.len()));
                                    for a in args.iter().rev() {
                                        tasks.push(Task::Visit(a));
                                    }
                                }
                                "*" if !args.is_empty() => {
                                    tasks.push(Task::Mul(args.len()));
                                    for a in args.iter().rev() {
                                        tasks.push(Task::Visit(a));
                                    }
                                }
                                "/" if args.len() == 2 => {
                                    tasks.push(Task::Div);
                                    tasks.push(Task::Visit(&args[1]));
                                    tasks.push(Task::Visit(&args[0]));
                                }
                                "expt" | "^" | "pow" if args.len() == 2 => {
                                    if vars.iter().any(|v| expr_mentions_sym(&args[1], v)) {
                                        return None;
                                    }
                                    let ev = self
                                        .eval_expr_with_budget(args[1].clone(), env, PREVIEW_EVAL_STEPS)
                                        .ok()?;
                                    let exp_i = ev.as_i64().and_then(|x| i32::try_from(x).ok())?;
                                    if exp_i != 0 && exp_i != 1 {
                                        return None;
                                    }
                                    tasks.push(Task::Pow(exp_i));
                                    tasks.push(Task::Visit(&args[0]));
                                }
                                _ => return None,
                            }
                        }
                        _ => return None,
                    }
                }
                Task::Add(k) => {
                    let start = stack.len().checked_sub(k)?;
                    let elems: Vec<(Vec<Val>, Val)> = stack.drain(start..).collect();
                    let mut c = zero_coeffs();
                    let mut b = Val::Int(Integer::from(0));
                    for (ec, eb) in elems {
                        for j in 0..n {
                            if !poly_is_zero_coeff(&ec[j]) {
                                c[j] = add_vals(&c[j], &ec[j], ctx, span).ok()?;
                            }
                        }
                        if !poly_is_zero_coeff(&eb) {
                            b = add_vals(&b, &eb, ctx, span).ok()?;
                        }
                    }
                    stack.push((c, b));
                }
                Task::Sub(k) => {
                    let start = stack.len().checked_sub(k)?;
                    let elems: Vec<(Vec<Val>, Val)> = stack.drain(start..).collect();
                    if elems.len() == 1 {
                        let (mut c, b) = elems.into_iter().next()?;
                        for cj in &mut c {
                            if !poly_is_zero_coeff(cj) {
                                *cj = neg_val(cj, span).ok()?;
                            }
                        }
                        let nb = neg_val(&b, span).ok()?;
                        stack.push((c, nb));
                    } else {
                        let mut iter = elems.into_iter();
                        let (mut c, mut b) = iter.next()?;
                        for (ec, eb) in iter {
                            for j in 0..n {
                                if !poly_is_zero_coeff(&ec[j]) {
                                    c[j] = sub_vals(&c[j], &ec[j], ctx, span).ok()?;
                                }
                            }
                            if !poly_is_zero_coeff(&eb) {
                                b = sub_vals(&b, &eb, ctx, span).ok()?;
                            }
                        }
                        stack.push((c, b));
                    }
                }
                Task::Mul(k) => {
                    let start = stack.len().checked_sub(k)?;
                    let elems: Vec<(Vec<Val>, Val)> = stack.drain(start..).collect();
                    let mut iter = elems.into_iter();
                    let (mut c, mut b) = iter.next()?;
                    for (ec, eb) in iter {
                        if is_const(&c) {
                            let scale = b.clone();
                            c = ec
                                .into_iter()
                                .map(|v| mul_vals(&scale, &v, ctx, span))
                                .collect::<EvalResult<Vec<Val>>>()
                                .ok()?;
                            b = mul_vals(&scale, &eb, ctx, span).ok()?;
                        } else if is_const(&ec) {
                            let scale = eb;
                            for cj in &mut c {
                                *cj = mul_vals(cj, &scale, ctx, span).ok()?;
                            }
                            b = mul_vals(&b, &scale, ctx, span).ok()?;
                        } else {
                            // Product of two variable terms -> nonlinear!
                            return None;
                        }
                    }
                    stack.push((c, b));
                }
                Task::Div => {
                    let (dc, db) = stack.pop()?;
                    let (mut nc, nb) = stack.pop()?;
                    if !is_const(&dc) || poly_is_zero_coeff(&db) {
                        return None;
                    }
                    for cj in &mut nc {
                        *cj = div_vals(cj, &db, ctx, span).ok()?;
                    }
                    let new_b = div_vals(&nb, &db, ctx, span).ok()?;
                    stack.push((nc, new_b));
                }
                Task::Pow(exp_i) => {
                    let (bc, bb) = stack.pop()?;
                    if exp_i == 0 {
                        stack.push((zero_coeffs(), Val::Int(Integer::from(1))));
                    } else {
                        stack.push((bc, bb));
                    }
                }
            }
        }
        if stack.len() == 1 { stack.pop() } else { None }
    }

    fn solve_nonlinear_system_newton(
        &mut self,
        residuals: &[Expr],
        vars: &[String],
        env: usize,
        custom_guess: Option<Vec<f64>>,
        span: Span,
    ) -> EvalResult<Val> {
        const MAX_ITERS: usize = 60;
        const MAX_LS_STEPS: usize = 12;

        let n = vars.len();
        let overlay_mark = self.envs.len();
        let overlay_env = self.alloc_env(env);
        let prev_ro = self.read_only_preview;
        let saved_prec = self.prec;
        self.read_only_preview = true;
        self.prec = saved_prec.min(64);

        // Pre-insert all variable keys once so evaluations update slots in-place without reallocating.
        for v in vars {
            self.envs[overlay_env]
                .frame_mut()
                .bindings
                .insert(v.clone(), Val::Float(Float::with_val(self.prec, 0.0)));
        }

        let eval_f = |eng: &mut Self, x: &[f64]| -> Option<Vec<f64>> {
            for (v, &xv) in vars.iter().zip(x.iter()) {
                if !xv.is_finite() {
                    return None;
                }
                if let Some(slot) = eng.envs[overlay_env].frame_mut().bindings.get_mut(v) {
                    *slot = Val::Float(Float::with_val(eng.prec, xv));
                }
            }
            let mut f = Vec::with_capacity(n);
            for expr in residuals {
                let val = eng
                    .eval_expr_with_budget(expr.clone(), overlay_env, PREVIEW_EVAL_STEPS)
                    .ok()?;
                eng.envs.truncate(overlay_env + 1);
                let y = val_to_sample_f64(&val, eng.prec);
                if !y.is_finite() {
                    return None;
                }
                f.push(y);
            }
            Some(f)
        };

        let mut seeds: Vec<Vec<f64>> = Vec::with_capacity(8);
        if let Some(g) = custom_guess {
            seeds.push(g);
        } else {
            seeds.push((0..n).map(|i| 2.0 - 0.5 * (i as f64)).collect());
            seeds.push(vec![1.0; n]);
            seeds.push((0..n).map(|i| if i % 2 == 0 { 1.0 } else { -1.0 }).collect());
            seeds.push((0..n).map(|i| -1.0 - 0.5 * (i as f64)).collect());
            seeds.push((0..n).map(|i| 0.5 + 0.25 * (i as f64)).collect());
            seeds.push((0..n).map(|i| 5.0 - (i as f64)).collect());
            seeds.push(vec![0.1; n]);
        }

        let mut solved_x: Option<Vec<f64>> = None;
        for seed in seeds {
            let mut x = seed;
            let Some(mut fx) = eval_f(self, &x) else {
                continue;
            };
            let mut norm_inf = fx.iter().fold(0.0_f64, |acc, v| acc.max(v.abs()));
            let mut norm2 = fx.iter().map(|v| v * v).sum::<f64>().sqrt();
            if norm_inf <= 1e-11 {
                solved_x = Some(x);
                break;
            }
            for _ in 0..MAX_ITERS {
                // Central-difference Jacobian J (n x n)
                let mut jac = vec![0.0_f64; n * n];
                let mut jac_ok = true;
                for j in 0..n {
                    let h = 1e-7 * x[j].abs().max(1.0);
                    let orig = x[j];
                    x[j] = orig + h;
                    let fp = eval_f(self, &x);
                    x[j] = orig - h;
                    let fm = eval_f(self, &x);
                    x[j] = orig;
                    if let (Some(vp), Some(vm)) = (fp, fm) {
                        for i in 0..n {
                            jac[i * n + j] = (vp[i] - vm[i]) / (2.0 * h);
                        }
                    } else {
                        jac_ok = false;
                        break;
                    }
                }
                if !jac_ok {
                    break;
                }
                let neg_f: Vec<f64> = fx.iter().map(|v| -v).collect();
                let Some(delta) = solve_dense_f64(&jac, &neg_f, n) else {
                    break;
                };
                // Damped backtracking line search
                let mut alpha = 1.0_f64;
                let mut accepted = false;
                for _ in 0..MAX_LS_STEPS {
                    let cand: Vec<f64> = x
                        .iter()
                        .zip(delta.iter())
                        .map(|(&xi, &di)| xi + alpha * di)
                        .collect();
                    if let Some(fc) = eval_f(self, &cand) {
                        let cand_norm2 = fc.iter().map(|v| v * v).sum::<f64>().sqrt();
                        if cand_norm2 < norm2 || cand_norm2 <= 1e-12 {
                            x = cand;
                            fx = fc;
                            norm2 = cand_norm2;
                            norm_inf = fx.iter().fold(0.0_f64, |acc, v| acc.max(v.abs()));
                            accepted = true;
                            break;
                        }
                    }
                    alpha *= 0.5;
                }
                if !accepted {
                    break;
                }
                let step_norm = delta.iter().fold(0.0_f64, |acc, v| acc.max(v.abs())) * alpha;
                if norm_inf <= 1e-11 || (step_norm <= 1e-13 && norm_inf <= 1e-8) {
                    solved_x = Some(x);
                    break;
                }
            }
            if solved_x.is_some() {
                break;
            }
        }

        self.prec = saved_prec;
        self.read_only_preview = prev_ro;
        self.envs.truncate(overlay_mark);

        let Some(sol) = solved_x else {
            return Err(Diagnostic::convergence(
                span,
                "Nonlinear system solver did not converge (try providing an initial guess vector)",
            ));
        };
        let vals = sol
            .into_iter()
            .map(|v| {
                let clean = snap_f64_zero(v);
                if (clean - clean.round()).abs() <= 1e-11 * clean.abs().max(1.0)
                    && clean.abs() < 1e15
                {
                    Val::Float(Float::with_val(self.prec, clean.round()))
                } else {
                    Val::Float(Float::with_val(self.prec, clean))
                }
            })
            .collect();
        Ok(Val::Vec(vals))
    }

    // -----------------------------------------------------------------------
    // Parametric Function Table (`table(f, start, end, step)` / `table([f, g], xs)`)
    // -----------------------------------------------------------------------

    fn eval_parametric_table(&mut self, rest: &[Expr], env: usize, span: Span) -> EvalResult<Val> {
        const MAX_TABLE_ROWS: usize = 256;
        const MAX_TABLE_COLS: usize = 8;

        enum ColEval {
            Callable(Val),
            ExprInX(Expr),
        }

        if rest.len() < 2 || rest.len() > 4 {
            return Err(Diagnostic::arity(
                span,
                "table",
                "2 (f, xs) or 3-4 (f, start, end [, step])",
                rest.len(),
            ));
        }

        // 1. Collect function/expression specs (single or vector `[f, g, ...]`)
        let fn_exprs: Vec<Expr> = match &rest[0].kind {
            ExprKind::EvalVec(xs) => {
                if xs.is_empty() || xs.len() > MAX_TABLE_COLS {
                    return Err(Diagnostic::shape(
                        rest[0].span,
                        format!("'table' expects 1..={MAX_TABLE_COLS} functions"),
                    ));
                }
                xs.clone()
            }
            _ => vec![rest[0].clone()],
        };

        // 2. Build x-value vector
        let xs: Vec<Val> = if rest.len() == 2 {
            let xv = self.eval_expr_with_budget(rest[1].clone(), env, PREVIEW_EVAL_STEPS)?;
            match xv {
                Val::Vec(items) | Val::List(items) => {
                    if items.len() > MAX_TABLE_ROWS {
                        return Err(Diagnostic::overflow(
                            rest[1].span,
                            format!("'table' exceeds maximum of {MAX_TABLE_ROWS} rows"),
                        ));
                    }
                    items
                }
                _ => {
                    return Err(Diagnostic::type_err(
                        rest[1].span,
                        "'table' 2nd argument must be a vector/list of x values (or pass start, end, step)",
                    ));
                }
            }
        } else {
            let ctx = self.num_ctx();
            let start = self.eval_expr_with_budget(rest[1].clone(), env, PREVIEW_EVAL_STEPS)?;
            let end = self.eval_expr_with_budget(rest[2].clone(), env, PREVIEW_EVAL_STEPS)?;
            let step = if rest.len() == 4 {
                self.eval_expr_with_budget(rest[3].clone(), env, PREVIEW_EVAL_STEPS)?
            } else {
                let ord = start.cmp_real(&end, span)?;
                if ord == Some(Ordering::Greater) {
                    Val::Int(Integer::from(-1))
                } else {
                    Val::Int(Integer::from(1))
                }
            };
            let step_ord = step.cmp_real(&Val::Int(Integer::from(0)), span)?;
            if step_ord == Some(Ordering::Equal) {
                return Err(Diagnostic::domain(span, "'table' step cannot be 0"));
            }
            let pos = step_ord == Some(Ordering::Greater);
            let mut pts = Vec::new();
            let mut cur = start;
            let eps = Float::with_val(self.prec, 1e-12);
            for _ in 0..MAX_TABLE_ROWS {
                let stop = if let (Some(cf), Some(ef)) =
                    (cur.to_float(self.prec), end.to_float(self.prec))
                {
                    let tol = Float::with_val(self.prec, &eps)
                        * ef.clone().abs().max(&Float::with_val(self.prec, 1));
                    if pos { cf > ef + tol } else { cf < ef - tol }
                } else {
                    let cmp = cur.cmp_real(&end, span)?;
                    if pos {
                        cmp == Some(Ordering::Greater)
                    } else {
                        cmp == Some(Ordering::Less)
                    }
                };
                if stop {
                    break;
                }
                pts.push(cur.clone());
                cur = add_vals(&cur, &step, ctx, span)?;
            }
            pts
        };

        // 3. Classify each column as callable fn (`Val::Closure | Val::Builtin`) or symbolic expr in `x`
        let mut headers = Vec::with_capacity(1 + fn_exprs.len());
        headers.push("x".to_string());
        let mut cols: Vec<ColEval> = Vec::with_capacity(fn_exprs.len());
        for (idx, fe) in fn_exprs.iter().enumerate() {
            let label = expr_header_label(fe, idx);
            headers.push(label);
            let mentions_x = expr_mentions_sym(fe, "x");
            if !mentions_x
                && let Ok(v) = self.eval_expr_with_budget(fe.clone(), env, PREVIEW_EVAL_STEPS)
                && matches!(v, Val::Closure(_) | Val::Builtin(_))
            {
                cols.push(ColEval::Callable(v));
                continue;
            }
            cols.push(ColEval::ExprInX(fe.clone()));
        }

        // 4. Evaluate all rows in a read-only overlay frame (reusing `"x"` binding slot)
        let overlay_mark = self.envs.len();
        let overlay_env = self.alloc_env(env);
        let prev_ro = self.read_only_preview;
        self.read_only_preview = true;
        self.envs[overlay_env]
            .frame_mut()
            .bindings
            .insert("x".to_string(), Val::Int(Integer::from(0)));

        let mut rows: Vec<Vec<Val>> = Vec::with_capacity(xs.len());
        for x_val in xs {
            if let Some(slot) = self.envs[overlay_env].frame_mut().bindings.get_mut("x") {
                *slot = x_val.clone();
            }
            let mut row = Vec::with_capacity(1 + cols.len());
            row.push(x_val.clone());
            for col in &cols {
                let y = match col {
                    ColEval::Callable(func) => {
                        let call_expr = Expr::new(
                            ExprKind::List(vec![
                                Expr::new(ExprKind::Sym("__table_fn".to_string()), span),
                                Expr::new(ExprKind::Sym("x".to_string()), span),
                            ]),
                            span,
                        );
                        self.envs[overlay_env]
                            .frame_mut()
                            .bindings
                            .insert("__table_fn".to_string(), func.clone());
                        let r = self
                            .eval_expr_with_budget(call_expr, overlay_env, PREVIEW_EVAL_STEPS)
                            .unwrap_or_else(|_| {
                                Val::Float(Float::with_val(
                                    self.prec,
                                    crate::engine::big::float::Special::Nan,
                                ))
                            });
                        self.envs.truncate(overlay_env + 1);
                        r
                    }
                    ColEval::ExprInX(e) => {
                        let r = self
                            .eval_expr_with_budget(e.clone(), overlay_env, PREVIEW_EVAL_STEPS)
                            .unwrap_or_else(|_| {
                                Val::Float(Float::with_val(
                                    self.prec,
                                    crate::engine::big::float::Special::Nan,
                                ))
                            });
                        self.envs.truncate(overlay_env + 1);
                        r
                    }
                };
                row.push(y);
            }
            rows.push(row);
        }

        self.read_only_preview = prev_ro;
        self.envs.truncate(overlay_mark);

        Ok(Val::Table(Box::new(TableVal {
            headers,
            rows,
            summary: None,
            fixed_decimals: None,
        })))
    }
}

fn collect_section_divider_offsets(src: &str, tokens: &[Token]) -> Vec<usize> {
    let mut offs = Vec::new();
    for tok in tokens {
        if matches!(tok.kind, TokKind::Comment | TokKind::CommentHeading) {
            let end = tok.span.end().min(src.len());
            let start = tok.span.off.min(end);
            if let Some(slice) = src.get(start..end) {
                let t = slice.trim_start();
                if t.starts_with("; ---")
                    || t.starts_with(";; ---")
                    || t.starts_with("# ---")
                    || t.starts_with("// ---")
                    || t == ";---"
                    || t.starts_with(";--- ")
                {
                    offs.push(start);
                }
            }
        }
    }
    offs
}

fn is_subtotal_expr(expr: &Expr) -> bool {
    match &expr.kind {
        ExprKind::Sym(s) => s == "subtotal",
        ExprKind::List(xs) if xs.len() == 1 => {
            matches!(&xs[0].kind, ExprKind::Sym(s) if s == "subtotal")
        }
        _ => false,
    }
}

fn expr_header_label(expr: &Expr, idx: usize) -> String {
    match &expr.kind {
        ExprKind::Sym(s) => format!("{s}(x)"),
        ExprKind::List(xs) if !xs.is_empty() => {
            if let ExprKind::Sym(op) = &xs[0].kind {
                if matches!(op.as_str(), "fn" | "lambda" | "λ") {
                    return format!("f{}(x)", idx + 1);
                }
                if xs.len() == 3 {
                    let a = expr_compact_atom(&xs[1]);
                    let b = expr_compact_atom(&xs[2]);
                    if let (Some(sa), Some(sb)) = (a, b) {
                        let sym = match op.as_str() {
                            "expt" => "^",
                            other => other,
                        };
                        return format!("{sa}{sym}{sb}");
                    }
                }
                if xs.len() == 2
                    && let Some(sa) = expr_compact_atom(&xs[1])
                {
                    return format!("{op}({sa})");
                }
            }
            format!("f{}(x)", idx + 1)
        }
        _ => format!("f{}(x)", idx + 1),
    }
}

fn expr_compact_atom(e: &Expr) -> Option<String> {
    match &e.kind {
        ExprKind::Sym(s) | ExprKind::Num(s) => Some(s.clone()),
        _ => None,
    }
}

/// Small dense Gaussian elimination with partial pivoting for `n <= 16` nonlinear Newton steps.
fn solve_dense_f64(a: &[f64], b: &[f64], n: usize) -> Option<Vec<f64>> {
    let mut m = a.to_vec();
    let mut rhs = b.to_vec();
    for k in 0..n {
        let mut piv = k;
        let mut best = m[k * n + k].abs();
        for i in (k + 1)..n {
            let v = m[i * n + k].abs();
            if v > best {
                best = v;
                piv = i;
            }
        }
        if !best.is_finite() || best < 1e-15 {
            return None;
        }
        if piv != k {
            for j in k..n {
                m.swap(k * n + j, piv * n + j);
            }
            rhs.swap(k, piv);
        }
        let diag = m[k * n + k];
        for i in (k + 1)..n {
            let factor = m[i * n + k] / diag;
            m[i * n + k] = 0.0;
            for j in (k + 1)..n {
                m[i * n + j] -= factor * m[k * n + j];
            }
            rhs[i] -= factor * rhs[k];
        }
    }
    let mut x = vec![0.0_f64; n];
    for i in (0..n).rev() {
        let mut sum = rhs[i];
        for j in (i + 1)..n {
            sum -= m[i * n + j] * x[j];
        }
        let diag = m[i * n + i];
        if !diag.is_finite() || diag.abs() < 1e-15 {
            return None;
        }
        x[i] = sum / diag;
        if !x[i].is_finite() {
            return None;
        }
    }
    Some(x)
}

// ---------------------------------------------------------------------------
// Iterative Pure-Real `f64` Fast Path for Plot Sampling & Analysis
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy)]
enum FastF64Op {
    PushVar,
    PushConst(f64),
    Neg,
    Recip,
    Add,
    Sub,
    Mul,
    Div,
    Pow,
    Sin,
    Cos,
    Tan,
    Asin,
    Acos,
    Atan,
    Sinh,
    Cosh,
    Tanh,
    Exp,
    Ln,
    Log10,
    Log2,
    Sqrt,
    Abs,
    Floor,
    Ceil,
    Round,
}

#[derive(Debug, Clone, Copy)]
enum FastEvalOut {
    Finite(f64),
    DomainNan,
    Fallback,
}

struct FastF64Prog {
    ops: Vec<FastF64Op>,
    max_stack: usize,
    deg_mode: bool,
}

impl FastF64Prog {
    fn eval(&self, x: f64, stack: &mut Vec<f64>) -> FastEvalOut {
        stack.clear();
        for &op in &self.ops {
            match op {
                FastF64Op::PushVar => stack.push(x),
                FastF64Op::PushConst(c) => stack.push(c),
                FastF64Op::Neg => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    *a = -*a;
                }
                FastF64Op::Recip => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    if *a == 0.0 {
                        return FastEvalOut::DomainNan;
                    }
                    let r = 1.0 / *a;
                    if !r.is_finite() {
                        return FastEvalOut::Fallback;
                    }
                    *a = r;
                }
                FastF64Op::Add => {
                    let (Some(b), Some(a)) = (stack.pop(), stack.last_mut()) else {
                        return FastEvalOut::Fallback;
                    };
                    let r = *a + b;
                    if !r.is_finite() {
                        return FastEvalOut::Fallback;
                    }
                    *a = r;
                }
                FastF64Op::Sub => {
                    let (Some(b), Some(a)) = (stack.pop(), stack.last_mut()) else {
                        return FastEvalOut::Fallback;
                    };
                    let r = *a - b;
                    if !r.is_finite() {
                        return FastEvalOut::Fallback;
                    }
                    *a = r;
                }
                FastF64Op::Mul => {
                    let (Some(b), Some(a)) = (stack.pop(), stack.last_mut()) else {
                        return FastEvalOut::Fallback;
                    };
                    let r = *a * b;
                    if !r.is_finite() {
                        return FastEvalOut::Fallback;
                    }
                    *a = r;
                }
                FastF64Op::Div => {
                    let (Some(b), Some(a)) = (stack.pop(), stack.last_mut()) else {
                        return FastEvalOut::Fallback;
                    };
                    if b == 0.0 {
                        return FastEvalOut::DomainNan;
                    }
                    let r = *a / b;
                    if !r.is_finite() {
                        return FastEvalOut::Fallback;
                    }
                    *a = r;
                }
                FastF64Op::Pow => {
                    let (Some(b), Some(a)) = (stack.pop(), stack.last_mut()) else {
                        return FastEvalOut::Fallback;
                    };
                    if *a == 0.0 && b < 0.0 {
                        return FastEvalOut::DomainNan;
                    }
                    if *a < 0.0 && b.fract() != 0.0 {
                        return FastEvalOut::DomainNan;
                    }
                    let r = a.powf(b);
                    if r.is_nan() {
                        return FastEvalOut::DomainNan;
                    }
                    if !r.is_finite() {
                        return FastEvalOut::Fallback;
                    }
                    *a = r;
                }
                FastF64Op::Sin => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    let arg = if self.deg_mode { a.to_radians() } else { *a };
                    *a = arg.sin();
                }
                FastF64Op::Cos => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    let arg = if self.deg_mode { a.to_radians() } else { *a };
                    *a = arg.cos();
                }
                FastF64Op::Tan => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    let r = if self.deg_mode {
                        if (*a - 90.0).rem_euclid(180.0).abs() <= 1e-12 {
                            return FastEvalOut::DomainNan;
                        }
                        a.to_radians().tan()
                    } else {
                        a.tan()
                    };
                    if !r.is_finite() {
                        return FastEvalOut::DomainNan;
                    }
                    *a = r;
                }
                FastF64Op::Asin => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    if !(-1.0..=1.0).contains(a) {
                        return FastEvalOut::DomainNan;
                    }
                    let r = a.asin();
                    *a = if self.deg_mode { r.to_degrees() } else { r };
                }
                FastF64Op::Acos => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    if !(-1.0..=1.0).contains(a) {
                        return FastEvalOut::DomainNan;
                    }
                    let r = a.acos();
                    *a = if self.deg_mode { r.to_degrees() } else { r };
                }
                FastF64Op::Atan => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    let r = a.atan();
                    *a = if self.deg_mode { r.to_degrees() } else { r };
                }
                FastF64Op::Sinh => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    let r = a.sinh();
                    if !r.is_finite() {
                        return FastEvalOut::Fallback;
                    }
                    *a = r;
                }
                FastF64Op::Cosh => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    let r = a.cosh();
                    if !r.is_finite() {
                        return FastEvalOut::Fallback;
                    }
                    *a = r;
                }
                FastF64Op::Tanh => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    *a = a.tanh();
                }
                FastF64Op::Exp => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    let r = a.exp();
                    if !r.is_finite() {
                        return FastEvalOut::Fallback;
                    }
                    *a = r;
                }
                FastF64Op::Ln => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    if *a <= 0.0 {
                        return FastEvalOut::DomainNan;
                    }
                    *a = a.ln();
                }
                FastF64Op::Log10 => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    if *a <= 0.0 {
                        return FastEvalOut::DomainNan;
                    }
                    *a = a.log10();
                }
                FastF64Op::Log2 => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    if *a <= 0.0 {
                        return FastEvalOut::DomainNan;
                    }
                    *a = a.log2();
                }
                FastF64Op::Sqrt => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    if *a < 0.0 {
                        return FastEvalOut::DomainNan;
                    }
                    *a = a.sqrt();
                }
                FastF64Op::Abs => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    *a = a.abs();
                }
                FastF64Op::Floor => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    *a = a.floor();
                }
                FastF64Op::Ceil => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    *a = a.ceil();
                }
                FastF64Op::Round => {
                    let Some(a) = stack.last_mut() else {
                        return FastEvalOut::Fallback;
                    };
                    *a = a.round_ties_even();
                }
            }
        }
        match stack.as_slice() {
            [y] if y.is_finite() => FastEvalOut::Finite(*y),
            [_] => FastEvalOut::DomainNan,
            _ => FastEvalOut::Fallback,
        }
    }
}

struct FastPlotOverlay<'a> {
    prog: Option<FastF64Prog>,
    vstack: Vec<f64>,
    eval_form: &'a Expr,
    var: &'a str,
    cek_state: Option<(usize, usize, bool, u32)>, // (overlay_mark, overlay_env, prev_ro, saved_prec)
}

impl<'a> FastPlotOverlay<'a> {
    fn new(eng: &Engine, eval_form: &'a Expr, var: &'a str) -> Self {
        let prog = eng.try_compile_fast_f64(eval_form, var);
        let cap = prog.as_ref().map_or(0, |p| p.max_stack);
        Self {
            prog,
            vstack: Vec::with_capacity(cap),
            eval_form,
            var,
            cek_state: None,
        }
    }

    fn eval(&mut self, eng: &mut Engine, x: f64) -> f64 {
        if !x.is_finite() {
            return f64::NAN;
        }
        if let Some(prog) = &self.prog {
            match prog.eval(x, &mut self.vstack) {
                FastEvalOut::Finite(y) => return y,
                FastEvalOut::DomainNan => return f64::NAN,
                FastEvalOut::Fallback => {}
            }
        }
        let overlay_env = if let Some((_, env, _, _)) = self.cek_state {
            env
        } else {
            let overlay_mark = eng.envs.len();
            let env = eng.alloc_env(eng.session_env);
            let prev_ro = eng.read_only_preview;
            let saved_prec = eng.prec;
            eng.read_only_preview = true;
            // 64-bit working precision gives >full IEEE-754 f64 accuracy (53 bits) at 4-10x higher speed.
            eng.prec = saved_prec.min(64);
            eng.envs[env]
                .frame_mut()
                .bindings
                .insert(self.var.to_string(), Val::Float(Float::with_val(eng.prec, x)));
            self.cek_state = Some((overlay_mark, env, prev_ro, saved_prec));
            env
        };
        if let Some(binding) = eng.envs[overlay_env].frame_mut().bindings.get_mut(self.var) {
            *binding = Val::Float(Float::with_val(eng.prec, x));
        }
        let y = match eng.eval_expr_with_budget(
            self.eval_form.clone(),
            overlay_env,
            PREVIEW_EVAL_STEPS,
        ) {
            Ok(val) => val_to_sample_f64(&val, eng.prec),
            Err(_) => f64::NAN,
        };
        eng.envs.truncate(overlay_env + 1);
        if y.is_finite() { y } else { f64::NAN }
    }

    fn finish(self, eng: &mut Engine) {
        if let Some((overlay_mark, _, prev_ro, saved_prec)) = self.cek_state {
            eng.prec = saved_prec;
            eng.read_only_preview = prev_ro;
            eng.envs.truncate(overlay_mark);
        }
    }
}

impl Engine {
    /// Iteratively compile a pure scalar real expression to flat `f64` bytecode for 50–500x faster
    /// plot sampling and analysis. Returns `None` for any unsupported form (closures, units,
    /// complex values, shadowed builtins, etc.) so callers fall back cleanly to the CEK evaluator.
    fn try_compile_fast_f64(&self, root: &Expr, var: &str) -> Option<FastF64Prog> {
        const MAX_FAST_OPS: usize = 512;
        const MAX_COMPILE_ITERS: usize = 1024;

        enum CompileTask<'a> {
            Node(&'a Expr, usize),
            Emit(FastF64Op),
        }

        // Unwrap top-level 1-arg user function calls like `(f x)` when `f` is a single-expr
        // session closure so both `sample_fn("f", ...)` and `sample_fn("f(x)", ...)` use `f64`.
        let mut owned_closure: Option<Arc<Closure>> = None;
        let (target_expr, param_name): (&Expr, &str) = if let ExprKind::List(items) = &root.kind
            && items.len() == 2
            && let ExprKind::Sym(fname) = &items[0].kind
            && let ExprKind::Sym(arg_sym) = &items[1].kind
            && arg_sym == var
            && let Some(Val::Closure(cl)) = self.lookup_env(self.session_env, fname)
            && cl.env_id == self.session_env
            && cl.params.len() == 1
            && cl.rest_param.is_none()
            && cl.body.len() == 1
        {
            let cl_ref = owned_closure.insert(cl);
            (&cl_ref.body[0], cl_ref.params[0].as_str())
        } else {
            (root, var)
        };

        let mut ops: Vec<FastF64Op> = Vec::with_capacity(32);
        let mut work: Vec<CompileTask<'_>> = Vec::with_capacity(32);
        work.push(CompileTask::Node(target_expr, 0));

        let mut iters = 0usize;
        while let Some(task) = work.pop() {
            iters += 1;
            if iters > MAX_COMPILE_ITERS || ops.len() >= MAX_FAST_OPS {
                return None;
            }
            match task {
                CompileTask::Emit(op) => ops.push(op),
                CompileTask::Node(expr, depth) => {
                    if depth > MAX_AST_DEPTH {
                        return None;
                    }
                    match &expr.kind {
                        ExprKind::Num(raw) => {
                            let val = if !raw.contains('_')
                                && !raw.contains('/')
                                && !raw.starts_with("0x")
                                && !raw.starts_with("0X")
                                && !raw.starts_with("0b")
                                && !raw.starts_with("0B")
                                && !raw.starts_with("0o")
                                && !raw.starts_with("0O")
                            {
                                raw.parse::<f64>().ok()?
                            } else {
                                let v = crate::engine::value::parse_number_literal(
                                    raw,
                                    64,
                                    expr.span,
                                )
                                .ok()?;
                                v.to_float(64)?.to_f64()
                            };
                            if !val.is_finite() {
                                return None;
                            }
                            ops.push(FastF64Op::PushConst(val));
                        }
                        ExprKind::Sym(sym) => {
                            if sym == param_name {
                                ops.push(FastF64Op::PushVar);
                            } else if let Some(val) = self.lookup_env(self.session_env, sym) {
                                let f = match val {
                                    Val::Int(_) | Val::Rat(_) | Val::Float(_) => {
                                        val.to_float(64)?.to_f64()
                                    }
                                    _ => return None,
                                };
                                if !f.is_finite() {
                                    return None;
                                }
                                ops.push(FastF64Op::PushConst(f));
                            } else {
                                let c = match sym.as_str() {
                                    "pi" | "π" | "math:pi" => std::f64::consts::PI,
                                    "tau" | "τ" | "math:tau" => std::f64::consts::TAU,
                                    "e" | "math:e" => std::f64::consts::E,
                                    "phi" | "φ" | "math:phi" => 1.618_033_988_749_895_f64,
                                    _ => return None,
                                };
                                ops.push(FastF64Op::PushConst(c));
                            }
                        }
                        ExprKind::List(items) if !items.is_empty() => {
                            let ExprKind::Sym(head) = &items[0].kind else {
                                return None;
                            };
                            if !matches!(
                                self.lookup_env(self.session_env, head),
                                Some(Val::Builtin(_))
                            ) {
                                return None;
                            }
                            let args = &items[1..];
                            let next_d = depth + 1;
                            match head.as_str() {
                                "+" => match args.len() {
                                    0 => ops.push(FastF64Op::PushConst(0.0)),
                                    1 => work.push(CompileTask::Node(&args[0], next_d)),
                                    n => {
                                        for a in args[1..n].iter().rev() {
                                            work.push(CompileTask::Emit(FastF64Op::Add));
                                            work.push(CompileTask::Node(a, next_d));
                                        }
                                        work.push(CompileTask::Node(&args[0], next_d));
                                    }
                                },
                                "-" => match args.len() {
                                    0 => return None,
                                    1 => {
                                        work.push(CompileTask::Emit(FastF64Op::Neg));
                                        work.push(CompileTask::Node(&args[0], next_d));
                                    }
                                    n => {
                                        for a in args[1..n].iter().rev() {
                                            work.push(CompileTask::Emit(FastF64Op::Sub));
                                            work.push(CompileTask::Node(a, next_d));
                                        }
                                        work.push(CompileTask::Node(&args[0], next_d));
                                    }
                                },
                                "*" => match args.len() {
                                    0 => ops.push(FastF64Op::PushConst(1.0)),
                                    1 => work.push(CompileTask::Node(&args[0], next_d)),
                                    n => {
                                        for a in args[1..n].iter().rev() {
                                            work.push(CompileTask::Emit(FastF64Op::Mul));
                                            work.push(CompileTask::Node(a, next_d));
                                        }
                                        work.push(CompileTask::Node(&args[0], next_d));
                                    }
                                },
                                "/" => match args.len() {
                                    0 => return None,
                                    1 => {
                                        work.push(CompileTask::Emit(FastF64Op::Recip));
                                        work.push(CompileTask::Node(&args[0], next_d));
                                    }
                                    n => {
                                        for a in args[1..n].iter().rev() {
                                            work.push(CompileTask::Emit(FastF64Op::Div));
                                            work.push(CompileTask::Node(a, next_d));
                                        }
                                        work.push(CompileTask::Node(&args[0], next_d));
                                    }
                                },
                                "^" | "pow" | "expt" => {
                                    if args.len() != 2 {
                                        return None;
                                    }
                                    work.push(CompileTask::Emit(FastF64Op::Pow));
                                    work.push(CompileTask::Node(&args[1], next_d));
                                    work.push(CompileTask::Node(&args[0], next_d));
                                }
                                unary => {
                                    if args.len() != 1 {
                                        return None;
                                    }
                                    let op = match unary {
                                        "sin" => FastF64Op::Sin,
                                        "cos" => FastF64Op::Cos,
                                        "tan" => FastF64Op::Tan,
                                        "asin" => FastF64Op::Asin,
                                        "acos" => FastF64Op::Acos,
                                        "atan" => FastF64Op::Atan,
                                        "sinh" => FastF64Op::Sinh,
                                        "cosh" => FastF64Op::Cosh,
                                        "tanh" => FastF64Op::Tanh,
                                        "exp" => FastF64Op::Exp,
                                        "ln" | "log" => FastF64Op::Ln,
                                        "log10" => FastF64Op::Log10,
                                        "log2" => FastF64Op::Log2,
                                        "sqrt" => FastF64Op::Sqrt,
                                        "abs" => FastF64Op::Abs,
                                        "floor" => FastF64Op::Floor,
                                        "ceil" => FastF64Op::Ceil,
                                        "round" => FastF64Op::Round,
                                        _ => return None,
                                    };
                                    work.push(CompileTask::Emit(op));
                                    work.push(CompileTask::Node(&args[0], next_d));
                                }
                            }
                        }
                        _ => return None,
                    }
                }
            }
        }

        // Verify stack discipline and compute exact max stack depth.
        let mut cur: usize = 0;
        let mut max_stack: usize = 0;
        for &op in &ops {
            match op {
                FastF64Op::PushVar | FastF64Op::PushConst(_) => {
                    cur += 1;
                    max_stack = max_stack.max(cur);
                }
                FastF64Op::Add
                | FastF64Op::Sub
                | FastF64Op::Mul
                | FastF64Op::Div
                | FastF64Op::Pow => {
                    cur = cur.checked_sub(1)?;
                }
                _ => {
                    if cur == 0 {
                        return None;
                    }
                }
            }
        }
        if cur != 1 {
            return None;
        }

        Some(FastF64Prog {
            ops,
            max_stack,
            deg_mode: self.angle_mode == AngleMode::Deg,
        })
    }
}

// Keep unused imports quiet while exposing helpers cleanly
#[allow(dead_code)]
fn _keep_unit_helpers(_: &Quantity, _: &Rational) {
    let _ = (add_rat_to_val, sub_rat_from_val, scale_val_div, sub_vals);
}
