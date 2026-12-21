use std::ffi::{CStr, CString};

use scalk_core::engine::eval::Engine;
use scalk_core::ffi::{
    scalk_analyze_fn_json, scalk_analyze_fn_opts_json, scalk_catalog_json, scalk_engine_configure,
    scalk_engine_free, scalk_engine_new, scalk_engine_reset, scalk_eval_buffer_json,
    scalk_eval_json, scalk_eval_preview_json, scalk_export_csv, scalk_export_markdown,
    scalk_export_session_json, scalk_list_user_bindings_json, scalk_reset_fx_rates,
    scalk_sample_fn_f64, scalk_set_fx_rates_json, scalk_string_free, scalk_toggle_comment,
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

    fn analyze_fn(
        &self,
        expr: &str,
        var_name: &str,
        x_min: f64,
        x_max: f64,
        sample_count: usize,
    ) -> Value {
        let c_expr = CString::new(expr).unwrap();
        let c_var = CString::new(var_name).unwrap();
        // SAFETY: `self.0`, `c_expr`, and `c_var` are valid for this call; returned string freed below.
        let raw = unsafe {
            scalk_analyze_fn_json(
                self.0,
                c_expr.as_ptr(),
                c_var.as_ptr(),
                x_min,
                x_max,
                sample_count,
            )
        };
        assert!(!raw.is_null());
        // SAFETY: `raw` is a valid NUL-terminated UTF-8 string returned by `scalk_analyze_fn_json`.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: freed once.
        unsafe { scalk_string_free(raw) };
        serde_json::from_str(&s)
            .unwrap_or_else(|e| panic!("invalid JSON from analyze_fn({expr}): {e}: {s}"))
    }

    #[allow(clippy::too_many_arguments)]
    fn analyze_fn_opts(
        &self,
        expr: &str,
        var_name: &str,
        x_min: f64,
        x_max: f64,
        sample_count: usize,
        include_integral: bool,
        include_deriv: bool,
    ) -> Value {
        let c_expr = CString::new(expr).unwrap();
        let c_var = CString::new(var_name).unwrap();
        // SAFETY: `self.0`, `c_expr`, and `c_var` are valid for this call; returned string freed below.
        let raw = unsafe {
            scalk_analyze_fn_opts_json(
                self.0,
                c_expr.as_ptr(),
                c_var.as_ptr(),
                x_min,
                x_max,
                sample_count,
                include_integral,
                include_deriv,
            )
        };
        assert!(!raw.is_null());
        // SAFETY: `raw` is a valid NUL-terminated UTF-8 string returned by `scalk_analyze_fn_opts_json`.
        let s = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_string();
        // SAFETY: freed once.
        unsafe { scalk_string_free(raw) };
        serde_json::from_str(&s)
            .unwrap_or_else(|e| panic!("invalid JSON from analyze_fn_opts({expr}): {e}: {s}"))
    }

    fn set_fx_rates(&self, json: &str) -> bool {
        let c_json = CString::new(json).unwrap();
        // SAFETY: `self.0` and `c_json` are valid for this FFI call.
        unsafe { scalk_set_fx_rates_json(self.0, c_json.as_ptr()) }
    }

    fn reset_fx_rates(&self) {
        // SAFETY: `self.0` is a live engine allocated by `scalk_engine_new`.
        unsafe {
            scalk_reset_fx_rates(self.0);
        }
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

#[test]
fn v3_inline_units_si_suffixes_arrows_and_eng_mode() {
    let eng = TestEngine::new();

    // Natural inline unit-attached literals
    assert_eq!(eng.eval_ok_primary("5ft"), "5 ft");
    assert_eq!(eng.eval_ok_primary("120V"), "120 V");
    assert_eq!(eng.eval_ok_primary("4.7kOhm"), "4.7 kΩ");
    assert_eq!(eng.eval_ok_primary("4.7kΩ"), "4.7 kΩ");
    assert_eq!(eng.eval_ok_primary("100nF"), "100 nF");
    assert_eq!(eng.eval_ok_primary("25m/s"), "25 m/s");
    assert_eq!(eng.eval_ok_primary("60mph"), "60 mph");
    assert_eq!(eng.eval_ok_primary("9.8m/s^2"), "9.8 m/s²");
    assert_eq!(eng.eval_ok_primary("10m^2"), "10 m²");
    assert_eq!(eng.eval_ok_primary("212°F"), "212 °F");
    assert_eq!(eng.eval_ok_primary("sin(90°)"), "1");

    // Inline conversion arrows (`->` and `→`)
    let len_cm = eng.eval("5ft + 18in -> cm");
    assert_eq!(len_cm["ok"], Value::Bool(true));
    let len_str = format!("{} {}", len_cm["primary"], len_cm["secondary"]);
    assert!(len_str.contains("198.12") && len_str.contains("cm"), "5ft + 18in -> cm got {len_cm}");

    let pwr_kw = eng.eval("120V * 12.5A -> kW");
    assert_eq!(pwr_kw["ok"], Value::Bool(true));
    let pwr_str = format!("{} {}", pwr_kw["primary"], pwr_kw["secondary"]);
    assert!(pwr_str.contains("1.5") && pwr_str.contains("kW"), "120V * 12.5A -> kW got {pwr_kw}");

    let vel = eng.eval("60mph -> m/s");
    assert_eq!(vel["ok"], Value::Bool(true));
    let vel_str = format!("{} {}", vel["primary"], vel["secondary"]);
    assert!(vel_str.contains("26.8224") && vel_str.contains("m/s"), "60mph -> m/s got {vel}");

    assert_eq!(eng.eval_ok_primary("212°F -> °C"), "100 °C");
    assert_eq!(eng.eval_ok_primary("5ft → in"), "60 in");
    // Spaced `<num> <unit>` literals (e.g. from sanitized paste)
    assert_eq!(eng.eval_ok_primary("-40 degF"), "-40 °F");
    assert_eq!(eng.eval_ok_primary("-40 degF -> degC"), "-40 °C");
    assert_eq!(eng.eval_ok_primary("24000 BTU/h"), "24000 BTU/h");

    // Unambiguous bare EE SI suffixes
    assert!(eng.eval_ok_primary("4.7k").starts_with("4700"));
    assert!(eng.eval_ok_primary("22u").contains("2.2e-5") || eng.eval_ok_primary("22u").contains("0.000022"));
    assert!(eng.eval_ok_primary("100n").contains("1e-7"));
    assert_eq!(eng.eval_ok_primary("10M"), "10000000");
    assert!(eng.eval_ok_primary("100p").contains("1e-10"));
    let fc = eng.eval_ok_primary("1 / (2 * pi * 4.7k * 100n)");
    assert!(fc.starts_with("338.6275"), "RC cutoff got {fc}");

    // User variables shadow units & SI suffixes cleanly
    eng.eval_ok_primary("k = 5");
    assert_eq!(eng.eval_ok_primary("4k"), "20");
    eng.eval_ok_primary("m = 3");
    assert_eq!(eng.eval_ok_primary("10m^2"), "90");
    eng.reset();

    // Backward compatibility checks
    assert_eq!(eng.eval_ok_primary("0x1e"), "30");
    assert!(eng.eval_ok_primary("1e-6").contains("1e-6"));
    assert_eq!(eng.eval_ok_primary("* 5 6"), "30");
    assert!(eng.eval_ok_primary("2pi").starts_with("6.2831853"));
    assert_eq!(eng.eval_ok_primary("2(3+4)"), "14");

    // Global Engineering mode (`format_mode == 3`) auto-scales SI quantities to clean SI prefixes
    eng.configure(true, false, 12, 3, true);
    assert_eq!(eng.eval_ok_primary("(u 250e-6 s)"), "250 μs");
    assert_eq!(eng.eval_ok_primary("(u 4700 Ohm)"), "4.7 kΩ");
    assert_eq!(eng.eval_ok_primary("120V * 12.5A"), "1.5 kW");
    assert_eq!(eng.eval_ok_primary("(u 0.005 kg)"), "5 g");
    // Offset temperatures keep their display unit
    assert_eq!(eng.eval_ok_primary("212°F -> °C"), "100 °C");
}

#[test]
fn v3_unified_equation_solver() {
    let eng = TestEngine::new();

    // Linear exact equations (spaced and compact)
    assert_eq!(eng.eval_ok_primary("solve(2*x + 5 = 13, x)"), "4");
    assert_eq!(eng.eval_ok_primary("solve(2x+5=13, x)"), "4");
    assert_eq!(eng.eval_ok_primary("solve(2*x + 5 = 12, x)"), "7/2");

    // Quadratic exact real & complex roots
    assert_eq!(eng.eval_ok_primary("solve(x^2 - 5*x + 6 = 0, x)"), "[2 3]");
    assert_eq!(eng.eval_ok_primary("solve(x^2 + 1 = 0, x)"), "[-i i]");
    // Quadratic with bracket filters to bracketed root
    assert_eq!(eng.eval_ok_primary("solve(x^2 - 5*x + 6 = 0, x, [2.5 5])"), "3");

    // Rational EE equation: 1 / (2*pi*10000*C) = 1000 -> C ≈ 1.59154943e-8
    let cap = eng.eval_ok_primary("solve(1/(2*pi*10000*C) = 1000, C)");
    assert!(cap.starts_with("1.5915494309"), "RC solve got {cap}");

    // Rational EE equation WITH inline units!
    eng.configure(true, false, 6, 3, true);
    let cap_u = eng.eval_ok_primary("solve(1/(2*pi*10kHz*C) = 1kOhm, C)");
    assert!(cap_u.starts_with("15.9155") && cap_u.contains("nF"), "unit RC solve got {cap_u}");
    eng.configure(true, false, 15, 0, true);

    // Transcendental nonlinear equation (auto-bracketed and explicitly bracketed)
    let dottie = eng.eval_ok_primary("solve(cos(x) = x, x)");
    assert!(dottie.starts_with("0.739085133215"), "cos(x)=x got {dottie}");
    let dottie_b = eng.eval_ok_primary("solve(cos(x) = x, x, [0 1])");
    assert!(dottie_b.starts_with("0.739085133215"), "cos(x)=x bracketed got {dottie_b}");

    // `=` inside `solve(...)` must NOT mutate session variables!
    eng.eval_ok_primary("x = 99");
    assert_eq!(eng.eval_ok_primary("solve(2*x + 5 = 13, x)"), "4");
    assert_eq!(eng.eval_ok_primary("x"), "99");

    // Matrix linear system `(solve A b)` remains 100% intact
    assert_eq!(eng.eval_ok_primary("(solve [[2 1] [1 3]] [5 10])"), "[1 3]");
    eng.eval_ok_primary("A = [[2 1] [1 3]]");
    eng.eval_ok_primary("b = [5 10]");
    assert_eq!(eng.eval_ok_primary("(solve A b)"), "[1 3]");
}

#[test]
fn v3_phasors_and_uncertainty_percent_chip() {
    let eng = TestEngine::new();

    // Phasors with explicit `°` work regardless of rad/deg mode
    let p0 = eng.eval("120∠0°");
    assert_eq!(p0["ok"], Value::Bool(true));
    assert_eq!(p0["type"], "complex");
    assert!(p0["primary"].as_str().unwrap().starts_with("120.0+0.0i"), "120∠0° got {p0}");

    let p60 = eng.eval("10@60°");
    assert_eq!(p60["ok"], Value::Bool(true));
    let p60_prim = p60["primary"].as_str().unwrap();
    assert!(p60_prim.starts_with("5.0+8.660254"), "10@60° got {p60}");

    let p90 = eng.eval("10∠90°");
    assert_eq!(p90["primary"], "10.0i");

    // Phasor division: 120∠0° / (4+3i) = 19.2 - 14.4i (mag 24, angle -36.8699°)
    eng.configure(true, true, 12, 0, true);
    let div = eng.eval("120∠0° / (4+3i)");
    assert_eq!(div["ok"], Value::Bool(true));
    assert_eq!(div["primary"], "19.2-14.4i");
    let div_sec = div["secondary"].as_str().unwrap_or("");
    assert!(div_sec.contains("24") && div_sec.contains("-36.869898°"), "phasor div sec got {div}");

    // Bare phasor angle honors `deg_mode`
    let bare_deg = eng.eval("10∠60");
    assert!(bare_deg["primary"].as_str().unwrap().starts_with("5.0+8.660254"), "deg mode 10∠60 got {bare_deg}");
    // Explicit `rad` overrides `deg_mode`
    let exp_rad = eng.eval("10∠0rad");
    assert!(exp_rad["primary"].as_str().unwrap().starts_with("10.0+0.0i"), "10∠0rad got {exp_rad}");

    // GUM uncertainty automatic relative-error `%` secondary chip
    let u5 = eng.eval("(+- 10 0.5)");
    assert_eq!(u5["ok"], Value::Bool(true));
    assert_eq!(u5["secondary"], "±5%");

    let u283 = eng.eval("(+- 10 0.2) * (+- 10 0.2)");
    assert_eq!(u283["ok"], Value::Bool(true));
    assert_eq!(u283["secondary"], "±2.83%");

    // Zero central value suppresses relative `%` chip
    let u0 = eng.eval("(+- 0 0.5)");
    assert_eq!(u0["ok"], Value::Bool(true));
    assert!(u0["secondary"].is_null(), "val=0 uncertainty should have null secondary, got {u0}");

    // Unit-bearing uncertainty keeps clean `±5%` without appending unit
    let u_qty = eng.eval("(+- (u 10 V) (u 0.5 V))");
    assert_eq!(u_qty["ok"], Value::Bool(true));
    assert_eq!(u_qty["secondary"], "±5%");
}

#[test]
fn v3_compound_durations_and_gregorian_dates() {
    let eng = TestEngine::new();

    // Compound duration literals + automatic `Hh Mm Ss` secondary chip
    let d1 = eng.eval("2h30m");
    assert_eq!(d1["ok"], Value::Bool(true));
    assert_eq!(d1["primary"], "150 min");
    assert_eq!(d1["secondary"], "2h 30m");

    let d2 = eng.eval("1h15m30s");
    assert_eq!(d2["ok"], Value::Bool(true));
    assert_eq!(d2["primary"], "4530 s");
    assert_eq!(d2["secondary"], "1h 15m 30s");

    let d3 = eng.eval("2h30m + 45m");
    assert_eq!(d3["ok"], Value::Bool(true));
    assert_eq!(d3["primary"], "195 min");
    assert_eq!(d3["secondary"], "3h 15m");

    let d4 = eng.eval("2h35m + 1h45m + 50m");
    assert_eq!(d4["ok"], Value::Bool(true));
    assert_eq!(d4["primary"], "310 min");
    assert_eq!(d4["secondary"], "5h 10m");

    // Inline `45m -> s` converts as minutes while `5m -> ft` stays meters and explicit `(u 45 m)` errors with Time!
    assert_eq!(eng.eval_ok_primary("45m -> s"), "2700 s");
    let m_ft = eng.eval("5m -> ft");
    assert_eq!(m_ft["ok"], Value::Bool(true));
    assert!(format!("{} {}", m_ft["primary"], m_ft["secondary"]).contains("16.404199"));
    assert_eq!(eng.eval("(+ (u 2 h) (u 45 m))")["ok"], Value::Bool(false));

    // Exact Gregorian calendar date literals & arithmetic
    let dt = eng.eval("@2026-05-01");
    assert_eq!(dt["ok"], Value::Bool(true));
    assert_eq!(dt["type"], "date");
    assert_eq!(dt["primary"], "2026-05-01");
    assert_eq!(dt["secondary"], "Fri, May 1, 2026");

    assert_eq!(eng.eval_ok_primary("@2026-05-01 + 90d"), "2026-07-30");
    assert_eq!(eng.eval_ok_primary("@2026-05-01 - 2wk"), "2026-04-17");
    assert_eq!(eng.eval_ok_primary("date-diff(@2026-01-01, @2026-12-31)"), "364 day");
    assert_eq!(eng.eval_ok_primary("date-diff(@2026-01-01, @2026-01-31)"), "30 day");
    assert_eq!(eng.eval_ok_primary("@2026-12-31 - @2026-01-01"), "364 day");

    // Leap year validation
    assert_eq!(eng.eval_ok_primary("@2024-02-29 + 1d"), "2024-03-01");
    assert_eq!(eng.eval("@2026-02-29")["ok"], Value::Bool(false));

    // `today` and `(today)` both return valid Gregorian date
    let t1 = eng.eval("today");
    let t2 = eng.eval("(today)");
    assert_eq!(t1["ok"], Value::Bool(true));
    assert_eq!(t1["type"], "date");
    assert_eq!(t1["primary"], t2["primary"]);
    assert_eq!(eng.eval_ok_primary("(date? today)"), "#t");
}

#[test]
fn v3_ffi_analyze_fn_json() {
    let eng = TestEngine::new();

    // Parabola `x^2 - 4` on [-5, 5]
    let a = eng.analyze_fn("x^2 - 4", "x", -5.0, 5.0, 60);
    assert_eq!(a["ok"], Value::Bool(true));
    let roots = a["roots"].as_array().unwrap();
    assert_eq!(roots.len(), 2, "expected 2 roots for x^2 - 4, got {roots:?}");
    assert!((roots[0]["x"].as_f64().unwrap() + 2.0).abs() < 1e-6);
    assert!((roots[1]["x"].as_f64().unwrap() - 2.0).abs() < 1e-6);

    let extrema = a["extrema"].as_array().unwrap();
    assert_eq!(extrema.len(), 1, "expected 1 min for x^2 - 4, got {extrema:?}");
    assert_eq!(extrema[0]["kind"], "min");
    assert!(extrema[0]["x"].as_f64().unwrap().abs() < 1e-5);
    assert!((extrema[0]["y"].as_f64().unwrap() + 4.0).abs() < 1e-5);

    assert!((a["y_intercept"].as_f64().unwrap() + 4.0).abs() < 1e-9);
    // int_{-5}^{5} (x^2 - 4) dx = 130/3 = 43.33333333...
    assert!((a["integral"].as_f64().unwrap() - 130.0 / 3.0).abs() < 1e-5);

    let derivs = a["deriv_samples"].as_array().unwrap();
    assert_eq!(derivs.len(), 60);
    // Derivative at x = -5 is -10, at x = 5 is +10
    assert!((derivs[0]["y"].as_f64().unwrap() + 10.0).abs() < 1e-4);
    assert!((derivs[59]["y"].as_f64().unwrap() - 10.0).abs() < 1e-4);

    // `sin(x)` on [0, pi]: max at pi/2, integral = 2.0, y_intercept = 0.0
    let s = eng.analyze_fn("sin", "x", 0.0, std::f64::consts::PI, 50);
    assert_eq!(s["ok"], Value::Bool(true));
    let s_ext = s["extrema"].as_array().unwrap();
    assert_eq!(s_ext.len(), 1);
    assert_eq!(s_ext[0]["kind"], "max");
    assert!((s_ext[0]["x"].as_f64().unwrap() - std::f64::consts::FRAC_PI_2).abs() < 1e-5);
    assert!((s_ext[0]["y"].as_f64().unwrap() - 1.0).abs() < 1e-5);
    assert!((s["integral"].as_f64().unwrap() - 2.0).abs() < 1e-5);
    assert!(s["y_intercept"].as_f64().unwrap().abs() < 1e-9);

    // Pole safety: `1/x` on [-2, 2] must NOT report false root at 0 and must yield null integral
    let inv = eng.analyze_fn("1 / x", "x", -2.0, 2.0, 41);
    assert_eq!(inv["ok"], Value::Bool(true));
    assert!(inv["roots"].as_array().unwrap().is_empty(), "1/x should have no roots, got {inv}");
    assert!(inv["y_intercept"].is_null());
    assert!(inv["integral"].is_null());

    // Invalid bounds & null pointer safety
    let bad = eng.analyze_fn("x", "x", 5.0, 1.0, 10);
    assert_eq!(bad["ok"], Value::Bool(false));

    // SAFETY: null pointers are explicitly guarded in `scalk_analyze_fn_json`.
    unsafe {
        let p = scalk_analyze_fn_json(std::ptr::null_mut(), std::ptr::null(), std::ptr::null(), 0.0, 1.0, 10);
        assert!(!p.is_null());
        let pv: Value = serde_json::from_str(CStr::from_ptr(p).to_str().unwrap()).unwrap();
        assert_eq!(pv["ok"], Value::Bool(false));
        scalk_string_free(p);
    }
}

#[test]
fn v4_cached_prelude_and_opt_in_plot_analysis_ffi() {
    // 1. Process-cached prelude makes repeated Engine::new() O(1) with isolated sessions
    for _ in 0..50 {
        let mut e = Engine::new();
        assert_eq!(e.env_frame_count(), 3);
        let v = e.eval_live("(simplify '(+ x x))").unwrap();
        assert_eq!(v.format_full(e.format_opts()).primary, "(* 2 x)");
    }
    let e1 = TestEngine::new();
    let e2 = TestEngine::new();
    e1.eval_ok_primary("foo_iso = 123");
    assert_eq!(e1.eval_ok_primary("foo_iso"), "123");
    assert_eq!(e2.eval("foo_iso")["ok"], Value::Bool(false));

    // 2. Opt-in `scalk_analyze_fn_opts_json` skips integral / derivative work cleanly
    let eng = TestEngine::new();
    let bare = eng.analyze_fn_opts("x^2 - 4", "x", -5.0, 5.0, 60, false, false);
    assert_eq!(bare["ok"], Value::Bool(true));
    assert_eq!(bare["roots"].as_array().unwrap().len(), 2);
    assert_eq!(bare["extrema"].as_array().unwrap().len(), 1);
    assert!((bare["y_intercept"].as_f64().unwrap() + 4.0).abs() < 1e-9);
    assert!(bare["integral"].is_null(), "integral should be null when disabled: {bare}");
    assert!(
        bare["deriv_samples"].as_array().unwrap().is_empty(),
        "deriv_samples should be empty when disabled: {bare}"
    );

    let int_only = eng.analyze_fn_opts("x^2 - 4", "x", -5.0, 5.0, 60, true, false);
    assert!((int_only["integral"].as_f64().unwrap() - 130.0 / 3.0).abs() < 1e-5);
    assert_eq!(int_only["deriv_samples"].as_array().unwrap().len(), 0);

    let deriv_only = eng.analyze_fn_opts("x^2 - 4", "x", -5.0, 5.0, 60, false, true);
    assert!(deriv_only["integral"].is_null());
    assert_eq!(deriv_only["deriv_samples"].as_array().unwrap().len(), 60);

    // Null pointer safety on `scalk_analyze_fn_opts_json`
    // SAFETY: null pointers are explicitly guarded.
    unsafe {
        let p = scalk_analyze_fn_opts_json(
            std::ptr::null_mut(),
            std::ptr::null(),
            std::ptr::null(),
            0.0,
            1.0,
            10,
            false,
            false,
        );
        assert!(!p.is_null());
        let pv: Value = serde_json::from_str(CStr::from_ptr(p).to_str().unwrap()).unwrap();
        assert_eq!(pv["ok"], Value::Bool(false));
        scalk_string_free(p);
    }
}

#[test]
fn v4_percentage_and_relative_tolerance_arithmetic() {
    let eng = TestEngine::new();
    assert_eq!(eng.eval_ok_primary("200 + 15%"), "230");
    assert_eq!(eng.eval_ok_primary("200 - 20%"), "160");
    assert_eq!(eng.eval_ok_primary("15% of 80"), "12");
    assert_eq!(eng.eval_ok_primary("(10 + 5)% of 200"), "30");
    assert_eq!(eng.eval_ok_primary("15%"), "0.15");
    // Modulo preserved cleanly!
    assert_eq!(eng.eval_ok_primary("10 % 3"), "1");
    assert_eq!(eng.eval_ok_primary("10%3"), "1");

    // Relative tolerance with `+-` and `±` on quantities & scalars
    let r1 = eng.eval("4.7kOhm +- 5%");
    assert_eq!(r1["ok"], Value::Bool(true));
    assert_eq!(r1["primary"], "4.7 ± 0.235 kΩ");
    assert_eq!(r1["secondary"], "±5%");

    let r2 = eng.eval("4.7kOhm ± 5%");
    assert_eq!(r2["ok"], Value::Bool(true));
    assert_eq!(r2["primary"], "4.7 ± 0.235 kΩ");
    assert_eq!(r2["secondary"], "±5%");

    // Percentage change & symmetric difference
    assert_eq!(eng.eval_ok_primary("pct-change(120, 150)"), "25%");
    assert_eq!(eng.eval_ok_primary("pct-change(200, 150)"), "-25%");
    assert_eq!(eng.eval_ok_primary("pct-diff(100, 150)"), "40%");
    // Currency percentage addition
    assert_eq!(eng.eval_ok_primary("100 USD + 15%"), "115 USD");
}

#[test]
fn v4_simultaneous_systems_of_equations() {
    let eng = TestEngine::new();

    // Exact linear 2x2 systems
    assert_eq!(eng.eval_ok_primary("solve([x + y = 10, 2*x - y = 5], [x, y])"), "[5 5]");
    assert_eq!(eng.eval_ok_primary("solve([3*x + 2*y = 5, x - y = 1], [x, y])"), "[7/5 2/5]");
    // Exact linear 3x3 system
    assert_eq!(
        eng.eval_ok_primary("solve([x + y + z = 6, 2*x - y + z = 3, x + 2*y - z = 2], [x, y, z])"),
        "[1 2 3]"
    );

    // Nonlinear 2x2 system: circle & line -> (4, 3) or (-3, -4)
    let nl = eng.eval_ok_primary("solve([x^2 + y^2 = 25, x - y = 1], [x, y])");
    assert!(
        nl == "[4.0 3.0]" || nl == "[-3.0 -4.0]",
        "expected [4.0 3.0] or [-3.0 -4.0], got {nl}"
    );

    // Nonlinear system with explicit negative initial guess -> [-3.0 -4.0]
    assert_eq!(
        eng.eval_ok_primary("solve([x^2 + y^2 = 25, x - y = 1], [x, y], [-2, -3])"),
        "[-3.0 -4.0]"
    );

    // 1-var solve and matrix `(solve A b)` remain 100% intact
    assert_eq!(eng.eval_ok_primary("solve(2*x + 5 = 13, x)"), "4");
    assert_eq!(eng.eval_ok_primary("(solve [[2 1] [1 3]] [5 10])"), "[1 3]");
}

#[test]
fn v4_bitwise_infix_and_fixed_width_casts() {
    let eng = TestEngine::new();

    // C-style bitwise infix operators (spaced and compact)
    assert_eq!(eng.eval_ok_primary("1 << 4"), "16");
    assert_eq!(eng.eval_ok_primary("1<<4"), "16");
    assert_eq!(eng.eval_ok_primary("32 >> 2"), "8");
    assert_eq!(eng.eval_ok_primary("0xFF & 0x0F"), "15");
    assert_eq!(eng.eval_ok_primary("0xFF&0x0F"), "15");
    assert_eq!(eng.eval_ok_primary("0xF0 | 0x0F"), "255");
    assert_eq!(eng.eval_ok_primary("0xF0|0x0F"), "255");
    assert_eq!(eng.eval_ok_primary("0xFF xor 0x0F"), "240");
    assert_eq!(eng.eval_ok_primary("(xor 0xFF 0x0F)"), "240");
    assert_eq!(eng.eval_ok_primary("~0"), "-1");
    assert_eq!(eng.eval_ok_primary("~0x0F & 0xFF"), "240");
    assert_eq!(eng.eval_ok_primary("~(1 << 3) & 0xFF"), "247");
    // Precedence: `+` > `<<` > `&` > `xor` > `|`
    assert_eq!(eng.eval_ok_primary("1 << 2 + 1"), "8");
    assert_eq!(eng.eval_ok_primary("0xFF & 1 << 4"), "16");

    // Fixed-width wrapping & sign-extending casts
    assert_eq!(eng.eval_ok_primary("u8(256)"), "0");
    assert_eq!(eng.eval_ok_primary("u8(-1)"), "255");
    assert_eq!(eng.eval_ok_primary("i8(255)"), "-1");
    assert_eq!(eng.eval_ok_primary("i8(128)"), "-128");
    assert_eq!(eng.eval_ok_primary("u16(-1)"), "65535");
    assert_eq!(eng.eval_ok_primary("i16(32768)"), "-32768");
    assert_eq!(eng.eval_ok_primary("u32(-1)"), "4294967295");
    assert_eq!(eng.eval_ok_primary("i32(0x80000000)"), "-2147483648");
    assert_eq!(eng.eval_ok_primary("u64(-1)"), "18446744073709551615");
    assert_eq!(eng.eval_ok_primary("i64(-1)"), "-1");

    // Byte swap, popcnt, clz
    assert_eq!(eng.eval_ok_primary("bswap(0x1234, 16)"), "13330"); // 0x3412
    assert_eq!(eng.eval_ok_primary("bswap(0x12345678)"), "2018915346"); // 0x78563412
    assert_eq!(eng.eval_ok_primary("bswap(0x0102030405060708, 64)"), "578437695752307201");
    assert_eq!(eng.eval_ok_primary("popcnt(0xFF)"), "8");
    assert_eq!(eng.eval_ok_primary("clz(1)"), "63");
    assert_eq!(eng.eval_ok_primary("clz(1, 8)"), "7");
}

#[test]
fn v4_mixed_fractions_and_feet_inches_construction_math() {
    let eng = TestEngine::new();

    // Mixed fractions & improper rational tertiary chip
    let m = eng.eval("2 1/2");
    assert_eq!(m["ok"], Value::Bool(true));
    assert_eq!(m["primary"], "5/2");
    assert_eq!(m["secondary"], "= 2.5");
    assert_eq!(m["tertiary"], "2 1/2");

    let neg_m = eng.eval("-7/3");
    assert_eq!(neg_m["tertiary"], "-2 1/3");

    // Mixed fraction with unit & multiplication
    assert_eq!(eng.eval_ok_primary("2 1/2 cup * 1.5"), "3.75 cup");

    // Feet & inches construction math + nearest-1/16" tape-measure snap chip
    let fi1 = eng.eval(r#"3' 7 3/8""#);
    assert_eq!(fi1["ok"], Value::Bool(true));
    assert_eq!(fi1["primary"], "347/96 ft");
    assert_eq!(fi1["tertiary"], r#"3' 7 3/8""#);

    let fi_sum = eng.eval(r#"3' 7 3/8" + 1' 11 1/2""#);
    assert_eq!(fi_sum["ok"], Value::Bool(true));
    assert_eq!(fi_sum["primary"], "535/96 ft");
    assert_eq!(fi_sum["tertiary"], r#"5' 6 7/8""#);

    // Float imperial length gets tape-measure chip in `secondary`
    let fi_flt = eng.eval("66.875 in");
    assert_eq!(fi_flt["secondary"], r#"5' 6 7/8""#);

    // Lisp quotes, strings, and bare prefix `* 2 1/2` remain 100% intact
    assert_eq!(eng.eval_ok_primary("* 2 1/2"), "1");
    assert_eq!(eng.eval_ok_primary("(+ 2 1/2)"), "5/2");
    assert_eq!(eng.eval_ok_primary("(car '(a b c))"), "a");
    assert_eq!(eng.eval_ok_primary(r#"(str-concat "hello" " " "world")"#), r#""hello world""#);
}

#[test]
fn v4_parallel_field_eng_table_and_subtotal() {
    let eng = TestEngine::new();

    // Infix parallel `||` (bare, SI suffix, units, compact, inside solve)
    assert_eq!(eng.eval_ok_primary("10k || 10k"), "5000");
    assert_eq!(eng.eval_ok_primary("10k||10k"), "5000");
    assert_eq!(eng.eval_ok_primary("100Ohm || 100Ohm"), "50 Ω");
    assert_eq!(eng.eval_ok_primary("10kOhm || 10kOhm"), "5 kΩ");
    assert_eq!(eng.eval_ok_primary("10k + 10k || 10k"), "15000");
    let r_solve = eng.eval("solve(10k || R = 3.3k, R)");
    assert_eq!(r_solve["ok"], Value::Bool(true));
    assert!(
        r_solve["primary"].as_str().unwrap().starts_with("4925.373134"),
        "solve(10k || R = 3.3k, R) got {r_solve}"
    );
    assert_eq!(eng.eval_ok_primary("solve(10000 || R = 3300, R)"), "330000/67");

    // E12 / E24 / E96 resistor series & `r-pair`
    assert_eq!(eng.eval_ok_primary("e12(4800)"), "4700");
    assert_eq!(eng.eval_ok_primary("e24(5000)"), "5100");
    assert_eq!(eng.eval_ok_primary("e24(4.8kOhm)"), "4.7 kΩ");
    assert_eq!(eng.eval_ok_primary("e96(4950)"), "4990");
    let rp = eng.eval_ok_primary("r-pair(5000)");
    assert!(rp.contains("5000") && (rp.contains("parallel") || rp.contains("series")), "r-pair got {rp}");

    // Colebrook-White Darcy friction factor
    let f_turb = eng.eval_ok_primary("colebrook(100000, 0.0002)");
    assert!(f_turb.starts_with("0.019005"), "colebrook turbulent got {f_turb}");
    assert_eq!(eng.eval_ok_primary("colebrook(1000, 0)"), "0.064");

    // HVAC psychrometrics (unit-aware for degF/degC and bare Celsius)
    let dp_f = eng.eval_ok_primary("dew-point(75 degF, 55)");
    assert!(dp_f.starts_with("57.7") && dp_f.contains("°F"), "dew-point(75 degF, 55) got {dp_f}");
    let dp_c = eng.eval_ok_primary("dew-point(25, 50)");
    assert!(dp_c.starts_with("13.8"), "dew-point(25, 50) got {dp_c}");
    let wb_f = eng.eval_ok_primary("wet-bulb(75 degF, 55)");
    assert!(wb_f.starts_with("64.") && wb_f.contains("°F"), "wet-bulb(75 degF, 55) got {wb_f}");
    let wb_c = eng.eval_ok_primary("wet-bulb(20, 50)");
    assert!(wb_c.starts_with("13.69") || wb_c.starts_with("13.7"), "wet-bulb(20, 50) got {wb_c}");
    let h_btu = eng.eval_ok_primary("air-enthalpy(75 degF, 55)");
    assert!(h_btu.starts_with("29.") && h_btu.contains("BTU/lb"), "air-enthalpy IP got {h_btu}");
    let h_si = eng.eval_ok_primary("air-enthalpy(25 degC, 50)");
    assert!(h_si.starts_with("50.") && h_si.contains("kJ/kg"), "air-enthalpy SI got {h_si}");

    // Parametric sweep `table(...)`
    let t1 = eng.eval("table(x^2, 0, 5, 1)");
    assert_eq!(t1["ok"], Value::Bool(true));
    assert_eq!(t1["type"], "table");
    let t1_prim = t1["primary"].as_str().unwrap();
    assert!(t1_prim.contains("x^2") && t1_prim.contains("25"), "table(x^2, 0, 5, 1) got:\n{t1_prim}");
    assert!(t1["copy_ascii"].as_str().unwrap().contains("5,25"));

    let t2 = eng.eval("table([sin, cos], [0, 1])");
    assert_eq!(t2["ok"], Value::Bool(true));
    assert_eq!(t2["type"], "table");
    let t2_prim = t2["primary"].as_str().unwrap();
    assert!(t2_prim.contains("sin(x)") && t2_prim.contains("cos(x)"), "table([sin, cos]) got:\n{t2_prim}");

    // Buffer-aware `subtotal` across `; ---` section dividers
    let buf = "100\n250\nsubtotal\n; --- Currency Block\n50 USD\n25 USD\nsubtotal\n";
    let ev = eng.eval_buffer(buf);
    assert_eq!(ev["ok"], Value::Bool(true));
    let entries = ev["entries"].as_array().unwrap();
    let subtotals: Vec<&str> = entries
        .iter()
        .filter(|e| e["source"] == "subtotal")
        .map(|e| e["result"]["primary"].as_str().unwrap())
        .collect();
    assert_eq!(subtotals, vec!["350", "75 USD"]);

    // Live interactive `subtotal`
    eng.reset();
    eng.eval_ok_primary("10");
    eng.eval_ok_primary("20");
    assert_eq!(eng.eval_ok_primary("subtotal"), "30");
    eng.eval_ok_primary("5");
    assert_eq!(eng.eval_ok_primary("subtotal"), "35");
    eng.eval_ok_primary("; --- Next Section");
    eng.eval_ok_primary("42");
    assert_eq!(eng.eval_ok_primary("subtotal"), "42");
}

#[test]
fn v4_currency_units_and_live_fx_override_ffi() {
    let eng = TestEngine::new();

    // All 30 ISO currency codes present in catalog under "Currency"
    let cat = eng.catalog();
    let currency_codes: Vec<&str> = cat["units"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|u| u["category"] == "Currency")
        .map(|u| u["symbol"].as_str().unwrap())
        .collect();
    for code in [
        "USD", "EUR", "GBP", "JPY", "CAD", "CHF", "AUD", "NZD", "CNY", "HKD",
        "SGD", "SEK", "NOK", "DKK", "MXN", "BRL", "INR", "KRW", "PLN", "CZK",
        "ZAR", "TRY", "ILS", "AED", "SAR", "THB", "TWD", "PHP", "IDR", "MYR",
    ] {
        assert!(
            currency_codes.contains(&code),
            "missing ISO currency `{code}` in catalog"
        );
    }

    // Offline bundled rates work immediately
    assert_eq!(eng.eval_ok_primary("100 USD -> EUR"), "92 EUR");
    let jpy_usd = eng.eval("cv 5000 JPY USD");
    assert_eq!(jpy_usd["ok"], Value::Bool(true));
    assert!(
        format!("{} {}", jpy_usd["primary"], jpy_usd["secondary"]).contains("33.3333"),
        "5000 JPY -> USD got {jpy_usd}"
    );
    let mix = eng.eval_ok_primary("149.99 EUR + 20 USD");
    assert!(mix.starts_with("168.39") && mix.contains("EUR"), "149.99 EUR + 20 USD got {mix}");
    // Currency + Length is a dimensional error
    assert_eq!(eng.eval("10 USD + 5 m")["ok"], Value::Bool(false));

    // Runtime live FX rate override via FFI
    assert!(eng.set_fx_rates(r#"{"EUR": 0.80, "JPY": 100.0}"#));
    let eur_live = eng.eval_ok_primary("100 USD -> EUR");
    assert!(eur_live == "80.0 EUR" || eur_live == "80 EUR", "live EUR got {eur_live}");
    let jpy_live = eng.eval_ok_primary("cv 5000 JPY USD");
    assert!(jpy_live == "50.0 USD" || jpy_live == "50 USD", "live JPY got {jpy_live}");

    // Live FX rates survive `scalk_engine_reset`
    eng.reset();
    let eur_after_reset = eng.eval_ok_primary("100 USD -> EUR");
    assert!(eur_after_reset == "80.0 EUR" || eur_after_reset == "80 EUR");

    // Frankfurter nested `{"rates": {...}}` format also accepted
    assert!(eng.set_fx_rates(r#"{"base":"USD","rates":{"GBP":0.5}}"#));
    let gbp_live = eng.eval_ok_primary("100 USD -> GBP");
    assert!(gbp_live == "50.0 GBP" || gbp_live == "50 GBP", "live GBP got {gbp_live}");

    // Invalid JSON / null pointers return `false` safely
    assert!(!eng.set_fx_rates("not json"));
    assert!(!eng.set_fx_rates("{}"));
    // SAFETY: null pointers explicitly guarded.
    unsafe {
        assert!(!scalk_set_fx_rates_json(std::ptr::null_mut(), std::ptr::null()));
        scalk_reset_fx_rates(std::ptr::null_mut());
    }

    // `scalk_reset_fx_rates` immediately restores bundled offline reference currency rates
    eng.reset_fx_rates();
    assert_eq!(eng.eval_ok_primary("100 USD -> EUR"), "92 EUR");
    let jpy_restored = eng.eval("cv 5000 JPY USD");
    assert_eq!(jpy_restored["ok"], Value::Bool(true));
    assert!(
        format!("{} {}", jpy_restored["primary"], jpy_restored["secondary"]).contains("33.3333"),
        "restored 5000 JPY -> USD got {jpy_restored}"
    );
    let gbp_restored = eng.eval_ok_primary("100 USD -> GBP");
    assert_ne!(gbp_restored, "50.0 GBP");
    assert_ne!(gbp_restored, "50 GBP");
}

#[test]
fn v4_amort_and_invest_schedule_tables_and_catalog() {
    let eng = TestEngine::new();

    // Both `amort` and `invest` are registered in catalog builtins for syntax highlighting & search
    let cat = eng.catalog();
    let fn_names: Vec<&str> = cat["functions"]
        .as_array()
        .unwrap()
        .iter()
        .map(|f| f["name"].as_str().unwrap())
        .collect();
    assert!(fn_names.contains(&"amort"), "catalog missing `amort` builtin");
    assert!(fn_names.contains(&"invest"), "catalog missing `invest` builtin");

    // `amort` with decimal rate (`0.065`) vs percent rate (`6.5%`) produce identical tables
    let a_dec = eng.eval("amort(350000, 0.065, 360)");
    let a_pct = eng.eval("amort(350000, 6.5%, 360)");
    assert_eq!(a_dec["ok"], Value::Bool(true), "amort decimal failed: {a_dec}");
    assert_eq!(a_pct["ok"], Value::Bool(true), "amort percent failed: {a_pct}");
    assert_eq!(a_dec["type"], "table");
    assert_eq!(a_pct["type"], "table");
    assert_eq!(a_dec["primary"], a_pct["primary"]);
    assert_eq!(a_dec["copy_ascii"], a_pct["copy_ascii"]);
    assert_eq!(a_dec["secondary"], a_pct["secondary"]);

    let prim = a_dec["primary"].as_str().unwrap();
    let first_line = prim.lines().next().unwrap();
    assert!(
        first_line.contains("Mo")
            && first_line.contains("Payment")
            && first_line.contains("Principal")
            && first_line.contains("Interest")
            && first_line.contains("Balance"),
        "unexpected amort header line: {first_line}"
    );
    let csv = a_dec["copy_ascii"].as_str().unwrap();
    let csv_lines: Vec<&str> = csv.lines().collect();
    assert_eq!(csv_lines[0], "Mo,Payment,Principal,Interest,Balance");
    assert_eq!(csv_lines.len(), 361); // 1 header + 360 months
    assert!(csv_lines[1].starts_with("1,2212.24,"), "month 1 got {}", csv_lines[1]);
    assert!(csv_lines[360].starts_with("360,") && csv_lines[360].ends_with(",0.00"), "month 360 got {}", csv_lines[360]);

    let sec = a_dec["secondary"].as_str().unwrap();
    assert!(
        sec.starts_with("Pmt: 2212.24 · Int: 446405.7"),
        "unexpected amort summary: {sec}"
    );
    assert!(!sec.contains("Saved:"), "no extra_pmt should not show Saved: {sec}");

    // `extra_pmt = 0` matches 3-arg call exactly
    let a_zero_extra = eng.eval("amort(350000, 6.5%, 360, 0)");
    assert_eq!(a_zero_extra["primary"], a_dec["primary"]);
    assert_eq!(a_zero_extra["secondary"], a_dec["secondary"]);

    // `amort` with positive `extra_pmt` pays off early and reports interest + months saved
    let a_extra = eng.eval("amort(350000, 6.5%, 360, 300)");
    assert_eq!(a_extra["ok"], Value::Bool(true), "amort extra failed: {a_extra}");
    assert_eq!(a_extra["type"], "table");
    let extra_csv_lines: Vec<&str> = a_extra["copy_ascii"].as_str().unwrap().lines().collect();
    let actual_months = extra_csv_lines.len() - 1;
    assert!(actual_months < 360 && actual_months > 200, "unexpected extra payoff months: {actual_months}");
    assert!(extra_csv_lines.last().unwrap().ends_with(",0.00"));
    let sec_extra = a_extra["secondary"].as_str().unwrap();
    let expected_mo_saved = 360 - actual_months;
    assert!(
        sec_extra.starts_with("Pmt: 2212.24 · Int: ")
            && sec_extra.contains(" · Saved: ")
            && sec_extra.ends_with(&format!("({expected_mo_saved} mo)")),
        "unexpected amort extra summary: {sec_extra}"
    );

    // `amort` handles 0% interest cleanly and Lisp syntax + currency inputs
    let a_zero_rate = eng.eval("(amort 12000 0% 12)");
    assert_eq!(a_zero_rate["ok"], Value::Bool(true));
    assert_eq!(a_zero_rate["secondary"], "Pmt: 1000.00 · Int: 0.00");
    let a_cur = eng.eval("amort(10000 USD, 0%, 10, 1000 USD)");
    assert_eq!(a_cur["ok"], Value::Bool(true));
    assert_eq!(a_cur["secondary"], "Pmt: 1000.00 · Int: 0.00 · Saved: 0.00 (5 mo)");

    // `amort` strictly enforces bounds (`1..=1200` months, positive principal, non-negative rate/extra)
    assert_eq!(eng.eval("amort(100000, 5%, 0)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("amort(100000, 5%, 1201)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("amort(-1000, 5%, 12)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("amort(10000, -1%, 12)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("amort(10000, 5%, 12, -50)")["ok"], Value::Bool(false));

    // `invest` with decimal vs percent rate
    let i_dec = eng.eval("invest(10000, 500, 0.07, 20)");
    let i_pct = eng.eval("invest(10000, 500, 7%, 20)");
    assert_eq!(i_dec["ok"], Value::Bool(true), "invest decimal failed: {i_dec}");
    assert_eq!(i_pct["ok"], Value::Bool(true), "invest percent failed: {i_pct}");
    assert_eq!(i_dec["type"], "table");
    assert_eq!(i_dec["primary"], i_pct["primary"]);
    assert_eq!(i_dec["copy_ascii"], i_pct["copy_ascii"]);
    assert_eq!(i_dec["secondary"], i_pct["secondary"]);

    let i_prim = i_dec["primary"].as_str().unwrap();
    let i_hdr = i_prim.lines().next().unwrap();
    assert!(
        i_hdr.contains("Yr")
            && i_hdr.contains("Contributed")
            && i_hdr.contains("Growth")
            && i_hdr.contains("Balance"),
        "unexpected invest header: {i_hdr}"
    );
    let i_csv: Vec<&str> = i_dec["copy_ascii"].as_str().unwrap().lines().collect();
    assert_eq!(i_csv[0], "Yr,Contributed,Growth,Balance");
    assert_eq!(i_csv.len(), 21); // 1 header + 20 years
    // Contributed at year 20 = 10000 + 500*240 = 130000.00
    assert!(i_csv[20].starts_with("20,130000.00,"), "year 20 row got {}", i_csv[20]);

    // Verify exact analytical value: 10000*(1+0.07/12)^240 + 500*((1+0.07/12)^240 - 1)/(0.07/12) ≈ 300850.74
    let i_sec = i_dec["secondary"].as_str().unwrap();
    assert!(
        i_sec.starts_with("Final: 300850.7") && i_sec.contains(" · Gain: +170850.7"),
        "unexpected invest summary: {i_sec}"
    );

    // `invest` handles 0% rate cleanly (zero growth, exact contribution sum)
    let i_zero = eng.eval("invest(5000, 200, 0%, 10)");
    assert_eq!(i_zero["ok"], Value::Bool(true));
    assert_eq!(i_zero["secondary"], "Final: 29000.00 · Gain: +0.00");
    let iz_csv: Vec<&str> = i_zero["copy_ascii"].as_str().unwrap().lines().collect();
    assert_eq!(iz_csv[10], "10,29000.00,0.00,29000.00");

    // `invest` strictly enforces bounds (`1..=100` years, non-negative initial/monthly)
    assert_eq!(eng.eval("invest(1000, 100, 5%, 0)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("invest(1000, 100, 5%, 101)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("invest(-100, 100, 5%, 10)")["ok"], Value::Bool(false));
    assert_eq!(eng.eval("invest(1000, -10, 5%, 10)")["ok"], Value::Bool(false));
}

#[test]
fn phase2a_toggle_comment_utf8_char_boundary_safety() {
    use scalk_core::engine::parser::toggle_comment_lines;

    // Previously caused SIGABRT (`end byte index 1 is not a char boundary`) under panic=abort.
    let edit = toggle_comment_lines("π + 1", 1, 1);
    assert!(edit.commented);
    assert_eq!(edit.replacement, "; π + 1");
    assert_eq!(edit.replace_start, 0);
    assert_eq!(edit.replace_end, "π + 1".len());

    // Exhaustive mid-codepoint offsets across multi-byte Unicode lines (π, √, θ, emoji).
    let src = "π + 1\n√2 + θ\n; already commented π\n";
    for i in 0..=src.len() {
        let e1 = toggle_comment_lines(src, i, i);
        assert!(src.is_char_boundary(e1.replace_start));
        assert!(src.is_char_boundary(e1.replace_end));
        assert!(e1.replace_start <= e1.replace_end);
        let j = (i + 3).min(src.len() + 5);
        let e2 = toggle_comment_lines(src, i, j);
        assert!(src.is_char_boundary(e2.replace_start));
        assert!(src.is_char_boundary(e2.replace_end));
    }

    // Verify FFI entry point `scalk_toggle_comment` handles mid-UTF-8 byte offset safely.
    let c_src = CString::new("π + 1").unwrap();
    // SAFETY: valid C string; returned pointer is freed immediately after decoding.
    let raw = unsafe { scalk_toggle_comment(c_src.as_ptr(), 1, 1) };
    assert!(!raw.is_null());
    // SAFETY: valid NUL-terminated UTF-8 C string from `scalk_toggle_comment`.
    let decoded: Value = serde_json::from_str(unsafe { CStr::from_ptr(raw) }.to_str().unwrap()).unwrap();
    // SAFETY: freed once.
    unsafe { scalk_string_free(raw) };
    assert_eq!(decoded["commented"], Value::Bool(true));
    assert_eq!(decoded["text"], "; π + 1");
}

#[test]
fn phase2a_f64_base10_formatting_parity_with_dashu() {
    use scalk_core::engine::big::{Float, Rational, const_e, float};
    use scalk_core::engine::value::Val;

    // Verify boxed Val stays compact (<= 72 bytes, down from 176 bytes).
    assert!(
        std::mem::size_of::<Val>() <= 72,
        "expected compact Val <= 72 bytes, got {}",
        std::mem::size_of::<Val>()
    );

    // Verify cached PI_256 / E_256 hit for prec <= 256 matches freshly computed values.
    for prec in [53u32, 64, 128, 256] {
        let e_cached = const_e(prec);
        let e_fresh = Float::with_val(prec, 1).exp();
        assert_eq!(e_cached, e_fresh, "const_e({prec}) mismatch");
        let pi_cached = Float::with_val(prec, float::Constant::Pi);
        assert!(
            (pi_cached.to_f64() - std::f64::consts::PI).abs() < 1e-15,
            "pi({prec}) f64 mismatch"
        );
    }

    // Exhaustive base-10 rounding parity vs `dashu::FBig::<HalfEven, 10>` across ties,
    // carry boundaries, extreme exponents, negative zero, and exact rationals.
    let decimal_cases = [
        "0.5",
        "1.5",
        "2.5",
        "3.5",
        "-2.5",
        "1.25",
        "1.35",
        "-1.35",
        "1.235",
        "9.995",
        "9.999999999999995",
        "9.999999999999994",
        "9.999999999999999",
        "9.9999999999999999",
        "1.000000000000005",
        "1.0000000000000001",
        "0.00005",
        "0.00015",
        "3.1415926535897932384626433832795",
        "2.7182818284590452353602874713527",
        "1.602176634e-19",
        "6.62607015e-34",
        "1e-290",
        "1e-305",
        "1e-315",
        "1e290",
        "1e305",
        "1.234567890123456e400",
        "-9.876543210987654e-400",
        "123456789012345.5",
        "0.999999999999995",
    ];
    for s in decimal_cases {
        let f = Float::with_val(256, Float::parse(s).unwrap());
        for req in 1..=16 {
            assert_eq!(
                f.to_sign_string_exp(10, Some(req)),
                f.to_sign_string_exp_dashu(Some(req)),
                "parity mismatch for {s} at req={req}"
            );
        }
    }

    // Negative zero, positive zero, infinities, NaN
    let special_cases = [
        Float::new(256),
        Float::with_val(256, float::Special::NegZero),
        Float::with_val(256, float::Special::Infinity),
        Float::with_val(256, float::Special::NegInfinity),
        Float::with_val(256, float::Special::Nan),
        Float::with_val(256, float::Constant::Pi),
        const_e(256),
        Float::with_val(256, 2).sqrt(),
    ];
    for f in &special_cases {
        for req in [1, 2, 6, 12, 14, 15, 16, 25] {
            assert_eq!(
                f.to_sign_string_exp(10, Some(req)),
                f.to_sign_string_exp_dashu(Some(req)),
                "special parity mismatch at req={req}"
            );
        }
    }

    // Exact rationals (including halfway ties and repeating decimals)
    let rat_cases: &[(i64, i64)] = &[
        (1, 2),
        (1, 3),
        (2, 3),
        (1, 7),
        (1, 8),
        (5, 2),
        (127, 250),
        (355, 113),
        (-7, 20),
        (999_999, 1_000_000),
        (1_000_000_000_000_005, 1_000_000_000_000_000),
    ];
    for &(n, d) in rat_cases {
        let r = Rational::from((n, d));
        let f = Float::with_val(256, &r);
        for req in 1..=16 {
            assert_eq!(
                f.to_sign_string_exp(10, Some(req)),
                f.to_sign_string_exp_dashu(Some(req)),
                "rational {n}/{d} parity mismatch at req={req}"
            );
        }
    }
}

#[test]
fn phase2a_fast_f64_plot_sampling_and_analysis_accuracy() {
    let eng = TestEngine::new();

    // 1. Transcendental product `sin(pi*x) * exp(-0.1*x^2)` on [-3, 3]
    let samples = eng.sample_fn("sin(pi*x) * exp(-0.1*x^2)", "x", -3.0, 3.0, 256);
    assert_eq!(samples.len(), 256);
    for (i, &y) in samples.iter().enumerate() {
        let x = -3.0 + 6.0 * (i as f64) / 255.0;
        let expected = (std::f64::consts::PI * x).sin() * (-0.1 * x * x).exp();
        assert!(
            (y - expected).abs() < 1e-12,
            "sample[{i}] at x={x}: got {y}, expected {expected}"
        );
    }

    let analysis = eng.analyze_fn_opts("sin(pi*x) * exp(-0.1*x^2)", "x", -3.0, 3.0, 120, true, true);
    assert_eq!(analysis["ok"], Value::Bool(true));
    let roots = analysis["roots"].as_array().unwrap();
    assert!(roots.len() >= 5, "expected interior roots of sin(pi*x)*exp(-0.1*x^2), got {roots:?}");
    for expected_root in [-2.0_f64, -1.0, 0.0, 1.0, 2.0] {
        assert!(
            roots.iter().any(|r| (r["x"].as_f64().unwrap() - expected_root).abs() < 1e-5),
            "missing root near {expected_root} in {roots:?}"
        );
    }
    assert!(analysis["y_intercept"].as_f64().unwrap().abs() < 1e-10);
    // Odd function over symmetric interval [-3, 3] has integral = 0
    assert!(analysis["integral"].as_f64().unwrap().abs() < 1e-6);
    assert_eq!(analysis["deriv_samples"].as_array().unwrap().len(), 120);

    // 2. Polynomial `x^3 - 3*x` on [-3, 3]
    let poly_samples = eng.sample_fn("x^3 - 3*x", "x", -3.0, 3.0, 121);
    assert_eq!(poly_samples.len(), 121);
    for (i, &y) in poly_samples.iter().enumerate() {
        let x = -3.0 + 6.0 * (i as f64) / 120.0;
        let expected = x.powi(3) - 3.0 * x;
        assert!((y - expected).abs() < 1e-11, "poly[{i}] at x={x}: got {y}, expected {expected}");
    }
    let poly_an = eng.analyze_fn_opts("x^3 - 3*x", "x", -3.0, 3.0, 120, true, true);
    assert_eq!(poly_an["ok"], Value::Bool(true));
    let p_roots = poly_an["roots"].as_array().unwrap();
    assert_eq!(p_roots.len(), 3, "expected 3 roots for x^3 - 3x, got {p_roots:?}");
    assert!((p_roots[0]["x"].as_f64().unwrap() + 3.0_f64.sqrt()).abs() < 1e-5);
    assert!(p_roots[1]["x"].as_f64().unwrap().abs() < 1e-5);
    assert!((p_roots[2]["x"].as_f64().unwrap() - 3.0_f64.sqrt()).abs() < 1e-5);
    let p_ext = poly_an["extrema"].as_array().unwrap();
    assert_eq!(p_ext.len(), 2, "expected 2 extrema for x^3 - 3x, got {p_ext:?}");
    assert_eq!(p_ext[0]["kind"], "max");
    assert!((p_ext[0]["x"].as_f64().unwrap() + 1.0).abs() < 1e-4);
    assert!((p_ext[0]["y"].as_f64().unwrap() - 2.0).abs() < 1e-4);
    assert_eq!(p_ext[1]["kind"], "min");
    assert!((p_ext[1]["x"].as_f64().unwrap() - 1.0).abs() < 1e-4);
    assert!((p_ext[1]["y"].as_f64().unwrap() + 2.0).abs() < 1e-4);
    assert!(poly_an["integral"].as_f64().unwrap().abs() < 1e-6);

    // 3. Domain errors (sqrt/ln/div-by-zero), user variables, closures, and shadowed builtins
    let sqrt_s = eng.sample_fn("sqrt(x)", "x", -2.0, 2.0, 5);
    assert!(sqrt_s[0].is_nan() && sqrt_s[1].is_nan());
    assert!((sqrt_s[2] - 0.0).abs() < 1e-12 && (sqrt_s[4] - 2.0_f64.sqrt()).abs() < 1e-12);

    let inv_s = eng.sample_fn("1 / x", "x", -1.0, 1.0, 3);
    assert!((inv_s[0] + 1.0).abs() < 1e-12 && inv_s[1].is_nan() && (inv_s[2] - 1.0).abs() < 1e-12);

    eng.eval_ok_primary("a = 2.5");
    eng.eval_ok_primary("g(x) = a * x^2 + 1");
    let g_s = eng.sample_fn("g", "x", 0.0, 2.0, 3);
    assert!((g_s[0] - 1.0).abs() < 1e-12);
    assert!((g_s[1] - 3.5).abs() < 1e-12);
    assert!((g_s[2] - 11.0).abs() < 1e-12);

    // Degree mode trig accuracy
    eng.configure(true, true, 12, 0, true);
    let deg_s = eng.sample_fn("sin(x)", "x", 0.0, 90.0, 4);
    assert!(deg_s[0].abs() < 1e-12);
    assert!((deg_s[1] - 0.5).abs() < 1e-12);
    assert!((deg_s[3] - 1.0).abs() < 1e-12);
    eng.configure(true, false, 12, 0, true);

    // Shadowed builtin falls back cleanly to CEK evaluator
    eng.eval_ok_primary("(define sin (lambda (t) (* t 2)))");
    let shad = eng.sample_fn("sin(x)", "x", 0.0, 2.0, 3);
    assert!((shad[1] - 2.0).abs() < 1e-12 && (shad[2] - 4.0).abs() < 1e-12);
}
