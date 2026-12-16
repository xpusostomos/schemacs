(define-library (schemacs core cl-macs)
  ;; GNU Emacs's `lisp/emacs-lisp/cl-macs.el' - the macros half of
  ;; `cl-lib'. This library carries the subset `magit-section.el'
  ;; needs: `cl-defun' with the arglist machinery under it
  ;; (`cl--do-arglist''s algorithm), `cl-flet'/`cl-flet*',
  ;; `cl-do'/`cl-do*'/`cl-psetq', `cl-block'/`cl-return'/`cl-return-
  ;; from', `cl-case', `cl-typecase'/`cl-etypecase', `cl-assert' with
  ;; `cl--assertion-failed', and `cl-typep'.
  ;;
  ;; **`cl-typep' is a procedure here.** Emacs defines it with
  ;; `define-inline', expanding to the type's predicate at compile
  ;; time; a Scheme port has no function obarray to resolve
  ;; `NAMEp'/`NAME-p'/`NAME' through, so the port is a run-time
  ;; procedure over a table of the built-in predicates, plus the two
  ;; symbol properties the C consults - `cl-deftype-satisfies' (which
  ;; `defclass' will register, as `eieio.el:275' does) and
  ;; `cl-deftype-handler'. Not carried: the `(integer MIN MAX)'
  ;; range type and the compiler warnings for unknown types.
  ;;
  ;; **`cl-defun' carries the full Common Lisp arglist for symbol
  ;; arguments**: required, `&optional' `(var [init [svar]])',
  ;; `&rest'/`&body', `&key' (`var', `(var ...)' or `((KEYWORD var)
  ;; ...)') with `&allow-other-keys', and `&aux'. Not carried:
  ;; destructuring arguments (a list where a variable belongs - Emacs's
  ;; `cl-defun' supports them through `cl--do-arglist''s recursion),
  ;; `&environment', `&whole', `&cl-defs', `&cl-quote', the
  ;; `declare'/usage-string adornments of the docstring (the docstring
  ;; itself is kept verbatim), and `(setf NAME)' function names.
  ;;
  ;; **The block a `cl-defun' creates is keyed by a symbol derived
  ;; from NAME** (`--cl-block-NAME--', then quoted), where Emacs keys
  ;; its `catch' by a fresh cons bound in a `let'. A `cl-return-from'
  ;; is a *separate* macro expansion, so under Scheme hygiene it
  ;; cannot see that `let' binding; a symbol both expansions can name
  ;; is the direct spelling, and it behaves identically for nested
  ;; blocks (the innermost matching catch wins).
  ;;
  ;; Not carried from cl-macs.el: `cl-defmacro', `cl-defsubst',
  ;; `cl-destructuring-bind', `cl-labels' (a Scheme `letrec' of
  ;; lambdas is the same thing), `cl-dolist'/`cl-dotimes' (Emacs's
  ;; `dolist'/`dotimes' are core), `cl-loop', `cl-the'/`cl-check-type',
  ;; `cl-deftype', `cl-define-compiler-macro' and the rest of the
  ;; generalized-variable machinery.

  (import (scheme base)
          (only (guile)
                array? caddr cdddr catch throw datum->syntax gensym inexact?
                syntax syntax-case syntax->datum while
                make-hash-table hashq-ref hashq-set!)
          (only (schemacs symbol-props) get put)
          (only (schemacs fns) nreverse nconc %length copy-sequence)
          (only (schemacs core gv)
                %gv-get %gv-user? %gv-user-tag
                %gv-get-value %gv-set! %gv-assq
                gv-define-simple-setter))

  (export cl-defun cl-flet cl-flet*
          cl-do cl-do* cl-psetq
          cl-block cl-return cl-return-from
          cl-letf cl-letf*
          cl-case cl-typecase cl-etypecase
          cl-assert cl-typep cl-loop
          cl-defstruct cl-struct-slot-info cl-struct-slot-value
          cl-struct-slot-offset cl-struct-sequence-type)

  (begin

    ;;----------------------------------------------------------------
    ;; Macro support - the two-context emitter cond-let.scm uses
    ;;----------------------------------------------------------------

    (define %cl-user-tag (list 'cl-macs-user))

    (define (%cl-user datum)
      ;; Mark DATUM as the caller's code: emitted with the call site's
      ;; lexical context, while generated names resolve here.
      (cons %cl-user-tag datum))

    (define (%cl-user? form)
      (and (pair? form) (eq? (car form) %cl-user-tag)))

    (define (%cl-emit ctx-user ctx-lib form)
      (cond ((%cl-user? form)
             (datum->syntax ctx-user (cdr form)))
            ((%gv-user? form)
             ;; `(schemacs core gv)`'s marker: a place's
             ;; subexpressions, which `cl-letf` hands to `%gv-get`.
             (datum->syntax ctx-user (cdr form)))
            ((symbol? form)
             (datum->syntax ctx-lib form))
            ((pair? form)
             (cons (%cl-emit ctx-user ctx-lib (car form))
                   (%cl-emit ctx-user ctx-lib (cdr form))))
            ((vector? form)
             (list->vector
              (map (lambda (elt) (%cl-emit ctx-user ctx-lib elt))
                   (vector->list form))))
            (else form)))

    (define (%cl-non-nil? x)
      ;; Emacs's `!NILP': #f and () are nil here.
      (not (or (not x) (null? x))))

    (define (%cl-begin forms)
      ;; `macroexp-progn': no forms is nil.
      (cond ((null? forms) #f)
            ((null? (cdr forms)) (car forms))
            (else (cons 'begin forms))))

    (define (%cl-var sym)
      ;; A reference to SYM in generated code, at the caller's lexical
      ;; context. The user's names must keep that context; a gensym is
      ;; bound within this same expansion, so marking it the same way
      ;; is harmless and keeps both sides of every binding identical.
      ;; (`string->symbol' of a gensym's own name is `eq?' to the
      ;; gensym in this Guile, so it cannot be used to tell them
      ;; apart.)
      (%cl-user sym))

    (define (%cl-block-tag name)
      ;; Emacs's `--cl-block-NAME--' (`cl-macs.el:901'), the symbol a
      ;; `cl-return-from' names.
      (string->symbol
       (string-append "--cl-block-"
                      (symbol->string name)
                      "--")))

    (define (%cl-block-form name body-forms)
      ;; `(cl-block NAME . BODY)' (`cl-macs.el:899'): a catch around a
      ;; thunk, the handler answering the thrown value.
      (list 'catch
            (list 'quote (%cl-block-tag name))
            (cons 'lambda (cons '() (if (null? body-forms)
                                        (list #f)
                                        body-forms)))
            (list 'lambda (list 'key 'value) 'value)))

    (define (%cl-parse-body body)
      ;; `macroexp-parse-body' for the shapes these macros use: an
      ;; optional leading docstring, then any `(declare ...)' forms.
      ;; Answers (values DOC BODY-FORMS); the declaration forms are
      ;; compiler hints with no Scheme counterpart and are dropped.
      (let ((doc #f))
        (when (and (pair? body) (string? (car body)))
          (set! doc (car body))
          (set! body (cdr body)))
        (let loop ((b body))
          (if (and (pair? b)
                   (pair? (car b))
                   (eq? (car (car b)) 'declare))
              (loop (cdr b))
              (values doc b)))))

    (define (%cl-const? x)
      ;; `macroexp-const-p' as far as `cl-assert''s SHOW-ARGS reads it.
      (or (number? x) (string? x) (char? x) (boolean? x)
          (null? x)
          (and (symbol? x)
               (> (string-length (symbol->string x)) 0)
               (char=? (string-ref (symbol->string x) 0) #\:))
          (and (pair? x) (eq? (car x) 'quote))))

    (define (cl--plist-member plist prop)
      ;; `subr.el''s `plist-member', which `cl--do-arglist' uses for its
      ;; `&key' lookup (`cl-macs.el:654'): the tail beginning at the
      ;; first PROP that sits in a *key* position, or nil. A keyword in
      ;; a value position is not found, which is what makes
      ;; `(list 3 :c 4)` find no `:c'.
      (let loop ((l plist))
        (cond ((not (pair? l)) #f)
              ((eq? (car l) prop) l)
              (else (loop (if (pair? (cdr l)) (cdr (cdr l)) '()))))))

    ;;----------------------------------------------------------------
    ;; `cl-defun' - `cl-macs.el:372', and the arglist machinery under
    ;; it, `cl-macs.el:568' (`cl--do-arglist')
    ;;----------------------------------------------------------------

    (define (%cl-normalize-args args)
      ;; `cl--transform-lambda''s "(. X) to (&rest X)" conversion and
      ;; its symbol-arglist arm.
      (cond ((symbol? args) (list '&rest args))
            ((list? args) args)
            (else
             (let loop ((l args) (acc '()))
               (if (pair? l)
                   (loop (cdr l) (cons (car l) acc))
                   (append (reverse acc) (list '&rest l)))))))

    (define (%cl-split-arglist args)
      ;; Walk ARGS into its sections. Answers
      ;; (values REQUIRED OPTIONALS REST-VAR KEYS ALLOW? AUX), where
      ;; REQUIRED/OPTIONALS/AUX are spec datums and KEYS are key specs.
      (let loop ((l args)
                 (required '()) (optional '()) (rest #f) (keys 't)
                 (allow #f) (aux '()) (mode 'required))
        (cond
         ((null? l)
          (values (reverse required) (reverse optional) rest
                  ;; Emacs's `keys' sentinel: `t' means no `&key' was
                  ;; seen; `()' means one with no key specs
                  ;; (`cl-macs.el:674').
                  (if (eq? keys 't) 't (reverse keys))
                  allow (reverse aux)))
         ((eq? (car l) '&optional)
          (loop (cdr l) required optional rest keys allow aux 'optional))
         ((memq (car l) '(&rest &body))
          (let ((var (if (pair? (cdr l)) (cadr l) #f)))
            (unless (symbol? var)
              (error "Invalid argument name: ~a" var))
            (loop (cddr l) required optional var keys allow aux 'rest)))
         ((eq? (car l) '&key)
          (loop (cdr l) required optional rest '() allow aux 'key))
         ((eq? (car l) '&allow-other-keys)
          (loop (cdr l) required optional rest keys #t aux 'allow))
         ((eq? (car l) '&aux)
          (loop (cdr l) required optional rest keys allow aux 'aux))
         ((eq? (car l) '&environment)
          (error "&environment used incorrectly"))
         ((eq? (car l) '&whole)
          (error "&whole not currently implemented"))
         (else
          (let ((spec (car l)))
            (case mode
              ((required)
               (unless (symbol? spec)
                 (error "Destructuring arguments are not carried: ~a" spec))
               (loop (cdr l) (cons spec required) optional rest keys allow aux mode))
              ((optional)
               (loop (cdr l) required (cons spec optional) rest keys allow aux mode))
              ((key)
               (loop (cdr l) required optional rest (cons spec keys) allow aux mode))
              ((aux)
               (loop (cdr l) required optional rest keys allow (cons spec aux) mode))
              (else
               (error "Invalid argument name: ~a" spec))))))))

    (define (%cl-spec-parts spec)
      ;; An optional/key/aux spec: `var' or `(var [init [svar]])'.
      ;; Answers (values VAR INIT SVAR), with #f for the absent ones.
      (cond ((symbol? spec) (values spec #f #f))
            ((pair? spec)
             (values (car spec)
                     (if (pair? (cdr spec)) (cadr spec) #f)
                     (if (pair? (cddr spec)) (car (cddr spec)) #f)))
            (else (error "Invalid argument name: ~a" spec))))

    (define (%cl-key-parts spec)
      ;; A `&key' spec: `var', `(var ...)' or `((KEYWORD var) ...)'.
      ;; Answers (values KEYWORD VAR INIT SVAR); KEYWORD is derived from
      ;; VAR's name with a leading underscore stripped
      ;; (`cl-macs.el:660').
      (let-values (((var init svar) (%cl-spec-parts spec)))
        (cond ((and (pair? var) (symbol? (car var)) (pair? (cdr var)))
               (values (car var) (cadr var) init svar))
              ((symbol? var)
               (let* ((name (symbol->string var))
                      (name (if (and (> (string-length name) 0)
                                     (char=? (string-ref name 0) #\_))
                                (substring name 1)
                                name)))
                 (values (string->symbol (string-append ":" name))
                         var init svar)))
              (else (error "Invalid argument name: ~a" spec)))))

    (define (%cl-defun-expand name args body)
      ;; The datum of the `define' `(cl-defun NAME ARGS . BODY)'
      ;; expands to. `cl-macs.el:270' (`cl--transform-lambda') with the
      ;; simple-argument optimisation applied: the required arguments
      ;; are plain lambda parameters here, and everything else is
      ;; bound from a rest parameter by `cl--do-arglist''s algorithm.
      (let-values (((doc body) (%cl-parse-body body)))
        (let-values (((required optional rest keys allow aux)
                      (%cl-split-arglist (%cl-normalize-args args))))
          (unless (symbol? name)
            (error "cl-defun: NAME must be a symbol: ~a" name))
          (let* ((needs-rest (or rest (pair? optional) (not (eq? keys 't))))
                 (rest-param (and needs-rest (or rest (gensym "cl-rest"))))
                 (vars '())          ; bindings, in let* order, reversed
                 (checks '())        ; body-level check forms, reversed
                 (seen-keys '()))
            (define (bind var expr)
              (set! vars (cons (list var expr) vars)))
            (define (check form)
              (set! checks (cons form checks)))
            ;; Optional arguments (`cl-macs.el:624'): each pops the rest
            ;; list when it is non-empty, otherwise takes its default;
            ;; the shadowing let* binding advances the rest list.
            (for-each
             (lambda (spec)
               (let-values (((var init svar) (%cl-spec-parts spec)))
                 (unless (symbol? var)
                   (error "Destructuring arguments are not carried: ~a" var))
                 (when svar (bind (%cl-var svar)
                                  (list 'if (list 'pair? (%cl-var rest-param))
                                        #t #f)))
                 (bind (%cl-var var)
                       (list 'if (list 'pair? (%cl-var rest-param))
                             (list 'car (%cl-var rest-param))
                             (if init (%cl-user init) #f)))
                 (bind (%cl-var rest-param)
                       (list 'if (list 'pair? (%cl-var rest-param))
                             (list 'cdr (%cl-var rest-param))
                             (%cl-var rest-param)))))
             optional)
            ;; `&rest' names what the optionals left (`cl-macs.el:641'):
            ;; when the &rest variable *is* the rest parameter and the
            ;; last shadow, it needs no binding of its own.
            ;; `&key' (`cl-macs.el:650'): each looks its keyword up in
            ;; the remaining rest list (`plist-member', which for a
            ;; proper plist is `memq').
            (when (list? keys)          ; `t' is the no-&key sentinel
              (for-each
               (lambda (spec)
                 (let-values (((karg varg init svar) (%cl-key-parts spec)))
                 (let ((tmp (gensym "cl-key")))
                   (bind tmp (list 'cl--plist-member (%cl-var rest-param)
                                   (list 'quote karg)))
                   (when svar
                     (bind (%cl-var svar)
                           (list 'if (list '%cl-non-nil? tmp) #t #f)))
                   (bind (%cl-var varg)
                         (list 'if (list '%cl-non-nil? tmp)
                               ;; Emacs's `(car (cdr look))' answers
                               ;; nil for a key with no value; `car'
                               ;; of the empty list is an error here.
                               (list 'if (list 'pair? (list 'cdr tmp))
                                     (list 'car (list 'cdr tmp))
                                     #f)
                               (if init (%cl-user init) #f))))
                   (set! seen-keys (cons karg seen-keys))))
               keys))
            ;; `&aux' (`cl-macs.el:695'), bound after everything else.
            (for-each
             (lambda (spec)
               (let-values (((var init svar) (%cl-spec-parts spec)))
                 (unless (symbol? var)
                   (error "Destructuring arguments are not carried: ~a" var))
                 (bind (%cl-var var) (if init (%cl-user init) #f))))
             aux)
            ;; Too many arguments (`cl-macs.el:644'): only when neither
            ;; `&rest' nor `&key' can consume them.
            (when (and needs-rest (not rest) (eq? keys 't))
              (check (list 'if (list 'pair? (%cl-var rest-param))
                           (list 'error "Wrong number of arguments")
                           #f)))
            ;; Unknown keywords (`cl-macs.el:671'): Emacs's `while' over
            ;; the remaining rest list, turning into a named `let' here.
            ;; `pairs?' test: `var' is a plist, and the C's `while var'
            ;; is false for nil only - the empty list is true in
            ;; Scheme, so `(pair? var)' is the `!NILP' test.
            (cond
             ((and (pair? keys) (not allow))
              (let ((known (reverse seen-keys))
                    (loop (gensym "cl-loop"))
                    (kv (gensym "cl-keys")))
                (check
                 (list 'let loop
                       (list (list kv (%cl-var rest-param)))
                       (list 'when
                             (list 'pair? kv)
                             (list 'cond
                                   (list (list 'memq
                                               (list 'car kv)
                                               (list 'quote
                                                     (append known
                                                             '(:allow-other-keys))))
                                         (list 'unless
                                               (list 'pair? (list 'cdr kv))
                                               (list 'error
                                                     "Missing argument for ~a"
                                                     (list 'car kv)))
                                         (list loop (list 'cdr (list 'cdr kv))))
                                   (list (list 'let
                                               (list (list 'm
                                                           (list 'memq
                                                                 (list 'quote ':allow-other-keys)
                                                                 (%cl-var rest-param))))
                                               (list 'and
                                                     'm
                                                     (list 'pair? (list 'cdr 'm))
                                                     (list 'car (list 'cdr 'm))))
                                         #f)
                                   (list 'else
                                         (list 'error
                                               "Keyword argument ~s not one of ~a"
                                               (list 'car kv)
                                               (list 'quote known)))))))))
             ;; A `&key' with no keys at all (`cl-macs.el:678'): Emacs
             ;; errors on the first remaining argument.
             ((and needs-rest (null? keys) (not allow))
              (check
               (list 'when (list 'pair? (%cl-var rest-param))
                     (list 'error "Keyword argument ~s not one of ~a"
                           (list 'car (%cl-var rest-param))
                           ''())))))
            (let* ((params (if rest-param
                               (cons (%cl-user name)
                                     (append (map %cl-user required)
                                             (%cl-var rest-param)))
                               (cons (%cl-user name)
                                     (map %cl-user required))))
                   (inner (%cl-block-form name (map %cl-user body)))
                   (body-form
                    (if (null? vars)
                        (if (null? checks)
                            inner
                            (cons 'begin (append (reverse checks) (list inner))))
                        (list 'let*
                              (reverse vars)
                              (cons 'begin (append (reverse checks) (list inner)))))))
              (if doc
                  (list 'define params doc body-form)
                  (list 'define params body-form)))))))

    (define-syntax cl-defun
      (lambda (stx)
        (syntax-case stx ()
          ((_ name args . body)
           (%cl-emit stx (syntax let)
                     (%cl-defun-expand (syntax->datum #'name)
                                       (syntax->datum #'args)
                                       (syntax->datum #'body)))))))

    ;;----------------------------------------------------------------
    ;; `cl-flet' and `cl-flet*' - `cl-macs.el:2074', `:2137'
    ;;----------------------------------------------------------------

    (define (%cl-flet-binding binding)
      ;; One `cl-flet' binding `(FUNC EXP)', `(FUNC)' or
      ;; `(FUNC ARGLIST BODY...)'. Answers the let binding datum.
      (let* ((name (car binding))
             (defn (cdr binding)))
        (cond ((null? defn)
               (list (%cl-user name) #f))
              ((null? (cdr defn))
               ;; `(FUNC EXP)': the value of EXP is the function.
               (list (%cl-user name) (%cl-user (car defn))))
              (else
               (let ((arglist (car defn))
                     (fbody (cdr defn)))
                 (list (%cl-user name)
                       (list 'lambda
                             (%cl-user-args arglist)
                             (%cl-block-form name (map %cl-user fbody)))))))))

    (define (%cl-user-args arglist)
      ;; The caller's arglist as lambda parameters: plain symbols, with
      ;; a dotted tail allowed. Anything else is Emacs's `&optional' or
      ;; destructuring, which a Scheme lambda cannot spell.
      (let loop ((l arglist) (acc '()))
        (cond ((null? l) (reverse acc))
              ((pair? l)
               (let ((a (car l)))
                 (unless (symbol? a)
                   (error "cl-flet: complex arglists are not carried: ~a"
                          arglist))
                 (loop (cdr l) (cons (%cl-user a) acc))))
              ((symbol? l) (reverse (cons (%cl-user l) acc)))
              (else (error "cl-flet: complex arglists are not carried: ~a"
                           arglist)))))

    (define (%cl-flet-expand bindings body)
      (let-values (((doc body) (%cl-parse-body body)))
        (list 'let
              (map %cl-flet-binding bindings)
              (cons 'begin (if (null? body) (list #f) (map %cl-user body))))))

    (define-syntax cl-flet
      (lambda (stx)
        (syntax-case stx ()
          ((_ bindings . body)
           (%cl-emit stx (syntax let)
                     (%cl-flet-expand (syntax->datum #'bindings)
                                      (syntax->datum #'body)))))))

    (define-syntax cl-flet*
      (lambda (stx)
        (syntax-case stx ()
          ((_ bindings . body)
           (let ((bindings (syntax->datum #'bindings))
                 (body (syntax->datum #'body)))
             (if (null? bindings)
                 (%cl-emit stx (syntax begin)
                           (%cl-begin (map %cl-user body)))
                 ;; Emacs expands to nested `cl-flet's
                 ;; (`cl-macs.el:2150').
                 (%cl-emit stx (syntax let)
                           (let loop ((bs bindings))
                             (if (null? (cdr bs))
                                 (%cl-flet-expand bs body)
                                 (list 'let
                                       (list (%cl-flet-binding (car bs)))
                                       (loop (cdr bs))))))))))))

    ;;----------------------------------------------------------------
    ;; Blocks and exits - `cl-macs.el:899', `:919', `:926'
    ;;----------------------------------------------------------------

    (define-syntax cl-block
      (lambda (stx)
        (syntax-case stx ()
          ((_ name . body)
           (let ((name (syntax->datum #'name))
                 (body (syntax->datum #'body)))
             (unless (symbol? name)
               (error "cl-block: NAME must be a symbol: ~a" name))
             (%cl-emit stx (syntax catch)
                       (%cl-block-form name (map %cl-user body))))))))

    (define-syntax cl-return-from
      (lambda (stx)
        (syntax-case stx ()
          ((_ name . result)
           (let ((name (syntax->datum #'name))
                 (result (syntax->datum #'result)))
             (unless (symbol? name)
               (error "cl-return-from: NAME must be a symbol: ~a" name))
             (%cl-emit stx (syntax throw)
                       (list 'throw
                             (list 'quote (%cl-block-tag name))
                             (if (pair? result)
                                 (%cl-user (car result))
                                 #f))))))))

    (define-syntax cl-return
      (lambda (stx)
        (syntax-case stx ()
          ((_ . result)
           (let ((result (syntax->datum #'result)))
             (%cl-emit stx (syntax throw)
                       (list 'throw
                             (list 'quote (%cl-block-tag 'nil))
                             (if (pair? result)
                                 (%cl-user (car result))
                                 #f))))))))

    ;;----------------------------------------------------------------
    ;; `cl-case' - `cl-macs.el:800'
    ;;----------------------------------------------------------------

    (define (%cl-case-expand expr clauses)
      ;; `cl-macs.el:812': a `let' of EXPR and a `cond' whose clauses are
      ;; `memv' tests in the source's order. A KEYLIST of one atom is
      ;; its own list, `t'/`otherwise' is the final clause's catch-all
      ;; (and is an error anywhere else, as the C's macroexpansion
      ;; `error' says), and no matching clause answers nil - written as
      ;; the explicit `else #f', because Scheme's `cond' answers the
      ;; unspecified value. Emacs compares keys with `eql'; `memv' is
      ;; the same for symbols, characters and exact numbers.
      ;;--------------------------------------------------------------
      (let ((tmp (gensym "cl-case")))
        (let loop ((clauses clauses) (forms '()) (seen-else #f))
          (if (null? clauses)
              (list 'let
                    (list (list tmp (%cl-user expr)))
                    (cons 'cond (append (reverse forms)
                                        (list (list 'else #f)))))
              (let* ((c (car clauses))
                     (key (car c))
                     (body (if (pair? (cdr c)) (cdr c) (list #f))))
                (cond
                 (seen-else
                  (error "Misplaced t or `otherwise' clause"))
                 ((memq key '(t otherwise))
                  (loop (cdr clauses)
                        (cons (cons #t (map %cl-user body)) forms)
                        #t))
                 (else
                  (let* ((keys (cond ((pair? key) key)
                                     ((null? key) '())
                                     (else (list key))))
                         (atoms (map (lambda (k)
                                       (if (and (pair? k) (eq? (car k) 'quote))
                                           (cadr k)
                                           k))
                                     keys)))
                    (loop (cdr clauses)
                          (cons (cons (list 'memv tmp
                                            (list 'quote atoms))
                                      (map %cl-user body))
                                forms)
                          #f)))))))))

    (define-syntax cl-case
      (lambda (stx)
        (syntax-case stx ()
          ((_ expr clause ...)
           (%cl-emit stx (syntax let)
                     (%cl-case-expand (syntax->datum #'expr)
                                      (syntax->datum #'(clause ...))))))))

    ;;----------------------------------------------------------------
    ;; `cl-typecase' and `cl-etypecase' - `cl-macs.el:862', `:885'
    ;;----------------------------------------------------------------

    (define (%cl-typecase-expand expr clauses)
      ;; `cl-macs.el:868': a `cond' whose clauses are the source's, in
      ;; order; `otherwise' becomes the `t' test, the ecase flag becomes
      ;; the error, and a body-less clause answers nil - Emacs's
      ;; `(or (cdr c) '(nil))'.
      (let ((tmp (gensym "cl-typecase"))
            (type-list '()))
        (let ((forms
               (map (lambda (c)
                      (let ((type (car c))
                            (body (if (pair? (cdr c)) (cdr c) (list #f))))
                        (append
                         (list
                          (cond ((eq? type 'otherwise) #t)
                                ((eq? type 'cl--ecase-error-flag)
                                 (list 'error
                                       "cl-etypecase failed: ~a, ~a"
                                       tmp
                                       (list 'quote (reverse type-list))))
                                (else
                                 (set! type-list (cons type type-list))
                                 (list 'cl-typep tmp (list 'quote type)))))
                         (map %cl-user body))))
                    clauses)))
          (list 'let
                (list (list tmp (%cl-user expr)))
                ;; Emacs's `cond' answers nil with no match; Scheme's
                ;; answers the unspecified value, which is true, so the
                ;; catch-all is spelled out.
                (cons 'cond (append forms (list (list 'else #f))))))))

    (define-syntax cl-typecase
      (lambda (stx)
        (syntax-case stx ()
          ((_ expr . clauses)
           (%cl-emit stx (syntax let)
                     (%cl-typecase-expand (syntax->datum #'expr)
                                          (syntax->datum #'clauses)))))))

    (define-syntax cl-etypecase
      (lambda (stx)
        (syntax-case stx ()
          ((_ expr . clauses)
           (let ((clauses (syntax->datum #'clauses)))
             (%cl-emit stx (syntax let)
                       (%cl-typecase-expand
                        (syntax->datum #'expr)
                        (append clauses
                                (list (list 'cl--ecase-error-flag))))))))))

    ;;----------------------------------------------------------------
    ;; `cl-assert' - `cl-macs.el:3662', and its signaler,
    ;; cl-preloaded.el:46
    ;;----------------------------------------------------------------

    (define (cl--assertion-failed form . rest)
      ;; GNU Emacs's `cl--assertion-failed' (`cl-preloaded.el:46'):
      ;; `(if string (apply #'error string (append sargs args))
      ;;      (signal 'cl-assertion-failed (list form ...)))'. This tree
      ;; has one error condition, so the `signal' arm renders the
      ;; condition's own message - "Assertion failed" - with the form,
      ;; which is how Emacs's `error-message-string' prints it
      ;; ("Assertion failed: (= 1 2)"). A non-string STRING is the type
      ;; error Emacs's `error' raises. The `debug-on-error' arm is not
      ;; carried: this library sits below the debugger.
      (let ((string (and (pair? rest) (car rest)))
            (sargs (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (args (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                       (caddr rest))))
        (cond ((not (%cl-non-nil? string))
               ;; Emacs signals `cl-assertion-failed' with the data
               ;; `(form . sargs)', and `error-message-string' renders
               ;; it as "Assertion failed: FORM, ARG1, ARG2"; the
               ;; template here spells that out.
               (let ((sargs (if (pair? sargs) sargs '())))
                 (if (pair? sargs)
                     (apply error
                            (string-append
                             "Assertion failed: ~s"
                             (apply string-append
                                    (map (lambda (x) ", ~s") sargs)))
                            form sargs)
                     (error "Assertion failed: ~s" form))))
              ((string? string)
               (apply error string (append (or sargs '()) (or args '()))))
              (else
               (error "Wrong type argument: stringp, ~s" string)))))

    (define-syntax cl-assert
      (lambda (stx)
        (syntax-case stx ()
          ((_ form . rest)
           (let* ((datum (syntax->datum stx))
                  (form (cadr datum))
                  (rest (cddr datum))
                  (show-args (and (pair? rest) (car rest)))
                  (string (and (pair? rest)
                               (pair? (cdr rest))
                               (cadr rest)))
                  (args (and (pair? rest)
                             (pair? (cdr rest))
                             (cddr rest)))
                  (sargs (and show-args
                              (if (pair? form)
                                  (let loop ((l (cdr form)) (acc '()))
                                    (if (null? l)
                                        (reverse acc)
                                        (loop (cdr l)
                                              (if (%cl-const? (car l))
                                                  acc
                                                  (cons (car l) acc)))))
                                  '()))))
             (%cl-emit stx (syntax if)
                       (list 'if
                             (list '%cl-non-nil? (%cl-user form))
                             #f
                             (if (or (%cl-non-nil? string)
                                     (pair? sargs) (pair? args))
                                 (list 'cl--assertion-failed
                                       (list 'quote form)
                                       (if string (%cl-user string) #f)
                                       (cons 'list (map %cl-user (or sargs '())))
                                       (cons 'list (map %cl-user (or args '()))))
                                 (list 'cl--assertion-failed
                                       (list 'quote form))))))))))

    ;;----------------------------------------------------------------
    ;; `cl-do' and `cl-do*' - `cl-macs.el:1812', `:1841', `:1869'
    ;;----------------------------------------------------------------

    (define (%cl-do-expand steps endtest body star)
      ;; `cl--expand-do-loop': bind STEPS, loop BODY until ENDTEST,
      ;; step, then the ENDTEST's result forms. The loop is a named
      ;; `let' whose tail call is the C's `while'.
      (let* ((bindings
              (map (lambda (step)
                     (if (pair? step)
                         (list (%cl-user (car step))
                               (if (pair? (cdr step))
                                   (%cl-user (cadr step))
                                   #f))
                         (list (%cl-user step) #f)))
                   steps))
             (sets
              (let loop ((ss steps) (acc '()))
                (cond ((null? ss) (reverse acc))
                      ((and (pair? (car ss)) (pair? (cddr (car ss))))
                       (loop (cdr ss) (cons (list (car (car ss))
                                                  (car (cddr (car ss))))
                                            acc)))
                      (else (loop (cdr ss) acc)))))
             (set-forms
              (cond ((null? sets) '())
                    ((or star (null? (cdr sets)))
                     (map (lambda (s)
                            (list 'set! (%cl-user (car s)) (%cl-user (cadr s))))
                          sets))
                    (else
                     ;; `cl-psetq': all step forms first, then all
                     ;; assignments (`cl-macs.el:1896').
                     (let ((temps (map (lambda (s) (gensym "cl-step")) sets)))
                       (cons (list 'let
                                   (map (lambda (t s)
                                          (list t (%cl-user (cadr s))))
                                        temps sets)
                                   (cons 'begin
                                         (append
                                          (map (lambda (s t)
                                                 (list 'set! (%cl-user (car s)) t))
                                               sets temps)
                                          (list #f))))
                             '())))))
             (result (%cl-begin (map %cl-user (cdr endtest))))
             (loop-body (append (map %cl-user body) set-forms (list (list 'loop))))
             (form (list 'let 'loop '()
                         (list 'if (list '%cl-non-nil? (%cl-user (car endtest)))
                               result
                               (cons 'begin loop-body)))))
        (%cl-block-form
         'nil
         (list (if star
                   (list 'let* bindings form)
                   (list 'let bindings form))))))

    (define-syntax cl-do
      (lambda (stx)
        (syntax-case stx ()
          ((_ steps endtest . body)
           (%cl-emit stx (syntax catch)
                     (%cl-do-expand (syntax->datum #'steps)
                                    (syntax->datum #'endtest)
                                    (syntax->datum #'body)
                                    #f))))))

    (define-syntax cl-do*
      (lambda (stx)
        (syntax-case stx ()
          ((_ steps endtest . body)
           (%cl-emit stx (syntax catch)
                     (%cl-do-expand (syntax->datum #'steps)
                                    (syntax->datum #'endtest)
                                    (syntax->datum #'body)
                                    #t))))))

    ;;----------------------------------------------------------------
    ;; `cl-psetq' - `cl-macs.el:2004' (via `cl-psetf')
    ;;----------------------------------------------------------------

    (define-syntax cl-psetq
      (lambda (stx)
        (syntax-case stx ()
          ((_ . args)
           (let ((args (syntax->datum #'args)))
             (unless (even? (length args))
               (error "cl-psetq: odd number of arguments"))
             (let loop ((as args) (temps '()) (sets '()))
               (if (null? as)
                   (%cl-emit stx (syntax let)
                             (list 'let (reverse temps)
                                   (cons 'begin (append (reverse sets) (list #f)))))
                   (let ((tmp (gensym "cl-psetq")))
                     (loop (cddr as)
                           (cons (list tmp (%cl-user (cadr as))) temps)
                           (cons (list 'set! (%cl-user (car as)) tmp) sets))))))))))

    ;;----------------------------------------------------------------
    ;; `cl-letf' and `cl-letf*' - `cl-macs.el:2936', `:2959'
    ;;----------------------------------------------------------------
    ;;
    ;; **A subset, and the boundary is the place expander.** Emacs runs
    ;; every PLACE through `gv-letplace' (`gv.el'), its generalized-
    ;; variable machinery: any `setf' place works, including
    ;; `(symbol-function F)', `(aref A I)' and buffer positions. This
    ;; port carries the two places the ported Elisp actually uses -
    ;; a variable, and `(get SYMBOL PROPERTY)' - and signals on any
    ;; other, naming it. `(symbol-function F)' would need a function
    ;; cell, which this tree does not have (no obarray); `magit-base''
    ;; one use of it is a named gap for the same reason.
    ;;
    ;; The evaluation order is `cl--letf''s (`cl-macs.el:2876'):
    ;; each `(get ...)` place's subexpressions and value, interleaved
    ;; in binding order, then the saved old values, then the simple
    ;; variables' values (Emacs keeps those in the final `let*', so
    ;; they really are evaluated last), then the sets, then the body.
    ;; The restore is `dynamic-wind''s after thunk - the C's
    ;; `unwind-protect' - so an escape or an error still puts the
    ;; property back.
    ;;
    ;; `(PLACE)' with no value is Emacs's "do not modify this place":
    ;; the value read is the place's own getter, and the set and
    ;; restore both put back what was there.

    (define (%cl-letf-expand bindings body)
      ;; `cl--letf' (`cl-macs.el:2876') over this tree's place engine,
      ;; `(schemacs core gv)`'s `%gv-get`.
      ;;
      ;; BINDINGS is the datum of `((PLACE VALUE) ...)`; BODY is the
      ;; list of user-marked body forms. Emacs's evaluation order is
      ;; Common Lisp's `psetf': each binding's PLACE subexpressions,
      ;; then its VALUE, in binding order; the old values are read
      ;; into temporaries by the innermost `let*`, the assignments run
      ;; at the top of the body, and the after thunk of a
      ;; `dynamic-wind` - Emacs's `unwind-protect` - restores every
      ;; place, even after an error.
      ;;
      ;; A binding with no VALUE is Emacs's "do not modify this
      ;; place": the assignment is skipped and the restore still puts
      ;; the old value back, which is what protects a place a command
      ;; is about to clobber (`winner.el`'s `cl-letf` of a
      ;; minibuffer window's buffer and point).
      ;;
      ;; A simple variable is Emacs's special case - the place *is*
      ;; its getter, so `let*` binds it. A starred name is a parameter
      ;; and `gv-get` would call it; the simple case binds it instead,
      ;; as this macro has always done.
      ;;--------------------------------------------------------------
      (define (build bs simple binds)
        (if (null? bs)
            (let* ((simple (reverse simple))
                   (binds (reverse binds))
                   (sets (let loop ((rest binds) (acc '()))
                           (cond ((null? rest) (reverse acc))
                                 ((list-ref (car rest) 3)
                                  (loop (cdr rest)
                                        (cons ((list-ref (car rest) 2)
                                               (%cl-var (list-ref (car rest) 4)))
                                              acc)))
                                 (else (loop (cdr rest) acc)))))
                   (body-form (%cl-begin (append sets body)))
                   (let-bindings
                    (append
                     (map (lambda (b)
                            (list (%cl-var (list-ref b 0))
                                  (list-ref b 1)))
                          binds)
                     simple)))
              (if (null? binds)
                  (if (null? simple)
                      body-form
                      (list 'let* let-bindings body-form))
                  (list 'let* let-bindings
                        (list 'dynamic-wind
                              (list 'lambda '() #f)
                              (list 'lambda '() body-form)
                              (cons
                               'lambda
                               (cons '()
                                     (map (lambda (b)
                                            ((list-ref b 2)
                                             (%cl-var (list-ref b 0))))
                                          binds)))))))
            (let* ((binding (car bs))
                   (place (car binding))
                   (has-value (pair? (cdr binding)))
                   (value (and has-value (cadr binding))))
              (if (symbol? place)
                  (build (cdr bs)
                         (cons (list (%cl-var place)
                                     (%cl-user (if has-value value place)))
                               simple)
                         binds)
                  (%gv-get
                   place
                   (lambda (getter setter)
                     (let ((vnew (gensym "cl-vnew"))
                           (old (gensym "cl-old")))
                       (list 'let*
                             (list (list (%cl-var vnew)
                                         (%cl-user (if has-value value #f))))
                             (build (cdr bs) simple
                                    (cons (list old getter setter
                                                has-value vnew)
                                          binds))))))))))
      (build bindings '() '()))

    (define-syntax cl-letf
      (lambda (stx)
        (syntax-case stx ()
          ((_ bindings . body)
           (%cl-emit stx (syntax let*)
                     (%cl-letf-expand (syntax->datum #'bindings)
                                      (map %cl-user
                                           (syntax->datum #'body))))))))

    (define-syntax cl-letf*
      (lambda (stx)
        (syntax-case stx ()
          ((_ bindings . body)
           ;; Emacs's `(dolist (binding (reverse bindings)) (setq body
           ;; (list `(cl-letf (,binding) ,@body))))' - nested `cl-letf's,
           ;; innermost first, so a later PLACE sees an earlier one's
           ;; binding.
           (%cl-emit stx (syntax let*)
                     (let loop ((bs (reverse (syntax->datum #'bindings)))
                                (body (map %cl-user
                                           (syntax->datum #'body))))
                       (if (null? bs)
                           (%cl-begin body)
                           ;; BODY stays a *list* of body forms; the
                           ;; expansion of this binding is a single
                           ;; form, wrapped back into a one-element
                           ;; list for the next, outer binding.
                           (loop (cdr bs)
                                 (list (%cl-letf-expand
                                        (list (car bs))
                                        body))))))))))

    ;;----------------------------------------------------------------
    ;; `cl-typep' - `cl-macs.el:3579' (a `define-inline' in the C)
    ;;----------------------------------------------------------------

    (define %cl-type-predicates
      ;; The built-in predicates `cl-typep' resolves a type symbol to.
      ;; Emacs reaches them through the function obarray (`NAMEp',
      ;; `NAME-p', then `NAME'); this tree has no obarray, so the
      ;; answer is a table. A class symbol is handled by the
      ;; `cl-deftype-satisfies' property `defclass' registers.
      (list (cons 'symbol symbol?)
            (cons 'character char?)
            (cons 'string string?)
            (cons 'integer integer?)
            (cons 'float inexact?)
            (cons 'number number?)
            (cons 'list (lambda (v) (or (null? v) (pair? v))))
            (cons 'cons pair?)
            (cons 'null null?)
            (cons 'atom (lambda (v) (not (pair? v))))
            (cons 'vector vector?)
            (cons 'array (lambda (v) (or (array? v) (vector? v) (string? v))))
            (cons 'sequence (lambda (v)
                              (or (null? v) (pair? v) (vector? v) (string? v))))
            (cons 'function procedure?)
            (cons 'boolean (lambda (v) (or (eq? v #t) (eq? v #f))))))

    (define (%cl-typep-simple val type)
      (let ((cell (assq type %cl-type-predicates)))
        (if cell
            (if ((cdr cell) val) #t #f)
            (error "Unknown type: ~s" type))))

    (define (%cl-typep-and val types)
      (if (null? types)
          #t
          (and (cl-typep val (car types))
               (%cl-typep-and val (cdr types)))))

    (define (%cl-typep-or val types)
      (if (null? types)
          #f
          (or (cl-typep val (car types))
              (%cl-typep-or val (cdr types)))))

    (define (cl-typep val type)
      ;; GNU Emacs's `cl-typep' (`cl-macs.el:3579'): "Return t if VAL is
      ;; of type TYPE, nil otherwise."
      (cond
       ((symbol? type)
        (let ((satisfies (get type 'cl-deftype-satisfies)))
          (cond (satisfies
                 (if (procedure? satisfies)
                     (if (satisfies val) #t #f)
                     (error "cl-typep: not a procedure: ~s" satisfies)))
                ((get type 'cl-deftype-handler)
                 (cl-typep val ((get type 'cl-deftype-handler))))
                ((eq? type 'nil) #f)
                ((eq? type 't) #t)
                (else (%cl-typep-simple val type)))))
       ((pair? type)
        (let ((head (car type)))
          (cond ((eq? head 'not)
                 (if (cl-typep val (cadr type)) #f #t))
                ((eq? head 'and)
                 (%cl-typep-and val (cdr type)))
                ((eq? head 'or)
                 (%cl-typep-or val (cdr type)))
                ((eq? head 'eql)
                 (if (eqv? val (cadr type)) #t #f))
                ((eq? head 'member)
                 (if (memv val (cdr type)) #t #f))
                ((eq? head 'satisfies)
                 (if ((cadr type) val) #t #f))
                (else (error "Bad type spec: ~s" type)))))
       (else (error "Bad type spec: ~s" type))))
    ;;----------------------------------------------------------------
    ;; `cl-loop' - `cl-macs.el:937'
    ;;----------------------------------------------------------------
    ;;
    ;; A subset, as `cl-lib' is: the clauses `named', `initially',
    ;; `finally' (and `finally return'), `for'/'as' with `from'/`to'/
    ;; `by', `in'/'on', `=', `across', `repeat', `with', `while',
    ;; `until', `always', `never', `thereis', `if'/'when'/'unless'
    ;; (with `else' and `it'), `do', `return', and the accumulators
    ;; `collect', `append'/'nconc', `sum', `count', `maximize'/
    ;; `minimize' (and `into').  Not carried: `for ... being' of
    ;; symbols/overlays/intervals/keymaps/frames/windows, hash-table
    ;; iteration, `in-ref'/`across-ref', `concat'/`vconcat' and the
    ;; advertised extension handlers.  `build-ands' is not carried:
    ;; the condition is the `and' of every clause's test expression in
    ;; source order, which is the same semantics the C's optimiser
    ;; preserves.
    ;;
    ;; The clauses are parsed at expansion time, as the C macro does,
    ;; into a datum with user code marked by `%cl-user' and generated
    ;; symbols resolved at the call site's context through `%cl-emit'.

    (define (%cl-loop-unused-var? sym)
      (and (symbol? sym)
           (let ((s (symbol->string sym)))
             (and (> (string-length s) 0)
                  (char=? (string-ref s 0) #\_)))))

    (define (%cl-loop-expr-contains? x y)
      ;; `cl--expr-contains' (`cl-macs.el:138'): count Y inside X,
      ;; skipping quoted forms.  X may be a `%cl-user' marker.
      (cond ((%cl-user? x)
             (%cl-loop-expr-contains? (cdr x) y))
            ((equal? x y) 1)
            ((and (pair? x) (not (memq (car x) '(quote function))))
             (let loop ((l x) (sum 0))
               (if (pair? l)
                   (loop (cdr l)
                         (+ sum (or (%cl-loop-expr-contains? (car l) y) 0)))
                   sum)))
            (else #f)))

    (define (%cl-loop-every? pred l)
      (or (null? l)
          (and (pred (car l)) (%cl-loop-every? pred (cdr l)))))

    (define (%cl-loop-drop-last x)
      (let loop ((l x) (acc '()))
        (if (pair? (cdr l))
            (loop (cdr l) (cons (car l) acc))
            (reverse acc))))

    (define (%cl-loop-compute-form? x)
      ;; The C's computation wrapper `(progn FORMS... t)', emitted as
      ;; `(begin FORMS... #t)`.
      (and (pair? x)
           (eq? (car x) 'begin)
           (pair? (cdr x))
           (let loop ((l x))
             (if (pair? (cdr l))
                 (loop (cdr l))
                 (eq? (car l) #t)))))

    (define (%cl-loop-expand loop-args)
      (let ((loop-name 'nil)
            (bindings '())
            (body '())
            (conditions '())
            (steps '())
            (result #f)
            (result-explicit #f)
            (result-var #f)
            (finish-flag #f)
            (accum-var #f)
            (accum-vars '())
            (initially '())
            (finally '())
            (first-flag #f)
            (temps '())
            (rest (append loop-args '(cl-end-loop))))
        (define (make-temp)
          (let ((t (gensym "--cl-var--")))
            (set! temps (cons t temps))
            t))
        (define (vref v)
          ;; A variable reference in generated code: a user symbol keeps
          ;; the call site's context, a generated one the library's.
          (cond ((%cl-user? v) v)
                ((memq v temps) v)
                (else (%cl-user v))))
        (define (peek) (if (pair? rest) (car rest) #f))
        (define (pop!)
          (if (pair? rest)
              (let ((x (car rest))) (set! rest (cdr rest)) x)
              (error "Malformed `cl-loop' macro")))
        (define (pop2!)
          ;; `cl--pop2': the second element, consuming the keyword and
          ;; its argument.
          (let ((x (if (and (pair? rest) (pair? (cdr rest)))
                       (cadr rest)
                       #f)))
            (set! rest (if (and (pair? rest) (pair? (cdr rest)))
                           (cddr rest)
                           '()))
            x))
        (define (add-body! form) (set! body (cons form body)))
        (define (add-condition! form)
          (set! conditions (cons form conditions))
          (add-body! form))
        (define (add-step! form) (set! steps (cons form steps)))
        (define (add-binding-group! group)
          (set! bindings (cons group bindings)))
        (define (compute-form forms)
          ;; The C's `(progn FORMS... t)' computation wrapper.
          (cons 'begin (append forms (list #t))))
        (define (and-list exprs)
          (cond ((null? exprs) #t)
                ((null? (cdr exprs)) (car exprs))
                (else (cons 'and exprs))))
        (define (set!-forms specs)
          ;; SPECS in source order; assignments return nil.
          (if (null? specs)
              #f
              (cons 'begin
                    (append (map (lambda (s)
                                   (list 'set! (vref (car s)) (cadr s)))
                                 specs)
                            (list #f)))))
        (define (loop-let-form specs body-forms par)
          ;; `cl--loop-let' (`cl-macs.el:1710') for the binding shapes
          ;; this expander builds: simple variables only.
          (let ((new '()))
            (for-each
             (lambda (spec)
               (let* ((var (if (pair? spec) (car spec) spec))
                      (init (if (pair? spec)
                                (if (pair? (cdr spec)) (cadr spec) #f)
                                #f))
                      (raw (if (%cl-user? var) (cdr var) var)))
                 (cond
                  ((and (symbol? var) (not (%cl-user? var)))
                   ;; A generated variable or a bare symbol.
                   (set! new (cons (list var init) new)))
                  ((symbol? raw)
                   (let ((bound (if (%cl-loop-unused-var? raw)
                                    (make-temp)
                                    var)))
                     (set! new (cons (list bound init) new))))
                  (else
                   (error "cl-loop: destructuring is not carried: ~a" raw)))))
             specs)
            (set! new (reverse new))
            (cond
             ((eq? body-forms 'setq)
              (if par
                  (let ((ts (map (lambda (s) (make-temp)) new)))
                    (list 'let
                          (map (lambda (t s) (list t (cadr s))) ts new)
                          (set!-forms (map (lambda (s t) (list (car s) t))
                                           new ts))))
                  (set!-forms new)))
             (else
              (cons (if par 'let 'let*)
                    (cons new body-forms))))))
        (define (handle-accum def func)
          ;; `cl--loop-handle-accum' (`cl-macs.el:1760').  DEF is the
          ;; initial value's datum; FUNC is the result transform (a
          ;; symbol) or #f.
          (if (eq? (peek) 'into)
              (let ((var (pop2!)))
                (unless (memq var accum-vars)
                  (add-binding-group! (list (list (vref var) def)))
                  (set! accum-vars (cons var accum-vars)))
                var)
              (if accum-var
                  accum-var
                  (let ((var (make-temp)))
                    (set! accum-var var)
                    (add-binding-group! (list (list var def)))
                    (set! result (if func (list func var) var))
                    var))))
        (define (parse-clause!)
          (let ((word (pop!)))
            (cond
             ((eq? word 'named)
              (set! loop-name (pop!)))

             ((eq? word 'initially)
              (if (memq (peek) '(do doing)) (pop!))
              (unless (pair? (peek))
                (error "Syntax error on `initially' clause"))
              (while (pair? (peek))
                (set! initially (cons (%cl-user (pop!)) initially))))

             ((eq? word 'finally)
              (if (eq? (peek) 'return)
                  (let ((r (pop2!)))
                    (set! result-explicit (if r (%cl-user r) #f)))
                  (begin
                    (if (memq (peek) '(do doing)) (pop!))
                    (unless (pair? (peek))
                      (error "Syntax error on `finally' clause"))
                    (if (and (pair? (peek))
                             (eq? (car (car rest)) 'return)
                             (eq? loop-name 'nil))
                        (let ((clause (pop!)))
                          (set! result-explicit
                                (if (pair? (cdr clause))
                                    (%cl-user (cadr clause))
                                    #f)))
                        (while (pair? (peek))
                          (set! finally
                                (cons (%cl-user (pop!)) finally)))))))

             ((memq word '(for as))
              ;; `cl-macs.el:1284'.
              (let ((loop-for-bindings '())
                    (loop-for-sets '())
                    (loop-for-steps '())
                    (ands #f))
                (let subclause ()
                  (let* ((var (pop!))
                         (w (pop!))
                         (w (if (eq? w 'being) (pop!) w))
                         (w (if (memq w '(the each)) (pop!) w)))
                    (cond
                     ((memq w
                            '(from downfrom upfrom to downto upto
                              above below by))
                      ;; `cl-macs.el:1302'.  Put W back and read the
                      ;; arithmetic parts in their optional order.
                      (set! rest (cons w rest))
                      (when (memq (peek) '(downto above))
                        (error "Must specify `from' value for downward cl-loop"))
                      (let* ((third (if (and (pair? rest)
                                             (pair? (cdr rest))
                                             (pair? (cddr rest)))
                                        (car (cddr rest))
                                        #f))
                             (down (or (eq? (peek) 'downfrom)
                                       (memq third '(downto above))))
                             (excl (or (memq (peek) '(above below))
                                       (memq third '(above below))))
                             (start (and (memq (peek)
                                               '(from upfrom downfrom))
                                         (pop2!)))
                             (end (and (memq (peek)
                                             '(to upto downto above below))
                                       (pop2!)))
                             (step (and (eq? (peek) 'by) (pop2!)))
                             (end-var (and end (not (%cl-const? end))
                                           (make-temp)))
                             (step-var (and step (not (%cl-const? step))
                                            (make-temp))))
                        (when (and step (number? step) (<= step 0))
                          (error "Loop `by' value is not positive: ~a" step))
                        (set! loop-for-bindings
                              (cons (list (vref var)
                                          (if start (%cl-user start) 0))
                                    loop-for-bindings))
                        (when end-var
                          (set! loop-for-bindings
                                (cons (list end-var (%cl-user end))
                                      loop-for-bindings)))
                        (when step-var
                          (set! loop-for-bindings
                                (cons (list step-var (%cl-user step))
                                      loop-for-bindings)))
                        (when end
                          (add-condition!
                           (list (if down (if excl '> '>=)
                                     (if excl '< '<=))
                                 (vref var)
                                 (if end-var end-var (%cl-user end)))))
                        (set! loop-for-steps
                              (cons (list (vref var)
                                          (list (if down '- '+)
                                                (vref var)
                                                (if step-var step-var
                                                    (if step (%cl-user step) 1))))
                                    loop-for-steps))))

                     ((memq w '(in in-ref on))
                      ;; `cl-macs.el:1332'.
                      (let* ((on (eq? w 'on))
                             (temp (if (and on (symbol? var))
                                       var
                                       (make-temp)))
                             (list-expr (%cl-user (pop!))))
                        (set! loop-for-bindings
                              (cons (list (vref temp) list-expr)
                                    loop-for-bindings))
                        (add-condition! (list 'pair? (vref temp)))
                        (if (eq? w 'in-ref)
                            (error "cl-loop: `in-ref' is not carried")
                            (unless (eq? temp var)
                              (set! loop-for-bindings
                                    (cons (list (vref var) #f)
                                          loop-for-bindings))
                              (set! loop-for-sets
                                    (cons (list (vref var)
                                                (if on
                                                    (vref temp)
                                                    (list 'car (vref temp))))
                                          loop-for-sets))))
                        (set! loop-for-steps
                              (cons (list (vref temp)
                                          (if (eq? (peek) 'by)
                                              (let ((step (pop2!)))
                                                (list (%cl-user step)
                                                      (vref temp)))
                                              (list 'cdr (vref temp))))
                                    loop-for-steps))))

                     ((eq? w '=)
                      ;; `cl-macs.el:1360'.
                      (let* ((start (pop!))
                             (then (if (eq? (peek) 'then)
                                       (pop2!)
                                       start))
                             (first (if first-flag
                                        first-flag
                                        (begin (set! first-flag (make-temp))
                                               first-flag))))
                        (set! loop-for-bindings
                              (cons (list (vref var) #f)
                                    loop-for-bindings))
                        (if (or ands (eq? (peek) 'and))
                            (begin
                              (set! loop-for-sets
                                    (cons (list (vref var)
                                                (list 'if first
                                                      (%cl-user start)
                                                      (vref var)))
                                          loop-for-sets))
                              (set! loop-for-steps
                                    (cons (list (vref var)
                                                (list 'if
                                                      (and-list
                                                       (reverse conditions))
                                                      (%cl-user then)
                                                      (vref var)))
                                          loop-for-steps)))
                            (set! loop-for-sets
                                  (cons (list (vref var)
                                              (if (equal? start then)
                                                  (%cl-user then)
                                                  (list 'if first
                                                        (%cl-user start)
                                                        (%cl-user then))))
                                        loop-for-sets)))))

                     ((memq w '(across across-ref))
                      ;; `cl-macs.el:1385'.
                      (let ((temp-vec (make-temp))
                            (temp-idx (make-temp)))
                        (set! loop-for-bindings
                              (cons (list temp-vec (%cl-user (pop!)))
                                    loop-for-bindings))
                        (set! loop-for-bindings
                              (cons (list temp-idx -1)
                                    loop-for-bindings))
                        (add-body!
                         (list 'begin
                               (list 'set! temp-idx
                                     (list '+ temp-idx 1))
                               temp-idx))
                        (add-condition!
                         (list '< temp-idx (list '%length temp-vec)))
                        (if (eq? w 'across-ref)
                            (error "cl-loop: `across-ref' is not carried")
                            (begin
                              (set! loop-for-bindings
                                    (cons (list (vref var) #f)
                                          loop-for-bindings))
                              (set! loop-for-sets
                                    (cons (list (vref var)
                                                (list 'vector-ref
                                                      temp-vec temp-idx))
                                          loop-for-sets))))))

                     (else
                      (error "Expected a `for' preposition, found ~a" w)))
                    (if (eq? (peek) 'and)
                        (begin (set! ands #t) (pop!) (subclause))
                        #f)))
                (if ands
                    (add-binding-group! (reverse loop-for-bindings))
                    (for-each (lambda (b)
                                (add-binding-group! (list b)))
                              (reverse loop-for-bindings)))
                (if (pair? loop-for-sets)
                    (add-body!
                     (compute-form
                      (list (loop-let-form (reverse loop-for-sets)
                                           'setq ands)))))
                (if (pair? loop-for-steps)
                    (let ((specs (reverse loop-for-steps)))
                      (add-step!
                       (if ands
                           ;; The C emits `cl-psetq'; the simultaneous
                           ;; assignment is written out with temps, as
                           ;; `cl-do''s expansion does (`cl-macs.el:1896').
                           (let ((ts (map (lambda (s) (make-temp)) specs)))
                             (list 'let
                                   (map (lambda (t s) (list t (cadr s)))
                                        ts specs)
                                   (set!-forms
                                    (map (lambda (s t) (list (car s) t))
                                         specs ts))))
                           (set!-forms specs)))))))

             ((eq? word 'repeat)
              ;; `cl-macs.el:1607'.
              (let ((temp (make-temp)))
                (add-binding-group!
                 (list (list temp (%cl-user (pop!)))))
                (add-body!
                 (list 'begin
                       (list 'set! temp (list '- temp 1))
                       (list '>= temp 0)))))

             ((memq word '(collect collecting))
              ;; `cl-macs.el:1614'.
              (let* ((what (%cl-user (pop!)))
                     (var (handle-accum '(list) 'nreverse)))
                (if (eq? var accum-var)
                    (add-body!
                     (list 'begin
                           (list 'set! (vref var)
                                 (list 'cons what (vref var)))
                           #t))
                    (add-body!
                     (list 'begin
                           (list 'set! (vref var)
                                 (list 'nconc (vref var)
                                       (list 'list what)))
                           #t)))))

             ((memq word '(nconc nconcing append appending))
              ;; `cl-macs.el:1629'.
              (let* ((what (%cl-user (pop!)))
                     (var (handle-accum '(list) 'nreverse)))
                (add-body!
                 (list 'begin
                       (list 'set! (vref var)
                             (if (eq? var accum-var)
                                 (list 'nconc
                                       (list (if (memq word
                                                       '(nconc nconcing))
                                                 'nreverse 'reverse)
                                             what)
                                       (vref var))
                                 (list (if (memq word
                                                 '(nconc nconcing))
                                           'nconc 'append)
                                       (vref var) what)))
                       #t))))

             ((memq word '(sum summing))
              ;; `cl-macs.el:1657'.
              (let* ((what (%cl-user (pop!)))
                     (var (handle-accum 0 #f)))
                (add-body!
                 (list 'begin
                       (list 'set! (vref var)
                             (list '+ (vref var) what))
                       #t))))

             ((memq word '(count counting))
              ;; `cl-macs.el:1663'.
              (let* ((what (%cl-user (pop!)))
                     (var (handle-accum 0 #f)))
                (add-body!
                 (list 'begin
                       (list 'if (list '%cl-non-nil? what)
                             (list 'set! (vref var)
                                   (list '+ (vref var) 1))
                             #f)
                       #t))))

             ((memq word '(minimize minimizing maximize maximizing))
              ;; `cl-macs.el:1670'.
              (let* ((what (pop!))
                     (tmp (make-temp))
                     (var (handle-accum #f #f))
                     (func (if (memq word '(minimize minimizing))
                               'min 'max)))
                (add-body!
                 (compute-form
                  (list (list 'let
                              (list (list tmp (%cl-user what)))
                              (list 'set! (vref var)
                                    (list 'if (vref var)
                                          (list func (vref var) tmp)
                                          tmp))))))))

             ((eq? word 'with)
              ;; `cl-macs.el:1681'.
              (let ((bspecs '()))
                (while (begin
                         (let* ((var (pop!))
                                (init (if (eq? (peek) '=)
                                          (pop2!)
                                          #f)))
                           (set! bspecs
                                 (cons (list (vref var)
                                             (if init (%cl-user init) #f))
                                       bspecs)))
                         (eq? (peek) 'and))
                  (pop!))
                (add-binding-group! (reverse bspecs))))

             ((eq? word 'while)
              ;; `cl-macs.el:1689'.
              (add-body!
               (list '%cl-non-nil? (%cl-user (pop!)))))

             ((eq? word 'until)
              ;; `cl-macs.el:1692'.
              (add-body!
               (list 'not (list '%cl-non-nil? (%cl-user (pop!))))))

             ((eq? word 'always)
              ;; `cl-macs.el:1695'.
              (unless finish-flag (set! finish-flag (make-temp)))
              (let ((e (%cl-user (pop!))))
                (add-body!
                 (list 'begin
                       (list 'set! finish-flag
                             (list '%cl-non-nil? e))
                       finish-flag)))
              (set! result #t))

             ((eq? word 'never)
              ;; `cl-macs.el:1703'.
              (unless finish-flag (set! finish-flag (make-temp)))
              (let ((e (%cl-user (pop!))))
                (add-body!
                 (list 'begin
                       (list 'set! finish-flag
                             (list 'not (list '%cl-non-nil? e)))
                       finish-flag)))
              (set! result #t))

             ((eq? word 'thereis)
              ;; `cl-macs.el:1711'.
              (unless finish-flag (set! finish-flag (make-temp)))
              (unless result-var (set! result-var (make-temp)))
              (let ((e (%cl-user (pop!))))
                (add-body!
                 (list 'begin
                       (list 'set! result-var e)
                       (list 'set! finish-flag
                             (list 'not (list '%cl-non-nil? result-var)))
                       finish-flag))))

             ((memq word '(if when unless))
              ;; `cl-macs.el:1721'.  The C rebinds `cl--loop-body' to
              ;; parse the then/else subclauses; here `body' is saved
              ;; and restored around each parse.
              (let* ((cond-expr (pop!))
                     (saved-body body)
                     (saved-conditions conditions)
                     (then-entries '())
                     (else-entries '()))
                (set! body '())
                (parse-clause!)
                (set! then-entries (reverse body))
                (set! body saved-body)
                (set! conditions saved-conditions)
                (if (eq? (peek) 'else)
                    (begin
                      (pop!)
                      (set! body '())
                      (parse-clause!)
                      (set! else-entries (reverse body))
                      (set! body saved-body)
                      (set! conditions saved-conditions)))
                (if (eq? (peek) 'end) (pop!))
                (let* ((simple? (and (%cl-loop-every? %cl-loop-compute-form?
                                               then-entries)
                                     (%cl-loop-every? %cl-loop-compute-form?
                                               else-entries)))
                       (then-forms
                        (if simple?
                            (apply append
                                   (map (lambda (e)
                                          (%cl-loop-drop-last (cdr e)))
                                        then-entries))
                            #f))
                       (else-forms
                        (if simple?
                            (apply append
                                   (map (lambda (e)
                                          (%cl-loop-drop-last (cdr e)))
                                        else-entries))
                            #f))
                       (then-x (if simple?
                                   (cons 'begin then-forms)
                                   (and-list then-entries)))
                       (else-x (if simple?
                                   (if (null? else-forms)
                                       #f
                                       (cons 'begin else-forms))
                                   (if (null? else-entries)
                                       #t
                                       (and-list else-entries))))
                       (test-expr (list '%cl-non-nil?
                                        (%cl-user cond-expr)))
                       (form (list 'if test-expr
                                   (if (eq? word 'unless)
                                       else-x then-x)
                                   (if (eq? word 'unless)
                                       then-x else-x))))
                  (when (%cl-loop-expr-contains? form 'it)
                    (set! form
                          (list 'let
                                (list (list (%cl-user 'it)
                                            (%cl-user cond-expr)))
                                (list 'if
                                      (list '%cl-non-nil? (%cl-user 'it))
                                      (if (eq? word 'unless)
                                          else-x then-x)
                                      (if (eq? word 'unless)
                                          then-x else-x)))))
                  (add-body!
                   (if simple?
                       (compute-form (list form))
                       form)))))

             ((memq word '(do doing))
              ;; `cl-macs.el:1745'.
              (unless (pair? (peek))
                (error "Syntax error on `do' clause"))
              (let ((forms '()))
                (while (pair? (peek))
                  (set! forms (cons (%cl-user (pop!)) forms)))
                (add-body! (compute-form (reverse forms)))))

             ((eq? word 'return)
              ;; `cl-macs.el:1753'.
              (unless finish-flag (set! finish-flag (make-temp)))
              (unless result-var (set! result-var (make-temp)))
              (let ((e (%cl-user (pop!))))
                (add-body!
                 (list 'begin
                       (list 'set! result-var e)
                       (list 'set! finish-flag #f)
                       #f))))

             (else
              (error "Expected a cl-loop keyword, found ~a" word)))
            (if (eq? (peek) 'and)
                (begin (pop!) (parse-clause!))
                #f)))
        ;; Parse every clause.
        (while (not (eq? (peek) 'cl-end-loop))
          (parse-clause!))
        ;; Assemble the loop, `cl-macs.el:1035'.
        (when finish-flag
          (add-binding-group! (list (list finish-flag #t))))
        (when first-flag
          (add-binding-group! (list (list first-flag #t)))
          (add-step! (list 'begin (list 'set! first-flag #f) #f)))
        (when result-var
          (add-binding-group! (list (list (vref result-var) #f))))
        (let* ((epilogue (append (reverse finally)
                                 (list (or result-explicit result #f))))
               (cond-expr (and-list (reverse body)))
               (label (gensym "cl-loop"))
               (loop-body (append (reverse steps)
                                  (list (list label))))
               (after-expr
                (if finish-flag
                    (if (and (null? finally)
                             (not result-explicit)
                             (not result))
                        (vref result-var)
                        (list 'if (vref finish-flag)
                              (cons 'begin epilogue)
                              (vref result-var)))
                    (cons 'begin epilogue)))
               (loop-form
                (list 'let label '()
                      (list 'if cond-expr
                            (cons 'begin loop-body)
                            after-expr)))
               (whole loop-form))
          (%cl-block-form
           loop-name
           (list
            (let wrap ((bs bindings) (b (list whole)))
              (if (null? bs)
                  (car b)
                  (if (pair? (cdr (car bs)))
                      (wrap (cdr bs)
                            (list (loop-let-form (car bs) b #t)))
                      (let collect ((r bs) (lets '()))
                        (if (and (pair? r)
                                 (not (pair? (cdr (car r)))))
                            (collect (cdr r)
                                     (cons (car (car r)) lets))
                            (wrap r
                                  (list (loop-let-form lets b #f)))))))))))))

    (define-syntax cl-loop
      (lambda (stx)
        (syntax-case stx ()
          ((_ . args)
           (%cl-emit stx (syntax catch)
                     (%cl-loop-expand (syntax->datum #'args)))))))

    ;;----------------------------------------------------------------
    ;; `cl-defstruct' - `cl-macs.el:3053'
    ;;----------------------------------------------------------------
    ;;
    ;; The `(:type list) :named' shape TRAMP uses: the constructor
    ;; `make-NAME' takes keyword arguments (evaluating a slot default
    ;; only when its keyword is absent), `NAME-p' checks the tag,
    ;; `NAME-SLOT' accesses by `list-ref', a setter is registered with
    ;; `gv' so `(setf (NAME-SLOT x) v)' works, and the metadata is
    ;; kept in `%cl-struct-types' for `cl-struct-slot-info',
    ;; `cl-struct-slot-value', `cl-struct-slot-offset' and
    ;; `cl-struct-sequence-type'.  Not carried: `:type vector' and
    ;; record structs, `:include', `:initial-offset', `:print-function'
    ;; and the `cl-typep' range types.  A `:read-only' slot is accepted
    ;; and still gets a setter (named departure).
    ;;
    ;; The generated definitions are emitted with the call site's
    ;; lexical context (`%cl-user'), because a `define' here creates
    ;; bindings in the library that called the macro.

    (define %cl-struct-absent (gensym "cl-struct-absent"))
    (define %cl-struct-types (make-hash-table))
    ;; ^ NAME symbol -> (NAME TYPE NAMED? SLOT-NAMES).  Emacs keeps
    ;; this in the class object; a hash table keyed by the name symbol
    ;; is this tree's stand-in for `cl--find-class'.

    (define (%cl-register-struct! name type named slots)
      (hashq-set! %cl-struct-types name (list name type named slots))
      name)

    (define (%cl-struct-type name)
      (or (hashq-ref %cl-struct-types name)
          (error "cl-defstruct: unknown struct type: ~a" name)))

    (define (cl-struct-sequence-type struct-type)
      "Return the sequence used to build STRUCT-TYPE.
STRUCT-TYPE is a symbol naming a struct type.  Return values are
either `vector', `list' or nil (and the latter indicates a
`record' struct type."
      ;; `cl-macs.el:3522'.
      (let ((desc (%cl-struct-type struct-type)))
        (list-ref desc 1)))

    (define (cl-struct-slot-info struct-type)
      "Return a list of slot names of struct STRUCT-TYPE.
Each entry is a list (SLOT-NAME . OPTS), where SLOT-NAME is a
slot name symbol and OPTS is a list of slot options given to
`cl-defstruct'.  Dummy slots that represent the struct name and
slots skipped by :initial-offset may appear in the list."
      ;; `cl-macs.el:3533'.  The named list struct's first entry is the
      ;; tag slot, measured in Emacs 31.1.
      (let* ((desc (%cl-struct-type struct-type))
             (named (list-ref desc 2))
             (slots (list-ref desc 3)))
        (append (if named (list (list 'cl-tag-slot #f)) '())
                (map (lambda (s) (list s #f)) slots))))

    (define (cl-struct-slot-offset struct-type slot-name)
      "Return the offset of slot SLOT-NAME in STRUCT-TYPE.
The returned zero-based slot index is relative to the start of
the structure data type and is adjusted for any structure name
and :initial-offset slots.  Signal error if struct STRUCT-TYPE
does not contain SLOT-NAME."
      ;; `cl-macs.el:3560'.
      (let* ((desc (%cl-struct-type struct-type))
             (named (list-ref desc 2))
             (slots (list-ref desc 3)))
        (let loop ((l slots) (i (if named 1 0)))
          (cond ((null? l)
                 (error "cl-struct-unknown-slot: ~a ~a"
                        struct-type slot-name))
                ((eq? (car l) slot-name) i)
                (else (loop (cdr l) (+ i 1)))))))

    (define (cl-struct-slot-value struct-type slot-name inst)
      "Return the value of slot SLOT-NAME in INST of STRUCT-TYPE.
STRUCT-TYPE and SLOT-NAME are symbols.  INST is a structure instance."
      ;; `cl-macs.el:3901'.
      (let ((desc (%cl-struct-type struct-type)))
        (unless (and (pair? inst) (eq? (car inst) struct-type))
          (error "Wrong type argument: ~a ~a" struct-type inst))
        (list-ref inst (cl-struct-slot-offset struct-type slot-name))))

    (define (%cl-struct-slot-set! struct-type slot-name inst value)
      (let ((desc (%cl-struct-type struct-type)))
        (unless (and (pair? inst) (eq? (car inst) struct-type))
          (error "Wrong type argument: ~a ~a" struct-type inst))
        (%cl-struct-list-set! inst
                              (cl-struct-slot-offset struct-type slot-name)
                              value)))

    (define (%cl-struct-list-set! lst index value)
      ;; Set element INDEX of LST in place and answer VALUE.
      (let loop ((l lst) (i index))
        (cond ((= i 0) (set-car! l value))
              ((pair? l) (loop (cdr l) (- i 1)))
              (else (error "cl-struct: slot index out of range: ~a" index))))
      value)

    (gv-define-simple-setter cl-struct-slot-value %cl-struct-slot-set!)
    ;; ^ `(setf (cl-struct-slot-value TYPE SLOT INST) V)'.

    (define (%cl-defstruct-expand struct descs)
      (let* ((name (if (pair? struct) (car struct) struct))
             (opts (if (pair? struct) (cdr struct) '()))
             (type 'record)
             (named #f)
             (conc-name (string-append (symbol->string name) "-"))
             (constructor (string->symbol
                           (string-append "make-" (symbol->string name))))
             (copier (string->symbol
                      (string-append "copy-" (symbol->string name))))
             (predicate (string->symbol
                         (string-append (symbol->string name) "-p")))
             (slots '())
             (defaults '())
             (rest descs))
        (when (and (pair? rest) (string? (car rest)))
          (set! rest (cdr rest)))
        ;; Options, `cl-macs.el:3135'.
        (let loop ((o opts))
          (when (pair? o)
            (let* ((opt (if (pair? (car o)) (caar o) (car o)))
                   (args (if (pair? (car o)) (cdar o) '())))
              (cond ((eq? opt ':type)
                     (set! type (car args))
                     (unless (memq type '(list vector))
                       (error "Invalid :type specifier: ~a" type)))
                    ((eq? opt ':named)
                     (set! named #t))
                    ((eq? opt ':conc-name)
                     (if args
                         (let ((v (car args)))
                           (set! conc-name
                                 (cond ((eq? v 'nil) "")
                                       ((symbol? v) (symbol->string v))
                                       ((string? v) v)
                                       (else ""))))))
                    ((eq? opt ':constructor)
                     (if (and args (car args))
                         (if (eq? (car args) constructor)
                             #f
                             (set! constructor (car args)))
                         (set! constructor #f)))
                    ((eq? opt ':copier)
                     (if args (set! copier (car args))))
                    ((eq? opt ':predicate)
                     (if args (set! predicate (car args))))
                    ((memq opt '(:read-only :noinline :documentation))
                     #f)
                    (else
                     (error "cl-defstruct: structure option not carried: ~a"
                            opt))))
              (loop (cdr o))))
        (unless (memq type '(list vector))
          (error "cl-defstruct: only :type list/vector structs are carried"))
        ;; Slots, `cl-macs.el:3390'.
        (for-each
         (lambda (desc)
           (let* ((slot (if (pair? desc) (car desc) desc))
                  (default (if (pair? desc)
                               (if (pair? (cdr desc)) (cadr desc) #f)
                               #f)))
             (unless (symbol? slot)
               (error "cl-defstruct: bad slot name: ~a" slot))
             (when (memq slot slots)
               (error "Duplicate slots named ~a in ~a" slot name))
             (set! slots (cons slot slots))
             (set! defaults (cons default defaults))))
         rest)
        (set! slots (reverse slots))
        (set! defaults (reverse defaults))
        (let* ((tag-offset (if named 1 0))
               (forms '()))
          (define (slot-index slot)
            (let loop ((l slots) (i 0))
              (if (eq? (car l) slot)
                  (+ tag-offset i)
                  (loop (cdr l) (+ i 1)))))
          ;; Constructor.
          (when constructor
            (let* ((rest-var (gensym "args"))
                   (vars (map (lambda (s) (gensym "arg")) slots))
                   (loop-var (gensym "loop"))
                   (r-var (gensym "r"))
                   (kw-var (gensym "kw"))
                   (v-var (gensym "v"))
                   (val-exprs
                    (map (lambda (v d)
                           (list 'if
                                 (list 'eq? v '%cl-struct-absent)
                                 (if (eq? d #f) #f (%cl-user d))
                                 v))
                         vars defaults))
                   (list-form (if named
                                  (list 'cons
                                        (list 'quote name)
                                        (cons 'list val-exprs))
                                  (cons 'list val-exprs)))
                   (body
                    (list
                     'let*
                     (map (lambda (v) (list v '%cl-struct-absent)) vars)
                     (list
                      'let loop-var (list (list r-var rest-var))
                      (list
                       'if
                       (list 'pair? r-var)
                       (list
                        'let*
                        (list (list kw-var (list 'car r-var))
                              (list v-var
                                    (list 'if
                                          (list 'pair? (list 'cdr r-var))
                                          (list 'cadr r-var)
                                          #f)))
                        (list 'begin
                              (cons 'case
                                    (cons kw-var
                                          (append
                                           (map (lambda (s v)
                                                  (list
                                                   (list
                                                    (string->symbol
                                                     (string-append
                                                      ":"
                                                      (symbol->string s))))
                                                   (list 'set! v v-var)))
                                                slots vars)
                                           (list
                                            (list 'else
                                                  (list 'error
                                                        "Unknown &key argument: ~a"
                                                        kw-var))))))
                              (list loop-var (list 'cddr r-var))))
                       list-form)))))
              (set! forms
                    (cons (list 'define
                                (cons (%cl-user constructor) rest-var)
                                body)
                          forms))))
          ;; Predicate.
          (when (and predicate named)
            (let ((x-var (gensym "x")))
              (set! forms
                    (cons
                     (list 'define
                           (cons (%cl-user predicate) (list x-var))
                           (list 'and
                                 (list 'pair? x-var)
                                 (list 'eq? (list 'car x-var)
                                       (list 'quote name))))
                     forms))))
          ;; Accessors and their setters.
          (for-each
           (lambda (slot)
             (let* ((acc (string->symbol
                          (string-append conc-name (symbol->string slot))))
                    (x-var (gensym "x"))
                    (sx (gensym "sx"))
                    (sv (gensym "sv"))
                    (idx (slot-index slot)))
               (set! forms
                     (cons (list 'define
                                 (cons (%cl-user acc) (list x-var))
                                 (list 'list-ref x-var idx))
                           forms))
               (set! forms
                     (cons (list 'gv-define-simple-setter
                                 (%cl-user acc)
                                 (list 'lambda (list sx sv)
                                       (list '%cl-struct-list-set!
                                             sx idx sv)))
                           forms))))
           slots)
          ;; Copier.
          (when copier
            (let ((x-var (gensym "x")))
              (set! forms
                    (cons (list 'define
                                (cons (%cl-user copier) (list x-var))
                                (list 'copy-sequence x-var))
                          forms))))
          ;; Register the type, and its `cl-typep' predicate.
          (set! forms
                (cons (list '%cl-register-struct!
                            (list 'quote name)
                            (list 'quote type)
                            named
                            (list 'quote slots))
                      forms))
          (when (and predicate named)
            (set! forms
                  (cons (list 'put
                              (list 'quote name)
                              (list 'quote 'cl-deftype-satisfies)
                              (%cl-user predicate))
                        forms)))
          (cons 'begin (reverse forms)))))

    (define-syntax cl-defstruct
      (lambda (stx)
        (syntax-case stx ()
          ((_ struct . descs)
           (%cl-emit stx (syntax catch)
                     (%cl-defstruct-expand (syntax->datum #'struct)
                                           (syntax->datum #'descs)))))))

    )
)
