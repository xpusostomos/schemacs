(define-library (schemacs external magit magit-blame)
  ;; GNU Magit's `lisp/magit-blame.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **The chunk is a class** (`magit-blame-chunk`), as in Emacs; the
  ;; slots are read and written with `oref`/`oset`. The eieio shim does
  ;; not carry `cl-rotatef`, so the two swaps are written with a
  ;; temporary (the `magit-diff-toggle-file-filter` precedent).
  ;;
  ;; **`defvar-local`s are accessor pairs**, as everywhere in this
  ;; port. The mode variables are the ones `define-minor-mode`
  ;; generates (`magit-blame-mode-variable`).
  (export *magit-blame-styles* *magit-blame-echo-style*
          *magit-blame-time-format* *magit-blame-read-only*
          *magit-blame-disable-modes* *magit-blame-mode-lighter*
          magit-blame-goto-chunk left-margin-width set!left-margin-width
          *parse-time-string-function*
          magit-blame-highlight magit-blame-margin magit-blame-dimmed
          magit-blame-heading magit-blame-summary magit-blame-hash
          magit-blame-name magit-blame-date
          magit-blame-chunk <magit-blame-chunk>
          magit-blame-buffer-read-only set!magit-blame-buffer-read-only
          magit-blame-cache set!magit-blame-cache
          magit-blame-disabled-modes set!magit-blame-disabled-modes
          magit-blame-process set!magit-blame-process
          magit-blame-recursive-p set!magit-blame-recursive-p
          magit-blame-type set!magit-blame-type
          magit-blame-separator set!magit-blame-separator
          magit-blame-previous-chunk set!magit-blame-previous-chunk
          magit-blame--make-margin-overlays-enabled
          set!magit-blame--make-margin-overlays-enabled
          magit-blame--style set!magit-blame--style
          magit-blame--previous-margin-width
          magit-blame--abbrev-length
          magit-blame-goto-chunk left-margin-width set!left-margin-width
          *parse-time-string-function*
          magit-current-blame-chunk magit-blame-chunk-at
          magit-blame--overlay-at magit-blame-mode-map
          magit-blame-read-only-mode-map magit-blame-mode
          magit-blame-mode-variable magit-blame-read-only-mode
          magit-blame-read-only-mode-variable
          magit-blame--refresh magit-blame-goto-chunk-hook
          magit-blame-toggle-read-only
          magit-blame-put-keymap-before-view-mode magit-blame--run
          magit-blame-run-process magit-blame-process-quickstart-sentinel
          magit-blame-process-sentinel magit-blame-process-filter
          magit-blame--parse-chunk magit-blame--commit-alist
          magit-blame-assert-buffer magit-blame--style-get
          magit-blame--make-overlays magit-blame--line-beginning-position
          magit-blame--make-margin-overlays magit-blame--make-margin-overlay
          magit-blame--make-heading-overlay magit-blame--make-highlight-overlay
          magit-blame--update-margin magit-blame--update-overlays
          magit-blame--update-margin-overlay magit-blame--update-heading-overlay
          magit-blame--update-highlight-overlay magit-blame--format-string
          magit-blame--format-string-1 magit-blame--format-separator
          magit-blame--format-time-string magit-blame--abbrev-hash
          magit-blame--remove-overlays magit-blame-maybe-show-message
          magit-blame-echo magit-blame-addition magit-blame-removal
          magit-blame-reverse magit-blame--pre-blame-assert
          magit-blame--pre-blame-setup magit-blame-visit-other-file
          magit-blame-visit-file magit-blame-quit magit-blame-next-chunk
          magit-blame-previous-chunk magit-blame-next-chunk-same-commit
          magit-blame-previous-chunk-same-commit magit-blame-cycle-style
          magit-blame-copy-hash magit-blame magit-blame-arguments
          magit-blame:-M magit-blame:-C
          magit-blame-maybe-update-revision-buffer)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs custom) define-custom)
    (only (schemacs faces) defface face-attribute)
    (only (schemacs core syntax-macros) push dolist while-e)
    (only (schemacs core pcase) pcase-let pcase-let*)
    (only (schemacs core seq) seq-some seq-find)
    (only (schemacs core cl-seq) cl-find-if cl-member)
    (only (schemacs core eieio) defclass oref oset with-slots)
    (only (schemacs core cl-macs) cl-typep)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs fns) concat mapcar %length nth %substring string-search
          nconc make-hash-table gethash puthash)
    (only (schemacs data) string-to-number)
    (only (schemacs subr) string-prefix-p string-suffix-p
          user-error ensure-list split-string last with-temp-buffer delq
          *minor-mode-map-alist*)

    (only (schemacs editfns) format message line-number-at-pos eobp
          forward-line point point-min point-max
          buffer-substring-no-properties pos-eol pos-bol
          goto-char propertize save-excursion
          save-restriction widen)
    (only (schemacs search) string-match string-match-p re-search-forward
          looking-at)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs buffer) make-overlay overlay-put overlay-get
          delete-overlay overlays-at overlays-in overlay-start
          buffer-file-name buffer-read-only? current-buffer
          set-buffer-local-value! buffer-local-value buffer-live-p
          with-current-buffer)
    (only (schemacs simple) read-only-mode use-region-p kill-new)
    (only (schemacs textprop) next-single-char-property-change
          previous-single-char-property-change set-text-properties)
    (only (schemacs keyboard) sit-for)
    (only (schemacs subr) add-hook remove-hook run-hooks)
    (only (schemacs process) set-process-filter set-process-sentinel
          process-status process-exit-status process-buffer process-mark
          process-put process-get process-live-p kill-process
          internal-default-process-filter)
    (only (schemacs files) kill-buffer *after-save-hook* *before-revert-hook*
          *after-revert-hook*)
    (only (schemacs simple) read-only-mode-hook)
    (only (schemacs view) view-mode-hook)
    (only (schemacs frame) window-start selected-window set-window-buffer!
          *post-command-hook*)
    (only (schemacs xdisp) window-end redisplay-frames!)
    (only (schemacs command) define-command current-prefix-arg
          call-interactively run-command command-record-named)
    (only (schemacs cmds) delete-char)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs core timer) run-with-idle-timer)
    (only (schemacs timefns) format-time-string)
    (only (schemacs calendar time-date) seconds-to-time)
    (only (schemacs transient) transient-define-prefix
          transient-define-suffix transient-define-argument
          transient-read-number-N+ transient-args)
    (only (schemacs external magit magit-base)
          magit-msg magit--eol-substring magit-hook-custom-get
          magit--format-spec magit-update-other-window-delay)
    (only (schemacs external magit magit-section) magit--eol-position)
    (only (schemacs external magit magit-git)
          magit-with-toplevel magit-git-insert magit-rev-format
          magit-decode-git-path magit-abbrev-length
          magit-file-relative-name
          magit--not-inside-repository-error magit-toplevel)
    (only (schemacs external magit magit-files) magit-find-file)
    (only (schemacs external magit magit-diff)
          magit-diff-arguments magit-show-commit)
    (only (schemacs external magit magit-mode)
          magit-buffer-revision magit-get-mode-buffer
          magit-buffer-file-name-value *magit-display-buffer-noselect*)
    (only (schemacs external magit magit-log) magit--update-revision-buffer
          set!magit--update-revision-buffer)
    (only (schemacs external magit magit-process)
          magit-parse-git-async magit-this-process))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:30-164'.
    ;;----------------------------------------------------------------

    (define-custom *magit-blame-styles*
      '((headings
         (heading-format   . "%-20a %C %s\n"))
        (highlight
         (highlight-face   . magit-blame-highlight))
        (lines
         (show-lines       . #t)
         (show-message     . #t)))
      "List of styles used to visualize blame information.

The style used in the current buffer can be cycled from the blame
popup.  See the Emacs docstring for the full description."
      :package-version '(magit . "2.13.0")
      :group 'magit-blame
      :type '(alist :key-type symbol
                    :value-type (alist :key-type symbol :value-type sexp)))

    (define-custom *magit-blame-echo-style* 'lines
      "The blame visualization style used by `magit-blame-echo'.
A symbol that has to be used as the identifier for one of the
styles defined in `magit-blame-styles'."
      :package-version '(magit . "2.13.0")
      :group 'magit-blame
      :type 'symbol)

    (define-custom *magit-blame-time-format* "%F %H:%M"
      "Format for time strings in blame headings."
      :group 'magit-blame
      :type 'string)

    (define-custom *magit-blame-read-only* #t
      "Whether to initially make the blamed buffer read-only."
      :package-version '(magit . "2.13.0")
      :group 'magit-blame
      :type 'boolean)

    (define-custom *magit-blame-disable-modes* '(fci-mode yascroll-bar-mode)
      "List of modes not compatible with Magit-Blame mode.
This modes are turned off when Magit-Blame mode is turned on,
and then turned on again when turning off the latter."
      :group 'magit-blame
      :type '(repeat (symbol :tag "Mode")))

    (define-custom *magit-blame-mode-lighter* " Blame"
      "The mode-line lighter of the Magit-Blame mode."
      :group 'magit-blame
      :type '(choice (const :tag "No lighter" "") string))

    ;; The hook's standard names the two functions below it; installed
    ;; at the end (the `define-custom`-evaluates-STANDARD rule).
    (define-custom magit-blame-goto-chunk-hook '()
      "Hook run after point entered another chunk."
      :package-version '(magit . "2.13.0")
      :group 'magit-blame
      :type 'hook
      :get magit-hook-custom-get
      :options '(magit-blame-maybe-update-revision-buffer
                 magit-blame-maybe-show-message))

    ;;----------------------------------------------------------------
    ;; Faces - `:168-221'.
    ;;----------------------------------------------------------------

    (defface 'magit-blame-highlight
      '((((class color) (background light))
         :extend t :background "grey80" :foreground "black")
        (((class color) (background dark))
         :extend t :background "grey25" :foreground "white"))
      "Face used for highlighting when blaming.
Also see option `magit-blame-styles'."
      ':group 'magit-faces)

    (defface 'magit-blame-margin
      '((t :inherit magit-blame-highlight :weight normal :slant normal))
      "Face used for the blame margin by default when blaming.
Also see option `magit-blame-styles'."
      ':group 'magit-faces)

    (defface 'magit-blame-dimmed
      '((t :inherit magit-dimmed :weight normal :slant normal))
      "Face used for the blame margin in some cases when blaming.
Also see option `magit-blame-styles'."
      ':group 'magit-faces)

    (defface 'magit-blame-heading
      '((t :extend t :inherit magit-blame-highlight
           :weight normal :slant normal))
      "Face used for blame headings by default when blaming.
Also see option `magit-blame-styles'."
      ':group 'magit-faces)

    (defface 'magit-blame-summary '((t nil))
      "Face used for commit summaries when blaming."
      ':group 'magit-faces)

    (defface 'magit-blame-hash '((t nil))
      "Face used for commit hashes when blaming."
      ':group 'magit-faces)

    (defface 'magit-blame-name '((t nil))
      "Face used for author and committer names when blaming."
      ':group 'magit-faces)

    (defface 'magit-blame-date '((t nil))
      "Face used for dates when blaming."
      ':group 'magit-faces)

    ;;----------------------------------------------------------------
    ;; Variables - `:225-238'.
    ;;----------------------------------------------------------------

    (define (magit-blame-buffer-read-only)
      (buffer-local-value (current-buffer) 'magit-blame-buffer-read-only #f))
    (define (set!magit-blame-buffer-read-only value)
      (set-buffer-local-value! (current-buffer) 'magit-blame-buffer-read-only value))
    (define (magit-blame-cache)
      (buffer-local-value (current-buffer) 'magit-blame-cache #f))
    (define (set!magit-blame-cache value)
      (set-buffer-local-value! (current-buffer) 'magit-blame-cache value))
    (define (magit-blame-disabled-modes)
      (buffer-local-value (current-buffer) 'magit-blame-disabled-modes #f))
    (define (set!magit-blame-disabled-modes value)
      (set-buffer-local-value! (current-buffer) 'magit-blame-disabled-modes value))
    (define (magit-blame-process)
      (buffer-local-value (current-buffer) 'magit-blame-process #f))
    (define (set!magit-blame-process value)
      (set-buffer-local-value! (current-buffer) 'magit-blame-process value))
    (define (magit-blame-recursive-p)
      (buffer-local-value (current-buffer) 'magit-blame-recursive-p #f))
    (define (set!magit-blame-recursive-p value)
      (set-buffer-local-value! (current-buffer) 'magit-blame-recursive-p value))
    (define (magit-blame-type)
      (buffer-local-value (current-buffer) 'magit-blame-type #f))
    (define (set!magit-blame-type value)
      (set-buffer-local-value! (current-buffer) 'magit-blame-type value))
    (define (magit-blame-separator)
      (buffer-local-value (current-buffer) 'magit-blame-separator #f))
    (define (set!magit-blame-separator value)
      (set-buffer-local-value! (current-buffer) 'magit-blame-separator value))
    (define-command (magit-blame-previous-chunk)
      (buffer-local-value (current-buffer) 'magit-blame-previous-chunk #f))
    (define (set!magit-blame-previous-chunk value)
      (set-buffer-local-value! (current-buffer) 'magit-blame-previous-chunk value))
    (define (magit-blame--make-margin-overlays-enabled)
      ;; Emacs's variable `magit-blame--make-margin-overlays' shares its
      ;; name with the function below (a Lisp-2); in a Lisp-1 the reader
      ;; is renamed (DEPARTURES.md).
      (buffer-local-value (current-buffer) 'magit-blame--make-margin-overlays #f))
    (define (set!magit-blame--make-margin-overlays-enabled value)
      (set-buffer-local-value! (current-buffer) 'magit-blame--make-margin-overlays value))
    (define (magit-blame--style)
      (buffer-local-value (current-buffer) 'magit-blame--style #f))
    (define (set!magit-blame--style value)
      (set-buffer-local-value! (current-buffer) 'magit-blame--style value))
    (define (magit-blame--previous-margin-width)
      (buffer-local-value (current-buffer) 'magit-blame--previous-margin-width #f))
    (define (set!magit-blame--previous-margin-width value)
      (set-buffer-local-value! (current-buffer) 'magit-blame--previous-margin-width value))
    (define (magit-blame--abbrev-length)
      (buffer-local-value (current-buffer) 'magit-blame--abbrev-length #f))
    (define (set!magit-blame--abbrev-length value)
      (set-buffer-local-value! (current-buffer) 'magit-blame--abbrev-length value))

    ;; Emacs's `left-margin-width' is a buffer-local C variable read by
    ;; the display, which does not draw margins here (DEPARTURES.md);
    ;; the slot is kept so blame's style machinery behaves.
    (define (left-margin-width)
      (buffer-local-value (current-buffer) 'left-margin-width 0))
    (define (set!left-margin-width value)
      (set-buffer-local-value! (current-buffer) 'left-margin-width value))

    ;; `parse-time-string' (`lisp/calendar/parse-time.el') is not
    ;; ported; the `%z' branch of `magit-blame--format-time-string' is
    ;; its only caller, and the default time format does not use it.
    (define *parse-time-string-function*
      (make-parameter
       (lambda (string)
         (error "parse-time-string is not ported (lisp/calendar/parse-time.el)"))))

    ;;----------------------------------------------------------------
    ;; Chunks - `:240-290'.
    ;;----------------------------------------------------------------

    (defclass magit-blame-chunk ()
      ((orig-rev   :initarg :orig-rev)
       (orig-line  :initarg :orig-line)
       (final-line :initarg :final-line)
       (num-lines  :initarg :num-lines)
       (prev-rev   :initform #f)
       (prev-file  :initform #f)
       (orig-file  :initarg :orig-file)))

    (define (magit-current-blame-chunk . args)
      (let ((type (and (pair? args) (car args)))
            (noerror (and (pair? args) (pair? (cdr args)) (cadr args))))
        (or (and (not (and type (not (eq? type (magit-blame-type)))))
                 (magit-blame-chunk-at (point)))
            (and type
                 (let ((rev (magit-buffer-revision))
                       (file (and (not (derived-mode-p 'dired-mode))
                                  (magit-file-relative-name
                                   #f (not (buffer-file-name (current-buffer))))))
                       (line (format "%d,+1" (line-number-at-pos))))
                   (cond (file
                          (with-temp-buffer
                            (magit-with-toplevel
                              (magit-git-insert
                               "blame" "--porcelain"
                               (if (memq (magit-blame-type) '(final removal))
                                   (cons "--reverse" (magit-blame-arguments))
                                 (magit-blame-arguments))
                               "-L" line rev "--" file)
                              (goto-char (point-min))
                              (cond ((not (eobp))
                                     (car (magit-blame--parse-chunk type)))
                                    ((not noerror)
                                     (error "Cannot get blame chunk at eob"))))))
                         ((not noerror)
                          (error "Buffer does not visit a tracked file"))))))))

    (define (magit-blame-chunk-at pos)
      (seq-some (lambda (ov) (overlay-get ov 'magit-blame-chunk))
                (overlays-at pos)))

    (define (magit-blame--overlay-at . args)
      (let ((pos (and (pair? args) (car args)))
            (key (and (pair? args) (pair? (cdr args)) (cadr args))))
        (unless pos (set! pos (point)))
        (seq-find (lambda (ov) (overlay-get ov (or key 'magit-blame-chunk)))
                  (nconc (overlays-at pos) (overlays-in pos pos)))))

    ;;----------------------------------------------------------------
    ;; Keymaps - `:292-320'.
    ;;----------------------------------------------------------------

    (define magit-blame-mode-map (make-sparse-keymap))
    (define magit-blame-read-only-mode-map (make-sparse-keymap))

    ;;----------------------------------------------------------------
    ;; Modes - `:322-410'.
    ;;----------------------------------------------------------------

    ;; The mode's hooks name functions defined later in the file; the
    ;; hook values are these wrappers (added and removed by the same
    ;; object, which a fresh lambda could not be).
    (define (magit-blame--after-save) (magit-blame--refresh))
    (define (magit-blame--post-command) (magit-blame-goto-chunk))
    (define (magit-blame--before-revert) (magit-blame--remove-overlays))
    (define (magit-blame--after-revert) (magit-blame--refresh))
    (define (magit-blame--read-only-changed) (magit-blame-toggle-read-only))

    (define-minor-mode magit-blame-mode
      "Display blame information inline."
      :lighter (*magit-blame-mode-lighter*)
      :interactive #f
      (cond ((magit-blame-mode-variable)
             (add-hook *after-save-hook* magit-blame--after-save #f #t)
             (add-hook *post-command-hook* magit-blame--post-command #f #t)
             (add-hook *before-revert-hook* magit-blame--before-revert #f #t)
             (add-hook *after-revert-hook* magit-blame--after-revert #f #t)
             (add-hook read-only-mode-hook magit-blame--read-only-changed #f #t)
             (set!magit-blame-buffer-read-only (buffer-read-only? (current-buffer)))
             (when (or (*magit-blame-read-only*)
                       (buffer-file-name (current-buffer)))
               (read-only-mode 1))
             (dolist (mode (*magit-blame-disable-modes*))
               ;; Emacs asks `boundp`/`symbol-value`; a minor mode is a
               ;; command here, so the command table answers.
               (let ((cmd (and (command-record-named (symbol->string mode)) mode)))
                 (when cmd
                   (run-command (command-record-named (symbol->string mode)) -1)
                   (push mode (magit-blame-disabled-modes)))))
             (set!magit-blame-separator (magit-blame--format-separator))
             (unless (magit-blame--style)
               (set!magit-blame--style (car (*magit-blame-styles*))))
             (set!magit-blame--make-margin-overlays-enabled
              (and (cl-find-if (lambda (s) (assq 'margin-format (cdr s)))
                               (*magit-blame-styles*))
                   #t))
             (magit-blame--update-margin 'enable))
            (else
             (when (process-live-p (magit-blame-process))
               (kill-process (magit-blame-process))
               (while-e (magit-blame-process)
                 (sit-for 0.01))) ; avoid racing the sentinel
             (remove-hook *after-save-hook* magit-blame--after-save #f)
             (remove-hook *post-command-hook* magit-blame--post-command #f)
             (remove-hook *before-revert-hook* magit-blame--before-revert #f)
             (remove-hook *after-revert-hook* magit-blame--after-revert #f)
             (remove-hook read-only-mode-hook magit-blame--read-only-changed #f)
             (unless (magit-blame-buffer-read-only)
               (read-only-mode -1))
             (magit-blame-read-only-mode -1)
             (dolist (mode (magit-blame-disabled-modes))
               (let ((rec (command-record-named (symbol->string mode))))
                 (when rec (run-command rec 1))))
             (set!magit-blame-disabled-modes #f)
             (set!magit-blame-type #f)
             (set!magit-blame--style #f)
             (magit-blame--update-margin 'disable)
             (magit-blame--remove-overlays))))

    (define (magit-blame--refresh)
      (magit-blame--run (magit-blame-arguments)))

    (define (magit-blame-goto-chunk)
      (let ((chunk (magit-blame-chunk-at (point))))
        (when (cl-typep chunk 'magit-blame-chunk)
          (unless (eq? chunk (magit-blame-previous-chunk))
            (run-hooks magit-blame-goto-chunk-hook))
          (set!magit-blame-previous-chunk chunk))))

    (define (magit-blame-toggle-read-only)
      (magit-blame-read-only-mode (if (buffer-read-only? (current-buffer)) 1 -1)))

    (define-minor-mode magit-blame-read-only-mode
      "Provide keybindings for Magit-Blame mode.

This minor-mode provides the key bindings for Magit-Blame mode,
but only when Read-Only mode is also enabled because these key
bindings would otherwise conflict badly with regular bindings.

When both Magit-Blame mode and Read-Only mode are enabled, then
this mode gets automatically enabled too and when one of these
modes is toggled, then this mode also gets toggled automatically.

\\{magit-blame-read-only-mode-map}"
      :interactive #f)

    ;;----------------------------------------------------------------
    ;; Kludges - `:412-425'.
    ;;----------------------------------------------------------------

    (define (magit-blame-put-keymap-before-view-mode)
      "Put `magit-blame-read-only-mode' ahead of `view-mode' in `minor-mode-map-alist'."
      (let ((entry (assq 'magit-blame-read-only-mode
                         (cl-member 'view-mode (*minor-mode-map-alist*)
                                    ':key car))))
        (when entry
          (*minor-mode-map-alist*
           (cons entry (delq entry (*minor-mode-map-alist*))))))
      (remove-hook view-mode-hook magit-blame-put-keymap-before-view-mode))

    (add-hook view-mode-hook magit-blame-put-keymap-before-view-mode)

    ;;----------------------------------------------------------------
    ;; Process - `:427-517'.
    ;;----------------------------------------------------------------

    (define (magit-blame--run args)
      (magit-with-toplevel
        (unless (magit-blame-mode-variable)
          (magit-blame-mode 1))
        (message "Blaming...")
        (magit-blame-run-process
         (and (not (equal? (magit-buffer-revision) "{index}"))
              (magit-buffer-revision))
         (magit-file-relative-name #f (not (buffer-file-name (current-buffer))))
         (if (memq (magit-blame-type) '(final removal))
             (cons "--reverse" args)
           args)
         (list (line-number-at-pos (window-start (selected-window)))
               (line-number-at-pos (- (window-end (selected-window)) 1))))
        (set-process-sentinel magit-this-process
                              magit-blame-process-quickstart-sentinel)))

    (define (magit-blame-run-process rev file args . lines-arg)
      (let* ((lines (and (pair? lines-arg) (car lines-arg)))
             (process (magit-parse-git-async
                       "blame" "--incremental" args
                       (and lines (list "-L" (apply format "%s,%s" lines)))
                       rev "--" file)))
        (set-process-filter process magit-blame-process-filter)
        (set-process-sentinel process magit-blame-process-sentinel)
        (process-put process 'arguments (list rev file args))
        (set!magit-blame-cache (make-hash-table))
        (set!magit-blame-process process)))

    (define (magit-blame-process-quickstart-sentinel process event)
      (when (memq (process-status process) '(exit signal))
        (magit-blame-process-sentinel process event #t)
        (magit-blame-assert-buffer process)
        (with-current-buffer (process-get process 'command-buf)
          (when (magit-blame-mode-variable)
            (let ((default-directory (magit-toplevel)))
              (apply magit-blame-run-process
                     (process-get process 'arguments)))))))

    (define (magit-blame-process-sentinel process _event . quiet-arg)
      (let ((status (process-status process))
            (quiet (and (pair? quiet-arg) (car quiet-arg))))
        (when (memq status '(exit signal))
          (kill-buffer (process-buffer process))
          (kill-buffer (process-get process 'stderr-buf))
          (if (and (eq? status 'exit)
                   (= 0 (process-exit-status process)))
              (unless quiet
                (message "Blaming...done"))
              (begin
                (magit-blame-assert-buffer process)
                (with-current-buffer (process-get process 'command-buf)
                  (cond ((magit-blame-mode-variable)
                         (magit-blame-mode -1)
                         (message "Blaming...failed"))
                        (else (message "Blaming...aborted"))))))
          (set!magit-blame-process #f))))

    (define (magit-blame-process-filter process string)
      (internal-default-process-filter process string)
      (let ((buf  (process-get process 'command-buf))
            (pos  (process-get process 'parsed))
            (mark (process-mark process))
            (type (magit-blame-type))
            (cache (magit-blame-cache)))
        (with-current-buffer buf
          (set! type  (magit-blame-type))
          (set! cache (magit-blame-cache)))
        (with-current-buffer (process-buffer process)
          (goto-char pos)
          (while-e (and (< (point) mark)
                      (save-excursion (re-search-forward "^filename .+\n" #f #t)))
            (let* ((parsed (magit-blame--parse-chunk type))
                   (chunk (car parsed))
                   (revinfo (cadr parsed))
                   (rev (oref chunk orig-rev)))
              (if revinfo
                  (puthash rev revinfo cache)
                  (begin
                    (set! revinfo
                          (or (gethash rev cache)
                              (puthash rev (magit-blame--commit-alist rev) cache)))))
              (magit-blame--make-overlays buf chunk revinfo)))
          (process-put process 'parsed (point)))))

    (define (magit-blame--parse-chunk type)
      (let ((chunk #f) (revinfo '()))
        (unless (looking-at "^\\(.\\{40,\\}\\) \\([0-9]+\\) \\([0-9]+\\) \\([0-9]+\\)")
          (error "Blaming failed due to unexpected output: %s"
                 (magit--eol-substring)))
        (let ((orig-rev (match-str 1))
              (orig-line (string-to-number (match-str 2)))
              (final-line (string-to-number (match-str 3)))
              (num-lines (string-to-number (match-str 4)))
              (orig-file #f) (prev-rev #f) (prev-file #f))
          (set! chunk (magit-blame-chunk ':orig-rev orig-rev
                                         ':orig-line orig-line
                                         ':final-line final-line
                                         ':num-lines num-lines))
          (forward-line)
          (let ((done #f))
            (while-e (not done)
              (cond ((looking-at "^filename \\(.+\\)")
                     (set! done #t)
                     (oset chunk orig-file
                           (magit-decode-git-path (match-str 1))))
                    ((looking-at "^previous \\(.\\{40,\\}\\) \\(.+\\)")
                     (oset chunk prev-rev (match-str 1))
                     (oset chunk prev-file
                           (magit-decode-git-path (match-str 2))))
                    ((looking-at "^\\([^ ]+\\) \\(.+\\)")
                     (push (cons (match-str 1) (match-str 2)) revinfo)))
              (forward-line)))
          (when (and (eq? type 'removal) (oref chunk prev-rev))
            (let ((tmp (oref chunk orig-rev)))
              (oset chunk orig-rev (oref chunk prev-rev))
              (oset chunk prev-rev tmp))
            (let ((tmp (oref chunk orig-file)))
              (oset chunk orig-file (oref chunk prev-file))
              (oset chunk prev-file tmp))
            (set! revinfo #f)))
        (list chunk revinfo)))

    (define (magit-blame--commit-alist rev)
      (map cons
           '("summary"
             "author" "author-time" "author-tz"
             "committer" "committer-time" "committer-tz")
           (split-string (magit-rev-format "%s\v%an\v%ad\v%cn\v%cd" rev
                                           "--date=format:%s\v%z")
                         "\v")))

    (define (magit-blame-assert-buffer process)
      (unless (buffer-live-p (process-get process 'command-buf))
        (kill-process process)
        (user-error "Buffer being blamed has been killed")))

    ;;----------------------------------------------------------------
    ;; Display - `:519-742'.
    ;;----------------------------------------------------------------

    (define (magit-blame--style-get key)
      ;; Emacs's `(cdr nil)' answers nil; a buffer with no style chosen
      ;; is the ordinary case before `magit-blame-mode' sets one.
      (let ((style (magit-blame--style)))
        (and style (cdr (assoc key (cdr style))))))

    (define (magit-blame--make-overlays buf chunk revinfo)
      (with-current-buffer buf
        (save-excursion
          (save-restriction
            (widen)
            (let* ((line (oref chunk final-line))
                   (beg (magit-blame--line-beginning-position line))
                   (end (magit-blame--line-beginning-position
                         (+ line (oref chunk num-lines))))
                   (before (magit-blame-chunk-at (- beg 1))))
              (when (and before
                         (equal? (oref before orig-rev)
                                 (oref chunk orig-rev)))
                (set! beg (magit-blame--line-beginning-position
                           (begin (oset chunk final-line (oref before final-line))
                                  (oref chunk final-line))))
                (oset chunk num-lines (+ (oref chunk num-lines)
                                         (oref before num-lines))))
              (magit-blame--remove-overlays beg end)
              (when (magit-blame--make-margin-overlays-enabled)
                (magit-blame--make-margin-overlays chunk revinfo beg end))
              (magit-blame--make-heading-overlay chunk revinfo beg end)
              (magit-blame--make-highlight-overlay chunk beg))))))

    (define (magit-blame--line-beginning-position line)
      (save-excursion
        (goto-char (point-min))
        (forward-line (- line 1))
        (point)))

    (define (magit-blame--make-margin-overlays chunk revinfo beg end)
      (save-excursion
        (let ((line 0))
          (goto-char beg)
          (while-e (< (point) end)
            (magit-blame--make-margin-overlay chunk revinfo line)
            (forward-line)
            (set! line (+ line 1))))))

    (define (magit-blame--make-margin-overlay chunk revinfo line)
      (let* ((end (pos-eol))
             ;; If possible avoid putting this on the first character
             ;; of the line to avoid a conflict with the line overlay.
             (beg (min (+ (pos-bol) 1) end))
             (ov  (make-overlay beg end)))
        (overlay-put ov 'magit-blame-chunk chunk)
        (overlay-put ov 'magit-blame-revinfo revinfo)
        (overlay-put ov 'magit-blame-margin line)
        (magit-blame--update-margin-overlay ov)))

    (define (magit-blame--make-heading-overlay chunk revinfo beg end)
      (let ((ov (make-overlay beg end)))
        (overlay-put ov 'magit-blame-chunk chunk)
        (overlay-put ov 'magit-blame-revinfo revinfo)
        (overlay-put ov 'magit-blame-heading #t)
        (magit-blame--update-heading-overlay ov)))

    (define (magit-blame--make-highlight-overlay chunk beg)
      (let ((ov (make-overlay beg (+ (magit--eol-position beg) 1))))
        (overlay-put ov 'magit-blame-chunk chunk)
        (overlay-put ov 'magit-blame-highlight #t)
        (magit-blame--update-highlight-overlay ov)))

    (define (magit-blame--update-margin . action-arg)
      (let ((action (and (pair? action-arg) (car action-arg))))
        (when (eq? action 'enable)
          (set!magit-blame--previous-margin-width (left-margin-width)))
        (set!left-margin-width
             (if (eq? action 'disable)
                 (let ((w (magit-blame--previous-margin-width)))
                   (set!magit-blame--previous-margin-width #f)
                   w)
                 (or (magit-blame--style-get 'margin-width)
                     (magit-blame--previous-margin-width))))
        (set-window-buffer! (selected-window) (current-buffer))))

    (define (magit-blame--update-overlays)
      (save-restriction
        (widen)
        (dolist (ov (overlays-in (point-min) (point-max)))
          (cond ((overlay-get ov 'magit-blame-heading)
                 (magit-blame--update-heading-overlay ov))
                ((overlay-get ov 'magit-blame-margin)
                 (magit-blame--update-margin-overlay ov))
                ((overlay-get ov 'magit-blame-highlight)
                 (magit-blame--update-highlight-overlay ov))))))

    (define (magit-blame--update-margin-overlay ov)
      (overlay-put
       ov 'before-string
       (and (magit-blame--style-get 'margin-width)
            (propertize
             "o" 'display
             (list (list 'margin 'left-margin)
                   (let* ((line   (overlay-get ov 'magit-blame-margin))
                          (format (magit-blame--style-get 'margin-format))
                          (face   (magit-blame--style-get 'margin-face)))
                     (magit-blame--format-string
                      ov
                      (or (and (not (pair? format)) format)
                          (nth line format)
                          (car (last format)))
                      (or (and (not (= 0 line))
                               (magit-blame--style-get 'margin-body-face))
                          face
                          'magit-blame-margin))))))))

    (define (magit-blame--update-heading-overlay ov)
      (overlay-put
       ov 'before-string
       (let ((format (magit-blame--style-get 'heading-format)))
         (if format
             ;; Use `default' as the last face to avoid picking up any
             ;; face attributes from the first character of the text on
             ;; which we put the overlay.  See #5233.
             (magit-blame--format-string ov format '(magit-blame-heading default))
             (and (magit-blame--style-get 'show-lines)
                  (or (not (magit-blame--style-get 'margin-format))
                      (save-excursion
                        (goto-char (overlay-start ov))
                        ;; Special case of the special case described in
                        ;; `magit-blame--make-margin-overlay'.  For empty
                        ;; lines it is not possible to show both overlays
                        ;; without the line being too high.
                        (not (= (point) (pos-eol)))))
                  (magit-blame-separator))))))

    (define (magit-blame--update-highlight-overlay ov)
      (overlay-put ov 'font-lock-face (magit-blame--style-get 'highlight-face)))

    (define (magit-blame--format-string ov format face)
      (let* ((chunk   (overlay-get ov 'magit-blame-chunk))
             (revinfo (overlay-get ov 'magit-blame-revinfo))
             (key     (list format face))
             (string  (cdr (assoc key revinfo))))
        (unless string
          (set! string
                (and format
                     (magit-blame--format-string-1 (oref chunk orig-rev)
                                                   revinfo format face)))
          (nconc revinfo (list (cons key string))))
        string))

    (define (magit-blame--format-string-1 rev revinfo format face)
      (let ((str
             (if (string-match-p "\\`0\\{40,\\}\\'" rev)
                 (propertize (concat (if (string-prefix-p " " format) " " "")
                                     "Not Yet Committed"
                                     (if (string-suffix-p "\n" format) "\n" ""))
                             'font-lock-face face)
                 (magit--format-spec
                  (propertize format 'font-lock-face face)
                  (let* ((p0 (lambda (s f)
                               (propertize s 'font-lock-face
                                           (if face (cons f (ensure-list face)) f))))
                         (p1 (lambda (k f)
                               (p0 (cdr (assoc k revinfo)) f)))
                         (p2 (lambda (k1 k2 f)
                               (p0 (magit-blame--format-time-string
                                    (cdr (assoc k1 revinfo))
                                    (cdr (assoc k2 revinfo)))
                                   f))))
                    `((#\H . ,(p0 rev 'magit-blame-hash))
                      (#\h . ,(p0 (magit-blame--abbrev-hash rev) 'magit-blame-hash))
                      (#\s . ,(p1 "summary" 'magit-blame-summary))
                      (#\a . ,(p1 "author" 'magit-blame-name))
                      (#\c . ,(p1 "committer" 'magit-blame-name))
                      (#\A . ,(p2 "author-time" "author-tz" 'magit-blame-date))
                      (#\C . ,(p2 "committer-time" "committer-tz" 'magit-blame-date))
                      (#\f . "")))))))
        (let ((width (and (string-suffix-p "%f" format)
                          (magit-blame--style-get 'margin-width))))
          (if width
              (concat str
                      (propertize (make-string (max 0 (- width (%length str))) #\space)
                                  'font-lock-face face))
              str))))

    (define (magit-blame--format-separator)
      (propertize (concat (propertize " " 'display '(space :height (2)))
                          (propertize "\n" 'line-height #t))
                  'font-lock-face
                  (list ':extend #t
                        ':background
                        (face-attribute 'magit-blame-heading ':background #f #t))))

    (define (magit-blame--format-time-string time tz)
      (let* ((time-format (or (magit-blame--style-get 'time-format)
                              (*magit-blame-time-format*)))
             (tz-in-second (and (string-search "%z" time-format)
                                (car (last ((*parse-time-string-function*) tz))))))
        (format-time-string time-format
                            (seconds-to-time (string-to-number time))
                            tz-in-second)))

    (define (magit-blame--abbrev-hash rev)
      (%substring rev 0 (or (magit-blame--abbrev-length)
                            (begin (set!magit-blame--abbrev-length
                                    (magit-abbrev-length))
                                   (magit-blame--abbrev-length)))))

    (define (magit-blame--remove-overlays . bounds)
      (let ((beg (and (pair? bounds) (car bounds)))
            (end (and (pair? bounds) (pair? (cdr bounds)) (cadr bounds))))
        (save-restriction
          (widen)
          (dolist (ov (overlays-in (or beg (point-min)) (or end (point-max))))
            (when (overlay-get ov 'magit-blame-chunk)
              (delete-overlay ov))))))

    (define (magit-blame-maybe-show-message)
      (cond-let
        ((not (magit-blame--style-get 'show-message)))
        (#(msg (cdr (assoc "summary"
                           (gethash (oref (magit-current-blame-chunk) orig-rev)
                                    (magit-blame-cache)))))
         (set-text-properties 0 (%length msg) #f msg)
         (magit-msg "%S" msg))
        ((magit-msg "Commit data not available yet.  Still blaming."))))

    ;;----------------------------------------------------------------
    ;; Commands - `:744-916'.
    ;;----------------------------------------------------------------

    (transient-define-suffix magit-blame-echo (args)
      "For each line show the revision in which it was added.
Show the information about the chunk at point in the echo area
when moving between chunks.  Unlike other blaming commands, do
not turn on `read-only-mode'."
      :if (llama and (buffer-file-name (current-buffer))
             (or (not (magit-blame-mode-variable))
                 (buffer-read-only? (current-buffer))))
      (interactive (list (magit-blame-arguments)))
      (when (magit-buffer-file-name-value)
        (user-error "Blob buffers aren't supported"))
      (set!magit-blame--style
       (assq (*magit-blame-echo-style*) (*magit-blame-styles*)))
      (parameterize ((*magit-blame-disable-modes*
                      (cons 'eldoc-mode (*magit-blame-disable-modes*))))
        (if (not (magit-blame-mode-variable))
            (let ((*magit-blame-read-only* #f))
              (magit-blame--pre-blame-assert 'addition)
              (magit-blame--pre-blame-setup  'addition)
              (magit-blame--run args))
            (begin
              (read-only-mode -1)
              (magit-blame--update-overlays)))))

    (transient-define-suffix magit-blame-addition (args)
      "For each line show the revision in which it was added."
      (interactive (list (magit-blame-arguments)))
      (magit-blame--pre-blame-assert 'addition)
      (magit-blame--pre-blame-setup  'addition)
      (magit-blame--run args))

    (transient-define-suffix magit-blame-removal (args)
      "For each line show the revision in which it was removed."
      :if-nil 'buffer-file-name
      (interactive (list (magit-blame-arguments)))
      (unless (magit-buffer-file-name-value)
        (user-error "Only blob buffers can be blamed in reverse"))
      (magit-blame--pre-blame-assert 'removal)
      (magit-blame--pre-blame-setup  'removal)
      (magit-blame--run args))

    (transient-define-suffix magit-blame-reverse (args)
      "For each line show the last revision in which it still exists."
      :if-nil 'buffer-file-name
      (interactive (list (magit-blame-arguments)))
      (unless (magit-buffer-file-name-value)
        (user-error "Only blob buffers can be blamed in reverse"))
      (magit-blame--pre-blame-assert 'final)
      (magit-blame--pre-blame-setup  'final)
      (magit-blame--run args))

    (define (magit-blame--pre-blame-assert type)
      (unless (magit-toplevel)
        (magit--not-inside-repository-error))
      (cond ((and (magit-blame-mode-variable)
                  (eq? type (magit-blame-type)))
             (let ((chunk (magit-current-blame-chunk)))
               (if chunk
                   (unless (oref chunk prev-rev)
                     (user-error "Chunk has no further history"))
                   (message "Still blaming, commit data not available yet"))))
            ((not (magit-file-relative-name
                   #f (not (buffer-file-name (current-buffer)))))
             (if (buffer-file-name (current-buffer))
                 (user-error "Buffer isn't visiting a tracked file")
                 (user-error "Buffer isn't visiting a file")))))

    (define (magit-blame--pre-blame-setup type)
      (when (magit-blame-mode-variable)
        (if (eq? type (magit-blame-type))
            (let ((style (magit-blame--style)))
              (magit-blame-visit-other-file)
              (set!magit-blame--style style)
              (set!magit-blame-recursive-p #t)
              ;; Set window-start for the benefit of quickstart.
              (redisplay-frames!))
            (magit-blame--remove-overlays)))
      (set!magit-blame-type type))

    (define-command (magit-blame-visit-other-file)
      "Visit another blob related to the current chunk."
      (interactive '())
      (let* ((chunk (magit-current-blame-chunk))
             (prev-rev (oref chunk prev-rev))
             (prev-file (oref chunk prev-file))
             (orig-line (oref chunk orig-line)))
        (unless prev-rev
          (user-error "Chunk has no further history"))
        (magit-with-toplevel
          (magit-find-file prev-rev prev-file))
        ;; TODO Adjust line like magit-diff-visit-file.
        (goto-char (point-min))
        (forward-line (- orig-line 1))))

    (define-command (magit-blame-visit-file)
      "Visit the blob related to the current chunk."
      (interactive '())
      (let* ((chunk (magit-current-blame-chunk))
             (orig-rev (oref chunk orig-rev))
             (orig-file (oref chunk orig-file))
             (orig-line (oref chunk orig-line)))
        (magit-with-toplevel
          (magit-find-file orig-rev orig-file))
        (goto-char (point-min))
        (forward-line (- orig-line 1))))

    (transient-define-suffix magit-blame-quit ()
      "Turn off Magit-Blame mode.
If the buffer was created during a recursive blame,
then also kill the buffer."
      :if-non-nil 'magit-blame-mode
      (interactive '())
      (magit-blame-mode -1)
      (when (magit-blame-recursive-p)
        (kill-buffer)))

    (define-command (magit-blame-next-chunk)
      "Move to the next chunk."
      (interactive '())
      (let ((next (next-single-char-property-change (point) 'magit-blame-chunk)))
        (if next
            (goto-char next)
            (user-error "No more chunks"))))

    (define-command (magit-blame-previous-chunk)
      "Move to the previous chunk."
      (interactive '())
      (let ((prev (previous-single-char-property-change (point) 'magit-blame-chunk)))
        (if prev
            (goto-char prev)
            (user-error "No more chunks"))))

    (define-command (magit-blame-next-chunk-same-commit . previous-arg)
      "Move to the next chunk from the same commit.
\n(fn)"
      (interactive '())
      (let ((previous (and (pair? previous-arg) (car previous-arg))))
        (let ((rev (oref (magit-current-blame-chunk) orig-rev)))
          (if rev
              (let ((pos (point)) (ov #f))
                (save-excursion
                  (while-e (and (not ov)
                              (not (= pos (if previous (point-min) (point-max))))
                              (begin
                                (set! pos ((if previous
                                               previous-single-char-property-change
                                               next-single-char-property-change)
                                           pos 'magit-blame-chunk))
                                #t))
                    (let ((o (magit-blame--overlay-at pos)))
                      (when (and o
                                 (let ((c (magit-blame-chunk-at pos)))
                                   (and c (equal? (oref c orig-rev) rev))))
                        (set! ov o)))))
                (if ov
                    (goto-char (overlay-start ov))
                    (user-error "No more chunks from same commit")))
              (user-error "This chunk hasn't been blamed yet")))))

    (define-command (magit-blame-previous-chunk-same-commit)
      "Move to the previous chunk from the same commit."
      (interactive '())
      (magit-blame-next-chunk-same-commit previous-single-char-property-change))

    (define-command (magit-blame-cycle-style)
      "Change how blame information is visualized.
Cycle through the elements of option `magit-blame-styles'."
      (interactive '())
      (set!magit-blame--style
       (or (cadr (cl-member (car (magit-blame--style))
                            (*magit-blame-styles*) ':key car))
           (car (*magit-blame-styles*))))
      (magit-blame--update-margin)
      (magit-blame--update-overlays))

    (define-command (magit-blame-copy-hash)
      "Save hash of the current chunk's commit to the kill ring.

When the region is active, then save the region's content
instead of the hash, like `kill-ring-save' would."
      (interactive '())
      (if (use-region-p)
          (call-interactively 'copy-region-as-kill)
          (kill-new (message "%s" (oref (magit-current-blame-chunk) orig-rev)))))

    ;;----------------------------------------------------------------
    ;; Menu - `:928-975'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-blame ()
      "Show the commits that added or removed lines in the visited file."
      :man-page "git-blame"
      :value '("-w")
      #("Arguments"
        ("-w" "Ignore whitespace" "-w")
        ("-r" "Do not treat root commits as boundaries" "--root")
        ("-P" "Follow only first parent" "--first-parent")
        (magit-blame:-M)
        (magit-blame:-C))
      #("Actions"
        ("b" "Show commits adding lines" magit-blame-addition)
        ("r" "Show commits removing lines" magit-blame-removal)
        ("f" "Show last commits that still have lines" magit-blame-reverse)
        ("m" "Blame echo" magit-blame-echo)
        ("q" "Quit blaming" magit-blame-quit))
      #("Refresh"
        :if-non-nil magit-blame-mode
        ("c" "Cycle style" magit-blame-cycle-style :transient #t)))

    (define (magit-blame-arguments)
      (transient-args 'magit-blame))

    (transient-define-argument magit-blame:-M ()
      :description "Detect lines moved or copied within a file"
      :class 'transient-option
      :argument "-M"
      :allow-empty #t
      :reader transient-read-number-N+)

    (transient-define-argument magit-blame:-C ()
      :description "Detect lines moved or copied between files"
      :class 'transient-option
      :argument "-C"
      :allow-empty #t
      :reader transient-read-number-N+)

    ;;----------------------------------------------------------------
    ;; Utilities - `:979-1010'.
    ;;----------------------------------------------------------------

    (define (magit-blame-maybe-update-revision-buffer)
      (let ((chunk  (magit-current-blame-chunk)))
        (when chunk
          (let ((commit (oref chunk orig-rev))
                (buffer (magit-get-mode-buffer 'magit-revision-mode #f #t)))
            (when (and commit buffer)
              (if (magit--update-revision-buffer)
                  (set!magit--update-revision-buffer (list commit buffer))
                  (begin
                    (set!magit--update-revision-buffer (list commit buffer))
                    (run-with-idle-timer
                     (magit-update-other-window-delay) #f
                     (lambda ()
                       (let* ((state (magit--update-revision-buffer))
                              (rev (car state))
                              (buf (cadr state)))
                         (set!magit--update-revision-buffer #f)
                         (when (buffer-live-p buf)
                           (let ((*magit-display-buffer-noselect* #t))
                             (apply magit-show-commit rev
                                    (magit-diff-arguments 'magit-revision-mode))))))))))))))

    ;; The hook's standard, installed where its functions exist.
    (magit-blame-goto-chunk-hook
     (list magit-blame-maybe-update-revision-buffer
           magit-blame-maybe-show-message))))