;; Tests for `(schemacs eshell eshell)': GNU Emacs's `lisp/eshell/eshell.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`), loading `eshell`; window-dependent tests use the
;; headless `<test-display>`.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (oop goops) make)
        (only (guile) string-contains)
        (only (schemacs test-display)
              <test-display> test-display-script set!test-display-script)
        (only (schemacs dispnew) current-display)
        (only (schemacs frame)
              new-frame *current-frame* *frame-list* *echo-area-buffer*
              frame-selected-window set-window-buffer! selected-window)
        (only (schemacs buffer)
              allocate-buffer set-buffer current-buffer buffer-name get-buffer
              erase-buffer buffer-local-value with-current-buffer
              call-with-buffer-local)
        (only (schemacs editfns)
              insert goto-char buffer-string current-message point-max)
        (only (schemacs files) kill-buffer)
        (only (schemacs data) default-value)
        (only (schemacs eval) funcall)
        (only (schemacs keymap) lookup-key)
        (only (schemacs character) kbd)
        (only (schemacs eshell eshell)
              *eshell-buffer-name* *eshell-command-async-buffer*
              eshell-load-hook eshell-unload-hook
              eshell eshell-command eshell-command-result
              eshell-command-mode eshell-command-mode-map
              eshell-command-mode-exit eshell-return-exits-minibuffer
              eshell-read-command
              eshell-command-buffer-name-async
              eshell-command-buffer-name-sync
              *eshell-add-input-to-history-function*
              *eshell--save-history-function*)
        (only (schemacs eshell esh-io) eshell-print eshell-printn)
        (only (schemacs eshell esh-mode) eshell-mode eshell-send-input)
        (only (schemacs eshell esh-module)
              *eshell-module-loading-messages* *eshell-modules-list*))

(test-begin "schemacs_eshell_eshell")

(define (with-test-display thunk)
  (let* ((td (make <test-display>)) (ed (allocate-buffer)))
    (parameterize ((current-display td)
                   (*eshell-module-loading-messages* #f))
      (let ((fr (new-frame ed 24 80)))
        (parameterize ((*current-frame* fr) (*frame-list* (list fr))
                       (*echo-area-buffer* #f))
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (set-window-buffer! (frame-selected-window fr) ed)
              (set-buffer ed)
              (thunk))
            (lambda ()
              (for-each
               (lambda (name)
                 (let ((b (get-buffer name)))
                   (when b (kill-buffer b))))
               (list "*eshell-test*" "*eshell-test*<2>"
                     "*eshell-test*<3>" "*Eshell Command Output*"
                     "*Eshell Async Command Output*")))))))))

(test-equal "option and variable defaults"
  (list "*eshell*" 'confirm-new-buffer '() '()
        "*Eshell Async Command Output*" "*Eshell Command Output*")
  (list (*eshell-buffer-name*)
        (*eshell-command-async-buffer*)
        (eshell-load-hook)
        (eshell-unload-hook)
        eshell-command-buffer-name-async
        eshell-command-buffer-name-sync))

(test-equal "eshell-command-result #'name redirects output to a variable"
  (list #f "hi" #f "hithere")
  (list (eshell-command-result
         "echo hi > #'schemacs-eshell-redir-var")
        (eshell-command-result "echo $schemacs-eshell-redir-var")
        (eshell-command-result
         "echo there >> #'schemacs-eshell-redir-var")
        (eshell-command-result "echo $schemacs-eshell-redir-var")))

(test-equal "eshell-command-result setq creates a variable that $name reads"
  (list '("baz" "bal") '("baz" "bal") 42 42)
  (list (eshell-command-result
         "setq schemacs-eshell-command-var (list \"baz\" \"bal\")")
        (eshell-command-result "echo $schemacs-eshell-command-var")
        (eshell-command-result "setq schemacs-eshell-command-num 42")
        (eshell-command-result "echo $schemacs-eshell-command-num")))

(test-equal "eshell-command-result evaluates commands and returns values"
  (list #f 3 '(1 2) '(1 2) "hi" 0)
  (let ((status-result (eshell-command-result "(+ 1 2)" 'eshell-test-status)))
    (list (eshell-command-result #f)
          (eshell-command-result "(+ 1 2)")
          (eshell-command-result "list 1 2")
          (eshell-command-result "funcall list 1 2")
          (eshell-command-result "eshell-print hi")
          (begin
            (eshell-command-result "(+ 1 2)" 'eshell-test-status)
            (default-value 'eshell-test-status)))))

(test-equal "command-mode map binds Emacs's keys"
  (list 'abort-recursive-edit
        'eshell-command-mode-exit
        'eshell-command-mode-exit
        'eshell-command-mode-exit)
  (list (lookup-key eshell-command-mode-map (kbd "C-g"))
        (lookup-key eshell-command-mode-map (kbd "C-m"))
        (lookup-key eshell-command-mode-map (kbd "C-j"))
        (lookup-key eshell-command-mode-map (kbd "C-M-m"))))

(test-assert "command-mode exit alias resolves to the mode command"
  (eq? eshell-return-exits-minibuffer eshell-command-mode))

(test-equal "eshell creates, reuses and names sessions"
  (list "*eshell-test*" "*eshell-test*<2>" "*eshell-test*<3>"
        'eshell-mode 'eshell-mode 'eshell-mode #t)
  (parameterize ((*eshell-buffer-name* "*eshell-test*"))
    (with-test-display
     (lambda ()
       (let* ((b (eshell))
              (b2 (eshell))
              (b3 (eshell 2))
              (b4 (eshell #t)))
         (list (buffer-name b)
               (buffer-name b3)
               (buffer-name b4)
               (buffer-local-value b 'major-mode #f)
               (buffer-local-value b3 'major-mode #f)
               (buffer-local-value b4 'major-mode #f)
               (eq? b b2)))))))

(test-equal "eshell-command writes output to its output buffer"
  '("*Eshell Command Output*" "a\nb" eshell-mode)
  (with-test-display
   (lambda ()
     (eshell-command
      "(begin (eshell-printn \"a\") (eshell-printn \"b\"))" #f)
     (let ((ob (get-buffer "*Eshell Command Output*")))
       (list (buffer-name ob)
             (with-current-buffer ob (buffer-string))
             (buffer-local-value ob 'major-mode #f))))))

(test-equal "eshell-command with output-target t writes at point"
  "START:hello"
  (with-test-display
   (lambda ()
     (erase-buffer)
     (goto-char 1)
     (insert "START:")
     (eshell-command "eshell-print hello" #t)
     (buffer-string))))

(test-equal "eshell-read-command reads in an eshell-mode minibuffer and saves history"
  '("hi" (log (add "hi") save))
  (with-test-display
   (lambda ()
     (let ((td (current-display))
           (log '()))
       (parameterize ((*eshell-modules-list* '(eshell-hist))
                      (*eshell-add-input-to-history-function*
                       (lambda (s) (set! log (append log (list (list 'add s))))))
                      (*eshell--save-history-function*
                       (lambda () (set! log (append log (list 'save))))))
         (set!test-display-script td (list 104 105 13))
         (let ((read (eshell-read-command "Prompt: ")))
           (list read (cons 'log log))))))))

(test-equal "eshell-read-command returns history calls wrapped"
  '((add "hi") save)
  (with-test-display
   (lambda ()
     (let ((td (current-display))
           (log '()))
       (parameterize ((*eshell-modules-list* '(eshell-hist))
                      (*eshell-add-input-to-history-function*
                       (lambda (s) (set! log (cons (list 'add s) log))))
                      (*eshell--save-history-function*
                       (lambda () (set! log (cons 'save log)))))
         (set!test-display-script td (list 104 105 13))
         (eshell-read-command "Prompt: ")
         (reverse log))))))

(test-assert "interactive pwd with no arguments prints and re-prompts"
  (parameterize ((*eshell-buffer-name* "*eshell-test*"))
    (with-test-display
      (lambda ()
        (eshell)
        (goto-char (point-max))
        (insert "pwd")
        (eshell-send-input #f)
        (let ((text (buffer-string)))
          (and (string-contains text "pwd\n")
               (not (string-contains text "Wrong type"))
               (string-contains text "/")
               (string-contains text "$ ")))))))

(test-end)
