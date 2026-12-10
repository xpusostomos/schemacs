;; Tests for `(schemacs external magit magit-patch)': the two prefixes'
;; layouts, the argument readers, and `magit-patch-save''s two argument
;; modes against a real repository.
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
 (only (schemacs test-display) <test-display> test-display-script
       set!test-display-script)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory set-buffer-local-value! with-current-buffer
       current-buffer)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file insert-file-contents)
 (only (schemacs subr) with-temp-buffer)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs editfns) buffer-string)
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-diff) magit-diff-mode)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 ;; Loaded for its seam: the diff insertion now runs the real
 ;; `magit-diff-sections-hook`, and `magit-maybe-make-margin-overlay`
 ;; comes through the function magit-margin installs as it loads.
 (schemacs external magit magit-margin)
 (only (schemacs external magit magit-patch)
       magit-patch magit-patch-create magit-patch-save
       magit-format-patch-select-thread-style
       magit-format-patch-select-description-mode))

;;------------------------------------------------------------------
;; The fixture repository: one commit, then a worktree change.
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-patch-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  ;; A developer's global `diff.mnemonicPrefix' would otherwise decide
  ;; the `a/'/`b/' prefixes of the saved patch.
  (sh "config" "diff.mnemonicPrefix" "false")
  (sh "config" "user.email" "test@example.com")
  (sh "config" "user.name" "Test")
  (call-with-output-file (string-append %repo "f")
    (lambda (port) (display "one\n" port)))
  (sh "add" "f")
  (sh "commit" "-qm" "one")
  (call-with-output-file (string-append %repo "f")
    (lambda (port) (display "two\n" port))))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

(define (child c)
  (cond ((vector? c) 'group)
        ((pair? c) (plist-get (cdr c) ':key))
        (else '?)))

(define (description v)
  (plist-get (vector-ref v 1) ':description))

(define (file-string name)
  (with-temp-buffer
    (insert-file-contents name)
    (buffer-string)))

(define (save-patch name arg)
  (with-current-buffer %buffer
    (magit-diff-mode)
    (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-range "HEAD")
    (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-typearg #f)
    (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-args
                             '("--stat"))
    (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-files #f)
    (let ((file (string-append %repo name)))
      (magit-patch-save file arg)
      (file-string file))))

(define (collect-suffixes children)
  ;; The prefix's children are columns, whose own children are suffix
  ;; plists (`(:key c :command ...)'); a suffix without a name is
  ;; written #f, as Emacs's unnamed argument is.
  (let loop ((rest (if (vector? children) (vector-ref children 2) children))
             (out '()))
    (cond ((null? rest) (reverse out))
          ((vector? (car rest))
           (loop (append (if (vector? (car rest))
                             (vector-ref (car rest) 2)
                             '())
                         (cdr rest))
                 out))
          (else (loop (cdr rest)
                      (cons (list (plist-get (cdr (car rest)) ':key)
                                  (plist-get (cdr (car rest)) ':command))
                            out))))))

(define (collect-descriptions children)
  (let loop ((rest children) (out '()))
    (cond ((null? rest) (reverse out))
          ((and (vector? (car rest))
                (plist-get (vector-ref (car rest) 1) ':description))
           (loop (cdr rest)
                 (cons (plist-get (vector-ref (car rest) 1) ':description)
                       out)))
          (else (loop (cdr rest) out)))))

(test-begin "schemacs_external_magit_magit_patch")

(parameterize ((current-display %test-display))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    ;;--------------------------------------------------------------
    ;; The prefixes
    ;;--------------------------------------------------------------
    (test-equal "the patch prefix's five actions"
      '(("c" magit-patch-create) ("w" magit-am) ("a" magit-patch-apply)
        ("s" magit-patch-save) ("r" magit-request-pull))
      (collect-suffixes (transient--get-children 'magit-patch)))

    (test-equal "the create prefix's four sections"
      '("Mail arguments" "Patch arguments" "Diff arguments" "Actions")
      (collect-descriptions (transient--get-children 'magit-patch-create)))

    ;;--------------------------------------------------------------
    ;; The readers
    ;;--------------------------------------------------------------
    (test-equal "the thread-style reader's three keys"
      '("deep" "shallow")
      (let ((script (test-display-script %test-display)))
        (set!test-display-script %test-display
          (list (char->integer #\d) (char->integer #\s)))
        (let ((first (magit-format-patch-select-thread-style))
              (second (magit-format-patch-select-thread-style)))
          (set!test-display-script %test-display script)
          (list first second))))

    (test-equal "the description-mode reader's four keys"
      '("message" "subject" "auto" "none")
      (let ((script (test-display-script %test-display)))
        (set!test-display-script %test-display
          (list (char->integer #\m) (char->integer #\s)
                (char->integer #\a) (char->integer #\n)))
        (let ((answers (map (lambda (i)
                              (magit-format-patch-select-description-mode))
                            '(0 1 2 3))))
          (set!test-display-script %test-display script)
          answers)))

    ;;--------------------------------------------------------------
    ;; Saving the diff as a patch
    ;;--------------------------------------------------------------
    (test-equal "the default drops --stat, as the exclude option says"
      (string-append "diff --git a/f b/f\n"
                     "index 5626abf..f719efd 100644\n"
                     "--- a/f\n"
                     "+++ b/f\n"
                     "@@ -1 +1 @@\n"
                     "-one\n"
                     "+two\n")
      (save-patch "out.patch" #f))

    (test-equal "a prefix argument keeps the buffer's arguments"
      (string-append " f | 2 +-\n"
                     " 1 file changed, 1 insertion(+), 1 deletion(-)\n"
                     "\n"
                     "diff --git a/f b/f\n"
                     "index 5626abf..f719efd 100644\n"
                     "--- a/f\n"
                     "+++ b/f\n"
                     "@@ -1 +1 @@\n"
                     "-one\n"
                     "+two\n")
      (save-patch "out2.patch" #t))))

(test-end "schemacs_external_magit_magit_patch")
