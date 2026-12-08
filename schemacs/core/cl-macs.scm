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
                syntax syntax-case syntax->datum)
          (only (schemacs symbol-props) get put))

  (export cl-defun cl-flet cl-flet*
          cl-do cl-do* cl-psetq
          cl-block cl-return cl-return-from
          cl-letf cl-letf*
          cl-case cl-typecase cl-etypecase
          cl-assert cl-typep)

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

    (define (%cl-letf-get-place? place)
      (and (pair? place) (eq? (car place) 'get)
           (pair? (cdr place)) (pair? (cddr place))
           (null? (cdddr place))))

    (define (%cl-letf-expand bindings body)
      ;; BINDINGS is the datum of `((PLACE VALUE) ...)'; BODY is the
      ;; list of user-marked body forms. Answers the expansion datum,
      ;; with library identifiers left as plain symbols (they resolve
      ;; in this library) and every user expression marked.
      ;;--------------------------------------------------------------
      (let ((gets '())      ; (ST PT NEW SYMEXPR PROPEXPR NEWEXPR) in order
            (simple '()))   ; (USER-SYM USERVALUE) in order
        (for-each
         (lambda (binding)
           (unless (pair? binding)
             (error "cl-letf: malformed binding ~a" binding))
           (let ((place (car binding))
                 (values-arg (cdr binding)))
             (cond
              ((symbol? place)
               (set! simple
                     (cons (list (%cl-user place)
                                 (%cl-user (if (pair? values-arg)
                                               (car values-arg)
                                               place)))
                           simple)))
              ((%cl-letf-get-place? place)
               (let ((st (gensym "sym")) (pt (gensym "prop"))
                     (nt (gensym "new")))
                 (set! gets
                       (cons (list st pt nt
                                   (%cl-user (cadr place))
                                   (%cl-user (caddr place))
                                   (%cl-user
                                    (if (pair? values-arg)
                                        (car values-arg)
                                        (list 'get
                                              (%cl-user (cadr place))
                                              (%cl-user (caddr place))))))
                             gets))))
              (else
               (error "cl-letf: PLACE is not ported (a variable or `(get SYM PROP)' only): ~a"
                      place)))))
         bindings)
        (set! gets (reverse gets))
        (set! simple (reverse simple))
        ;; Each get-place gets a saved-value name, after the values
        ;; have been evaluated.
        (let* ((olds (map (lambda (g) (gensym "old")) gets))
               (inner-bindings
                (append
                 (map (lambda (g old)
                        (list (%cl-var old)
                              (list 'get (%cl-var (list-ref g 0))
                                    (%cl-var (list-ref g 1)))))
                      gets olds)
                 simple))
               (sets (map (lambda (g)
                            (list 'put (%cl-var (list-ref g 0))
                                  (%cl-var (list-ref g 1))
                                  (%cl-var (list-ref g 2))))
                          gets))
               (restores
                (map (lambda (g old)
                       (list 'put (%cl-var (list-ref g 0))
                             (%cl-var (list-ref g 1))
                             (%cl-var old)))
                     gets olds))
               (inner
                (if (null? gets)
                    (%cl-begin body)
                    (list 'dynamic-wind
                          (list 'lambda '() #f)
                          (cons 'lambda
                                (cons '()
                                      (append sets
                                              (list (%cl-begin body)))))
                          (cons 'lambda (cons '() restores))))))
          ;; The final let* holds the saved values and the simple
          ;; variables; each get-place's subexpressions and value are
          ;; evaluated in nested lets outside it, in binding order.
          (let loop ((gs gets) (result (list 'let* inner-bindings inner)))
            (if (null? gs)
                result
                (loop (cdr gs)
                      (let ((g (car gs)))
                        (list 'let*
                              (list (list (%cl-var (list-ref g 0))
                                          (list-ref g 3))
                                    (list (%cl-var (list-ref g 1))
                                          (list-ref g 4))
                                    (list (%cl-var (list-ref g 2))
                                          (list-ref g 5)))
                              result))))))))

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
       (else (error "Bad type spec: ~s" type)))
    ))
)
