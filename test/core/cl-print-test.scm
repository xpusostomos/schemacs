;; Tests for `(schemacs core cl-print)' - the generic printer the magit
;; port needs (`cl-prin1-to-string' and the `cl-print-object' method
;; magit-section defines). Every expectation is Emacs 31.1's own answer,
;; measured with `emacs -Q --batch' `(require 'cl-print)', in this
;; tree's data model: `'()' prints `()' where Emacs prints `nil' (the
;; standing print.c departure).
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-equal test-begin test-end)
 (schemacs core cl-print)
 (schemacs core eieio)
 (only (schemacs print) princ))

(defclass cl-print-test-thing ()
  ((label :initform "x" :initarg :label)))

(test-begin "schemacs_core_cl_print")

;;----------------------------------------------------------------------
;; The default method - Emacs's prin1
;;----------------------------------------------------------------------
(test-equal "a list"
  "(1 2 3)" (cl-prin1-to-string '(1 2 3)))
(test-equal "a quoted form prints with the quote"
  "'a" (cl-prin1-to-string '(quote a)))
(test-equal "a dotted pair"
  "(1 . 2)" (cl-prin1-to-string '(1 . 2)))
(test-equal "nested structure"
  "(1 (2 . 3) \"s\" sym)"
  (cl-prin1-to-string '(1 (2 . 3) "s" sym)))
(test-equal "a string is quoted and escaped"
  "\"a\\nb\"" (cl-prin1-to-string "a\nb"))
(test-equal "a number"
  "42" (cl-prin1-to-string 42))
(test-equal "the empty list is this tree's ()"
  "()" (cl-prin1-to-string '()))

;;----------------------------------------------------------------------
;; A class's own method, and dispatch inside a list
;;----------------------------------------------------------------------
(cl-defmethod cl-print-object ((object cl-print-test-thing) stream)
  (princ (string-append "#<thing " (oref object label) ">") stream))
(test-equal "the object's cl-print-object method runs"
  "#<thing hi>"
  (cl-prin1-to-string (cl-print-test-thing ':label "hi")))
(test-equal "and it runs for an element of a list"
  "(1 #<thing in>)"
  (cl-prin1-to-string (list 1 (cl-print-test-thing ':label "in"))))

(test-end "schemacs_core_cl_print")
