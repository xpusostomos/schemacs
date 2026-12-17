;; Tests for `(schemacs eshell esh-cmd)': GNU Emacs's `lisp/eshell/esh-cmd.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`); the rest follow esh-cmd's own contracts and the
;; port's documented Scheme evaluator.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs subr)
              with-temp-buffer copy-tree)
        (only (schemacs buffer)
              get-buffer-create with-current-buffer current-buffer
              set!major-mode hook-value)
        (only (schemacs editfns) insert buffer-string point-min point-max goto-char point)
        (only (schemacs fns) nth)
        (only (schemacs eshell esh-util)
              eshell-register-alias-function! eshell-alias-function-info
              eshell-mark-numeric-string)
        (only (schemacs eshell esh-arg)
              eshell-parse-argument-hook)
        (only (schemacs eshell esh-io)
              eshell-create-handles *eshell-current-handles*
              *eshell-ensure-newline-p* *eshell-output-handle*
              %eshell-symbol-target-value)
        (only (schemacs core generator)
              iter-next iter-do iter-end-of-sequence?
              iter-end-of-sequence-value)
        (only (schemacs eshell esh-cmd)
              *eshell-prefer-lisp-functions* *eshell-lexical-binding*
              *eshell-lisp-regexp* *eshell-lisp-form-nil-is-failure*
              eshell-pre-command-hook eshell-post-command-hook
              eshell-prepare-command-hook eshell-named-command-hook
              eshell-pre-rewrite-command-hook eshell-rewrite-command-hook
              eshell-post-rewrite-command-hook eshell-cmd-load-hook
              *eshell-subcommand-bindings*
              eshell-subcommand-bindings set!eshell-subcommand-bindings
              *eshell-complex-commands* eshell-complex-commands
              set!eshell-complex-commands
              eshell-post-rewrite-command-function
              set!eshell-post-rewrite-command-function
              *eshell-in-pipeline-p*
              *eshell-foreground-command* eshell-foreground-command
              set!eshell-foreground-command
              *eshell-background-commands* eshell-background-commands
              set!eshell-background-commands
              *eshell-command-name* eshell-command-name
              set!eshell-command-name
              *eshell-command-arguments* eshell-command-arguments
              set!eshell-command-arguments
              *eshell-last-arguments* eshell-last-arguments
              set!eshell-last-arguments
              *eshell-last-command-name* eshell-last-command-name
              set!eshell-last-command-name
              *eshell-last-command-status* eshell-last-command-status
              set!eshell-last-command-status
              *eshell-last-command-result* eshell-last-command-result
              set!eshell-last-command-result
              *eshell-in-subcommand-p* *eshell-allow-commands*
              *eshell--command-body* *eshell--test-body*
              *eshell--local-vars* *eshell--cmd* *eshell-this-command-hook*
              eshell--command-body eshell--test-body eshell--local-vars
              eshell--cmd eshell-this-command-hook
              eshell-deferrable-commands
              eshell-commands-forbidden? make-eshell-commands-forbidden
              eshell-commands-forbidden-kind
              eshell-register-eval-function! eshell-register-eval-variable!
              eshell-register-macro!
              eshell-interactive-process-p eshell-head-process eshell-tail-process
              eshell-cmd-initialize eshell-complete-lisp-symbols
              eshell-add-command eshell-remove-command eshell-commands-for-process
              eshell-parse-command eshell-term-as-value
              eshell-debug-show-parsed-args
              eshell-no-command-conversion eshell-subcommand-arg-values
              eshell-rewrite-sexp-command eshell-rewrite-initial-subcommand
              eshell-rewrite-named-command eshell-invokify-arg
              eshell-for-iterate eshell-rewrite-for-command
              eshell-structure-basic-command eshell-silence-test-command
              eshell-rewrite-while-command eshell-rewrite-if-command
              eshell-set-exit-info eshell-exit-success-p eshell-parse-pipeline
              eshell-parse-subcommand-argument eshell-parse-lisp-argument
              eshell-split-commands eshell-separate-commands
              eshell--find-subcommands eshell--invoke-command-directly-p
              eshell-invoke-directly-p eshell-eval-argument eshell-eval-command
              eshell-resume-command eshell-resume-eval eshell--eval eshell-do-eval
              eshell/which eshell-named-command eshell-find-alias-function
              eshell--find-plain-lisp-command eshell-plain-command--which
              eshell-plain-command eshell-exec-lisp eshell-apply* eshell-funcall*
              eshell-eval* eshell-apply eshell-funcall eshell-eval eshell-applyn
              eshell-funcalln eshell-evaln eshell/funcall eshell-lisp-command))

(test-begin "schemacs_eshell_esh_cmd")

;;------------------------------------------------------------------
;; options, hooks and state
;;------------------------------------------------------------------

(test-equal "option defaults"
  (list #f #t "\\([(`]\\|#'\\)" #t)
  (list (*eshell-prefer-lisp-functions*)
        (*eshell-lexical-binding*)
        (*eshell-lisp-regexp*)
        (*eshell-lisp-form-nil-is-failure*)))

(test-equal "command hooks default to empty lists"
  (list '() '() '() '() '() '())
  (list (eshell-pre-command-hook) (eshell-post-command-hook)
        (eshell-prepare-command-hook) (eshell-named-command-hook)
        (eshell-post-rewrite-command-hook) (eshell-cmd-load-hook)))

(test-assert "rewrite hook defaults are the six rewrite rules"
  (equal? (map procedure-name (eshell-rewrite-command-hook))
          '(eshell-rewrite-for-command eshell-rewrite-while-command
            eshell-rewrite-if-command eshell-rewrite-sexp-command
            eshell-rewrite-initial-subcommand eshell-rewrite-named-command)))

(test-equal "post-rewrite hook default is no-command-conversion"
  (list eshell-no-command-conversion)
  (eshell-pre-rewrite-command-hook))

(test-equal "subcommand bindings are a list of pairs"
  #t
  (and (list? (eshell-subcommand-bindings))
       (pair? (car (eshell-subcommand-bindings)))))
 
(with-temp-buffer
  (set!major-mode 'eshell-mode)
  (eshell-cmd-initialize)
  (test-equal "cmd initialize clears command state"
    (list #f #f #f #f #f #f)
    (list (eshell-foreground-command) (eshell-background-commands)
          (eshell-command-name) (eshell-command-arguments)
          (eshell-last-arguments) (eshell-last-command-name)))
  (test-assert "cmd initialize installs local parse hooks"
    (let ((hooks (hook-value eshell-parse-argument-hook)))
      (and (memq eshell-parse-subcommand-argument hooks)
           (memq eshell-parse-lisp-argument hooks)))))

;;------------------------------------------------------------------
;; split commands
;;------------------------------------------------------------------

(let* ((terms (list "a" (list 'eshell-operator ";") "b"
                    (list 'eshell-operator "&&") "c")))
  (test-equal "split commands reversed with separators" ; Emacs
    '((("b" (eshell-operator "&&") "c") ("a")) ";")
    (eshell-split-commands terms "[&;]" #t #t))
  (test-equal "split commands reversed" ; Emacs
    '(("b" (eshell-operator "&&") "c") ("a"))
    (eshell-split-commands terms "[&;]" #t))
  (test-equal "split commands forward" ; Emacs
    '(("a") ("b" (eshell-operator "&&") "c"))
    (eshell-split-commands terms "[&;]"))
  (test-equal "separate commands forward"
    '(("a") ("b" (eshell-operator "&&") "c"))
    (eshell-separate-commands terms "[&;]")))

(test-equal "split commands of nil is nil"
  '()
  (eshell-split-commands '() "[;]"))

;;------------------------------------------------------------------
;; term-as-value and rewriting
;;------------------------------------------------------------------

(test-equal "eshell-term-as-value subcommand" ; Emacs
  '(eshell-convert
    (eshell-command-to-value (eshell-as-subcommand (foo))))
  (eshell-term-as-value '(eshell-as-subcommand (foo))))

(test-equal "eshell-term-as-value lisp command" ; Emacs
  '(eshell-command-to-value (eshell-lisp-command (quote (+ 1 2))))
  (eshell-term-as-value '(eshell-lisp-command (quote (+ 1 2)))))

(test-equal "eshell-term-as-value leaves strings and other forms" ; Emacs
  '("x" (foo bar))
  (list (eshell-term-as-value "x") (eshell-term-as-value '(foo bar))))

(test-equal "rewrite named command" ; Emacs
  '(eshell-named-command "echo" (list "hi"))
  (eshell-rewrite-named-command (list "echo" "hi")))

(test-equal "rewrite named command nil" #f ; Emacs
  (eshell-rewrite-named-command '()))

(test-equal "rewrite if command" ; Emacs
  '(if "true" then elif-cmd)
  (eshell-rewrite-if-command (list "if" "true" 'then 'elif-cmd)))

(test-equal "rewrite if command with subcommand test and else chain" ; Emacs
  '(if (eshell-command-success
        (eshell-commands (eshell-lisp-command (quote t)) #t))
       "a" "b")
  (eshell-rewrite-if-command
   (list "if" '(eshell-lisp-command (quote t)) "a" "else" "b" "c")))

(test-equal "rewrite while command" ; Emacs
  '(while test body)
  (eshell-rewrite-while-command (list "while" 'test 'body)))

(test-equal "rewrite while command non-match" #f
  (eshell-rewrite-while-command (list "cat" "x")))

(test-equal "rewrite for command" ; Emacs
  '(let ((eshell--local-vars (cons (quote i) eshell--local-vars)))
     (iter-do (i (eshell-for-iterate "1" "2"))
       (eshell-named-command "echo" (list "x"))))
  (eshell-rewrite-for-command
   (list "for" "i" "in" "1" "2"
         '(eshell-named-command "echo" (list "x")))))

(test-equal "rewrite sexp command" ; Emacs
  '(eshell-lisp-command (quote (+ 1 2)))
  (eshell-rewrite-sexp-command
   (list '(eshell-lisp-command (quote (+ 1 2))))))

(test-equal "rewrite sexp command non-match" #f
  (eshell-rewrite-sexp-command (list "echo")))

(test-equal "rewrite initial subcommand" ; Emacs
  '(eshell-as-subcommand (foo))
  (eshell-rewrite-initial-subcommand (list '(eshell-as-subcommand (foo)))))

(test-equal "silence test command leaves ordinary form" ; Emacs
  '("echo" "x")
  (eshell-silence-test-command '("echo" "x")))

(test-equal "silence test command wraps subcommand" ; Emacs
  '(eshell-command-success
    (eshell-commands (eshell-lisp-command (quote t)) #t))
  (eshell-silence-test-command '(eshell-lisp-command (quote t))))

(test-equal "invokify arg share output" ; Emacs
  '(eshell-as-subcommand "x")
  (eshell-invokify-arg
   '(eshell-convert (eshell-command-to-value (eshell-as-subcommand "x")))
   #t))

(test-equal "invokify arg silent command" ; Emacs
  '(eshell-commands (eshell-as-subcommand "x") #f)
  (eshell-invokify-arg
   '(eshell-convert (eshell-command-to-value (eshell-as-subcommand "x")))
   #f #f))

(test-equal "invokify arg plain value" ; Emacs
  "x"
  (eshell-invokify-arg "x"))

(test-equal "structure basic command positive" ; Emacs
  '(foo (not (progn (eshell-deferrable (= 1 1)) (eshell-exit-success-p)))
        body1 body2)
  (eshell-structure-basic-command 'foo '() "while" '(= 1 1) 'body1 'body2))

(test-equal "structure basic command negated with subcommand test" ; Emacs
  '(foo (not (progn
               (eshell-deferrable
                (eshell-commands (eshell-lisp-command (quote t)) #t))
               (eshell-exit-success-p)))
        body)
  (eshell-structure-basic-command
   'foo '("x" "while") "while"
   '(eshell-lisp-command (quote t)) 'body))

(test-equal "structure basic command leaves convert test alone" ; Emacs
  '(foo (not (eshell-convert x)) body)
  (eshell-structure-basic-command 'foo '() "if" '(eshell-convert x) 'body))

(let ((terms (list '(eshell-convert "abc") "d")))
  (eshell-no-command-conversion terms)
  (test-equal "no-command-conversion unwraps convert" '("abc" "d") terms))

(let ((terms (list "cmd" '(eshell-as-subcommand (foo)) "x")))
  (eshell-subcommand-arg-values terms)
  (test-equal "subcommand-arg-values converts subcommands"
    '("cmd"
      (eshell-convert (eshell-command-to-value (eshell-as-subcommand (foo))))
      "x")
    terms))

;;------------------------------------------------------------------
;; parsing commands
;;------------------------------------------------------------------

(define (parse-command string)
  (with-temp-buffer
    (insert string)
    (eshell-cmd-initialize)
    (eshell-parse-command (cons (point-min) (point-max)) #f #f)))

(test-equal "parse lisp command" ; Emacs (quote spelling)
  '(eshell-with-copied-handles
    (eshell-do-command (eshell-lisp-command (quote (+ 1 2)))))
  (parse-command "(+ 1 2)"))

(test-equal "parse named command" ; Emacs
  '(eshell-with-copied-handles
    (eshell-do-command (eshell-named-command "echo" (list "hi"))))
  (parse-command "echo hi"))

(test-equal "parse two commands" ; Emacs
  '(progn
    (eshell-with-copied-handles
     (eshell-do-command (eshell-named-command "echo" (list "hi"))))
    (eshell-with-copied-handles
     (eshell-do-command (eshell-named-command "echo" (list "bye")))))
  (parse-command "echo hi; echo bye"))

(test-equal "parse and operator" ; Emacs
  '(eshell-with-copied-handles
    (eshell-do-command
     (and (eshell-command-success
           (eshell-deferrable
            (eshell-named-command "echo" (list "a"))))
          (eshell-named-command "echo" (list "b")))))
  (parse-command "echo a && echo b"))

(test-equal "parse pipeline" ; Emacs
  '(eshell-with-copied-handles
    (eshell-do-command
     (eshell-execute-pipeline
      (quote ((eshell-named-command "echo" (list "a"))
              (eshell-named-command "cat"))))))
  (parse-command "echo a | cat"))

(test-equal "parse subcommand" ; Emacs
  '(eshell-with-copied-handles
    (eshell-do-command
     (eshell-as-subcommand
      (eshell-with-copied-handles
       (eshell-do-command
        (eshell-named-command "+" (list "1" "2")))))))
  (parse-command "{+ 1 2}"))

(test-equal "parse for command" ; Emacs
  '(eshell-with-copied-handles
    (eshell-do-command
     (let ((eshell--local-vars (cons (quote i) eshell--local-vars)))
       (iter-do (i (eshell-for-iterate "1" "2"))
         (eshell-as-subcommand
          (eshell-with-copied-handles
           (eshell-do-command
            (eshell-named-command "echo" (list "$i")))))))))
  (parse-command "for i in 1 2 {echo $i}"))

(with-temp-buffer
  (insert "(+ 1 2)")
  (goto-char (point-min))
  (test-equal "parse-lisp-argument returns form" ; Emacs
    '(eshell-lisp-command (quote (+ 1 2)))
    (eshell-parse-lisp-argument))
  (test-equal "parse-lisp-argument leaves point after sexp" 8 (point)))

(with-temp-buffer
  (insert "#'foo")
  (goto-char (point-min))
  (test-equal "parse-lisp-argument reads #'foo as Emacs's function quote" ; Emacs
    '(eshell-lisp-command (quote (function foo)))
    (eshell-parse-lisp-argument))
  (test-equal "parse-lisp-argument leaves point after #'foo" 6 (point)))

(with-temp-buffer
  (insert "echo hi")
  (goto-char (point-min))
  (test-equal "parse-lisp-argument leaves non-lisp alone" #f
    (eshell-parse-lisp-argument))
  (test-equal "parse-lisp-argument does not move point on failure" 1
    (point)))

;;------------------------------------------------------------------
;; the iterative evaluator
;;------------------------------------------------------------------

(define (eval-fresh form)
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (eshell-cmd-initialize)
    (eshell-do-eval (copy-tree form) #t)))

(test-equal "evaluator quote" '(quote (1 2))
  (eval-fresh '(quote (1 2))))
(test-equal "evaluator call" '(quote 3)
  (eval-fresh '(+ 1 2)))
(test-equal "evaluator if true" '(quote 1)
  (eval-fresh '(if #t 1 2)))
(test-equal "evaluator if false" '(quote 2)
  (eval-fresh '(if #f 1 2)))
(test-equal "evaluator and true" '(quote 1)
  (eval-fresh '(and #t 1)))
(test-equal "evaluator and false" '(quote #f)
  (eval-fresh '(and #f 1)))
(test-equal "evaluator or" '(quote 2)
  (eval-fresh '(or #f 2)))
(test-equal "evaluator let" '(quote 5)
  (eval-fresh '(let ((x 2)) (+ x 3))))
(test-equal "evaluator progn" '(quote 2)
  (eval-fresh '(progn 1 2)))
(test-equal "evaluator prog1" '(quote 1)
  (eval-fresh '(prog1 1 2)))
(test-equal "evaluator while" '(quote 3)
  (eval-fresh '(let ((i 0)) (while (< i 3) (setq i (+ i 1))) i)))
(test-equal "evaluator catch" '(quote 42)
  (eval-fresh '(catch (quote tag) (throw (quote tag) 42))))
(test-equal "evaluator condition-case" '(quote (cc 7))
  (eval-fresh '(condition-case err (error "boom")
                 (error (list (quote cc) 7)))))
(test-equal "evaluator eshell-condition-case" '(quote (caught "boom"))
  (eval-fresh '(eshell-condition-case err (error "boom")
                 (error (list (quote caught)
                              (error-message-string err))))))
(test-equal "evaluator iter-do collects and returns nil" '(quote ("a" "b"))
  (eval-fresh '(let ((r (quote ())))
                 (iter-do (x (eshell-for-iterate "a" "b"))
                   (setq r (append r (list x))))
                 r)))
(test-equal "evaluator iter-do itself returns nil" '(quote #f)
  (eval-fresh '(iter-do (x (eshell-for-iterate "1" "2"))
                 (list x))))

(with-temp-buffer
  (set!major-mode 'eshell-mode)
  (eshell-cmd-initialize)
  (test-equal "evaluator setq updates a registered accessor"
    (list '(quote 5) 5)
    (list (eshell-do-eval '(setq eshell-last-command-status 5) #t)
          (eshell-last-command-status))))

(test-equal "evaluator unwind-protect" '(quote 1)
  (eval-fresh '(let ((x 0))
                 (unwind-protect 1 (setq x 2)))))

;;------------------------------------------------------------------
;; errors, printing and named-command resolution
;;------------------------------------------------------------------

(test-equal "eshell-exec-lisp prints a form's value"
  (list 3 '(3) '())
  (let ((out '()) (err '()))
    (let ((result (eshell-exec-lisp
                   (lambda (o) (set! out (cons o out)) #f)
                   (lambda (m) (set! err (cons m err)) #f)
                   '(+ 1 2) #f #t)))
      (list result out err))))

(test-equal "eshell-exec-lisp catches errors and reports them"
  (list #f '("boom") '())
  (let ((out '()) (err '()))
    (let ((result (eshell-exec-lisp
                   (lambda (o) (set! out (cons o out)) #f)
                   (lambda (m) (set! err (cons m err)) #f)
                   '(error "boom") #f #t)))
      (list result err out))))

(test-equal "set-exit-info and exit-success-p"
  (list #t #t 3 "res")
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (eshell-cmd-initialize)
    (eshell-set-exit-info 0 "res")
    (let ((ok (eshell-exit-success-p))
          (status0 (eshell-last-command-status))
          (result (eshell-last-command-result)))
      (eshell-set-exit-info 3)
      (list ok (= status0 0) (eshell-last-command-status) result))))

(test-equal "commands-forbidden condition carries kind"
  (list #t 'lisp)
  (let ((c (make-eshell-commands-forbidden 'lisp)))
    (list (eshell-commands-forbidden? c)
          (eshell-commands-forbidden-kind c))))

;; An alias function in the registry (the tree's replacement for the obarray).
(eshell-register-alias-function! "esh-cmd-test-alias"
  (lambda args
    (if (pair? args)
        (if (pair? (cdr args))
            (string-append (car args) "-" (cadr args))
            (car args))
        "")))

(test-equal "find alias function returns eshell/NAME"
  'eshell/esh-cmd-test-alias
  (eshell-find-alias-function "esh-cmd-test-alias"))

(test-equal "find plain lisp command finds alias" 'eshell/esh-cmd-test-alias
  (eshell--find-plain-lisp-command "esh-cmd-test-alias"))

(test-equal "plain command resolves a command name through the command table"
  (list #f 3)
  (with-temp-buffer
    (insert "abcde")
    (goto-char 1)
    (let ((r (eshell-plain-command
              "forward-char"
              (list (eshell-mark-numeric-string "2")))))
      (list r (point)))))

(test-equal "named alias command prints its result and passes args"
  (list #f "a-b")
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (eshell-cmd-initialize)
    (let* ((out (get-buffer-create " *esh-cmd-test-out*"))
           (handles (eshell-create-handles out 'overwrite)))
      (parameterize ((*eshell-current-handles* handles))
        (let ((r (eshell-named-command "esh-cmd-test-alias" (list "a" "b"))))
          (list r
                (with-current-buffer out (buffer-string))))))))

(test-equal "lisp command forms print and return nil worker"
  (list #f "3")
  (with-temp-buffer
    (set!major-mode 'eshell-mode)
    (eshell-cmd-initialize)
    (let* ((out (get-buffer-create " *esh-cmd-test-out2*"))
           (handles (eshell-create-handles out 'overwrite)))
      (parameterize ((*eshell-current-handles* handles))
        (let ((r (eshell-lisp-command '(+ 1 2))))
          (list r
                (with-current-buffer out (buffer-string))))))))

;;------------------------------------------------------------------
;; direct invocation checks
;;------------------------------------------------------------------

(test-equal "find-subcommands yields each subcommand"
  '("x" (foo) #t)
  (let* ((haystack
          '(eshell-do-command
            (eshell-named-command "echo"
              (list (eshell-as-subcommand "x")
                    (eshell-as-subcommand (foo))))))
         (it (eshell--find-subcommands haystack))
         (a (iter-next it))
         (b (iter-next it))
         (done #f))
    (guard (e ((iter-end-of-sequence? e) (set! done #t)))
      (iter-next it))
    (list a b done)))

(define (direct-form name)
  (list 'eshell-with-copied-handles
        (list 'eshell-do-command
              (list 'eshell-named-command name (list 'list "x")))))

(eshell-register-alias-function! "esh-cmd-test-direct" (lambda args args))
(test-equal "invoke-command-directly-p accepts alias command"
  #t (eshell--invoke-command-directly-p (direct-form "esh-cmd-test-direct")))
(test-equal "invoke-command-directly-p rejects complex command"
  #f (eshell--invoke-command-directly-p (direct-form "ls")))
(test-equal "invoke-command-directly-p rejects external command"
  #f (eshell--invoke-command-directly-p (direct-form "external-not-alias")))

(test-equal "invoke-directly-p unwraps top-level command" #t
  (eshell-invoke-directly-p
   (list 'eshell-commands
         (list 'progn 1
               (list 'unwind-protect
                     (list 'progn (direct-form "esh-cmd-test-direct")))))))

(test-equal "invoke-directly-p nil for other forms" #f
  (eshell-invoke-directly-p (list 'eshell-with-copied-handles
                                  (direct-form "esh-cmd-test-direct"))))


(eshell-register-alias-function! "esh-cmd-test-noargs" (lambda args args))
(test-equal "invoke-command-directly-p accepts a command with no arguments"
  #t
  (eshell--invoke-command-directly-p
   (list 'eshell-with-copied-handles
         (list 'eshell-do-command
               (list 'eshell-named-command "esh-cmd-test-noargs")))))

;;------------------------------------------------------------------
;; command bookkeeping (nil lists, setter values, tail-process)
;;------------------------------------------------------------------

(with-temp-buffer
  (eshell-cmd-initialize)
  (test-equal "set!eshell-foreground-command returns the new value, as setq"
    '(form ())
    (set!eshell-foreground-command (list 'form '())))
  (test-equal "eshell-tail-process is nil when no command runs"
    #f
    (begin
      (set!eshell-foreground-command #f)
      (eshell-tail-process)))
  (test-equal "eshell-add-command returns (background form processes)"
    '(#f form ())
    (begin
      (set!eshell-foreground-command #f)
      (set!eshell-background-commands #f)
      (eshell-add-command 'form)))
  (test-equal "eshell-commands-for-process tolerates nil command lists"
    '()
    (begin
      (set!eshell-foreground-command #f)
      (set!eshell-background-commands #f)
      (eshell-commands-for-process 'no-such-process))))

(test-end "schemacs_eshell_esh_cmd")
