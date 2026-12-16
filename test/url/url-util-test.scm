;; Tests for `(schemacs url url-util)': the percent-decoding half of
;; `lisp/url/url-util.el'.  Percent escapes match Emacs 31.1; this tree
;; decodes the bytes to Unicode directly rather than returning a unibyte
;; string.

(import (scheme base)
        (only (srfi 64) test-equal test-begin test-end)
        (only (schemacs url url-util) url-unhex url-unhex-string))

(test-begin "schemacs_url_util")

(test-equal "url-unhex"
  '(0 9 10 15 10)
  (map url-unhex (list #\0 #\9 #\a #\f #\A)))

(test-equal "percent decoding, newlines and non-escapes"
  '("a b/c" "€" "a+b" "a b c" "a\nb\rc" "a%zzb")
  (list (url-unhex-string "a%20b%2Fc")
        (url-unhex-string "%e2%82%ac")
        (url-unhex-string "a+b")
        (url-unhex-string "a%0Ab%0Dc")
        (url-unhex-string "a%0Ab%0Dc" #t)
        (url-unhex-string "a%zzb")))

(test-end)
