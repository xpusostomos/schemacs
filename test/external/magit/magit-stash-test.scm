;; Tests for `(schemacs external magit magit-stash)': the options, the
;; two prefixes' layouts, stash creation through the plumbing, the
;; stashes list and stash-show buffers, the status buffer's stashes
;; section, pop, drop and the jump.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; with the commit dates pinned. The git-calling paths use the same
;; `call-process' stand-in as `magit-git-test.scm'.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory with-current-buffer)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file insert-file-contents)
 (only (schemacs callproc) call-process)
 (only (schemacs editfns) buffer-string point point-max format
       goto-char)
 (only (schemacs fns) plist-get)
 (only (schemacs transient) transient--get-children)
 (only (schemacs env) setenv)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-git-string magit-git-lines
       magit-get-mode-buffer magit-rev-format)
 (only (schemacs external magit magit-stash)
       magit-stash magit-stash-push magit-stash-both magit-stash-pop
       magit-stash-drop magit-stash-show magit-stashes-setup-buffer
       magit-stashes-mode magit-stash-mode magit-jump-to-stashes
       magit-stash-sections-hook magit-stashes-margin
       magit-insert-stash-notes magit-insert-stash-worktree
       magit-insert-stash-index magit-insert-stash-untracked)
 (only (schemacs external magit magit-status) magit-status-setup-buffer)
 (only (schemacs external magit magit-log) magit-status-sections-hook))

;;------------------------------------------------------------------
;; The fixture: one commit, then a modification, then a stash.
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-stash-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (setenv "GIT_AUTHOR_DATE" "2026-01-02 03:04:05 +0000")
  (setenv "GIT_COMMITTER_DATE" "2026-01-02 03:04:05 +0000")
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "t@e")
  (sh "config" "user.name" "T")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "one\n" port)))
  (sh "add" "f.txt")
  (sh "commit" "-qm" "commit one")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "changed\n" port))))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
;; The frame is made *with the display bound*: `new-frame` records the
;; display it was made on, and a frame whose output is #f cannot be
;; rendered when a prompt's read redisplays (the pop path).
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

(define (rev-hash rev)
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b))
      (set!buffer-default-directory b %repo)
      (magit-rev-format "%h" rev))))

(define (child c)
  (cond ((vector? c) 'group)
        ((pair? c) (plist-get (cdr c) ':key))
        (else '?)))

(define (top-group top)
  (list (plist-get (vector-ref top 1) ':description)
        (map child (vector-ref top 2))))

(define (sub-group g)
  (list (plist-get (vector-ref g 1) ':description)
        (map child (vector-ref g 2))))

(test-begin "schemacs_external_magit_magit_stash")

(parameterize ((current-display %test-display))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    ;;--------------------------------------------------------------
    ;; Options and the sections hook
    ;;--------------------------------------------------------------
    (test-equal "the sections hook lists the four inserters"
      (list magit-insert-stash-notes magit-insert-stash-worktree
            magit-insert-stash-index magit-insert-stash-untracked)
      (magit-stash-sections-hook))

    (test-equal "the stashes margin's default is Emacs's"
      (list #t 'age 'magit-log-margin-width #f 18)
      (magit-stashes-margin))

    ;;--------------------------------------------------------------
    ;; The prefixes' layouts
    ;;--------------------------------------------------------------
    (test-equal "the stash prefix's two top-level vectors"
      '(("Arguments" ("-u" "-a"))
        (#f (group group group group group)))
      (map top-group (transient--get-children 'magit-stash)))

    (test-equal "the stash prefix's five groups and their keys"
      '(("Stash" ("z" "i" "w" "x" "P"))
        ("Snapshot" ("Z" "I" "W" "r"))
        ("Use" ("a" "p" "k"))
        ("Inspect" ("l" "v"))
        ("Transform" ("b" "B" "f")))
      (map sub-group
           (vector-ref (cadr (transient--get-children 'magit-stash)) 2)))

    (test-equal "the stash-push prefix's two groups"
      '(("Arguments" (#f "-u" "-a" "-k" "-K")) ("Actions" ("P")))
      (map top-group (transient--get-children 'magit-stash-push)))

    ;;--------------------------------------------------------------
    ;; Creating a stash, and what it leaves behind
    ;;--------------------------------------------------------------
    (test-equal "stashing both leaves a clean worktree and one stash"
      (list #f '("stash@{0}: stash one"))
      (begin
        (magit-stash-both "stash one")
        (list (magit-git-string "status" "--porcelain")
              (magit-git-lines "stash" "list"))))

    (test-equal "the stashes list buffer is Emacs's"
      "Stashes (t)\nstash@{0} stash one\n"
      (begin
        (magit-stashes-setup-buffer)
        (let ((sb (magit-get-mode-buffer 'magit-stashes-mode)))
          (with-current-buffer sb
            (buffer-string)))))

    (test-equal "the stash-show buffer inserts the unstaged section"
      "Unstaged\nmodified   f.txt\n@@ -1 +1 @@\n-one\n+changed\n\n"
      (begin
        (magit-stash-show "stash@{0}")
        (let ((sb (magit-get-mode-buffer 'magit-stash-mode)))
          (with-current-buffer sb
            (buffer-string)))))

    ;;--------------------------------------------------------------
    ;; The status buffer's stashes section and the jump
    ;;--------------------------------------------------------------
    (test-equal "the status buffer carries the stashes section"
      (format "Head:     main commit one\n\nStashes (1)\nstash@{0} stash one\n\nRecent commits\n%s main commit one\n\n"
              (rev-hash "HEAD"))
      (begin
        (magit-status-setup-buffer %repo)
        (let ((sb (magit-get-mode-buffer 'magit-status-mode)))
          (with-current-buffer sb
            (buffer-string)))))

    (test-equal "jumping to the stashes section goes to its heading"
      28
      (begin
        (magit-status-setup-buffer %repo)
        (let ((sb (magit-get-mode-buffer 'magit-status-mode)))
          (with-current-buffer sb
            (goto-char (point-max))
            (magit-jump-to-stashes)
            (point)))))

    ;;--------------------------------------------------------------
    ;; Pop and drop
    ;;--------------------------------------------------------------
    (test-equal "popping restores the change and empties the stash list"
      (list '() "changed\n")
      (begin
        (magit-stash-pop "stash@{0}")
        (list (magit-git-lines "stash" "list")
              (let ((b (allocate-buffer)))
                (parameterize ((*current-buffer* b))
                  (set!buffer-default-directory b %repo)
                  (with-current-buffer b
                    (insert-file-contents (string-append %repo "f.txt"))
                    (buffer-string)))))))

    (test-equal "dropping the only stash empties the list"
      '()
      (begin
        (magit-stash-both "stash two")
        (magit-stash-drop "stash@{0}")
        (magit-git-lines "stash" "list")))))

(test-end "schemacs_external_magit_magit_stash")
