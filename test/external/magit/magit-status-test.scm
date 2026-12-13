;; Tests for `(schemacs external magit magit-status)': the options, the
;; mode and its map, the header and file-section inserters, and the whole
;; status buffer against a real repository.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; with the commit dates pinned so the buffer is reproducible. The
;; git-calling paths use the same `call-process' stand-in as
;; `magit-git-test.scm'.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize string-contains)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory set-buffer-local-value!
       with-current-buffer current-buffer major-mode mode-name)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file)
 (only (schemacs callproc) call-process)
 (only (schemacs editfns) buffer-string point point-max format
       goto-char line-beginning-position)
 (only (schemacs subr) kbd)
 (only (schemacs intervals) get)
 (only (schemacs keymap) lookup-key)
 (only (schemacs env) setenv)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-get-mode-buffer magit-rev-format)
 (only (schemacs external magit magit-section)
       magit-insert-section magit-root-section magit-section-show)
 (only (schemacs external magit magit-process) set!magit-this-error)
 (only (schemacs external magit magit-log) magit-status-sections-hook)
 (only (schemacs external magit magit-diff) *magit-status-use-buffer-arguments*
       magit-jump-to-unstaged magit-jump-to-staged)
 (only (schemacs external magit magit-status)
       ;; options
       magit-status-mode-hook magit-status-headers-hook
       *magit-status-initial-section* *magit-status-goto-file-position*
       *magit-status-show-hashes-in-headers*
       magit-status-show-untracked-files *magit-status-file-list-limit*
       magit-status-margin
       ;; commands and mode
       magit-status magit-status-mode magit-status-mode-map
       magit-status-setup-buffer magit-parent-status
       ;; headers and sections
       magit-insert-error-header magit-insert-diff-filter-header
       magit-insert-head-branch-header magit-insert-upstream-branch-header
       magit-insert-push-branch-header magit-insert-tags-header
       magit-insert-untracked-files magit-insert-tracked-files
       magit-insert-ignored-files magit-insert-files
       magit-jump-to-untracked magit-jump-to-tracked magit-jump-to-ignored))

;;------------------------------------------------------------------
;; The fixture: one commit with the dates pinned, a modified tracked
;; file and an untracked file.
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-status-test" #t) "/"))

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
    (lambda (port) (display "changed\n" port)))
  (call-with-output-file (string-append %repo "u.txt")
    (lambda (port) (display "u\n" port))))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(define (in-repo thunk)
  ;; A fresh buffer in the fixture, its own root section where the
  ;; thunk inserts, and the text.
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b) (*current-frame* %frame)
                   (*frame-list* (list %frame)) (*echo-area-buffer* #f))
      (set!buffer-default-directory b %repo)
      (thunk)
      (buffer-string))))

(define (short-head)
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b))
      (set!buffer-default-directory b %repo)
      (magit-rev-format "%h" "HEAD"))))

(test-begin "schemacs_external_magit_magit_status")

(parameterize ((current-display (make <test-display>)))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    ;;--------------------------------------------------------------
    ;; Options, mode and hooks
    ;;--------------------------------------------------------------
    (test-equal "the option defaults are Emacs's"
      (list '(1) #f #f #t 100 'selected)
      (list (*magit-status-initial-section*)
            (*magit-status-goto-file-position*)
            (*magit-status-show-hashes-in-headers*)
            (magit-status-show-untracked-files)
            (*magit-status-file-list-limit*)
            (*magit-status-use-buffer-arguments*)))

    (test-equal "the status mode's name and parent"
      '("Magit" magit-mode)
      (let ((b (allocate-buffer)))
        (with-current-buffer b
          (magit-status-mode)
          (list (mode-name) (get 'magit-status-mode 'derived-mode-parent)))))

    (test-equal "the mode map's j is the jump prefix"
      'magit-status-jump
      (let ((b (allocate-buffer)))
        (with-current-buffer b
          (magit-status-mode)
          (lookup-key magit-status-mode-map "j"))))

    (test-equal "the sections hook lists the ported inserters"
      13
      (length (magit-status-sections-hook)))

    (test-equal "the headers hook lists the six headers"
      6
      (length (magit-status-headers-hook)))

    ;;--------------------------------------------------------------
    ;; The whole status buffer
    ;;--------------------------------------------------------------
    (test-equal "the status buffer is Emacs's, byte for byte"
      (format "Head:     main commit one

Untracked files (1)
Unstaged changes (1)
modified   f.txt
@@ -1 +1 @@
-one
+changed

Recent commits
%s main commit one

" (short-head))
      (begin
        (magit-status-setup-buffer %repo)
        (let ((sb (magit-get-mode-buffer 'magit-status-mode)))
          (with-current-buffer sb
            (buffer-string)))))

    ;;--------------------------------------------------------------
    ;; The jumpers, in a fresh status buffer
    ;;--------------------------------------------------------------
    (test-equal "the file and diff jumpers go to their headings"
      '(28 48)
      (begin
        (magit-status-setup-buffer %repo)
        (let ((sb (magit-get-mode-buffer 'magit-status-mode)))
          (with-current-buffer sb
            (goto-char (point-max))
            (magit-jump-to-untracked)
            (let ((u (point)))
              (goto-char (point-max))
              (magit-jump-to-unstaged)
              (list u (point)))))))

    ;;--------------------------------------------------------------
    ;; The header inserters
    ;;--------------------------------------------------------------
    (test-equal "the error header prints the last Git error"
      "GitError! boom  [Type M-x magit-process-buffer for details]\n"
      (in-repo
       (lambda ()
         (set!magit-this-error "boom")
         (magit-insert-section (root)
           (magit-insert-error-header)))))

    (test-equal "the head header names the branch and its summary"
      "Head:     main commit one\n"
      (in-repo
       (lambda ()
         (magit-insert-section (root)
           (magit-insert-head-branch-header)))))

    (test-equal "the untracked section's heading counts its files"
      "Untracked files (1)\n"
      (in-repo
       (lambda ()
         (magit-insert-section (root)
           (magit-insert-untracked-files)))))

    (test-equal "the tracked section's heading counts its files"
      "Tracked files (1)\n"
      (in-repo
       (lambda ()
         (magit-insert-section (root)
           (magit-insert-tracked-files)))))

    ;; `magit-status' is Emacs's `(&optional directory cache)'.  A direct
    ;; one-argument call used to read the optional CACHE slot
    ;; unconditionally - `(cadr nil)' is nil in Emacs and an error here -
    ;; which made every `(magit-status DIR)' call from a test or the back
    ;; door raise "Wrong type (expecting pair): ()".
    (test-assert "a one-argument magit-status call works"
      (begin
        (magit-status %repo)
        (not (not (magit-get-mode-buffer 'magit-status-mode)))))))

(test-end "schemacs_external_magit_magit_status")



;; Regression: a diff hunk whose last line is "\ No newline at end of
;; file" must be consumed as hunk content, as Emacs's
;; `magit-diff-wash-hunk` does - its loop test is `"^[^-+\s\\]"`, whose
;; character class excludes the backslash.  The port had
;; `"^[^-+ ]"`, which stopped the hunk at that line, so the washer
;; returned nil and the *rest of `git diff`* stayed in the buffer as raw
;; text: the remaining files had no `modified` headings and their diffs
;; were never washed (`diff --git` lines and all).
(test-begin "schemacs_external_magit_status_no_newline")
(let ((repo (string-append (make-temp-file "magit-status-nonl" #t) "/")))
  (define (nonl-sh . args)
    ;; `-C' the new repo: the current buffer's `default-directory' is
    ;; not it yet (only the status setup below sets it).
    (apply call-process "git" #f #f #f (cons "-C" (cons repo args))))
  (setenv "GIT_AUTHOR_DATE" "2026-01-02 03:04:05 +0000")
  (setenv "GIT_COMMITTER_DATE" "2026-01-02 03:04:05 +0000")
  (nonl-sh "init" "-q" "-b" "main")
  (nonl-sh "config" "user.email" "t@e")
  (nonl-sh "config" "user.name" "T")
  ;; Two committed files, neither with a final newline.
  (call-with-output-file (string-append repo "a.txt")
    (lambda (p) (display "one" p)))
  (call-with-output-file (string-append repo "b.txt")
    (lambda (p) (display "two" p)))
  (nonl-sh "add" "a.txt" "b.txt")
  (nonl-sh "commit" "-qm" "commit one")
  (call-with-output-file (string-append repo "a.txt")
    (lambda (p) (display "ONE" p)))
  (call-with-output-file (string-append repo "b.txt")
    (lambda (p) (display "TWO" p)))
  (parameterize ((current-display (make <test-display>))
                 (*echo-area-buffer* #f)
                 (*current-buffer* %buffer))
    (parameterize ((*current-frame* %frame) (*frame-list* (list %frame)))
      (set!buffer-default-directory %buffer repo)
      (magit-status-setup-buffer repo)
      (let ((sb (magit-get-mode-buffer 'magit-status-mode)))
        (with-current-buffer sb
          (let ((text (buffer-string)))
            (test-assert "both modified files are washed sections"
              (and (string-contains text "modified   a.txt")
                   (string-contains text "modified   b.txt")
                   #t))
            (test-assert "no raw `git diff' text is left in the buffer"
              (not (string-contains text "diff --git")))
            (test-assert "the no-newline line stays hunk content"
              (string-contains text "No newline at end of file"))))))))
(test-end "schemacs_external_magit_status_no_newline")
