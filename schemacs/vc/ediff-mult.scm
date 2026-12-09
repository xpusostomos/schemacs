(define-library (schemacs vc ediff-mult)
  ;; GNU Emacs's `lisp/vc/ediff-mult.el' (Emacs 31.1), ported whole.
  ;;
  ;; **The layer, and its seams.** `ediff-mult` requires `ediff-util`,
  ;; and `ediff-util` requires *this* file - a cycle Emacs resolves at
  ;; run time. This library is the lower one (`ediff-util` imports it),
  ;; so every call into the libraries above travels through a seam
  ;; parameter that the owner installs when it loads:
  ;;
  ;;   * `ediff-util`'s `ediff-recenter' is ediff-merg's seam,
  ;;     `*ediff-recenter-function*` (imported from there);
  ;;     `ediff-unique-buffer-name' is ediff-diff's
  ;;     `*ediff-unique-buffer-name-function*'; and
  ;;     `ediff-compute-custom-diffs-maybe' is
  ;;     `*ediff-compute-custom-diffs-maybe-function*`, declared here.
  ;;   * `ediff.el`'s `ediff-directories-internal',
  ;;     `ediff-directory-revisions-internal` and `ediff-merge-files` are
  ;;     `*ediff-directories-internal-function*`,
  ;;     `*ediff-directory-revisions-internal-function*` and
  ;;     `*ediff-merge-files-function*`.
  ;;   * `ediff-ptch.el`'s `ediff-patch-file-internal` is
  ;;     `*ediff-patch-file-internal-function*`.
  ;;
  ;; **Other departures, all named at their definitions.**
  ;;
  ;;   * `ediff-default-filtering-regexp` is a `defcustom` whose value
  ;;     Emacs `eval`s. A Scheme library cannot evaluate an Elisp-style
  ;;     expression, so the option holds a *thunk* of no arguments (or
  ;;     nil) and the two call sites call it; a user's init sets it to
  ;;     `(lambda () ...)` where Emacs's init writes the expression.
  ;;   * `ediff-before-directory-setup-hooks` is `run-hooks`'d by
  ;;     `ediff-show-meta-buffer` and **is defined nowhere in Emacs 31**
  ;;     (`run-hooks` skips a void hook); it is an empty parameter here.
  ;;   * `ediff-after-quit-hook-internal` is `ediff-util.el:30`'s
  ;;     `defvar` in Emacs. It is declared *here* because the startup
  ;;     hooks this file constructs add to it, and ediff-util (above)
  ;;     imports it back - a named placement departure.
  ;;   * Keymaps are built with `define-key` after the commands they
  ;;     name (a Scheme binding resolves when the form runs), so
  ;;     `ediff-dir-diffs-buffer-map` sits after its two commands;
  ;;     `ediff-setup-meta-map` defines its binds at run time, as
  ;;     Emacs's does.
  ;;   * `ediff-meta-mode` takes an empty `ediff-meta-mode-map`; the
  ;;     working map is the buffer-local `ediff-meta-buffer-map`, which
  ;;     `ediff-setup-meta-map` installs with `use-local-map`.
  ;;   * `beep` is `ding` (the C's `Fding`); `(eval EXPR t)` is the
  ;;     thunk call above; inserting a character is a one-character
  ;;     string, because this tree's characters are not integers.
  ;;   * `ediff-set-merge-mode` and `ediff-quit-merge-hook` are
  ;;     ediff-merg's; this file names neither.
  (import
    (scheme base)
    (only (guile) parameterize syntax unsyntax quasisyntax syntax-case
          datum->syntax syntax->datum)
    (only (schemacs core syntax-macros) while-e dolist)
    (only (schemacs core subr-x) string-truncate-left)
    (only (schemacs core seq) seq-intersection seq-difference seq-union)
    (only (schemacs custom) define-custom)
    (only (schemacs symbol-props) put)
    (only (schemacs command) define-command define-alias current-prefix-arg
          *last-command-event*)
    (only (schemacs buffer) get-buffer-create current-buffer
          *inhibit-read-only*
          *current-buffer* with-current-buffer buffer-name buffer-file-name
          erase-buffer buffer-local-value set-buffer-local-value!
          local-variable-p make-overlay overlay-get overlay-put
          overlays-at overlays-in next-overlay-change
          previous-overlay-change overlay-lists delete-overlay
          use-local-map buffer-live-p set-buffer set-buffer-modified-p
          buffer-modified-p buffer-read-only? set!buffer-read-only
          bufferp bury-buffer)
    (only (schemacs editfns) insert point point-min point-max goto-char
          bobp eobp save-excursion
          message format format-message buffer-string
          insert-buffer-substring char-after
          narrow-to-region save-restriction widen
          delete-region line-beginning-position line-end-position)
    (only (schemacs search) search-forward string-match)
    (only (schemacs cmds) delete-char forward-char backward-char)
    (only (schemacs coding) *coding-system-for-read*)
    (only (schemacs files) kill-buffer y-or-n-p null-device)
    (only (schemacs simple) next-line previous-line fundamental-mode)
    (only (schemacs keyboard) key-binding sit-for)
    (only (schemacs dispnew) ding)
    (only (schemacs subr) suppress-keymap add-hook run-hooks user-error
          shell-quote-argument delq)
    (only (schemacs keymap) define-key make-sparse-keymap)
    (only (schemacs syntax) skip-chars-forward skip-chars-backward)
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs minibuffer) read-from-minibuffer format-prompt
          make<history> completing-read shell-command)
    (only (schemacs window) display-buffer other-window get-buffer-window
          delete-other-windows)
    (only (schemacs frame) window-frame raise-frame display-graphic-p
          selected-window window-body-width select-window
          set-window-buffer! window-live-p)
    (only (schemacs fileio) file-exists-p file-directory-p
          file-name-as-directory expand-file-name
          file-name-nondirectory
          directory-file-name copy-file)
    (only (schemacs diredc) directory-files)
    (only (schemacs fns) nth concat %length delete mapcar copy-sequence
          sort mapc nconc string-lessp)
    (only (schemacs data) mod)
    (only (schemacs timefns) decode-time time-convert)
    (only (schemacs simple) decoded-time-month decoded-time-day
          decoded-time-year decoded-time-hour decoded-time-minute
          decoded-time-second)
    (only (schemacs vc ediff-init) ediff-meta-buffer ediff-metajob-name
           set!ediff-meta-buffer set!ediff-metajob-name
          ediff-buffer-live-p ediff-with-current-buffer
          ediff-abbreviate-file-name ediff-abbrev-jobname
          ediff-reset-mouse
          ediff-event-point ediff-event-buffer
          ediff-kill-buffer-carefully ediff-overlay-start ediff-overlay-end
          ediff-overlay-put ediff-listable-file ediff-file-size
          ediff-file-modtime ediff-nonempty-string-p
          ediff-one-filegroup-metajob ediff-collect-diffs-metajob
          ediff-patch-metajob ediff-merge-metajob
          ediff-comparison-metajob3 ediff-revision-metajob
          ediff-ancestor-metajob ediff-metajob3 ediff-3way-job
          ediff-job-name ediff-control-buffer ediff-buffer-A
          ediff-buffer-B ediff-buffer-C ediff-number-of-differences
          ediff-current-difference ediff-custom-diff-buffer
          ediff-tmp-buffer ediff-coding-system-for-read
          ediff-merge-filename-prefix ediff-merge-store-file
          set!ediff-merge-store-file
          ediff-no-emacs-help-in-control-buffer ediff-autostore-merges
          ediff-keep-variants ediff-use-toolbar-p)
    (only (schemacs vc ediff-wind)
          ediff-window-A ediff-window-B ediff-window-C
          ediff-skip-unsuitable-frames ediff-get-visible-buffer-window)
    (only (schemacs vc ediff-diff)
          *ediff-unique-buffer-name-function* ediff-same-contents
          ediff-custom-diff-program ediff-custom-diff-options)
    (only (schemacs vc ediff-merg) *ediff-recenter-function*)
    (only (schemacs vc ediff-help) *ediff-documentation-function*))
  (export
   ediff-meta-buffer ediff-parent-meta-buffer ediff-registry-buffer
   ediff-meta-buffer-map ediff-dir-diffs-buffer-map ediff-meta-action-function
   ediff-meta-redraw-function ediff-session-action-function
   set!ediff-session-action-function
   ediff-metajob-name ediff-meta-diff-buffer ediff-recurse-to-subdirectories
   ediff-filtering-regexp-history ediff-default-filtering-regexp
   ediff-meta-list ediff-meta-session-number ediff-dir-difference-list
   ediff-dir-diffs-buffer ediff-session-registry set!ediff-session-registry
   ediff-meta-truncate-filenames
   ediff-meta-mode-hook ediff-registry-setup-hook
   ediff-before-session-group-setup-hooks
   ediff-after-session-group-setup-hook ediff-quit-session-group-hook
   ediff-show-registry-hook ediff-show-session-group-hook
   ediff-meta-buffer-keymap-setup-hook ediff-meta-patchbufer
   set!ediff-meta-patchbufer
   ediff-verbose-help-enabled ediff-before-directory-setup-hooks
   *ediff-after-quit-hook-internal*
   *ediff-compute-custom-diffs-maybe-function*
   *ediff-directories-internal-function*
   *ediff-directory-revisions-internal-function*
   *ediff-merge-files-function* *ediff-patch-file-internal-function*
   ediff-membership-code1 ediff-membership-code2 ediff-membership-code3
   ediff-product-of-memcodes
   ediff-get-group-buffer ediff-get-group-regexp ediff-get-group-objA
   ediff-get-group-objB ediff-get-group-objC
   ediff-get-group-merge-autostore-dir ediff-get-group-comparison-func
   ediff-get-session-buffer ediff-get-session-status
   ediff-set-session-status ediff-get-session-objA ediff-get-session-objB
   ediff-get-session-objC ediff-get-session-objA-name
   ediff-get-session-objB-name ediff-get-session-objC-name
   ediff-get-file-eqstatus ediff-set-file-eqstatus
   ediff-make-new-meta-list-element ediff-make-new-meta-list-header
   ediff-get-session-activity-marker ediff-meta-session-p
   ediff-toggle-verbose-help-meta-buffer ediff-setup-meta-map
   ediff-meta-mode ediff-next-meta-item ediff-next-meta-item1
   ediff-previous-meta-item ediff-previous-meta-item1
   ediff-add-slash-if-directory ediff-toggle-filename-truncation
   ediff-intersect-directories ediff-get-directory-files-under-revision
   ediff-prepare-meta-buffer
   ediff-insert-session-activity-marker-in-meta-buffer
   ediff-insert-session-status-in-meta-buffer
   ediff-replace-session-activity-marker-in-meta-buffer
   ediff-replace-session-status-in-meta-buffer
   ediff-insert-session-info-in-meta-buffer
   ediff-redraw-directory-group-buffer
   ediff-update-markers-in-dir-meta-buffer
   ediff-update-session-marker-in-dir-meta-buffer
   ediff-problematic-session-p ediff-meta-insert-file-info1
   ediff-months ediff-fill-leading-zero ediff-format-date
   ediff-insert-dirs-in-meta-buffer ediff-draw-dir-diffs
   ediff-bury-dir-diffs-buffer ediff-show-dir-diffs ediff-dir-diff-copy-file
   ediff-up-meta-hierarchy ediff-redraw-registry-buffer ediff-set-meta-overlay
   ediff-mark-for-hiding-at-pos ediff-mark-session-for-hiding
   ediff-mark-for-operation-at-pos ediff-mark-session-for-operation
   ediff-hide-marked-sessions ediff-operate-on-marked-sessions
   ediff-append-custom-diff ediff-collect-custom-diffs
   ediff-meta-show-patch ediff-filegroup-action ediff-registry-action
   ediff-show-meta-buffer ediff-show-current-session-meta-buffer
   ediff-show-meta-buff-from-registry ediff-show-registry
   ediff-update-meta-buffer ediff-update-registry ediff-cleanup-meta-buffer
   ediff-safe-to-quit ediff-quit-meta-buffer ediff-dispose-of-meta-buffer
   ediff-get-meta-info ediff-get-meta-overlay-at-pos
   ediff-get-session-number-at-pos ediff-next-meta-overlay-start
   ediff-previous-meta-overlay-start ediff-patch-file-form-meta
   ediff-unmark-all-for-operation ediff-unmark-all-for-hiding
   ediff-meta-mark-equal-files ediff-mark-if-equal)
  (begin

    (define-syntax ediff-defvar-local
      ;; "(symbol value &optional doc)", Emacs's macro at `:64'. Each
      ;; library that uses it repeats it (a library's macro cannot be
      ;; reached back through ediff's require cycle).
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ name val)
           (let* ((n (syntax->datum #'name))
                  (setter (datum->syntax
                           stx
                           (string->symbol
                            (string-append "set!" (symbol->string n)))))
                  (key (datum->syntax stx (list 'quote n))))
             (quasisyntax
              (begin
                (define (#,(syntax name) . %buffer-arg)
                  (buffer-local-value
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key #,(syntax val)))
                (define (#,setter value . %buffer-arg)
                  (set-buffer-local-value!
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key value))
                (put #,key 'permanent-local #t)))))
          ((_ name val doc)
           (let* ((n (syntax->datum #'name))
                  (setter (datum->syntax
                           stx
                           (string->symbol
                            (string-append "set!" (symbol->string n)))))
                  (key (datum->syntax stx (list 'quote n))))
             (quasisyntax
              (begin
                (define (#,(syntax name) . %buffer-arg)
                  #,(syntax doc)
                  (buffer-local-value
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key #,(syntax val)))
                (define (#,setter value . %buffer-arg)
                  (set-buffer-local-value!
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key value))
                (put #,key 'permanent-local #t))))))))

    (define (%ediff-not-ported name)
      ;; The stand-in for a function a library above this one owns.
      (lambda args
        (error (string-append (symbol->string name)
                              " is not available: an Ediff library above"
                              " (schemacs vc ediff-mult) is not loaded"))))

    (define (%nil? x)
      ;; Emacs's `(null x)', which is true for both of this tree's nils.
      (or (not x) (null? x)))

    (define *ediff-compute-custom-diffs-maybe-function*
      ;; ediff-util's `ediff-compute-custom-diffs-maybe'
      ;; (ediff-util.el:3127).
      (make-parameter
       (%ediff-not-ported 'ediff-compute-custom-diffs-maybe)))
    (define *ediff-directories-internal-function*
      ;; ediff.el's `ediff-directories-internal' (ediff.el:788).
      (make-parameter (%ediff-not-ported 'ediff-directories-internal)))
    (define *ediff-directory-revisions-internal-function*
      ;; ediff.el's `ediff-directory-revisions-internal'
      ;; (ediff.el:861).
      (make-parameter
       (%ediff-not-ported 'ediff-directory-revisions-internal)))
    (define *ediff-merge-files-function*
      ;; ediff.el's `ediff-merge-files' (ediff.el:1145).
      (make-parameter (%ediff-not-ported 'ediff-merge-files)))
    (define *ediff-patch-file-internal-function*
      ;; ediff-ptch.el's `ediff-patch-file-internal' (ediff-ptch.el:668).
      (make-parameter (%ediff-not-ported 'ediff-patch-file-internal)))

    ;; `ediff-util.el:30''s `defvar', declared here because the startup
    ;; hooks below add to it (a placement departure, in the header).
    (define *ediff-after-quit-hook-internal* (make-parameter '()))

    ;; meta-buffer
    (ediff-defvar-local ediff-parent-meta-buffer #f)
    ;; the registry buffer
    (define ediff-registry-buffer #f)

    (define ediff-meta-buffer-brief-message
      (string-append "Ediff Session Group Panel: %s\n\n"
                     "     Type ? to show useful commands in this buffer\n\n"))

    (define ediff-meta-buffer-verbose-message
      (string-append
       "Ediff Session Group Panel: %s\n"
       "\n"
       "Useful commands (type ? to hide them and free up screen):\n"
       "     mouse-2, v, or RET over session record:   start that Ediff session\n"
       "     M:\tin sessions invoked from here, brings back this group panel\n"
       "     R:\tdisplay the registry of active Ediff sessions\n"
       "     h:\tmark session for hiding (toggle)\n"
       "     x:\thide marked sessions; with prefix arg: unhide\n"
       "     m:\tmark session for a non-hiding operation (toggle)\n"
       " uh/um:\tunmark all sessions marked for hiding/operation\n"
       " n,SPC:\tnext session\n"
       " p,DEL:\tprevious session\n"
       "     E:\tbrowse Ediff manual\n"
       "     T:\ttoggle truncation of long file names\n"
       "     q:\tquit this session group\n"))

    (ediff-defvar-local ediff-meta-buffer-map #f
      "The keymap for the meta buffer.")
    ;; `ediff-dir-diffs-buffer-map' is defined after its two commands
    ;; (`ediff-bury-dir-diffs-buffer' and `ediff-dir-diff-copy-file'),
    ;; a placement departure named in the header.

    ;; Variable specifying the action to take when the use invokes ediff
    ;; in the meta buffer. This is usually `ediff-registry-action' or
    ;; `ediff-filegroup-action'.
    (ediff-defvar-local ediff-meta-action-function #f)
    ;; Tells `ediff-update-meta-buffer' how to redraw it.
    (ediff-defvar-local ediff-meta-redraw-function #f)
    ;; Tells `ediff-filegroup-action' and similar procedures how to
    ;; invoke Ediff for the sessions in a given session group.
    (ediff-defvar-local ediff-session-action-function #f)
    ;; buffer used to collect custom diffs from individual sessions in
    ;; the group
    (ediff-defvar-local ediff-meta-diff-buffer #f)
    ;; t means recurse into subdirs when deciding which files have same
    ;; contents
    (ediff-defvar-local ediff-recurse-to-subdirectories #f)

    ;; history var to use for filtering groups of files
    (define ediff-filtering-regexp-history (make<history> '()))

    (define-custom ediff-default-filtering-regexp #f
      "Default regular expression used as a filename filter in multifile comparisons.
Should be a sexp.  For instance (car ediff-filtering-regexp-history) or nil."
      ;; Emacs `eval`s this value; a Scheme library cannot evaluate the
      ;; expression, so the value is a thunk called where Emacs evals
      ;; (a named departure, in the header).
      :type 'sexp :risky #t :group 'ediff-mult)

    ;; This has the form ((meta-buf regexp dir1 dir2 dir3
    ;; merge-auto-store-dir) (ctl-buf session-status (file1 . eq-status)
    ;; (file2 . eq-status) (file3 . eq-status)) ...). If ctl-buf is nil,
    ;; the file-pair hasn't processed yet. If it is killed-buffer
    ;; object, the file pair has been processed. If it is a live buffer,
    ;; this means ediff is still working on the pair. Eq-status of a
    ;; file is t if the file equals some other file in the same group.
    (ediff-defvar-local ediff-meta-list #f)
    (ediff-defvar-local ediff-meta-session-number #f)

    ;; the difference list between directories in a directory session
    ;; group
    (ediff-defvar-local ediff-dir-difference-list #f)
    (ediff-defvar-local ediff-dir-diffs-buffer #f)

    ;; The registry of Ediff sessions. A list of control buffers.
    (define ediff-session-registry '())
    ;; ediff-util adds a new control buffer to it; a cross-library write
    ;; needs a setter here (a plain `define` is a constant elsewhere).
    (define (set!ediff-session-registry v)
      (set! ediff-session-registry v))

    (define-custom ediff-meta-truncate-filenames #t
      "If non-nil, truncate long file names in the session group buffers.
This can be toggled with `ediff-toggle-filename-truncation'."
      :type 'boolean :group 'ediff-mult)

    (define-custom ediff-meta-mode-hook '()
      "Hooks run just after setting up meta mode."
      :type 'hook :group 'ediff-mult)

    (define-custom ediff-registry-setup-hook '()
      "Hooks run just after the registry control panel is set up."
      :type 'hook :group 'ediff-mult)

    (define-custom ediff-before-session-group-setup-hooks '()
      "Hook run before Ediff arranges the window for group-level operations.
It is used by commands such as `ediff-directories'.
This hook can be used to save the previous window config, which can be
restored on `ediff-quit', `ediff-suspend', or
`ediff-quit-session-group-hook'."
      :type 'hook :group 'ediff-hook)
    ;; "Because this variable is apparently never used, it's marked as
    ;; obsolete without replacement." (`make-obsolete-variable' is not
    ;; carried for a name no reader would ask about; the docstring says
    ;; it.)

    (define-custom ediff-after-session-group-setup-hook '()
      "Hooks run just after a meta-buffer controlling a session group is run.
One example of this is `ediff-directories'."
      :type 'hook :group 'ediff-mult)
    (define-custom ediff-quit-session-group-hook '()
      "Hooks run just before exiting a session group."
      :type 'hook :group 'ediff-mult)
    (define-custom ediff-show-registry-hook '()
      "Hooks run just after the registry buffer is shown."
      :type 'hook :group 'ediff-mult)
    (define-custom ediff-show-session-group-hook (list delete-other-windows)
      "Hooks run just after a session group buffer is shown."
      :type 'hook :group 'ediff-mult)
    (define-custom ediff-meta-buffer-keymap-setup-hook '()
      "Hooks run just after setting up the `ediff-meta-buffer-map'.
This keymap controls key bindings in the meta buffer and is a local variable.
This means that you can set different bindings for different kinds of meta
buffers."
      :type 'hook :group 'ediff-mult)

    (ediff-defvar-local ediff-meta-patchbufer #f
      "Buffer holding the multi-file patch.  Local to the meta buffer.")

    ;; "The hook `ediff-show-meta-buffer' runs and Emacs never defines"
    ;; (the header).
    (define ediff-before-directory-setup-hooks (make-parameter '()))

    ;;----------------------------------------------------------------
    ;; API for `ediff-meta-list'
    ;;----------------------------------------------------------------
    ;;
    ;; A meta-list is either `ediff-meta-list', which contains a header
    ;; and the list of ediff sessions, or `ediff-dir-difference-list',
    ;; which is a header followed by the list of differences among the
    ;; directories. The header is the same in all meta lists, but the
    ;; rest is different.
    ;;
    ;; (HEADER SESSION1 SESSION2 ...)
    ;;    HEADER: (GROUP-BUF REGEXP OBJA OBJB OBJC SAVE-DIR COMPARISON-FUNC)
    ;;
    ;; SESSION1/2/... are (SESSION-CTL-BUFFER STATUS OBJA OBJB OBJC),
    ;; where OBJ is (FILENAME EQSTATUS).
    (define (ediff-get-group-buffer meta-list)
      (nth 0 (car meta-list)))
    (define (ediff-get-group-regexp meta-list)
      (nth 1 (car meta-list)))
    (define (ediff-get-group-objA meta-list)
      (nth 2 (car meta-list)))
    (define (ediff-get-group-objB meta-list)
      (nth 3 (car meta-list)))
    (define (ediff-get-group-objC meta-list)
      (nth 4 (car meta-list)))
    (define (ediff-get-group-merge-autostore-dir meta-list)
      (nth 5 (car meta-list)))
    (define (ediff-get-group-comparison-func meta-list)
      (nth 6 (car meta-list)))

    (define (ediff-get-session-buffer elt)
      (nth 0 elt))
    (define (ediff-get-session-status elt)
      (nth 1 elt))
    (define (ediff-set-session-status session-info new-status)
      (set-car! (cdr session-info) new-status))
    (define (ediff-get-session-objA elt)
      (nth 2 elt))
    (define (ediff-get-session-objB elt)
      (nth 3 elt))
    (define (ediff-get-session-objC elt)
      (nth 4 elt))
    (define (ediff-get-session-objA-name elt)
      (car (nth 2 elt)))
    (define (ediff-get-session-objB-name elt)
      (car (nth 3 elt)))
    (define (ediff-get-session-objC-name elt)
      (car (nth 4 elt)))
    (define (ediff-get-file-eqstatus elt)
      (nth 1 elt))
    (define (ediff-set-file-eqstatus elt value)
      (set-car! (cdr elt) value))

    (define (ediff-make-new-meta-list-element obj1 obj2 obj3)
      (list #f #f (list obj1 #f) (list obj2 #f) (list obj3 #f)))

    (define (ediff-make-new-meta-list-header regexp
                                             objA objB objC
                                             merge-auto-store-dir
                                             comparison-func)
      (list regexp objA objB objC merge-auto-store-dir comparison-func))

    ;; The activity marker is either + (active session) or - (finished
    ;; session).  Return nil if the session is neither.
    (define (ediff-get-session-activity-marker session)
      (let ((session-buf (ediff-get-session-buffer session)))
        (cond ((not session-buf) #f)         ; virgin session
              ((ediff-buffer-live-p session-buf)
               (char->integer #\+))          ; active session
              (else (char->integer #\-)))))

    ;; checks if the session is a meta session
    (define (ediff-meta-session-p session-info)
      (and (string? (ediff-get-session-objA-name session-info))
           (file-directory-p (ediff-get-session-objA-name session-info))
           (string? (ediff-get-session-objB-name session-info))
           (file-directory-p (ediff-get-session-objB-name session-info))
           (if (string? (ediff-get-session-objC-name session-info))
               (file-directory-p (ediff-get-session-objC-name session-info))
               #t)))

    (ediff-defvar-local ediff-verbose-help-enabled #f
      "If t, display redundant help in `ediff-directories' and other meta buffers.")

    ;; Toggle verbose help in meta-buffers
    (define-command (ediff-toggle-verbose-help-meta-buffer)
      ;; "Toggle showing tediously verbose help in meta buffers."
      (interactive '())
      (set!ediff-verbose-help-enabled (not (ediff-verbose-help-enabled)))
      (ediff-update-meta-buffer (current-buffer) 'must-redraw))

    ;; `ediff-documentation` is ediff.el's command, and ediff.el is
    ;; above this library: ediff-help's seam is what it calls, behind
    ;; this private command (the `E' key and the menu item).
    (define-command (ediff-meta-documentation)
      (interactive '())
      ((*ediff-documentation-function*)))

    ;; set up the keymap in the meta buffer
    (define (ediff-setup-meta-map)
      (set!ediff-meta-buffer-map (make-sparse-keymap))
      (suppress-keymap (ediff-meta-buffer-map))
      (define-key (ediff-meta-buffer-map) "?"
        ediff-toggle-verbose-help-meta-buffer)
      (define-key (ediff-meta-buffer-map) "q"
        ediff-quit-meta-buffer)
      (define-key (ediff-meta-buffer-map) "T"
        ediff-toggle-filename-truncation)
      (define-key (ediff-meta-buffer-map) "R" ediff-show-registry)
      (define-key (ediff-meta-buffer-map) "E" ediff-meta-documentation)
      (define-key (ediff-meta-buffer-map) "v"
        (ediff-meta-action-function))
      (define-key (ediff-meta-buffer-map) "\r"
        (ediff-meta-action-function))
      (define-key (ediff-meta-buffer-map) "SPC" ediff-next-meta-item)
      (define-key (ediff-meta-buffer-map) "n" ediff-next-meta-item)
      (define-key (ediff-meta-buffer-map) "\x7f;" ediff-previous-meta-item)
      (define-key (ediff-meta-buffer-map) "p" ediff-previous-meta-item)
      (define-key (ediff-meta-buffer-map) (vector 'delete)
        ediff-previous-meta-item)
      (define-key (ediff-meta-buffer-map) (vector 'backspace)
        ediff-previous-meta-item)

      (let ((menu-map (make-sparse-keymap)))
        (define-key (ediff-meta-buffer-map)
          (vector 'menu-bar 'ediff-meta-mode)
          (cons "Ediff-Meta" menu-map))
        (define-key menu-map (vector 'ediff-quit-meta-buffer)
          '(menu-item "Quit" ediff-quit-meta-buffer
                      :help "Quit the meta buffer"))
        (define-key menu-map (vector 'ediff-toggle-filename-truncation)
          '(menu-item "Truncate filenames"
                      ediff-toggle-filename-truncation
                      :help "Toggle truncation of long file names in session group buffers"
                      :button (:toggle . ediff-meta-truncate-filenames)))
        (define-key menu-map (vector 'ediff-show-registry)
          '(menu-item "Display Ediff Registry" ediff-show-registry
                      :help "Display Ediff's registry"))
        (define-key menu-map (vector 'ediff-documentation)
          (list 'menu-item "Show Manual" ediff-meta-documentation
                ':help "Display Ediff's manual"))

        (unless (ediff-one-filegroup-metajob)
          (define-key (ediff-meta-buffer-map) "=" #f)
          (define-key (ediff-meta-buffer-map) "=="
            ediff-meta-mark-equal-files)
          (define-key (ediff-meta-buffer-map) "=m"
            ediff-meta-mark-equal-files)
          (define-key (ediff-meta-buffer-map) "=h"
            ediff-meta-mark-equal-files))

        (define-key menu-map (vector 'ediff-next-meta-item)
          '(menu-item "Next" ediff-next-meta-item
                      :help "Move to the next item in Ediff registry or session group buffer"))
        (define-key menu-map (vector 'ediff-previous-meta-item)
          '(menu-item "Previous" ediff-previous-meta-item
                      :help "Move to the previous item in Ediff registry or session group buffer")))

      (if (ediff-no-emacs-help-in-control-buffer)
          (define-key (ediff-meta-buffer-map) "\x08"
            ediff-previous-meta-item))
      (define-key (ediff-meta-buffer-map) (vector 'mouse-2)
        (ediff-meta-action-function))

      (use-local-map (ediff-meta-buffer-map))
      ;; modify `ediff-meta-buffer-map' here
      (run-hooks ediff-meta-buffer-keymap-setup-hook))

    ;; An empty map: Emacs's `define-derived-mode' makes one of its own
    ;; and `ediff-setup-meta-map' installs the working one.
    (define ediff-meta-mode-map (make-sparse-keymap))

    (define-derived-mode
      (ediff-meta-mode fundamental-mode "MetaEdiff"
                     ediff-meta-mode-map ediff-meta-mode-hook)
      "This mode controls all operations on Ediff session groups.
It is entered through one of the following commands:
	`ediff-directories'
	`edirs'
	`ediff-directories3'
	`edirs3'
	`ediff-merge-directories'
	`edirs-merge'
	`ediff-merge-directories-with-ancestor'
	`edirs-merge-with-ancestor'
	`ediff-directory-revisions'
	`edir-revisions'
	`ediff-merge-directory-revisions'
	`edir-merge-revisions'
	`ediff-merge-directory-revisions-with-ancestor'
	`edir-merge-revisions-with-ancestor'

Commands:
\\{ediff-meta-buffer-map}")

    (define-command (ediff-next-meta-item . rest)
      ;; "Move to the next item in Ediff registry or session group
      ;; buffer. Moves in circular fashion. With numeric prefix arg
      ;; COUNT, skip this many items."
      (interactive (list (current-prefix-arg)))
      (let ((count (if (and (pair? rest) (car rest)) (car rest) 1))
            (overl #f))
        (while-e (< 0 count)
          (set! count (- count 1))
          (ediff-next-meta-item1)
          (set! overl (ediff-get-meta-overlay-at-pos (point)))
          ;; skip invisible ones
          (while-e (and overl (overlay-get overl 'invisible))
            (ediff-next-meta-item1)
            (set! overl (ediff-get-meta-overlay-at-pos (point)))))))

    ;; Move to the next meta item
    (define (ediff-next-meta-item1)
      (let ((pos (ediff-next-meta-overlay-start (point))))
        (if pos (goto-char pos))
        (if (eq? (ediff-metajob-name) 'ediff-registry)
            (if (and (ediff-get-meta-info (current-buffer) pos 'noerror)
                     (search-forward "*Ediff" #f #t))
                (skip-chars-backward "a-zA-Z*"))
            (if (> (skip-chars-forward "-+?H* \t0-9") 0)
                (backward-char 1)))))

    (define-command (ediff-previous-meta-item . rest)
      ;; "Move to the previous item in Ediff registry or session group
      ;; buffer. Moves in circular fashion. With numeric prefix arg
      ;; COUNT, skip this many items."
      (interactive (list (current-prefix-arg)))
      (let ((count (if (and (pair? rest) (car rest)) (car rest) 1))
            (overl #f))
        (while-e (< 0 count)
          (set! count (- count 1))
          (ediff-previous-meta-item1)
          (set! overl (ediff-get-meta-overlay-at-pos (point)))
          ;; skip invisible ones
          (while-e (and overl (overlay-get overl 'invisible))
            (ediff-previous-meta-item1)
            (set! overl (ediff-get-meta-overlay-at-pos (point)))))))

    (define (ediff-previous-meta-item1)
      (let ((pos (ediff-previous-meta-overlay-start (point))))
        (if pos (goto-char pos))
        (if (eq? (ediff-metajob-name) 'ediff-registry)
            (if (and (ediff-get-meta-info (current-buffer) pos 'noerror)
                     (search-forward "*Ediff" #f #t))
                (skip-chars-backward "a-zA-Z*"))
            (if (> (skip-chars-forward "-+?H* \t0-9") 0)
                (backward-char 1)))))

    (define (ediff-add-slash-if-directory dir file)
      (if (file-directory-p (concat dir file))
          (file-name-as-directory file)
          file))

    (define-command (ediff-toggle-filename-truncation)
      ;; "Toggle truncation of long file names in session group
      ;; buffers. Set `ediff-meta-truncate-filenames' variable if you
      ;; want to change the default behavior."
      (interactive '())
      (ediff-meta-truncate-filenames
       (not (ediff-meta-truncate-filenames)))
      (ediff-update-meta-buffer (current-buffer) 'must-redraw))

    ;; These are used to encode membership of files in directory1/2/3.
    ;; Membership code of a file is a product of codes for the
    ;; directories where this file is in.
    (define ediff-membership-code1 2)
    (define ediff-membership-code2 3)
    (define ediff-membership-code3 5)
    (define ediff-product-of-memcodes
      (* ediff-membership-code1 ediff-membership-code2
         ediff-membership-code3))

    ;; DIR1, DIR2, DIR3 are directories. DIR3 can be nil. OUTPUT-DIR is
    ;; a directory for auto-storing the results of merge jobs. Can be
    ;; nil. REGEXP is nil or a filter regexp; only file names that
    ;; match the regexp are considered. If a file is a directory in
    ;; dir1 but not dir2 (or vice versa), it is not included in the
    ;; intersection. However, a regular file that is a dir in dir3 is
    ;; included, since dir3 files are supposed to be ancestors for
    ;; merging. If COMPARISON-FUNC is given, use it.
    ;;
    ;; Returns (COMMON-PART DIFF-LIST), with COMMON-PART
    ;; (META-HEADER (f1 f2 f3) ...) and DIFF-LIST
    ;; (META-HEADER (file . num) ...), where num encodes the set of
    ;; dirs where the file is found: 2 - only dir1; 3 - only dir2; 5 -
    ;; only dir3; 6 - dir1&2; 10 - dir1&3; etc.
    (define (ediff-intersect-directories jobname
                                         regexp dir1 dir2
                                         . rest)
      (let ((dir3 (and (pair? rest) (car rest)))
            (merge-autostore-dir (and (pair? rest) (pair? (cdr rest))
                                      (cadr rest)))
            (lis1 #f) (lis2 #f) (lis3 #f) (common #f)
            (auxdir1 #f) (auxdir2 #f) (auxdir3 #f)
            (common-part #f) (difflist #f))

        (set! auxdir1 (file-name-as-directory dir1))
        (set! lis1 (directory-files auxdir1 #f regexp))
        (set! lis1 (delete "." lis1))
        (set! lis1 (delete ".." lis1))
        (set! lis1 (mapcar
                    (lambda (elt)
                      (ediff-add-slash-if-directory auxdir1 elt))
                    lis1))
        (set! auxdir2 (file-name-as-directory dir2))
        (set! lis2 (directory-files auxdir2 #f regexp))
        (set! lis2 (delete "." lis2))
        (set! lis2 (delete ".." lis2))
        (set! lis2 (mapcar
                    (lambda (elt)
                      (ediff-add-slash-if-directory auxdir2 elt))
                    lis2))

        (if (string? dir3)
            (begin
              (set! auxdir3 (file-name-as-directory dir3))
              (set! lis3 (directory-files auxdir3 #f regexp))
              (set! lis3 (delete "." lis3))
              (set! lis3 (delete ".." lis3))
              (set! lis3 (mapcar
                          (lambda (elt)
                            (ediff-add-slash-if-directory auxdir3 elt))
                          lis3))))

        (if (ediff-nonempty-string-p merge-autostore-dir)
            (set! merge-autostore-dir
                  (file-name-as-directory merge-autostore-dir)))
        (set! common (seq-intersection lis1 lis2 string=?))

        ;; In merge with ancestor jobs, we don't intersect with lis3.
        ;; If there is no ancestor, we'll offer to merge without the
        ;; ancestor. So, we intersect with lis3 only when we are doing
        ;; 3-way file comparison.
        (if (and lis3 (ediff-comparison-metajob3 jobname))
            (set! common (seq-intersection common lis3 string=?)))

        ;; copying is needed because sort sorts via side effects
        (set! common (sort (copy-sequence common) string-lessp))

        ;; compute difference list
        (set! difflist (seq-difference
                        (seq-union (seq-union lis1 lis2 string=?)
                                   (or lis3 '())
                                   string=?)
                        common
                        string=?))
        (set! difflist (delete "." difflist))
        ;; copying is needed because sort sorts via side effects
        (set! difflist (sort (copy-sequence (delete ".." difflist))
                             string-lessp))

        (set! difflist (mapcar (lambda (elt) (cons elt 1)) difflist))

        ;; check for files belonging to lis1/2/3
        (mapc (lambda (elt)
                (if (member (car elt) lis1)
                    (set-cdr! elt (* (cdr elt) ediff-membership-code1)))
                (if (member (car elt) lis2)
                    (set-cdr! elt (* (cdr elt) ediff-membership-code2)))
                (if (member (car elt) (or lis3 '()))
                    (set-cdr! elt (* (cdr elt) ediff-membership-code3))))
              difflist)
        (set! difflist (cons
                        ;; diff metalist header
                        (ediff-make-new-meta-list-header regexp
                                                         auxdir1 auxdir2
                                                         auxdir3
                                                         merge-autostore-dir
                                                         string=?)
                        difflist))

        (set! common-part
              (cons
               ;; metalist header
               (ediff-make-new-meta-list-header regexp
                                                auxdir1 auxdir2 auxdir3
                                                merge-autostore-dir
                                                string=?)
               (mapcar
                (lambda (elt)
                  (ediff-make-new-meta-list-element
                   (expand-file-name (concat auxdir1 elt))
                   (expand-file-name (concat auxdir2 elt))
                   (if lis3
                       (begin
                         ;; The following is done because: In merging
                         ;; with ancestor, we don't intersect with lis3.
                         ;; So, it is possible that elt is a file in
                         ;; auxdir1/2 but a directory in auxdir3. Or elt
                         ;; may not exist in auxdir3 at all. In the
                         ;; first case, we add a slash at the end. In
                         ;; the second case, we insert nil.
                         (set! elt (ediff-add-slash-if-directory auxdir3
                                                                 elt))
                         (if (file-exists-p (concat auxdir3 elt))
                             (expand-file-name (concat auxdir3 elt))
                             #f))
                       #f)))
                common)))
        ;; return result
        (cons common-part difflist)))

    ;; find directory files that are under revision. Include
    ;; subdirectories, since we may visit them recursively. DIR1 is the
    ;; directory to inspect. MERGE-AUTOSTORE-DIR is the directory where
    ;; to auto-store the results of merges. Can be nil.
    (define (ediff-get-directory-files-under-revision _jobname
                                                     regexp dir1
                                                     . rest)
      (let ((merge-autostore-dir (and (pair? rest) (car rest)))
            (lis1 #f) (elt #f) (common '()) (auxdir1 #f))
        (set! auxdir1 (file-name-as-directory dir1))
        (set! lis1 (directory-files auxdir1 #f regexp))

        (if (ediff-nonempty-string-p merge-autostore-dir)
            (set! merge-autostore-dir
                  (file-name-as-directory merge-autostore-dir)))

        (while-e lis1
          (set! elt (car lis1))
          (set! lis1 (cdr lis1))
          ;; take files under revision control
          (cond ((file-directory-p (concat auxdir1 elt))
                 (set! common
                       (cons (ediff-add-slash-if-directory auxdir1 elt)
                             common)))
                ;; The C's `(featurep 'vc-hooks)' arm is not carried:
                ;; vc-hooks is not ported. The two `,v' probes below are
                ;; the arms that stand in for it (a named departure).
                ((file-exists-p (concat auxdir1 elt ",v"))
                 (set! common (cons elt common)))
                ((file-exists-p (concat auxdir1 "RCS/" elt ",v"))
                 (set! common (cons elt common)))))

        (set! common (delete "./" common))
        (set! common (delete "../" common))
        (set! common (delete "RCS" common))
        (set! common (delete "CVS" common))

        ;; copying is needed because sort sorts via side effects
        (set! common (sort (copy-sequence common) string-lessp))

        ;; return result
        (cons
         ;; header -- has 6 elements. Meta buffer is prepended later by
         ;; `ediff-prepare-meta-buffer'
         (ediff-make-new-meta-list-header regexp
                                          auxdir1 #f #f
                                          merge-autostore-dir #f)
         (mapcar (lambda (elt)
                   (ediff-make-new-meta-list-element
                    (expand-file-name (concat auxdir1 elt)) #f #f))
                 common))))

    ;; Prepare meta-buffer in accordance with the argument-function and
    ;; redraw-function. Must return the created meta-buffer.
    (define (ediff-prepare-meta-buffer action-func meta-list
                                       meta-buffer-name redraw-function
                                       jobname . rest)
      (let* ((startup-hooks (and (pair? rest) (car rest)))
             (meta-buffer-name
              ((*ediff-unique-buffer-name-function*) meta-buffer-name "*"))
             (meta-buffer (get-buffer-create meta-buffer-name)))
        (ediff-with-current-buffer
            meta-buffer
          (lambda ()
            ;; comes first
            (ediff-meta-mode)

            (set!ediff-meta-action-function action-func)
            (set!ediff-meta-redraw-function redraw-function)
            (set!ediff-metajob-name jobname)
            (set!ediff-meta-buffer meta-buffer)

            ;; comes after `ediff-meta-action-function' is set
            (ediff-setup-meta-map)

            (if (eq? (ediff-metajob-name) 'ediff-registry)
                (begin
                  (set! ediff-registry-buffer meta-buffer)
                  (set!ediff-meta-list meta-list)
                  ;; this func is used only from registry buffer, not
                  ;; from other meta-buffs.
                  (define-key
                   (ediff-meta-buffer-map) "M"
                   ediff-show-meta-buff-from-registry))
                ;; Initialize the meta list -- we don't do this for
                ;; registry.
                (set!ediff-meta-list
                 ;; add meta-buffer to the list header
                 (cons (cons meta-buffer (car meta-list))
                       (cdr meta-list))))

            (or (eq? meta-buffer ediff-registry-buffer)
                (set! ediff-session-registry
                      (cons meta-buffer ediff-session-registry)))

            ;; redraw-function uses `ediff-meta-list'
            (redraw-function (ediff-meta-list))

            ;; set read-only/non-modified
            (set!buffer-read-only (current-buffer) #t)
            (set-buffer-modified-p #f)

            (mapc (lambda (f) (f)) startup-hooks)

            ;; Arrange to show directory contents differences. Must be
            ;; after run startup-hooks, since `ediff-dir-difference-list'
            ;; is set inside these hooks.
            (if (eq? action-func ediff-filegroup-action)
                (begin
                  ;; put meta buffer in (car ediff-dir-difference-list)
                  (let ((ddl (ediff-dir-difference-list)))
                    (set!ediff-dir-difference-list
                     (cons (cons meta-buffer (and (pair? ddl) (car ddl)))
                           (if (pair? ddl) (cdr ddl) '()))))

                  (or (ediff-one-filegroup-metajob jobname)
                      (ediff-draw-dir-diffs (ediff-dir-difference-list)))
                  (define-key (ediff-meta-buffer-map) "h"
                    ediff-mark-for-hiding-at-pos)
                  (define-key (ediff-meta-buffer-map) "x"
                    ediff-hide-marked-sessions)
                  (define-key (ediff-meta-buffer-map) "m"
                    ediff-mark-for-operation-at-pos)
                  (define-key (ediff-meta-buffer-map) "u" #f)
                  (define-key (ediff-meta-buffer-map) "um"
                    ediff-unmark-all-for-operation)
                  (define-key (ediff-meta-buffer-map) "uh"
                    ediff-unmark-all-for-hiding)

                  (define-key
                   (ediff-meta-buffer-map)
                   (vector 'menu-bar 'ediff-meta-mode
                           'ediff-hide-marked-sessions)
                   '(menu-item "Hide marked" ediff-hide-marked-sessions
                               :help "Hide marked sessions.  With prefix arg, unhide"))

                  (define-key
                   (ediff-meta-buffer-map)
                   (vector 'menu-bar 'ediff-meta-mode
                           'ediff-mark-for-hiding-at-pos)
                   '(menu-item "Mark for hiding" ediff-mark-for-hiding-at-pos
                               :help "Mark session for hiding.  With prefix arg, unmark"))

                  (define-key
                   (ediff-meta-buffer-map)
                   (vector 'menu-bar 'ediff-meta-mode
                           'ediff-mark-for-operation-at-pos)
                   '(menu-item "Mark for group operation"
                               ediff-mark-for-operation-at-pos
                               :help "Mark session for a group operation.  With prefix arg, unmark"))

                  (define-key
                   (ediff-meta-buffer-map)
                   (vector 'menu-bar 'ediff-meta-mode
                           'ediff-unmark-all-for-hiding)
                   '(menu-item "Unmark all for hiding"
                               ediff-unmark-all-for-hiding
                               :help "Unmark all sessions marked for hiding"))

                  (define-key
                   (ediff-meta-buffer-map)
                   (vector 'menu-bar 'ediff-meta-mode
                           'ediff-unmark-all-for-operation)
                   '(menu-item "Unmark all for group operation"
                               ediff-unmark-all-for-operation
                               :help "Unmark all sessions marked for operation"))

                  (cond ((ediff-collect-diffs-metajob jobname)
                         (define-key (ediff-meta-buffer-map)
                           (vector 'menu-bar 'ediff-meta-mode
                                   'ediff-collect-custom-diffs)
                           '(menu-item "Collect diffs"
                                       ediff-collect-custom-diffs
                                       :help "Collect custom diffs of marked sessions in buffer `*Ediff Multifile Diffs*'"))
                         (define-key (ediff-meta-buffer-map) "P"
                           ediff-collect-custom-diffs))
                        ((ediff-patch-metajob jobname)
                         (define-key (ediff-meta-buffer-map)
                           (vector 'menu-bar 'ediff-meta-mode
                                   'ediff-meta-show-patch)
                           '(menu-item "Show multi-file patch"
                                       ediff-meta-show-patch
                                       :help "Show the multi-file patch associated with this group session"))
                         (define-key (ediff-meta-buffer-map) "P"
                           ediff-meta-show-patch)))
                  (define-key (ediff-meta-buffer-map) "^"
                    ediff-up-meta-hierarchy)
                  (define-key (ediff-meta-buffer-map) "D"
                    ediff-show-dir-diffs)

                  (define-key
                   (ediff-meta-buffer-map)
                   (vector 'menu-bar 'ediff-meta-mode
                           'ediff-up-meta-hierarchy)
                   '(menu-item "Go to parent session"
                               ediff-up-meta-hierarchy
                               :help "Go to the parent session group buffer"))

                  (define-key
                   (ediff-meta-buffer-map)
                   (vector 'menu-bar 'ediff-meta-mode
                           'ediff-show-dir-diffs)
                   '(menu-item "Diff directories" ediff-show-dir-diffs
                               :help "Display differences among the directories involved in session group"))))

            (if (eq? (ediff-metajob-name) 'ediff-registry)
                (run-hooks ediff-registry-setup-hook)
                (run-hooks ediff-after-session-group-setup-hook))))
        meta-buffer))

    ;; Insert the activity marker for session SESSION in the meta buffer
    ;; at point.
    (define (ediff-insert-session-activity-marker-in-meta-buffer session)
      (let ((m (ediff-get-session-activity-marker session)))
        ;; virgin session
        (insert (if m (string (integer->char m)) " "))))

    ;; Insert session status at point.
    (define (ediff-insert-session-status-in-meta-buffer session)
      (let ((s (ediff-get-session-status session)))
        ;; normal session, no marks or hidings
        (insert (if s (string (integer->char s)) " "))))

    ;; `(eq (char-after (point)) NEW-MARKER)' where the tree's
    ;; `char-after' answers a character and the marker is its code.
    (define (%char-code-at pos)
      (let ((c (char-after pos)))
        (and c (char->integer c))))

    ;; If NEW-MARKER is non-nil, use it to substitute the current
    ;; activity marker in the meta buffer. If nil, use SPC.
    (define (ediff-replace-session-activity-marker-in-meta-buffer pt new-marker)
      (let* ((overl (ediff-get-meta-overlay-at-pos pt))
             (session-info (overlay-get overl 'ediff-meta-info))
             (activity-marker (ediff-get-session-activity-marker session-info))
             (buffer-read-only #f))
        (or new-marker activity-marker (set! new-marker (char->integer #\space)))
       (parameterize ((*inhibit-read-only* #t))
        (goto-char (ediff-overlay-start overl))
        ;; if the marker shown in the buffer is the same as NEW-MARKER,
        ;; do nothing
        (unless (eqv? (%char-code-at (point)) new-marker)
          (insert (string (integer->char new-marker)))
          (delete-char 1)
          (set-buffer-modified-p #f)))))

    ;; If NEW-STATUS is non-nil, use it to substitute the current status
    ;; marker in the meta buffer. If nil, use SPC.
    (define (ediff-replace-session-status-in-meta-buffer pt new-status)
      (let* ((overl (ediff-get-meta-overlay-at-pos pt))
             (session-info (overlay-get overl 'ediff-meta-info))
             (status (ediff-get-session-status session-info))
             (buffer-read-only #f))
        (set! new-status (or new-status status (char->integer #\space)))
       (parameterize ((*inhibit-read-only* #t))
        (goto-char (ediff-overlay-start overl))
        (forward-char 1)     ; status is the second char in session record
        ;; if the marker shown in the buffer is the same as NEW-MARKER,
        ;; do nothing
        (unless (eqv? (%char-code-at (point)) new-status)
          (insert (string (integer->char new-status)))
          (delete-char 1)
          (set-buffer-modified-p #f)))))

    ;; insert all file info in meta buffer for a given session
    (define (ediff-insert-session-info-in-meta-buffer session-info sessionNum)
      (let ((f1 (ediff-get-session-objA session-info))
            (f2 (ediff-get-session-objB session-info))
            (f3 (ediff-get-session-objC session-info))
            (pt (point))
            (hidden (eqv? (ediff-get-session-status session-info)
                          (char->integer #\I))))
        ;; insert activity marker, i.e., SPC, - or +
        (ediff-insert-session-activity-marker-in-meta-buffer session-info)
        ;; insert session status, i.e., *, H
        (ediff-insert-session-status-in-meta-buffer session-info)
        (insert "  Session " (number->string sessionNum) ":\n")
        (ediff-meta-insert-file-info1 f1)
        (ediff-meta-insert-file-info1 f2)
        (ediff-meta-insert-file-info1 f3)
        (ediff-set-meta-overlay pt (point) session-info sessionNum hidden)))

    ;; this is a setup function for `ediff-directories'; must return
    ;; meta-buffer
    (define (ediff-redraw-directory-group-buffer meta-list)
      ;; extract directories
      (let ((meta-buf (ediff-get-group-buffer meta-list))
            (empty #t)
            (sessionNum 0)
            (regexp #f) (elt #f) (merge-autostore-dir #f)
            (pt #f) (tmp-list #f) (buffer-read-only #f))
        (ediff-with-current-buffer
            meta-buf
          (lambda ()
           (parameterize ((*inhibit-read-only* #t))
            (set! pt (point))
            (erase-buffer)
            ;; delete phony overlays that used to represent sessions
            ;; before the buff was redrawn
            (mapc (lambda (o) (delete-overlay o)) (overlays-in 1 1))

            (set! regexp (ediff-get-group-regexp meta-list))
            (set! merge-autostore-dir
                  (ediff-get-group-merge-autostore-dir meta-list))

            (if (ediff-verbose-help-enabled)
                (begin
                  (insert (format ediff-meta-buffer-verbose-message
                                  (ediff-abbrev-jobname
                                   (ediff-metajob-name))))
                  (cond ((ediff-collect-diffs-metajob)
                         (insert
                          "     P:\tcollect custom diffs of all marked sessions\n"))
                        ((ediff-patch-metajob)
                         (insert
                          "     P:\tshow patch appropriately for the context (session or group)\n")))
                  (insert
                   "     ^:\tshow parent session group\n")
                  (or (ediff-one-filegroup-metajob)
                      (insert
                       "     D:\tshow differences among directories\n"
                       "    ==:\tfor each session, show which files are identical\n"
                       "    =h:\tlike ==, but also marks sessions for hiding\n"
                       "    =m:\tlike ==, but also marks sessions for operation\n\n")))
                (insert (format ediff-meta-buffer-brief-message
                                (ediff-abbrev-jobname
                                 (ediff-metajob-name)))))

            (insert "\n")
            (if (and (string? regexp) (> (string-length regexp) 0))
                (insert
                 (format "*** Filter-through regular expression: %s\n"
                         regexp)))
            (ediff-insert-dirs-in-meta-buffer meta-list)
            (if (and (ediff-autostore-merges) (ediff-merge-metajob)
                     (ediff-nonempty-string-p merge-autostore-dir))
                (insert (format
                         "\nMerge results are automatically stored in:\n\t%s\n"
                         merge-autostore-dir)))
            (insert "\n
        Size   Last modified           Name
    ----------------------------------------------

")

            ;; discard info on directories and regexp
            (set! meta-list (cdr meta-list))
            (set! tmp-list meta-list)
            (while-e (and (pair? tmp-list) empty)
              (if (and (car tmp-list)
                       (not (eqv? (ediff-get-session-status (car tmp-list))
                                  (char->integer #\I))))
                  (set! empty #f))
              (set! tmp-list (cdr tmp-list)))

            (if empty
                (insert
                 "     ******   ******   This session group has no members\n"))

            ;; now organize file names like this:
            ;;     use-mark sizeA dateA  sizeB dateB  filename
            ;; make sure directories are displayed with a trailing slash.
            (while-e (pair? meta-list)
              (set! elt (car meta-list))
              (set! meta-list (cdr meta-list))
              (set! sessionNum (+ 1 sessionNum))
              (unless (eqv? (ediff-get-session-status elt)
                            (char->integer #\I))
                (ediff-insert-session-info-in-meta-buffer elt sessionNum)))
            (set-buffer-modified-p #f)
            (goto-char pt))))
        meta-buf))

    (define (ediff-update-markers-in-dir-meta-buffer meta-list)
      (let ((meta-buf (ediff-get-group-buffer meta-list))
            (session-info #f) (pt #f) (overl #f) (buffer-read-only #f))
        (ediff-with-current-buffer
            meta-buf
          (lambda ()
           (parameterize ((*inhibit-read-only* #t))
            (set! pt (point))
            (goto-char (point-min))
            (ediff-next-meta-item1)
            (while-e (not (bobp))
              (set! session-info
                    (ediff-get-meta-info meta-buf (point) 'no-error))
              (set! overl (ediff-get-meta-overlay-at-pos (point)))
              (if session-info
                  (cond ((eqv? (ediff-get-session-status session-info)
                               (char->integer #\I))
                         ;; Do hiding
                         (if overl (ediff-overlay-put overl 'invisible #t)))
                        ((and (eqv? (ediff-get-session-status session-info)
                                    (char->integer #\H))
                              overl (overlay-get overl 'invisible))
                         ;; Do unhiding
                         (ediff-overlay-put overl 'invisible #f))
                        (else
                         (ediff-replace-session-activity-marker-in-meta-buffer
                          (point)
                          (ediff-get-session-activity-marker session-info))
                         (ediff-replace-session-status-in-meta-buffer
                          (point)
                          (ediff-get-session-status session-info)))))
              (ediff-next-meta-item1)) ; advance to the next item
            (set-buffer-modified-p #f)
            (goto-char pt))))
        meta-buf))

    (define (ediff-update-session-marker-in-dir-meta-buffer session-num)
      (let ((buffer-meta-overlays #f) (session-info #f) (overl #f)
            (buffer-read-only #f))
        ;; Splice overlay lists to get all buffer overlays
        (set! buffer-meta-overlays (overlay-lists))
        (set! buffer-meta-overlays (append (car buffer-meta-overlays)
                                           (cdr buffer-meta-overlays)))
        (set! overl (car
                     (delq #f
                           (mapcar
                            (lambda (o)
                              (if (and
                                   (overlay-get o 'ediff-meta-info)
                                   (eqv? (overlay-get
                                          o 'ediff-meta-session-number)
                                         session-num))
                                  o
                                  #f))
                            buffer-meta-overlays))))
        (or overl
            (error
             "Bug in ediff-update-session-marker-in-dir-meta-buffer: no overlay with given number ~S"
             session-num))
        (set! session-info (overlay-get overl 'ediff-meta-info))
        (goto-char (ediff-overlay-start overl))
        (ediff-replace-session-activity-marker-in-meta-buffer
         (point)
         (ediff-get-session-activity-marker session-info))
        (ediff-replace-session-status-in-meta-buffer
         (point)
         (ediff-get-session-status session-info)))
      (ediff-next-meta-item1))

    ;; Check if this is a problematic session. Return nil if not.
    ;; Otherwise, return symbol representing the problem.
    (define (ediff-problematic-session-p session)
      (let ((f1 (ediff-get-session-objA-name session))
            (f2 (ediff-get-session-objB-name session))
            (f3 (ediff-get-session-objC-name session)))
        (cond ((and (string? f1) (not (file-directory-p f1))
                    (string? f2) (not (file-directory-p f2))
                    ;; either invalid file name or a directory
                    (or (not (string? f3)) (file-directory-p f3))
                    (ediff-ancestor-metajob))
               ;; more may be added later
               'ancestor-is-dir)
              (else #f))))

    (define (ediff-meta-insert-file-info1 fileinfo)
      (let ((fname (car fileinfo))
            (feq (ediff-get-file-eqstatus fileinfo))
            (max-filename-width (if (ediff-meta-truncate-filenames)
                                    (- (window-body-width (selected-window))
                                       41)
                                    500))
            (file-modtime #f) (file-size #f))
        (cond ((not (string? fname)) (set! file-size -2)) ; file doesn't exist
              ((ediff-listable-file fname)
               (if (file-exists-p fname)
                   ;; set real size and modtime
                   (begin
                     (set! file-size (ediff-file-size fname))
                     (set! file-modtime (ediff-file-modtime fname)))
                   (set! file-size -2))) ; file doesn't exist
              (else (set! file-size -1))) ; remote file
        (if (string? fname)
            (insert
             (format
              "%s  %s   %-20s   %s\n"
              (if feq "=" " ")        ; equality indicator
              (format "%10s" (cond ((= file-size -1) "--")
                                   ((< file-size -1) "--")
                                   (else file-size)))
              (cond ((= file-size -1) "*remote file*")
                    ((< file-size -1) "*file doesn't exist*")
                    (else (ediff-format-date (decode-time file-modtime))))

              ;; dir names in meta lists have training slashes, so we
              ;; just abbreviate the file name, if file exists
              (if (and (not (string? fname)) (< file-size -1))
                  "-------"           ; file doesn't exist
                  (string-truncate-left
                   (ediff-abbreviate-file-name fname)
                   max-filename-width)))))))

    (define ediff-months '((1 . "Jan") (2 . "Feb") (3 . "Mar") (4 . "Apr")
                           (5 . "May") (6 . "Jun") (7 . "Jul") (8 . "Aug")
                           (9 . "Sep") (10 . "Oct") (11 . "Nov")
                           (12 . "Dec")))

    ;; returns 2char string
    (define (ediff-fill-leading-zero num)
      (if (< num 10)
          (format "0%d" num)
          (number->string num)))

    ;; TIME is like the output of `decode-time'
    (define (ediff-format-date time)
      (format "%s %2d %4d %s:%s:%s"
              (cdr (assoc (decoded-time-month time) ediff-months))
              (decoded-time-day time)
              (decoded-time-year time)
              (ediff-fill-leading-zero (decoded-time-hour time))
              (ediff-fill-leading-zero (decoded-time-minute time))
              (ediff-fill-leading-zero
               (time-convert (decoded-time-second time) 'integer))))

    ;; Draw the directories
    (define (ediff-insert-dirs-in-meta-buffer meta-list)
      (let* ((dir1 (ediff-abbreviate-file-name
                    (ediff-get-group-objA meta-list)))
             (dir2 (ediff-get-group-objB meta-list))
             (dir2 (if (string? dir2) (ediff-abbreviate-file-name dir2) #f))
             (dir3 (ediff-get-group-objC meta-list))
             (dir3 (if (string? dir3) (ediff-abbreviate-file-name dir3) #f)))
        (insert "*** Directory A: " dir1 "\n")
        (if dir2 (insert "*** Directory B: " dir2 "\n"))
        (if dir3 (insert "*** Directory C: " dir3 "\n"))
        (insert "\n")))

    (define (ediff-draw-dir-diffs diff-list . rest)
      (if (null? diff-list)
          (user-error "Lost difference info on these directories"))
      (let* ((buf-name-arg (and (pair? rest) (car rest)))
             (buf-name
              (or buf-name-arg
                  ((*ediff-unique-buffer-name-function*)
                   "*Ediff File Group Differences" "*")))
             (regexp (ediff-get-group-regexp diff-list))
             (dir1 (ediff-abbreviate-file-name
                    (ediff-get-group-objA diff-list)))
             (dir2 (ediff-abbreviate-file-name
                    (ediff-get-group-objB diff-list)))
             (dir3 (ediff-get-group-objC diff-list))
             (dir3 (if (string? dir3) (ediff-abbreviate-file-name dir3) #f))
             (meta-buf (ediff-get-group-buffer diff-list))
             (underline (make-string 26 #\-))
             (file #f) (membership-code #f) (saved-point #f)
             (buffer-read-only #f))
        ;; skip the directory part
        (set! diff-list (cdr diff-list))
        (set! ediff-dir-diffs-buffer (get-buffer-create buf-name))
        (ediff-with-current-buffer
            (ediff-dir-diffs-buffer)
          (lambda ()
            (set! saved-point (point))
            (use-local-map ediff-dir-diffs-buffer-map)
            (erase-buffer)
            (set!ediff-meta-buffer meta-buf)
            (insert "\t\t*** Directory Differences ***\n")
            (insert "
Useful commands:
  C,mouse-2: over file name -- copy this file to directory that doesn't have it
          q: hide this buffer
      n,SPC: next line
      p,DEL: previous line\n\n")

            (insert (format "\n*** Directory A: %s\n" dir1))
            (if dir2 (insert (format "*** Directory B: %s\n" dir2)))
            (if dir3 (insert (format "*** Directory C: %s\n" dir3)))
            (if (and (string? regexp) (> (string-length regexp) 0))
                (insert
                 (format "*** Filter-through regular expression: %s\n"
                         regexp)))
            (insert "\n")
            (insert (format "\n%-27s%-26s" "Directory A" "Directory B"))
            (if dir3
                (insert (format " %-25s\n" "Directory C"))
                (insert "\n"))
            (insert (format "%s%s" underline underline))
            (if (string? dir3)
                (insert (format "%s\n\n" underline))
                (insert "\n\n"))

            (if (null? diff-list)
                (insert "\n\t***  No differences  ***\n"))

            (while-e (pair? diff-list)
              (set! file (car (car diff-list)))
              (set! membership-code (cdr (car diff-list)))
              (set! diff-list (cdr diff-list))
              (if (= (mod membership-code ediff-membership-code1) 0) ; dir1
                  (let ((beg (point)))
                    (insert (format "%-27s"
                                    (string-truncate-left
                                     (ediff-abbreviate-file-name
                                      (if (file-directory-p
                                           (concat dir1 file))
                                          (file-name-as-directory file)
                                          file))
                                     24)))
                    ;; format of meta info in the dir-diff-buffer:
                    ;;  (filename-tail filename-full otherdir1 otherdir2 otherdir3)
                    (ediff-set-meta-overlay
                     beg (point)
                     (list meta-buf file (concat dir1 file) dir1 dir2 dir3)))
                  (insert (format "%-27s" "---")))
              (if (= (mod membership-code ediff-membership-code2) 0) ; dir2
                  (let ((beg (point)))
                    (insert (format "%-26s"
                                    (string-truncate-left
                                     (ediff-abbreviate-file-name
                                      (if (file-directory-p
                                           (concat dir2 file))
                                          (file-name-as-directory file)
                                          file))
                                     24)))
                    (ediff-set-meta-overlay
                     beg (point)
                     (list meta-buf file (concat dir2 file) dir1 dir2 dir3)))
                  (insert (format "%-26s" "---")))
              (if (string? dir3)
                  (if (= (mod membership-code ediff-membership-code3) 0) ; dir3
                      (let ((beg (point)))
                        (insert (format " %-25s"
                                        (string-truncate-left
                                         (ediff-abbreviate-file-name
                                          (if (file-directory-p
                                               (concat dir3 file))
                                              (file-name-as-directory file)
                                              file))
                                         24)))
                        (ediff-set-meta-overlay
                         beg (point)
                         (list meta-buf file (concat dir3 file)
                               dir1 dir2 dir3)))
                      (insert (format " %-25s" "---"))))
              (insert "\n"))
            (set!buffer-read-only (current-buffer) #t)
            (set-buffer-modified-p #f)
            (goto-char saved-point))))) ; end eval in diff buffer

    (define-command (ediff-bury-dir-diffs-buffer)
      ;; "Bury the directory difference buffer. Display the meta buffer
      ;; instead."
      (interactive '())
      ;; `ediff-meta-buffer' is set in `ediff-draw-dir-diffs' so the
      ;; directory difference buffer remembers the meta buffer
      (let ((buf (ediff-meta-buffer))
            (wind #f))
        (ediff-kill-buffer-carefully (ediff-dir-diffs-buffer))
        (if (set! wind (ediff-get-visible-buffer-window buf))
            (select-window wind)
            (set-window-buffer! (selected-window) buf))))

    ;; executes in dir session group buffer; show buffer differences
    (define-command (ediff-show-dir-diffs)
      ;; "Display differences among the directories involved in session
      ;; group."
      (interactive '())
      (if (ediff-one-filegroup-metajob)
          (user-error "This command is inapplicable in the present context"))
      (or (ediff-buffer-live-p (ediff-dir-diffs-buffer))
          (ediff-draw-dir-diffs (ediff-dir-difference-list)))
      (let ((buf (ediff-dir-diffs-buffer)))
        (other-window 1)
        (set-window-buffer! (selected-window) buf)
        (goto-char (point-min))))

    ;; Format of meta info in dir-diff-buffer:
    ;;               (filename-tail filename-full otherdir1 otherdir2)
    (define-command (ediff-dir-diff-copy-file)
      ;; "Copy file described at point to directories where this file
      ;; is missing."
      (interactive '())
      (let* ((pos (ediff-event-point (*last-command-event*)))
             (info (ediff-get-meta-info (current-buffer) pos 'noerror))
             (meta-buf (car info))
             (file-tail (nth 1 info))
             (file-abs (nth 2 info))
             (otherdir1 (nth 3 info))
             (otherfile1 (if otherdir1 (concat otherdir1 file-tail)))
             (otherdir2 (nth 4 info))
             (otherfile2 (if otherdir2 (concat otherdir2 file-tail)))
             (otherdir3 (nth 5 info))
             (otherfile3 (if otherdir3 (concat otherdir3 file-tail)))
             (meta-list #f) (dir-diff-list #f))
        (if (null? info)
            (error "No file suitable for copying described at this location"))
        (ediff-with-current-buffer
            meta-buf
          (lambda ()
            (set! meta-list (ediff-meta-list))
            (set! dir-diff-list (ediff-dir-difference-list))))

        ;; copy file to directories where it doesn't exist, update
        ;; `ediff-dir-difference-list' and redisplay
        (mapc
         (lambda (otherfile-struct)
           (let ((otherfile (car otherfile-struct))
                 (file-mem-code (cdr otherfile-struct)))
             (if otherfile
                 (or (file-exists-p otherfile)
                     (if (y-or-n-p
                          (format "Copy %s to %s? " file-abs otherfile))
                         (let* ((file-diff-record
                                 (assoc file-tail dir-diff-list))
                                (new-mem-code
                                 (* (cdr file-diff-record) file-mem-code)))
                           (copy-file file-abs otherfile)
                           (set-cdr! file-diff-record new-mem-code)
                           (ediff-draw-dir-diffs dir-diff-list
                                                 (buffer-name))
                           (sit-for 0)
                           ;; if file is in all three dirs or in two
                           ;; dirs and only two dirs are involved,
                           ;; delete this file's record
                           (if (or (= new-mem-code
                                      ediff-product-of-memcodes)
                                   (and (> new-mem-code
                                           ediff-membership-code3)
                                        (%nil? otherfile3)))
                               (delq file-diff-record dir-diff-list))))))))
         ;; 2,3,5 are numbers used to encode membership of a file in
         ;; dir1/2/3. See `ediff-intersect-directories'.
         (list (cons otherfile1 2) (cons otherfile2 3) (cons otherfile3 5)))

        (if (and (file-exists-p otherfile1)
                 (file-exists-p otherfile2)
                 (or (not otherfile3) (file-exists-p otherfile3)))
            ;; update `ediff-meta-list' by direct modification
            (nconc meta-list
                   (list (ediff-make-new-meta-list-element
                          (expand-file-name otherfile1)
                          (expand-file-name otherfile2)
                          (if otherfile3
                              (expand-file-name otherfile3))))))
        (ediff-update-meta-buffer meta-buf 'must-redraw)))

    (define-command (ediff-up-meta-hierarchy)
      ;; "Go to the parent session group buffer."
      (interactive '())
      (if (ediff-buffer-live-p (ediff-parent-meta-buffer))
          (ediff-show-meta-buffer
           (ediff-parent-meta-buffer) (ediff-meta-session-number))
          (user-error "This session group has no parent")))

    ;; argument is ignored
    (define (ediff-redraw-registry-buffer . rest)
      (ediff-with-current-buffer
          ediff-registry-buffer
        (lambda ()
          (let ((pt (point))
                (elt #f) (bufAname #f) (bufBname #f) (bufCname #f)
                (cur-diff #f) (total-diffs #f) (p #f)
                (job-name #f) (meta-list #f) (registry-list #f)
                (buffer-read-only #f))
            ;; Emacs `let'-binds `buffer-read-only'; the tree's is a slot,
            ;; so the reset is `*inhibit-read-only*'.
            (parameterize ((*inhibit-read-only* #t))
            (erase-buffer)
            ;; delete phony overlays that used to represent sessions
            ;; before the buff was redrawn
            (mapc (lambda (o) (delete-overlay o)) (overlays-in 1 1))

            (insert (substitute-command-keys "\
This is a registry of all active Ediff sessions.

Useful commands:
     mouse-2, `v', RET over a session record:  switch to that session
     M over a session record:  display the associated session group
     R in any Ediff session:   display session registry
     n,SPC: next session
     p,DEL: previous session
         E: browse Ediff manual
         q: bury registry


\t\tActive Ediff Sessions:
\t\t----------------------

"))
            ;; purge registry list from dead buffers
            (mapc (lambda (e)
                    (if (not (ediff-buffer-live-p e))
                        (set! ediff-session-registry
                              (delq e ediff-session-registry))))
                  ediff-session-registry)

            (if (null? ediff-session-registry)
                (insert "       ******* No active Ediff sessions *******\n"))

            (set! registry-list ediff-session-registry)
            (while-e (pair? registry-list)
              (set! elt (car registry-list))
              (set! registry-list (cdr registry-list))

              (if (ediff-buffer-live-p elt)
                  (if (ediff-with-current-buffer
                          elt
                        (lambda ()
                          (set! job-name (ediff-metajob-name))
                          (set! meta-list (ediff-meta-list))
                          (and (ediff-metajob-name)
                               (not (eq? (ediff-metajob-name)
                                         'ediff-registry)))))
                      (begin
                        (set! p (point))
                        (insert (format "  *group*\t%s: %s\n"
                                        (buffer-name elt)
                                        (ediff-abbrev-jobname job-name)))
                        (insert (format "\t\t   %s   %s   %s\n"
                                        (ediff-abbreviate-file-name
                                         (ediff-get-group-objA meta-list))
                                        (ediff-abbreviate-file-name
                                         (if (string?
                                              (ediff-get-group-objB meta-list))
                                             (ediff-get-group-objB meta-list)
                                             ""))
                                        (ediff-abbreviate-file-name
                                         (if (string?
                                              (ediff-get-group-objC meta-list))
                                             (ediff-get-group-objC meta-list)
                                             ""))))
                        (ediff-set-meta-overlay p (point) elt))
                      (begin
                        (ediff-with-current-buffer
                            elt
                          (lambda ()
                            (set! bufAname
                                  (if (ediff-buffer-live-p (ediff-buffer-A))
                                      (buffer-name (ediff-buffer-A))
                                      "!!!killed buffer!!!"))
                            (set! bufBname
                                  (if (ediff-buffer-live-p (ediff-buffer-B))
                                      (buffer-name (ediff-buffer-B))
                                      "!!!killed buffer!!!"))
                            (set! bufCname
                                  (cond ((not (ediff-3way-job)) "")
                                        ((ediff-buffer-live-p
                                          (ediff-buffer-C))
                                         (buffer-name (ediff-buffer-C)))
                                        (else "!!!killed buffer!!!")))
                            (set! total-diffs
                                  (format "%-4d"
                                          (ediff-number-of-differences)))
                            (set! cur-diff
                                  (cond ((= (ediff-current-difference) -1)
                                         "   _")
                                        ((= (ediff-current-difference)
                                            (ediff-number-of-differences))
                                         "   $")
                                        (else
                                         (format
                                          "%4d"
                                          (+ 1 (ediff-current-difference))))))
                            (set! job-name (ediff-job-name))))
                        ;; back in the meta buf
                        (set! p (point))
                        (insert cur-diff "/" total-diffs "\t"
                                (buffer-name elt)
                                (format ": %s"
                                        (ediff-abbrev-jobname job-name)))
                        (insert
                         "\n\t\t   " bufAname "   " bufBname "   " bufCname
                         "\n")
                        (ediff-set-meta-overlay p (point) elt))))
              ) ; while
            (set-buffer-modified-p #f)
            (goto-char pt))))))

    ;; Sets overlay around a meta record with `ediff-meta-info' property
    ;; PROP. If optional SESSION-NUMBER, make it a property of the
    ;; overlay, `ediff-meta-session-number'.
    (define (ediff-set-meta-overlay b e prop . rest)
      (let ((session-number (and (pair? rest) (car rest)))
            (hidden (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (overl (make-overlay b e)))
        (ediff-overlay-put overl 'mouse-face 'highlight)
        (ediff-overlay-put overl 'ediff-meta-info prop)
        (ediff-overlay-put overl 'invisible hidden)
        (ediff-overlay-put overl 'follow-link #t)
        (if (number? session-number)
            (ediff-overlay-put overl 'ediff-meta-session-number
                               session-number))))

    (define-command (ediff-mark-for-hiding-at-pos . rest)
      ;; "Mark session for hiding. With prefix arg UNMARK, unmark
      ;; instead."
      (interactive (list (current-prefix-arg)))
      (let* ((unmark (and (pair? rest) (car rest)))
             (pos (ediff-event-point (*last-command-event*)))
             (meta-buf (ediff-event-buffer (*last-command-event*)))
             ;; `ediff-get-meta-info' gives error if meta-buf or pos are
             ;; invalid
             (info (ediff-get-meta-info meta-buf pos))
             (session-number (ediff-get-session-number-at-pos pos)))
        (ediff-mark-session-for-hiding info unmark)
        (ediff-next-meta-item 1)
        (save-excursion
          (ediff-update-meta-buffer meta-buf #f session-number))))

    ;; Return whether session was marked or unmarked.
    (define (ediff-mark-session-for-hiding info unmark)
      (let ((ignore #f))
        (cond ((eq? unmark 'mark) (set! unmark #f))
              ((eqv? (ediff-get-session-status info) (char->integer #\H))
               (set! unmark #t))
              (unmark                    ; says unmark, but the marker is different from H
               (set! ignore #t)))
        (cond (ignore)
              (unmark (ediff-set-session-status info #f))
              (else (ediff-set-session-status info (char->integer #\H)))))
      unmark)

    (define-command (ediff-mark-for-operation-at-pos . rest)
      ;; "Mark session for a group operation. With prefix arg UNMARK,
      ;; unmark instead."
      (interactive (list (current-prefix-arg)))
      (let* ((unmark (and (pair? rest) (car rest)))
             (pos (ediff-event-point (*last-command-event*)))
             (meta-buf (ediff-event-buffer (*last-command-event*)))
             ;; `ediff-get-meta-info' gives error if meta-buf or pos are
             ;; invalid
             (info (ediff-get-meta-info meta-buf pos))
             (session-number (ediff-get-session-number-at-pos pos)))
        (ediff-mark-session-for-operation info unmark)
        (ediff-next-meta-item 1)
        (save-excursion
          (ediff-update-meta-buffer meta-buf #f session-number))))

    ;; returns whether session was unmarked. remember: this is a toggle
    ;; op
    (define (ediff-mark-session-for-operation info unmark)
      (let ((ignore #f))
        (cond ((eq? unmark 'mark) (set! unmark #f))
              ((eqv? (ediff-get-session-status info) (char->integer #\*))
               (set! unmark #t))
              (unmark                    ; says unmark, but the marker is different from *
               (set! ignore #t)))
        (cond (ignore)
              (unmark (ediff-set-session-status info #f))
              (else (ediff-set-session-status info (char->integer #\*)))))
      unmark)

    (define-command (ediff-hide-marked-sessions . rest)
      ;; "Hide marked sessions. With prefix arg UNHIDE, unhide
      ;; instead."
      (interactive (list (current-prefix-arg)))
      (let* ((unhide (and (pair? rest) (car rest)))
             (grp-buf (ediff-get-group-buffer (ediff-meta-list)))
             (meta-list (cdr (ediff-meta-list)))
             (from (if unhide (char->integer #\I) (char->integer #\H)))
             (to (if unhide (char->integer #\H) (char->integer #\I)))
             (numMarked 0)
             (active-sessions-exist #f)
             (session-buf #f) (elt #f))
        (while-e (pair? meta-list)
          (set! elt (car meta-list))
          (set! meta-list (cdr meta-list))
          (set! session-buf (ediff-get-session-buffer elt))

          (if (eqv? (ediff-get-session-status elt) from)
              (begin
                (set! numMarked (+ 1 numMarked))
                (if (and (eqv? to (char->integer #\I))
                         (buffer-live-p session-buf))
                    ;; shouldn't hide active sessions
                    (set! active-sessions-exist #t)
                    (ediff-set-session-status elt to)))))
        (if (> numMarked 0)
            (ediff-update-meta-buffer grp-buf 'must-redraw)
            (begin
              (ding)
              (if unhide
                  (message "Nothing to reveal...")
                  (message "Nothing to hide..."))))
        (if active-sessions-exist
            (message "Note: Ediff didn't hide active sessions!"))))

    ;; Apply OPERATION to marked sessions. Operation expects one
    ;; argument of type meta-list member (not the first one), i.e., a
    ;; regular session description. Returns number of marked sessions on
    ;; which operation was performed.
    (define (ediff-operate-on-marked-sessions operation)
      (let ((grp-buf (ediff-get-group-buffer (ediff-meta-list)))
            (meta-list (cdr (ediff-meta-list)))
            (marksym (char->integer #\*))
            (numMarked 0)
            (sessionNum 0)
            (diff-buffer (ediff-meta-diff-buffer))
            (session-buf #f) (elt #f))
        (while-e (pair? meta-list)
          (set! elt (car meta-list))
          (set! meta-list (cdr meta-list))
          (set! sessionNum (+ 1 sessionNum))
          (cond ((eqv? (ediff-get-session-status elt) marksym)
                 (save-excursion
                   (set! numMarked (+ 1 numMarked))
                   (operation elt sessionNum)))
                ;; The following goes into a session represented by a
                ;; subdirectory and applies operation to marked sessions
                ;; there
                ((and (ediff-meta-session-p elt)
                      (ediff-buffer-live-p
                       (set! session-buf
                             (ediff-get-session-buffer elt))))
                 (set! numMarked
                       (+ numMarked
                          (ediff-with-current-buffer
                              session-buf
                            (lambda ()
                              ;; pass meta-diff along
                              (set!ediff-meta-diff-buffer diff-buffer)
                              ;; collect diffs in child group
                              (ediff-operate-on-marked-sessions
                               operation))))))))
        (ediff-update-meta-buffer grp-buf 'must-redraw) ; just in case
        numMarked))

    (define (ediff-append-custom-diff session sessionNum)
      (or (ediff-collect-diffs-metajob)
          (error "Can't compute multifile patch in this context"))
      (let ((session-buf (ediff-get-session-buffer session))
            (meta-diff-buff (ediff-meta-diff-buffer))
            (metajob (ediff-metajob-name))
            (tmp-buf #f) (custom-diff-buf #f))
        (if (ediff-buffer-live-p session-buf)
            (ediff-with-current-buffer
                session-buf
              (lambda ()
                (if (eq? (ediff-control-buffer) session-buf) ; individual session
                    (begin
                      ((*ediff-compute-custom-diffs-maybe-function*))
                      (set! custom-diff-buf
                            (ediff-custom-diff-buffer)))))))

        (or (ediff-buffer-live-p meta-diff-buff)
            (user-error "Ediff: Something wrong--killed multiple diff's buffer"))

        (cond ((ediff-buffer-live-p custom-diff-buf)
               ;; for live session buffers we do them first because the
               ;; user may have changed them with respect to the
               ;; underlying files
               (with-current-buffer
                   meta-diff-buff
                 (goto-char (point-max))
                 (insert-buffer-substring custom-diff-buf)
                 (insert "\n")))
              ;; if ediff session is not live, run diff directly on the
              ;; files
              ((memq metajob '(ediff-directories
                               ediff-merge-directories
                               ediff-merge-directories-with-ancestor))
               ;; get diffs by calling shell command on
               ;; `ediff-custom-diff-program'
               (with-current-buffer
                   (set! tmp-buf (get-buffer-create (ediff-tmp-buffer)))
                 (erase-buffer)
                 (shell-command
                  (format
                   "%s %s %s %s"
                   (shell-quote-argument (ediff-custom-diff-program))
                   (ediff-custom-diff-options)
                   (shell-quote-argument
                    (ediff-get-session-objA-name session))
                   (shell-quote-argument
                    (ediff-get-session-objB-name session)))
                  #t))
               (with-current-buffer
                   meta-diff-buff
                 (goto-char (point-max))
                 (insert-buffer-substring tmp-buf)
                 (insert "\n")))
              (else
               (ediff-kill-buffer-carefully meta-diff-buff)
               (user-error "Session %d compares versions of file.  Such session must be active to enable multifile patch collection"
                           sessionNum)))))

    (define-command (ediff-collect-custom-diffs)
      ;; "Collect custom diffs of marked sessions in buffer `*Ediff
      ;; Multifile Diffs*'. This operation is defined only for
      ;; `ediff-directories' and `ediff-directory-revisions', since its
      ;; intent is to produce multifile patches. For
      ;; `ediff-directory-revisions', we insist that all marked sessions
      ;; must be active."
      (interactive '())
      (parameterize ((*coding-system-for-read* (ediff-coding-system-for-read)))
        (unless (and (ediff-buffer-live-p (ediff-meta-diff-buffer))
                     ;; We assume `ediff-meta-diff-buffer' doesn't visit
                     ;; any file. But if the user saves the
                     ;; `ediff-meta-diff-buffer' to a file, that
                     ;; assumption isn't right anymore. (Bug#3348) So,
                     ;; if `ediff-meta-diff-buffer' is visiting some
                     ;; file, create a new buffer rather than reusing it.
                     (not (buffer-file-name (ediff-meta-diff-buffer))))
          (set!ediff-meta-diff-buffer
           (get-buffer-create
            ((*ediff-unique-buffer-name-function*)
             "*Ediff Multifile Diffs" "*"))))
        (ediff-with-current-buffer
            (ediff-meta-diff-buffer)
          (lambda ()
            (set!buffer-read-only (current-buffer) #f)
            (erase-buffer)))
        (if (> (ediff-operate-on-marked-sessions ediff-append-custom-diff) 0)
            ;; did something
            (begin
              (display-buffer (ediff-meta-diff-buffer) 'not-this-window)
              (ediff-with-current-buffer
                  (ediff-meta-diff-buffer)
                (lambda ()
                  (set-buffer-modified-p #f)
                  (set!buffer-read-only (current-buffer) #t)))
              ;; diff-mode is not ported: the `(fboundp 'diff-mode)'
              ;; arm has nothing to call
              #f)
            (begin
              (ding)
              (message "No marked sessions found")))))

    (define-command (ediff-meta-show-patch)
      ;; "Show the multi-file patch associated with this group session."
      (interactive '())
      (let* ((pos (ediff-event-point (*last-command-event*)))
             (meta-buf (ediff-event-buffer (*last-command-event*)))
             (info (ediff-get-meta-info meta-buf pos 'noerror))
             (patchbuffer (ediff-meta-patchbufer)))
        (if (ediff-buffer-live-p patchbuffer)
            (ediff-with-current-buffer
                patchbuffer
              (lambda ()
                (save-restriction
                  (if (not info)
                      (widen)
                      (narrow-to-region
                       (ediff-get-session-objB-name info)
                       (ediff-get-session-objC-name info)))
                  (set-buffer (get-buffer-create (ediff-tmp-buffer)))
                  (erase-buffer)
                  (insert-buffer-substring patchbuffer)
                  (goto-char (point-min))
                  (display-buffer (ediff-tmp-buffer) 'not-this-window))))
            (user-error "The patch buffer wasn't found"))))

    ;; `ediff-default-filtering-regexp''s value is a thunk here (the
    ;; header): Emacs's `(eval ediff-default-filtering-regexp t)'.
    (define (%ediff-default-filtering-regexp)
      (let ((v (ediff-default-filtering-regexp)))
        (if (procedure? v) (v) v)))

    ;; Emacs's `read-string' at the two prompts of this file.
    (define (%ediff-read-string prompt initial history default)
      (read-from-minibuffer prompt initial #f history default))

    ;; This function executes in meta buffer. It knows where event
    ;; happened.
    (define-command (ediff-filegroup-action)
      ;; "Execute appropriate action for a selected session."
      (interactive '())
      (let* ((pos (ediff-event-point (*last-command-event*)))
             (meta-buf (ediff-event-buffer (*last-command-event*)))
             ;; `ediff-get-meta-info' gives error if meta-buf or pos are
             ;; invalid
             (info (ediff-get-meta-info meta-buf pos))
             (session-buf (ediff-get-session-buffer info))
             (session-number (ediff-get-session-number-at-pos pos meta-buf))
             (default-regexp (%ediff-default-filtering-regexp))
             (merge-autostore-dir #f) (file1 #f) (file2 #f) (file3 #f)
             (regexp #f) (startup-hooks #f))

        (set! file1 (ediff-get-session-objA-name info))
        (set! file2 (ediff-get-session-objB-name info))
        (set! file3 (ediff-get-session-objC-name info))

        ;; make sure we don't start on hidden sessions
        ;; ?H means marked for hiding. ?I means invalid (hidden).
        (if (memq (ediff-get-session-status info) (list (char->integer #\I)))
            (begin
              (ding)
              (if (y-or-n-p "This session is marked as hidden, unmark? ")
                  (begin
                    (ediff-set-session-status info #f)
                    (ediff-update-meta-buffer meta-buf #f session-number))
                  (user-error "Aborted"))))

        ;; The startup hooks each arm builds are Emacs's backquoted
        ;; lambdas, written as closures: the values the C splices with
        ;; `,` are the ones captured here.
        (define (make-startup-hooks)
          (list
           (lambda ()
             (add-hook *ediff-after-quit-hook-internal*
                       (lambda ()
                         (if (ediff-buffer-live-p meta-buf)
                             (ediff-show-meta-buffer meta-buf session-number)))
                       #f #t)
             (set!ediff-meta-buffer meta-buf)
             (set!ediff-meta-session-number session-number)
             (set!ediff-merge-store-file
              (if (ediff-nonempty-string-p merge-autostore-dir)
                  (concat
                   merge-autostore-dir
                   (ediff-merge-filename-prefix)
                   (file-name-nondirectory file1))
                  #f))
             ;; make `ediff-startup' pass `ediff-control-buffer' back
             ;; to the meta level; see below
             (set-car! info (ediff-control-buffer)))))

        (ediff-with-current-buffer
            meta-buf
          (lambda ()
            (set! merge-autostore-dir
                  (ediff-get-group-merge-autostore-dir (ediff-meta-list)))
            (goto-char pos) ; if the user clicked on session--move point there
            ;; First handle sessions involving directories (which are
            ;; themselves session groups). After that handle individual
            ;; sessions.
            (cond ((ediff-meta-session-p info)
                   ;; do ediff/ediff-merge on subdirectories
                   (if (ediff-buffer-live-p session-buf)
                       (ediff-show-meta-buffer session-buf)
                       (begin
                         (set! regexp
                               (%ediff-read-string
                                (format-prompt
                                 "Filter filenames through regular expression"
                                 default-regexp)
                                #f
                                ediff-filtering-regexp-history
                                (let ((d (%ediff-default-filtering-regexp)))
                                  d)))
                         ((*ediff-directories-internal-function*)
                          file1 file2 file3 regexp
                          (ediff-session-action-function)
                          (ediff-metajob-name)
                          ;; make it update (car info) after startup
                          (let ((meta-buffer-capture meta-buf))
                            (list (lambda ()
                                    ;; child session group should know
                                    ;; its parent
                                    (set!ediff-parent-meta-buffer
                                     meta-buffer-capture)
                                    (set!ediff-meta-session-number
                                     session-number)
                                    ;; and parent will know its child
                                    (set-car! info meta-buffer-capture))))))))

                  ;; Do ediff-revision on a subdirectory
                  ((and (ediff-one-filegroup-metajob)
                        (ediff-revision-metajob)
                        (file-directory-p file1))
                   (if (ediff-buffer-live-p session-buf)
                       (ediff-show-meta-buffer session-buf)
                       (begin
                         (set! regexp
                               (%ediff-read-string
                                "Filter filenames through regular expression: "
                                #f ediff-filtering-regexp-history #f))
                         ((*ediff-directory-revisions-internal-function*)
                          file1 regexp
                          (ediff-session-action-function)
                          (ediff-metajob-name)
                          ;; make it update (car info) after startup
                          (let ((meta-buffer-capture meta-buf))
                            (list (lambda ()
                                    ;; child session group should know
                                    ;; its parent and its number
                                    (set!ediff-parent-meta-buffer
                                     meta-buffer-capture)
                                    (set!ediff-meta-session-number
                                     session-number)
                                    ;; and parent will know its child
                                    (set-car! info meta-buffer-capture))))))))

                  ;; From here on---only individual session handlers

                  ;; handle an individual session with a live control
                  ;; buffer
                  ((ediff-buffer-live-p session-buf)
                   (ediff-with-current-buffer
                       session-buf
                     (lambda ()
                       ((*ediff-recenter-function*) 'no-rehighlight))))

                  ((ediff-problematic-session-p info)
                   (ding)
                   (if (y-or-n-p
                        "This session has no ancestor.  Merge without the ancestor? ")
                       ((*ediff-merge-files-function*)
                        file1 file2
                        ;; provide startup hooks
                        (make-startup-hooks))
                       (user-error "Aborted")))
                  ((ediff-one-filegroup-metajob) ; needs 1 file arg
                   ((ediff-session-action-function)
                    file1
                    ;; provide startup hooks
                    (make-startup-hooks)))
                  ((not (ediff-metajob3)) ; need 2 file args
                   ((ediff-session-action-function)
                    file1 file2
                    ;; provide startup hooks
                    (make-startup-hooks)))
                  ((ediff-metajob3)     ; need 3 file args
                   ((ediff-session-action-function)
                    file1 file2 file3
                    ;; arrange startup hooks
                    (make-startup-hooks))))))))

    (define-command (ediff-registry-action)
      ;; "Switch to a selected session."
      (interactive '())
      (let* ((pos (ediff-event-point (*last-command-event*)))
             (buf (ediff-event-buffer (*last-command-event*)))
             (ctl-buf (ediff-get-meta-info buf pos)))

        (if (ediff-buffer-live-p ctl-buf)
            ;; check if this is `ediff-control-buffer' or
            ;; `ediff-meta-buffer'
            (if (ediff-with-current-buffer
                    ctl-buf
                  (lambda ()
                    (eq? (key-binding "q") ediff-quit-meta-buffer)))
                ;; it's a meta-buffer -- last action should just display
                ;; it
                (ediff-show-meta-buffer ctl-buf #t)
                ;; it's a session buffer -- invoke go back to session
                (ediff-with-current-buffer
                    ctl-buf
                  (lambda ()
                    ((*ediff-recenter-function*) 'no-rehighlight))))
            (begin
              (ding)
              (message "You've selected a stale session --- try again")
              (ediff-update-registry)))
        (ediff-with-current-buffer
            buf
          (lambda () (goto-char pos)))))

    ;; If session number is t, means don't update meta buffer
    (define-command (ediff-show-meta-buffer . rest)
      ;; "Show the session group buffer."
      (interactive '())
      (run-hooks ediff-before-directory-setup-hooks)
      (let ((meta-buf-arg (and (pair? rest) (car rest)))
            (session-number (and (pair? rest) (pair? (cdr rest))
                                 (cadr rest)))
            (wind #f) (frame #f) (silent #f) (meta-buf #f))
        (if meta-buf-arg (set! silent #t))

        (set! meta-buf (or meta-buf-arg (ediff-meta-buffer)))
        (cond ((not (bufferp meta-buf))
               (user-error "This Ediff session is not part of a session group"))
              ((not (ediff-buffer-live-p meta-buf))
               (error
                "Can't find this session's group panel -- session itself is ok")))

        (cond ((number? session-number)
               (ediff-update-meta-buffer meta-buf #f session-number))
              ;; if session-number is t, don't update
              (session-number)
              (else (ediff-cleanup-meta-buffer meta-buf)))

        (ediff-with-current-buffer
            meta-buf
          (lambda ()
            (save-excursion
              ;; Emacs's `setq' answers the value it set; a Scheme `set!'
              ;; answers the unspecified value, so each candidate is
              ;; bound first and the binding tested (the
              ;; `set!`-in-test-position class).
              (let ((vis (ediff-get-visible-buffer-window meta-buf))
                    (win-c (ediff-window-C))  ; in merge--merge buf
                    (win-a (ediff-window-A))
                    (win-b (ediff-window-B))
                    (reg (ediff-get-visible-buffer-window
                          ediff-registry-buffer)))
                (cond (vis
                       (set! wind vis)
                       (or silent
                           (message
                            "Already showing the group panel for this session"))
                       (set-window-buffer! wind meta-buf)
                       (select-window wind))
                      ((window-live-p win-c)
                       (set! wind win-c)
                       (set-window-buffer! win-c meta-buf)
                       (select-window wind))
                      ((window-live-p win-a)
                       (set! wind win-a)
                       (set-window-buffer! win-a meta-buf)
                       (select-window wind))
                      ((window-live-p win-b)
                       (set! wind win-b)
                       (set-window-buffer! win-b meta-buf)
                       (select-window wind))
                      ((and reg (display-graphic-p))
                       (set! wind reg)
                       (select-window wind)
                       (other-window 1)
                       (set-window-buffer! (selected-window) meta-buf))
                      (else (ediff-skip-unsuitable-frames 'ok-unsplittable)
                            (set-window-buffer! (selected-window)
                                                meta-buf)))))))
        (set! wind (ediff-get-visible-buffer-window meta-buf))
        (if (and (display-graphic-p)
                 (window-live-p wind))
            (begin
              (set! frame (window-frame wind))
              (raise-frame frame)
              (ediff-reset-mouse frame)))
        ;; sometimes needed to synch the display and ensure that the
        ;; point ends up after the just completed session
        (sit-for 0)
        (run-hooks ediff-show-session-group-hook)))

    (define-command (ediff-show-current-session-meta-buffer)
      (interactive '())
      (ediff-show-meta-buffer #f (ediff-meta-session-number)))

    (define-command (ediff-show-meta-buff-from-registry)
      ;; "Display the session group buffer for a selected session
      ;; group."
      (interactive '())
      (let* ((pos (ediff-event-point (*last-command-event*)))
             (meta-buf (ediff-event-buffer (*last-command-event*)))
             (info (ediff-get-meta-info meta-buf pos))
             (meta-or-session-buf info))
        (ediff-with-current-buffer
            meta-or-session-buf
          (lambda () (ediff-show-meta-buffer #f #t)))))

    (define-command (ediff-show-registry)
      ;; "Display Ediff's registry."
      (interactive '())
      (ediff-update-registry)
      (if (not (ediff-buffer-live-p ediff-registry-buffer))
          (user-error "No active Ediff sessions or corrupted session registry"))
      (let ((wind #f) (frame #f))
        ;; for some reason, point moves in `ediff-registry-buffer', so
        ;; we preserve it explicitly
        (ediff-with-current-buffer
            ediff-registry-buffer
          (lambda ()
            (save-excursion
              (cond ((set! wind
                           (ediff-get-visible-buffer-window
                            ediff-registry-buffer))
                     (message "Already showing the registry")
                     (set-window-buffer! wind ediff-registry-buffer)
                     (select-window wind))
                    ((window-live-p (ediff-window-C))
                     (set-window-buffer! (ediff-window-C) ediff-registry-buffer)
                     (select-window (ediff-window-C)))
                    ((window-live-p (ediff-window-A))
                     (set-window-buffer! (ediff-window-A) ediff-registry-buffer)
                     (select-window (ediff-window-A)))
                    ((window-live-p (ediff-window-B))
                     (set-window-buffer! (ediff-window-B) ediff-registry-buffer)
                     (select-window (ediff-window-B)))
                    ((and (set! wind
                                (ediff-get-visible-buffer-window
                                 (ediff-meta-buffer)))
                          (display-graphic-p))
                     (select-window wind)
                     (other-window 1)
                     (set-window-buffer! (selected-window)
                                        ediff-registry-buffer))
                    (else (ediff-skip-unsuitable-frames 'ok-unsplittable)
                          (set-window-buffer! (selected-window)
                                             ediff-registry-buffer))))))
        (if (display-graphic-p)
            (begin
              (set! frame
                    (window-frame
                     (ediff-get-visible-buffer-window ediff-registry-buffer)))
              (raise-frame frame)
              (ediff-reset-mouse frame)))
        (run-hooks ediff-show-registry-hook)))

    (define-alias eregistry ediff-show-registry)

    ;; If meta-buf doesn't exist, it is created. In that case, id
    ;; doesn't have a parent meta-buf. Check if META-BUF exists before
    ;; calling this function. Optional MUST-REDRAW, if non-nil, would
    ;; force redrawing of the whole meta buffer. Otherwise, it will just
    ;; go over the buffer and update activity marks and session status.
    ;; SESSION-NUMBER, if specified, says which session caused the
    ;; update.
    (define (ediff-update-meta-buffer meta-buf . rest)
      (let ((must-redraw (and (pair? rest) (car rest)))
            (session-number (and (pair? rest) (pair? (cdr rest))
                                 (cadr rest))))
        (if (ediff-buffer-live-p meta-buf)
            (ediff-with-current-buffer
                meta-buf
              (lambda ()
                (cond (must-redraw ; completely redraw the meta buffer
                       ((ediff-meta-redraw-function) (ediff-meta-list)))
                      ((number? session-number) ; redraw only for the given session
                       (ediff-update-session-marker-in-dir-meta-buffer
                        session-number))
                      (else ; update what changed only, but scan the entire meta buffer
                       (ediff-update-markers-in-dir-meta-buffer
                        (ediff-meta-list))))
                (let ((overl (ediff-get-meta-overlay-at-pos (point))))
                  ;; skip the invisible sessions
                  (while-e (and overl (overlay-get overl 'invisible))
                    (ediff-next-meta-item1)
                    (set! overl
                          (ediff-get-meta-overlay-at-pos (point))))))))))

    (define (ediff-update-registry)
      (if (ediff-buffer-live-p ediff-registry-buffer)
          (ediff-redraw-registry-buffer)
          (ediff-prepare-meta-buffer
           ediff-registry-action
           ediff-session-registry
           "*Ediff Registry"
           ediff-redraw-registry-buffer
           'ediff-registry)))

    ;; If meta-buf exists, it is redrawn along with parent. Otherwise,
    ;; nothing happens.
    (define (ediff-cleanup-meta-buffer meta-buffer)
      (if (ediff-buffer-live-p meta-buffer)
          (ediff-with-current-buffer
              meta-buffer
            (lambda ()
              (ediff-update-meta-buffer meta-buffer)
              (if (ediff-buffer-live-p (ediff-parent-meta-buffer))
                  (ediff-update-meta-buffer
                   (ediff-parent-meta-buffer) #f
                   (ediff-meta-session-number)))))))

    ;; t if no session is in progress
    (define (ediff-safe-to-quit meta-buffer)
      (if (ediff-buffer-live-p meta-buffer)
          (let ((lis (ediff-meta-list))
                (cont #t)
                (buffer-read-only #f))
            (ediff-with-current-buffer
                meta-buffer
              (lambda ()
                (set! lis (cdr lis)) ; discard the description part of meta-list
                (while-e (and cont (pair? lis))
                  (if (ediff-buffer-live-p
                       (ediff-get-group-buffer lis)) ; in progress
                      (set! cont #f))
                  (set! lis (cdr lis)))
                cont)))))

    (define-command (ediff-quit-meta-buffer)
      ;; "If the group has no active session, delete the meta buffer. If
      ;; no session is in progress, ask to confirm before deleting meta
      ;; buffer. Otherwise, bury the meta buffer. If this is a session
      ;; registry buffer then just bury it."
      (interactive '())
      (let* ((buf (current-buffer))
             (dir-diffs-buffer (ediff-dir-diffs-buffer))
             (meta-diff-buffer (ediff-meta-diff-buffer))
             (session-number (ediff-meta-session-number))
             (parent-buf (ediff-parent-meta-buffer))
             (dont-show-registry (eq? buf ediff-registry-buffer)))
        (if dont-show-registry
            (bury-buffer)
            (begin
              (cond ((and (ediff-safe-to-quit buf)
                          (y-or-n-p "Quit this session group? "))
                     (run-hooks ediff-quit-session-group-hook)
                     (message "")
                     (ediff-dispose-of-meta-buffer buf))
                    ((ediff-safe-to-quit buf)
                     (bury-buffer))
                    (else
                     (error
                      "This session group has active sessions---cannot exit")))
              (ediff-update-meta-buffer parent-buf #f session-number)
              (ediff-kill-buffer-carefully dir-diffs-buffer)
              (ediff-kill-buffer-carefully meta-diff-buffer)
              (if (ediff-buffer-live-p parent-buf)
                  (begin
                    (set! dont-show-registry #t)
                    (ediff-show-meta-buffer parent-buf session-number)))))
        (or dont-show-registry
            (ediff-show-registry))))

    (define (ediff-dispose-of-meta-buffer buf)
      (set! ediff-session-registry (delq buf ediff-session-registry))
      (ediff-with-current-buffer
          buf
        (lambda ()
          (if (ediff-buffer-live-p (ediff-dir-diffs-buffer))
              (kill-buffer (ediff-dir-diffs-buffer)))))
      (kill-buffer buf))

    ;; Obtain information on a meta record where the user clicked or
    ;; typed. BUF is the buffer where this happened and POINT is the
    ;; position. If optional NOERROR arg is given, don't report error
    ;; and return nil if no meta info is found on line.
    (define (ediff-get-meta-info buf pt . rest)
      (let ((noerror (and (pair? rest) (car rest)))
            (result #f) (olist #f))
        (if (and pt (ediff-buffer-live-p buf))
            (ediff-with-current-buffer
                buf
              (lambda ()
                (set! olist
                      (mapcar (lambda (elt)
                                (if (overlay-get elt 'invisible)
                                    #f
                                    (overlay-get elt 'ediff-meta-info)))
                              (overlays-at pt)))
                (while-e (and (pair? olist) (null? (car olist)))
                  (set! olist (cdr olist)))
                (set! result (if (pair? olist) (car olist) #f)))))
        (or result
            (if noerror
                #f
                (begin
                  (ediff-update-registry)
                  (user-error "No session info in this line"))))))

    (define (ediff-get-meta-overlay-at-pos pt)
      (let* ((overl-list (overlays-at pt))
             (overl (if (pair? overl-list) (car overl-list) #f)))
        (while-e (and overl (null? (overlay-get overl 'ediff-meta-info)))
          (set! overl-list (cdr overl-list))
          (set! overl (car overl-list)))
        overl))

    (define (ediff-get-session-number-at-pos pt . rest)
      (let ((meta-buffer (and (pair? rest) (car rest))))
        (set! meta-buffer (if (ediff-buffer-live-p meta-buffer)
                              meta-buffer
                              (current-buffer)))
        (ediff-with-current-buffer
            meta-buffer
          (lambda ()
            (overlay-get
             (ediff-get-meta-overlay-at-pos pt)
             'ediff-meta-session-number)))))

    ;; Return location of the next meta overlay after point
    (define (ediff-next-meta-overlay-start pt)
      (if (eobp)
          (goto-char (point-min))
          (let ((overl (ediff-get-meta-overlay-at-pos pt)))
            (if overl
                ;; note: end of current overlay is the beginning of the
                ;; next one
                (ediff-overlay-end overl)
                (next-overlay-change pt)))))

    (define (ediff-previous-meta-overlay-start pt)
      (if (bobp)
          (goto-char (point-max))
          (let ((overl (ediff-get-meta-overlay-at-pos pt)))
            (if overl (set! pt (ediff-overlay-start overl)))
            ;; to get to the beginning of prev overlay
            (if (not (bobp))
                ;; trick to overcome an emacs bug--doesn't always find
                ;; previous overlay change correctly
                (set! pt (- pt 1)))
            (set! pt (previous-overlay-change pt))
            ;; If we are not over an overlay after subtracting 1, it
            ;; means we are in the description area preceding session
            ;; records. In this case, goto the top of the registry
            ;; buffer.
            (or (car (overlays-at pt))
                (set! pt (point-min)))
            pt)))

    ;; this is the action invoked when the user selects a patch from
    ;; the meta buffer.
    (define (ediff-patch-file-form-meta file . rest)
      (let* ((startup-hooks (and (pair? rest) (car rest)))
             (pos (ediff-event-point (*last-command-event*)))
             (meta-buf (ediff-event-buffer (*last-command-event*)))
             ;; `ediff-get-meta-info' gives error if meta-buf or pos are
             ;; invalid
             (info (ediff-get-meta-info meta-buf pos))
             (meta-patchbuf (ediff-meta-patchbufer))
             (session-buf #f) (beg-marker #f) (end-marker #f))

        (if (or (file-directory-p file) (string-match null-device file))
            (user-error "`%s' is not an ordinary file"
                        (file-name-as-directory file)))
        (set! session-buf (ediff-get-session-buffer info))
        (set! beg-marker (ediff-get-session-objB-name info))
        (set! end-marker (ediff-get-session-objC-name info))

        (or (ediff-buffer-live-p session-buf) ; either an active patch session
            (null? session-buf)               ; or it is a virgin session
            (error
             "Patch has already been applied to this file -- can't repeat!"))

        (ediff-with-current-buffer
            meta-patchbuf
          (lambda ()
            (save-restriction
              (widen)
              (narrow-to-region beg-marker end-marker)
              ((*ediff-patch-file-internal-function*)
               meta-patchbuf file startup-hooks))))))

    (define-command (ediff-unmark-all-for-operation)
      ;; "Unmark all sessions marked for operation."
      (interactive '())
      (let ((list (cdr (ediff-meta-list)))
            (elt #f))
        (let ((elt (and (pair? list) (car list))))
          (while-e elt
            (ediff-mark-session-for-operation elt 'unmark)
            (set! list (cdr list))
            (set! elt (and (pair? list) (car list))))))
      (ediff-update-meta-buffer (current-buffer) 'must-redraw))

    (define-command (ediff-unmark-all-for-hiding)
      ;; "Unmark all sessions marked for hiding."
      (interactive '())
      (let ((list (cdr (ediff-meta-list)))
            (elt #f))
        (let ((elt (and (pair? list) (car list))))
          (while-e elt
            (ediff-mark-session-for-hiding elt 'unmark)
            (set! list (cdr list))
            (set! elt (and (pair? list) (car list))))))
      (ediff-update-meta-buffer (current-buffer) 'must-redraw))

    ;; ACTION is ?h, ?m, ?=: to mark for hiding, mark for operation, or
    ;; simply indicate which are equal files
    (define-command (ediff-meta-mark-equal-files . rest)
      ;; "Run through the session list and mark identical files. This is
      ;; used only for sessions that involve 2 or 3 files at the same
      ;; time. ACTION is an optional argument that can be ?h, ?m, ?=, to
      ;; mark for hiding, mark for operation, or simply indicate which
      ;; are equal files. If it is nil, then `last-command-event' is
      ;; used to decide which action to take."
      (interactive '())
      (let ((action (and (pair? rest) (car rest))))
        (if (%nil? action)
            (set! action (*last-command-event*)))
        (let ((list (cdr (ediff-meta-list)))
              (marked1 #f) (marked2 #f) (marked3 #f)
              (fileinfo1 #f) (fileinfo2 #f) (fileinfo3 #f)
              (elt #f))
          (message "Comparing files...")
          (set! elt (and (pair? list) (car list)))
          (while-e elt
            (set! fileinfo1 (ediff-get-session-objA elt))
            (set! fileinfo2 (ediff-get-session-objB elt))
            (set! fileinfo3 (ediff-get-session-objC elt))
            (ediff-set-file-eqstatus fileinfo1 #f)
            (ediff-set-file-eqstatus fileinfo2 #f)
            (ediff-set-file-eqstatus fileinfo3 #f)

            (set! marked1 #t)
            (set! marked2 #t)
            (set! marked3 #t)
            (or (ediff-mark-if-equal fileinfo1 fileinfo2)
                (set! marked1 #f))
            (if (ediff-metajob3)
                (begin
                  (or (ediff-mark-if-equal fileinfo1 fileinfo3)
                      (set! marked2 #f))
                  (or (ediff-mark-if-equal fileinfo2 fileinfo3)
                      (set! marked3 #f))))
            (if (and marked1 marked2 marked3)
                (cond ((eqv? action (char->integer #\h))
                       (ediff-mark-session-for-hiding elt 'mark))
                      ((eqv? action (char->integer #\m))
                       (ediff-mark-session-for-operation elt 'mark))))
            (set! list (cdr list))
            (set! elt (and (pair? list) (car list))))
          (message "Comparing files... Done"))
        (set!ediff-recurse-to-subdirectories #f)
        (ediff-update-meta-buffer (current-buffer) 'must-redraw)))

    ;; mark files 1 and 2 as equal, if they are. returns t, if
    ;; something was marked
    (define (ediff-mark-if-equal fileinfo1 fileinfo2)
      (let ((f1 (car fileinfo1))
            (f2 (car fileinfo2)))
        (if (and (string? f1) (string? f2) (ediff-same-contents f1 f2))
            (begin
              (ediff-set-file-eqstatus fileinfo1 #t)
              (ediff-set-file-eqstatus fileinfo2 #t))
            #f)))

    ;; `ediff-dir-diffs-buffer-map' (`defvar-keymap', `:suppress'): built
    ;; here, after the two commands it binds (a Scheme binding resolves
    ;; when the form runs).
    (define ediff-dir-diffs-buffer-map
      (let ((map (make-sparse-keymap)))
        (suppress-keymap map)
        (define-key map "q" ediff-bury-dir-diffs-buffer)
        (define-key map "SPC" next-line)
        (define-key map "n" next-line)
        (define-key map "\x7f;" previous-line)
        (define-key map "p" previous-line)
        (define-key map "C" ediff-dir-diff-copy-file)
        (define-key map (vector 'mouse-2) ediff-dir-diff-copy-file)
        (define-key map (vector 'delete) previous-line)
        (define-key map (vector 'backspace) previous-line)
        map))))
