;; Tests for `(schemacs external magit magit-reset)': the prefix layout,
;; the two prompt formats, and the reset bodies against a real
;; repository.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same two-commit fixture; the git-calling paths use the
;; same `call-process' stand-in as `magit-git-test.scm'. `magit-refresh'
;; at the end of `magit-reset-worktree' walks the frame's windows, so a
;; test display and a frame are bound, as `magit-refs-test.scm' does.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file)
 (only (schemacs callproc) call-process process-lines)
 (only (schemacs fns) substring-no-properties plist-get concat)
 (only (schemacs textprop) get-text-property)
 (only (schemacs transient) transient--get-children)
 (only (schemacs vc log-edit) log-edit-comment-ring)
 (only (schemacs core ring) ring-elements)
 (only (schemacs external magit magit-base) magit-completing-read-function)
 (only (schemacs external magit magit-section) magit--propertize-face)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-git-string magit-git-lines)
 (only (schemacs external magit magit-reset)
       magit-reset magit-reset-mixed magit-reset-soft magit-reset-hard
       magit-reset-keep magit-reset-index magit-reset-worktree
       magit-reset-quickly magit-reset-read-branch-or-commit
       magit-reset-internal))

;;------------------------------------------------------------------
;; The fixture repository: two commits, then an unstaged change.
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-reset-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "test@example.com")
  (sh "config" "user.name" "Test")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "one\n" port)))
  (sh "add" "f.txt")
  (sh "commit" "-qm" "commit one")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "two\n" port)))
  (sh "commit" "-qam" "commit two")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "three\n" port))))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(define (head)
  (magit-git-string "rev-parse" "--short" "HEAD"))

(define (status)
  (magit-git-lines "status" "--porcelain"))

(define (file-text)
  (process-lines "cat" (string-append %repo "f.txt")))

(define (read-prompt thunk)
  (parameterize ((magit-completing-read-function
                  (lambda (prompt . rest) prompt)))
    (thunk)))

(test-begin "schemacs_external_magit_magit_reset")

(parameterize ((current-display (make <test-display>)))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    ;;--------------------------------------------------------------
    ;; The prompts
    ;;--------------------------------------------------------------
    (test-equal "the prompt names the current branch"
      '("Reset main to: ")
      (list (read-prompt
             (lambda ()
               (magit-reset-read-branch-or-commit "Reset %s to")))))

    (test-equal "the hard prompt is propertized"
      '(bold "Hard reset main to: ")
      (let ((prompt (read-prompt
                     (lambda ()
                       (magit-reset-read-branch-or-commit
                        (concat
                         (magit--propertize-face "Hard" 'bold)
                         " reset %s to"))))))
        (list (get-text-property 0 'face prompt)
              (substring-no-properties prompt))))

    ;;--------------------------------------------------------------
    ;; The reset bodies, in the order Emacs measured them
    ;;--------------------------------------------------------------
    (test-equal "magit-reset-worktree restores the worktree only"
      (list "" '("two"))
      (let ((before (head)))
        (magit-reset-worktree "HEAD")
        (list (if (equal? before (head)) "" (head))
              (file-text))))

    (test-equal "a staged change is unstaged by the no-argument reset"
      '(" M f.txt")
      (begin
        (call-with-output-file (string-append %repo "f.txt")
          (lambda (port) (display "four\n" port)))
        (sh "add" "f.txt")
        (magit-reset-internal #f "HEAD" ".")
        (status)))

    (test-equal "a soft reset moves HEAD, keeps the index and saves the message"
      (list '("M  f.txt") "commit one" '("commit two\n"))
      (begin
        (sh "add" "f.txt")
        (magit-reset-internal "--soft" "HEAD~1")
        (list (status)
              (magit-git-string "log" "-1" "--format=%s")
              (ring-elements (log-edit-comment-ring)))))

    ;;--------------------------------------------------------------
    ;; The prefix
    ;;--------------------------------------------------------------
    (test-equal "the prefix's two groups and their children"
      '((("Reset" (("b" "branch") ("f" "file")))
         ("Reset this" (("m" "mixed    (HEAD and index)")
                        ("s" "soft     (HEAD only)")
                        ("h" "hard     (HEAD, index and worktree)")
                        ("k" "keep     (HEAD and index, keeping uncommitted)")
                        ("i" "index    (only)")
                        ("w" "worktree (only)")))))
      (list
       (let ((top (car (transient--get-children 'magit-reset))))
         (map (lambda (group)
                (list (plist-get (vector-ref group 1) ':description)
                      (map (lambda (child)
                             (list (plist-get (cdr child) ':key)
                                   (plist-get (cdr child) ':description)))
                           (vector-ref group 2))))
              (vector-ref top 2)))))

    ;; The detached prompt must come last: it changes `HEAD'.
    (test-equal "the prompt says detached head when nothing is checked out"
      '("Reset detached head to: ")
      (begin
        (sh "checkout" "-q" "--detach")
        (list (read-prompt
               (lambda ()
                 (magit-reset-read-branch-or-commit "Reset %s to"))))))))

(test-end "schemacs_external_magit_magit_reset")
