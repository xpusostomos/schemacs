;; Tests for `print.scm`'s Emacs object printer - `print.c`'s
;; `print_object`, the representation `eval-expression', `eval-last-sexp',
;; `eval-print-last-sexp' and `eval-region' echo with. Every expectation
;; is Emacs 31.1's own `(prin1-to-string OBJECT)`.
;;----------------------------------------------------------------------

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs print)
              print-object-to-string *print-length* *print-level*
              *print-quoted*))

(test-begin "schemacs_print_object")

(test-equal "nil is nil" "nil" (print-object-to-string #f))
(test-equal "the empty list is nil too" "nil" (print-object-to-string '()))
(test-equal "t is t" "t" (print-object-to-string #t))
(test-equal "an integer" "1" (print-object-to-string 1))
(test-equal "a string is quoted" "\"a\\\"b\""
            (print-object-to-string "a\"b"))
(test-equal "a proper list" "(1 2)" (print-object-to-string '(1 2)))
(test-equal "print-quoted: (quote a) is 'a" "'a"
            (print-object-to-string (list 'quote 'a)))
(test-equal "print-quoted: function is #'"
            "#'car"
            (print-object-to-string (list 'function 'car)))
(test-equal "a vector" "[1 2]" (print-object-to-string (vector 1 2)))
(test-equal "a character is its integer" "97" (print-object-to-string #\a))
(test-equal "an improper list" "(1 . 2)" (print-object-to-string (cons 1 2)))
(test-equal "print-length 2 elides" "(1 2 ...)"
            (parameterize ((*print-length* 2))
              (print-object-to-string '(1 2 3 4))))
(test-equal "print-level 1 elides nested lists" "(1 ...)"
            (parameterize ((*print-level* 1))
              (print-object-to-string '(1 (2 3)))))
(test-equal "print-quoted nil prints the form" "(quote a)"
            (parameterize ((*print-quoted* #f))
              (print-object-to-string (list 'quote 'a))))

(test-end "schemacs_print_object")
