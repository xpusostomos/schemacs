;; Tests for `(schemacs external magit magit-bookmark)': the bookmark
;; name methods, the record `magit--make-bookmark' builds, the
;; setup-buffer registry `magit-bookmark-get-buffer-create' reads, and
;; the handler `magit--handle-bookmark'.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same fixture repository. The git-calling paths use the
;; same `call-process' stand-in as `magit-git-test.scm'.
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
       major-mode buffer-name get-buffer buffer-list)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file kill-buffer)
 (only (schemacs callproc) call-process)
 (only (schemacs editfns) point point-max goto-char format)
 (only (schemacs env) setenv)
 (only (schemacs subr) user-error)
 (only (schemacs core eieio) oref)
 (only (schemacs core seq) seq-filter)
 (only (schemacs bookmark) bookmark-prop-get bookmark-get-filename)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-get-mode-buffer)
 (only (schemacs external magit magit-section)
       magit-root-section magit--make-bookmark magit--handle-bookmark)
 ;; Imported for effect as well as for the names: this library installs
 ;; the `magit-bookmark-variables' properties and the name methods as
 ;; it loads.
 (only (schemacs external magit magit-bookmark)
       magit-bookmark-name magit-bookmark-get-buffer-create)
 (only (schemacs external magit magit-status) magit-status-setup-buffer)
 (only (schemacs external magit magit-log) magit-log-setup-buffer)
 (only (schemacs external magit magit-diff) magit-diff-setup-buffer))

;;------------------------------------------------------------------
;; The fixture: one commit with the dates pinned.
;;------------------------------------------------------------------

(define %repo (string-append (make-temp-file "magit-bookmark-test" #t) "/"))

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
  (sh "commit" "-qm" "commit one"))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(test-begin "schemacs_external_magit_magit_bookmark")

(parameterize ((current-display (make <test-display>)))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    ;;--------------------------------------------------------------
    ;; The status record
    ;;--------------------------------------------------------------
    (magit-status-setup-buffer %repo)
    (let ((sb (magit-get-mode-buffer 'magit-status-mode)))
      (with-current-buffer sb
        (test-equal "the status bookmark's name is the mode's, suffix stripped"
          "magit-status"
          (magit-bookmark-name))
        (let ((bm (magit--make-bookmark)))
          (test-equal "the record names the mode"
            'magit-status-mode
            (bookmark-prop-get bm 'mode))
          (test-equal "the record's filename is the repository toplevel"
            %repo
            (bookmark-get-filename bm))
          (test-equal "the record's defaults are the mode's name"
            '("magit-status")
            (bookmark-prop-get bm 'defaults))
          (test-equal "the hidden sections are recorded"
            '((unpushed . "@{upstream}.."))
            (bookmark-prop-get bm 'magit-hidden-sections)))
        ;;----------------------------------------------------------
        ;; Creating the buffer from a record
        ;;----------------------------------------------------------
        (let ((bm (magit--make-bookmark)))
          (let ((b (magit-bookmark-get-buffer-create
                    bm 'magit-status-mode)))
            (test-equal "the setup-buffer registry restores the mode"
              'magit-status-mode
              (with-current-buffer b (major-mode)))
            (test-equal "the restored buffer keeps the hidden section"
              1
              (with-current-buffer b
                (length (seq-filter (lambda (c) (oref c hidden))
                                    (oref (magit-root-section) children)))))))))

    ;;--------------------------------------------------------------
    ;; The handler
    ;;--------------------------------------------------------------
    (magit-status-setup-buffer %repo)
    (let ((bm (with-current-buffer (magit-get-mode-buffer 'magit-status-mode)
                (magit--make-bookmark))))
      (with-current-buffer (magit-get-mode-buffer 'magit-status-mode)
        (kill-buffer (current-buffer)))
      (test-equal "the handler answers nil, as Emacs's does"
        #f
        (magit--handle-bookmark bm))
      (test-equal "the handler makes its buffer current"
        'magit-status-mode
        (major-mode)))

    ;;--------------------------------------------------------------
    ;; The log record and name
    ;;--------------------------------------------------------------
    (magit-log-setup-buffer '("HEAD") #f #f)
    (with-current-buffer (magit-get-mode-buffer 'magit-log-mode)
      (test-equal "the log bookmark's name is the revisions"
        "magit-log(HEAD)"
        (magit-bookmark-name))
      (let ((bm (magit--make-bookmark)))
        (test-equal "the log record stores its three variables"
          '(("HEAD") #f #f)
          (list (bookmark-prop-get bm 'magit-buffer-log-revisions)
                (bookmark-prop-get bm 'magit-buffer-log-args)
                (bookmark-prop-get bm 'magit-buffer-log-files)))))

    ;;--------------------------------------------------------------
    ;; The diff record and name
    ;;--------------------------------------------------------------
    (magit-diff-setup-buffer "HEAD" #f #f #f)
    (with-current-buffer (magit-get-mode-buffer 'magit-diff-mode)
      (test-equal "the diff bookmark's name is the diff type"
        "magit-diff(unstaged)"
        (magit-bookmark-name)))

    ;;--------------------------------------------------------------
    ;; A buffer with no `magit-bookmark-variables' property
    ;;--------------------------------------------------------------
    (test-assert "a non-Magit buffer refuses to be bookmarked"
      (with-current-buffer %buffer
        (guard (e (#t #t))
          (magit--make-bookmark)
          #f)))))

(test-end "schemacs_external_magit_magit_bookmark")
