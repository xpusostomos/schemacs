(define-library (schemacs vc ediff-vers)
  ;; GNU Emacs's `lisp/vc/ediff-vers.el' (Emacs 31.1), whole: the
  ;; Version-control interface to Ediff - the vc and RCS internals
  ;; `ediff-revision' and the revision merges dispatch to, and the
  ;; `ediff-load-version-control' the commands in ediff.el call.
  ;;
  ;; Emacs's file requires `ediff-init' only (`eval-when-compile') and
  ;; loads `vc-hooks' for the `vc-call' macro; the runtime functions it
  ;; calls are `vc.el''s and `rcs.el''s.  The partial `(schemacs vc vc)'
  ;; provides `vc-file-getprop' and `vc-backend'; `vc-revision-other-window',
  ;; `vc-working-revision', `vc-latest-version' and
  ;; `vc-symbolic-working-revision' remain signalling stubs, and RCS is
  ;; not ported.
  ;;
  ;; **Departures.**
  ;;
  ;;   * `ediff-vc-latest-version''s `fboundp' arm (`vc-latest-version')
  ;;     is not carried: there is no function obarray, so the port is
  ;;     Emacs's fallback arm - `vc-file-getprop'/`vc-backend'/`vc-call'
  ;;     - which is what an Emacs without that function does.
  ;;   * `vc-call` is a procedure here wrapping `vc-call-backend`, where
  ;;     Emacs has a macro (`vc-hooks.el:334`).
  ;;   * `rcs-default-co-switches' is a `defvar' with no value in
  ;;     Emacs; here it is `'()`, the reading of a void variable that
  ;;     `append' does (`(append X nil)`).
  ;;   * `vc-revision-other-window' and `vc-working-revision' are
  ;;     signalling stubs so the two `define-obsolete-function-alias'
  ;;     below resolve; in Emacs they are vc.el's.
  ;;--------------------------------------------------------------
  (import
    (scheme base)
    (only (schemacs buffer) get-buffer-create current-buffer
          buffer-file-name set-buffer-modified-p set!buffer-read-only
          erase-buffer with-current-buffer set-buffer-local-value!)
    (only (schemacs editfns) message save-excursion)
    (only (schemacs simple) string-empty-p fundamental-mode)
    (only (schemacs fileio) expand-file-name file-name-directory
          file-name-nondirectory)
    (only (schemacs fns) concat)
    (only (schemacs core byte-run) define-obsolete-function-alias)
    (only (schemacs command) define-command)
    (only (schemacs minibuffer) read-string format-prompt)
    (only (schemacs window) save-window-excursion delete-windows-on
          window-normalize-buffer)
    (only (schemacs help) with-output-to-temp-buffer)
    (only (schemacs callproc) call-process)
    (only (schemacs custom) define-custom)
    (only (schemacs subr) user-error)
    (only (schemacs vc ediff-init) ediff-version-control-package
          ediff-with-current-buffer)
    ;; The VC core `ediff-vc-latest-version` falls back to when
    ;; `vc-latest-version` is absent (`ediff-vers.el:51-56`).
    (only (schemacs vc vc) vc-file-getprop vc-backend vc-call-backend)
    (only (schemacs print) *standard-output*)
    (only (schemacs vc ediff)
          ediff-buffers ediff-merge-buffers ediff-merge-buffers-with-ancestor
          *ediff-version-control-internal-functions*
          *ediff-load-version-control-function*))
  (export ediff-keep-tmp-versions *ediff-keep-tmp-versions*
          ediff-vc-latest-version ediff-vc-internal
          rcs-ediff-view-revision ediff-rcs-get-output-buffer
          ediff-rcs-internal ediff-vc-merge-internal
          ediff-rcs-merge-internal ediff-vers-register!
          vc-revision-other-window vc-working-revision
          vc-latest-version
          vc-symbolic-working-revision
          ediff-vc-revision-other-window ediff-vc-working-revision)
  (begin

    ;;----------------------------------------------------------------
    ;; The version-control functions this tree does not have
    ;;----------------------------------------------------------------

    ;; Each is `vc.el''s; signing it by name is the honest stand-in for
    ;; a library that is not ported (see the header).
    (define (vc-not-ported name)
      (error "%s is not ported (vc.el has no counterpart here)" name))
    (define (vc-revision-other-window rev)
      (vc-not-ported "vc-revision-other-window"))
    (define (vc-working-revision file)
      (vc-not-ported "vc-working-revision"))
    (define (vc-latest-version file)
      (vc-not-ported "vc-latest-version"))
    (define (vc-call fun file . args)
      ;; Emacs's `vc-call` macro (`vc-hooks.el:334`) expands to this call
      ;; through `vc-call-backend`.
      (apply vc-call-backend (vc-backend file) fun file args))
    (define (vc-symbolic-working-revision file)
      (vc-not-ported "vc-symbolic-working-revision"))

    (define rcs-default-co-switches '())
    ;; ^ `(defvar rcs-default-co-switches)' with no value; see the header.

    (define-custom ediff-keep-tmp-versions #f
      "If t, do not delete temporary previous versions for the files on which
comparison or merge operations are being performed."
      :type 'boolean
      :group 'ediff-vers)

    ;; The two aliases Emacs declares obsolete since 28.1 - vc.el owns
    ;; the targets, and the stubs above stand for them.
    (define-obsolete-function-alias ediff-vc-revision-other-window
      vc-revision-other-window "28.1")
    (define-obsolete-function-alias ediff-vc-working-revision
      vc-working-revision "28.1")

    ;;----------------------------------------------------------------
    ;; VC.el support
    ;;----------------------------------------------------------------

    ;; `vc-find-revision-no-save' is vc.el's defvar, `let`-bound around
    ;; the vc calls; a parameter here would be written by the vc stub,
    ;; which does not exist - the binding is kept for the shape and for
    ;; the day vc.el is ported.
    (define *vc-find-revision-no-save* #f)

    (define (ediff-vc-latest-version file)
      ;; "Return the version level of the latest version of FILE in
      ;; repository."
      (or (vc-file-getprop file 'vc-latest-revision)
          (if (vc-backend file)
              (begin
                (vc-call 'state file)
                (vc-file-getprop file 'vc-latest-revision))
              (error "File %s is not under version control" file))))

    (define (ediff-vc-internal rev1 rev2 . rest)
      ;; "Run Ediff on versions of the current buffer. If REV1 is "",
      ;; use the latest version of the current buffer's file. If REV2 is
      ;; "" then compare current buffer with REV1. If the current
      ;; buffer is named `F', the version is named `F.~REV~'. If
      ;; `F.~REV~' already exists, it is used instead of being
      ;; re-created."
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (rev1buf #f) (rev2buf #f))
        (if (string=? rev1 "")
            (set! rev1 (ediff-vc-latest-version (buffer-file-name))))
        (save-window-excursion
          (save-excursion
            (vc-revision-other-window rev1)
            (set! rev1buf (current-buffer)))
          (save-excursion
            (if (not (string=? rev2 "")) ; use current buffer
                (vc-revision-other-window rev2))
            (set! rev2buf (current-buffer))))
        (ediff-buffers rev1buf rev2buf startup-hooks 'ediff-revision)))

    ;;----------------------------------------------------------------
    ;; RCS.el support
    ;;----------------------------------------------------------------

    (define-command (rcs-ediff-view-revision . rest)
      ;; "View previous RCS revision of current file. With prefix
      ;; argument, prompts for a revision name."
      (interactive '())
      (let* ((rev (and (pair? rest) (car rest)))
             (filename (buffer-file-name (current-buffer)))
             (rev-name (if rev (list (concat "-r" rev)) '()))
             (switches (append '("-p") rev-name))
             (buff (concat (file-name-nondirectory filename) ".~" rev "~")))
        (message "Working ...")
        (set! filename (expand-file-name filename))
        (with-output-to-temp-buffer buff
          (ediff-with-current-buffer
              (*standard-output*)
            (lambda () (fundamental-mode)))
          (let ((output-buffer (ediff-rcs-get-output-buffer filename buff)))
            (delete-windows-on output-buffer)
            (with-current-buffer output-buffer
              (apply call-process "co" #f #t #f
                     (append switches rcs-default-co-switches
                             (list "-q" filename))))))
        (message "")
        buff))

    (define (ediff-rcs-get-output-buffer file name)
      ;; "Get a buffer for RCS output for FILE, make it writable and
      ;; clean it up. Optional NAME is name to use instead of
      ;; `*RCS-output*'."
      (let ((buf (get-buffer-create name)))
        (with-current-buffer buf
          (set!buffer-read-only (current-buffer) #f)
          (set-buffer-local-value! (current-buffer) 'default-directory
                                   (file-name-directory
                                    (expand-file-name file)))
          (erase-buffer))
        buf))

    (define (ediff-rcs-internal rev1 rev2 . rest)
      ;; "Run Ediff on versions of the current buffer. If REV2 is ""
      ;; then use current buffer."
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (rev2buf #f) (rev1buf #f))
        (save-window-excursion
          (set! rev2buf (if (string=? rev2 "")
                            (current-buffer)
                            (rcs-ediff-view-revision rev2)))
          (set! rev1buf (rcs-ediff-view-revision rev1)))
        ;; rcs.el doesn't create temp version files, so we don't have to
        ;; delete anything in startup hooks to ediff-buffers
        (ediff-buffers rev1buf rev2buf startup-hooks 'ediff-revision)))

    ;;----------------------------------------------------------------
    ;; Merge with Version Control
    ;;----------------------------------------------------------------

    (define (ediff-vc-merge-internal rev1 rev2 ancestor-rev . rest)
      ;; "If ANCESTOR-REV non-nil, merge with ancestor."
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (merge-buffer-file (and (pair? rest) (pair? (cdr rest))
                                    (cadr rest)))
            (buf1 #f) (buf2 #f) (ancestor-buf #f))
        (save-window-excursion
          (save-excursion
            (vc-revision-other-window rev1)
            (set! buf1 (current-buffer)))
          (save-excursion
            (if (not (string=? rev2 ""))
                (vc-revision-other-window rev2))
            (set! buf2 (current-buffer)))
          (if ancestor-rev
              (save-excursion
                (if (string-empty-p ancestor-rev)
                    (set! ancestor-rev
                          (vc-symbolic-working-revision
                           (buffer-file-name))))
                (vc-revision-other-window ancestor-rev)
                (set! ancestor-buf (current-buffer)))))
        (if ancestor-rev
            (ediff-merge-buffers-with-ancestor
             buf1 buf2 ancestor-buf
             startup-hooks 'ediff-merge-revisions-with-ancestor
             merge-buffer-file)
            (ediff-merge-buffers
             buf1 buf2 startup-hooks 'ediff-merge-revisions
             merge-buffer-file))))

    (define (ediff-rcs-merge-internal rev1 rev2 ancestor-rev . rest)
      ;; "If ANCESTOR-REV non-nil, merge with ancestor."
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (merge-buffer-file (and (pair? rest) (pair? (cdr rest))
                                    (cadr rest)))
            (buf1 #f) (buf2 #f) (ancestor-buf #f))
        (save-window-excursion
          (set! buf1 (rcs-ediff-view-revision rev1))
          (set! buf2 (if (string=? rev2 "")
                         (current-buffer)
                         (rcs-ediff-view-revision rev2)))
          (set! ancestor-buf
                (if ancestor-rev
                    (if (string=? ancestor-rev "")
                        (current-buffer)
                        (rcs-ediff-view-revision ancestor-rev))
                    #f)))
        ;; rcs.el doesn't create temp version files, so we don't have to
        ;; delete anything in startup hooks to ediff-buffers
        (if ancestor-rev
            (ediff-merge-buffers-with-ancestor
             buf1 buf2 ancestor-buf
             startup-hooks 'ediff-merge-revisions-with-ancestor
             merge-buffer-file)
            (ediff-merge-buffers
             buf1 buf2 startup-hooks 'ediff-merge-revisions
             merge-buffer-file))))

    ;;----------------------------------------------------------------
    ;; The registry `ediff-load-version-control' fills
    ;;----------------------------------------------------------------
    ;;
    ;; Emacs's `(funcall (intern (format "ediff-%S-internal"
    ;; ediff-version-control-package)) ...)' has no obarray to intern
    ;; into here; the four internal functions are registered by the
    ;; symbol Emacs would intern.
    (define (ediff-vers-register!)
      (*ediff-version-control-internal-functions*
       (list (cons 'ediff-vc-internal ediff-vc-internal)
             (cons 'ediff-rcs-internal ediff-rcs-internal)
             (cons 'ediff-vc-merge-internal ediff-vc-merge-internal)
             (cons 'ediff-rcs-merge-internal ediff-rcs-merge-internal)))
      #t)

    (ediff-vers-register!)

    ;; `ediff-load-version-control`'s body is this library's in Emacs -
    ;; the `(require 'ediff-vers)` at its top is the file being loaded.
    ;; The packages this tree carries are the two whose internals it
    ;; registers; anything else is Emacs's own "not found" error (or,
    ;; with SILENT, nil).
    (*ediff-load-version-control-function*
     (lambda rest
       (let ((silent (and (pair? rest) (car rest)))
             (pkg (ediff-version-control-package)))
         (cond ((memq pkg '(vc rcs)) pkg)
               (silent silent)
               (else
                (user-error
                 "Version control package ~a.el not found.  Use vc.el instead"
                 (symbol->string pkg))))))))
)
