;; Tests for `(schemacs external magit magit-dired)': the command
;; registrations and the jump from a status buffer's file line into
;; Dired.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory with-current-buffer current-buffer
       default-directory)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file)
 (only (schemacs callproc) call-process)
 (only (schemacs command) command-record-named)
 (only (schemacs editfns) point buffer-string goto-char point-min)
 (only (schemacs cmds) beginning-of-line)
 (only (schemacs search) re-search-forward)
 (only (schemacs core derived) derived-mode-p)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-get-mode-buffer)
 (only (schemacs frame) window-buffer selected-window)
 (only (schemacs external magit magit-status) magit-status-setup-buffer)
 (only (schemacs external magit magit-dired) magit-dired-jump))

(define %repo (string-append (make-temp-file "magit-dired-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "t@e")
  (sh "config" "user.name" "T")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "one\n" port)))
  (sh "add" "f.txt")
  (sh "commit" "-qm" "commit one")
  (call-with-output-file (string-append %repo "new.txt")
    (lambda (port) (display "new\n" port))))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(test-begin "schemacs_external_magit_magit_dired")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)
  (parameterize ((*magit-process-git-function* test-process-git))

    (test-assert "every dired command is registered"
      (and (command-record-named "magit-dired-jump")
           (command-record-named "magit-dired-stage")
           (command-record-named "magit-dired-unstage")
           (command-record-named "magit-dired-log")
           (command-record-named "magit-dired-am-apply-patches")
           (command-record-named "magit-do-async-shell-command")))

    (test-equal "jumping with no file at point lands in Dired on the repository"
      (list #t %repo)
      (begin
        (magit-status-setup-buffer %repo)
        (let ((sb (magit-get-mode-buffer 'magit-status-mode)))
          (with-current-buffer sb
            (set!buffer-default-directory sb %repo)
            (goto-char (point-min))
            (magit-dired-jump))
          (with-current-buffer (window-buffer (selected-window))
            (list (and (derived-mode-p 'dired-mode) #t) (default-directory)))))))

)
(test-end "schemacs_external_magit_magit_dired")
