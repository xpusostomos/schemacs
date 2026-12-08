(define-library (schemacs external magit magit-log)
  ;; GNU Magit's `lisp/magit-log.el' (Magit 4.7.2), ported in the file's
  ;; order: the log, select and cherry modes, the log transient
  ;; prefixes, the sections and washes that display history, and the
  ;; commands over them.
  ;;
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **What a reader has to know before comparing it to the C.**
  ;;
  ;;   * A `defcustom' is a starred parameter unless it is a hook, and
  ;;     is read by calling it; hooks keep Emacs's bare name (the
  ;;     magit-diff.scm convention). A `defvar-local' is the accessor
  ;;     pair below - `(magit-buffer-log-args)' reads the current
  ;;     buffer's slot, `set!magit-buffer-log-args' writes it - because
  ;;     Emacs's variable and this tree's buffer store are different
  ;;     things.
  ;;   * `defun` -> `define`, `defun` with an `(interactive ...)` ->
  ;;     `define-command`.
  ;;   * The file's read-symbol-shorthands block is the import renames
  ;;     the other magit libraries carry: `and$', `cond-let',
  ;;     `and-let*', `and-let', `if-let*', `if-let', `when-let*',
  ;;     `when-let', `while-let*', `while-let'. llama's `##' cannot be
  ;;     read by Guile and becomes `(llama ...)` where it occurs.
  ;;
  ;; **The option standards that name later functions.** A
  ;; `define-custom' evaluates STANDARD when the declaration runs, so
  ;; `magit-log-header-line-function` (whose standard,
  ;; `magit-log-header-line-sentence', is defined in the Movement
  ;; Commands section) and `magit-cherry-sections-hook` (whose
  ;; standard names two section inserters) are declared with a
  ;; placeholder and re-declared in the sections that define the real
  ;; names.
  ;;
  ;; **A recorded nil on the mode symbol is indistinguishable from an
  ;; absent property.** Emacs's `plist-member' tells them apart;
  ;; `get` here has no "was it set" answer, so `magit-log--get-value`
  ;; treats a nil as absent - the named departure magit-diff.scm
  ;; records for its own copy of the function.
  ;;
  ;; **Named gaps**, each for something this tree does not have:
  ;;
  ;;   * `crm` - `magit-log-read-revs`' multi-reading arm needs
  ;;     `completing-read-multiple`, which magit-base signals on.
  ;;   * `which-func` - `magit-which-function` (magit-base) signals;
  ;;     so does the default of `magit-log-trace-definition-function`
  ;;     when it is called.
  ;;
  ;; Ported so far: the options, faces, variables and argument access
  ;; (`:67-466'), the log and refresh prefixes with their shared infix
  ;; group, the eleven infix argument commands, and the setup readers
  ;; (`:468-700'). The setup commands, the modes and the sections
  ;; follow in the file's order.
  (export
   *magit-log-remove-graph-args* *magit-log-revision-headers-format*
   *magit-log-auto-more* *magit-log-margin*
   *magit-log-margin-show-committer-date*
   *magit-log-show-refname-after-summary* magit-log-wash-summary-hook
   *magit-log-trailer-labels* *magit-log-header-line-function*
   *magit-log-trace-definition-function* *magit-log-color-graph-limit*
   *magit-log-show-signatures-limit* *magit-log-buffer-file-locked*
   *magit-log-select-show-usage* magit-log-select-margin
   magit-cherry-sections-hook magit-cherry-margin
   *magit-log-section-commit-count* *magit-log-merged-commit-count*
   ;; The variables (`:377-381').
   magit-buffer-log-revisions set!magit-buffer-log-revisions
   magit-buffer-log-args set!magit-buffer-log-args
   magit-buffer-log-files set!magit-buffer-log-files
   ;; Arguments (`:383-466').
   magit-log-prefix magit-log-refresh-prefix
   magit-log-arguments magit-log--get-value magit-log--set-value
   ;; The prefix, group and infix argument commands (`:468-672').
   magit-log magit-log-refresh magit-log-infix-arguments
   magit-log-infix-arguments--show-p
   magit-log:-n magit-log:--graph-lane-limit magit:--author
   magit-log:--since magit-log:--until magit-log:--*-order
   magit-log:--grep magit-log:-G magit-log:-S magit-log:-L
   magit-read-file-trace *magit-read-file-from-rev-function*
   ;; The setup readers (`:674-700').
   magit-log-read-revs-map magit-log-read-revs magit-log-read-pattern)

  (import
    (scheme base)
    (only (guile) parameterize)
    (rename (only (guile) format) (format %gformat))
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$)
            (cond-let--thread$ thread$)
            (cond-let--when$ when$)
            (cond-let--and-let* and-let*)
            (cond-let--and-let and-let)
            (cond-let--if-let* if-let*)
            (cond-let--if-let if-let)
            (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let)
            (cond-let--and> cond-let--and>))
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs faces) defface)
    (only (schemacs intervals) get put)
    (only (schemacs buffer) current-buffer major-mode buffer-local-value
          set-buffer-local-value!)
    (only (schemacs fns) nth concat)
    (only (schemacs data) atom)
    (only (schemacs subr) intern apply-partially cdr-safe)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs core eieio) defclass cl-defmethod oref oset)
    (only (schemacs editfns) format)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs cmds) self-insert-command)
    (only (schemacs subr) split-string user-error)
    (only (schemacs core pcase) pcase-let)
    (only (schemacs core seq) seq-filter)
    (only (schemacs transient)
          transient-current-command transient-args transient-values
          transient-save-values transient--history-push
          transient-init-value transient-prefix-value
          transient-set-value transient-save-value
          transient-define-group transient-define-prefix
          transient-define-argument transient-prefix-object
          transient-setup transient-set-and-exit transient-save-and-exit
          transient-read-number-N+ transient-read-date
          transient-prefix <transient-prefix>)
    (only (schemacs external magit magit-base)
          magit-which-function magit-custom-initialize-reset
          magit-completing-read-multiple magit-read-string)
    (only (schemacs external magit magit-transient)
          magit-transient-read-persons)
    (only (schemacs external magit magit-git)
          magit-file-relative-name magit-git-version>= magit-list-refnames
          magit-revision-history magit-get-current-branch
          magit-get-previous-branch magit-branch-or-commit-at-point)
    (only (schemacs external magit magit-margin)
          magit-margin-set-variable magit-log-margin--custom-type)
    (only (schemacs external magit magit-mode)
          magit-get-mode-buffer magit-refresh
          magit-prefix-use-buffer-arguments
          magit-direct-use-buffer-arguments)
    (only (schemacs external magit magit-diff)
          *magit-status-use-buffer-arguments*
          magit-highlight-squash-markers magit-highlight-bracket-keywords))

  (begin
    ;;----------------------------------------------------------------
    ;; A private helper - Magit's `!NILP'
    ;;----------------------------------------------------------------

    (define (%magit-log-nonnil value)
      ;; Emacs has one nil; this tree has two (#f and '()), and '() is
      ;; true in Scheme. The other magit libraries keep the same private
      ;; one-liner.
      (not (or (not value) (null? value))))

    ;; The two variables Magit 4.3.0 obsoleted in favour of the wash
    ;; hook (`magit-log.el:58-63').
    (make-obsolete-variable 'magit-log-highlight-keywords
                            'magit-log-wash-summary-hook
                            "Magit 4.3.0")
    (make-obsolete-variable 'magit-log-format-message-function
                            'magit-log-wash-summary-hook
                            "Magit 4.3.0")

    ;;----------------------------------------------------------------
    ;; Groups and Options - `magit-log.el:67-376'.
    ;;----------------------------------------------------------------

    (defgroup magit-log ()
      "Inspect and manipulate Git history."
      :link '(info-link "(magit)Logging")
      :group 'magit-commands
      :group 'magit-modes)

    ;; Log Mode.

    (define-custom magit-log-mode-hook '()
      "Hook run after entering Magit-Log mode."
      :group 'magit-log
      :type 'hook)

    (define-custom *magit-log-remove-graph-args* '("--follow" "-G" "-S" "-L")
      "The log arguments that cause the \"--graph\" argument to be dropped.

The default value lists the arguments that are incompatible with
\"--graph\" and therefore must be dropped when that is used.  You
can add additional arguments that are available in `magit-log',
but I recommend that you don't do that.  Nowadays I would define
this as a constant, but I am preserving it as an option, in case
someone actually customized it."
      :package-version '(magit . "4.3.7")
      :group 'magit-log
      :type '(repeat (string :tag "Argument"))
      :options '("--follow" "-G" "-S" "-L"))

    (define-custom *magit-log-revision-headers-format* "%+b%+N
Author:    %aN <%aE>
Committer: %cN <%cE>"
      "Additional format string used with the `++header' argument."
      :package-version '(magit . "3.2.0")
      :group 'magit-log
      :type 'string)

    (define-custom *magit-log-auto-more* #f
      "Insert more log entries automatically when moving past the last entry.
Only considered when moving past the last entry with
`magit-goto-*-section' commands."
      :group 'magit-log
      :type 'boolean)

    (define-custom *magit-log-margin* '(#t age magit-log-margin-width #t 18)
      "Format of the margin in `magit-log-mode' buffers.

The value has the form (INIT STYLE WIDTH AUTHOR AUTHOR-WIDTH).

If INIT is non-nil, then the margin is shown initially.
STYLE controls how to format the author or committer date.
  It can be one of `age' (to show the age of the commit),
  `age-abbreviated' (to abbreviate the time unit to a character),
  or a string (suitable for `format-time-string') to show the
  actual date.  Option `magit-log-margin-show-committer-date'
  controls which date is being displayed.
WIDTH controls the width of the margin.  This exists for forward
  compatibility and currently the value should not be changed.
AUTHOR controls whether the name of the author is also shown by
  default.
AUTHOR-WIDTH has to be an integer.  When the name of the author
  is shown, then this specifies how much space is used to do so."
      :package-version '(magit . "2.9.0")
      :group 'magit-log
      :group 'magit-margin
      :type magit-log-margin--custom-type
      :initialize magit-custom-initialize-reset
      :set (apply-partially magit-margin-set-variable 'magit-log-mode))

    (define-custom *magit-log-margin-show-committer-date* #f
      "Whether to show the committer date in the margin.

This option only controls whether the committer date is displayed
instead of the author date.  Whether some date is displayed in
the margin and whether the margin is displayed at all is
controlled by other options."
      :package-version '(magit . "3.0.0")
      :group 'magit-log
      :group 'magit-margin
      :type 'boolean)

    (define-custom *magit-log-show-refname-after-summary* #f
      "Whether to show refnames after commit summaries.
This is useful if you use really long branch names."
      :package-version '(magit . "2.2.0")
      :group 'magit-log
      :type 'boolean)

    (define-custom magit-log-wash-summary-hook
      (list magit-highlight-squash-markers
            magit-highlight-bracket-keywords)
      "Functions used to highlight parts of each individual commit summary.

These functions are called in order, in a buffer containing the first
line of the commit message.  They should set text properties as they see
fit, usually just `font-lock-face'.  Before each function is called,
point is at the beginning of the buffer.

See also the related `magit-revision-wash-message-hook'.  You likely
want to use the same functions for both hooks."
      :package-version '(magit . "4.3.0")
      :group 'magit-log
      :type 'hook
      :options (list magit-highlight-squash-markers
                     magit-highlight-bracket-keywords))

    (define-custom *magit-log-trailer-labels* #f
      "Whether and how to insert labels, derived from commit message trailers.

If non-nil, the value has the form (FUNCTION . OPTIONS).  FUNCTION is
called with one argument, the trailers as an alist, and should return a
string, which is then inserted in between the refnames and the message,
or nil.  OPTIONS specifies additional options for \"%(trailers)\".  You
should probably use something like \"key=KEY1,key=KEY2,only=true\".
\"unfold=true,separator=^^,key_value_separator=^_\" is always appended
to the options specified here.  See the git-log(1) manpage."
      :package-version '(magit . "4.4.1")
      :group 'magit-log
      :type '(choice (const :tag "Ignore trailers" nil)
                     (cons  :tag "Process trailers"
                            (function :tag "Formatting function")
                            (string   :tag "Options for %%(trailers)"))))

    ;; Emacs's standard is `magit-log-header-line-sentence'
    ;; (`:1237', the Movement Commands section). A `define-custom'
    ;; evaluates STANDARD when the declaration runs, so the standard is
    ;; a signalling placeholder here and the real one is installed in
    ;; that section - the same pattern magit-diff.scm uses.
    (define (%magit-log-header-line-placeholder _revs _args _files)
      (error "magit-log-header-line-function: not yet installed"))
    (define-custom *magit-log-header-line-function*
      %magit-log-header-line-placeholder
      "Function used to generate text shown in header line of log buffers."
      :package-version '(magit . "2.12.0")
      :group 'magit-log
      :type `(radio (function-item magit-log-header-line-arguments)
                    (function-item magit-log-header-line-sentence)
                    function))

    (define-custom *magit-log-trace-definition-function* magit-which-function
      "Function used to determine the function at point.
This is used by the command `magit-log-trace-definition'.
You should prefer `magit-which-function' over `which-function'
because the latter may make use of Imenu's outdated cache."
      :package-version '(magit . "3.0.0")
      :group 'magit-log
      :type `(radio (function-item magit-which-function)
                    (function-item which-function)
                    (function-item add-log-current-defun)
                    function))

    (define-custom *magit-log-color-graph-limit* 256
      "Number of commits over which log graphs are not colored.
When showing more commits than specified, then the \"--color\"
argument is silently dropped.  This is necessary because the
`ansi-color' library, which is used to turn control sequences
into faces, is just too slow."
      :package-version '(magit . "4.0.0")
      :group 'magit-log
      :type 'number)

    (define-custom *magit-log-show-signatures-limit* 256
      "Number of commits over which signatures are not verified.
When showing more commits than specified by this option, then the
\"--show-signature\" argument, if specified, is silently dropped.
This is necessary because checking the signature of a large
number of commits is just too slow."
      :package-version '(magit . "4.0.0")
      :group 'magit-log
      :type 'number)

    (defface 'magit-log-graph
      '((((class color) (background light)) :foreground "grey30")
        (((class color) (background  dark)) :foreground "grey80"))
      "Face for the graph part of the log output."
      ':group 'magit-faces)

    (defface 'magit-log-author
      '((((class color) (background light))
         :foreground "firebrick"
         :slant normal
         :weight normal)
        (((class color) (background  dark))
         :foreground "tomato"
         :slant normal
         :weight normal))
      "Face for the author part of the log output."
      ':group 'magit-faces)

    (defface 'magit-log-date
      '((((class color) (background light))
         :foreground "grey30"
         :slant normal
         :weight normal)
        (((class color) (background  dark))
         :foreground "grey80"
         :slant normal
         :weight normal))
      "Face for the date part of the log output."
      ':group 'magit-faces)

    (defface 'magit-header-line-log-select
      '((#t :inherit bold))
      "Face for the `header-line' in `magit-log-select-mode'."
      ':group 'magit-faces)

    ;; File Log.

    (define-custom *magit-log-buffer-file-locked* #t
      "Whether `magit-log-buffer-file-quick' uses a dedicated buffer."
      :package-version '(magit . "2.7.0")
      :group 'magit-commands
      :group 'magit-log
      :type 'boolean)

    ;; Select Mode.

    (define-custom *magit-log-select-show-usage* 'both
      "Whether to show usage information when selecting a commit from a log.
The message can be shown in the `echo-area' or the `header-line', or in
`both' places.  If the value isn't one of these symbols, then it should
be nil, in which case no usage information is shown."
      :package-version '(magit . "2.1.0")
      :group 'magit-log
      :type '(choice (const :tag "In echo-area" echo-area)
                     (const :tag "In header-line" header-line)
                     (const :tag "In both places" both)
                     (const :tag "Nowhere")))

    (define-custom magit-log-select-margin
      (list (nth 0 (*magit-log-margin*))
            (nth 1 (*magit-log-margin*))
            'magit-log-margin-width #t
            (nth 4 (*magit-log-margin*)))
      "Format of the margin in `magit-log-select-mode' buffers.

The value has the form (INIT STYLE WIDTH AUTHOR AUTHOR-WIDTH).

If INIT is non-nil, then the margin is shown initially.
STYLE controls how to format the author or committer date.
  It can be one of `age' (to show the age of the commit),
  `age-abbreviated' (to abbreviate the time unit to a character),
  or a string (suitable for `format-time-string') to show the
  actual date.  Option `magit-log-margin-show-committer-date'
  controls which date is being displayed.
WIDTH controls the width of the margin.  This exists for forward
  compatibility and currently the value should not be changed.
AUTHOR controls whether the name of the author is also shown by
  default.
AUTHOR-WIDTH has to be an integer.  When the name of the author
  is shown, then this specifies how much space is used to do so."
      :package-version '(magit . "2.9.0")
      :group 'magit-log
      :group 'magit-margin
      :type magit-log-margin--custom-type
      :initialize magit-custom-initialize-reset
      :set-after '(magit-log-margin)
      :set (apply-partially magit-margin-set-variable 'magit-log-select-mode))

    ;; Cherry Mode.

    (define-custom magit-cherry-sections-hook '()
      ;; Emacs's standard is `(magit-insert-cherry-headers
      ;; magit-insert-cherry-commits)'; both are defined in this file
      ;; further down and the standard is installed with them (the
      ;; header-line option's note).
      "Hook run to insert sections into the cherry buffer."
      :package-version '(magit . "2.1.0")
      :group 'magit-log
      :type 'hook)

    (define-custom magit-cherry-margin
      (list (nth 0 (*magit-log-margin*))
            (nth 1 (*magit-log-margin*))
            'magit-log-margin-width #t
            (nth 4 (*magit-log-margin*)))
      "Format of the margin in `magit-cherry-mode' buffers.

The value has the form (INIT STYLE WIDTH AUTHOR AUTHOR-WIDTH).

If INIT is non-nil, then the margin is shown initially.
STYLE controls how to format the author or committer date.
  It can be one of `age' (to show the age of the commit),
  `age-abbreviated' (to abbreviate the time unit to a character),
  or a string (suitable for `format-time-string') to show the
  actual date.  Option `magit-log-margin-show-committer-date'
  controls which date is being displayed.
WIDTH controls the width of the margin.  This exists for forward
  compatibility and currently the value should not be changed.
AUTHOR controls whether the name of the author is also shown by
  default.
AUTHOR-WIDTH has to be an integer.  When the name of the author
  is shown, then this specifies how much space is used to do so."
      :package-version '(magit . "2.9.0")
      :group 'magit-log
      :group 'magit-margin
      :type magit-log-margin--custom-type
      :initialize magit-custom-initialize-reset
      :set-after '(magit-log-margin)
      :set (apply-partially magit-margin-set-variable 'magit-cherry-mode))

    ;; Log Sections.

    (define-custom *magit-log-section-commit-count* 10
      "How many recent commits to show in certain log sections.
How many recent commits `magit-insert-recent-commits' and
`magit-insert-unpushed-to-upstream-or-recent' (provided
the upstream isn't ahead of the current branch) show."
      :package-version '(magit . "2.1.0")
      :group 'magit-status
      :type 'number)

    (define-custom *magit-log-merged-commit-count* 20
      "How many surrounding commits to show for `magit-log-merged'.
`magit-log-merged' will shows approximately half of this number
commits before and half after."
      :package-version '(magit . "3.3.0")
      :group 'magit-log
      :type 'integer)

    ;;----------------------------------------------------------------
    ;; Variables - `magit-log.el:377-381'.
    ;;----------------------------------------------------------------

    (define (magit-buffer-log-revisions)
      (buffer-local-value (current-buffer) 'magit-buffer-log-revisions #f))
    (define (set!magit-buffer-log-revisions value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-log-revisions value))

    (define (magit-buffer-log-args)
      (buffer-local-value (current-buffer) 'magit-buffer-log-args '()))
    (define (set!magit-buffer-log-args value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-log-args value))

    (define (magit-buffer-log-files)
      (buffer-local-value (current-buffer) 'magit-buffer-log-files '()))
    (define (set!magit-buffer-log-files value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-log-files value))

    ;;----------------------------------------------------------------
    ;; Arguments - `magit-log.el:383-466'.
    ;;----------------------------------------------------------------

    ;; Prefix Classes (`:384-392').

    (defclass magit-log-prefix (transient-prefix)
      ((history-key :initform 'magit-log)
       (major-mode  :initform 'magit-log-mode)))

    (defclass magit-log-refresh-prefix (magit-log-prefix)
      ((history-key :initform 'magit-log)
       (major-mode  :initform #f)))

    ;; Prefix Methods (`:394-419').

    (cl-defmethod transient-prefix-value ((obj magit-log-prefix))
      (let ((args (cl-call-next-method obj)))
        (list (seq-filter atom args)
              (cdr-safe (assoc "--" args)))))

    (cl-defmethod transient-init-value ((obj magit-log-prefix))
      (pcase-let ((`(,args ,files)
                   (magit-log--get-value 'magit-log-mode 'prefix)))
        (let ((file (unless (eq? transient-current-command 'magit-dispatch)
                      (magit-file-relative-name))))
          (when file
            (set! files (list file))))
        (oset obj value (if files `(("--" ,@files) ,@args) args))))

    (cl-defmethod transient-init-value ((obj magit-log-refresh-prefix))
      (let ((files (magit-buffer-log-files))
            (args (magit-buffer-log-args)))
        (oset obj value (if files
                            `(("--" ,@files) ,@args)
                            args))))

    (cl-defmethod transient-set-value ((obj magit-log-prefix))
      (magit-log--set-value obj))

    (cl-defmethod transient-save-value ((obj magit-log-prefix))
      (magit-log--set-value obj 'save))

    ;; Argument Access (`:421-466').

    (define (magit-log-arguments . mode-arg)
      ;; GNU Emacs's `magit-log-arguments': "Return the current log
      ;; arguments."
      (let ((mode (and (pair? mode-arg) (car mode-arg))))
        (if (memq transient-current-command '(magit-log magit-log-refresh))
            (transient-args transient-current-command)
            (magit-log--get-value (or mode 'magit-log-mode) 'direct))))

    (define (magit-log--get-value mode . use-buffer-arg)
      ;; GNU Emacs's `magit-log--get-value'. The branch that reuses
      ;; another buffer's arguments is a `cond-let` *binding* clause -
      ;; the same shape magit-diff.scm's own uses, and for the same
      ;; reason: no buffer means the clause's test is nil and the next
      ;; clause is tried.
      (let ((use-buffer-args (and (pair? use-buffer-arg) (car use-buffer-arg))))
        (set! use-buffer-args
              (cond ((eq? use-buffer-args 'prefix)
                     (magit-prefix-use-buffer-arguments))
                    ((eq? use-buffer-args 'status)
                     (*magit-status-use-buffer-arguments*))
                    ((or (eq? use-buffer-args 'direct) (not use-buffer-args))
                     (magit-direct-use-buffer-arguments))
                    ((memq use-buffer-args '(always selected current never))
                     use-buffer-args)
                    (else use-buffer-args)))
        (cond-let
         ;; The current (log/status) buffer already has the right mode.
         ((and (memq use-buffer-args '(always selected current))
               (eq? (major-mode) mode))
          (list (magit-buffer-log-args) (magit-buffer-log-files)))
         ;; Another buffer of MODE has the arguments; reuse them. The
         ;; first binding is Emacs's `[_ (memq ...)]' - a test-only
         ;; binding - so 'never and 'current never ask for a buffer.
         (#(_ (memq use-buffer-args '(always selected)))
          #(buffer (magit-get-mode-buffer mode #f
                                          (eq? use-buffer-args 'selected)))
          (list (buffer-local-value buffer 'magit-buffer-log-args '())
                (buffer-local-value buffer 'magit-buffer-log-files '())))
         ;; A command-specific current value was recorded on the mode
         ;; symbol. `get' has no default argument, so a recorded nil and
         ;; an absent property are both false here (a named departure,
         ;; as in magit-diff).
         ((get mode 'magit-log-current-arguments)
          (list (get mode 'magit-log-current-arguments) #f))
         ;; A saved value in the transient values file.
         (#(elt (assq (intern (%gformat #f "magit-log:~a" mode))
                      (or transient-values '())))
          (list (cdr elt) #f))
         ;; The default recorded on the mode symbol.
         (#t
          (list (get mode 'magit-log-default-arguments) #f)))))

    (define (%magit-log-set-transient-value! key value)
      ;; Emacs's `(setf (alist-get KEY transient-values) VALUE)': an
      ;; existing cell's cdr is replaced, a missing one is prepended.
      (let ((cell (assq key (or transient-values '()))))
        (if cell
            (set-cdr! cell value)
            (set! transient-values
                  (cons (cons key value) (or transient-values '()))))))

    (define (magit-log--set-value obj . save-arg)
      ;; GNU Emacs's `magit-log--set-value' (`:444-466').
      (let* ((save (and (pair? save-arg) (car save-arg)))
             (obj (oref obj prototype))
             (mode (or (oref obj major-mode) (major-mode)))
             (key (intern (%gformat #f "magit-log:~a" mode))))
        (pcase-let ((`(,args ,files) (transient-args (oref obj command))))
          (put mode 'magit-log-current-arguments args)
          (when save
            (%magit-log-set-transient-value! key args)
            (transient-save-values))
          (transient--history-push obj)
          (set!magit-buffer-log-args args)
          (unless (derived-mode-p 'magit-log-select-mode)
            (set!magit-buffer-log-files files))
          (magit-refresh))))
    ;;----------------------------------------------------------------
    ;; Commands - Prefix Commands (`magit-log.el:468-591').
    ;;----------------------------------------------------------------

    ;; The infix group both prefixes share. Its entries name argument
    ;; commands defined just below; a layout stores symbols and resolves
    ;; them when the menu is set up, as Emacs does.
    (transient-define-group magit-log-infix-arguments
      ;; The grouping in git-log(1) appears to be guided by
      ;; implementation details, so our logical grouping only follows it
      ;; to an extent.
      #("Commit limiting"
        :if magit-log-infix-arguments--show-p
        (magit-log:-n)
        (magit:--author)
        (7 magit-log:--since)
        (7 magit-log:--until)
        (magit-log:--grep)
        (7 "-i" "Search case-insensitive" ("-i" "--regexp-ignore-case"))
        (7 "-I" "Invert search pattern" "--invert-grep")
        (magit-log:-G)
        (magit-log:-S)
        (magit-log:-L)
        (7 "=M" "Only merges" "--merges")
        (7 "=m" "Omit merges" "--no-merges")
        (7 "=p" "First parent" "--first-parent"))
      #("History simplification"
        :if magit-log-infix-arguments--show-p
        ("-D" "Simplify by decoration" "--simplify-by-decoration")
        (magit:--)
        ("-f" "Follow renames when showing single-file log" "--follow")
        (6 "/s" "Only commits changing given paths" "--sparse")
        (7 "/d" "Only selected commits plus meaningful history" "--dense")
        (7 "/a" "Only commits existing directly on ancestry path"
         "--ancestry-path")
        (6 "/f" "Do not prune history" "--full-history")
        (7 "/m" "Prune some history" "--simplify-merges"))
      #("Commit ordering"
        :if magit-log-infix-arguments--show-p
        (magit-log:--*-order)
        ("-r" "Reverse order" "--reverse"))
      #("Formatting"
        :if magit-log-infix-arguments--show-p
        ("-g" "Show graph" "--graph")
        ("-c" "Show graph in color" "--color")
        (magit-log:--graph-lane-limit :level 5)
        ("-d" "Show refnames" "--decorate")
        ("=S" "Show signatures" "--show-signature")
        ("-h" "Show header" "++header")
        ("-p" "Show diffs" ("-p" "--patch"))
        ("-s" "Show diffstats" "--stat")))

    (define (magit-log-infix-arguments--show-p)
      (if (eq? (oref (transient-prefix-object) command) 'magit-log-refresh)
          (eq? (major-mode) 'magit-log-mode)
          #t))

    (transient-define-prefix magit-log ()
      "Show a commit or reference log."
      :man-page "git-log"
      :class 'magit-log-prefix
      :incompatible '(("--merges" "--no-merges"))
      'magit-log-infix-arguments
      #(#("Log"
          ("l"                     magit-log-current)
          ("o" "other"             magit-log-other)
          ("h" "HEAD"              magit-log-head :level 0)
          ("u" "related"           magit-log-related))
        #(""
          ("L" "local branches"    magit-log-branches)
          ("b" "all branches"      magit-log-all-branches)
          ("a" "all references"    magit-log-all)
          ("R" "reflog objects"    magit-log-reflog :level 0)
          ("B" "matching branches" magit-log-matching-branches :level 7)
          ("T" "matching tags"     magit-log-matching-tags :level 7)
          ("m" "merged"            magit-log-merged :level 7))
        #("Reflog"
          ("r" "current"           magit-reflog-current)
          ("O" "other"             magit-reflog-other)
          ("H" "HEAD"              magit-reflog-head))
        ;; `[:if-non-nil magit-wip-mode :description "Wiplog" ...]' -
        ;; magit-wip.el is not ported, so the variable is never bound
        ;; here and the group stays hidden, which is Emacs's own answer
        ;; with the mode off.
        #(:if-non-nil magit-wip-mode
          :description "Wiplog"
          ("i" "index"             magit-wip-log-index)
          ("w" "worktree"          magit-wip-log-worktree))
        #("Other"
          ("s" "shortlog"          magit-shortlog))))

    (transient-define-prefix magit-log-refresh ()
      "Change the arguments used for the log(s) in the current buffer."
      :man-page "git-log"
      :class 'magit-log-refresh-prefix
      :incompatible '(("--merges" "--no-merges"))
      'magit-log-infix-arguments
      #(:if-not-mode magit-log-mode
        :description "Arguments"
        (magit-log:-n)
        (magit-log:--*-order)
        ("-g" "Show graph"               "--graph")
        ("-c" "Show graph in color"      "--color")
        ("-d" "Show refnames"            "--decorate"))
      #(#("Refresh"
          ("g" "buffer"                   magit-log-refresh)
          ("s" "buffer and set defaults"  transient-set-and-exit)
          ("w" "buffer and save defaults" transient-save-and-exit))
        #("Margin"
          (magit-toggle-margin)
          (magit-cycle-margin-style)
          (magit-toggle-margin-details)
          (magit-toggle-log-margin-style))
        #(:if-mode magit-log-mode
          :description "Toggle"
          ("b" "buffer lock"              magit-toggle-buffer-lock)))
      (interactive)
      (if (not (eq? transient-current-command 'magit-log-refresh))
          (begin
            ;; Emacs's `(pcase major-mode ...)': the two unported modes
            ;; are still symbols here, and this tree's modes are
            ;; compared by symbol, as the C's `pcase' does.
            (cond ((eq? (major-mode) 'magit-reflog-mode)
                   (user-error "Cannot change log arguments in reflog buffers"))
                  ((eq? (major-mode) 'magit-cherry-mode)
                   (user-error "Cannot change log arguments in cherry buffers")))
            (transient-setup 'magit-log-refresh))
          (pcase-let ((`(,args ,files) (magit-log-arguments)))
            (set!magit-buffer-log-args args)
            (unless (derived-mode-p 'magit-log-select-mode)
              (set!magit-buffer-log-files files))
            (magit-refresh))))

    ;;----------------------------------------------------------------
    ;; Commands - Infix Commands (`magit-log.el:593-672').
    ;;----------------------------------------------------------------

    ;; `magit-read-file-trace' is defined here, before the argument that
    ;; names it: Emacs's `#'magit-read-file-trace' is a function quote
    ;; and its position does not matter, while a Scheme `:reader' is the
    ;; procedure and must exist when the macro runs (the placement
    ;; magit-diff.scm's readers take).
    ;; `magit-files.el''s `magit-read-file-from-rev' is a
    ;; `declare-function` in Emacs; the library that defines it is not
    ;; ported, so it arrives through a seam (magit-diff.scm's pattern).
    (define *magit-read-file-from-rev-function* (make-parameter #f))

    (define (magit-read-file-trace . _ignored)
      (let ((file  (let ((read-file (*magit-read-file-from-rev-function*)))
                     (if read-file
                         (read-file "HEAD" "File")
                         (error "magit-read-file-from-rev: (schemacs external magit magit-files) is not ported"))))
            (trace (magit-read-string "Trace")))
        (concat trace ":" file)))

    (transient-define-argument magit-log:-n ()
      :description "Limit number of commits"
      :class 'transient-option
      ;; For historic reasons (and because it easy to guess what "-n"
      ;; stands for) this is the only argument where we do not use the
      ;; long argument ("--max-count").
      :shortarg "-n"
      :argument "-n"
      :reader transient-read-number-N+)

    (transient-define-argument magit-log:--graph-lane-limit ()
      :description "Show graph lanes"
      :class 'transient-option
      :key "=g"
      :argument "--graph-lane-limit="
      :reader transient-read-number-N+
      ;; Emacs's `:if (##magit-git-version>= "2.55")' is llama's
      ;; partial application - a thunk here.
      :if (lambda () (magit-git-version>= "2.55")))

    (transient-define-argument magit:--author ()
      :description "Limit to author"
      :class 'transient-option
      :key "-A"
      :argument "--author="
      :multi-value 'repeat
      :reader magit-transient-read-persons)

    (transient-define-argument magit-log:--since ()
      :description "Limit to commits since"
      :class 'transient-option
      :key "=s"
      :argument "--since="
      :reader transient-read-date)

    (transient-define-argument magit-log:--until ()
      :description "Limit to commits until"
      :class 'transient-option
      :key "=u"
      :argument "--until="
      :reader transient-read-date)

    (transient-define-argument magit-log:--*-order ()
      :description "Order commits by"
      :class 'transient-switches
      :key "-o"
      :argument-format "--%s-order"
      :argument-regexp "\\(--\\(topo\\|author-date\\|date\\)-order\\)"
      :choices '("topo" "author-date" "date"))

    (transient-define-argument magit-log:--grep ()
      :description "Search messages"
      :class 'transient-option
      :key "-F"
      :argument "--grep=")

    (transient-define-argument magit-log:-G ()
      :description "Search changes"
      :class 'transient-option
      :argument "-G")

    (transient-define-argument magit-log:-S ()
      :description "Search occurrences"
      :class 'transient-option
      :argument "-S")

    (transient-define-argument magit-log:-L ()
      :description "Trace line evolution"
      :class 'transient-option
      :argument "-L"
      :reader magit-read-file-trace)

    ;;----------------------------------------------------------------
    ;; Commands - Setup Commands (`magit-log.el:674-700').
    ;;----------------------------------------------------------------

    ;; Emacs's map has `:parent crm-local-completion-map'; crm.el is not
    ;; ported, so the map is made bare (a named gap - the key is what
    ;; keeps `magit-completing-read-multiple''s separator in a name).
    (define magit-log-read-revs-map
      (let ((map (make-sparse-keymap)))
        ;; Emacs's key spelling; a literal `" "' is "Empty key" here
        ;; (this tree's `kbd' reads `"SPC"').
        (define-key map "SPC" self-insert-command)
        map))

    (define (magit-log-read-revs . use-current-arg)
      (let ((use-current (and (pair? use-current-arg) (car use-current-arg))))
        (or (and use-current
                 ;; Emacs's `(and$ (magit-get-current-branch) (list $))'.
                 (let ((branch (magit-get-current-branch)))
                   (and branch (list branch))))
            (let ((crm-separator "\\(\\.\\.\\.?\\|[, ]\\)")
                  (crm-local-completion-map magit-log-read-revs-map))
              (split-string
               (magit-completing-read-multiple
                "Log rev,s: "
                (magit-list-refnames #f #t)
                #f 'any #f 'magit-revision-history
                (or (magit-branch-or-commit-at-point)
                    (and (not use-current)
                         (magit-get-previous-branch)))
                #f #t)
               "[, ]" #t)))))

    (define (magit-log-read-pattern option)
      "Read a string from the user to pass as parameter to OPTION."
      (magit-read-string (format "Type a pattern to pass to %s" option)))

  )
)
