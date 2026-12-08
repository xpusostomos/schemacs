;; Tests for `(schemacs thingatpt)' - `lisp/thingatpt.el'.
;;
;; Every expectation is Emacs 31.1's own answer, measured with
;; `emacs -Q --batch' `(require 'thingatpt)' over the same fixture and
;; the same positions; the differential (every field at 20 positions,
;; both `forward-thing' movers at 7, `thing-at-point-looking-at') was
;; identical before these rows were taken from it. In this tree's data
;; model a `thing' is a *string* (as it is in Emacs's `thing-at-point'),
;; `symbol-at-point' answers a symbol, `number-at-point' an integer or
;; false, and `bounds-of-thing-at-point' a `(BEG . END)' pair.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs buffer) allocate-buffer *current-buffer*)
 (only (schemacs editfns) insert goto-char point)
 (only (schemacs textprop) put-text-property get-text-property)
 (only (schemacs thingatpt)
       thing-at-point bounds-of-thing-at-point forward-thing
       symbol-at-point number-at-point thing-at-point-looking-at))

(define %fixture
  (string-append
   "foo bar 42 baz\n"
   "(a b c) file.txt http://example.com/x joe@example.com\n"
   "uuid 123e4567-e89b-12d3-a456-426614174000 end"))

(define (with-fixture thunk)
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b))
      (insert %fixture)
      (thunk b))))

(define (at p thunk)
  (with-fixture (lambda (b)
                  (goto-char p)
                  (thunk))))

(test-begin "schemacs_thingatpt")

;;----------------------------------------------------------------------
;; The things, at the positions the differential measured
;;----------------------------------------------------------------------
(test-equal "a word is a string"
  "foo"
  (at 1 (lambda () (thing-at-point 'word))))
(test-equal "a word's bounds"
  '(1 . 4)
  (at 1 (lambda () (bounds-of-thing-at-point 'word))))
(test-equal "THE word thing is a symbol here too"
  'foo
  (at 1 (lambda () (symbol-at-point))))
(test-equal "a number is an integer"
  42
  (at 9 (lambda () (number-at-point))))
(test-equal "a number's bounds"
  '(9 . 11)
  (at 9 (lambda () (bounds-of-thing-at-point 'number))))
(test-equal "a line includes its newline"
  "foo bar 42 baz\n"
  (at 1 (lambda () (thing-at-point 'line #t))))
(test-equal "a sexp is its text"
  "foo"
  (at 1 (lambda () (thing-at-point 'sexp #t))))
(test-equal "a list is its text"
  "(a b c)"
  (at 17 (lambda () (thing-at-point 'list #t))))
(test-equal "a file name at point"
  "file.txt"
  (at 24 (lambda () (thing-at-point 'filename #t))))
(test-equal "no list outside one"
  #f
  (at 28 (lambda () (thing-at-point 'list #t))))
(test-equal "a URL"
  "http://example.com/x"
  (at 33 (lambda () (thing-at-point 'url #t))))
(test-equal "a URL is also a file name - the filename thing is loose"
  "http://example.com/x"
  (at 33 (lambda () (thing-at-point 'filename #t))))
(test-equal "an e-mail address"
  "joe@example.com"
  (at 60 (lambda () (thing-at-point 'email #t))))
(test-equal "a UUID"
  "123e4567-e89b-12d3-a456-426614174000"
  (at 75 (lambda () (thing-at-point 'uuid #t))))
(test-equal "a UUID is an sexp"
  "123e4567-e89b-12d3-a456-426614174000"
  (at 75 (lambda () (thing-at-point 'sexp #t))))
(test-equal "no bounds where there is no thing"
  #f
  (at 16 (lambda () (bounds-of-thing-at-point 'word))))
(test-equal "the symbol at a '/' is the whole run"
  (string->symbol "//example")
  (at 40 (lambda () (symbol-at-point))))

;;----------------------------------------------------------------------
;; `forward-thing', through the movers the C registers
;;----------------------------------------------------------------------
(test-equal "forward-whitespace moves to the end of the run"
  '(5 9 21 54 75)
  (let ((out '()))
    (for-each
     (lambda (p)
       (with-fixture
        (lambda (b)
          (goto-char p)
          (forward-thing 'whitespace)
          (set! out (cons (point) out)))))
     '(1 5 20 33 70))
    (reverse out)))
(test-equal "forward-word moves to the end of the word"
  '(4 8 11 18 22 37 74)
  (let ((out '()))
    (for-each
     (lambda (p)
       (with-fixture
        (lambda (b)
          (goto-char p)
          (forward-thing 'word)
          (set! out (cons (point) out)))))
     '(1 5 9 16 20 33 70))
    (reverse out)))

;;----------------------------------------------------------------------
;; The one anchored search, and the properties switch
;;----------------------------------------------------------------------
(test-equal "thing-at-point-looking-at answers t just after a match"
  #t
  (at 8 (lambda () (thing-at-point-looking-at "bar" 500))))
(test-equal "thing-at-point-looking-at refuses a match elsewhere"
  #f
  (at 1 (lambda () (thing-at-point-looking-at "bar" 500))))
(test-equal "NO-PROPERTIES strips the face"
  "foo"
  (with-fixture
   (lambda (b)
     (put-text-property 1 4 'face 'bold b)
     (goto-char 1)
     (thing-at-point 'word #t))))
(test-assert "with NO-PROPERTIES nil the face comes back"
  (with-fixture
   (lambda (b)
     (put-text-property 1 4 'face 'bold b)
     (goto-char 1)
     (let ((text (thing-at-point 'word)))
       (and (string? text)
            (eq? 'bold (get-text-property 0 'face text)))))))

(test-end "schemacs_thingatpt")
