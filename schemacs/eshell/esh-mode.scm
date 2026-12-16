(define-library (schemacs eshell esh-mode)
  ;; GNU Emacs's `lisp/eshell/esh-mode.el' in the file's order.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;   * Options are starred `define-custom' parameters, read by calling;
  ;;     hooks keep Emacs's unstarred names.  `eshell-non-interactive-p`
  ;;     is let-bound in eshell.el, so it is `*eshell-non-interactive-p*'.
  ;;   * Emacs's `eshell-mode` is both a command and a variable (a Lisp-2
  ;;     name).  In this Lisp-1 the command keeps the name and the
  ;;     buffer-local flag is the accessor pair
  ;;     `eshell-mode-variable' / `set!eshell-mode-variable'.
  ;;   * `print-length' and `print-level' are stored in the buffer's slots,
  ;;     but the printer reads `*print-length*' / `*print-level*' (the
  ;;     parameters in `print.scm'); `max-lisp-eval-depth' and
  ;;     `scroll-conservatively' have no counterpart and are not set.
  ;;   * `mode-line-format` is this tree's buffer-local accessor pair in
  ;;     `xdisp.scm'.  The default format spells the front-space element as
  ;;     `(:eval mode-line-front-space)` rather than Emacs's symbol, so the
  ;;     mode-line edit finds either spelling and replaces the next element
  ;;     with `eshell-command-running-string`.
  ;;   * `filter-buffer-substring-function` has no `(local ...)` nadvice
  ;;     place; the wrapper is installed on the buffer's slot directly, as
  ;;     magit-section does.
  ;;   * `eshell-intercept-commands` reads `this-command` as the command
  ;;     procedure and gets its name from the command table; `last-input-event`
  ;;     is `*last-read-event*`; `eshell-self-insert-command` is set as the
  ;;     procedure itself.
  ;;   * `eshell-find-tag` is obsolete in Emacs 31 and needs etags, which is
  ;;     not ported: it signals by name.
  ;;   * `eshell-bookmark-jump` calls `eshell` through the seam
  ;;     `*eshell-function*` (installed by eshell.scm, which imports this
  ;;     library).
  ;;   * `widen`/`narrow-to-region`, field motions and invisible text are
  ;;     the tree's own primitives; `inhibit-field-text-motion` is the
  ;;     parameter `*inhibit-field-text-motion*`; `buffer-read-only` lets
  ;;     are `parameterize ((*inhibit-read-only* #t))`.

  (import
    (scheme base)
    (only (guile) catch throw while procedure-name)
    (only (scheme cxr) caddr)
    (only (schemacs custom) define-custom defgroup custom-add-option)
    (only (schemacs core syntax-macros) when-e unless-e cond-e dolist dotimes)
    (only (schemacs core byte-run)
          make-obsolete define-obsolete-function-alias make-obsolete-variable)
    (only (schemacs core timer) run-at-time)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs fns) concat copy-sequence mapcar %length %substring)
    (only (schemacs character) char-to-string)
    (only (schemacs syntax)
          modify-syntax-entry char-syntax standard-syntax-table)
    (only (schemacs chartab) map-char-table)
    (only (schemacs subr)
          make-syntax-table ignore run-hooks run-hook-with-args
          add-hook remove-hook error-message-string)
    (only (schemacs abbrev)
          define-abbrev-table abbrev-table-named set!local-abbrev-table)
    (only (schemacs buffer)
          current-buffer buffer-local-value set-buffer-local-value!
          local-variable-p set!buffer-tab-width set!buffer-auto-fill-function
          bury-buffer buffer-live-p set-buffer save-current-buffer
          with-current-buffer erase-buffer
          default-directory call-with-buffer-local
          *kill-buffer-hook* *inhibit-read-only* *case-fold-search*)
    (only (schemacs insdel) *inhibit-modification-hooks*)
    (only (schemacs editfns)
          point point-min point-max goto-char insert insert-and-inherit
          insert-before-markers-and-inherit delete-region buffer-substring
          buffer-substring-no-properties widen narrow-to-region save-excursion
          eobp bobp bolp eolp char-after char-before point-marker
          line-beginning-position line-end-position forward-line
          message format with-demoted-errors *inhibit-field-text-motion*)
    (only (schemacs marker)
          make-marker set-marker marker-position markerp)
    (only (schemacs textprop)
          get-text-property add-text-properties invisible-p)
    (only (schemacs search) re-search-forward)
    (only (schemacs process) process-name process-send-string)
    (only (schemacs cmds)
          forward-char backward-char beginning-of-line end-of-line
          delete-char self-insert-command)
    (only (schemacs simple)
          backward-kill-word copy-region-as-kill kill-ring-save kill-region
          count-lines line-move mark push-mark yank move-beginning-of-line
          fundamental-mode filter-buffer-substring-function
          *this-command* *last-command*)
    (only (schemacs frame)
          *pre-command-hook* *post-command-hook* selected-window
          window-buffer window-start set-window-start recenter window-size
          select-window)
    (only (schemacs window)
          get-buffer-window-list with-selected-window walk-windows)
    (only (schemacs xdisp)
          mode-line-format set!mode-line-format force-mode-line-update)
    (only (schemacs keyboard)
          where-is-internal *last-read-event*)
    (only (schemacs command)
          define-command *last-command-event* called-interactively?
          command-record-of command-name)
    (only (schemacs symbol-props) get put)
    (only (schemacs process)
          process-send-string process-name)
    (only (schemacs auth-source) read-passwd)
    (only (schemacs bookmark)
          bookmark-prop-get set!bookmark-make-record-function)
    (only (schemacs ansi-color)
          *ansi-color-apply-face-function*
          ansi-color-apply-on-region
          ansi-color-apply-text-property-face)
    (only (schemacs international mule-conf)
          *password-word-equivalents* *password-colon-equivalents*)
    (only (schemacs files) locate-user-emacs-file kill-buffer)
    (only (schemacs dispnew) ding)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs fileio)
          expand-file-name file-exists-p directory-file-name
          file-name-nondirectory file-name-directory)
    ;; Eshell core modules
    (only (schemacs eshell esh-util)
          eshell-condition-case eshell--mark-as-output
          eshell--unmark-string-as-output eshell-subgroups
          eshell-make-private-directory eshell-task-status)
    (only (schemacs eshell esh-module)
          eshell-load-modules eshell-initialize-modules eshell-using-module
          eshell-modules-list set!eshell-modules-list *eshell-modules-list*)
    (only (schemacs eshell esh-arg)
          eshell-parse-arguments)
    (only (schemacs eshell esh-io)
          eshell-output-object-to-target eshell-output-region-to-target
          eshell-send-eof-to-target *eshell-current-handles*
          *eshell-interactive-print-function*)
    (only (schemacs eshell esh-proc)
          eshell-query-kill-processes
          *eshell-reset-function* *eshell-interactive-output-filter-function*
          *eshell-tail-process-function*)
    (only (schemacs eshell esh-cmd)
          eshell-head-process eshell-parse-command eshell-invoke-directly-p
          eshell-eval-command eshell-do-eval eshell-last-command-name
          eshell-last-arguments eshell-pre-command-hook
          eshell-post-command-hook eshell-foreground-command)
    (only (schemacs eshell esh-var)
          eshell-envvar-names eshell-get-variable))

  (export
   ;; options and hooks
   eshell-mode-unload-hook eshell-mode-hook eshell-first-time-mode-hook
   eshell-after-initialize-hook eshell-exit-hook
   eshell-input-filter-functions eshell-expand-input-functions
   eshell-output-filter-functions eshell-preoutput-filter-functions
   *eshell-kill-on-exit* *eshell-send-direct-to-subprocesses*
   *eshell-scroll-to-bottom-on-input* *eshell-scroll-to-bottom-on-output*
   *eshell-scroll-show-maximum-output* *eshell-buffer-maximum-lines*
   eshell-scroll-to-bottom-on-input set!eshell-scroll-to-bottom-on-input
   eshell-scroll-to-bottom-on-output set!eshell-scroll-to-bottom-on-output
   eshell-scroll-show-maximum-output set!eshell-scroll-show-maximum-output
   *eshell-password-prompt-regexp* *eshell-skip-prompt-function*
   *eshell-status-in-mode-line* *eshell-directory-name*
   ;; variables
   eshell-password-prompt-max-length eshell-first-time-p
   *eshell-non-interactive-p* eshell-mode-variable set!eshell-mode-variable
   eshell-command-running-string set!eshell-command-running-string
   eshell-last-input-start set!eshell-last-input-start
   eshell-last-input-end set!eshell-last-input-end
   eshell-last-output-start set!eshell-last-output-start
   eshell-last-output-block-begin set!eshell-last-output-block-begin
   eshell-last-output-end set!eshell-last-output-end
   eshell-currently-handling-window
   eshell-mode-syntax-table eshell-mode-map eshell-command-map
   eshell-command-repeat-map
   ;; functions and commands
   eshell-kill-buffer-function eshell-mode
   eshell-command-started eshell-command-finished
   eshell-toggle-direct-send eshell-self-insert-command
   eshell-intercept-commands eshell-find-tag
   eshell-move-argument eshell-forward-argument eshell-backward-argument
   eshell-repeat-argument eshell-push-command-mark eshell-goto-input-start
   eshell-interactive-print eshell-begin-on-new-line eshell-reset
   eshell-parse-command-input eshell-update-markers eshell-queue-input
   eshell-send-input eshell-send-eof-to-process eshell-kill-new
   eshell-interactive-filter eshell-interactive-output-filter
   eshell-run-output-filters eshell-preinput-scroll-to-bottom
   eshell-postoutput-scroll-to-bottom eshell-beginning-of-input
   eshell-beginning-of-output eshell-end-of-output eshell-delete-output
   eshell-show-output eshell-mark-output eshell-kill-input
   eshell-show-maximum-output eshell-clear eshell/clear
   eshell/clear-scrollback eshell-get-old-input eshell-copy-old-input
   eshell/exit eshell-life-is-too-much eshell-truncate-buffer
   eshell-send-invisible eshell-watch-for-password-prompt
   eshell-handle-control-codes eshell-handle-ansi-color
   eshell-bookmark-name eshell-bookmark-make-record eshell-bookmark-jump
   *eshell-function*)

  (begin

    ;;--------------------------------------------------------------
    ;; Small helpers
    ;;--------------------------------------------------------------

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (define (%nil? x)
      (or (not x) (null? x)))

    (define (%pos p)
      (if (markerp p) (marker-position p) p))

    ;;--------------------------------------------------------------
    ;; Group and user options
    ;;--------------------------------------------------------------

    (defgroup eshell-mode ()
      "This module contains code for handling input from the user."
      :tag "User interface"
      :group 'eshell)

    (define-custom eshell-mode-unload-hook '()
      "A hook that gets run when `eshell-mode' is unloaded."
      :type 'hook :group 'eshell-mode)
    (make-obsolete-variable 'eshell-mode-unload-hook #f "30.1")

    (define-custom eshell-mode-hook '()
      "A hook that gets run when `eshell-mode' is entered."
      :type 'hook :group 'eshell-mode)

    (define-custom eshell-first-time-mode-hook '()
      "A hook that gets run the first time `eshell-mode' is entered.
That is to say, the first time during an Emacs session."
      :type 'hook :group 'eshell-mode)

    (define-custom eshell-after-initialize-hook '()
      "A hook that gets run after an Eshell session has been fully initialized."
      :type 'hook :version "31.1" :group 'eshell-mode)

    (define-custom eshell-exit-hook '()
      "A hook that is run whenever `eshell' is exited.
This hook is only run if exiting actually kills the buffer."
      :version "24.1" :type 'hook :group 'eshell-mode)

    (define-custom *eshell-kill-on-exit* #t
      "If non-nil, kill the Eshell buffer on the `exit' command.
Otherwise, the buffer will simply be buried."
      :type 'boolean :group 'eshell-mode)

    (define-custom eshell-input-filter-functions '()
      "Functions to call before input is processed.
The input is contained in the region from `eshell-last-input-start' to
`eshell-last-input-end'."
      :type 'hook :group 'eshell-mode)

    (define-custom *eshell-send-direct-to-subprocesses* #f
      "If t, send any input immediately to a subprocess."
      :type 'boolean :group 'eshell-mode)

    (define-custom eshell-expand-input-functions '()
      "Functions to call before input is parsed.
Each function is passed two arguments, which bounds the region of the
current input text."
      :type 'hook :group 'eshell-mode)

    (define-custom *eshell-scroll-to-bottom-on-input* #f
      "Controls whether input to interpreter causes window to scroll.
If nil, then do not scroll.  If t or `all', scroll all windows showing
buffer.  If `this', scroll only the selected window.

See `eshell-preinput-scroll-to-bottom'."
      :type '(radio (const :tag "Do not scroll Eshell windows" nil)
                    (choice :tag "Scroll all windows showing the buffer"
                            :value all
                            (const t)
                            (const all))
                    (const :tag "Scroll only the selected window" this))
      :group 'eshell-mode)

    (define-custom *eshell-scroll-to-bottom-on-output* #f
      "Controls whether interpreter output causes window to scroll.
If nil, then do not scroll.  If t or `all', scroll all windows showing
buffer.  If `this', scroll only the selected window.  If `others',
scroll only those that are not the selected window.

See variable `eshell-scroll-show-maximum-output' and function
`eshell-postoutput-scroll-to-bottom'."
      :type '(radio (const :tag "Do not scroll Eshell windows" nil)
                    (choice :tag "Scroll all windows showing the buffer"
                            :value all
                            (const t)
                            (const all))
                    (const :tag "Scroll only the selected window" this)
                    (const :tag "Scroll all windows other than selected" others))
      :group 'eshell-mode)

    (define-custom *eshell-scroll-show-maximum-output* #t
      "Controls how interpreter output causes window to scroll.
If non-nil, then show the maximum output when the window is scrolled.

See variable `eshell-scroll-to-bottom-on-output' and function
`eshell-postoutput-scroll-to-bottom'."
      :type 'boolean :group 'eshell-mode)

    ;; These three options are `setq-local`-ed by `eshell-smart` and read
    ;; through `call-with-buffer-local`-style dynamic binding in Emacs, so
    ;; the starred parameter is the global default and the unstarred
    ;; accessor pair is the buffer-local value.
    (define (eshell-scroll-to-bottom-on-input)
      (buffer-local-value (current-buffer) 'eshell-scroll-to-bottom-on-input
                          (*eshell-scroll-to-bottom-on-input*)))
    (define (set!eshell-scroll-to-bottom-on-input v)
      (set-buffer-local-value! (current-buffer)
                               'eshell-scroll-to-bottom-on-input v))
    (define (eshell-scroll-to-bottom-on-output)
      (buffer-local-value (current-buffer) 'eshell-scroll-to-bottom-on-output
                          (*eshell-scroll-to-bottom-on-output*)))
    (define (set!eshell-scroll-to-bottom-on-output v)
      (set-buffer-local-value! (current-buffer)
                               'eshell-scroll-to-bottom-on-output v))
    (define (eshell-scroll-show-maximum-output)
      (buffer-local-value (current-buffer) 'eshell-scroll-show-maximum-output
                          (*eshell-scroll-show-maximum-output*)))
    (define (set!eshell-scroll-show-maximum-output v)
      (set-buffer-local-value! (current-buffer)
                               'eshell-scroll-show-maximum-output v))

    (define-custom *eshell-buffer-maximum-lines* 1024
      "The maximum size in lines for eshell buffers.
Eshell buffers are truncated from the top to be no greater than this
number, if the function `eshell-truncate-buffer' is on
`eshell-output-filter-functions'."
      :type 'natnum :group 'eshell-mode)

    ;; The standard is installed after the functions it names are
    ;; defined (a `define-custom` evaluates STANDARD when it runs).
    (define-custom eshell-output-filter-functions '()
      "Functions to call before output is displayed.
These functions are only called for output that is displayed
interactively (see `eshell-interactive-filter'), and not for
output which is redirected."
      :type 'hook :group 'eshell-mode)

    (define-custom eshell-preoutput-filter-functions '()
      "Functions to call before output is inserted into the buffer.
These functions get one argument, a string containing the text to be
inserted.  They return the string as it should be inserted."
      :type 'hook :group 'eshell-mode)

    (define-custom *eshell-password-prompt-regexp*
      (format "%s[^%s]*[%s]\\s *\\'"
              (regexp-opt (*password-word-equivalents*) #t)
              (apply string (*password-colon-equivalents*))
              (apply string (*password-colon-equivalents*)))
      "Regexp matching prompts for passwords in the inferior process.
This is used by `eshell-watch-for-password-prompt'."
      :type 'regexp :version "27.1" :group 'eshell-mode)

    (define-custom *eshell-skip-prompt-function* #f
      "A function called from beginning of line to skip the prompt."
      :type '(choice (const nil) function) :group 'eshell-mode)
    (make-obsolete-variable '*eshell-skip-prompt-function* #f "30.1")

    (define-custom *eshell-status-in-mode-line* #t
      "If non-nil, let the user know a command is running in the mode line."
      :type 'boolean :group 'eshell-mode)

    (define-custom *eshell-directory-name*
      (locate-user-emacs-file "eshell/" ".eshell/")
      "The directory where Eshell control files should be kept."
      :type 'directory :group 'eshell)

    ;;--------------------------------------------------------------
    ;; Internal variables (buffer-local state behind accessor pairs)
    ;;--------------------------------------------------------------

    (define eshell-password-prompt-max-length 256)
    ;; ^ GNU Emacs's `eshell-password-prompt-max-length' (esh-mode.el:212).

    (define eshell-first-time-p #t)
    ;; ^ `eshell-first-time-p' (esh-mode.el:217): a plain variable, set
    ;; only with `set!` in this library.

    (define *eshell-non-interactive-p* (make-parameter #f))
    ;; ^ `eshell-non-interactive-p' (esh-mode.el:220): `let`-bound by
    ;; eshell.el, so a parameter.

    (define (eshell-mode-variable)
      (buffer-local-value (current-buffer) 'eshell-mode #f))
    (define (set!eshell-mode-variable value)
      (set-buffer-local-value! (current-buffer) 'eshell-mode value))

    (define (eshell-command-running-string)
      (buffer-local-value (current-buffer) 'eshell-command-running-string
                          "--"))
    (define (set!eshell-command-running-string value)
      (set-buffer-local-value! (current-buffer)
                               'eshell-command-running-string value))

    (define (eshell-last-input-start)
      (buffer-local-value (current-buffer) 'eshell-last-input-start #f))
    (define (set!eshell-last-input-start value)
      (set-buffer-local-value! (current-buffer) 'eshell-last-input-start value))

    (define (eshell-last-input-end)
      (buffer-local-value (current-buffer) 'eshell-last-input-end #f))
    (define (set!eshell-last-input-end value)
      (set-buffer-local-value! (current-buffer) 'eshell-last-input-end value))

    (define (eshell-last-output-start)
      (buffer-local-value (current-buffer) 'eshell-last-output-start #f))
    (define (set!eshell-last-output-start value)
      (set-buffer-local-value! (current-buffer) 'eshell-last-output-start
                               value))

    (define (eshell-last-output-block-begin)
      (buffer-local-value (current-buffer) 'eshell-last-output-block-begin #f))
    (define (set!eshell-last-output-block-begin value)
      (set-buffer-local-value! (current-buffer)
                               'eshell-last-output-block-begin value))

    (define (eshell-last-output-end)
      (buffer-local-value (current-buffer) 'eshell-last-output-end #f))
    (define (set!eshell-last-output-end value)
      (set-buffer-local-value! (current-buffer) 'eshell-last-output-end value))

    (define eshell-currently-handling-window #f)

    (define-abbrev-table 'eshell-mode-abbrev-table '())

    (define eshell-mode-syntax-table
      (let ((st (make-syntax-table)))
        (let loop ((i 0))
          (when (< i 48)
            (modify-syntax-entry (integer->char i) "_   " st)
            (loop (+ i 1))))
        (let loop ((i 58))
          (when (< i 65)
            (modify-syntax-entry (integer->char i) "_   " st)
            (loop (+ i 1))))
        (let loop ((i 91))
          (when (< i 97)
            (modify-syntax-entry (integer->char i) "_   " st)
            (loop (+ i 1))))
        (let loop ((i 123))
          (when (< i 128)
            (modify-syntax-entry (integer->char i) "_   " st)
            (loop (+ i 1))))
        (modify-syntax-entry #\space "    " st)
        (modify-syntax-entry #\tab "    " st)
        (modify-syntax-entry #\page "    " st)
        (modify-syntax-entry #\newline ">   " st)
        ;; Give CR the same syntax as newline, for selective-display.
        (modify-syntax-entry #\return ">   " st)
        (modify-syntax-entry #\` "'   " st)
        (modify-syntax-entry #\' "'   " st)
        (modify-syntax-entry #\, "'   " st)
        (modify-syntax-entry #\. "_   " st)
        (modify-syntax-entry #\- "_   " st)
        (modify-syntax-entry #\| ".   " st)
        (modify-syntax-entry #\# "'   " st)
        (modify-syntax-entry #\" "\"    " st)
        (modify-syntax-entry #\\ "/   " st)
        (modify-syntax-entry #\( "()  " st)
        (modify-syntax-entry #\) ")(  " st)
        (modify-syntax-entry #\{ "(}  " st)
        (modify-syntax-entry #\} "){  " st)
        (modify-syntax-entry #\[ "(]  " st)
        (modify-syntax-entry #\] ")[  " st)
        ;; All non-word multibyte characters should be `symbol'.
        (map-char-table
         (lambda (key _val)
           (when (if (pair? key)
                     (and (>= (car key) 128)
                          (not (char=? (char-syntax (car key)) #\w)))
                     (and (>= key 256)
                          (not (char=? (char-syntax key) #\w))))
             (modify-syntax-entry key "_   " st)))
         (standard-syntax-table))
        st))

    ;;--------------------------------------------------------------
    ;; Functions (Emacs's file order)
    ;;--------------------------------------------------------------

    (define (eshell-kill-buffer-function)
      "Function added to `kill-buffer-hook' in Eshell buffers.
This runs the function `eshell-kill-processes-on-exit',
and the hook `eshell-exit-hook'."
      (and (not (memq eshell-query-kill-processes
                      (or (eshell-exit-hook) '())))
           (eshell-query-kill-processes))
      (run-hooks eshell-exit-hook))

    (define (eshell-command-started)
      "Indicate in the mode line that a command has started."
      (set!eshell-command-running-string "**")
      (force-mode-line-update))

    (define (eshell-command-finished)
      "Indicate in the mode line that a command has finished."
      (set!eshell-command-running-string "--")
      (force-mode-line-update))

    (define-command (eshell-toggle-direct-send)
      "Toggle sending input directly to the current subprocess."
      (interactive)
      (if (*eshell-send-direct-to-subprocesses*)
          (begin
            (*eshell-send-direct-to-subprocesses* #f)
            (remove-hook *pre-command-hook* eshell-intercept-commands #t)
            (message "Sending subprocess input on RET"))
          (begin
            (*eshell-send-direct-to-subprocesses* #t)
            (add-hook *pre-command-hook* eshell-intercept-commands #t #t)
            (message "Sending subprocess input directly"))))

    (define-command (eshell-self-insert-command)
      "Send the last input event directly to the subprocess."
      (interactive)
      (let* ((event (*last-command-event*))
             (char (if (symbol? event)
                       (get event 'ascii-character)
                       event)))
        (process-send-string (eshell-head-process) (char-to-string char))))

    (define (%command-name-string command)
      (cond ((and (procedure? command) (command-record-of command))
             (command-name (command-record-of command)))
            ((procedure? command)
             (let ((name (procedure-name command)))
               (if name (symbol->string name) "")))
            ((symbol? command) (symbol->string command))
            (else "")))

    (define (eshell-intercept-commands)
      "Turn a command into `eshell-self-insert-command' when direct send is on."
      (let ((last-input (*last-read-event*)))
        (when (and (%non-nil? (eshell-foreground-command))
                   (not (and (integer? last-input)
                             (memq last-input '(24 3)))))
          (let ((possible-events (where-is-internal (*this-command*)))
                (name (%command-name-string (*this-command*)))
                (intercept #t))
            (unless (and (> (string-length name) 7)
                         (string=? (substring name 0 7) "eshell-"))
              (let loop ((pes possible-events))
                (when (pair? pes)
                  (if (> (%length (car pes)) 1)
                      (begin
                        (set! intercept #f)
                        (set! possible-events '()))
                      (loop (cdr pes))))))
            (if intercept
                (*this-command* eshell-self-insert-command))))))

    (define (eshell-find-tag . rest)
      "A special version of `find-tag' that ignores whether the text is read-only."
      (make-obsolete 'eshell-find-tag 'xref-find-definition "27.1")
      (error "eshell-find-tag: etags is not ported"))

    (define (eshell-move-argument limit func property arg)
      "Move forward ARG arguments."
      (catch 'eshell-incomplete
        (lambda ()
          (eshell-parse-arguments
           (save-excursion (beginning-of-line) (point))
           (line-end-position)))
        (lambda (key . vals) (car vals)))
      (let ((pos (save-excursion
                   (func 1)
                   (let loop ()
                     (when (and (> arg 0) (not (= (point) limit)))
                       (if (get-text-property (point) property)
                           (set! arg (- arg 1)))
                       (when (> arg 0)
                         (func 1))
                       (loop)))
                   (point))))
        (goto-char pos)
        (if (and (eq? func forward-char)
                 (= (+ 1 pos) limit))
            (forward-char 1))))

    (define-command (eshell-forward-argument . rest)
      "Move forward ARG arguments."
      (interactive "p")
      (eshell-move-argument (point-max) forward-char 'arg-end
                            (if (pair? rest) (car rest) #f)))

    (define-command (eshell-backward-argument . rest)
      "Move backward ARG arguments."
      (interactive "p")
      (eshell-move-argument (point-min) backward-char 'arg-begin
                            (if (pair? rest) (car rest) #f)))

    (define-command (eshell-repeat-argument . rest)
      "Insert the previous argument again."
      (interactive "p")
      (let ((arg (if (pair? rest) (car rest) #f)))
        (let ((begin (save-excursion
                       (eshell-backward-argument arg)
                       (point))))
          (kill-ring-save begin (point))
          (yank))))

    (define-obsolete-function-alias eshell-bol beginning-of-line "30.1")

    (define (eshell-push-command-mark)
      "Push a mark at the end of the last input text."
      (push-mark (- (marker-position (eshell-last-input-end)) 1) #t))

    (define (eshell-goto-input-start)
      "Goto the start of the last command input."
      (goto-char (eshell-last-input-start)))

    (define (eshell-interactive-print string)
      "Print STRING to the eshell display buffer."
      (when-e string
        (eshell-interactive-output-filter #f string)))

    (define (eshell-begin-on-new-line)
      "Output a newline if not at beginning of line."
      (save-excursion
        (goto-char (%pos (eshell-last-output-end)))
        (if (bolp)
            #f
            (eshell-interactive-print "\n"))))

    (define (eshell-reset . rest)
      "Output a prompt on a new line, aborting any current input.
If NO-HOOKS is non-nil, then `eshell-post-command-hook' won't be run."
      (let ((no-hooks (if (pair? rest) (car rest) #f)))
        (goto-char (point-max))
        (set!eshell-last-input-start (point-marker))
        (set!eshell-last-input-end (point-marker))
        (set!eshell-last-output-start (point-marker))
        (set!eshell-last-output-block-begin (point))
        (set!eshell-last-output-end (point-marker))
        (eshell-begin-on-new-line)
        (unless (%non-nil? no-hooks)
          (run-hooks eshell-post-command-hook)
          (goto-char (point-max)))))

    (define (eshell-parse-command-input beg end . rest)
      "Parse the command input from BEG to END.
The difference is that `eshell-parse-command' expects a complete
command string (and will error if it doesn't get one), whereas this
function will inform the caller whether more input is required.

If nil is returned, more input is necessary (probably because a
multi-line input string wasn't terminated properly).  Otherwise, it
will return the parsed command."
      (let ((args (if (pair? rest) (car rest) #f))
            (command #f))
        (let ((delim (catch 'eshell-incomplete
                       (lambda ()
                         (ignore
                          (set! command
                                (eshell-parse-command (cons beg end)
                                                      args #t))))
                       (lambda (key . vals) (car vals)))))
          (if delim
              (begin
                (message "Expecting completion of delimiter %s ..."
                         (if (pair? delim) (car delim) delim))
                #f)
              command))))

    (define (eshell-update-markers pmark)
      "Update the input and output markers relative to point and PMARK."
      (set-marker (eshell-last-input-start) pmark)
      (set-marker (eshell-last-input-end) (point))
      (set-marker (eshell-last-output-end) (point)))

    (define-command (eshell-queue-input . rest)
      "Queue the current input text for execution by Eshell.
Particularly, don't send the text to the current process, even if it's
waiting for input."
      (interactive "P")
      (eshell-send-input (if (pair? rest) (car rest) #f) #t))

    (define-command (eshell-send-input . rest)
      "Send the input received to Eshell for parsing and processing."
      (interactive "P")
      (let* ((use-region (if (pair? rest) (car rest) #f))
             (queue-p (if (and (pair? rest) (pair? (cdr rest)))
                          (cadr rest) #f))
             (no-newline (if (and (pair? rest) (pair? (cdr rest))
                                  (pair? (cddr rest)))
                             (caddr rest) #f))
             (proc-running-p (eshell-head-process))
             (send-to-process-p
              (and proc-running-p (not (%non-nil? queue-p)))))
        (unless (and send-to-process-p
                     (not (eq? (eshell-task-status (eshell-head-process))
                               'run)))
          (if (or send-to-process-p
                  (>= (point) (%pos (eshell-last-output-end))))
              (goto-char (point-max))
              (let ((copy (eshell-get-old-input use-region)))
                (goto-char (%pos (eshell-last-output-end)))
                (insert-and-inherit copy)))
          (unless (or (%non-nil? no-newline)
                      (and (*eshell-send-direct-to-subprocesses*)
                           send-to-process-p))
            (insert-before-markers-and-inherit #\newline))
          ;; Delete and reinsert input.  This seems like a no-op, except
          ;; for the resulting entries in the undo list: undoing this
          ;; insertion will delete the region, moving the process mark
          ;; back to its original position.
          (let ((text (buffer-substring (%pos (eshell-last-output-end))
                                        (point))))
            (parameterize ((*inhibit-read-only* #t))
              (delete-region (%pos (eshell-last-output-end)) (point))
              (insert text)))
          (if send-to-process-p
              (begin
                (eshell-update-markers (eshell-last-output-end))
                (if (or (*eshell-send-direct-to-subprocesses*)
                        (= (%pos (eshell-last-input-start))
                           (%pos (eshell-last-input-end))))
                    (unless (%non-nil? no-newline)
                      (eshell-output-object-to-target
                       "\n" (eshell-head-process)))
                    (eshell-output-region-to-target
                     (%pos (eshell-last-input-start))
                     (%pos (eshell-last-input-end))
                     (eshell-head-process))))
              (if (= (%pos (eshell-last-output-end)) (point))
                  (run-hooks eshell-post-command-hook)
                  (let ((input #f))
                    (eshell-condition-case err
                        (begin
                          (set! input
                                (buffer-substring-no-properties
                                 (%pos (eshell-last-output-end))
                                 (- (point) 1)))
                          (run-hook-with-args eshell-expand-input-functions
                                              (eshell-last-output-end)
                                              (- (point) 1))
                          (let ((cmd (eshell-parse-command-input
                                      (eshell-last-output-end) (- (point) 1))))
                            (when-e (%non-nil? cmd)
                              (eshell-update-markers (eshell-last-output-end))
                              (set! input
                                    (buffer-substring-no-properties
                                     (%pos (eshell-last-input-start))
                                     (- (%pos (eshell-last-input-end)) 1)))
                              (run-hooks eshell-input-filter-functions)
                              (and (catch 'eshell-terminal
                                     (lambda ()
                                       (ignore
                                        (if (and (not proc-running-p)
                                                 (eshell-invoke-directly-p cmd))
                                            (eshell-do-eval cmd #t)
                                            (eshell-eval-command cmd input))))
                                     (lambda (key . vals) (car vals)))
                                   (eshell-life-is-too-much)))))
                      (error
                       (eshell-reset #t)
                       (eshell-interactive-print
                        (concat (error-message-string err) "\n"))
                       (run-hooks eshell-post-command-hook)
                       (insert-and-inherit (or input ""))))))))))

    (define-command (eshell-send-eof-to-process)
      "Send EOF to the currently-running \"head\" process."
      (interactive)
      (eshell-send-input #f #f #t)
      (when (eshell-head-process)
        (eshell-send-eof-to-target (eshell-head-process))))

    (define (eshell-kill-new)
      "Add the last input text to the kill ring."
      (kill-ring-save (eshell-last-input-start) (eshell-last-input-end)))

    (define (eshell-interactive-filter buffer string)
      "Send STRING to the interactive display, using BUFFER.
This is done after all necessary filtering has been done."
      (unless buffer (set! buffer (current-buffer)))
      (when (and string (buffer-live-p buffer))
        (with-current-buffer buffer
          (let ((functions (eshell-preoutput-filter-functions)))
            (while (and (%non-nil? functions) string)
              (set! string ((car functions) string))
              (set! functions (cdr functions))))
          (when string
            (let ((opoint (point))
                  (obeg (point-min))
                  (oend (point-max))
                  (nchars (%length string))
                  (ostart #f))
              (parameterize ((*inhibit-read-only* #t))
                (widen)
                (goto-char (%pos (eshell-last-output-end)))
                (set! ostart (point))
                (if (<= (point) opoint)
                    (set! opoint (+ opoint nchars)))
                (if (< (point) obeg)
                    (set! obeg (+ obeg nchars)))
                (if (<= (point) oend)
                    (set! oend (+ oend nchars)))
                ;; Let the ansi-color overlay hooks run.
                (parameterize ((*inhibit-modification-hooks* #f))
                  (insert string))
                (if (= (window-start (selected-window)) (point))
                    (set-window-start (selected-window)
                                      (- (point) nchars)))
                (set-marker (eshell-last-output-start) ostart)
                (set-marker (eshell-last-output-end) (point))
                (force-mode-line-update))
              (narrow-to-region obeg oend)
              (goto-char opoint)
              (eshell-run-output-filters))))))

    (define (eshell-interactive-output-filter buffer string)
      "Send STRING to the interactive display as command output, using BUFFER.
This is like `eshell-interactive-filter', but marks the inserted string
as command output (see `eshell--mark-as-output')."
      (parameterize
          ((eshell-output-filter-functions
            (cons (lambda ()
                    (eshell--mark-as-output
                     (%pos (eshell-last-output-start))
                     (%pos (eshell-last-output-end))))
                  (eshell-output-filter-functions))))
        (eshell-interactive-filter buffer string)))

    (define (eshell-run-output-filters)
      "Run the `eshell-output-filter-functions' on the current output."
      (save-current-buffer
        (lambda () (run-hooks eshell-output-filter-functions)))
      (set!eshell-last-output-block-begin
       (marker-position (eshell-last-output-end))))

    (define (eshell-preinput-scroll-to-bottom)
      "Go to the end of buffer in all windows showing it.
Movement occurs if point in the selected window is not after the
process mark, and `this-command' is an insertion command."
      (if (memq (*this-command*) (list self-insert-command yank))
          (let* ((selected (selected-window))
                 (current (current-buffer))
                 (scroll (eshell-scroll-to-bottom-on-input)))
            (if (< (point) (%pos (eshell-last-output-end)))
                (if (eq? scroll 'this)
                    (goto-char (point-max))
                    (walk-windows
                     (lambda (window)
                       (when (and (eq? (window-buffer window) current)
                                  (or (eq? scroll #t) (eq? scroll 'all)))
                         (select-window window)
                         (goto-char (point-max))
                         (select-window selected)))
                     #f #t))))))

    (define (eshell-postoutput-scroll-to-bottom)
      "Go to the end of buffer in all windows showing it.
Does not scroll if the current line is the last line in the buffer."
      (let* ((selected (selected-window))
             (current (current-buffer))
             (scroll (eshell-scroll-to-bottom-on-output)))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (dolist (window (get-buffer-window-list current #f #t))
              (with-selected-window window
                (when (and (< (point) (%pos (eshell-last-output-end)))
                           (or (eq? scroll #t) (eq? scroll 'all)
                               ;; Maybe user wants point to jump to end.
                               (and (eq? scroll 'this)
                                    (eq? selected window))
                               (and (eq? scroll 'others)
                                    (not (eq? selected window)))
                               ;; If point was at the end, keep it at end.
                               (>= (point)
                                   (%pos (eshell-last-output-start)))))
                  (goto-char (%pos (eshell-last-output-end))))
                ;; Optionally scroll so that the text ends at the bottom of
                ;; the window.
                (when (and (eshell-scroll-show-maximum-output)
                           (>= (point) (%pos (eshell-last-output-end))))
                  (save-excursion
                    (goto-char (point-max))
                    (recenter -1))))))
          (lambda () (set-buffer current)))))

    (define (eshell-beginning-of-input)
      "Return the location of the start of the previous input."
      (eshell-last-input-start))

    (define (eshell-beginning-of-output)
      "Return the location of the end of the previous output block."
      (eshell-last-input-end))

    (define (eshell-end-of-output)
      "Return the location of the end of the previous output block."
      (if (eshell-using-module 'eshell-prompt)
          (eshell-last-output-start)
          (eshell-last-output-end)))

    (define-command (eshell-delete-output . rest)
      "Delete all output from interpreter since last input.
If KILL is non-nil (interactively, the prefix), save the killed text in
the kill ring.

This command does not delete the prompt."
      (interactive "P")
      (let ((kill (if (pair? rest) (car rest) #f)))
        (save-excursion
          (goto-char (%pos (eshell-beginning-of-output)))
          (insert "*** output flushed ***\n")
          (when (%non-nil? kill)
            (copy-region-as-kill (point) (eshell-end-of-output)))
          (delete-region (point) (eshell-end-of-output)))))

    (define-obsolete-function-alias eshell-kill-output eshell-delete-output
      "30.1")

    (define-command (eshell-show-output . rest)
      "Display start of this batch of interpreter output at top of window.
Sets mark to the value of point when this command is run.
With a prefix argument, narrows region to last command output."
      (interactive "P")
      (let ((arg (if (pair? rest) (car rest) #f)))
        (goto-char (%pos (eshell-beginning-of-output)))
        (set-window-start
         (selected-window)
         (save-excursion
           (goto-char (%pos (eshell-beginning-of-input)))
           (line-beginning-position)))
        (if (%non-nil? arg)
            (narrow-to-region (%pos (eshell-beginning-of-output))
                              (%pos (eshell-end-of-output))))
        (eshell-end-of-output)))

    (define-command (eshell-mark-output . rest)
      "Display start of this batch of interpreter output at top of window.
Sets mark to the value of point when this command is run.
With a prefix argument, narrows region to last command output."
      (interactive "P")
      (push-mark (eshell-show-output (if (pair? rest) (car rest) #f))))

    (define-command (eshell-kill-input)
      "Kill all text from last stuff output by interpreter to point."
      (interactive)
      (if (> (point) (%pos (eshell-last-output-end)))
          (kill-region (%pos (eshell-last-output-end)) (point))
          (let ((here (point)))
            (beginning-of-line)
            (kill-region (point) here))))

    (define-command (eshell-show-maximum-output . rest)
      "Put the end of the buffer at the bottom of the window.
When run interactively, widen the buffer first."
      (interactive "p")
      (let ((interactive (if (pair? rest) (car rest) #f)))
        (if (%non-nil? interactive)
            (widen))
        (goto-char (point-max))
        (recenter -1)))

    (define-command (eshell-clear . rest)
      "Scroll contents of the Eshell window out of sight, leaving a blank window.
If CLEAR-SCROLLBACK is non-nil (interactively, with the prefix
argument), clear the scrollback contents."
      (interactive "P")
      (let ((clear-scrollback (if (pair? rest) (car rest) #f)))
        (cond
         ((%non-nil? clear-scrollback)
          (parameterize ((*inhibit-read-only* #t))
            (widen)
            (delete-region (point-min) (%pos (eshell-end-of-output)))))
         ((eshell-scroll-show-maximum-output)
          (save-excursion
            (goto-char (%pos (eshell-end-of-output)))
            (parameterize ((*inhibit-read-only* #t))
              (insert-and-inherit (make-string (window-size) #\newline))))
          (when (< (point) (%pos (eshell-last-output-end)))
            (goto-char (%pos (eshell-last-output-end)))))
         (else
          (when (< (point) (%pos (eshell-last-output-end)))
            (goto-char (%pos (eshell-last-output-end))))
          (set-window-start (selected-window)
                            (%pos (eshell-end-of-output)))))))

    (define-command (eshell/clear . rest)
      "Scroll contents of the Eshell window out of sight, leaving a blank window.
If CLEAR-SCROLLBACK is non-nil (interactively, with the prefix
argument), clear the scrollback contents."
      (interactive)
      (let ((clear-scrollback (if (pair? rest) (car rest) #f)))
        (cond
         ((%nil? (*eshell-current-handles*))
          (eshell-clear clear-scrollback))
         ((%non-nil? clear-scrollback)
          (parameterize ((*inhibit-read-only* #t))
            (erase-buffer)))
         ((eshell-scroll-show-maximum-output)
          (parameterize ((eshell-input-filter-functions '()))
            (ignore
             (eshell-interactive-print
              (make-string (window-size) #\newline)))))
         (else
          (recenter 0)))))

    (define (eshell/clear-scrollback)
      "Clear the scrollback content of the Eshell window."
      (eshell/clear #t))

    (define (eshell-get-old-input . rest)
      "Return the command input on the current line.
If USE-CURRENT-REGION is non-nil, return the current region."
      (let ((use-current-region (if (pair? rest) (car rest) #f)))
        (if (%non-nil? use-current-region)
            (let ((p (point))
                  (m (mark)))
              (buffer-substring (min (%pos p) (%pos m))
                                (max (%pos p) (%pos m))))
            (save-excursion
              (parameterize ((*inhibit-field-text-motion* #t))
                (end-of-line))
              (let ((end (point)))
                (parameterize ((*inhibit-field-text-motion* #f))
                  (beginning-of-line))
                (buffer-substring-no-properties (point) end))))))

    (define-command (eshell-copy-old-input)
      "Insert after prompt old input at point as new input to be edited."
      (interactive)
      (let ((input (eshell-get-old-input)))
        (goto-char (%pos (eshell-last-output-end)))
        (insert-and-inherit input)))

    (define-command (eshell/exit)
      "Leave or kill the Eshell buffer, depending on `eshell-kill-on-exit'."
      (interactive)
      (throw 'eshell-terminal #t))

    (define-command (eshell-life-is-too-much)
      "Kill the current buffer (or bury it).  Good-bye Eshell."
      (interactive)
      (if (not (*eshell-kill-on-exit*))
          (bury-buffer)
          (kill-buffer (current-buffer))))

    (define-command (eshell-truncate-buffer)
      "Truncate the buffer to `eshell-buffer-maximum-lines'.
This function could be on `eshell-output-filter-functions' or bound to
a key."
      (interactive)
      (save-excursion
        (goto-char (%pos (eshell-last-output-end)))
        (let ((lines (count-lines 1 (point)))
              (inhibit-read-only #t))
          (parameterize ((*inhibit-read-only* #t))
            (forward-line (- (*eshell-buffer-maximum-lines*)))
            (beginning-of-line)
            (let ((pos (point)))
              (if (bobp)
                  (if (called-interactively? eshell-truncate-buffer)
                      (message "Buffer too short to truncate")
                      #f)
                  (begin
                    (delete-region (point-min) (point))
                    (if (called-interactively? eshell-truncate-buffer)
                        (message
                         "Truncated buffer from %d to %d lines (%.1fk freed)"
                         lines (*eshell-buffer-maximum-lines*)
                         (/ pos 1024.0))))))))))

    (define-command (eshell-send-invisible)
      "Read a string without echoing.
Then send it to the process running in the current buffer."
      (interactive)
      (let ((str (read-passwd
                  (format "%s Password: "
                          (process-name (eshell-head-process))))))
        (if (string? str)
            (process-send-string (eshell-head-process)
                                 (concat str "\n"))
            (message "Warning: text will be echoed"))))

    (define (eshell-watch-for-password-prompt)
      "Prompt in the minibuffer for password and send without echoing."
      (when (eshell-head-process)
        (save-excursion
          (goto-char (max (eshell-last-output-block-begin)
                          (- (%pos (eshell-last-output-end))
                             eshell-password-prompt-max-length)))
          (when (parameterize ((*case-fold-search* #t))
                  (re-search-forward (*eshell-password-prompt-regexp*)
                                     (%pos (eshell-last-output-end)) #t))
            ;; Use `run-at-time' in order not to pause execution of the
            ;; process filter with a minibuffer.
            (run-at-time
             0 #f
             (lambda (current-buf)
               (with-current-buffer current-buf
                 (eshell-send-invisible)))
             (current-buffer))))))

    (define %eshell-control-code-regexp
      (string #\[ #\return #\alarm #\backspace #\]))

    (define (eshell-handle-control-codes)
      "Act properly when certain control codes are seen."
      (save-excursion
        (goto-char (eshell-last-output-block-begin))
        (unless (eolp)
          (beginning-of-line))
        (while (re-search-forward %eshell-control-code-regexp
                                  (%pos (eshell-last-output-end)) #t)
          (let ((char (char-before)))
            (cond
             ((char=? char #\return)
              (if (< (point) (%pos (eshell-last-output-end)))
                  (if (memv (char-after) (list #\newline #\return))
                      (delete-char -1)
                      (let ((end (point)))
                        (beginning-of-line)
                        (delete-region (point) end)))
                  (add-text-properties (- (point) 1) (point)
                                       (list 'invisible #t))))
             ((char=? char #\alarm)
              (delete-char -1)
              (ding))
             ((char=? char #\backspace)
              (delete-region (- (point) 2) (point))))))))

    (define (eshell-handle-ansi-color)
      "Handle ANSI color codes."
      (parameterize
          ((*ansi-color-apply-face-function*
            ansi-color-apply-text-property-face))
        (ansi-color-apply-on-region (%pos (eshell-last-output-start))
                                    (%pos (eshell-last-output-end)))))

    (define (eshell-bookmark-name)
      (format "eshell-%s"
              (file-name-nondirectory
               (directory-file-name
                (file-name-directory (default-directory))))))

    (define (eshell-bookmark-make-record)
      "Create a bookmark for the current Eshell buffer."
      (list (eshell-bookmark-name)
            (cons 'location (default-directory))
            (cons 'handler 'eshell-bookmark-jump)))

    (define *eshell-function*
      (make-parameter
       (lambda args (error "eshell is not loaded yet"))))

    (define (eshell-bookmark-jump bookmark)
      "Default bookmark handler for Eshell buffers."
      (call-with-buffer-local
       'default-directory
       (bookmark-prop-get bookmark 'location)
       (lambda () ((*eshell-function*)))))

    ;;--------------------------------------------------------------
    ;; Keymaps
    ;;--------------------------------------------------------------

    (defvar-keymap eshell-command-map
      :prefix 'eshell-command-map
      "M-o" 'eshell-mark-output
      "M-d" 'eshell-toggle-direct-send
      "C-a" 'move-beginning-of-line
      "C-b" 'eshell-backward-argument
      "C-e" 'eshell-show-maximum-output
      "C-f" 'eshell-forward-argument
      "C-m" 'eshell-copy-old-input
      "C-o" 'eshell-delete-output
      "C-r" 'eshell-show-output
      "C-t" 'eshell-truncate-buffer
      "C-u" 'eshell-kill-input
      "C-w" 'backward-kill-word
      "C-y" 'eshell-repeat-argument)

    (defvar-keymap eshell-command-repeat-map
      "C-f" 'eshell-forward-argument
      "C-b" 'eshell-backward-argument)

    (defvar-keymap eshell-mode-map
      "C-c" 'eshell-command-map
      "RET" 'eshell-send-input
      "M-RET" 'eshell-queue-input
      "C-M-l" 'eshell-show-output)

    ;;--------------------------------------------------------------
    ;; The mode
    ;;--------------------------------------------------------------

    (define (%eshell-mode-line-front-space? x)
      (or (eq? x 'mode-line-front-space)
          (and (procedure? x)
               (eq? (procedure-name x) 'mode-line-front-space))))

    (define (%eshell-mode-line-front-space-tail fmt)
      (let loop ((l fmt))
        (cond ((not (pair? l)) #f)
              ((eq? (car l) 'mode-line-front-space) (cdr l))
              ((and (pair? (car l))
                    (eq? (car (car l)) ':eval)
                    (pair? (cdr (car l)))
                    (%eshell-mode-line-front-space? (cadr (car l))))
               (cdr l))
              (else (loop (cdr l))))))

    (define-derived-mode (eshell-mode fundamental-mode "Eshell"
                                      eshell-mode-map eshell-mode-hook
                                      eshell-mode-syntax-table)
      "Emacs shell interactive mode."
      (set!eshell-mode-variable #t)

      (when (and (*eshell-status-in-mode-line*)
                 (pair? (mode-line-format)))
        (set-buffer-local-value! (current-buffer)
                                 'eshell-command-running-string "--")
        (let ((fmt (copy-sequence (mode-line-format))))
          (set!mode-line-format fmt))
        (let ((mode-line-elt (memq 'mode-line-front-space
                                   (mode-line-format))))
          (let ((tail (if mode-line-elt
                          (cdr mode-line-elt)
                          (%eshell-mode-line-front-space-tail
                           (mode-line-format)))))
            (if (and tail (pair? tail))
                (set-car! tail 'eshell-command-running-string)))))

      (set!bookmark-make-record-function eshell-bookmark-make-record)
      (set!local-abbrev-table
       (abbrev-table-named 'eshell-mode-abbrev-table))

      (set-buffer-local-value! (current-buffer) 'window-point-insertion-type #t)

      (set-buffer-local-value! (current-buffer) 'list-buffers-directory
                               (expand-file-name (default-directory)))

      ;; always set the tab width to 8 in Eshell buffers, since external
      ;; commands which do their own formatting almost always expect this
      (set!buffer-tab-width (current-buffer) 8)

      ;; don't ever use auto-fill in Eshell buffers
      (set!buffer-auto-fill-function (current-buffer) #f)

      ;; always display everything from a return value
      (set-buffer-local-value! (current-buffer) 'print-length #f)
      (set-buffer-local-value! (current-buffer) 'print-level #f)

      ;; set require-final-newline to nil; otherwise, all redirected
      ;; output will end with a newline, whether or not the source
      ;; indicated it!
      (set-buffer-local-value! (current-buffer) 'require-final-newline #f)

      (set!eshell-last-input-start (point-marker))
      (set!eshell-last-input-end (point-marker))
      (set!eshell-last-output-start (point-marker))
      (set!eshell-last-output-end (point-marker))
      (set!eshell-last-output-block-begin (point))

      ;; `(add-function :filter-return (local 'filter-buffer-substring-function)
      ;;                #'eshell--unmark-string-as-output)': the `(local ...)`
      ;; nadvice place is not carried; compose on the buffer's slot.
      (let ((base (filter-buffer-substring-function)))
        (set-buffer-local-value!
         (current-buffer) 'filter-buffer-substring-function
         (lambda (beg end delete)
           (eshell--unmark-string-as-output (base beg end delete)))))

      (set!eshell-modules-list
       (copy-sequence (or (eshell-modules-list) '())))

      (set-buffer-local-value! (current-buffer) 'bidi-paragraph-direction
                               'left-to-right)

      ;; Load extension modules into memory.
      (eshell-load-modules (eshell-modules-list))

      (unless (file-exists-p (*eshell-directory-name*))
        (with-demoted-errors "Error creating Eshell directory: %s"
          (eshell-make-private-directory (*eshell-directory-name*) #t)))

      ;; Initialize core Eshell modules, then extension modules, for this session.
      (eshell-initialize-modules (eshell-subgroups 'eshell))
      (eshell-initialize-modules (eshell-modules-list))

      (if (*eshell-send-direct-to-subprocesses*)
          (add-hook *pre-command-hook* eshell-intercept-commands #t #t))

      (if (eshell-scroll-to-bottom-on-input)
          (add-hook *pre-command-hook* eshell-preinput-scroll-to-bottom #t #t))

      (when (eshell-scroll-show-maximum-output)
        (set-buffer-local-value! (current-buffer) 'scroll-conservatively 1000))

      (when (*eshell-status-in-mode-line*)
        (add-hook eshell-pre-command-hook eshell-command-started #f #t)
        (add-hook eshell-post-command-hook eshell-command-finished #f #t))

      (add-hook *kill-buffer-hook* eshell-kill-buffer-function #t #t)

      (when eshell-first-time-p
        (set! eshell-first-time-p #f)
        (run-hooks eshell-first-time-mode-hook))
      (run-hooks eshell-after-initialize-hook)
      (run-hooks eshell-post-command-hook))

    (put 'eshell-mode 'mode-class 'special)

    ;;--------------------------------------------------------------
    ;; Registrations, standards and seams
    ;;--------------------------------------------------------------

    (custom-add-option 'eshell-pre-command-hook 'eshell-push-command-mark)
    (custom-add-option 'eshell-pre-command-hook 'eshell-goto-input-start)
    (custom-add-option 'eshell-input-filter-functions 'eshell-kill-new)
    (custom-add-option 'eshell-output-filter-functions
                       'eshell-truncate-buffer)
    (custom-add-option 'eshell-output-filter-functions
                       'eshell-watch-for-password-prompt)
    (custom-add-option 'eshell-output-filter-functions
                       'eshell-handle-control-codes)
    (custom-add-option 'eshell-output-filter-functions
                       'eshell-handle-ansi-color)

    (eshell-output-filter-functions
     (list eshell-postoutput-scroll-to-bottom
           eshell-handle-control-codes
           eshell-handle-ansi-color
           eshell-watch-for-password-prompt))

    (*eshell-interactive-print-function* eshell-interactive-print)
    (*eshell-reset-function* eshell-reset)
    (*eshell-interactive-output-filter-function*
     eshell-interactive-output-filter)

    (put 'eshell-bookmark-jump 'bookmark-handler-type "Eshell")))
