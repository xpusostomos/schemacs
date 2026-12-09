(define-library (schemacs external magit magit-refs)
  ;; GNU Magit's `lisp/magit-refs.el' (Magit 4.7.2), ported whole:
  ;; the options, the mode, the `magit-show-refs' prefix, the section
  ;; keymaps, and the five section inserters with their helpers.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Options are starred parameters read by calling**, except
  ;; `magit-refs-margin', which magit-margin's `magit--right-margin-
  ;; option' names by *symbol* (`(custom--getter 'magit-refs-margin)')
  ;; and so keeps its Emacs name - the `magit-log-select-margin'
  ;; precedent. `magit-refs-mode-hook' and
  ;; `magit-refs-sections-hook' keep their Emacs names too (hooks are
  ;; the user interface).
  ;;
  ;; **Buffer-local accessor pairs**: Emacs `setq-local's
  ;; `magit-refs-show-commit-count' (`:local 'permanent-only') and
  ;; `magit-refs-primary-column-width' (in
  ;; `magit-refs--format-local-branches'), so each is a
  ;; `define-custom' parameter *plus* a buffer-slot accessor pair; the
  ;; starred name is the global default. `magit-buffer-refs-args' and
  ;; `magit-buffer-refs-upstream' are `defvar-local's, so they are
  ;; accessor pairs only.
  ;;
  ;; **Placement departures**:
  ;;   * `magit-insert-error-header' is magit-status.el's function
  ;;     (`:578'), but it is the first entry of this mode's sections
  ;;     hook and magit-status is not ported yet; it is a small
  ;;     function and it lives here until magit-status.scm lands.
  ;;   * `magit-menu-alternative-section-hook' is never `defvar'ed by
  ;;     Magit 4.7.2 - magit-section.el only runs it by name, which
  ;;     treats an unbound variable as empty - and `add-hook' is what
  ;;     brings it into being. The tree's `add-hook' takes the
  ;;     parameter object, so the parameter is declared here (by its
  ;;     only writer) and registered under its Emacs name so
  ;;     magit-section's `%hook-parameter' lookup finds it.
  ;;
  ;; **A keymap slot names a command by symbol**, and the remap keys
  ;; name here to commands in libraries not yet ported
  ;; (`magit-branch-rename', `magit-branch-delete', `magit-tag-delete',
  ;; `magit-remote-rename', `magit-remote-remove') - binding them as
  ;; symbols is Emacs's shape and the lookup resolves them through the
  ;; command table as those libraries load.
  (export magit-refs-mode-hook magit-refs-sections-hook
          *magit-refs-show-commit-count* magit-refs-show-commit-count
          set!magit-refs-show-commit-count
          *magit-refs-pad-commit-counts* magit-refs-show-push-remote
          *magit-refs-show-remote-prefix*
          *magit-refs-show-branch-descriptions*
          magit-refs-margin *magit-refs-margin-for-tags*
          *magit-refs-primary-column-width*
          magit-refs-primary-column-width
          set!magit-refs-primary-column-width
          *magit-refs-focus-column-width* *magit-refs-filter-alist*
          *magit-visit-ref-behavior*
          magit-refs-mode-map magit-refs-mode
          magit-buffer-refs-args set!magit-buffer-refs-args
          magit-buffer-refs-upstream set!magit-buffer-refs-upstream
          magit-refs-setup-buffer magit-refs-refresh-buffer
          magit-show-refs magit-show-refs-arguments
          magit-for-each-ref:--contains magit-for-each-ref:--sort
          magit-read-ref-sort magit-show-refs-head
          magit-show-refs-current magit-show-refs-other
          magit-refs-set-show-commit-count magit-visit-ref
          magit-remote-section-map magit-branch-section-map
          magit-shelved-branch-section-map magit-tag-section-map
          magit--painted-branch-as-menu-section
          magit-insert-branch-description magit-insert-tags
          magit-insert-remote-branches magit-insert-local-branches
          magit-insert-shelved-branches
          magit-refs--format-local-branches
          magit-refs--format-local-branch
          magit-refs--format-focus-column
          magit-refs--propertize-branch
          magit-refs--insert-refname-p
          magit-refs--insert-cherry-commits
          magit-refs--maybe-format-margin magit-insert-error-header)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let))
    (only (schemacs external cond-let cond-let) cond-let cond-let*)
    (schemacs external llama llama)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs symbol-props) put)
    (only (schemacs core syntax-macros) dolist push prog1 when-e)
    (only (schemacs core pcase) pcase pcase-let pcase-lambda)
    (only (schemacs core cl-seq) cl-substitute cl-find-if)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core eieio)
          cl-defmethod oref oset slot-boundp slot-value)
    (only (oop goops) slot-set!)
    (only (schemacs core derived) derived-mode-p define-derived-mode)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs subr) user-error add-hook apply-partially cdr-safe
          split-string last butlast alist-get)
    (only (schemacs core subr-x) string-join)
    (only (schemacs fns) concat mapcar nreverse nth)
    (only (schemacs data) atom number-to-string)
    (only (schemacs core seq) seq-keep seq-find)
    (only (schemacs buffer) major-mode buffer-local-value
          set-buffer-local-value! current-buffer call-with-buffer-local
          *kill-buffer-hook*)
    (only (schemacs editfns) point insert format message propertize)
    (only (schemacs search) string-match string-match-p
          looking-at)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs command) define-command call-interactively
          current-prefix-arg)
    (only (schemacs minibuffer) read-char-choice)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs transient)
          transient-define-prefix transient-define-argument
          transient-define-suffix transient-setup transient-args
          transient-current-command transient-values)
    (only (schemacs external magit magit-base)
          magit-completing-read magit-read-char-case
          magit-custom-initialize-reset magit-set-header-line-format)
    (only (schemacs external magit magit-git)
          magit-get magit-get-current-branch magit-list-remotes
          magit-git-lines magit-rev-parse magit-rev-verify
          magit-get-mode-buffer magit-branch-p magit-rev-eq
          magit-call-git magit-git-wash magit-abbrev-arg
          magit-rev-format magit-rev-diff-count magit-read-other-branch
          magit-split-branch-name magit-ref-namespaces magit-list-refs
          magit--painted-branch-at-point)
    (only (schemacs external magit magit-section)
          magit-section magit-insert-section magit-insert-heading
          magit-insert-section-body magit-run-section-hook
          magit-register-section-hook! magit-section-match
          magit-menu-item magit-menu-position magit-current-section
          magit--propertize-face
          magit--imenu-group-types set!magit--imenu-group-types)
    (only (schemacs external magit magit-mode)
          magit-setup-buffer magit-hack-dir-local-variables
          magit-mode magit-mode-map magit-refresh
          register-magit-refresh-buffer! register-magit-mode-function!
          magit-preserve-section-visibility-cache magit-buffer-value
          magit-setup-buffer-internal
          magit-prefix-use-buffer-arguments
          magit-direct-use-buffer-arguments)
    (only (schemacs external magit magit-margin)
          magit--right-margin-active magit--right-margin-delayed
          set!magit--right-margin-delayed magit-make-margin-overlay
          magit-margin-set-variable magit-log-margin--custom-type
          magit-margin-settings)
    (only (schemacs external magit magit-log)
          *magit-log-margin* magit-log--wash-summary magit-log-wash-log
          magit-log-format-margin)
    (only (schemacs external magit magit-transient)
          magit-transient-read-revision)
    (only (schemacs external magit magit-process)
          magit-this-error set!magit-this-error
          *magit-show-process-buffer-hint*)
    (only (schemacs external magit magit-diff)
          magit-show-commit))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:31'
    ;;----------------------------------------------------------------

    (defgroup magit-refs ()
      "Inspect and manipulate Git branches and tags."
      :link '(info-link "(magit)References Buffer")
      :group 'magit-modes)

    (define-custom magit-refs-mode-hook '()
      "Hook run after entering Magit-Refs mode."
      :package-version '(magit . "2.1.0")
      :group 'magit-refs
      :type 'hook)

    ;; `magit-refs-sections-hook' is declared at the end of the library,
    ;; where the five inserters its standard names are defined (a
    ;; `define-custom' evaluates STANDARD when it is declared).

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

    ;; The buffer-local accessor pair: Emacs `setq-local's it (both in
    ;; `magit-refs-refresh-buffer' and in the command), and
    ;; `:local 'permanent-only' keeps it across a major-mode change.
    (define (magit-refs-show-commit-count . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'magit-refs-show-commit-count
                            (*magit-refs-show-commit-count*))))
    (define (set!magit-refs-show-commit-count value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'magit-refs-show-commit-count value)))
    (put 'magit-refs-show-commit-count 'permanent-local #t)

    (define-custom *magit-refs-pad-commit-counts* #f
      "Whether to pad all counts on all sides in `magit-refs-mode' buffers.

If this is nil, then some commit counts are displayed right next
to one of the branches that appear next to the count, without any
space in between.  This might look bad if the branch name faces
look too similar to `magit-dimmed'.

If this is non-nil, then spaces are placed on both sides of all
commit counts."
      :package-version '(magit . "2.12.0")
      :group 'magit-refs
      :type 'boolean)

    (define magit-refs-show-push-remote #f)
    ;; ^ `defvar magit-refs-show-push-remote' (`:87'): "Whether to show
    ;; the push-remotes of local branches. ... Unfortunately there is a
    ;; bug in Git that makes this useless ..., so this isn't enabled
    ;; yet." A `defvar' nothing sets and no user option; read bare.

    (define-custom *magit-refs-show-remote-prefix* #f
      "Whether to show the remote prefix in lists of remote branches.

This is redundant because the name of the remote is already shown
in the heading preceding the list of its branches."
      :package-version '(magit . "2.12.0")
      :group 'magit-refs
      :type 'boolean)

    (define-custom *magit-refs-show-branch-descriptions* #f
      "Whether to show the description, if any, of local branches.
To distinguish branch descriptions from the commit summary of the tip,
which is shown when there is no description or this option is disabled,
descriptions use the bold face."
      :package-version '(magit . "4.3.0")
      :group 'magit-refs
      :type 'boolean)

    (define-custom magit-refs-margin
      (list #f
            (nth 1 (*magit-log-margin*))
            'magit-log-margin-width #f
            (nth 4 (*magit-log-margin*)))
      "Format of the margin in `magit-refs-mode' buffers.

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
      :group 'magit-refs
      :group 'magit-margin
      :safe (lambda (x) (memq x '(all branch #f)))
      :type magit-log-margin--custom-type
      :initialize magit-custom-initialize-reset
      :set-after '(magit-log-margin)
      :set (apply-partially magit-margin-set-variable 'magit-refs-mode))

    (define-custom *magit-refs-margin-for-tags* #f
      "Whether to show information about tags in the margin.

This is disabled by default because it is slow if there are many
tags."
      :package-version '(magit . "2.9.0")
      :group 'magit-refs
      :group 'magit-margin
      :type 'boolean)

    (define-custom *magit-refs-primary-column-width* '(16 . 32)
      "Width of the focus column in `magit-refs-mode' buffers.

The primary column is the column that contains the name of the
branch that the current row is about.

If this is an integer, then the column is that many columns wide.
Otherwise it has to be a cons-cell of two integers.  The first
specifies the minimal width, the second the maximal width.  In that
case the actual width is determined using the length of the names
of the shown local branches.  (Remote branches and tags are not
taken into account when calculating to optimal width.)"
      :package-version '(magit . "2.12.0")
      :group 'magit-refs
      :type '(choice (integer :tag "Constant wide")
                     (cons    :tag "Wide constrains"
                              (integer :tag "Minimum")
                              (integer :tag "Maximum"))))

    ;; The buffer-local accessor pair: `setq-local's it in
    ;; `magit-refs--format-local-branches'.
    (define (magit-refs-primary-column-width . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'magit-refs-primary-column-width
                            (*magit-refs-primary-column-width*))))
    (define (set!magit-refs-primary-column-width value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'magit-refs-primary-column-width
                                 value)))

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

    (define-custom *magit-refs-filter-alist* '()
      "Alist controlling which refs are omitted from `magit-refs-mode' buffers.

The purpose of this option is to forgo displaying certain refs
based on their name.  If you want to not display any refs of a
certain type, then you should remove the appropriate function
from `magit-refs-sections-hook' instead.

All keys are tried in order until one matches.  Then its value
is used and subsequent elements are ignored.  If the value is
non-nil, then the reference is displayed, otherwise it is not.
If no element matches, then the reference is displayed.

A key can either be a regular expression that the refname has to
match, or a function that takes the refname as only argument and
returns a boolean.  A remote branch such as \"origin/master\" is
displayed as just \"master\", however for this comparison the
former is used."
      :package-version '(magit . "2.12.0")
      :group 'magit-refs
      :type '(alist :key-type   (choice  :tag "Key" regexp function)
                    :value-type (boolean :tag "Value"
                                         :on  "show (non-nil)"
                                         :off "omit (nil)")))
    ;; ^ The function arm is `(procedure? key)' here (no function
    ;; obarray); a key that is a *symbol* naming a function would be a
    ;; regexp attempt in this tree.

    (define-custom *magit-visit-ref-behavior* '()
      "Control how `magit-visit-ref' behaves in `magit-refs-mode' buffers.

By default `magit-visit-ref' behaves like `magit-show-commit',
in all buffers, including `magit-refs-mode' buffers.  When the
type of the section at point is `commit' then \"RET\" is bound to
`magit-show-commit', and when the type is either `branch' or
`tag' then it is bound to `magit-visit-ref'.

\"RET\" is one of Magit's most essential keys and at least by
default it should behave consistently across all of Magit,
especially because users quickly learn that it does something
very harmless; it shows more information about the thing at point
in another buffer.

However \"RET\" used to behave differently in `magit-refs-mode'
buffers, doing surprising things, some of which cannot really be
described as \"visit this thing\".  If you have grown accustomed
to such inconsistent, but to you useful, behavior, then you can
restore that by adding one or more of the below symbols to the
value of this option.  But keep in mind that by doing so you
don't only introduce inconsistencies, you also lose some
functionality and might have to resort to `M-x magit-show-commit'
to get it back.

`magit-visit-ref' looks for these symbols in the order in which
they are described here.  If the presence of a symbol applies to
the current situation, then the symbols that follow do not affect
the outcome.

`focus-on-ref'

  With a prefix argument update the buffer to show commit counts
  and lists of cherry commits relative to the reference at point
  instead of relative to the current buffer or `HEAD'.

  Instead of adding this symbol, consider pressing \\`C-u y o RET'.

`create-branch'

  If point is on a remote branch, then create a new local branch
  with the same name, use the remote branch as its upstream, and
  then check out the local branch.

  Instead of adding this symbol, consider pressing \"b c RET RET\",
  like you would do in other buffers.

`checkout-any'

  Check out the reference at point.  If that reference is a tag
  or a remote branch, then this results in a detached `HEAD'.

  Instead of adding this symbol, consider pressing \"b b RET\",
  like you would do in other buffers.

`checkout-branch'

  Check out the local branch at point.

  Instead of adding this symbol, consider pressing \"b b RET\",
  like you would do in other buffers."
      :package-version '(magit . "2.9.0")
      :group 'magit-refs
      :group 'magit-commands
      :options '(focus-on-ref create-branch checkout-any checkout-branch)
      :type '(list :convert-widget custom-hook-convert-widget))

    ;;----------------------------------------------------------------
    ;; Mode - `:281'
    ;;----------------------------------------------------------------

    (defvar-keymap magit-refs-mode-map
      :doc "Keymap for `magit-refs-mode'."
      :parent magit-mode-map
      "C-y" 'magit-refs-set-show-commit-count
      "L"   'magit-margin-settings)

    (define-derived-mode (magit-refs-mode magit-mode "Magit Refs"
                                         magit-refs-mode-map
                                         magit-refs-mode-hook)
      "Mode which lists and compares references.

This mode is documented in info node `(magit)References Buffer'.

\\<magit-mode-map>\
Type \\[magit-refresh] to refresh the current buffer.
Type \\[magit-section-toggle] to expand or hide the section at point.
Type \\[magit-visit-thing] or \\[magit-diff-show-or-scroll-up] \
to visit the commit or branch at point.

Type \\[magit-branch] to see available branch commands.
Type \\[magit-merge] to merge the branch or commit at point.
Type \\[magit-cherry-pick] to apply the commit at point.
Type \\[magit-reset] to reset `HEAD' to the commit at point.

\\{magit-refs-mode-map}"
      :interactive #f
      :group 'magit-refs
      (magit-hack-dir-local-variables)
      (set!magit--imenu-group-types '(local remote tags)))

    ;; A `:interactive #f' mode is not in the command table, so the
    ;; function `magit-setup-buffer' calls is registered by name.
    (register-magit-mode-function! 'magit-refs-mode magit-refs-mode)

    ;; `defvar-local magit-buffer-refs-args' (`:311').
    (define (magit-buffer-refs-args)
      (buffer-local-value (current-buffer) 'magit-buffer-refs-args '()))
    (define (set!magit-buffer-refs-args value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-refs-args
                               value))

    ;; `defvar-local magit-buffer-refs-upstream' (`:312').
    (define (magit-buffer-refs-upstream)
      (buffer-local-value (current-buffer)
                          'magit-buffer-refs-upstream #f))
    (define (set!magit-buffer-refs-upstream value)
      (set-buffer-local-value! (current-buffer)
                               'magit-buffer-refs-upstream value))

    (define (magit-refs-setup-buffer ref args)
      (magit-setup-buffer 'magit-refs-mode #f
        (magit-buffer-refs-upstream ref)
        (magit-buffer-refs-args args)))

    (define (magit-refs-refresh-buffer)
      (set!magit--right-margin-delayed (not (magit--right-margin-active)))
      (unless (magit-rev-verify (magit-buffer-refs-upstream))
        (set!magit-refs-show-commit-count #f))
      (magit-set-header-line-format
       (format "%s %s" (magit-buffer-refs-upstream)
               (string-join (magit-buffer-refs-args) " ")))
      (magit-insert-section (branchbuf)
        (magit-run-section-hook 'magit-refs-sections-hook))
      (add-hook *kill-buffer-hook*
                magit-preserve-section-visibility-cache))

    ;; The refresh function is registered by name: the same reason the
    ;; mode function is (`magit-mode.scm`'s registry stands in for
    ;; Emacs's `intern'/'fboundp' pair).
    (register-magit-refresh-buffer! 'magit-refs-mode
                                    magit-refs-refresh-buffer)

    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-refs-mode))
      (cons (magit-buffer-refs-upstream) (magit-buffer-refs-args)))

    ;;----------------------------------------------------------------
    ;; Commands - `:333'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-show-refs (&optional transient)
      "List and compare references in a dedicated buffer."
      :man-page "git-branch"
      ;; Emacs's `(##magit-show-refs-arguments magit-prefix-use-
      ;; buffer-arguments)' evaluates the variable inside the thunk, so
      ;; the parameter is *called* there (a `define-custom' is a
      ;; parameter, not a value).
      :value (llama magit-show-refs-arguments
                    (magit-prefix-use-buffer-arguments))
      #("Arguments"
        (magit-for-each-ref:--contains)
        ("-M" "Merged"               "--merged=" magit-transient-read-revision)
        ("-m" "Merged to HEAD"       "--merged")
        ("-N" "Not merged"           "--no-merged=" magit-transient-read-revision)
        ("-n" "Not merged to HEAD"   "--no-merged")
        (magit-for-each-ref:--sort))
      #("Actions"
        ("y" "Show refs, comparing them with HEAD"           magit-show-refs-head)
        ("c" "Show refs, comparing them with current branch" magit-show-refs-current)
        ("o" "Show refs, comparing them with other branch"   magit-show-refs-other)
        ("r" "Show refs, changing commit count display"
         magit-refs-set-show-commit-count))
      (interactive (list (or (derived-mode-p 'magit-refs-mode)
                             (current-prefix-arg))))
      (if transient
          (transient-setup 'magit-show-refs)
        (magit-refs-setup-buffer "HEAD" (magit-show-refs-arguments))))

    (define (magit-show-refs-arguments . use-buffer-args-arg)
      (let ((use-buffer-args (if (pair? use-buffer-args-arg)
                                 (car use-buffer-args-arg)
                                 #f)))
        (unless use-buffer-args
          (set! use-buffer-args (magit-direct-use-buffer-arguments)))
        (cond-let*
          ;; The transient's own arguments when it is running.
          ((eq? transient-current-command 'magit-show-refs)
           (transient-args 'magit-show-refs))
          ;; The current buffer's own arguments.
          ((eq? (major-mode) 'magit-refs-mode)
           (magit-buffer-refs-args))
          ;; Another refs buffer's arguments; the first binding is
          ;; Emacs's `[_ (memq ...)]' - a test-only binding - so
          ;; 'never and 'current never ask for a buffer.
          (#(_ (memq use-buffer-args '(always selected)))
           #(buffer (magit-get-mode-buffer 'magit-refs-mode #f
                                           (eq? use-buffer-args 'selected)))
           (buffer-local-value buffer 'magit-buffer-refs-args '()))
          ;; The command-specific saved value.
          ((alist-get 'magit-show-refs transient-values)))))

    ;; `magit-read-ref-sort' (`:387') is moved above the argument that
    ;; names it: a Scheme `:reader' is the procedure itself, evaluated
    ;; when the argument form runs, where Emacs stores `#'magit-read-
    ;; ref-sort' and resolves it at read time.
    (define (magit-read-ref-sort prompt initial-input _history)
      (magit-completing-read prompt
                             '("-committerdate" "-authordate"
                               "committerdate" "authordate")
                             #f #f initial-input))

    (transient-define-argument magit-for-each-ref:--contains ()
      :description "Contains"
      :class 'transient-option
      :key "-c"
      :argument "--contains="
      :reader magit-transient-read-revision)

    (transient-define-argument magit-for-each-ref:--sort ()
      :description "Sort"
      :class 'transient-option
      :key "-s"
      :argument "--sort="
      :reader magit-read-ref-sort)

    (define-command (magit-show-refs-head . args)
      "List and compare references in a dedicated buffer.
Compared with `HEAD'."
      (interactive (list (magit-show-refs-arguments)))
      (magit-refs-setup-buffer "HEAD"
                               (if (pair? args) (car args) #f)))

    (define-command (magit-show-refs-current . args)
      "List and compare references in a dedicated buffer.
Compare with the current branch or `HEAD' if it is detached."
      (interactive (list (magit-show-refs-arguments)))
      (magit-refs-setup-buffer (magit-get-current-branch)
                               (if (pair? args) (car args) #f)))

    (define-command (magit-show-refs-other ref . args)
      "List and compare references in a dedicated buffer.
Compared with a branch read from the user."
      (interactive (list (magit-read-other-branch "Compare with")
                         (magit-show-refs-arguments)))
      (magit-refs-setup-buffer ref (if (pair? args) (car args) #f)))

    (transient-define-suffix magit-refs-set-show-commit-count ()
      "Change for which refs the commit count is shown."
      :description "Change verbosity"
      :key "v"
      :transient #f
      :if-derived 'magit-refs-mode
      (interactive)
      (set!magit-refs-show-commit-count
       (magit-read-char-case "Show commit counts for " #f
         (#\a "[a]ll refs" 'all)
         (#\b "[b]ranches only" #t)
         (#\n "[n]othing" #f)))
      (magit-refresh))

    (define-command (magit-visit-ref)
      "Visit the reference or revision at point in another buffer.
If there is no revision at point or with a prefix argument prompt
for a revision.

This command behaves just like `magit-show-commit', except if
point is on a reference in a `magit-refs-mode' buffer (a buffer
listing branches and tags), in which case the behavior may be
different, but only if you have customized the option
`magit-visit-ref-behavior' (which see).  When invoked from a
menu this command always behaves like `magit-show-commit'."
      (interactive)
      (cond-let
        ;; Behave like `magit-show-commit' unless point is on a
        ;; `branch' or `tag' section.
        ((not (and (derived-mode-p 'magit-refs-mode)
                   (magit-section-match '(branch tag))
                   (not (magit-menu-position))))
         (call-interactively magit-show-commit))
        #(#(ref (oref (magit-current-section) value)))
        ((and (current-prefix-arg)
              (memq 'focus-on-ref (*magit-visit-ref-behavior*)))
         (magit-refs-setup-buffer ref (magit-show-refs-arguments)))
        ((and (current-prefix-arg)
              (*magit-visit-ref-behavior*)
              ;; Don't prompt for commit to visit.
              (parameterize ((current-prefix-arg #f))
                (call-interactively magit-show-commit))))
        ((and (memq 'create-branch (*magit-visit-ref-behavior*))
              (magit-section-match (vector 'branch 'remote)))
         (let ((branch (cdr (magit-split-branch-name ref))))
           (if (magit-branch-p branch)
               (if (magit-rev-eq branch ref)
                   (magit-call-git "checkout" branch)
                 ;; Emacs's `if' takes several else forms; Scheme's is
                 ;; a `begin'.
                 (begin
                   (set! branch (propertize branch 'face 'magit-branch-local))
                   (set! ref (propertize ref 'face 'magit-branch-remote))
                   ;; Emacs's `pcase' over the answer character, as a
                   ;; `cond'.
                   (let ((answer (prog1
                                     (read-char-choice
                                      (format
                                       (propertize
                                        "Branch %s already exists.
  [c]heckout %s as-is
  [r]reset %s to %s and checkout %s
  [a]bort "
                                        'face 'minibuffer-prompt)
                                       branch branch branch ref branch)
                                      (list #\c #\r #\a))
                                   (message "")))) ; otherwise prompt sticks
                     (cond ((char=? answer #\c)
                            (magit-call-git "checkout" branch))
                           ((char=? answer #\r)
                            (magit-call-git "checkout" "-B" branch ref))
                           (else (user-error "Abort"))))))
             (magit-call-git "checkout" "-b" branch ref))
           (set!magit-buffer-refs-upstream branch)
           (magit-refresh)))
        ((or (memq 'checkout-any (*magit-visit-ref-behavior*))
             (and (memq 'checkout-branch (*magit-visit-ref-behavior*))
                  (magit-section-match (vector 'branch 'local))))
         (magit-call-git "checkout" ref)
         (set!magit-buffer-refs-upstream ref)
         (magit-refresh))
        ((call-interactively magit-show-commit))))

    ;;----------------------------------------------------------------
    ;; Sections - `:484'
    ;;----------------------------------------------------------------

    (defvar-keymap magit-remote-section-map
      :doc "Keymap for `remote' sections."
      "<remap> <magit-file-rename>"  'magit-remote-rename
      "<remap> <magit-delete-thing>" 'magit-remote-remove
      "<2>" (magit-menu-item "Rename %s" 'magit-remote-rename)
      "<1>" (magit-menu-item "Remove %m" 'magit-remote-remove))

    (defvar-keymap magit-branch-section-map
      :doc "Keymap for `branch' sections."
      "<remap> <magit-file-rename>"  'magit-branch-rename
      "<remap> <magit-delete-thing>" 'magit-branch-delete
      "<remap> <magit-visit-thing>"  'magit-visit-ref
      "<3>" (magit-menu-item "Rename %s"    'magit-branch-rename)
      "<2>" (magit-menu-item "Delete %m"    'magit-branch-delete)
      "<1>" (magit-menu-item "Visit commit" 'magit-visit-ref))

    (defvar-keymap magit-shelved-branch-section-map
      :doc "Keymap for `shelved-branch' sections."
      "<remap> <magit-delete-thing>" 'magit-delete-shelved-branch)

    (defvar-keymap magit-tag-section-map
      :doc "Keymap for `tag' sections."
      "<remap> <magit-delete-thing>" 'magit-tag-delete
      "<remap> <magit-visit-thing>"  'magit-visit-ref
      "<2>" (magit-menu-item "Delete %m" 'magit-tag-delete)
      "<1>" (magit-menu-item "Visit %s"  'magit-visit-ref))

    (define (magit--painted-branch-as-menu-section section)
      (and-let ((_ (magit-section-match 'commit))
                (branch (magit--painted-branch-at-point)))
        (let ((dummy (magit-section ':type 'branch ':value branch)))
          (oset dummy keymap magit-branch-section-map)
          (dolist (slot '(start content hidden parent children))
            (when (slot-boundp section slot)
              (slot-set! dummy slot (slot-value section slot))))
          dummy)))

    ;; The hook Magit never `defvar's (the header's note).
    (define magit-menu-alternative-section-hook (make-parameter '()))
    (magit-register-section-hook! 'magit-menu-alternative-section-hook
                                  magit-menu-alternative-section-hook)

    (add-hook magit-menu-alternative-section-hook
              magit--painted-branch-as-menu-section)

    (define (magit-insert-branch-description)
      "Insert header containing the description of the current branch.
Insert a header line with the name and description of the
current branch.  The description is taken from the Git variable
`branch.<NAME>.description'; if that is undefined then no header
line is inserted at all."
      (when-let* ((branch (magit-get-current-branch))
                  (desc (magit-get "branch" branch "description"))
                  (desc (split-string desc "\n")))
        (when (equal? (car (last desc)) "")
          (set! desc (butlast desc)))
        (magit-insert-section (branchdesc branch #t)
          (magit-insert-heading branch ": " (car desc))
          (when (cdr desc)
            (insert (string-join (cdr desc) "\n"))
            (insert "\n\n")))))

    (define (magit-insert-tags)
      "Insert sections showing all tags."
      (when-let ((tags (magit-git-lines "tag" "--list" "-n"
                                        (magit-buffer-refs-args))))
        (let ((_head (magit-rev-parse "HEAD")))
          (magit-insert-section (tags)
            (magit-insert-heading (length tags) "Tags")
            (dolist (tag tags)
              (string-match "^\\([^ \t]+\\)[ \t]+\\([^ \t\n].*\\)?" tag)
              (let ((tag (match-str 1 tag))
                    (msg (match-str 2 tag)))
                (when (magit-refs--insert-refname-p tag)
                  (magit-insert-section (tag tag #t)
                    (magit-insert-heading
                     (magit-refs--format-focus-column tag 'tag)
                     (propertize tag 'font-lock-face 'magit-tag)
                     (make-string
                      (max 1 (- (if (pair? (*magit-refs-primary-column-width*))
                                    (car (*magit-refs-primary-column-width*))
                                    (*magit-refs-primary-column-width*))
                                (string-length tag)))
                      #\space)
                     (and msg (magit-log--wash-summary msg)))
                    (when (*magit-refs-margin-for-tags*)
                      (magit-refs--maybe-format-margin tag))
                    (magit-refs--insert-cherry-commits tag)))))
            (insert #\newline)
            (magit-make-margin-overlay)))))

    (define (magit-insert-remote-branches)
      "Insert sections showing all remote-tracking branches."
      (dolist (remote (magit-list-remotes))
        (magit-insert-section (remote remote)
          (magit-insert-heading
           (let ((pull (magit-get "remote" remote "url"))
                 (push (magit-get "remote" remote "pushurl")))
             (format (propertize "Remote %s (%s):"
                                 'font-lock-face 'magit-section-heading)
                     (propertize remote 'font-lock-face 'magit-branch-remote)
                     (concat pull (and pull push ", ") push))))
          (let ((head #f))
            (dolist (line (magit-git-lines
                           "for-each-ref" "--format=\
%(symref:short)%00%(refname:short)%00%(refname)%00%(subject)"
                           (concat "refs/remotes/" remote)
                           (magit-buffer-refs-args)))
              (pcase-let ((`(,head-branch ,branch ,ref ,msg)
                           (cl-substitute #f ""
                                          (split-string
                                           line (string (integer->char 0)))
                                          ':test equal?)))
                (cond
                 (head-branch
                  ;; Note: Use `ref' instead of `branch' for the check
                  ;; below because 'refname:short' shortens the remote
                  ;; HEAD to '<remote>' instead of '<remote>/HEAD' as of
                  ;; Git v2.40.0.
                  (cl-assert
                   (equal? ref (concat "refs/remotes/" remote "/HEAD")))
                  (set! head head-branch))
                 ((not (equal? ref (concat "refs/remotes/" remote "/HEAD")))
                  ;; ^ Skip mis-configured remotes where HEAD is not a
                  ;; symref.  See #5092.
                  (when (magit-refs--insert-refname-p branch)
                    (magit-insert-section (branch branch #t)
                      (let ((headp (equal? branch head))
                            (abbrev (if (*magit-refs-show-remote-prefix*)
                                        branch
                                      (substring branch
                                                 (+ 1 (string-length remote))))))
                        (magit-insert-heading
                         (magit-refs--format-focus-column branch)
                         (magit-refs--propertize-branch
                          abbrev ref (and headp 'magit-branch-remote-head))
                         (make-string
                          (max 1 (- (if (pair? (*magit-refs-primary-column-width*))
                                        (car (*magit-refs-primary-column-width*))
                                        (*magit-refs-primary-column-width*))
                                    (string-length abbrev)))
                          #\space)
                         (and msg (magit-log--wash-summary msg))))
                      (magit-refs--maybe-format-margin branch)
                      (magit-refs--insert-cherry-commits branch))))))))
          (insert #\newline)
          (magit-make-margin-overlay))))

    (define (magit-insert-local-branches)
      "Insert sections showing all local branches."
      (magit-insert-section (local #f)
        (magit-insert-heading #t "Branches")
        (dolist (line (magit-refs--format-local-branches))
          (pcase-let ((`(,branch . ,strings) line))
            (magit-insert-section
                ((eval (if branch 'branch 'commit))
                 (or branch (magit-rev-parse "HEAD"))
                 #t)
              (apply magit-insert-heading strings)
              (magit-refs--maybe-format-margin branch)
              (magit-refs--insert-cherry-commits branch))))
        (insert #\newline)
        (magit-make-margin-overlay)))

    (define (magit-insert-shelved-branches)
      "Insert sections showing all shelved branches."
      (when-let ((refs (magit-list-refs "refs/shelved/")))
        (magit-insert-section (shelved #f #t)
          (magit-insert-heading #t "Shelved branches")
          (dolist (ref (nreverse refs))
            (magit-insert-section (shelved-branch ref #t)
              (magit-insert-heading
               "  " (magit--propertize-face (substring ref 13) 'magit-refname))
              (magit-refs--maybe-format-margin ref)
              (magit-refs--insert-cherry-commits ref)))
          (insert #\newline)
          (magit-make-margin-overlay))))

    (define (magit-refs--format-local-branches)
      (let ((lines (seq-keep
                    magit-refs--format-local-branch
                    (magit-git-lines
                     "for-each-ref"
                     (concat "--format=\
%(HEAD)%00%(refname:short)%00%(refname)%00\
%(upstream:short)%00%(upstream)%00%(upstream:track)%00"
                             (if magit-refs-show-push-remote "\
%(push:remotename)%00%(push)%00%(push:track)%00%(subject)"
                               "%00%00%00%(subject)"))
                     "refs/heads"
                     (magit-buffer-refs-args)))))
        (unless (magit-get-current-branch)
          (push (magit-refs--format-local-branch
                 (concat "*" (make-string 8 (integer->char 0))
                         (magit-rev-format "%s")))
                lines))
        (set!magit-refs-primary-column-width
         (let ((def (*magit-refs-primary-column-width*)))
           (if (atom def)
               def
               (pcase-let ((`(,lo . ,hi) def))
                 ;; Emacs spells the bound variables `min'/`max' (a
                 ;; Lisp-2); in a Lisp-1 they would shadow the
                 ;; procedures they are applied to.
                 (min hi (apply max lo (mapcar car lines)))))))
        (mapcar (pcase-lambda (`( ,_ ,branch ,focus
                                  ,branch-desc ,u:ahead ,p:ahead
                                  ,u:behind ,upstream ,p:behind ,msg))
                  (list branch focus branch-desc u:ahead p:ahead
                        (make-string
                         (max 1 (- (magit-refs-primary-column-width)
                                   (string-length
                                    (concat branch-desc
                                            u:ahead
                                            p:ahead
                                            u:behind))))
                         #\space)
                        u:behind upstream p:behind msg))
                lines)))

    (define (magit-refs--format-local-branch line)
      (pcase-let ((`(,head ,branch ,ref ,upstream ,u:ref ,u:track
                           ,push ,p:ref ,p:track ,msg)
                   (cl-substitute #f ""
                                  (split-string line
                                                (string (integer->char 0)))
                                  ':test equal?)))
        ;; The C's `when' is a value here (`seq-keep' drops nils), so
        ;; `when-e' - a plain Scheme `when' answers the unspecified
        ;; value, which is true.
        (when-e (or (not branch)
                    (magit-refs--insert-refname-p branch))
          (let* ((headp (equal? head "*"))
                 (pushp (and push
                             magit-refs-show-push-remote
                             (magit-rev-verify p:ref)
                             (not (equal? p:ref u:ref))))
                 (branch-pretty
                  (if branch
                      (magit-refs--propertize-branch
                       branch ref (and headp 'magit-branch-current))
                    (magit--propertize-face "(detached)" 'magit-branch-warning)))
                 (u:ahead  (and u:track
                                (string-match "ahead \\([0-9]+\\)" u:track)
                                (magit--propertize-face
                                 (concat (and (*magit-refs-pad-commit-counts*) " ")
                                         (match-str 1 u:track)
                                         ">")
                                 'magit-dimmed)))
                 (u:behind (and u:track
                                (string-match "behind \\([0-9]+\\)" u:track)
                                (magit--propertize-face
                                 (concat "<"
                                         (match-str 1 u:track)
                                         (and (*magit-refs-pad-commit-counts*) " "))
                                 'magit-dimmed)))
                 (p:ahead  (and pushp p:track
                                (string-match "ahead \\([0-9]+\\)" p:track)
                                (magit--propertize-face
                                 (concat (match-str 1 p:track)
                                         ">"
                                         (and (*magit-refs-pad-commit-counts*) " "))
                                 'magit-branch-remote)))
                 (p:behind (and pushp p:track
                                (string-match "behind \\([0-9]+\\)" p:track)
                                (magit--propertize-face
                                 (concat "<"
                                         (match-str 1 p:track)
                                         (and (*magit-refs-pad-commit-counts*) " "))
                                 'magit-dimmed))))
            (list (+ 1 (string-length
                        (concat branch-pretty u:ahead p:ahead u:behind)))
                  branch
                  (magit-refs--format-focus-column branch headp)
                  branch-pretty u:ahead p:ahead
                  u:behind
                  (and upstream
                       (concat (if (equal? u:track "[gone]")
                                   (magit--propertize-face upstream 'error)
                                 (magit-refs--propertize-branch upstream u:ref))
                               " "))
                  (and pushp
                       (concat p:behind
                               (magit--propertize-face
                                push 'magit-branch-remote)
                               " "))
                  (if-let ((_ (*magit-refs-show-branch-descriptions*))
                           (desc (magit-get "branch" branch "description")))
                      (magit--propertize-face desc 'bold)
                    (and msg (magit-log--wash-summary msg))))))))

    (define (magit-refs--format-focus-column ref . type-arg)
      (let ((type (if (pair? type-arg) (car type-arg) #f))
            (focus (magit-buffer-refs-upstream))
            (width (if (magit-refs-show-commit-count)
                       (*magit-refs-focus-column-width*)
                       1)))
        (format
         (format "%%%ss " width)
         (cond ((or (equal? ref focus)
                    ;; Emacs's `(eq type t)': TYPE is `t' for the
                    ;; current local branch (`headp') and `tag' for a
                    ;; tag; Scheme's t is `#t'.
                    (and (eq? type #t)
                         (equal? focus "HEAD")))
                (magit--propertize-face
                 (concat (if (equal? focus "HEAD") "@" "*")
                         (make-string (- width 1) #\space))
                 'magit-section-heading))
               ((if (eq? type 'tag)
                    (eq? (magit-refs-show-commit-count) 'all)
                    (magit-refs-show-commit-count))
                (pcase-let ((`(,behind ,ahead)
                             (magit-rev-diff-count
                              (magit-buffer-refs-upstream) ref)))
                  (magit--propertize-face
                   (cond ((> ahead 0) (concat "<" (number-to-string ahead)))
                         ((> behind 0) (concat (number-to-string behind) ">"))
                         (else "="))
                   'magit-dimmed)))
               (else "")))))

    (define (magit-refs--propertize-branch branch ref . head-face-arg)
      (let ((head-face (if (pair? head-face-arg) (car head-face-arg) #f)))
        (let ((face (cdr-safe
                     (cl-find-if (pcase-lambda (`(,re . ,_))
                                   (string-match-p re ref))
                                 magit-ref-namespaces))))
          (magit--propertize-face
           branch (if head-face (list face head-face) face)))))

    (define (magit-refs--insert-refname-p refname)
      (if-let ((entry (seq-find
                       (pcase-lambda (`(,key . ,_))
                         (if (procedure? key)
                             (key refname)
                           (string-match-p key refname)))
                       (*magit-refs-filter-alist*))))
          (cdr entry)
        #t))

    (define (magit-refs--insert-cherry-commits ref)
      (magit-insert-section-body
        (let ((start (point)))
          (call-with-buffer-local 'magit-insert-section--current #f
            (lambda ()
              (magit-git-wash (apply-partially magit-log-wash-log 'cherry)
                              "cherry" "-v" (magit-abbrev-arg)
                              (magit-buffer-refs-upstream) ref)
              (if (= (point) start)
                  (message "No cherries for %s" ref)
                  (magit-make-margin-overlay)))))))

    (define (magit-refs--maybe-format-margin rev)
      (when (magit--right-margin-active)
        (if-let ((line (magit-rev-format "%cN%x00%ct" rev)))
            (apply magit-log-format-margin rev
                   (split-string line (string (integer->char 0))))
          (magit-make-margin-overlay))))

    ;;----------------------------------------------------------------
    ;; `magit-insert-error-header' - magit-status.el's function
    ;; (`:578'), placed here until magit-status.scm lands (the header's
    ;; note); it is the first entry of this mode's sections hook.
    ;;----------------------------------------------------------------

    (define (magit-insert-error-header)
      "Insert the message about the Git error that just occurred.

This function is only aware of the last error that occur when Git
was run for side-effects.  If, for example, an error occurs while
generating a diff, then that error won't be inserted.  Refreshing
the status buffer causes this section to disappear again."
      (when (magit-this-error)
        (magit-insert-section (error 'git)
          (insert (propertize (format "%-10s" "GitError! ")
                              'font-lock-face 'magit-section-heading))
          (insert (propertize (magit-this-error) 'font-lock-face 'error))
          (when (*magit-show-process-buffer-hint*)
            (insert (substitute-command-keys
                     "  [Type \\[magit-process-buffer] for details]")))
          (insert #\newline))
        (set!magit-this-error #f)))

    ;;----------------------------------------------------------------
    ;; The sections hook's real standard and its registration
    ;;----------------------------------------------------------------

    (define-custom magit-refs-sections-hook
      (list magit-insert-error-header
            magit-insert-branch-description
            magit-insert-local-branches
            magit-insert-remote-branches
            magit-insert-tags)
      ;; Emacs's standard, installed here because a `define-custom'
      ;; evaluates STANDARD when it is declared and these five
      ;; functions are defined above this point.
      "Hook run to insert sections into a references buffer."
      :package-version '(magit . "2.1.0")
      :group 'magit-refs
      :type 'hook)

    (magit-register-section-hook! 'magit-refs-sections-hook
                                  magit-refs-sections-hook)
    ))
