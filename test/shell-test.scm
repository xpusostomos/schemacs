(import
 (scheme base)
 (only (srfi 64) test-equal test-begin test-end)
 (only (guile) mkdir rmdir)
 (only (schemacs buffer) allocate-buffer *current-buffer* set-buffer-local-value!
       buffer-local-value buffer-name with-current-buffer default-directory)
 (only (schemacs editfns) insert point goto-char point-max)
 (only (schemacs frame) new-frame *current-frame* *echo-area-buffer*)
 (only (schemacs env) *process-environment*)
 (only (schemacs comint) comint-prompt-regexp comint-get-old-input
       comint-input-filter-functions)
 (only (schemacs minibuf) all-completions)
 (only (schemacs keymap) lookup-key)
 (only (schemacs character) kbd)
 (only (schemacs shell)
       split-string-shell-command shell-extract-num
       shell-prefixed-directory-name shell-match-partial-variable
       shell-forward-command shell-backward-command
       shell-environment-variable-completion
       shell-process-cd shell-process-pushd shell-process-popd
       shell-dirstack shell-last-dir shell-get-old-input
       shell-mode shell-dirtrack-mode-variable shell-mode-map
       shell-directory-tracker)
 (only (schemacs faces) facep)
 (only (schemacs font-core) font-lock-mode)
 (only (schemacs font-lock) font-lock-ensure)
 (only (schemacs textprop) get-text-property))

;; Tests for `(schemacs shell)' - `lisp/shell.el'. Expectations are GNU
;; Emacs 31.1's own, except the nil displays `'()'.

(define (with-buffer text thunk)
  (let* ((b (allocate-buffer))
         (f (new-frame b 24 80)))
    (parameterize ((*current-frame* f) (*current-buffer* b)
                   (*echo-area-buffer* #f))
      (with-current-buffer b
        (insert text)
        (thunk b)))))

(test-begin "schemacs_shell")

(test-equal "split-string-shell-command honours quoting"
  '("ls" "-l" "a b" "c")
  (split-string-shell-command "ls -l 'a b' \\c"))

(test-equal "shell-extract-num only takes +n for n>0"
  (list 3 #f)
  (list (shell-extract-num "+3") (shell-extract-num "3")))

(test-equal "shell-prefixed-directory-name with no prefix"
  "foo"
  (with-buffer ""
    (lambda (b) (shell-prefixed-directory-name "foo"))))

(test-equal "shell-match-partial-variable at a word and at the end"
  '("cmd" "two")
  (with-buffer "cmd one two"
    (lambda (b)
      (let ((a (begin (goto-char 4) (shell-match-partial-variable))))
        (goto-char (point-max))
        (list a (shell-match-partial-variable))))))

(test-equal "forward and backward over shell commands"
  '(9 18)
  (with-buffer "cd /a && ls -l | wc"
    (lambda (b)
      (goto-char 1)
      (shell-forward-command 1)
      (let ((fwd (point)))
        (goto-char (point-max))
        (shell-backward-command 1)
        (list fwd (point))))))

(test-equal "environment variable completion at $HO"
  '(7 9 ("HOME" "HOSTX"))
  (let ((saved (*process-environment*)))
    (parameterize ((*process-environment* (list "HOME=/tmp/h" "HOSTX=1")))
      (with-buffer "echo $HO"
        (lambda (b)
          (goto-char (point-max))
          (let ((d (shell-environment-variable-completion)))
            (list (car d) (cadr d)
                  (all-completions "HO" (caddr d)))))))))

(test-equal "cd, pushd and popd move default-directory and the stack"
  '("/tmp/shell-test-dirs/b/" "/tmp/shell-test-dirs/a/" ()
    "/tmp/shell-test-dirs/c/" "/tmp/shell-test-dirs/a/"
    ("/tmp/shell-test-dirs/b/")
    "/tmp/shell-test-dirs/b/" "/tmp/shell-test-dirs/a/" ())
  (let ((root "/tmp/shell-test-dirs/"))
    (catch 'system-error (lambda () (mkdir root)) (lambda args #f))
    (for-each (lambda (d)
                (catch 'system-error (lambda () (mkdir (string-append root d)))
                       (lambda args #f)))
              '("a" "b" "c"))
    (let ((result
           (with-buffer ""
             (lambda (b)
               (set-buffer-local-value! b 'default-directory
                                        (string-append root "a/"))
               (shell-process-cd (string-append root "b"))
               (let ((r1 (list (default-directory) (shell-last-dir)
                               (shell-dirstack))))
                 (shell-process-pushd (string-append root "c"))
                 (let ((r2 (list (default-directory) (shell-last-dir)
                                 (shell-dirstack))))
                   (shell-process-popd "")
                   (append r1 r2 (list (default-directory)
                                       (shell-last-dir)
                                       (shell-dirstack)))))))))
      (for-each (lambda (d)
                  (catch 'system-error
                    (lambda () (rmdir (string-append root d)))
                    (lambda args #f)))
                '("c" "b" "a"))
      (catch 'system-error (lambda () (rmdir root)) (lambda args #f))
      result)))

(test-equal "shell-mode sets its buffer-local state"
  (list #t "^[^#$%>\n]*[#$%>] *"
        "^[^#$%>\n]*[#$%>] *")
  (with-buffer ""
    (lambda (b)
      (set-buffer-local-value! b 'default-directory "/tmp/")
      (shell-mode)
      (list (shell-dirtrack-mode-variable)
            (comint-prompt-regexp)
            (buffer-local-value b 'paragraph-start #f)))))

(test-equal "shell-mode installs its directory tracker on the input filter hook"
  #t
  (with-buffer ""
    (lambda (b)
      (set-buffer-local-value! b 'default-directory "/tmp/")
      (shell-mode)
      (pair? (member shell-directory-tracker
                     (comint-input-filter-functions))))))

(test-equal "shell-mode's map binds completion and the command motions"
  (list #t #t #t)
  (with-buffer ""
    (lambda (b)
      (shell-mode)
      (list (procedure? (lookup-key shell-mode-map (kbd "TAB")))
            (procedure? (lookup-key shell-mode-map (kbd "C-c C-f")))
            (procedure? shell-get-old-input)))))

(test-equal "comint defines the faces it puts on input and prompts"
  '(#t #t)
  (list (facep 'comint-highlight-input) (facep 'comint-highlight-prompt)))

(test-equal "shell-mode font-lock paints a shell error line"
  'font-lock-string-face
  (with-buffer "bash: garbage: command not found\n"
    (lambda (b)
      (shell-mode)
      (font-lock-mode 1)
      (font-lock-ensure)
      (get-text-property 1 'face))))

(test-end "schemacs_shell")
