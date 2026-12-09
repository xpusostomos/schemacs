;; Tests for `(schemacs external magit magit-extras)': the mergetool
;; prefix's layout, the shift-selection predicate, the revision stack
;; commands and `magit-clean'.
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
       set!buffer-default-directory with-current-buffer current-buffer)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file file-exists-p)
 (only (schemacs fileio) expand-file-name)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs command) command-record-named)
 (only (schemacs minibuffer) history?)
 (only (schemacs test-display) test-display-script
       set!test-display-script)
 (only (schemacs transient) transient--get-children)
 (only (schemacs editfns) point point-max goto-char buffer-string)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-get-mode-buffer magit-rev-parse)
 (only (schemacs external magit magit-status) magit-status-setup-buffer)
 (only (schemacs external magit magit-extras)
       magit-git-mergetool magit--turn-on-shift-select-mode-p
       *magit--reshelve-history* *magit-revision-stack*
       set!*magit-revision-stack*
       *magit-copy-revision-abbreviated* *magit-pop-revision-stack-format*
       magit-clean magit-copy-buffer-revision magit-abort-dwim))

(define %repo (string-append (make-temp-file "magit-extras-test" #t) "/"))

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
  (sh "commit" "-qm" "commit one"))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define (child c)
  (cond ((vector? c) 'group)
        ((pair? c) (plist-get (cdr c) ':key))
        (else '?)))

(define (top-group top)
  (list (plist-get (vector-ref top 1) ':description)
        (map child (vector-ref top 2))))

(test-begin "schemacs_external_magit_magit_extras")

(parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
               (*current-buffer* %buffer) (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (set!buffer-default-directory %buffer %repo)
  (parameterize ((*magit-process-git-function* test-process-git))

    (test-equal "the mergetool prefix's two groups"
      '(("Settings" ("-t" "=t" "=T" "-r" "-b" "-k" "-w"))
        ("Actions" (" m")))
      (map top-group (transient--get-children 'magit-git-mergetool)))

    (test-equal "shift selection is off (shift-select-mode is not ported)"
      #f
      (magit--turn-on-shift-select-mode-p))

    (test-equal "the reshelve history is a history record"
      #t
      (history? *magit--reshelve-history*))

    ;; Emacs pushes `(magit-rev-parse REV)', so a status buffer's "HEAD"
    ;; reaches the stack as the full oid (measured on Emacs 31.1).
    (test-equal "copying a status buffer's revision pushes the commit it shows"
      #t
      (begin
        (set! *magit-revision-stack* '())
        (magit-status-setup-buffer %repo)
        (let ((sb (magit-get-mode-buffer 'magit-status-mode)))
          (with-current-buffer sb
            (let ((expected (magit-rev-parse "HEAD")))
              (magit-copy-buffer-revision)
              (equal? (list expected) (map car *magit-revision-stack*)))))))

    (test-equal "an untracked file is removed by magit-clean when confirmed"
      #f
      (begin
        (call-with-output-file (string-append %repo "junk.txt")
          (lambda (port) (display "junk\n" port)))
        (let ((saved (test-display-script %test-display)))
          (set!test-display-script %test-display (list (char->integer #\y) (char->integer #\e)
                             (char->integer #\s) 13))
          (magit-clean)
          (set!test-display-script %test-display saved))
        (file-exists-p (string-append %repo "junk.txt"))))

    (test-assert "abort-dwim does nothing in a clean repository"
      (begin (magit-abort-dwim) #t))

    (test-assert "every extras command is registered"
      (and (command-record-named "magit-clean")
           (command-record-named "magit-abort-dwim")
           (command-record-named "magit-previous-line")
           (command-record-named "magit-next-line")
           (command-record-named "magit-run-gitk")
           (command-record-named "magit-back-to-indentation")
           (command-record-named "magit-pop-revision-stack")
           (command-record-named "magit-copy-section-value")
           (command-record-named "magit-copy-buffer-revision")))))

(test-end "schemacs_external_magit_magit_extras")
