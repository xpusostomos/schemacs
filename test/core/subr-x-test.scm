;; Tests for `(schemacs core subr-x)' - `string-pad', whose first
;; caller here is git-rebase.el's key-binding table rewrite.
;; Every expectation is Emacs 31.1's own answer (`require 'subr-x').
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs core subr-x) string-pad string-truncate-left
       string-remove-prefix hash-table-keys)
 (only (schemacs fns) make-hash-table puthash))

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

;; `string-truncate-left' (`subr-x.el:116'), measured on Emacs 31.1
(test-equal "truncation prepends ... and keeps the tail"
  "...fgh"
  (string-truncate-left "abcdefgh" 6))
(test-equal "a string that fits is unchanged"
  "abc"
  (string-truncate-left "abc" 6))
(test-equal "a length of three leaves only the three dots"
  "...f"
  (string-truncate-left "abcdef" 3))


;; `string-remove-prefix' (`subr-x.el:137'), measured on Emacs 31.1
(test-equal "string-remove-prefix removes a present prefix"
  "bar" (string-remove-prefix "foo" "foobar"))
(test-equal "string-remove-prefix leaves a string without the prefix"
  "foo" (string-remove-prefix "bar" "foo"))
(test-equal "string-remove-prefix of the whole string answers empty"
  "" (string-remove-prefix "foo" "foo"))

(test-equal "hash-table-keys returns the keys in a list"
  '(#t #t #t)
  (let ((t (make-hash-table)))
    (puthash "a" 1 t)
    (puthash "b" 2 t)
    (let ((ks (hash-table-keys t)))
      (list (and (member "a" ks) #t)
            (and (member "b" ks) #t)
            (null? (hash-table-keys (make-hash-table)))))))

(test-end)
