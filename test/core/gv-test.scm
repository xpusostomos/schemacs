;; Tests for `(schemacs core gv)': the part of GNU Emacs's
;; `lisp/emacs-lisp/gv.el' this tree carries - `incf' and `decf' over
;; the generalized places it has (a variable and `(get SYMBOL
;; PROPERTY)'), and the `cl-incf'/`cl-decf' spellings that alias them.
;;
;; Every expectation is GNU Emacs 31.1's own answer, measured with
;; `emacs -Q --batch' first. The place table is the subset boundary
;; `gv.scm`'s header names: a place that is neither a variable nor
;; `(get SYM PROP)' has no expander here, where Emacs's `gv-letplace'
;; has one per kind.
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs core gv)
 (schemacs core cl-lib)
 (schemacs symbol-props))

(test-begin "schemacs_core_gv_incf_decf")

(test-equal "incf a variable, and its value"
            '(2 2)
            (let ((x 1))
              (list (incf x) x)))
(test-equal "incf a variable with a delta"
            '(6 6)
            (let ((x 1))
              (list (incf x 5) x)))
(test-equal "incf a variable with a negative delta"
            '(-2 -2)
            (let ((x 1))
              (list (incf x -3) x)))
(test-equal "decf a variable, and its value"
            '(4 4)
            (let ((x 5))
              (list (decf x) x)))
(test-equal "decf a variable with a delta"
            '(3 3)
            (let ((x 5))
              (list (decf x 2) x)))
(test-equal "the delta is evaluated once"
            '(3 1 3)
            (let ((n 0) (x 1))
              (list (incf x (begin (set! n (+ n 1)) 2)) n x)))

(test-equal "incf a (get SYM PROP) place"
            '(8 8)
            (begin
              (put 'gv-test-a 'p 5)
              (list (incf (get 'gv-test-a 'p) 3)
                    (get 'gv-test-a 'p))))
(test-equal "incf a get place with no delta"
            '(6 6)
            (begin
              (put 'gv-test-a 'p 5)
              (list (incf (get 'gv-test-a 'p))
                    (get 'gv-test-a 'p))))
(test-equal "decf a (get SYM PROP) place"
            '(3 3)
            (begin
              (put 'gv-test-a 'p 5)
              (list (decf (get 'gv-test-a 'p) 2)
                    (get 'gv-test-a 'p))))

(test-equal "cl-incf is incf"
            '(2 2)
            (let ((x 1))
              (list (cl-incf x) x)))
(test-equal "cl-decf is decf"
            '(2 2)
            (let ((x 3))
              (list (cl-decf x) x)))
(test-equal "cl-incf with a delta"
            '(7 7)
            (let ((x 2))
              (list (cl-incf x 5) x)))

(test-end "schemacs_core_gv_incf_decf")
