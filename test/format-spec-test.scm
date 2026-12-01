;; Tests for `(schemacs format-spec)' - GNU Emacs's `lisp/format-spec.el'.
;;
;; Every expectation is what `emacs -Q --batch' answers for the same
;; call (Emacs 31.1, `(require 'format-spec)'), with two host
;; differences the tests are written around: a specification's keys are
;; characters here where Emacs uses the character *integer*, and the
;; invalid-character error's quotes are the tree's backtick pair where
;; Emacs's `text-quoting-style' renders curly quotes (the general
;; error-quoting departure, not this function's).

(import
 (scheme base)
 (scheme char)
 (only (guile) setvbuf)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs format-spec) format-spec format-spec-make)
 (only (schemacs textprop) put-text-property get-text-property)
 (only (schemacs editfns) propertize)
 (only (schemacs fns) substring-no-properties)
 (only (schemacs subr) error-message-string string-prefix-p))

(setvbuf (current-output-port) 'none)

(test-begin "schemacs_editor_format_spec")

;; ------------------------------------------------------------------
;; the plain substitutions

(test-equal "a %-spec is replaced by its alist entry"
  "su - bob ls"
  (format-spec "su - %u %l"
               (list (cons #\u "bob") (cons #\l "ls"))))

(test-equal "%% is one percent sign"
  "100% of it"
  (format-spec "100%% of %s" (list (cons #\s "it"))))

(test-equal "a missing spec is an error"
  #t
  (guard (e (#t (string-prefix-p "Invalid format character"
                                 (error-message-string e))))
    (format-spec "a%zb" #f)))

(test-equal "a trailing % is the invalid-format-string error"
  #t
  (guard (e (#t (string-prefix-p "Invalid format string"
                                 (error-message-string e))))
    (format-spec "abc%" #f)))

;; ------------------------------------------------------------------
;; flags, width and precision (`format-spec--do-flags')

(test-equal "flags, width and precision are the C's"
  "   ab|ab   |00042|1bc|qEF"
  (format-spec "%5s|%-5s|%05d|%^abc|%_DEF"
               (list (cons #\s "ab") (cons #\d 42) (cons #\^ "x")
                     (cons #\a 1) (cons #\b 2) (cons #\c 3)
                     (cons #\D "Q") (cons #\E "R") (cons #\F "S"))))

(test-equal "a space flag pads to the width"
  "a   heb"
  (format-spec "a% 5.2xb" (list (cons #\x "hello"))))

(test-equal "a < flag chops the left of an over-wide string"
  "a   lob"
  (format-spec "a%<5.2xb" (list (cons #\x "hello"))))

(test-equal "a > flag chops the right"
  "a   heb"
  (format-spec "a%>5.2xb" (list (cons #\x "hello"))))

(test-equal "a precision shorter than the width pads"
  "a   hib"
  (format-spec "a%5.10xb" (list (cons #\x "hi"))))

(test-equal "a precision with no width truncates"
  "ahelb"
  (format-spec "a%.3xb" (list (cons #\x "hello"))))

;; ------------------------------------------------------------------
;; IGNORE-MISSING (`format-spec'`s third argument)

(test-equal "ignore leaves an unknown spec verbatim"
  '("a%zb" "a%zb")
  (list (format-spec "a%zb" #f 'ignore)
        (format-spec "a%zb" #f 'x)))

(test-equal "delete removes an unknown spec"
  "ab"
  (format-spec "a%zb" #f 'delete))

(test-equal "only nil, ignore and delete collapse %%"
  '("a%b" "a%b" "a%b" "a%%b")
  (list (format-spec "a%%b" #f)
        (format-spec "a%%b" #f 'ignore)
        (format-spec "a%%b" #f 'delete)
        (format-spec "a%%b" #f 'x)))

;; ------------------------------------------------------------------
;; SPLIT and a function-valued substitution

(test-equal "split answers one string per spec, in order"
  '("a" "X" "b")
  (format-spec "a%xb" (list (cons #\x "X")) #f #t))

(test-equal "a function entry is called, in the caller's buffer"
  "aFNb"
  (format-spec "a%fb" (list (cons #\f (lambda () "FN")))))

;; ------------------------------------------------------------------
;; text properties: FORMAT's are copied, a %-spec's go to the
;; substitution

(test-equal "a %-spec's properties land on its substitution"
  '("abXYc" (#f #f "spec" "spec" #f #f))
  (let ((s (string-copy "ab%xc")))
    (put-text-property 2 4 'help-echo "spec" s)
    (let ((r (format-spec s (list (cons #\x "XY")))))
      (list (substring-no-properties r)
            (map (lambda (i) (get-text-property i 'help-echo r))
                 '(0 1 2 3 4 5))))))

(test-equal "FORMAT's own properties run over the whole result"
  '(bold bold bold bold bold #f)
  (let ((r (format-spec (propertize "ab%xc" 'face 'bold)
                        (list (cons #\x "XY")))))
    (map (lambda (i) (get-text-property i 'face r)) '(0 1 2 3 4 5))))

;; ------------------------------------------------------------------
;; `format-spec-make'

(test-equal "format-spec-make turns a property list into the alist"
  '((#\a . "1") (#\b . "2"))
  (format-spec-make #\a "1" #\b "2"))

(test-equal "an odd property list is an error"
  #t
  (guard (e (#t (string-prefix-p "Invalid list of pairs"
                                 (error-message-string e))))
    (format-spec-make #\a)))

(test-end "schemacs_editor_format_spec")
