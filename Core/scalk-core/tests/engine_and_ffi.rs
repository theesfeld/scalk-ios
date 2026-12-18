use std::ffi::{CStr, CString};

use scalk_core::engine::eval::Engine;
use scalk_core::ffi::{
    scalk_catalog_json, scalk_engine_configure, scalk_engine_free, scalk_engine_new,
    scalk_engine_reset, scalk_eval_buffer_json, scalk_eval_json, scalk_eval_preview_json,
    scalk_export_csv, scalk_export_markdown, scalk_export_session_json,
    scalk_list_user_bindings_json, scalk_sample_fn_f64, scalk_string_free, scalk_toggle_comment,
};
use serde_json::Value;

struct TestEngine(*mut scalk_core::ffi::ScalkEngine);

impl TestEngine {
    fn new() -> Self {
        let ptr = scalk_engine_new();
        assert!(!ptr.is_null());
        Self(ptr)
    }

    fn configure(
        &self,
        exact_mode: bool,
        deg_mode: bool,
        display_digits: u32,
        format_mode: u8,
        pretty_units: bool,
    ) {
        // SAFETY: `self.0` is a live engine allocated by `scalk_engine_new`.
        unsafe {
            scalk_engine_configure(
                self.0,
                exact_mode,
                deg_mode,
                display_digits,
                format_mode,
                pretty_units,
            );
        }
    }

    fn reset(&self) {
        // SAFETY: `self.0` is a live engine allocated by `scalk_engine_new`.
        unsafe {
            scalk_engine_reset(self.0);
        }
    }

    fn eval(&self, expr: &str) -> Value {
        let c_expr = CString::new(expr).unwrap();
        // SAFETY: `self.0` and `c_expr` are valid for the duration of this call; returned pointer is freed below.
        let raw = unsafe { scalk_eval_json(self.0, c_expr.as_ptr()) };
        assert!(!raw.is_null());
        // SAFETY: `raw` is a valid NUL-terminated UTF-8 string returned by `scalk_eval_json`.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: `raw` was returned by `scalk_eval_json` and is freed once.
        unsafe { scalk_string_free(raw) };
        serde_json::from_str(&s).unwrap_or_else(|e| panic!("invalid JSON from eval({expr}): {e}: {s}"))
    }

    fn eval_ok_primary(&self, expr: &str) -> String {
        let v = self.eval(expr);
        assert_eq!(v["ok"], Value::Bool(true), "expr `{expr}` failed: {v}");
        v["primary"].as_str().unwrap().to_string()
    }

    fn eval_preview(&self, expr: &str) -> Value {
        let c_expr = CString::new(expr).unwrap();
        // SAFETY: `self.0` and `c_expr` are valid for the duration of this call; returned pointer freed below.
        let raw = unsafe { scalk_eval_preview_json(self.0, c_expr.as_ptr()) };
        assert!(!raw.is_null());
        // SAFETY: `raw` is a valid NUL-terminated UTF-8 string returned by `scalk_eval_preview_json`.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: `raw` was returned by `scalk_eval_preview_json` and is freed once.
        unsafe { scalk_string_free(raw) };
        serde_json::from_str(&s).unwrap_or_else(|e| panic!("invalid JSON from preview({expr}): {e}: {s}"))
    }

    fn user_bindings(&self) -> Value {
        // SAFETY: `self.0` is a live engine allocated by `scalk_engine_new`.
        let raw = unsafe { scalk_list_user_bindings_json(self.0) };
        assert!(!raw.is_null());
        // SAFETY: valid NUL-terminated UTF-8 from `scalk_list_user_bindings_json`.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: freed once.
        unsafe { scalk_string_free(raw) };
        serde_json::from_str(&s).unwrap()
    }

    fn sample_fn(&self, expr: &str, var_name: &str, x_min: f64, x_max: f64, count: usize) -> Vec<f64> {
        let c_expr = CString::new(expr).unwrap();
        let c_var = CString::new(var_name).unwrap();
        let mut buf = vec![0.0_f64; count.max(1)];
        // SAFETY: `self.0`, `c_expr`, `c_var`, and `buf` are valid for `count` samples.
        let written = unsafe {
            scalk_sample_fn_f64(
                self.0,
                c_expr.as_ptr(),
                c_var.as_ptr(),
                x_min,
                x_max,
                count,
                buf.as_mut_ptr(),
            )
        };
        buf.truncate(written);
        buf
    }

    fn eval_buffer(&self, buf: &str) -> Value {
        let c_buf = CString::new(buf).unwrap();
        // SAFETY: `self.0` and `c_buf` are valid; returned pointer freed below.
        let raw = unsafe { scalk_eval_buffer_json(self.0, c_buf.as_ptr()) };
        assert!(!raw.is_null());
        // SAFETY: valid NUL-terminated UTF-8 from `scalk_eval_buffer_json`.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: freed once.
        unsafe { scalk_string_free(raw) };
        serde_json::from_str(&s).unwrap()
    }

    fn catalog(&self) -> Value {
        // SAFETY: `self.0` is valid.
        let raw = unsafe { scalk_catalog_json(self.0) };
        assert!(!raw.is_null());
        // SAFETY: valid NUL-terminated UTF-8.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: freed once.
        unsafe { scalk_string_free(raw) };
        serde_json::from_str(&s).unwrap()
    }

    fn export_markdown(&self, buf: &str, name: &str) -> String {
        let c_buf = CString::new(buf).unwrap();
        let c_name = CString::new(name).unwrap();
        // SAFETY: valid pointers; returned pointer freed below.
        let raw = unsafe { scalk_export_markdown(self.0, c_buf.as_ptr(), c_name.as_ptr()) };
        assert!(!raw.is_null());
        // SAFETY: valid UTF-8 C string.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: freed once.
        unsafe { scalk_string_free(raw) };
        s
    }

    fn export_session_json(&self, buf: &str, name: &str) -> Value {
        let c_buf = CString::new(buf).unwrap();
        let c_name = CString::new(name).unwrap();
        // SAFETY: valid pointers; returned pointer freed below.
        let raw = unsafe { scalk_export_session_json(self.0, c_buf.as_ptr(), c_name.as_ptr()) };
        assert!(!raw.is_null());
        // SAFETY: valid UTF-8 C string.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: freed once.
        unsafe { scalk_string_free(raw) };
        serde_json::from_str(&s).unwrap()
    }

    fn export_csv(&self, buf: &str) -> String {
        let c_buf = CString::new(buf).unwrap();
        // SAFETY: valid pointers; returned pointer freed below.
        let raw = unsafe { scalk_export_csv(self.0, c_buf.as_ptr()) };
        assert!(!raw.is_null());
        // SAFETY: valid UTF-8 C string.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: freed once.
        unsafe { scalk_string_free(raw) };
        s
    }
}

impl Drop for TestEngine {
    fn drop(&mut self) {
        // SAFETY: `self.0` was created by `scalk_engine_new` and is freed once on drop.
        unsafe { scalk_engine_free(self.0) };
    }
}

#[test]
fn hybrid_prefix_pemdas_equations_and_lisp() {
    let eng = TestEngine::new();
    // Bare prefix
    assert_eq!(eng.eval_ok_primary("* 5 6"), "30");
    assert_eq!(eng.eval_ok_primary("+ 1 2 3 4"), "10");
    // PEMDAS
    assert_eq!(eng.eval_ok_primary("(2 + 3) * 4 + 2^10"), "1044");
    // Algebraic function & variable equations
    eng.eval_ok_primary("f(x) = x^2 + 2*x + 1");
    assert_eq!(eng.eval_ok_primary("f(5)"), "36");
    eng.eval_ok_primary("hyp(a, b) = sqrt(a^2 + b^2)");
    assert_eq!(eng.eval_ok_primary("hyp(3, 4)"), "5");
    eng.eval_ok_primary("r = 5");
    assert_eq!(eng.eval_ok_primary("r * 2"), "10");
    // Lisp-1 S-expressions, closures, let/let*, TCO
    assert_eq!(eng.eval_ok_primary("(* 5 6)"), "30");
    assert_eq!(eng.eval_ok_primary("^ 2 10"), "1024");
    assert_eq!(eng.eval_ok_primary("(^ 3 4)"), "81");
    eng.eval_ok_primary("(defun area (r) (* pi (^ r 2)))");
    assert!(eng.eval_ok_primary("(area 3)").starts_with("28.2743"));
    assert_eq!(eng.eval_ok_primary("(let* ((a 3) (b (+ a 4))) (* a b))"), "21");
    eng.eval_ok_primary("(defun sum-to (n acc) (if (= n 0) acc (sum-to (- n 1) (+ acc n))))");
    assert_eq!(eng.eval_ok_primary("(sum-to 500 0)"), "125250");
    // Reset clears user bindings
    eng.reset();
    let err = eng.eval("r");
    assert_eq!(err["ok"], Value::Bool(false));
}

#[test]
fn exact_rationals_bigints_complex_and_uncertainty() {
    let eng = TestEngine::new();
    let r = eng.eval("(+ 1/3 1/6)");
    assert_eq!(r["ok"], Value::Bool(true));
    assert_eq!(r["primary"], "1/2");
    assert_eq!(r["exact"], Value::Bool(true));
    assert_eq!(r["secondary_is_exact"], Value::Bool(true));

    // Big integer exactness
    assert_eq!(
        eng.eval_ok_primary("2^100"),
        "1267650600228229401496703205376"
    );
    assert_eq!(eng.eval_ok_primary("(fib 50)"), "12586269025");
    assert_eq!(eng.eval_ok_primary("(factorial 20)"), "2432902008176640000");

    // Complex numbers
    assert_eq!(eng.eval_ok_primary("(sqrt -1)"), "i");
    let euler = eng.eval_ok_primary("(exp (* i pi))");
    assert!(euler.starts_with("-1"), "expected e^(i*pi) ~ -1, got {euler}");

    // GUM uncertainty
    let unc = eng.eval("(+- 10 0.5)");
    assert_eq!(unc["ok"], Value::Bool(true));
    assert_eq!(unc["type"], "unc");

    // Angle mode configuration (Deg vs Rad): sin(30°) = exact 1/2
    eng.configure(true, true, 12, 0, true);
    let s30 = eng.eval("(sin 30)");
    assert_eq!(s30["ok"], Value::Bool(true));
    assert_eq!(s30["primary"], "1/2");
    assert!(s30["secondary"].as_str().unwrap_or("").contains("0.5"));
}

#[test]
fn units_codata_and_chemistry() {
    let eng = TestEngine::new();
    // HVAC / velocity conversion: 100 fpm = 0.508 m/s exact
    let v = eng.eval("cv 100 fpm m/s");
    assert_eq!(v["ok"], Value::Bool(true));
    assert_eq!(v["type"], "qty");
    let prim = v["primary"].as_str().unwrap();
    let sec = v["secondary"].as_str().unwrap_or("");
    assert!(
        prim.contains("0.508") || sec.contains("0.508") || prim.contains("127/250"),
        "expected 0.508 or 127/250 m/s, got primary={prim}, secondary={sec}"
    );

    // Affine temperatures: 212 degF = 100 degC
    let t = eng.eval_ok_primary("cv 212 degF degC");
    assert!(t.contains("100"), "212 F -> C got {t}");

    // Pressure / energy / flow / power (exact mode gives exact rational + decimal secondary!)
    let p = eng.eval("cv 1 atm psi");
    assert_eq!(p["ok"], Value::Bool(true));
    assert!(
        p["secondary"].as_str().unwrap_or("").contains("14.6959"),
        "1 atm -> psi secondary got {p}"
    );
    let e = eng.eval_ok_primary("cv 1 kWh MJ");
    assert!(e.contains("3.6") || e.contains("18/5"), "1 kWh -> MJ got {e}");
    let flow = eng.eval("cv 1000 cfm L/s");
    assert_eq!(flow["ok"], Value::Bool(true));
    assert!(flow["secondary"].as_str().unwrap_or("").contains("471.947"), "1000 cfm -> L/s got {flow}");
    let hp = eng.eval("cv 1 hp W");
    assert_eq!(hp["ok"], Value::Bool(true));
    let hp_str = format!("{} {}", hp["primary"], hp["secondary"]);
    assert!(hp_str.contains("745.699") || hp_str.contains("745.7"), "1 hp -> W got {hp}");
    let ev_j = eng.eval("cv 1 eV J");
    assert_eq!(ev_j["ok"], Value::Bool(true));
    assert!(
        ev_j["secondary"].as_str().unwrap_or("").contains("1.602176634"),
        "1 eV -> J got {ev_j}"
    );

    // CODATA 2022 constants
    let c = eng.eval_ok_primary("phys:c");
    assert!(c.contains("299792458"), "phys:c got {c}");

    // Chemistry: 118-element periodic table + hydrate molar mass + formula-counts
    let mm = eng.eval_ok_primary(r#"(molar-mass "CuSO4·5H2O")"#);
    assert!(mm.contains("249.677"), "CuSO4·5H2O molar mass got {mm}");
    let fe = eng.eval_ok_primary("(element 'Fe)");
    assert!(fe.contains("Iron") || fe.contains("55.845"), "element Fe got {fe}");
    let fc = eng.eval_ok_primary(r#"(formula-counts "C6H12O6")"#);
    assert!(fc.contains('C') && fc.contains("12"), "formula-counts C6H12O6 got {fc}");
}

#[test]
fn cas_linalg_calculus_dsp_special_stats_and_number_theory() {
    let eng = TestEngine::new();
    // Symbolic CAS
    let sd = eng.eval_ok_primary("(sym-deriv '(+ (* x x) (* 2 x) 1) 'x)");
    assert!(sd.contains('x'), "sym-deriv got {sd}");
    let simp = eng.eval_ok_primary("(simplify '(+ (* 0 x) (* 1 y)))");
    assert_eq!(simp, "y");

    // Linear algebra
    assert_eq!(eng.eval_ok_primary("(det [[1 2] [3 4]])"), "-2");
    assert_eq!(eng.eval_ok_primary("(trace [[1 2] [3 4]])"), "5");
    assert_eq!(eng.eval_ok_primary("(dot [1 2 3] [4 5 6])"), "32");
    assert_eq!(eng.eval_ok_primary("(cross [1 0 0] [0 1 0])"), "[0 0 1]");

    // Numerical calculus
    let deriv = eng.eval_ok_primary("(deriv (lambda (x) (* x x x)) 2)");
    assert!(deriv.starts_with("12."), "d/dx x^3 at 2 got {deriv}");
    let integ = eng.eval_ok_primary("(integrate (lambda (x) (* x x)) 0 3)");
    assert!(integ.starts_with("9.") || integ == "9", "int_0^3 x^2 dx got {integ}");

    // DSP FFT round-trip
    let fft = eng.eval_ok_primary("(fft [1 0 0 0])");
    assert!(fft.contains('1'), "fft got {fft}");

    // Special functions (verify accuracy of pure-Rust dashu implementations)
    let g5 = eng.eval_ok_primary("(gamma 5)");
    assert!(g5.starts_with("24"), "gamma(5) got {g5}");
    let e0 = eng.eval_ok_primary("(erf 0)");
    assert!(e0 == "0.0" || e0 == "0", "erf(0) got {e0}");
    let e1 = eng.eval_ok_primary("(erf 1)");
    assert!(e1.starts_with("0.842700792949"), "erf(1) got {e1}");
    let dg1 = eng.eval_ok_primary("(digamma 1)");
    assert!(dg1.starts_with("-0.5772156649"), "digamma(1) got {dg1}");
    let z2 = eng.eval_ok_primary("(zeta 2)");
    assert!(z2.starts_with("1.644934066"), "zeta(2) got {z2}");
    let j0_1 = eng.eval_ok_primary("(j0 1)");
    assert!(j0_1.starts_with("0.76519768655"), "j0(1) got {j0_1}");
    let lw1 = eng.eval_ok_primary("(lambert-w 1)");
    assert!(lw1.starts_with("0.5671432904"), "lambert-w(1) got {lw1}");

    // Linear algebra inv & solve
    let inv = eng.eval_ok_primary("(det (inv [[4 7] [2 6]]))");
    assert_eq!(inv, "1/10");
    assert_eq!(eng.eval_ok_primary("(solve [[2 1] [1 3]] [5 10])"), "[1 3]");

    // Numerical root finding
    let rt = eng.eval_ok_primary("(newton (lambda (x) (- (* x x) 2)) 1.5)");
    assert!(rt.starts_with("1.41421356237"), "newton sqrt(2) got {rt}");

    // Stats & number theory
    assert_eq!(eng.eval_ok_primary("(mean [2 4 6 8])"), "5");
    assert_eq!(eng.eval_ok_primary("(median [1 9 3 7 5])"), "5");
    let ncdf = eng.eval_ok_primary("(norm-cdf 0)");
    assert!(ncdf.starts_with("0.5"), "norm-cdf(0) got {ncdf}");

    assert_eq!(eng.eval_ok_primary("(prime? 104729)"), "#t");
    assert_eq!(eng.eval_ok_primary("(prime? 104730)"), "#f");
    assert_eq!(eng.eval_ok_primary("(gcd 48 18)"), "6");
    assert_eq!(eng.eval_ok_primary("(lcm 12 18)"), "36");
    assert_eq!(eng.eval_ok_primary("(ncr 10 3)"), "120");
    assert_eq!(eng.eval_ok_primary("(npr 10 3)"), "720");
    let fac = eng.eval_ok_primary("(factor 360)");
    assert!(fac.contains('2') && fac.contains('3') && fac.contains('5'), "factor 360 got {fac}");
}

#[test]
fn buffer_comments_exports_catalog_and_null_safety() {
    let eng = TestEngine::new();
    let buf = ";; HVAC Check\n* 5 6\n# Velocity\ncv 100 fpm m/s\n// End\n";

    let ev = eng.eval_buffer(buf);
    assert_eq!(ev["ok"], Value::Bool(true));
    let entries = ev["entries"].as_array().unwrap();
    assert!(entries.len() >= 5, "expected comments + evals, got {entries:?}");
    assert_eq!(entries[0]["is_comment"], Value::Bool(true));
    assert_eq!(entries[1]["is_comment"], Value::Bool(false));
    assert_eq!(entries[1]["result"]["primary"], "30");
    assert!(ev["ans"].is_object());

    // Markdown export
    let md = eng.export_markdown(buf, "hvac.scalk");
    assert!(md.contains("# scalk Math Notebook"));
    assert!(md.contains("30"));

    // RFC 8259 Session JSON export
    let js = eng.export_session_json(buf, "hvac.scalk");
    assert_eq!(js["schema_version"], "1.0.0");
    assert!(js["entries"].is_array());

    // RFC 4180 CSV export
    let csv = eng.export_csv(buf);
    assert!(csv.starts_with("index,line,col,status,type,exact,expression"));
    assert!(csv.contains("30"));

    // Catalog JSON
    let cat = eng.catalog();
    assert!(cat["units"].as_array().unwrap().len() >= 80);
    assert!(cat["functions"].as_array().unwrap().len() >= 100);
    assert!(cat["constants"].as_array().unwrap().len() >= 31);
    assert_eq!(cat["elements"].as_array().unwrap().len(), 118);

    // Toggle comment round-trip
    let line = CString::new("* 5 6").unwrap();
    // SAFETY: valid C string; returned pointer freed below.
    let raw_c = unsafe { scalk_toggle_comment(line.as_ptr(), 0, 5) };
    // SAFETY: valid UTF-8 C string.
    let tc1: Value = serde_json::from_str(unsafe { CStr::from_ptr(raw_c) }.to_str().unwrap()).unwrap();
    // SAFETY: freed once.
    unsafe { scalk_string_free(raw_c) };
    assert_eq!(tc1["commented"], Value::Bool(true));
    let commented_text = tc1["text"].as_str().unwrap().to_string();
    assert!(commented_text.starts_with("; "));

    let line2 = CString::new(commented_text).unwrap();
    // SAFETY: valid C string; returned pointer freed below.
    let raw_u = unsafe { scalk_toggle_comment(line2.as_ptr(), 0, line2.as_bytes().len()) };
    // SAFETY: valid UTF-8 C string.
    let tc2: Value = serde_json::from_str(unsafe { CStr::from_ptr(raw_u) }.to_str().unwrap()).unwrap();
    // SAFETY: freed once.
    unsafe { scalk_string_free(raw_u) };
    assert_eq!(tc2["commented"], Value::Bool(false));
    assert_eq!(tc2["text"], "* 5 6");

    // Null-safety smoke test (must not crash or UB)
    // SAFETY: null pointers are explicitly handled gracefully by all FFI functions.
    unsafe {
        scalk_engine_reset(std::ptr::null_mut());
        scalk_engine_free(std::ptr::null_mut());
        scalk_string_free(std::ptr::null_mut());
        let null_eval = scalk_eval_json(std::ptr::null_mut(), std::ptr::null());
        assert!(!null_eval.is_null());
        let ne: Value = serde_json::from_str(CStr::from_ptr(null_eval).to_str().unwrap()).unwrap();
        assert_eq!(ne["ok"], Value::Bool(false));
        scalk_string_free(null_eval);
    }
}

#[test]
fn ffi_preview_user_bindings_and_function_sampling() {
    let eng = TestEngine::new();
    assert_eq!(eng.user_bindings().as_array().unwrap().len(), 0);

    // Define user bindings
    eng.eval_ok_primary("r = 5");
    eng.eval_ok_primary("f(x) = x^2 + 1");
    eng.eval_ok_primary("hyp(a, b) = sqrt(a^2 + b^2)");
    assert_eq!(eng.eval_ok_primary("100"), "100"); // ans = 100

    // User bindings listing
    let bindings = eng.user_bindings();
    let arr = bindings.as_array().unwrap();
    assert_eq!(arr.len(), 3);
    assert_eq!(arr[0]["name"], "f");
    assert_eq!(arr[0]["kind"], "function");
    assert_eq!(arr[0]["signature"], "f(x)");
    assert_eq!(arr[1]["name"], "hyp");
    assert_eq!(arr[1]["kind"], "function");
    assert_eq!(arr[1]["signature"], "hyp(a, b)");
    assert_eq!(arr[2]["name"], "r");
    assert_eq!(arr[2]["kind"], "variable");
    assert_eq!(arr[2]["signature"], "r");
    assert_eq!(arr[2]["preview"], "5");

    // Non-mutating preview sees session bindings & ans, auto-closes parens, ignores dangling ops
    let p1 = eng.eval_preview("r * 2 + 1");
    assert_eq!(p1["ok"], Value::Bool(true));
    assert_eq!(p1["primary"], "11");
    assert_eq!(eng.eval_preview("(2 + 3")["primary"], "5");
    assert_eq!(eng.eval_preview("(+ 1 (* 2 3")["primary"], "7");
    assert_eq!(eng.eval_preview("[1 2 3")["primary"], "[1 2 3]");
    assert_eq!(eng.eval_preview("2 + ")["primary"], "2");
    assert_eq!(eng.eval_preview("2 + 3 * ")["primary"], "5");
    assert_eq!(eng.eval_preview("(2 + 3) + ")["primary"], "5");
    assert_eq!(eng.eval_preview("2 + (")["primary"], "2");
    assert_eq!(eng.eval_preview("   ")["ok"], Value::Bool(false));
    assert_eq!(eng.eval_preview("; just a comment")["ok"], Value::Bool(false));
    // Preview must NOT mutate `ans` or bindings!
    assert_eq!(eng.eval_ok_primary("ans"), "100");
    assert_eq!(eng.user_bindings().as_array().unwrap().len(), 3);

    // Preview rejects mutating forms, I/O, and mode setters
    for forbidden in [
        "x = 42",
        "g(x) = x + 1",
        "(define y 99)",
        "(defun h (x) x)",
        "(setq r 999)",
        "(set! r 999)",
        "(reset!)",
        "(undef r)",
        "(defunit foo 2 m)",
        r#"(load "x.scalk")"#,
        r#"(export-csv "a.csv" [1 2])"#,
        r#"(export-json "a.json" [1 2])"#,
        "(angle-mode 'deg)",
        "(digits 30)",
        "(exact-mode 'float)",
        "(precision 128)",
        "(format-mode 'sci)",
    ] {
        let rej = eng.eval_preview(forbidden);
        assert_eq!(
            rej["ok"],
            Value::Bool(false),
            "preview unexpectedly allowed `{forbidden}`: {rej}"
        );
    }
    // 0-arg mode getters still work in preview (needed by prelude functions like z->polar)
    assert_eq!(eng.eval_preview("(angle-mode)")["ok"], Value::Bool(true));
    assert_eq!(eng.eval_preview("(z->polar 3+4i)")["ok"], Value::Bool(true));
    assert_eq!(eng.eval_ok_primary("r"), "5");

    // Tight 25,000-step fuel cap in preview terminates infinite loops fast
    let inf = eng.eval_preview("(let loop ((n 0)) (loop (+ n 1)))");
    assert_eq!(inf["ok"], Value::Bool(false));
    assert_eq!(inf["kind"], "overflow");

    // Function sampling: bare user closure name `f`
    let ys = eng.sample_fn("f", "x", -2.0, 2.0, 5);
    assert_eq!(ys.len(), 5);
    for (got, exp) in ys.iter().zip([5.0, 2.0, 1.0, 2.0, 5.0]) {
        assert!((got - exp).abs() < 1e-12, "expected {exp}, got {got}");
    }

    // Function sampling: bare builtin name `sin`
    let sins = eng.sample_fn("sin", "x", 0.0, std::f64::consts::PI, 3);
    assert_eq!(sins.len(), 3);
    assert!(sins[0].abs() < 1e-12);
    assert!((sins[1] - 1.0).abs() < 1e-12);
    assert!(sins[2].abs() < 1e-12);

    // Function sampling: expression with custom variable name `t`
    let lin = eng.sample_fn("2t + 1", "t", 0.0, 4.0, 5);
    assert_eq!(lin, vec![1.0, 3.0, 5.0, 7.0, 9.0]);

    // Function sampling: asymptotes & domain errors write NaN
    let inv = eng.sample_fn("1 / x", "x", -1.0, 1.0, 3);
    assert_eq!(inv.len(), 3);
    assert!((inv[0] + 1.0).abs() < 1e-12);
    assert!(inv[1].is_nan(), "expected NaN at x=0, got {}", inv[1]);
    assert!((inv[2] - 1.0).abs() < 1e-12);

    let sq = eng.sample_fn("sqrt(x)", "x", -1.0, 1.0, 3);
    assert!(sq[0].is_nan(), "expected NaN for sqrt(-1), got {}", sq[0]);
    assert!(sq[1].abs() < 1e-12);
    assert!((sq[2] - 1.0).abs() < 1e-12);

    // Count clamping at 512
    let clamped = eng.sample_fn("x", "x", 0.0, 1.0, 1000);
    assert_eq!(clamped.len(), 512);
    assert!((clamped[0] - 0.0).abs() < 1e-12);
    assert!((clamped[511] - 1.0).abs() < 1e-12);

    // Null safety for new C ABI functions
    // SAFETY: null pointers are explicitly guarded in all FFI exports.
    unsafe {
        let p = scalk_eval_preview_json(std::ptr::null_mut(), std::ptr::null());
        assert!(!p.is_null());
        let pv: Value = serde_json::from_str(CStr::from_ptr(p).to_str().unwrap()).unwrap();
        assert_eq!(pv["ok"], Value::Bool(false));
        scalk_string_free(p);

        let b = scalk_list_user_bindings_json(std::ptr::null_mut());
        assert!(!b.is_null());
        assert_eq!(CStr::from_ptr(b).to_str().unwrap(), "[]");
        scalk_string_free(b);

        let n = scalk_sample_fn_f64(
            std::ptr::null_mut(),
            std::ptr::null(),
            std::ptr::null(),
            0.0,
            1.0,
            10,
            std::ptr::null_mut(),
        );
        assert_eq!(n, 0);
    }

    eng.reset();
    assert_eq!(eng.user_bindings().as_array().unwrap().len(), 0);
}

#[test]
fn parser_ergonomics_unicode_compact_sub_and_implicit_mul() {
    let eng = TestEngine::new();

    // Auto-close unbalanced parens/brackets on normal eval
    assert_eq!(eng.eval_ok_primary("(2 + 3"), "5");
    assert_eq!(eng.eval_ok_primary("(+ 1 (* 2 3"), "7");
    assert_eq!(eng.eval_ok_primary("[1 2 3"), "[1 2 3]");
    assert_eq!(eng.eval_ok_primary("sqrt(81"), "9");

    // Unicode operator normalization: ×, ÷, −, –, ±, √
    assert_eq!(eng.eval_ok_primary("3 × 4"), "12");
    assert_eq!(eng.eval_ok_primary("3×4"), "12");
    assert_eq!(eng.eval_ok_primary("(× 5 6)"), "30");
    assert_eq!(eng.eval_ok_primary("10 ÷ 2"), "5");
    assert_eq!(eng.eval_ok_primary("10÷2"), "5");
    assert_eq!(eng.eval_ok_primary("10 − 5"), "5");
    assert_eq!(eng.eval_ok_primary("10−5"), "5");
    assert_eq!(eng.eval_ok_primary("10 – 5"), "5");
    assert_eq!(eng.eval_ok_primary("10–5"), "5");
    assert_eq!(eng.eval_ok_primary("√9"), "3");
    assert_eq!(eng.eval_ok_primary("√(9)"), "3");
    assert_eq!(eng.eval_ok_primary("√(3^2 + 4^2)"), "5");
    assert_eq!(eng.eval_ok_primary("√ 9"), "3");
    assert_eq!(eng.eval_ok_primary("(√ 9)"), "3");
    assert_eq!(eng.eval_ok_primary("√9 + 1"), "4");
    assert_eq!(eng.eval_ok_primary("2√9"), "6");
    assert_eq!(eng.eval_ok_primary("√√16"), "2");
    let u1 = eng.eval("10 ± 0.5");
    assert_eq!(u1["ok"], Value::Bool(true));
    assert_eq!(u1["type"], "unc");
    let u2 = eng.eval("10±0.5");
    assert_eq!(u2["ok"], Value::Bool(true));
    assert_eq!(u2["type"], "unc");
    let u3 = eng.eval("(± 10 0.5)");
    assert_eq!(u3["ok"], Value::Bool(true));
    assert_eq!(u3["type"], "unc");

    // Compact subtraction `10-5` while preserving kebab-case symbols, scientific notation, complex, and negative exponents
    assert_eq!(eng.eval_ok_primary("10-5"), "5");
    assert_eq!(eng.eval_ok_primary("10-5-2"), "3");
    assert_eq!(eng.eval_ok_primary("2^-3"), "1/8");
    let sci = eng.eval_ok_primary("1e-5");
    assert!(sci.contains("1e-5") || sci.contains("0.00001"), "1e-5 got {sci}");
    assert_eq!(eng.eval_ok_primary("3-4i"), "3-4i");
    assert!(eng.eval_ok_primary("(sym-deriv '(* x x) 'x)").contains('x'));
    assert!(eng.eval_ok_primary("euler-gamma").starts_with("0.57721566"));
    assert!(eng.eval_ok_primary("(deg->rad 180)").starts_with("3.14159265"));

    // Implicit multiplication without breaking Lisp prefix forms
    eng.eval_ok_primary("x = 4");
    assert!(eng.eval_ok_primary("2pi").starts_with("6.28318530"));
    assert!(eng.eval_ok_primary("2π").starts_with("6.28318530"));
    assert_eq!(eng.eval_ok_primary("3x"), "12");
    assert_eq!(eng.eval_ok_primary("2x^2 + 3x + 1"), "45");
    assert_eq!(eng.eval_ok_primary("2(3+4)"), "14");
    assert_eq!(eng.eval_ok_primary("(2+3)(4+5)"), "45");
    assert_eq!(eng.eval_ok_primary("(2+3)x"), "20");
    assert_eq!(eng.eval_ok_primary("(2+3)2"), "10");
    assert!(eng.eval_ok_primary("2sin(pi/2)").starts_with('2'));
    assert!(eng.eval_ok_primary("2e").starts_with("5.43656365"));
    // Classic Lisp prefix forms, hex literals, and complex literals remain intact
    eng.eval_ok_primary("(defun dbl (n) (* 2 n))");
    assert_eq!(eng.eval_ok_primary("(dbl x)"), "8");
    assert_eq!(eng.eval_ok_primary("(+ 2 3)"), "5");
    assert_eq!(eng.eval_ok_primary("((fn (n) (+ n 1)) 9)"), "10");
    assert_eq!(eng.eval_ok_primary("0xff"), "255");
    assert_eq!(eng.eval_ok_primary("3i"), "3i");
}

#[test]
fn performance_env_frame_reclamation_catalog_cache_and_fast_sort() {
    let mut eng = Engine::new();
    let baseline = eng.env_frame_count();
    assert_eq!(baseline, 3); // root + prelude + session

    // Repeated eval_buffer_fresh must NOT leak EnvFrames
    let buf = "a = 10\nf(x) = x^2 + a\nf(5)\n";
    for _ in 0..50 {
        let out = eng.eval_buffer_fresh(buf).unwrap();
        assert_eq!(out.len(), 3);
    }
    assert_eq!(
        eng.env_frame_count(),
        baseline,
        "eval_buffer_fresh leaked EnvFrames"
    );

    // Non-escaping recursive call frames are reclaimed immediately
    eng.eval_live("(defun sum-to (n acc) (if (= n 0) acc (sum-to (- n 1) (+ acc n))))")
        .unwrap();
    for _ in 0..20 {
        let v = eng.eval_live("(sum-to 200 0)").unwrap();
        assert_eq!(v.as_i64(), Some(20100));
    }
    assert_eq!(
        eng.env_frame_count(),
        baseline,
        "non-escaping recursive frames were not reclaimed"
    );

    // Escaping closure frames ARE preserved so lexical capture stays valid
    eng.eval_live("(define make-adder (fn (n) (fn (x) (+ x n))))").unwrap();
    eng.eval_live("(define add7 (make-adder 7))").unwrap();
    let sum = eng.eval_live("(add7 10)").unwrap();
    assert_eq!(sum.as_i64(), Some(17));
    assert!(eng.env_frame_count() > baseline);

    // Preview & sampling never leak frames
    let before_preview = eng.env_frame_count();
    for _ in 0..20 {
        let _ = eng.eval_preview("(let ((t 5)) (* t t))").unwrap();
    }
    let mut ys = [0.0_f64; 64];
    eng.sample_fn_f64("add7", "x", 0.0, 10.0, &mut ys);
    assert!((ys[0] - 7.0).abs() < 1e-12);
    assert!((ys[63] - 17.0).abs() < 1e-12);
    assert_eq!(eng.env_frame_count(), before_preview);

    // Catalog JSON caching & deduplication
    let ffi_eng = TestEngine::new();
    let cat1 = ffi_eng.catalog();
    let cat2 = ffi_eng.catalog();
    assert_eq!(cat1, cat2);
    let unit_syms: Vec<&str> = cat1["units"]
        .as_array()
        .unwrap()
        .iter()
        .map(|u| u["symbol"].as_str().unwrap())
        .collect();
    for dup in ["l", "hr", "tonne", "knots", "lightyear"] {
        assert!(!unit_syms.contains(&dup), "duplicate alias `{dup}` should not appear in UNIT_TABLE catalog");
    }
    for added in ["Nm", "kWh", "mpg", "L/100km", "VA", "dBm"] {
        assert!(unit_syms.contains(&added), "expected new unit `{added}` in catalog");
    }

    // O(n log n) sort & median on 500-element reversed vector
    assert_eq!(
        ffi_eng.eval_ok_primary("(nth (sort (reverse (range 500))) 0)"),
        "0"
    );
    assert_eq!(
        ffi_eng.eval_ok_primary("(nth (sort (reverse (range 500))) 499)"),
        "499"
    );
    assert_eq!(
        ffi_eng.eval_ok_primary("(median (reverse (range 1 502)))"),
        "251"
    );
}

#[test]
fn units_v2_prettifier_dedup_new_units_and_defunit() {
    let eng = TestEngine::new();

    // Fix ukgal / ukpt / ukfloz -> μkgal prettifier bug while keeping uF -> μF
    let ukgal = eng.eval_ok_primary("(u 1 ukgal)");
    assert!(ukgal.contains("ukgal") && !ukgal.contains("μkgal"), "ukgal got {ukgal}");
    let ukpt = eng.eval_ok_primary("(u 1 ukpt)");
    assert!(ukpt.contains("ukpt") && !ukpt.contains("μkpt"), "ukpt got {ukpt}");
    let ukfloz = eng.eval_ok_primary("(u 1 ukfloz)");
    assert!(ukfloz.contains("ukfloz") && !ukfloz.contains("μkfloz"), "ukfloz got {ukfloz}");
    let ugal_rate = eng.eval_ok_primary("(u 5 ukgal/min)");
    assert!(ugal_rate.contains("ukgal") && !ugal_rate.contains("μkgal"), "ukgal/min got {ugal_rate}");
    let uf = eng.eval_ok_primary("(u 10 uF)");
    assert!(uf.contains("μF"), "uF got {uf}");

    // Deduplicated aliases still parse and convert identically
    assert!(eng.eval_ok_primary("cv 1000 ml L").contains('1'));
    assert!(eng.eval_ok_primary("cv 2 hr min").contains("120"));
    assert!(eng.eval_ok_primary("cv 1 tonne kg").contains("1000"));
    assert!(eng.eval_ok_primary("cv 1 knots knot").contains('1'));
    assert!(eng.eval_ok_primary("cv 1 lightyear ly").contains('1'));

    // New units: Nm, kWh, VA, mpg, L/100km, dBm
    assert_eq!(eng.eval_ok_primary("(u 5 Nm)"), "5 N·m");
    assert_eq!(eng.eval_ok_primary("cv 10 Nm J"), "10 J");
    // Case-sensitive nanometer `nm` still works!
    let nm_um = eng.eval_ok_primary("cv 1000 nm um");
    assert!(nm_um.contains("1 μm"), "1000 nm -> um got {nm_um}");

    let kwh = eng.eval("cv 1 kWh MJ");
    assert_eq!(kwh["ok"], Value::Bool(true));
    assert!(
        kwh["primary"].as_str().unwrap().contains("18/5")
            || kwh["secondary"].as_str().unwrap_or("").contains("3.6"),
        "1 kWh -> MJ got {kwh}"
    );
    assert_eq!(eng.eval_ok_primary("cv 2 kVA W"), "2000 W");

    // mpg <-> L/100km <-> km/L
    let l100 = eng.eval("cv 30 mpg L/100km");
    assert_eq!(l100["ok"], Value::Bool(true));
    let l100_str = format!("{} {}", l100["primary"], l100["secondary"]);
    assert!(l100_str.contains("7.840486"), "30 mpg -> L/100km got {l100}");

    let mpg = eng.eval("cv 10 L/100km mpg");
    assert_eq!(mpg["ok"], Value::Bool(true));
    let mpg_str = format!("{} {}", mpg["primary"], mpg["secondary"]);
    assert!(mpg_str.contains("23.521458"), "10 L/100km -> mpg got {mpg}");

    assert_eq!(eng.eval_ok_primary("cv 10 L/100km km/L"), "10 km/L");

    // dBm <-> W / mW
    let w30 = eng.eval_ok_primary("cv 30 dBm W");
    assert!(w30 == "1 W" || w30 == "1.0 W", "30 dBm -> W got {w30}");
    let mw0 = eng.eval_ok_primary("cv 0 dBm mW");
    assert!(mw0 == "1 mW" || mw0 == "1.0 mW", "0 dBm -> mW got {mw0}");
    let dbm1 = eng.eval_ok_primary("cv 1 W dBm");
    assert!(dbm1 == "30 dBm" || dbm1 == "30.0 dBm", "1 W -> dBm got {dbm1}");
    let dbm100 = eng.eval_ok_primary("cv 100 mW dBm");
    assert!(dbm100 == "20 dBm" || dbm100 == "20.0 dBm", "100 mW -> dBm got {dbm100}");
    assert_eq!(eng.eval("cv -1 W dBm")["ok"], Value::Bool(false));

    // defunit custom units (both 3-arg and 2-arg qty form)
    let def_sm = eng.eval_ok_primary("(defunit smoot 1.7018 m)");
    assert!(def_sm == "1 smoot" || def_sm == "1.0 smoot", "defunit smoot got {def_sm}");
    let sm = eng.eval_ok_primary("cv 10 smoot m");
    assert!(sm.starts_with("17.018"), "10 smoot -> m got {sm}");
    let def_hs = eng.eval_ok_primary("(defunit half-smoot (u 0.5 smoot))");
    assert!(def_hs == "1 half-smoot" || def_hs == "1.0 half-smoot", "defunit half-smoot got {def_hs}");
    let hs = eng.eval_ok_primary("cv 2 half-smoot smoot");
    assert!(hs == "1 smoot" || hs == "1.0 smoot", "2 half-smoot -> smoot got {hs}");

    // Reset clears custom units
    eng.reset();
    assert_eq!(eng.eval("u 1 smoot")["ok"], Value::Bool(false));
}

#[test]
fn cas_v2_simplify_expand_integrate_solve_linear_and_rk45_precision() {
    let eng = TestEngine::new();

    // simplify: combine like terms & powers
    assert_eq!(eng.eval_ok_primary("(simplify '(+ x x))"), "(* 2 x)");
    assert_eq!(eng.eval_ok_primary("(simplify '(+ (* 2 x) (* 3 x)))"), "(* 5 x)");
    assert_eq!(eng.eval_ok_primary("(simplify '(- (* 3 x) x))"), "(* 2 x)");
    assert_eq!(eng.eval_ok_primary("(simplify '(* x x))"), "(expt x 2)");
    assert_eq!(eng.eval_ok_primary("(simplify '(* x (expt x 2)))"), "(expt x 3)");
    assert_eq!(eng.eval_ok_primary("(simplify '(* (expt x 2) (expt x 3)))"), "(expt x 5)");
    assert_eq!(eng.eval_ok_primary("(simplify '(/ (expt x 3) x))"), "(expt x 2)");
    assert_eq!(eng.eval_ok_primary("(simplify '(+ (* x y) (* y x)))"), "(* 2 x y)");

    // expand
    assert_eq!(
        eng.eval_ok_primary("(sym-subst (expand '(expt (+ x 1) 2)) 'x 5)"),
        "36"
    );
    assert_eq!(
        eng.eval_ok_primary("(sym-subst (expand '(* (+ x 1) (- x 1))) 'x 5)"),
        "24"
    );
    let exp_str = eng.eval_ok_primary("(expand '(* (+ x 1) (+ x 2)))");
    assert!(
        exp_str.contains("(expt x 2)") && exp_str.contains("(* 3 x)") && exp_str.contains('2'),
        "expand (x+1)(x+2) got {exp_str}"
    );

    // solve-linear: strict linearity check
    assert_eq!(eng.eval_ok_primary("(solve-linear '(+ (* 2 x) 6) 'x)"), "-3");
    assert_eq!(eng.eval_ok_primary("(solve-linear '(* 2 (+ x 3)) 'x)"), "-3");
    assert_eq!(eng.eval_ok_primary("(solve-linear '(- (* 3 x) 7) 'x)"), "7/3");
    // Non-linear & degenerate expressions MUST error!
    assert_eq!(eng.eval("(solve-linear '(+ (* x x) -4) 'x)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("(solve-linear '(sin x) 'x)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("(solve-linear '(* (+ x 1) (+ x 2)) 'x)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("(solve-linear '5 'x)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("(solve-linear '0 'x)")["ok"], Value::Bool(false));

    // Rule-based sym-integrate verified by differentiating back!
    assert_eq!(eng.eval_ok_primary("(sym-integrate '(/ 1 x) 'x)"), "(ln x)");
    assert_eq!(eng.eval_ok_primary("(sym-integrate '(cos x) 'x)"), "(sin x)");
    assert_eq!(
        eng.eval_ok_primary("(sym-deriv (sym-integrate '(+ (* 3 (expt x 2)) (* 2 x) 1) 'x) 'x)"),
        "(+ (* 3 (expt x 2)) (* 2 x) 1)"
    );
    assert_eq!(
        eng.eval_ok_primary("(sym-deriv (sym-integrate '(sin (* 2 x)) 'x) 'x)"),
        "(sin (* 2 x))"
    );
    assert_eq!(
        eng.eval_ok_primary("(sym-deriv (sym-integrate '(exp (* 3 x)) 'x) 'x)"),
        "(exp (* 3 x))"
    );
    assert_eq!(
        eng.eval_ok_primary("(sym-subst (sym-deriv (sym-integrate '(* (+ x 1) (+ x 2)) 'x) 'x) 'x 4)"),
        "30"
    );

    // Exact rational Butcher ratios in RK45 achieve >18 digits of precision (beyond f64's 15-16 digits!)
    eng.configure(true, false, 24, 0, true);
    let ode_e = eng.eval_ok_primary("(ode-solve (fn (t y) y) 1 0 1 1e-20)");
    assert!(
        ode_e.starts_with("2.718281828459045235"),
        "RK45 high-precision e expected >18 digits, got {ode_e}"
    );
}
