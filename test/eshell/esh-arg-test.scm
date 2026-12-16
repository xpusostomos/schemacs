;; Tests for `(schemacs eshell esh-arg)': GNU Emacs's
;; `lisp/eshell/esh-arg.el'.  Expectations were measured on Emacs 31.1
;; with `(require 'esh-arg)' and `eshell-parse-arguments' in a temp
;; buffer; Emacs's nil printed `nil' is this tree's `'()` for a list
;; result and `#f' for a scalar.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) catch throw)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs editfns) insert point point-min point-max goto-char
              buffer-string char-after)
        (only (schemacs textprop) get-text-property)
        (only (schemacs fns) mapcar)
        (only (schemacs marker) marker-position marker-buffer)
        (only (schemacs buffer) get-buffer-create buffer-name with-current-buffer)
        (only (schemacs eshell esh-util) eshell--numeric-string-p)
        (only (schemacs eshell esh-arg)
              eshell-parse-arguments eshell-concat eshell-concat-1
              eshell-concat-groups eshell-prepare-splice
              eshell-quote-argument eshell-quote-backslash
              eshell-arg-delimiter eshell--special-ref-function
              eshell-special-ref-alist *eshell-special-ref-default*
              *eshell-term-as-value-function*
              eshell-escape-arg eshell-looking-at-backslash-return
              eshell-get-buffer eshell-get-marker
              eshell-insert-buffer-name eshell-insert-marker
              eshell-unescape-inner-double-quote
              *eshell-current-quoted*
              *eshell-nested-argument* *eshell-current-argument*
              *eshell-current-modifiers* *eshell-arg-listified*))

(test-begin "schemacs_eshell_esh_arg")

(define (parse s)
  (with-temp-buffer
    (insert s)
    (goto-char (point-min))
    (eshell-parse-arguments (point-min) (point-max))))

;;------------------------------------------------------------------
;; quoting and concatenation
;;------------------------------------------------------------------

(test-equal "eshell-quote-argument"
  "a\\ b\\;c"
  (eshell-quote-argument "a b;c"))

(test-equal "eshell-quote-backslash"
  (list "\\" "'\n'" "\\ " #f)
  (list (eshell-quote-backslash "a\\b" 1)
        (eshell-quote-backslash "a\nb" 1)
        (eshell-quote-backslash "a b" 1)
        (eshell-quote-backslash "ab" 1)))

(test-equal "eshell-concat mixes scalars and lists"
  '(("abc" "d") "12" "12")
  (list (eshell-concat #f "a" '("b") '("c" "d"))
        (eshell-concat #f "1" "2")
        (eshell-concat #t "1" "2")))

(test-assert "eshell-concat marks numeric results when unquoted"
  (and (eshell--numeric-string-p (eshell-concat #f 1 2))
       (not (eshell--numeric-string-p (eshell-concat #t 1 2)))))

(test-equal "eshell-concat-groups"
  '("a" "bc" "d" "ef" "g")
  (eshell-concat-groups #f '("a" "b") '("c" "d" "e") '("f" "g")))

(test-equal "eshell-concat-groups with a splice-shaped group"
  '("a" "bc" "de")
  (eshell-concat-groups #f '("a" "b") '("c" "d") '("e")))

(test-equal "eshell-prepare-splice"
  '((list "a") "b")
  (eshell-prepare-splice '("a" (eshell-splice-args "b" "c"))))

(test-equal "eshell-prepare-splice with no splice is nil"
  #f
  (eshell-prepare-splice '("a" "b")))

;;------------------------------------------------------------------
;; parse-arguments
;;------------------------------------------------------------------

(test-equal "simple words"
  '("foo" "bar")
  (parse "foo bar"))

(test-equal "double quoted string"
  '("hello world")
  (parse "\"hello world\""))

(test-equal "single quoted string"
  '("lit eral")
  (parse "'lit eral'"))

(test-equal "two single quotes inside a literal quote"
  '("a'b")
  (parse "'a''b'"))

(test-equal "empty double quote"
  '("")
  (parse "\"\""))

(test-equal "backslash-escaped character concatenates"
  '((eshell-concat #f "a" " " "b"))
  (parse "a\\ b"))

(test-equal "escaped newline drops out"
  '((eshell-concat #f "foo" "bar"))
  (parse "foo\\\nbar"))

(test-equal "numbers keep their number property"
  (list #t #t #t)
  (let ((r (parse "1 2 3")))
    (list (get-text-property 0 'number (car r))
          (get-text-property 0 'number (cadr r))
          (get-text-property 0 'number (caddr r)))))

(test-equal "a range becomes an eshell-concat form"
  '((eshell-concat #f "1" ".." "3"))
  (parse "1..3"))

(test-equal "range and number properties survive in the form"
  (list #t #t #t)
  (let* ((form (car (parse "1..3")))
         (s1 (caddr form))
         (sr (cadddr form))
         (s2 (car (cddddr form))))
    (list (get-text-property 0 'number s1)
          (get-text-property 0 'eshell-range sr)
          (get-text-property 0 'number s2))))

(test-equal "a repeated range token gets the unmark modifier"
  (list #f #t)
  (let ((form (car (parse "1..2..3"))))
    (list (eq? (car form) 'eshell-unmark-range-token)
          (equal? (cadr form)
                  '(eshell-concat #f "1" ".." "2" ".." "3")))))

(test-equal "a comment is dropped"
  '()
  (parse "# comment"))

(test-equal "a comment finishes the argument"
  '("a")
  (parse "a # comment"))

(test-equal "operators are parsed out"
  '("foo" (eshell-operator "&") "bar")
  (parse "foo&bar"))

(test-equal "several operators"
  '("a" (eshell-operator ";") "b" (eshell-operator "|") "cd")
  (parse "a;b|cd"))

(test-equal "a newline is the ';' operator"
  '("a" (eshell-operator ";") "b")
  (parse "a\nb"))

(test-equal "special references use the definition in the alist"
  (list #t '((VAL "foo") (VAL "bar")))
  (parameterize ((*eshell-term-as-value-function*
                  (lambda (term) (list 'VAL term))))
    (let ((r (parse "#<buffer foo bar>")))
      (list (eq? (car (car r)) eshell-get-buffer)
            (cdr (car r))))))

(test-equal "special references default to buffer"
  (list #t '((VAL "foo")))
  (parameterize ((*eshell-term-as-value-function*
                  (lambda (term) (list 'VAL term))))
    (let ((r (parse "#<foo>")))
      (list (eq? (car (car r)) eshell-get-buffer)
            (cdr (car r))))))

(test-equal "an incomplete double quote throws eshell-incomplete"
  '("\"" 1 ())
  (catch 'eshell-incomplete
    (lambda () (parse "\"abc"))
    (lambda (key value) value)))

(test-equal "an incomplete single quote throws eshell-incomplete"
  '("'" 1 ())
  (catch 'eshell-incomplete
    (lambda () (parse "'abc"))
    (lambda (key value) value)))

(test-equal "arg-begin and arg-end properties mark the argument"
  (list #t #t #t #t)
  (with-temp-buffer
    (insert "foo bar")
    (goto-char (point-min))
    (eshell-parse-arguments (point-min) (point-max))
    (list (get-text-property 1 'arg-begin)
          (get-text-property 4 'arg-end)
          (get-text-property 5 'arg-begin)
          (get-text-property 7 'arg-end))))

;;------------------------------------------------------------------
;; smaller helpers
;;------------------------------------------------------------------

(test-equal "eshell-arg-delimiter"
  (list #t #t #f)
  (with-temp-buffer
    (insert "a b")
    (goto-char (point-min))
    (list (and (eshell-arg-delimiter 2) #t)
          (and (eshell-arg-delimiter (point-max)) #t)
          (and (eshell-arg-delimiter 1) #t))))

(test-equal "eshell--special-ref-function reaches the default type"
  (list #t #t)
  (let ((f (eshell--special-ref-function #f 'creation-function))
        (g (eshell--special-ref-function
            (*eshell-special-ref-default*) 'creation-function)))
    (list (eq? f eshell-get-buffer) (eq? g f))))

(test-equal "eshell-escape-arg marks its string"
  (list "x" #t)
  (let ((s (eshell-escape-arg "x")))
    (list s (get-text-property 0 'escaped s))))

(test-equal "eshell-looking-at-backslash-return"
  (list #t #f)
  (with-temp-buffer
    (insert "a\\\n")
    (list (eshell-looking-at-backslash-return 2)
          (eshell-looking-at-backslash-return 1))))

(test-equal "eshell-get-buffer makes or finds a buffer"
  #t
  (let ((b (get-buffer-create " *esh-arg-test-buf*")))
    (eq? b (eshell-get-buffer " *esh-arg-test-buf*"))))

(test-equal "eshell-get-marker points into the named buffer"
  (list 5 " *esh-arg-test-buf*")
  (let ((b (get-buffer-create " *esh-arg-test-buf*")))
    (with-current-buffer b (insert "abcdef"))
    (let ((m (eshell-get-marker "5" " *esh-arg-test-buf*")))
      (list (marker-position m)
            (buffer-name (marker-buffer m))))))

(test-equal "eshell-insert-buffer-name inserts a quoted reference"
  "#<buffer a\\ b>"
  (with-temp-buffer
    (eshell-insert-buffer-name "a b")
    (buffer-string)))

(test-equal "eshell-insert-marker inserts a quoted reference"
  "#<marker 12 a\\ b>"
  (with-temp-buffer
    (eshell-insert-marker 12 "a b")
    (buffer-string)))

(test-equal "eshell-unescape-inner-double-quote"
  (list #t "a\"b")
  (with-temp-buffer
    (insert "a\\\"b")
    (goto-char (point-min))
    (parameterize ((*eshell-current-quoted* #t))
      (let ((s (eshell-unescape-inner-double-quote (point-max))))
        (list (equal? (point) (point-max)) s)))))

(test-end)
