;; Tests for `(schemacs core cl-lib)' - the one cl-lib.el macro
;; `magit-section.el' uses, `cl-pushnew'. Every expectation is Emacs
;; 31.1's own answer, measured with `emacs -Q --batch' `(require
;; 'cl-lib)' before the port was written.
;;
;; The rows print this tree's data model: a place that is empty is `()',
;; and a boolean is `#t'/`#f' where Emacs prints t/nil.
;;
;; **A PLACE that is not a symbol is an expansion-time error** (this
;; tree has no `gv' machinery), so it cannot be caught by `guard' and
;; has no row here; `cl-pushnew' signals while the form is expanded,
;; which is the byte-compiler's behaviour in Emacs for a bad place.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs core cl-lib))

(test-begin "schemacs_core_cl_lib")

;;----------------------------------------------------------------------
;; `cl-pushnew' - cl-lib.el:130
;;----------------------------------------------------------------------
(test-equal "pushnew conses a new item and answers the place"
  '((3 1 2) (3 1 2))
  (let ((l (list 1 2)))
    (list (cl-pushnew 3 l) l)))
(test-equal "pushnew leaves a list that already holds the item"
  '((1 2) (1 2))
  (let ((l (list 1 2)))
    (list (cl-pushnew 2 l) l)))
(test-equal "pushnew's eql test finds a same-valued float"
  '((1.0 2) (1.0 2))
  (let ((l (list 1.0 2)))
    (list (cl-pushnew 1.0 l) l)))
(test-equal "pushnew's eql test does not find an equal string"
  '(("a" "a") ("a" "a"))
  (let ((l (list "a")))
    (list (cl-pushnew "a" l) l)))
(test-equal "pushnew with :test"
  '(("A" "a") ("A" "a"))
  (let ((l (list "a")))
    (list (cl-pushnew "A" l ':test equal?) l)))
(test-equal "pushnew with :key keeps a list whose key is present"
  '(((1 2)) ((1 2)))
  (let ((l (list (list 1 2))))
    (list (cl-pushnew (list 1 9) l ':key car) l)))
(test-equal "pushnew answers the place's new value, not the item"
  #t
  (let ((l (list 1)))
    (eq? (cl-pushnew 2 l) l)))

(test-equal "pushnew on a generalized place (car)"
  '((2 1) (2 1))
  (let ((cells (list (list 1))))
    (list (cl-pushnew 2 (car cells)) (car cells))))
(test-equal "pushnew on a generalized place with :test"
  '(("b" "a") ("b" "a"))
  (let ((cells (list (list "a"))))
    (list (cl-pushnew "b" (car cells) ':test equal?) (car cells))))

(test-end "schemacs_core_cl_lib")
