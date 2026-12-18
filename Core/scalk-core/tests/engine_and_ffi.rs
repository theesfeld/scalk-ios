use std::ffi::{CStr, CString};

use scalk_core::ffi::{
    scalk_catalog_json, scalk_engine_configure, scalk_engine_free, scalk_engine_new,
    scalk_engine_reset, scalk_eval_buffer_json, scalk_eval_json, scalk_export_csv,
    scalk_export_markdown, scalk_export_session_json, scalk_string_free, scalk_toggle_comment,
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
