;; Tests for `(schemacs eshell em-cmpl)': GNU Emacs's `lisp/eshell/em-cmpl.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) open-output-file close-port chmod catch getenv)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer)
              current-buffer set!buffer-default-directory buffer-local-value)
        (only (schemacs editfns) insert point goto-char point-max buffer-string
              delete-region)
        (only (schemacs files) make-temp-file)
        (only (schemacs minibuf) all-completions try-completion)
        (only (schemacs keymap) keymapp lookup-key)
        (only (schemacs character) kbd)
        (only (schemacs command) command-record-named)
        (only (schemacs pcomplete)
              pcomplete-parse-arguments pcomplete-next-arg
              pcomplete-completions-at-point
              *pcomplete-args* *pcomplete-stub* *pcomplete-begins*
              *pcomplete-allow-modifications*
              pcomplete-command-name-function pcomplete-file-ignore
              pcomplete-dir-ignore pcomplete-remote-file-ignore
              pcomplete-autolist pcomplete-recexact pcomplete-man-function
              pcomplete-compare-entry-function pcomplete-expand-before-complete
              pcomplete-cycle-completions pcomplete-cycle-cutoff-length
              pcomplete-restore-window-delay pcomplete-use-paring
              pcomplete-parse-arguments-function
              pcomplete-command-completion-function
              pcomplete-default-completion-function)
        (only (schemacs comint)
              comint-file-name-quote-list set!comint-file-name-quote-list)
        (only (schemacs eshell esh-util)
              set!eshell-path-env-list eshell-register-alias-function!)
        (only (schemacs eshell esh-var) eshell-var-initialize)
        (only (schemacs eshell em-alias) *eshell-command-aliases-list*)
        (only (schemacs eshell em-cmpl)
              eshell-cmpl-load-hook *eshell-show-lisp-completions*
              *eshell-show-lisp-alternatives* *eshell-no-completion-during-jobs*
              *eshell-command-completions-alist* *eshell-cmpl-file-ignore*
              *eshell-cmpl-dir-ignore* *eshell-cmpl-remote-file-ignore*
              *eshell-cmpl-ignore-case* *eshell-cmpl-autolist*
              *eshell-cmpl-recexact* *eshell-cmpl-man-function*
              *eshell-cmpl-compare-entry-function*
              *eshell-cmpl-expand-before-complete* *eshell-cmpl-cycle-completions*
              *eshell-cmpl-cycle-cutoff-length* *eshell-cmpl-restore-window-delay*
              *eshell-command-completion-function* *eshell-cmpl-command-name-function*
              *eshell-default-completion-function* *eshell-cmpl-use-paring*
              eshell-complete-lisp-symbol eshell-cmpl-mode-map eshell-cmpl-mode
              eshell-cmpl--custom-variable-docstring
              eshell-cmpl-initialize eshell-completion-command-name
              eshell-completion-help eshell--pcomplete-insert-tab
              eshell-complete--eval-argument-form eshell-external-command-p
              eshell-complete-parse-arguments eshell--complete-commands-list))

(test-begin "schemacs_eshell_em_cmpl")

(test-equal "option defaults"
  (list '() #f #t #t 19 "~\\'" "\\`\\(\\.\\.?\\|CVS\\)/\\'" #f #f
        #f #f #f #t 5 1 #t #t #t #t)
  (list (eshell-cmpl-load-hook)
        (*eshell-show-lisp-completions*)
        (*eshell-show-lisp-alternatives*)
        (*eshell-no-completion-during-jobs*)
        (length (*eshell-command-completions-alist*))
        (*eshell-cmpl-file-ignore*)
        (*eshell-cmpl-dir-ignore*)
        (*eshell-cmpl-remote-file-ignore*)
        (*eshell-cmpl-ignore-case*)
        (*eshell-cmpl-autolist*)
        (*eshell-cmpl-recexact*)
        (*eshell-cmpl-expand-before-complete*)
        (*eshell-cmpl-cycle-completions*)
        (*eshell-cmpl-cycle-cutoff-length*)
        (*eshell-cmpl-restore-window-delay*)
        (*eshell-cmpl-use-paring*)
        (procedure? (*eshell-cmpl-man-function*))
        (procedure? (*eshell-cmpl-compare-entry-function*))
        (procedure? (*eshell-command-completion-function*))))

(test-equal "derived option docstrings are Emacs's"
  (list "A regexp of filenames to be disregarded during file completion.\n\nIts value is assigned to `pcomplete-file-ignore' locally after eshell starts."
        "Non-nil means don't consider case significant in completion.\nFor file-name completion, `read-file-name-completion-ignore-case'\ncontrols the behavior, rather than this variable.\nFor buffer name completion, `read-buffer-completion-ignore-case'\ncontrols the behavior, rather than this variable.\n\nIts value is assigned to `completion-ignore-case' locally after eshell starts.")
  (list (eshell-cmpl--custom-variable-docstring 'pcomplete-file-ignore)
        (eshell-cmpl--custom-variable-docstring 'completion-ignore-case)))

(test-assert "eshell-cmpl-mode-map is a keymap"
  (keymapp eshell-cmpl-mode-map))

(test-assert "eshell-complete-lisp-symbol is a registered command"
  (command-record-named "eshell-complete-lisp-symbol"))

(test-equal "eshell-cmpl-initialize installs the pcomplete locals"
  (list "~\\'" "\\`\\(\\.\\.?\\|CVS\\)/\\'" #f #f #f #f #t 5 1 #t #t #t #t)
  (with-temp-buffer
    (eshell-cmpl-initialize)
    (list (pcomplete-file-ignore)
          (pcomplete-dir-ignore)
          (pcomplete-remote-file-ignore)
          (pcomplete-autolist)
          (pcomplete-recexact)
          (pcomplete-expand-before-complete)
          (pcomplete-cycle-completions)
          (pcomplete-cycle-cutoff-length)
          (pcomplete-restore-window-delay)
          (pcomplete-use-paring)
          (procedure? (pcomplete-parse-arguments-function))
          (procedure? (pcomplete-command-name-function))
          (procedure? (pcomplete-command-completion-function)))))

(test-equal "eshell-completion-command-name strips the explicit command character"
  (list "ls" "ls")
  (let ((run (lambda (text)
               (with-temp-buffer
                 (eshell-cmpl-initialize)
                 (insert text)
                 (goto-char (point-max))
                 (pcomplete-parse-arguments)
                 (eshell-completion-command-name)))))
    (list (run "ls foo") (run "*ls foo"))))

(test-equal "eshell-complete-parse-arguments returns args and positions"
  (list '("ls" "foo") '(1 4)
        '("ls" "foo" "") '(1 4 8)
        '("ls" "a/*.c") '(1 4))
  (let ((run (lambda (text)
               (with-temp-buffer
                 (eshell-cmpl-initialize)
                 (insert text)
                 (goto-char (point-max))
                 (let ((r (eshell-complete-parse-arguments)))
                   (list (car r) (cdr r)))))))
    (let ((a (run "ls foo"))
          (b (run "ls foo "))
          (c (run "ls a/*.c")))
      (append a b c))))

(test-equal "eshell-complete-parse-arguments expands variables"
  (list "echo" (or (getenv "HOME") "") "echo" "" "")
  (with-temp-buffer
    (eshell-var-initialize)
    (eshell-cmpl-initialize)
    (insert "echo $HOME")
    (goto-char (point-max))
    (let ((a (car (eshell-complete-parse-arguments))))
      (delete-region 1 (point-max))
      (insert "echo $foo ")
      (goto-char (point-max))
      (let ((b (car (eshell-complete-parse-arguments))))
        (append (list (car a) (cadr a)) b)))))

(test-equal "eshell--pcomplete-insert-tab honours pcomplete-allow-modifications"
  (list '(#f "") '(#t "\t"))
  (list
   (with-temp-buffer
     (parameterize ((*pcomplete-allow-modifications* #f))
       (let ((v (catch 'pcompleted
                  (lambda () (eshell--pcomplete-insert-tab))
                  (lambda (k val) val))))
         (list v (buffer-string)))))
   (with-temp-buffer
     (parameterize ((*pcomplete-allow-modifications* #t))
       (let ((v (catch 'pcompleted
                  (lambda () (eshell--pcomplete-insert-tab))
                  (lambda (k val) val))))
         (list v (buffer-string)))))))

(test-equal "eshell-external-command-p finds aliases before path"
  #f
  (begin
    (eshell-register-alias-function! "emcmpltestalias" (lambda () "x") #f)
    (eshell-external-command-p "emcmpltestalias")))

(define *dir*
  (let* ((d (string-append (make-temp-file "schemacs-em-cmpl" 'dir) "/"))
         (p (open-output-file (string-append d "mycmd"))))
    (close-port p)
    (chmod (string-append d "mycmd") #o755)
    (let ((q (open-output-file (string-append d "other.txt"))))
      (close-port q))
    (let ((q (open-output-file (string-append d "AGENTS.md"))))
      (close-port q))
    d))

(test-equal "file completion after earlier args does not treat pcomplete-seen as a dotted pair"
  '(("AGENTS.md") "AGENTS.md")
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) *dir*)
    (eshell-cmpl-initialize)
    ;; Eshell sets this on `eshell-mode-hook`; set it here too so the
    ;; requoting arm of `completion-table-with-quoting` runs.
    (set!comint-file-name-quote-list (list #\\ #\!))
    (insert "grep foo AGE")
    (goto-char (point-max))
    (let* ((data (pcomplete-completions-at-point))
           (table (list-ref data 2)))
      (list (all-completions "AGE" table #f)
            (try-completion "AGE" table #f)))))

(test-equal "eshell--complete-commands-list offers aliases and executables"
  (list #t #t)
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) *dir*)
    (set!eshell-path-env-list (list *dir*))
    (eshell-cmpl-initialize)
    (parameterize ((*eshell-command-aliases-list*
                   (list (cons "myalias" "echo"))))
      (insert "my")
      (goto-char (point-max))
      (pcomplete-parse-arguments)
      (let* ((tab (eshell--complete-commands-list))
             (cands (all-completions "my" tab #f)))
        (list (if (member "myalias" cands) #t #f)
              (if (member "mycmd" cands) #t #f))))))

(test-equal "explicit command completion lists only executables and strips star"
  '(#t #f "my")
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) *dir*)
    (set!eshell-path-env-list (list *dir*))
    (eshell-cmpl-initialize)
    (parameterize ((*eshell-command-aliases-list*
                   (list (cons "myalias" "echo"))))
      (insert "*my")
      (goto-char (point-max))
      (pcomplete-parse-arguments)
      (let* ((tab (eshell--complete-commands-list))
             (cands (all-completions "my" tab #f)))
        (list (if (member "mycmd" cands) #t #f)
              (if (member "myalias" cands) #t #f)
              (*pcomplete-stub*))))))

(test-assert "eshell-completion-help is a registered command"
  (command-record-named "eshell-completion-help"))

(test-end)
