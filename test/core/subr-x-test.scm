;; Tests for `(schemacs core subr-x)' - `string-pad', whose first
;; caller here is git-rebase.el's key-binding table rewrite.
;; Every expectation is Emacs 31.1's own answer (`require 'subr-x').
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs core subr-x) string-pad))

(test-begin "schemacs_core_subr_x")

(test-equal "padding goes to the end, with a space by default"
  "abc  "
  (string-pad "abc" 5))

(test-equal "a padding character may be given"
  "abc00"
  (string-pad "abc" 5 #\0))

(test-equal "a true START pads at the start"
  "  abc"
  (string-pad "abc" 5 #f #t))

(test-equal "a longer string is returned unchanged"
  "abcdef"
  (string-pad "abcdef" 3))

(test-equal "an empty string pads entirely"
  "--"
  (string-pad "" 2 #\- #t))

(test-assert "a negative length is the natnump error"
  (guard (e (#t #t))
    (string-pad "x" -1)
    #f))

(test-end)
