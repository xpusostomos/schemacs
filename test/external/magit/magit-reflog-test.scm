;; Tests for `(schemacs external magit magit-reflog)': the options, the
;; mode and its map, the subject formatter, and the reflog buffer
;; against a real repository.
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
       set!buffer-default-directory with-current-buffer current-buffer
       major-mode mode-name)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file)
 (only (schemacs callproc) call-process)
 (only (schemacs editfns) buffer-string format)
 (only (schemacs fns) substring-no-properties)
 (only (schemacs subr) kbd)
 (only (schemacs keymap) lookup-key)
 (only (schemacs intervals) get)
 (only (schemacs env) setenv)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-get-mode-buffer magit-rev-format)
 (only (schemacs external magit magit-log) *magit-log-margin*)
 (only (schemacs external magit magit-reflog)
       *magit-reflog-limit* magit-reflog-margin magit-reflog-mode-hook
       magit-reflog-current magit-reflog-other magit-reflog-head
       magit-reflog-mode-map magit-reflog-mode magit-reflog-setup-buffer
       magit-reflog-format-subject magit-reflog-labels))

;;------------------------------------------------------------------
;; The fixture: two commits, dates pinned.
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-reflog-test" #t) "/"))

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
  (sh "commit" "--allow-empty" "-qm" "commit two"))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(define (rev-hash rev)
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b))
      (set!buffer-default-directory b %repo)
      (magit-rev-format "%h" rev))))

(test-begin "schemacs_external_magit_magit_reflog")

(parameterize ((current-display (make <test-display>)))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    ;;--------------------------------------------------------------
    ;; Options and mode
    ;;--------------------------------------------------------------
    (test-equal "the option defaults are Emacs's"
      (list 256 (list #t 'age 'magit-log-margin-width #f 18))
      (list (*magit-reflog-limit*)
            (magit-reflog-margin)))

    (test-equal "the reflog mode's name and parent"
      '("Magit Reflog" magit-mode)
      (let ((b (allocate-buffer)))
        (with-current-buffer b
          (magit-reflog-mode)
          (list (mode-name) (get 'magit-reflog-mode 'derived-mode-parent)))))

    (test-equal "the mode map's L opens the margin settings"
      'magit-margin-settings
      (lookup-key magit-reflog-mode-map "L"))

    ;;--------------------------------------------------------------
    ;; The subject formatter, as measured on Emacs
    ;;--------------------------------------------------------------
    (test-equal "the subject formatter's labels and widths are Emacs's"
      '("commit           " "initial          " "reset            "
        "merge            " "checkout         " "cherry-pick HEAD~1 ")
      (map (lambda (s) (substring-no-properties (magit-reflog-format-subject s)))
           '("commit" "commit (initial)" "reset" "merge" "checkout"
             "cherry-pick (HEAD~1)")))

    ;;--------------------------------------------------------------
    ;; The reflog buffer
    ;;--------------------------------------------------------------
    (test-equal "the reflog buffer is Emacs's, byte for byte"
      (format "%s 0  commit           commit two\n%s 1  initial          commit one\n"
              (rev-hash "main") (rev-hash "main~1"))
      (begin
        (magit-reflog-setup-buffer "main")
        (let ((rb (magit-get-mode-buffer 'magit-reflog-mode)))
          (with-current-buffer rb
            (buffer-string)))))))

(test-end "schemacs_external_magit_magit_reflog")
