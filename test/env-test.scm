(import
 (scheme base)
 (scheme char)
 (schemacs env)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 )

;; env.el's tests: `substitute-env-vars'. The expected answers are
;; Emacs's, taken from the docstring and from what the C does with the
;; regexp - `$NAME' terminated by a non-name character, `${NAME}',
;; `$$' for a literal dollar, and an undefined variable replaced by the
;; empty string unless the caller says otherwise.

(test-begin "env")

;; `$NAME' runs to the first character that is not a letter, digit or
;; underscore - so in "ab$cd-x" the variable is `cd', not `cd-x'.
(test-equal "a name ends at a non-name character"
  "ab-x-replaced"
  (substitute-env-vars "ab$cd-x-replaced"))

(test-equal "a defined variable is replaced"
  (string-append "ab" (or (getenv "HOME") "") "-x")
  (substitute-env-vars "ab$HOME-x"))

(test-equal "the braced form is replaced"
  (string-append (or (getenv "HOME") "") "/y")
  (substitute-env-vars "${HOME}/y"))

;; "Use `$$' to insert a single dollar sign."
(test-equal "$$ is one dollar sign" "$" (substitute-env-vars "$$"))
(test-equal "$$ among text" "a$b" (substitute-env-vars "a$$b"))

;; "references to undefined environment variables are replaced by the
;; empty string" when WHEN-UNDEFINED is nil
(test-equal "an undefined variable becomes empty"
  "a-b" (substitute-env-vars "a$nosuchvariable-b"))

;; "If it is non-nil and not a function, references to undefined
;; variables are left unchanged."
(test-equal "an undefined variable is left standing"
  "a$nosuchvariable-b" (substitute-env-vars "a$nosuchvariable-b" #t))

;; "if it is a function, the function is called with the variable's name
;; as argument, and should return the text with which to replace it"
(test-equal "a function decides what an undefined variable becomes"
  "a<nosuchvariable>-b"
  (substitute-env-vars "a$nosuchvariable-b"
                       (lambda (var) (string-append "<" var ">"))))

;; a value holding a `$' is not substituted again - the scan moves past
;; what it put in
(test-assert "a substituted value is not rescanned"
  (let ((home (getenv "HOME")))
    (string=? (substitute-env-vars "$HOME$HOME")
              (string-append home home))))


;;----------------------------------------------------------------------
;; process-environment, getenv and setenv - env.el:106-214
;;----------------------------------------------------------------------

(define (copy-environment)
  ;; `(copy-sequence process-environment)', which this library does not
  ;; export; the tests need their own so `setenv' writes a scratch list.
  (list-copy (*process-environment*)))

(test-end "env")

(test-begin "env_environment")

(parameterize ((*process-environment* (list "MAGIT_TEST_A=one" "MAGIT_TEST_B")))
  (test-equal "getenv reads process-environment" "one"
    (getenv "MAGIT_TEST_A"))
  (test-equal "a lone name means the variable is removed" #f
    (getenv "MAGIT_TEST_B"))
  (test-equal "a variable not named there is nil" #f
    (getenv "MAGIT_TEST_C"))
  (test-equal "substitute-env-vars reads the same list"
    "-one-"
    (substitute-env-vars "-$MAGIT_TEST_A-")))

(test-equal "the value setenv answers is the new one" "two"
  (parameterize ((*process-environment* (copy-environment)))
    (setenv "MAGIT_TEST_D" "two")))
;; setenv answers VALUE; read the list separately, in another extent.
(test-equal "setenv added the entry"
  '("MAGIT_TEST_D=two")
  (parameterize ((*process-environment* (list)))
    (setenv "MAGIT_TEST_D" "two")
    (*process-environment*)))
(test-equal "setenv replaces an existing entry in place"
  '("MAGIT_TEST_D=three" "OTHER=x")
  (parameterize ((*process-environment* (list "MAGIT_TEST_D=two" "OTHER=x")))
    (setenv "MAGIT_TEST_D" "three")
    (*process-environment*)))
;; setenv calls setenv-internal with KEEP-EMPTY t (`env.el:189'), so an
;; unset leaves a lone NAME entry - a "negative" entry, which removes
;; the variable from the child's environment - rather than dropping the
;; entry from the list.
(test-equal "setenv with nil leaves a lone name entry"
  '("MAGIT_TEST_D" "OTHER=x")
  (parameterize ((*process-environment* (list "MAGIT_TEST_D=two" "OTHER=x")))
    (setenv "MAGIT_TEST_D" #f)
    (*process-environment*)))
(test-equal "setenv-internal with keep-empty leaves a lone name"
  '("MAGIT_TEST_E" "OTHER=x")
  (setenv-internal (list "MAGIT_TEST_E=two" "OTHER=x")
                   "MAGIT_TEST_E" #f #t))
(test-equal "setting a name containing = is an error" 'raised
  (guard (e (#t 'raised))
    (setenv "A=B" "c")))
(test-equal "the return value of unsetting is nil" #f
  (parameterize ((*process-environment* (list "MAGIT_TEST_F=1")))
    (setenv "MAGIT_TEST_F" #f)))

(test-equal "with-environment-variables binds during the body" "v"
  (parameterize ((*process-environment* (list)))
    (with-environment-variables (("MAGIT_TEST_G" "v"))
      (getenv "MAGIT_TEST_G"))))
(test-equal "and restores after it" #f
  (parameterize ((*process-environment* (list)))
    (with-environment-variables (("MAGIT_TEST_G" "v"))
      #f)
    (getenv "MAGIT_TEST_G")))
(test-equal "the outer list is not modified"
  '("KEEP=1")
  (parameterize ((*process-environment* (list "KEEP=1")))
    (with-environment-variables (("MAGIT_TEST_H" "v")) #f)
    (*process-environment*)))

(test-equal "child environment keeps the first definition of a name"
  '("TERM=dumb" "A=1" "B=2")
  (parameterize ((*process-environment*
                  (list "TERM=dumb" "A=1" "TERM=xterm-256color" "B=2" "A=3")))
    (let loop ((l (%child-environment "/tmp/x")) (r '()))
      (cond ((null? l) (reverse r))
            ((string-prefix? "PWD=" (car l)) (loop (cdr l) r))
            (else (loop (cdr l) (cons (car l) r)))))))

(test-equal "a lone name before a value removes it"
  '("B=2")
  (parameterize ((*process-environment* (list "A" "A=1" "B=2")))
    (let loop ((l (%child-environment "/tmp/x")) (r '()))
      (cond ((null? l) (reverse r))
            ((string-prefix? "PWD=" (car l)) (loop (cdr l) r))
            (else (loop (cdr l) (cons (car l) r)))))))

(test-equal "PWD is corrected when the initial environment had one"
  (list (string-append "PWD=/tmp/x"))
  (parameterize ((*process-environment* (list "PWD=/old" "A=1")))
    (let loop ((l (%child-environment "/tmp/x/")) (r '()))
      (cond ((null? l) (reverse r))
            ((string-prefix? "PWD=" (car l)) (loop (cdr l) (cons (car l) r)))
            (else (loop (cdr l) r))))))

(test-end "env_environment")
