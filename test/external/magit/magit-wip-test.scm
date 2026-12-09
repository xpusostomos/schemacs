;; Tests for `(schemacs external magit magit-wip)': the wip ref names,
;; the commits the commands create, the mode's hook installation, and
;; the seams magit-mode.scm declares.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same fixture, through the `call-process' stand-in
;; `magit-git-test.scm' uses.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory buffer-file-name)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file)
 (only (schemacs callproc) call-process process-lines)
 (only (schemacs subr) *minor-mode-alist*)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-git-string)
 (only (schemacs transient) transient--symbol-value)
 (only (schemacs external magit magit-apply)
       *magit-run-before-change-functions*
       *magit-run-after-apply-functions*)
 (only (schemacs external magit magit-mode)
       *magit-wip-mode* *magit-wip-get-ref* *magit-wip-commit-worktree*)
 (only (schemacs external magit magit-wip)
       *magit-wip-mode-lighter* *magit-wip-merge-branch*
       magit-wip-mode magit-wip-mode-variable
       magit-wip-commit magit-wip-commit-worktree magit-wip-get-ref
       magit-wip-get-parent magit--wip-index-ref magit--wip-wtree-ref
       magit-wip-buffer-backed-up set!magit-wip-buffer-backed-up
       magit-wip-log-get-tips))

;;------------------------------------------------------------------
;; The fixture repository: two files, one commit, then both changed.
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-wip-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "test@example.com")
  (sh "config" "user.name" "Test")
  (call-with-output-file (string-append %repo "a.txt")
    (lambda (port) (display "a\n" port)))
  (call-with-output-file (string-append %repo "b.txt")
    (lambda (port) (display "b\n" port)))
  (sh "add" ".")
  (sh "commit" "-qm" "one")
  (call-with-output-file (string-append %repo "a.txt")
    (lambda (port) (display "a2\n" port)))
  (call-with-output-file (string-append %repo "b.txt")
    (lambda (port) (display "b2\n" port))))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(define (log-of ref)
  (process-lines "git" "log" "--format=%s" ref))

(define (show ref file)
  (process-lines "git" "show" (string-append ref ":" file)))

(test-begin "schemacs_external_magit_magit_wip")

(parameterize ((current-display (make <test-display>)))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    ;;--------------------------------------------------------------
    ;; The option and the ref names
    ;;--------------------------------------------------------------
    (test-equal "the lighter is Emacs's default"
      " Wip"
      (*magit-wip-mode-lighter*))

    (test-equal "merge-branch is off by default"
      #f
      (*magit-wip-merge-branch*))

    (test-equal "the refs are named after the current branch"
      '("refs/heads/main"
        "refs/wip/index/refs/heads/main"
        "refs/wip/wtree/refs/heads/main"
        "refs/wip/index/HEAD")
      (list (magit-wip-get-ref)
            (magit--wip-index-ref (magit-wip-get-ref))
            (magit--wip-wtree-ref (magit-wip-get-ref))
            (magit--wip-index-ref "HEAD")))

    (test-equal "no argument means the current branch"
      '("refs/wip/index/refs/heads/main" "refs/wip/wtree/refs/heads/main")
      (list (magit--wip-index-ref) (magit--wip-wtree-ref)))

    (test-equal "a parent is the wip ref only when it contains the branch"
      '("refs/heads/main" "refs/heads/main")
      (list (magit-wip-get-parent (magit-wip-get-ref)
                                  (magit--wip-wtree-ref (magit-wip-get-ref)))
            (magit-wip-get-parent (magit-wip-get-ref)
                                  (magit--wip-index-ref (magit-wip-get-ref)))))

    ;;--------------------------------------------------------------
    ;; The mode and the seams it installs
    ;;--------------------------------------------------------------
    (magit-wip-mode 1)

    (test-equal "enabling the mode sets the seams"
      '(#t #t #t #t #t)
      (list (magit-wip-mode-variable)
            ((*magit-wip-mode*))
            (eq? (*magit-wip-get-ref*) magit-wip-get-ref)
            (eq? (*magit-wip-commit-worktree*) magit-wip-commit-worktree)
            (if (*magit-run-before-change-functions*) #t #f)))

    ;; The log prefix's Wiplog group is `:if-non-nil magit-wip-mode';
    ;; a `:global` mode's variable is the default value, which
    ;; `transient--symbol-value` now reads (the plain variable arm).
    (test-equal "the transient predicate reads the mode variable"
      '(#t #f)
      (list (transient--symbol-value 'magit-wip-mode)
            (begin (magit-wip-mode -1)
                   (transient--symbol-value 'magit-wip-mode))))

    (magit-wip-mode -1)

    (test-equal "disabling the mode clears them"
      '(#f #f #f)
      (list (magit-wip-mode-variable)
            ((*magit-wip-mode*))
            (if (*magit-run-before-change-functions*) #t #f)))

    ;;--------------------------------------------------------------
    ;; The commits
    ;;--------------------------------------------------------------
    (test-equal "magit-wip-commit writes both refs"
      '(("start autosaving index" "one")
        ("autosave tracked files" "start autosaving worktree" "one")
        ("a2") ("b2") ("a") ("b"))
      (begin
        (magit-wip-commit)
        (let ((iref (magit--wip-index-ref (magit-wip-get-ref)))
              (wref (magit--wip-wtree-ref (magit-wip-get-ref))))
          (list (log-of iref) (log-of wref)
                (show wref "a.txt") (show wref "b.txt")
                (show iref "a.txt") (show iref "b.txt")))))

    (test-equal "magit-wip-commit-worktree takes a file list and a message"
      '(("autosave a only" "start autosaving worktree" "one")
        ("a2") ("b"))
      (begin
        (sh "update-ref" "-d" (magit--wip-wtree-ref (magit-wip-get-ref)))
        (magit-wip-commit-worktree (magit-wip-get-ref)
                                   (list (string-append %repo "a.txt"))
                                   "autosave a only")
        (let ((wref (magit--wip-wtree-ref (magit-wip-get-ref))))
          (list (log-of wref) (show wref "a.txt") (show wref "b.txt")))))

    (test-equal "the wip log's tips are the start commits"
      '("refs/wip/wtree/refs/heads/main")
      (magit-wip-log-get-tips (magit--wip-wtree-ref (magit-wip-get-ref)) 2))

    ;; The per-buffer flag is a buffer slot, as Emacs's `defvar-local` is.
    (test-equal "the backed-up flag is buffer-local"
      '(#f #t)
      (list (magit-wip-buffer-backed-up)
            (begin (set!magit-wip-buffer-backed-up #t)
                   (magit-wip-buffer-backed-up))))

    (test-equal "the mode's lighter is registered"
      #t
      (let ((entry (assq 'magit-wip-mode (*minor-mode-alist*))))
        (and entry (*magit-wip-mode-lighter*) #t)))))

(test-end "schemacs_external_magit_magit_wip")
