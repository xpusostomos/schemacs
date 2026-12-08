;; Tests for `(schemacs lread)' - `read-from-string' (`lread.c:2403').
;;
;; Every expectation is Emacs 31.1's own answer for the same call,
;; measured with `emacs -Q --batch' first. Two departures of the tree's
;; are visible in them:
;;
;;   * the *reader* is Scheme's, the same one `eval-expression` and
;;     `eval-region` use (`lread.sld`'s header): `?a` and `#'x` are not
;;     Elisp syntax here;
;;   * a returned cons's cdr is the exact end position as an integer,
;;     which is Emacs's `(OBJECT . POSITION)'.
;;
;; Nil START (the optional argument given as nil) is 0, as Emacs's
;; `Fread_from_string' treats it, and a negative START or END counts
;; from the end of STRING.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs lread) read-from-string)
 (only (schemacs subr) error-message-string))

(test-begin "schemacs_lread")

;;----------------------------------------------------------------------
;; The plain reads, and where they stopped
;;----------------------------------------------------------------------
(test-equal "a list reads to its closing paren"
  (cons '(a b) 5)
  (read-from-string "(a b)"))
(test-equal "START is absolute"
  (cons '(a b) 7)
  (read-from-string "xx(a b)" 2))
(test-equal "an END bounds the read"
  (cons '(a b) 7)
  (read-from-string "xx(a b)" 2 7))
(test-equal "a string reads with its quotes removed"
  (cons "hi" 4)
  (read-from-string "\"hi\"" 0 4))
(test-equal "the reader stops at the first form"
  (cons 'a 1)
  (read-from-string "a b" 0 3))
(test-equal "a negative START counts from the end"
  (cons 'c 3)
  (read-from-string "abc" -1))
(test-equal "a negative END counts from the end"
  (cons 'ab 2)
  (read-from-string "abc" 0 -1))
(test-equal "a false START (Elisp nil) is 0"
  (cons 'a 1)
  (read-from-string "a" #f 1))
(test-equal "a false START with an END"
  (cons 'a 1)
  (read-from-string "ab" #f 1))
(test-equal "an empty-list START (the other nil) is 0 too"
  (cons 'a 1)
  (read-from-string "a" (quote ()) 1))

;;----------------------------------------------------------------------
;; The errors - the C's own three
;;----------------------------------------------------------------------
(test-equal "an empty range is end-of-file"
  "End of file during parsing"
  (guard (e (#t (error-message-string e)))
    (read-from-string "abc" 2 2)))
(test-equal "an empty string is end-of-file"
  "End of file during parsing"
  (guard (e (#t (error-message-string e)))
    (read-from-string "")))
(test-equal "an unfinished form is end-of-file"
  "End of file during parsing"
  (guard (e (#t (error-message-string e)))
    (read-from-string "(a")))
(test-equal "a START past the end is args-out-of-range"
  "Args out of range: \"abc\", 9, nil"
  (guard (e (#t (error-message-string e)))
    (read-from-string "abc" 9)))
(test-equal "an inverted range is args-out-of-range"
  "Args out of range: \"abc\", 2, 1"
  (guard (e (#t (error-message-string e)))
    (read-from-string "abc" 2 1)))
(test-equal "an invalid token is invalid-read-syntax"
  "Invalid read syntax: \")\""
  (guard (e (#t (error-message-string e)))
    (read-from-string ")")))
(test-equal "an invalid # object is invalid-read-syntax"
  "Invalid read syntax: \"#<\""
  (guard (e (#t (error-message-string e)))
    (read-from-string "#<")))
(test-equal "a negative START past the beginning is args-out-of-range"
  "Args out of range: \"abc\", -4, nil"
  (guard (e (#t (error-message-string e)))
    (read-from-string "abc" -4)))

(test-end "schemacs_lread")
