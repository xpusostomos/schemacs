(define-library (schemacs vc ediff-init)
  ;; GNU Emacs's `lisp/vc/ediff-init.el' (Emacs 31.1), ported whole.
  ;;
  ;; **What a reader has to know before comparing it to the C.**
  ;;
  ;;   * `ediff-defvar-local' is a macro here too (`define` + a setter),
  ;;     but the macro lives in this library and is repeated in each
  ;;     ediff library that uses it (a library's macro cannot be
  ;;     imported back through the cycle ediff's files form; the magit
  ;;     ports do the same). A variable it defines is read as `(NAME)'
  ;;     and written with `(set!NAME value)', both over the current
  ;;     buffer's slot unless a buffer is passed.
  ;;   * A `defcustom' keeps its bare Emacs name and is a parameter,
  ;;     read by calling it.
  ;;   * Emacs's `defmacro' job predicates exist as *functions* here
  ;;     (`ediff-merge-job' and its neighbours); the buffer-local value
  ;;     `ediff-util' stores beside them is the `-value' accessor pair
  ;;     (`ediff-merge-job-value'), because a Lisp-1 has one binding per
  ;;     name. Every bare read in the C is a call of that accessor.
  ;;   * `ediff-with-current-buffer' is a procedure taking a thunk.
  ;;   * `ediff-defvar-local ediff-highlighting-style`'s default is
  ;;     evaluated at each read (Emacs computes it once at load); the
  ;;     two functions it reads are pure, so the answer is the same.
  ;;   * `ediff-use-toolbar-p''s variable and function collide in a
  ;;     Lisp-1; nothing supports toolbars here, so the function answers
  ;;     #f and there is no variable to set (the C's `boundp' test is
  ;;     the part that lets a user set one, and no toolbar exists).
  ;;   * The two `add-hook' forms at the end of the C file are in
  ;;     `ediff-util' here: C's ediff-init requires ediff-util at its
  ;;     top only so those two functions exist, and Guile libraries
  ;;     cannot be cyclic.
  (import
    (scheme base)
    (only (guile) parameterize syntax unsyntax quasisyntax
          syntax-case datum->syntax syntax->datum)
    (only (schemacs core byte-run)
          make-obsolete make-obsolete-variable define-obsolete-variable-alias
          define-obsolete-function-alias)
    (only (schemacs custom) define-custom)
    (only (schemacs faces) defface display-color-p *window-system*)
    (only (schemacs frame) display-graphic-p frame-live-p frame-visible-p
          frame-parameter frame-char-width frame-char-height
          selected-frame set-mouse-position mouse-pixel-position
          window-live-p window-frame next-window selected-window
          window-buffer display-pixel-width display-pixel-height)
    (only (schemacs buffer) current-buffer *current-buffer*
          buffer-local-value set-buffer-local-value! get-buffer buffer-name
          overlayp overlay-buffer overlay-start overlay-end make-overlay
          move-overlay delete-overlay overlay-get overlay-put
          default-directory)
    (only (schemacs files) kill-buffer abbreviate-file-name
          *directory-abbrev-alist* convert-standard-filename)
    (only (schemacs fileio) expand-file-name file-directory-p
          file-name-directory find-file-name-handler)
    (only (schemacs diredc) file-attributes)
    (only (schemacs mouse) mouse-event-p)
    (only (schemacs subr) event-start posn-point posn-window
          subst-char-in-string user-error)
    (only (schemacs simple) string-empty-p *this-command*)
    (only (schemacs command) *last-command-event*)
    (only (schemacs casefiddle) capitalize)
    (only (schemacs symbol-props) get put)
    (only (schemacs fns) nth)
    (only (schemacs editfns) point message format)
    (only (schemacs core cl-lib) cl-oddp)
    (only (schemacs keyboard) read-key-event)
    (only (schemacs xdisp) mode-line-format set!mode-line-format
          *mode-line-format* file-remote-p)
    (only (schemacs syntax) with-syntax-table))
  (export
   ediff-metajob-name ediff-meta-buffer set!ediff-metajob-name
   set!ediff-meta-buffer ediff-grab-mouse
   ediff-mouse-pixel-position set!ediff-mouse-pixel-position
   ediff-mouse-pixel-threshold
   ediff-multiframe set!ediff-multiframe ediff-force-faces
   ediff-has-face-support-p ediff-has-toolbar-support-p ediff-use-toolbar-p
   ediff-defvar-local
   ediff-buffer-A ediff-buffer-B ediff-buffer-C ediff-ancestor-buffer
   ediff-control-buffer ediff-temp-indirect-buffer
   ediff-buffer-alist
   ediff-buffer-live-p ediff-get-buffer ediff-get-value-according-to-buffer-type
   ediff-char-to-buftype ediff-get-symbol-from-alist
   ediff-difference-vector-A ediff-difference-vector-B ediff-difference-vector-C
   ediff-difference-vector-Ancestor ediff-difference-vector-alist
   ediff-get-difference ediff-no-fine-diffs-p
   ediff-get-diff-overlay-from-diff-record ediff-get-diff-overlay
   ediff-get-fine-diff-vector-from-diff-record ediff-set-fine-diff-vector
   ediff-get-state-of-diff ediff-set-state-of-diff
   ediff-get-state-of-merge ediff-set-state-of-merge ediff-get-state-of-ancestor
   ediff-mark-diff-as-space-only ediff-get-fine-diff-vector
   ediff-with-current-buffer
   ediff-multiframe-setup-p ediff-narrow-control-frame-p
   ediff-3way-comparison-job ediff-merge-job ediff-patch-job
   ediff-merge-with-ancestor-job ediff-3way-job ediff-diff3-job
   ediff-windows-job ediff-word-mode-job ediff-narrow-job
   ediff-3way-comparison-job-value ediff-3way-job-value
   ediff-merge-job-value ediff-merge-with-ancestor-job-value
   ediff-diff3-job-value ediff-windows-job-value ediff-word-mode-job-value
   ediff-narrow-job-value ediff-ancestor-metajob ediff-revision-metajob
   ediff-patch-metajob ediff-one-filegroup-metajob
   ediff-collect-diffs-metajob ediff-merge-metajob ediff-metajob3
   ediff-comparison-metajob3
   ediff-in-control-buffer-p ediff-barf-if-not-control-buffer
   ediff-before-setup-hook ediff-before-setup-windows-hook
   ediff-after-setup-windows-hook ediff-before-setup-control-frame-hook
   ediff-after-setup-control-frame-hook ediff-startup-hook ediff-select-hook
   ediff-unselect-hook ediff-prepare-buffer-hook ediff-load-hook
   ediff-mode-hook ediff-keymap-setup-hook ediff-display-help-hook
   ediff-suspend-hook ediff-quit-hook ediff-cleanup-hook
   ediff-KILLED-VITAL-BUFFER ediff-NO-DIFFERENCES ediff-BAD-DIFF-NUMBER
   ediff-BAD-INFO
   ediff-skip-diff-region-function ediff-hide-regexp-matches-function
   ediff-focus-on-regexp-matches-function
   ediff-regexp-focus-A ediff-regexp-focus-B ediff-regexp-focus-C
   ediff-focus-regexp-connective
   ediff-regexp-hide-A ediff-regexp-hide-B ediff-regexp-hide-C
   ediff-hide-regexp-connective
   ediff-killed-diffs-alist ediff-syntax-table
   *ediff-before-flag-bol* *ediff-after-flag-eol*
   *ediff-before-flag-mol* *ediff-after-flag-mol*
   ediff-use-faces ediff-word-mode ediff-job-name
   ediff-narrow-bounds ediff-wide-bounds ediff-visible-bounds
   ediff-start-narrowed ediff-quit-widened ediff-keep-variants
   ediff-highlight-all-diffs
   ediff-control-buffer-suffix ediff-control-buffer-number
   ediff-buffer-values-orig-A ediff-buffer-values-orig-B
   ediff-buffer-values-orig-C ediff-buffer-values-orig-Ancestor
   ediff-buffer-values-orig-alist ediff-protected-variables ediff-state-of-merge
   ediff-current-difference ediff-number-of-differences ediff-diff-buffer
   ediff-custom-diff-buffer ediff-fine-diff-buffer ediff-tmp-buffer
   ediff-msg-buffer ediff-error-buffer ediff-debug-buffer
   ediff-this-buffer-ediff-sessions ediff-disturbed-overlays
   ediff-version-control-package ediff-coding-system-for-read
   ediff-coding-system-for-write ediff-highlighting-style
   ediff-current-diff-overlay-alist ediff-current-diff-face-alist
   ediff-set-overlay-face ediff-region-help-echo ediff-set-face-pixmap
   ediff-current-diff-A ediff-current-diff-B ediff-current-diff-C
   ediff-current-diff-Ancestor ediff-fine-diff-A ediff-fine-diff-B
   ediff-fine-diff-C ediff-fine-diff-Ancestor ediff-even-diff-A
   ediff-even-diff-B ediff-even-diff-C ediff-even-diff-Ancestor
   ediff-odd-diff-A ediff-odd-diff-B ediff-odd-diff-C
   ediff-odd-diff-Ancestor
   ediff-current-diff-face-A ediff-current-diff-face-B
   ediff-current-diff-face-C ediff-current-diff-face-Ancestor
   ediff-fine-diff-face-A ediff-fine-diff-face-B ediff-fine-diff-face-C
   ediff-fine-diff-face-Ancestor ediff-even-diff-face-A
   ediff-even-diff-face-B ediff-even-diff-face-C
   ediff-even-diff-face-Ancestor ediff-odd-diff-face-A
   ediff-odd-diff-face-B ediff-odd-diff-face-C ediff-odd-diff-face-Ancestor
   ediff-even-diff-face-alist ediff-odd-diff-face-alist
   ediff-fine-diff-face-alist stipple-pixmap
   ediff-current-diff-overlay-A ediff-current-diff-overlay-B
   ediff-current-diff-overlay-C ediff-current-diff-overlay-Ancestor
   ediff-toggle-read-only-function ediff-make-buffers-readonly-at-startup
   *ediff-verbose-p* ediff-show-ancestor ediff--show-ancestor-orig
   ediff-autostore-merges ediff-merge-store-file ediff-merge-filename-prefix
   ediff-no-emacs-help-in-control-buffer ediff-temp-file-mode ediff-metachars
   ediff-temp-file-A ediff-temp-file-B ediff-temp-file-C
   ediff-listable-file ediff-get-next-window ediff-kill-buffer-carefully
   ediff-background-face ediff-paint-background-regions-in-one-buffer
   ediff-paint-background-regions ediff-clear-fine-diff-vector
   ediff-clear-fine-differences-in-one-buffer ediff-clear-fine-differences
   ediff-key-press-event-p ediff-event-point ediff-event-buffer
   ediff-last-command-char ediff-frame-iconified-p ediff-window-visible-p
   ediff-reset-mouse ediff-spy-after-mouse ediff-user-grabbed-mouse
   ediff-overlay-start ediff-overlay-end ediff-empty-overlay-p
   ediff-move-overlay ediff-overlay-put ediff-abbreviate-file-name
   ediff-strip-last-dir ediff-nonempty-string-p ediff-abbrev-jobname
   ediff-strip-mode-line-format ediff-valid-difference-p ediff-show-all-diffs
   ediff-message-if-verbose ediff-file-attributes ediff-file-size
   ediff-file-modtime ediff-device-type
   set!ediff-buffer-A set!ediff-buffer-B set!ediff-buffer-C set!ediff-ancestor-buffer set!ediff-control-buffer set!ediff-temp-indirect-buffer set!ediff-difference-vector-A set!ediff-difference-vector-B set!ediff-difference-vector-C set!ediff-difference-vector-Ancestor set!ediff-3way-comparison-job-value set!ediff-merge-job-value set!ediff-merge-with-ancestor-job-value set!ediff-3way-job-value set!ediff-diff3-job-value set!ediff-windows-job-value set!ediff-word-mode-job-value set!ediff-narrow-job-value set!ediff-skip-diff-region-function set!ediff-hide-regexp-matches-function set!ediff-focus-on-regexp-matches-function set!ediff-regexp-focus-A set!ediff-regexp-focus-B set!ediff-regexp-focus-C set!ediff-focus-regexp-connective set!ediff-regexp-hide-A set!ediff-regexp-hide-B set!ediff-regexp-hide-C set!ediff-hide-regexp-connective set!ediff-killed-diffs-alist set!ediff-syntax-table set!ediff-word-mode set!ediff-job-name set!ediff-narrow-bounds set!ediff-wide-bounds set!ediff-visible-bounds set!ediff-start-narrowed set!ediff-quit-widened set!ediff-control-buffer-suffix set!ediff-control-buffer-number set!ediff-buffer-values-orig-A set!ediff-buffer-values-orig-B set!ediff-buffer-values-orig-C set!ediff-buffer-values-orig-Ancestor set!ediff-state-of-merge set!ediff-current-difference set!ediff-number-of-differences set!ediff-diff-buffer set!ediff-custom-diff-buffer set!ediff-fine-diff-buffer set!ediff-error-buffer set!ediff-debug-buffer set!ediff-this-buffer-ediff-sessions set!ediff-highlighting-style set!ediff-current-diff-overlay-A set!ediff-current-diff-overlay-B set!ediff-current-diff-overlay-C set!ediff-current-diff-overlay-Ancestor set!ediff--show-ancestor-orig set!ediff-merge-store-file set!ediff-temp-file-A set!ediff-temp-file-B set!ediff-temp-file-C)
  (begin

    ;;----------------------------------------------------------------
    ;; Forward declarations - the C's `defvars' at `:33-43'
    ;;----------------------------------------------------------------

    ;; ediff-wind.el's defcustom, defined here so its one binding can be
    ;; exported from both libraries (ediff-init's own helpers read it).
    (define-custom ediff-grab-mouse #t
      "If t, Ediff will automatically move the mouse pointer to a suitable window."
      :type 'boolean :group 'ediff-window)
    (define (ediff-mouse-pixel-position . %buffer-arg)
      (buffer-local-value
       (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
       'ediff-mouse-pixel-position #f))
    (define (set!ediff-mouse-pixel-position value . %buffer-arg)
      (set-buffer-local-value!
       (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
       'ediff-mouse-pixel-position value))
    (define ediff-mouse-pixel-threshold 30)
    ;; `ediff-multiframe' is a `defvar' in this file and a
    ;; `defvar-local' in ediff-wind (a Lisp-2 name); a Lisp-1 must pick
    ;; the storage - the buffer slot - and both files use this pair.
    (define (ediff-multiframe . %buffer-arg)
      (buffer-local-value
       (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
       'ediff-multiframe #f))
    (define (set!ediff-multiframe value . %buffer-arg)
      (set-buffer-local-value!
       (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
       'ediff-multiframe value))
    (define ediff-force-faces #f)

    (define (ediff-device-type)
      ;; Obsolete in the C since 27.1.
      (*window-system*))

    (define (ediff-has-face-support-p)
      ;; "Test if supports faces."
      (cond ((display-graphic-p) #t)
            (ediff-force-faces #t)
            ((display-color-p) #t)
            (else (memq (*window-system*) '(pc)))))

    (define (ediff-has-toolbar-support-p)
      ;; "toolbar support for Emacs hasn't been implemented in ediff"
      #f)

    (define (ediff-use-toolbar-p)
      ;; The C's variable of this name is a Lisp-2 partner; no toolbar
      ;; support exists, so the answer is #f whatever a user sets.
      (and (ediff-has-toolbar-support-p) #f))

    ;;----------------------------------------------------------------
    ;; `ediff-defvar-local' - the tree's `defvar-local'
    ;;----------------------------------------------------------------

    (define-syntax ediff-defvar-local
      ;; "(symbol value &optional doc)", Emacs's macro at `:64'. Each
      ;; library that uses it repeats it (a library's macro cannot be
      ;; reached back through ediff's require cycle). The pattern
      ;; variables are NAME/VAL/DOC; the formal called VALUE in the
      ;; expansion is introduced by the template (quoting a pattern
      ;; variable into a formal list would splice its datum there).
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

    ;; The C declares these two with a bare `(defvar ...)' here and
    ;; ediff-mult gives them their buffer-local values; one binding is
    ;; all a Lisp-1 can have, so the buffer-local lives here and
    ;; ediff-mult imports it.
    (ediff-defvar-local ediff-metajob-name #f)
    (ediff-defvar-local ediff-meta-buffer #f)
    ;; Variables that control each Ediff session - local to the control
    ;; buffer.
    (ediff-defvar-local ediff-buffer-A #f)
    (ediff-defvar-local ediff-buffer-B #f)
    (ediff-defvar-local ediff-buffer-C #f)
    (ediff-defvar-local ediff-ancestor-buffer #f)
    (ediff-defvar-local ediff-control-buffer #f)
    (ediff-defvar-local ediff-temp-indirect-buffer #f)

    (define ediff-buffer-alist
      '((?A . ediff-buffer-A)
        (?B . ediff-buffer-B)
        (?C . ediff-buffer-C)))

    ;;----------------------------------------------------------------
    ;; Macros - procedures here
    ;;----------------------------------------------------------------

    (define (ediff-buffer-live-p buf)
      (and buf (get-buffer buf) (buffer-name (get-buffer buf))))

    (define (ediff-get-buffer arg)
      (cond ((eq? arg 'A) (ediff-buffer-A))
            ((eq? arg 'B) (ediff-buffer-B))
            ((eq? arg 'C) (ediff-buffer-C))
            ((eq? arg 'Ancestor) (ediff-ancestor-buffer))))

    (define (ediff-get-value-according-to-buffer-type buf-type list)
      (cond ((eq? buf-type 'A) (nth 0 list))
            ((eq? buf-type 'B) (nth 1 list))
            ((eq? buf-type 'C) (nth 2 list))))

    (define (ediff-char-to-buftype arg)
      ;; The C compares `last-command-event' (an integer) with `?a'
      ;; literals; a key event is an integer here too, so both forms
      ;; are accepted.
      (let ((arg (if (integer? arg) (integer->char arg) arg)))
        (cond ((memv arg '(#\a #\A)) 'A)
              ((memv arg '(#\b #\B)) 'B)
              ((memv arg '(#\c #\C)) 'C))))

    (define (ediff-get-symbol-from-alist buf-type alist)
      (let ((cell (assq buf-type alist)))
        (and cell (cdr cell))))

    (ediff-defvar-local ediff-difference-vector-A #f)
    (ediff-defvar-local ediff-difference-vector-B #f)
    (ediff-defvar-local ediff-difference-vector-C #f)
    (ediff-defvar-local ediff-difference-vector-Ancestor #f)

    (define ediff-difference-vector-alist
      '((A . ediff-difference-vector-A)
        (B . ediff-difference-vector-B)
        (C . ediff-difference-vector-C)
        (Ancestor . ediff-difference-vector-Ancestor)))

    (define (%get-buffer-local-value symbol)
      ;; `(symbol-value SYMBOL)' in the C: the current buffer's slot.
      (buffer-local-value (current-buffer) symbol #f))

    (define (ediff-get-difference n buf-type)
      (vector-ref
       (%get-buffer-local-value
        (ediff-get-symbol-from-alist buf-type ediff-difference-vector-alist))
       n))

    (define (ediff-no-fine-diffs-p n)
      (vector-ref (ediff-get-difference n 'A) 2))

    (define (ediff-get-diff-overlay-from-diff-record diff-rec)
      (vector-ref diff-rec 0))

    (define (ediff-get-diff-overlay n buf-type)
      (ediff-get-diff-overlay-from-diff-record
       (ediff-get-difference n buf-type)))

    (define (ediff-get-fine-diff-vector-from-diff-record diff-rec)
      (vector-ref diff-rec 1))

    (define (ediff-set-fine-diff-vector n buf-type fine-vec)
      (vector-set! (ediff-get-difference n buf-type) 1 fine-vec))

    (define (ediff-get-state-of-diff n buf-type)
      ;; The C's macro answers nil for a dead buffer C; a Scheme `if'
      ;; with no alternative answers the *unspecified* value, which is
      ;; true - caught by `ediff-merge-changed-from-default-p', whose
      ;; `(or ... "")' then handed it to `string-match'.
      (if (ediff-buffer-live-p (ediff-buffer-C))
          (vector-ref (ediff-get-difference n buf-type) 3)
          #f))

    (define (ediff-set-state-of-diff n buf-type val)
      (vector-set! (ediff-get-difference n buf-type) 3 val))

    (define (ediff-get-state-of-merge n)
      (if (ediff-state-of-merge)
          (vector-ref (vector-ref (ediff-state-of-merge) n) 0)
          #f))

    (define (ediff-set-state-of-merge n val)
      (if (ediff-state-of-merge)
          (vector-set! (vector-ref (ediff-state-of-merge) n) 0 val)))

    (define (ediff-get-state-of-ancestor n)
      (if (ediff-state-of-merge)
          (vector-ref (vector-ref (ediff-state-of-merge) n) 1)
          #f))

    (define (ediff-mark-diff-as-space-only n flag)
      (vector-set! (ediff-get-difference n 'A) 2 flag))

    (define (ediff-get-fine-diff-vector n buf-type)
      (ediff-get-fine-diff-vector-from-diff-record
       (ediff-get-difference n buf-type)))

    (define (ediff-with-current-buffer buffer thunk)
      ;; "Evaluate THUNK in BUFFER." - the C's macro over body forms.
      (if (ediff-buffer-live-p buffer)
          (parameterize ((*current-buffer* buffer))
            (thunk))
          (or (eq? (*this-command*) 'ediff-quit)
              (error ediff-KILLED-VITAL-BUFFER))))

    (define (ediff-multiframe-setup-p)
      (and (display-graphic-p) (ediff-multiframe)))

    (define (ediff-narrow-control-frame-p)
      ;; Both variables are `ediff-defvar-local`s of libraries above this
      ;; one (ediff-help's and ediff-util's); their buffer slots are read
      ;; directly, which is what the accessor pairs do.
      (and (ediff-multiframe-setup-p)
           (equal? (buffer-local-value (current-buffer)
                                       'ediff-help-message #f)
                   (buffer-local-value (current-buffer)
                                       'ediff-brief-message-string #f))))

    ;; The job predicates: the C's macros, as functions. Their stored
    ;; values (where the C keeps one) are the `-value' pairs below.
    (define (ediff-3way-comparison-job)
      (memq (ediff-job-name) '(ediff-files3 ediff-buffers3)))
    (ediff-defvar-local ediff-3way-comparison-job-value #f)

    (define (ediff-merge-job)
      (memq (ediff-job-name)
            '(ediff-merge-files ediff-merge-buffers
              ediff-merge-files-with-ancestor
              ediff-merge-buffers-with-ancestor
              ediff-merge-revisions
              ediff-merge-revisions-with-ancestor)))
    (ediff-defvar-local ediff-merge-job-value #f)

    (define (ediff-patch-job)
      (eq? (ediff-job-name) 'epatch))

    (define (ediff-merge-with-ancestor-job)
      (memq (ediff-job-name)
            '(ediff-merge-files-with-ancestor
              ediff-merge-buffers-with-ancestor
              ediff-merge-revisions-with-ancestor)))
    (ediff-defvar-local ediff-merge-with-ancestor-job-value #f)

    (define (ediff-3way-job)
      (or (ediff-3way-comparison-job) (ediff-merge-job)))
    (ediff-defvar-local ediff-3way-job-value #f)

    (define (ediff-diff3-job)
      (or (ediff-3way-comparison-job) (ediff-merge-with-ancestor-job)))
    (ediff-defvar-local ediff-diff3-job-value #f)

    (define (ediff-windows-job)
      (memq (ediff-job-name) '(ediff-windows-wordwise ediff-windows-linewise)))
    (ediff-defvar-local ediff-windows-job-value #f)

    (define (ediff-word-mode-job)
      (memq (ediff-job-name) '(ediff-windows-wordwise ediff-regions-wordwise)))
    (ediff-defvar-local ediff-word-mode-job-value #f)

    (define (ediff-narrow-job)
      (memq (ediff-job-name)
            '(ediff-windows-wordwise ediff-regions-wordwise
              ediff-windows-linewise ediff-regions-linewise)))
    (ediff-defvar-local ediff-narrow-job-value #f)

    (define (ediff-ancestor-metajob . rest)
      (memq (or (and (pair? rest) (car rest)) (ediff-metajob-name))
            '(ediff-merge-directories-with-ancestor
              ediff-merge-filegroups-with-ancestor)))
    (define (ediff-revision-metajob . rest)
      (memq (or (and (pair? rest) (car rest)) (ediff-metajob-name))
            '(ediff-directory-revisions
              ediff-merge-directory-revisions
              ediff-merge-directory-revisions-with-ancestor)))
    (define (ediff-patch-metajob . rest)
      (memq (or (and (pair? rest) (car rest)) (ediff-metajob-name))
            '(ediff-multifile-patch)))
    (define (ediff-one-filegroup-metajob . rest)
      (let ((arg (and (pair? rest) (car rest))))
        (or (ediff-revision-metajob arg)
            (ediff-patch-metajob arg))))
    (define (ediff-collect-diffs-metajob . rest)
      (memq (or (and (pair? rest) (car rest)) (ediff-metajob-name))
            '(ediff-directories
              ediff-merge-directories
              ediff-merge-directories-with-ancestor
              ediff-directory-revisions
              ediff-merge-directory-revisions
              ediff-merge-directory-revisions-with-ancestor)))
    (define (ediff-merge-metajob . rest)
      (memq (or (and (pair? rest) (car rest)) (ediff-metajob-name))
            '(ediff-merge-directories
              ediff-merge-directories-with-ancestor
              ediff-merge-directory-revisions
              ediff-merge-directory-revisions-with-ancestor
              ediff-merge-filegroups-with-ancestor)))
    (define (ediff-metajob3 . rest)
      (memq (or (and (pair? rest) (car rest)) (ediff-metajob-name))
            '(ediff-merge-directories-with-ancestor
              ediff-merge-filegroups-with-ancestor
              ediff-directories3 ediff-filegroups3)))
    (define (ediff-comparison-metajob3 . rest)
      (memq (or (and (pair? rest) (car rest)) (ediff-metajob-name))
            '(ediff-directories3 ediff-filegroups3)))

    (define (ediff-in-control-buffer-p . rest)
      (let ((meta-buf-p (and (pair? rest) (car rest))))
        (and (ediff-control-buffer)
             (eq? (if meta-buf-p (ediff-meta-buffer) (ediff-control-buffer))
                  (current-buffer)))))

    (define (ediff-barf-if-not-control-buffer . rest)
      (let ((meta-buf-p (and (pair? rest) (car rest))))
        (or (ediff-in-control-buffer-p meta-buf-p)
            (user-error "%S: This command runs in Ediff Control Buffer only!"
                        (*this-command*)))))

    (define-custom ediff-before-setup-hook '()
      "Hooks to run before Ediff begins to set up windows and buffers."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-before-setup-windows-hook '()
      "Hooks to run before Ediff sets its window configuration."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-after-setup-windows-hook '()
      "Hooks to run after Ediff sets its window configuration."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-before-setup-control-frame-hook '()
      "Hooks run before setting up the frame to display Ediff Control Panel."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-after-setup-control-frame-hook '()
      "Hooks run after setting up the frame to display Ediff Control Panel."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-startup-hook '()
      "Hooks to run in the control buffer after Ediff has been set up."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-select-hook '()
      "Hooks to run after a difference has been selected."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-unselect-hook '()
      "Hooks to run after a difference has been unselected."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-prepare-buffer-hook '()
      "Hooks run after buffers A, B, and C are set up."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-load-hook '()
      "Hook run after Ediff is loaded."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-mode-hook '()
      "Hook run just after `ediff-mode' is set up in the control buffer."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-keymap-setup-hook '()
      "Hook run just after the default bindings in Ediff keymap are set up."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-display-help-hook '()
      "Hooks run after preparing the help message."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-suspend-hook '()
      "Hooks to run in the Ediff control buffer when Ediff is suspended."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-quit-hook '()
      "Hooks to run in the Ediff control buffer after finishing Ediff."
      :type 'hook :group 'ediff-hook)
    (define-custom ediff-cleanup-hook '()
      "Hooks to run on exiting Ediff, before killing the control and variant buffers."
      :type 'hook :group 'ediff-hook)

    ;; Error messages
    (define ediff-KILLED-VITAL-BUFFER
      "You have killed a vital Ediff buffer---you must leave Ediff now!")
    (define ediff-NO-DIFFERENCES
      "Sorry, comparison of identical variants is not what I am made for...")
    (define ediff-BAD-DIFF-NUMBER
      "%S: Bad diff region number, %d.  Valid numbers are 1 to %d")
    (define ediff-BAD-INFO "\
*** The Info file for Ediff, a part of the standard distribution
*** of Emacs, does not seem to be properly installed.
***
*** Please contact your system administrator. ")

    ;; Selective browsing
    (ediff-defvar-local ediff-skip-diff-region-function ediff-show-all-diffs)
    (ediff-defvar-local ediff-hide-regexp-matches-function
      'ediff-hide-regexp-matches)
    (ediff-defvar-local ediff-focus-on-regexp-matches-function
      'ediff-focus-on-regexp-matches)
    (ediff-defvar-local ediff-regexp-focus-A "")
    (ediff-defvar-local ediff-regexp-focus-B "")
    (ediff-defvar-local ediff-regexp-focus-C "")
    (ediff-defvar-local ediff-focus-regexp-connective 'and)
    (ediff-defvar-local ediff-regexp-hide-A "")
    (ediff-defvar-local ediff-regexp-hide-B "")
    (ediff-defvar-local ediff-regexp-hide-C "")
    (ediff-defvar-local ediff-hide-regexp-connective 'and)

    ;; Copying difference regions between buffers.
    (ediff-defvar-local ediff-killed-diffs-alist #f)
    (ediff-defvar-local ediff-syntax-table #f)

    ;; Highlighting
    (define-custom *ediff-before-flag-bol* "->>"
      "Flag placed before highlighted block of differences at beginning of a line."
      :type 'string :group 'ediff)
    (define-custom *ediff-after-flag-eol* "<<-"
      "Flag placed after highlighted block of differences that ends at end of line."
      :type 'string :group 'ediff)
    (define-custom *ediff-before-flag-mol* "->>"
      "Flag placed before highlighted block of differences that starts mid-line."
      :type 'string :group 'ediff)
    (define-custom *ediff-after-flag-mol* "<<-"
      "Flag placed after a highlighted block of differences, if block ends in mid-line."
      :type 'string :group 'ediff)

    (define-custom ediff-use-faces #t
      "If t, differences are highlighted using faces, if device supports faces."
      :type 'boolean :group 'ediff-highlighting)

    (ediff-defvar-local ediff-word-mode #f)
    (ediff-defvar-local ediff-job-name #f)

    (ediff-defvar-local ediff-narrow-bounds #f)
    (ediff-defvar-local ediff-wide-bounds #f)
    (ediff-defvar-local ediff-visible-bounds #f)
    (ediff-defvar-local ediff-start-narrowed #t)
    (ediff-defvar-local ediff-quit-widened #t)

    (define-custom ediff-keep-variants #t
      "Nil means prompt to remove unmodified buffers A/B/C at session end."
      :type 'boolean :group 'ediff)
    (define-custom ediff-highlight-all-diffs #t
      "If nil, only the selected differences are highlighted."
      :type 'boolean :group 'ediff-highlighting)

    (ediff-defvar-local ediff-control-buffer-suffix #f)
    (ediff-defvar-local ediff-control-buffer-number #f)

    (ediff-defvar-local ediff-buffer-values-orig-A #f)
    (ediff-defvar-local ediff-buffer-values-orig-B #f)
    (ediff-defvar-local ediff-buffer-values-orig-C #f)
    (ediff-defvar-local ediff-buffer-values-orig-Ancestor #f)

    (define ediff-buffer-values-orig-alist
      '((A . ediff-buffer-values-orig-A)
        (B . ediff-buffer-values-orig-B)
        (C . ediff-buffer-values-orig-C)
        (Ancestor . ediff-buffer-values-orig-Ancestor)))

    (define ediff-protected-variables '(mode-line-format))

    (ediff-defvar-local ediff-state-of-merge #f)
    (ediff-defvar-local ediff-current-difference -1)
    (ediff-defvar-local ediff-number-of-differences #f)
    (ediff-defvar-local ediff-diff-buffer #f)
    (ediff-defvar-local ediff-custom-diff-buffer #f)
    (ediff-defvar-local ediff-fine-diff-buffer #f)
    (define ediff-tmp-buffer " *ediff-tmp*")
    (define ediff-msg-buffer " *ediff-message*")
    (ediff-defvar-local ediff-error-buffer #f)
    (ediff-defvar-local ediff-debug-buffer "*ediff-debug*")
    (ediff-defvar-local ediff-this-buffer-ediff-sessions #f)

    (define ediff-disturbed-overlays '())

    (define-custom ediff-version-control-package 'vc
      "Version control package used."
      :type 'symbol :group 'ediff)
    (define-custom ediff-coding-system-for-read 'raw-text
      "Coding system for read to use when running the diff program as a subprocess."
      :type 'symbol :group 'ediff)
    (define-custom ediff-coding-system-for-write 'emacs-internal
      "Coding system for write to use when writing out difference regions."
      :type 'symbol :group 'ediff)

    (ediff-defvar-local ediff-highlighting-style
      (if (and (ediff-has-face-support-p) (ediff-use-faces)) 'face 'ascii))

    (define-obsolete-function-alias ediff-display-pixel-width
      display-pixel-width "27.1")
    (define-obsolete-function-alias ediff-display-pixel-height
      display-pixel-height "27.1")

    (define ediff-current-diff-overlay-alist
      '((A . ediff-current-diff-overlay-A)
        (B . ediff-current-diff-overlay-B)
        (C . ediff-current-diff-overlay-C)
        (Ancestor . ediff-current-diff-overlay-Ancestor)))

    (define ediff-current-diff-face-alist
      '((A . ediff-current-diff-A)
        (B . ediff-current-diff-B)
        (C . ediff-current-diff-C)
        (Ancestor . ediff-current-diff-Ancestor)))

    (define (ediff-set-overlay-face extent face)
      (overlay-put extent 'face face)
      (overlay-put extent 'help-echo (if face 'ediff-region-help-echo)))

    (define (ediff-region-help-echo extent-or-window . rest)
      (let ((overlay (or (and (pair? rest) (car rest)) extent-or-window)))
        (let ((is-current (overlay-get overlay 'ediff))
              (face (overlay-get overlay 'face))
              (diff-num (overlay-get overlay 'ediff-diff-num)))
          (let ((face-help (and face (get face 'ediff-help-echo))))
            (cond ((and is-current diff-num)
                   (format "Difference region %S -- current" (+ 1 diff-num)))
                  (face-help face-help)
                  (diff-num
                   (format "Difference region %S -- non-current" (+ 1 diff-num)))
                  (else ""))))))

    (define (ediff-set-face-pixmap face pixmap)
      "Set stipple pixmap of FACE to PIXMAP on a monochrome display."
      ;; This tree's faces carry no stipple (see `stipple-pixmap'), so
      ;; the C's `set-face-stipple' has nothing to set. Named
      ;; departure, and the reason the call is not here.
      (if (and (display-graphic-p) (not (display-color-p)))
          (message "Pixmap not found for %S: %s" face pixmap)))

    ;;----------------------------------------------------------------
    ;; Faces
    ;;----------------------------------------------------------------

    (defface 'ediff-current-diff-A
      '((((class color) (min-colors 88) (background light))
         :background "#ffdddd" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :background "#553333" :extend #t)
        (((class color) (min-colors 16))
         :foreground "firebrick" :background "pale green" :extend #t)
        (((class color))
         :foreground "blue3" :background "yellow3" :extend #t)
        (t :inverse-video #t :extend #t))
      "Face for highlighting the selected difference in buffer A."
      ':group 'ediff-highlighting)
    (define ediff-current-diff-face-A 'ediff-current-diff-A)

    (defface 'ediff-current-diff-B
      '((((class color) (min-colors 88) (background light))
         :background "#ddffdd" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :background "#335533" :extend #t)
        (((class color) (min-colors 16))
         :foreground "DarkOrchid" :background "Yellow" :extend #t)
        (((class color))
         :foreground "magenta3" :background "yellow3"
         :weight bold :extend #t)
        (t :inverse-video #t :extend #t))
      "Face for highlighting the selected difference in buffer B."
      ':group 'ediff-highlighting)
    (define ediff-current-diff-face-B 'ediff-current-diff-B)

    (defface 'ediff-current-diff-C
      '((((class color) (min-colors 88) (background light))
         :background "#ffffaa" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :background "#888833" :extend #t)
        (((class color) (min-colors 16))
         :foreground "Navy" :background "Pink" :extend #t)
        (((class color))
         :foreground "cyan3" :background "yellow3" :weight bold :extend #t)
        (t :inverse-video #t :extend #t))
      "Face for highlighting the selected difference in buffer C."
      ':group 'ediff-highlighting)
    (define ediff-current-diff-face-C 'ediff-current-diff-C)

    (defface 'ediff-current-diff-Ancestor
      '((((class color) (min-colors 88) (background light))
         :background "#cfdeee" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :background "#004151" :extend #t)
        (((class color) (min-colors 16) (background light))
         :background "#cfdeee" :extend #t)
        (((class color) (min-colors 16) (background dark))
         :background "#004151" :extend #t)
        (((class color))
         :foreground "black" :background "magenta3" :extend #t)
        (t :inverse-video #t :extend #t))
      "Face for highlighting the selected difference in buffer Ancestor."
      ':group 'ediff-highlighting)
    (define ediff-current-diff-face-Ancestor 'ediff-current-diff-Ancestor)

    (defface 'ediff-fine-diff-A
      '((((class color) (min-colors 88) (background light))
         :background "#ffbbbb")
        (((class color) (min-colors 88) (background dark))
         :background "#882222")
        (((class color) (min-colors 16))
         :foreground "Navy" :background "sky blue")
        (((class color))
         :foreground "white" :background "sky blue" :weight bold)
        (t :underline #t :stipple "gray3"))
      "Face for highlighting the refinement of the selected diff in buffer A."
      ':group 'ediff-highlighting)
    (define ediff-fine-diff-face-A 'ediff-fine-diff-A)

    (defface 'ediff-fine-diff-B
      '((((class color) (min-colors 88) (background light))
         :background "#aaffaa")
        (((class color) (min-colors 88) (background dark))
         :background "#228822")
        (((class color) (min-colors 16))
         :foreground "Black" :background "cyan")
        (((class color))
         :foreground "magenta3" :background "cyan3")
        (t :underline #t :stipple "gray3"))
      "Face for highlighting the refinement of the selected diff in buffer B."
      ':group 'ediff-highlighting)
    (define ediff-fine-diff-face-B 'ediff-fine-diff-B)

    (defface 'ediff-fine-diff-C
      '((((class color) (min-colors 88) (background light))
         :background "#ffff55")
        (((class color) (min-colors 88) (background dark))
         :background "#aaaa22")
        (((type pc))
         :foreground "white" :background "Turquoise")
        (((class color) (min-colors 16))
         :foreground "Black" :background "Turquoise")
        (((class color))
         :foreground "yellow3" :background "Turquoise" :weight bold)
        (t :underline #t :stipple "gray3"))
      "Face for highlighting the refinement of the selected diff in buffer C."
      ':group 'ediff-highlighting)
    (define ediff-fine-diff-face-C 'ediff-fine-diff-C)

    (defface 'ediff-fine-diff-Ancestor
      '((((class color) (min-colors 88) (background light))
         :background "#00c5c0")
        (((class color) (min-colors 88) (background dark))
         :background "#009591")
        (((class color) (min-colors 16) (background light))
         :background "#00c5c0")
        (((class color) (min-colors 16) (background dark))
         :background "#009591")
        (((class color))
         :foreground "red3" :background "green")
        (t :underline #t :stipple "gray3"))
      "Face for highlighting refinement of the selected diff in the ancestor buffer."
      ':group 'ediff-highlighting)
    (define ediff-fine-diff-face-Ancestor 'ediff-fine-diff-Ancestor)

    (define stipple-pixmap
      ;; The C probes `x-bitmap-file-path' and `locate-library'; neither
      ;; exists here (no bitmap directory, no library search), and the
      ;; renderer draws no stipple, so the value is the C's `t' arm.
      ;; A named departure: faces carrying `:stipple' are realized
      ;; without it.
      (if (ediff-has-face-support-p) "Stipple" #f))

    (defface 'ediff-even-diff-A
      `((((type pc)) :foreground "green3" :background "light grey" :extend #t)
        (((class color) (min-colors 88) (background light))
         :distant-foreground "Black" :background "light grey" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :distant-foreground "White" :background "dark grey" :extend #t)
        (((class color) (min-colors 16))
         :foreground "Black" :background "light grey" :extend #t)
        (((class color))
         :foreground "red3" :background "light grey" :weight bold :extend #t)
        (t :slant italic :stipple ,stipple-pixmap :extend #t))
      "Face for highlighting even-numbered non-current differences in buffer A."
      ':group 'ediff-highlighting)
    (define ediff-even-diff-face-A 'ediff-even-diff-A)

    (defface 'ediff-even-diff-B
      `((((class color) (min-colors 88) (background light))
         :distant-foreground "Black" :background "Grey" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :distant-foreground "White" :background "dim grey" :extend #t)
        (((class color) (min-colors 16))
         :foreground "White" :background "Grey" :extend #t)
        (((class color))
         :foreground "blue3" :background "Grey" :weight bold :extend #t)
        (t :slant italic :stipple ,stipple-pixmap :extend #t))
      "Face for highlighting even-numbered non-current differences in buffer B."
      ':group 'ediff-highlighting)
    (define ediff-even-diff-face-B 'ediff-even-diff-B)

    (defface 'ediff-even-diff-C
      `((((type pc)) :foreground "yellow3" :background "light grey" :extend #t)
        (((class color) (min-colors 88) (background light))
         :distant-foreground "Black" :background "light grey" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :distant-foreground "White" :background "dark grey" :extend #t)
        (((class color) (min-colors 16))
         :foreground "Black" :background "light grey" :extend #t)
        (((class color))
         :foreground "yellow3" :background "light grey" :weight bold :extend #t)
        (t :slant italic :stipple ,stipple-pixmap :extend #t))
      "Face for highlighting even-numbered non-current differences in buffer C."
      ':group 'ediff-highlighting)
    (define ediff-even-diff-face-C 'ediff-even-diff-C)

    (defface 'ediff-even-diff-Ancestor
      `((((type pc)) :foreground "cyan3" :background "light grey" :extend #t)
        (((class color) (min-colors 88) (background light))
         :distant-foreground "Black" :background "Grey" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :distant-foreground "White" :background "dim grey" :extend #t)
        (((class color) (min-colors 16))
         :foreground "White" :background "Grey" :extend #t)
        (((class color))
         :foreground "cyan3" :background "light grey" :weight bold :extend #t)
        (t :slant italic :stipple ,stipple-pixmap :extend #t))
      "Face for highlighting even-numbered non-current differences in ancestor buffer."
      ':group 'ediff-highlighting)
    (define ediff-even-diff-face-Ancestor 'ediff-even-diff-Ancestor)

    (define ediff-even-diff-face-alist
      '((A . ediff-even-diff-A)
        (B . ediff-even-diff-B)
        (C . ediff-even-diff-C)
        (Ancestor . ediff-even-diff-Ancestor)))

    (defface 'ediff-odd-diff-A
      '((((type pc)) :foreground "green3" :background "gray40" :extend #t)
        (((class color) (min-colors 88) (background light))
         :distant-foreground "Black" :background "Grey" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :distant-foreground "White" :background "dim grey" :extend #t)
        (((class color) (min-colors 16))
         :foreground "White" :background "Grey" :extend #t)
        (((class color))
         :foreground "red3" :background "black" :weight bold :extend #t)
        (t :slant italic :stipple "gray1" :extend #t))
      "Face for highlighting odd-numbered non-current differences in buffer A."
      ':group 'ediff-highlighting)
    (define ediff-odd-diff-face-A 'ediff-odd-diff-A)

    (defface 'ediff-odd-diff-B
      '((((type pc)) :foreground "White" :background "gray40" :extend #t)
        (((class color) (min-colors 88) (background light))
         :distant-foreground "Black" :background "light grey" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :distant-foreground "White" :background "dark grey" :extend #t)
        (((class color) (min-colors 16))
         :foreground "Black" :background "light grey" :extend #t)
        (((class color))
         :foreground "cyan3" :background "black" :weight bold :extend #t)
        (t :slant italic :stipple "gray1" :extend #t))
      "Face for highlighting odd-numbered non-current differences in buffer B."
      ':group 'ediff-highlighting)
    (define ediff-odd-diff-face-B 'ediff-odd-diff-B)

    (defface 'ediff-odd-diff-C
      '((((type pc)) :foreground "yellow3" :background "gray40" :extend #t)
        (((class color) (min-colors 88) (background light))
         :distant-foreground "Black" :background "Grey" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :distant-foreground "White" :background "dim grey" :extend #t)
        (((class color) (min-colors 16))
         :foreground "White" :background "Grey" :extend #t)
        (((class color))
         :foreground "yellow3" :background "black" :weight bold :extend #t)
        (t :slant italic :stipple "gray1" :extend #t))
      "Face for highlighting odd-numbered non-current differences in buffer C."
      ':group 'ediff-highlighting)
    (define ediff-odd-diff-face-C 'ediff-odd-diff-C)

    (defface 'ediff-odd-diff-Ancestor
      '((((class color) (min-colors 88))
         :background "gray40" :extend #t)
        (((class color) (min-colors 16))
         :foreground "cyan3" :background "gray40" :extend #t)
        (((class color))
         :foreground "green3" :background "black" :weight bold :extend #t)
        (t :slant italic :stipple "gray1" :extend #t))
      "Face for highlighting odd-numbered non-current differences in ancestor buffer."
      ':group 'ediff-highlighting)
    (define ediff-odd-diff-face-Ancestor 'ediff-odd-diff-Ancestor)

    (define ediff-odd-diff-face-alist
      '((A . ediff-odd-diff-A)
        (B . ediff-odd-diff-B)
        (C . ediff-odd-diff-C)
        (Ancestor . ediff-odd-diff-Ancestor)))

    (define ediff-fine-diff-face-alist
      '((A . ediff-fine-diff-A)
        (B . ediff-fine-diff-B)
        (C . ediff-fine-diff-C)
        (Ancestor . ediff-fine-diff-Ancestor)))

    (put ediff-fine-diff-face-A 'ediff-help-echo
         "A `refinement' of the current difference region")
    (put ediff-fine-diff-face-B 'ediff-help-echo
         "A `refinement' of the current difference region")
    (put ediff-fine-diff-face-C 'ediff-help-echo
         "A `refinement' of the current difference region")
    (put ediff-fine-diff-face-Ancestor 'ediff-help-echo
         "A `refinement' of the current difference region")

    ;; The C's two `add-hook' forms are in `ediff-util' here (see the
    ;; library header).

    ;;----------------------------------------------------------------
    ;; Overlays
    ;;----------------------------------------------------------------

    (ediff-defvar-local ediff-current-diff-overlay-A #f)
    (ediff-defvar-local ediff-current-diff-overlay-B #f)
    (ediff-defvar-local ediff-current-diff-overlay-C #f)
    (ediff-defvar-local ediff-current-diff-overlay-Ancestor #f)

    (define ediff-toggle-read-only-function 'read-only-mode)

    (define-custom ediff-make-buffers-readonly-at-startup #f
      "Make all variant buffers read-only when Ediff starts up."
      :type 'boolean :group 'ediff)

    ;;----------------------------------------------------------------
    ;; Misc
    ;;----------------------------------------------------------------

    (define *ediff-verbose-p* (make-parameter #t))

    (define-custom ediff-show-ancestor #t
      "If non-nil, show ancestor buffer in 3way merges and refine it."
      :type 'boolean :group 'ediff-merge)

    (ediff-defvar-local ediff--show-ancestor-orig #f)

    (define-custom ediff-autostore-merges 'group-jobs-only
      "Save the results of merge jobs automatically."
      :type '(choice (const nil) (const t) (const group-jobs-only))
      :group 'ediff-merge)

    (ediff-defvar-local ediff-merge-store-file #f)

    (define-custom ediff-merge-filename-prefix "merge_"
      "Prefix to be attached to saved merge buffers."
      :type 'string :group 'ediff-merge)

    (define-custom ediff-no-emacs-help-in-control-buffer #f
      "Non-nil means C-h should not invoke Emacs help in control buffer."
      :type 'boolean :group 'ediff)

    ;; `ediff-temp-file-prefix' aliased the *variable*
    ;; `temporary-file-directory'; this tree has the function of that
    ;; name only (files.scm), so the obsolete alias is not carried.
    ;; Named departure.

    (define-custom ediff-temp-file-mode #o0600
      "Mode for Ediff temporary files."
      :type 'integer :group 'ediff)

    (define-custom ediff-metachars "[ \t\n!\"#$&'()*;<=>?[\\^`{|~]"
      "Regexp matching characters that must be quoted with `\\' in shell command line."
      :type 'regexp :group 'ediff)

    (define ediff-H-glyph #f)
    (make-obsolete-variable 'ediff-H-glyph #f "28.1")

    (ediff-defvar-local ediff-temp-file-A #f)
    (ediff-defvar-local ediff-temp-file-B #f)
    (ediff-defvar-local ediff-temp-file-C #f)

    (define (ediff-listable-file file-name)
      "File for which we can get attributes, such as size or date."
      (let ((handler (find-file-name-handler file-name 'file-local-copy)))
        (or (not handler) (eq? handler 'dired-handler-fn))))

    (define (ediff-frame-unsplittable-p frame)
      (frame-parameter frame 'unsplittable))

    (define (ediff-get-next-window wind prev-wind)
      (cond ((window-live-p wind) wind)
            (prev-wind (next-window wind))
            (else (selected-window))))

    (define (ediff-kill-buffer-carefully buf)
      "Kill buffer BUF if it exists."
      (if (ediff-buffer-live-p buf)
          (kill-buffer (get-buffer buf))))

    (define (ediff-background-face buf-type dif-num)
      ;; `cl-oddp': the C's `(cl-oddp dif-num)'.
      (ediff-get-symbol-from-alist
       buf-type (if (cl-oddp dif-num)
                    ediff-even-diff-face-alist
                    ediff-odd-diff-face-alist)))

    (define (ediff-paint-background-regions-in-one-buffer buf-type unhighlight)
      (let* ((diff-vector
              (%get-buffer-local-value
               (ediff-get-symbol-from-alist
                buf-type ediff-difference-vector-alist))))
        (map (lambda (rec)
               (let* ((overl (ediff-get-diff-overlay-from-diff-record rec))
                      (diff-num (overlay-get overl 'ediff-diff-num)))
                 (if (overlay-buffer overl)
                     (ediff-set-overlay-face
                      overl
                      (if (not unhighlight)
                          (ediff-background-face buf-type diff-num))))))
             ;; `map` over Emacs nil does nothing; a two-way job has
             ;; no C/Ancestor vector.
             (if (vector? diff-vector) (vector->list diff-vector) '()))))

    (define (ediff-paint-background-regions . rest)
      (let ((unhighlight (and (pair? rest) (car rest))))
        (ediff-paint-background-regions-in-one-buffer 'A unhighlight)
        (ediff-paint-background-regions-in-one-buffer 'B unhighlight)
        (ediff-paint-background-regions-in-one-buffer 'C unhighlight)
        (ediff-paint-background-regions-in-one-buffer 'Ancestor unhighlight)))

    (define (ediff-clear-fine-diff-vector diff-record)
      (if diff-record
          (let ((v (ediff-get-fine-diff-vector-from-diff-record diff-record)))
            (if (vector? v)
                (for-each delete-overlay (vector->list v))))))

    (define (ediff-clear-fine-differences-in-one-buffer n buf-type)
      (ediff-clear-fine-diff-vector (ediff-get-difference n buf-type))
      (ediff-set-fine-diff-vector n buf-type #f))

    (define (ediff-clear-fine-differences n)
      (ediff-clear-fine-differences-in-one-buffer n 'A)
      (ediff-clear-fine-differences-in-one-buffer n 'B)
      (if (ediff-3way-job-value)
          (ediff-clear-fine-differences-in-one-buffer n 'C)))

    (define (ediff-key-press-event-p event)
      (or (char? event) (string? event) (symbol? event)))

    (define (ediff-event-point event)
      (cond ((mouse-event-p event)
             (posn-point (event-start event)))
            ((ediff-key-press-event-p event)
             (point))
            (else (error "Error"))))

    (define (ediff-event-buffer event)
      (cond ((mouse-event-p event)
             (window-buffer (posn-window (event-start event))))
            ((ediff-key-press-event-p event)
             (current-buffer))
            (else (error "Error"))))

    (define (ediff-last-command-char)
      (*last-command-event*))

    (define (ediff-frame-iconified-p frame)
      (and (display-graphic-p)
           (frame-live-p frame)
           (eq? (frame-visible-p frame) 'icon)))

    (define (ediff-window-visible-p wind)
      (and (window-live-p wind)
           (frame-visible-p (window-frame wind))))

    (define (ediff-reset-mouse . rest)
      (let ((frame (or (and (pair? rest) (car rest)) (selected-frame)))
            (do-not-grab-mouse (and (pair? rest) (pair? (cdr rest))
                                    (cadr rest))))
        (if (display-graphic-p)
            (or do-not-grab-mouse
                (not (ediff-grab-mouse))
                (and (eq? (ediff-grab-mouse) 'maybe)
                     (memq (*this-command*) '(ediff-quit ediff-update-diffs)))
                (set-mouse-position frame 1 0)))))

    (define (ediff-spy-after-mouse)
      (set!ediff-mouse-pixel-position (mouse-pixel-position)))

    (define (ediff-user-grabbed-mouse)
      (if (ediff-mouse-pixel-position)
          (cond ((not (eq? (car (ediff-mouse-pixel-position))
                           (car (mouse-pixel-position)))))
                ((and (car (cdr (ediff-mouse-pixel-position)))
                      (car (cdr (mouse-pixel-position)))
                      (cdr (cdr (ediff-mouse-pixel-position)))
                      (cdr (cdr (mouse-pixel-position))))
                 (not (and (< (abs (- (car (cdr (ediff-mouse-pixel-position)))
                                      (car (cdr (mouse-pixel-position)))))
                              ediff-mouse-pixel-threshold)
                           (< (abs (- (cdr (cdr (ediff-mouse-pixel-position)))
                                      (cdr (cdr (mouse-pixel-position)))))
                              ediff-mouse-pixel-threshold))))
                (else #f))))

    ;; Some overlay functions
    (define (ediff-overlay-start overl)
      (if (overlayp overl)
          (overlay-start overl)))

    (define (ediff-overlay-end overl)
      (if (overlayp overl)
          (overlay-end overl)))

    (define (ediff-empty-overlay-p overl)
      (= (ediff-overlay-start overl) (ediff-overlay-end overl)))

    (define (ediff-move-overlay overlay beg end . rest)
      "If OVERLAY's buffer exists, call `move-overlay'."
      (let ((buffer (and (pair? rest) (car rest)))
            (buf (and overlay (overlay-buffer overlay))))
        (if (ediff-buffer-live-p buf)
            (move-overlay overlay beg end buffer)
            (if overlay
                (delete-overlay overlay)))))

    (define (ediff-overlay-put overlay prop value)
      "Call `overlay-put', but check if OVERLAY's buffer exists."
      (if (ediff-buffer-live-p (overlay-buffer overlay))
          (overlay-put overlay prop value)
          (delete-overlay overlay)))

    (define (ediff-abbreviate-file-name file . rest)
      (cond ((and (pair? rest) (string? (car rest)))
             (parameterize ((*directory-abbrev-alist*
                             (list (cons (car rest) ""))))
               (abbreviate-file-name file)))
            (else (abbreviate-file-name file))))

    (define (ediff-strip-last-dir dir)
      (let ((dir (if (string? dir) dir (default-directory))))
        (set! dir (expand-file-name dir))
        (or (file-directory-p dir) (set! dir (file-name-directory dir)))
        (let* ((pos (- (string-length dir) 1))
               (last-char (string-ref dir pos)))
          (if (and (> pos 0) (char=? last-char #\/))
              (set! dir (substring dir 0 pos)))
          (ediff-abbreviate-file-name (file-name-directory dir)))))

    (define (ediff-nonempty-string-p string)
      (and (string? string) (not (string-empty-p string))))

    (define (ediff-abbrev-jobname jobname)
      (cond ((eq? jobname 'ediff-directories) "Compare two directories")
            ((eq? jobname 'ediff-files) "Compare two files")
            ((eq? jobname 'ediff-buffers) "Compare two buffers")
            ((eq? jobname 'ediff-directories3) "Compare three directories")
            ((eq? jobname 'ediff-files3) "Compare three files")
            ((eq? jobname 'ediff-buffers3) "Compare three buffers")
            ((eq? jobname 'ediff-revision) "Compare file with a version")
            ((eq? jobname 'ediff-directory-revisions)
             "Compare dir files with versions")
            ((eq? jobname 'ediff-merge-directory-revisions)
             "Merge dir files with versions")
            ((eq? jobname 'ediff-merge-directory-revisions-with-ancestor)
             "Merge dir versions via ancestors")
            (else
             (capitalize
              (subst-char-in-string #\- #\space
                                    (substring (symbol->string jobname) 6))))))

    (define (ediff-strip-mode-line-format)
      (and (pair? (mode-line-format))
           (member (car (mode-line-format))
                   '(" A: " " B: " " C: " " Ancestor: "))
           (set!mode-line-format (nth 2 (mode-line-format)))))

    (define (ediff-valid-difference-p . rest)
      (let ((n (or (and (pair? rest) (car rest))
                   (ediff-current-difference))))
        (and (>= n 0) (< n (ediff-number-of-differences)))))

    (define (ediff-show-all-diffs _n)
      "Don't skip difference regions."
      #f)

    (define (ediff-message-if-verbose string . args)
      (if (*ediff-verbose-p*)
          (apply message string args)))

    (define (ediff-file-attributes filename attr-number)
      (if (ediff-listable-file filename)
          (nth attr-number (file-attributes filename))
          -1))

    (define (ediff-file-size filename)
      (ediff-file-attributes filename 7))

    (define (ediff-file-modtime filename)
      (ediff-file-attributes filename 5))

    (define-obsolete-function-alias ediff-has-gutter-support-p
      (lambda args #f) "27.1")
    (define-obsolete-function-alias ediff-event-key
      (lambda (x) x) "27.1")
    (define-obsolete-function-alias ediff-frame-char-width
      frame-char-width "27.1")
    (define-obsolete-function-alias ediff-frame-char-height
      frame-char-height "27.1")
    (define-obsolete-function-alias ediff-overlay-buffer
      overlay-buffer "27.1")
    (define-obsolete-function-alias ediff-overlay-get overlay-get "27.1")
    (define-obsolete-function-alias ediff-read-event read-key-event "27.1")
    (define-obsolete-function-alias ediff-overlayp overlayp "27.1")
    (define-obsolete-function-alias ediff-make-overlay make-overlay "27.1")
    (define-obsolete-function-alias ediff-delete-overlay delete-overlay "27.1")
    (define-obsolete-function-alias ediff-color-display-p
      display-color-p "27.1")
    (define-obsolete-function-alias ediff-with-syntax-table
      with-syntax-table "27.1")
    (define-obsolete-function-alias ediff-convert-standard-filename
      convert-standard-filename "28.1")
    (define-obsolete-function-alias ediff-hide-face (lambda args #f) "28.1")
    (define-obsolete-function-alias ediff-file-remote-p file-remote-p "29.1")
    (define-obsolete-function-alias ediff-window-display-p
      display-graphic-p "29.1")
    (define-obsolete-function-alias ediff-mouse-event-p
      mouse-event-p "29.1")

  ))
