(define-library (schemacs vc ediff-util)
  ;; GNU Emacs's `lisp/vc/ediff-util.el' (Emacs 31.1) - **the first
  ;; tranche**: the functions the libraries below this one call through
  ;; seam parameters, plus the ones they stand on
  ;; (`ediff-util.el:3039'-`:3132' `ediff-make-temp-file',
  ;; `:3554'-`:3614' the diff-region readers, `:3652'-`:3668'
  ;; `ediff-make-bullet-proof-overlay', `:3804' the buffer-name
  ;; generator).
  ;;
  ;; **What installing these does.** ediff-diff, ediff-merg and
  ;; ediff-mult declare their calls into ediff-util as `*ediff-...-
  ;; function*' seam parameters whose defaults signal. This library
  ;; installs the six that this tranche provides as it loads, so the
  ;; machinery those libraries built can now run end to end without a
  ;; stub.
  ;;
  ;; **What is left of the file**, in Emacs's order, with what each
  ;; waits on - this is the resume list:
  ;;
  ;;   * `ediff-mode' (`:51') and the keymap cluster (`:102'-`:225'):
  ;;     `ediff-setup-keymap' binds `ctl-x-5-map' and the menu; the
  ;;     tree has `define-key' and the menu machinery.
  ;;   * `ediff-setup' (`:244') - the job starter: it builds the
  ;;     control buffer, calls ediff-wind's window setup and
  ;;     ediff-diff's `ediff-setup-diff-regions-function'.
  ;;   * `ediff-setup-control-buffer' (`:519') - installs this
  ;;     library's seams into the control buffer and runs
  ;;     `ediff-save-variables' (the `defsubst' at `:3933').
  ;;   * `ediff-arrange-autosave-in-merge-jobs' (`:571'),
  ;;     `ediff-update-diffs' (`:594'), `ediff-revert-buffers-then-
  ;;     recompute-diffs' (`:687').
  ;;   * `ediff-recenter' (`:721') and its two helpers (`:817',
  ;;     `:841') - the caller ediff-merg's seam waits on.
  ;;   * the toggles (`:861'-`:1414'), the scrolling (`:1452'-
  ;;     `:1567'), `ediff-position-region' and the region-size
  ;;     arithmetic (`:1568'-`:1670'), navigation (`:1671'-`:1790'),
  ;;     `ediff-diff-at-point' (`:1840'), `ediff-copy-diff' (`:1954',
  ;;     ediff-merg's seam) and the save/pop restore family
  ;;     (`:2032'-`:2146').
  ;;   * the regexp toggles and matchers (`:2147'-`:2341'), quit
  ;;     (`:2342'-`:2600'), `ediff-maybe-save-and-delete-merge'
  ;;     (`:2627' - the standard `ediff-quit-merge-hook' waits on),
  ;;     suspend (`:2699'-`:2747'), `ediff-status-info' (`:2748'),
  ;;     select/unselect and highlighting (`:2862'-`:3037').
  ;;   * `ediff-read-file-name' (`:3039'), the file-verify pair
  ;;     (`:3132'-`:3190'), `ediff-save-buffer' (`:3191'), the region
  ;;     and window comparison cluster (`:3222'-`:3502'), the diff
  ;;     flagging and `ediff-compute-custom-diffs-maybe' (`:3307',
  ;;     ediff-mult's seam), `ediff-show-diff-output' (`:3339').
  ;;   * `ediff-restore-highlighting' (`:3616'), the diff-vector
  ;;     clearer (`:3629'), `ediff-make-current-diff-overlay'
  ;;     (`:3669' - needs the buffer-local overlay alist read without
  ;;     `symbol-value': see ediff-init's header), `ediff-other-buffer'
  ;;     (`:3688'), `ediff-submit-report' (`:3814'), the rest.
  ;;
  ;; **Departures in this tranche.**
  ;;
  ;;   * `ediff-make-temp-file' binds `coding-system-for-write' to
  ;;     `ediff-coding-system-for-write', whose Emacs default is
  ;;     `emacs-internal' - a coding system iconv has no counterpart
  ;;     for. `no-conversion' (the bytes exactly as they are) is the
  ;;     stand-in, named here; any other value of the option is used as
  ;;     it stands.
  ;;   * The C's `find-file-name-handler' and `msdos-long-file-names'
  ;;     arms of `ediff-make-temp-file' have no counterpart (no
  ;;     file-name handlers, no MS-DOS) and are named at the code.
  ;;   * `ediff-make-bullet-proof-overlay' `eval's BEG and END when
  ;;     they are not numbers; a Scheme library has no `eval' for
  ;;     Elisp forms, so numbers and markers are taken as they stand
  ;;     and anything else signals - `ediff-diff' passes positions.
  ;;   * `(error ediff-BAD-DIFF-NUMBER THIS-COMMAND ...)' formats with
  ;;     Emacs's `format' here (the tree's `error' takes Guile's `~a'),
  ;;     and `this-command', a procedure, is shown by its name.
  (import
    (scheme base)
    (only (guile) parameterize procedure-name object-address syntax inexact->exact
          unsyntax quasisyntax syntax-case datum->syntax syntax->datum
          hashq-set! hashq-ref)
    (only (schemacs core syntax-macros) while-e dolist)
    (only (schemacs buffer) get-buffer get-buffer-create current-buffer
          *inhibit-read-only*
          *current-buffer* with-current-buffer buffer-local-value
          make-overlay overlay-get overlay-put overlay-buffer delete-overlay
          overlayp buffer-live-p
          buffer-file-name default-directory buffer-read-only? erase-buffer
          set-buffer set-buffer-modified-p set-buffer-local-value!)
    (only (schemacs editfns) point point-min point-max goto-char message
          format format-message buffer-substring char-after save-excursion
          narrow-to-region widen bolp insert delete-region buffer-size
          insert-buffer-substring region-beginning region-end eobp)
    (only (schemacs cmds) backward-char forward-char beginning-of-line
          end-of-line)
    (only (schemacs syntax) skip-chars-forward syntax-table)
    (only (schemacs search) string-match match-beginning match-end
          search-backward)
    (only (schemacs casefiddle) downcase)
    (only (schemacs marker) markerp marker-position)
    (only (schemacs data) mod aref string-to-number)
    (only (schemacs fns) concat %length nconc mapcar mapc make-hash-table nth
          string-equal)
    (only (schemacs fileio) set-file-modes file-name-as-directory
          expand-file-name file-directory-p file-name-nondirectory
          file-name-directory file-exists-p verify-visited-file-modtime)
    (only (schemacs fileio) file-writable-p)
    (only (schemacs files) make-temp-file write-region
          convert-standard-filename temporary-file-directory
          delete-file read-file-name save-buffer revert-buffer kill-buffer y-or-n-p
          *write-file-functions*
          set-visited-file-name write-file *kill-emacs-hook*)
    (only (schemacs minibuffer) format-prompt yes-or-no-p)
    (only (schemacs buffer) default-directory overlay-buffer
          buffer-modified-p buffer-name set!buffer-read-only
          find-buffer-visiting kill-local-variable buffer-base-buffer
          bury-buffer set-buffer-modified-p buffer-file-name buffer-list
          bufferp make-indirect-buffer generate-new-buffer-name
          mark-active set!mark-active)
    (only (schemacs coding) *coding-system-for-write*)
    (only (schemacs subr) user-error delq remq run-hooks error-message-string
          ignore-errors add-hook remove-hook ensure-list with-temp-buffer)
    (only (schemacs core byte-run) define-obsolete-function-alias)
    (only (schemacs core rmc) read-multiple-choice)
    (only (schemacs casefiddle) capitalize)
    (only (schemacs character) char-to-string)
    (only (schemacs vc ediff-init)
          ediff-protected-variables ediff-msg-buffer ediff-error-buffer
          ediff-custom-diff-buffer set!ediff-custom-diff-buffer
          ediff-kill-buffer-carefully ediff-temp-indirect-buffer
          set!ediff-temp-indirect-buffer
          ediff-diff-buffer ediff-custom-diff-buffer ediff-fine-diff-buffer
          ediff-tmp-buffer ediff-debug-buffer
          ediff-difference-vector-Ancestor set!ediff-difference-vector-Ancestor
          ediff-quit-widened ediff-cleanup-hook ediff-suspend-hook
          ediff-show-all-diffs
          ediff-hide-regexp-matches-function
          ediff-focus-on-regexp-matches-function ediff-reset-mouse
          ediff-hide-regexp-connective ediff-focus-regexp-connective
          ediff-merge-metajob ediff-get-diff-overlay-from-diff-record
          ediff-clear-fine-diff-vector
          set!ediff-error-buffer ediff-syntax-table set!ediff-syntax-table
          ediff-temp-file-A ediff-temp-file-B ediff-temp-file-C
          ediff-current-diff-face-alist
          ediff-strip-mode-line-format ediff-before-setup-hook
          ediff-startup-hook ediff-prepare-buffer-hook
          ediff-this-buffer-ediff-sessions
          set!ediff-this-buffer-ediff-sessions
          ediff-make-buffers-readonly-at-startup ediff-keep-variants
          ediff-autostore-merges ediff-merge-store-file
          set!ediff-merge-store-file ediff-diff3-job
          ediff-show-ancestor
          ediff--show-ancestor-orig set!ediff--show-ancestor-orig
          ediff-toggle-read-only-function ediff-use-faces
          ediff-highlight-all-diffs ediff-quit-hook ediff-in-control-buffer-p
          ediff-regexp-hide-A ediff-regexp-hide-B ediff-regexp-hide-C
          set!ediff-regexp-hide-A set!ediff-regexp-hide-B set!ediff-regexp-hide-C
          ediff-regexp-focus-A ediff-regexp-focus-B ediff-regexp-focus-C
          set!ediff-regexp-focus-A set!ediff-regexp-focus-B
          set!ediff-regexp-focus-C ediff-difference-vector-C
          set!ediff-difference-vector-C ediff-difference-vector-B
          set!ediff-difference-vector-B
          ediff-merge-job-value ediff-merge-with-ancestor-job-value
          ediff-diff3-job-value ediff-windows-job-value
          ediff-word-mode-job-value ediff-narrow-job-value
          set!ediff-buffer-values-orig-A set!ediff-buffer-values-orig-B
          set!ediff-buffer-values-orig-C set!ediff-buffer-values-orig-Ancestor
          ediff-buffer-values-orig-A ediff-buffer-values-orig-B
          ediff-buffer-values-orig-C ediff-buffer-values-orig-Ancestor
          set!ediff-3way-comparison-job-value set!ediff-merge-job-value
          set!ediff-merge-with-ancestor-job-value set!ediff-3way-job-value
          set!ediff-diff3-job-value set!ediff-narrow-job-value
          set!ediff-windows-job-value set!ediff-word-mode-job-value
          set!ediff-buffer-A set!ediff-buffer-B set!ediff-buffer-C
          ediff-control-buffer-suffix ediff-word-mode-job
          ediff-start-narrowed ediff-difference-vector-A
          set!ediff-difference-vector-A
          set!ediff-ancestor-buffer set!ediff-control-buffer
          set!ediff-control-buffer-suffix set!ediff-control-buffer-number
          set!ediff-wide-bounds set!ediff-narrow-bounds
          set!ediff-number-of-differences
          ediff-buffer-A ediff-buffer-B ediff-buffer-C ediff-ancestor-buffer
          ediff-control-buffer ediff-get-buffer ediff-buffer-live-p
          ediff-with-current-buffer ediff-get-diff-overlay
          ediff-overlay-start ediff-overlay-end ediff-overlay-put
          ediff-current-difference ediff-number-of-differences
          ediff-abbreviate-file-name
          ediff-3way-comparison-job-value ediff-3way-job-value
          ediff-word-mode ediff-narrow-bounds
          ediff-KILLED-VITAL-BUFFER ediff-NO-DIFFERENCES
          ediff-BAD-DIFF-NUMBER
          ediff-coding-system-for-write ediff-temp-file-mode
          ediff-3way-job ediff-merge-job ediff-windows-job ediff-narrow-job
          ediff-merge-with-ancestor-job ediff-show-ancestor
          ediff-get-value-according-to-buffer-type ediff-char-to-buftype
          ediff-valid-difference-p ediff-select-hook ediff-unselect-hook
          ediff-move-overlay ediff-set-overlay-face ediff-has-face-support-p
          ediff-use-faces ediff-highlight-all-diffs ediff-narrow-bounds
          ediff-visible-bounds set!ediff-visible-bounds ediff-wide-bounds
          ediff-killed-diffs-alist set!ediff-killed-diffs-alist
          ediff-current-diff-overlay-A ediff-current-diff-overlay-B
          ediff-current-diff-overlay-C ediff-current-diff-overlay-Ancestor
          set!ediff-current-diff-overlay-A
          set!ediff-current-diff-overlay-B
          set!ediff-current-diff-overlay-C
          set!ediff-current-diff-overlay-Ancestor
          ediff-paint-background-regions ediff-clear-fine-differences
          ediff-background-face ediff-get-symbol-from-alist
          ediff-no-fine-diffs-p ediff-3way-comparison-job
          ediff-frame-iconified-p ediff-job-name ediff-multiframe-setup-p
          ediff-reset-mouse
          ediff-skip-diff-region-function set!ediff-current-difference
          ediff-barf-if-not-control-buffer ediff-highlighting-style
          ediff-mode-hook ediff-keymap-setup-hook ediff-word-mode
          ediff-no-emacs-help-in-control-buffer
          set!ediff-highlighting-style *ediff-verbose-p*
          *ediff-before-flag-bol* *ediff-after-flag-eol*
          *ediff-before-flag-mol* *ediff-after-flag-mol*)
    (only (schemacs vc ediff-diff) ediff-whitespace
          ediff-setup-diff-regions ediff-setup-diff-regions3
          ediff-setup-diff-regions-function
          set!ediff-setup-diff-regions-function
          *ediff-unique-buffer-name-function* *ediff-make-temp-file-function*
          *ediff-get-diff-posn-function*
          *ediff-empty-diff-region-p-function*
          *ediff-whitespace-diff-region-p-function*
          *ediff-make-bullet-proof-overlay-function*)
    (only (schemacs simple) *this-command*)
    (only (schemacs simple) *this-command* *last-command* count-lines
          *next-screen-context-lines* deactivate-mark buffer-disable-undo
          mark push-mark set-mark)
    (only (schemacs symbol-props) put)
    (only (schemacs keymap) define-key make-sparse-keymap
          key-description)
    (only (schemacs subr) kbd)
    (only (schemacs subr) suppress-keymap)
    (only (schemacs command) define-command prefix-numeric-value
          call-interactively current-prefix-arg *last-command-event*
          quit-condition?)
    (only (schemacs window) with-selected-window save-selected-window
          scroll-left scroll-right switch-to-buffer save-window-excursion
          delete-window split-window-vertically split-window-horizontally
          balance-windows delete-other-windows pop-to-buffer
          pop-up-windows)
    (only (schemacs buffer) save-current-buffer)
    (only (schemacs xdisp) window-end pos-visible-in-window-p
          fit-window-to-buffer shrink-window-if-larger-than-buffer)
    (only (schemacs buffer) major-mode set!major-mode mode-name set!mode-name
          kill-all-local-variables use-local-map)
    (only (schemacs frame) window-height window-width)
    (only (schemacs indentc) move-to-window-line)
    (only (schemacs scroll-bar) scroll-up scroll-down)
    (only (schemacs frame) frame-live-p select-frame-set-input-focus
          select-window modify-frame-parameters set-window-buffer!
          set-window-dedicated-p delete-frame iconify-frame next-frame
          select-frame mouse-position set-mouse-position
          frame-selected-window window-buffer selected-frame
          window-height window-width window-live-p selected-window
          window-start set-window-start! recenter display-graphic-p
          raise-frame window-frame window-dedicated-p
          set-window-dedicated-p frame-root-window window-combined-p
          window-total-height)
    (only (schemacs keyboard) this-command-keys sit-for key-binding
          where-is-internal read-char-exclusive recursive-edit
          *overriding-local-map*)
    (only (schemacs fns) mapconcat)
    (only (schemacs xdisp) mode-line-format set!mode-line-format)
    (only (schemacs dispnew) ding)
    (only (schemacs help) with-output-to-temp-buffer substitute-command-keys)
    (only (schemacs print) princ)
    (only (schemacs buff-menu) Buffer-menu-buffer)
    (only (schemacs simple) fundamental-mode)
    (only (schemacs vc ediff-diff)
          ediff-install-fine-diff-if-necessary ediff-make-fine-diffs
          ediff-exec-process ediff-custom-diff-program
          ediff-custom-diff-options
          ediff-set-fine-diff-properties
          ediff-auto-refine set!ediff-auto-refine
          ediff-ignore-similar-regions set!ediff-ignore-similar-regions)
    (only (schemacs vc ediff-wind)
          ediff-merge-split-window-function *ediff-setup-control-buffer-function*
          ediff-window-A ediff-window-B ediff-window-C ediff-window-Ancestor
          ediff-setup-windows ediff-with-live-window
          ediff-control-frame
          ediff-refresh-mode-lines ediff-control-window
          set!ediff-control-window set!ediff-window-config-saved
          ediff-window-config-saved ediff-split-window-function
          ediff-wide-display-p set!ediff-wide-display-p
          ediff-wide-display-frame set!ediff-wide-display-orig-parameters
          ediff-wide-display-orig-parameters ediff-make-wide-display-function
          ediff-grab-mouse ediff-skip-unsuitable-frames
          ediff-prefer-iconified-control-frame ediff-multiframe
          ediff-window-setup-function ediff-setup-windows-plain
          ediff-setup-windows-multiframe set!ediff-window-B
          ediff-get-visible-buffer-window ediff-select-lowest-window
          ediff-get-window-by-clicking)
    (only (schemacs vc ediff-help) ediff-use-long-help-message
          ediff-help-for-quick-help ediff-set-help-message
          ediff-indent-help-message ediff-set-help-overlays
          ediff-help-message)
    (only (schemacs vc ediff-merg)
          *ediff-recenter-function* *ediff-copy-diff-function*
          *ediff-jump-to-difference-function*
          *ediff-get-region-contents-function*
          ediff-merge-region-is-non-clash
          ediff-merge-region-is-non-clash-to-skip
          ediff-skip-merge-region-if-changed-from-default-p
          ediff-set-state-of-diff-in-all-buffers
          ediff-default-variant ediff-set-merge-mode
          ediff-set-state-of-all-diffs-in-all-buffers
          ediff-show-clashes-only ediff-quit-merge-hook
          ediff-skip-merge-regions-that-differ-from-default)
    (only (schemacs vc ediff-mult)
          *ediff-after-quit-hook-internal*
          ediff-session-registry set!ediff-session-registry
          ediff-update-registry ediff-update-meta-buffer ediff-meta-buffer
          ediff-meta-session-number))
  (export ediff-mode ediff-set-keys ediff-reload-keymap
          ediff-setup-keymap ediff-mode-map
          ediff-select-control-window-on-setup ediff-setup-control-buffer
          ediff-empty-diff-region-p ediff-whitespace-diff-region-p
          ediff-visible-region ediff-operate-on-windows
          ediff-scroll-vertically ediff-scroll-horizontally
          ediff-position-region ediff-get-lines-to-region-end
          ediff-get-lines-to-region-start ediff-get-region-size-coefficient
          ediff-next-difference ediff-previous-difference
          ediff-jump-to-difference ediff-jump-to-difference-at-point
          ediff-diff-at-point ediff-diff-to-diff ediff-copy-A-to-B
          ediff-copy-B-to-A ediff-copy-A-to-C ediff-copy-B-to-C
          ediff-copy-C-to-B ediff-copy-C-to-A ediff-copy-diff
          ediff-save-diff-region ediff-test-save-region ediff-pop-diff
          ediff-restore-diff ediff-restore-diff-in-merge-buffer
          ediff-remove-flags-from-buffer ediff-place-flags-in-buffer
          ediff-place-flags-in-buffer1 ediff-select-difference
          ediff-unselect-difference ediff-unselect-and-select-difference
          ediff-highlight-diff ediff-unhighlight-diff
          ediff-highlight-diff-in-one-buffer
          ediff-unhighlight-diff-in-one-buffer
          ediff-unhighlight-diffs-totally ediff-restore-highlighting
          ediff-recenter ediff-recenter-one-window ediff-recenter-ancestor
          ediff-get-region-contents ediff-get-diff-posn
          ediff-save-variables ediff-restore-variables
          ediff-save-protected-variables ediff-restore-protected-variables
          ediff-choose-syntax-table ediff-verify-file-buffer
          ediff-verify-file-merge-buffer
          ediff-arrange-autosave-in-merge-jobs
          ediff-make-current-diff-overlay ediff-delete-temp-files
          ediff--delete-temp-files-on-kill-emacs ediff-setup
          ediff-toggle-split ediff-toggle-hilit ediff-toggle-autorefine
          ediff--check-ancestor-exists ediff--restore-options-on-exit
          ediff-toggle-show-ancestor ediff-make-or-kill-fine-diffs
          ediff-toggle-help ediff-toggle-read-only ediff-maybe-checkout
          ediff-file-checked-out-p ediff-file-checked-in-p
          ediff-file-compressed-p ediff-change-saved-variable
          ediff-swap-buffers ediff-toggle-wide-display
          ediff-toggle-multiframe ediff-toggle-use-toolbar
          ediff-clear-diff-vector ediff-quit ediff-really-quit
          ediff-good-frame-under-mouse ediff-cleanup-mess ediff-janitor
          ediff-dispose-of-variant-according-to-user
          ediff-maybe-save-and-delete-merge
          ediff-write-merge-buffer-and-maybe-kill
          ediff-default-suspend-function ediff-suspend ediff-status-info
          ediff-save-buffer ediff-compute-custom-diffs-maybe
          ediff-show-diff-output ediff-other-buffer ediff-get-selected-buffers
          ediff-buffer-type ediff-make-cloned-buffer
          ediff-clone-buffer-for-region-comparison
          ediff-clone-buffer-for-window-comparison
          ediff-clone-buffer-for-current-diff-comparison ediff-submit-report
          *ediff-regions-internal-function*
          *ediff-version-function*
          ediff-make-bullet-proof-overlay ediff-read-file-name
          ediff-make-temp-file ediff-unique-buffer-name)
  (begin

    (define (%ediff-this-command-name)
      ;; Emacs prints `this-command`, a symbol; here it is the command's
      ;; procedure, and its name is the nearest thing to the symbol.
      (let ((c (*this-command*)))
        (cond ((not c) #f)
              ((procedure? c) (or (procedure-name c) c))
              (else c))))

    (define (%ediff-pos-or-marker x)
      ;; `number-or-marker-p' with the marker's position read out.
      (cond ((number? x) x)
            ((markerp x) (marker-position x))
            (else x)))

    (define (ediff-empty-diff-region-p n buf-type)
      (if (eq? buf-type 'C)
          (or (not (ediff-3way-comparison-job-value))
              (= (ediff-get-diff-posn 'C 'beg n)
                 (ediff-get-diff-posn 'C 'end n)))
          (= (ediff-get-diff-posn buf-type 'beg n)
             (ediff-get-diff-posn buf-type 'end n))))

    ;; Test if diff region is white space only.
    ;; If 2-way job and buf-type = C, then returns t.
    (define (ediff-whitespace-diff-region-p n buf-type)
      (or (and (eq? buf-type 'C) (not (ediff-3way-job-value)))
          (ediff-empty-diff-region-p n buf-type)
          (let ((beg (ediff-get-diff-posn buf-type 'beg n))
                (end (ediff-get-diff-posn buf-type 'end n)))
            (ediff-with-current-buffer
                (ediff-get-buffer buf-type)
              (lambda ()
                (save-excursion
                  (goto-char beg)
                  (skip-chars-forward (ediff-whitespace))
                  (>= (point) end)))))))

    (define (ediff-get-region-contents n buf-type ctrl-buf . rest)
      (let ((start (and (pair? rest) (car rest)))
            (end (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (ediff-with-current-buffer
            (ediff-with-current-buffer
                ctrl-buf
              (lambda () (ediff-get-buffer buf-type)))
          (lambda ()
            (buffer-substring
             (or start (ediff-get-diff-posn buf-type 'beg n ctrl-buf))
             (or end (ediff-get-diff-posn buf-type 'end n ctrl-buf)))))))

    ;; Returns positions of difference sectors in the BUF-TYPE buffer.
    ;; BUF-TYPE should be a symbol -- `A', `B', or `C'. POS is either
    ;; `beg' or `end'.
    ;;
    ;; The optional argument N says which difference (default:
    ;; `ediff-current-difference'). N is the internal difference number
    ;; (1- what the user sees). The optional argument CONTROL-BUF says
    ;; which control buffer is in effect in case it is not the current
    ;; buffer.
    (define (ediff-get-diff-posn buf-type pos . rest)
      (let ((n (and (pair? rest) (car rest)))
            (control-buf (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (diff-overlay #f))
        (or control-buf
            (set! control-buf (current-buffer)))

        (ediff-with-current-buffer
            control-buf
          (lambda ()
            (or n (set! n (ediff-current-difference)))
            (if (or (< n 0) (>= n (ediff-number-of-differences)))
                (if (> (ediff-number-of-differences) 0)
                    (error (format ediff-BAD-DIFF-NUMBER
                                   (%ediff-this-command-name)
                                   (+ 1 n)
                                   (ediff-number-of-differences)))
                    (error ediff-NO-DIFFERENCES)))
            (set! diff-overlay (ediff-get-diff-overlay n buf-type))))
        (if (not (ediff-buffer-live-p (overlay-buffer diff-overlay)))
            (error ediff-KILLED-VITAL-BUFFER))
        (if (eq? pos 'beg)
            (ediff-overlay-start diff-overlay)
            (ediff-overlay-end diff-overlay))))

    (define (ediff-make-bullet-proof-overlay beg end buff)
      (if (ediff-buffer-live-p buff)
          (let ((overl #f))
            (ediff-with-current-buffer
                buff
              (lambda ()
                ;; The C `eval's a non-number BEG/END; there is no
                ;; Elisp `eval' here, so numbers and markers are taken
                ;; and anything else signals (the header).
                (set! beg (%ediff-pos-or-marker beg))
                (set! end (%ediff-pos-or-marker end))
                (or (number? beg) (error "ediff-make-bullet-proof-overlay: BEG is not a position"))
                (or (number? end) (error "ediff-make-bullet-proof-overlay: END is not a position"))
                ;; advance front and rear of the overlay
                (set! overl (make-overlay beg end buff #f #t))
                ;; never detach
                (ediff-overlay-put overl 'evaporate #f)
                (ediff-overlay-put overl 'ediff-diff-num 0)
                overl)))
          #f))

    (define (ediff-read-file-name prompt default-dir default-file . rest)
      (let ((no-dirs (and (pair? rest) (car rest))))
        ;; hack default-dir if it is not set
        (set! default-dir
              (file-name-as-directory
               (ediff-abbreviate-file-name
                (expand-file-name (or default-dir
                                      (and default-file
                                           (file-name-directory default-file))
                                      (default-directory))))))

        ;; strip the directory from default-file
        (if default-file
            (set! default-file (file-name-nondirectory default-file)))
        (if (string=? default-file "")
            (set! default-file #f))

        (let ((f (read-file-name
                  (format-prompt prompt (or default-file default-dir))
                  default-dir
                  (or default-file default-dir)
                  #t                     ; must match, no-confirm
                  (if default-file (file-name-directory default-file)))))
          (set! f (expand-file-name f default-dir))
          ;; If user entered a directory name, expand the default file
          ;; in that directory. This allows the user to enter a
          ;; directory name for the B-file and diff against the
          ;; default-file in that directory instead of a DIRED listing!
          (if (and (file-directory-p f) default-file)
              (set! f (expand-file-name (file-name-nondirectory default-file)
                                        f)))
          (if (and no-dirs (file-directory-p f))
              (user-error "File %s is a directory" f))
          f)))

    ;; If PREFIX is given, then it is used as a prefix for the temp file
    ;; name. Otherwise, `ediff' is used. If FILE is given, use this file
    ;; and don't create a new one. Also, save buffer from START to END
    ;; in the file. START defaults to (point-min), END to (point-max).
    (define (ediff-make-temp-file buff . rest)
      (let* ((prefix (and (pair? rest) (car rest)))
             (given-file (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (start (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                         (car (cddr rest))))
             (end (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                       (cadr (cddr rest))))
             (p (convert-standard-filename (or prefix "ediff")))
             (f #f))
        (set! f (concat (temporary-file-directory) p))
        ;; The C's `find-file-name-handler' and `msdos-long-file-names'
        ;; arms have no counterpart; `short-p' is `p' here.
        (set! f (cond
                 (given-file given-file)
                 (prefix (make-temp-file f))
                 (else (make-temp-file
                        (concat (temporary-file-directory) p)))))
        ;; create the file
        (ediff-with-current-buffer
            buff
          (lambda ()
            (parameterize
                ((*coding-system-for-write*
                  (let ((cs (ediff-coding-system-for-write)))
                    ;; `emacs-internal' means "the bytes exactly"; iconv
                    ;; has no such codec, and `no-conversion' is the
                    ;; stand-in (the header).
                    (if (eq? cs 'emacs-internal) 'no-conversion cs))))
              (write-region (if start start (point-min))
                            (if end end (point-max))
                            f
                            #f          ; don't append---erase
                            'no-message))))
        (set-file-modes f (ediff-temp-file-mode))
        (expand-file-name f)))

    (define (ediff-unique-buffer-name prefix suffix)
      (if (not (get-buffer (concat prefix suffix)))
          (concat prefix suffix)
          (let ((n 2))
            (while-e (get-buffer (format "%s<%d>%s" prefix n suffix))
              (set! n (+ 1 n)))
            (format "%s<%d>%s" prefix n suffix))))


    ;;================================================================
    ;; Tranche 2: the interaction layer - visible region, scrolling,
    ;; positioning, navigation, copying diffs, selection and recentring
    ;; (`ediff-util.el:1376'-`:2650', less the parts the tranche-1 header
    ;; names as waiting on ediff-setup).
    ;;================================================================

    (define (%nil? x) (or (not x) (null? x)))

    (define (%last-command-name)
      ;; Emacs compares `last-command`, a symbol; here it is a procedure.
      (let ((c (*last-command*)))
        (cond ((not c) #f)
              ((procedure? c) (or (procedure-name c) c))
              (else c))))

    ;; Emacs reaches a window and a current-diff overlay through
    ;; `(symbol-value (ediff-get-symbol-from-alist TYPE ...))`. A
    ;; buffer-local variable here is an accessor pair, so the two
    ;; alists' names are dispatched explicitly (the tranche-1 header).
    (define (%ediff-window-of buf-type)
      (case buf-type
        ((A) (ediff-window-A))
        ((B) (ediff-window-B))
        ((C) (ediff-window-C))
        ((Ancestor) (ediff-window-Ancestor))
        (else #f)))

    (define (%ediff-current-diff-overlay-of buf-type)
      (case buf-type
        ((A) (ediff-current-diff-overlay-A))
        ((B) (ediff-current-diff-overlay-B))
        ((C) (ediff-current-diff-overlay-C))
        ((Ancestor) (ediff-current-diff-overlay-Ancestor))
        (else #f)))

    (define (%set-ediff-current-diff-overlay! buf-type v)
      (case buf-type
        ((A) (set!ediff-current-diff-overlay-A v))
        ((B) (set!ediff-current-diff-overlay-B v))
        ((C) (set!ediff-current-diff-overlay-C v))
        ((Ancestor) (set!ediff-current-diff-overlay-Ancestor v))
        (else #f)))

    (define (ediff-visible-region)
      (if (or (eq? (ediff-buffer-A) (ediff-buffer-B))
              (eq? (ediff-buffer-A) (ediff-buffer-C))
              (eq? (ediff-buffer-C) (ediff-buffer-B)))
          #f
          (begin
            ;; If `ediff-*-regions/windows', `ediff-visible-bounds' is
            ;; already set. Otherwise, always use the full range.
            (if (not (ediff-narrow-job))
                (set!ediff-visible-bounds (ediff-wide-bounds)))
            (let ((overl-A (ediff-get-value-according-to-buffer-type
                            'A (ediff-visible-bounds)))
                  (overl-B (ediff-get-value-according-to-buffer-type
                            'B (ediff-visible-bounds)))
                  (overl-C (ediff-get-value-according-to-buffer-type
                            'C (ediff-visible-bounds))))
              (ediff-with-current-buffer
                  (ediff-buffer-A)
                (lambda ()
                  (if (and overl-A (overlay-buffer overl-A))
                      (narrow-to-region (ediff-overlay-start overl-A)
                                        (ediff-overlay-end overl-A)))))
              (ediff-with-current-buffer
                  (ediff-buffer-B)
                (lambda ()
                  (if (and overl-B (overlay-buffer overl-B))
                      (narrow-to-region (ediff-overlay-start overl-B)
                                        (ediff-overlay-end overl-B)))))
              (if (and (ediff-3way-job) overl-C (overlay-buffer overl-C))
                  (ediff-with-current-buffer
                      (ediff-buffer-C)
                    (lambda ()
                      (narrow-to-region (ediff-overlay-start overl-C)
                                        (ediff-overlay-end overl-C)))))))))

    ;; Window scrolling operations
    ;;
    ;; Performs some operation on the two file windows (if they are
    ;; showing). Traps all errors on the operation in windows A/B/C.
    (define (ediff-operate-on-windows operation arg)
      ;; make sure windows aren't dead
      (unless (and (window-live-p (ediff-window-A))
                   (window-live-p (ediff-window-B)))
        (ediff-recenter 'no-rehighlight))
      (if (not (and (ediff-buffer-live-p (ediff-buffer-A))
                    (ediff-buffer-live-p (ediff-buffer-B))
                    (or (not (ediff-3way-job))
                        (ediff-buffer-live-p (ediff-buffer-C)))
                    (or (not (ediff-merge-with-ancestor-job))
                        (not (ediff-show-ancestor))
                        (ediff-buffer-live-p (ediff-ancestor-buffer)))))
          (error ediff-KILLED-VITAL-BUFFER))

      (let* ((wind-A (ediff-window-A))
             (wind-B (ediff-window-B))
             (wind-C (ediff-window-C))
             (wind-Anc (ediff-window-Ancestor))
             (coefA (ediff-get-region-size-coefficient 'A operation))
             (coefB (ediff-get-region-size-coefficient 'B operation))
             (three-way (ediff-3way-job))
             (with-Ancestor (and (ediff-merge-with-ancestor-job)
                                 (ediff-show-ancestor)))
             (coefC (if three-way
                        (ediff-get-region-size-coefficient 'C operation)))
             (coefAnc (if with-Ancestor
                          (ediff-get-region-size-coefficient 'Ancestor
                                                             operation))))
        (ediff-with-live-window
            wind-A
          (lambda ()
            (ignore-errors (operation (round (* coefA arg))))))
        (ediff-with-live-window
            wind-B
          (lambda ()
            (ignore-errors (operation (round (* coefB arg))))))
        (when three-way
          (ediff-with-live-window
              wind-C
            (lambda ()
              (ignore-errors (operation (round (* coefC arg)))))))
        (when with-Ancestor
          (ediff-with-live-window
              wind-Anc
            (lambda ()
              (ignore-errors (operation (round (* coefAnc arg)))))))))

    (define-command (ediff-scroll-vertically . rest)
      ;; "Vertically scroll buffers A, B (and C if appropriate). With
      ;; optional argument ARG, scroll ARG lines; otherwise scroll by
      ;; nearly the one half of the height of window-A."
      (interactive (list (current-prefix-arg)))
      (let ((arg (and (pair? rest) (car rest))))
        (ediff-barf-if-not-control-buffer)

        ;; make sure windows aren't dead
        (if (not (and (window-live-p (ediff-window-A))
                      (window-live-p (ediff-window-B))))
            (ediff-recenter 'no-rehighlight))
        (if (not (and (ediff-buffer-live-p (ediff-buffer-A))
                      (ediff-buffer-live-p (ediff-buffer-B))
                      (or (not (ediff-3way-job))
                          (ediff-buffer-live-p (ediff-buffer-C)))
                      (or (not (ediff-merge-with-ancestor-job))
                          (not (ediff-show-ancestor))
                          (ediff-buffer-live-p (ediff-ancestor-buffer)))))
            (error ediff-KILLED-VITAL-BUFFER))

        (ediff-operate-on-windows
         (if (memv (*last-command-event*)
                   (list (char->integer #\v) 22))
             scroll-up
             scroll-down)
         ;; calculate argument to `scroll-up'/`scroll-down'
         (if (and arg (not (equal? arg '-)))
             ;; use it
             (prefix-numeric-value arg)
             ;; if not, see if we can determine a default amount (the
             ;; window height)
             (let ((default-amount
                    (- (quotient
                        (min (window-height (ediff-window-A))
                             (window-height (ediff-window-B))
                             (if (ediff-3way-job)
                                 (window-height (ediff-window-C))
                                 500) ; some large number
                             (if (and (ediff-merge-with-ancestor-job)
                                      (ediff-show-ancestor))
                                 (window-height (ediff-window-Ancestor))
                                 500)) ; some large number
                        2)
                       (*next-screen-context-lines*))))
               ;; window found
               (if arg
                   ;; C-u as argument means half of default amount
                   (quotient default-amount 2)
                   ;; no argument means default amount
                   default-amount))))))

    (define-command (ediff-scroll-horizontally . rest)
      ;; "Horizontally scroll buffers A, B (and C if appropriate). With
      ;; prefix argument ARG, scroll that many columns, else nearly the
      ;; width of the A/B/C windows."
      (interactive (list (current-prefix-arg)))
      (let ((arg (and (pair? rest) (car rest))))
        (ediff-barf-if-not-control-buffer)

        ;; make sure windows aren't dead
        (if (not (and (window-live-p (ediff-window-A))
                      (window-live-p (ediff-window-B))))
            (ediff-recenter 'no-rehighlight))
        (if (not (and (ediff-buffer-live-p (ediff-buffer-A))
                      (ediff-buffer-live-p (ediff-buffer-B))
                      (or (not (ediff-3way-job))
                          (ediff-buffer-live-p (ediff-buffer-C)))
                      (or (not (ediff-merge-with-ancestor-job))
                          (not (ediff-show-ancestor))
                          (ediff-buffer-live-p (ediff-ancestor-buffer)))))
            (error ediff-KILLED-VITAL-BUFFER))

        (ediff-operate-on-windows
         ;; Arrange for `scroll-left' and `scroll-right' being called
         ;; interactively so that they set the window's `min_hscroll'.
         ;; Otherwise, automatic hscrolling will undo the effect of
         ;; hscrolling.
         (if (= (*last-command-event*) (char->integer #\<))
             (lambda (a)
               (parameterize ((current-prefix-arg a))
                 (call-interactively scroll-left)))
             (lambda (a)
               (parameterize ((current-prefix-arg a))
                 (call-interactively scroll-right))))
         ;; calculate argument to `scroll-left'/`scroll-right'
         (if (and arg (not (equal? arg '-)))
             ;; use it
             (prefix-numeric-value arg)
             ;; if not, see if we can determine a default amount (half
             ;; the window width)
             (if (not (ediff-control-window))
                 ;; no control window, use nil
                 #f
                 (let ((default-amount
                        (- (quotient
                            (min (window-width (ediff-window-A))
                                 (window-width (ediff-window-B))
                                 (if (ediff-3way-comparison-job)
                                     (window-width (ediff-window-C))
                                     500) ; some large number
                                 (if (and (ediff-merge-with-ancestor-job)
                                          (ediff-show-ancestor))
                                     (window-width
                                      (ediff-window-Ancestor))
                                     500)) ; some large number
                            2)
                           3)))
                   ;; window found
                   (if arg
                       ;; C-u as argument means half of default amount
                       (quotient default-amount 2)
                       ;; no argument means default amount
                       default-amount)))))))

    ;; BEG, END show the region to be positioned. JOB-NAME holds
    ;; `ediff-job-name'. The `ediff-windows' job positions regions
    ;; differently.
    (define (ediff-position-region beg end pos _job-name)
      (if (> end (point-max))
          (set! end (point-max)))
      (if (ediff-windows-job)
          (if (pos-visible-in-window-p end)
              #f ; do nothing, wind is already positioned
              ;; at this point, windows are positioned at the beginning
              ;; of the file regions (not diff-regions) being compared.
              (save-excursion
                (move-to-window-line (- (window-height (selected-window)) 2))
                (let ((amount (+ 2 (count-lines (point) end))))
                  (scroll-up amount))))
          (begin
            (set-window-start! (selected-window) beg)
            (if (pos-visible-in-window-p end)
                ;; Determine the number of lines that the region occupies
                (let ((lines 0)
                      (prev-point 0))
                  (while-e
                   (and (> end
                           (begin (move-to-window-line lines) (point)))
                        ;; `end' may be beyond the window bottom, so check
                        ;; that we are making progress
                        (< prev-point (point)))
                    (set! prev-point (point))
                    (set! lines (+ 1 lines)))
                  ;; And position the beginning on the right line
                  (goto-char beg)
                  (recenter
                   (quotient (+ 1 (max (- (- (window-height (selected-window)) 1)
                                                   lines)
                                            1))
                             2))))
            (goto-char pos))))

    ;; get number of lines from window start to region end
    (define (ediff-get-lines-to-region-end buf-type . rest)
      (let ((n (and (pair? rest) (car rest)))
            (ctl-buf (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (or n (set! n (ediff-current-difference)))
        (or ctl-buf (set! ctl-buf (ediff-control-buffer)))
        (ediff-with-current-buffer
            ctl-buf
          (lambda ()
            (let* ((buf (ediff-get-buffer buf-type))
                   (wind (%ediff-window-of buf-type))
                   (beg (window-start wind))
                   (end (ediff-get-diff-posn buf-type 'end)))
              (ediff-with-current-buffer
                  buf
                (lambda ()
                  (if (< beg end)
                      (count-lines beg end)
                      0))))))))

    ;; Calculate the number of lines from window end to the start of
    ;; the diff region
    (define (ediff-get-lines-to-region-start buf-type . rest)
      (let ((diff-num (and (pair? rest) (car rest)))
            (ctl-buf (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (or diff-num (set! diff-num (ediff-current-difference)))
        (or ctl-buf (set! ctl-buf (ediff-control-buffer)))
        (ediff-with-current-buffer
            ctl-buf
          (lambda ()
            (let* ((buf (ediff-get-buffer buf-type))
                   (wind (%ediff-window-of buf-type))
                   ;; the C's `(or (window-end wind) (window-end wind t))':
                   ;; its second argument (the start of the last row) has
                   ;; no counterpart here, and both arms are the same call
                   (end (window-end wind))
                   (beg (ediff-get-diff-posn buf-type 'beg diff-num)))
              (ediff-with-current-buffer
                  buf
                (lambda ()
                  (if (< beg end)
                      (count-lines (max beg (point-min))
                                   (min end (point-max)))
                      0))))))))

    ;; region size coefficient: a coefficient by which to adjust
    ;; scrolling up/down of the window displaying buffer of type
    ;; BUFTYPE. It makes the windows scroll in sync.
    ;;
    ;; If the difference region is invalid, the coefficient is 1
    (define (ediff-get-region-size-coefficient buf-type op . rest)
      (let ((n (and (pair? rest) (car rest)))
            (ctl-buf (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (ediff-with-current-buffer
            (or ctl-buf (ediff-control-buffer))
          (lambda ()
            (if (ediff-valid-difference-p n)
                (let* ((func (cond ((eq? op 'scroll-down)
                                    ediff-get-lines-to-region-start)
                                   ((eq? op 'scroll-up)
                                    ediff-get-lines-to-region-end)
                                   (else (lambda (a b c) 0))))
                       (max-lines
                        (max (func 'A n ctl-buf)
                             (func 'B n ctl-buf)
                             (if (ediff-buffer-live-p (ediff-buffer-C))
                                 (func 'C n ctl-buf)
                                 0)
                             (if (and (ediff-merge-with-ancestor-job)
                                      (ediff-show-ancestor)
                                      (ediff-buffer-live-p
                                       (ediff-ancestor-buffer)))
                                 (func 'Ancestor n ctl-buf)
                                 0))))
                  ;; this covers the horizontal coefficient as well: if
                  ;; max-lines = 0 then coef = 1
                  (if (> max-lines 0)
                      (/ (+ (func buf-type n ctl-buf) 0.0)
                         (+ max-lines 0.0))
                      1))
                1)))))

    (define-command (ediff-next-difference . rest)
      ;; "Advance to the next difference. With a prefix argument ARG,
      ;; go forward that many differences."
      (interactive (list (current-prefix-arg)))
      (let ((arg (and (pair? rest) (car rest))))
        (ediff-barf-if-not-control-buffer)
        (if (< (ediff-current-difference) (ediff-number-of-differences))
            (let ((n (min (ediff-number-of-differences)
                          (+ (ediff-current-difference) (or arg 1))))
                  (non-clash-skip #f) (skip-changed #f) (regexp-skip #f))

              (ediff-visible-region)
              (or (>= n (ediff-number-of-differences))
                  (begin
                    (set! regexp-skip
                          ((ediff-skip-diff-region-function) n))
                    ;; this won't exec if regexp-skip is t
                    (set! non-clash-skip
                          (ediff-merge-region-is-non-clash-to-skip n))
                    (set! skip-changed
                          (ediff-skip-merge-region-if-changed-from-default-p
                           n))
                    (ediff-install-fine-diff-if-necessary n)))
              ;; Skip loop
              (while-e
               (and (< n (ediff-number-of-differences))
                    (or
                     ;; regexp skip
                     regexp-skip
                     ;; skip clashes, if necessary
                     non-clash-skip
                     ;; skip processed regions
                     skip-changed
                     ;; skip difference regions that differ in white
                     ;; space
                     (and (ediff-ignore-similar-regions)
                          (ediff-merge-region-is-non-clash n)
                          (or (eq? (ediff-no-fine-diffs-p n) #t)
                              (and (ediff-merge-job)
                                   (eq? (ediff-no-fine-diffs-p n) 'C))))))
                (set! n (+ 1 n))
                (if (= 0 (mod n 20))
                    (message "Skipped over region %d and counting ..." n))
                (or (>= n (ediff-number-of-differences))
                    (begin
                      (set! regexp-skip
                            ((ediff-skip-diff-region-function) n))
                      (set! non-clash-skip
                            (ediff-merge-region-is-non-clash-to-skip n))
                      (set! skip-changed
                            (ediff-skip-merge-region-if-changed-from-default-p
                             n))
                      (ediff-install-fine-diff-if-necessary n))))
              (message "")
              (ediff-unselect-and-select-difference n))
            (begin
              (ediff-visible-region)
              (user-error "At end of the difference list")))))

    (define-command (ediff-previous-difference . rest)
      ;; "Go to the previous difference. With a prefix argument ARG, go
      ;; back that many differences."
      (interactive (list (current-prefix-arg)))
      (let ((arg (and (pair? rest) (car rest))))
        (ediff-barf-if-not-control-buffer)
        (if (> (ediff-current-difference) -1)
            (let ((n (max -1 (- (ediff-current-difference) (or arg 1))))
                  (non-clash-skip #f) (skip-changed #f) (regexp-skip #f))
              (ediff-visible-region)
              (or (< n 0)
                  (begin
                    (set! regexp-skip
                          ((ediff-skip-diff-region-function) n))
                    (set! non-clash-skip
                          (ediff-merge-region-is-non-clash-to-skip n))
                    (set! skip-changed
                          (ediff-skip-merge-region-if-changed-from-default-p
                           n))
                    (ediff-install-fine-diff-if-necessary n)))
              (while-e
               (and (> n -1)
                    (or regexp-skip non-clash-skip skip-changed
                        (and (ediff-ignore-similar-regions)
                             (ediff-merge-region-is-non-clash n)
                             (or (eq? (ediff-no-fine-diffs-p n) #t)
                                 (and (ediff-merge-job)
                                      (eq? (ediff-no-fine-diffs-p n) 'C))))))
                (if (= 0 (mod (+ 1 n) 20))
                    (message "Skipped over region %d and counting ..."
                             (+ 1 n)))
                (set! n (- n 1))
                (or (< n 0)
                    (begin
                      (set! regexp-skip
                            ((ediff-skip-diff-region-function) n))
                      (set! non-clash-skip
                            (ediff-merge-region-is-non-clash-to-skip n))
                      (set! skip-changed
                            (ediff-skip-merge-region-if-changed-from-default-p
                             n))
                      (ediff-install-fine-diff-if-necessary n))))
              (message "")
              (ediff-unselect-and-select-difference n))
            (begin
              (ediff-visible-region)
              (user-error "At beginning of the difference list")))))

    ;; The diff number is as perceived by the user (i.e., 1+ the
    ;; internal representation)
    (define-command (ediff-jump-to-difference difference-number)
      ;; "Go to the difference specified as a prefix argument
      ;; DIFFERENCE-NUMBER. If the prefix argument is negative, count
      ;; differences from the end."
      (interactive "p")
      (ediff-barf-if-not-control-buffer)
      (set! difference-number
            (cond ((< difference-number 0)
                   (+ (ediff-number-of-differences) difference-number))
                  ((> difference-number 0) (- difference-number 1))
                  (else -1)))
      ;; -1 is allowed by `ediff-unselect-and-select-difference' --- it
      ;; is the position before the first one.
      (if (and (>= difference-number -1)
               (<= difference-number (ediff-number-of-differences)))
          (ediff-unselect-and-select-difference difference-number)
          (error (format ediff-BAD-DIFF-NUMBER
                         (%ediff-this-command-name)
                         (+ 1 difference-number)
                         (ediff-number-of-differences)))))

    (define-command (ediff-jump-to-difference-at-point . rest)
      ;; "Go to difference closest to the point in buffer A, B, or C.
      ;; The buffer depends on the last command character (a, b, or c)
      ;; that invoked this command. With a prefix argument ARG,
      ;; synchronize all files around the current point position in
      ;; the specified buffer."
      (interactive (list (current-prefix-arg)))
      (let ((arg (and (pair? rest) (car rest))))
        (ediff-barf-if-not-control-buffer)
        (let* ((buf-type (ediff-char-to-buftype (*last-command-event*)))
               (buffer (ediff-get-buffer buf-type))
               (pt (ediff-with-current-buffer
                       buffer (lambda () (point))))
               (diff-no (ediff-diff-at-point buf-type #f
                                             (if arg 'after)))
               (past-last-diff (< (ediff-number-of-differences) diff-no))
               (beg (if past-last-diff
                        (ediff-with-current-buffer
                            buffer (lambda () (point-max)))
                        (ediff-get-diff-posn buf-type 'beg
                                             (- diff-no 1))))
               (wind-A (ediff-window-A))
               (wind-B (ediff-window-B))
               (wind-C (ediff-window-C))
               (shift 0))
          (if past-last-diff
              (ediff-jump-to-difference -1)
              (ediff-jump-to-difference diff-no))
          (set! wind-A (ediff-window-A))
          (set! wind-B (ediff-window-B))
          (set! wind-C (ediff-window-C))
          (if arg
              (save-selected-window
                (set! shift (- beg pt))
                (ediff-with-live-window
                    wind-A
                  (lambda ()
                    (when past-last-diff (goto-char (point-max)))
                    (ignore-errors (backward-char shift))
                    (recenter #f)))
                (ediff-with-live-window
                    wind-B
                  (lambda ()
                    (when past-last-diff (goto-char (point-max)))
                    (ignore-errors (backward-char shift))
                    (recenter #f)))
                (ediff-with-live-window
                    wind-C
                  (lambda ()
                    (when past-last-diff (goto-char (point-max)))
                    (ignore-errors (backward-char shift))
                    (recenter #f))))))))

    ;; find region most related to the current point position (or POS,
    ;; if given). Returns the diff number as seen by the user (i.e.,
    ;; 1+ the internal representation).
    ;;
    ;; The optional argument WHICH-DIFF can be `after' or `before'. If
    ;; `after', find the diff after the point. If `before', find the
    ;; diff before the point. If the point is inside a diff, return
    ;; that diff.
    (define (ediff-diff-at-point buf-type . rest)
      (let ((pos (and (pair? rest) (car rest)))
            (which-diff (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (buffer (ediff-get-buffer buf-type))
            (ctl-buffer (ediff-control-buffer))
            (max-dif-num (- (ediff-number-of-differences) 1))
            (diff-no -1)
            (prev-beg 0)
            (prev-end 0)
            (beg 0)
            (end 0))

        (ediff-with-current-buffer
            buffer
          (lambda ()
            (set! pos (or pos (point)))
            (while-e (and (or (< pos prev-beg) (> pos beg))
                          (< diff-no max-dif-num))
              (set! diff-no (+ 1 diff-no))
              (set! prev-beg beg)
              (set! prev-end end)
              (set! beg (ediff-get-diff-posn buf-type 'beg diff-no ctl-buffer))
              (set! end (ediff-get-diff-posn buf-type 'end diff-no ctl-buffer)))

            ;; boost diff-no by 1, if past the last diff region
            (if (and (memq which-diff '(after before))
                     (> pos beg) (= diff-no max-dif-num))
                (set! diff-no (+ 1 diff-no)))

            (cond ((eq? which-diff 'after) (+ 1 diff-no))
                  ((eq? which-diff 'before) diff-no)
                  ((< (abs (count-lines pos (max (point-min) prev-end)))
                      (abs (count-lines pos (max (point-min) beg))))
                   diff-no)             ; choose prev difference
                  (else
                   (+ 1 diff-no)))))))  ; choose next difference

    ;; Copying diffs.

    (define-command (ediff-diff-to-diff . rest)
      ;; "Copy buffer-X'th difference region to buffer Y (X,Y are A, B,
      ;; or C). ... The first character in the sequence specifies the
      ;; source buffer and the second specifies the target. If optional
      ;; argument KEYS, a 2-character string, is given, use it to
      ;; determine the source and the target buffers instead of the
      ;; command keys."
      (interactive (list (current-prefix-arg)))
      (let ((arg (and (pair? rest) (car rest)))
            (keys (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (ediff-barf-if-not-control-buffer)
        (or keys (set! keys (this-command-keys)))
        (if (equal? arg '(4))
            ;; copy all differences with `C-u' prefix
            (let ((n 0))
              (while-e (ediff-valid-difference-p n)
                (ediff-diff-to-diff (+ 1 n) keys)
                (set! n (+ 1 n))))
            (begin
              (if (eq? arg '-) (set! arg -1)) ; translate neg arg to -1
              (if (number? arg) (ediff-jump-to-difference arg))

              (let* ((char1 (aref keys 0))
                     (char2 (aref keys 1)))
                (parameterize ((*ediff-verbose-p* #f))
                  (ediff-copy-diff (ediff-current-difference)
                                   (ediff-char-to-buftype char1)
                                   (ediff-char-to-buftype char2))
                  ;; recenter with rehighlighting, but no messages
                  (ediff-recenter)))))))

    (define-command (ediff-copy-A-to-B . rest)
      (interactive (list (current-prefix-arg)))
      (ediff-diff-to-diff (and (pair? rest) (car rest)) "ab"))

    (define-command (ediff-copy-B-to-A . rest)
      (interactive (list (current-prefix-arg)))
      (ediff-diff-to-diff (and (pair? rest) (car rest)) "ba"))

    (define-command (ediff-copy-A-to-C . rest)
      (interactive (list (current-prefix-arg)))
      (ediff-diff-to-diff (and (pair? rest) (car rest)) "ac"))

    (define-command (ediff-copy-B-to-C . rest)
      (interactive (list (current-prefix-arg)))
      (ediff-diff-to-diff (and (pair? rest) (car rest)) "bc"))

    (define-command (ediff-copy-C-to-B . rest)
      (interactive (list (current-prefix-arg)))
      (ediff-diff-to-diff (and (pair? rest) (car rest)) "cb"))

    (define-command (ediff-copy-C-to-A . rest)
      (interactive (list (current-prefix-arg)))
      (ediff-diff-to-diff (and (pair? rest) (car rest)) "ca"))

    (define (ediff-copy-diff n from-buf-type to-buf-type . rest)
      (let ((batch-invocation (and (pair? rest) (car rest)))
            (reg-to-copy (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let* ((to-buf (ediff-get-buffer to-buf-type))
               (ctrl-buf (ediff-control-buffer))
               (saved-p #t)
               (three-way (ediff-3way-job))
               (messg #f)
               (reg-to-delete #f) (reg-to-delete-beg #f)
               (reg-to-delete-end #f))

          (set! reg-to-delete-beg
                (ediff-get-diff-posn to-buf-type 'beg n ctrl-buf))
          (set! reg-to-delete-end
                (ediff-get-diff-posn to-buf-type 'end n ctrl-buf))

          (if reg-to-copy
              (set! from-buf-type #f)
              (set! reg-to-copy
                    (ediff-get-region-contents n from-buf-type ctrl-buf)))

          (set! reg-to-delete (ediff-get-region-contents
                               n to-buf-type ctrl-buf
                               reg-to-delete-beg reg-to-delete-end))

          (if (string=? reg-to-delete reg-to-copy)
              (set! saved-p #f) ; don't copy identical buffers
              ;; seems ok to copy
              (if (or batch-invocation
                      (ediff-test-save-region n to-buf-type))
                  (guard (ex (else
                              ;; The C prints the condition's parts; this
                              ;; tree's `error-message-string' renders the
                              ;; message, which is the same fact.
                              (message "ediff-copy-diff: %s"
                                       (error-message-string ex))
                              (ding 1)
                              (sit-for 2) ; let the user see the error msg
                              (set! saved-p #f)))
                    (ediff-with-current-buffer
                        to-buf
                      (lambda ()
                        ;; to prevent flags from interfering if buffer
                        ;; is writable
                        (parameterize
                            ((*inhibit-read-only*
                              (not (buffer-read-only? to-buf))))
                          (goto-char reg-to-delete-end)
                          (insert reg-to-copy)
                          (when (> reg-to-delete-end reg-to-delete-beg)
                            (delete-region reg-to-delete-beg
                                           reg-to-delete-end)))))
                    (or batch-invocation
                        (set! messg
                              (ediff-save-diff-region
                               n to-buf-type reg-to-delete))))))

          ;; adjust state of difference in case 3-way and diff was
          ;; copied ok
          (if (and saved-p three-way)
              (ediff-set-state-of-diff-in-all-buffers n ctrl-buf))

          (if batch-invocation
              (ediff-clear-fine-differences n)
              (begin
                ;; If diff3 job, we should recompute fine diffs so we
                ;; clear them before reinserting flags (and thus before
                ;; `ediff-recenter').
                (if (and saved-p three-way)
                    (ediff-clear-fine-differences n))

              (ediff-refresh-mode-lines)

                ;; For diff2 jobs, don't recompute fine diffs, since we
                ;; know there aren't any. So we clear diffs after
                ;; `ediff-recenter'.
                (if (and saved-p (not three-way))
                    (ediff-clear-fine-differences n))
                ;; Make sure that the message about saving and how to
                ;; restore is seen by the user
                (message "%s" messg))))))

    ;; Save Nth diff of buffer BUF-TYPE (A, B, or C). That is to say,
    ;; the Nth diff on the `ediff-killed-diffs-alist'. REG is the region
    ;; to save.
    (define (ediff-save-diff-region n buf-type reg)
      (let* ((n-th-diff-saved (assq n (ediff-killed-diffs-alist)))
             (buf (ediff-get-buffer buf-type))
             (this-buf-n-th-diff-saved
              (and n-th-diff-saved (assq buf (cdr n-th-diff-saved)))))

        (if this-buf-n-th-diff-saved
            ;; either nothing saved for n-th diff and buffer or we OK'ed
            ;; overriding
            (set-cdr! this-buf-n-th-diff-saved reg)
            (if n-th-diff-saved       ; n-th diff saved, but for another buffer
                (nconc n-th-diff-saved (list (cons buf reg)))
                (set!ediff-killed-diffs-alist ; create record for n-th diff
                       (cons (list n (cons buf reg))
                             (ediff-killed-diffs-alist)))))
        (message "Saving old diff region #%d of buffer %S.  To recover, type `r%s'"
                 (+ 1 n) buf-type
                 (if (ediff-merge-job)
                     ""
                     (downcase (symbol->string buf-type))))))

    ;; Test if saving Nth difference region of buffer BUF-TYPE is
    ;; possible.
    (define (ediff-test-save-region n buf-type)
      (let* ((n-th-diff-saved (assq n (ediff-killed-diffs-alist)))
             (buf (ediff-get-buffer buf-type))
             (this-buf-n-th-diff-saved
              (and n-th-diff-saved (assq buf (cdr n-th-diff-saved)))))

        (if this-buf-n-th-diff-saved
            (if (yes-or-no-p
                 (format-message
                  "You've previously copied diff region %d to buffer %S.  Confirm? "
                  (+ 1 n) buf-type))
                #t
                (error "Quit"))
            #t)))

    (define-command (ediff-pop-diff n buf-type)
      ;; "Pop last killed Nth diff region from buffer BUF-TYPE."
      (let* ((n-th-record (assq n (ediff-killed-diffs-alist)))
             (buf (ediff-get-buffer buf-type))
             (saved-rec (and n-th-record (assq buf (cdr n-th-record))))
             (three-way (ediff-3way-job))
             (ctl-buf (ediff-control-buffer))
             (saved-diff #f) (reg-beg #f) (reg-end #f) (recovered #f))

        (if (and saved-rec (cdr saved-rec))
            (set! saved-diff (cdr saved-rec))
            (if (> (ediff-number-of-differences) 0)
                (user-error "Nothing saved for diff %d in buffer %S"
                            (+ 1 n) buf-type)
                (error ediff-NO-DIFFERENCES)))

        (set! reg-beg (ediff-get-diff-posn buf-type 'beg n ctl-buf))
        (set! reg-end (ediff-get-diff-posn buf-type 'end n ctl-buf))

        (guard (ex (else
                    (message "ediff-pop-diff: %s"
                             (error-message-string ex))
                    (ding 1)))
          (ediff-with-current-buffer
              buf
            (lambda ()
              (parameterize
                  ((*inhibit-read-only* (not (buffer-read-only? buf))))
                (goto-char reg-end)
                (insert saved-diff)

                (when (> reg-end reg-beg)
                  (delete-region reg-beg reg-end))
                (set! recovered #t)))))

        ;; Clearing fine diffs is necessary for
        ;; `ediff-unselect-and-select-difference' to properly recompute
        ;; them.
        (if recovered
            (ediff-clear-fine-differences n))

        ;; adjust state of difference
        (if (and three-way recovered)
            (ediff-set-state-of-diff-in-all-buffers n ctl-buf))

        (ediff-refresh-mode-lines)

        (if recovered
            (begin
              (set! n-th-record (delq saved-rec n-th-record))
              (message "Diff region %d in buffer %S restored"
                       (+ 1 n) buf-type)))))

    (define-command (ediff-restore-diff . rest)
      ;; "Restore ARGth diff from `ediff-killed-diffs-alist'. ARG is a
      ;; prefix argument. If ARG is nil, restore the current-difference.
      ;; If the second optional argument KEY, a character, is given, use
      ;; it to determine the target buffer instead of
      ;; `last-command-event'."
      (interactive (list (current-prefix-arg)))
      (let ((arg (and (pair? rest) (car rest)))
            (key (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (ediff-barf-if-not-control-buffer)
        (if (number? arg)
            (ediff-jump-to-difference arg))
        (ediff-pop-diff (ediff-current-difference)
                        (ediff-char-to-buftype (or key (*last-command-event*))))
        ;; recenter with rehighlighting, but no messages
        (parameterize ((*ediff-verbose-p* #f))
          (ediff-recenter))))

    (define-command (ediff-restore-diff-in-merge-buffer . rest)
      ;; "Restore ARGth diff in the merge buffer. ARG is a prefix
      ;; argument. If nil, restore the current diff."
      (interactive (list (current-prefix-arg)))
      (ediff-restore-diff (and (pair? rest) (car rest))
                          (char->integer #\c)))

    ;; ASCII flags (`ediff-util.el:3503'-`:3552')
    (define (ediff-remove-flags-from-buffer buffer overlay)
      (ediff-with-current-buffer
          buffer
        (lambda ()
          (parameterize ((*inhibit-read-only* #t))
            (ediff-overlay-put overlay 'before-string #f)
            (ediff-overlay-put overlay 'after-string #f)))))

    (define (ediff-place-flags-in-buffer buf-type buffer ctl-buffer diff)
      (ediff-with-current-buffer
          buffer
        (lambda ()
          (ediff-place-flags-in-buffer1 buf-type ctl-buffer diff))))

    (define (ediff-place-flags-in-buffer1 buf-type ctl-buffer diff-no)
      (let* ((curr-overl (ediff-with-current-buffer
                             ctl-buffer
                           (lambda ()
                             (ediff-get-diff-overlay diff-no buf-type))))
             (before (ediff-get-diff-posn buf-type 'beg diff-no ctl-buffer))
             (after #f) (beg-of-line #f) (flag #f))

        ;; insert flag before the difference
        (goto-char before)
        (set! beg-of-line (bolp))

        (set! flag (ediff-with-current-buffer
                       ctl-buffer
                     (lambda ()
                       (if (eq? (ediff-highlighting-style) 'ascii)
                           (if beg-of-line
                               (*ediff-before-flag-bol*)
                               (*ediff-before-flag-mol*))
                           #f))))

        ;; insert the flag itself
        (ediff-overlay-put curr-overl 'before-string flag)

        ;; insert the flag after the difference; `after' must be set
        ;; here, after the before-flag was inserted
        (set! after (ediff-get-diff-posn buf-type 'end diff-no ctl-buffer))
        (goto-char after)
        (set! beg-of-line (bolp))

        (set! flag (ediff-with-current-buffer
                       ctl-buffer
                     (lambda ()
                       (if (eq? (ediff-highlighting-style) 'ascii)
                           (if beg-of-line
                               (*ediff-after-flag-eol*)
                               (*ediff-after-flag-mol*))
                           #f))))

        ;; insert the flag itself
        (ediff-overlay-put curr-overl 'after-string flag)))

    ;; Selection and highlighting

    (define (ediff-select-difference n)
      (if (and (ediff-buffer-live-p (ediff-buffer-A))
               (ediff-buffer-live-p (ediff-buffer-B))
               (ediff-valid-difference-p n))
          (begin
            (cond ((and (ediff-has-face-support-p) (ediff-use-faces))
                   (ediff-highlight-diff n))
                  ((eq? (ediff-highlighting-style) 'ascii)
                   (ediff-place-flags-in-buffer
                    'A (ediff-buffer-A) (ediff-control-buffer) n)
                   (ediff-place-flags-in-buffer
                    'B (ediff-buffer-B) (ediff-control-buffer) n)
                   (if (ediff-3way-job)
                       (ediff-place-flags-in-buffer
                        'C (ediff-buffer-C) (ediff-control-buffer) n))
                   (if (ediff-buffer-live-p (ediff-ancestor-buffer))
                       (ediff-place-flags-in-buffer
                        'Ancestor (ediff-ancestor-buffer)
                        (ediff-control-buffer) n))))

            (ediff-install-fine-diff-if-necessary n)
            ;; set current difference here so the hook will be able to
            ;; refer to it
            (set!ediff-current-difference n)
            (run-hooks ediff-select-hook))))

    ;; Unselect a difference by removing the ASCII flags in the buffers.
    (define (ediff-unselect-difference n)
      (if (ediff-valid-difference-p n)
          (begin
            (cond ((and (ediff-has-face-support-p) (ediff-use-faces))
                   (ediff-unhighlight-diff))
                  ((eq? (ediff-highlighting-style) 'ascii)
                   (ediff-remove-flags-from-buffer
                    (ediff-buffer-A)
                    (ediff-get-diff-overlay n 'A))
                   (ediff-remove-flags-from-buffer
                    (ediff-buffer-B)
                    (ediff-get-diff-overlay n 'B))
                   (if (ediff-3way-job)
                       (ediff-remove-flags-from-buffer
                        (ediff-buffer-C)
                        (ediff-get-diff-overlay n 'C)))
                   (if (ediff-buffer-live-p (ediff-ancestor-buffer))
                       (ediff-remove-flags-from-buffer
                        (ediff-ancestor-buffer)
                        (ediff-get-diff-overlay n 'Ancestor)))))

            ;; unhighlight fine diffs
            (ediff-set-fine-diff-properties (ediff-current-difference) #t)
            (run-hooks ediff-unselect-hook))))

    ;; Unselects prev diff and selects a new one, if FLAG has value
    ;; other than `select-only' or `unselect-only'. If FLAG is
    ;; `select-only', the next difference is selected, but the current
    ;; selection is not unselected. If FLAG is `unselect-only' then the
    ;; current selection is unselected, but the next one is not
    ;; selected. If NO-RECENTER is non-nil, don't recenter buffers after
    ;; selecting/unselecting.
    (define (ediff-unselect-and-select-difference n . rest)
      (let ((flag (and (pair? rest) (car rest)))
            (no-recenter (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        ;; Emacs `let'-binds the buffer-local `ediff-current-difference'
        ;; around the recentring and restores it afterwards; the slot is
        ;; not a parameter, so the save/set/restore is written out.
        (let ((saved-current (ediff-current-difference)))
          (set!ediff-current-difference n)
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (or no-recenter
                  (ediff-recenter 'no-rehighlight)))
            (lambda ()
              (set!ediff-current-difference saved-current))))
        (let ((control-buf (ediff-control-buffer)))
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (or (eq? flag 'select-only)
                  (ediff-unselect-difference (ediff-current-difference)))

              (or (eq? flag 'unselect-only)
                  (ediff-select-difference n))
              ;; need to set current diff here even though it is also
              ;; set in `ediff-select-difference' because that might not
              ;; be called if `unselect-only' is specified
              (set!ediff-current-difference n))
            (lambda ()
              (ediff-with-current-buffer
                  control-buf
                (lambda () (ediff-refresh-mode-lines))))))))


    ;; Highlighting (`ediff-util.el:2862'-`:3037')

    (define (ediff-highlight-diff-in-one-buffer n buf-type)
      (if (ediff-buffer-live-p (ediff-get-buffer buf-type))
          (let* ((buff (ediff-get-buffer buf-type))
                 (last (ediff-with-current-buffer
                           buff (lambda () (point-max))))
                 (begin (ediff-get-diff-posn buf-type 'beg n))
                 (end (ediff-get-diff-posn buf-type 'end n))
                 (xtra (if (equal? begin end) 1 0))
                 (end-hilit (min last (+ end xtra)))
                 (current-diff-overlay
                  (%ediff-current-diff-overlay-of buf-type)))
            (ediff-move-overlay current-diff-overlay begin end-hilit buff)
            (ediff-overlay-put current-diff-overlay 'ediff-diff-num n)

            ;; unhighlight the background overlay for diff n so it
            ;; won't interfere with the current diff overlay
            (ediff-set-overlay-face (ediff-get-diff-overlay n buf-type) #f))))

    (define (ediff-unhighlight-diff-in-one-buffer buf-type)
      (if (ediff-buffer-live-p (ediff-get-buffer buf-type))
          (let ((current-diff-overlay
                 (%ediff-current-diff-overlay-of buf-type))
                (overlay
                 (ediff-get-diff-overlay (ediff-current-difference) buf-type)))
            (ediff-move-overlay current-diff-overlay 1 1)

            ;; rehighlight the overlay in the background of the
            ;; current difference region
            (ediff-set-overlay-face
             overlay
             (if (and (ediff-has-face-support-p)
                      (ediff-use-faces)
                      (ediff-highlight-all-diffs))
                 (ediff-background-face buf-type
                                        (ediff-current-difference))
                 #f)))))

    (define (ediff-unhighlight-diffs-totally-in-one-buffer buf-type)
      (ediff-unselect-and-select-difference -1)
      (if (and (ediff-has-face-support-p) (ediff-use-faces))
          (let* ((inhibit-quit #t)
                 (current-diff-overlay
                  (%ediff-current-diff-overlay-of buf-type)))
            (ediff-paint-background-regions 'unhighlight)
            (if (overlayp current-diff-overlay)
                (delete-overlay current-diff-overlay))
            (%set-ediff-current-diff-overlay! buf-type #f))))

    (define (ediff-highlight-diff n)
      ;; "Put face on diff N. Invoked for X displays only."
      (ediff-highlight-diff-in-one-buffer n 'A)
      (ediff-highlight-diff-in-one-buffer n 'B)
      (ediff-highlight-diff-in-one-buffer n 'C)
      (ediff-highlight-diff-in-one-buffer n 'Ancestor))

    (define (ediff-unhighlight-diff)
      ;; "Remove overlays from buffers A, B, and C."
      (ediff-unhighlight-diff-in-one-buffer 'A)
      (ediff-unhighlight-diff-in-one-buffer 'B)
      (ediff-unhighlight-diff-in-one-buffer 'C)
      (ediff-unhighlight-diff-in-one-buffer 'Ancestor))

    ;; delete highlighting overlays, restore faces to their original form
    (define (ediff-unhighlight-diffs-totally)
      (ediff-unhighlight-diffs-totally-in-one-buffer 'A)
      (ediff-unhighlight-diffs-totally-in-one-buffer 'B)
      (ediff-unhighlight-diffs-totally-in-one-buffer 'C)
      (ediff-unhighlight-diffs-totally-in-one-buffer 'Ancestor))

    ;; Restore highlighting to what it should be according to
    ;; `ediff-use-faces', `ediff-highlighting-style', and
    ;; `ediff-highlight-all-diffs'.
    (define (ediff-restore-highlighting . rest)
      (let ((ctl-buf (and (pair? rest) (car rest))))
        (ediff-with-current-buffer
            (or ctl-buf (current-buffer))
          (lambda ()
            (if (and (ediff-has-face-support-p)
                     (ediff-use-faces)
                     (ediff-highlight-all-diffs))
                (ediff-paint-background-regions))
            (ediff-select-difference (ediff-current-difference))))))

    ;; Recentring (`ediff-util.el:721'-`:860')

    (define-command (ediff-recenter . rest)
      ;; "Bring the highlighted region of all buffers being compared
      ;; into view. Reestablish the default window display. If optional
      ;; NO-REHIGHLIGHT is non-nil, do not rehighlight buffers."
      (interactive '())
      (let ((no-rehighlight (and (pair? rest) (car rest))))
        (ediff-barf-if-not-control-buffer)
        ;; Emacs `let'-binds `buffer-read-only'; the tree's flag is a
        ;; slot, so the reset is `*inhibit-read-only*'.
        (parameterize ((*inhibit-read-only* #t))
          (if (and (ediff-buffer-live-p (ediff-buffer-A))
                   (ediff-buffer-live-p (ediff-buffer-B))
                   (or (not (ediff-3way-job))
                       (ediff-buffer-live-p (ediff-buffer-C)))
                   (or (not (ediff-merge-with-ancestor-job))
                       (ediff-buffer-live-p (ediff-ancestor-buffer))))
              (ediff-setup-windows
               (ediff-buffer-A) (ediff-buffer-B) (ediff-buffer-C)
               (ediff-control-buffer))
              (or (eq? (%ediff-this-command-name) 'ediff-quit)
                  (begin
                    (ding 1)
                    (message "%s" ediff-KILLED-VITAL-BUFFER)))))

        ;; set visibility range appropriate to this invocation of Ediff
        (ediff-visible-region)
        ;; raise
        (let ((this (%ediff-this-command-name))
              (last (%last-command-name)))
          (if (and (display-graphic-p)
                   (symbol? this)
                   (symbol? last)
                   ;; Either one of the display-changing commands ...
                   (or (memq this
                             '(ediff-recenter
                               ediff-dir-action ediff-registry-action
                               ediff-patch-action
                               ediff-toggle-wide-display
                               ediff-toggle-multiframe))
                       ;; Or one of the movement cmds and prev cmd was
                       ;; an Ediff cmd. This avoids raising frames
                       ;; unnecessarily.
                       (and (memq this
                                  '(ediff-next-difference
                                    ediff-previous-difference
                                    ediff-jump-to-difference
                                    ediff-jump-to-difference-at-point))
                            (not (string-match "^ediff-"
                                               (symbol->string last))))))
              (begin
                (if (window-live-p (ediff-window-A))
                    (raise-frame (window-frame (ediff-window-A))))
                (if (window-live-p (ediff-window-B))
                    (raise-frame (window-frame (ediff-window-B))))
                (if (window-live-p (ediff-window-C))
                    (raise-frame (window-frame (ediff-window-C)))))))

        (if (and (display-graphic-p)
                 (frame-live-p (ediff-control-frame))
                 (not (ediff-use-long-help-message))
                 (not (ediff-frame-iconified-p (ediff-control-frame))))
            (select-frame-set-input-focus (ediff-control-frame)))

        ;; Redisplay whatever buffers are showing, if there is a
        ;; selected difference
        (let ((control-frame (ediff-control-frame))
              (control-buf (ediff-control-buffer)))
          (if (and (ediff-buffer-live-p (ediff-buffer-A))
                   (ediff-buffer-live-p (ediff-buffer-B))
                   (or (not (ediff-3way-job))
                       (ediff-buffer-live-p (ediff-buffer-C))))
              (begin
                (or no-rehighlight
                    (ediff-select-difference (ediff-current-difference)))

                (save-current-buffer
                  (lambda () (ediff-recenter-one-window 'A)))
                (save-current-buffer
                  (lambda () (ediff-recenter-one-window 'B)))
                (if (ediff-3way-job)
                    (save-current-buffer
                      (lambda () (ediff-recenter-one-window 'C))))

                (ediff-with-current-buffer
                    control-buf
                  (lambda ()
                    (ediff-recenter-ancestor) ; check if ancestor is alive

                    (if (and (ediff-multiframe-setup-p)
                             (not (ediff-use-long-help-message))
                             (not (ediff-frame-iconified-p
                                   (ediff-control-frame))))
                        ;; never grab mouse on quit in this place
                        (ediff-reset-mouse
                         control-frame
                         (eq? (%ediff-this-command-name) 'ediff-quit)))))))

          (or no-rehighlight
              (ediff-restore-highlighting))
          (ediff-with-current-buffer
              control-buf
            (lambda () (ediff-refresh-mode-lines))))))

    ;; this function does not change current window
    (define (ediff-recenter-one-window buf-type)
      (if (ediff-valid-difference-p)
          ;; context must be saved before switching to windows A/B/C
          (let* ((shift (ediff-overlay-start
                         (ediff-get-value-according-to-buffer-type
                          buf-type (ediff-narrow-bounds))))
                 (job-name (ediff-job-name))
                 (control-buf (ediff-control-buffer))
                 (window (%ediff-window-of buf-type)))

            (when (and window (ediff-windows-job))
              (set-window-start! window shift))
            (when window
              (with-selected-window
                  window
                (deactivate-mark)
                (ediff-position-region
                 (ediff-get-diff-posn buf-type 'beg #f control-buf)
                 (ediff-get-diff-posn buf-type 'end #f control-buf)
                 (ediff-get-diff-posn buf-type 'beg #f control-buf)
                 job-name))))))

    (define (ediff-recenter-ancestor)
      ;; do half-hearted job by recentering the ancestor buffer, if it
      ;; is alive and visible.
      (if (and (ediff-buffer-live-p (ediff-ancestor-buffer))
               (ediff-valid-difference-p))
          (let ((window (ediff-get-visible-buffer-window
                         (ediff-ancestor-buffer)))
                (job-name (ediff-job-name))
                (ctl-buf (ediff-control-buffer)))
            (ediff-with-current-buffer
                (ediff-ancestor-buffer)
              (lambda ()
                (goto-char (ediff-get-diff-posn 'Ancestor 'beg #f ctl-buf))
                (when (window-live-p window)
                  (with-selected-window
                      window
                    (ediff-position-region
                     (ediff-get-diff-posn 'Ancestor 'beg #f ctl-buf)
                     (ediff-get-diff-posn 'Ancestor 'end #f ctl-buf)
                     (ediff-get-diff-posn 'Ancestor 'beg #f ctl-buf)
                     job-name))))))))


    (define-syntax ediff-defvar-local
      ;; "(symbol value &optional doc)", Emacs's macro at `ediff-init.el:64'.
      ;; Each library that uses it repeats it.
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

    ;;================================================================
    ;; Tranche 3: the control buffer - `ediff-mode', its keymap and
    ;; `ediff-setup-control-buffer' (`ediff-util.el:51'-`:570')
    ;;================================================================

    (ediff-defvar-local ediff-select-control-window-on-setup #t)
    (ediff-defvar-local ediff-mode-map #f
      "Local keymap used in Ediff mode.")
    (ediff-defvar-local ediff-command-begin-time 0)

    (define (%ediff-window-token w)
      ;; Emacs's `%S' of a window in the saved-config string; a record
      ;; cannot be printed here without the record printer, and the
      ;; string only has to change when the arrangement does.
      (if w (number->string (object-address w)) "-"))

    (define (ediff-mode)
      ;; "Ediff mode controls all operations in a single Ediff session."
      ;; (The docstring's command list is in Emacs's.) The C's comment
      ;; on `run-hooks' is kept: the control buffer is read-only and is
      ;; not supposed to be modified by minor modes, so `run-mode-hooks'
      ;; adds nothing over `run-hooks'.
      (kill-all-local-variables)
      (set!major-mode 'ediff-mode)
      (set!mode-name "Ediff")
      (run-hooks ediff-mode-hook))

    (define (ediff-set-keys)
      ;; "Set up Ediff keymap, if necessary."
      (if (not (ediff-mode-map))
          (ediff-setup-keymap))
      (use-local-map (ediff-mode-map)))

    (define-command (ediff-reload-keymap)
      ;; "Reload Ediff keymap. For debugging only."
      (interactive '())
      (set!ediff-mode-map #f)
      (ediff-set-keys))

    (define (ediff-setup-keymap)
      ;; "Set up the keymap used in the control buffer of Ediff."
      ;;
      ;; **Every binding is the command's SYMBOL**, as Emacs's `#'name`
      ;; is; the command loop resolves a symbol through the command
      ;; table (the tree's obarray), and several of these commands are
      ;; defined later in this file.
      (set!ediff-mode-map (make-sparse-keymap))
      (suppress-keymap (ediff-mode-map))

      (define-key (ediff-mode-map) (vector 'mouse-2)
        'ediff-help-for-quick-help)
      (define-key (ediff-mode-map) "\r" 'ediff-help-for-quick-help)

      (define-key (ediff-mode-map) "p" 'ediff-previous-difference)
      (define-key (ediff-mode-map) "\x7f;" 'ediff-previous-difference)
      (define-key (ediff-mode-map) (vector 'delete)
        'ediff-previous-difference)
      (define-key (ediff-mode-map) "\x08"
        (if (ediff-no-emacs-help-in-control-buffer)
            'ediff-previous-difference #f))
      (define-key (ediff-mode-map) (vector 'backspace)
        'ediff-previous-difference)
      (define-key (ediff-mode-map) (kbd "S-SPC")
        'ediff-previous-difference)
      (define-key (ediff-mode-map) "n" 'ediff-next-difference)
      (define-key (ediff-mode-map) "SPC" 'ediff-next-difference)
      (define-key (ediff-mode-map) "j" 'ediff-jump-to-difference)
      (define-key (ediff-mode-map) "g" #f)
      (define-key (ediff-mode-map) "ga" 'ediff-jump-to-difference-at-point)
      (define-key (ediff-mode-map) "gb" 'ediff-jump-to-difference-at-point)
      (define-key (ediff-mode-map) "q" 'ediff-quit)
      (define-key (ediff-mode-map) "D" 'ediff-show-diff-output)
      (define-key (ediff-mode-map) "z" 'ediff-suspend)
      (define-key (ediff-mode-map) "\f" 'ediff-recenter)
      (define-key (ediff-mode-map) "|" 'ediff-toggle-split)
      (define-key (ediff-mode-map) "h" 'ediff-toggle-hilit)
      (or (ediff-word-mode)
          (define-key (ediff-mode-map) "@" 'ediff-toggle-autorefine))
      (if (ediff-narrow-job)
          (define-key (ediff-mode-map) "%" 'ediff-toggle-narrow-region))
      (define-key (ediff-mode-map) "~" 'ediff-swap-buffers)
      (define-key (ediff-mode-map) "v" 'ediff-scroll-vertically)
      (define-key (ediff-mode-map) "\x16;" 'ediff-scroll-vertically)
      (define-key (ediff-mode-map) "^" 'ediff-scroll-vertically)
      (define-key (ediff-mode-map) (kbd "M-v") 'ediff-scroll-vertically)
      (define-key (ediff-mode-map) "V" 'ediff-scroll-vertically)
      (define-key (ediff-mode-map) "<" 'ediff-scroll-horizontally)
      (define-key (ediff-mode-map) ">" 'ediff-scroll-horizontally)
      (define-key (ediff-mode-map) "i" 'ediff-status-info)
      (define-key (ediff-mode-map) "E" 'ediff-documentation)
      (define-key (ediff-mode-map) "?" 'ediff-toggle-help)
      (define-key (ediff-mode-map) "!" 'ediff-update-diffs)
      (define-key (ediff-mode-map) "M"
        'ediff-show-current-session-meta-buffer)
      (define-key (ediff-mode-map) "R" 'ediff-show-registry)
      (or (ediff-word-mode)
          (define-key (ediff-mode-map) "*" 'ediff-make-or-kill-fine-diffs))
      (define-key (ediff-mode-map) "a" #f)
      (define-key (ediff-mode-map) "b" #f)
      (define-key (ediff-mode-map) "r" #f)
      (cond ((ediff-merge-job)
             ;; Will barf if no ancestor
             (define-key (ediff-mode-map) "/" 'ediff-toggle-show-ancestor)
             ;; In merging, we allow only A->C and B->C copying.
             (define-key (ediff-mode-map) "a" 'ediff-copy-A-to-C)
             (define-key (ediff-mode-map) "b" 'ediff-copy-B-to-C)
             (define-key (ediff-mode-map) "r"
               'ediff-restore-diff-in-merge-buffer)
             (define-key (ediff-mode-map) "s" 'ediff-shrink-window-C)
             (define-key (ediff-mode-map) "+" 'ediff-combine-diffs)
             (define-key (ediff-mode-map) "$" #f)
             (define-key (ediff-mode-map) "$$"
               'ediff-toggle-show-clashes-only)
             (define-key (ediff-mode-map) "$*"
               'ediff-toggle-skip-changed-regions)
             (define-key (ediff-mode-map) "&" 'ediff-re-merge))
            ((ediff-3way-comparison-job)
             (define-key (ediff-mode-map) "ab" 'ediff-copy-A-to-B)
             (define-key (ediff-mode-map) "ba" 'ediff-copy-B-to-A)
             (define-key (ediff-mode-map) "ac" 'ediff-copy-A-to-C)
             (define-key (ediff-mode-map) "bc" 'ediff-copy-B-to-C)
             (define-key (ediff-mode-map) "c" #f)
             (define-key (ediff-mode-map) "ca" 'ediff-copy-C-to-A)
             (define-key (ediff-mode-map) "cb" 'ediff-copy-C-to-B)
             (define-key (ediff-mode-map) "ra" 'ediff-restore-diff)
             (define-key (ediff-mode-map) "rb" 'ediff-restore-diff)
             (define-key (ediff-mode-map) "rc" 'ediff-restore-diff)
             (define-key (ediff-mode-map) "C" 'ediff-toggle-read-only))
            (else                   ; 2-way comparison
             (define-key (ediff-mode-map) "a" 'ediff-copy-A-to-B)
             (define-key (ediff-mode-map) "b" 'ediff-copy-B-to-A)
             (define-key (ediff-mode-map) "ra" 'ediff-restore-diff)
             (define-key (ediff-mode-map) "rb" 'ediff-restore-diff)))
      (define-key (ediff-mode-map) "G" 'ediff-submit-report)
      (define-key (ediff-mode-map) "#" #f)
      (define-key (ediff-mode-map) "#h" 'ediff-toggle-regexp-match)
      (define-key (ediff-mode-map) "#f" 'ediff-toggle-regexp-match)
      (define-key (ediff-mode-map) "#c" 'ediff-toggle-ignore-case)
      (or (ediff-word-mode)
          (define-key (ediff-mode-map) "##" 'ediff-toggle-skip-similar))
      (define-key (ediff-mode-map) "o" #f)
      (define-key (ediff-mode-map) "A" 'ediff-toggle-read-only)
      (define-key (ediff-mode-map) "B" 'ediff-toggle-read-only)
      (define-key (ediff-mode-map) "w" #f)
      (define-key (ediff-mode-map) "wa" 'ediff-save-buffer)
      (define-key (ediff-mode-map) "wb" 'ediff-save-buffer)
      (define-key (ediff-mode-map) "wd" 'ediff-save-buffer)
      (define-key (ediff-mode-map) "=" 'ediff-inferior-compare-regions)
      (if (ediff-3way-job)
          (begin
            (define-key (ediff-mode-map) "wc" 'ediff-save-buffer)
            (define-key (ediff-mode-map) "gc"
              'ediff-jump-to-difference-at-point)))

      (define-key (ediff-mode-map) "m" 'ediff-toggle-wide-display)

      ;; The C then `(fset 'ediff-mode-map ediff-mode-map)' so the map
      ;; can be referenced indirectly; there is no obarray here and the
      ;; buffer-local slot is the map's home.
      (run-hooks ediff-keymap-setup-hook))

    (define (ediff-setup-control-buffer ctl-buf)
      ;; "Set up window for control buffer CTL-BUF."
      (if (window-dedicated-p (selected-window))
          (set-buffer ctl-buf) ; we are in control frame but just in case
          (switch-to-buffer ctl-buf))
      (let ((window-min-height 2))
        (erase-buffer)
        (ediff-set-help-message)
        (insert (ediff-help-message))
        ;; With the fix for Bug#49277 ... the form below emulates Emacs
        ;; 27 (the `ceiling' mimics `split-window' giving the lower
        ;; window the residue line).
        (when (and (window-combined-p)
                   (pos-visible-in-window-p (point-min)))
          (fit-window-to-buffer
           #f (inexact->exact
               (ceiling (/ (window-total-height (frame-root-window)) 2.0)))))
        (or (ediff-multiframe-setup-p)
            (ediff-indent-help-message))
        (ediff-set-help-overlays)

        (set-buffer-modified-p #f)
        (ediff-refresh-mode-lines)
        (set!ediff-control-window (selected-window))
        (set!ediff-window-config-saved
         (concat (%ediff-window-token (ediff-control-window))
                 (%ediff-window-token (ediff-window-A))
                 (%ediff-window-token (ediff-window-B))
                 (%ediff-window-token (ediff-window-C))
                 (%ediff-window-token (ediff-window-Ancestor))
                 (%ediff-window-token (ediff-split-window-function))
                 (if (ediff-multiframe-setup-p) "t" "-")
                 (if (ediff-wide-display-p) "t" "-")))

        (set-window-dedicated-p (selected-window) #t)
        (goto-char (point-min))
        (skip-chars-forward (ediff-whitespace))))


    ;;================================================================
    ;; Tranche 4: the setup - `ediff-save-variables' and the protected
    ;; variables, the verify pair, `ediff-setup',
    ;; `ediff-arrange-autosave-in-merge-jobs' and
    ;; `ediff-make-current-diff-overlay' (`ediff-util.el:244'-`:593',
    ;; `:3132'-`:3190', `:3669', `:3914', `:3933'-`:3995')
    ;;================================================================

    ;; Emacs reaches a variable by its symbol. Here a buffer-local is an
    ;; accessor pair and a defcustom is a parameter, so the symbols this
    ;; file must read and write go through a small registry; anything
    ;; not registered is a buffer slot, which is what most of them are.
    (define *ediff-variable-table* (make-hash-table))

    (define (ediff-register-variable! symbol getter setter)
      (hashq-set! *ediff-variable-table* symbol (cons getter setter)))

    (define (%ediff-symbol-value symbol)
      (let ((cell (hashq-ref *ediff-variable-table* symbol)))
        (if cell
            ((car cell))
            (buffer-local-value (current-buffer) symbol #f))))

    (define (%ediff-set-symbol-value! symbol value)
      (let ((cell (hashq-ref *ediff-variable-table* symbol)))
        (if cell
            ((cdr cell) value)
            (set-buffer-local-value! (current-buffer) symbol value))))

    ;; `mode-line-format' is the only member of `ediff-protected-variables'
    ;; (`ediff-init.el:641'), and it is a buffer-local accessor pair in
    ;; xdisp; `ediff-split-window-function' is a defcustom the regions
    ;; commands pass through `setup-parameters'.
    (ediff-register-variable! 'mode-line-format
                              mode-line-format
                              (lambda (v) (set!mode-line-format v)))
    (ediff-register-variable! 'ediff-split-window-function
                              ediff-split-window-function
                              (lambda (v) (ediff-split-window-function v)))

    ;; VARS must be a list of symbols. `ediff-save-variables' returns an
    ;; association list: ((var . val) ...)
    (define (ediff-save-variables vars)
      (mapcar (lambda (v) (cons v (%ediff-symbol-value v))) vars))

    ;; VARS is a list of variable symbols.
    (define (ediff-restore-variables vars assoc-list)
      (while-e (pair? vars)
        (%ediff-set-symbol-value! (car vars)
                                  (cdr (assq (car vars) assoc-list)))
        (set! vars (cdr vars))))

    ;; must execute in control buf
    (define (ediff-save-protected-variables)
      (set!ediff-buffer-values-orig-A
       (ediff-with-current-buffer
           (ediff-buffer-A)
         (lambda () (ediff-save-variables ediff-protected-variables))))
      (set!ediff-buffer-values-orig-B
       (ediff-with-current-buffer
           (ediff-buffer-B)
         (lambda () (ediff-save-variables ediff-protected-variables))))
      (if (ediff-3way-comparison-job)
          (set!ediff-buffer-values-orig-C
           (ediff-with-current-buffer
               (ediff-buffer-C)
             (lambda () (ediff-save-variables ediff-protected-variables)))))
      (if (ediff-buffer-live-p (ediff-ancestor-buffer))
          (set!ediff-buffer-values-orig-Ancestor
           (ediff-with-current-buffer
               (ediff-ancestor-buffer)
             (lambda ()
               (ediff-save-variables ediff-protected-variables))))))

    ;; must execute in control buf
    (define (ediff-restore-protected-variables)
      (let ((values-A (ediff-buffer-values-orig-A))
            (values-B (ediff-buffer-values-orig-B))
            (values-C (ediff-buffer-values-orig-C))
            (values-Ancestor (ediff-buffer-values-orig-Ancestor)))
        (ediff-with-current-buffer
            (ediff-buffer-A)
          (lambda ()
            (ediff-restore-variables ediff-protected-variables values-A)))
        (ediff-with-current-buffer
            (ediff-buffer-B)
          (lambda ()
            (ediff-restore-variables ediff-protected-variables values-B)))
        (if (ediff-3way-comparison-job)
            (ediff-with-current-buffer
                (ediff-buffer-C)
              (lambda ()
                (ediff-restore-variables ediff-protected-variables
                                         values-C))))
        (if (ediff-buffer-live-p (ediff-ancestor-buffer))
            (ediff-with-current-buffer
                (ediff-ancestor-buffer)
              (lambda ()
                (ediff-restore-variables ediff-protected-variables
                                         values-Ancestor))))))

    ;; save BUFFER in FILE. used in hooks.
    (define (ediff-save-buffer-in-file buffer file)
      (ediff-with-current-buffer
          buffer
        (lambda () (write-file file #f))))

    (define (ediff-choose-syntax-table)
      (set!ediff-syntax-table
       (ediff-with-current-buffer
           (ediff-buffer-A)
         (lambda ()
           (if (memq (major-mode) '(fundamental-mode text-mode))
               #f
               (syntax-table)))))
      (if (not (ediff-syntax-table))
          (set!ediff-syntax-table
           (ediff-with-current-buffer
               (ediff-buffer-B)
             (lambda () (syntax-table))))))

    (define (ediff-delete-temp-files)
      (if (and (string? (ediff-temp-file-A))
               (file-exists-p (ediff-temp-file-A)))
          (delete-file (ediff-temp-file-A)))
      (if (and (string? (ediff-temp-file-B))
               (file-exists-p (ediff-temp-file-B)))
          (delete-file (ediff-temp-file-B)))
      (if (and (string? (ediff-temp-file-C))
               (file-exists-p (ediff-temp-file-C)))
          (delete-file (ediff-temp-file-C))))

    (define (ediff--delete-temp-files-on-kill-emacs)
      ;; "Delete the temp-files associated with the ediff buffers."
      ;; The C binds `inhibit-interaction'; there is no interaction to
      ;; inhibit here, and `ignore-errors' is the C's guard.
      (dolist (b ediff-session-registry)
        (ignore-errors
          (ediff-with-current-buffer
              b
            (lambda () (ediff-delete-temp-files))))))

    (define (ediff-verify-file-buffer . rest)
      (let ((file-magic (and (pair? rest) (car rest))))
        ;; First check if the file has been modified since the buffer
        ;; visited it.
        (if (verify-visited-file-modtime (current-buffer))
            (if (buffer-modified-p)
                ;; If buffer is not obsolete and is modified, offer to save
                (if (yes-or-no-p
                     (format "Buffer %s has been modified.  Save it in file %s?"
                             (buffer-name) (buffer-file-name)))
                    (guard (ex (else
                                (ding)
                                (message "Couldn't save %s"
                                         (buffer-file-name))))
                      (save-buffer))
                    (user-error "Buffer is out of sync for file %s"
                                (buffer-file-name)))
                ;; If buffer is not obsolete and is not modified, do nothing
                #f)
            ;; If buffer is obsolete, offer to revert
            (if (yes-or-no-p
                 (format "File %s was modified since visited by buffer %s.  REVERT file %s? "
                         (buffer-file-name) (buffer-name)
                         (buffer-file-name)))
                (begin
                  (if file-magic        ;FIXME: Why?
                      (erase-buffer))
                  (revert-buffer #t #t))
                (user-error "Buffer out of sync for file %s"
                            (buffer-file-name))))))

    ;; if there is another buffer visiting the file of the merge buffer,
    ;; offer to save and delete the buffer; else bark
    (define (ediff-verify-file-merge-buffer file)
      (let ((buff (if (string? file) (find-buffer-visiting file)))
            (warn-message #f))
        (or (not buff)
            (begin
              (set! warn-message
                    (format "Buffer %s is visiting %s. Save and kill the buffer? "
                            (buffer-name buff) file))
              (with-output-to-temp-buffer
                  (ediff-msg-buffer)
                (princ "\n\n")
                (princ warn-message)
                (princ "\n\n"))
              (if (y-or-n-p (message "%s" warn-message))
                  (ediff-with-current-buffer
                      buff
                    (lambda ()
                      (save-buffer)
                      (kill-buffer (current-buffer))))
                  (error "Too dangerous to merge versions of a file visited by another buffer"))))))

    ;; This executes in control buffer and sets auto-save, visited file
    ;; name, etc, in the merge buffer.
    (define (ediff-arrange-autosave-in-merge-jobs merge-buffer-file)
      (if (not (ediff-merge-job))
          #f
          (begin
            (if (string? merge-buffer-file)
                (begin
                  (ediff-autostore-merges #t)
                  (set!ediff-merge-store-file merge-buffer-file)))
            (if (string? (ediff-merge-store-file))
                (begin
                  ;; save before leaving ctl buffer
                  (ediff-verify-file-merge-buffer (ediff-merge-store-file))
                  (set! merge-buffer-file (ediff-merge-store-file))
                  (ediff-with-current-buffer
                      (ediff-buffer-C)
                    (lambda ()
                      (set-visited-file-name merge-buffer-file)))))
            (ediff-with-current-buffer
                (ediff-buffer-C)
              (lambda ()
                (set-buffer-local-value! (current-buffer) 'buffer-offer-save #t)
                ;; The C also turns Auto-Save mode on when
                ;; `make-backup-files' is set; auto-save is not ported
                ;; here (a named gap), so there is nothing to turn on.
                #f)))))

    (define (%ediff-wide-bounds-overlay buf-type)
      ;; The C builds each bound from the quoted forms `(point-min)' and
      ;; `(point-max)' evaluated *inside* `ediff-make-bullet-proof-overlay',
      ;; which first tests that the buffer is live; a two-way job has no
      ;; buffer C. Evaluate them only for a live buffer.
      (let ((buf (ediff-get-buffer buf-type)))
        (ediff-make-bullet-proof-overlay
         (if (ediff-buffer-live-p buf)
             (ediff-with-current-buffer buf (lambda () (point-min)))
             #f)
         (if (ediff-buffer-live-p buf)
             (ediff-with-current-buffer buf (lambda () (point-max)))
             #f)
         buf)))

    (define (ediff-make-current-diff-overlay type)
      (if (ediff-has-face-support-p)
          (let ((buffer (ediff-get-buffer type))
                (face (ediff-get-symbol-from-alist
                       type ediff-current-diff-face-alist)))
            (%set-ediff-current-diff-overlay!
             type
             (ediff-make-bullet-proof-overlay (point-max) (point-max) buffer))
            (ediff-set-overlay-face
             (%ediff-current-diff-overlay-of type)
             face)
            (ediff-overlay-put (%ediff-current-diff-overlay-of type)
                               'ediff (ediff-control-buffer)))
          #f))

    ;; Common startup entry for all Ediff functions. It now returns the
    ;; control buffer so other functions can do post-processing.
    ;; SETUP-PARAMETERS is a list of the form ((param . val) ...).
    (define (ediff-setup buffer-A file-A buffer-B file-B buffer-C file-C
                         startup-hooks setup-parameters . rest)
      (let ((merge-buffer-file (and (pair? rest) (car rest))))
        (run-hooks ediff-before-setup-hook)
        ;; `convert-standard-filename' puts file names in the form
        ;; appropriate for the OS at hand.
        (set! file-A (convert-standard-filename (expand-file-name file-A)))
        (set! file-B (convert-standard-filename (expand-file-name file-B)))
        (if (string? file-C)
            (set! file-C
                  (convert-standard-filename (expand-file-name file-C))))
        (if (string? merge-buffer-file)
            (begin
              (set! merge-buffer-file
                    (convert-standard-filename
                     (expand-file-name merge-buffer-file)))
              ;; check the directory exists
              (or (file-exists-p (file-name-directory merge-buffer-file))
                  (error "Directory %s given as place to save the merge doesn't exist"
                         (ediff-abbreviate-file-name
                          (file-name-directory merge-buffer-file))))
              (if (and (file-exists-p merge-buffer-file)
                       (file-directory-p merge-buffer-file))
                  (error "The merge buffer file %s must not be a directory"
                         (ediff-abbreviate-file-name merge-buffer-file)))))
        (let* ((control-buffer-name
                (ediff-unique-buffer-name "*Ediff Control Panel" "*"))
               (control-buffer
                (ediff-with-current-buffer
                    buffer-A
                  (lambda () (get-buffer-create control-buffer-name)))))
          (ediff-with-current-buffer
              control-buffer
            (lambda ()
              (ediff-mode)

              ;; The C makes seven options buffer-local here. This
              ;; tree's options are parameters (ediff-wind's header names
              ;; the departure), so the `make-local-variable' calls are
              ;; not carried.

              ;; unwrap setup parameters passed as argument
              (while-e (pair? setup-parameters)
                (%ediff-set-symbol-value! (car (car setup-parameters))
                                          (cdr (car setup-parameters)))
                (set! setup-parameters (cdr setup-parameters)))

              ;; set variables classifying the current ediff job; must
              ;; come AFTER setup-parameters
              (set!ediff-3way-comparison-job-value (ediff-3way-comparison-job))
              (set!ediff-merge-job-value (ediff-merge-job))
              (set!ediff-merge-with-ancestor-job-value
               (ediff-merge-with-ancestor-job))
              (set!ediff-3way-job-value (ediff-3way-job))
              (set!ediff-diff3-job-value (ediff-diff3-job))
              (set!ediff-narrow-job-value (ediff-narrow-job))
              (set!ediff-windows-job-value (ediff-windows-job))
              (set!ediff-word-mode-job-value (ediff-word-mode-job))

              ;; Don't delete variants in case of ediff-buffer-* jobs
              ;; without asking. This is because one may lose work.
              (if (string-match "buffer" (symbol->string (ediff-job-name)))
                  (ediff-keep-variants #t))

              ;; adjust for merge jobs
              (if (ediff-merge-job)
                  (let ((buf
                         ;; If default variant is `combined', the right
                         ;; stuff is inserted by `ediff-do-merge'.
                         (if (eq? (ediff-default-variant) 'default-B)
                             buffer-B
                             buffer-A)))
                    (ediff-merge-split-window-function
                     (ediff-split-window-function))
                    ;; remember the ancestor buffer, if any
                    (set!ediff-ancestor-buffer buffer-C)
                    (set! buffer-C
                          (get-buffer-create
                           (ediff-unique-buffer-name "*ediff-merge" "*")))
                    (ediff-with-current-buffer
                        buffer-C
                      (lambda ()
                        (insert-buffer-substring buf)
                        (goto-char (point-min))
                        (call-interactively
                         (ediff-with-current-buffer
                             buf
                           (lambda () (major-mode))))
                        (widen) ; merge buffer is always widened
                        (add-hook *write-file-functions*
                                  ediff-set-merge-mode #f #t)))))
              (set!buffer-read-only (current-buffer) #f)
              (set!ediff-buffer-A buffer-A)
              (set!ediff-buffer-B buffer-B)
              (set!ediff-buffer-C buffer-C)
              (set!ediff-control-buffer control-buffer)

              (ediff-choose-syntax-table)

              (set!ediff-control-buffer-suffix
                   (if (string-match "<[0-9]*>" control-buffer-name)
                       (substring control-buffer-name
                                  (match-beginning 0) (match-end 0))
                       ""))
              (set!ediff-control-buffer-number
                   (max
                    0
                    (-
                     (string-to-number
                      (substring
                       (ediff-control-buffer-suffix)
                       (or
                        (string-match "[0-9]+" (ediff-control-buffer-suffix))
                        0)))
                     1)))

              (set!ediff-error-buffer
                   (get-buffer-create
                    (ediff-unique-buffer-name "*ediff-errors" "*")))

              (ediff-with-current-buffer
                  (ediff-error-buffer)
                (lambda ()
                  (buffer-disable-undo)))

              (ediff-with-current-buffer
                  buffer-A
                (lambda () (ediff-strip-mode-line-format)))
              (ediff-with-current-buffer
                  buffer-B
                (lambda () (ediff-strip-mode-line-format)))
              (if (ediff-3way-job)
                  (ediff-with-current-buffer
                      buffer-C
                    (lambda () (ediff-strip-mode-line-format))))
              (if (ediff-buffer-live-p (ediff-ancestor-buffer))
                  (ediff-with-current-buffer
                      (ediff-ancestor-buffer)
                    (lambda () (ediff-strip-mode-line-format))))

              ;; save variables to be restored on exit
              (ediff-save-protected-variables)

              ;; `ediff-setup-diff-regions-function' must be set after
              ;; setup parameters are processed.
              (set!ediff-setup-diff-regions-function
               (if (ediff-diff3-job)
                   ediff-setup-diff-regions3
                   ediff-setup-diff-regions))

              (set!ediff-wide-bounds
                   (list
                    (%ediff-wide-bounds-overlay 'A)
                    (%ediff-wide-bounds-overlay 'B)
                    (%ediff-wide-bounds-overlay 'C)))

              ;; This has effect only on ediff-windows/regions. In all
              ;; other cases, `ediff-visible-region' sets visibility
              ;; bounds to `ediff-wide-bounds'.
              (if (ediff-start-narrowed)
                  (set!ediff-visible-bounds (ediff-narrow-bounds))
                  (set!ediff-visible-bounds (ediff-wide-bounds)))

              (ediff-set-keys) ; comes after parameter setup

              ;; set up ediff-narrow-bounds, if not set
              (or (ediff-narrow-bounds)
                  (set!ediff-narrow-bounds (ediff-wide-bounds)))

              ;; All these must be inside `ediff-with-current-buffer'
              ;; control-buffer, since these vars are local to it.
              (ediff-with-current-buffer
                  (ediff-buffer-A)
                (lambda ()
                  (run-hooks ediff-prepare-buffer-hook)
                  (if (ediff-with-current-buffer
                            control-buffer
                          (lambda () (ediff-merge-job)))
                      (set!buffer-read-only (current-buffer) #t))
                  (or (memq control-buffer
                            (or (ediff-this-buffer-ediff-sessions) '()))
                      (set!ediff-this-buffer-ediff-sessions
                       (cons control-buffer
                             (or (ediff-this-buffer-ediff-sessions) '()))))
                  (if (ediff-make-buffers-readonly-at-startup)
                      (set!buffer-read-only (current-buffer) #t))))

              (ediff-with-current-buffer
                  (ediff-buffer-B)
                (lambda ()
                  (run-hooks ediff-prepare-buffer-hook)
                  (if (ediff-with-current-buffer
                            control-buffer
                          (lambda () (ediff-merge-job)))
                      (set!buffer-read-only (current-buffer) #t))
                  (or (memq control-buffer
                            (or (ediff-this-buffer-ediff-sessions) '()))
                      (set!ediff-this-buffer-ediff-sessions
                       (cons control-buffer
                             (or (ediff-this-buffer-ediff-sessions) '()))))
                  (if (ediff-make-buffers-readonly-at-startup)
                      (set!buffer-read-only (current-buffer) #t))))

              (if (ediff-3way-job)
                  (ediff-with-current-buffer
                      (ediff-buffer-C)
                    (lambda ()
                      ;; the merge buffer should never be narrowed
                      (if (ediff-with-current-buffer
                              control-buffer
                            (lambda () (ediff-merge-job)))
                          (widen))
                      (run-hooks ediff-prepare-buffer-hook)
                      (or (memq control-buffer
                                (or (ediff-this-buffer-ediff-sessions) '()))
                          (set!ediff-this-buffer-ediff-sessions
                           (cons control-buffer
                                 (or (ediff-this-buffer-ediff-sessions) '()))))
                      (if (ediff-make-buffers-readonly-at-startup)
                          (set!buffer-read-only (current-buffer) #t)
                          (set!buffer-read-only (current-buffer) #f)))))

              (if (ediff-buffer-live-p (ediff-ancestor-buffer))
                  (ediff-with-current-buffer
                      (ediff-ancestor-buffer)
                    (lambda ()
                      (set!buffer-read-only (current-buffer) #t)
                      (run-hooks ediff-prepare-buffer-hook)
                      (or (memq control-buffer
                                (or (ediff-this-buffer-ediff-sessions) '()))
                          (set!ediff-this-buffer-ediff-sessions
                           (cons control-buffer
                                 (or (ediff-this-buffer-ediff-sessions) '())))))))

              ;; must be after setting up `ediff-narrow-bounds' AND after
              ;; nuking selective display
              ((ediff-setup-diff-regions-function) file-A file-B file-C)
              (set!ediff-number-of-differences
                   (%length (ediff-difference-vector-A)))
              (set!ediff-current-difference -1)

              (ediff-make-current-diff-overlay 'A)
              (ediff-make-current-diff-overlay 'B)
              (if (ediff-3way-job)
                  (ediff-make-current-diff-overlay 'C))
              (if (ediff-merge-with-ancestor-job)
                  (ediff-make-current-diff-overlay 'Ancestor))

              (ediff-setup-windows (ediff-buffer-A) (ediff-buffer-B)
                                   (ediff-buffer-C) control-buffer)

              (let ((shift-A (ediff-overlay-start
                              (ediff-get-value-according-to-buffer-type
                               'A (ediff-narrow-bounds))))
                    (shift-B (ediff-overlay-start
                              (ediff-get-value-according-to-buffer-type
                               'B (ediff-narrow-bounds))))
                    (shift-C (ediff-overlay-start
                              (ediff-get-value-according-to-buffer-type
                               'C (ediff-narrow-bounds)))))
                ;; position point in buf A
                (when (window-live-p (ediff-window-A))
                  (with-selected-window
                      (ediff-window-A)
                    (goto-char shift-A)))
                ;; position point in buf B
                (when (window-live-p (ediff-window-B))
                  (with-selected-window
                      (ediff-window-B)
                    (goto-char shift-B)))
                (if (and (ediff-3way-job) (window-live-p (ediff-window-C)))
                    (with-selected-window
                        (ediff-window-C)
                      (goto-char shift-C))))

              (when (and (ediff-select-control-window-on-setup)
                         (window-live-p (ediff-control-window)))
                (select-window (ediff-control-window)))
              (ediff-visible-region)

              (mapc (lambda (f) (f)) startup-hooks)
              (ediff-arrange-autosave-in-merge-jobs merge-buffer-file)

              (ediff-refresh-mode-lines)
              (set!buffer-read-only (current-buffer) #t)
              (set!ediff-session-registry
                   (cons control-buffer ediff-session-registry))
              (ediff-update-registry)
              (if (ediff-buffer-live-p (ediff-meta-buffer))
                  (ediff-update-meta-buffer
                   (ediff-meta-buffer) #f (ediff-meta-session-number)))
              (add-hook *kill-emacs-hook*
                        ediff--delete-temp-files-on-kill-emacs)
              (run-hooks ediff-startup-hook))) ; eval in control-buffer
          control-buffer)))

    ;; Toggles (`ediff-util.el:861'-`:1414')

    (define-command (ediff-toggle-split)
      ;; "Toggle vertical/horizontal window split.
      ;; Does nothing if file-A and file-B are in different frames."
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (let* ((wind-A (if (window-live-p (ediff-window-A)) (ediff-window-A) #f))
             (wind-B (if (window-live-p (ediff-window-B)) (ediff-window-B) #f))
             (wind-C (if (window-live-p (ediff-window-C)) (ediff-window-C) #f))
             (frame-A (if wind-A (window-frame wind-A) #f))
             (frame-B (if wind-B (window-frame wind-B) #f))
             (frame-C (if wind-C (window-frame wind-C) #f)))
        (if (or (eq? frame-A frame-B)
                (not (frame-live-p frame-A))
                (not (frame-live-p frame-B))
                (if (ediff-3way-comparison-job-value)
                    (or (not (frame-live-p frame-C))
                        (eq? frame-A frame-C)
                        (eq? frame-B frame-C))
                    #f))
            (ediff-split-window-function
             (if (eq? (ediff-split-window-function) split-window-vertically)
                 split-window-horizontally
                 split-window-vertically))
            (message "Buffers being compared are in different frames"))
        (ediff-recenter 'no-rehighlight)))

    (define-command (ediff-toggle-hilit)
      ;; "Switch between highlighting using ASCII flags and highlighting
      ;; using faces. On a dumb terminal, switches between ASCII
      ;; highlighting and no highlighting."
      (interactive '())
      (ediff-barf-if-not-control-buffer)

      (ediff-unselect-and-select-difference
       (ediff-current-difference) 'unselect-only)
      ;; cycle through highlighting
      (cond ((and (ediff-use-faces)
                  (ediff-has-face-support-p)
                  (ediff-highlight-all-diffs))
             (message "Unhighlighting unselected difference regions")
             (ediff-highlight-all-diffs #f)
             (set!ediff-highlighting-style 'face))
            ((or (and (ediff-use-faces)
                      (ediff-has-face-support-p)
                      (eq? (ediff-highlighting-style) 'face))
                 (and (not (ediff-has-face-support-p))
                      (eq? (ediff-highlighting-style) 'off)))
             (message "Highlighting with ASCII flags")
             (set!ediff-highlighting-style 'ascii)
             (ediff-highlight-all-diffs #f)
             (ediff-use-faces #f))
            ((eq? (ediff-highlighting-style) 'ascii)
             (message "ASCII highlighting flags removed")
             (set!ediff-highlighting-style 'off)
             (ediff-highlight-all-diffs #f))
            ((ediff-has-face-support-p) ; catch-all for cases with face support
             (message "Re-highlighting all difference regions")
             (ediff-use-faces #t)
             (set!ediff-highlighting-style 'face)
             (ediff-highlight-all-diffs #t)))

      (if (and (ediff-use-faces) (ediff-highlight-all-diffs))
          (ediff-paint-background-regions)
          (ediff-paint-background-regions 'unhighlight))

      (ediff-unselect-and-select-difference
       (ediff-current-difference) 'select-only))

    (define-command (ediff-toggle-autorefine)
      ;; "Toggle auto-refine mode."
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (if (ediff-word-mode)
          (user-error "No fine differences in this mode"))
      (cond ((eq? (ediff-auto-refine) 'nix)
             (set!ediff-auto-refine 'on)
             (ediff-make-fine-diffs (ediff-current-difference) 'noforce)
             (message "Auto-refining is ON"))
            ((eq? (ediff-auto-refine) 'on)
             (message "Auto-refining is OFF")
             (set!ediff-auto-refine 'off))
            (else
             (ediff-set-fine-diff-properties (ediff-current-difference) #t)
             (message "Refinements are HIDDEN")
             (set!ediff-auto-refine 'nix))))

    (define (ediff--check-ancestor-exists)
      (or (ediff-buffer-live-p (ediff-ancestor-buffer))
          (if (ediff-merge-with-ancestor-job)
              (user-error "Lost connection to ancestor buffer.  This shouldn't happen.  Please report this bug to bug-gnu-emacs@gnu.org")
              (user-error "Not merging with ancestor"))))

    ;; Restore `ediff-show-ancestor' on exit.
    (define (ediff--restore-options-on-exit)
      (message "Restoring ediff-show-ancestor to %S..." (ediff--show-ancestor-orig))
      (ediff-show-ancestor (ediff--show-ancestor-orig))
      (set!ediff--show-ancestor-orig #f)
      (remove-hook ediff-quit-hook ediff--restore-options-on-exit))

    (define-command (ediff-toggle-show-ancestor)
      ;; "Toggle to show/hide the ancestor buffer."
      (interactive '())
      (ediff--check-ancestor-exists)
      ;; Save original value if not yet, and add hook to restore it on
      ;; exit.
      (unless (ediff--show-ancestor-orig)
        (set!ediff--show-ancestor-orig (ediff-show-ancestor))
        (add-hook ediff-quit-hook ediff--restore-options-on-exit))
      (ediff-show-ancestor (not (ediff-show-ancestor)))
      ;; If equal than orig, then nothing to restore on exit.
      (when (eq? (ediff-show-ancestor) (ediff--show-ancestor-orig))
        (set!ediff--show-ancestor-orig #f)
        (remove-hook ediff-quit-hook ediff--restore-options-on-exit))
      (if (not (ediff-show-ancestor))
          (begin
            (delete-window (ediff-window-Ancestor))
            (ediff-recenter)
            (message "Ancestor buffer is hidden"))
          (begin
            (let ((wind
                   (ediff-get-visible-buffer-window (ediff-ancestor-buffer))))
              (when wind (raise-frame (window-frame wind))))
            (ediff-recenter)
            (message "Showing ancestor buffer"))))

    (define-command (ediff-make-or-kill-fine-diffs arg)
      ;; "Compute fine diffs.  With negative prefix ARG, kill fine
      ;; diffs. In both cases, operates on the current difference
      ;; region."
      (interactive (list (current-prefix-arg)))
      (ediff-barf-if-not-control-buffer)
      (cond ((eq? arg '-)
             (ediff-clear-fine-differences (ediff-current-difference)))
            ((and (number? arg) (< arg 0))
             (ediff-clear-fine-differences (ediff-current-difference)))
            (else (ediff-make-fine-diffs))))

    (define-command (ediff-toggle-help)
      ;; "Toggle short/long help message."
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (parameterize ((*inhibit-read-only* #t))
        (erase-buffer)
        (ediff-use-long-help-message (not (ediff-use-long-help-message)))
        (ediff-set-help-message))
      ;; remember the icon status of the control frame when the user
      ;; requested full control message
      (if (and (ediff-use-long-help-message) (ediff-multiframe-setup-p))
          (ediff-prefer-iconified-control-frame
           (ediff-frame-iconified-p (ediff-control-frame))))

      (set!ediff-window-config-saved "") ; force redisplay
      (ediff-recenter 'no-rehighlight))

    ;; If BUF, this is the buffer to toggle, not current buffer.
    (define-command (ediff-toggle-read-only . rest)
      ;; "Toggle read-only in current buffer. If buffer is under version
      ;; control and locked, check it out first. If optional argument
      ;; BUF is specified, toggle read-only in that buffer instead of
      ;; the current buffer."
      (interactive '())
      (let ((buf (and (pair? rest) (car rest))))
        (ediff-barf-if-not-control-buffer)
        (let ((ctl-buf (if (not buf) (current-buffer) #f))
              (buf-type (ediff-char-to-buftype (*last-command-event*))))
          (or buf (ediff-recenter))
          (or buf
              (set! buf (ediff-get-buffer buf-type)))

          (ediff-with-current-buffer buf ; eval in buf A/B/C
            (lambda ()
              (let* ((file (buffer-file-name buf))
                     (file-writable (and file
                                         (file-exists-p file)
                                         (file-writable-p file)))
                     (toggle-ro-cmd (cond (ediff-toggle-read-only-function)
                                          ((ediff-file-checked-out-p file)
                                           'read-only-mode)
                                          (file-writable 'read-only-mode)
                                          (else (key-binding (kbd "C-x C-q"))))))
                ;; If the file is checked in, make sure we don't make
                ;; buffer modifiable without warning the user.  The user
                ;; can fool our checks by making the buffer non-RO
                ;; without checking the file out.  We regard this as a
                ;; user problem.
                (if (and (ediff-file-checked-in-p file)
                         ;; If ctl-buf is null, this means we called this
                         ;; non-interactively, in which case don't ask
                         ;; questions
                         ctl-buf)
                    (cond ((not (buffer-read-only? (current-buffer)))
                           (set! toggle-ro-cmd 'read-only-mode))
                          ((and (begin (ding 1) #t) ; always beep
                                (y-or-n-p
                                 (format
                                  "File %s is under version control.  Check it out? "
                                  (ediff-abbreviate-file-name file))))
                           (*this-command* 'ediff-toggle-read-only) ; bug#38219
                           ;; if we checked the file out, we should also
                           ;; change the original state of buffer-read-only
                           ;; to nil.  If we don't do this, the mode line
                           ;; will show %%, since the file was RO before
                           ;; ediff started, so the user will think the
                           ;; file is checked in.
                           (ediff-with-current-buffer
                               ctl-buf
                             (lambda ()
                               (ediff-change-saved-variable
                                'buffer-read-only #f buf-type))))
                          (else
                           (set! toggle-ro-cmd 'read-only-mode)
                           (ding 1) (ding 1)
                           (message
                            "Boy, this is risky! Don't modify this file...")
                           (sit-for 3))) ; let the user see the warning
                    (begin
                    (if (and toggle-ro-cmd
                             (string-match "read-only-mode"
                                           (symbol->string toggle-ro-cmd)))
                        (save-window-excursion
                          (ediff-with-live-window
                              (ediff-get-visible-buffer-window buf)
                            (lambda () (call-interactively toggle-ro-cmd))))
                        (user-error "Don't know how to toggle read-only in buffer ~S"
                                    buf))

                    ;; Check if we made the current buffer updatable, but
                    ;; its file is RO.  Signal a warning in this case.
                    (if (and file (not (buffer-read-only? (current-buffer)))
                             (eq? (*this-command*) 'ediff-toggle-read-only)
                             (file-exists-p file)
                             (not (file-writable-p file)))
                        (begin
                          (ding 1)
                          (message "Warning: file %s is read-only"
                                   (ediff-abbreviate-file-name file))))))))))))

    ;; checkout if visited file is checked in
    (define (ediff-maybe-checkout buf)
      (let ((file (expand-file-name (buffer-file-name buf)))
            (checkout-function (key-binding (kbd "C-x C-q"))))
        (if (and (ediff-file-checked-in-p file)
                 (begin (ding 1) #t)
                 (y-or-n-p
                  (format
                   "File %s is under version control.  Check it out? "
                   (ediff-abbreviate-file-name file))))
            (ediff-with-current-buffer
                buf
              (lambda () (call-interactively checkout-function))))))

    ;; This is a simple-minded check for whether a file is under version
    ;; control.  Vc is not ported, so `(featurep 'vc-hooks)' is always
    ;; false: `ediff-file-checked-out-p' answers t (its first arm) and
    ;; `ediff-file-checked-in-p' answers #f (its `and').  Named
    ;; departure; the bodies are the C's with the test replaced.
    (define (ediff-file-checked-out-p file)
      (or #t ; (not (featurep 'vc-hooks))
          (and #f ; (vc-backend file)
               #f)))

    (define (ediff-file-checked-in-p file)
      (and #f ; (featurep 'vc-hooks)
           #f))

    (define (ediff-file-compressed-p file)
      ;; The C requires `jka-compr' and matches its file regexp;
      ;; jka-compr is not ported, so no file is compressed here.
      #f)

    (define (%ediff-buffer-values-orig-of buf-type)
      (cond ((eq? buf-type 'A) (ediff-buffer-values-orig-A))
            ((eq? buf-type 'B) (ediff-buffer-values-orig-B))
            ((eq? buf-type 'C) (ediff-buffer-values-orig-C))
            ((eq? buf-type 'Ancestor) (ediff-buffer-values-orig-Ancestor))))

    (define (ediff-change-saved-variable var value buf-type)
      (let* ((assoc-list
              (%ediff-buffer-values-orig-of buf-type))
             (assoc-elt (and assoc-list (assq var assoc-list))))
        (if assoc-elt
            (set-cdr! assoc-elt value))))

    (define-command (ediff-swap-buffers)
      ;; "Rotate the display of buffers A, B, and C."
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (if (and (window-live-p (ediff-window-A)) (window-live-p (ediff-window-B)))
          (let ((buf (ediff-buffer-A))
                (values (ediff-buffer-values-orig-A))
                (diff-vec (ediff-difference-vector-A))
                (hide-regexp (ediff-regexp-hide-A))
                (focus-regexp (ediff-regexp-focus-A))
                (wide-visibility-p (eq? (ediff-visible-bounds)
                                        (ediff-wide-bounds)))
                (overlay (if (ediff-has-face-support-p)
                             (%ediff-current-diff-overlay-of 'A)
                             #f)))
            (if (ediff-3way-comparison-job-value)
                (begin
                  (set-window-buffer! (ediff-window-A) (ediff-buffer-C))
                  (set-window-buffer! (ediff-window-B) (ediff-buffer-A))
                  (set-window-buffer! (ediff-window-C) (ediff-buffer-B)))
                (begin
                  (set-window-buffer! (ediff-window-A) (ediff-buffer-B))
                  (set-window-buffer! (ediff-window-B) (ediff-buffer-A))))
            ;; swap diff buffers
            (if (ediff-3way-comparison-job-value)
                (begin
                  (set!ediff-buffer-A (ediff-buffer-C))
                  (set!ediff-buffer-C (ediff-buffer-B))
                  (set!ediff-buffer-B buf))
                (begin
                  (set!ediff-buffer-A (ediff-buffer-B))
                  (set!ediff-buffer-B buf)))

            ;; swap saved buffer characteristics
            (if (ediff-3way-comparison-job-value)
                (begin
                  (set!ediff-buffer-values-orig-A
                   (ediff-buffer-values-orig-C))
                  (set!ediff-buffer-values-orig-C
                   (ediff-buffer-values-orig-B))
                  (set!ediff-buffer-values-orig-B values))
                (begin
                  (set!ediff-buffer-values-orig-A
                   (ediff-buffer-values-orig-B))
                  (set!ediff-buffer-values-orig-B values)))

            ;; swap diff vectors
            (if (ediff-3way-comparison-job-value)
                (begin
                  (set!ediff-difference-vector-A (ediff-difference-vector-C))
                  (set!ediff-difference-vector-C (ediff-difference-vector-B))
                  (set!ediff-difference-vector-B diff-vec))
                (begin
                  (set!ediff-difference-vector-A (ediff-difference-vector-B))
                  (set!ediff-difference-vector-B diff-vec)))

            ;; swap hide/focus regexp
            (if (ediff-3way-comparison-job-value)
                (begin
                  (set!ediff-regexp-hide-A (ediff-regexp-hide-C))
                  (set!ediff-regexp-hide-C (ediff-regexp-hide-B))
                  (set!ediff-regexp-hide-B hide-regexp)
                  (set!ediff-regexp-focus-A (ediff-regexp-focus-C))
                  (set!ediff-regexp-focus-C (ediff-regexp-focus-B))
                  (set!ediff-regexp-focus-B focus-regexp))
                (begin
                  (set!ediff-regexp-hide-A (ediff-regexp-hide-B))
                  (set!ediff-regexp-hide-B hide-regexp)
                  (set!ediff-regexp-focus-A (ediff-regexp-focus-B))
                  (set!ediff-regexp-focus-B focus-regexp)))

            ;; The following is needed for XEmacs, since there one can't
            ;; move overlay to another buffer.  In Emacs, this swap is
            ;; redundant.
            (if (ediff-has-face-support-p)
                (if (ediff-3way-comparison-job-value)
                    (begin
                      (%set-ediff-current-diff-overlay!
                       'A (%ediff-current-diff-overlay-of 'C))
                      (%set-ediff-current-diff-overlay!
                       'C (%ediff-current-diff-overlay-of 'B))
                      (%set-ediff-current-diff-overlay! 'B overlay))
                    (begin
                      (%set-ediff-current-diff-overlay!
                       'A (%ediff-current-diff-overlay-of 'B))
                      (%set-ediff-current-diff-overlay! 'B overlay))))

            ;; swap wide bounds
            (set!ediff-wide-bounds
             (cond ((ediff-3way-comparison-job-value)
                    (list (nth 2 (ediff-wide-bounds))
                          (nth 0 (ediff-wide-bounds))
                          (nth 1 (ediff-wide-bounds))))
                   ((ediff-3way-job)
                    (list (nth 1 (ediff-wide-bounds))
                          (nth 0 (ediff-wide-bounds))
                          (nth 2 (ediff-wide-bounds))))
                   (else
                    (list (nth 1 (ediff-wide-bounds))
                          (nth 0 (ediff-wide-bounds))))))
            ;; swap narrow bounds
            (set!ediff-narrow-bounds
             (cond ((ediff-3way-comparison-job-value)
                    (list (nth 2 (ediff-narrow-bounds))
                          (nth 0 (ediff-narrow-bounds))
                          (nth 1 (ediff-narrow-bounds))))
                   ((ediff-3way-job)
                    (list (nth 1 (ediff-narrow-bounds))
                          (nth 0 (ediff-narrow-bounds))
                          (nth 2 (ediff-narrow-bounds))))
                   (else
                    (list (nth 1 (ediff-narrow-bounds))
                          (nth 0 (ediff-narrow-bounds))))))
            (if wide-visibility-p
                (set!ediff-visible-bounds (ediff-wide-bounds))
                (set!ediff-visible-bounds (ediff-narrow-bounds)))))
      (if (ediff-3way-job)
          (ediff-set-state-of-all-diffs-in-all-buffers
           (ediff-control-buffer)))
      (ediff-recenter 'no-rehighlight))

    (define-command (ediff-toggle-wide-display)
      ;; "Toggle wide/regular display. This is especially useful when
      ;; comparing buffers side-by-side."
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (or (display-graphic-p)
          (user-error "Emacs is not running as a window application"))
      (ediff-recenter 'no-rehighlight) ; make sure buffs are displayed in windows
      (let ((ctl-buf (ediff-control-buffer)))
        (ediff-wide-display-p (not (ediff-wide-display-p)))
        (if (not (ediff-wide-display-p))
            (ediff-with-current-buffer
                ctl-buf
              (lambda ()
                (modify-frame-parameters
                 (ediff-wide-display-frame)
                 (ediff-wide-display-orig-parameters))
                ;; restore control buf, since ctl window may have been
                ;; deleted during resizing
                (set-buffer ctl-buf)
                (ediff-wide-display-orig-parameters #f)
                (set!ediff-window-B #f) ; force update of window config
                (ediff-recenter 'no-rehighlight)))
            (begin
              ((ediff-make-wide-display-function))
              (ediff-with-current-buffer
                  ctl-buf
                (lambda ()
                  (set!ediff-window-B #f) ; force update of window config
                  (ediff-recenter 'no-rehighlight)))))))

    (define-command (ediff-toggle-multiframe)
      ;; "Switch from multiframe display to single-frame display and back.
      ;; To change the default, set the variable
      ;; `ediff-window-setup-function', which see."
      (interactive '())
      (let ((window-setup-func #f))
        (or (display-graphic-p)
            (user-error "Emacs is not running as a window application"))

        (cond ((eq? (ediff-window-setup-function) ediff-setup-windows-multiframe)
               (ediff-multiframe #f)
               (set! window-setup-func ediff-setup-windows-plain)
               (message "ediff is now in `plain' mode"))
              (else ; (eq (ediff-window-setup-function) #'ediff-setup-windows-plain)
               (if (and (ediff-buffer-live-p (ediff-control-buffer))
                        (window-live-p (ediff-control-window)))
                   (set-window-dedicated-p (ediff-control-window) #f))
               (ediff-multiframe #t)
               (set! window-setup-func ediff-setup-windows-multiframe)
               (message "ediff is now in `multiframe' mode")))

        ;; change default
        ;;
        ;; Emacs `setq-default's the option and then `setq's it in every
        ;; active control buffer.  The option is one global parameter
        ;; here (ediff-wind's header names that departure), so the two
        ;; writes are one call.
        (ediff-window-setup-function window-setup-func)
        ;; change in all active ediff sessions
        (mapc (lambda (buf)
                (ediff-with-current-buffer
                    buf
                  (lambda ()
                    (ediff-window-setup-function window-setup-func)
                    (set!ediff-window-B #f))))
              ediff-session-registry)
        (when (ediff-in-control-buffer-p)
          (set-window-dedicated-p (selected-window) #f)
          (ediff-recenter 'no-rehighlight))))

    (define-command (ediff-toggle-use-toolbar)
      ;; "Enable or disable Ediff toolbar. Works only in versions of
      ;; Emacs that support toolbars. To change the default, set the
      ;; variable `ediff-use-toolbar-p', which see."
      (interactive '())
      ;; `(featurep 'ediff-tbar)' - ediff-tbar.el is not ported, so this
      ;; command does nothing, as Emacs's does without it.
      #f)

    ;; Quitting, the janitor, suspending and the status buffer
    ;; (`ediff-util.el:2342'-`:2862'), plus the diff-vector clearer
    ;; (`:3629') those need and `ediff-change-saved-variable' did not.

    ;; ediff.scm's `ediff-version' is a seam until that library lands.
    (define *ediff-version-function*
      (make-parameter (lambda () "Ediff")))

    (define (ediff-clear-diff-vector vec-var . rest)
      ;; "Null out difference overlays so they won't slow down future
      ;; editing operations." VEC-VAR is a symbol in Emacs; the vectors
      ;; are per-type slots here, so the symbol names a getter/setter
      ;; pair.
      (let ((fine-diffs-also (and (pair? rest) (car rest))))
        (let ((vec (%ediff-difference-vector-of vec-var)))
          (if (vector? vec)
              (mapc (lambda (elt)
                      (delete-overlay
                       (ediff-get-diff-overlay-from-diff-record elt))
                      (if fine-diffs-also
                          (ediff-clear-fine-diff-vector elt)))
                    vec))
          ;; allow them to be garbage collected
          (%set-ediff-difference-vector! vec-var #f))))

    (define (%ediff-difference-vector-of vec-var)
      (cond ((eq? vec-var 'ediff-difference-vector-A)
             (ediff-difference-vector-A))
            ((eq? vec-var 'ediff-difference-vector-B)
             (ediff-difference-vector-B))
            ((eq? vec-var 'ediff-difference-vector-C)
             (ediff-difference-vector-C))
            ((eq? vec-var 'ediff-difference-vector-Ancestor)
             (ediff-difference-vector-Ancestor))))

    (define (%set-ediff-difference-vector! vec-var v)
      (cond ((eq? vec-var 'ediff-difference-vector-A)
             (set!ediff-difference-vector-A v))
            ((eq? vec-var 'ediff-difference-vector-B)
             (set!ediff-difference-vector-B v))
            ((eq? vec-var 'ediff-difference-vector-C)
             (set!ediff-difference-vector-C v))
            ((eq? vec-var 'ediff-difference-vector-Ancestor)
             (set!ediff-difference-vector-Ancestor v))))

    (define-command (ediff-quit reverse-default-keep-variants)
      ;; "Finish an Ediff session and exit Ediff."
      (interactive (list (current-prefix-arg)))
      (ediff-barf-if-not-control-buffer)
      (let ((ctl-buf (current-buffer))
            (ctl-frm (selected-frame))
            (minibuffer-auto-raise #t))
        (if (y-or-n-p (format "Quit this Ediff session%s? "
                              (if (ediff-buffer-live-p (ediff-meta-buffer))
                                  " & show containing session group" "")))
            (begin
              (message "")
              (*this-command* 'ediff-quit) ; bug#38219
              (set-buffer ctl-buf)
              (ediff-really-quit reverse-default-keep-variants))
            (begin
              (select-frame ctl-frm)
              (raise-frame ctl-frm)
              (message "")))))

    ;; Perform the quit operations.
    (define (ediff-really-quit reverse-default-keep-variants)
      (ediff-unhighlight-diffs-totally)
      (ediff-clear-diff-vector 'ediff-difference-vector-A 'fine-diffs-also)
      (ediff-clear-diff-vector 'ediff-difference-vector-B 'fine-diffs-also)
      (ediff-clear-diff-vector 'ediff-difference-vector-C 'fine-diffs-also)
      (ediff-clear-diff-vector 'ediff-difference-vector-Ancestor
                               'fine-diffs-also)

      (ediff-delete-temp-files)

      ;; Restore the visibility range.  This affects only
      ;; ediff-*-regions/windows.
      (if (ediff-quit-widened)
          (set!ediff-visible-bounds (ediff-wide-bounds))
          (set!ediff-visible-bounds (ediff-narrow-bounds)))

      ;; Apply selective display to narrow or widen
      (ediff-visible-region)
      (mapc (lambda (overl)
              (if (overlayp overl)
                  (delete-overlay overl)))
            (ediff-wide-bounds))
      (mapc (lambda (overl)
              (if (overlayp overl)
                  (delete-overlay overl)))
            (ediff-narrow-bounds))

      ;; restore buffer mode line id's in buffer-A/B/C
      (let ((control-buffer (ediff-control-buffer))
            (meta-buffer (ediff-meta-buffer))
            ;; FIXME: Here we ignore the global part of the
            ;; ediff-after-quit-hook-internal hook.
            (after-quit-hook-internal
             (remq #t (*ediff-after-quit-hook-internal*)))
            (session-number (ediff-meta-session-number))
            ;; suitable working frame
            (warp-frame (if (and (display-graphic-p) (eq? (ediff-grab-mouse) #t))
                            (cond ((window-live-p (ediff-window-A))
                                   (window-frame (ediff-window-A)))
                                  ((window-live-p (ediff-window-B))
                                   (window-frame (ediff-window-B)))
                                  (else (next-frame))))))
        (guard (e (else #f))
          (ediff-with-current-buffer
              (ediff-buffer-A)
            (lambda ()
              (set!ediff-this-buffer-ediff-sessions
               (delq control-buffer
                     (or (ediff-this-buffer-ediff-sessions) '())))
              (kill-local-variable 'mode-line-buffer-identification)
              (kill-local-variable 'mode-line-format))))

        (guard (e (else #f))
          (ediff-with-current-buffer
              (ediff-buffer-B)
            (lambda ()
              (set!ediff-this-buffer-ediff-sessions
               (delq control-buffer
                     (or (ediff-this-buffer-ediff-sessions) '())))
              (kill-local-variable 'mode-line-buffer-identification)
              (kill-local-variable 'mode-line-format))))

        (guard (e (else #f))
          (ediff-with-current-buffer
              (ediff-buffer-C)
            (lambda ()
              (set!ediff-this-buffer-ediff-sessions
               (delq control-buffer
                     (or (ediff-this-buffer-ediff-sessions) '())))
              (kill-local-variable 'mode-line-buffer-identification)
              (kill-local-variable 'mode-line-format))))

        (guard (e (else #f))
          (ediff-with-current-buffer
              (ediff-ancestor-buffer)
            (lambda ()
              (set!ediff-this-buffer-ediff-sessions
               (delq control-buffer
                     (or (ediff-this-buffer-ediff-sessions) '())))
              (kill-local-variable 'mode-line-buffer-identification)
              (kill-local-variable 'mode-line-format))))

        (set!ediff-session-registry
         (delq (ediff-control-buffer) ediff-session-registry))
        (ediff-update-registry)
        ;; restore state of buffers to what it was before ediff
        (ediff-restore-protected-variables)

        ;; If the user interrupts (canceling saving the merge buffer),
        ;; continue normally.
        (guard (e (else #f))
          (if (ediff-merge-job)
              (run-hooks ediff-quit-merge-hook)))

        (run-hooks ediff-cleanup-hook)

        (ediff-janitor
         'ask
         ;; reverse-default-keep-variants is t if the user quits with a
         ;; prefix arg
         (if reverse-default-keep-variants
             (not (ediff-keep-variants))
             (ediff-keep-variants)))

        ;; one hook here is ediff-cleanup-mess, which kills the control
        ;; buffer and other auxiliary buffers.
        (run-hooks ediff-quit-hook)
        (ediff-update-meta-buffer meta-buffer #f session-number)

        ;; warp mouse into a working window
        (set! warp-frame  ; if mouse is over a reasonable frame, use it
              (or (ediff-good-frame-under-mouse) warp-frame))
        (if (and (display-graphic-p) (frame-live-p warp-frame)
                 (ediff-grab-mouse))
            (set-mouse-position warp-frame 2 1))

        (mapc (lambda (f) (f)) after-quit-hook-internal)))

    ;; Returns frame under mouse, if this frame is not a minibuffer
    ;; frame.  Otherwise: nil
    (define (ediff-good-frame-under-mouse)
      (let ((frame-or-win (car (mouse-position)))
            (buf-name ""))
        (let ((frame (and (frame-live-p frame-or-win) frame-or-win)))
          (if frame
              (set! buf-name
                    (buffer-name
                     (window-buffer (frame-selected-window frame)))))
          (if (string-match "Minibuf" buf-name)
              #f
              frame))))

    ;; Kill control buffer, other auxiliary Ediff buffers.
    ;; Leave one of the frames split between buffers A/B/C
    (define (ediff-cleanup-mess)
      (let* ((buff-A (ediff-buffer-A))
             (buff-B (ediff-buffer-B))
             (buff-C (ediff-buffer-C))
             (ctl-buf (ediff-control-buffer))
             (ctl-wind (ediff-get-visible-buffer-window ctl-buf))
             (ctl-frame (ediff-control-frame))
             (three-way-job (ediff-3way-job))
             (main-frame (cond ((window-live-p (ediff-window-A))
                                (window-frame (ediff-window-A)))
                               ((window-live-p (ediff-window-B))
                                (window-frame (ediff-window-B)))
                               (else #f))))

        (ediff-kill-buffer-carefully (ediff-diff-buffer))
        (ediff-kill-buffer-carefully (ediff-custom-diff-buffer))
        (ediff-kill-buffer-carefully (ediff-fine-diff-buffer))
        (ediff-kill-buffer-carefully ediff-tmp-buffer)
        (ediff-kill-buffer-carefully (ediff-error-buffer))
        (ediff-kill-buffer-carefully ediff-msg-buffer)
        (ediff-kill-buffer-carefully (ediff-debug-buffer))
        ;; `ediff-patch-diagnostics' is ediff-ptch's and that library is
        ;; not ported.

        ;; delete control frame or window
        (cond ((and (display-graphic-p) (frame-live-p ctl-frame))
               (delete-frame ctl-frame))
              ((window-live-p ctl-wind)
               (delete-window ctl-wind)))

        (ediff-kill-buffer-carefully ctl-buf)

        (if (frame-live-p main-frame)
            (select-frame main-frame))

        ;; display only if not visible
        (guard (e (else #f))
          (or (ediff-get-visible-buffer-window buff-B)
              (switch-to-buffer buff-B)))
        (guard (e (else #f))
          (or (ediff-get-visible-buffer-window buff-A)
              (begin
                (if (and (ediff-get-visible-buffer-window buff-B)
                         (ediff-buffer-live-p buff-A))
                    ((ediff-split-window-function)))
                (switch-to-buffer buff-A))))
        (if three-way-job
            (guard (e (else #f))
              (or (ediff-get-visible-buffer-window buff-C)
                  (begin
                    (if (and (or (ediff-get-visible-buffer-window buff-A)
                                 (ediff-get-visible-buffer-window buff-B))
                             (ediff-buffer-live-p buff-C))
                        ((ediff-split-window-function)))
                    (switch-to-buffer buff-C)))))
        (balance-windows)
        (message "")))

    (define (ediff-janitor ask keep-variants)
      ;; "Kill buffers A, B, and, possibly, C, if these buffers aren't
      ;; modified."
      (ediff-dispose-of-variant-according-to-user
       (ediff-buffer-A) 'A ask keep-variants)
      (ediff-dispose-of-variant-according-to-user
       (ediff-buffer-B) 'B ask keep-variants)
      (if (ediff-merge-job) ; don't del buf C if merging--del ancestor instead
          (ediff-dispose-of-variant-according-to-user
           (ediff-ancestor-buffer) 'Ancestor ask keep-variants)
          (begin
            (ediff-dispose-of-variant-according-to-user
             (ediff-buffer-C) 'C ask keep-variants))))

    ;; Kill the variant buffer, according to user directives (ask, kill
    ;; unconditionally, keep). BUFF is the buffer, BUFF-TYPE is either
    ;; 'A, or 'B, 'C, 'Ancestor.
    (define (ediff-dispose-of-variant-according-to-user buff bufftype ask
                                                       keep-variants)
      ;; if this is indirect buffer, kill it and substitute with direct buf
      (if (and (ediff-buffer-live-p buff)
               (ediff-with-current-buffer
                   buff
                 (lambda () (ediff-temp-indirect-buffer))))
          (let ((wind (ediff-get-visible-buffer-window buff))
                (base (buffer-base-buffer buff))
                (modified-p (buffer-modified-p buff)))
            (if (and (window-live-p wind) (ediff-buffer-live-p base))
                (set-window-buffer! wind base))
            ;; Kill indirect buffer even if it is modified, because the
            ;; base buffer is still there.
            (ediff-with-current-buffer
                buff
              (lambda () (set-buffer-modified-p #f)))
            (ediff-kill-buffer-carefully buff)
            (ediff-with-current-buffer
                base
              (lambda () (set-buffer-modified-p modified-p))))
          ;; otherwise, ask or use the value of keep-variants
          (or (not (ediff-buffer-live-p buff))
              keep-variants
              (buffer-modified-p buff)
              (and ask
                   (not (y-or-n-p (format "Kill buffer %S [%s]? "
                                          bufftype (buffer-name buff)))))
              (ediff-kill-buffer-carefully buff))))

    (define-command (ediff-maybe-save-and-delete-merge . rest)
      ;; "Default hook to run on quitting a merge job."
      (interactive '())
      (let ((save-and-continue (and (pair? rest) (car rest))))
        (let ((merge-store-file (ediff-merge-store-file))
              (ediff-autostore-merges ; fake ediff-autostore-merges, if necessary
               (if save-and-continue #t (ediff-autostore-merges))))
          (if ediff-autostore-merges
              (cond ((string? merge-store-file)
                     ;; store, ask to delete
                     (ediff-write-merge-buffer-and-maybe-kill
                      (ediff-buffer-C) merge-store-file 'show-file
                      save-and-continue))
                    ((eq? ediff-autostore-merges #t)
                     ;; ask for file name
                     (set! merge-store-file
                           (read-file-name
                            "Save the result of the merge in file: "))
                     (ediff-write-merge-buffer-and-maybe-kill
                      (ediff-buffer-C) merge-store-file #f save-and-continue))
                    ((and (ediff-buffer-live-p (ediff-meta-buffer))
                          (ediff-with-current-buffer
                              (ediff-meta-buffer)
                            (lambda () (ediff-merge-metajob))))
                     ;; The parent metajob passed nil as the autostore
                     ;; file.
                     #f))))))

    ;; write merge buffer.  If the optional argument save-and-continue
    ;; is non-nil, then don't kill the merge buffer
    (define (ediff-write-merge-buffer-and-maybe-kill buf file
                                                    show-file
                                                    save-and-continue)
      (if (not (eq? (find-buffer-visiting file) buf))
          (let ((warn-message
                 (format "Another buffer is visiting file %s. Too dangerous to save the merge buffer"
                         file)))
            (ding 1)
            (message "%s" warn-message)
            (with-output-to-temp-buffer
                ediff-msg-buffer
              (princ "\n\n")
              (princ warn-message)
              (princ "\n\n"))
            (sit-for 2))
          (ediff-with-current-buffer
              buf
            (lambda ()
              (if (or (not (file-exists-p file))
                      (y-or-n-p (format "File %s exists, overwrite? " file)))
                  (begin
                    (ediff-with-current-buffer
                        buf
                      (lambda ()
                        (set-visited-file-name file)
                        (save-buffer)))
                    (if show-file
                        (begin
                          (message "Merge buffer saved in: %s" file)
                          (set-buffer-modified-p #f)
                          (sit-for 3)))
                    (if (and
                         (not save-and-continue)
                         (y-or-n-p "Merge buffer saved.  Now kill the buffer? "))
                        (ediff-kill-buffer-carefully buf))))))))

    ;; The default way of suspending Ediff.
    ;; Buries Ediff buffers, kills all windows.
    (define (ediff-default-suspend-function)
      (let* ((buf-A (ediff-buffer-A))
             (buf-B (ediff-buffer-B))
             (buf-C (ediff-buffer-C))
             ;; `ediff-patchbufer' and `ediff-patch-diagnostics' are
             ;; ediff-ptch's; not ported.
             (buf-err (ediff-error-buffer))
             (buf-diff (ediff-diff-buffer))
             (buf-custom-diff (ediff-custom-diff-buffer))
             (buf-fine-diff (ediff-fine-diff-buffer)))

        ;; hide the control panel
        (if (and (display-graphic-p) (frame-live-p (ediff-control-frame)))
            (iconify-frame (ediff-control-frame))
            (bury-buffer))
        (if buf-err (bury-buffer buf-err))
        (if buf-diff (bury-buffer buf-diff))
        (if buf-custom-diff (bury-buffer buf-custom-diff))
        (if buf-fine-diff (bury-buffer buf-fine-diff))
        (mapc (lambda (buffer)
                (let ((window (ediff-get-visible-buffer-window buffer)))
                  (cond ((window-live-p window)
                         (select-window window)
                         (delete-other-windows)
                         (bury-buffer))
                        (buffer
                         (set-buffer buffer)
                         (bury-buffer)))))
              (list buf-A buf-B buf-C))))

    (define-command (ediff-suspend)
      ;; "Suspend Ediff."
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (run-hooks ediff-suspend-hook)
      (message (substitute-command-keys
                "To resume, type \\[eregistry] and select the desired Ediff session")))

    (define-command (ediff-status-info)
      ;; "Show the names of the buffers or files being operated on by
      ;; Ediff."
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (save-excursion
        (ediff-skip-unsuitable-frames))
      (with-output-to-temp-buffer
          ediff-msg-buffer
        (parameterize ((*current-buffer* (get-buffer ediff-msg-buffer)))
          (fundamental-mode))
        (raise-frame)
        (princ ((*ediff-version-function*)))
        (princ "\n\n")
        (ediff-with-current-buffer
            (ediff-buffer-A)
          (lambda ()
            (if (buffer-file-name)
                (princ
                 (format "File A = %S\n" (buffer-file-name)))
                (princ
                 (format "Buffer A = %S\n" (buffer-name))))))
        (ediff-with-current-buffer
            (ediff-buffer-B)
          (lambda ()
            (if (buffer-file-name)
                (princ
                 (format "File B = %S\n" (buffer-file-name)))
                (princ
                 (format "Buffer B = %S\n" (buffer-name))))))
        (if (ediff-3way-job)
            (ediff-with-current-buffer
                (ediff-buffer-C)
              (lambda ()
                (if (buffer-file-name)
                    (princ
                     (format "File C = %S\n" (buffer-file-name)))
                    (princ
                     (format "Buffer C = %S\n" (buffer-name)))))))
        (princ (format "Customized diff output %s\n"
                       (if (ediff-buffer-live-p (ediff-custom-diff-buffer))
                           (concat "\tin buffer "
                                   (buffer-name (ediff-custom-diff-buffer)))
                           " is not available")))
        (princ (format "Plain diff output %s\n"
                       (if (ediff-buffer-live-p (ediff-diff-buffer))
                           (concat "\tin buffer "
                                   (buffer-name (ediff-diff-buffer)))
                           " is not available")))

        (let* ((A-line (ediff-with-current-buffer
                           (ediff-buffer-A)
                         (lambda () (+ 1 (count-lines (point-min) (point))))))
               (B-line (ediff-with-current-buffer
                           (ediff-buffer-B)
                         (lambda () (+ 1 (count-lines (point-min) (point))))))
               (C-line #f))
          (princ (format-message "Buffer A's point is on line %d\n" A-line))
          (princ (format-message "Buffer B's point is on line %d\n" B-line))
          (if (ediff-3way-job)
              (begin
                (set! C-line (ediff-with-current-buffer
                                 (ediff-buffer-C)
                               (lambda ()
                                 (+ 1 (count-lines (point-min) (point))))))
                (princ (format-message
                        "Buffer C's point is on line %d\n" C-line)))))

        (princ (format "\nCurrent difference number = %S\n"
                       (cond ((< (ediff-current-difference) 0) 'start)
                             ((>= (ediff-current-difference)
                                  (ediff-number-of-differences))
                              'end)
                             (else (+ 1 (ediff-current-difference))))))

        (princ
         (format "\n%s regions that differ in white space & line breaks only"
                 (if (ediff-ignore-similar-regions)
                     "Ignoring" "Showing")))
        (if (and (ediff-merge-job) (ediff-show-clashes-only))
            (princ
             "\nFocusing on regions where both buffers differ from the ancestor"))
        (if (and (ediff-skip-merge-regions-that-differ-from-default)
                 (ediff-merge-job))
            (princ
             "\nSkipping merge regions that differ from default setting"))

        (cond ((eq? (ediff-skip-diff-region-function) ediff-show-all-diffs)
               (princ "\nSelective browsing by regexp is off\n"))
              ((eq? (ediff-skip-diff-region-function)
                    ediff-hide-regexp-matches-function)
               (princ
                "\nIgnoring regions that match")
               (princ
                (format-message
                 "\n\t regexp `%s' in buffer A  %S\n\t regexp `%s' in buffer B\n"
                 (ediff-regexp-hide-A) (ediff-hide-regexp-connective)
                 (ediff-regexp-hide-B))))
              ((eq? (ediff-skip-diff-region-function)
                    ediff-focus-on-regexp-matches-function)
               (princ
                "\nFocusing on regions that match")
               (princ
                (format-message
                 "\n\t regexp `%s' in buffer A  %S\n\t regexp `%s' in buffer B\n"
                 (ediff-regexp-focus-A) (ediff-focus-regexp-connective)
                 (ediff-regexp-focus-B))))
              (else (princ "\nSelective browsing via a user-defined method.\n")))

        (princ
         (format-message
          "\nBugs/suggestions: type `%s' while in Ediff Control Panel."
          (substitute-command-keys "\\[ediff-submit-report]"))))
      (if (frame-live-p (ediff-control-frame))
          (ediff-reset-mouse (ediff-control-frame)))
      (if (window-live-p (ediff-control-window))
          (select-window (ediff-control-window))))

    ;; Emacs's `ediff-quit-merge-hook' standard is
    ;; `ediff-maybe-save-and-delete-merge' (`ediff-merg.el'); the hook
    ;; is declared empty there because that library is below this one.
    (if (null? (ediff-quit-merge-hook))
        (ediff-quit-merge-hook (list ediff-maybe-save-and-delete-merge)))
    ;; Emacs's `ediff-quit-hook' standard is `(ediff-cleanup-mess)';
    ;; declared empty in ediff-init because this library defines it.
    (if (null? (ediff-quit-hook))
        (ediff-quit-hook (list ediff-cleanup-mess)))

    ;; Saving and showing the diff output, the other-buffer chooser, and
    ;; the region/window comparison helpers
    ;; (`ediff-util.el:3191'-`:3340', `:3688'-`:3800', `:3814')

    (define-command (ediff-save-buffer arg)
      ;; "Safe way of saving buffers A, B, C, and the diff output."
      (interactive (list (current-prefix-arg)))
      (ediff-barf-if-not-control-buffer)
      (ediff-compute-custom-diffs-maybe)
      (ediff-with-current-buffer
          (cond ((memq (*last-command-event*) '(97 98 99)) ; ?a ?b ?c
                 (ediff-get-buffer
                  (ediff-char-to-buftype (*last-command-event*))))
                ((eqv? (*last-command-event*) 100) ; ?d
                 (message "Saving diff output ...")
                 (sit-for 1) ; let the user see the message
                 (cond ((and arg (ediff-buffer-live-p (ediff-diff-buffer)))
                        (ediff-diff-buffer))
                       ((ediff-buffer-live-p (ediff-custom-diff-buffer))
                        (ediff-custom-diff-buffer))
                       ((ediff-buffer-live-p (ediff-diff-buffer))
                        (ediff-diff-buffer))
                       (else (user-error "Output from `diff' not found"))))
                (else (user-error "Output from `diff' not found")))
        (lambda ()
          (let ((window-min-height 2))
            (save-buffer)))))

    ;; `ediff-regions-internal` is `ediff.el`'s (`ediff.el:1082'), which
    ;; is above this library; `ediff-inferior-compare-regions` below
    ;; calls it through this seam, the same way `ediff-ptch` is reached
    ;; through parameters.  Ediff.scm installs the real function as it
    ;; loads.
    (define *ediff-regions-internal-function*
      (make-parameter
       (lambda rest
         (error "ediff-regions-internal is not available: (schemacs vc ediff) is not loaded"))))

    (define (ediff-clone-buffer-for-region-comparison buff region-name)
      ;; GNU Emacs's `ediff-clone-buffer-for-region-comparison`
      ;; (`ediff-util.el:3222'): clone BUFF, show the clone and a
      ;; help buffer below it, then enter a recursive edit so the user
      ;; can mark a region.
      ;;--------------------------------------------------------------
      (save-window-excursion
        (parameterize ((pop-up-windows #t))
          (let* ((cloned-buff (ediff-make-cloned-buffer buff region-name))
                 (wind #f)
                 (other-wind #f)
                 (msg-buf #f))
            (ediff-with-current-buffer
                cloned-buff
              (lambda () (set!ediff-temp-indirect-buffer #t)))
            (pop-to-buffer cloned-buff)
            (set! wind (ediff-get-visible-buffer-window cloned-buff))
            (when (window-live-p wind)
              (select-window wind)
              (delete-other-windows))
            (or (mark) (push-mark))
            ;; Emacs stores the symbol `'ediff-util' in `mark-active',
            ;; not t; the raw slot keeps that value.
            (set-buffer-local-value! (current-buffer)
                                     'mark-active 'ediff-util)
            (set-buffer-local-value! (current-buffer)
                                     'transient-mark-mode #t)
            (split-window-vertically)
            (ediff-select-lowest-window)
            (set! other-wind (selected-window))
            (with-temp-buffer
              (erase-buffer)
              (insert
               (format "\n   *******  Mark a region in buffer %s (or confirm the existing one)  *******\n"
                       (buffer-name cloned-buff)))
              (insert
               (ediff-with-current-buffer
                   buff
                 (lambda ()
                   (format "\n\t      When done, type %s       Use %s to abort\n    "
                           (ediff-format-bindings-of 'exit-recursive-edit)
                           (ediff-format-bindings-of 'abort-recursive-edit)))))
              (goto-char (point-min))
              (set! msg-buf (current-buffer))
              (set-window-buffer! other-wind msg-buf)
              (shrink-window-if-larger-than-buffer)
              (if (window-live-p wind) (select-window wind))
              (guard (e ((quit-condition? e)
                         (ediff-kill-buffer-carefully cloned-buff)))
                (recursive-edit)))
            cloned-buff))))

    (define (ediff-clone-buffer-for-window-comparison buff wind region-name)
      ;; GNU Emacs's `ediff-clone-buffer-for-window-comparison'
      ;; (`ediff-util.el:3266').
      ;;--------------------------------------------------------------
      (let ((cloned-buff (ediff-make-cloned-buffer buff region-name)))
        (ediff-with-current-buffer
            cloned-buff
          (lambda () (set!ediff-temp-indirect-buffer #t)))
        (when (window-live-p wind)
          (set-window-buffer! wind cloned-buff))
        cloned-buff))

    (define (ediff-buffer-type buffer)
      (cond ((eq? buffer (ediff-buffer-A)) 'A)
            ((eq? buffer (ediff-buffer-B)) 'B)
            ((eq? buffer (ediff-buffer-C)) 'C)
            ((eq? buffer (ediff-ancestor-buffer)) 'Ancestor)
            (else #f)))

    (define (ediff-clone-buffer-for-current-diff-comparison buff reg-name)
      ;; GNU Emacs's `ediff-clone-buffer-for-current-diff-comparison'
      ;; (`ediff-util.el:3282'): clone BUFF and set its region to the
      ;; current difference.
      ;;--------------------------------------------------------------
      (let* ((cloned-buff (ediff-make-cloned-buffer buff reg-name))
             (buf-type (ediff-buffer-type buff))
             (reg-start (ediff-get-diff-posn buf-type 'beg))
             (reg-end (ediff-get-diff-posn buf-type 'end)))
        (ediff-with-current-buffer
            cloned-buff
          (lambda ()
            ;; set region to be the current diff region
            (goto-char reg-start)
            (set-mark reg-end)
            (set!ediff-temp-indirect-buffer #t)))
        cloned-buff))

    (define (ediff-make-cloned-buffer buff region-name)
      ;; GNU Emacs's `ediff-make-cloned-buffer' (`ediff-util.el:3295').
      ;;--------------------------------------------------------------
      (make-indirect-buffer
       buff (generate-new-buffer-name
             (concat (if (string? buff) buff (buffer-name buff))
                     region-name))
       'clone))

    (define-obsolete-function-alias ediff-make-indirect-buffer
      make-indirect-buffer "27.1")

    ;; This function operates only from an ediff control buffer
    (define (ediff-compute-custom-diffs-maybe)
      (let ((buf-A-file-name (buffer-file-name (ediff-buffer-A)))
            (buf-B-file-name (buffer-file-name (ediff-buffer-B)))
            (file-A #f) (file-B #f))
        ;; `file-remote-p` answers nil for everything here (no file-name
        ;; handlers), so the C's remote test is the constant false.
        (unless (and buf-A-file-name
                     (file-exists-p buf-A-file-name))
          (set! file-A (ediff-make-temp-file (ediff-buffer-A))))
        (unless (and buf-B-file-name
                     (file-exists-p buf-B-file-name))
          (set! file-B (ediff-make-temp-file (ediff-buffer-B))))
        (or (ediff-buffer-live-p (ediff-custom-diff-buffer))
            (set!ediff-custom-diff-buffer
             (get-buffer-create
              (ediff-unique-buffer-name "*ediff-custom-diff" "*"))))
        (ediff-with-current-buffer
            (ediff-custom-diff-buffer)
          (lambda ()
            (set!buffer-read-only (current-buffer) #f)
            (erase-buffer)))
        (ediff-exec-process
         (ediff-custom-diff-program) (ediff-custom-diff-buffer) 'synchronize
         (ediff-custom-diff-options)
         (or file-A buf-A-file-name)
         (or file-B buf-B-file-name))
        ;; `diff-mode` is not ported, so the C's `fboundp` test is false.
        (and file-A (file-exists-p file-A) (delete-file file-A))
        (and file-B (file-exists-p file-B) (delete-file file-B))))

    (define-command (ediff-show-diff-output arg)
      ;; "With prefix argument ARG, show plain diff output."
      (interactive (list (current-prefix-arg)))
      (ediff-barf-if-not-control-buffer)
      (ediff-compute-custom-diffs-maybe)
      (save-excursion
        (ediff-skip-unsuitable-frames 'ok-unsplittable))
      (let ((buf (cond ((and arg (ediff-buffer-live-p (ediff-diff-buffer)))
                        (ediff-diff-buffer))
                       ((and (ediff-buffer-live-p (ediff-custom-diff-buffer))
                             ;; We may not have gotten a custom output if
                             ;; we're working on unsaved buffers.
                             (> (ediff-with-current-buffer
                               (ediff-custom-diff-buffer)
                             (lambda () (buffer-size)))
                             0))
                        (ediff-custom-diff-buffer))
                       ((ediff-buffer-live-p (ediff-diff-buffer))
                        (ediff-diff-buffer))
                       (else
                        (ding 1)
                        (message "Output from `diff' not found")
                        #f))))
        (if buf
            (begin
              (ediff-with-current-buffer
                  buf
                (lambda () (goto-char (point-min))))
              (switch-to-buffer buf)
              (raise-frame))))
      (if (frame-live-p (ediff-control-frame))
          (ediff-reset-mouse (ediff-control-frame)))
      (if (window-live-p (ediff-control-window))
          (select-window (ediff-control-window))))

    (define-command (ediff-inferior-compare-regions)
      "Compare regions in an active Ediff session.
Like `ediff-regions-linewise' but is called from under an active Ediff session
on the files that belong to that session.

After quitting the session invoked via this function, type C-l to the parent
Ediff Control Panel to restore highlighting."
      ;; GNU Emacs's `ediff-inferior-compare-regions'
      ;; (`ediff-util.el:3376').
      ;;--------------------------------------------------------------
      (interactive '())
      (let ((answer "")
            (possibilities (list #\A #\B #\C))
            (use-current-diff-p #f)
            (begA #f) (begB #f) (endA #f) (endB #f) (bufA #f) (bufB #f))
        (if (ediff-valid-difference-p (ediff-current-difference))
            (begin
              (ediff-set-fine-diff-properties (ediff-current-difference) #t)
              (ediff-unhighlight-diff)))
        (ediff-paint-background-regions 'unhighlight)

        (cond ((ediff-merge-job)
               ;; ask which buffer to compare to the merge buffer
               (set! answer (read-multiple-choice
                             "Which buffer to compare?"
                             '((#\a "A") (#\b "B"))))
               (if (eq? (car answer) #\a)
                   (set! bufA (ediff-buffer-A))
                   (set! bufA (ediff-buffer-B)))
               (set! bufB
                     (if (and (ediff-ancestor-buffer)
                              (y-or-n-p
                               (format "Compare %s against ancestor buffer?"
                                       (cadr answer))))
                         (ediff-ancestor-buffer)
                         (ediff-buffer-C))))
              ((ediff-3way-comparison-job)
               ;; ask which two buffers to compare
               (let loop ()
                 (unless (memv answer possibilities)
                   (unless (equal? answer "")
                     (ding 1)
                     (message "Valid values are %s"
                              (mapconcat char-to-string possibilities
                                         " or "))
                     (sit-for 2))
                   (message "Enter the 1st buffer you want to compare (%s): "
                            (mapconcat char-to-string possibilities " or "))
                   (set! answer (capitalize (read-char-exclusive)))
                   (loop)))
               (set! possibilities (delq answer possibilities))
               (set! bufA (ediff-get-buffer (ediff-char-to-buftype answer)))
               (set! answer "")        ; silence error msg
               (let loop ()
                 (unless (memv answer possibilities)
                   (unless (equal? answer "")
                     (ding 1)
                     (message "Valid values are %s"
                              (mapconcat char-to-string possibilities
                                         " or "))
                     (sit-for 2))
                   (message "Enter the 2nd buffer you want to compare (%s): "
                            (mapconcat char-to-string possibilities "/"))
                   (set! answer (capitalize (read-char-exclusive)))
                   (loop)))
               (set! possibilities (delq answer possibilities))
               (set! bufB (ediff-get-buffer (ediff-char-to-buftype answer))))
              (else                    ; 2way comparison
               (set! bufA (ediff-buffer-A))
               (set! bufB (ediff-buffer-B))
               (set! possibilities '())))

        (if (and (ediff-valid-difference-p (ediff-current-difference))
                 (y-or-n-p "Compare currently highlighted difference regions? "))
            (set! use-current-diff-p #t))

        (set! bufA
              (if use-current-diff-p
                  (ediff-clone-buffer-for-current-diff-comparison
                   bufA "-Region.A-")
                  (ediff-clone-buffer-for-region-comparison bufA "-Region.A-")))
        (ediff-with-current-buffer
            bufA
          (lambda ()
            (set! begA (region-beginning))
            (set! endA (region-end))
            (goto-char begA)
            (beginning-of-line)
            (set! begA (point))
            (goto-char endA)
            (end-of-line)
            (or (eobp) (forward-char)) ; include the newline char
            (set! endA (point))))

        (set! bufB
              (if use-current-diff-p
                  (ediff-clone-buffer-for-current-diff-comparison
                   bufB "-Region.B-")
                  (ediff-clone-buffer-for-region-comparison bufB "-Region.B-")))
        (ediff-with-current-buffer
            bufB
          (lambda ()
            (set! begB (region-beginning))
            (set! endB (region-end))
            (goto-char begB)
            (beginning-of-line)
            (set! begB (point))
            (goto-char endB)
            (end-of-line)
            (or (eobp) (forward-char)) ; include the newline char
            (set! endB (point))))

        ((*ediff-regions-internal-function*)
         bufA begA endA bufB begB endB
         #f                             ; setup-hook
         (if use-current-diff-p         ; job name
             'ediff-regions-wordwise
             'ediff-regions-linewise)
         (if use-current-diff-p         ; word mode, if diffing current diff
             'word-mode
             #f)
         ;; setup param to pass to ediff-setup
         (list (cons 'ediff-split-window-function
                     (ediff-split-window-function))))))

    (define (ediff-format-bindings-of func-def)
      ;; GNU Emacs's `ediff-format-bindings-of' (`ediff-util.el:4073'):
      ;; "Make a readable representation of the invocation sequence for
      ;; FUNC-DEF. It would either be a key or M-x something."
      ;;--------------------------------------------------------------
      (let ((desc (car (where-is-internal func-def
                                          (*overriding-local-map*)
                                          #f #f))))
        (if desc
            (key-description desc)
            (format "M-x %s" func-def))))

    ;; If current buffer is a Buffer-menu buffer, then take the selected
    ;; buffers and append the buffer at the cursor to the end. This list
    ;; would be the preferred list.
    (define (ediff-get-selected-buffers)
      (if (eq? (major-mode) 'Buffer-menu-mode)
          (let ((lis (guard (e (else '()))
                       (list (Buffer-menu-buffer)))))
            (save-excursion
              (goto-char (point-max))
              (while-e (search-backward "\n>" #f #t)
                (forward-char 1)
                (set! lis (cons (Buffer-menu-buffer) lis)))
              lis))
          '()))

    (define (ediff-other-buffer excl-buff-lst)
      ;; "Like other-buffer, but prefers visible buffers and ignores
      ;; temporary or other insignificant buffers (those beginning with
      ;; "^[ *]")."
      (let ((excl-buff-lst (ensure-list excl-buff-lst)))
        (let* ((all-buffers (nconc (ediff-get-selected-buffers)
                                   (buffer-list)))
               ;; we compute this the second time because we need to do
               ;; memq on it later, and nconc above will break it.
               (selected-buffers (ediff-get-selected-buffers))
               (preferred-buffer (car all-buffers))
               (visible-dired-buffers '())
               (excl-buff-name-list
                (mapcar
                 (lambda (b) (cond ((string? b) b)
                                   ((bufferp b) (buffer-name b))))
                 excl-buff-lst))
               ;; if at least one buffer on the exclusion list is dired,
               ;; then force all others to be dired.
               (use-dired-major-mode
                (cond ((or (null? excl-buff-lst)
                           (not (ediff-buffer-live-p (car excl-buff-lst))))
                       'unknown)
                      ((eq? (ediff-with-current-buffer
                                (car excl-buff-lst)
                              (lambda () (major-mode)))
                            'dired-mode)
                       'yes)
                      (else 'no)))
               (significant-buffers
                (mapcar
                 (lambda (x)
                   (cond ((member (buffer-name x) excl-buff-name-list) #f)
                         ((memq x selected-buffers) x)
                         ((not (ediff-get-visible-buffer-window x)) #f)
                         ((eq? x preferred-buffer) x)
                         ;; if prev selected buffer is dired, look only at
                         ;; dired.
                         ((eq? use-dired-major-mode 'yes)
                          (if (eq? (ediff-with-current-buffer
                                       x
                                     (lambda () (major-mode)))
                                   'dired-mode)
                              x #f))
                         ((eq? (ediff-with-current-buffer
                                   x
                                 (lambda () (major-mode)))
                               'dired-mode)
                          (if (null? use-dired-major-mode)
                              ;; don't know if we must enforce dired.
                              ;; Remember this buffer in case dired
                              ;; buffs are the only ones visible.
                              (set! visible-dired-buffers
                                    (cons x visible-dired-buffers))
                              #f)
                          ;; skip, if dired is not forced
                          #f)
                         ((memq (ediff-with-current-buffer
                                    x
                                  (lambda () (major-mode)))
                                '(rmail-mode vm-mode gnus-article-mode
                                             mh-show-mode))
                          x)
                         ((string-match "^[ *]" (buffer-name x)) #f)
                         ((string-equal "*scratch*" (buffer-name x)) #f)
                         (else x)))
                 all-buffers))
               (clean-significant-buffers (delq #f significant-buffers))
               (less-significant-buffers #f))

          (if (and (null? clean-significant-buffers)
                   (> (length visible-dired-buffers) 0))
              (set! clean-significant-buffers visible-dired-buffers))

          ;; A `cond' test on an Emacs list must ask `pair?': `()' is
          ;; true in Scheme, and `(car ())' raises.
          (cond ((pair? clean-significant-buffers)
                 (car clean-significant-buffers))
                ;; try also buffers that are not displayed in windows
                ((begin
                   (set! less-significant-buffers
                         (delq #f
                             (mapcar
                              (lambda (x)
                                (cond ((member (buffer-name x)
                                               excl-buff-name-list)
                                       #f)
                                      ((eq? use-dired-major-mode 'yes)
                                       (if (eq? (ediff-with-current-buffer
                                                    x
                                                  (lambda () (major-mode)))
                                                'dired-mode)
                                           x #f))
                                      ((eq? (ediff-with-current-buffer
                                                x
                                              (lambda () (major-mode)))
                                            'dired-mode)
                                       #f)
                                      ((string-match "^[ *]" (buffer-name x))
                                       #f)
                                      ((string-equal "*scratch*"
                                                     (buffer-name x))
                                       #f)
                                      (else x)))
                              all-buffers)))
                   (pair? less-significant-buffers))
                 (car less-significant-buffers))
                (else "*scratch*")))))

    (define-command (ediff-submit-report)
      ;; "Submit bug report on Ediff." - `reporter.el` is not ported, so
      ;; this names the gap.
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (user-error "ediff-submit-report needs reporter.el, which is not ported"))

    ;; The seams this tranche fills for the libraries below it.
    (*ediff-unique-buffer-name-function* ediff-unique-buffer-name)
    (*ediff-make-temp-file-function* ediff-make-temp-file)
    (*ediff-get-diff-posn-function* ediff-get-diff-posn)
    (*ediff-empty-diff-region-p-function* ediff-empty-diff-region-p)
    (*ediff-whitespace-diff-region-p-function* ediff-whitespace-diff-region-p)
    (*ediff-make-bullet-proof-overlay-function*
     ediff-make-bullet-proof-overlay)
    (*ediff-recenter-function* ediff-recenter)
    (*ediff-copy-diff-function* ediff-copy-diff)
    (*ediff-jump-to-difference-function* ediff-jump-to-difference)
    (*ediff-get-region-contents-function* ediff-get-region-contents)
    (*ediff-setup-control-buffer-function* ediff-setup-control-buffer)))
