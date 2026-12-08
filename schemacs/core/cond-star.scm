(define-library (schemacs core cond-star)
  ;; Port of `lisp/emacs-lisp/cond-star.el' (Package-Version 1.0,
  ;; Emacs 31): the `cond*' macro and the `match*' pattern engine it
  ;; uses. It is a prerequisite of `transient.el', which writes its
  ;; selector chains as `cond*' clauses with `bind*' and `bind-and*'.
  ;;
  ;; **The conversion functions build code as data**, exactly as the
  ;; Elisp functions do, and the `cond*' macro is a procedural
  ;; transformer that turns the datum into macro output. Two lexical
  ;; contexts are involved, and which one a symbol gets is decided by
  ;; `%emit': code the user wrote is wrapped with `%user' as it is
  ;; copied into the output and is emitted with the call site's
  ;; context; everything the expander synthesizes is emitted with this
  ;; library's context, where `let*', `setq', `string-match' and the
  ;; private helpers are bound. That is how Scheme spells what Elisp
  ;; gets for free from its one obarray. The mechanism is
  ;; `cond-let.scm''s, which faced the same problem.
  ;;
  ;; **Departures, all forced by the host language:**
  ;;
  ;; - `macrop'/`macroexpand' are not carried: Guile's `macroexpand'
  ;;   answers an internal expansion record, not a form (measured; see
  ;;   `pp.scm'). A pattern whose head names a macro is therefore
  ;;   treated as a constrained-variable pattern (a predicate call) and
  ;;   fails at run time instead of being expanded first.
  ;; - `functionp' has no function obarray to ask, so *any symbol* that
  ;;   is not one of the structural pattern words is taken to name a
  ;;   function. Emacs would `macroexpand' it or warn; a malformed
  ;;   pattern therefore calls an undefined function at run time here.
  ;; - `byte-compile-warn-x' is a `message' (there is no byte
  ;;   compiler); `macroexp-warn-and-return' is that too.
  ;; - A quoted empty list pattern (`(quote nil)') matches Emacs's nil
  ;;   through `%nil?' rather than `eq'.
  ;; - Elisp's `if' takes any number of ELSE forms and answers nil for
  ;;   a missing else; every emitted `if' here has an explicit else
  ;;   (`#f' where Emacs has nil), and a multi-form else is a `begin'.
  ;;   The C's `when' in value position is likewise an `if' with `#f'.
  ;; - Each `setq' the engine emits is the tree's `setq' macro, which,
  ;;   like Elisp's, answers the value it set.
  ;;
  ;; The conversion helpers keep their Emacs names and argument lists.
  ;; `cond*-subpat' and its subroutines are the same algorithm clause
  ;; for clause.

  (import (except (scheme base) length)
          (only (guile) datum->syntax gensym syntax syntax->datum)
          (only (schemacs core macroexp)
                macroexp-let* macroexp-if macroexp-quote
                macroexp-warn-and-return macroexp--fgrep)
          (only (schemacs core syntax-macros) setq prog1)
          (only (schemacs core pcase) pcase pcase-let)
          (only (schemacs core rx) rx-to-string)
          (only (schemacs data) keywordp)
          (rename (only (schemacs fns) nth nthcdr %length)
                  (%length length))
          (only (schemacs symbol-props) get)
          (only (schemacs search) string-match match-string)
          (only (schemacs editfns) message format))

  (export cond* match* bind* bind-and* pcase*
          cond*-non-exit-clause-p
          cond*-non-exit-clause-substance
          cond*-convert
          cond*-convert-clause
          cond*-convert-condition
          cond*-match
          cond*-bind-pattern-syms
          cond*-subpat
          cond*-bind-around
          cond*-and
          cond*-un-backquote-list*)

  (begin

    ;;----------------------------------------------------------------
    ;; User forms and generated names - `cond-let.scm''s mechanism
    ;;----------------------------------------------------------------

    (define %user-tag (list 'cond-star-user))

    (define (%user datum)
      ;; Mark DATUM as a piece of the caller's code.
      (cons %user-tag datum))

    (define (%user? form)
      (and (pair? form) (eq? (car form) %user-tag)))

    (define (%user-datum form)
      (cdr form))

    (define (%user-list forms)
      (map %user forms))

    (define (%begin forms)
      ;; Emacs's `progn' answer for no forms is nil, and for one form
      ;; that form - so this is not a bare `(begin)' (which is the
      ;; unspecified value here).
      (cond ((null? forms) #f)
            ((null? (cdr forms)) (car forms))
            (else (cons 'begin forms))))

    (define (%user-bindings bindings)
      ;; A user `let*' binding list: a bare symbol binds to nil, and an
      ;; Elisp `(VAR VALUE)' binding's pieces are both user code.
      (map (lambda (b)
             (cond ((symbol? b) (list (%user b) #f))
                   ((pair? b)
                    (list (%user (%car-safe b))
                          (if (%non-nil? (%cdr-safe b))
                              (%user (%car-safe (%cdr-safe b)))
                              #f)))
                   (else (%user b))))
           bindings))

    (define (%emit ctx-user ctx-lib form)
      ;; Turn the datum built below into macro output: marked pieces get
      ;; the call site's context, every other symbol resolves here.
      ;; (The result must not be wrapped in a single `datum->syntax';
      ;; psyntax then hides the caller's lexical bindings. Measured -
      ;; see cond-let.scm.)
      (cond ((%user? form)
             (datum->syntax ctx-user (%user-datum form)))
            ((symbol? form)
             (datum->syntax ctx-lib form))
            ((pair? form)
             (cons (%emit ctx-user ctx-lib (car form))
                   (%emit ctx-user ctx-lib (cdr form))))
            ((vector? form)
             (list->vector
              (map (lambda (elt) (%emit ctx-user ctx-lib elt))
                   (vector->list form))))
            (else form)))

    ;;----------------------------------------------------------------
    ;; Small helpers
    ;;----------------------------------------------------------------

    (define (%nil? x)
      ;; Emacs's `null': #f and '() are both Elisp nil.
      (or (not x) (null? x)))

    (define (%non-nil? x)
      ;; Emacs's `!NILP': both Scheme #f and '() are Elisp nil.
      (not (or (not x) (null? x))))

    (define (%car-safe x) (and (pair? x) (car x)))
    (define (%cdr-safe x) (and (pair? x) (cdr x)))

    (define (%last-pair lst)
      ;; `(last LST)' - the last cons cell.
      (if (pair? lst)
          (let loop ((l lst))
            (if (pair? (cdr l)) (loop (cdr l)) l))
          #f))

    (define (%last-car lst)
      (let ((lp (%last-pair lst)))
        (and lp (car lp))))

    (define (%butlast lst)
      ;; `(butlast LST)' - every element but the last.
      (let loop ((l lst))
        (cond ((not (pair? l)) '())
              ((pair? (cdr l)) (cons (car l) (loop (cdr l))))
              (else '()))))

    (define (%nil-pattern? x)
      (or (not x) (null? x) (eq? x 'nil)))

    (define (%warn form text)
      ;; `byte-compile-warn-x' has no byte compiler to belong to; the
      ;; warning is a message, and the answer is nil (as that
      ;; function's is), so a malformed arm's value is nil.
      (message "%s" (format "cond*: %s in %S" text form))
      #f)

    ;;----------------------------------------------------------------
    ;; `cond*-non-exit-clause-p' - `cond-star.el:197'
    ;;----------------------------------------------------------------

    (define (cond*-non-exit-clause-p clause)
      ;; "If CLAUSE, a cond* clause, is a non-exit clause, return t."
      (let ((head (%car-safe clause)))
        (or
         ;; Starts with t.
         (and (%non-nil? (%cdr-safe clause)) (eq? head #t))
         ;; Starts with a `bind*' pseudo-form.
         (and (pair? head) (eq? (%car-safe head) 'bind*))
         ;; Has one element that's a `match*' or `pcase*' pseudo-form.
         (and (null? (%cdr-safe clause))
              (pair? head)
              (memq (%car-safe head) '(match* pcase*)))
         ;; Ends with keyword.
         (eq? (%last-car clause) ':non-exit))))

    ;;----------------------------------------------------------------
    ;; `cond*-non-exit-clause-substance' - `cond-star.el:213'
    ;;----------------------------------------------------------------

    (define (cond*-non-exit-clause-substance clause)
      ;; "For a non-exit cond* clause CLAUSE, return its substance."
      (cond ((or
              ;; Starts with `bind*' pseudo-form.
              (and (pair? (%car-safe clause))
                   (eq? (%car-safe (%car-safe clause)) 'bind*))
              ;; Or has one element that's a `match*'/`pcase*' pseudo-form.
              (and (null? (%cdr-safe clause))
                   (pair? (%car-safe clause))
                   (memq (%car-safe (%car-safe clause)) '(match* pcase*))))
             clause)
            ;; Starts with t or a keyword.
            ((and (%non-nil? (%cdr-safe clause))
                  (or (eq? (%car-safe clause) #t)
                      (keywordp (%car-safe clause))))
             (cons #t (%cdr-safe clause)))
            ;; Ends with keyword.
            ((eq? (%last-car clause) ':non-exit)
             (%butlast clause))
            (else #f)))

    ;;----------------------------------------------------------------
    ;; `cond*-convert' - `cond-star.el:239'
    ;;----------------------------------------------------------------

    (define (cond*-convert clauses)
      ;; "Process a list of cond* clauses, CLAUSES.
      ;; Returns the equivalent Lisp expression."
      (if (pair? clauses)
          (cond*-convert-clause (car clauses) (cdr clauses))
          #f))

    ;;----------------------------------------------------------------
    ;; `cond*-convert-clause' - `cond-star.el:245'
    ;;----------------------------------------------------------------

    (define (cond*-convert-clause clause rest)
      ;; "Process one `cond*' clause, CLAUSE."
      (if (cond*-non-exit-clause-p clause)
          ;; Handle a non-exit clause. Make its bindings active around
          ;; the whole rest of this cond*, treating it as a condition
          ;; whose value is always t.
          (let ((substance (cond*-non-exit-clause-substance clause)))
            (cond*-convert-condition
             (car substance)
             (cdr substance)
             rest
             #f #f))
          ;; Handle a normal (conditional exit) clause.
          (cond*-convert-condition (%car-safe clause) (%cdr-safe clause)
                                   #f rest (cond*-convert rest))))

    ;;----------------------------------------------------------------
    ;; `cond*-convert-condition' - `cond-star.el:269'
    ;;----------------------------------------------------------------

    (define (cond*-convert-condition condition true-exps uncondit-clauses
                                     rest iffalse)
      ;; "Process the condition part of one cond* clause."
      (when (and (%non-nil? uncondit-clauses) (%non-nil? rest))
        (error "Clause is both exiting and non-exit"))
      (let ((pat-type (%car-safe condition)))
        (cond
         ((eq? pat-type 'bind*)
          (let* ((bindings (%cdr-safe condition))
                 (first-binding (%car-safe bindings))
                 (first-variable (if (symbol? first-binding)
                                     first-binding
                                     (%car-safe first-binding)))
                 (first-value (if (symbol? first-binding)
                                  #f
                                  (%car-safe (%cdr-safe first-binding))))
                 (init-gensym (gensym "init"))
                 ;; BINDINGS with the initial value of the first
                 ;; binding replaced by INIT-GENSYM.
                 (mod-bindings
                  (cons (list (%user first-variable) init-gensym)
                        (%user-bindings (%cdr-safe bindings)))))
            (cond
             ((%non-nil? rest)
              ;; bind* starts an exiting clause which is not final.
              ;; Therefore, must run IFFALSE.
              `(let ((,init-gensym ,(%user first-value)))
                 (if ,init-gensym
                     (let* ,mod-bindings ,@(%user-list true-exps))
                   ;; Always calculate all bindings' initial values, but
                   ;; the bindings must not cover IFFALSE.
                   (begin (let* ,mod-bindings #f) ,iffalse))))
             ((%non-nil? uncondit-clauses)
              ;; bind* starts a non-exit clause which is not final.
              (if (pair? true-exps)
                  `(let ((,init-gensym ,(%user first-value)))
                     (let* ,mod-bindings
                       (if ,init-gensym
                           ,(%begin (%user-list true-exps))
                         #f)
                       ,(cond*-convert uncondit-clauses)))
                  `(let* ,(%user-bindings bindings)
                     ,(cond*-convert uncondit-clauses))))
             (else
              ;; bind* starts a final clause.  If there are TRUE-EXPS,
              ;; run them if condition succeeded.  Always make the
              ;; bindings, in case the initial values have side effects.
              `(let ((,init-gensym ,(%user first-value)))
                 (let* ,mod-bindings
                   (if ,init-gensym
                       ,(%begin (%user-list true-exps))
                     #f)))))))
         ((eq? pat-type 'bind-and*)
          (let ((checks '()) (rebinds '()) (last #t))
            (for-each
             (lambda (bind)
               (let ((temp (gensym "s")))
                 (set! checks
                       (cons (list temp
                                   (list 'and last
                                         ;; **The later bindings' values see
                                         ;; the earlier ones**: Emacs wraps
                                         ;; each value with
                                         ;; `cond*-bind-around rebinds'
                                         ;; (`cond-star.el:407'), which is
                                         ;; what makes `(bind-and* (a 5)
                                         ;; (b (+ a 1)))' work. Without it
                                         ;; `a' is unbound in `b's value -
                                         ;; transient's `transient-get-
                                         ;; summary' is the caller that
                                         ;; found this.
                                         (cond*-bind-around
                                          rebinds
                                          (%user (if (symbol? bind)
                                                     bind
                                                     (%car-safe
                                                      (%cdr-safe bind)))))))
                             checks))
                 ;; No need to rebind a `_'.
                 (when (and (pair? bind) (not (eq? (%car-safe bind) '_)))
                   (set! rebinds (cons (list (%car-safe bind) temp) rebinds)))
                 (set! last temp)))
             (%cdr-safe condition))
            (macroexp-let*
             (reverse checks)
             (let ((body
                    (macroexp-if
                     last
                     (cond*-bind-around
                      rebinds
                      (if (pair? true-exps)
                          (%begin (%user-list true-exps))
                          (macroexp-warn-and-return
                           "`bind-and*' clause with empty body"
                           #f '(empty-body cond*))))
                     iffalse)))
               (if (pair? uncondit-clauses)
                   `(begin ,body ,(cond*-convert uncondit-clauses))
                   body)))))
         ((eq? pat-type 'pcase*)
          (if (pair? true-exps)
              (begin
                (when (pair? uncondit-clauses)
                  ;; FIXME: This happens in cases like
                  ;;     (cond* ((match* `(,x . ,y) EXP) THEN :non-exit)
                  ;;            (t ELSE))
                  ;; where ELSE is supposed to run after THEN also
                  ;; (and with access to `x' and `y').
                  (error ":non-exit not supported with `pcase*'"))
                (unless (or (not iffalse) (%non-nil? rest))
                  (error "Assertion failed: (or (null iffalse) rest)"))
                `(pcase ,(%user (%car-safe (%cdr-safe (%cdr-safe condition))))
                   (,(%user (%car-safe (%cdr-safe condition)))
                    ,@(%user-list true-exps))
                   (_ ,iffalse)))
              (begin
                (unless (and (not iffalse) (not (%non-nil? rest)))
                  (error "Assertion failed: (and (null iffalse) (null rest))"))
                `(pcase-let ((,(%user (%car-safe (%cdr-safe condition)))
                              ,(%user (%car-safe
                                       (%cdr-safe (%cdr-safe condition))))))
                   ,(%user (cons 'cond* uncondit-clauses))))))
         ((eq? pat-type 'match*)
          (cond*-match condition true-exps uncondit-clauses iffalse))
         (else
          ;; Ordinary Lisp expression is the condition.
          (if (pair? rest)
              ;; A nonfinal exiting clause.
              (if (pair? true-exps)
                  `(if ,(%user condition)
                       ,(%begin (%user-list true-exps))
                     ,iffalse)
                  `(or ,(%user condition) ,iffalse))
              (if (pair? uncondit-clauses)
                  ;; A non-exit clause.
                  `(begin (if ,(%user condition)
                              ,(if (pair? true-exps)
                                   `,(%begin (%user-list true-exps))
                                   #f)
                            #f)
                          ,(cond*-convert uncondit-clauses))
                  ;; An exiting clause which is also final.
                  (if (pair? true-exps)
                      `(if ,(%user condition)
                           ,(%begin (%user-list true-exps))
                         #f)
                      ;; Run and return CONDITION.
                      (%user condition))))))))

    ;;----------------------------------------------------------------
    ;; `cond*-match' - `cond-star.el:411'
    ;;----------------------------------------------------------------

    (define (cond*-match matchexp true-exps uncondit-clauses iffalse)
      ;; "Generate code to match a match* pattern PATTERN."
      (when (or (null? matchexp) (null? (%cdr-safe matchexp))
                (null? (%cdr-safe (%cdr-safe matchexp)))
                (%cdr-safe (%cdr-safe (%cdr-safe matchexp))))
        (%warn matchexp "Malformed (match* ...) expression"))
      (let* ((pattern (%car-safe (%cdr-safe matchexp)))
             (data (%car-safe (%cdr-safe (%cdr-safe matchexp))))
             ;; Add backtrack aliases for or-subpatterns to cdr of this.
             (backtrack-aliases (list #f))
             (run-true-exps #f)
             (store-value-swap-outs '())
             (retrieve-value-swap-outs '())
             ;; For now, always bind a gensym to the data to be matched.
             (gensym (gensym "d")))
        ;; Process the whole pattern as a subpattern.
        (let* ((raw-result (cond*-subpat pattern #f '() #f backtrack-aliases
                                         gensym))
               (bindings (car raw-result))
               (expression (cdr raw-result)))
          ;; If there are conditional expressions and some unconditional
          ;; clauses to follow, and the pattern bound some variables,
          ;; copy their values into special aliases to be copied back at
          ;; the start of the unconditional clauses.
          (when (and (%non-nil? uncondit-clauses) (%non-nil? true-exps)
                     (pair? (car raw-result)))
            (for-each
             (lambda (bound-var)
               (set! store-value-swap-outs
                     (cons (list 'setq (gensym "ua") (%user (car bound-var)))
                           store-value-swap-outs))
               (set! retrieve-value-swap-outs
                     (cons (list (car bound-var) (gensym "ua"))
                           retrieve-value-swap-outs)))
             (car raw-result)))
          ;; Make an expression to run the TRUE-EXPS inside our bindings.
          (if (pair? store-value-swap-outs)
              ;; If we have to store those bindings' values in aliases
              ;; for the UNCONDIT-CLAUSES, do so inside these bindings.
              (set! run-true-exps
                    (cond*-bind-pattern-syms
                     (car raw-result)
                     (cons 'prog1
                           (cons (%begin (%user-list true-exps))
                                 store-value-swap-outs))))
              (set! run-true-exps
                    (cond*-bind-pattern-syms
                     (car raw-result)
                     (%begin (%user-list true-exps)))))
          ;; Run TRUE-EXPS if match succeeded.  Bind our bindings around it.
          (set! expression
                (if (and (not (%non-nil? run-true-exps))
                         (not (%non-nil? iffalse)))
                    ;; We MUST compute the expression, even when no
                    ;; decision depends on its value, because it may
                    ;; call functions with side effects.
                    expression
                    `(if ,expression
                         ,(if (%non-nil? run-true-exps) run-true-exps #f)
                       ,(if (%non-nil? iffalse) iffalse #f))))
          ;; For a non-final non-exiting clause, always run the
          ;; UNCONDIT-CLAUSES.
          (when (pair? uncondit-clauses)
            (set! expression
                  `(begin ,expression
                          ,(cond*-bind-pattern-syms
                            (if (pair? retrieve-value-swap-outs)
                                retrieve-value-swap-outs
                                (car raw-result))
                            (cond*-convert uncondit-clauses)))))
          ;; Bind the backtrack-aliases if any.  We need them bound for
          ;; the TRUE-EXPS.  It is harmless to bind them around IFFALSE
          ;; because they are all gensyms anyway.
          (when (pair? (cdr backtrack-aliases))
            (set! expression
                  `(let ,(map (lambda (a) (list (cdr a) #f))
                              (cdr backtrack-aliases))
                     ,expression)))
          ;; Make a binding for each variable from its alias gensym.
          (when (pair? retrieve-value-swap-outs)
            (set! expression
                  `(let ,(map (lambda (a) (list (cadr a) #f))
                              retrieve-value-swap-outs)
                     ,expression)))
          ;; If we used a gensym, wrap on code to bind it.
          (if gensym
              (if (and (pair? expression) (eq? (car expression) 'begin))
                  (cons 'let
                        (cons (list (list gensym (%user data)))
                              (cdr expression)))
                  `(let ((,gensym ,(%user data))) ,expression))
              expression))))

    ;;----------------------------------------------------------------
    ;; `cond*-bind-pattern-syms' - `cond-star.el:505'
    ;;----------------------------------------------------------------

    (define (cond*-bind-pattern-syms bindings expr)
      ;; "Wrap EXPR in code to bind the BINDINGS."
      (cond ((equal? expr '(begin)) #f)
            ((pair? bindings)
             (if (eq? (%car-safe expr) 'begin)
                 (cons 'let*
                       (cons (%let-bindings bindings) (cdr expr)))
                 (list 'let* (%let-bindings bindings) expr)))
            (else expr)))

    (define (%let-bindings bindings)
      ;; A pattern-engine binding is `(VARIABLE VALUE)'; VARIABLE is the
      ;; caller's symbol, VALUE a generated expression (a gensym, a data
      ;; access, or nil).
      (map (lambda (b)
             (list (%user (%car-safe b)) (%car-safe (%cdr-safe b))))
           bindings))

    ;;----------------------------------------------------------------
    ;; `cond*-subpat' - `cond-star.el:523'
    ;;----------------------------------------------------------------

    (define (cond*-subpat subpat cdr-ignore bindings inside-or
                          backtrack-aliases data)
      ;; "Generate code to match the subpattern within `match*'."
      (cond ((eq? subpat '_)
             ;; _ as pattern makes no bindings and matches any data.
             (cons bindings #t))
            ((or (%nil-pattern? subpat)
                 (eq? subpat #t) (eq? subpat 't))
             ;; The C's `(memq subpat '(nil t))' arm.  Emacs's nil is
             ;; #f or '() here; `t' is #t.
             (cons bindings
                   (if (or (eq? subpat #t) (eq? subpat 't))
                       (list 'eq? data #t)
                       (list '%nil? data))))
            ((keywordp subpat)
             (cons bindings `(eq? (quote ,subpat) ,data)))
            ((symbol? subpat)
             (let ((this-binding (assq subpat bindings))
                   (this-alias (assq subpat (cdr backtrack-aliases))))
               (if this-binding
                   ;; Variable already bound.  Compare what this
                   ;; variable should be bound to to the data it is
                   ;; supposed to match.
                   (cons bindings
                         (list 'equal? (%car-safe (%cdr-safe this-binding)) data))
                   (if inside-or
                       (let ((alias-gensym
                              (if this-alias
                                  (cdr this-alias)
                                  (gensym "ba"))))
                         (unless this-alias
                           ;; Inside `or' subpattern, but this symbol has
                           ;; no alias, make an alias for it.
                           (set-cdr! backtrack-aliases
                                     (cons (cons subpat alias-gensym)
                                           (cdr backtrack-aliases))))
                         ;; Make a binding for the symbol, to its
                         ;; backtrack-alias, and set the alias (a
                         ;; gensym) to nil.
                         (cons (cons (list subpat alias-gensym) bindings)
                               (list 'setq alias-gensym data)))
                       ;; Not inside `or' subpattern: ask for a binding
                       ;; for this symbol and say it does match whatever
                       ;; datum.
                       (cons (cons (list subpat data) bindings) #t)))))
            ;; Various constants.
            ((number? subpat)
             (cons bindings `(eqv? ,subpat ,data)))
            ;; Regular expressions as strings.
            ((string? subpat)
             (cons bindings `(string-match ,(string-append subpat "\\'")
                                           ,data)))
            ;; All other atoms match with `equal'.
            ((not (pair? subpat))
             (cons bindings `(equal? ,subpat ,data)))
            ((not (pair? (%cdr-safe subpat)))
             (%warn subpat "subpattern with malformed or missing arguments"))
            ;; Regular expressions specified as list structure.
            ;; (rx REGEXP VARS...)
            ((eq? (%car-safe subpat) 'rx)
             (let* ((rxpat (string-append
                            (rx-to-string (%car-safe (%cdr-safe subpat)) #t)
                            "\\'"))
                    (vars (%cdr-safe (%cdr-safe subpat)))
                    (setqs '())
                    (varnum 0)
                    (match-exp (list 'string-match rxpat data)))
               (if (null? vars)
                   (cons bindings match-exp)
                   ;; There are variables to bind to the matched
                   ;; substrings.
                   (begin
                     (when (> (length vars) 10)
                       (%warn vars "Too many variables specified for matched substrings"))
                     (for-each
                      (lambda (elt)
                        (unless (symbol? elt)
                          (%warn vars "Non-symbol given as name for matched substring")))
                      vars)
                     ;; Bind these variables to nil, before the pattern.
                     (set! bindings
                           (append (map (lambda (v) (list v #f)) vars)
                                   bindings))
                     ;; Make the expressions to set the variables.
                     (for-each
                      (lambda (var)
                        (set! setqs
                              (cons (list 'setq (%user var)
                                          (list 'match-string varnum data))
                                    setqs))
                        (set! varnum (+ varnum 1)))
                      vars)
                     (cons bindings
                           `(if ,match-exp
                                (begin ,@(reverse setqs) #t)
                              #f))))))
            ;; Quoted object as constant to match with `eq' or `equal'.
            ((eq? (%car-safe subpat) 'quote)
             (let ((obj (%car-safe (%cdr-safe subpat))))
               (if (or (symbol? obj) (%nil-pattern? obj))
                   (cons bindings
                         (if (%nil-pattern? obj)
                             (list '%nil? data)
                             (list 'eq? (list 'quote obj) data)))
                   (cons bindings
                         (list 'equal? (list 'quote obj) data)))))
            ;; Match a call to `cons' by destructuring.
            ((eq? (%car-safe subpat) 'cons)
             (let* ((car-result
                     (cond*-subpat (%car-safe (%cdr-safe subpat)) cdr-ignore
                                   bindings inside-or backtrack-aliases
                                   (list 'car data)))
                    (bindings* (car car-result))
                    (car-exp (cdr car-result))
                    (cdr-result
                     (cond*-subpat (%car-safe (%cdr-safe (%cdr-safe subpat)))
                                   cdr-ignore bindings* inside-or
                                   backtrack-aliases (list 'cdr data)))
                    (bindings** (car cdr-result))
                    (cdr-exp (cdr cdr-result)))
               (cons bindings**
                     (cond*-and (list (list 'pair? data)
                                      car-exp
                                      cdr-exp)))))
            ;; Match a call to `list' by destructuring.
            ((eq? (%car-safe subpat) 'list)
             (let ((i 0) (expressions '()))
               (for-each
                (lambda (this-elt)
                  (let ((result
                         (cond*-subpat this-elt cdr-ignore bindings
                                       inside-or backtrack-aliases
                                       (list 'nth i data))))
                    (set! bindings (car result))
                    (set! expressions
                          (cons (list 'pair?
                                      (if (= i 0)
                                          data
                                          (list 'nthcdr i data)))
                                expressions))
                    (set! i (+ i 1))
                    (set! expressions (cons (cdr result) expressions))))
                (%cdr-safe subpat))
               ;; Verify that list ends here, if we are supposed to
               ;; check that.
               (unless cdr-ignore
                 (set! expressions
                       (cons (list '%nil? (list 'nthcdr i data))
                             expressions)))
               (cons bindings (cond*-and (reverse expressions)))))
            ;; Match (apply 'vector (backquote-list* LIST...)),
            ;; destructuring.
            ((eq? (%car-safe subpat) 'apply)
             ;; We only try to handle the case generated by backquote.
             ;; Convert it to a call to `vector' and handle that.
             (let ((cleaned-up
                    (cons 'vector
                          (cond*-un-backquote-list*
                           (%cdr-safe
                            (%car-safe (%cdr-safe (%cdr-safe subpat))))))))
               (cond*-subpat cleaned-up cdr-ignore bindings inside-or
                             backtrack-aliases data)))
            ;; Match a call to `vector' by destructuring.
            ((eq? (%car-safe subpat) 'vector)
             (let ((elts (%cdr-safe subpat))
                   (i 0)
                   (expressions '()))
               (for-each
                (lambda (elt)
                  (let ((result
                         (cond*-subpat elt cdr-ignore bindings inside-or
                                       backtrack-aliases
                                       (list 'vector-ref data i))))
                    (set! i (+ i 1))
                    (set! bindings (car result))
                    (set! expressions (cons (cdr result) expressions))))
                elts)
               (cons bindings
                     (cond*-and
                      (append (list (list 'vector? data)
                                    (list '= (list 'length data)
                                          (length elts)))
                              (reverse expressions))))))
            ;; Subpattern to set the cdr-ignore flag.
            ((eq? (%car-safe subpat) 'cdr-ignore)
             (cond*-subpat (%car-safe (%cdr-safe subpat)) #t bindings
                           inside-or backtrack-aliases data))
            ;; Subpattern to clear the cdr-ignore flag.
            ((eq? (%car-safe subpat) 'cdr)
             (cond*-subpat (%car-safe (%cdr-safe subpat)) #f bindings
                           inside-or backtrack-aliases data))
            ;; Handle conjunction subpatterns.
            ((eq? (%car-safe subpat) 'and)
             (let ((expressions '()))
               (for-each
                (lambda (this-elt)
                  (let ((result
                         (cond*-subpat this-elt cdr-ignore bindings
                                       inside-or backtrack-aliases data)))
                    (set! bindings (car result))
                    (set! expressions (cons (cdr result) expressions))))
                (%cdr-safe subpat))
               (cons bindings (cond*-and (reverse expressions)))))
            ;; Handle disjunction subpatterns.
            ((eq? (%car-safe subpat) 'or)
             ;; The main complexity is unsetting the pattern variables
             ;; that tentatively match in an or-branch that later failed.
             (let ((expressions '())
                   (bindings-before-or bindings)
                   (aliases-before-or (cdr backtrack-aliases)))
               (for-each
                (lambda (this-elt)
                  (let* ((bindings bindings-before-or)
                         (bindings-to-clear #f)
                         (expression #f)
                         (result
                          (cond*-subpat this-elt cdr-ignore bindings #t
                                        backtrack-aliases data)))
                    (set! bindings (car result))
                    (set! expression (cdr result))
                    ;; Were any bindings made by this arm?
                    (unless (eq? bindings bindings-before-or)
                      ;; Arrange to clear their backtrack aliases if
                      ;; this arm does not match.
                      (set! bindings-to-clear bindings)
                      (let ((clearing '()))
                        ;; For each of those bindings, make an
                        ;; expression to set it to nil, in CLEARING.
                        (let loop ()
                          (unless (eq? bindings-to-clear bindings-before-or)
                            (let* ((this-variable
                                    (car (car bindings-to-clear)))
                                   (this-backtrack
                                    (assq this-variable
                                          (cdr backtrack-aliases))))
                              (set! clearing
                                    (cons (list 'setq (cdr this-backtrack) #f)
                                          clearing)))
                            (set! bindings-to-clear
                                  (cdr bindings-to-clear))
                            (loop)))
                        ;; Wrap EXPRESSION to clear those backtrack
                        ;; aliases if EXPRESSION is false.
                        (set! expression
                              (if (null? clearing)
                                  expression
                                  (if (null? (cdr clearing))
                                      (list 'or expression (car clearing))
                                      (list 'or expression
                                            (cons 'begin clearing)))))))
                    (set! expressions (cons expression expressions))))
                (%cdr-safe subpat))
               ;; At end of (or...), EACH variable bound by any arm has
               ;; a backtrack alias gensym.  Now make a binding for each
               ;; variable from its alias gensym.
               (let ((aliases (cdr backtrack-aliases)))
                 (let loop ()
                   (unless (eq? aliases aliases-before-or)
                     (set! bindings
                           (cons (list (car (car aliases))
                                       (cdr (car aliases)))
                                 bindings))
                     (set! aliases (cdr aliases))
                     (loop))))
               (cons bindings (cons 'or (reverse expressions)))))
            ;; Expand cond*-macro call, treat result as a subpattern.
            ((and (symbol? (%car-safe subpat))
                  (get (%car-safe subpat) 'cond*-expander))
             (cond*-subpat ((get (%car-safe subpat) 'cond*-expander) subpat)
                           cdr-ignore bindings inside-or backtrack-aliases
                           data))
            ;; Generalized constrained variable: (constrain VAR EXP)
            ;; (Emacs tests `functionp' before this arm; with no
            ;; function obarray that test would accept `constrain'
            ;; itself, so the structural word is handled first.)
            ((eq? (%car-safe subpat) 'constrain)
             ;; Without this, nested constrained variables just work.
             (unless (symbol? (%car-safe (%cdr-safe subpat)))
               (%warn subpat "Complex pattern nested in constrained variable pattern"))
             ;; Process VAR to get a binding for it.
             (let ((result
                    (cond*-subpat (%car-safe (%cdr-safe subpat)) cdr-ignore
                                  bindings inside-or backtrack-aliases data)))
               (cons (car result)
                     ;; This is the test condition.
                     (cond*-bind-around
                      (car result)
                      (%user (%car-safe (%cdr-safe (%cdr-safe subpat))))))))
            ;; Simple constrained variable, as in (symbolp x).
            ((or (procedure? (%car-safe subpat))
                 (symbol? (%car-safe subpat)))
             ;; Without this, nested constrained variables just work.
             (unless (symbol? (%car-safe (%cdr-safe subpat)))
               (%warn subpat "Complex pattern nested in constrained variable pattern"))
             (let* ((rest-args (%cdr-safe (%cdr-safe subpat)))
                    ;; Process VAR to get a binding for it.
                    (result
                     (cond*-subpat (%car-safe (%cdr-safe subpat)) cdr-ignore
                                   bindings inside-or backtrack-aliases data))
                    (new-bindings (car result))
                    (expression (cdr result))
                    (combined-exp
                     (cond*-and
                      (list (append (list (%user (%car-safe subpat)) data)
                                    (%user-list rest-args))
                            expression))))
               (cons new-bindings
                     (cond*-bind-around new-bindings combined-exp))))
            (else
             (%warn subpat "Undefined pattern type in `cond*'"))))

    ;;----------------------------------------------------------------
    ;; `cond*-bind-around' - `cond-star.el:784'
    ;;----------------------------------------------------------------

    (define (cond*-bind-around bindings exp)
      ;; "Wrap a `let*' around EXP, to bind those of BINDINGS used in
      ;; EXP."
      (let ((what-to-bind (macroexp--fgrep bindings exp)))
        (if (pair? what-to-bind)
            `(let* ,(%let-bindings (reverse what-to-bind)) ,exp)
            exp)))

    ;;----------------------------------------------------------------
    ;; `cond*-and' - `cond-star.el:795'
    ;;----------------------------------------------------------------

    (define (cond*-and conjuncts)
      ;; Construct a simplified equivalent to `(and . CONJUNCTS),
      ;; assuming that it will be used only as a truth value.
      (let ((conjuncts (let loop ((cs conjuncts))
                         (cond ((null? cs) '())
                               ((eq? (car cs) #t) (loop (cdr cs)))
                               (else (cons (car cs) (loop (cdr cs))))))))
        (cond ((null? conjuncts) #t)
              ((null? (cdr conjuncts)) (car conjuncts))
              (else (cons 'and conjuncts)))))

    ;;----------------------------------------------------------------
    ;; `cond*-un-backquote-list*' - `cond-star.el:808'
    ;;----------------------------------------------------------------

    (define (cond*-un-backquote-list* args)
      ;; "Convert the arguments in a form that calls
      ;; `backquote-list*' into equivalent args to pass to `list'."
      (if (pair? (cdr args))
          (cons (car args)
                (cond*-un-backquote-list* (cdr args)))
          (map (lambda (x) (list 'quote x))
               (%car-safe (%cdr-safe (%car-safe args))))))

    ;;----------------------------------------------------------------
    ;; The macros - `cond-star.el:52', `:107', `:174', `:182', `:190'
    ;;----------------------------------------------------------------

    (define-syntax cond*
      ;; "Extended form of traditional Lisp `cond' construct."
      (lambda (stx)
        (%emit stx (syntax cond*) (cond*-convert (cdr (syntax->datum stx))))))

    (define-syntax match*
      (lambda (stx)
        (%emit stx (syntax cond*)
               (macroexp-warn-and-return
                "`match*' used other than as a `cond*' condition"
                #f 'suspicious))))

    (define-syntax bind*
      (lambda (stx)
        (%emit stx (syntax cond*)
               (macroexp-warn-and-return
                "`bind*' used other than as a `cond*' condition"
                #f 'suspicious))))

    (define-syntax bind-and*
      (lambda (stx)
        (%emit stx (syntax cond*)
               (macroexp-warn-and-return
                "`bind-and*' used other than as a `cond*' condition"
                #f 'suspicious))))

    (define-syntax pcase*
      (lambda (stx)
        (%emit stx (syntax cond*)
               (macroexp-warn-and-return
                "`pcase*' used other than as a `cond*' condition"
                #f 'suspicious))))

))
