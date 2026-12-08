(define-library (schemacs external cond-let cond-let)
  ;; Port of cond-let.el (Package-Version 1.1.5) - "Additional and
  ;; improved binding conditionals".
  ;;
  ;; Upstream: https://github.com/tarsius/cond-let
  ;;
  ;; **The private names are the port's interface.** cond-let.el defines
  ;; `cond-let' and `cond-let*' under those names and everything else as
  ;; `cond-let--...'; its users reach the private names through Emacs's
  ;; `read-symbol-shorthands' (`and-let*' for `cond-let--and-let*',
  ;; `and$' for `cond-let--and$', ...), which is a file-local *reader*
  ;; feature Guile has no equivalent of. A Scheme port that writes the
  ;; shorthand names spells the mapping in its import, which is exactly
  ;; what the shorthand block at the end of the Emacs file is:
  ;;
  ;;   (import (rename (schemacs external cond-let cond-let)
  ;;                   (cond-let--and$ and$)
  ;;                   (cond-let--and-let* and-let*)
  ;;                   ...))
  ;;
  ;; **Truth.** Elisp's nil is #f and () here, and () is true in Scheme,
  ;; so every test Emacs writes as `(if X ...)' is `%non-nil?' - the
  ;; tree's `!NILP', as `subr-x.scm''s `when-let*'/`and-let*' use. A
  ;; binding whose value is the empty list therefore fails, as in Emacs,
  ;; and a final clause Emacs writes `t' is `#t' here.
  ;;
  ;; **`catch' and `throw' are Guile's.** Emacs's `(catch ',tag BODY...)'
  ;; is `%catch-form': Guile's `catch' wants a *symbol* key, so each
  ;; expansion makes its own uninterned one with `gensym' - what Emacs's
  ;; `(gensym ":cond-let*")' is for - and quotes it.
  ;;
  ;; **Binding vectors are Scheme vectors.** An Emacs clause
  ;; `([x 1] [y 2])' is `(#(x 1) #(y 2))' here; `when-let*' and friends
  ;; take either a vector or a list per binding, as Emacs's pcase-let
  ;; does (`cond-let--prepare-varforms' destructures both).
  ;;
  ;; Not carried: `cond-let-font-lock-keywords' and
  ;; `cond-let-fontify-mode' (`cond-let.el:547'-`:560'), which highlight
  ;; `$' in Emacs Lisp source. `cond-let--and>' is an export alias of
  ;; `cond-let--and$' (`cond-let.el:564'), as Emacs `defalias'es it.
  ;;
  ;; The generated code names the library's private `%non-nil?', so a
  ;; macro use resolves it through the library without the caller's
  ;; importing anything besides the macro name.

  (import (scheme base)
          (only (guile)
                catch throw
                datum->syntax gensym string-prefix? syntax syntax->datum))

  (export cond-let cond-let*
          cond-let--and$ cond-let--thread$ cond-let--when$
          cond-let--and-let* cond-let--and-let
          cond-let--if-let* cond-let--if-let
          cond-let--when-let* cond-let--when-let
          cond-let--while-let* cond-let--while-let
          (rename (cond-let--and$ cond-let--and>)))

  (begin

    ;;----------------------------------------------------------------
    ;; Truth - Emacs's `!NILP'
    ;;----------------------------------------------------------------

    (define (%non-nil? x)
      ;; Elisp's nil is #f *and* '() here, and '() is true in Scheme.
      ;; Every value test in this file is this procedure, as in
      ;; `subr-x.scm''s `when-let*'/`and-let*'.
      (not (or (not x) (null? x))))

    ;;----------------------------------------------------------------
    ;; User forms and generated names
    ;;----------------------------------------------------------------

    (define %user-tag (list 'cond-let-user))

    (define (%user datum)
      ;; Mark DATUM as a piece of the caller's code, so that `%emit'
      ;; gives it the call site's lexical context instead of this
      ;; library's.
      (cons %user-tag datum))

    (define (%user? form)
      (and (pair? form) (eq? (car form) %user-tag)))

    (define (%user-datum form)
      (cdr form))

    (define (%emit ctx-user ctx-lib form)
      ;; Turn the datum built by the helpers below into macro output:
      ;; marked user pieces get the call site's context, every other
      ;; symbol resolves here (where `catch', `let', `%non-nil?' and
      ;; friends are bound), and the structure is rebuilt as a plain
      ;; list. The result must *not* be wrapped in `datum->syntax':
      ;; psyntax marks identifiers it can see, and hiding them under an
      ;; outer syntax object makes a lexically bound variable in the
      ;; caller's code resolve as unbound (measured).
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
    ;; Small helpers over the forms being built
    ;;----------------------------------------------------------------

    (define (%begin forms)
      ;; `macroexp-progn': no forms is nil, one form is itself.
      (cond ((null? forms) #f)
            ((null? (cdr forms)) (car forms))
            (else (cons 'begin forms))))

    (define (%non-nil-test expr)
      (list '%non-nil? expr))

    (define (%and-chain exprs final)
      ;; Elisp's `(and ,@exprs ,final)' with the `!NILP' test.
      (if (null? exprs)
          final
          (list 'if (%non-nil-test (car exprs))
                (%and-chain (cdr exprs) final)
                #f)))

    (define (%last-of lst)
      (let loop ((l lst))
        (if (null? (cdr l)) (car l) (loop (cdr l)))))

    (define (%butlast lst)
      (if (null? (cdr lst)) '() (cons (car lst) (%butlast (cdr lst)))))

    (define (%arity! args min max name)
      (unless (and (>= (length args) min)
                   (or (not max) (<= (length args) max)))
        (error "Wrong number of arguments to ~a" name)))

    ;;----------------------------------------------------------------
    ;; `catch' and `throw'
    ;;----------------------------------------------------------------

    (define (%throw key form)
      (list 'throw (list 'quote key) form))

    (define (%catch-form key body-forms)
      ;; Elisp's `(catch ',key BODY...)'. Guile's `catch' takes a thunk
      ;; and a handler; the handler answers the thrown value.
      (list 'catch
            (list 'quote key)
            (cons 'lambda
                  (cons '() (if (null? body-forms) (list #f) body-forms)))
            (list 'lambda (list 'key 'value) 'value)))

    ;;----------------------------------------------------------------
    ;; Bindings
    ;;----------------------------------------------------------------

    (define (%binding-elements binding)
      (cond ((vector? binding) (vector->list binding))
            ((pair? binding) binding)
            (else (error "Invalid binding: ~a" binding))))

    (define (%binding-parts binding)
      ;; `cond-let--prepare-varlist''s `(pcase-let ((`(,var ,form)
      ;; binding)))' plus its `(unless (length= binding 2) ...)' check.
      (let ((els (%binding-elements binding)))
        (unless (= (length els) 2)
          (error "Invalid binding: ~a" binding))
        (values (%user (car els)) (%user (cadr els)))))

    (define (%binding-symbol-name var)
      (symbol->string (if (%user? var) (%user-datum var) var)))

    (define (%let-binding binding)
      ;; A clause-level binding vector's `(append vec nil)'. A one
      ;; element binding is Elisp's `(let ((x)) ...)' - x bound to nil;
      ;; more than two is Elisp's malformed binding and errors when the
      ;; generated `let' is expanded.
      (let ((els (%binding-elements binding)))
        (if (null? (cdr els))
            (list (%user (car els)) #f)
            (map %user els))))

    ;;----------------------------------------------------------------
    ;; `cond-let--prepare-varlist' - `cond-let.el:208'
    ;;----------------------------------------------------------------

    (define (cond-let--prepare-varlist varlist)
      ;; "Used by Cond-Let's `when-let*', `and-let*' and `while-let*'.
      ;; Also used by other macros via `cond-let--prepare-varforms'.
      ;; Return (VARLIST LASTVAR)."
      (let loop ((vs varlist) (prevvar #f) (acc '()))
        (if (null? vs)
            (values (reverse acc) prevvar)
            (let-values (((var form) (%binding-parts (car vs))))
              (let ((var (if (string-prefix? "_" (%binding-symbol-name var))
                             (gensym "anon")
                             var)))
                (loop (cdr vs)
                      var
                      (cons (list var
                                  (if prevvar
                                      ;; Emacs: `(and ,prevvar ,form)'.
                                      (list 'if (%non-nil-test prevvar)
                                            form
                                            #f)
                                      form))
                            acc)))))))

    ;;----------------------------------------------------------------
    ;; `cond-let--prepare-varforms' - `cond-let.el:226'
    ;;----------------------------------------------------------------

    (define (cond-let--prepare-varforms varlist if-let)
      ;; "Used by Cond-Let's `when-let', `and-let', `while-let' and
      ;; `if-let'. Return (ANON-VARLIST ANON-SETQ VARLIST LASTVAR), or
      ;; if the length of VARLIST is 1 and IF-LET is nil, return
      ;; (nil nil VARLIST LASTVAR)."
      (if (and (not if-let) (= (length varlist) 1))
          (let-values (((vl lastvar) (cond-let--prepare-varlist varlist)))
            (values #f #f vl lastvar))
          (let* ((triples
                  (map (lambda (binding)
                         (let-values (((var form) (%binding-parts binding)))
                           (let ((var (if (string-prefix? "_" (%binding-symbol-name var))
                                          #f
                                          var)))
                             (list (and var (gensym "anon")) var form))))
                       varlist))
                 (anons
                  (let loop ((ts triples) (acc '()))
                    (if (null? ts)
                        (reverse acc)
                        (loop (cdr ts)
                              (if (car (car ts))
                                  (cons (car (car ts)) acc)
                                  acc)))))
                 ;; Emacs's `setq' with the value it answers: an anon
                 ;; is assigned and the value is what the `and' tests.
                 (sets
                  (map (lambda (triple)
                         (let ((anon (car triple))
                               (form (car (cddr triple))))
                           (if anon
                               (list 'begin (list 'set! anon form) anon)
                               form)))
                       triples))
                 (binds
                  (let loop ((ts triples) (acc '()))
                    (if (null? ts)
                        (reverse acc)
                        (let ((anon (car (car ts)))
                              (var (cadr (car ts))))
                          (loop (cdr ts)
                                (if var (cons (list var anon) acc) acc))))))
                 (lastvar
                  (if (null? triples)
                      #f
                      (cadr (let loop ((ts triples))
                              (if (null? (cdr ts))
                                  (car ts)
                                  (loop (cdr ts))))))))
            (values anons sets binds lastvar))))

    ;;----------------------------------------------------------------
    ;; The macro bodies - `cond-let.el:257'-`:543'
    ;;----------------------------------------------------------------

    ;; `cond-let--and-let*' (`cond-let.el:259'):
    ;;
    ;;   "Bind according to VARLIST until one yields nil, else evaluate
    ;;   BODYFORM. ... If all VALUEFORMs yield non-nil, evaluate
    ;;   BODYFORM with the bindings in effect, and return its value; or
    ;;   if there is no BODYFORM, the value of the last VALUEFORM."
    (define (%build-and-let* varlist body-forms)
      (let-values (((vl lastvar) (cond-let--prepare-varlist varlist)))
        (list 'let* vl
              (if (null? body-forms)
                  lastvar
                  (list 'if (%non-nil-test lastvar) (%begin body-forms) #f)))))

    ;; `cond-let--and-let' (`cond-let.el:280'): the same, with the
    ;; valueforms evaluated before binding.
    (define (%build-and-let varlist body-forms)
      (let-values (((anons sets binds lastvar)
                    (cond-let--prepare-varforms varlist #f)))
        (let ((inner (if (null? body-forms) lastvar (%begin body-forms))))
          (if (pair? anons)
              (list 'let (map (lambda (a) (list a #f)) anons)
                    (%and-chain sets (list 'let binds inner)))
              (list 'let binds
                    (if (null? body-forms)
                        lastvar
                        (list 'if (%non-nil-test lastvar)
                              (%begin body-forms)
                              #f)))))))

    (define (%last-form-or forms fallback)
      ;; Emacs's `(or (car (last forms)) form2)' (`cond-let.el:328',
      ;; `:347'): a last FORM that is Elisp's nil is replaced by FORM2 -
      ;; the quirk that makes `(and$ 1 2 nil)' answer 2.
      (if (null? forms)
          fallback
          (let ((form (%last-of forms)))
            (if (or (eq? form #f) (null? form)) fallback form))))

    ;; `cond-let--and$' (`cond-let.el:309'):
    ;;
    ;;   "Bind variables according to each FORM until one of them
    ;;   yields nil. ... If all FORMs yield non-nil, return the value of
    ;;   the last FORM."
    (define (%build-and$ args)
      (let* ((form (car args))
             (form2 (cadr args))
             (forms (cddr args))
             (dollar (%user '$))
             (middle (if (null? forms) '() (cons form2 (%butlast forms))))
             (last-form (%last-form-or forms form2)))
        (list (if (null? forms) 'let 'let*)
              (cons (list dollar (%user form))
                    (map (lambda (f)
                           (list dollar
                                 (list 'if (%non-nil-test dollar)
                                       (%user f)
                                       #f)))
                         middle))
              (list 'if (%non-nil-test dollar) (%user last-form) #f))))

    ;; `cond-let--thread$' (`cond-let.el:331'):
    ;;
    ;;   "Bind variable `$' to value of nth FORM before evaluating
    ;;   nth+1 FORM. ... return the value of the last FORM."
    (define (%build-thread$ args)
      (let* ((form (car args))
             (form2 (cadr args))
             (forms (cddr args))
             (dollar (%user '$))
             (middle (if (null? forms) '() (cons form2 (%butlast forms))))
             (last-form (%last-form-or forms form2)))
        (list (if (null? forms) 'let 'let*)
              (cons (list dollar (%user form))
                    (map (lambda (f) (list dollar (%user f))) middle))
              (%user last-form))))

    ;; `cond-let--if-let*' (`cond-let.el:352'):
    ;;
    ;;   "Bind variables according to VARLIST and evaluate THEN or ELSE.
    ;;   ... If any VALUEFORM yields nil, evaluate ELSE sequentially ...
    ;;   The bindings from VARLIST do _not_ extend to the ELSE forms."
    (define (%build-if-let* key varlist then else-forms)
      (let-values (((vl lastvar) (cond-let--prepare-varlist varlist)))
        (%catch-form key
                     (cons (list 'let* vl
                                 (list 'if (%non-nil-test lastvar)
                                       (%throw key then)
                                       #f))
                           else-forms))))

    ;; `cond-let--if-let' (`cond-let.el:378'): the same, with the
    ;; valueforms evaluated before binding.
    (define (%build-if-let varlist then else-forms)
      (let-values (((anons sets binds lastvar)
                    (cond-let--prepare-varforms varlist #t)))
        (let ((test (%and-chain sets #t))
              (then-form (list 'let binds then)))
          (list 'let (map (lambda (a) (list a #f)) anons)
                (if (null? else-forms)
                    (list 'if test then-form #f)
                    (list 'if test then-form (%begin else-forms)))))))

    ;; `cond-let--when-let*' (`cond-let.el:406'):
    ;;
    ;;   "Bind variables according to VARLIST and conditionally evaluate
    ;;   BODY. ... If any VALUEFORM yields nil, evaluate neither the
    ;;   remaining VALUEFORMs nor the BODY forms, and instead return nil."
    (define (%build-when-let* varlist body-forms)
      (let-values (((vl lastvar) (cond-let--prepare-varlist varlist)))
        (list 'let* vl
              (list 'if (%non-nil-test lastvar) (%begin body-forms) #f))))

    ;; `cond-let--when-let' (`cond-let.el:431'): the same, with the
    ;; valueforms evaluated before binding.
    (define (%build-when-let varlist body-forms)
      (let-values (((anons sets binds lastvar)
                    (cond-let--prepare-varforms varlist #f)))
        (if (pair? anons)
            (list 'let (map (lambda (a) (list a #f)) anons)
                  (list 'if (%and-chain sets #t)
                        (list 'let binds (%begin body-forms))
                        #f))
            (list 'let binds
                  (list 'if (%non-nil-test lastvar)
                        (%begin body-forms)
                        #f)))))

    ;; `cond-let--when$' (`cond-let.el:462'):
    ;;
    ;;   "Bind variable `$' to value of VARFORM and conditionally
    ;;   evaluate BODY."
    (define (%build-when$ args)
      (let ((dollar (%user '$))
            (varform (%user (car args)))
            (body-forms (map %user (cdr args))))
        (list 'let (list (list dollar varform))
              (list 'if (%non-nil-test dollar) (%begin body-forms) #f))))

    (define (%body-then-loop body-forms)
      ;; Emacs's `(macroexp-progn body)' followed by the `while' loop's
      ;; next iteration: the body forms, then `(loop)'.
      (if (null? body-forms)
          (list 'loop)
          (cons 'begin (append body-forms (list (list 'loop))))))

    ;; `cond-let--while-let*' (`cond-let.el:480'):
    ;;
    ;;   "Bind variables according to VARLIST, conditionally evaluate
    ;;   BODY, and repeat. ... instead return, always yielding nil."
    (define (%build-while-let* key varlist body-forms)
      (let-values (((vl lastvar) (cond-let--prepare-varlist varlist)))
        (%catch-form key
                     (list (list 'let 'loop '()
                                 (list 'let* vl
                                       (list 'if (%non-nil-test lastvar)
                                             (%body-then-loop body-forms)
                                             (%throw key #f))))))))

    ;; `cond-let--while-let' (`cond-let.el:508'): the same, with the
    ;; valueforms evaluated before binding.
    (define (%build-while-let key varlist body-forms)
      (let-values (((anons sets binds lastvar)
                    (cond-let--prepare-varforms varlist #f)))
        (if (pair? anons)
            (%catch-form
             key
             (list (list 'let 'loop '()
                         (list 'let (map (lambda (a) (list a #f)) anons)
                               (list 'if (%and-chain sets #t)
                                     (list 'begin
                                           (list 'let binds (%begin body-forms))
                                           (list 'loop))
                                     (%throw key #f))))))
            (%catch-form
             key
             (list (list 'let 'loop '()
                         (list 'let binds
                               (list 'if (%non-nil-test lastvar)
                                     (%body-then-loop body-forms)
                                     (%throw key #f)))))))))

    ;;----------------------------------------------------------------
    ;; `cond-let--prepare-clauses' - `cond-let.el:93'
    ;;----------------------------------------------------------------

    (define (%clause-binding-macro sequential has-body many)
      ;; The pcase at `cond-let.el:108': WHEN-LET* when both a body and
      ;; sequential bindings are present, AND-LET* when there is no body
      ;; and sequential bindings, WHEN-LET for a body with one (or
      ;; non-sequential) binding, AND-LET otherwise.
      (cond ((and has-body sequential many) 'when-let*)
            (has-body 'when-let)
            ((and sequential many) 'and-let*)
            (else 'and-let)))

    (define (cond-let--prepare-clause tag sequential clause body)
      ;; One clause of `cond-let' / `cond-let*'. BODY is the list of
      ;; forms built for the clauses that follow this one; the answer
      ;; is the *new* BODY. A binding-vector clause REPLACES it, with
      ;; the old forms spliced inside its `let' (`cond-let.el:99' is a
      ;; `setq'); every other clause pushes its form (`cond-let.el:106'
      ;; is a `push').
      (cond
       ;; A binding vector `[[SYMBOL VALUEFORM]...]' binds for all
       ;; remaining clauses and always proceeds.
       ((vector? clause)
        (let* ((len (vector-length clause))
               (kw (if (and sequential (> len 1)) 'let* 'let))
               (bindings (map %let-binding (vector->list clause))))
          (list (append (list kw bindings)
                        (if (null? body) (list #f) body)))))
       ;; One or more leading binding vectors followed by a body: a
       ;; guarded let that throws when it binds.
       ((and (pair? clause) (vector? (car clause)))
        (let collect ((rest clause) (varlist '()))
          (if (and (pair? rest) (vector? (car rest)))
              (collect (cdr rest) (cons (vector->list (car rest)) varlist))
              (let* ((varlist (reverse varlist))
                     (clause-rest rest)
                     (has-body (pair? body))
                     (which (%clause-binding-macro sequential has-body
                                                   (> (length varlist) 1)))
                     (body-forms (if has-body
                                     (list (%throw tag (%begin (map %user clause-rest))))
                                     (map %user clause-rest))))
                (cons (case which
                        ((when-let*) (%build-when-let* varlist body-forms))
                        ((when-let) (%build-when-let varlist body-forms))
                        ((and-let*) (%build-and-let* varlist body-forms))
                        ((and-let) (%build-and-let varlist body-forms)))
                      body)))))
       ;; An empty clause is a no-op clause, as Emacs's `(when ()
       ;; ...)' is.
       ((null? clause) (cons #f body))
       ;; `t' is Elisp's always-true variable and is unbound here, so a
       ;; `t' clause head is the literal #t. Emacs's own `(eq (car
       ;; clause) t)' (`cond-let.el:124') spares the throw only when
       ;; nothing follows; everywhere else it evaluates `t', gets t,
       ;; and throws.
       ((eq? (car clause) 't)
        (let ((forms (map %user (cdr clause))))
          (cons (cond ((pair? forms)
                       (if (null? body)
                           (%begin forms)
                           (%throw tag (%begin forms))))
                      ((null? body) #t)           ; `(t)' is t
                      (else (%throw tag #t)))     ; `(t)' with clauses after
                body)))
       ;; A lone condition: its value is the clause's value.
       ((= (length clause) 1)
        (cons (if (pair? body)
                  (let ((anon (gensym "anon")))
                    (list 'let
                          (list (list anon (%user (car clause))))
                          (list 'if (%non-nil-test anon)
                                (%throw tag anon)
                                #f)))
                  (%user (car clause)))
              body))
       (else
        (cons (list 'if (%non-nil-test (%user (car clause)))
                    (%throw tag (%begin (map %user (cdr clause))))
                    #f)
              body))))

    (define (cond-let--prepare-clauses tag sequential clauses)
      ;; "Used by macros `cond-let*' and `cond-let'." The clauses are
      ;; walked from the last to the first, each step answering the new
      ;; BODY; a binding-vector clause splices BODY into its `let'.
      (let loop ((cls (reverse clauses)) (body '()))
        (if (null? cls)
            body
            (loop (cdr cls)
                  (cond-let--prepare-clause tag sequential (car cls) body)))))

    (define (%cond-let-expand clauses sequential)
      (let ((key (gensym (if sequential "cond-let*" "cond-let"))))
        (%catch-form key (cond-let--prepare-clauses key sequential clauses))))

    ;;----------------------------------------------------------------
    ;; The macros
    ;;----------------------------------------------------------------

    ;; `cond-let*' (`cond-let.el:132'):
    ;;
    ;;   "Try each clause until one succeeds.
    ;;
    ;;   Each clause has one of these forms:
    ;;   - a plain clause   (CONDITION BODY...)
    ;;   - a binding clause ([SYMBOL VALUEFORM]... BODY...)
    ;;   - a binding vector [[SYMBOL VALUEFORM]...]
    ;;
    ;;   A (CONDITION BODY...) clause works as for `cond'.  Evaluate
    ;;   CONDITION, and if it yields non-nil, the clause succeeds.  Then
    ;;   evaluate BODY forms sequentially and return the value of the
    ;;   last; or if there are no BODY forms, return the value of
    ;;   CONDITION.  If CONDITION yields nil, do not evaluate the BODY
    ;;   forms and instead proceed to the next clause.
    ;;
    ;;   A ([SYMBOL VALUEFORM]... BODY...) clause begins with one or
    ;;   more binding vectors, followed by one or more BODY forms.  Bind
    ;;   SYMBOL to the value of VALUEFORM.  Each VALUEFORM can refer to
    ;;   symbols already bound by this VARLIST (as for `let*').
    ;;
    ;;   If all VALUEFORMs yield non-nil, evaluate BODY forms
    ;;   sequentially, with VARLIST's bindings in effect, and return the
    ;;   value of the last form.
    ;;
    ;;   If any VALUEFORM yields nil, evaluate neither the remaining
    ;;   VALUEFORMs nor the BODY forms, and proceed to the next clause.
    ;;
    ;;   A [[SYMBOL VALUEFORM]...] form creates bindings, which extend
    ;;   to all remaining clauses and binding vectors.  Unlike for the
    ;;   previous form, always bind all SYMBOLs, even if a VALUEFORM
    ;;   yields nil.  Always proceed to the next clause."
    (define-syntax cond-let*
      (lambda (stx)
        (%emit stx (syntax catch)
               (%cond-let-expand (cdr (syntax->datum stx)) #t))))

    ;; `cond-let' (`cond-let.el:170'): the same grammar, with the
    ;; valueforms of a binding clause evaluated before binding (as for
    ;; `let').
    (define-syntax cond-let
      (lambda (stx)
        (%emit stx (syntax catch)
               (%cond-let-expand (cdr (syntax->datum stx)) #f))))

    ;; `cond-let--and-let*' (`cond-let.el:259').
    (define-syntax cond-let--and-let*
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 1 2 'cond-let--and-let*)
          (%emit stx (syntax catch)
                 (%build-and-let*
                  (car args)
                  (if (null? (cdr args))
                      '()
                      (list (%user (cadr args)))))))))

    ;; `cond-let--and-let' (`cond-let.el:280').
    (define-syntax cond-let--and-let
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 1 2 'cond-let--and-let)
          (%emit stx (syntax catch)
                 (%build-and-let
                  (car args)
                  (if (null? (cdr args))
                      '()
                      (list (%user (cadr args)))))))))

    ;; `cond-let--and$' (`cond-let.el:309').
    (define-syntax cond-let--and$
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 2 #f 'cond-let--and$)
          (%emit stx (syntax catch) (%build-and$ args)))))

    ;; `cond-let--thread$' (`cond-let.el:331').
    (define-syntax cond-let--thread$
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 2 #f 'cond-let--thread$)
          (%emit stx (syntax catch) (%build-thread$ args)))))

    ;; `cond-let--if-let*' (`cond-let.el:352').
    (define-syntax cond-let--if-let*
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 2 #f 'cond-let--if-let*)
          (%emit stx (syntax catch)
                 (%build-if-let* (gensym "if-let*")
                                 (car args)
                                 (%user (cadr args))
                                 (map %user (cddr args)))))))

    ;; `cond-let--if-let' (`cond-let.el:378').
    (define-syntax cond-let--if-let
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 2 #f 'cond-let--if-let)
          (%emit stx (syntax catch)
                 (%build-if-let (car args)
                                (%user (cadr args))
                                (map %user (cddr args)))))))

    ;; `cond-let--when-let*' (`cond-let.el:406').
    (define-syntax cond-let--when-let*
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 2 #f 'cond-let--when-let*)
          (%emit stx (syntax catch)
                 (%build-when-let* (car args) (map %user (cdr args)))))))

    ;; `cond-let--when-let' (`cond-let.el:431').
    (define-syntax cond-let--when-let
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 2 #f 'cond-let--when-let)
          (%emit stx (syntax catch)
                 (%build-when-let (car args) (map %user (cdr args)))))))

    ;; `cond-let--when$' (`cond-let.el:462').
    (define-syntax cond-let--when$
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 2 #f 'cond-let--when$)
          (%emit stx (syntax catch) (%build-when$ args)))))

    ;; `cond-let--while-let*' (`cond-let.el:480').
    (define-syntax cond-let--while-let*
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 1 #f 'cond-let--while-let*)
          (%emit stx (syntax catch)
                 (%build-while-let* (gensym "while-let*")
                                    (car args)
                                    (map %user (cdr args)))))))

    ;; `cond-let--while-let' (`cond-let.el:508').
    (define-syntax cond-let--while-let
      (lambda (stx)
        (let ((args (cdr (syntax->datum stx))))
          (%arity! args 2 #f 'cond-let--while-let)
          (%emit stx (syntax catch)
                 (%build-while-let (gensym "while-let")
                                   (car args)
                                   (map %user (cdr args)))))))))
