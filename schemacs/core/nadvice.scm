(define-library (schemacs core nadvice)
  ;; GNU Emacs's `lisp/emacs-lisp/nadvice.el' - the lightweight advice
  ;; machinery. `magit-section.el' uses `define-advice' twice (an
  ;; `:around' on `context-menu-region' and one on
  ;; `isearch-clean-overlays'), and llama.el's three `define-advice'
  ;; forms are the same need.
  ;;
  ;; **The one representational change**: Emacs's advice is a cons of
  ;; an `advice' record onto the advised function, stored in the
  ;; symbol's function cell, and `funcall' of the cons works because
  ;; the record is a closure. Here an advice object is a **Guile
  ;; procedure** carrying the same four fields as a procedure property
  ;; (`advice--p'/`--car'/`--cdr'/`--props'), so it applies exactly
  ;; like the function it wraps. A "function cell" is the *shared
  ;; module variable* the symbol names (`variable-set!' is seen by
  ;; every importer, measured); `advice--function-cell' finds it by
  ;; looking in the caller's module when the expansion supplies one,
  ;; then in `(schemacs imports)' and `(guile-user)'. A symbol with no
  ;; binding gets its advice kept in `advice--pending', as Emacs keeps
  ;; its own, with the same consequence: nothing installs it if the
  ;; function is defined later (Emacs re-installs at `defalias' time;
  ;; a Scheme `define' has no hook).
  ;;
  ;; Not carried, each named where it would go: macros as advice
  ;; targets (`advice--normalize''s macro arms - there are no macro
  ;; function cells here); autoloads; the docstring composition
  ;; (`advice--make-docstring', `advice--make-single-doc') - the
  ;; tree's `documentation' has no advice arm; the interactive-spec
  ;; composition (`advice--make-interactive-form'); buffer-local
  ;; places (`(local VAR)' and `advice--buffer-local' - the place
  ;; forms implemented here are `(var NAME)' and a bare identifier,
  ;; both plain module variables); `advice--called-interactively-skip'
  ;; (a backtrace walk); and the `:interactive-only' runtime
  ;; interactive check (the HOW is accepted and behaves as `:override').

  (import (scheme base)
          (only (guile)
                assq current-module datum->syntax gensym module-name module-uses
                module-variable
                procedure-property quasisyntax resolve-module
                set-procedure-property! syntax syntax->datum syntax-case unsyntax
                unsyntax-splicing
                variable-ref variable-set! make-hash-table hashq-ref hashq-set!
                hashq-remove! hashq)
          ;; Generalized-variable places for `add-function' and
          ;; `remove-function' (`nadvice.el:376`, `:409' through
          ;; `gv-ref'). The emitted code names `%gv-get-value' and
          ;; `%gv-set!' resolved in this library's module, hence the
          ;; import; `gv-get' and `%gv-emit' run at expansion time.
          (only (schemacs core gv)
                gv-get %gv-emit %gv-user %gv-get-value %gv-set!))

  (export advice-add advice-remove add-function remove-function
          define-advice
          advice--p advice--car advice--cdr advice--props advice--how
          advice--make advice--tweak advice--cd*r advice--remove-function
          advice--member-p advice--add-function advice--function-cell
          advice--symbol-function advice--variable-cell
          advice-function-mapc advice-function-member-p
          advice-mapc advice-member-p
          advice--pending)

  (begin

    ;;----------------------------------------------------------------
    ;; The advice object - `nadvice.el:66' (`advice--how-alist') and
    ;; `:266' (`advice--make')
    ;;----------------------------------------------------------------

    (define %advice-tag '%schemacs-nadvice)

    (define %advice-hows
      ;; `advice--how-alist''s HOW column, in the C's order. Each
      ;; prototype there is a body over (car = advice, cdr = the
      ;; advised function, r = the argument list); the lambdas in
      ;; `advice--make-advice' are those bodies.
      '(:around :before :after :override
        :after-until :after-while :before-until :before-while
        :filter-args :filter-return :interactive-only))

    (define (%advice-non-nil? x)
      ;; Emacs's `!NILP': #f and () are nil here.
      (not (or (not x) (null? x))))

    (define (advice--make-advice how function main props)
      (let ((proc
             (case how
               ((:around)
                (lambda args (apply function (cons main args))))
               ((:before)
                (lambda args
                  (apply function args)
                  (apply main args)))
               ((:after)
                (lambda args
                  (let ((answer (apply main args)))
                    (apply function args)
                    answer)))
               ((:override) (lambda args (apply function args)))
               ((:interactive-only) (lambda args (apply main args)))
               ((:after-until)
                (lambda args
                  (let ((answer (apply main args)))
                    (if (%advice-non-nil? answer)
                        answer
                        (apply function args)))))
               ((:after-while)
                (lambda args
                  (if (%advice-non-nil? (apply main args))
                      (apply function args)
                      #f)))
               ((:before-until)
                (lambda args
                  (let ((answer (apply function args)))
                    (if (%advice-non-nil? answer)
                        answer
                        (apply main args)))))
               ((:before-while)
                (lambda args
                  (if (%advice-non-nil? (apply function args))
                      (apply main args)
                      #f)))
               ((:filter-args)
                ;; "apply cdr (funcall car r)": the advice is called
                ;; with the argument *list* and answers the new one.
                (lambda args (apply main (function args))))
               ((:filter-return)
                (lambda args (function (apply main args))))
               (else
                (error "Unknown add-function location `~s'" how)))))
        (set-procedure-property! proc %advice-tag (vector how function main props))
        proc))

    (define (advice--p object)
      ;; `advice--p': is OBJECT an advised function (an advice object
      ;; with the rest of the chain in `cdr')?
      (and (procedure? object)
           (procedure-property object %advice-tag)
           #t))

    (define (%advice-field object index)
      (and (advice--p object)
           (vector-ref (procedure-property object %advice-tag) index)))

    (define (advice--how object) (%advice-field object 0))
    (define (advice--car object) (%advice-field object 1))
    (define (advice--cdr object) (%advice-field object 2))
    (define (advice--props object) (%advice-field object 3))

    (define (advice--cons object new-cdr)
      ;; `advice--cons': a copy of OBJECT's advice with NEW-CDR as its
      ;; rest. (Emacs copies the record; this rebuilds it.)
      (advice--make-advice (advice--how object) (advice--car object)
                           new-cdr (advice--props object)))

    (define (advice--cd*r function)
      ;; The innermost (unadvised) function of a chain.
      (let loop ((f function))
        (if (advice--p f) (loop (advice--cdr f)) f)))

    (define (advice--make how function main props)
      ;; `nadvice.el:266': build a function value that adds FUNCTION to
      ;; MAIN at HOW, honouring the `depth' property - "`function'
      ;; should go deeper" when its depth is greater than MAIN's.
      (let* ((pentry (and (pair? props) (assq 'depth props)))
             (fd (if pentry (cdr pentry) 0))
             (mentry (and (advice--p main) (advice--props main)
                          (assq 'depth (advice--props main))))
             (md (if (advice--p main)
                     (if mentry (cdr mentry) 0)
                     #f)))
        (if (and md (> fd md))
            (advice--cons main
                          (advice--make how function (advice--cdr main) props))
            (advice--make-advice how function main props))))

    (define (advice--tweak chain tweaker)
      ;; `nadvice.el:295': rebuild CHAIN with TWEAKER applied at the
      ;; first place it answers a replacement for.
      (if (not (advice--p chain))
          (tweaker #f chain #f)
          (let ((first (advice--car chain))
                (rest (advice--cdr chain))
                (props (advice--props chain)))
            (let ((answer (tweaker first rest props)))
              (if answer
                  (car answer)
                  (let ((new-rest (advice--tweak rest tweaker)))
                    (if (eq? rest new-rest)
                        chain
                        (advice--cons chain new-rest))))))))

    (define (advice--remove-function chain function)
      ;; `nadvice.el:315'.
      (advice--tweak
       chain
       (lambda (first rest props)
         (cond ((not first) rest)
               ((or (equal? function first)
                    (equal? function (and (pair? props) (cdr (assq 'name props)))))
                (list (advice--remove-function rest function)))
               (else #f)))))

    (define (advice--member-p function use-name definition)
      ;; `nadvice.el:284': the first advice in DEFINITION that names
      ;; FUNCTION - by identity or, when USE-NAME, by its `name'
      ;; property (`:use-both' checks both).
      (let loop ((f definition) (found #f))
        (if (or found (not (advice--p f)))
            found
            (let ((props (advice--props f)))
              (loop (advice--cdr f)
                    (if (if (eq? use-name ':use-both)
                            (or (equal? function
                                        (and (pair? props)
                                             (cdr (assq 'name props))))
                                (equal? function (advice--car f)))
                            (equal? function
                                    (if use-name
                                        (and (pair? props)
                                             (cdr (assq 'name props)))
                                        (advice--car f))))
                        f
                        #f))))))

    (define (advice--add-function how chain function props)
      ;; `nadvice.el:398': replace a same-named advice, then cons the
      ;; new one on.
      (let ((entry (and (pair? props) (assq 'name props))))
        (let ((name (and entry (cdr entry))))
          (when (advice--member-p (or name function) (if name #t #f) chain)
            (set! chain (advice--remove-function chain (or name function))))
          (advice--make how function chain props))))

    (define (advice--strip-macro value)
      ;; `advice--strip-macro': the function part of a defalias value.
      (if (and (pair? value) (eq? (car value) 'macro)) (cdr value) value))

    (define (advice-function-mapc f function-def)
      ;; `nadvice.el:420': apply F to every advice function in
      ;; FUNCTION-DEF, with the properties it was added with.
      (let loop ((chain function-def))
        (when (advice--p chain)
          (f (advice--car chain) (advice--props chain))
          (loop (advice--cdr chain)))))

    (define (advice-function-member-p advice function-def)
      (advice--member-p advice ':use-both function-def))

    (define (advice-mapc f symbol)
      (advice-function-mapc f (advice--symbol-function symbol)))

    (define (advice-member-p advice symbol)
      (advice-function-member-p advice (advice--symbol-function symbol)))

    ;;----------------------------------------------------------------
    ;; The function cell - this tree's stand-in for `symbol-function'
    ;;----------------------------------------------------------------

    (define advice--pending
      ;; Advice on symbols that have no binding yet, keyed by symbol -
      ;; Emacs's `advice--pending' symbol property.
      (make-hash-table))

    (define (advice--module-named name)
      (and (list? name) (resolve-module name #f)))

    (define (advice--variable-in module symbol)
      ;; The variable SYMBOL names in MODULE, *following imports*. A
      ;; bare-identifier place expands to the caller's module name, and
      ;; the variable it names is usually defined in another library and
      ;; imported - `command-error-function` in transient's quit kludge
      ;; is keyboard.scm's. `module-variable` sees only a module's own
      ;; definitions, so the walk goes over `module-uses`; the cell it
      ;; finds is the defining module's, which is what `variable-set!`
      ;; needs for every importer to see the advice.
      ;;--------------------------------------------------------------
      (and module
           (let loop ((mods (list module)) (seen '()))
             (cond ((null? mods) #f)
                   ((memq (car mods) seen) (loop (cdr mods) seen))
                   (else
                    (let ((m (car mods)))
                      (or (module-variable m symbol)
                          (loop (append (module-uses m) (cdr mods))
                                (cons m seen)))))))))

    (define (advice--function-cell symbol . module-name)
      ;; The shared variable SYMBOL names: the caller's module when the
      ;; expansion supplied one, then the user environment, then
      ;; `(guile-user)'. #f when the name is bound nowhere.
      (or (advice--variable-in
           (if (pair? module-name)
               (advice--module-named (car module-name))
               (current-module))
           symbol)
          (advice--variable-in
           (advice--module-named '(schemacs imports)) symbol)
          (advice--variable-in
           (advice--module-named '(guile-user)) symbol)))

    (define (advice--symbol-function symbol . module-name)
      ;; `advice--symbol-function': the chain currently installed (or
      ;; pending) for SYMBOL.
      (or (hashq-ref advice--pending symbol)
          (let ((cell (apply advice--function-cell symbol module-name)))
            (and cell (variable-ref cell)))))

    (define (advice--set-function-cell! cell symbol value)
      ;; The shared variable setter - every importer sees it.
      (variable-set! cell value)
      (hashq-remove! advice--pending symbol))

    (define (advice-add symbol how function . rest)
      ;; GNU Emacs's `advice-add' (`nadvice.el:509'): "Like
      ;; `add-function' but for the function named SYMBOL." The
      ;; optional fourth argument is PROPS; the *fifth* is this port's
      ;; own - the caller's module name, which `define-advice' passes
      ;; so the lookup finds a library-local function.
      (let* ((props (if (pair? rest) (car rest) #f))
             (module-name (if (and (pair? rest) (pair? (cdr rest)))
                              (cadr rest)
                              #f))
             (cell (if module-name
                       (advice--function-cell symbol module-name)
                       (advice--function-cell symbol)))
             (old (if cell
                      (variable-ref cell)
                      (hashq-ref advice--pending symbol))))
        (if cell
            (advice--set-function-cell! cell symbol
                                        (advice--add-function how old function props))
            (hashq-set! advice--pending symbol
                        (advice--add-function how old function props))))
      #f)

    (define (advice-remove symbol function . rest)
      ;; `nadvice.el:541': remove an advice function (or its name) from
      ;; SYMBOL, leaving the rest of the chain.
      (let* ((module-name (if (pair? rest) (car rest) #f))
             (cell (if module-name
                       (advice--function-cell symbol module-name)
                       (advice--function-cell symbol))))
        (if cell
            (advice--set-function-cell! cell symbol
                                        (advice--remove-function
                                         (variable-ref cell) function))
            (let ((old (hashq-ref advice--pending symbol)))
              (if old
                  (hashq-set! advice--pending symbol
                              (advice--remove-function old function))))))
      #f)

    ;;----------------------------------------------------------------
    ;; `add-function' and `remove-function' - the place forms
    ;;----------------------------------------------------------------
    ;; `add-function' and `remove-function' - the place forms
    ;;----------------------------------------------------------------

    (define (advice--variable-cell module-name symbol)
      ;; The variable a bare-identifier or `(var NAME)' place names.
      (advice--function-cell symbol module-name))

    (define (advice--add-function-place module-name symbol how function props)
      ;; `add-function''s runtime half: read the place's variable, add
      ;; the advice, write it back.
      (let ((cell (advice--variable-cell module-name symbol)))
        (unless cell
          (error "add-function: ~a has no variable cell" symbol))
        (variable-set! cell
                       (advice--add-function how (variable-ref cell)
                                             function props))
        #f))

    (define (advice--remove-function-place module-name symbol function)
      (let ((cell (advice--variable-cell module-name symbol)))
        (unless cell
          (error "remove-function: ~a has no variable cell" symbol))
        (variable-set! cell
                       (advice--remove-function (variable-ref cell) function))
        #f))

    (define (%advice-how-expression how)
      ;; HOW is a keyword in Elisp and self-evaluates there; in Scheme an
      ;; unquoted `:around' is an unbound variable.  Accept both the
      ;; quoted spelling (`':around') and the bare keyword the Emacs
      ;; sources and the tree's callers write.
      (if (symbol? how) (list 'quote how) how))

    (define (%add-function-expansion stx how place function props)
      ;; The expansion of `add-function' (`nadvice.el:376`), with the
      ;; four arguments as syntax objects.  It is a procedure called from
      ;; the macro so that the three-argument spelling does not recurse
      ;; through a template (which would lose the caller's lexical
      ;; context for the place's variables).
      (let* ((place-datum (syntax->datum place))
             (name (if (pair? place-datum) (cadr place-datum) place-datum))
             (modname (module-name (current-module))))
        (when (and (pair? place-datum) (eq? (car place-datum) 'local))
          (error "add-function: `(local ...)' places are not carried"))
        (if (and (pair? place-datum)
                 (not (eq? (car place-datum) 'var)))
            ;; A generalized place: `gv-get' builds the getter and
            ;; setter; the getter is read into OLD, the adviced chain is
            ;; computed, and the setter writes it back.
            (let ((old (gensym "advice-old")))
              (%gv-emit
               stx (syntax add-function)
               (gv-get
                place-datum
                (lambda (getter setter)
                  (list
                   'let
                   (list (list old getter))
                   (setter
                    (list 'advice--add-function
                          (%gv-user (%advice-how-expression (syntax->datum how)))
                          old
                          (%gv-user (syntax->datum function))
                          (%gv-user (syntax->datum props)))))))))
            ;; `(var NAME)' and a bare identifier are module variables.
            (%gv-emit
             stx (syntax add-function)
             (list 'advice--add-function-place
                   (list 'quote modname)
                   (list 'quote name)
                   (%gv-user (%advice-how-expression (syntax->datum how)))
                   (%gv-user (syntax->datum function))
                   (%gv-user (syntax->datum props)))))))

    (define-syntax add-function
      ;; `nadvice.el:376': "Add FUNCTION to the PLACE."
      ;;
      ;; The places carried are `(var NAME)' and a bare identifier, both
      ;; plain module variables, and any generalized variable the
      ;; `(schemacs core gv)' table knows (e.g. `(process-sentinel proc)',
      ;; which `tramp-handle-shell-command' advises) - `nadvice.el:376'
      ;; goes through `gv-ref' for exactly the same reason.  `(local
      ;; NAME)' is a signalling gap (see the header).
      (lambda (stx)
        (syntax-case stx ()
          ((_ how place function)
           (%add-function-expansion
            stx (syntax how) (syntax place) (syntax function)
            (datum->syntax stx #f)))
          ((_ how place function props)
           (%add-function-expansion
            stx (syntax how) (syntax place) (syntax function)
            (syntax props))))))

    (define (%remove-function-expansion stx place function)
      ;; The expansion of `remove-function' (`nadvice.el:409`).
      (let* ((place-datum (syntax->datum place))
             (name (if (pair? place-datum) (cadr place-datum) place-datum))
             (modname (module-name (current-module))))
        (when (and (pair? place-datum) (eq? (car place-datum) 'local))
          (error "remove-function: `(local ...)' places are not carried"))
        (if (and (pair? place-datum)
                 (not (eq? (car place-datum) 'var)))
            (let ((old (gensym "advice-old"))
                  (new (gensym "advice-new")))
              (%gv-emit
               stx (syntax remove-function)
               (gv-get
                place-datum
                (lambda (getter setter)
                  (list
                   'let
                   (list (list old getter))
                   (list
                    'let
                    (list
                     (list new
                           (list 'advice--remove-function old
                                 (%gv-user (syntax->datum function)))))
                    (list 'if (list 'eq? new old)
                          #f
                          (setter new))))))))
            (%gv-emit
             stx (syntax remove-function)
             (list 'advice--remove-function-place
                   (list 'quote modname)
                   (list 'quote name)
                   (%gv-user (syntax->datum function)))))))

    (define-syntax remove-function
      ;; `nadvice.el:409': "Remove the FUNCTION piece of advice from
      ;; PLACE." Places are the same as `add-function`'s.
      (lambda (stx)
        (syntax-case stx ()
          ((_ place function)
           (%remove-function-expansion
            stx (syntax place) (syntax function))))))

    ;;----------------------------------------------------------------

    (define-syntax define-advice
      ;; "(define-advice SYMBOL (HOW LAMBDA-LIST [NAME [DEPTH]])
      ;;  BODY...)" - define the advice function as `SYMBOL@NAME' in
      ;;  the caller's module, then add it. The name and the argument
      ;;  list are built from the caller's own identifiers with the
      ;;  call site's lexical context (`datum->syntax'), so the
      ;;  `define' lands in the calling library, as Emacs's `defun'
      ;;  inside the expansion does.
      (lambda (stx)
        (syntax-case stx ()
          ((_ symbol (how spec ...) body ...)
           (let* ((specs (syntax->datum #'(spec ...)))
                  (how-datum (syntax->datum #'how))
                  (lambda-list (and (pair? specs) (car specs)))
                  (name (and (pair? specs) (pair? (cdr specs)) (cadr specs)))
                  (depth (and (pair? specs) (pair? (cdr specs))
                              (pair? (cddr specs)) (list-ref specs 2)))
                  (sym (syntax->datum #'symbol))
                  (fname (and name
                              (string->symbol
                               (string-append (symbol->string sym) "@"
                                              (if (symbol? name)
                                                  (symbol->string name)
                                                  name)))))
                  (props (append (if depth (list (cons 'depth depth)) '())
                                 (if name (list (cons 'name name)) '())))
                  (modname (module-name (current-module)))
                  (ctx stx))
             #`(begin
                 (define #,(datum->syntax ctx fname)
                   (lambda #,(datum->syntax ctx lambda-list)
                     #,@(map (lambda (b) (datum->syntax ctx b))
                             (syntax->datum #'(body ...)))))
                 (advice-add (quote #,(datum->syntax ctx sym))
                             (quote #,(datum->syntax ctx how-datum))
                             #,(datum->syntax ctx fname)
                             (quote #,(datum->syntax ctx props))
                             (quote #,(datum->syntax ctx modname)))))))))
    )
  )
