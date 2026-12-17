;; Tests for `(schemacs eshell esh-var)': GNU Emacs's `lisp/eshell/esh-var.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`); Scheme nil is `#f' for scalar answers and `'()'
;; only where a list is meant.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) catch throw)
        (only (schemacs subr) with-temp-buffer error-message-string)
        (only (schemacs fns)
              concat nth sort string-lessp %assoc)
        (only (schemacs editfns)
              insert buffer-string point point-min point-max goto-char
              propertize)
        (only (schemacs textprop) get-text-property)
        (only (schemacs buffer)
              current-buffer with-current-buffer local-variable-p
              buffer-local-value set-buffer-local-value!)
        (only (schemacs eshell esh-util)
              eshell-mark-numeric-string eshell--numeric-string-p
              eshell-range-p eshell-range-begin eshell-range-end)
        (only (schemacs eshell esh-arg)
              eshell-special-chars-inside-quoting
              eshell-special-chars-outside-quoting
              eshell-parse-argument-hook)
        (only (schemacs eshell esh-cmd)
              eshell-command-arguments set!eshell-command-arguments
              eshell-last-arguments set!eshell-last-arguments
              eshell-last-command-status set!eshell-last-command-status
              eshell-last-command-result set!eshell-last-command-result
              eshell-subcommand-bindings
              eshell-complex-commands
              eshell-prepare-command-hook
              *eshell-in-pipeline-p* *eshell-lexical-binding*)
        (only (schemacs pcomplete) *pcomplete-stub*)
        (only (schemacs eshell esh-var)
              *eshell-inside-emacs* eshell-inside-emacs
              set!eshell-inside-emacs
              *eshell-prefer-lisp-variables*
              *eshell-complete-export-definition*
              *eshell-modify-global-environment*
              *eshell-variable-name-regexp*
              *eshell-variable-aliases-list*
              *eshell-in-local-scope-p*
              eshell-local-variable-bindings
              eshell-var-initialize
              eshell-parse-local-variables eshell-handle-local-variables
              eshell-interpolate-variable
              eshell/export eshell/unset eshell/set eshell/setq
              eshell-insert-envvar
              eshell-envvar-names eshell-environment-variables
              eshell-parse-variable eshell-parse-variable-ref
              eshell-parse-indices eshell-parse-index
              eshell-prepare-indices
              eshell-get-variable eshell-set-variable
              eshell-apply-indices eshell-index-value
              eshell-variables-list))

(test-begin "schemacs_eshell_esh_var")

(define (numeric-string s) (propertize s 'number #t))
(define (range-string a b)
  (concat (and a (numeric-string a))
          (propertize ".." 'eshell-range #t)
          (and b (numeric-string b))))

(define (parse-var of)
  (with-temp-buffer
    (insert (string-append "$" of))
    (goto-char 2)
    (eshell-parse-variable)))

(define (buffer-parse-var of)
  (with-temp-buffer
    (insert of)
    (goto-char 2)
    (eshell-parse-variable)))

;;------------------------------------------------------------------
;; options and state
;;------------------------------------------------------------------

(test-equal "INSIDE_EMACS default"
  (concat "31.1" ",eshell")
  (eshell-inside-emacs))

(test-assert "INSIDE_EMACS is buffer-local"
  (with-temp-buffer
    (let ((default (eshell-inside-emacs)))
      (set!eshell-inside-emacs "custom")
      (and (string=? (eshell-inside-emacs) "custom")
           (string=? (eshell-get-variable "INSIDE_EMACS") "custom")
           (string=? default (concat "31.1" ",eshell"))))))

(test-equal "options have Emacs defaults"
  (list #f #t #f "[A-Za-z0-9_-]+" #f)
  (list (*eshell-prefer-lisp-variables*)
        (*eshell-complete-export-definition*)
        (*eshell-modify-global-environment*)
        (*eshell-variable-name-regexp*)
        (*eshell-in-local-scope-p*)))

;;------------------------------------------------------------------
;; parsing references and indices
;;------------------------------------------------------------------

(test-equal "parse $FOO"
  '(let ((indices (list))) (eshell-get-variable "FOO" indices #f))
  (parse-var "FOO"))

(test-equal "parse $#FOO"
  '(length (let ((indices (list))) (eshell-get-variable "FOO" indices #f)))
  (parse-var "#FOO"))

(test-equal "parse $@FOO"
  '(eshell-splice-args
    (let ((indices (list))) (eshell-get-variable "FOO" indices #f)))
  (parse-var "@FOO"))

(test-equal "parse $FOO[0]"
  '(let ((indices (list (list "0"))))
     (eshell-get-variable "FOO" indices #f))
  (parse-var "FOO[0]"))

(test-equal "parse $FOO[1 2]"
  '(let ((indices (list (list "1" "2"))))
     (eshell-get-variable "FOO" indices #f))
  (parse-var "FOO[1 2]"))

(test-equal "parse ${echo hi}"
  '(let ((indices (list)))
     (eshell-apply-indices
      (eshell-convert
       (eshell-command-to-value
        (eshell-as-subcommand
         (eshell-with-copied-handles
          (eshell-do-command (eshell-named-command "echo" (list "hi"))))))
       #f)
      indices #f))
  (parse-var "{echo hi}"))

(test-equal "parse $(+ 1 2)"
  '(let ((indices (list)))
     (eshell-apply-indices
      (eshell-command-to-value
       (eshell-lisp-command '(+ 1 2)))
      indices #f))
  (parse-var "(+ 1 2)"))

(test-equal "parse quoted names"
  (list '(let ((indices (list))) (eshell-get-variable "FOO" indices #f))
        '(let ((indices (list))) (eshell-get-variable "FOO" indices #f)))
  (list (parse-var "'FOO'") (parse-var "\"FOO\"")))

(test-equal "parse special aliases"
  (list '(let ((indices (list))) (eshell-get-variable "0" indices #f))
        '(let ((indices (list))) (eshell-get-variable "_" indices #f))
        '(let ((indices (list))) (eshell-get-variable "?" indices #f))
        '(let ((indices (list))) (eshell-get-variable "$" indices #f))
        '(let ((indices (list))) (eshell-get-variable "*" indices #f)))
  (list (parse-var "0") (parse-var "_") (parse-var "?")
        (parse-var "$") (parse-var "*")))

(test-assert "parse $<echo hi> builds a temp file form"
  (let ((form (parse-var "<echo hi>")))
    (and (eq? (car form) 'let)
         (let ((inner (caddr form)))
           (and (eq? (car inner) 'eshell-with-handles)
                (string? (car (cadr inner)))
                (eq? (car (caddr inner)) 'eshell-as-subcommand)
                (eq? (car (cadddr inner)) 'ignore)
                (eq? (car (car (cddddr inner))) 'eshell-apply-indices))))))

(test-equal "parse-index raw string is unchanged"
  "1"
  (eshell-parse-index "1"))

(test-equal "parse-index marked numeric string"
  1
  (eshell-parse-index (numeric-string "1")))

(test-assert "parse-index marked range is an eshell-range"
  (let ((r (eshell-parse-index (range-string "1" "3"))))
    (and (eshell-range-p r)
         (= (eshell-range-begin r) 1)
         (= (eshell-range-end r) 3))))

(test-equal "parse-index non-string passes through"
  42
  (eshell-parse-index 42))

(test-equal "parse-indices reads bracketed argument lists"
  '(("0" "1") ("2"))
  (with-temp-buffer
    (insert "[0 1][2]")
    (goto-char 1)
    (eshell-parse-indices)))

(test-equal "prepare-indices emits a list form"
  '(list (list "0") (list "1" "2"))
  (eshell-prepare-indices '(("0") ("1" "2"))))

(test-assert "interpolate-variable returns nil without a dollar"
  (with-temp-buffer
    (insert "abc")
    (goto-char 1)
    (and (not (eshell-interpolate-variable))
         (= (point) 1))))

(test-equal "interpolate-variable parses a reference"
  '(let ((indices (list))) (eshell-get-variable "FOO" indices #f))
  (with-temp-buffer
    (insert "$FOO")
    (goto-char 1)
    (eshell-interpolate-variable)))

;;------------------------------------------------------------------
;; local variable commands
;;------------------------------------------------------------------

(test-equal "parse-local-variables returns nil for an ordinary command"
  #f
  (eshell-parse-local-variables '("echo" "hi")))

(test-equal "parse-local-variables throws a replacement form"
  (list 'let eshell-local-variable-bindings
        '(eshell-set-variable "X" "1")
        '(eshell-named-command "echo" '("hi")))
  (with-temp-buffer
    (catch 'eshell-replace-command
      (lambda ()
        (eshell-parse-local-variables '("X=1" "echo" "hi")))
      (lambda (key . vals) (car vals)))))

(test-equal "parse-local-variables accumulates several settings"
  (list 'let eshell-local-variable-bindings
        '(eshell-set-variable "A" "1")
        '(eshell-set-variable "B" "2")
        '(eshell-named-command "echo" '("hi")))
  (with-temp-buffer
    (catch 'eshell-replace-command
      (lambda ()
        (eshell-parse-local-variables '("A=1" "B=2" "echo" "hi")))
      (lambda (key . vals) (car vals)))))

(test-equal "eshell/export sets environment variables"
  (list "bar" "baz")
  (with-temp-buffer
    (set-buffer-local-value! (current-buffer) 'process-environment '())
    (eshell/export "FOO=bar" "BAZ=baz")
    (list (eshell-get-variable "FOO") (eshell-get-variable "BAZ"))))

(test-equal "eshell/unset removes an environment variable"
  #f
  (with-temp-buffer
    (set-buffer-local-value! (current-buffer) 'process-environment
                             '("FOO=bar"))
    (eshell/unset "FOO")
    (eshell-get-variable "FOO")))

(test-equal "eshell/set returns the last value set"
  (list "y" "x" "y")
  (with-temp-buffer
    (set-buffer-local-value! (current-buffer) 'process-environment '())
    (let ((ret (eshell/set "A" "x" "B" "y")))
      (list ret (eshell-get-variable "A") (eshell-get-variable "B")))))

(test-equal "eshell/setq sets a Lisp variable"
  (list "setq-val" "setq-val")
  (with-temp-buffer
    (let ((ret (eshell/setq "eshell-inside-emacs" "setq-val")))
      (list ret (eshell-inside-emacs)))))

(test-equal "eshell/setq creates an unbound variable's global binding"
  (list '("baz" "bal") '("baz" "bal"))
  (with-temp-buffer
    (let ((ret (eshell/setq "schemacs-eshell-setq-new-var"
                            (list "baz" "bal"))))
      (list ret (eshell-get-variable "schemacs-eshell-setq-new-var")))))

(test-equal "eshell-set-variable on a symbol creates its global binding"
  (list 42 42)
  (with-temp-buffer
    (let ((ret (eshell-set-variable 'schemacs-eshell-set-new-var 42)))
      (list ret (eshell-get-variable "schemacs-eshell-set-new-var")))))

;;------------------------------------------------------------------
;; variable get/set
;;------------------------------------------------------------------

(test-equal "get-variable reads a buffer-local environment"
  "bar"
  (with-temp-buffer
    (set-buffer-local-value! (current-buffer) 'process-environment
                             '("FOO=bar" "BAZ=qux"))
    (eshell-get-variable "FOO")))

(test-equal "set-variable changes the local environment only"
  (list "new" '("FOO=new" "BAZ=qux"))
  (with-temp-buffer
    (set-buffer-local-value! (current-buffer) 'process-environment
                             '("FOO=bar" "BAZ=qux"))
    (eshell-set-variable "FOO" "new")
    (list (eshell-get-variable "FOO")
          (buffer-local-value (current-buffer) 'process-environment))))

(test-equal "set-variable with nil unsets an environment variable"
  #f
  (with-temp-buffer
    (set-buffer-local-value! (current-buffer) 'process-environment
                             '("FOO=bar"))
    (eshell-set-variable "FOO" #f)
    (eshell-get-variable "FOO")))

(test-equal "aliases read buffer state"
  (list "a" "lastarg" 3 "res")
  (with-temp-buffer
    (set!eshell-command-arguments '("a" "b"))
    (set!eshell-last-arguments '("lastarg"))
    (set!eshell-last-command-status 3)
    (set!eshell-last-command-result "res")
    (list (eshell-get-variable "1")
          (eshell-get-variable "_")
          (eshell-get-variable "?")
          (eshell-get-variable "$"))))

(test-equal "alias with indices uses them"
  "b"
  (with-temp-buffer
    (set!eshell-last-arguments '("a" "b"))
    (eshell-get-variable "_" '((1)) #f)))

(test-equal "alias 1 with nil arguments is nil"
  #f
  (with-temp-buffer
    (set!eshell-command-arguments #f)
    (eshell-get-variable "1")))

(test-assert "get-variable rejects a non-string name"
  (with-temp-buffer
    (let ((msg (guard (e (else (error-message-string e)))
                 (eshell-get-variable 42)
                 #f)))
      (and (string? msg)
           (>= (string-length msg) 16)
           (string=? (substring msg 0 16) "Unknown variable")))))

(test-equal "get-variable on a plain Lisp variable"
  "bar"
  (with-temp-buffer
    (set-buffer-local-value! (current-buffer) 'process-environment '())
    (eshell-set-variable "FOO" "bar")
    ;; env var path
    (eshell-get-variable "FOO")))

(test-equal "get-variable prefers a Lisp variable when asked"
  (list "lisp" "env")
  (with-temp-buffer
    (set-buffer-local-value! (current-buffer) 'process-environment
                             '("eshell-last-command-result=env"))
    (let ((with-pref (parameterize ((*eshell-prefer-lisp-variables* #t))
                       (set!eshell-last-command-result "lisp")
                       (eshell-get-variable "eshell-last-command-result"))))
      (list with-pref
            (parameterize ((*eshell-prefer-lisp-variables* #f))
              (eshell-get-variable "eshell-last-command-result"))))))

;;------------------------------------------------------------------
;; apply-indices and index-value
;;------------------------------------------------------------------

(test-equal "apply-indices no indices returns the value"
  (list "abc" "abc")
  (list (eshell-apply-indices "abc" #f #f)
        (eshell-apply-indices "abc" '() #f)))

(test-equal "apply-indices splits and indexes"
  (list "one" "2" "b" 2
        '(("a" "b") ("c" "d")))
  (list (eshell-apply-indices "one two three" '((0)) #f)
        (eshell-apply-indices "one 2 three" '((1)) #t)
        (eshell-apply-indices "a:b:c" '((":" 1)) #f)
        (eshell-apply-indices '(("x" . 1) ("y" . 2)) '(("y")) #f)
        (eshell-apply-indices '(("a" "b") ("c" "d")) '((0 1)) #f)))

(test-assert "apply-indices marks numeric strings unless quoted"
  (let ((unquoted (eshell-apply-indices "one 2 three" '((1)) #f))
        (quoted (eshell-apply-indices "one 2 three" '((1)) #t)))
    (and (get-text-property 0 'number unquoted)
         (not (get-text-property 0 'number quoted)))))

(test-equal "apply-indices list out of range is nil"
  #f
  (eshell-apply-indices '("a") '((2)) #f))

(test-equal "index-value handles integer, negative, alist and range"
  (list 2 3 2 '(2 3) '(1 2))
  (list (eshell-index-value '(1 2 3) 1)
        (eshell-index-value '(1 2 3) -1)
        (eshell-index-value '(("x" . 1) ("y" . 2)) "y")
        (eshell-index-value '(1 2 3 4) (range-string "1" "3"))
        (eshell-index-value '(1 2 3 4) (range-string #f "2"))))

(test-equal "index-value works on vectors"
  2
  (eshell-index-value #(1 2 3) 1))

;;------------------------------------------------------------------
;; environment names and completion
;;------------------------------------------------------------------

(test-equal "envvar-names lists aliases and environment entries"
  '("$" "*" "0" "1" "2" "3" "4" "5" "6" "7" "8" "9" "?" "A" "B"
    "COLUMNS" "GID" "INSIDE_EMACS" "LINES" "PAGER" "PATH" "UID" "_")
  (sort (eshell-envvar-names '("A=1" "B=2")) string-lessp))

(test-assert "envvar-names tolerates an entry with no equals sign"
  (let ((names (eshell-envvar-names '("EMPTY" "X=y"))))
    (and (member "EMPTY" names)
         (member "X" names))))

(test-assert "variables-list contains envvars and is sorted"
  (parameterize ((*pcomplete-stub* ""))
    (let ((vars (eshell-variables-list)))
      (and (member "INSIDE_EMACS" vars)
           (member "COLUMNS" vars)
           (let loop ((l vars))
             (or (null? l)
                 (null? (cdr l))
                 (and (not (string-lessp (cadr l) (car l)))
                      (loop (cdr l)))))))))

;;------------------------------------------------------------------
;; module initialization
;;------------------------------------------------------------------

(test-assert "eshell-var-initialize sets up a fresh buffer"
  (with-temp-buffer
    (eshell-var-initialize)
    (let ((chars-inside (eshell-special-chars-inside-quoting))
          (chars-outside (eshell-special-chars-outside-quoting)))
      (and (local-variable-p 'process-environment (current-buffer))
           (local-variable-p 'comint-pager (current-buffer))
           (member #\$ chars-inside)
           (member #\$ chars-outside)
           (pair? (eshell-subcommand-bindings))
           (equal? (car (eshell-subcommand-bindings))
                   '(eshell-in-local-scope-p #t))
           (member "env" (eshell-complex-commands))))))

(test-equal "insert-envvar inserts the dollar form"
  "$HOME"
  (with-temp-buffer
    (eshell-insert-envvar "HOME")
    (buffer-string)))

(test-end)
