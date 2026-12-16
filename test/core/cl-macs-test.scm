;; Tests for `(schemacs core cl-macs)' - the cl-macs.el subset
;; `magit-section.el' needs: `cl-defun' (with `cl--do-arglist''s
;; algorithm under it), `cl-flet'/`cl-flet*', `cl-letf'/`cl-letf*',
;; `cl-do'/`cl-do*'/
;; `cl-psetq', `cl-block'/`cl-return'/`cl-return-from',
;; `cl-typecase'/`cl-etypecase', `cl-assert' and `cl-typep'.
;;
;; Every expectation is Emacs 31.1's own answer, measured with
;; `emacs -Q --batch' `(require 'cl-lib)' first, in this tree's data
;; model: nil answers print as `#f' (this tree's false) or `()' (its
;; empty list), where Emacs prints nil.
;;
;; **Keyword arguments at a call site are quoted here**: Elisp's
;; `(f 1 :c 3)' evaluates `:c' as a self-evaluating keyword, while
;; Guile's `:c' is an ordinary symbol and a variable reference, so a
;; port writes `(f 1 ':c 3)'. Inside `cl-pushnew''s expansion the
;; macro quotes them itself.
;;
;; **`cl-typep''s `satisfies' spec takes a procedure object**, not a
;; symbol: Emacs resolves the symbol through the function obarray.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs core cl-macs)
 (only (schemacs core gv) setf)
 (only (schemacs subr) error-message-string)
 (only (schemacs symbol-props) get put))

(define (message-of thunk)
  ;; The tree's `error-message-string' renders the condition the way
  ;; Emacs's does ("Missing argument for :b"), where the raw object
  ;; carries Guile's `~a' template.
  (guard (e (#t (error-message-string e)))
    (thunk)))

(test-begin "schemacs_core_cl_macs_defun")

;;----------------------------------------------------------------------
;; `cl-defun' - required, optional (with svar), &rest, &key, &aux
;;----------------------------------------------------------------------
(cl-defun f1 (a &optional (b 10 b-p) &rest r &key (c 20) &allow-other-keys)
  (list a b b-p r c))
(test-equal "defun's optional default"
  '(1 10 #f () 20)
  (f1 1))
(test-equal "defun's optional value and svar"
  '(1 2 #t (3 :c 4 :d 5) 20)
  (f1 1 2 3 ':c 4 ':d 5))
(test-equal "defun's svar is nil when the optional was defaulted"
  '(1 2 #t (3 :d 4) 20)
  (f1 1 2 3 ':d 4))
(cl-defun g3 (a &optional b &rest r &key c) (list a b r c))
(test-equal "rest and key read the same tail"
  '(1 2 (:c 4) 4)
  (g3 1 2 ':c 4))
(cl-defun ao (a &key b &allow-other-keys) (list a b))
(test-equal "allow-other-keys ignores an unknown keyword"
  '(1 #f)
  (ao 1 ':c 2))
(cl-defun auxd (a &optional (b 2) &aux (d (* a b))) (list a b d))
(test-equal "aux binds after the optionals"
  '(3 2 6)
  (auxd 3))
(cl-defun docd (x) "doc" x)
(test-equal "defun keeps the docstring and answers the body's value"
  3
  (docd 3))

;;----------------------------------------------------------------------
;; `cl-defun''s key errors - cl-macs.el:671, :678
;;----------------------------------------------------------------------
(cl-defun zz (a &key b) b)
(test-equal "a keyword with no value"
  "Missing argument for :b"
  (message-of (lambda () (zz 1 ':b))))
(cl-defun zz2 (a &key b) b)
(test-equal "an unknown keyword"
  "Keyword argument :qq not one of (:b)"
  (message-of (lambda () (zz2 1 ':qq 2))))
(test-equal "a keyword lookup finds a key's value"
  2
  (zz2 1 ':b 2))
(cl-defun zz3 (a &key b &allow-other-keys) (list a b))
(test-equal "a keyword in a value position is not a key (plist-member)"
  '(1 #f)
  (zz3 1 ':x ':b))

(test-end "schemacs_core_cl_macs_defun")

(test-begin "schemacs_core_cl_macs_blocks_flet")

;;----------------------------------------------------------------------
;; `cl-block', `cl-return-from' and `cl-return'
;;----------------------------------------------------------------------
(test-equal "return-from leaves the block early"
  42
  (cl-block b (cl-return-from b 42) 99))
(test-equal "a block without a return answers its body"
  7
  (cl-block b 7))
(cl-defun h2 (x) (if (< x 0) (cl-return-from h2 'neg) (* 2 x)))
(test-equal "a defun is an implicit block"
  '(6 neg)
  (list (h2 3) (h2 -1)))
(test-equal "a block named nil takes `cl-return'"
  'early
  (cl-block nil (cl-return 'early) 'late))

;;----------------------------------------------------------------------
;; `cl-flet' and `cl-flet*' - local functions
;;----------------------------------------------------------------------
(test-equal "flet binds a local function"
  25
  (cl-flet ((sq (x) (* x x))) (sq 5)))
(test-equal "flet shadows an outer binding"
  25
  (let ((sq (lambda (x) 'outer)))
    (cl-flet ((sq (x) (* x x))) (sq 5))))
(test-equal "flet* sees the earlier local function"
  11
  (cl-flet* ((a (x) (+ x 1)) (b (x) (a (* x 2)))) (b 5)))
(test-equal "cl-flet's functions do not see each other (Emacs's docstring)"
  "Unbound variable: f"
  (message-of (lambda ()
                (eval '(cl-flet ((f (x) (* 2 x)) (g (x) (f x))) (g 3))
                      (current-module)))))
(test-equal "cl-flet*'s later function sees the earlier one"
  6
  (cl-flet* ((f (x) (* 2 x)) (g (x) (f x))) (g 3)))

(test-end "schemacs_core_cl_macs_blocks_flet")

(test-begin "schemacs_core_cl_macs_loops")

;;----------------------------------------------------------------------
;; `cl-do', `cl-do*' and `cl-psetq'
;;----------------------------------------------------------------------
(test-equal "do runs its body and answers the endtest's body"
  '(2 1 0)
  (cl-do ((i 0 (+ i 1)) (acc '() (cons i acc))) ((= i 3) acc)))
(test-equal "do* binds sequentially"
  '(3 6)
  (cl-do* ((i 0 (+ i 1)) (j (* i 2) (* i 2))) ((= i 3) (list i j))))
(test-equal "do with no endtest body answers nil"
  #f
  (cl-do ((i 0 (+ i 1))) ((= i 2))))
(test-equal "psetq swaps in parallel"
  '(2 1)
  (let ((p 1) (q 2))
    (cl-psetq p q q p)
    (list p q)))
(test-equal "psetq answers nil, as Emacs's does"
  #f
  (let ((p 1) (q 2)) (cl-psetq p q)))

(test-end "schemacs_core_cl_macs_loops")

(test-begin "schemacs_core_cl_macs_typecase")

;;----------------------------------------------------------------------
;; `cl-typecase' and `cl-etypecase' - cl-macs.el:862, :885
;;----------------------------------------------------------------------
(test-equal "typecase picks the matching clause"
  'int
  (cl-typecase 5 (string 'str) (integer 'int) (t 'other)))
(test-equal "typecase's float clause"
  'fl
  (cl-typecase 5.5 (float 'fl) (integer 'int)))
(test-equal "typecase with no match is nil"
  #f
  (cl-typecase 5.5 (string 'str)))
(test-equal "a clause with no body answers nil"
  #f
  (cl-typecase 5 (string) (integer) (t)))
(test-equal "otherwise is typecase's catch-all"
  'other
  (cl-typecase 'x (string 'str) (otherwise 'other)))
(test-equal "etypecase answers a matching clause"
  'str
  (cl-etypecase "x" (string 'str) (integer 'int)))
(test-equal "etypecase's error lists the types"
  "cl-etypecase failed: 5, (string)"
  (message-of (lambda () (cl-etypecase 5 (string 1)))))

(test-end "schemacs_core_cl_macs_typecase")

(test-begin "schemacs_core_cl_macs_assert")

;;----------------------------------------------------------------------
;; `cl-assert' - cl-macs.el:3662
;;----------------------------------------------------------------------
(test-equal "assert answers nil when the form holds"
  #f
  (cl-assert (> 2 1)))
(test-equal "assert renders the default message with the form"
  "Assertion failed: (= 1 2)"
  (message-of (lambda () (cl-assert (= 1 2)))))
(test-equal "assert with a string formats it with its arguments"
  "one is not 2"
  (message-of (lambda () (cl-assert (= 1 2) nil "one is not ~s" 2))))
(test-equal "assert's show-args of a constant-only form adds nothing"
  "Assertion failed: (= 1 2)"
  (message-of (lambda () (cl-assert (= 1 2) t))))
(test-equal "assert's show-args includes a variable argument's value"
  "Assertion failed: (integer? x), \"s\""
  (message-of (lambda () (let ((x "s")) (cl-assert (integer? x) t)))))

(test-end "schemacs_core_cl_macs_assert")

(test-begin "schemacs_core_cl_macs_typep")

;;----------------------------------------------------------------------
;; `cl-typep' - the type table and the spec forms
;;----------------------------------------------------------------------
(test-equal "the built-in type symbols"
  '(#t #t #t #t #t #t #t #f)
  (list (cl-typep 5 'integer)
        (cl-typep "s" 'string)
        (cl-typep '() 'list)
        (cl-typep '() 'null)
        (cl-typep 1.5 'float)
        (cl-typep (vector 1) 'vector)
        (cl-typep 5 'number)
        (cl-typep 5 'symbol)))
(test-equal "the spec forms"
  '(#t #t #t #t #t #t)
  (list (cl-typep 2 '(member 1 2 3))
        (cl-typep 5 '(not string))
        (cl-typep 5 '(and integer (not string)))
        (cl-typep 5 '(or string integer))
        (cl-typep 2 '(eql 2))
        (cl-typep 5 (list 'satisfies odd?))))
(test-equal "an unknown type is an error"
  "Unknown type: wozzle"
  (message-of (lambda () (cl-typep 5 'wozzle))))
(test-equal "a registered class name resolves through cl-deftype-satisfies"
  #t
  ;; This tree registers the *procedure*: Emacs stores a predicate
  ;; symbol and resolves it through the function obarray.
  (begin (put 'test-marker-class 'cl-deftype-satisfies
              (lambda (v) (eq? v 'x)))
         (cl-typep 'x 'test-marker-class)))

(test-end "schemacs_core_cl_macs_typep")

(test-begin "schemacs_core_cl_macs_letf")

;; GNU Emacs's `cl-letf' over a *symbol property* place - the shape
;; `magit-section.el''s `magit-thingatpt--git-revision' uses:
;;
;;   (cl-letf (((get 'git-revision 'beginning-op)
;;              (lambda () ...)))
;;     (bounds-of-thing-at-point 'git-revision))
;;
;; and back. Emacs 31.1's answers for the same sequence, measured
;; first; that the old value comes back is the whole point of the
;; macro.
(put 'cl-letf-probe 'prop 'old)
(test-equal "a (get SYM PROP) place shows the new value in the body"
  'new
  (cl-letf (((get 'cl-letf-probe 'prop) 'new))
    (get 'cl-letf-probe 'prop)))
(test-equal "and the old value is restored after it"
  'old
  (get 'cl-letf-probe 'prop))
(test-equal "a variable place binds the variable"
  '(2 1)
  (let ((x 1))
    (list (cl-letf ((x 2)) x) x)))
(test-equal "a set! inside the body is seen and returned"
  3
  (let ((x 1))
    (cl-letf ((x 2)) (set! x 3) x)))
(test-equal "cl-letf* applies its places in order"
  2
  (cl-letf* (((get 'cl-letf-probe 'prop) 1)
             ((get 'cl-letf-probe 'prop) 2))
    (get 'cl-letf-probe 'prop)))
(test-equal "a nested cl-letf restores the inner place first"
  'b
  (cl-letf (((get 'cl-letf-probe 'prop) 'a))
    (cl-letf (((get 'cl-letf-probe 'prop) 'b))
      (get 'cl-letf-probe 'prop))))
(test-equal "and the outer one after it"
  'old
  (get 'cl-letf-probe 'prop))
(test-end "schemacs_core_cl_macs_letf")

;;----------------------------------------------------------------------
;; cl-case - cl-macs.el:800
;;----------------------------------------------------------------------

(test-begin "schemacs_core_cl_macs_case")

(test-equal "a keylist picks its body"
  'two
  (cl-case 'b ((a) 'one) ((b c) 'two) (t 'three)))
(test-equal "a single atom is its own keylist"
  'hit
  (cl-case 'magit-head (magit-head 'hit) (t 'other)))
(test-equal "no matching clause answers nil" #f
  (cl-case 'z ((a) 'one) ((b c) 'two)))
(test-equal "otherwise is the catch-all"
  'other
  (cl-case 'z ((a) 'one) (otherwise 'other)))
(test-equal "keys are compared with memv, so characters match"
  'letter
  (cl-case #\b ((#\a) 'a) ((#\b #\c) 'letter) (t 'other)))
;; Emacs's cl-case makes a bodyless clause's body `(nil)'
;; (`(or (cdr c) '(nil))', cl-macs.el:847), so it answers nil.
(test-equal "a bodyless clause answers nil" #f
  (cl-case 'x ((x))))
(test-equal "the expression is evaluated once"
  '(1 two)
  (let ((n 0))
    (list (begin (set! n (+ n 1)) n)
          (cl-case (begin (set! n (+ n 1)) n)
            (2 'two)
            (t 'other)))))
;; A misplaced `otherwise` is the macro's own expansion-time error
;; (cl-macs.el:820); Guile expands each top-level form before evaluating
;; it, so it cannot be caught by a `guard` in the same file. It is
;; carried, not testable this way.
(test-end "schemacs_core_cl_macs_case")

;;----------------------------------------------------------------------
;; cl-loop - cl-macs.el:937 (the carried subset)
;;----------------------------------------------------------------------

(test-begin "schemacs_core_cl_macs_loop")

(test-equal "collect maps the list" '(2 4 6)
  (cl-loop for x in '(1 2 3) collect (* x 2)))
(test-equal "for-from/to/sum adds the range" 15
  (cl-loop for x from 1 to 5 sum x))
(test-equal "downto counts down" '(5 4 3 2 1)
  (cl-loop for x from 5 downto 1 collect x))
(test-equal "by steps" '(0 2 4 6 8 10)
  (cl-loop for x from 0 to 10 by 2 collect x))
(test-equal "repeat repeats" '(a a a)
  (cl-loop repeat 3 collect 'a))
(test-equal "when filters" '(2 4)
  (cl-loop for x in '(1 2 3 4) when (= 0 (modulo x 2)) collect x))
(test-equal "unless filters the other way" '(1 3 4)
  (cl-loop for x in '(1 2 3 4) unless (= x 2) collect x))
(test-equal "if/else collects both arms" '(other two other)
  (cl-loop for x in '(1 2 3)
           if (= x 2) collect 'two else collect 'other))
(test-equal "thereis stops at the first truthy value" 3
  (cl-loop for x in '(1 2 3) thereis (and (> x 2) x)))
(test-equal "always answers t when every clause holds" #t
  (cl-loop for x in '(1 2 3) always (> x 0)))
(test-equal "never answers nil when one holds" #f
  (cl-loop for x in '(1 2 3) never (> x 0)))
(test-equal "return ends the loop with its value" 'found
  (cl-loop for x in '(1 2 3) if (= x 2) return 'found))
(test-equal "with and finally" 6
  (cl-loop with acc = 0 for x in '(1 2 3)
           do (set! acc (+ acc x)) finally return acc))
(test-equal "collect into and sum into" '((1 2 3) 6)
  (cl-loop for x in '(1 2 3) collect x into a sum x into s
           finally return (list a s)))
(test-equal "across iterates a vector" '(1 2 3)
  (cl-loop for x across #(1 2 3) collect x))
(test-equal "for = then threads" '(1 2 4 8 16)
  (cl-loop for x = 1 then (* x 2) repeat 5 collect x))
(test-equal "chained and iterates in parallel" '((1 a) (2 b))
  (cl-loop for x in '(1 2) and y in '(a b) collect (list x y)))
(test-equal "maximize finds the largest" 5
  (cl-loop for x in '(1 5 3) maximize x))
(test-equal "minimize finds the smallest" 1
  (cl-loop for x in '(1 5 3) minimize x))
(test-equal "count counts truthy values" 2
  (cl-loop for x in '(1 2 3) count (> x 1)))
(test-equal "append flattens" '(1 2 3)
  (cl-loop for x in '((1) (2 3)) append x))
(test-equal "for ... on walks tails" '((1 2 3) (2 3) (3))
  (cl-loop for l on '(1 2 3) collect l))
(test-equal "named block returns early" 2
  (cl-loop named foo for x in '(1 2 3)
           if (= x 2) do (cl-return-from foo x) else collect x))
(test-equal "nested cl-loop" '(((1 a) (1 b)) ((2 a) (2 b)))
  (cl-loop for x in '(1 2)
           collect (cl-loop for y in '(a b) collect (list x y))))

(test-end "schemacs_core_cl_macs_loop")

;;----------------------------------------------------------------------
;; cl-defstruct - cl-macs.el:3053 (the :type list :named shape)
;;----------------------------------------------------------------------

(cl-defstruct (clmacs-test-struct (:type list) :named) a b)

(test-begin "schemacs_core_cl_macs_defstruct")

(test-equal "the constructor makes the tagged list"
  '(clmacs-test-struct 1 2)
  (make-clmacs-test-struct ':a 1 ':b 2))
(test-equal "unmentioned slots default to nil" '(clmacs-test-struct 1 #f)
  (make-clmacs-test-struct ':a 1))
(test-assert "the predicate accepts an instance"
  (clmacs-test-struct-p (make-clmacs-test-struct ':a 1)))
(test-assert "and rejects anything else"
  (not (clmacs-test-struct-p '(other 1 2))))
(test-equal "the accessors read slots" '(1 2)
  (let ((s (make-clmacs-test-struct ':a 1 ':b 2)))
    (list (clmacs-test-struct-a s) (clmacs-test-struct-b s))))
(test-equal "setf on an accessor writes the slot"
  '(clmacs-test-struct 1 7)
  (let ((s (make-clmacs-test-struct ':a 1 ':b 2)))
    (setf (clmacs-test-struct-b s) 7)
    s))
(test-equal "setf on cl-struct-slot-value writes the slot"
  '(clmacs-test-struct 1 9)
  (let ((s (make-clmacs-test-struct ':a 1 ':b 2)))
    (setf (cl-struct-slot-value 'clmacs-test-struct 'b s) 9)
    s))
(test-equal "cl-struct-slot-info lists the tag and slots"
  '((cl-tag-slot #f) (a #f) (b #f))
  (cl-struct-slot-info 'clmacs-test-struct))
(test-equal "cl-struct-slot-offset counts the tag" 2
  (cl-struct-slot-offset 'clmacs-test-struct 'b))
(test-equal "cl-struct-sequence-type is list" 'list
  (cl-struct-sequence-type 'clmacs-test-struct))
(test-equal "cl-struct-slot-value reads by name" 2
  (cl-struct-slot-value 'clmacs-test-struct 'b
                        (make-clmacs-test-struct ':a 1 ':b 2)))
(test-equal "the copier copies" '(clmacs-test-struct 1 2)
  (copy-clmacs-test-struct (make-clmacs-test-struct ':a 1 ':b 2)))

(test-end "schemacs_core_cl_macs_defstruct")
