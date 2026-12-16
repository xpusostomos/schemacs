;; Tests for `(schemacs eshell em-extpipe)': GNU Emacs's `lisp/eshell/em-extpipe.el'.
;; Expectations marked Emacs are measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`), loading `em-extpipe`.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) procedure-name)
        (only (schemacs subr) with-temp-buffer error-message-string)
        (only (schemacs buffer) current-buffer local-variable-p hook-value)
        (only (schemacs editfns) insert point-min point-max)
        (only (schemacs eshell esh-arg)
              eshell-arg-initialize eshell-parse-argument-hook
              eshell-special-chars-outside-quoting)
        (only (schemacs eshell esh-io) eshell-io-initialize)
        (only (schemacs eshell esh-cmd)
              eshell-cmd-initialize eshell-parse-command
              eshell-pre-rewrite-command-hook)
        (only (schemacs eshell esh-proc) eshell-proc-initialize)
        (only (schemacs eshell em-extpipe)
              eshell-extpipe-initialize eshell-parse-external-pipeline
              eshell-rewrite-external-pipeline eshell-external-pipeline)
        (only (schemacs callproc) shell-file-name shell-command-switch))

(test-begin "schemacs_eshell_em_extpipe")

(define (normalize x)
  (cond
   ((procedure? x)
    (let ((n (procedure-name x)))
      (cond ((symbol? n) n)
            ((string? n) (string->symbol n))
            (else 'procedure))))
   ((pair? x) (cons (normalize (car x)) (normalize (cdr x))))
   (else x)))

(define (parse input)
  (with-temp-buffer
    (insert input)
    (eshell-arg-initialize)
    (eshell-io-initialize)
    (eshell-cmd-initialize)
    (eshell-proc-initialize)
    (eshell-extpipe-initialize)
    (let ((result (eshell-parse-command
                   (cons (point-min) (point-max)) #f #f)))
      (normalize (car (cdr (car (cdr result))))))))

(set! shell-file-name "sh")
(set! shell-command-switch "-c")

(test-equal "initialize adds '*' to the special chars and orders both hooks"
  (list #t #t #t #t #t)
  (with-temp-buffer
    (eshell-extpipe-initialize)
    (list (if (memv #\* (eshell-special-chars-outside-quoting)) #t #f)
          (if (local-variable-p eshell-parse-argument-hook
                                (current-buffer)) #t #f)
          (if (local-variable-p eshell-pre-rewrite-command-hook
                                (current-buffer)) #t #f)
          (eq? (car (hook-value eshell-parse-argument-hook))
               eshell-parse-external-pipeline)
          (eq? (car (hook-value eshell-pre-rewrite-command-hook))
               eshell-rewrite-external-pipeline))))

(test-equal "an unrewritten external pipeline signals"
  "Unhandled external pipeline in input text"
  (guard (e (else (error-message-string e)))
    (eshell-external-pipeline "foo *| bar")))

;;------------------------------------------------------------------
;; The parse matrix from Emacs's em-extpipe-tests.el.
;;------------------------------------------------------------------

(test-equal "external pipeline to a file"
  '(eshell-named-command "sh" (list "-c" "echo \"bar\" | rev >temp"))
  (parse "echo \"bar\" *| rev >temp"))

(test-equal "eshell pipeline into an external command"
  '(eshell-execute-pipeline
    '((eshell-named-command "echo" (list "bar"))
      (eshell-named-command "sh" (list "-c" "rev >temp"))))
  (parse "echo \"bar\" | rev *>temp"))

(test-equal "pipeline of external then eshell command"
  '(eshell-execute-pipeline
    '((eshell-named-command "sh" (list "-c" "foo | bar"))
      (eshell-named-command "baz" (list "-d"))))
  (parse "foo *| bar | baz -d"))

(test-equal "eshell output redirection is excluded and kept"
  '(progn
    (ignore
     (eshell-set-output-handle 1 'overwrite (eshell-get-buffer "temp")))
    (eshell-named-command "sh"
                          (list "-c" "echo \"bar\" | rev")))
  (parse "echo \"bar\" *| rev >#<buffer temp>"))

(test-equal "an Eshell-specific redirect before the pipeline belongs to sh"
  '(eshell-named-command
    "sh" (list "-c" "foo | bar >#<buffer quux> baz"))
  (parse "foo *| bar >#<buffer quux> baz"))

(test-equal "an Eshell-specific redirect before the star is part of the pipeline"
  '(eshell-named-command
    "sh" (list "-c" "foo >#<buffer quux> | bar baz"))
  (parse "foo >#<buffer quux> *| bar baz"))

(test-equal "multiple trailing redirections are excluded"
  '(progn
    (ignore
     (eshell-set-output-handle 1 'overwrite (eshell-get-buffer "quux")))
    (ignore
     (eshell-set-output-handle 1 'append (get-process "other")))
    (eshell-named-command "sh"
                          (list "-c" "foo | bar")))
  (parse "foo *| bar >#<buffer quux> >>#<process other>"))

(test-equal "a non-Eshell redirect stays in the pipeline"
  '(eshell-execute-pipeline
    '((progn
        (ignore
         (eshell-set-output-handle 1 'overwrite "/dev/kill"))
        (eshell-named-command "sh"
                              (list "-c" "foo | bar")))
      (eshell-named-command "baz")))
  (parse "foo *| bar >/dev/kill | baz"))

(test-equal "escaped star is not an external pipeline"
  '(eshell-execute-pipeline
    '((eshell-named-command "foo" (list "*"))
      (eshell-named-command "bar")))
  (parse "foo \\*| bar"))

(test-equal "quoted star in double quotes is not an external pipeline"
  '(eshell-named-command "sh" (list "-c" "foo \"*|\" >bar"))
  (parse "foo \"*|\" *>bar"))

(test-equal "quoted star in single quotes is not an external pipeline"
  '(eshell-named-command "foo" (list "*|" "bar"))
  (parse "foo '*|' bar"))

(test-equal "leading output redirection before the pipeline"
  '(eshell-named-command "sh" (list "-c" ">foo bar | baz"))
  (parse ">foo bar *| baz"))

(test-equal "no star means no external pipeline"
  '(eshell-execute-pipeline
    '((eshell-named-command (eshell-concat #f "foo" "*"))
      (eshell-named-command "bar")))
  (parse "foo*|bar"))

(test-equal "input redirection is passed to the shell"
  '(eshell-named-command "sh" (list "-c" "tac <temp"))
  (parse "tac *<temp"))

(test-equal "cat is passed to the shell"
  '(eshell-named-command "sh" (list "-c" "echo \"bar\" | cat"))
  (parse "echo \"bar\" *| cat"))

(test-equal "rev is passed to the shell"
  '(eshell-named-command "sh" (list "-c" "echo \"bar\" | rev"))
  (parse "echo \"bar\" *| rev"))

(test-end "schemacs_eshell_em_extpipe")
