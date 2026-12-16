(define-library (schemacs core eieio)
  ;; GNU Emacs's EIEIO (`lisp/emacs-lisp/eieio.el' and friends) as a
  ;; minimal layer over Guile's GOOPS, keeping the EIEIO spellings a
  ;; ported file uses - Chris's call ("eieio should be a minimal layer
  ;; on top of goops to minimise porting effort of magit").
  ;;
  ;; What a ported file sees:
  ;;
  ;;   (defclass magit-section () ((type :initform nil :initarg :type)
  ;;                               (children :initform nil)))
  ;;
  ;; defines three things in the calling library:
  ;;   - `magit-section', an EIEIO-style *constructor*: `(magit-section
  ;;     ':type x ':value y)' makes an instance and sets the named
  ;;     slots (EIEIO's class-as-function);
  ;;   - `<magit-section>', the GOOPS class itself, which is what a
  ;;     `cl-defmethod' specializer names (and what a library that
  ;;     subclasses it must import, or refer to, as its own);
  ;;   - the registry entries behind `class-p', `eieio-object-class',
  ;;     `eieio-object-class-name', `eieio-object-p' and `cl-typep'
  ;;     (`cl-deftype-satisfies', as `eieio.el:275' registers it).
  ;;
  ;; Every class derives from `<eieio-default-superclass>` when its
  ;; superclass list is empty, so a method specialized on the EIEIO
  ;; name `eieio-default-superclass' catches every object.
  ;;
  ;; **Keyword initargs are quoted here** (`(magit-section ':type x)'),
  ;; like every keyword argument in this tree.
  ;;
  ;; **Not carried**: `defgeneric'/'defmethod' (the EIEIO spellings -
  ;; magit uses `cl-defgeneric'/`cl-defmethod', which dispatch on the
  ;; same classes), `:accessor'/`:reader'/`:writer', `:custom', the
  ;; *effect* of `:allocation :class' (the slot option is accepted and
  ;; the slot is per-instance - no ported class osets a class slot; a
  ;; class's *default* is what `oref-default' reads, which is
  ;; unaffected), `:documentation' (dropped),
  ;; `initialize-instance'/`shared-initialize',
  ;; `object-add-to-list'/`object-remove-from-list', `with-slots' as a
  ;; *settable* place (the bindings are read-only `let's here; EIEIO
  ;; makes them setf-able - nothing ported sets one, and a setter must
  ;; use `oset'), a `&rest' method parameter, and EIEIO's own printing.
  ;;
  ;; `clone' and `oref-default' are here because transient.el uses
  ;; them (one `clone' call, two `oref-default' calls): EIEIO's
  ;; `clone' copies every bound slot then applies the given initargs,
  ;; and `oref-default' answers the class's *default* for the slot,
  ;; accepting the class symbol or the object as EIEIO does. `:abstract
  ;; t' is recorded and the constructor refuses the class, as EIEIO's
  ;; does.

  (import (scheme base)
          (only (guile) caddr current-module
                datum->syntax gensym keyword? keyword->symbol make-hash-table
                hashq-ref hashq-set! module-define! module-ref quasisyntax
                resolve-module sort syntax syntax->datum
                syntax-case unsyntax unsyntax-splicing)
          (only (oop goops)
                class-direct-supers class-of class-precedence-list
                class-slot-definition
                class-slots define-class
                is-a? make slot-bound? slot-definition-init-thunk
                slot-definition-init-value slot-definition-name
                slot-exists? slot-ref slot-set! <top>)
          (only (schemacs core pcase) pcase-defmacro)
          ;; `&context' dispatch reads the current buffer's major mode
          ;; and walks the mode hierarchy (`cl-generic.el''s
          ;; `major-mode' context rewriter).
          (only (schemacs buffer) major-mode bufferp)
          (only (schemacs marker) markerp)
          (only (schemacs process) processp)
          (only (schemacs core derived) derived-mode-all-parents)
          (only (schemacs symbol-props) get put))

  (export defclass cl-defgeneric cl-defmethod
          register-eieio-context-reader!
          %eieio-class-constructor
          eieio--unbound
          oref oset oref-default eieio-oref-default with-slots
          slot-value slot-boundp slot-exists-p slot-makeunbound child-of-class-p
          make-instance clone class-p eieio-object-p
          eieio-object-class eieio-object-class-name eieio-class-name
          eieio-default-superclass <eieio-default-superclass>)

  (begin

    ;;----------------------------------------------------------------
    ;; The class registry
    ;;----------------------------------------------------------------

    (define %eieio-classes
      ;; class name (symbol) -> GOOPS class.
      (make-hash-table))

    (define %eieio-class-names
      ;; GOOPS class -> the class name (symbol).
      (make-hash-table))

    (define %eieio-initargs
      ;; class name -> ((KEYWORD . SLOT-NAME) ...), from `:initarg'.
      (make-hash-table))

    (define %eieio-constructors
      ;; constructor procedure -> class name. EIEIO's class *is* the
      ;; symbol, and `(oref-default CLASS SLOT)' in Elisp passes that
      ;; symbol; here the name is bound to the constructor, so a caller
      ;; that writes the bare class name passes the procedure. The
      ;; registry lets `eieio-oref-default' accept either.
      (make-hash-table))

    (define %eieio-class-constructors
      ;; class name -> constructor procedure, the other direction. Emacs
      ;; keeps its class *symbols* applicable - `(apply class ...)' in a
      ;; ported file is `(apply (symbol-value class) ...)' there - so a
      ;; caller that holds a layout's class symbol needs the procedure
      ;; the name is bound to. `%eieio-class-constructor' is the reader.
      (make-hash-table))

    (define (%eieio-register-constructor! class-name constructor)
      (hashq-set! %eieio-constructors constructor class-name)
      (hashq-set! %eieio-class-constructors class-name constructor)
      #f)

    (define (%eieio-class-constructor class)
      ;; The constructor a class *symbol* stands for. Emacs applies the
      ;; symbol itself (the obarray's function cell); here the name is a
      ;; binding in the library that defined the class, and this is the
      ;; registry that binding is recorded in. A procedure is answered
      ;; as it stands, and so is a class object that has a name.
      ;;--------------------------------------------------------------
      (cond ((symbol? class)
             (hashq-ref %eieio-class-constructors class))
            ((procedure? class) class)
            (else
             (let ((name (hashq-ref %eieio-class-names class)))
               (and name (hashq-ref %eieio-class-constructors name))))))

    ;; EIEIO's root class (`eieio.el:305'): every class with no
    ;; superclass derives from it, so a `cl-defmethod' specialized on
    ;; `eieio-default-superclass' catches every EIEIO object. (GOOPS's
    ;; `define-class' must be at top level to bind the variable; an
    ;; empty slot list is not accepted, so it is omitted.)
    (define-class <eieio-default-superclass> ())

    (define eieio-default-superclass <eieio-default-superclass>)
    ;; ^ EIEIO's `eieio-default-superclass' is the *class*, which is a
    ;; symbol there and a GOOPS class object here. The name was exported
    ;; but never bound - the class registry below is what resolves it -
    ;; and Emacs's own code passes it where a class is wanted.

    (define (%eieio-register! name class initargs)
      ;; Record NAME as CLASS, the reverse mapping (for
      ;; `eieio-object-class'), its initargs, and the
      ;; `cl-deftype-satisfies' property `cl-typep' reads
      ;; (`eieio.el:275' does the same through `put').
      (hashq-set! %eieio-classes name class)
      (hashq-set! %eieio-class-names class name)
      (hashq-set! %eieio-initargs name initargs)
      (put name 'cl-deftype-satisfies (lambda (v) (is-a? v class)))
      #f)

    (define (class-p object)
      ;; EIEIO's `class-p': "Return non-nil if OBJECT is a class or
      ;; names one" - EIEIO accepts both a class object and its name.
      (if (or (and (symbol? object) (hashq-ref %eieio-classes object))
              (hashq-ref %eieio-class-names object))
          #t #f))

    (define (eieio-class-name class)
      ;; `eieio-core.el:147': "Return the name of CLASS, a symbol." The
      ;; class object and its name are different objects here; EIEIO's
      ;; class *is* the symbol.
      (or (hashq-ref %eieio-class-names class)
          (and (symbol? class) (hashq-ref %eieio-classes class) class)
          (error "Not a class: ~s" class)))

    (define (eieio-object-p object)
      ;; EIEIO's `eieio-object-p': is OBJECT an instance of an EIEIO
      ;; class (any class under the default superclass)?
      (if (is-a? object <eieio-default-superclass>) #t #f))

    (define (%eieio-class-designator object)
      ;; The GOOPS class OBJECT names or is, or #f: a class object, a
      ;; class name symbol, or a constructor procedure (the class name
      ;; bound by `defclass' - the four forms `eieio-oref-default'
      ;; accepts, in one place).
      ;;--------------------------------------------------------------
      (cond ((procedure? object)
             ;; `%eieio-constructors' maps a constructor to the class
             ;; *name*, so the name is resolved once more.
             (let ((name (hashq-ref %eieio-constructors object)))
               (and name (hashq-ref %eieio-classes name))))
            ((hashq-ref %eieio-class-names object) object)
            ((and (symbol? object) (hashq-ref %eieio-classes object)))
            (else #f)))

    (define (child-of-class-p child parent)
      ;; EIEIO's `child-of-class-p': "Return non-nil if CLASS is a
      ;; child of class PARENT." A class is a child of itself
      ;; (measured on Emacs 31.1: `(child-of-class-p 'A 'A)' is t), so
      ;; the test is membership in CHILD's class precedence list -
      ;; the same answer `cl-typep' gives through the registered
      ;; `cl-deftype-satisfies'.
      ;;--------------------------------------------------------------
      (let ((c (%eieio-class-designator child))
            (p (%eieio-class-designator parent)))
        (unless c (error "Not a class: ~s" child))
        (unless p (error "Not a class: ~s" parent))
        (if (memq p (class-precedence-list c)) #t #f)))

    (define (eieio-object-class object)
      ;; EIEIO's `eieio-object-class'. EIEIO answers the class object,
      ;; which prints as its name; here the class NAME is the answer,
      ;; which is what magit prints with `%s' and compares.
      (or (hashq-ref %eieio-class-names (class-of object))
          (error "Not an EIEIO object: ~s" object)))

    (define (eieio-object-class-name object)
      ;; The class's name as a symbol.
      (eieio-object-class object))

    ;;----------------------------------------------------------------
    ;; Instantiation - `make-instance' and EIEIO's class-as-constructor
    ;;----------------------------------------------------------------

    (define (%eieio-initarg-entry class symbol)
      ;; The `:initarg' entry for SYMBOL in CLASS or any ancestor -
      ;; EIEIO's initargs are inherited.
      (let* ((class-name (hashq-ref %eieio-class-names class))
             (entry (and class-name
                         (symbol? symbol)
                         (assq symbol
                               (hashq-ref %eieio-initargs class-name)))))
        (or entry
            (let loop ((supers (class-direct-supers class)))
              (cond ((null? supers) #f)
                    ((%eieio-initarg-entry (car supers) symbol))
                    (else (loop (cdr supers))))))))

    (define (%eieio-initarg-slot name class key)
      ;; The slot a keyword initarg names. A keyword OBJECT (`#:type')
      ;; and the Elisp spelling (`:type', a plain symbol here) both
      ;; work.
      (let* ((symbol (if (keyword? key) (keyword->symbol key) key))
             (entry (%eieio-initarg-entry class symbol)))
        (if entry
            (cdr entry)
            (error "No slot for initarg ~a in class ~a" key name))))

    (define (%eieio-make-instance name initargs)
      ;; EIEIO's class-as-constructor: make the object, then set each
      ;; keyword's slot. Slots the caller does not name keep their
      ;; `:initform' (`#:init-form') or stay unbound, as in EIEIO.
      (when (get name 'eieio-abstract)
        (error "Cannot instantiate abstract class: ~a" name))
      (let* ((class (hashq-ref %eieio-classes name))
             (object (make class)))
        (let loop ((args initargs))
          (cond ((null? args) object)
                ((null? (cdr args))
                 (error "Odd number of initargs for class ~a" name))
                (else
                 (slot-set! object
                            (%eieio-initarg-slot name class (car args))
                            (cadr args))
                 (loop (cddr args)))))))

    (define (make-instance class . initargs)
      ;; EIEIO's `make-instance': CLASS is a class name.
      (unless (and (symbol? class) (hashq-ref %eieio-classes class))
        (error "No such class: ~s" class))
      (when (get class 'eieio-abstract)
        (error "Cannot instantiate abstract class: ~a" class))
      (%eieio-make-instance class initargs))

    (define-syntax oref-default
      ;; EIEIO's `oref-default' is a *macro* (`eieio.el:326') that
      ;; quotes its SLOT argument - `(oref-default class slot)' - and
      ;; calls the function of the same work, `eieio-oref-default'.
      (lambda (stx)
        (syntax-case stx ()
          ((_ object slot)
           (quasisyntax
            (eieio-oref-default #,(syntax object) (quote #,(syntax slot))))))))

    (define (eieio-oref-default object-or-class slot)
      ;; EIEIO's `eieio-oref-default' (`eieio.el'): "Return the default
      ;; value of OBJ's slot SLOT. If OBJ is a class, return the
      ;; default value of the slot." The *class default* is what it
      ;; reads, whether given the object or the class; a slot whose
      ;; initform this shim compiled to `#:init-thunk' answers the
      ;; thunk's value (EIEIO evaluates the form; same contract), a
      ;; plain `#:init-value' its value, and a slot with neither nil.
      ;;--------------------------------------------------------------
      (let* ((object-or-class
              (if (and (procedure? object-or-class)
                       (hashq-ref %eieio-constructors object-or-class))
                  (hashq-ref %eieio-constructors object-or-class)
                  object-or-class))
             (class (cond ((symbol? object-or-class)
                           (or (hashq-ref %eieio-classes object-or-class)
                               (error "Not a class: ~s" object-or-class)))
                          ((hashq-ref %eieio-class-names object-or-class)
                           object-or-class)
                          ((eieio-object-p object-or-class)
                           (class-of object-or-class))
                          (else (error "Not an EIEIO object or class: ~s"
                                       object-or-class))))
             (definition
              (let loop ((slots (class-slots class)))
                (cond ((null? slots) #f)
                      ((eq? (slot-definition-name (car slots)) slot)
                       (car slots))
                      (else (loop (cdr slots)))))))
        (unless definition
          (error "No slot named ~a in class ~a" slot
                 (or (hashq-ref %eieio-class-names class) class)))
        (let ((thunk (slot-definition-init-thunk definition))
              (value (slot-definition-init-value definition)))
          (cond (thunk (thunk))
                ((equal? value '(unbound)) #f)
                (else value)))))

    (define (clone object . initargs)
      ;; EIEIO's `clone': "Make a copy of OBJ, i.e. a new object with
      ;; the same class and the same slot values; further arguments are
      ;; initargs for the copy's slots." Every bound slot is copied
      ;; shallowly, then each initarg is set (`eieio.el' does the same
      ;; through `make-instance'/`initialize-instance').
      ;;--------------------------------------------------------------
      (unless (eieio-object-p object)
        (error "Not an EIEIO object: ~s" object))
      (let* ((class (class-of object))
             (name (hashq-ref %eieio-class-names class))
             (new (make class)))
        (let loop ((slots (class-slots class)))
          (when (pair? slots)
            (let ((slot (slot-definition-name (car slots))))
              (when (slot-bound? object slot)
                (slot-set! new slot (slot-ref object slot))))
            (loop (cdr slots))))
        (let loop ((args initargs))
          (cond ((null? args) new)
                ((null? (cdr args))
                 (error "Odd number of initargs to clone"))
                (else
                 (slot-set! new
                            (%eieio-initarg-slot name class (car args))
                            (cadr args))
                 (loop (cddr args)))))))

    ;;----------------------------------------------------------------
    ;; `defclass' - the EIEIO `defclass' a ported file writes
    ;;----------------------------------------------------------------

    (define %eieio-no-initform (list 'no-initform))
    ;; ^ The sentinel that tells a slot with no `:initform' (which stays
    ;; unbound, Emacs's `slot-boundp' test) from one whose initform is
    ;; `#f' (which is *initialized* to nil - EIEIO treats every
    ;; `:initform', even nil, as an initial value).

    (define (%eieio-slot-parts spec)
      ;; One slot spec: `name' or `(name :initform FORM :initarg :kw
      ;; ...)'. Answers (values NAME INITFORM INITARG).
      (cond ((symbol? spec) (values spec %eieio-no-initform #f))
            ((pair? spec)
             (let loop ((p (cdr spec)) (form %eieio-no-initform) (arg #f))
               (cond ((or (null? p) (null? (cdr p)))
                      (values (car spec) form arg))
                     (else
                      (loop (cddr p)
                            (if (eq? (car p) ':initform) (cadr p) form)
                            (if (eq? (car p) ':initarg) (cadr p) arg))))))
            (else (error "Bad slot spec: ~s" spec))))

    (define (%eieio-slot-parts-list slots)
      ;; The slot specs as (NAME INITFORM INITARG) lists.
      (let loop ((ss slots) (out '()))
        (cond ((null? ss) (reverse out))
              (else
               (let-values (((n f a) (%eieio-slot-parts (car ss))))
                 (loop (cdr ss) (cons (list n f a) out)))))))

    (define (%eieio-class-id stx symbol)
      ;; The GOOPS class variable a class name refers to: `<NAME>' in
      ;; the caller's module, except the built-in default superclass,
      ;; whose variable lives here.
      (if (eq? symbol 'eieio-default-superclass)
          (syntax <eieio-default-superclass>)
          (datum->syntax stx (string->symbol
                              (string-append "<" (symbol->string symbol) ">")))))

    (define-syntax defclass
      ;; "(defclass NAME SUPERCLASSES SLOTS &rest OPTIONS)".
      (lambda (stx)
        (syntax-case stx ()
          ((_ name supers slots option ...)
           (let* ((name-datum (syntax->datum #'name))
                  (supers-datum (syntax->datum #'supers))
                  (slots-datum (syntax->datum #'slots))
                  (class-var (datum->syntax
                              stx (string->symbol
                                   (string-append "<" (symbol->string name-datum) ">"))))
                  (super-ids
                   (if (pair? supers-datum)
                       (map (lambda (s) (%eieio-class-id stx s)) supers-datum)
                       (list (%eieio-class-id stx 'eieio-default-superclass))))
                  (parts (%eieio-slot-parts-list slots-datum))
                  (abstract
                   ;; `:abstract t' (`eieio.el'): the constructor
                   ;; refuses the class. Strings among the options are
                   ;; the class's docstring, which is dropped.
                   (let loop ((os (syntax->datum #'(option ...))))
                     (cond ((null? os) #f)
                           ((string? (car os)) (loop (cdr os)))
                           ((and (eq? (car os) ':abstract)
                                 (pair? (cdr os)))
                            (let ((v (cadr os)))
                              (not (or (eq? v #f) (null? v)))))
                           (else (loop (cdr os))))))
                  (clauses
                   (map (lambda (part)
                          (let ((slot-id (datum->syntax stx (list-ref part 0)))
                                (initform (list-ref part 1)))
                            (if (eq? initform %eieio-no-initform)
                                (quasisyntax (#,slot-id))
                                ;; GOOPS spells EIEIO's per-instance
                                ;; initform as `#:init-thunk' - a thunk
                                ;; evaluated for each instance. The
                                ;; initform keeps the *call site's*
                                ;; context so its names resolve where
                                ;; the class is defined.
                                (quasisyntax
                                 (#,slot-id
                                  #:init-thunk
                                  (lambda () #,(datum->syntax stx initform)))))))
                        parts))
                  (initargs
                   (let loop ((ps parts) (out '()))
                     (cond ((null? ps) (reverse out))
                           ((list-ref (car ps) 2)
                            (loop (cdr ps)
                                  (cons (cons (list-ref (car ps) 2)
                                              (list-ref (car ps) 0))
                                        out)))
                           (else (loop (cdr ps) out))))))
             (quasisyntax
              (begin
                #,(if (pair? clauses)
                      (quasisyntax
                       (define-class #,class-var (#,@super-ids) #,@clauses))
                      (quasisyntax
                       (define-class #,class-var (#,@super-ids))))
                (%eieio-register! (quote #,(datum->syntax stx name-datum))
                                  #,class-var
                                  (quote #,(datum->syntax stx initargs)))
                ;; EIEIO's generated class predicates (`eieio.el:127'):
                ;; `NAME-p' is true for an object of exactly this class,
                ;; `NAME--eieio-childp' for one of this class or a
                ;; subclass. They are defined beside the class, in the
                ;; caller's module, as Emacs's `defalias'es are.
                (define #,(datum->syntax
                           stx
                           (string->symbol
                            (string-append (symbol->string name-datum) "-p")))
                  (lambda (object)
                    (and (eieio-object-p object)
                         (eq? (class-of object) #,class-var))))
                (define #,(datum->syntax
                           stx
                           (string->symbol
                            (string-append (symbol->string name-datum)
                                           "--eieio-childp")))
                  (lambda (object)
                    (and (eieio-object-p object)
                         (memq #,class-var (class-precedence-list
                                            (class-of object)))
                         #t)))
                #,(if abstract
                      (quasisyntax
                       (put (quote #,(datum->syntax stx name-datum))
                            'eieio-abstract #t))
                      (quasisyntax (begin)))
                (define #,(datum->syntax stx name-datum)
                  (lambda args
                    (%eieio-make-instance
                     (quote #,(datum->syntax stx name-datum)) args)))
                (%eieio-register-constructor!
                 (quote #,(datum->syntax stx name-datum))
                 #,(datum->syntax stx name-datum))
                #,class-var)))))))

    ;;----------------------------------------------------------------
    ;; Slot access - `oref', `oset', `with-slots', `slot-boundp'
    ;;----------------------------------------------------------------

    (define-syntax oref
      ;; `(oref OBJECT SLOT)' - EIEIO's slot read.
      (lambda (stx)
        (syntax-case stx ()
          ((_ object slot)
           (quasisyntax
            (slot-ref #,(syntax object) (quote #,(syntax slot))))))))

    (define-syntax oset
      ;; `(oset OBJECT SLOT VALUE)' - EIEIO's slot write, answering
      ;; VALUE.
      (lambda (stx)
        (syntax-case stx ()
          ((_ object slot value)
           ;; The locals are named `oset-object'/`oset-value' because
           ;; `object' and `value' are this macro's *pattern* variables:
           ;; a template identifier with one of those names is that
           ;; variable, not a fresh local.
           (quasisyntax
            (let ((oset-object #,(syntax object)) (oset-value #,(syntax value)))
              (slot-set! oset-object (quote #,(syntax slot)) oset-value)
              oset-value))))))

    (define-syntax with-slots
      ;; "(with-slots (SLOT...) OBJECT BODY...)" - the slots bound as
      ;; read-only locals (see the header for the departure).
      (lambda (stx)
        (syntax-case stx ()
          ((_ slots object body ...)
           (let* ((names (syntax->datum #'slots))
                  (object-id (datum->syntax stx (gensym "object"))))
             (quasisyntax
              (let ((#,object-id #,(syntax object)))
                (let (#,@(map (lambda (n)
                                (quasisyntax
                                 (#,(datum->syntax stx n)
                                  (slot-ref #,object-id
                                            (quote #,(datum->syntax stx n))))))
                              names))
                  #,@(map (lambda (b) (datum->syntax stx b))
                          (syntax->datum #'(body ...)))))))))))

    (define (slot-value object slot)
      ;; EIEIO's `slot-value' (`eieio-core.el'): "Return the value of
      ;; SLOT in OBJ" - the function form of `oref', whose slot argument
      ;; is syntactic. `transient--get-face' reads a slot named by a
      ;; variable through it.
      ;;--------------------------------------------------------------
      (slot-ref object slot))

    (define (slot-boundp object slot)
      ;; EIEIO's `slot-boundp': has the slot been set? (GOOPS spells it
      ;; `slot-bound?' and takes the slot name as a symbol, like this.)
      (slot-bound? object slot))

    (define (slot-exists-p object slot)
      ;; EIEIO's `slot-exists-p'.
      (if (slot-exists? object slot) #t #f))

    (define %goops-unbound
      ;; GOOPS's "this slot holds no value" sentinel (`(oop goops)'
      ;; does not export it; `slot-bound?' compares against it).
      (module-ref (resolve-module '(oop goops)) '*unbound*))

    (define eieio--unbound
      ;; EIEIO's `eieio--unbound' (`eieio.el'): the sentinel a slot holds
      ;; when it is not set, which `slot-boundp' tests for. Emacs names
      ;; the symbol `unbound'; here it is GOOPS's own sentinel object.
      %goops-unbound)

    (define (slot-makeunbound object slot)
      ;; EIEIO's `slot-makeunbound' (`eieio.el:566'): "Make SLOT in
      ;; OBJECT unbound." GOOPS has no exported spelling; writing its
      ;; own sentinel is exactly what `slot-bound?' tests for
      ;; (measured: `slot-set!' of it makes `slot-bound?' answer #f).
      ;;--------------------------------------------------------------
      (slot-set! object slot %goops-unbound)
      #f)

    ;;----------------------------------------------------------------
    ;; `cl-defgeneric' and `cl-defmethod' - cl-generic.el's, dispatching
    ;; on the same classes through GOOPS
    ;;----------------------------------------------------------------

    ;; A generic function is a *wrapper procedure* over a hidden GOOPS
    ;; generic, because this tree's `cl-defmethod' also takes
    ;; qualifiers (`:around', which transient.el's Format section is
    ;; built on) and GOOPS has none. The hidden GOOPS generic still
    ;; answers applicability and specificity for EIEIO's classes
    ;; (`compute-applicable-methods'); the wrapper owns the method
    ;; combination. `cl-generic.el' makes the same split: the function
    ;; in the symbol's function cell is not the dispatch table.
    ;;--------------------------------------------------------------

    (define %eieio-generics (make-hash-table))
    ;; Generic name (symbol) -> #(WRAPPER (RECORD ...)).
    ;; RECORD is #(QUALIFIER PROCEDURE FIXED-COUNT OPTIONAL-COUNT REST?
    ;;             SPECIALIZERS), where PROCEDURE takes the next method
    ;; first: `(next-method . ARGS)'. SPECIALIZERS is GOOPS' own shape:
    ;; a proper list of class objects for a method whose lambda list
    ;; has only required parameters, and an improper list - or the bare
    ;; class - when `&optional'/`&rest' follow, so its length is the
    ;; required count. GOOPS is used for its *classes* only: its
    ;; method tables allow one method per specializer list, and
    ;; transient's `:around' and primary methods share specializers.

    (define (%eieio-generic-entry name)
      (or (hashq-ref %eieio-generics name)
          (error "No generic function named ~a" name)))

    (define (%eieio-make-generic name)
      ;; The wrapper `cl-defgeneric' binds in the caller's module. A
      ;; generic may already exist: `cl-defmethod' auto-defines one
      ;; when no `cl-defgeneric' has (Emacs's
      ;; `cl-generic-define-method' does the same), and a later
      ;; `cl-defgeneric' must keep the methods it collected.
      (let ((entry (hashq-ref %eieio-generics name)))
        (if entry
            (vector-ref entry 0)
            (let ((wrapper (lambda args
                             (%eieio-generic-call name args))))
              (hashq-set! %eieio-generics name (vector wrapper '()))
              wrapper))))

    (define (%eieio-specs-equal? a b)
      ;; Specializer lists hold GOOPS class objects, which `equal?' must
      ;; not walk (their slots point back at themselves); compare them
      ;; by structure and identity.
      (let loop ((as a) (bs b))
        (cond ((and (pair? as) (pair? bs))
               (and (%eieio-spec-equal? (car as) (car bs))
                    (loop (cdr as) (cdr bs))))
              ((or (pair? as) (pair? bs)) #f)
              (else (%eieio-spec-equal? as bs)))))

    (define (%eieio-spec-equal? a b)
      ;; One specializer, for identity: class objects compare by `eq?' (a
      ;; `derived-mode' marker is a vector of symbols, freshly built by
      ;; each method's expansion, so it compares by content).
      (if (or (vector? a) (vector? b))
          (and (vector? a) (vector? b) (equal? a b))
          (eq? a b)))

    (define (%eieio-add-method! name qualifier specializers procedure
                                fixed optionals rest? contexts)
      ;; A `cl-defmethod' with no preceding `cl-defgeneric' defines the
      ;; generic, as cl-generic.el's `cl-generic-ensure-function' does;
      ;; the wrapper is bound in the module the method is defined in
      ;; (Guile's `define-method' does this with `toplevel-define!').
      (unless (hashq-ref %eieio-generics name)
        (module-define! (current-module) name (%eieio-make-generic name)))
      (let* ((entry (%eieio-generic-entry name))
             (record (vector qualifier procedure fixed optionals rest?
                             specializers contexts))
             (methods (vector-ref entry 1)))
        ;; A method is identified by its specializers and qualifiers
        ;; (`cl--generic-member-method'), so a redefinition replaces it
        ;; rather than piling up a second one.
        (let loop ((ms methods) (kept '()))
          (cond ((null? ms)
                 (vector-set! entry 1 (cons record (reverse kept))))
                ((and (equal? (vector-ref (car ms) 0) qualifier)
                      (%eieio-specs-equal? (vector-ref (car ms) 5)
                                           specializers)
                      (equal? (vector-ref (car ms) 6) contexts))
                 (vector-set! entry 1
                              (append (reverse kept) (cons record (cdr ms)))))
                (else (loop (cdr ms) (cons (car ms) kept)))))))

    ;; **`&context' specializers** - `cl-generic.el''s. A context
    ;; argument dispatches on the value of a special *variable* rather
    ;; than on an argument: `(cl-defmethod f (&context (major-mode
    ;; prog-mode)) ...)' runs when the current buffer's mode derives
    ;; from `prog-mode'. Magit uses exactly one context variable,
    ;; `major-mode', across 33 methods; `cl-generic.el' rewrites a bare
    ;; MODE to `(derived-mode MODE . PARENTS)' (`:1514'), and the match
    ;; is a membership test in the *value's* parent list, which is what
    ;; makes a child mode's method beat its parent's.
    ;;--------------------------------------------------------------

    (define %eieio-context-readers
      ;; context variable -> a thunk answering its current value.
      ;; `major-mode' is seeded because it is the special variable
      ;; cl-generic knows; any other context variable a ported file
      ;; declares is registered by that file with
      ;; `register-eieio-context-reader!'.
      (let ((table (make-hash-table)))
        (hashq-set! table 'major-mode (lambda () (major-mode)))
        table))

    (define (register-eieio-context-reader! var thunk)
      "Register THUNK as the reader of context variable VAR for `cl-defmethod'."
      (hashq-set! %eieio-context-readers var thunk))

    (define (%eieio-unquote x)
      (if (and (pair? x) (eq? (car x) 'quote) (pair? (cdr x)) (null? (cddr x)))
          (cadr x)
          x))

    (define (%eieio-eql? a b)
      ;; Emacs's `eql' over this tree's two nils: a context variable
      ;; holding `nil' may hold `#f' or `'()'. Symbols, numbers and
      ;; characters compare as `eqv?'; anything else as `equal?'.
      (cond ((and (or (not a) (null? a)) (or (not b) (null? b))) #t)
            ((or (not a) (null? a) (not b) (null? b)) #f)
            ((or (symbol? a) (number? a) (char? a)
                 (symbol? b) (number? b) (char? b))
             (eqv? a b))
            (else (equal? a b))))

    (define (%eieio-context-spec spec)
      ;; One `&context (VAR TYPE)' argument as `(VAR . SPECIALIZER)'.
      ;; `cl-generic.el' rewrites `(major-mode MODE)' to
      ;; `(derived-mode MODE)' and accepts `(eql VALUE)' for any
      ;; special variable.
      (unless (and (pair? spec) (symbol? (car spec)))
        (error "Invalid &context arg: ~s" spec))
      (let ((var (car spec)))
        (unless (hashq-ref %eieio-context-readers var)
          (error "&context: no reader for context variable ~a; register one with register-eieio-context-reader!"
                 var))
        (let ((type (and (pair? (cdr spec)) (cadr spec))))
          (cond
           ((and (eq? var 'major-mode) (symbol? type))
            (list var (list 'derived-mode type)))
           ((and (pair? type) (eq? (car type) 'eql)
                 (pair? (cdr type)) (null? (cddr type)))
            (list var (list 'eql (%eieio-unquote (cadr type)))))
           (else
            (error "&context: unsupported specializer ~s for ~a"
                   type var))))))

    (define (%eieio-context-match? context)
      ;; Does one context `(VAR . (derived-mode MODE))' or
      ;; `(VAR . (eql VALUE))' hold now?
      (let* ((var (car context))
             (spec (cadr context))
             (value ((hashq-ref %eieio-context-readers var))))
        (and (pair? spec)
             (cond
              ((eq? (car spec) 'derived-mode)
               (and (symbol? value)
                    (memq (cadr spec) (derived-mode-all-parents value))))
              ((eq? (car spec) 'eql)
               (%eieio-eql? value (cadr spec)))
              (else #f)))))

    (define (%eieio-context-mode contexts)
      ;; The mode a method's first context names, for specificity.
      (let ((spec (and (pair? contexts) (cadr (car contexts)))))
        (and (pair? spec) (eq? (car spec) 'derived-mode) (cadr spec))))

    (define (%eieio-context-more-specific? a b)
      ;; A method with a context beats the same method without one; two
      ;; contexted methods rank by the mode hierarchy (measured on Emacs
      ;; 31.1: a child mode's method wins, and a method with an added
      ;; context wins over one without).
      (let ((as (vector-ref a 6))
            (bs (vector-ref b 6)))
        (cond ((null? as) #f)
              ((null? bs) #t)
              (else
               (let ((am (%eieio-context-mode as))
                     (bm (%eieio-context-mode bs)))
                 ;; A *deeper* mode is the more specific one: A wins
                 ;; when B's mode is one of A's parents (elisp beats
                 ;; prog, measured on Emacs 31.1).
                 (cond ((not (and am bm)) #f)
                       ((eq? am bm) #f)
                       ((memq bm (derived-mode-all-parents am)) #t)
                       (else #f)))))))

    (define (%eieio-qualifier-kind qualifier)
      ;; The effective standard qualifier of QUALIFIER: `(:extra
      ;; "name" . REST)' strips the extra part, leaving REST's single
      ;; qualifier or primary.
      (if (and (pair? qualifier) (eq? (car qualifier) ':extra))
          (let ((rest (cddr qualifier)))
            (if (and (pair? rest) (null? (cdr rest)))
                (car rest)
                'primary))
          qualifier))

    (define (%eieio-method-applicable? record args)
      ;; GOOPS' applicability rule: every required argument's class has
      ;; the method's specializer on its precedence list, and the
      ;; declared lambda list admits the argument count (`&optional'
      ;; above the required count, `&rest' without limit).
      (let ((fixed (vector-ref record 2))
            (optionals (vector-ref record 3))
            (rest? (vector-ref record 4))
            (specs (vector-ref record 5)))
        (and (>= (length args) fixed)
             (or rest? (<= (length args) (+ fixed optionals)))
             (let loop ((cs (vector-ref record 6)))
               (cond ((null? cs) #t)
                     ((%eieio-context-match? (car cs)) (loop (cdr cs)))
                     (else #f)))
             (let loop ((specs specs) (args args))
               (cond ((null? specs) #t)
                     ((not (pair? specs)) #t)
                     ((null? args) #f)
                     ((eq? (car specs) %eieio-null-specializer)
                      (if (or (not (car args)) (null? (car args)))
                          (loop (cdr specs) (cdr args))
                          #f))
                     ((and (vector? (car specs))
                           (eq? (vector-ref (car specs) 0) 'eieio-eql))
                      (if (%eieio-eql? (car args) (vector-ref (car specs) 1))
                          (loop (cdr specs) (cdr args))
                          #f))
                     ((and (vector? (car specs))
                           (eq? (vector-ref (car specs) 0) 'eieio-type))
                      (let ((pred (hashq-ref %eieio-builtin-types
                                             (vector-ref (car specs) 1))))
                        (if (and pred (pred (car args)))
                            (loop (cdr specs) (cdr args))
                            #f)))
                     ;; `(derived-mode MODE)' matches a mode symbol
                     ;; whose parent chain includes MODE (`cl-generic''s
                     ;; derived-mode generalizer).
                     ((and (vector? (car specs))
                           (eq? (vector-ref (car specs) 0)
                                'eieio-derived-mode))
                      (if (and (symbol? (car args))
                               (memq (vector-ref (car specs) 1)
                                     (derived-mode-all-parents (car args))))
                          (loop (cdr specs) (cdr args))
                          #f))
                     ;; `(head VAL)' matches a cons whose car is `eql'
                     ;; to VAL (`cl-generic.el's head generalizer).
                     ((and (vector? (car specs))
                           (eq? (vector-ref (car specs) 0)
                                'eieio-head))
                      (if (and (pair? (car args))
                               (%eieio-eql? (car (car args))
                                            (vector-ref (car specs) 1)))
                          (loop (cdr specs) (cdr args))
                          #f))
                     ((memq (car specs)
                            (class-precedence-list (class-of (car args))))
                      (loop (cdr specs) (cdr args)))
                     (else #f))))))

    (define (%eieio-method-more-specific? a b types)
      ;; GOOPS's `%method-more-specific?' over this tree's records: the
      ;; leftmost argument whose specializers differ decides, by its
      ;; class precedence list.
      (let loop ((as (vector-ref a 5)) (bs (vector-ref b 5)) (ts types))
        (cond ((null? as)
               ;; Both argument specializer lists exhausted: the
               ;; contexts decide (`&context' methods).
               (if (pair? bs) #t (%eieio-context-more-specific? a b)))
              ((null? bs) #f)
              ((not (pair? as)) #f)
              ((not (pair? bs)) #t)
              (else
               (let ((sa (car as)) (sb (car bs)) (type (car ts)))
                 (cond
                  ((eq? sa sb) (loop (cdr as) (cdr bs) (cdr ts)))
                  ;; A type specializer is more specific than the classes
                  ;; it can match without naming (Emacs's generalizer
                  ;; ordering); it only ever meets `<top>' here.
                  ((eq? sa %eieio-null-specializer) #t)
                  ((eq? sb %eieio-null-specializer) #f)
                  ;; `(derived-mode MODE)' specializers: the deeper mode
                  ;; is the more specific one. A mixed pair with a class
                  ;; keeps the table's order (nothing ported meets one).
                  ((and (vector? sa) (vector? sb))
                   (cond
                    ((eq? (vector-ref sa 0) 'eieio-eql)
                     #t)
                    ((eq? (vector-ref sb 0) 'eieio-eql)
                     #f)
                    ((not (eq? (vector-ref sa 0) (vector-ref sb 0))) #f)
                    ((eq? (vector-ref sa 0) 'eieio-head)
                     (not (%eieio-eql? (vector-ref sa 1)
                                       (vector-ref sb 1))))
                    ((eq? (vector-ref sa 0) 'eieio-type)
                     (let ((ta (vector-ref sa 1)) (tb (vector-ref sb 1)))
                       (cond ((eq? ta tb) #f)
                             ((%eieio-type-more-specific? ta tb) #t)
                             (else #f))))
                    (else
                     (let ((ma (vector-ref sa 1)) (mb (vector-ref sb 1)))
                       (cond ((eq? ma mb) #f)
                             ((memq mb (derived-mode-all-parents ma)) #t)
                             (else #f))))))
                  ;; An `eql' specializer is the most specific of all.
                  ((and (vector? sa) (eq? (vector-ref sa 0) 'eieio-eql)) #t)
                  ((and (vector? sb) (eq? (vector-ref sb 0) 'eieio-eql)) #f)
                  ;; A `(head VAL)' specializer is more specific than a
                  ;; plain class specializer it can match (only `<top>'
                  ;; and classes of cons cells can meet one).
                  ((vector? sa) #t)
                  ((vector? sb) #f)
                  (else
                   (let cpl ((classes (class-precedence-list type)))
                     (cond ((null? classes) #f)
                           ((eq? sa (car classes)) #t)
                           ((eq? sb (car classes)) #f)
                           (else (cpl (cdr classes))))))))))))

    (define %eieio-no-next-method
      ;; What a `:before'/`:after' method's `next-method' is: CLOS has
      ;; no calling the next method from those.
      (lambda args (error "No next method")))

    (define (%eieio-generic-call name args)
      (let ((entry (%eieio-generic-entry name)))
        (let loop ((records (vector-ref entry 1)) (applicable '()))
          (cond
           ((null? records)
            (if (null? applicable)
                (error "No applicable method: ~a" name)
                (%eieio-run-application
                 (sort (reverse applicable)
                       (lambda (a b)
                         (%eieio-method-more-specific?
                          a b (map class-of args))))
                 args)))
           ((%eieio-method-applicable? (car records) args)
            (loop (cdr records) (cons (car records) applicable)))
           (else (loop (cdr records) applicable))))))

    (define (%eieio-run-application records args)
      ;; The applicable methods are most specific first. CLOS's order:
      ;; `:around' most specific first, `:before' most specific first,
      ;; the primaries most specific first, `:after' least specific
      ;; first; an `:around' wraps the whole of the rest.
      (let loop ((records records) (arounds '()) (befores '())
                 (primaries '()) (afters '()))
        (if (null? records)
            (%eieio-call-with-arounds (reverse arounds) (reverse befores)
                                      (reverse primaries) (reverse afters)
                                      args)
            (let ((record (car records)))
              (case (%eieio-qualifier-kind (vector-ref record 0))
                ((:around)
                 (loop (cdr records) (cons record arounds)
                       befores primaries afters))
                ((:before)
                 (loop (cdr records) arounds (cons record befores)
                       primaries afters))
                ((:after)
                 (loop (cdr records) arounds befores primaries
                       (cons record afters)))
                (else
                 (loop (cdr records) arounds befores
                       (cons record primaries) afters)))))))

    (define (%eieio-call-with-arounds arounds befores primaries afters args)
      (define (core . core-args)
        (for-each (lambda (record)
                    (apply (vector-ref record 1)
                           %eieio-no-next-method core-args))
                  befores)
        (let ((value (%eieio-apply-chain primaries core-args)))
          (for-each (lambda (record)
                      (apply (vector-ref record 1)
                             %eieio-no-next-method core-args))
                    (reverse afters))
          value))
      (let chain ((around-list arounds) (current args))
        (if (null? around-list)
            (apply core current)
            (let ((record (car around-list)))
              (apply (vector-ref record 1)
                     (lambda new-args
                       (chain (cdr around-list)
                              (if (null? new-args) current new-args)))
                     current)))))

    (define (%eieio-apply-chain records args)
      ;; A primary method's `cl-call-next-method' runs the next one; the
      ;; last one has no next, as Emacs's `cl-call-next-method' signals.
      (if (null? records)
          (error "No next method")
          (let ((record (car records)))
            (apply (vector-ref record 1)
                   (lambda new-args
                     (%eieio-apply-chain
                      (cdr records)
                      (if (null? new-args) args new-args)))
                   args))))

    (define-syntax cl-defgeneric
      ;; "(cl-defgeneric NAME ARGLIST [DOCSTRING] [BODY...])" - define a
      ;; generic function. A BODY is the generic's *default method*
      ;; (cl-generic.el's `cl-defgeneric' allows one, and magit's
      ;; `magit-menu-common-value' and `magit-bookmark-name' have one):
      ;; a method with no specializers, which GOOPS resolves as one on
      ;; `<top>'. A docstring before it is dropped.
      (lambda (stx)
        (define (default-method name-id arglist-id body-forms)
          ;; The default body is a method with no specializers, and
          ;; `cl-generic.el''s own expansion of `cl-defgeneric' emits a
          ;; `cl-defmethod' for it.
          (quasisyntax
           (cl-defmethod #,name-id #,arglist-id
             #,@body-forms)))
        (define (define-generic-form name-id name-datum)
          (quasisyntax
           (define #,name-id
             (%eieio-make-generic
              (quote #,(datum->syntax stx name-datum))))))
        (syntax-case stx ()
          ((_ name arglist)
           (define-generic-form (syntax name) (syntax->datum #'name)))
          ((_ name arglist doc-or-body rest ...)
           (let ((d (syntax->datum #'doc-or-body))
                 (name-datum (syntax->datum #'name)))
             (if (string? d)
                 (if (null? (syntax->datum #'(rest ...)))
                     (define-generic-form (syntax name) name-datum)
                     (quasisyntax
                      (begin
                        #,(define-generic-form (syntax name) name-datum)
                        #,(default-method
                           (syntax name) (syntax arglist)
                           (map (lambda (b) (datum->syntax stx b))
                                (syntax->datum #'(rest ...)))))))
                 (quasisyntax
                  (begin
                    #,(define-generic-form (syntax name) name-datum)
                    #,(default-method
                       (syntax name) (syntax arglist)
                       (map (lambda (b) (datum->syntax stx b))
                            (syntax->datum #'(doc-or-body rest ...))))))))))))

    (define (%eieio-rest-argument args count)
      ;; ARGS with its first COUNT elements removed - the method's
      ;; `&rest' value when `&optional' names precede it.
      (cond ((null? args) args)
            ((= count 0) args)
            (else (%eieio-rest-argument (cdr args) (- count 1)))))

    (define (%eieio-method-split arg-datums)
      ;; Split a `cl-defmethod' lambda list at `&optional' and `&rest',
      ;; as `cl-generic''s `cl--generic-lambda' does. Answers three
      ;; values: the fixed arguments (as data), the optional specs (a
      ;; symbol, or `(var init [svar])' as `cl-defun''s `&optional'
      ;; takes them), and the rest parameter's name (#f when none).
      ;;
      ;; **An optional argument cannot carry a specializer** here: GOOPS
      ;; dispatches on every declared parameter, and a `&optional'
      ;; specializer would make dispatch depend on the argument count.
      ;; Nothing ported so far uses one, and this says so rather than
      ;; silently mis-dispatching.
      ;;--------------------------------------------------------------
      (let loop ((ds arg-datums) (mode 'fixed) (fixed '()) (optionals '())
                 (rest #f) (contexts '()))
        (cond
         ((null? ds)
          (values (reverse fixed) (reverse optionals) rest
                  (reverse contexts)))
         ;; `&context' must come right after the mandatory arguments
         ;; (`cl-generic.el''s rule, measured); each of the conses that
         ;; follows it is one context argument.
         ((eq? (car ds) '&context)
          (if (eq? mode 'fixed)
              (loop (cdr ds) 'context fixed optionals rest contexts)
              (error "cl-defmethod: &context not immediately after mandatory args: ~s"
                     arg-datums)))
         ((eq? mode 'context)
          (cond ((and (symbol? (car ds)) (memq (car ds) '(&optional &rest)))
                 (loop ds 'fixed fixed optionals rest contexts))
                ((pair? (car ds))
                 (loop (cdr ds) 'context fixed optionals rest
                       (cons (%eieio-context-spec (car ds)) contexts)))
                (else
                 (error "cl-defmethod: bad &context arg: ~s" (car ds)))))
         ((eq? (car ds) '&optional)
          (if (eq? mode 'fixed)
              (loop (cdr ds) 'optional fixed optionals rest contexts)
              (error "cl-defmethod: misplaced &optional: ~s" arg-datums)))
         ((eq? (car ds) '&rest)
          (if (and (pair? (cdr ds)) (null? (cddr ds))
                   (symbol? (cadr ds)))
              (values (reverse fixed) (reverse optionals) (cadr ds)
                      (reverse contexts))
              (error "cl-defmethod: bad &rest: ~s" arg-datums)))
         ((eq? mode 'fixed)
          (loop (cdr ds) mode (cons (car ds) fixed) optionals rest contexts))
         ((eq? mode 'optional)
          (cond ((symbol? (car ds))
                 (loop (cdr ds) mode fixed (cons (car ds) optionals) rest
                       contexts))
                ((and (pair? (car ds)) (symbol? (caar ds))
                      (<= (length (car ds)) 3))
                 (loop (cdr ds) mode fixed (cons (car ds) optionals) rest
                       contexts))
                (else
                 (error "cl-defmethod: bad optional argument: ~s"
                        (car ds)))))
         (else (error "cl-defmethod: bad argument: ~s" (car ds))))))

    (define %eieio-null-specializer (vector 'eieio-null))

    ;; Built-in type specializers (`cl-generic.el' accepts types where
    ;; GOOPS accepts classes): a symbol like `string' or `process' is a
    ;; predicate, not an EIEIO class.  A specializer is
    ;; `#(eieio-type SYMBOL)'; `(eql VALUE)' is `#(eieio-eql VALUE)'.
    (define %eieio-builtin-types
      (let ((table (make-hash-table)))
        (hashq-set! table 'string string?)
        (hashq-set! table 'symbol symbol?)
        (hashq-set! table 'integer integer?)
        (hashq-set! table 'number number?)
        (hashq-set! table 'float (lambda (x) (and (number? x) (inexact? x))))
        (hashq-set! table 'character
                    (lambda (x)
                      (or (char? x)
                          (and (exact-integer? x) (<= 0 x #x10FFFF)))))
        (hashq-set! table 'boolean boolean?)
        (hashq-set! table 'cons pair?)
        (hashq-set! table 'list
                    (lambda (x) (or (not x) (null? x) (pair? x))))
        (hashq-set! table 'vector vector?)
        (hashq-set! table 'buffer bufferp)
        (hashq-set! table 'process processp)
        (hashq-set! table 'marker markerp)
        (hashq-set! table 'function procedure?)
        (hashq-set! table 'subr procedure?)
        table))

    (define (%eieio-type-more-specific? a b)
      ;; A small type hierarchy: a narrower builtin type beats a wider
      ;; one when both match.  Emacs's full type lattice is not carried;
      ;; the pairs the ported code uses are here.
      (let ((supers '((integer number)
                      (float number)
                      (character number)
                      (string sequence)
                      (vector sequence)
                      (cons list)
                      (string array)
                      (vector array)
                      (boolean symbol))))
        (or (memq b (cdr (assq a supers))) #f)))
    ;; ^ Emacs's `null' type as a `cl-defmethod' specializer. Emacs has
    ;;   one nil; this tree has two objects (`#f' and `'()`), and GOOPS'
    ;;   `<null>' class matches only the empty list - so the *type*
    ;;   travels as this marker and applicability tests both. Transient's
    ;;   `(cl-defmethod transient-format ((_ null)) "\n")' is the method
    ;;   that needs it.

    (define (%eieio-method-specializer stx datum)
      ;; One `cl-defmethod' argument as the class object GOOPS dispatches
      ;; on: a plain parameter is `<top>', and `(var CLASS)' is the class
      ;; variable `CLASS' names, in the caller's module (the same
      ;; identifier the old `define-method' expansion used). Emacs's
      ;; `null' and `t' type specializers become the marker above and
      ;; `<top>' respectively - `cl-generic.el' accepts types where
      ;; GOOPS accepts classes.
      (cond ((symbol? datum)
             (syntax <top>))
            ((and (pair? datum) (pair? (cdr datum)) (null? (cddr datum))
                  (symbol? (car datum)))
             (let ((class (cadr datum)))
               (cond ((eq? class 'null)
                      ;; The marker itself is a value in this library;
                      ;; the expansion needs an expression that answers
                      ;; it, so the identifier is spliced.
                      (syntax %eieio-null-specializer))
                     ((eq? class 't) (syntax <top>))
                     ;; Emacs's cl-generic `(derived-mode MODE)' type
                     ;; specializer (`cl-generic.el:1489'): the argument
                     ;; is a *symbol* naming a major mode derived from
                     ;; MODE. Magit's `magit-bookmark-get-buffer-create'
                     ;; specializes the mode symbol this way.
                     ((and (pair? class)
                           (eq? (car class) 'derived-mode)
                           (pair? (cdr class))
                           (null? (cddr class))
                           (symbol? (cadr class)))
                      (quasisyntax
                       (vector 'eieio-derived-mode
                               #,(datum->syntax stx
                                                (list 'quote (%eieio-unquote (cadr class)))))))
                     ;; Emacs's `(head VAL)' specializer (`cl-generic.el's
                     ;; head generalizer): the argument is a cons whose
                     ;; car is `eql' to VAL.
                     ((and (pair? class)
                           (eq? (car class) 'head)
                           (pair? (cdr class))
                           (null? (cddr class)))
                      (quasisyntax
                       (vector 'eieio-head
                               #,(datum->syntax stx
                                                (list 'quote (%eieio-unquote (cadr class)))))))
                     ;; Emacs's `(eql VALUE)' specializer (`cl-generic.el's
                     ;; eql generalizer): the argument is `eql' to VALUE.
                     ((and (pair? class)
                           (eq? (car class) 'eql)
                           (pair? (cdr class))
                           (null? (cddr class)))
                      (quasisyntax
                       (vector 'eieio-eql
                               #,(datum->syntax stx
                                                (list 'quote (%eieio-unquote (cadr class)))))))
                     ((and (symbol? class)
                           (not (hashq-ref %eieio-classes class))
                           (hashq-ref %eieio-builtin-types class))
                      (quasisyntax
                       (vector 'eieio-type
                               #,(datum->syntax stx (list 'quote class)))))
                     ((symbol? class) (%eieio-class-id stx class))
                     (else
                      (error "cl-defmethod: bad specializer: ~s" class)))))
            (else
             (error "cl-defmethod: bad argument: ~s" datum))))

    (define (%eieio-method-specifiers stx fixed tail?)
      ;; The specializer list `make <method>' is given. GOOPS spells a
      ;; method with required parameters plus `&optional'/`&rest' as an
      ;; *improper* list whose tail is not a pair (its own rest-only
      ;; methods carry the bare class), and its applicability test reads
      ;; that shape; a method with no tail is a proper list, so its
      ;; arity is exact.
      (let ((ids (map (lambda (d) (%eieio-method-specializer stx d))
                      fixed)))
        (if tail?
            (if (null? ids)
                (syntax <top>)
                (let loop ((ids (reverse ids)) (acc (syntax <top>)))
                  (if (null? ids)
                      acc
                      (loop (cdr ids)
                            (quasisyntax (cons #,(car ids) #,acc))))))
            (quasisyntax (list #,@ids)))))

    (define-syntax cl-defmethod
      ;; "(cl-defmethod NAME [QUALIFIER] (ARGS...) BODY...)".
      (lambda (stx)
        (define (expand name-datum parts)
          ;; PARTS is everything after NAME: [EXTRA] [QUALIFIER] ARGLIST
          ;; BODY...  `:extra' and its string are qualifiers too
          ;; (`cl-generic.el:563'), stored as `(:extra "name")' and
          ;; treated as a primary method by method combination.
          (if (null? parts)
              (error "cl-defmethod: bad syntax: ~s" (syntax->datum stx))
              (let-values
                  (((quals rest)
                    (let loop ((ps parts) (qs '()))
                      (if (and (pair? ps) (not (list? (car ps))))
                          (loop (cdr ps) (cons (car ps) qs))
                          (values (reverse qs) ps)))))
                (let* ((qualifier (cond ((null? quals) 'primary)
                                        ((eq? (car quals) ':extra) quals)
                                        ((null? (cdr quals)) (car quals))
                                        (else quals)))
                       (args-datum (if (pair? rest) (car rest) '()))
                       (body-datums (if (pair? rest) (cdr rest) '()))
                       (body-forms (map (lambda (b) (datum->syntax stx b))
                                      body-datums))
                     (body-forms (if (null? body-forms)
                                     (list (datum->syntax stx #f))
                                     body-forms))
                     ;; `cl-call-next-method' must carry the *call
                     ;; site's* lexical context, like the body that
                     ;; references it: a template literal here is a
                     ;; different identifier to psyntax than the
                     ;; caller's own spelling, and the body's reference
                     ;; would be unbound.
                     (cl-next-id (datum->syntax stx 'cl-call-next-method)))
                (unless (list? args-datum)
                  (error "cl-defmethod: bad argument list: ~s" args-datum))
                (call-with-values
                 (lambda () (%eieio-method-split args-datum))
                 (lambda (fixed optionals rest contexts)
                   (let* ((fixed-formals
                           (map (lambda (d)
                                  (datum->syntax
                                   stx (if (pair? d) (car d) d)))
                                fixed))
                          (tail? (or (pair? optionals) (and rest #t)))
                          (specifiers
                           (%eieio-method-specifiers stx fixed tail?))
                          (lambda-form
                           (cond
                            ((and (null? optionals) (not rest))
                             (quasisyntax
                              (lambda (next-method #,@fixed-formals)
                                (let ()
                                  (define (#,cl-next-id . %next-args)
                                    (apply next-method %next-args))
                                  #,@body-forms))))
                            ((and (null? optionals) rest)
                             (let ((rest-id (datum->syntax stx rest)))
                               (quasisyntax
                                (lambda (next-method #,@fixed-formals
                                                     . #,rest-id)
                                  (let ()
                                    (define (#,cl-next-id . %next-args)
                                      (apply next-method %next-args))
                                    #,@body-forms)))))
                            (else
                             ;; `&optional' (and possibly `&rest'):
                             ;; the method takes a rest list and the
                             ;; lambda list is unpacked from it,
                             ;; `cl--do-arglist''s way.
                             (let* ((g (datum->syntax
                                        stx (gensym "cl-method-rest")))
                                    (n (datum->syntax
                                        stx (gensym "cl-method-n")))
                                    (opt-bindings
                                     (let loop ((specs optionals) (i 0)
                                                (acc '()))
                                       (cond
                                        ((null? specs) (reverse acc))
                                        (else
                                         (let* ((spec (car specs))
                                                (var (if (pair? spec)
                                                         (car spec) spec))
                                                (init (and (pair? spec)
                                                           (pair? (cdr spec))
                                                           (cadr spec)))
                                                (svar (and (pair? spec)
                                                           (pair? (cddr spec))
                                                           (caddr spec)))
                                                (var-id (datum->syntax stx var))
                                                (value
                                                 (quasisyntax
                                                  (if (> #,n #,i)
                                                      (list-ref #,g #,i)
                                                      #,(if init
                                                            (datum->syntax
                                                             stx init)
                                                            (datum->syntax
                                                             stx #f)))))
                                                (new
                                                 (cons
                                                  (quasisyntax
                                                   (#,var-id #,value))
                                                  (if svar
                                                      (list
                                                       (quasisyntax
                                                        (#,(datum->syntax
                                                            stx svar)
                                                         (> #,n #,i))))
                                                      '()))))
                                           (loop (cdr specs) (+ i 1)
                                                 (append (reverse new)
                                                         acc)))))))
                                    (bindings
                                     (append
                                      (list (quasisyntax (#,n (length #,g))))
                                      opt-bindings
                                      (if rest
                                          (list
                                           (quasisyntax
                                            (#,(datum->syntax stx rest)
                                             (%eieio-rest-argument
                                              #,g
                                              #,(length optionals)))))
                                          '()))))
                               (quasisyntax
                                (lambda (next-method #,@fixed-formals . #,g)
                                  (let* (#,@bindings)
                                    (let ()
                                      (define (#,cl-next-id . %next-args)
                                        (apply next-method %next-args))
                                      #,@body-forms)))))))))
                     (quasisyntax
                      (%eieio-add-method!
                       (quote #,(datum->syntax stx name-datum))
                       (quote #,(datum->syntax stx qualifier))
                       #,specifiers
                       #,lambda-form
                       #,(length fixed)
                       #,(length optionals)
                       #,(and rest #t)
                       #,(datum->syntax stx (list 'quote contexts)))))))))))
        (syntax-case stx ()
          ((_ name rest ...)
           (expand (syntax->datum #'name)
                   (syntax->datum #'(rest ...)))))))

    ;;----------------------------------------------------------------
    ;; The `eieio' pcase pattern - `eieio.el:375'
    ;;----------------------------------------------------------------

    (pcase-defmacro eieio args
      ;; GNU Emacs's `(pcase-defmacro eieio (&rest fields))': "Pcase
      ;; patterns that match EIEIO object EXPVAL. Elements of FIELDS can
      ;; be of the form (NAME PAT) in which case the contents of field
      ;; NAME is matched against PAT, or they can be of the form NAME
      ;; which is a shorthand for (NAME NAME)."
      ;;
      ;; Emacs expands each field to `(app (eieio-oref _ ',name) ,pat)';
      ;; `eieio-oref' here is `oref', which quotes its own slot argument,
      ;; and the lambda binds the object under `%o'. The expansion is a
      ;; *datum*, as `pcase-defmacro' requires, and the names in it
      ;; (`oref', `eieio-object-p') resolve at the use site, so a library
      ;; using the pattern imports both.
      ;;--------------------------------------------------------------
      (cons 'and
            (cons '(pred eieio-object-p)
                  (map (lambda (field)
                         (if (and (pair? field)
                                  (pair? (cdr field))
                                  (null? (cddr field)))
                             (list 'app
                                   (list 'lambda (list '%o)
                                         (list 'oref '%o (car field)))
                                   (cadr field))
                             (list 'app
                                   (list 'lambda (list '%o)
                                         (list 'oref '%o field))
                                   field)))
                       args)))
    )
  )
)