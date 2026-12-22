(define-library (schemacs core gv)
  ;; GNU Emacs's `lisp/emacs-lisp/gv.el', the generalized-variable
  ;; machinery: `setf', `incf' and `decf', and the place expanders
  ;; under them.
  ;;
  ;; **The engine here builds *data*, and it dispatches at run time.**
  ;; Emacs's `gv-get` calls a place's expander at macroexpansion and
  ;; gets code back; the port does the same for `setf' and
  ;; `cl-letf` - a place datum goes through `gv-get`, which answers a
  ;; getter datum and a setter *procedure* (NEW -> assignment datum) -
  ;; but a simple place's getter and setter are **procedures looked up
  ;; in a table when the code runs** (`%gv-get-value', `%gv-set!'),
  ;; not a call to the named functions emitted by the expander. This
  ;; tree has no obarray, so an expander cannot turn a getter's *name*
  ;; into a callable; the library that defines the getter registers
  ;; both procedures, once, as it loads
  ;; (`%gv-register-simple-setter!', through the `gv-define-simple-
  ;; setter' macro, whose identifiers - the getter and the setter -
  ;; resolve at the registration site). A place whose getter/setter
  ;; pair was never registered signals `Invalid place expression'.
  ;; That is the departure; Emacs's `gv-define-simple-setter' emits a
  ;; call of the setter by name.
  ;;
  ;; **The emitted code names two helpers of this library** -
  ;; `%gv-get-value' and `%gv-set!' (and `%gv-assq' for `alist-get's
  ;; expander) - which is why `gv-letplace' is not usable outside a
  ;; macro definition here: a macro that emits this library's data
  ;; must import those three names, as `cl-macs.scm' and
  ;; `syntax-macros.scm' do. (Emacs's `gv-letplace' works in ordinary
  ;; Lisp because its place expressions are code the runtime
  ;; `funcall's.)
  ;;
  ;; **Caller code is marked.** A place's subexpressions are the
  ;; caller's code and travel through the engine as data; every one is
  ;; wrapped with `%gv-user' and unwrapped by the emitter at the
  ;; expansion site (`datum->syntax' with the call site's context).
  ;; Generated identifiers - `let', `set!', the helpers - are emitted
  ;; with the emitter's own context, which is why a library that emits
  ;; this data imports the helper names. This is `cl-macs.scm''s
  ;; `%cl-user'/`%cl-emit' technique, and `cl-macs'' emitter also
  ;; understands `%gv-user' marks.
  ;;
  ;; **A starred name is a parameter.** A symbol place whose name is
  ;; wrapped in stars is a parameter and is set by *calling* it, the
  ;; tree's setq rule (`syntax-macros.scm'), so its getter is `(name)'
  ;; and its setter `(name VALUE)'.
  ;;
  ;; Not carried, each named where it would go: `gv-letplace' and
  ;; `gv-define-setter' as *macros* (their bodies would produce code
  ;; at expansion time; a setter registered as a procedure covers the
  ;; same ground here), `gv-define-expand', `gv-ref', `macroexp-let2'
  ;; uses a caller cannot express, and the expanders for places whose
  ;; primitives this tree lacks (`symbol-function', `symbol-value',
  ;; `terminal-parameter', the font and charset plists).
  ;;
  ;; The `alist-get' expander's REMOVE argument is not carried (it is
  ;; a name-deletion form Emacs generates); a `(setf (alist-get K A
  ;; DEFAULT REMOVE))' signals that gap.

  (import (scheme base)
          (only (guile)
                caddr datum->syntax gensym make-hash-table hashq-ref
                hashq-set! syntax syntax-case syntax->datum)
          (only (schemacs symbol-props) get put))

  (export incf decf setf
          gv-get gv-setter gv-define-simple-setter gv-define-expander
          %gv-get %gv-emit %gv-user %gv-user? %gv-user-tag
          %gv-get-value %gv-set! %gv-assq
          %gv-register-simple-setter! %gv-register-expander!)

  (begin

    ;;----------------------------------------------------------------
    ;; Caller code, marked
    ;;----------------------------------------------------------------

    (define %gv-user-tag (list 'gv-user))

    (define (%gv-user datum)
      ;; Mark DATUM as the caller's code: emitted with the call site's
      ;; context, while the engine's own names resolve elsewhere.
      ;;--------------------------------------------------------------
      (cons %gv-user-tag datum))

    (define (%gv-user? form)
      (and (pair? form) (eq? (car form) %gv-user-tag)))

    (define (%gv-emit ctx-user ctx-lib form)
      ;; The port of `%cl-emit' for this library's macros: user forms
      ;; with the call site's context, every other symbol with the
      ;; macro's own.
      ;;--------------------------------------------------------------
      (cond ((%gv-user? form)
             (datum->syntax ctx-user (cdr form)))
            ((symbol? form)
             (datum->syntax ctx-lib form))
            ((pair? form)
             (cons (%gv-emit ctx-user ctx-lib (car form))
                   (%gv-emit ctx-user ctx-lib (cdr form))))
            ((vector? form)
             (list->vector
              (map (lambda (elt) (%gv-emit ctx-user ctx-lib elt))
                   (vector->list form))))
            (else form)))

    ;;----------------------------------------------------------------
    ;; The place registry
    ;;----------------------------------------------------------------
    ;;
    ;; A simple place: GETTER procedure and SETTER procedure, the
    ;; setter taking the place's other arguments and then the value
    ;; (`(SETTER ARGS... VALUE)', Emacs's convention). An expander is
    ;; a procedure `(lambda (DO . ARGS) ...)' called with the
    ;; engine's DO and the place's argument datums - `gv.el:103'.

    (define %gv-simple (make-hash-table))
    (define %gv-expanders (make-hash-table))

    (define (%gv-register-simple-setter! name getter setter)
      (hashq-set! %gv-simple name (cons getter setter))
      name)

    (define (%gv-register-expander! name handler)
      (hashq-set! %gv-expanders name handler)
      name)

    (define (%gv-get-value name . args)
      ;; The runtime half of a simple place's getter: `(NAME ARGS...)'.
      ;;--------------------------------------------------------------
      (let ((entry (hashq-ref %gv-simple name)))
        (if entry
            (apply (car entry) args)
            (error "Invalid place expression: ~a" name))))

    (define (%gv-set! name value . args)
      ;; The runtime half of a simple place's setter:
      ;; `(SETTER ARGS... VALUE)'. Answers VALUE, so an expression the
      ;; engine builds from it has the value Emacs's assignment has.
      ;;--------------------------------------------------------------
      (let ((entry (hashq-ref %gv-simple name)))
        (if entry
            (begin
              (apply (cdr entry) (append args (list value)))
              value)
            (error "Invalid place expression: ~a" name))))

    (define (%gv-assq key alist)
      ;; `assq' for the `alist-get' expander's generated code, where
      ;; the alist may hold a non-cons (`(scheme base)`'s `assq`
      ;; raises on one, Emacs's answers nil).
      ;;--------------------------------------------------------------
      (let loop ((rest alist))
        (cond ((not rest) #f)
              ((pair? rest)
               (if (and (pair? (car rest)) (eq? (car (car rest)) key))
                   (car rest)
                   (loop (cdr rest))))
              (else #f))))

    ;;----------------------------------------------------------------
    ;; `gv-get' - `gv.el:77'
    ;;----------------------------------------------------------------
    ;;
    ;; PLACE is a datum with its caller subexpressions unmarked; DO is
    ;; called with the getter datum and the setter procedure. There is
    ;; no `macroexpand-1' to run a symbol macro or follow an alias
    ;; (named gap), and no compiler-macro arm - the tree's places are
    ;; the ones registered below.

    (define (%gv-parameter-name? id)
      ;; `syntax-macros.scm''s setq test: a name wrapped in stars is a
      ;; parameter, set by calling it.
      ;;--------------------------------------------------------------
      (and (symbol? id)
           (let ((name (symbol->string id)))
             (and (> (string-length name) 1)
                  (char=? (string-ref name 0) #\*)
                  (char=? (string-ref name (- (string-length name) 1))
                          #\*)))))

    (define (%gv-symbol-getter symbol)
      (if (%gv-parameter-name? symbol)
          (list (%gv-user symbol))
          (%gv-user symbol)))

    (define (%gv-symbol-setter symbol value)
      (if (%gv-parameter-name? symbol)
          (list (%gv-user symbol) value)
          (list 'set! (%gv-user symbol) value)))

    (define (%gv-defsetter name do args)
      ;; `gv--defsetter' (`gv.el:220') over datum arguments: each ARG
      ;; is evaluated once into a temporary, and DO is called with the
      ;; getter and setter expressions built from those temporaries.
      ;; The temporaries are plain (library) identifiers, bound and
      ;; referenced inside one expansion.
      ;;--------------------------------------------------------------
      (let loop ((rest args) (temps '()))
        (if (null? rest)
            (let ((temps (reverse temps)))
              (do (cons '%gv-get-value (cons (list 'quote name) temps))
                  (lambda (v)
                    (cons '%gv-set! (cons (list 'quote name)
                                          (cons v temps))))))
            (let ((temp (gensym "gv")))
              (list 'let (list (list temp (%gv-user (car rest))))
                    (loop (cdr rest) (cons temp temps)))))))

    (define (gv-get place do)
      "Build the code that applies DO to PLACE.
DO is called with a getter (an expression datum) and a setter (a
procedure taking an expression and answering the assignment)."
      (cond
       ((symbol? place)
        (do (%gv-symbol-getter place)
            (lambda (v) (%gv-symbol-setter place v))))
       ((pair? place)
        (let ((head (car place))
              (args (cdr place)))
          (cond
           ((and (symbol? head) (hashq-ref %gv-expanders head))
            (apply (hashq-ref %gv-expanders head) do args))
           ((symbol? head)
            (%gv-defsetter head do args))
           (else
            (error "Invalid place expression: ~a" place)))))
       (else
        (error "Invalid place expression: ~a" place))))

    (define %gv-get gv-get)
    ;; ^ The name `cl-macs.scm' and `syntax-macros.scm' import.

    (define (gv-setter name)
      ;; `gv.el:123': the symbol a `(setf NAME)' function would be
      ;; interned as. Kept for completeness; the table is what this
      ;; library dispatches through.
      ;;--------------------------------------------------------------
      (string->symbol (string-append "(setf " (symbol->string name) ")")))

    ;;----------------------------------------------------------------
    ;; The ways to declare a generalized variable
    ;;----------------------------------------------------------------

    (define-syntax gv-define-simple-setter
      ;; `gv.el:247': `(gv-define-simple-setter NAME SETTER [FIX])'.
      ;; NAME is the getter (a procedure at the call site), SETTER a
      ;; procedure or a lambda expression; both are evaluated at the
      ;; registration and put in the table. FIX-RETURN has no work
      ;; here: `setf' answers the value it set regardless of what the
      ;; setter procedure answers.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ name setter)
         (%gv-register-simple-setter! 'name name setter))
        ((_ name setter fix)
         (%gv-register-simple-setter! 'name name setter))))

    (define-syntax gv-define-expander
      ;; `gv.el:145': NAME is handled as a generalized variable by
      ;; HANDLER, a procedure `(lambda (DO . ARGS) ...)'.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ name handler)
         (%gv-register-expander! 'name handler))))

    ;;----------------------------------------------------------------
    ;; `setf' - `gv.el:281'
    ;;----------------------------------------------------------------

    (define-syntax setf
      ;; "Set each PLACE to the value of its VAL. ... The return value
      ;; is the last VAL in the list." The value is bound once (the
      ;; setter may name it once, and the caller's answer must be
      ;; VAL), and the assignment runs for effect.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (define (emit form) (%gv-emit stx (syntax setf) form))
        (syntax-case stx ()
          ((_)
           (syntax #f))
          ((_ place value)
           (emit
            (gv-get (syntax->datum (syntax place))
                    (lambda (getter setter)
                      (let ((v (gensym "gv-value")))
                        (list 'let
                              (list (list v (%gv-user (syntax->datum (syntax value)))))
                              (setter v)
                              v))))))
          ((_ place value rest ...)
           (let ((pairs (syntax->datum (syntax (place value rest ...)))))
             (define (one pd vd)
               (emit
                (gv-get pd
                        (lambda (getter setter)
                          (let ((v (gensym "gv-value")))
                            (list 'let
                                  (list (list v (%gv-user vd)))
                                  (setter v)
                                  v))))))
             (let loop ((rest pairs) (acc '()))
               (cond ((null? rest)
                      (emit (cons 'begin (reverse acc))))
                     ((pair? (cdr rest))
                      (loop (cddr rest)
                            (cons (one (car rest) (cadr rest)) acc)))
                     (else
                      (error "Wrong number of arguments to setf")))))))))

    ;;----------------------------------------------------------------
    ;; `incf' and `decf' - `gv.el:319', `gv.el:334'
    ;;----------------------------------------------------------------

    (define-syntax incf
      (lambda (stx)
        (define (emit form) (%gv-emit stx (syntax incf) form))
        (syntax-case stx ()
          ((_ place)
           (emit
            (gv-get (syntax->datum (syntax place))
                    (lambda (getter setter)
                      (let ((g (gensym "gv-old"))
                            (n (gensym "gv-new")))
                        (list 'let*
                              (list (list g getter)
                                    (list n (list '+ g 1)))
                              (setter n)
                              n))))))
          ((_ place delta)
           (emit
            (gv-get (syntax->datum (syntax place))
                    (lambda (getter setter)
                      (let ((g (gensym "gv-old"))
                            (d (gensym "gv-delta"))
                            (n (gensym "gv-new")))
                        (list 'let*
                              (list (list g getter)
                                    (list d (%gv-user (syntax->datum (syntax delta))))
                                    (list n (list '+ g d)))
                              (setter n)
                              n)))))))))

    (define-syntax decf
      (lambda (stx)
        (define (emit form) (%gv-emit stx (syntax decf) form))
        (syntax-case stx ()
          ((_ place)
           (emit
            (gv-get (syntax->datum (syntax place))
                    (lambda (getter setter)
                      (let ((g (gensym "gv-old"))
                            (n (gensym "gv-new")))
                        (list 'let*
                              (list (list g getter)
                                    (list n (list '- g 1)))
                              (setter n)
                              n))))))
          ((_ place delta)
           (emit
            (gv-get (syntax->datum (syntax place))
                    (lambda (getter setter)
                      (let ((g (gensym "gv-old"))
                            (d (gensym "gv-delta"))
                            (n (gensym "gv-new")))
                        (list 'let*
                              (list (list g getter)
                                    (list d (%gv-user (syntax->datum (syntax delta))))
                                    (list n (list '- g d)))
                              (setter n)
                              n)))))))))

    ;;----------------------------------------------------------------
    ;; The common places - `gv.el:318'
    ;;----------------------------------------------------------------
    ;;
    ;; Only the places whose primitives this tree has, and only the
    ;; ones that can be registered from this leaf: `nth', `nthcdr',
    ;; `aref', `gethash', `overlay-*', the window and frame places and
    ;; the rest are registered by the libraries that define their
    ;; getters, since this library cannot import them (it sits under
    ;; `syntax-macros.scm', which every one of them imports).

    (gv-define-simple-setter car set-car!)
    (gv-define-simple-setter cdr set-cdr!)

    ;; `gv.el:325-329'. A setter here is a procedure of the place's
    ;; arguments and then the value.
    (gv-define-simple-setter caar (lambda (x v) (set-car! (car x) v)))
    (gv-define-simple-setter cadr (lambda (x v) (set-car! (cdr x) v)))
    (gv-define-simple-setter cdar (lambda (x v) (set-cdr! (car x) v)))
    (gv-define-simple-setter cddr (lambda (x v) (set-cdr! (cdr x) v)))

    (gv-define-simple-setter get put)

    ;; `gv.el:448': `(setf (alist-get KEY ALIST [DEFAULT REMOVE TESTFN]) V)'.
    (gv-define-expander
     alist-get
     (lambda (do key alist . rest)
       (let ((default (and (pair? rest) (car rest)))
             (remove (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (testfn (and (pair? rest) (pair? (cdr rest))
                          (pair? (cddr rest)) (caddr rest)))
             (k (gensym "gv-key"))
             (p (gensym "gv-pair")))
         (if remove
             (error "alist-get place with REMOVE is not carried: ~a" remove))
         (if testfn
             (error "alist-get place with TESTFN is not carried: ~a" testfn))
         (list 'let (list (list k (%gv-user key)))
               (gv-get alist
                       (lambda (aget aset)
                         (list 'let (list (list p (list '%gv-assq k aget)))
                               (do (if default
                                       (list 'if p (list 'cdr p)
                                             (%gv-user default))
                                       (list 'if p (list 'cdr p) #f))
                                   (lambda (v)
                                     (let ((vv (gensym "gv-value")))
                                       (list 'let (list (list vv v))
                                             (list 'if p
                                                   (list 'begin
                                                         (list 'set-cdr! p vv)
                                                         vv)
                                                   (list 'begin
                                                         (aset (list 'cons
                                                                     (list 'cons k vv)
                                                                     aget))
                                                         vv)))))))))))))

    ))
