;; Tests for `(schemacs net tramp-uu)' - GNU Emacs's `lisp/net/tramp-uu.el'.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs editfns) insert buffer-string point-min point-max)
        (only (schemacs net tramp-uu)
              tramp-uu-byte-to-uu-char tramp-uu-b64-char-to-byte
              tramp-uuencode-region))

(test-begin "schemacs_net_tramp_uu")

(test-equal "byte-to-uu-char maps zero to backquote and the rest to byte+32"
  '(96 33 127)
  (map char->integer
       (list (tramp-uu-byte-to-uu-char 0)
             (tramp-uu-byte-to-uu-char 1)
             (tramp-uu-byte-to-uu-char 95))))

(test-equal "the base64 character-to-byte table"
  '(0 26 63 62)
  (list (tramp-uu-b64-char-to-byte #\A)
        (tramp-uu-b64-char-to-byte #\a)
        (tramp-uu-b64-char-to-byte #\/)
        (tramp-uu-b64-char-to-byte #\+)))

(define (uu-string text)
  (with-temp-buffer
    (insert text)
    (tramp-uuencode-region (point-min) (point-max))
    (buffer-string)))

;; Every expected string was measured on Emacs 31.1 with `tramp-uu'.
(test-equal "uuencoding an empty region"
  "begin 600 xxx\n`\nend\n"
  (uu-string ""))

(test-equal "uuencoding one character"
  "begin 600 xxx\n!80``\n`\nend\n"
  (uu-string "a"))

(test-equal "uuencoding hello"
  "begin 600 xxx\n%:&5L;&\\`\n`\nend\n"
  (uu-string "hello"))

(test-equal "uuencoding sixty characters wraps with an M line"
  "begin 600 xxx\nM86%A86%A86%A86%A86%A86%A86%A86%A86%A86%A86%A86%A86%A86%A86%A\n/86%A86%A86%A86%A86%A\n`\nend\n"
  (uu-string (make-string 60 #\a)))

(test-equal "uuencoding a sentence"
  "begin 600 xxx\nL5&AE('%U:6-K(&)R;W=N(&9O>\"!J=6UP<R!O=F5R('1H92!L87IY(&1O9RX`\n`\nend\n"
  (uu-string "The quick brown fox jumps over the lazy dog."))

(test-equal "the encoder leaves point at the beginning"
  1
  (with-temp-buffer
    (insert "abc")
    (tramp-uuencode-region (point-min) (point-max))
    (point-min)))

(test-end "schemacs_net_tramp_uu")
