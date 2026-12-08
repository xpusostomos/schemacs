(define-library (schemacs core macroexp)
  ;; Port of the part of `lisp/emacs-lisp/macroexp.el' that other
  ;; ported code stands on: the five helpers a macro expander calls to
  ;; assemble its output (`macroexp-progn', `macroexp-unprogn',
  ;; `macroexp-let*', `macroexp-if', `macroexp-quote'), the warning
  ;; helper (`macroexp-warn-and-return'), and the poor-man's free
  ;; variable test (`macroexp--fgrep').
  ;;
  ;; The rest of macroexp.el - `macroexpand-all', the evaluator
  ;; (`macroexp-const-p', `macroexp--eval-if-compilec', ...), the
  ;; load-time machinery, `macroexp-let2' and the compiler-macro
  ;; support - is not carried. `macroexpand-all' is blocked on the same
  ;; thing `pp-macroexpand-expression' is: Guile's `macroexpand' answers
  ;; an internal expansion record, not a form (measured, see pp.scm).
  ;;
  ;; **The byte compiler is not carried either**, so
  ;; `macroexp-warn-and-return''s compiled arm - the one that wraps FORM
  ;; with a call emitted only "when compiled" - cannot exist. The
  ;; uncompiled arm is the whole function here: message the warning
  ;; (unless COMPILE-ONLY) and answer FORM. That is the behaviour every
  ;; caller of it observes in an interpreted Emacs, which is the only
  ;; Emacs this tree has.
  ;;
  ;; The functions keep their Emacs names and argument lists. They
  ;; build code as *data* in this tree - the caller (a procedural
  ;; macro, see cond-star.scm) is the one that decides lexical context
  ;; when it turns the datum into macro output.

  (import (scheme base)
          (only (guile) syntax->datum)
          (only (schemacs data) keywordp)
          (only (schemacs editfns) message))

  (export macroexp-progn
          macroexp-unprogn
          macroexp-let*
          macroexp-if
          macroexp-quote
          macroexp-warn-and-return
          macroexp--fgrep)

  (begin

    ;;----------------------------------------------------------------
    ;; `macroexp-progn' - `macroexp.el:664'
    ;;----------------------------------------------------------------

    (define (macroexp-progn exps)
      ;; "Return EXPS (a list of expressions) with `progn' prepended.
      ;; If EXPS is a list with a single expression, `progn' is not
      ;; prepended, but that expression is returned instead."
      ;; Emacs's answer for no expressions is nil (`(car nil)');
      ;; this tree's nil is #f.
      (cond ((null? exps) #f)
            ((null? (cdr exps)) (car exps))
            (else (cons 'progn exps))))

    ;;----------------------------------------------------------------
    ;; `macroexp-unprogn' - `macroexp.el:671'
    ;;----------------------------------------------------------------

    (define (macroexp-unprogn exp)
      ;; "Turn EXP into a list of expressions to execute in sequence.
      ;; Never returns an empty list."
      (if (and (pair? exp) (eq? (car exp) 'progn))
          (let ((body (cdr exp)))
            (if (null? body) (list #f) body))
          (list exp)))

    ;;----------------------------------------------------------------
    ;; `macroexp-let*' - `macroexp.el:675'
    ;;----------------------------------------------------------------

    (define (macroexp-let* bindings exp)
      ;; "Return an expression equivalent to `(let* ,BINDINGS ,EXP)'."
      ;; The binding list is this tree's: every binding is a
      ;; `(VARIABLE INIT)' pair (an Emacs bare `VARIABLE' binding is
      ;; written `(VARIABLE #f)' by the caller) - Guile's `let*' takes
      ;; no bare bindings.
      (cond ((null? bindings) exp)
            ((and (pair? exp) (eq? (car exp) 'let*))
             (cons 'let* (cons (append bindings (cadr exp)) (cddr exp))))
            (else (list 'let* bindings exp))))

    ;;----------------------------------------------------------------
    ;; `macroexp-if' - `macroexp.el:682'
    ;;----------------------------------------------------------------

    (define (%if-form test then else-forms)
      ;; Elisp's `if' with zero or more ELSE forms; Scheme's takes
      ;; one expression, and a missing else must be `#f' (not the
      ;; unspecified value).
      (list 'if test then
            (cond ((null? else-forms) #f)
                  ((null? (cdr else-forms)) (car else-forms))
                  (else (cons 'begin else-forms)))))

    (define (macroexp-if test then else-exp)
      ;; "Return an expression equivalent to `(if ,TEST ,THEN ,ELSE)'."
      (cond
       ((and (pair? else-exp) (eq? (car else-exp) 'if))
        (cond
         ((equal? then (list-ref-safe else-exp 2))
          (%if-form (list 'or test (list-ref-safe else-exp 1))
                    then (list-tail-safe else-exp 3)))
         ((equal? (macroexp-unprogn then) (list-tail-safe else-exp 3))
          (%if-form
           (list 'or test (list 'not (list-ref-safe else-exp 1)))
           then
           (macroexp-unprogn (list-ref-safe else-exp 2))))
         (else
          (let ((def (list-tail-safe else-exp 3)))
            (append
             (list 'cond
                   (cons test (macroexp-unprogn then))
                   (cons (list-ref-safe else-exp 1)
                         (macroexp-unprogn (list-ref-safe else-exp 2))))
             (if (pair? def) (list (cons #t def)) '()))))))
       ((and (pair? else-exp) (eq? (car else-exp) 'cond))
        (append (list 'cond (cons test (macroexp-unprogn then)))
                (cdr else-exp)))
       ;; Invert the test if that lets us reduce the depth of the tree.
       ((and (pair? then) (memq (car then) '(if cond)))
        (macroexp-if (list 'not test) else-exp then))
       (else
        (%if-form test then
                  (if else-exp (macroexp-unprogn else-exp) '())))))

    (define (list-ref-safe lst n)
      ;; Emacs's `(nth N LST)' - nil for any index off the end.
      (let loop ((l lst) (i n))
        (cond ((< i 0) #f)
              ((= i 0) (if (pair? l) (car l) #f))
              ((pair? l) (loop (cdr l) (- i 1)))
              (else #f))))

    (define (list-tail-safe lst n)
      (let loop ((l lst) (i n))
        (if (<= i 0)
            l
            (if (pair? l) (loop (cdr l) (- i 1)) '()))))

    ;;----------------------------------------------------------------
    ;; `macroexp-quote' - `macroexp.el:822'
    ;;----------------------------------------------------------------

    (define (macroexp-quote v)
      ;; "Return an expression E such that `(eval E)' is V.
      ;; E is either V or (quote V) depending on whether V evaluates to
      ;; itself or not."
      ;; The `(memq v '(nil t))' arm is Emacs's; here the symbols `nil'
      ;; and `t' are only data, and #f/#t self-evaluate already. An
      ;; *empty list* is not a self-evaluating expression in Scheme,
      ;; so it is quoted; `quote' around nil is what Emacs emits too
      ;; (its `(car nil)' case is dead because nil is not a symbol).
      (if (and (not (pair? v))
               (or (keywordp v)
                   (not (symbol? v))
                   (memq v '(nil t))
                   (null? v)))
          (if (null? v) (list 'quote v) v)
          (list 'quote v)))

    ;;----------------------------------------------------------------
    ;; `macroexp-warn-and-return' - `macroexp.el:186'
    ;;----------------------------------------------------------------

    (define (macroexp-warn-and-return msg form . rest)
      ;; "Return code equivalent to FORM labeled with warning MSG."
      ;; REST is (CATEGORY COMPILE-ONLY ARG), as Emacs's optional
      ;; arguments. There is no byte compiler to enable a category in,
      ;; so the only observable part is the uncompiled arm: message
      ;; unless COMPILE-ONLY, then answer FORM unchanged.
      (if (or (not msg) (null? msg))
          form
          (let ((compile-only (if (and (pair? rest) (pair? (cdr rest)))
                                  (cadr rest)
                                  #f)))
            (unless compile-only
              (message "%sWarning: %s" "" msg))
            form)))

    ;;----------------------------------------------------------------
    ;; `macroexp--fgrep' - `macroexp.el:834'
    ;;----------------------------------------------------------------

    (define (macroexp--fgrep bindings sexp)
      ;; "Return those of the BINDINGS which might be used in SEXP."
      ;; The cycle check is Emacs's tortoise/hare walk; it matters
      ;; because code can contain cyclic data. `scan' is the body of
      ;; the C's inner `while' loop, answering the loop's three mutable
      ;; variables; `outer' is the outer `while'.
      (let ((seen '())
            (sexpss (list (list sexp))))
        (define (scan sexps sexpss bindings res)
          (let loop ((sexps sexps) (tortoise sexps) (skip #t)
                     (sexpss sexpss) (bindings bindings) (res res))
            (if (null? sexps)
                (values sexpss bindings res)
                (let* ((sexp (if (pair? sexps) (car sexps) sexps))
                       (sexps* (if (pair? sexps) (cdr sexps) '()))
                       (skip* (if skip
                                  #f
                                  (begin
                                    (set! tortoise (cdr tortoise))
                                    (if (eq? tortoise sexps*)
                                        (begin (set! sexps* '()) #f)
                                        #t)))))
                  (if (or (pair? sexp) (vector? sexp))
                      (loop sexps* tortoise skip*
                            (cons sexp sexpss) bindings res)
                      (let ((tmp (assq sexp bindings)))
                        (if tmp
                            (loop sexps* tortoise skip* sexpss
                                  (let del ((bs bindings))
                                    (cond ((null? bs) '())
                                          ((eq? (car bs) tmp) (cdr bs))
                                          (else (cons (car bs)
                                                      (del (cdr bs))))))
                                  (cons tmp res))
                            (loop sexps* tortoise skip*
                                  sexpss bindings res))))))))
        (let outer ((bindings bindings) (res '()))
          (if (or (null? sexpss) (null? bindings))
              res
              (let ((sexps (car sexpss)))
                (set! sexpss (cdr sexpss))
                (if (memq sexps seen)
                    (outer bindings res)
                    (begin
                      (set! seen (cons sexps seen))
                      (let-values
                          (((sexpss* bindings* res*)
                            (scan (if (vector? sexps)
                                      (vector->list sexps)
                                      sexps)
                                  sexpss bindings res)))
                        (set! sexpss sexpss*)
                        (outer bindings* res*))))))))))

)
