;; Tests for `(schemacs core cl-extra)' - `cl-coerce', the one function
;; `magit-section.el' uses from cl-extra.el. Every expectation is Emacs
;; 31.1's own answer, measured with `emacs -Q --batch' `(require
;; 'cl-lib)' first, in this tree's data model: a string's elements are
;; character *codes* (`(cl-coerce "ab" 'list)' is `(97 98)' in Emacs
;; too), and nil answers print as `()' where Emacs prints nil.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs core cl-extra)
 (only (schemacs subr) error-message-string))

(test-begin "schemacs_core_cl_extra")

;;----------------------------------------------------------------------
;; The list, vector and string arms - cl-extra.el:46
;;----------------------------------------------------------------------
(test-equal "a string coerces to a list of character codes"
  '(97 98)
  (cl-coerce "ab" 'list))
(test-equal "a vector coerces to a list"
  '(1 2)
  (cl-coerce (vector 1 2) 'list))
(test-equal "a list is its own coercion"
  '(1 2)
  (cl-coerce '(1 2) 'list))
(test-equal "an empty list is its own coercion"
  '()
  (cl-coerce '() 'list))
(test-equal "a string coerces to a vector of character codes"
  (vector 97 98)
  (cl-coerce "ab" 'vector))
(test-assert "a vector is returned unchanged"
  (let ((v (vector 1 2))) (eq? v (cl-coerce v 'vector))))
(test-equal "a vector of characters coerces to a string"
  "ab"
  (cl-coerce (vector #\a #\b) 'string))
(test-equal "a string is its own string coercion"
  "ab"
  (cl-coerce "ab" 'string))
(test-equal "a list coerces to a string"
  "ab"
  (cl-coerce '(#\a #\b) 'string))

;;----------------------------------------------------------------------
;; The character and float arms
;;----------------------------------------------------------------------
(test-equal "a one-character string coerces to its code"
  97
  (cl-coerce "a" 'character))
(test-equal "a symbol coerces to its name's character code"
  97
  (cl-coerce 'a 'character))
(test-equal "an integer coerces to a float"
  1.0
  (cl-coerce 1 'float))
(test-assert "a float is returned as itself"
  (let ((f 1.5)) (eqv? f (cl-coerce f 'float))))
(test-equal "the cl-typep arm answers the object unchanged"
  5
  (cl-coerce 5 'integer))

;;----------------------------------------------------------------------
;; The error arm
;;----------------------------------------------------------------------
(test-equal "an impossible coercion signals Emacs's message"
  "Can't coerce s to type integer"
  (guard (e (#t (error-message-string e)))
    (cl-coerce "s" 'integer)))

(test-end "schemacs_core_cl_extra")
