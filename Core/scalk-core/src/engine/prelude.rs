#![forbid(unsafe_code)]

//! Compiled-in Lisp standard prelude — evaluated ONCE at startup into immutable `prelude_env`.
//! Powers symbolic algebra & calculus, polynomial algebra, linear algebra helpers, multi-D calculus
//! & optimization, all 10 probability distributions, discrete math/NT/combinatorics, EE/RF/DSP/control,
//! mechanical/fluid/thermal, financial TVM, CS bitwise/subnet, and chemistry/relativity/quantum/astro.

pub const PRELUDE_SRC: &str = r#"
;; ============================================================================
;; 1. Symbolic Algebra & Calculus ([sym])
;; ============================================================================

(defun sym-const? (e) "[sym] True if expression is a numeric constant" (number? e))

(defun sym-contains? (e var)
  "[sym] True if symbolic expression e mentions symbol var"
  (cond
    ((symbol? e) (eq? e var))
    ((pair? e) (any? (fn (x) (sym-contains? x var)) (cdr e)))
    (else #f)))

(defun sym-subst (expr var val)
  "[sym] Substitute var with val inside symbolic expression and simplify"
  (defun walk (e)
    (cond
      ((symbol? e) (if (eq? e var) val e))
      ((pair? e) (cons (car e) (map walk (cdr e))))
      (else e)))
  (simplify (walk expr)))

(define subst sym-subst)

(defun sym-has-symbol? (e sym)
  (cond
    ((symbol? e) (eq? e sym))
    ((pair? e) (any? (fn (x) (sym-has-symbol? x sym)) e))
    (else #f)))

(defun sym-flatten-op (op args)
  (fold (fn (acc x)
          (if (and (pair? x) (eq? (car x) op))
              (append acc (cdr x))
              (append acc (list x))))
        '() args))

(defun sym-flatten-sum (args)
  (fold (fn (acc x)
          (cond
            ((and (pair? x) (eq? (car x) '+))
             (append acc (sym-flatten-sum (cdr x))))
            ((and (pair? x) (eq? (car x) '-) (= (len x) 3))
             (append acc (list (cadr x) (list '- (nth x 2)))))
            (else (append acc (list x)))))
        '() args))

(defun sym-term-split (t)
  (cond
    ((and (pair? t) (eq? (car t) '-) (= (len t) 2))
     (let ((p (sym-term-split (cadr t))))
       (list (- (car p)) (cadr p))))
    ((and (pair? t) (eq? (car t) '*) (>= (len t) 2) (number? (cadr t)))
     (let ((rest (cdr (cdr t))))
       (cond ((empty? rest) (list (cadr t) 1))
             ((= (len rest) 1) (list (cadr t) (car rest)))
             (else (list (cadr t) (cons '* rest))))))
    (else (list 1 t))))

(defun sym-insert-term (acc c b)
  (cond
    ((empty? acc) (list (list c b)))
    ((equal? (cadr (car acc)) b)
     (cons (list (+ (car (car acc)) c) b) (cdr acc)))
    (else (cons (car acc) (sym-insert-term (cdr acc) c b)))))

(defun sym-rebuild-term (c b)
  (cond
    ((= c 0) 0)
    ((equal? b 1) c)
    ((= c 1) b)
    ((= c -1) (list '- b))
    ((and (pair? b) (eq? (car b) '*)) (cons '* (cons c (cdr b))))
    (else (list '* c b))))

(defun sym-combine-terms (terms)
  (let* ((grouped (fold (fn (acc t)
                          (let ((p (sym-term-split t)))
                            (sym-insert-term acc (car p) (cadr p))))
                        '() terms))
         (nonzero (filter (fn (p) (not (= (car p) 0))) grouped)))
    (map (fn (p) (sym-rebuild-term (car p) (cadr p))) nonzero)))

(defun sym-pow-split (f)
  (if (and (pair? f) (or (eq? (car f) 'expt) (eq? (car f) '^)) (= (len f) 3))
      (list (cadr f) (nth f 2))
      (list f 1)))

(defun sym-insert-pow (acc b e)
  (cond
    ((empty? acc) (list (list b e)))
    ((equal? (car (car acc)) b)
     (cons (list b (simplify-once (list '+ (cadr (car acc)) e))) (cdr acc)))
    (else (cons (car acc) (sym-insert-pow (cdr acc) b e)))))

(defun sym-combine-powers (factors)
  (let* ((syms (sort (filter symbol? factors) symbol<?))
         (others (filter (fn (x) (not (symbol? x))) factors))
         (ordered (append syms others))
         (grouped (fold (fn (acc f)
                          (let ((p (sym-pow-split f)))
                            (sym-insert-pow acc (car p) (cadr p))))
                        '() ordered))
         (nonzero (filter (fn (p) (not (and (number? (cadr p)) (= (cadr p) 0)))) grouped)))
    (map (fn (p)
           (let ((b (car p)) (e (cadr p)))
             (if (and (number? e) (= e 1)) b (list 'expt b e))))
         nonzero)))

(defun simplify-once (e)
  (if (not (pair? e))
      e
      (let ((op (car e))
            (args (map simplify-once (cdr e))))
        (cond
          ((eq? op '+)
           (let* ((flat (sym-flatten-sum args))
                  (nums (filter number? flat))
                  (rest (filter (fn (x) (not (number? x))) flat))
                  (combined (sym-combine-terms rest))
                  (cnums (filter number? combined))
                  (nonnum (filter (fn (x) (not (number? x))) combined))
                  (all-nums (append nums cnums))
                  (csum (if (empty? all-nums) 0 (apply + all-nums)))
                  (terms (if (= csum 0) nonnum (append nonnum (list csum)))))
             (cond ((empty? terms) 0)
                   ((= (len terms) 1) (car terms))
                   (else (cons '+ terms)))))
          ((eq? op '*)
           (let* ((flat (sym-flatten-op '* args))
                  (unwrapped (fold (fn (acc x)
                                     (if (and (pair? x) (eq? (car x) '-) (= (len x) 2))
                                         (append acc (list -1 (cadr x)))
                                         (append acc (list x))))
                                   '() flat))
                  (nums (filter number? unwrapped))
                  (rest (filter (fn (x) (not (number? x))) unwrapped))
                  (cprod (if (empty? nums) 1 (apply * nums)))
                  (factors (if (= cprod 0) '() (sym-combine-powers rest))))
             (cond ((= cprod 0) 0)
                   ((empty? factors) cprod)
                   ((= cprod 1) (if (= (len factors) 1) (car factors) (cons '* factors)))
                   ((= cprod -1) (list '- (if (= (len factors) 1) (car factors) (cons '* factors))))
                   (else (cons '* (cons cprod factors))))))
          ((eq? op '-)
           (cond
             ((= (len args) 1)
              (let ((a (car args)))
                (cond ((number? a) (- a))
                      ((and (pair? a) (eq? (car a) '-) (= (len a) 2)) (cadr a))
                      ((and (pair? a) (eq? (car a) '*) (>= (len a) 2) (number? (cadr a)))
                       (simplify-once (cons '* (cons (- (cadr a)) (cdr (cdr a))))))
                      (else (list '- a)))))
             ((= (len args) 2)
              (let ((a (car args)) (b (cadr args)))
                (cond ((and (number? a) (number? b)) (- a b))
                      ((and (number? b) (= b 0)) a)
                      ((and (number? a) (= a 0)) (simplify-once (list '- b)))
                      ((equal? a b) 0)
                      ((and (number? b) (< b 0)) (simplify-once (list '+ a (- b))))
                      ((and (pair? b) (eq? (car b) '-) (= (len b) 2))
                       (simplify-once (list '+ a (cadr b))))
                      (else
                       (let ((pa (sym-term-split a)) (pb (sym-term-split b)))
                         (if (equal? (cadr pa) (cadr pb))
                             (sym-rebuild-term (- (car pa) (car pb)) (cadr pa))
                             (if (and (pair? a) (eq? (car a) '+))
                                 (simplify-once (list '+ a (list '- b)))
                                 (list '- a b))))))))
             (else (cons '- args))))
          ((eq? op '/)
           (if (= (len args) 2)
               (let ((a (car args)) (b (cadr args)))
                 (cond ((and (number? a) (= a 0)) 0)
                       ((and (number? b) (= b 1)) a)
                       ((and (number? b) (= b -1)) (simplify-once (list '- a)))
                       ((and (number? a) (number? b) (not (= b 0))) (/ a b))
                       ((equal? a b) 1)
                       ((and (number? b) (not (= b 0))
                             (pair? a) (eq? (car a) '*) (>= (len a) 2) (number? (cadr a)))
                        (simplify-once (cons '* (cons (/ (cadr a) b) (cdr (cdr a))))))
                       ((and (number? b) (not (= b 0))
                             (pair? a) (eq? (car a) '-) (= (len a) 2))
                        (simplify-once (list '* (/ -1 b) (cadr a))))
                       (else
                        (let ((pa (sym-pow-split a)) (pb (sym-pow-split b)))
                          (if (and (equal? (car pa) (car pb)) (number? (cadr pa)) (number? (cadr pb)))
                              (simplify-once (list 'expt (car pa) (- (cadr pa) (cadr pb))))
                              (list '/ a b))))))
               (cons '/ args)))
          ((or (eq? op 'expt) (eq? op '^))
           (let ((b (car args)) (p (cadr args)))
             (cond ((and (number? p) (= p 0)) 1)
                   ((and (number? p) (= p 1)) b)
                   ((and (number? b) (= b 0)) 0)
                   ((and (number? b) (= b 1)) 1)
                   ((and (integer? b) (integer? p) (>= p 0) (<= p 12)) (expt b p))
                   ((and (pair? b) (or (eq? (car b) 'expt) (eq? (car b) '^)))
                    (list 'expt (cadr b) (simplify-once (list '* (nth b 2) p))))
                   (else (list 'expt b p)))))
          ((eq? op 'ln)
           (let ((a (car args)))
             (cond ((equal? a 1) 0)
                   ((eq? a 'e) 1)
                   ((and (pair? a) (eq? (car a) 'exp)) (cadr a))
                   (else (list 'ln a)))))
          ((eq? op 'exp)
           (let ((a (car args)))
             (cond ((equal? a 0) 1)
                   ((and (pair? a) (eq? (car a) 'ln)) (cadr a))
                   (else (list 'exp a)))))
          ((and (eq? op 'sin) (equal? (car args) 0)) 0)
          ((and (eq? op 'cos) (equal? (car args) 0)) 1)
          ((and (eq? op 'tan) (equal? (car args) 0)) 0)
          (else (cons op args))))))

(defun simplify (expr)
  "[sym] Algebraically simplify a symbolic S-expression to a fixed point"
  (let loop ((cur expr) (k 0))
    (if (>= k 16)
        cur
        (let ((nxt (simplify-once cur)))
          (if (equal? nxt cur) cur (loop nxt (+ k 1)))))))

(defun sym-as-sum (e)
  (cond
    ((and (pair? e) (eq? (car e) '+)) (cdr e))
    ((and (pair? e) (eq? (car e) '-) (= (len e) 3))
     (list (cadr e) (list '* -1 (nth e 2))))
    (else (list e))))

(defun sym-dist-mul2 (a b)
  (let ((sa (sym-as-sum a))
        (sb (sym-as-sum b)))
    (if (and (= (len sa) 1) (= (len sb) 1))
        (list '* a b)
        (cons '+ (fold (fn (acc x)
                         (append acc (map (fn (y) (list '* x y)) sb)))
                       '() sa)))))

(defun expand-once (e)
  (if (not (pair? e))
      e
      (let ((op (car e)) (args (cdr e)))
        (cond
          ((eq? op '+) (cons '+ (map expand-once args)))
          ((eq? op '-)
           (cond ((= (len args) 1) (sym-dist-mul2 -1 (expand-once (car args))))
                 ((= (len args) 2)
                  (list '+ (expand-once (car args)) (sym-dist-mul2 -1 (expand-once (cadr args)))))
                 (else (cons '- (map expand-once args)))))
          ((eq? op '*)
           (fold (fn (acc x) (sym-dist-mul2 acc (expand-once x))) 1 args))
          ((or (eq? op 'expt) (eq? op '^))
           (let ((eb (expand-once (car args)))
                 (en (expand-once (cadr args))))
             (if (and (integer? en) (>= en 0) (<= en 12))
                 (cond
                   ((= en 0) 1)
                   ((= en 1) eb)
                   ((and (pair? eb) (or (eq? (car eb) '+) (eq? (car eb) '-)))
                    (let loop ((k 1) (acc eb))
                      (if (>= k en) acc (loop (+ k 1) (simplify (sym-dist-mul2 acc eb))))))
                   ((and (pair? eb) (eq? (car eb) '*))
                    (cons '* (map (fn (f) (expand-once (list 'expt f en))) (cdr eb))))
                   (else (list 'expt eb en)))
                 (list 'expt eb en))))
          ((and (eq? op '/) (= (len args) 2))
           (let ((ea (expand-once (car args)))
                 (eb (expand-once (cadr args))))
             (if (and (pair? ea) (eq? (car ea) '+))
                 (cons '+ (map (fn (t) (list '/ t eb)) (cdr ea)))
                 (list '/ ea eb))))
          (else (cons op (map expand-once args)))))))

(defun expand (expr)
  "[sym] Algebraically expand products and integer powers of sums"
  (simplify (expand-once (simplify expr))))

(defun sym-deriv-1 (e x)
  (cond
    ((number? e) 0)
    ((symbol? e) (if (eq? e x) 1 0))
    ((not (pair? e)) 0)
    (else
     (let ((op (car e)) (args (cdr e)))
       (cond
         ((eq? op '+) (cons '+ (map (fn (t) (sym-deriv-1 t x)) args)))
         ((eq? op '-)
          (if (= (len args) 1)
              (list '- (sym-deriv-1 (car args) x))
              (cons '- (map (fn (t) (sym-deriv-1 t x)) args))))
         ((eq? op '*)
          (if (= (len args) 1)
              (sym-deriv-1 (car args) x)
              (let ((u (car args))
                    (v (if (= (len args) 2) (cadr args) (cons '* (cdr args)))))
                (list '+ (list '* (sym-deriv-1 u x) v) (list '* u (sym-deriv-1 v x))))))
         ((eq? op '/)
          (if (= (len args) 1)
              (let ((u (car args))) (list '/ (list '- (sym-deriv-1 u x)) (list 'expt u 2)))
              (let ((u (car args)) (v (cadr args)))
                (list '/ (list '- (list '* (sym-deriv-1 u x) v) (list '* u (sym-deriv-1 v x)))
                      (list 'expt v 2)))))
         ((or (eq? op 'expt) (eq? op '^))
          (let ((u (car args)) (v (cadr args)))
            (cond
              ((not (sym-contains? v x))
               (list '* v (list 'expt u (list '- v 1)) (sym-deriv-1 u x)))
              ((not (sym-contains? u x))
               (list '* (list 'expt u v) (list 'ln u) (sym-deriv-1 v x)))
              (else
               (list '* (list 'expt u v)
                     (list '+ (list '* (sym-deriv-1 v x) (list 'ln u))
                           (list '* v (list '/ (sym-deriv-1 u x) u))))))))
         ((eq? op 'sqrt) (let ((u (car args))) (list '/ (sym-deriv-1 u x) (list '* 2 (list 'sqrt u)))))
         ((eq? op 'cbrt) (let ((u (car args))) (list '/ (sym-deriv-1 u x) (list '* 3 (list 'expt u 2/3)))))
         ((eq? op 'exp) (let ((u (car args))) (list '* (list 'exp u) (sym-deriv-1 u x))))
         ((eq? op 'ln) (let ((u (car args))) (list '/ (sym-deriv-1 u x) u)))
         ((eq? op 'log10) (let ((u (car args))) (list '/ (sym-deriv-1 u x) (list '* u (list 'ln 10)))))
         ((eq? op 'log2) (let ((u (car args))) (list '/ (sym-deriv-1 u x) (list '* u (list 'ln 2)))))
         ((eq? op 'sin) (let ((u (car args))) (list '* (list 'cos u) (sym-deriv-1 u x))))
         ((eq? op 'cos) (let ((u (car args))) (list '* (list '- (list 'sin u)) (sym-deriv-1 u x))))
         ((eq? op 'tan) (let ((u (car args))) (list '/ (sym-deriv-1 u x) (list 'expt (list 'cos u) 2))))
         ((eq? op 'asin) (let ((u (car args))) (list '/ (sym-deriv-1 u x) (list 'sqrt (list '- 1 (list 'expt u 2))))))
         ((eq? op 'acos) (let ((u (car args))) (list '/ (list '- (sym-deriv-1 u x)) (list 'sqrt (list '- 1 (list 'expt u 2))))))
         ((eq? op 'atan) (let ((u (car args))) (list '/ (sym-deriv-1 u x) (list '+ 1 (list 'expt u 2)))))
         ((eq? op 'sinh) (let ((u (car args))) (list '* (list 'cosh u) (sym-deriv-1 u x))))
         ((eq? op 'cosh) (let ((u (car args))) (list '* (list 'sinh u) (sym-deriv-1 u x))))
         ((eq? op 'tanh) (let ((u (car args))) (list '/ (sym-deriv-1 u x) (list 'expt (list 'cosh u) 2))))
         ((eq? op 'erf) (let ((u (car args))) (list '* (list '/ 2 (list 'sqrt 'pi)) (list 'exp (list '- (list 'expt u 2))) (sym-deriv-1 u x))))
         (else (list 'd/d x e)))))))

(defun sym-deriv (expr var &rest rest)
  "[sym] Compute n-th symbolic derivative (default n=1) of expr wrt var"
  (let ((n (if (empty? rest) 1 (car rest))))
    (let loop ((cur (simplify expr)) (k 0))
      (if (>= k n) cur (loop (simplify (sym-deriv-1 cur var)) (+ k 1))))))

(defun sym-linear-slope (u var)
  (if (not (sym-contains? u var))
      #f
      (let* ((eu (expand u))
             (d1 (sym-deriv eu var)))
        (if (or (sym-has-symbol? d1 'd/d) (sym-contains? d1 var) (equal? d1 0))
            #f
            d1))))

(defun sym-integrate-1 (e var allow-expand)
  (cond
    ((not (sym-contains? e var)) (list '* e var))
    ((eq? e var) (list '* 1/2 (list 'expt var 2)))
    ((not (pair? e)) (list 'int e var))
    (else
     (let ((op (car e)) (args (cdr e)))
       (cond
         ((eq? op '+) (cons '+ (map (fn (t) (sym-integrate-1 t var allow-expand)) args)))
         ((eq? op '-)
          (if (= (len args) 1)
              (list '- (sym-integrate-1 (car args) var allow-expand))
              (cons '- (map (fn (t) (sym-integrate-1 t var allow-expand)) args))))
         ((eq? op '*)
          (let* ((consts (filter (fn (f) (not (sym-contains? f var))) args))
                 (vars (filter (fn (f) (sym-contains? f var)) args)))
            (cond
              ((empty? vars) (list '* e var))
              ((not (empty? consts))
               (let ((c (if (= (len consts) 1) (car consts) (cons '* consts)))
                     (u (if (= (len vars) 1) (car vars) (cons '* vars))))
                 (list '* c (sym-integrate-1 u var allow-expand))))
              (allow-expand
               (let ((ex (expand e)))
                 (if (equal? ex e) (list 'int e var) (sym-integrate-1 ex var #f))))
              (else (list 'int e var)))))
         ((and (eq? op '/) (= (len args) 2))
          (let ((num (car args)) (den (cadr args)))
            (cond
              ((not (sym-contains? den var))
               (list '/ (sym-integrate-1 num var allow-expand) den))
              ((not (sym-contains? num var))
               (let ((slope (sym-linear-slope den var)))
                 (cond
                   (slope (list '* num (list '/ (list 'ln den) slope)))
                   ((and (pair? den) (or (eq? (car den) 'expt) (eq? (car den) '^)) (= (len den) 3)
                         (not (sym-contains? (nth den 2) var)))
                    (list '* num (sym-integrate-1 (list 'expt (cadr den) (list '- (nth den 2))) var allow-expand)))
                   ((and (pair? den) (eq? (car den) '+) (= (len den) 3)
                         (or (and (equal? (cadr den) 1) (pair? (nth den 2)) (eq? (car (nth den 2)) 'expt) (equal? (nth (nth den 2) 2) 2))
                             (and (equal? (nth den 2) 1) (pair? (cadr den)) (eq? (car (cadr den)) 'expt) (equal? (nth (cadr den) 2) 2))))
                    (let* ((sq (if (equal? (cadr den) 1) (nth den 2) (cadr den)))
                           (u (cadr sq))
                           (a (sym-linear-slope u var)))
                      (if a (list '* num (list '/ (list 'atan u) a)) (list 'int e var))))
                   ((and (pair? den) (eq? (car den) 'sqrt) (= (len den) 2)
                         (pair? (cadr den)) (eq? (car (cadr den)) '-) (= (len (cadr den)) 3)
                         (equal? (cadr (cadr den)) 1)
                         (pair? (nth (cadr den) 2)) (eq? (car (nth (cadr den) 2)) 'expt)
                         (equal? (nth (nth (cadr den) 2) 2) 2))
                    (let* ((u (cadr (nth (cadr den) 2)))
                           (a (sym-linear-slope u var)))
                      (if a (list '* num (list '/ (list 'asin u) a)) (list 'int e var))))
                   (else (list 'int e var)))))
              (allow-expand
               (let ((ex (expand e)))
                 (if (equal? ex e) (list 'int e var) (sym-integrate-1 ex var #f))))
              (else (list 'int e var)))))
         ((or (eq? op 'expt) (eq? op '^))
          (let ((base (car args)) (pow (cadr args)))
            (cond
              ((not (sym-contains? pow var))
               (let ((a (sym-linear-slope base var)))
                 (cond
                   (a (if (equal? pow -1)
                          (list '/ (list 'ln base) a)
                          (let ((np1 (simplify (list '+ pow 1))))
                            (list '/ (list 'expt base np1) (list '* a np1)))))
                   (allow-expand
                    (let ((ex (expand e)))
                      (if (equal? ex e) (list 'int e var) (sym-integrate-1 ex var #f))))
                   (else (list 'int e var)))))
              ((not (sym-contains? base var))
               (let ((a (sym-linear-slope pow var)))
                 (if a
                     (list '/ (list 'expt base pow) (list '* a (list 'ln base)))
                     (list 'int e var))))
              (else (list 'int e var)))))
         ((eq? op 'sqrt)
          (sym-integrate-1 (list 'expt (car args) 1/2) var allow-expand))
         ((eq? op 'exp)
          (let* ((u (car args)) (a (sym-linear-slope u var)))
            (if a (list '/ (list 'exp u) a) (list 'int e var))))
         ((eq? op 'sin)
          (let* ((u (car args)) (a (sym-linear-slope u var)))
            (if a (list '/ (list '- (list 'cos u)) a) (list 'int e var))))
         ((eq? op 'cos)
          (let* ((u (car args)) (a (sym-linear-slope u var)))
            (if a (list '/ (list 'sin u) a) (list 'int e var))))
         ((eq? op 'tan)
          (let* ((u (car args)) (a (sym-linear-slope u var)))
            (if a (list '/ (list '- (list 'ln (list 'cos u))) a) (list 'int e var))))
         ((eq? op 'sinh)
          (let* ((u (car args)) (a (sym-linear-slope u var)))
            (if a (list '/ (list 'cosh u) a) (list 'int e var))))
         ((eq? op 'cosh)
          (let* ((u (car args)) (a (sym-linear-slope u var)))
            (if a (list '/ (list 'sinh u) a) (list 'int e var))))
         ((eq? op 'ln)
          (let* ((u (car args)) (a (sym-linear-slope u var)))
            (if a (list '/ (list '- (list '* u (list 'ln u)) u) a) (list 'int e var))))
         (else (list 'int e var)))))))

(defun sym-integrate (expr var)
  "[sym] Rule-based symbolic indefinite integral (antiderivative) of expr wrt var"
  (simplify (sym-integrate-1 (simplify expr) var #t)))

(defun sym->fn (expr var)
  "[sym] Compile symbolic expression into a callable numerical function of var"
  (eval (list 'fn (list var) expr)))

(defun taylor (expr var x0 n)
  "[sym] Symbolic Taylor polynomial of expr around x0 up to degree n"
  (let loop ((k 0) (cur expr) (terms '()))
    (if (> k n)
        (simplify (cons '+ (reverse terms)))
        (let* ((val (eval (sym-subst cur var x0)))
               (coeff (/ val (! k)))
               (dx (if (= x0 0) var (list '- var x0)))
               (term (cond ((= coeff 0) 0)
                           ((= k 0) coeff)
                           ((= k 1) (list '* coeff dx))
                           (else (list '* coeff (list 'expt dx k))))))
          (loop (+ k 1) (sym-deriv cur var) (if (= coeff 0) terms (cons term terms)))))))

(defun solve-quad (a b c)
  "[sym] Exact/complex roots of quadratic a*x^2 + b*x + c = 0"
  (if (= a 0)
      (vec (/ (- c) b))
      (poly-roots (vec a b c))))

(defun solve-linear (expr var)
  "[sym] Solve linear symbolic expression expr = 0 for var (verifies strict linearity)"
  (let* ((e (simplify (expand expr)))
         (d1 (sym-deriv e var))
         (d2 (sym-deriv d1 var)))
    (cond
      ((or (sym-has-symbol? d1 'd/d)
           (sym-contains? d1 var)
           (not (equal? d2 0)))
       (error "Expression is not linear in target variable"))
      ((equal? d1 0)
       (let ((b (sym-subst e var 0)))
         (if (equal? b 0)
             (error "Infinitely many solutions: expression is identically 0")
             (error "No solution: constant non-zero expression"))))
      (else
       (let ((b (sym-subst e var 0)))
         (if (and (number? d1) (number? b))
             (/ (- b) d1)
             (simplify (list '/ (list '- b) d1))))))))

;; ============================================================================
;; 2. Polynomial Algebra (descending order [a_n ... a_1 a_0]) ([sym])
;; ============================================================================

(defun poly-trim (p)
  "[sym] Strip leading zeros from descending polynomial vector"
  (let ((v (list->vec p)))
    (let loop ((i 0))
      (if (or (>= i (- (len v) 1)) (not (= (nth v i) 0)))
          (slice v i (len v))
          (loop (+ i 1))))))

(defun poly-deg (p)
  "[sym] Degree of polynomial [a_n ... a_0]"
  (- (len (poly-trim p)) 1))

(defun poly-eval (p x)
  "[sym] Evaluate descending polynomial p at scalar, complex, or square matrix x (Horner)"
  (let ((v (list->vec p)))
    (if (empty? v)
        0
        (if (mat? x)
            (let ((id (eye (mat-rows x))))
              (fold (fn (acc c) (+ (* acc x) (* c id))) (* (nth v 0) id) (drop 1 v)))
            (fold (fn (acc c) (+ (* acc x) c)) (nth v 0) (drop 1 v))))))

(defun poly-add (p q)
  "[sym] Add two descending polynomials"
  (let* ((a (list->vec p)) (b (list->vec q))
         (la (len a)) (lb (len b)) (m (max la lb)))
    (poly-trim
     (map (fn (i)
            (let ((ia (- i (- m la))) (ib (- i (- m lb))))
              (+ (if (< ia 0) 0 (nth a ia)) (if (< ib 0) 0 (nth b ib)))))
          (range m)))))

(defun poly-sub (p q)
  "[sym] Subtract two descending polynomials"
  (poly-add p (map - q)))

(defun poly-scale (s p)
  "[sym] Multiply polynomial p by scalar s"
  (poly-trim (map (fn (c) (* s c)) (list->vec p))))

(defun poly-mul (p q)
  "[sym] Multiply two polynomials (exact via convolve)"
  (poly-trim (convolve p q)))

(defun poly-deriv (p)
  "[sym] Derivative of descending polynomial p"
  (let* ((v (poly-trim p)) (d (- (len v) 1)))
    (if (<= d 0)
        [0]
        (map (fn (i) (* (nth v i) (- d i))) (range d)))))

(defun poly-int (p &rest rest)
  "[sym] Antiderivative of descending polynomial p with optional constant c"
  (let* ((v (poly-trim p)) (n (len v)) (c (if (empty? rest) 0 (car rest))))
    (append (map (fn (i) (/ (nth v i) (- n i))) (range n)) (vec c))))

(defun poly-div (p q)
  "[sym] Polynomial long division -> [quotient remainder]"
  (let ((num (poly-trim p)) (den (poly-trim q)))
    (let ((dd (- (len den) 1)) (lc (nth den 0)))
      (let loop ((rem num) (quot '()))
        (let ((dr (- (len rem) 1)))
          (if (or (< dr dd) (and (= dr 0) (= (nth rem 0) 0)))
              (vec (if (empty? quot) [0] (poly-trim (reverse quot))) (poly-trim rem))
              (let* ((coeff (/ (nth rem 0) lc))
                     (shift (- dr dd))
                     (sub (append (map (fn (c) (* coeff c)) den) (map (fn (_) 0) (range shift))))
                     (nrem (poly-trim (poly-sub rem sub))))
                (loop nrem (cons coeff quot)))))))))

(defun poly-gcd (p q)
  "[sym] Monic polynomial greatest common divisor"
  (let loop ((a (poly-trim p)) (b (poly-trim q)) (k 0))
    (if (or (>= k 64) (and (= (len b) 1) (= (nth b 0) 0)))
        (let ((lc (nth a 0))) (if (= lc 0) a (poly-scale (/ 1 lc) a)))
        (loop b (nth (poly-div a b) 1) (+ k 1)))))

(defun poly-from-roots (roots)
  "[sym] Construct monic polynomial from vector of roots"
  (fold (fn (acc r) (poly-mul acc (vec 1 (- r)))) [1] (list->vec roots)))

;; ============================================================================
;; 3. Linear Algebra Helpers ([math])
;; ============================================================================

(defun eigvals (A) "[math] Eigenvalues vector of square matrix A" (cadr (assoc 'values (eig A))))
(defun svdvals (A) "[math] Singular values vector of matrix A" (cadr (assoc 'S (svd A))))

(defun diag (x)
  "[math] Build diagonal matrix from vector, or extract diagonal vector from matrix"
  (if (mat? x)
      (let ((n (min (mat-rows x) (mat-cols x))))
        (map (fn (i) (mat-ref x i i)) (range n)))
      (let* ((v (list->vec x)) (n (len v)))
        (mat-from-rows (map (fn (r) (map (fn (c) (if (= r c) (nth v r) 0)) (range n))) (range n))))))

(defun zeros (r c) "[math] r x c zero matrix" (mat-from-rows (map (fn (_) (map (fn (_) 0) (range c))) (range r))))
(defun ones (r c) "[math] r x c all-ones matrix" (mat-from-rows (map (fn (_) (map (fn (_) 1) (range c))) (range r))))
(defun outer (u v) "[math] Outer product matrix u * v^T" (mat-from-rows (map (fn (a) (map (fn (b) (* a b)) v)) u)))

(defun cond-num (A)
  "[math] Matrix 2-norm condition number sigma_max / sigma_min"
  (let ((s (svdvals A))) (/ (nth s 0) (last s))))

(defun pinv (A &rest rest)
  "[math] Moore-Penrose pseudoinverse via SVD"
  (let* ((sv (svd A))
         (U (cadr (assoc 'U sv)))
         (S (cadr (assoc 'S sv)))
         (Vt (cadr (assoc 'Vt sv)))
         (tol (if (empty? rest) (* 1e-12 (nth S 0)) (car rest)))
         (Sinv (diag (map (fn (x) (if (> x tol) (/ 1 x) 0)) S))))
    (* (transpose Vt) (* Sinv (transpose U)))))

(defun lstsq (A b)
  "[math] Least-squares solution min ||Ax - b||_2 via pseudoinverse"
  (* (pinv A) b))

(defun mat-pow (A n)
  "[math] Integer matrix power A^n via binary exponentiation"
  (let loop ((res (eye (mat-rows A))) (base (if (< n 0) (inv A) A)) (e (abs n)))
    (if (= e 0)
        res
        (loop (if (odd? e) (* res base) res) (* base base) (quot e 2)))))

;; ============================================================================
;; 4. Multi-D Calculus, Optimization & Series ([sym])
;; ============================================================================

(defun sum-series (f k0 k1)
  "[sym] Finite series sum_{k=k0}^{k1} f(k)"
  (let loop ((k k0) (acc 0))
    (if (> k k1) acc (loop (+ k 1) (+ acc (f k))))))

(defun prod-series (f k0 k1)
  "[sym] Finite product prod_{k=k0}^{k1} f(k)"
  (let loop ((k k0) (acc 1))
    (if (> k k1) acc (loop (+ k 1) (* acc (f k))))))

(defun grad (f pt &rest rest)
  "[sym] Numerical gradient vector of scalar function f at point pt"
  (let* ((v (list->vec pt)) (n (len v)) (h (if (empty? rest) 1e-5 (car rest))))
    (map (fn (i)
           (let ((xp (vec-set v i (+ (nth v i) h)))
                 (xm (vec-set v i (- (nth v i) h))))
             (/ (- (f xp) (f xm)) (* 2 h))))
         (range n))))

(defun jacobian (f pt &rest rest)
  "[sym] Numerical Jacobian matrix of vector-valued function f at point pt"
  (let* ((v (list->vec pt)) (n (len v)) (h (if (empty? rest) 1e-5 (car rest)))
         (cols (map (fn (j)
                      (let ((xp (vec-set v j (+ (nth v j) h)))
                            (xm (vec-set v j (- (nth v j) h))))
                        (/ (- (f xp) (f xm)) (* 2 h))))
                    (range n))))
    (transpose (mat-from-rows cols))))

(defun hessian (f pt &rest rest)
  "[sym] Numerical Hessian matrix of scalar function f at point pt"
  (let* ((v (list->vec pt)) (n (len v)) (h (if (empty? rest) 1e-4 (car rest))))
    (mat-from-rows
     (map (fn (i)
            (map (fn (j)
                   (if (= i j)
                       (/ (+ (f (vec-set v i (+ (nth v i) h)))
                             (- (* 2 (f v)))
                             (f (vec-set v i (- (nth v i) h))))
                          (* h h))
                       (let* ((pp (vec-set (vec-set v i (+ (nth v i) h)) j (+ (nth v j) h)))
                              (pm (vec-set (vec-set v i (+ (nth v i) h)) j (- (nth v j) h)))
                              (mp (vec-set (vec-set v i (- (nth v i) h)) j (+ (nth v j) h)))
                              (mm (vec-set (vec-set v i (- (nth v i) h)) j (- (nth v j) h))))
                         (/ (+ (f pp) (- (f pm)) (- (f mp)) (f mm)) (* 4 h h)))))
                 (range n)))
          (range n)))))

(defun minimize (f a b &rest rest)
  "[sym] 1D Golden-section minimization on [a, b] -> ((x xmin) (fx fmin))"
  (let ((tol (if (empty? rest) 1e-10 (car rest)))
        (gr (/ (- (sqrt 5) 1) 2)))
    (let loop ((lo a) (hi b) (c (- b (* gr (- b a)))) (d (+ a (* gr (- b a)))) (k 0))
      (if (or (< (abs (- hi lo)) tol) (>= k 200))
          (let ((xm (/ (+ lo hi) 2))) (list (list 'x xm) (list 'fx (f xm))))
          (if (< (f c) (f d))
              (loop lo d (- d (* gr (- d lo))) c (+ k 1))
              (loop c hi d (+ c (* gr (- hi c))) (+ k 1)))))))

(defun maximize (f a b &rest rest)
  "[sym] 1D maximization on [a, b] -> ((x xmax) (fx fmax))"
  (let* ((res (apply minimize (cons (fn (x) (- (f x))) (cons a (cons b rest)))))
         (xm (cadr (assoc 'x res))))
    (list (list 'x xm) (list 'fx (f xm)))))

(defun find-root (f a b &rest rest) "[sym] Bracketed Brent root finder on [a, b]" (apply root (cons f (cons a (cons b rest)))))
(defun nsolve (f x0 &rest rest) "[sym] Numerical root finder via Newton-Raphson" (apply newton (cons f (cons x0 rest))))

(defun limit (f x0 &rest rest)
  "[sym] Numerical limit of f(x) as x -> x0 ('both, 'right, or 'left; supports inf/-inf)"
  (let ((dir (if (empty? rest) 'both (car rest))))
    (cond
      ((infinite? x0)
       (let ((s (if (> x0 0) 1 -1)))
         (f (* s 1e8))))
      ((eq? dir 'right) (f (+ x0 1e-9)))
      ((eq? dir 'left) (f (- x0 1e-9)))
      (else (/ (+ (f (+ x0 1e-9)) (f (- x0 1e-9))) 2)))))

(defun ode-table (f y0 t0 t1 &rest rest)
  "[sym] ODE trajectory table [[t0 y0] ... [t1 y1]] via adaptive ode-solve"
  (let* ((n (if (empty? rest) 10 (car rest)))
         (dt (/ (- t1 t0) n)))
    (let loop ((k 0) (t t0) (y y0) (acc (list (vec t0 y0))))
      (if (>= k n)
          (list->vec (reverse acc))
          (let* ((tn (+ t dt)) (yn (ode-solve f y t tn)))
            (loop (+ k 1) tn yn (cons (vec tn yn) acc)))))))

;; ============================================================================
;; 5. Probability Distributions (10 families, full MPFR precision) ([stats])
;; ============================================================================

(defun norm-pdf (x &rest rest)
  "[stats] Normal PDF N(mu=0, sigma=1)"
  (let ((mu (if (empty? rest) 0 (car rest)))
        (sg (if (< (len rest) 2) 1 (cadr rest))))
    (let ((z (/ (- x mu) sg)))
      (/ (exp (/ (- (* z z)) 2)) (* sg (sqrt (* 2 pi)))))))

(defun norm-cdf (x &rest rest)
  "[stats] Normal CDF N(mu=0, sigma=1)"
  (let ((mu (if (empty? rest) 0 (car rest)))
        (sg (if (< (len rest) 2) 1 (cadr rest))))
    (* 1/2 (erfc (/ (- mu x) (* sg (sqrt 2)))))))

(defun norm-icdf (p &rest rest)
  "[stats] Normal inverse CDF / quantile N(mu=0, sigma=1)"
  (let ((mu (if (empty? rest) 0 (car rest)))
        (sg (if (< (len rest) 2) 1 (cadr rest))))
    (+ mu (* sg (- (sqrt 2)) (erfcinv (* 2 p))))))

(defun t-pdf (x df)
  "[stats] Student's t PDF with df degrees of freedom"
  (* (/ (gamma (/ (+ df 1) 2)) (* (sqrt (* df pi)) (gamma (/ df 2))))
     (expt (+ 1 (/ (* x x) df)) (- (/ (+ df 1) 2)))))

(defun t-cdf (x df)
  "[stats] Student's t CDF with df degrees of freedom"
  (let ((ib (reg-beta-i (/ df (+ df (* x x))) (/ df 2) 1/2)))
    (if (>= x 0) (- 1 (/ ib 2)) (/ ib 2))))

(defun t-icdf (p df)
  "[stats] Student's t inverse CDF / quantile"
  (root (fn (x) (- (t-cdf x df) p)) -1e4 1e4))

(defun chi2-pdf (x k)
  "[stats] Chi-square PDF with k degrees of freedom"
  (if (<= x 0) 0 (/ (* (expt x (- (/ k 2) 1)) (exp (/ (- x) 2))) (* (expt 2 (/ k 2)) (gamma (/ k 2))))))

(defun chi2-cdf (x k) "[stats] Chi-square CDF" (if (<= x 0) 0 (reg-gamma-p (/ k 2) (/ x 2))))
(defun chi2-icdf (p k) "[stats] Chi-square quantile" (root (fn (x) (- (chi2-cdf x k) p)) 0 (+ k (* 20 (sqrt (* 2 k))) 50)))

(defun f-pdf (x d1 d2)
  "[stats] F-distribution PDF(d1, d2)"
  (if (<= x 0) 0
      (/ (sqrt (/ (* (expt (* d1 x) d1) (expt d2 d2)) (expt (+ (* d1 x) d2) (+ d1 d2))))
         (* x (beta (/ d1 2) (/ d2 2))))))

(defun f-cdf (x d1 d2) "[stats] F-distribution CDF(d1, d2)" (if (<= x 0) 0 (reg-beta-i (/ (* d1 x) (+ (* d1 x) d2)) (/ d1 2) (/ d2 2))))
(defun f-icdf (p d1 d2) "[stats] F-distribution quantile" (root (fn (x) (- (f-cdf x d1 d2) p)) 0 1e5))

(defun binom-pmf (k n p) "[stats] Binomial PMF P(X = k)" (* (binomial n k) (expt p k) (expt (- 1 p) (- n k))))
(define binom-pdf binom-pmf)
(defun binom-cdf (k n p) "[stats] Binomial CDF P(X <= k)" (sum-series (fn (j) (binom-pmf j n p)) 0 (floor k)))

(defun poisson-pmf (k lam) "[stats] Poisson PMF P(X = k)" (/ (* (expt lam k) (exp (- lam))) (! k)))
(define poisson-pdf poisson-pmf)
(defun poisson-cdf (k lam) "[stats] Poisson CDF P(X <= k)" (reg-gamma-q (+ (floor k) 1) lam))

(defun exp-pdf (x lam) "[stats] Exponential PDF(lambda)" (if (< x 0) 0 (* lam (exp (- (* lam x))))))
(defun exp-cdf (x lam) "[stats] Exponential CDF(lambda)" (if (< x 0) 0 (- 1 (exp (- (* lam x))))))
(defun exp-icdf (p lam) "[stats] Exponential quantile" (/ (- (ln (- 1 p))) lam))

(defun unif-pdf (x a b) "[stats] Continuous Uniform PDF on [a, b]" (if (and (>= x a) (<= x b)) (/ 1 (- b a)) 0))
(defun unif-cdf (x a b) "[stats] Continuous Uniform CDF on [a, b]" (cond ((< x a) 0) ((> x b) 1) (else (/ (- x a) (- b a)))))
(defun unif-icdf (p a b) "[stats] Continuous Uniform quantile" (+ a (* p (- b a))))

(defun beta-pdf (x a b) "[stats] Beta PDF(a, b) on [0, 1]" (if (or (< x 0) (> x 1)) 0 (/ (* (expt x (- a 1)) (expt (- 1 x) (- b 1))) (beta a b))))
(defun beta-cdf (x a b) "[stats] Beta CDF(a, b)" (reg-beta-i x a b))
(defun beta-icdf (p a b) "[stats] Beta quantile" (root (fn (x) (- (beta-cdf x a b) p)) 0 1))

(defun gamma-pdf (x k theta) "[stats] Gamma PDF(shape k, scale theta)" (if (<= x 0) 0 (/ (* (expt x (- k 1)) (exp (/ (- x) theta))) (* (gamma k) (expt theta k)))))
(defun gamma-cdf (x k theta) "[stats] Gamma CDF(shape k, scale theta)" (if (<= x 0) 0 (reg-gamma-p k (/ x theta))))
(defun gamma-icdf (p k theta) "[stats] Gamma quantile" (root (fn (x) (- (gamma-cdf x k theta) p)) 0 (* theta (+ k (* 20 (sqrt k)) 50))))

(defun pdf (dist &rest args)
  "[stats] Generic distribution PDF/PMF ('norm, 't, 'chi2, 'f-dist, 'binom, 'poisson, 'exp-dist, 'unif, 'beta-dist, 'gamma-dist)"
  (cond ((eq? dist 'norm) (apply norm-pdf args))
        ((eq? dist 't) (apply t-pdf args))
        ((eq? dist 'chi2) (apply chi2-pdf args))
        ((eq? dist 'f-dist) (apply f-pdf args))
        ((eq? dist 'binom) (apply binom-pmf args))
        ((eq? dist 'poisson) (apply poisson-pmf args))
        ((eq? dist 'exp-dist) (apply exp-pdf args))
        ((eq? dist 'unif) (apply unif-pdf args))
        ((eq? dist 'beta-dist) (apply beta-pdf args))
        ((eq? dist 'gamma-dist) (apply gamma-pdf args))))

(defun cdf (dist &rest args)
  "[stats] Generic distribution CDF"
  (cond ((eq? dist 'norm) (apply norm-cdf args))
        ((eq? dist 't) (apply t-cdf args))
        ((eq? dist 'chi2) (apply chi2-cdf args))
        ((eq? dist 'f-dist) (apply f-cdf args))
        ((eq? dist 'binom) (apply binom-cdf args))
        ((eq? dist 'poisson) (apply poisson-cdf args))
        ((eq? dist 'exp-dist) (apply exp-cdf args))
        ((eq? dist 'unif) (apply unif-cdf args))
        ((eq? dist 'beta-dist) (apply beta-cdf args))
        ((eq? dist 'gamma-dist) (apply gamma-cdf args))))

(defun icdf (dist &rest args)
  "[stats] Generic distribution inverse CDF / quantile"
  (cond ((eq? dist 'norm) (apply norm-icdf args))
        ((eq? dist 't) (apply t-icdf args))
        ((eq? dist 'chi2) (apply chi2-icdf args))
        ((eq? dist 'f-dist) (apply f-icdf args))
        ((eq? dist 'exp-dist) (apply exp-icdf args))
        ((eq? dist 'unif) (apply unif-icdf args))
        ((eq? dist 'beta-dist) (apply beta-icdf args))
        ((eq? dist 'gamma-dist) (apply gamma-icdf args))))

;; ============================================================================
;; 6. Discrete Math, Number Theory & Combinatorics ([math])
;; ============================================================================

(defun prime-factors (n) "[math] Distinct prime factors of n" (map (fn (pe) (nth pe 0)) (factor n)))

(defun totient (n)
  "[math] Euler's totient function phi(n)"
  (fold (fn (acc pe) (let ((p (nth pe 0))) (* (quot acc p) (- p 1)))) n (factor n)))

(defun mobius (n)
  "[math] Mobius function mu(n) in {-1, 0, 1}"
  (let ((fs (factor n)))
    (if (any? (fn (pe) (> (nth pe 1) 1)) fs) 0 (if (even? (len fs)) 1 -1))))

(defun divisor-count (n)
  "[math] Number of positive divisors tau(n)"
  (fold (fn (acc pe) (* acc (+ (nth pe 1) 1))) 1 (factor n)))

(defun divisor-sum (n &rest rest)
  "[math] Sum of k-th powers of divisors sigma_k(n) (default k=1)"
  (let ((k (if (empty? rest) 1 (car rest))))
    (if (= k 0)
        (divisor-count n)
        (fold (fn (acc pe)
                (let ((p (nth pe 0)) (e (nth pe 1)))
                  (* acc (/ (- (expt p (* k (+ e 1))) 1) (- (expt p k) 1)))))
              1 (factor n)))))

(defun divisors (n)
  "[math] Sorted vector of all positive divisors of n"
  (let ((fs (factor n)))
    (sort
     (fold (fn (acc pe)
             (let ((p (nth pe 0)) (e (nth pe 1)))
               (fold (fn (out d)
                       (append out (map (fn (k) (* d (expt p k))) (range (+ e 1)))))
                     [] acc)))
           [1] fs))))

(defun crt (rems mods)
  "[math] Chinese Remainder Theorem -> [x M] satisfying x = r_i (mod m_i)"
  (let ((rs (list->vec rems)) (ms (list->vec mods)))
    (let loop ((i 1) (x (mod (nth rs 0) (nth ms 0))) (m (nth ms 0)))
      (if (>= i (len rs))
          (vec x m)
          (let* ((ri (nth rs i)) (mi (nth ms i))
                 (eg (egcd m mi)) (g (nth eg 0)) (s (nth eg 1))
                 (diff (- ri x))
                 (l (* (quot m g) mi))
                 (nx (mod (+ x (* m (* (quot diff g) s))) l)))
            (loop (+ i 1) nx l))))))

(defun mod-div (a b m) "[math] Modular division (a / b) mod m" (mod (* a (mod-inv b m)) m))
(defun catalan (n) "[math] Exact n-th Catalan number C_n" (quot (binomial (* 2 n) n) (+ n 1)))
(defun derangements (n)
  "[math] Exact subfactorial !n (number of derangements)"
  (let loop ((k 0) (a 1) (b 0))
    (if (= k n) a (loop (+ k 1) b (* (+ k 1) (+ a b))))))
(define subfactorial derangements)

(defun stirling2 (n k)
  "[math] Stirling number of the second kind S(n, k)"
  (quot (sum-series (fn (j) (* (if (even? (- k j)) 1 -1) (binomial k j) (expt j n))) 0 k) (! k)))

(defun bell (n) "[math] Exact n-th Bell number B_n" (sum-series (fn (k) (stirling2 n k)) 0 n))
(defun double-factorial (n)
  "[math] Double factorial n!!"
  (let loop ((k n) (acc 1)) (if (<= k 1) acc (loop (- k 2) (* acc k)))))
(define !! double-factorial)

(defun multinomial (ks)
  "[math] Exact multinomial coefficient (sum ks)! / prod(k_i!)"
  (/ (! (sum ks)) (prod (map ! ks))))

(defun convergents (cf)
  "[math] Exact rational convergents from continued fraction vector"
  (let ((v (list->vec cf)))
    (let loop ((i 0) (p0 0) (p1 1) (q0 1) (q1 0) (out '()))
      (if (>= i (len v))
          (list->vec (reverse out))
          (let* ((a (nth v i)) (p2 (+ (* a p1) p0)) (q2 (+ (* a q1) q0)))
            (loop (+ i 1) p1 p2 q1 q2 (cons (/ p2 q2) out)))))))

;; ============================================================================
;; 7. Electrical, RF, DSP & Control Engineering ([eng])
;; ============================================================================

(defun phasor (mag ang &rest rest)
  "[eng] Complex phasor mag ∠ ang (defaults to degrees; honors rad/deg units)"
  (let ((mode (if (empty? rest) 'deg (car rest))))
    (cond ((qty? ang) (* mag (+ (cos ang) (* 1i (sin ang)))))
          ((eq? mode 'rad) (* mag (+ (cos ang) (* 1i (sin ang)))))
          (else (* mag (+ (cosd ang) (* 1i (sind ang))))))))
(define z->rect phasor)

(defun z->polar (z &rest rest)
  "[eng] Convert complex phasor to [mag angle] (defaults to degrees)"
  (let* ((mode (if (empty? rest) 'deg (car rest)))
         (r (abs z))
         (a (atan2 (im z) (re z))))
    (vec r (if (eq? mode 'rad) a (if (eq? (angle-mode) 'deg) a (rad->deg a))))))

(defun xc (f c) "[eng] Capacitive reactance 1 / (2*pi*f*C)" (/ 1 (* 2 pi f c)))
(defun xl (f l) "[eng] Inductive reactance 2*pi*f*L" (* 2 pi f l))
(defun zc (f c) "[eng] Capacitive complex impedance -i / (2*pi*f*C)" (/ -1i (* 2 pi f c)))
(defun zl (f l) "[eng] Inductive complex impedance +i * 2*pi*f*L" (* 1i 2 pi f l))
(defun par (&rest zs)
  "[eng] Parallel combination 1 / sum(1/z_i) (short-circuit 0-safe)"
  (if (any? (fn (z) (= z 0)) zs) 0 (/ 1 (apply + (map (fn (z) (/ 1 z)) zs)))))

(defun vdiv (a b &rest rest)
  "[eng] Voltage divider: (vdiv Vin R1 R2) or 2-arg ratio (vdiv R1 R2)"
  (if (empty? rest) (/ b (+ a b)) (* a (/ (car rest) (+ b (car rest))))))

(defun cdiv (iin z1 z2) "[eng] Current divider: branch current through z1" (* iin (/ z2 (+ z1 z2))))
(defun rc-fc (r c) "[eng] RC cutoff frequency 1 / (2*pi*R*C)" (/ 1 (* 2 pi r c)))
(defun rl-fc (r l) "[eng] RL cutoff frequency R / (2*pi*L)" (/ r (* 2 pi l)))
(defun lc-f0 (l c) "[eng] LC resonant frequency 1 / (2*pi*sqrt(L*C))" (/ 1 (* 2 pi (sqrt (* l c)))))

(defun rlc-q (r l c &rest rest)
  "[eng] RLC quality factor Q ('series default or 'parallel)"
  (let ((topo (if (empty? rest) 'series (car rest))))
    (if (eq? topo 'parallel) (* r (sqrt (/ c l))) (/ (sqrt (/ l c)) r))))

(defun rlc-bw (f0 q) "[eng] RLC -3 dB bandwidth f0 / Q" (/ f0 q))
(defun rlc-zeta (r l c &rest rest) "[eng] RLC damping ratio 1 / (2*Q)" (/ 1 (* 2 (apply rlc-q (cons r (cons l (cons c rest)))))))

;; Decibels
(defun db10 (x &rest rest) "[eng] Power decibels 10*log10(x [/ ref])" (* 10 (log10 (if (empty? rest) x (/ x (car rest))))))
(define db db10)
(defun db20 (x &rest rest) "[eng] Amplitude/voltage decibels 20*log10(x [/ ref])" (* 20 (log10 (if (empty? rest) x (/ x (car rest))))))
(defun undb10 (d) "[eng] Inverse power dB 10^(d/10)" (expt 10 (/ d 10)))
(define undb undb10)
(defun undb20 (d) "[eng] Inverse voltage dB 10^(d/20)" (expt 10 (/ d 20)))
(defun dbm (p) "[eng] Power in dBm (unit-aware; bare scalar in mW)" (* 10 (log10 (if (qty? p) (/ p (u 1 mW)) p))))
(defun undbm (d) "[eng] Convert dBm to power Quantity in mW" (u (expt 10 (/ d 10)) mW))
(defun dbw (p) "[eng] Power in dBW (unit-aware; bare scalar in W)" (* 10 (log10 (if (qty? p) (/ p (u 1 W)) p))))
(defun undbw (d) "[eng] Convert dBW to power Quantity in W" (u (expt 10 (/ d 10)) W))
(defun dbm->vrms (d &rest rest)
  "[eng] RMS voltage from dBm across load z0 (default 50 Ohm)"
  (let ((z0 (if (empty? rest) (u 50 Ohm) (car rest)))) (si (sqrt (* (undbm d) z0)))))

;; RF & Signal Chain
(defun gamma-rf (zl &rest rest)
  "[eng] Reflection coefficient (ZL - Z0) / (ZL + Z0) (default Z0 = 50 Ohm)"
  (let ((z0 (if (empty? rest) (if (qty? zl) (u 50 Ohm) 50) (car rest)))) (/ (- zl z0) (+ zl z0))))

(defun vswr (a &rest rest)
  "[eng] VSWR from |gamma| or (vswr ZL Z0)"
  (let ((g (abs (if (empty? rest) a (gamma-rf a (car rest)))))) (/ (+ 1 g) (- 1 g))))

(defun return-loss (a &rest rest)
  "[eng] Return loss in dB from |gamma| or (return-loss ZL Z0)"
  (let ((g (abs (if (empty? rest) a (gamma-rf a (car rest)))))) (- (* 20 (log10 g)))))

(defun mismatch-loss (g) "[eng] Mismatch loss in dB: -10*log10(1 - |gamma|^2)" (- (* 10 (log10 (- 1 (expt (abs g) 2))))))
(defun wavelength (f &rest rest) "[eng] Wavelength v / f (default v = phys:c)" (/ (if (empty? rest) phys:c (car rest)) f))
(defun wave-freq (lam &rest rest) "[eng] Wave frequency v / lambda (default v = phys:c)" (/ (if (empty? rest) phys:c (car rest)) lam))
(defun fspl (d f) "[eng] Free-space path loss linear ratio (4*pi*d*f/c)^2" (expt (/ (* 4 pi d f) phys:c) 2))
(defun fspl-db (d f) "[eng] Free-space path loss in dB" (db10 (fspl d f)))
(defun friis (pt gt gr d f) "[eng] Friis received power Pt * Gt * Gr / FSPL" (/ (* pt gt gr) (fspl d f)))
(defun skin-depth (f rho &rest rest)
  "[eng] Conductor skin depth sqrt(rho / (pi*f*mu0*mu_r))"
  (let ((mur (if (empty? rest) 1 (car rest)))) (si (sqrt (/ rho (* pi f phys:mu0 mur))))))
(defun temp->K (T) "[eng] Convert absolute temperature Quantity to K safely (bare scalar passes through)" (if (qty? T) (to T K) T))
(defun thermal-noise (bw &rest rest)
  "[eng] Johnson-Nyquist thermal noise power kB*T*B (default T = 290 K)"
  (let ((T (if (empty? rest) (u 290 K) (temp->K (car rest))))) (si (* phys:kB T bw))))
(defun noise-vrms (r bw &rest rest)
  "[eng] Resistor thermal noise RMS voltage sqrt(4*kB*T*R*B)"
  (let ((T (if (empty? rest) (u 290 K) (temp->K (car rest))))) (si (sqrt (* 4 phys:kB T r bw)))))
(defun snr-bits (n) "[eng] Ideal N-bit ADC SQNR in dB (6.02N + 1.76)" (+ (* 20 n (log10 2)) (* 10 (log10 3/2))))
(defun enob (sinad-db) "[eng] Effective number of bits from SINAD (dB)" (/ (- sinad-db (* 10 (log10 3/2))) (* 20 (log10 2))))
(defun opamp-inv (rf rin) "[eng] Inverting op-amp voltage gain -Rf/Rin" (- (/ rf rin)))
(defun opamp-noninv (rf rg) "[eng] Non-inverting op-amp voltage gain 1 + Rf/Rg" (+ 1 (/ rf rg)))

;; DSP Windows & Bode Plots
(defun hann (n) "[eng] Symmetric Hann window of length n" (map (fn (k) (* 1/2 (- 1 (cos (/ (* 2 pi k) (- n 1)))))) (range n)))
(defun hamming (n) "[eng] Symmetric Hamming window of length n" (map (fn (k) (- 27/50 (* 23/50 (cos (/ (* 2 pi k) (- n 1)))))) (range n)))
(defun blackman (n) "[eng] Symmetric Blackman window of length n" (map (fn (k) (+ (- 21/50 (* 1/2 (cos (/ (* 2 pi k) (- n 1))))) (* 2/25 (cos (/ (* 4 pi k) (- n 1)))))) (range n)))
(defun tf-eval (num den s) "[eng] Evaluate rational transfer function H(s) = B(s)/A(s)" (/ (poly-eval num s) (poly-eval den s)))
(defun bode (num den w)
  "[eng] Bode [mag_dB phase_deg] of continuous H(s) at angular freq w (or Hz Quantity)"
  (let* ((omega (if (qty? w) (* 2 pi (mag w Hz)) w))
         (h (tf-eval num den (* 1i omega))))
    (vec (db20 (abs h)) (nth (z->polar h 'deg) 1))))
(defun bode-mag (num den w) "[eng] Bode magnitude in dB of H(s) at w" (nth (bode num den w) 0))
(defun bode-phase (num den w) "[eng] Bode phase in degrees of H(s) at w" (nth (bode num den w) 1))

;; ============================================================================
;; 8. Mechanical, Fluid & Thermal Engineering ([eng])
;; ============================================================================

(defun stress (F A) "[eng] Normal stress F / A" (/ F A))
(defun strain (dL L0) "[eng] Axial strain dL / L0" (/ dL L0))
(defun safety-factor (strength stress-val) "[eng] Factor of safety strength / stress" (/ strength stress-val))
(defun axial-defl (F L A E) "[eng] Axial bar elongation F*L / (A*E)" (/ (* F L) (* A E)))
(defun von-mises (sx sy &rest rest)
  "[eng] 2D plane-stress von Mises equivalent stress"
  (let ((txy (if (empty? rest) 0 (car rest))))
    (sqrt (+ (- (* sx sx) (* sx sy)) (* sy sy) (* 3 txy txy)))))
(defun rect-I (b h) "[eng] Rectangular cross-section second moment of area b*h^3/12" (/ (* b (expt h 3)) 12))
(defun circ-I (d) "[eng] Circular cross-section second moment of area pi*d^4/64" (/ (* pi (expt d 4)) 64))
(defun bending-stress (M y I) "[eng] Flexural bending stress M*y / I" (/ (* M y) I))
(defun reynolds (rho v L mu) "[eng] Reynolds number rho*v*L / mu" (/ (* rho v L) mu))
(defun darcy-weisbach (f L D v) "[eng] Darcy-Weisbach head loss f*(L/D)*(v^2 / 2g0)" (* f (/ L D) (/ (* v v) (* 2 phys:g0))))
(defun mach (v a) "[eng] Mach number v / a" (/ v a))
(defun speed-of-sound (T &rest rest)
  "[eng] Ideal-gas speed of sound sqrt(gamma*R_spec*T) (default dry air)"
  (let ((gam (if (empty? rest) 7/5 (car rest)))
        (rspec (if (< (len rest) 2) (u 287.058 J/(kg*K)) (cadr rest))))
    (si (sqrt (* gam rspec (temp->K T))))))
(defun isen-T-ratio (M &rest rest) "[eng] Isentropic T0/T = 1 + ((gamma-1)/2)*M^2" (let ((g (if (empty? rest) 7/5 (car rest)))) (+ 1 (* (/ (- g 1) 2) M M))))
(defun isen-P-ratio (M &rest rest) "[eng] Isentropic P0/P" (let ((g (if (empty? rest) 7/5 (car rest)))) (expt (isen-T-ratio M g) (/ g (- g 1)))))
(defun isen-rho-ratio (M &rest rest) "[eng] Isentropic rho0/rho" (let ((g (if (empty? rest) 7/5 (car rest)))) (expt (isen-T-ratio M g) (/ 1 (- g 1)))))
(defun delta-T (T1 T2) "[eng] Temperature difference T1 - T2" (- T1 T2))
(defun heat-cond (k A dT L) "[eng] Fourier conduction heat rate k*A*dT/L" (/ (* k A dT) L))
(defun heat-conv (h A dT) "[eng] Newton convection heat rate h*A*dT" (* h A dT))
(defun heat-rad (eps A T &rest rest)
  "[eng] Stefan-Boltzmann radiative heat transfer eps*sigma*A*(T^4 - T_surr^4)"
  (let ((tk (temp->K T))
        (ts (if (empty? rest) (if (qty? T) (u 0 K) 0) (temp->K (car rest)))))
    (* eps phys:sigma A (- (expt tk 4) (expt ts 4)))))
(defun ideal-gas-P (n T V) "[eng] Ideal gas pressure P = n*R*T / V" (/ (* n phys:R (temp->K T)) V))
(defun ideal-gas-V (n T P) "[eng] Ideal gas volume V = n*R*T / P" (/ (* n phys:R (temp->K T)) P))
(defun ideal-gas-n (P V T) "[eng] Ideal gas moles n = P*V / (R*T)" (/ (* P V) (* phys:R (temp->K T))))
(defun ideal-gas-T (P V n) "[eng] Ideal gas temperature T = P*V / (n*R)" (/ (* P V) (* n phys:R)))
(defun c->k (c) "[eng] Celsius to Kelvin (exact)" (+ c 5463/20))
(defun k->c (k) "[eng] Kelvin to Celsius (exact)" (- k 5463/20))
(defun c->f (c) "[eng] Celsius to Fahrenheit (exact)" (+ (* c 9/5) 32))
(defun f->c (f) "[eng] Fahrenheit to Celsius (exact)" (* (- f 32) 5/9))
(defun f->k (f) "[eng] Fahrenheit to Kelvin (exact)" (* (+ f 45967/100) 5/9))
(defun k->f (k) "[eng] Kelvin to Fahrenheit (exact)" (- (* k 9/5) 45967/100))

;; ============================================================================
;; 9. Financial & Engineering Economics ([eng])
;; ============================================================================

(defun pmt (rate nper pv &rest rest)
  "[eng] Periodic payment (TVM): (pmt rate nper pv [fv 0] [type 0])"
  (let ((fv (if (empty? rest) 0 (car rest)))
        (typ (if (< (len rest) 2) 0 (cadr rest))))
    (if (= rate 0)
        (/ (- (+ pv fv)) nper)
        (let ((pvif (expt (+ 1 rate) nper)))
          (/ (- (+ (* pv pvif) fv)) (* (+ 1 (* rate typ)) (/ (- pvif 1) rate)))))))

(defun fv (rate nper pmt-v pv &rest rest)
  "[eng] Future value (TVM): (fv rate nper pmt pv [type 0])"
  (let ((typ (if (empty? rest) 0 (car rest))))
    (if (= rate 0)
        (- (+ pv (* pmt-v nper)))
        (let ((pvif (expt (+ 1 rate) nper)))
          (- (+ (* pv pvif) (* pmt-v (+ 1 (* rate typ)) (/ (- pvif 1) rate))))))))

(defun pv (rate nper pmt-v &rest rest)
  "[eng] Present value (TVM): (pv rate nper pmt [fv 0] [type 0])"
  (let ((fv-v (if (empty? rest) 0 (car rest)))
        (typ (if (< (len rest) 2) 0 (cadr rest))))
    (if (= rate 0)
        (- (+ fv-v (* pmt-v nper)))
        (let ((pvif (expt (+ 1 rate) nper)))
          (/ (- (+ fv-v (* pmt-v (+ 1 (* rate typ)) (/ (- pvif 1) rate)))) pvif)))))

(defun npv (rate cfs)
  "[eng] Net present value sum_{t=0}^n CF_t / (1 + rate)^t"
  (let ((v (list->vec cfs)))
    (fold (fn (acc i) (+ acc (/ (nth v i) (expt (+ 1 rate) i)))) 0 (range (len v)))))

(defun irr (cfs &rest rest)
  "[eng] Internal rate of return solving NPV(r, cfs) = 0"
  (let ((guess (if (empty? rest) 0.1 (car rest))))
    (newton (fn (r) (npv r cfs)) guess)))

(defun cagr (start end n) "[eng] Compound annual growth rate (end/start)^(1/n) - 1" (- (expt (/ end start) (/ 1 n)) 1))

(defun compound (principal rate n &rest rest)
  "[eng] Compound growth P*(1 + r/m)^(m*n) (pass m='cont for P*e^(r*n))"
  (let ((m (if (empty? rest) 1 (car rest))))
    (if (or (eq? m 'cont) (infinite? m))
        (* principal (exp (* rate n)))
        (* principal (expt (+ 1 (/ rate m)) (* m n))))))

(defun total-interest (principal rate nper)
  "[eng] Total interest paid over an amortizing loan"
  (- (* (- (pmt rate nper principal)) nper) principal))

;; ============================================================================
;; 10. CS, Bitwise & Networking ([eng])
;; ============================================================================

(defun clz (n &rest rest)
  "[eng] Count leading zero bits in width (default 64)"
  (let ((bits (if (empty? rest) 64 (car rest)))) (- bits (bit-len (bit-and n (- (bit-shl 1 bits) 1))))))
(defun mask (width &rest rest)
  "[eng] Bitmask of width 1-bits shifted left by offset (default 0)"
  (let ((off (if (empty? rest) 0 (car rest)))) (bit-shl (- (bit-shl 1 width) 1) off)))
(defun bit-extract (n offset width) "[eng] Extract unsigned bitfield [offset..offset+width)" (bit-and (bit-shr n offset) (- (bit-shl 1 width) 1)))
(defun bit-field (n hi lo) "[eng] Extract inclusive bitfield [hi:lo]" (bit-extract n lo (+ (- hi lo) 1)))
(defun bit-test? (n pos) "[eng] True if bit pos is 1" (= (bit-and (bit-shr n pos) 1) 1))
(defun bit-set (n pos) "[eng] Set bit pos to 1" (bit-or n (bit-shl 1 pos)))
(defun bit-clear (n pos) "[eng] Clear bit pos to 0" (bit-and n (bit-not (bit-shl 1 pos))))
(defun bit-toggle (n pos) "[eng] Toggle bit pos" (bit-xor n (bit-shl 1 pos)))
(defun rol (n shift &rest rest)
  "[eng] Rotate left within width bits (default 64)"
  (let* ((w (if (empty? rest) 64 (car rest))) (s (mod shift w)) (m (mask w)) (v (bit-and n m)))
    (bit-and (bit-or (bit-shl v s) (bit-shr v (- w s))) m)))
(defun ror (n shift &rest rest)
  "[eng] Rotate right within width bits (default 64)"
  (let* ((w (if (empty? rest) 64 (car rest))) (s (mod shift w)) (m (mask w)) (v (bit-and n m)))
    (bit-and (bit-or (bit-shr v s) (bit-shl v (- w s))) m)))
(defun twos (n &rest rest)
  "[eng] Two's complement bidirectional conversion for bit width (default 64)"
  (let* ((w (if (empty? rest) 64 (car rest))) (half (bit-shl 1 (- w 1))) (full (bit-shl 1 w)))
    (if (< n 0) (+ n full) (if (>= n half) (- n full) n))))
(defun cidr (prefix) "[eng] Total IPv4 addresses in /prefix subnet" (bit-shl 1 (- 32 prefix)))
(defun cidr-hosts (prefix) "[eng] Usable IPv4 host addresses in /prefix (RFC 3021 aware)" (cond ((= prefix 32) 1) ((= prefix 31) 2) (else (- (cidr prefix) 2))))
(defun cidr6 (prefix) "[eng] Total IPv6 addresses in /prefix subnet" (bit-shl 1 (- 128 prefix)))
(defun ipv4 (a b c d) "[eng] Pack 4 IPv4 octets into 32-bit integer" (bit-or (bit-shl a 24) (bit-shl b 16) (bit-shl c 8) d))
(defun ipv4->octets (u) "[eng] Unpack 32-bit integer into [a b c d] IPv4 octets" (vec (bit-extract u 24 8) (bit-extract u 16 8) (bit-extract u 8 8) (bit-extract u 0 8)))
(defun xfer-time (size rate) "[eng] Data transfer time size / rate" (si (/ size rate)))

;; ============================================================================
;; 11. Chemistry, Relativity, Quantum, Astrophysics & Stat-Mech ([sci])
;; ============================================================================

(defun moles (mass formula) "[sci] Moles = mass / molar-mass(formula)" (/ mass (molar-mass formula)))
(defun mass-from-moles (n formula) "[sci] Mass = n * molar-mass(formula)" (* n (molar-mass formula)))
(defun molarity (n V) "[sci] Molar concentration n / V" (/ n V))
(defun dilute (c1 v1 c2) "[sci] Final volume V2 = c1 * v1 / c2" (/ (* c1 v1) c2))
(defun ph (conc) "[sci] pH = -log10([H+])" (- (log10 conc)))
(defun poh (conc) "[sci] pOH = -log10([OH-])" (- (log10 conc)))
(defun h-conc (p) "[sci] [H+] = 10^(-pH)" (expt 10 (- p)))
(defun hh-ph (pka base acid) "[sci] Henderson-Hasselbalch pH = pKa + log10([A-]/[HA])" (+ pka (log10 (/ base acid))))
(defun nernst (e0 n Q &rest rest)
  "[sci] Nernst potential E0 - (R*T / (n*F)) * ln(Q) (default T = 298.15 K)"
  (let ((T (if (empty? rest) (u 298.15 K) (temp->K (car rest)))))
    (- e0 (* (/ (* phys:R T) (* n phys:F)) (ln Q)))))
(defun arrhenius (A Ea T) "[sci] Arrhenius rate constant A * exp(-Ea / (R*T))" (* A (exp (- (/ Ea (* phys:R (temp->K T)))))))

(defun mass-percent (formula)
  "[sci] Elemental mass percentage alist for chemical formula"
  (let ((tot (mag (molar-mass formula) g/mol)))
    (map (fn (ec)
           (let* ((sym (car ec)) (cnt (cadr ec))
                  (m (mag (cadr (assoc 'mass (element sym))) g/mol)))
             (list sym (* 100 (/ (* cnt m) tot)))))
         (formula-counts formula))))

(defun lorentz-gamma (v)
  "[sci] Special-relativistic Lorentz factor 1 / sqrt(1 - (v/c)^2) (accepts speed Quantity or beta)"
  (let ((beta (if (qty? v) (/ v phys:c) v))) (/ 1 (sqrt (- 1 (* beta beta))))))
(defun time-dilation (dt v) "[sci] Relativistic dilated time gamma(v) * dt" (* (lorentz-gamma v) dt))
(defun length-contraction (L0 v) "[sci] Relativistic contracted length L0 / gamma(v)" (/ L0 (lorentz-gamma v)))
(defun rel-add (u v) "[sci] Relativistic velocity addition (u + v) / (1 + u*v/c^2)" (/ (+ u v) (+ 1 (/ (* u v) (* phys:c phys:c)))))
(defun rel-energy (m &rest rest) "[sci] Relativistic energy gamma*m*c^2 (default v=0 -> m*c^2)" (if (empty? rest) (* m phys:c phys:c) (* (lorentz-gamma (car rest)) m phys:c phys:c)))
(defun rel-momentum (m v) "[sci] Relativistic momentum gamma(v) * m * v" (* (lorentz-gamma v) m v))
(defun doppler-rel (f0 v) "[sci] Longitudinal relativistic Doppler frequency (v > 0 approaching)" (let ((b (if (qty? v) (/ v phys:c) v))) (* f0 (sqrt (/ (+ 1 b) (- 1 b))))))
(defun schwarzschild-r (M) "[sci] Schwarzschild radius 2*G*M / c^2" (si (/ (* 2 phys:G M) (* phys:c phys:c))))

(defun photon-energy (lam) "[sci] Photon energy h*c / lambda" (si (/ (* phys:h phys:c) lam)))
(defun photon-energy-f (f) "[sci] Photon energy h * f" (si (* phys:h f)))
(defun de-broglie (p) "[sci] de Broglie wavelength h / p" (si (/ phys:h p)))
(defun compton-shift (theta) "[sci] Compton wavelength shift (h / (m_e*c)) * (1 - cos(theta))" (si (* (/ phys:h (* phys:me phys:c)) (- 1 (cos theta)))))
(defun bohr-energy (n &rest rest)
  "[sci] Hydrogenic Bohr energy level -Z^2 * Rinf * h * c / n^2"
  (let ((Z (if (empty? rest) 1 (car rest)))) (si (- (/ (* Z Z phys:Rinf phys:h phys:c) (* n n))))))
(defun wien-peak (T) "[sci] Wien displacement peak wavelength b / T" (si (/ (u 2.897771955e-3 m*K) (temp->K T))))
(defun half-life->lambda (th) "[sci] Radioactive decay constant ln(2) / t_half" (/ (ln 2) th))
(defun decay (N0 t th) "[sci] Exponential radioactive decay N0 * 2^(-t / t_half)" (* N0 (expt 2 (- (/ t th)))))
(defun mass-defect (dm) "[sci] Nuclear binding energy dm * c^2" (si (* dm phys:c phys:c)))

(defun escape-vel (M r) "[sci] Escape velocity sqrt(2*G*M / r)" (si (sqrt (/ (* 2 phys:G M) r))))
(defun orbital-vel (M r) "[sci] Circular orbital velocity sqrt(G*M / r)" (si (sqrt (/ (* phys:G M) r))))
(defun orbital-period (M a) "[sci] Kepler orbital period 2*pi*sqrt(a^3 / (G*M))" (si (* 2 pi (sqrt (/ (expt a 3) (* phys:G M))))))
(defun vis-viva (M r a) "[sci] Vis-viva orbital speed sqrt(G*M * (2/r - 1/a))" (si (sqrt (* phys:G M (- (/ 2 r) (/ 1 a))))))
(defun grav-force (m1 m2 r) "[sci] Newtonian gravitational force G*m1*m2 / r^2" (si (/ (* phys:G m1 m2) (* r r))))
(defun flux-lum (L d) "[sci] Inverse-square radiative flux L / (4*pi*d^2)" (si (/ L (* 4 pi d d))))
(defun coulomb-force (q1 q2 r) "[sci] Coulomb electrostatic force ke*q1*q2 / r^2" (si (/ (* phys:ke q1 q2) (* r r))))

(defun carnot-eff (Th Tc) "[sci] Carnot maximum thermal efficiency 1 - Tc/Th" (- 1 (/ (temp->K Tc) (temp->K Th))))
(defun boltzmann-ratio (dE T) "[sci] Boltzmann population ratio exp(-dE / (kB*T))" (exp (- (/ dE (* phys:kB (temp->K T))))))
(defun v-rms (T molar-m) "[sci] Ideal-gas RMS molecular speed sqrt(3*R*T / M)" (si (sqrt (/ (* 3 phys:R (temp->K T)) molar-m))))
(defun stefan-flux (T &rest rest) "[sci] Blackbody radiant flux eps*sigma*T^4" (* (if (empty? rest) 1 (car rest)) phys:sigma (expt (temp->K T) 4)))
"#;
