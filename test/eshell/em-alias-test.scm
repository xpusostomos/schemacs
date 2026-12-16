;; Tests for `(schemacs eshell em-alias)': GNU Emacs's `lisp/eshell/em-alias.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1.

(import (scheme base) (scheme write) (scheme file)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) catch)
        (only (schemacs subr) with-temp-buffer copy-tree)
        (only (schemacs fns) nth %length)
        (only (schemacs buffer)
              current-buffer buffer-local-value set-buffer-local-value!
              hook-value local-variable-p)
        (only (schemacs editfns) insert goto-char point)
        (only (schemacs fileio) expand-file-name)
        (only (schemacs eshell esh-mode) *eshell-directory-name*)
        (only (schemacs eshell esh-cmd)
              eshell-complex-commands set!eshell-complex-commands
              eshell-named-command-hook
              eshell-last-command-name set!eshell-last-command-name
              eshell-last-arguments set!eshell-last-arguments)
        (only (schemacs eshell esh-ext) eshell-alternate-command-hook)
        (only (schemacs eshell em-alias)
              *eshell-aliases-file* *eshell-bad-command-tolerance*
              eshell-alias-load-hook *eshell-command-aliases-list*
              *eshell-failed-commands-alist* eshell-failed-commands-alist
              set!eshell-failed-commands-alist
              eshell-alias-initialize eshell-command-aliased-p eshell/alias
              pcomplete/eshell-mode/alias eshell-read-aliases-list
              eshell-write-aliases-list eshell-lookup-alias
              eshell-maybe-replace-by-alias--which eshell-maybe-replace-by-alias
              *eshell-prevent-alias-expansion* eshell-alias-completions
              eshell-fix-bad-commands))

(test-begin "schemacs_eshell_em_alias")

(test-equal "option defaults"
  (list 3 (expand-file-name "alias" (*eshell-directory-name*)) '())
  (list (*eshell-bad-command-tolerance*)
        (*eshell-aliases-file*)
        (eshell-alias-load-hook)))

(test-equal "eshell/alias adds sorted aliases and deletes one"
  (list '("l" "ls -CF") '("ll" "ls -l") '("l" "ls -CF"))
  (parameterize ((*eshell-aliases-file* #f)
                 (*eshell-command-aliases-list* '()))
    (eshell/alias "ll" "ls" "-l")
    (eshell/alias "l" "ls" "-CF")
    (let ((added (list (car (*eshell-command-aliases-list*))
                       (nth 1 (*eshell-command-aliases-list*)))))
      (eshell/alias "ll")
      (append added (list (car (*eshell-command-aliases-list*)))))))

(test-equal "alias completions and lookup"
  (list '("ab" "a") '("ab" "z") "ab" #f)
  (parameterize ((*eshell-aliases-file* #f)
                 (*eshell-command-aliases-list* '()))
    (eshell/alias "a" "x $1")
    (eshell/alias "b" "y $2")
    (eshell/alias "ab" "z")
    (list (eshell-alias-completions "a")
          (eshell-command-aliased-p "ab")
          (car (eshell-lookup-alias "ab"))
          (eshell-lookup-alias "nope"))))

(test-equal "eshell-maybe-replace-by-alias--which describes an alias"
  (list "ab is an alias, defined as \"z\"" #f)
  (parameterize ((*eshell-aliases-file* #f)
                 (*eshell-command-aliases-list* '())
                 (*eshell-prevent-alias-expansion* '()))
    (eshell/alias "ab" "z")
    (list (eshell-maybe-replace-by-alias--which "ab")
          (eshell-maybe-replace-by-alias--which "none"))))

(test-equal "eshell-maybe-replace-by-alias throws a replacement form"
  '("let" "eshell-command-name" "eshell-command-arguments"
    "eshell-prevent-alias-expansion" ("ab"))
  (parameterize ((*eshell-aliases-file* #f)
                 (*eshell-command-aliases-list* '())
                 (*eshell-prevent-alias-expansion* '()))
    (with-temp-buffer
      (eshell/alias "ab" "echo hi")
      (set!eshell-last-command-name "ab")
      (set!eshell-last-arguments '("x"))
      (let ((form (catch 'eshell-replace-command
                    (lambda () (eshell-maybe-replace-by-alias "ab" '("x")))
                    (lambda (key val) val))))
        (list (symbol->string (car form))
              (symbol->string (car (car (nth 1 form))))
              (symbol->string (car (nth 1 (nth 1 form))))
              (symbol->string (car (nth 2 (nth 1 form))))
              (nth 1 (nth 1 (nth 2 (nth 1 form)))))))))

(test-equal "eshell-maybe-replace-by-alias does nothing when prevented or unknown"
  '(#f #f)
  (parameterize ((*eshell-aliases-file* #f)
                 (*eshell-command-aliases-list* '())
                 (*eshell-prevent-alias-expansion* '("ab")))
    (with-temp-buffer
      (eshell/alias "ab" "echo hi")
      (list (eshell-maybe-replace-by-alias "ab" '())
            (parameterize ((*eshell-prevent-alias-expansion* '()))
              (eshell-maybe-replace-by-alias "nope" '()))))))

(test-equal "eshell/alias writes the aliases file"
  "alias l ls -CF\nalias ll ls -l\n"
  (let ((f "/tmp/eshell-em-alias-write-test"))
    (dynamic-wind
      (lambda () (when (file-exists? f) (delete-file f)))
      (lambda ()
        (call-with-output-file f (lambda (p) (display "" p)))
        (with-temp-buffer
          (parameterize ((*eshell-aliases-file* f)
                         (*eshell-command-aliases-list* '()))
            (eshell/alias "ll" "ls" "-l")
            (eshell/alias "l" "ls" "-CF")))
        (call-with-input-file f
          (lambda (p)
            (let loop ((cs '()))
              (let ((c (read-char p)))
                (if (eof-object? c)
                    (list->string (reverse cs))
                    (loop (cons c cs))))))))
      (lambda () (when (file-exists? f) (delete-file f))))))

(test-equal "eshell-read-aliases-list reads aliases in file order"
  '(("foo" "echo hello $*") ("bar" "ls -l"))
  (let ((f "/tmp/eshell-em-alias-read-test"))
    (dynamic-wind
      (lambda ()
        (call-with-output-file f
          (lambda (p)
            (display "alias foo echo hello $*\nalias bar ls -l\n" p))))
      (lambda ()
        (parameterize ((*eshell-aliases-file* f)
                       (*eshell-command-aliases-list* '()))
          (eshell-read-aliases-list)
          (*eshell-command-aliases-list*)))
      (lambda () (when (file-exists? f) (delete-file f))))))

(test-equal "eshell-alias-initialize installs local hooks and complex command"
  (list #t #t #t)
  (parameterize ((*eshell-aliases-file* #f)
                 (*eshell-command-aliases-list* '()))
    (with-temp-buffer
      (eshell-alias-initialize)
      (list (pair? (memq eshell-fix-bad-commands
                         (hook-value eshell-alternate-command-hook)))
            (pair? (memq eshell-maybe-replace-by-alias
                         (hook-value eshell-named-command-hook)))
            (pair? (member 'eshell-command-aliased-p
                           (eshell-complex-commands)))))))

(test-equal "eshell-fix-bad-commands counts failures up to the tolerance"
  (list '(("nosuch" . 1)) '(("nosuch" . 2)) '(("nosuch" . 3)))
  (parameterize ((*eshell-aliases-file* #f)
                 (*eshell-command-aliases-list* '())
                 (*eshell-failed-commands-alist* '())
                 (*eshell-bad-command-tolerance* 3))
    (with-temp-buffer
      (list (begin (eshell-fix-bad-commands "nosuch")
                   (copy-tree (eshell-failed-commands-alist)))
            (begin (eshell-fix-bad-commands "nosuch")
                   (copy-tree (eshell-failed-commands-alist)))
            (begin (eshell-fix-bad-commands "nosuch")
                   (copy-tree (eshell-failed-commands-alist)))))))

(test-assert "pcomplete/eshell-mode/alias is a procedure"
  (procedure? pcomplete/eshell-mode/alias))

(test-end)
