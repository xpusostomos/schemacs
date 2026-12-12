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
  ;;   * `which-func` - `magit-which-function` (magit-base) signals;
  ;;     so does the default of `magit-log-trace-definition-function`
  ;;     when it is called.
  ;;
  ;; **`magit-log.el` is ported whole** (`:1-2156'): the options and
  ;; faces, the argument machinery, the prefixes and infix arguments,
  ;; the setup/limit/mode/shortlog/movement commands, Log Mode with its
  ;; setup buffer and header lines, the wash and its inserter, Log
  ;; Margin, Select and Cherry Modes, the section-movement hooks, and
  ;; the Log Sections. The named gaps are in the header above and in
  ;; DEPARTURES.md.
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
   magit-log-read-revs-map magit-log-read-revs magit-log-read-pattern
   ;; Log Mode (`:1124-1330').
   magit-log-mode-map magit-log-mode magit-log-setup-buffer
   magit-log-goto-commit-section magit-log-goto-same-commit
   magit-log-disable-graph-hack-args
   magit-log--color-graph set!magit-log--color-graph
   magit-log--maybe-drop-color-graph
   magit-log-header-line-arguments magit-log-header-line-sentence
   ;; The wash (`:1245-1697').
   magit-insert-log magit--insert-log magit-log-heading-format
   magit-log-heading-re magit-log-cherry-re magit-log-module-re
   magit-log-bisect-vis-re magit-log-bisect-log-re magit-log-reflog-re
   magit-reflog-subject-re magit-log-stash-re
   magit-commit-section-map magit-module-commit-section-map
   *magit-log-count* magit-log-wash-log magit-log-wash-rev
   magit-log--wash-summary magit-log-refresh-buffer
   *magit-reflog-format-subject-function*
   *magit-refs-show-commit-count* *magit-refs-focus-column-width*
   ;; Section-movement hooks (`:1699-1772').
   magit-log-maybe-show-more-commits
   magit-log-maybe-update-revision-buffer magit--maybe-update-revision-buffer
   magit-log-maybe-update-blob-buffer magit--maybe-update-blob-buffer
   *magit-blob-visit-function* magit--update-revision-buffer
   set!magit--update-revision-buffer
   magit--update-blob-buffer
   ;; Select Mode (`:1774-1888').
   magit-log-select-mode-map magit-log-select-mode magit-log-select-mode-hook
   magit-log-select-setup-buffer magit-log-select-refresh-buffer
   magit-log-select-pick-function set!magit-log-select-pick-function
   magit-log-select-quit-function set!magit-log-select-quit-function
   magit-log-select magit-log-select-pick magit-log-select-quit
   ;; Cherry Mode (`:1890-1956').
   magit-cherry-mode-map magit-cherry-mode magit-cherry-mode-hook
   magit-buffer-cherry-upstream set!magit-buffer-cherry-upstream
   magit-buffer-cherry-range set!magit-buffer-cherry-range
   magit-cherry-setup-buffer magit-cherry-refresh-buffer magit-cherry
   magit-insert-cherry-headers magit-insert-cherry-commits
   *magit-insert-head-branch-header-function*
   *magit-insert-upstream-branch-header-function*
   ;; Log Sections (`:1958-2156').
   magit-log-section-map magit-status-sections-hook
   magit-jump-to-unpulled-from-upstream
   magit-insert-unpulled-from-upstream
   magit-jump-to-unpulled-from-pushremote
   magit-insert-unpulled-from-pushremote
   magit-jump-to-unpushed-to-upstream
   magit-insert-unpushed-to-upstream-or-recent
   magit-insert-unpushed-to-upstream
   magit-insert-recent-commits
   magit-jump-to-unpushed-to-pushremote
   magit-insert-unpushed-to-pushremote
   magit--insert-pushremote-log-p magit-log-insert-child-count
   magit-insert-unpulled-cherries magit-insert-unpushed-cherries
   ;; Log Margin (`:1688-1772').
   magit-log-margin-show-shortstat set!magit-log-margin-show-shortstat
   magit-log-margin-width magit-toggle-log-margin-style
   magit-log-format-margin magit-log-format-author-margin
   magit-log-format-shortstat-margin
   ;; Setup Commands (`:696-921').
   magit-log-current magit-log-head magit-log-related magit-log-other
   magit-log-branches magit-log-matching-branches magit-log-matching-tags
   magit-log-all-branches magit-log-all magit-log-reflog
   magit-log-buffer-file magit-log-trace-definition
   magit-diff-trace-definition magit-log-merged magit-delete-shelved-branch
   *magit-rebase--get-state-lines-function*
   ;; Limit Commands (`:917-950').
   magit-log-toggle-commit-limit magit-log-double-commit-limit
   magit-log-half-commit-limit magit-log-set-commit-limit
   magit-log-get-commit-limit
   ;; Mode Commands (`:953-1013').
   magit-log-bury-buffer magit-log-move-to-parent magit-log-move-to-revision
   ;; Shortlog Commands (`:1015-1053').
   magit-shortlog magit-git-shortlog magit-shortlog-since
   magit-shortlog-range
   ;; Movement Commands (`:1061-1113').
   magit-reference-movement-faces magit-reference-navigation-repeat-map
   magit-previous-reference magit-next-reference)

  (import
    (scheme base)
    (only (guile) parameterize catch throw)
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
    (only (schemacs custom) define-custom defgroup custom--getter)
    (only (schemacs core crm) *crm-separator* *crm-local-completion-map*)
    (only (schemacs faces) defface)
    (only (schemacs intervals) get put)
    (only (schemacs buffer) current-buffer major-mode buffer-local-value
          set-buffer-local-value! with-current-buffer erase-buffer
          get-buffer-create set!buffer-read-only *inhibit-read-only*
          default-directory set!buffer-default-directory buffer-live-p)
    (only (schemacs fns) nth concat string-search mapconcat mapcar length=
          %substring substring-no-properties)
    (only (schemacs data) atom string-to-number stringp)
    (only (schemacs subr) intern apply-partially cdr-safe)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs core derived) derived-mode-p define-derived-mode)
    (only (schemacs command) define-command call-interactively
          current-prefix-arg)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs core subr-x) string-join)
    (only (schemacs format-spec) format-spec)
    (only (schemacs core seq) seq-some seq-find seq-remove)
    (only (schemacs core timer) run-with-idle-timer)
    (only (schemacs print) prin1)
    (only (schemacs editfns) goto-char message point eobp save-excursion
          buffer-substring-no-properties pos-bol propertize reverse-region
          insert buffer-string forward-line point-min point-max)
    (only (schemacs timefns) format-time-string)
    (only (schemacs calendar time-date) seconds-to-time)
    (only (schemacs international mule-util) truncate-string-to-width)
    (only (schemacs core eieio) defclass cl-defmethod oref oset)
    (only (schemacs core syntax-macros) while-e prog1)
    (only (guile) make-parameter)
    (only (schemacs editfns) format)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs cmds) self-insert-command)
    (only (schemacs subr) split-string user-error string-prefix-p remove
          string-trim-left ensure-list delq string-replace
          with-temp-buffer flatten-tree add-hook string-suffix-p kbd)
    (only (schemacs core pcase) pcase-let pcase-let*)
    (only (schemacs core cl-seq) cl-delete cl-intersection cl-find-if)
    (only (schemacs core cl-macs) cl-defun cl-return-from)
    (only (schemacs core byte-run) make-obsolete)
    (only (schemacs search) string-match match-beginning regexp-quote
          string-match-p looking-at re-search-forward match-string)
    ;; Emacs's `match-str' is Magit's shorthands abbreviation for
    ;; `match-string-no-properties'.
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs textprop) get-text-property put-text-property
          previous-single-property-change next-single-property-change)
    (only (schemacs window) get-buffer-window with-selected-window
          pop-to-buffer-same-window switch-to-buffer-other-window)
    ;; `window-buffer' is the `<window>' record's accessor; its home
    ;; for Scheme's purposes is frame.scm, where the record is, and
    ;; `(schemacs window)' re-exports it.
    (only (schemacs frame) selected-frame window-list window-buffer
          recenter)
    (only (schemacs command) with-local-quit)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs eval) run-hook-wrapped)
    (only (schemacs button) insert-text-button)
    (only (schemacs ansi-color) ansi-color-apply-on-region)
    (only (schemacs cmds) delete-char forward-char)
    (only (schemacs core seq) seq-filter)
    (only (schemacs transient)
          transient-current-command transient-args transient-values
          transient-save-values transient--history-push
          transient-init-value transient-prefix-value
          transient-set-value transient-save-value
          transient-define-group transient-define-prefix
          transient-define-suffix
          transient-define-argument transient-prefix-object
          transient-setup transient-set-and-exit transient-save-and-exit
          transient-read-number-N+ transient-read-date
          transient-prefix <transient-prefix>)
    (only (schemacs external magit magit-base)
          magit-unpulled-section <magit-unpulled-section>
          magit-unpushed-section <magit-unpushed-section>
          magit-delete-line
          magit-set-header-line-format
          magit-which-function magit-custom-initialize-reset
          magit-completing-read-multiple magit-read-string
          magit--eol-substring magit--with-temp-position
          magit--ellipsis magit-bind-match-strings
          magit-update-other-window-delay
          <magit-commit-section>)
    (only (schemacs external magit magit-transient)
          magit-transient-read-persons)
    (only (schemacs external magit magit-git)
          magit--git-wash magit-git-global-arguments magit-format-ref-labels
          magit-abbrev-length magit-rev-parse magit-git-wash
          magit-branch-set-face magit-read-branch magit-buffer-file-name
          magit-git-success magit-rev-verify magit-rev-ancestor-p
          magit--with-refresh-cache
          magit-file-relative-name magit-rev-format
          magit-git-version>= magit-list-refnames
          magit-revision-history magit-get-current-branch
          magit-get-previous-branch magit-branch-or-commit-at-point
          magit-ref-abbrev magit-get-push-branch magit-get-upstream-branch
          magit-local-branch-p magit-read-other-branch
          magit-read-branch-or-commit magit-read-shelved-branch
          magit-git-executable-find magit-abbrev-arg magit-rev-diff-count
          magit-commit-p magit-git-string magit-rev-parse
          magit-rev-abbrev magit-git-insert magit-read-range-or-commit
          magit-get-current-tag magit-commit-at-point
          magit-rev-fixup-target)
    (only (schemacs external magit magit-diff)
          magit-diff-visit-file--noselect magit-show-commit
          magit-show-commit--arguments magit-diff--maybe-add-stat-arguments
          magit-diff-wash-diffs magit-diff--region-range magit-diff-dwim)
    (only (schemacs external magit magit-process)
          magit-process-git magit-run-git)
    (only (schemacs external magit magit-section)
          magit--register-section-jumper!
          magit-insert-section magit-wash-sequence magit-insert-heading
          magit-section-value-if magit-menu-item magit-menu-common-value
          set!magit-section-preserve-visibility
          set!magit-section-inhibit-markers
          set!magit-section-insert-in-reverse
          magit-insert-section--current
          magit-section-update-highlight magit-root-section
          magit-section-match set!magit--imenu-item-types
          magit-current-section magit-section-siblings magit-section-goto
          magit--propertize-face magit-section-value-if
          magit-section-siblings magit-section-forward
          magit-section-movement-hook magit-mouse-set-point-hook
          magit--add-face-text-property magit-run-section-hook
          magit-insert-heading set!magit--imenu-group-types
          magit-menu-item magit-section-ident-value
          magit-section-show-child-count
          magit-section-insert-in-reverse
          magit-get-section magit-section-ident magit-section-show %pos)
    (only (schemacs external magit magit-margin)
          magit--right-margin-active
          magit-margin-set-variable magit-log-margin--custom-type
          register-magit-margin-width-function!
          magit-make-margin-overlay magit-set-buffer-margins
          magit-maybe-make-margin-overlay
          magit--right-margin-option magit--right-margin-config
          magit--age magit--age-spec)
    (only (schemacs external magit magit-mode)
          magit-get-mode-buffer magit-refresh
          magit-prefix-use-buffer-arguments
          magit-direct-use-buffer-arguments
          magit-setup-buffer magit-hack-dir-local-variables magit-mode-map
          magit-go-backward magit-go-forward magit-previous-section
          magit-buffer-value register-magit-mode-function!
          register-magit-setup-buffer!
          magit-setup-buffer-internal magit-mode magit-buffer-revision
          magit-mode-bury-buffer register-magit-refresh-buffer!
          magit-buffer-revision *magit-display-buffer-noselect*
          magit-direct-use-buffer-arguments)
    (only (schemacs external magit magit-margin) magit-margin-settings)
    (only (schemacs external magit magit-diff)
          *magit-status-use-buffer-arguments*
          magit-highlight-squash-markers magit-highlight-bracket-keywords))

  (begin
    ;;----------------------------------------------------------------
    ;; A private helper - Magit's `!NILP'
    ;;----------------------------------------------------------------

    (define (%magit-log-opt rest n)
      ;; Emacs's `&optional' argument N of a procedure's rest list.
      (let loop ((l rest) (i 0))
        (cond ((null? l) #f)
              ((= i n) (car l))
              (else (loop (cdr l) (+ i 1))))))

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

    ;; `*magit-log-header-line-function*' is declared in the Movement
    ;; Commands section (`:1237'), where its standard,
    ;; `magit-log-header-line-sentence', is defined: a `define-custom'
    ;; evaluates STANDARD when the declaration runs.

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

    ;; `magit-cherry-sections-hook' is declared below, with the
    ;; inserters its standard names (a `define-custom' evaluates
    ;; STANDARD when the declaration runs).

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
      ;; Emacs's nil is a list; a caller may store #f (the nil most of
      ;; this file takes), so the read normalizes for the walks.
      (or (buffer-local-value (current-buffer) 'magit-buffer-log-revisions #f)
          '()))
    (define (set!magit-buffer-log-revisions value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-log-revisions value))

    (define (magit-buffer-log-args)
      (or (buffer-local-value (current-buffer) 'magit-buffer-log-args '())
          '()))
    (define (set!magit-buffer-log-args value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-log-args value))

    (define (magit-buffer-log-files)
      (or (buffer-local-value (current-buffer) 'magit-buffer-log-files '())
          '()))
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
        ;; magit-wip-mode is a `:global' minor mode, so the group shows
        ;; when the user turns the mode on and stays hidden otherwise,
        ;; which is Emacs's own answer.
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
                         (error "magit-read-file-from-rev: load `(schemacs external magit magit-all)' first"))))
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

    ;; Emacs's map has `:parent crm-local-completion-map`.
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
            (parameterize ((*crm-separator* "\\(\\.\\.\\.?\\|[, ]\\)")
                           (*crm-local-completion-map*
                            magit-log-read-revs-map))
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

    ;;----------------------------------------------------------------
    ;; Log Mode (`magit-log.el:1124-1283').
    ;;
    ;; Emacs puts this section after the Setup, Limit, Mode, Shortlog
    ;; and Movement Commands. The two goto helpers it uses
    ;; (`magit-log-goto-commit-section', `:1676') are carried here,
    ;; ahead of their Movement Commands neighbours, because this
    ;; tree's library resolves in order - the placement magit-diff.scm
    ;; records for `magit-diff-visit--offset'.
    ;;----------------------------------------------------------------

    (define magit-log-disable-graph-hack-args '("-G" "--grep" "--author"))

    (defvar-keymap magit-log-mode-map
      :doc "Keymap for `magit-log-mode'."
      :parent magit-mode-map
      "C-c C-b" #'magit-go-backward
      "C-c C-f" #'magit-go-forward
      "C-c C-n" #'magit-log-move-to-parent
      "j" #'magit-log-move-to-revision
      "=" #'magit-log-toggle-commit-limit
      "+" #'magit-log-double-commit-limit
      "-" #'magit-log-half-commit-limit
      "q" #'magit-log-bury-buffer)

    (define-derived-mode (magit-log-mode magit-mode "Magit Log"
                                        magit-log-mode-map
                                        magit-log-mode-hook)
      "Mode for looking at Git log.

This mode is documented in info node `(magit)Log Buffer'.

\\<magit-mode-map>\
Type \\[magit-refresh] to refresh the current buffer.
Type \\[magit-visit-thing] or \\[magit-diff-show-or-scroll-up] \
to visit the commit at point.

Type \\[magit-branch] to see available branch commands.
Type \\[magit-merge] to merge the branch or commit at point.
Type \\[magit-cherry-pick] to apply the commit at point.
Type \\[magit-reset] to reset `HEAD' to the commit at point.

\\{magit-log-mode-map}"
      :interactive #f
      :group 'magit-log
      (magit-hack-dir-local-variables)
      (set!magit--imenu-item-types 'commit))

    ;; A `:interactive #f' mode is not in the command table, so the
    ;; function `magit-setup-buffer' calls is registered by name.
    (register-magit-mode-function! 'magit-log-mode magit-log-mode)

    (put 'magit-log-mode 'magit-log-default-arguments
         '("--graph" "-n256" "--decorate"))

    ;; The two goto helpers (`:1676-1687'), moved up (the header's
    ;; note).
    (define (magit-log-goto-commit-section rev)
      (let ((abbrev (magit-rev-format "%h" rev)))
        (let ((section (seq-find
                        (lambda (section)
                          (equal? (oref section value) abbrev))
                        (oref (magit-root-section) children))))
          (when section (goto-char (oref section start))))))

    (define (magit-log-goto-same-commit)
      (let ((section (magit-previous-section)))
        (when (and section
                   (magit-section-match '(commit branch) section))
          (magit-log-goto-commit-section (oref section value)))))

    (define (magit-log-setup-buffer revs args files . rest-arg)
      ;; GNU Emacs's `magit-log-setup-buffer' (`:1159'):
      ;; "&optional LOCKED FOCUS".
      (let ((locked (and (pair? rest-arg) (car rest-arg)))
            (focus (and (pair? rest-arg) (pair? (cdr rest-arg))
                        (cadr rest-arg))))
        (with-current-buffer
            (magit-setup-buffer 'magit-log-mode locked
              (magit-buffer-log-revisions revs)
              (magit-buffer-log-args args)
              (magit-buffer-log-files files))
          (when (if focus
                    (magit-log-goto-commit-section focus)
                    (magit-log-goto-same-commit))
            (magit-section-update-highlight))
          (current-buffer))))

    ;; `defvar-local magit-log--color-graph' (`:1291').
    (define (magit-log--color-graph)
      (buffer-local-value (current-buffer) 'magit-log--color-graph #f))
    (define (set!magit-log--color-graph value)
      (set-buffer-local-value! (current-buffer) 'magit-log--color-graph value))

    (define (magit-log--maybe-drop-color-graph args limit)
      (cond ((not (member "--color" args))
             (set!magit-log--color-graph #f))
            ;; The inner `cond' is a truth test, so its no-match answer
            ;; must be `#f': Elisp's `cond' answers nil, Scheme's the
            ;; unspecified value, which is true.
            ((cond ((not (member "--graph" args)) #t)
                   ((not (*magit-log-color-graph-limit*)) #f)
                   ((not limit)
                    (message "Dropping --color because -n isn't set (see %s)"
                             'magit-log-color-graph-limit))
                   ((> limit (*magit-log-color-graph-limit*))
                    (message "Dropping --color because -n is larger than %s"
                             'magit-log-color-graph-limit))
                   (else #f))
             (set! args (remove "--color" args))
             (set!magit-log--color-graph #f))
            (else
             (set!magit-log--color-graph #t)))
      args)

    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-log-mode))
      (let ((revs (magit-buffer-log-revisions))
            (files (magit-buffer-log-files)))
        ;; Emacs's `(append REVS (if ... (cons "--" FILES) FILES))':
        ;; there nil is a proper list, here `#f' is not.
        (append revs
                (if (and revs (pair? files))
                    (cons "--" files)
                    (or files '())))))

    ;; The header-line functions (`:1298-1315'). The option's standard
    ;; was a signalling placeholder when it was declared, above; it is
    ;; installed with the functions it names now.
    (define (magit-log-header-line-arguments revs args files)
      "Return string describing some of the used arguments."
      ;; Emacs's mapping function is `(##if (string-search " " %) (prin1
      ;; %) %)': a `prin1' *returns* its object, so the value is the
      ;; string either way and the call is made for its output.
      (mapconcat (lambda (element)
                   (if (string-search " " element)
                       (begin (prin1 element) element)
                       element))
                 (append '("git" "log")
                         (or args '()) (or revs '()) '("--")
                         (or files '()))
                 " "))

    (define (magit-log-header-line-sentence revs args files)
      "Return string containing all arguments."
      (concat "Commits in "
              (string-join revs " ")
              (if (member "--reverse" args) " in reverse" #f)
              (if files
                  (concat " touching " (string-join files " "))
                  #f)
              (seq-some (lambda (arg)
                          (and (string-prefix-p "-L" arg)
                               (concat " " arg)))
                        args)))

    ;; Declared here rather than among the options: its standard,
    ;; `magit-log-header-line-sentence', is defined just above, and
    ;; `define-custom' evaluates STANDARD at declaration (Emacs can
    ;; declare it earlier because Elisp resolves the name later).
    (define-custom *magit-log-header-line-function*
      magit-log-header-line-sentence
      "Function used to generate text shown in header line of log buffers."
      :package-version '(magit . "2.12.0")
      :group 'magit-log
      :type `(radio (function-item magit-log-header-line-arguments)
                    (function-item magit-log-header-line-sentence)
                    function))

    ;;----------------------------------------------------------------
    ;; Commands - Setup Commands (`magit-log.el:696-921').
    ;;----------------------------------------------------------------

    ;; `magit-sequence.el''s `magit-rebase--get-state-lines' is a
    ;; `declare-function` in Emacs; this library is below
    ;; magit-sequence, so it arrives through a seam that magit-all
    ;; installs (the magit-diff pattern).
    (define *magit-rebase--get-state-lines-function* (make-parameter #f))

    (transient-define-suffix magit-log-current (&optional args files)
      "Show log for the current branch, or `HEAD' if no branch is checked out."
      :description (lambda ()
                     (if (magit-get-current-branch) "current" "HEAD"))
      (interactive (magit-log-arguments))
      (magit-log-setup-buffer (list (or (magit-get-current-branch) "HEAD"))
                              args files))

    (define-command (magit-log-head . rest-arg)
      "Show log for `HEAD'."
      (interactive (magit-log-arguments))
      (magit-log-setup-buffer (list "HEAD")
                              (and (pair? rest-arg) (car rest-arg))
                              (and (pair? rest-arg) (pair? (cdr rest-arg))
                                   (cadr rest-arg))))

    (define-command (magit-log-related revs . rest-arg)
      "Show log for the current branch, its upstream and its push target.
When the upstream is a local branch, then also show its own
upstream.  When `HEAD' is detached, then show log for that, the
previously checked out branch and its upstream and push-target."
      (interactive
       (cons (let ((current (magit-get-current-branch))
                   (rebase #f) (head #f) (target #f) (upstream #f) (upup #f))
               (unless current
                 (let ((rebase-fn (*magit-rebase--get-state-lines-function*)))
                   (set! rebase
                         (and rebase-fn (rebase-fn "head-name"))))
                 (cond (rebase
                        (set! rebase (magit-ref-abbrev rebase))
                        (set! current rebase)
                        (set! head "HEAD"))
                       (else
                        (set! current (magit-get-previous-branch))
                        current)))
               (cond (current
                      (set! current
                            (magit--propertize-face current 'magit-branch-local))
                      (set! target (magit-get-push-branch current #t))
                      (set! upstream (magit-get-upstream-branch current))
                      (when upstream
                        (set! upup (and (magit-local-branch-p upstream)
                                        (magit-get-upstream-branch upstream)))))
                     (else
                      (set! head "HEAD")
                      head))
               (delq #f (list current head target upstream upup)))
             (magit-log-arguments)))
      (magit-log-setup-buffer revs
                              (and (pair? rest-arg) (car rest-arg))
                              (and (pair? rest-arg) (pair? (cdr rest-arg))
                                   (cadr rest-arg))))

    (define-command (magit-log-other revs . rest-arg)
      "Show log for one or more revs read from the minibuffer.
The user can input any revision or revisions separated by a
space, or even ranges, but only branches and tags, and a
representation of the commit at point, are available as
completion candidates."
      (interactive (cons (magit-log-read-revs) (magit-log-arguments)))
      (magit-log-setup-buffer revs
                              (and (pair? rest-arg) (car rest-arg))
                              (and (pair? rest-arg) (pair? (cdr rest-arg))
                                   (cadr rest-arg))))

    (define-command (magit-log-branches . rest-arg)
      "Show log for all local branches and `HEAD'."
      (interactive (magit-log-arguments))
      (magit-log-setup-buffer (if (magit-get-current-branch)
                                  (list "--branches")
                                  (list "HEAD" "--branches"))
                              (and (pair? rest-arg) (car rest-arg))
                              (and (pair? rest-arg) (pair? (cdr rest-arg))
                                   (cadr rest-arg))))

    (define-command (magit-log-matching-branches pattern . rest-arg)
      "Show log for all branches matching PATTERN and `HEAD'."
      (interactive (cons (magit-log-read-pattern "--branches")
                         (magit-log-arguments)))
      (magit-log-setup-buffer (list "HEAD" (format "--branches=%s" pattern))
                              (and (pair? rest-arg) (car rest-arg))
                              (and (pair? rest-arg) (pair? (cdr rest-arg))
                                   (cadr rest-arg))))

    (define-command (magit-log-matching-tags pattern . rest-arg)
      "Show log for all tags matching PATTERN and `HEAD'."
      (interactive (cons (magit-log-read-pattern "--tags")
                         (magit-log-arguments)))
      (magit-log-setup-buffer (list "HEAD" (format "--tags=%s" pattern))
                              (and (pair? rest-arg) (car rest-arg))
                              (and (pair? rest-arg) (pair? (cdr rest-arg))
                                   (cadr rest-arg))))

    (define-command (magit-log-all-branches . rest-arg)
      "Show log for all local and remote branches and `HEAD'."
      (interactive (magit-log-arguments))
      (magit-log-setup-buffer (if (magit-get-current-branch)
                                  (list "--branches" "--remotes")
                                  (list "HEAD" "--branches" "--remotes"))
                              (and (pair? rest-arg) (car rest-arg))
                              (and (pair? rest-arg) (pair? (cdr rest-arg))
                                   (cadr rest-arg))))

    (define-command (magit-log-all . rest-arg)
      "Show log for all references and `HEAD'."
      (interactive (magit-log-arguments))
      (magit-log-setup-buffer (list "--all")
                              (and (pair? rest-arg) (car rest-arg))
                              (and (pair? rest-arg) (pair? (cdr rest-arg))
                                   (cadr rest-arg))))

    (define-command (magit-log-reflog . rest-arg)
      "Show log for all objects mentioned in all reflogs."
      (interactive (magit-log-arguments))
      (magit-log-setup-buffer (list "--reflog")
                              (and (pair? rest-arg) (car rest-arg))
                              (and (pair? rest-arg) (pair? (cdr rest-arg))
                                   (cadr rest-arg))))

    (define-command (magit-log-buffer-file . rest-arg)
      "Show log for the blob or file visited in the current buffer.
With a prefix argument or when \"--follow\" is an active log
argument, then follow renames.  When the region is active,
restrict the log to the lines that the region touches."
      (interactive (cons (current-prefix-arg)
                         (magit-file-region-line-numbers)))
      (let ((follow (and (pair? rest-arg) (car rest-arg)))
            (beg (and (pair? rest-arg) (cadr rest-arg)))
            (end (and (pair? rest-arg) (pair? (cdr rest-arg))
                      (cadr (cdr rest-arg)))))
        ;; Emacs's `(require 'magit)' loads the face file; magit.scm is
        ;; imported at load here instead.
        (let ((file (magit-file-relative-name)))
          (if file
              (magit-log-setup-buffer
               (list (or (magit-buffer-revision)
                         (magit-get-current-branch)
                         "HEAD"))
               (let ((args (car (magit-log-arguments))))
                 (when (and follow (not (member "--follow" args)))
                   (set! args (cons "--follow" args)))
                 (when (and beg end)
                   (set! args (cons (format "-L%s,%s:%s" beg end file)
                                    (cl-delete "-L" args ':test string-prefix-p)))
                   (set! file #f))
                 args)
               (and file (list file))
               (*magit-log-buffer-file-locked*))
              (user-error "Buffer isn't visiting a file")))))

    (define-command (magit-log-trace-definition file fn commit)
      "Show log for the definition at point."
      (interactive
       (list (or (magit-file-relative-name)
                 (user-error "Buffer isn't visiting a file"))
             (or (let ((f (*magit-log-trace-definition-function*)))
                   (and f (f)))
                 (user-error "No function at point found"))
             (or (magit-buffer-revision)
                 (magit-get-current-branch)
                 "HEAD")))
      (magit-log-setup-buffer
       (list commit)
       (cons (format "-L:%s%s:%s"
                     (string-replace ":" "\\:" (regexp-quote fn))
                     (if (derived-mode-p 'lisp-mode 'emacs-lisp-mode)
                         ;; Git doesn't treat "-" the same way as
                         ;; "_", leading to false-positives such as
                         ;; "foo-suffix" being considered a match
                         ;; for "foo".  Wing it.
                         "\\( \\|$\\)"
                         ;; We could use "\\b" here, but since Git
                         ;; already does something equivalent, that
                         ;; isn't necessary.
                         "")
                     file)
             (cl-delete "-L" (car (magit-log-arguments))
                        ':test string-prefix-p))
       #f (*magit-log-buffer-file-locked*)))

    (define-command (magit-diff-trace-definition)
      "Show log for the definition at point in a diff."
      (interactive)
      (pcase-let ((`(,buf ,pos) (magit-diff-visit-file--noselect)))
        (magit--with-temp-position buf pos
          (call-interactively magit-log-trace-definition))))

    (define-command (magit-log-merged commit branch . rest-arg)
      "Show log for the merge of COMMIT into BRANCH.

More precisely, find merge commit M that brought COMMIT into
BRANCH, and show the log of the range \"M^1..M\". If COMMIT is
directly on BRANCH, then show approximately
`magit-log-merged-commit-count' surrounding commits instead.

This command requires git-when-merged, which is available from
https://github.com/mhagger/git-when-merged."
      (interactive
       (append (let ((commit (magit-read-branch-or-commit "Log merge of commit")))
                 (list commit
                       (magit-read-other-branch "Merged into" commit)))
               (magit-log-arguments)))
      (unless (magit-git-executable-find "git-when-merged")
        (user-error "This command requires git-when-merged (%s)"
                    "https://github.com/mhagger/git-when-merged"))
      (let ((args (and (pair? rest-arg) (car rest-arg)))
            (files (and (pair? rest-arg) (pair? (cdr rest-arg))
                        (cadr rest-arg)))
            (exit #f) (m #f))
        (with-temp-buffer
          (save-excursion
            (set! exit (magit-process-git #t "when-merged" "-c"
                                          (magit-abbrev-arg)
                                          commit branch)))
          (set! m (magit--eol-substring)))
        (if (= exit 0)
            (magit-log-setup-buffer (list (format "%s^1..%s" m m))
                                    args files #f commit)
            ;; Output: "<ref><lots of spaces><message>".
            ;; This is not the same as `string-trim'.
            (begin
              (string-match " " m)
              (set! m (string-trim-left (substring m (match-beginning 0))))
              (if (equal? m "Commit is directly on this branch.")
                  (let* ((from (format "%s~%d" commit
                                       (/ (*magit-log-merged-commit-count*) 2)))
                         (to (- (car (magit-rev-diff-count branch commit #t))
                                (/ (*magit-log-merged-commit-count*) 2)))
                         (to (if (<= to 0)
                                 branch
                                 (format "%s~%s" branch to))))
                    (unless (magit-commit-p from)
                      (set! from (magit-git-string "rev-list" "--max-parents=0"
                                                   commit)))
                    (magit-log-setup-buffer
                     (list (concat from ".." to))
                     (cons "--first-parent" args)
                     files #f commit))
                  (user-error "Could not find when %s was merged into %s: %s"
                              commit branch m))))))

    (define-command (magit-delete-shelved-branch branch)
      "Delete the shelved BRANCH.
Delete a ref created by `magit-branch-shelve'."
      (interactive (list (magit-read-shelved-branch "Delete shelved branch")))
      (magit-run-git "update-ref" "-d" (concat "refs/shelved/" branch)))

    ;;----------------------------------------------------------------
    ;; Commands - Limit Commands (`magit-log.el:917-950').
    ;;----------------------------------------------------------------

    (define-command (magit-log-toggle-commit-limit)
      "Toggle the number of commits the current log buffer is limited to.
If the number of commits is currently limited, then remove that
limit.  Otherwise set it to 256."
      (interactive)
      (magit-log-set-commit-limit (lambda (_num _divisor) #f)))

    (define-command (magit-log-double-commit-limit)
      "Double the number of commits the current log buffer is limited to."
      (interactive)
      (magit-log-set-commit-limit *))

    (define-command (magit-log-half-commit-limit)
      "Half the number of commits the current log buffer is limited to."
      (interactive)
      (magit-log-set-commit-limit /))

    (define (magit-log-set-commit-limit fn)
      (let* ((val (magit-buffer-log-args))
             (arg (seq-find (lambda (element)
                              (string-match "^-n\\([0-9]+\\)?$" element))
                            val))
             (num (and arg (string-to-number (match-str 1 arg))))
             (num (if num (fn num 2) 256)))
        (set! val (remove arg val))
        (set!magit-buffer-log-args
         (if (and num (> num 0))
             (cons (format "-n%d" num) val)
             val)))
      (magit-refresh))

    (define (magit-log-get-commit-limit . args-arg)
      (let ((args (and (pair? args-arg) (car args-arg))))
        (let ((arg (seq-find (lambda (element)
                               (string-match "^-n\\([0-9]+\\)?$" element))
                             (or args (magit-buffer-log-args) '()))))
          (and arg (string-to-number (match-str 1 arg))))))

    ;;----------------------------------------------------------------
    ;; Commands - Mode Commands (`magit-log.el:953-1013').
    ;;----------------------------------------------------------------

    (define-command (magit-log-bury-buffer . arg-arg)
      "Bury the current buffer or the revision buffer in the same frame.
Like `magit-mode-bury-buffer' (which see) but with a negative
prefix argument instead bury the revision buffer, provided it
is displayed in the current frame."
      (interactive "p")
      (let ((arg (or (and (pair? arg-arg) (car arg-arg)) 1)))
        (cond-let*
         ((>= arg 0)
          (magit-mode-bury-buffer (> arg 1)))
         (#(buf (magit-get-mode-buffer 'magit-revision-mode))
          #(win (get-buffer-window buf (selected-frame)))
          (with-selected-window win
            (with-current-buffer buf
              (magit-mode-bury-buffer (> (abs arg) 1)))))
         ((user-error "No revision buffer in this frame")))))

    (define-command (magit-log-move-to-parent . n-arg)
      "Move to the Nth parent of the current commit."
      (interactive "p")
      (let ((n (and (pair? n-arg) (car n-arg))))
        (when (and (derived-mode-p 'magit-log-mode)
                   (magit-section-match 'commit))
          (let* ((section (magit-current-section))
                 (parent-rev (format "%s^%s" (oref section value) (or n 1)))
                 (parent-hash (magit-rev-parse "--short" parent-rev)))
            (if parent-hash
                (let ((parent (seq-find
                               (lambda (sibling)
                                 (equal? (oref sibling value) parent-hash))
                               (magit-section-siblings section 'next))))
                  (if parent
                      (magit-section-goto parent)
                      (user-error
                       (substitute-command-keys
                        (concat "Parent " parent-hash " not found.  Try typing "
                                "\\[magit-log-double-commit-limit] first")))))
                (user-error "Parent %s does not exist" parent-rev))))))

    (define-command (magit-log-move-to-revision commit)
      "Read a commit and move to it in current log buffer.

If the chosen reference or commit isn't being displayed in the
current log buffer, then inform the user about that and do
nothing else.

If invoked outside any log buffer, then display the log buffer
of the current repository first; creating it if necessary."
      (interactive
       (list (magit-completing-read
              "In log, jump to"
              (magit-list-refnames #f #t)
              #f 'any #f 'magit-revision-history
              (or (let ((at-point (magit-commit-at-point)))
                    (and at-point (magit-rev-fixup-target at-point)))
                  (magit-get-current-branch)))))
      (with-current-buffer
          (cond ((derived-mode-p 'magit-log-mode)
                 (current-buffer))
                ((let ((buf (magit-get-mode-buffer 'magit-log-mode)))
                   (and buf (pop-to-buffer-same-window buf))))
                ((apply magit-log-all-branches (magit-log-arguments))))
        (unless (magit-log-goto-commit-section (magit-rev-abbrev commit))
          (user-error "%s isn't visible in the current log buffer" commit))))

    ;;----------------------------------------------------------------
    ;; Commands - Shortlog Commands (`magit-log.el:1015-1053').
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-shortlog ()
      "Show a history summary."
      :man-page "git-shortlog"
      :value '("--numbered" "--summary")
      #("Arguments"
        ("-n" "Sort by number of commits"      ("-n" "--numbered"))
        ("-s" "Show commit count summary only" ("-s" "--summary"))
        ("-e" "Show email addresses"           ("-e" "--email"))
        ("-g" "Group commits by" "--group="
         :choices ("author" "committer" "trailer:"))
        (7 "-f" "Format string" "--format=")
        (7 "-w" "Linewrap" "-w" :class transient-option))
      #("Shortlog"
        ("s" "since" magit-shortlog-since)
        ("r" "range" magit-shortlog-range)))

    (define (magit-git-shortlog rev args)
      (let ((dir (default-directory)))
        (with-current-buffer (get-buffer-create "*magit-shortlog*")
          (set!buffer-default-directory (current-buffer) dir)
          (set!buffer-read-only (current-buffer) #t)
          (parameterize ((*inhibit-read-only* #t))
            (erase-buffer)
            (save-excursion
              (magit-git-insert "shortlog" args rev))
            (switch-to-buffer-other-window (current-buffer))))))

    (define-command (magit-shortlog-since commit args)
      "Show a history summary for commits since REV."
      (interactive
       (list (magit-read-branch-or-commit "Shortlog since"
                                          (magit-get-current-tag))
             (transient-args 'magit-shortlog)))
      (magit-git-shortlog (concat commit "..") args))

    (define-command (magit-shortlog-range rev-or-range args)
      "Show a history summary for commit or range REV-OR-RANGE."
      (interactive
       (list (magit-read-range-or-commit "Shortlog for revision or range")
             (transient-args 'magit-shortlog)))
      (magit-git-shortlog rev-or-range args))

    ;;----------------------------------------------------------------
    ;; Commands - Movement Commands (`magit-log.el:1061-1113').
    ;;----------------------------------------------------------------

    (define magit-reference-movement-faces
      '(magit-tag
        magit-branch-remote
        magit-branch-remote-head
        magit-branch-local
        magit-branch-current
        magit-branch-upstream
        magit-branch-warning
        magit-head
        magit-refname
        magit-refname-stash
        magit-refname-wip
        magit-refname-pullreq))

    (defvar-keymap magit-reference-navigation-repeat-map
      :repeat #t
      "p" #'magit-previous-reference
      "n" #'magit-next-reference
      "r" #'magit-next-reference)

    (define-command (magit-previous-reference)
      "Move to the previous Git reference appearing in the current buffer.

Move to the previous location that uses a face appearing in
`magit-reference-movement-faces'.  If `repeat-mode' is enabled,
this command and its counterpart can be repeated using \
\\<magit-reference-navigation-repeat-map>\
\\[magit-previous-reference] and \\[magit-next-reference]."
      (interactive)
      (magit-next-reference #t))

    (define-command (magit-next-reference . previous-arg)
      "Move to the next Git reference appearing in the current buffer.

Move to the next location that uses a face appearing in
`magit-reference-movement-faces'.  If `repeat-mode' is enabled,
this command and its counterpart can be repeated using \
\\<magit-reference-navigation-repeat-map>\
\\[magit-previous-reference] and \\[magit-next-reference]."
      (interactive)
      (let ((previous (and (pair? previous-arg) (car previous-arg))))
        ;; Emacs's `(catch 'found BODY)' has no handler; Guile's `catch'
        ;; takes one, which answers the thrown value unchanged.
        (catch 'found
          (lambda ()
            (let ((pos (point)))
              (let loop ()
                ;; Emacs's `(setq pos ...)' in the `while' test: its
                ;; value is the new position, where Scheme's `set!'
                ;; answers the unspecified value (always true).
                (when (and (not (eobp))
                           (begin
                             (set! pos
                                   (if previous
                                       (previous-single-property-change pos 'face)
                                       (next-single-property-change pos 'face)))
                             pos))
                  (when (cl-intersection (ensure-list (get-text-property pos 'face))
                                         magit-reference-movement-faces)
                    (throw 'found (goto-char pos)))
                  (loop)))
              (message "No more references")))
          (lambda (_key . args) (and (pair? args) (car args))))))

    ;;----------------------------------------------------------------
    ;; Log Margin (`magit-log.el:1688-1772').
    ;;
    ;; `magit-log-margin-width' and `magit-log-margin-show-shortstat'
    ;; lived in magit-margin.scm while this library did not exist; they
    ;; are home now, in Emacs's place.
    ;;----------------------------------------------------------------

    ;; `defvar-local magit-log-margin-show-shortstat' (`:1690').
    (define (magit-log-margin-show-shortstat)
      (buffer-local-value (current-buffer) 'magit-log-margin-show-shortstat #f))
    (define (set!magit-log-margin-show-shortstat value)
      (set-buffer-local-value! (current-buffer)
                               'magit-log-margin-show-shortstat value))

    (define (magit-log-margin-width style details details-width)
      (if (magit-log-margin-show-shortstat)
          16
          (+ (if details (+ details-width 1) 0)
             (if (string? style)
                 (string-length (format-time-string style))
                 (+ 2 ; two digits
                    1 ; trailing space
                    (if (eq? style 'age-abbreviated)
                        1 ; single character
                        (+ 1 ; gap after digits
                           (apply max
                                  (mapcar
                                   (lambda (spec)
                                     (max (string-length (nth 1 spec))
                                          (string-length (nth 2 spec))))
                                   magit--age-spec)))))))))

    (register-magit-margin-width-function!
     'magit-log-margin-width magit-log-margin-width)

    (transient-define-suffix magit-toggle-log-margin-style ()
      "Toggle between the regular and the shortstat margin style.
The shortstat style is experimental and rather slow."
      :description "Toggle shortstat"
      :key "x"
      :transient #t
      (interactive)
      (set!magit-log-margin-show-shortstat
       (not (magit-log-margin-show-shortstat)))
      (magit-set-buffer-margins #f #t))

    (define (magit-log-format-margin rev author date)
      (when (magit--right-margin-option)
        (if (magit-log-margin-show-shortstat)
            (magit-log-format-shortstat-margin rev)
            (magit-log-format-author-margin author date))))

    (define (magit-log-format-author-margin author date)
      (pcase-let ((`(,_ ,style ,width ,details ,details-width)
                   (or (magit--right-margin-config)
                       ((custom--getter (magit--right-margin-option))
                        (magit--right-margin-option))
                       (error "No margin format specified for %s"
                              (major-mode)))))
        (magit-make-margin-overlay
         (concat (if details
                     (concat (magit--propertize-face
                              (truncate-string-to-width
                               (or author "")
                               details-width
                               #f #\space
                               (magit--ellipsis 'margin))
                              'magit-log-author)
                             " ")
                     #f)
                 (magit--propertize-face
                  (if (stringp style)
                      (format-time-string
                       style
                       (seconds-to-time (string-to-number date)))
                      (pcase-let* ((abbr (eq? style 'age-abbreviated))
                                   (`(,cnt ,unit) (magit--age date abbr)))
                        (format (format (if abbr "%%2d%%-%dc" "%%2d %%-%ds")
                                        (- width (if details
                                                     (+ details-width 1)
                                                     0)))
                                cnt unit)))
                  'magit-log-date)))))

    (define (magit-log-format-shortstat-margin rev)
      (magit-make-margin-overlay
       (let ((line (and rev (magit-git-string
                             "show" "--format=" "--shortstat" rev))))
         (if line
             (if (string-match "\
\\([0-9]+\\) files? changed, \
\\(?:\\([0-9]+\\) insertions?(\\+)\\)?\
\\(?:\\(?:, \\)?\\([0-9]+\\) deletions?(-)\\)?\\'" line)
                 (magit-bind-match-strings (files add del) line
                   (format
                    "%5s %5s%4s"
                    (if add
                        (magit--propertize-face (format "%s+" add)
                                                'magit-diffstat-added)
                        "")
                    (if del
                        (magit--propertize-face (format "%s-" del)
                                                'magit-diffstat-removed)
                        "")
                    files))
                 "")
             ""))))

    ;;----------------------------------------------------------------
    ;; The log section's format, its insertion, and the wash
    ;; (`magit-log.el:1245-1697').
    ;;
    ;; Emacs has this between the Log Mode section (whose
    ;; `magit-log-refresh-buffer' calls the inserter) and Log Margin;
    ;; here it follows them, with `magit-log-refresh-buffer' carried
    ;; with the inserter it calls - the file's placement pattern.
    ;;----------------------------------------------------------------

    (define (magit-insert-log revs . rest-arg)
      "Insert a log section.
Do not add this to a hook variable."
      (magit--insert-log #f revs
                         (and (pair? rest-arg) (car rest-arg))
                         (and (pair? rest-arg) (pair? (cdr rest-arg))
                              (cadr rest-arg))))
    (make-obsolete 'magit-insert-log 'magit--insert-log "Magit 4.0.0")

    (define magit-log-heading-format
      ;; See `magit-log-heading-re'.
      (string-append "--format="
                     "%s"         ;  4     graph    --graph
                     "%%h%%x0c"   ;  1 %h  hash
                     "%s%%x0c"    ;  3 %D  refs     --decorate
                     "%s%%x0c"    ;  7 %G? gpg      --show-signature
                     "%%aN%%x0c"  ;  5 %aN author
                     "%s%%x0c"    ;  6 %at date     magit-log-margin-show-committer-date
                     "%s%%x0c"    ; 12 %() trailers magit-log-trailer-labels
                     "%%s"        ;  2 %s  msg
                     "%s"))       ; \n ..  headers  magit-log-revision-headers-format

    (define (magit--insert-log keep-error revs . rest-arg)
      "Insert a log section.
Do not add this to a hook variable."
      (let ((args (and (pair? rest-arg) (car rest-arg)))
            (files (and (pair? rest-arg) (pair? (cdr rest-arg))
                        (cadr rest-arg))))
        (set!magit-section-preserve-visibility #t) ; TODO do it here?
        (parameterize
            ((magit-git-global-arguments
              (remove "--literal-pathspecs" (magit-git-global-arguments))))
          (magit--git-wash (apply-partially magit-log-wash-log 'log) keep-error
            "log"
            (format magit-log-heading-format
                    (if (and (member "--left-right" args)
                             (not (member "--graph" args)))
                        "%m "
                        "")
                    (if (member "--decorate" args) "%D" "")
                    (if (not (member "--show-signature" args))
                        ""
                        (begin
                          (set! args (remove "--show-signature" args))
                          (let ((limit (magit-log-get-commit-limit args)))
                            (cond
                             ((not limit)
                              (message
                               "Dropping --show-signature because -n isn't set (see %s)"
                               'magit-log-show-signatures-limit)
                              "")
                             ((> limit (*magit-log-show-signatures-limit*))
                              (message
                               "Dropping --show-signature because -n is larger than %s"
                               'magit-log-show-signatures-limit)
                              "")
                             (else "%G?")))))
                    (if (*magit-log-margin-show-committer-date*) "%ct" "%at")
                    (if (*magit-log-trailer-labels*)
                        (format "%%(trailers:%s%s)"
                                (if (not (equal? (cdr (*magit-log-trailer-labels*))
                                                 ""))
                                    (concat (cdr (*magit-log-trailer-labels*))
                                            ",")
                                    "")
                                "unfold=true,separator=^^,key_value_separator=^_")
                        "")
                    (if (member "++header" args)
                        (if (member "--graph" (begin
                                                (set! args (remove "++header" args))
                                                args))
                            (concat "\n" (*magit-log-revision-headers-format*)
                                    "\n")
                            (concat "\n" (*magit-log-revision-headers-format*)
                                    "\n"))
                        ""))
            (begin
              (let ((order (seq-find
                            (lambda (arg)
                              (string-match "^\\+\\+order=\\(.+\\)$" arg))
                            args)))
                (when order
                  (set! args (cons (format "--%s-order" (match-str 1 order))
                                   (remove order args)))))
              (when (member "--decorate" args)
                (set! args (cons "--decorate=full"
                                 (remove "--decorate" args))))
              (when (member "--reverse" args)
                (set! args (remove "--graph" args)))
              (set! args (magit-diff--maybe-add-stat-arguments args))
              args)
            "--use-mailmap" "--no-prefix" revs "--" (or files '())))))

    (cl-defmethod magit-menu-common-value ((_section magit-commit-section))
      (or (magit-diff--region-range)
          (oref (magit-current-section) value)))

    (defvar-keymap magit-commit-section-map
      :doc "Keymap for `commit' sections."
      "<remap> <magit-visit-thing>" 'magit-show-commit
      "<3>" (magit-menu-item "Apply %x" 'magit-cherry-apply)
      "<2>" (magit-menu-item "Show commit %x" 'magit-show-commit
                             '(:visible (region-active-p)))
      "<1>" (magit-menu-item "Diff %x" 'magit-diff-range
                             '(:visible (region-active-p))))

    (defvar-keymap magit-module-commit-section-map
      :doc "Keymap for `module-commit' sections."
      :parent magit-commit-section-map)

    ;; The wash's field delimiter is a form feed (`\x0c'), which
    ;; `magit-log-heading-format' asks Git for. It is written with
    ;; Guile's `\x0c' string escape because a literal one is
    ;; invisible in the source.
    (define magit-log-heading-re
      ;; Use a form feed instead of a null byte as the delimiter
      ;; because using the latter interferes with the graph prefix when
      ;; ++header is used.
      (string-append "^"
                     "\\(?4:[-_/|\\*o<>. ]*\\)"               ; graph
                     "\\(?1:[0-9a-fA-F]+\\)?\x0c"            ; hash
                     "\\(?3:[^\x0c\n]+\\)?\x0c"             ; refs
                     "\\(?7:[BGUXYREN]\\)?\x0c"              ; gpg
                     "\\(?5:[^\x0c\n]*\\)\x0c"              ; author
                     ;; Prior to Git v2.19.0, "git rebase -i --root"
                     ;; corrupted the root's author date.  Keep date
                     ;; optional because even though we no longer support
                     ;; such old releases, the roots they create may
                     ;; live on.
                     "\\(?6:[^\x0c\n]*\\)\x0c"              ; date
                     "\\(?12:[^\x0c\n]+\\)?\x0c"            ; trailers
                     "\\(?2:.*\\)$"))                         ; msg

    (define magit-log-cherry-re
      (string-append "^"
                     "\\(?8:[-+]\\) "                         ; cherry
                     "\\(?1:[0-9a-fA-F]+\\) "                 ; hash
                     "\\(?2:.*\\)$"))                         ; msg

    (define magit-log-module-re
      (string-append "^"
                     "\\(?:\\(?11:[<>]\\) \\)?"               ; side
                     "\\(?1:[0-9a-fA-F]+\\) "                 ; hash
                     "\\(?2:.*\\)$"))                         ; msg

    (define magit-log-bisect-vis-re
      (string-append "^"
                     "\\(?4:[-_/|\\*o<>. ]*\\)"               ; graph
                     "\\(?1:[0-9a-fA-F]+\\)?\x0c"            ; hash
                     "\\(?3:[^\x0c\n]+\\)?\x0c"             ; refs
                     "\\(?2:.*\\)$"))                         ; msg

    (define magit-log-bisect-log-re
      (string-append "^# "
                     "\\(?3:[^: \n]+:\\) "                    ; "refs"
                     "\\[\\(?1:[^]\n]+\\)\\] "                ; hash
                     "\\(?2:.*\\)$"))                         ; msg

    (define magit-log-reflog-re
      (string-append "^"
                     "\\(?1:[^\x0c\n]+\\)\x0c"              ; hash
                     "\\(?5:[^\x0c\n]*\\)\x0c"              ; author
                     ;; date / refsub / msg
                     "\\(?:\\(?:[^@\n]+@{\\(?6:[^}\n]+\\)}\x0c"
                     "\\(?10:merge \\|autosave \\|restart \\|rewritten \\|[^:\n]+: \\)?"
                     "\\(?2:.*\\)\\)\\|\x0c\\)$"))

    (define magit-reflog-subject-re
      (string-append "\\(?1:[^ ]+\\) ?"                       ; command
                     "\\(?2:\\(?: ?-[^ ]+\\)+\\)?"            ; option
                     "\\(?: ?(\\(?3:[^)]+\\))\\)?"))          ; type

    (define magit-log-stash-re
      (string-append "^"
                     "\\(?1:[^\x0c\n]+\\)\x0c"              ; "hash"
                     "\\(?5:[^\x0c\n]*\\)\x0c"              ; author
                     "\\(?6:[^\x0c\n]+\\)\x0c"              ; date
                     "\\(?2:.*\\)$"))                         ; msg

    ;; `magit-refs.el''s two settings, read by the cherry style's
    ;; indent. **Placement departure**: Emacs declares them in
    ;; magit-refs.el, but this library reads them and sits below
    ;; magit-refs, so the single declaration lives here and
    ;; magit-refs.scm imports them (one binding for the option, so
    ;; Customize and both readers agree).
    (define-custom *magit-refs-show-commit-count* #f
      "Whether to show commit counts in Magit-Refs mode buffers.

all    Show counts for branches and tags.
branch Show counts for branches only.
nil    Never show counts.

To change the value in an existing buffer use the command
`magit-refs-set-show-commit-count'."
      :package-version '(magit . "2.1.0")
      :group 'magit-refs
      :local 'permanent-only
      :safe (lambda (x) (memq x '(all branch #f)))
      :type '(choice (const :tag "For branches and tags" all)
                     (const :tag "For branches only"     branch)
                     (const :tag "Never")))

    (define-custom *magit-refs-focus-column-width* 5
      "Width of the focus column in `magit-refs-mode' buffers.

The focus column is the first column, which marks one
branch (usually the current branch) as the focused branch using
\"*\" or \"@\".  For each other reference, this column optionally
shows how many commits it is ahead of the focused branch and \"<\",
or if it isn't ahead then the commits it is behind and \">\", or if it
isn't behind either, then a \"=\".

This column may also display only \"*\" or \"@\" for the focused
branch, in which case this option is ignored.  Use \"L v\" to
change the verbosity of this column."
      :package-version '(magit . "2.12.0")
      :group 'magit-refs
      :type 'integer)

    ;; `magit-reflog.el''s `magit-reflog-format-subject' is a
    ;; `declare-function` in Emacs; that library is above this one and
    ;; installs the seam as it loads.
    (define *magit-reflog-format-subject-function* (make-parameter #f))

    ;; `defvar magit-log-count': `magit-log-wash-log' `let'-binds it,
    ;; so it is a parameter here.
    (define *magit-log-count* (make-parameter #f))

    (define (magit-log-wash-log style args)
      (set! args (flatten-tree args))
      (when (if (derived-mode-p 'magit-log-mode)
                (magit-log--color-graph)
                (and (member "--graph" args)
                     (member "--color" args)))
        (let ((ansi-color-apply-face-function
               (lambda (beg end face)
                 (put-text-property beg end 'font-lock-face
                                    (or face 'magit-log-graph)))))
          (ansi-color-apply-on-region (point-min) (point-max))))
      (when (eq? style 'cherry)
        (reverse-region (point-min) (point-max)))
      (parameterize ((*magit-log-count* 0))
        (when (looking-at "^\\.\\.\\.")
          (magit-delete-line))
        (magit-wash-sequence
         (apply-partially magit-log-wash-rev style (magit-abbrev-length)))
        (if (derived-mode-p 'magit-log-mode 'magit-reflog-mode)
            (when (eq? (*magit-log-count*) (magit-log-get-commit-limit))
              (magit-insert-section (longer)
                (insert-text-button
                 (substitute-command-keys
                  (format "Type \\<%s>\\[%s] to show more history"
                          'magit-log-mode-map
                          'magit-log-double-commit-limit))
                 'action (lambda (_button)
                           (magit-log-double-commit-limit))
                 'follow-link #t
                 'mouse-face 'magit-section-highlight)))
            (insert #\newline))))

    (cl-defun magit-log-wash-rev (style abbrev)
      (when (derived-mode-p 'magit-log-mode 'magit-reflog-mode)
        (*magit-log-count* (+ 1 (*magit-log-count*))))
      (looking-at
       (cond ((eq? style 'log)        magit-log-heading-re)
             ((eq? style 'cherry)     magit-log-cherry-re)
             ((eq? style 'module)     magit-log-module-re)
             ((eq? style 'reflog)     magit-log-reflog-re)
             ((eq? style 'stash)      magit-log-stash-re)
             ((eq? style 'bisect-vis) magit-log-bisect-vis-re)
             ((eq? style 'bisect-log) magit-log-bisect-log-re)
             (else magit-log-heading-re)))
      (let* ((hash     (match-str 1))
             (msg      (match-str 2))
             (refs     (match-str 3))
             (refs     (and refs (magit-format-ref-labels refs)))
             (graph    (match-string 4))
             (author   (match-str 5))
             (date     (match-str 6))
             (gpg      (match-str 7))
             (cherry   (match-str 8))
             (refsub   (match-str 10))
             (side     (match-str 11))
             (trailers (match-str 12))
             (trailers (and trailers
                            (let ((labels (*magit-log-trailer-labels*)))
                              ((car labels)
                               (mapcar (lambda (s) (split-string s "^_"))
                                       (split-string trailers "^^"))))))
             (align    (or (eq? style 'cherry)
                           (not (member "--stat" (magit-buffer-log-args)))))
             (non-graph-re (if (eq? style 'bisect-vis)
                               magit-log-bisect-vis-re
                               magit-log-heading-re)))
        (magit-delete-line)
        ;; If the reflog entries have been pruned, the output of `git
        ;; reflog show' includes a partial line that refers to the hash
        ;; of the youngest expired reflog entry.
        (when (and (eq? style 'reflog) (not date))
          (cl-return-from magit-log-wash-rev #t))
        (magit-insert-section
            ((eval (cond ((eq? style 'stash) 'stash)
                         ((eq? style 'module) 'module-commit)
                         (else 'commit)))
             hash)
          (set! hash (propertize
                      (if (eq? style 'bisect-log)
                          (magit-rev-parse "--short" hash)
                          hash)
                      'font-lock-face
                      (cond ((and gpg (char=? (string-ref gpg 0) #\G))
                             'magit-signature-good)
                            ((and gpg (char=? (string-ref gpg 0) #\B))
                             'magit-signature-bad)
                            ((and gpg (char=? (string-ref gpg 0) #\U))
                             'magit-signature-untrusted)
                            ((and gpg (char=? (string-ref gpg 0) #\X))
                             'magit-signature-expired)
                            ((and gpg (char=? (string-ref gpg 0) #\Y))
                             'magit-signature-expired-key)
                            ((and gpg (char=? (string-ref gpg 0) #\R))
                             'magit-signature-revoked)
                            ((and gpg (char=? (string-ref gpg 0) #\E))
                             'magit-signature-error)
                            (else 'magit-hash))))
          (when cherry
            (when (and (derived-mode-p 'magit-refs-mode)
                     (*magit-refs-show-commit-count*))
              (insert (make-string (- (*magit-refs-focus-column-width*) 1)
                                   #\space)))
            (insert (propertize cherry 'font-lock-face
                                (if (equal? cherry "-")
                                    'magit-cherry-equivalent
                                    'magit-cherry-unmatched)))
            (insert #\space))
          (when side
            (insert (propertize side 'font-lock-face
                                (if (equal? side "<")
                                    'magit-cherry-equivalent
                                    'magit-cherry-unmatched)))
            (insert #\space))
          (when align
            (insert hash #\space))
          (when graph
            (insert graph))
          (unless align
            (insert hash #\space))
          (unless (*magit-log-show-refname-after-summary*)
            (when refs
              (insert refs #\space))
            (when trailers
              (insert trailers #\space)))
          (when (eq? style 'reflog)
            (insert (format "%-2s " (- (*magit-log-count*) 1)))
            (when refsub
              (let ((subject (*magit-reflog-format-subject-function*)))
                (if subject
                    ;; Emacs's `substring' takes a NEGATIVE end (drop N
                    ;; characters); Guile's does not - `%substring' is
                    ;; Emacs's (fns.c), the tree's spelling for it.
                    (insert (subject
                             (%substring refsub 0
                                         (if (string-search ":" refsub) -2 -1))))
                    (error "magit-reflog-format-subject: load `(schemacs external magit magit-all)' first")))))
          (insert (magit-log--wash-summary msg))
          (when (*magit-log-show-refname-after-summary*)
            (when refs
              (insert #\space refs))
            (when trailers
              (insert #\space trailers)))
          (insert #\newline)
          (when (memq style '(log reflog stash))
            (goto-char (pos-bol))
            (when (and refsub
                       (string-match "\\`\\([^ ]\\) \\+\\(..\\)\\(..\\)" date))
              (set! date (+ (string-to-number (match-str 1 date))
                            (* (string-to-number (match-str 2 date)) 60 60)
                            (* (string-to-number (match-str 3 date)) 60))))
            (magit-log-format-margin hash author date))
          (when (and (eq? style 'cherry)
                     (magit--right-margin-active))
            (apply magit-log-format-margin
                   (cons hash (split-string (magit-rev-format "%aN%x00%ct" hash)
                                            "\x00"))))
          (when (and graph (not (eobp)) (not (looking-at non-graph-re)))
            ;; A literal record separator (`\x1e') marks the
            ;; header block in the output.
            (when (looking-at "\x1e")
              (magit-insert-heading)
              (delete-char 1)
              (magit-insert-section (commit-header)
                (forward-line)
                (magit-insert-heading)
                (re-search-forward "\x1e")
                (delete-char -1)
                (forward-char)
                (insert #\newline))
              (delete-char 1))
            (if (looking-at "^\\(---\\|\n \\|\ndiff\\)")
                (let ((limit (save-excursion
                               (and (re-search-forward non-graph-re #f #t)
                                    (match-beginning 0)))))
                  (unless (oref (magit-insert-section--current) content)
                    (magit-insert-heading))
                  (delete-char (if (looking-at "\n") 1 4))
                  (magit-diff-wash-diffs (list "--stat") limit))
                (begin
                  (when align
                    (set! align (make-string (+ abbrev 1) #\space)))
                  (when (and (not (eobp)) (not (looking-at non-graph-re)))
                    (when align
                      (set! align (make-string (+ abbrev 1) #\space)))
                    (while-e (and (not (eobp)) (not (looking-at non-graph-re)))
                      (when align
                        (save-excursion (insert align)))
                      (forward-line)
                      (magit-make-margin-overlay))
                    ;; When "--format" is used and its value isn't one of
                    ;; the predefined formats, then "git log" does not
                    ;; insert a separator line.
                    (save-excursion
                      (forward-line -1)
                      (looking-at "[-_/|\\*o<>. ]*"))
                    (set! graph (match-string 0))
                    (unless (string-match-p "[/\\.]" graph)
                      (insert graph #\newline))))))))
      #t)

    (define (magit-log--wash-summary summary)
      (with-temp-buffer
        (save-excursion (insert summary))
        (run-hook-wrapped (magit-log-wash-summary-hook)
                          (lambda (fn)
                            (prog1 #f (save-excursion (fn)))))
        (buffer-string)))

    (define (magit-log-refresh-buffer)
      ;; Emacs's nil is a list; here a slot may hold #f (the nil most of
      ;; this file's callers pass), and every walk below expects a list.
      (let ((revs  (or (magit-buffer-log-revisions) '()))
            (args  (or (magit-buffer-log-args) '()))
            (files (or (magit-buffer-log-files) '()))
            (limit (magit-log-get-commit-limit)))
        (magit-set-header-line-format
         ((*magit-log-header-line-function*) revs args files))
        (unless (length= files 1)
          (set! args (remove "--follow" args)))
        (when (and (car (*magit-log-remove-graph-args*))
                   (let ((re (concat "^" (regexp-opt
                                          (*magit-log-remove-graph-args*)))))
                     (seq-some (lambda (arg) (string-match-p re arg)) args)))
          (set! args (remove "--graph" args)))
        (set! args (magit-log--maybe-drop-color-graph args limit))
        ;; Emacs's `when-let*' over the doubled limit and the count;
        ;; the bindings are tried in order and `revs' is replaced by
        ;; its single element at the fourth test.
        (let* ((limit2 (and limit (* 2 limit)))
               (count (and limit2
                           (length= revs 1)
                           (> limit2 1024) ; otherwise it's fast enough
                           (begin (set! revs (car revs)) revs)
                           (not (string-search ".." revs))
                           (not (member revs '("--all" "--branches")))
                           (not (seq-some
                                 (lambda (arg)
                                   (seq-some
                                    (lambda (hack) (string-prefix-p hack arg))
                                    magit-log-disable-graph-hack-args))
                                 args))
                           (magit-git-string "rev-list" "--count"
                                             "--first-parent" args revs))))
          (when count
            (set! revs (if (< (string-to-number count) limit2)
                           revs
                         (format "%s~%s..%s" revs limit2 revs)))))
        (let ((delay (cl-find-if
                      (lambda (arg) (member arg '("++header" "--patch" "--stat")))
                      args)))
          (set!magit-section-inhibit-markers (if delay 'delay #t))
          (set!magit-section-insert-in-reverse (not delay)))
        (magit-insert-section (logbuf)
          (magit--insert-log #t revs args files))))

    (register-magit-refresh-buffer! 'magit-log-mode magit-log-refresh-buffer)

    ;;----------------------------------------------------------------
    ;; Section movement hooks (`magit-log.el:1699-1772').
    ;;----------------------------------------------------------------

    ;; `magit-files.el''s `magit-blob-visit', a `declare-function` in
    ;; Emacs; that library is above this one and installs the seam as
    ;; it loads.
    (define *magit-blob-visit-function* (make-parameter #f))

    (define (magit-log-maybe-show-more-commits section)
      "When point is at the end of a log buffer, insert more commits.

Log buffers end with a button \"Type + to show more history\".
When the use of a section movement command puts point on that
button, then automatically show more commits, without the user
having to press \"+\".

This function is called by `magit-section-movement-hook' and
exists mostly for backward compatibility reasons."
      (when (and (eq? (oref section type) 'longer)
                 (*magit-log-auto-more*))
        (magit-log-double-commit-limit)
        (forward-line -1)
        (magit-section-forward)))

    ;; `add-hook' takes the hook *parameter object*, not its value.
    (add-hook magit-section-movement-hook magit-log-maybe-show-more-commits)
    (add-hook magit-mouse-set-point-hook magit-log-maybe-show-more-commits)

    ;; `defvar' - only ever `setq`-ed.
    (define magit--update-revision-buffer #f)
    (define (set!magit--update-revision-buffer value)
      (set! magit--update-revision-buffer value))

    (define (magit-log-maybe-update-revision-buffer . _ignored)
      "When moving in a log or cherry buffer, update the revision buffer.
If there is no revision buffer in the same frame, then do nothing.
See also info node `(magit)Section Movement'."
      (when (derived-mode-p 'magit-log-mode 'magit-cherry-mode
                            'magit-reflog-mode)
        (magit--maybe-update-revision-buffer)))

    (add-hook magit-section-movement-hook
              magit-log-maybe-update-revision-buffer)
    (add-hook magit-mouse-set-point-hook
              magit-log-maybe-update-revision-buffer)

    (define (magit--maybe-update-revision-buffer)
      (let* ((commit (magit-section-value-if 'commit))
             (buffer (and commit
                          (magit-get-mode-buffer 'magit-revision-mode #f #t))))
        (when buffer
          (set! magit--update-revision-buffer (list commit buffer))
          (run-with-idle-timer
           (magit-update-other-window-delay) #f
           (let ((args (parameterize ((magit-direct-use-buffer-arguments
                                       'selected))
                         (magit-show-commit--arguments))))
             (lambda ()
               (pcase-let ((`(,rev ,buf) magit--update-revision-buffer))
                 (set! magit--update-revision-buffer #f)
                 (when (buffer-live-p buf)
                   (parameterize ((*magit-display-buffer-noselect* #t))
                     (apply magit-show-commit rev args)))
                 (set! magit--update-revision-buffer #f))))))))

    (define magit--update-blob-buffer #f)

    (define (magit-log-maybe-update-blob-buffer . _ignored)
      "When moving in a log or cherry buffer, update the blob buffer.
If there is no blob buffer in the same frame, then do nothing.
See also info node `(magit)Section Movement'."
      (when (derived-mode-p 'magit-log-mode 'magit-cherry-mode
                            'magit-reflog-mode)
        (magit--maybe-update-blob-buffer)))

    (define (magit--maybe-update-blob-buffer)
      (let* ((commit (magit-section-value-if 'commit))
             (buffer (and commit
                          (seq-find
                           (lambda (buf)
                             (with-current-buffer buf
                               (eq? (buffer-local-value buf
                                                        'revert-buffer-function
                                                        #f)
                                    'magit-revert-rev-file-buffer)))
                           (mapcar window-buffer (window-list))))))
        (when buffer
          (set! magit--update-blob-buffer (list commit buffer))
          (run-with-idle-timer
           (magit-update-other-window-delay) #f
           (lambda ()
             (pcase-let ((`(,rev ,buf) magit--update-blob-buffer))
               (set! magit--update-blob-buffer #f)
               (when (buffer-live-p buf)
                 (with-selected-window (get-buffer-window buf)
                   (with-current-buffer buf
                     (save-excursion
                       (let ((blob-visit (*magit-blob-visit-function*)))
                         (if blob-visit
                             (blob-visit (magit-rev-parse rev)
                                         (magit-file-relative-name
                                          (magit-buffer-file-name)))
                             (error "magit-blob-visit: load `(schemacs external magit magit-all)' first")))))))))))))

    ;;----------------------------------------------------------------
    ;; Select Mode (`magit-log.el:1774-1888').
    ;;----------------------------------------------------------------

    ;; Emacs's `define-derived-mode' `defvar's the child's hook; this
    ;; tree's macro is handed the name, and declares it here.
    (define magit-log-select-mode-hook (make-parameter '()))

    (defvar-keymap magit-log-select-mode-map
      :doc "Keymap for `magit-log-select-mode'."
      :parent magit-log-mode-map
      "C-c C-b" #'undefined
      "C-c C-f" #'undefined
      "."       #'magit-log-select-pick
      "e"       #'magit-log-select-pick
      "C-c C-c" #'magit-log-select-pick
      "q"       #'magit-log-select-quit
      "C-c C-k" #'magit-log-select-quit)

    (put 'magit-log-select-pick ':advertised-binding (kbd "C-c C-c"))
    (put 'magit-log-select-quit ':advertised-binding (kbd "C-c C-k"))

    (define-derived-mode (magit-log-select-mode magit-log-mode "Magit Select"
                                               magit-log-select-mode-map
                                               magit-log-select-mode-hook)
      "Mode for selecting a commit from history.

This mode is documented in info node `(magit)Select from Log'.

\\<magit-mode-map>\
Type \\[magit-refresh] to refresh the current buffer.
Type \\[magit-visit-thing] or \\[magit-diff-show-or-scroll-up] \
to visit the commit at point.

\\<magit-log-select-mode-map>\
Type \\[magit-log-select-pick] to select the commit at point.
Type \\[magit-log-select-quit] to abort without selecting a commit."
      :group 'magit-log
      (magit-hack-dir-local-variables))

    (put 'magit-log-select-mode 'magit-log-default-arguments
         '("--graph" "-n256" "--decorate"))

    (define (magit-log-select-setup-buffer revs args select-section)
      (magit-setup-buffer 'magit-log-select-mode #f
        :select-section select-section
        (magit-buffer-log-revisions revs)
        (magit-buffer-log-args args)))

    (define (magit-log-select-refresh-buffer)
      (set!magit-section-inhibit-markers #t)
      (set!magit-section-insert-in-reverse #t)
      (magit-insert-section (logbuf)
        (magit--insert-log #t (magit-buffer-log-revisions)
          (magit-log--maybe-drop-color-graph
           (magit-buffer-log-args)
           (magit-log-get-commit-limit)))))

    (register-magit-refresh-buffer! 'magit-log-select-mode
                                    magit-log-select-refresh-buffer)

    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-log-select-mode))
      (magit-buffer-log-revisions))

    (define (magit-log-select-pick-function)
      (buffer-local-value (current-buffer) 'magit-log-select-pick-function #f))
    (define (set!magit-log-select-pick-function value)
      (set-buffer-local-value! (current-buffer) 'magit-log-select-pick-function
                               value))
    (define (magit-log-select-quit-function)
      (buffer-local-value (current-buffer) 'magit-log-select-quit-function #f))
    (define (set!magit-log-select-quit-function value)
      (set-buffer-local-value! (current-buffer) 'magit-log-select-quit-function
                               value))

    (define (magit-log-select pick . rest-arg)
      "Use a Popup to select one of several alternatives.
PICK is called with one argument, the selected commit."
      (let ((msg (%magit-log-opt rest-arg 0))
            (quit (%magit-log-opt rest-arg 1))
            (branch (%magit-log-opt rest-arg 2))
            (args (%magit-log-opt rest-arg 3))
            (initial (%magit-log-opt rest-arg 4)))
        (unless initial
          (set! initial (magit-commit-at-point)))
        (magit-log-select-setup-buffer
         (or branch (magit-get-current-branch) "HEAD")
         (append args
                 (car (magit-log--get-value 'magit-log-select-mode 'direct)))
         (lambda ()
           (if initial
               (magit-log-goto-commit-section initial)
               (let loop ()
                 (let ((rev (magit-section-value-if 'commit)))
                   (when (and rev
                              (string-match-p
                               "\\`\\(squash!\\|fixup!\\|amend!\\)"
                               (magit-rev-format "%s" rev)))
                     (let ((section (magit-current-section)))
                       (let ((next (car (magit-section-siblings section 'next))))
                         (when next
                           (magit-section-goto next)
                           (loop))))))))))
        (set!magit-log-select-pick-function pick)
        (set!magit-log-select-quit-function quit)
        (when (*magit-log-select-show-usage*)
          (let ((pick-str (propertize (substitute-command-keys
                                       "\\[magit-log-select-pick]")
                                      'font-lock-face
                                      'magit-header-line-key))
                (quit-str (propertize (substitute-command-keys
                                       "\\[magit-log-select-quit]")
                                      'font-lock-face
                                      'magit-header-line-key)))
            (set! msg (format-spec
                       (if msg
                           (if (string-suffix-p "," msg)
                               (concat msg " or %q to abort")
                               msg)
                           "Type %p to select commit at point, or %q to abort")
                       `((#\p . ,pick-str)
                         (#\q . ,quit-str)))))
          ;; The face call edits MSG in place; Emacs ignores its value.
          (magit--add-face-text-property
           0 (length msg) 'magit-header-line-log-select #t msg)
          (when (memq (*magit-log-select-show-usage*) '(both header-line))
            (magit-set-header-line-format msg))
          (when (memq (*magit-log-select-show-usage*) '(both echo-area))
            (message "%s" (substring-no-properties msg))))))

    (define-command (magit-log-select-pick)
      "Select the commit at point and act on it.
Call `magit-log-select-pick-function' with the selected
commit as argument."
      (interactive)
      (let ((fun (magit-log-select-pick-function))
            (rev (magit-commit-at-point)))
        (magit-mode-bury-buffer 'kill)
        (when fun (fun rev))))

    (define-command (magit-log-select-quit)
      "Abort selecting a commit, don't act on any commit.
Call `magit-log-select-quit-function' if set."
      (interactive)
      (let ((fun (magit-log-select-quit-function)))
        (magit-mode-bury-buffer 'kill)
        (when fun (fun))))

    ;;----------------------------------------------------------------
    ;; Cherry Mode (`magit-log.el:1890-1956').
    ;;----------------------------------------------------------------

    ;; `magit-status.el''s two header inserters, `declare-function`s in
    ;; Emacs; that library is above this one and magit-all installs
    ;; both seams.
    (define *magit-insert-head-branch-header-function* (make-parameter #f))
    (define *magit-insert-upstream-branch-header-function*
      (make-parameter #f))

    (define magit-cherry-mode-hook (make-parameter '()))

    (defvar-keymap magit-cherry-mode-map
      :doc "Keymap for `magit-cherry-mode'."
      :parent magit-mode-map
      "q" #'magit-log-bury-buffer
      "L" #'magit-margin-settings)

    (define-derived-mode (magit-cherry-mode magit-mode "Magit Cherry"
                                            magit-cherry-mode-map
                                            magit-cherry-mode-hook)
      "Mode for looking at commits not merged upstream.

\\<magit-mode-map>\
Type \\[magit-refresh] to refresh the current buffer.
Type \\[magit-visit-thing] or \\[magit-diff-show-or-scroll-up] \
to visit the commit at point.

Type \\[magit-cherry-pick] to apply the commit at point.

\\{magit-cherry-mode-map}"
      :interactive #f
      :group 'magit-log
      (magit-hack-dir-local-variables)
      (set!magit--imenu-group-types 'cherries))

    (register-magit-mode-function! 'magit-cherry-mode magit-cherry-mode)

    (define (magit-buffer-cherry-upstream)
      (buffer-local-value (current-buffer) 'magit-buffer-cherry-upstream #f))
    (define (set!magit-buffer-cherry-upstream value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-cherry-upstream
                               value))
    (define (magit-buffer-cherry-range)
      (buffer-local-value (current-buffer) 'magit-buffer-cherry-range #f))
    (define (set!magit-buffer-cherry-range value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-cherry-range
                               value))

    (define (magit-cherry-setup-buffer head upstream)
      (magit-setup-buffer 'magit-cherry-mode #f
        ;; Emacs's `magit-buffer-refname' is a `defvaralias' of
        ;; `magit-buffer-revision'; an alias has no binding of its own
        ;; here, so the target's name is used (the setup macro's VAR is
        ;; the symbol it stores under).
        (magit-buffer-revision head)
        (magit-buffer-cherry-upstream upstream)
        (magit-buffer-cherry-range (concat upstream ".." head))))

    (define (magit-cherry-refresh-buffer)
      (set!magit-section-insert-in-reverse #t)
      (magit-insert-section (cherry)
        (magit-run-section-hook (magit-cherry-sections-hook))))

    (register-magit-refresh-buffer! 'magit-cherry-mode
                                    magit-cherry-refresh-buffer)

    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-cherry-mode))
      (magit-buffer-cherry-range))

    (define-command (magit-cherry head upstream)
      "Show commits in a branch that are not merged in the upstream branch."
      (interactive
       (let ((head (magit-read-branch "Cherry head")))
         (list head (magit-read-other-branch "Cherry upstream" head
                                             (magit-get-upstream-branch head)))))
      (magit-cherry-setup-buffer head upstream))

    (define (magit-insert-cherry-headers)
      "Insert headers appropriate for `magit-cherry-mode' buffers."
      (let ((branch (magit-branch-set-face (magit-buffer-revision)))
            (upstream (magit-branch-set-face (magit-buffer-cherry-upstream))))
        (let ((head-fn (*magit-insert-head-branch-header-function*)))
          (if head-fn
              (head-fn branch)
              (error "magit-insert-head-branch-header: load `(schemacs external magit magit-all)' first")))
        (let ((up-fn (*magit-insert-upstream-branch-header-function*)))
          (if up-fn
              (up-fn branch upstream "Upstream: ")
              (error "magit-insert-upstream-branch-header: load `(schemacs external magit magit-all)' first")))
        (insert #\newline)))

    (define (magit-insert-cherry-commits)
      "Insert commit sections into a `magit-cherry-mode' buffer."
      (magit-insert-section (cherries)
        (magit-insert-heading #t "Cherry commits")
        (magit-git-wash (apply-partially magit-log-wash-log 'cherry)
          "cherry" "-v" "--abbrev"
          (magit-buffer-cherry-upstream)
          (magit-buffer-revision))))

    ;;----------------------------------------------------------------
    ;; Log Sections (`magit-log.el:1958-2156').
    ;;----------------------------------------------------------------

    ;; `magit-status.el''s `magit-status-sections-hook' (`:222'-ish), a
    ;; `declare-function`-style forward reference in Emacs; declared
    ;; here with a placement note until magit-status lands (the
    ;; `*magit-refs-show-commit-count*` precedent). Its Emacs name is a
    ;; hook and hooks keep their bare names.
    (define magit-status-sections-hook (make-parameter '()))

    (defvar-keymap magit-log-section-map
      :doc "Keymap for log sections.
The classes `magit-{unpulled,unpushed,unmerged}-section' derive
from the abstract `magit-log-section' class.  Accordingly this
keymap is the parent of their keymaps."
      "<remap> <magit-visit-thing>" 'magit-diff-dwim
      "<1>" (magit-menu-item "Visit diff" 'magit-diff-dwim))

    (cl-defmethod magit-section-ident-value ((section magit-unpulled-section))
      "Return \"..@{push}\".
\"..@{push}\" cannot be used as the value because that is ambiguous
if `push.default' does not allow a 1:1 mapping, and many commands
would fail because of that.  But here that does not matter and we
need an unique value, so we use that string in the pushremote case."
      (let ((value (oref section value)))
        (if (equal? value "..@{upstream}") value "..@{push}")))

    ;; `magit-define-section-jumper` is not hygienic across a library
    ;; boundary (its template-bound locals come out unbound), so the
    ;; four jumpers are written out, as magit-diff.scm's three are.
    (define (%magit-log-section-jump expand heading type value)
      (let ((section (magit-get-section
                      (cons (cons type value)
                            (magit-section-ident (magit-root-section))))))
        (cond (section
               (goto-char (%pos (oref section start)))
               (when expand
                 (with-local-quit (magit-section-show section))
                 (recenter 0)))
              (else (message "Section \"%s\" wasn't found" heading)))))

    (define-command (magit-jump-to-unpulled-from-upstream . args)
      "Jump to the section \"Unpulled from @{upstream}\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-log-section-jump (and (pair? args) (car args))
                               "Unpulled from @{upstream}"
                               'unpulled "..@{upstream}"))

    (define-command (magit-jump-to-unpulled-from-pushremote . args)
      "Jump to the section \"Unpulled from <push-remote>\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-log-section-jump (and (pair? args) (car args))
                               "Unpulled from <push-remote>"
                               'unpulled "..@{push}"))

    (define-command (magit-jump-to-unpushed-to-upstream . args)
      "Jump to the section \"Unpushed to @{upstream}\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-log-section-jump (and (pair? args) (car args))
                               "Unpushed to @{upstream}"
                               'unpushed "@{upstream}.."))

    (define-command (magit-jump-to-unpushed-to-pushremote . args)
      "Jump to the section \"Unpushed to <push-remote>\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-log-section-jump (and (pair? args) (car args))
                               "Unpushed to <push-remote>"
                               'unpushed "@{push}.."))

    (define (magit-insert-unpulled-from-upstream)
      "Insert commits that haven't been pulled from the upstream yet."
      (let ((upstream (magit-get-upstream-branch)))
        (when upstream
          (magit-insert-section (unpulled "..@{upstream}" #t)
            (magit-insert-heading
             (format (propertize "Unpulled from %s."
                                 'font-lock-face 'magit-section-heading)
                     upstream))
            (magit--insert-log #f "..@{upstream}" (magit-buffer-log-args))
            (magit-log-insert-child-count)))))


    (define (magit-insert-unpulled-from-pushremote)
      "Insert commits that haven't been pulled from the push-remote yet."
      (let* ((target (magit-get-push-branch))
             (range (and target (concat ".." target))))
        (when (and range (magit--insert-pushremote-log-p))
          (magit-insert-section (unpulled range #t)
            (magit-insert-heading
             (format (propertize "Unpulled from %s."
                                 'font-lock-face 'magit-section-heading)
                     (propertize target 'font-lock-face 'magit-branch-remote)))
            (magit--insert-log #f range (magit-buffer-log-args))
            (magit-log-insert-child-count)))))

    (cl-defmethod magit-section-ident-value ((section magit-unpushed-section))
      "Return \"..@{push}\".
\"..@{push}\" cannot be used as the value because that is ambiguous
if `push.default' does not allow a 1:1 mapping, and many commands
would fail because of that.  But here that does not matter and we
need an unique value, so we use that string in the pushremote case."
      (let ((value (oref section value)))
        (if (equal? value "@{upstream}..") value "@{push}..")))

    ;; The C's jumper for this section also carries `:if' and
    ;; `:description' transient decoration (`Recent commits' versus
    ;; `Unmerged into upstream'); the macro's named gap drops both, so
    ;; the command above has no decoration either.

    (define (magit-insert-unpushed-to-upstream-or-recent)
      "Insert section showing unpushed or other recent commits.
If an upstream is configured for the current branch and it is
behind of the current branch, then show the commits that have
not yet been pushed into the upstream branch.  If no upstream is
configured or if the upstream is not behind of the current branch,
then show the last `magit-log-section-commit-count' commits."
      (let ((upstream (magit-get-upstream-branch)))
        (if (or (not upstream)
                (magit-rev-ancestor-p "HEAD" upstream))
            (magit-insert-recent-commits 'unpushed "@{upstream}..")
            (magit-insert-unpushed-to-upstream))))

    (define (magit-insert-unpushed-to-upstream)
      "Insert commits that haven't been pushed to the upstream yet."
      (when (magit-git-success "rev-parse" "@{upstream}")
        (magit-insert-section (unpushed "@{upstream}..")
          (magit-insert-heading
           (format (propertize "Unmerged into %s."
                               'font-lock-face 'magit-section-heading)
                   (magit-get-upstream-branch)))
          (magit--insert-log #f "@{upstream}.." (magit-buffer-log-args))
          (magit-log-insert-child-count))))

    (define (magit-insert-recent-commits . rest-arg)
      "Insert section showing recent commits.
Show the last `magit-log-section-commit-count' commits."
      (let* ((type (%magit-log-opt rest-arg 0))
             (value (%magit-log-opt rest-arg 1))
             (start (format "HEAD~%s" (*magit-log-section-commit-count*)))
             (range (and (magit-rev-verify start)
                         (concat start "..HEAD"))))
        (magit-insert-section ((eval (or type 'recent))
                               (or value range)
                               #t)
          (magit-insert-heading "Recent commits")
          (magit--insert-log #f
            (and (member "--graph" (magit-buffer-log-args)) range)
            (cons (format "-n%d" (*magit-log-section-commit-count*))
                  (seq-remove (lambda (arg) (string-prefix-p "-n" arg))
                              (magit-buffer-log-args)))))))


    (define (magit-insert-unpushed-to-pushremote)
      "Insert commits that haven't been pushed to the push-remote yet."
      (let* ((target (magit-get-push-branch))
             (range (and target (concat target ".."))))
        (when (and range (magit--insert-pushremote-log-p))
          (magit-insert-section (unpushed range #t)
            (magit-insert-heading
             (format (propertize "Unpushed to %s."
                                 'font-lock-face 'magit-section-heading)
                     (propertize target 'font-lock-face 'magit-branch-remote)))
            (magit--insert-log #f range (magit-buffer-log-args))
            (magit-log-insert-child-count)))))

    (define (magit--insert-pushremote-log-p)
      (magit--with-refresh-cache
          (cons (default-directory) 'magit--insert-pushremote-log-p)
        (not (and (equal? (magit-get-push-branch)
                          (magit-get-upstream-branch))
                  (or (memq 'magit-insert-unpulled-from-upstream
                            (magit-status-sections-hook))
                      (memq 'magit-insert-unpulled-from-upstream-or-recent
                            (magit-status-sections-hook)))))))

    (define (magit-log-insert-child-count)
      (when (magit-section-show-child-count)
        (let ((count (length (oref (magit-insert-section--current) children))))
          (when (> count 0)
            (when (eq? count (magit-log-get-commit-limit))
              (set! count (format "%s+" count)))
            (save-excursion
              (goto-char (- (%pos (oref (magit-insert-section--current) content)) 2))
              (insert (format " (%s)" count))
              (delete-char 1))))))

    ;; The auxiliary log sections.

    (define (magit-insert-unpulled-cherries)
      "Insert section showing unpulled commits.
Like `magit-insert-unpulled-from-upstream' but prefix each commit
which has not been applied yet (i.e., a commit with a patch-id
not shared with any local commit) with \"+\", and all others with
\"-\"."
      (when (magit-git-success "rev-parse" "@{upstream}")
        (magit-insert-section (unpulled "..@{upstream}")
          (magit-insert-heading #t "Unpulled commits")
          (magit-git-wash (apply-partially magit-log-wash-log 'cherry)
            "cherry" "-v" (magit-abbrev-arg)
            (magit-get-current-branch) "@{upstream}"))))

    (define (magit-insert-unpushed-cherries)
      "Insert section showing unpushed commits.
Like `magit-insert-unpushed-to-upstream' but prefix each commit
which has not been applied to upstream yet (i.e., a commit with
a patch-id not shared with any upstream commit) with \"+\", and
all others with \"-\"."
      (when (magit-git-success "rev-parse" "@{upstream}")
        (magit-insert-section (unpushed "@{upstream}..")
          (magit-insert-heading #t "Unpushed commits")
          (magit-git-wash (apply-partially magit-log-wash-log 'cherry)
            "cherry" "-v" (magit-abbrev-arg) "@{upstream}"))))

    ;; Declared here so its standard's inserters exist: `define-custom'
    ;; evaluates STANDARD at declaration.
    (define-custom magit-cherry-sections-hook
      (list magit-insert-cherry-headers
            magit-insert-cherry-commits)
      "Hook run to insert sections into the cherry buffer."
      :package-version '(magit . "2.1.0")
      :group 'magit-log
      :type 'hook)
(register-magit-setup-buffer! 'magit-log-mode magit-log-setup-buffer)
    (register-magit-setup-buffer! 'magit-cherry-mode
                                  magit-cherry-setup-buffer)

    
    ;; The transient half of the four `magit-define-section-jumper'
    ;; forms (`magit-log.el:1978-2080'): the bodies are written out
    ;; above. The unpushed-to-upstream jumper's `:if' covers both
    ;; inserters it may be given, as its own `:if' does in Emacs.
    (magit--register-section-jumper!
     magit-jump-to-unpulled-from-upstream "Unpulled from @{upstream}"
     'unpulled "..@{upstream}" magit-insert-unpulled-from-upstream)
    (magit--register-section-jumper!
     magit-jump-to-unpulled-from-pushremote "Unpulled from <push-remote>"
     'unpulled "..@{push}" magit-insert-unpulled-from-pushremote)
    (magit--register-section-jumper!
     magit-jump-to-unpushed-to-upstream "Unpushed to @{upstream}"
     'unpushed "@{upstream}.."
     (list magit-insert-unpushed-to-upstream-or-recent
           magit-insert-unpushed-to-upstream))
    (magit--register-section-jumper!
     magit-jump-to-unpushed-to-pushremote "Unpushed to <push-remote>"
     'unpushed "@{push}.." magit-insert-unpushed-to-pushremote)

  )
)
