;; Tests for `(schemacs core eieio)' - the GOOPS-backed EIEIO shim the
;; magit port stands on. Every expectation is Emacs 31.1's own answer,
;; measured with `emacs -Q --batch' `(require 'eieio)' on the same
;; fixture (see DEPARTURES.md's 2026-12-04 section), in this tree's
;; data model: nil prints as `#f' or `()'.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs core eieio)
 (schemacs core cl-macs)
 (only (schemacs subr) error-message-string)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set-buffer-local-value! with-current-buffer)
 (only (schemacs symbol-props) put)
 (only (scheme eval) eval))

(defclass test-animal ()
  ((name :initform "beast" :initarg :name)
   (sound :initform '())
   (legs)))

(defclass test-dog (test-animal)
  ((breed :initform "mutt" :initarg :breed)))

(test-begin "schemacs_core_eieio")

;;----------------------------------------------------------------------
;; Construction and slots
;;----------------------------------------------------------------------
(define a (test-animal ':name "cat"))
(test-equal "the constructor sets an :initarg slot"
  "cat" (oref a name))
(test-equal "an :initform slot has its default"
  '() (oref a sound))
(test-equal "a slot with neither is unbound"
  '(#f #t) (list (slot-boundp a 'legs) (slot-boundp a 'sound)))
(oset a legs 4)
(test-equal "oset answers the value it set"
  '(4 5 #t)
  (let ((before (oref a legs)))
    (list before (oset a legs 5) (slot-boundp a 'legs))))
(test-equal "slot-exists-p"
  '(#t #f) (list (slot-exists-p a 'name) (slot-exists-p a 'nope)))
(test-equal "an unknown initarg is an error"
  #t
  (guard (e (#t (if (string? (error-message-string e)) #t #f)))
    (make-instance 'test-animal ':nope 1)))
(test-equal "make-instance with no initargs"
  "beast" (oref (make-instance 'test-animal) name))

;;----------------------------------------------------------------------
;; Class predicates and names
;;----------------------------------------------------------------------
(test-equal "class-p"
  '(#t #f #f)
  (list (class-p 'test-animal) (class-p 'nope) (class-p "test-animal")))
(test-equal "eieio-object-p"
  '(#t #f)
  (list (eieio-object-p a) (eieio-object-p 5)))
(test-equal "eieio-object-class and its -name"
  '(test-animal test-animal)
  (list (eieio-object-class a) (eieio-object-class-name a)))

;;----------------------------------------------------------------------
;; A subclass inherits its superclass's initargs
;;----------------------------------------------------------------------
(define d (test-dog ':name "rex" ':breed "lab"))
(test-equal "a subclass instance"
  '(test-dog "rex" "lab")
  (list (eieio-object-class d) (oref d name) (oref d breed)))
(test-equal "cl-typep against the class and its superclass"
  '(#t #t #f)
  (list (cl-typep d 'test-dog) (cl-typep d 'test-animal)
        (cl-typep a 'test-dog)))

;;----------------------------------------------------------------------
;; `with-slots'
;;----------------------------------------------------------------------
(test-equal "with-slots binds the slots as locals"
  '("cat" ())
  (with-slots (name sound) a (list name sound)))
(test-equal "with-slots with no slots"
  'ok
  (with-slots () a 'ok))

;;----------------------------------------------------------------------
;; `cl-defgeneric' and `cl-defmethod'
;;----------------------------------------------------------------------
(cl-defgeneric test-speak (x))
(cl-defmethod test-speak ((x test-animal))
  (list 'animal (oref x name)))
(cl-defmethod test-speak ((x test-dog))
  (list 'dog (oref x breed)))
(cl-defmethod test-speak ((x eieio-default-superclass))
  'other)
(test-equal "the most specific method wins"
  '((animal "cat") (dog "lab"))
  (list (test-speak a) (test-speak d)))
(cl-defgeneric test-kind (x))
(cl-defmethod test-kind ((x eieio-default-superclass)) 'eieio-object)
(test-equal "a method on eieio-default-superclass catches every object"
  'eieio-object
  (test-kind a))
(cl-defgeneric test-zero ())
(cl-defmethod test-zero () 'zero)
(test-equal "a generic with no arguments"
  'zero
  (test-zero))
(cl-defmethod test-speak ((x test-animal) extra)
  (list 'extra extra))
(test-equal "a plain parameter after a specializer"
  '(extra 9)
  (test-speak a 9))

(test-end "schemacs_core_eieio")

;;----------------------------------------------------------------------
;; cl-defgeneric's default method takes an &optional - the fix
;;----------------------------------------------------------------------
;;
;; `cl-generic.el' expands a `cl-defgeneric' body into a `cl-defmethod';
;; the port emitted a GOOPS `define-method' with the arglist at face
;; value, so `&optional' became a formal. Measured before the fix: the
;; two calls below raised on the missing argument; after it they answer
;; the default body's values, exactly as Emacs does.

(test-begin "schemacs_core_eieio_generic_optional")

(cl-defgeneric test-optional-generic (&optional noerror)
  (if noerror 'none 'yes))

(test-equal "the default method's optional defaults to nil"
  'yes
  (test-optional-generic))
(test-equal "and takes the argument"
  'none
  (test-optional-generic #t))

(defclass test-optional-thing () ())
(cl-defmethod test-optional-generic ((x test-optional-thing) &optional noerror)
  (list 'thing noerror))

(test-equal "a specializer still wins over the default method"
  '(thing #f)
  (test-optional-generic (make-instance 'test-optional-thing)))

(test-end "schemacs_core_eieio_generic_optional")

;;----------------------------------------------------------------------
;; `clone', `oref-default', `:abstract' - the EIEIO pieces transient.el
;; uses (2026-12-05). Every expectation is Emacs 31.1's, measured with
;; `(require 'eieio)' on the same classes.
;;----------------------------------------------------------------------
(test-begin "schemacs_core_eieio_clone_abstract")
(defclass test-clone-target ()
  ((a :initarg :a :initform 1)
   (b :initform (list 2))
   (definition :allocation :class :initform #f)))
(let ((o (test-clone-target ':a 5)))
  (test-equal "oref, the class default, and the object default"
    '(5 (2) 1 1 #f)
    (list (oref o a) (oref o b)
          (oref-default test-clone-target a)
          (oref-default o a)
          (oref-default test-clone-target definition))))
(let* ((o (test-clone-target ':a 5))
       (p (clone o))
       (q (clone o ':a 7)))
  (test-equal "clone copies slots, takes initargs, and is shallow"
    '(5 7 #t)
    (list (oref p a) (oref q a) (eq? (oref o b) (oref p b)))))
(defclass test-abstract () () "doc" :abstract t)
(test-assert "an abstract class cannot be instantiated"
  (guard (e (#t #t))
    (test-abstract)
    #f))
(defclass test-abstract-subclass (test-abstract) ((x :initform 3)))
(test-equal "a concrete subclass of an abstract class is fine"
  3 (oref (test-abstract-subclass) x))
(test-end "schemacs_core_eieio_clone_abstract")

(test-begin "schemacs_core_eieio_classes")
;;--------------------------------------------------------------
;; The EIEIO behaviours transient.el's runtime stands on: the class
;; predicates `defclass' generates, `child-of-class-p', the
;; `slot-makeunbound' it calls in `transient--init-objects', and
;; `cl-call-next-method' (the `transient--init-suffix-key' methods
;; chain through it). Every expectation measured on Emacs 31.1 first.
;;--------------------------------------------------------------
(defclass test-gen-a () ((x :initform 1)))
(defclass test-gen-b (test-gen-a) ())
(defclass test-gen-c (test-gen-b) ())

(let ((a (test-gen-a)) (b (test-gen-b)) (c (test-gen-c)))
  (test-equal "the generated NAME-p is the exact class"
    '(#t #f #f)
    (list (test-gen-b-p b) (test-gen-b-p c) (test-gen-b-p a)))
  (test-equal "and NAME--eieio-childp accepts subclasses"
    '(#t #t #f)
    (list (test-gen-b--eieio-childp b)
          (test-gen-b--eieio-childp c)
          (test-gen-b--eieio-childp a))))

(test-equal "child-of-class-p is membership in the precedence list"
  '(#t #f #t)
  (list (child-of-class-p 'test-gen-b 'test-gen-a)
        (child-of-class-p 'test-gen-a 'test-gen-b)
        (child-of-class-p 'test-gen-a 'test-gen-a)))
(test-equal "child-of-class-p accepts the constructor as the class"
  #t (child-of-class-p test-gen-b test-gen-a))
(test-equal "child-of-class-p of a non-class is an error"
  #t
  (guard (e (#t #t))
    (child-of-class-p 'no-such-class 'test-gen-a)
    #f))

(test-equal "slot-makeunbound unbinds a bound slot"
  '(#t #f)
  (let ((o (test-gen-a)))
    (let ((was (slot-boundp o 'x)))
      (slot-makeunbound o 'x)
      (list was (slot-boundp o 'x)))))

(cl-defgeneric test-gen-desc (object))
(cl-defmethod test-gen-desc ((o test-gen-a)) "A")
(cl-defmethod test-gen-desc ((o test-gen-b))
  (list "B" (cl-call-next-method)))
(test-equal "cl-call-next-method with no arguments reuses them"
  '("B" "A")
  (test-gen-desc (test-gen-b)))

(cl-defgeneric test-gen-pair (object value))
(cl-defmethod test-gen-pair ((o test-gen-a) y) (list 'a y))
(cl-defmethod test-gen-pair ((o test-gen-b) y)
  (list 'b (cl-call-next-method o (+ y 1))))
(test-equal "cl-call-next-method can pass new arguments"
  '(b (a 6))
  (test-gen-pair (test-gen-b) 5))
(test-end "schemacs_core_eieio_classes")

;;----------------------------------------------------------------------
;; Method qualifiers, and a `cl-defmethod' with no `cl-defgeneric'
;;----------------------------------------------------------------------
;;
;; `:around' is what transient.el's Format section is built on, and it
;; is why a generic here is a wrapper procedure over a hidden GOOPS
;; generic: GOOPS has no qualifiers. The order is CLOS's - an around
;; wraps the before methods, the primary and the after methods; the
;; before methods are most specific first and the after methods least
;; specific first. Every expectation was measured on Emacs 31.1 with
;; `(require 'eieio)' on the same classes, and the fourth pins that
;; `cl-defmethod' defines the generic when no `cl-defgeneric' has
;; (`cl-generic-define-method' does the same).
;;----------------------------------------------------------------------
(test-begin "schemacs_core_eieio_qualifiers")

(define test-qual-log '())

(cl-defgeneric test-qual-desc (object))
(cl-defmethod test-qual-desc ((o test-gen-a))
  (set! test-qual-log (cons 'primary-a test-qual-log)) "A")
(cl-defmethod test-qual-desc ((o test-gen-b))
  (set! test-qual-log (cons 'primary-b test-qual-log)) "B")
(cl-defmethod test-qual-desc :around ((o test-gen-a))
  (set! test-qual-log (cons 'around-a test-qual-log))
  (cl-call-next-method))
(cl-defmethod test-qual-desc :around ((o test-gen-b))
  (set! test-qual-log (cons 'around-b test-qual-log))
  (cl-call-next-method))
(cl-defmethod test-qual-desc :before ((o test-gen-a))
  (set! test-qual-log (cons 'before-a test-qual-log)))
(cl-defmethod test-qual-desc :before ((o test-gen-b))
  (set! test-qual-log (cons 'before-b test-qual-log)))
(cl-defmethod test-qual-desc :after ((o test-gen-a))
  (set! test-qual-log (cons 'after-a test-qual-log)))
(cl-defmethod test-qual-desc :after ((o test-gen-b))
  (set! test-qual-log (cons 'after-b test-qual-log)))
(test-equal "an :around wraps before, primary and after, CLOS's order"
  '("B" (around-b around-a before-b before-a primary-b after-a after-b))
  (let ((value (test-qual-desc (test-gen-b))))
    (list value (reverse test-qual-log))))

(cl-defgeneric test-qual-args (object value))
(cl-defmethod test-qual-args ((o test-gen-a) value) (list 'primary value))
(cl-defmethod test-qual-args :around ((o test-gen-a) value)
  (cl-call-next-method o (+ value 1)))
(test-equal "an :around can pass new arguments down"
  '(primary 6)
  (test-qual-args (test-gen-a) 5))

(cl-defmethod test-auto-generated ((o test-gen-a)) 'generated)
(test-equal "a cl-defmethod with no cl-defgeneric defines the generic"
  '(#t generated)
  (list (procedure? test-auto-generated)
        (test-auto-generated (test-gen-a))))

(cl-defgeneric test-redef (object))
(cl-defmethod test-redef ((o test-gen-a)) 'specific)
(cl-defgeneric test-redef (object) 'default)
(test-equal "methods survive a later cl-defgeneric"
  '(specific default)
  (list (test-redef (test-gen-a)) (test-redef 42)))

(test-end "schemacs_core_eieio_qualifiers")

;;----------------------------------------------------------------------
;; `&context' specializers - cl-generic.el's
;;
;; Measured on Emacs 31.1: a child mode's context method beats its
;; parent's, a mode derived from the named mode matches, a stranger runs
;; the plain method, and a method with an added context is more specific
;; than the same method without one.
;;----------------------------------------------------------------------
(test-begin "schemacs_core_eieio_context")

(put 'eieio-test-child 'derived-mode-parent 'eieio-test-parent)
(put 'eieio-test-sibling 'derived-mode-parent 'eieio-test-parent)

(cl-defgeneric etc-f () 'plain)
(cl-defmethod etc-f (&context (major-mode eieio-test-parent)) 'parent)
(cl-defmethod etc-f (&context (major-mode eieio-test-child)) 'child)

(define (etc-in-mode mode)
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (set-buffer-local-value! b 'major-mode mode)
      (parameterize ((*current-buffer* b))
        (etc-f)))))

(test-equal "a context method dispatches on the buffer's major mode"
  '(child parent parent plain)
  (list (etc-in-mode 'eieio-test-child)
        (etc-in-mode 'eieio-test-parent)
        (etc-in-mode 'eieio-test-sibling)
        (etc-in-mode 'fundamental-mode)))

(cl-defgeneric etc-g (x))
(cl-defmethod etc-g (x) 'plain)
(cl-defmethod etc-g (x &context (major-mode eieio-test-parent)) 'contexted)

(test-equal "a method with an added context is more specific"
  '(contexted contexted plain)
  (let ((in (lambda (mode)
              (let ((b (allocate-buffer)))
                (with-current-buffer b
                  (set-buffer-local-value! b 'major-mode mode)
                  (parameterize ((*current-buffer* b)) (etc-g 1)))))))
    (list (in 'eieio-test-parent) (in 'eieio-test-child)
          (in 'fundamental-mode))))

(test-equal "a context on an unsupported variable signals"
  #t
  (guard (e (#t #t))
    (eval '(cl-defmethod etc-f (&context (buffer-name eieio-test-parent))
               'nope)
          (current-module))
    #f))

(test-end "schemacs_core_eieio_context")

;;----------------------------------------------------------------------
;; `(derived-mode MODE)' type specializers, and method redefinition
;;
;; `cl-generic.el`'s derived-mode generalizer (`:1489`): a method on
;; `(X (derived-mode PARENT))` matches any *mode symbol* whose parent
;; chain includes PARENT. Emacs's own generic redefinition replaces the
;; old method (`cl--generic-member-method`), which the shim's first
;; version got wrong (it dropped the method); measured on Emacs 31.1.
;;----------------------------------------------------------------------
(test-begin "schemacs_core_eieio_derived_mode")

(put 'eieio-test-child 'derived-mode-parent 'eieio-test-parent)

(cl-defgeneric edm-create (x (mode (derived-mode eieio-test-parent)))
  'fallback)
(cl-defmethod edm-create (x (mode (derived-mode eieio-test-parent))) 'yes)

(test-equal "a derived-mode specializer matches a child mode's symbol"
  '(yes yes)
  (list (edm-create 1 'eieio-test-child)
        (edm-create 1 'eieio-test-parent)))

(test-equal "it refuses a symbol outside the parent chain"
  #t
  (guard (e (#t #t))
    (edm-create 1 'fundamental-mode)
    #f))

(cl-defgeneric edm-redefine () 'first)
(cl-defmethod edm-redefine () 'one)
(cl-defmethod edm-redefine () 'two)

(test-equal "redefining a method replaces it"
  'two
  (edm-redefine))

(test-end "schemacs_core_eieio_derived_mode")

;;----------------------------------------------------------------------
;; `(head VALUE)' specializers and `(eql VALUE)' contexts
;;
;; Added for `project.el': `project-root` dispatches on `(head
;; transient)` and `(head vc)`, and the `project-root` method that
;; avoids itself uses `&context (project--within-roots-fallback (eql
;; nil))`. Measured on Emacs 31.1's cl-generic.
;;----------------------------------------------------------------------
(test-begin "schemacs_core_eieio_head_eql")

(cl-defgeneric hq-head (x) 'plain)
(cl-defmethod hq-head ((x (head transient))) 'transient)

(test-equal "a head specializer matches the car of a cons"
  '(transient plain)
  (list (hq-head (cons 'transient "/tmp/x/"))
        (hq-head (cons 'vc "/tmp/x/"))))

(define *hq-flag* (make-parameter #f))
(register-eieio-context-reader! 'hq-flag (lambda () (*hq-flag*)))
(cl-defgeneric hq-eql (x) 'base)
(cl-defmethod hq-eql (x &context (hq-flag (eql #f))) 'unset)
(cl-defmethod hq-eql (x &context (hq-flag (eql 'yes))) 'yes)

(test-equal "an eql context selects by equality, nil matching ()"
  '(unset unset yes base)
  (list (parameterize ((*hq-flag* #f)) (hq-eql 1))
        (parameterize ((*hq-flag* '())) (hq-eql 1))
        (parameterize ((*hq-flag* 'yes)) (hq-eql 1))
        (parameterize ((*hq-flag* 'other)) (hq-eql 1))))

(test-end "schemacs_core_eieio_head_eql")

;;----------------------------------------------------------------------
;; Built-in type and `(eql VALUE)' specializers
;;
;; Added for `esh-io.el', whose `eshell-get-target' and
;; `eshell-output-object-to-target' methods specialize on `string',
;; `symbol', `process', `marker' and `(eql t)'.  Errors on Emacs 31.1's
;; cl-generic are `(str sym int eqt num)'.
;;----------------------------------------------------------------------
(test-begin "schemacs_core_eieio_type_eql")

(cl-defgeneric hq-type (x) 'plain)
(cl-defmethod hq-type ((x string)) 'str)
(cl-defmethod hq-type ((x symbol)) 'sym)
(cl-defmethod hq-type ((x integer)) 'int)
(cl-defmethod hq-type ((x (eql #t))) 'eqt)
(cl-defmethod hq-type ((x number)) 'num)

(test-equal "builtin type and eql specializers dispatch in specificity order"
  '(str sym int eqt num plain)
  (list (hq-type "ab") (hq-type 'foo) (hq-type 5) (hq-type #t)
        (hq-type 1.5) (hq-type '())))

(test-end "schemacs_core_eieio_type_eql")
