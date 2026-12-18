#![forbid(unsafe_code)]

//! Iterative zero-recursion CEK evaluator for `scalk` with mandatory TCO, bounded fuel counter,
//! immutable `Root+Prelude` base environment for O(1) `eval-buffer`, HOFs, numerical calculus,
//! ODE solvers, runtime introspection (`doc`/`apropos`/`env`), and interactive history (`ans`/`$1`).

use std::cmp::Ordering;
use std::collections::HashMap;
use std::rc::Rc;

use crate::engine::big::ops::Pow;
use crate::engine::big::rand::RandState;
use crate::engine::big::{Float, Integer, Rational, const_e};

use crate::engine::builtins::{BUILTIN_DOCS, DocCat, call_builtin, lookup_builtin_doc};
use crate::engine::constants::{CODATA_TABLE, ConstValSpec, lookup_phys_const, suggest_phys_const};
use crate::engine::dim::{DimVec, UnitTag};
use crate::engine::lexer::Token;
use crate::engine::limits::{
    DEFAULT_DISPLAY_DIGITS, DEFAULT_MPFR_PREC, MAX_AST_DEPTH, MAX_BRENT_ITERS, MAX_CALL_DEPTH,
    MAX_DISPLAY_DIGITS, MAX_EVAL_STEPS, MAX_HISTORY, MAX_IMPORT_DEPTH, MAX_MPFR_PREC,
    MAX_NEWTON_ITERS, MAX_ODE_STEPS, MAX_PRELUDE_STEPS, MAX_QUAD_PANELS, MAX_SAMPLE_POINTS,
    MIN_DISPLAY_DIGITS, MIN_MPFR_PREC, PREVIEW_EVAL_STEPS,
};
use crate::engine::num::{NumCtx, div_vals, mul_vals};
use crate::engine::parser::{
    Expr, ExprKind, parse_preview_program, parse_program, parse_program_with_tokens,
    parse_strict_lisp,
};
use crate::engine::prelude::PRELUDE_SRC;
use crate::engine::span::{Diagnostic, EvalResult, Span};
use crate::engine::units::{ParsedUnit, ScaleVal, parse_unit_expr_with_custom};
use crate::engine::value::{
    AngleMode, Closure, FormatMode, FormatOpts, Quantity, Val, add_rat_to_val,
    make_quantity_from_unit, make_si_quantity, quantity_display_magnitude, scale_val_div,
    sub_rat_from_val,
};

#[derive(Debug, Clone)]
struct EnvFrame {
    parent: Option<usize>,
    bindings: HashMap<String, Val>,
}

/// Complete self-contained `scalk` evaluation engine.
pub struct Engine {
    envs: Vec<EnvFrame>,
    root_env: usize,
    prelude_env: usize,
    session_env: usize,
    custom_units: HashMap<String, ParsedUnit>,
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
}

/// Result of evaluating an entire buffer (`C-c C-b`) or region (`C-c C-r`).
#[derive(Debug, Clone)]
pub struct FormEvalOutcome {
    pub span: Span,
    pub result: EvalResult<Val>,
}

// ---------------------------------------------------------------------------
// CEK Machine Control & Continuation Frames (Strictly Iterative, Zero Recursion)
// ---------------------------------------------------------------------------

enum Control {
    Eval(Expr, usize),
    Apply(Val),
    CallFn { func: Val, args: Vec<Val>, span: Span },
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
    LetBind {
        bindings: Vec<(String, Expr)>,
        vals: Vec<Val>,
        idx: usize,
        sequential: bool,
        loop_name: Option<String>,
        body: Vec<Expr>,
        parent_env: usize,
        work_env: usize,
        span: Span,
    },
    EvalVec { elems: Vec<Expr>, done: Vec<Val>, idx: usize, env: usize, span: Span },
    CallHead { arg_exprs: Vec<Expr>, env: usize, span: Span },
    CallArgs { func: Val, arg_exprs: Vec<Expr>, done: Vec<Val>, idx: usize, env: usize, span: Span },
    UnitAttach { unit_expr: Expr, span: Span },
    UnitConvert { to_expr: Expr, span: Span },
    UnitConvert3 { from_expr: Expr, to_expr: Expr, span: Span },
    UnitMag { unit_expr: Option<Expr>, span: Span },
    DefUnit { name: String, unit_expr: Option<Expr>, span: Span },
    QuasiquoteBuild { items: Vec<Expr>, done: Vec<Val>, idx: usize, is_vec: bool, env: usize, span: Span },
    QuasiquoteSplice { items: Vec<Expr>, done: Vec<Val>, idx: usize, is_vec: bool, env: usize, span: Span },
    // Iterative HOF Continuations (zero Rust stack recursion!)
    MapLoop { func: Val, seqs: Vec<Vec<Val>>, is_vec: bool, idx: usize, out: Vec<Val>, span: Span },
    FilterLoop { pred: Val, items: Vec<Val>, is_vec: bool, idx: usize, out: Vec<Val>, span: Span },
    FoldLoop { func: Val, items: Vec<Val>, idx: usize, span: Span },
    AnyAllLoop { pred: Val, is_all: bool, items: Vec<Val>, idx: usize, span: Span },
    SortStep {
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
    },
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
    "element", "molar-mass", "formula-counts", "const-info",
    "bit-and", "bit-or", "bit-xor", "bit-not", "bit-shl", "bit-shr",
    "popcount", "bit-len", "ctz", "ieee754-bits", "bits->ieee754",
    "hex", "bin", "oct", "radix", "sci", "eng", "fix",
    "list", "vec", "cons", "car", "first", "cdr", "rest", "cadr", "second",
    "nth", "last", "len", "length", "assoc", "append", "concat", "reverse",
    "take", "drop", "slice", "range", "linspace", "zip",
    "list->vec", "vec->list", "vec-set", "symbol<?",
    "str-len", "str-ref", "substr", "str-concat",
    "number?", "integer?", "rational?", "real?", "complex?", "exact?", "inexact?",
    "qty?", "unc?", "list?", "pair?", "cons?", "empty?", "null?", "vec?", "mat?",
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
        let mut eng = Self {
            envs: Vec::with_capacity(64),
            root_env: 0,
            prelude_env: 1,
            session_env: 2,
            custom_units: HashMap::new(),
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
        };

        // Frame 0: Immutable root builtins & constants
        let mut root_map = HashMap::with_capacity(320);
        for &name in ALL_BUILTIN_NAMES {
            root_map.insert(name.to_string(), Val::Builtin(name));
        }
        root_map.insert("true".to_string(), Val::Bool(true));
        root_map.insert("false".to_string(), Val::Bool(false));
        root_map.insert("t".to_string(), Val::Bool(true));
        root_map.insert("nil".to_string(), Val::Nil);
        eng.envs.push(EnvFrame { parent: None, bindings: root_map });

        // Frame 1: Immutable prelude functions (parsed once at startup!)
        eng.envs.push(EnvFrame { parent: Some(0), bindings: HashMap::with_capacity(200) });

        // Load compiled-in Lisp prelude once with dedicated fuel budget
        if let Ok(forms) = parse_strict_lisp(PRELUDE_SRC) {
            for form in forms {
                let _ = eng.eval_expr_with_budget(form, 1, MAX_PRELUDE_STEPS);
            }
        }

        // Frame 2: Mutable live user session overlay
        eng.envs.push(EnvFrame { parent: Some(1), bindings: HashMap::new() });
        eng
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
        self.envs.push(EnvFrame { parent: Some(1), bindings: HashMap::new() });
        self.session_env = 2;
        self.custom_units.clear();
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
        let forms = parse_program(src)?;
        if forms.is_empty() {
            return Ok(Val::Nil);
        }
        let mut last = Val::Nil;
        for form in forms {
            last = self.eval_expr_with_budget(form, self.session_env, MAX_EVAL_STEPS)?;
            self.record_history(last.clone());
        }
        Ok(last)
    }

    /// Evaluate a region/block returning per-form outcomes in the live session environment.
    pub fn eval_region_live(&mut self, src: &str) -> EvalResult<Vec<FormEvalOutcome>> {
        let forms = parse_program(src)?;
        let mut outcomes = Vec::with_capacity(forms.len());
        for form in forms {
            let sp = form.span;
            match self.eval_expr_with_budget(form, self.session_env, MAX_EVAL_STEPS) {
                Ok(v) => {
                    self.record_history(v.clone());
                    outcomes.push(FormEvalOutcome { span: sp, result: Ok(v) });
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
        let forms = parse_program(src)?;
        Ok(self.eval_buffer_fresh_forms(forms))
    }

    /// Whole-buffer evaluation from an already-tokenized slice (eliminates double lexing in FFI).
    pub fn eval_buffer_fresh_tokens(&mut self, tokens: &[Token]) -> EvalResult<Vec<FormEvalOutcome>> {
        let forms = parse_program_with_tokens(tokens)?;
        Ok(self.eval_buffer_fresh_forms(forms))
    }

    fn eval_buffer_fresh_forms(&mut self, forms: Vec<Expr>) -> Vec<FormEvalOutcome> {
        let saved_history = std::mem::take(&mut self.history);
        let saved_ans = self.ans.take();
        // Truncate prior session frames (keeping immutable root=0 and prelude=1 hot)
        self.envs.truncate(2);
        self.envs.push(EnvFrame { parent: Some(self.prelude_env), bindings: HashMap::new() });
        self.session_env = 2;
        self.custom_units.clear();

        let mut outcomes = Vec::with_capacity(forms.len());
        let mut had_error = false;
        for form in forms {
            let sp = form.span;
            match self.eval_expr_with_budget(form, self.session_env, MAX_EVAL_STEPS) {
                Ok(v) => {
                    self.record_history(v.clone());
                    outcomes.push(FormEvalOutcome { span: sp, result: Ok(v) });
                }
                Err(e) => {
                    had_error = true;
                    outcomes.push(FormEvalOutcome { span: sp, result: Err(e) });
                    break;
                }
            }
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

        let overlay_mark = self.envs.len();
        let overlay_env = self.alloc_env(self.session_env);
        let prev_ro = self.read_only_preview;
        let saved_prec = self.prec;
        self.read_only_preview = true;
        // 64-bit working precision gives >full IEEE-754 f64 accuracy (53 bits) at 4-10x higher speed.
        self.prec = saved_prec.min(64);

        for (i, slot) in out_y[..n].iter_mut().enumerate() {
            let x = if n == 1 {
                x_min
            } else {
                x_min + (x_max - x_min) * (i as f64) / ((n - 1) as f64)
            };
            self.envs[overlay_env]
                .bindings
                .insert(var.to_string(), Val::Float(Float::with_val(self.prec, x)));
            let y = match self.eval_expr_with_budget(
                eval_form.clone(),
                overlay_env,
                PREVIEW_EVAL_STEPS,
            ) {
                Ok(val) => val_to_sample_f64(&val, self.prec),
                Err(_) => f64::NAN,
            };
            self.envs.truncate(overlay_env + 1);
            *slot = if y.is_finite() { y } else { f64::NAN };
        }

        self.prec = saved_prec;
        self.read_only_preview = prev_ro;
        self.envs.truncate(overlay_mark);
        n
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
            .bindings
            .iter()
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect();
        pairs.sort_by(|a, b| a.0.cmp(&b.0));
        pairs
    }

    pub fn prelude_docs(&self) -> Vec<(String, String, DocCat)> {
        let mut out = Vec::new();
        for (name, val) in &self.envs[self.prelude_env].bindings {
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
        for k in self.envs[self.prelude_env].bindings.keys() {
            names.push(k.clone());
        }
        for k in self.envs[self.session_env].bindings.keys() {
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
        self.envs.push(EnvFrame { parent: Some(parent), bindings: HashMap::new() });
        id
    }

    fn lookup_env(&self, mut env_id: usize, name: &str) -> Option<Val> {
        for _ in 0..MAX_CALL_DEPTH {
            let frame = self.envs.get(env_id)?;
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
        self.envs[env_id].bindings.insert(name, val);
    }

    fn set_existing_env(&mut self, mut env_id: usize, name: &str, val: Val) -> bool {
        for _ in 0..MAX_CALL_DEPTH {
            if env_id == self.root_env || env_id == self.prelude_env {
                return false; // Never mutate immutable base frames!
            }
            if self.envs[env_id].bindings.contains_key(name) {
                self.bind_env_val(env_id, name.to_string(), val);
                return true;
            }
            if let Some(p) = self.envs[env_id].parent {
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
        // 1. Lexical & session bindings (allows shadowing `pi`, `e`, `i`, `t`, `ans`, etc.)
        if let Some(v) = self.lookup_env(env_id, name) {
            return Ok(v);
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
        let mut stack: Vec<Cont> = Vec::with_capacity(64);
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
                Ok(Some(Control::Apply(Val::Closure(Rc::new(cl)))))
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
                        let cl = Val::Closure(Rc::new(Closure {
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
                        let cl = Val::Closure(Rc::new(Closure {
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
                let cl = Val::Closure(Rc::new(Closure {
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
                        let cl = Val::Closure(Rc::new(Closure {
                            name: Some(lname.clone()),
                            params: Vec::new(),
                            rest_param: None,
                            body: body.clone(),
                            env_id: work_env,
                            doc: None,
                        }));
                        self.envs[work_env].bindings.insert(lname, cl);
                    }
                    return Ok(Some(Self::eval_body_seq(body, work_env, stack)));
                }
                let first_val_expr = bindings[0].1.clone();
                let eval_env = if sequential { work_env } else { env };
                stack.push(Cont::LetBind {
                    bindings,
                    vals: Vec::new(),
                    idx: 0,
                    sequential,
                    loop_name,
                    body,
                    parent_env: env,
                    work_env,
                    span,
                });
                Ok(Some(Control::Eval(first_val_expr, eval_env)))
            }
            // Dedicated Unit Special Forms (zero pollution of bare global variables!)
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
                let removed = self.envs[self.session_env].bindings.remove(name).is_some();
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
            Cont::LetBind {
                bindings,
                mut vals,
                idx,
                sequential,
                loop_name,
                body,
                parent_env,
                work_env,
                span,
            } => {
                if sequential {
                    self.envs[work_env].bindings.insert(bindings[idx].0.clone(), val);
                } else {
                    vals.push(val);
                }
                let next_idx = idx + 1;
                if next_idx < bindings.len() {
                    let next_expr = bindings[next_idx].1.clone();
                    let eval_env = if sequential { work_env } else { parent_env };
                    stack.push(Cont::LetBind {
                        bindings,
                        vals,
                        idx: next_idx,
                        sequential,
                        loop_name,
                        body,
                        parent_env,
                        work_env,
                        span,
                    });
                    return Ok(Control::Eval(next_expr, eval_env));
                }
                if !sequential {
                    for ((k, _), v) in bindings.iter().zip(vals) {
                        self.envs[work_env].bindings.insert(k.clone(), v);
                    }
                }
                if let Some(lname) = loop_name {
                    let params: Vec<String> = bindings.iter().map(|(k, _)| k.clone()).collect();
                    let cl = Val::Closure(Rc::new(Closure {
                        name: Some(lname.clone()),
                        params,
                        rest_param: None,
                        body: body.clone(),
                        env_id: work_env,
                        doc: None,
                    }));
                    self.envs[work_env].bindings.insert(lname, cl);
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
            Cont::SortStep { cmp, items, width, left, mid, right, mut i, mut j, mut merged, next_buf, is_vec, span } => {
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
                    self.envs[call_env].bindings.insert(p.clone(), a.clone());
                }
                if let Some(rp) = &cl.rest_param {
                    let rest_vals = args[cl.params.len()..].to_vec();
                    self.envs[call_env].bindings.insert(rp.clone(), Val::List(rest_vals));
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
                stack.push(Cont::SortStep { cmp, items, width, left, mid, right, i, j, merged, next_buf, is_vec, span });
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
        parse_unit_expr_with_custom(&raw, &self.custom_units, self.prec, span)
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
    let Val::Qty(q) = val else {
        return Err(Diagnostic::dimension(span, "'to' expects a quantity with units (use '(u val unit)' or '(convert val from to)')"));
    };
    let mut mag = (*q.mag).clone();

    // Fuel economy (`mpg`, `km/L`: L^-2) <-> fuel consumption (`L/100km`: L^2) reciprocal conversion
    let fuel_econ_dim = DimVec { e: [-2, 0, 0, 0, 0, 0, 0, 0] };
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

    Ok(Val::Qty(Quantity {
        mag: Box::new(mag),
        dim: target.dim,
        tag: target.tag,
        disp_scale: target.scale.clone(),
        disp_offset: target.offset.clone(),
        disp_ascii: target.ascii_label.clone(),
        disp_pretty: target.pretty_label.clone(),
    }))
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

// Keep unused imports quiet while exposing helpers cleanly
#[allow(dead_code)]
fn _keep_unit_helpers(_: &Quantity, _: &Rational) {
    let _ = (add_rat_to_val, sub_rat_from_val, scale_val_div);
}
