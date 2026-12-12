(define-library (schemacs external magit magit-base)
  ;; GNU Magit's `lisp/magit-base.el' (Magit 4.x), ported whole.
  ;;
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; "Early birds" - the utility functions, options and section classes
  ;; several other Magit libraries depend on and which therefore cannot
  ;; depend on one another.
  ;;
  ;; **What a reader has to know before comparing it to the C.**
  ;;
  ;;   * a `defcustom' keeps its bare Emacs name and is a parameter -
  ;;     read by calling it. `magit-completing-read-function''s
  ;;     declaration sits *after* `magit-builtin-completing-read'
  ;;     (a placement departure): Emacs's defcustom stores its standard
  ;;     as an unevaluated form, but this tree's `define-custom' makes
  ;;     the parameter from its standard immediately, so the default
  ;;     would name an unbound procedure.
  ;;   * `cond-let.el''s shorthand names are import renames, the same
  ;;     list `magit-section.scm' carries, and llama's `##' is
  ;;     `(llama ...)'.
  ;;   * a history argument (HIST) is a `<history>' record here, not the
  ;;     symbol of an Emacs history variable - a symbol cannot be
  ;;     resolved to a binding. A caller ported from Magit passes its
  ;;     library's record.
  ;;   * `this-command' is the command *procedure* the dispatcher
  ;;     bound, where Emacs holds the symbol. `magit-completing-read''s
  ;;     `magit-dwim-selection' comparison resolves both sides through
  ;;     the command registry (`%this-command-is?`).
  ;;   * `(setq defining-kbd-macro nil)' in `magit-whitespace-disallowed'
  ;;     is not carried: this tree has no keyboard-macro recorder, so
  ;;     the variable does not exist.
  ;;
  ;; **Named gaps**, each for something this tree does not have:
  ;;
  ;;   * `magit-emacs-Q-command' is **not carried**: it builds a shell
  ;;     command from `invocation-directory'/`invocation-name' and
  ;;     `locate-library' over the Emacs package directories, none of
  ;;     which this editor has.
  ;;   * `magit-completing-read-multiple' does its read through
  ;;     `crm.el`'s `%crm-read` (the single reader that answers both the
  ;;     raw input and the split elements; Emacs's version advises
  ;;     `split-string', and a Scheme procedure has no function cell to
  ;;     advise). Its helm/ivy/selectrum workarounds are not carried -
  ;;     those packages do not exist here.
  ;;   * `magit-builtin-completing-read''s third-party framework arms
  ;;     (helm, ivy, selectrum, vertico) are not carried; those packages
  ;;     do not exist here.
  ;;   * `magit-which-function' signals: `which-function` is
  ;;     `which-func.el`'s and that package is not ported.
  ;;   * the `dabbrev-capf' backport (`static-when (version< emacs-version
  ;;     "31.1")`) is not carried: `dabbrev-capf` is `dabbrev.el`'s.
  ;;   * the two autoloaded Info/Org advice forms are carried verbatim;
  ;;     their targets (`Info-follow-nearest-node`, `org-man-export`)
  ;;     are not ported, so nadvice holds the advice pending.
  ;;   * `magit-hook-custom-get''s `symbol-file` test is not carried:
  ;;     a hook parameter is made by its declaration, so the
  ;;     already-had-a-value arm it selects between cannot arise.
  ;;   * `magit--chase-links'' straight/Elpaca arm cannot trigger: those
  ;;     package managers' variables do not exist here, so the
  ;;     `when-let*` fails at its first clause and the C's fall-through
  ;;     to `file-chase-links` is the whole behaviour.
  ;;   * `magit-set-header-line-format` sets the buffer's
  ;;     `header-line-format` slot, but this renderer has no header line
  ;;     to draw it in (`window-header-line-height` is 0).

  (import
    (scheme base)
    (only (guile)
          cadddr cdddr datum->syntax gensym procedure-name quasisyntax syntax
          syntax->datum syntax-case unsyntax unsyntax-splicing with-syntax
          identifier?)
    (only (schemacs external magit magit-section)
          magit-section <magit-section> magit--section-type-alist)
    (schemacs external llama llama)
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
            (cond-let--while-let while-let))
    (schemacs core eieio)
    (only (schemacs core cl-macs) cl-defun)
    (only (schemacs core seq) seq-some seq-find seq-keep)
    (only (schemacs core pcase) pcase pcase-let pcase-let* pcase-lambda)
    (only (schemacs core syntax-macros)
          dolist push prog1 incf when-e unless-e)
    (only (schemacs core byte-run) define-obsolete-function-alias)
    (only (schemacs core nadvice) define-advice)
    (only (schemacs core subr-x) string-join)
    (only (schemacs custom)
          define-custom custom-variable-p custom--getter custom--setter
          custom--standard-value)
    (only (schemacs symbol-props) put get)
    (only (schemacs command)
          define-command command-record-of command-record-named)
    (only (schemacs simple) *this-command*)
    (only (schemacs buffer)
          current-buffer with-current-buffer buffer-list buffer-local-value
          set-buffer-local-value!)
    (only (schemacs marker) markerp marker-position)
    (only (schemacs editfns)
          point point-min goto-char insert insert-and-inherit delete-region
          buffer-string buffer-substring-no-properties
          char-after string-to-char pos-eol
          delete-region propertize format format-message message)
    (only (schemacs cmds) delete-char)
    (only (schemacs textprop)
          next-property-change set-text-properties get-text-property)
    (only (schemacs core crm) %crm-read)
    (only (schemacs minibuffer)
          completing-read read-from-minibuffer format-prompt
          complete-with-action read-char-choice read-number
          yes-or-no-p *minibuffer-completion-table* minibuffer-local-map)
    (only (schemacs files)
          insert-file-contents file-chase-links y-or-n-p)
    (only (schemacs fileio) file-regular-p)
    (only (schemacs fns)
          concat mapconcat mapcar nreverse nconc copy-sequence
          %length %substring length= length>)
    (only (schemacs search)
          string-match string-match-p match-beginning match-end
          match-string-no-properties replace-match save-match-data
          search-forward looking-at)
    (only (schemacs subr)
          string-prefix-p string-suffix-p string-replace string-to-list
          split-string any user-error with-temp-buffer
          alist-get version-list-< version-list-<= version-to-list
          butlast last)
    (only (schemacs data)
          number-to-string string-to-number stringp default-value
          default-boundp set-default)
    (only (schemacs casefiddle) upcase)
    (only (schemacs character) characterp char-to-string kbd)
    (only (schemacs keymap) keymap define-key set-keymap-parent)
    (only (schemacs eval) funcall)
    (only (schemacs dispnew) ding)
    (only (schemacs xdisp) force-mode-line-update *message-log-max*)
    (only (schemacs international mule) char-displayable-p))

  (export
    ;; The completion map `read-string`'s NO-WHITESPACE arm uses
    ;; (`git-rebase.el`'s label reader is its first caller).
    magit-minibuffer-local-ns-map
    ;; Options
    magit-completing-read-function magit-dwim-selection magit-no-confirm
    magit-slow-confirm magit-no-message magit-verbose-messages magit-ellipsis
    magit-update-other-window-delay magit-view-git-manual-method
    magit--minimal-emacs magit--minimal-git
    ;; Section classes
    magit-commit-section <magit-commit-section>
    magit-diff-section <magit-diff-section>
    magit-file-section <magit-file-section>
    magit-file-section-p magit-module-section-p
    magit-module-section <magit-module-section>
    magit-hunk-section <magit-hunk-section> magit-hunk-section-p
    magit-log-section <magit-log-section>
    magit-unpulled-section <magit-unpulled-section>
    magit-unpushed-section <magit-unpushed-section>
    magit-unmerged-section <magit-unmerged-section>
    magit--meta-hunk-p
    ;; User input
    magit-completing-read magit--format-prompt magit--completion-table
    magit-builtin-completing-read magit-completing-read-multiple
    magit-completing-read--silent-default
    magit-whitespace-disallowed magit-read-string magit-read-string-ns
    magit-read-char-case magit-y-or-n-p magit-confirm magit-confirm-files
    *magit-start-process-function*
    magit-confirm-make-prompt magit-read-number-string
    ;; Text utilities
    magit-bind-match-strings magit-delete-line magit-delete-match
    magit-file-line magit-file-lines magit-set-header-line-format
    magit--format-spec
    ;; Missing from Emacs
    magit--separate magit--version> magit--version>=
    magit--delete-text-properties magit--remove-text-properties
    magit--eol-substring
    ;; Kludges
    magit-which-function magit-custom-initialize-reset
    magit-hook-custom-get magit--chase-links
    ;; Miscellaneous
    magit-message magit-msg magit--with-temp-position magit--ellipsis
    magit--ext-regexp-quote magit--find-buffer)

  (begin

    ;;----------------------------------------------------------------
    ;; Helpers this port needs
    ;;----------------------------------------------------------------

    (define (%magit-nonnil value)
      ;; Emacs's `!NILP`: nil is `#f` *and* `()`, and `()` is true in
      ;; Scheme. Every truth test on a value that Emacs writes as a
      ;; bare test goes through here.
      ;;--------------------------------------------------------------
      (not (or (not value) (null? value))))

    (define (%magit-opt args n default)
      ;; The Nth optional argument of ARGS, or DEFAULT.
      ;;--------------------------------------------------------------
      (let loop ((rest args) (k n))
        (cond ((null? rest) default)
              ((= k 0) (car rest))
              (else (loop (cdr rest) (- k 1))))))

    (define (%register-section-type type class)
      ;; Emacs's `(setf (alist-get TYPE magit--section-type-alist)
      ;; CLASS)': an existing association's cdr is replaced, a missing
      ;; one is prepended. `magit--section-type-alist` is
      ;; `magit-section.scm`'s, marked mutable there for this file.
      ;;--------------------------------------------------------------
      (let ((cell (assq type magit--section-type-alist)))
        (if cell
            (set-cdr! cell class)
            (set! magit--section-type-alist
                  (cons (cons type class) magit--section-type-alist)))))

    (define (%this-command-is? name)
      ;; Emacs's `(eq cmd this-command)`, where both sides are command
      ;; symbols. `this-command` here is the *procedure* the dispatcher
      ;; bound, so both sides are resolved to their command records
      ;; through the registry; an unknown name is not a match (both
      ;; sides must answer a record - `#f` is not a command).
      ;;--------------------------------------------------------------
      (let ((current (*this-command*)))
        (and (procedure? current)
             (let ((record (command-record-of current))
                   (named (command-record-named (symbol->string name))))
               (and record named (eq? record named))))))

    (define (%magit-bound-variable-value symbol)
      ;; Emacs's `(and (boundp var) (symbol-value var))` for the
      ;; `magit--no-confirm-alist` arm. A Scheme binding cannot be
      ;; reached by symbol; a `define-custom` option can (through its
      ;; recorded reader) and a global minor mode's variable through
      ;; the default-value table. Anything else is unbound here.
      ;;--------------------------------------------------------------
      (cond ((custom-variable-p symbol) ((custom--getter symbol) symbol))
            ((default-boundp symbol) (default-value symbol))
            (else #f)))

    ;;----------------------------------------------------------------
    ;; Options - `:33'
    ;;----------------------------------------------------------------

    (define magit--minimal-emacs "28.1")
    ;; ^ `:36', `defconst'.

    (define magit--minimal-git "2.25.0")
    ;; ^ `:37', `defconst'.

    (define-custom magit-dwim-selection
      '((magit-stash-apply nil #t)
        (magit-ediff-resolve-all nil #t)
        (magit-ediff-resolve-rest nil #t)
        (magit-stash-branch nil #t)
        (magit-stash-branch-here nil #t)
        (magit-stash-format-patch nil #t)
        (magit-stash-drop nil ask)
        (magit-stash-pop nil ask))
      "When not to offer alternatives and ask for confirmation.

Many commands by default ask the user to select from a list of
possible candidates.  They do so even when there is a thing at
point that they can act on, which is then offered as the default.

This option can be used to tell certain commands to use the thing
at point instead of asking the user to select a candidate to act
on, with or without confirmation.

The value has the form ((COMMAND nil|PROMPT DEFAULT)...).

- COMMAND is the command that should not prompt for a choice.
  To have an effect, the command has to use the function
  `magit-completing-read' or a utility function which in turn uses
  that function.

- If the command uses `magit-completing-read' multiple times, then
  PROMPT can be used to only affect one of these uses.  PROMPT, if
  non-nil, is a regular expression that is used to match against
  the PROMPT argument passed to `magit-completing-read'.

- DEFAULT specifies how to use the default.  If it is t, then
  the DEFAULT argument passed to `magit-completing-read' is used
  without confirmation.  If it is `ask', then the user is given
  a chance to abort.  DEFAULT can also be nil, in which case the
  entry has no effect."
      :package-version '(magit . "2.12.0")
      :group 'magit-commands
      :type '(repeat
              (list (symbol :tag "Command")
                    (choice (const :tag "For all prompts" #f)
                            (regexp :tag "For prompts matching regexp"))
                    (choice (const :tag "Offer other choices" #f)
                            (const :tag "Require confirmation" ask)
                            (const :tag "Use default without confirmation" #t)))))

    (define magit--confirm-actions
      '((const discard)
        (const reverse)
        (const stage-all-changes)
        (const unstage-all-changes)
        (const delete)
        (const trash)
        (const resurrect)
        (const untrack)
        (const rename)
        (const reset-bisect)
        (const abort-cherry-pick)
        (const abort-revert)
        (const abort-rebase)
        (const abort-merge)
        (const merge-dirty)
        (const delete-unmerged-branch)
        (const delete-branch-on-remote)
        (const delete-pr-remote)
        (const drop-stashes)
        (const set-and-push)
        (const amend-published)
        (const rebase-published)
        (const edit-published)
        (const remove-modules)
        (const remove-dirty-modules)
        (const trash-module-gitdirs)
        (const stash-apply-3way)
        (const kill-process)
        (const safe-with-wip)))
    ;; ^ `:125', `defconst'.

    (define-custom magit-no-confirm '(set-and-push)
      "A list of symbols for actions Magit should not confirm, or t.

Many potentially dangerous commands by default ask the user for
confirmation.  Each of the below symbols stands for an action
which, when invoked unintentionally or without being fully aware
of the consequences, could lead to tears.  In many cases there
are several commands that perform variations of a certain action,
so we don't use the command names but more generic symbols.

Applying changes:

  `discard' Discarding one or more changes (i.e., hunks or the
  complete diff for a file) loses that change, obviously.

  `reverse' Reverting one or more changes can usually be undone
  by reverting the reversion.

  `stage-all-changes', `unstage-all-changes' When there are both
  staged and unstaged changes, then un-/staging everything would
  destroy that distinction.  Of course that also applies when
  un-/staging a single change, but then less is lost and one does
  that so often that having to confirm every time would be
  unacceptable.

Files:

  `delete' When a file that isn't yet tracked by Git is deleted
  then it is completely lost, not just the last changes.  Very
  dangerous.

  `trash' Instead of deleting a file it can also be move to the
  system trash.  Obviously much less dangerous than deleting it.

  Also see option `magit-delete-by-moving-to-trash'.

  `resurrect' A deleted file can easily be resurrected by
  \"deleting\" the deletion, which is done using the same command
  that was used to delete the same file in the first place.

  `untrack' Untracking a file can be undone by tracking it again.

  `rename' Renaming a file can easily be undone.

Sequences:

  `reset-bisect' Aborting (known to Git as \"resetting\") a
  bisect operation loses all information collected so far.

  `abort-cherry-pick' Aborting a cherry-pick throws away all
  conflict resolutions which has already been carried out by the
  user.

  `abort-revert' Aborting a revert throws away all conflict
  resolutions which has already been carried out by the user.

  `abort-rebase' Aborting a rebase throws away all already
  modified commits, but it's possible to restore those from the
  reflog.

  `abort-merge' Aborting a merge throws away all conflict
  resolutions which has already been carried out by the user.

  `merge-dirty' Merging with a dirty worktree can make it hard to
  go back to the state before the merge was initiated.

References:

  `delete-unmerged-branch' Once a branch has been deleted it can
  only be restored using low-level recovery tools provided by
  Git.  And even then the reflog is gone.  The user always has
  to confirm the deletion of a branch by accepting the default
  choice (or selecting another branch), but when a branch has
  not been merged yet, also make sure the user is aware of that.

  `delete-branch-on-remote' Deleting a \"remote branch\" may mean
  deleting the (local) \"remote-tracking\" branch only, or also
  removing it from the remote itself.  The latter often makes more
  sense because otherwise simply fetching from the remote would
  restore the remote-tracking branch, but doing that can be
  surprising and hard to recover from, so we ask.

  `delete-pr-remote' When deleting a branch that was created from
  a pull-request and if no other branches still exist on that
  remote, then `magit-branch-delete' offers to delete the remote
  as well.  This should be safe because it only happens if no
  other refs exist in the remotes namespace, and you can recreate
  the remote if necessary.

  `drop-stashes' Dropping a stash is dangerous because Git stores
  stashes in the reflog.  Once a stash is removed, there is no
  going back without using low-level recovery tools provided by
  Git.  When a single stash is dropped, then the user always has
  to confirm by accepting the default (or selecting another).
  This action only concerns the deletion of multiple stashes at
  once.

Publishing:

  `set-and-push' When pushing to the upstream or the push-remote
  and that isn't actually configured yet, then the user can first
  set the target.  If s/he confirms the default too quickly, then
  s/he might end up pushing to the wrong branch and if the remote
  repository is configured to disallow fixing such mistakes, then
  that can be quite embarrassing and annoying.

Edit published history:

  Without adding these symbols here, you will be warned before
  editing commits that have already been pushed to one of the
  branches listed in `magit-published-branches'.

  `amend-published' Affects most commands that amend to `HEAD'.

  `rebase-published' Affects commands that perform interactive
  rebases.  This includes commands from the commit popup that
  modify a commit other than `HEAD', namely the various fixup
  and squash variants.

  `edit-published' Affects the commands `magit-edit-line-commit'
  and `magit-diff-edit-hunk-commit'.  These two commands make
  it quite easy to accidentally edit a published commit, so you
  should think twice before configuring them not to ask for
  confirmation.

  To disable confirmation completely, add all three symbols here
  or set `magit-published-branches' to nil.

Removing modules:

  `remove-modules' When you remove the working directory of a
  module that does not contain uncommitted changes, then that is
  safer than doing so when there are uncommitted changes and/or
  when you also remove the gitdir.  Still, you don't want to do
  that by accident.

  `remove-dirty-modules' When you remove the working directory of
  a module that contains uncommitted changes, then those changes
  are gone for good.  It is better to go to the module, inspect
  these changes and only if appropriate discard them manually.

  `trash-module-gitdirs' When you remove the gitdir of a module,
  then all unpushed changes are gone for good.  It is very easy
  to forget that you have some unfinished work on an unpublished
  feature branch or even in a stash.

  Actually there are some safety precautions in place, that might
  help you out if you make an unwise choice here, but don't count
  on it.  In case of emergency, stay calm and check the stash and
  the `trash-directory' for traces of lost work.

Various:

  `stash-apply-3way' When a stash cannot be applied using \"git
  stash apply\", then Magit uses \"git apply\" instead, possibly
  using the \"--3way\" argument, which isn't always perfectly
  safe.  See also `magit-stash-apply'.

  `kill-process' There seldom is a reason to kill a process.

Global settings:

  Instead of adding all of the above symbols to the value of this
  option you can also set it to the atom `t', which has the same
  effect as adding all of the above symbols.  Doing that most
  certainly is a bad idea, especially because other symbols might
  be added in the future.  So even if you don't want to be asked
  for confirmation for any of these actions, you are still better
  of adding all of the respective symbols individually.

  When `magit-wip-mode' is enabled then these actions can fairly
  easily be undone: `discard', `reverse', `stage-all-changes', and
  `unstage-all-changes'.  If and only if this mode is enabled, then
  `safe-with-wip' has the same effect as adding all of these symbols
  individually."
      :package-version '(magit . "2.1.0")
      :group 'magit-essentials
      :group 'magit-commands
      :type `(choice (const :tag "Always require confirmation" #f)
                     (const :tag "Never require confirmation" #t)
                     (set :tag "Require confirmation except for"
                          ,@magit--confirm-actions)))

    (define-custom magit-slow-confirm '(drop-stashes)
      "Whether to ask user \"y or n\" or \"yes or no\" questions.

When this is nil, then `y-or-n-p' is used when the user has to
confirm a potentially destructive action.  When this is t, then
`yes-or-no-p' is used instead.  If this is a list of symbols
identifying actions, then `yes-or-no-p' is used for those,
`y-or-no-p' for all others.  The list of actions is the same as
for `magit-no-confirm' (which see)."
      :package-version '(magit . "2.9.0")
      :group 'magit-miscellaneous
      :type `(choice (const :tag "Always ask \"yes or no\" questions" #t)
                     (const :tag "Always ask \"y or n\" questions" #f)
                     (set :tag "Ask \"yes or no\" questions only for"
                          ,@magit--confirm-actions)))

    (define-custom magit-no-message '()
      "A list of messages Magit should not display.

Magit displays most echo area messages using `message', but a few
are displayed using `magit-message' instead, which takes the same
arguments as the former, FORMAT-STRING and ARGS.  `magit-message'
forgoes printing a message if any member of this list is a prefix
of the respective FORMAT-STRING.

If Magit prints a message which causes you grief, then please
first investigate whether there is another option which can be
used to suppress it.  If that is not the case, then ask the Magit
maintainers to start using `magit-message' instead of `message'
in that case.  We are not proactively replacing all uses of
`message' with `magit-message', just in case someone *might* find
some of these messages useless.

Messages which can currently be suppressed using this option are:
* \"Turning on magit-auto-revert-mode...\""
      :package-version '(magit . "2.8.0")
      :group 'magit-miscellaneous
      :type '(repeat string))

    (define-custom magit-verbose-messages #f
      "Whether to make certain prompts and messages more verbose.

Occasionally a user suggests that a certain prompt or message
should be more verbose, but I would prefer to keep it as-is
because I don't think that the fact that that one user did not
understand the existing prompt/message means that a large number
of users would have the same difficulty, and that making it more
verbose would actually do a disservice to users who understand
the shorter prompt well enough.

Going forward I will start offering both messages when I feel the
suggested longer message is reasonable enough, and the value of
this option decides which will be used.  Note that changing the
value of this option affects all such messages and that I do not
intend to add an option per prompt."
      :package-version '(magit . "4.0.0")
      :group 'magit-miscellaneous
      :type 'boolean)

    (define-custom magit-ellipsis
      '((margin (#\… . ">"))
        (#t      (#\… . "...")))
      "Characters or strings used to abbreviate text in some buffers.

Each element has the form (WHERE (FANCY . UNIVERSAL)).

FANCY is a single character or nil whereas UNIVERSAL is a string
of any length.  The ellipsis produced by `magit--ellipsis' will
be FANCY if it's a non-nil character that can be displayed with
the available fonts, otherwise UNIVERSAL will be used.  FANCY is
meant to be a rich character like a horizontal ellipsis symbol or
an emoji whereas UNIVERSAL something simpler available in a less
rich environment like the CLI.  WHERE determines the use-case for
the ellipsis definition.  Currently the only acceptable values
for WHERE are `margin' or t (representing the default).

Whether collapsed sections are indicated using ellipsis is
controlled by option `magit-section-visibility-indicators'."
      :package-version '(magit . "4.0.0")
      :group 'magit-miscellaneous
      :type '(repeat (list (symbol :tag "Where")
                           (cons (choice :tag "Fancy" character (const nil))
                                 (string :tag "Universal")))))

    (define-custom magit-update-other-window-delay 0.2
      "Delay before automatically updating the other window.

When moving around in certain buffers, then certain other
buffers, which are being displayed in another window, may
optionally be updated to display information about the
section at point.

When holding down a key to move by more than just one section,
then that would update that buffer for each section on the way.
To prevent that, updating the revision buffer is delayed, and
this option controls for how long.  For optimal experience you
might have to adjust this delay and/or the keyboard repeat rate
and delay of your graphical environment or operating system."
      :package-version '(magit . "2.3.0")
      :group 'magit-miscellaneous
      :type 'number)

    (define-custom magit-view-git-manual-method 'info
      "How links to Git documentation are followed from Magit's Info manuals.

`info'  Follow the link to the node in the `gitman' Info manual
        as usual.  Unfortunately that manual is not installed by
        default on some platforms, and when it is then the nodes
        look worse than the actual manpages.

`man'   View the respective man-page using the `man' package.

`woman' View the respective man-page using the `woman' package."
      :package-version '(magit . "2.9.0")
      :group 'magit-miscellaneous
      :type '(choice (const :tag "View info manual" info)
                     (const :tag "View manpage using `man'" man)
                     (const :tag "View manpage using `woman'" woman)))

    ;;----------------------------------------------------------------
    ;; Section Classes - `:461'
    ;;----------------------------------------------------------------

    (defclass magit-commit-section (magit-section)
      ((keymap :initform 'magit-commit-section-map)))

    (%register-section-type 'commit 'magit-commit-section)

    (defclass magit-diff-section (magit-section)
      ((keymap :initform 'magit-diff-section-map))
      :abstract #t)

    (defclass magit-file-section (magit-diff-section)
      ((keymap :initform 'magit-file-section-map)
       (source :initform #f :initarg :source)
       (header :initform #f :initarg :header)
       (binary :initform #f :initarg :binary)
       (heading-highlight-face :initform 'magit-diff-file-heading-highlight)
       (heading-selection-face :initform 'magit-diff-file-heading-selection)))

    (defclass magit-module-section (magit-file-section)
      ((keymap :initform 'magit-module-section-map)
       (range  :initform #f :initarg :range)))

    (defclass magit-hunk-section (magit-diff-section)
      ((keymap      :initform 'magit-hunk-section-map)
       (painted     :initform #f)
       (fontified   :initform #f)
       (refined     :initform #f)
       (combined    :initform #f :initarg :combined)
       (from-range  :initform #f :initarg :from-range)
       (from-ranges :initform #f)
       (to-range    :initform #f :initarg :to-range)
       (about       :initform #f :initarg :about)
       (heading-highlight-face :initform 'magit-diff-hunk-heading-highlight)
       (heading-selection-face :initform 'magit-diff-hunk-heading-selection)))

    (define (magit--meta-hunk-p section)
      (not (%magit-nonnil (cdr (oref section value)))))

    (%register-section-type 'file   'magit-file-section)
    (%register-section-type 'module 'magit-module-section)
    (%register-section-type 'hunk   'magit-hunk-section)

    (defclass magit-log-section (magit-section)
      ((keymap :initform 'magit-log-section-map))
      :abstract #t)
    (defclass magit-unpulled-section (magit-log-section) ())
    (defclass magit-unpushed-section (magit-log-section) ())
    (defclass magit-unmerged-section (magit-log-section) ())

    (%register-section-type 'unpulled 'magit-unpulled-section)
    (%register-section-type 'unpushed 'magit-unpushed-section)
    (%register-section-type 'unmerged 'magit-unmerged-section)

    ;;----------------------------------------------------------------
    ;; User Input - `:515'
    ;;----------------------------------------------------------------

    (define magit-completing-read--silent-default #f)
    ;; ^ `:523', `defvar'. A plain variable: Emacs only `setq`s and
    ;; reads it, never `let`-binds it.

    (define magit-completing-read-default-prompt-predicate
      (lambda ()
        ;; `:525'. Emacs's default also asks `bound-and-true-p` of
        ;; `helm-mode`, `ivy-mode`, `selectrum-mode` and `vertico-mode`;
        ;; none of those packages exists here, so the answer is the
        ;; first clause alone - `magit-completing-read-function` is the
        ;; built-in reader.
        (eq? (magit-completing-read-function) magit-builtin-completing-read)))

    (define (magit-completing-read prompt collection . rest)
      "Read a choice in the minibuffer, or use the default choice.

This is the function that Magit commands use when they need the
user to select a single thing to act on.  The arguments have the
same meaning as for `completing-read', except for FALLBACK, which
is unique to this function and is described below.

Instead of asking the user to choose from a list of possible
candidates, this function may instead just return the default
specified by DEF, with or without requiring user confirmation.
Whether that is the case depends on PROMPT, `this-command' and
`magit-dwim-selection'.  See the documentation of the latter for
more information.

If it does use the default without the user even having to
confirm that, then `magit-completing-read--silent-default' is set
to t, otherwise nil.

If it does read a value in the minibuffer, then this function
acts similarly to `completing-read', except for the following:

- COLLECTION must be a list of choices.  A function is not
  supported.

- If REQUIRE-MATCH is nil and the user exits without a choice,
  then nil is returned instead of an empty string.

- If REQUIRE-MATCH is `any', then do not require a match but
  do require non-empty input (or non-nil DEFAULT, since that
  is substituted for empty input).

- If REQUIRE-MATCH is non-nil and the user exits without a
  choice, `user-error' is raised.

- FALLBACK specifies a secondary default that is only used if
  the primary default DEF is nil.  The secondary default is not
  subject to `magit-dwim-selection' - if DEF is nil but FALLBACK
  is not, then this function always asks the user to choose a
  candidate, just as if both defaults were nil.

- `format-prompt' is called on PROMPT and DEF (or FALLBACK if
  DEF is nil).  This appends \\\": \\\" to the prompt and may also
  add the default to the prompt, using the format specified by
  `minibuffer-default-prompt-format' and depending on
  `magit-completing-read-default-prompt-predicate'."
      ;; `:544'. The C's `this-command` is a symbol and this tree's
      ;; `*this-command*` a procedure; see `%this-command-is?`.
      ;;--------------------------------------------------------------
      (let ((predicate (%magit-opt rest 0 #f))
            (require-match (%magit-opt rest 1 #f))
            (initial-input (%magit-opt rest 2 #f))
            (hist (%magit-opt rest 3 #f))
            (def (%magit-opt rest 4 #f))
            (fallback (%magit-opt rest 5 #f)))
        (set! magit-completing-read--silent-default #f)
        (if-let ((_ def)
                 (dwim (seq-some
                        (pcase-lambda (`(,cmd ,re ,dwim))
                          (and (%this-command-is? cmd)
                               (or (not re)
                                   (string-match-p re prompt))
                               dwim))
                        (magit-dwim-selection))))
          (if (eq? dwim 'ask)
              (if (y-or-n-p (format "%s %s? " prompt def))
                  def
                  (user-error "Abort"))
              (begin
                (set! magit-completing-read--silent-default #t)
                def))
          (unless (%magit-nonnil def)
            (set! def fallback))
          (when (and (%magit-nonnil def)
                     (not (procedure? collection))
                     (not (member def collection)))
            (set! collection (cons def collection)))
          (let ((command (*this-command*))
                (reply ((magit-completing-read-function)
                        (magit--format-prompt prompt def)
                        collection predicate
                        (if (eq? require-match 'any) #f require-match)
                        initial-input hist def)))
            (*this-command* command)
            ;; Note: Avoid `string=' to support `helm-comp-read-use-marked'.
            (if (string=? reply "")
                (if (and require-match
                         (not (and (list? collection)
                                   (member "" collection))))
                    (user-error "Nothing selected")
                    #f)
                reply)))))

    (define (magit--format-prompt prompt default)
      ;; `:628'.
      ;;--------------------------------------------------------------
      (format-prompt (if (string-suffix-p ": " prompt)
                         (%substring prompt 0 -2)
                         prompt)
                     (and (magit-completing-read-default-prompt-predicate)
                          default)))

    (define (magit--completion-table collection)
      ;; `:635'.
      ;;--------------------------------------------------------------
      (lambda (string pred action)
        (if (eq? action 'metadata)
            '(metadata (display-sort-function . identity))
            (complete-with-action action collection string pred))))

    (define (magit-builtin-completing-read prompt choices . rest)
      "Magit wrapper for standard `completing-read' function."
      ;; `:641'. Emacs first swaps CHOICES for `magit--completion-table`
      ;; unless helm or ivy is active; those packages do not exist here,
      ;; so the table is always wrapped. Its
      ;; `ivy-sort-functions-alist` binding has no counterpart.
      ;;--------------------------------------------------------------
      (let ((predicate (%magit-opt rest 0 #f))
            (require-match (%magit-opt rest 1 #f))
            (initial-input (%magit-opt rest 2 #f))
            (hist (%magit-opt rest 3 #f))
            (def (%magit-opt rest 4 #f)))
        (set! choices (magit--completion-table choices))
        (completing-read
         prompt
         (lambda (str pred action)
           (if (eq? action 'metadata)
               '(metadata (display-sort-function . identity)
                          (cycle-sort-function . identity))
               (complete-with-action action choices str pred)))
         predicate require-match initial-input hist def)))

    (define-custom magit-completing-read-function magit-builtin-completing-read
      "Function to be called when requesting input from the user.

The default, `magit-builtin-completing-read', support third-party
completion frameworks, including `vertico-mode', `ivy-mode' and
`helm-mode'.

However, if you would like to use Ivy or Helm completion with Magit but
not enable the respective modes globally, then customize this option to
use `ivy-completing-read' or `helm--completing-read-default'.

If you still use `ido-mode', you'll likely need the `magit-ido' package."
      :group 'magit-essentials
      :type '(choice (function-item magit-builtin-completing-read)
                     (function-item ivy-completing-read)
                     (function-item helm--completing-read-default)
                     (function :tag "Other function")))
    ;; ^ `:60'. **A placement departure**: this declaration is after
    ;; `magit-builtin-completing-read`, because its standard names that
    ;; procedure and `define-custom` makes the parameter from its
    ;; standard at declaration time, where Emacs's `defcustom` stores an
    ;; unevaluated form.

    (define (magit-completing-read-multiple prompt table . rest)
      "Read multiple strings in the minibuffer, with completion.
Like `completing-read-multiple' but don't mess with order of
TABLE and take an additional argument NO-SPLIT, which causes
the user input to be returned as a single unmodified string.
Also work around various incompatible features of various
third-party completion frameworks."
      ;; `:660'. The C's `cl-letf*' advises `split-string' to capture
      ;; the raw user input for NO-SPLIT; a Scheme procedure has no
      ;; function cell, so the read is `crm.el`'s `%crm-read`, which
      ;; answers the raw input and the split elements both (**a named
      ;; departure**; observable behaviour is the same). The helm/ivy/
      ;; selectrum bindings in the C are workarounds for frameworks that
      ;; do not exist here and are not carried.
      ;;--------------------------------------------------------------
      (let* ((predicate (%magit-opt rest 0 #f))
             (require-match (%magit-opt rest 1 #f))
             (initial-input (%magit-opt rest 2 #f))
             (hist (%magit-opt rest 3 #f))
             (def (%magit-opt rest 4 #f))
             (no-split (%magit-opt rest 6 #f))
             ;; "Add the default to the table if absent."
             (table (if (and def
                             (list? table)
                             (not (list? (car table)))
                             (not (member def table)))
                        (cons def table)
                        table))
             (table (magit--completion-table table))
             (read (%crm-read (magit--format-prompt prompt def)
                              table predicate
                              (if (eq? require-match 'any)
                                  #f
                                  require-match)
                              initial-input hist def))
             (values (cdr read)))
        (when (and (eq? require-match 'any) (null? values))
          (user-error "Nothing selected"))
        (if no-split (car read) values)))

    (define-obsolete-function-alias
      magit-completing-read-multiple*
      magit-completing-read-multiple
      "Magit-Section 4.0.0")
    ;; ^ `:657'. **After the definition** (a placement departure): the
    ;; C's `defalias` stores a symbol and may name a function defined
    ;; later; a Scheme alias is a `define`, which evaluates its target
    ;; when the form runs.

    (define magit-minibuffer-local-ns-map
      (keymap '*magit-minibuffer-local-ns-map*))
    ;; ^ `defvar-keymap magit-minibuffer-local-ns-map` (`:707'). The
    ;; parent is set and the two keys bound below, after the command
    ;; they name - a Scheme binding resolves when `define-key` runs, so
    ;; the value is the command's *symbol* and the dispatcher resolves
    ;; it, exactly as Emacs's map holds the symbol.
    (set-keymap-parent magit-minibuffer-local-ns-map minibuffer-local-map)

    (define-command (magit-whitespace-disallowed)
      "Beep to tell the user that whitespace is not allowed."
      (interactive '())
      (ding)
      (message "Whitespace isn't allowed here")
      ;; `(setq defining-kbd-macro nil)` (`:724') is not carried: this
      ;; tree has no keyboard-macro recorder and therefore no variable.
      (force-mode-line-update))

    (define-key magit-minibuffer-local-ns-map
      (kbd "SPC") 'magit-whitespace-disallowed)
    (define-key magit-minibuffer-local-ns-map
      (kbd "TAB") 'magit-whitespace-disallowed)

    (define (magit-read-string prompt . rest)
      "Read a string from the minibuffer, prompting with string PROMPT.

This is similar to `read-string', but
* empty input is only allowed if DEFAULT-VALUE is non-nil in
  which case that is returned,
* whitespace is not allowed and leading and trailing whitespace is
  removed automatically if NO-WHITESPACE is non-nil,
* `format-prompt' is used internally.
* an invalid DEFAULT-VALUE is silently ignored."
      ;; `:729'. READ-FROM-MINIBUFFER's arguments are Emacs's
      ;; PROMPT INITIAL KEYMAP READ HISTORY DEFAULT INHERIT. HISTORY is
      ;; a `<history>' record here, not an Emacs history symbol.
      ;;--------------------------------------------------------------
      (let ((initial-input (%magit-opt rest 0 #f))
            (history (%magit-opt rest 1 #f))
            (default-value (%magit-opt rest 2 #f))
            (inherit-input-method (%magit-opt rest 3 #f))
            (no-whitespace (%magit-opt rest 4 #f)))
        (when (%magit-nonnil default-value)
          (when (pair? default-value)
            (set! default-value (car default-value)))
          (unless (string? default-value)
            (set! default-value #f)))
        (let* ((val (parameterize ((*minibuffer-completion-table* #f))
                      (read-from-minibuffer
                       (format-prompt prompt default-value)
                       initial-input
                       (and no-whitespace magit-minibuffer-local-ns-map)
                       #f history default-value inherit-input-method)))
               (trim (lambda (regexp string)
                       (save-match-data
                         (let ((pos (string-match regexp string)))
                           (if pos
                               (replace-match "" #t #t string)
                               string))))))
          (when (and (string=? val "") (%magit-nonnil default-value))
            (set! val default-value))
          (when no-whitespace
            (set! val (funcall trim "\\`\\(?:[ \t\n\r]+\\)"
                               (funcall trim "\\(?:[ \t\n\r]+\\)\\'" val))))
          (cond ((string=? val "")
                 (user-error "Need non-empty input"))
                ((and no-whitespace (string-match-p "[ \t\n]" val))
                 (user-error "Input contains whitespace"))
                (else val)))))

    (define (magit-read-string-ns prompt . rest)
      "Call `magit-read-string' with non-nil NO-WHITESPACE."
      ;; `:766'.
      ;;--------------------------------------------------------------
      (magit-read-string prompt
                         (%magit-opt rest 0 #f)   ; initial-input
                         (%magit-opt rest 1 #f)   ; history
                         (%magit-opt rest 2 #f)   ; default-value
                         (%magit-opt rest 3 #f)   ; inherit-input-method
                         #t))

    (define-syntax magit-read-char-case
      ;; `:772': "(magit-read-char-case PROMPT VERBOSE CLAUSES...)".
      ;; Each clause is `(CHAR TEXT BODY...)'; TEXT is the option's word
      ;; in the prompt. The C builds the prompt with `string-join` and
      ;; `concat`, reads one of the CHARS with `read-char-choice`, and
      ;; dispatches with `pcase` - which is the shape here.
      (lambda (stx)
        (syntax-case stx ()
          ((_ prompt verbose (c text body ...) ...)
           #`(prog1
                 (pcase (read-char-choice
                         (let ((parts (append (list text ...)
                                              (if #,#'verbose
                                                  (list "[C-g] to abort")
                                                  '()))))
                           (concat #,#'prompt
                                   (string-join (butlast parts) ", ")
                                   ", or " (car (last parts)) " "))
                         (list c ...))
                   (c body ...) ...)
               (message ""))))))

    (define (magit-y-or-n-p prompt . rest)
      "Ask user a \\\"y or n\\\" or a \\\"yes or no\\\" question using PROMPT.
Which kind of question is used depends on whether
ACTION is a member of option `magit-slow-confirm'."
      ;; `:785'.
      ;;--------------------------------------------------------------
      (let ((action (%magit-opt rest 0 #f)))
        (if (or (eq? (magit-slow-confirm) #t)
                (and (%magit-nonnil action)
                     (member action (magit-slow-confirm))))
            (yes-or-no-p prompt)
            (y-or-n-p prompt))))

    (define magit--no-confirm-alist
      '((safe-with-wip magit-wip-mode
                       discard reverse stage-all-changes unstage-all-changes)))
    ;; ^ `:794'.

    (define *magit-start-process-function* (make-parameter #f))
    ;; ^ `magit-process.el`'s `magit-start-process`, as a seam:
    ;; magit.el's shell commands need it and `magit-process` imports
    ;; this library, so it lives low and magit-process installs it as
    ;; it loads. (`*magit-process-buffer-function*` already lives in
    ;; magit-git.scm.)

    (cl-defun magit-confirm (action &optional prompt prompt-n noabort
                                    (items #f sitems) prompt-suffix)
      ;; `:798'. The C's `&optional ... (items nil sitems) ...`.
      ;;--------------------------------------------------------------
      (when (and (%magit-nonnil prompt) (list? prompt))
        (set! prompt
              (apply format (car prompt)
                     (mapcar (lambda (x)
                               (llama if (stringp x)
                                      (string-replace "%" "%%" x)
                                      x))
                             (cdr prompt)))))
      (when (and (%magit-nonnil prompt-n) (list? prompt-n))
        (set! prompt-n
              (apply format (car prompt-n)
                     (mapcar (lambda (x)
                               (llama if (stringp x)
                                      (string-replace "%" "%%" x)
                                      x))
                             (cdr prompt-n)))))
      ;; `(or prompt-n prompt)' is a *nil test* that answers prompt-n,
      ;; not `%magit-nonnil`'s boolean: `(or (%magit-nonnil X) Y)` would
      ;; answer `#t` when X is non-nil (measured by magit-remote's
      ;; refspec prune, whose prompt-n is a list).
      (set! prompt-n (format (concat (if (%magit-nonnil prompt-n) prompt-n prompt)
                                     "? ")
                             (%length items)))
      (set! prompt   (format (concat (if (%magit-nonnil prompt)
                                         prompt
                                       (magit-confirm-make-prompt action))
                                     "? ")
                             (car items)))
      (when prompt-suffix
        (set! prompt (concat prompt prompt-suffix)))
      (or (cond ((and (not (eq? action #t))
                      (or (eq? (magit-no-confirm) #t)
                          (member action (magit-no-confirm))
                          (any (pcase-lambda (`(,key ,var . ,sub))
                                 (and (member key (magit-no-confirm))
                                      (member action sub)
                                      (or (not (%magit-nonnil var))
                                          (%magit-bound-variable-value var))))
                               magit--no-confirm-alist)))
                 (or (not sitems) items))
                ((not sitems)
                 (magit-y-or-n-p prompt action))
                ((length= items 1)
                 (and (magit-y-or-n-p prompt action) items))
                ((length> items 1)
                 (and (magit-y-or-n-p (concat (string-join items "\n")
                                              "\n\n" prompt-n)
                                      action)
                      items)))
          (if noabort #f (user-error "Abort"))))

    (define (magit-confirm-files action files . rest)
      ;; `:839'.
      ;;--------------------------------------------------------------
      (let ((prompt (%magit-opt rest 0 #f))
            (prompt-suffix (%magit-opt rest 1 #f))
            (noabort (%magit-opt rest 2 #f)))
        (when-e files
          (unless prompt
            (set! prompt (magit-confirm-make-prompt action)))
          (magit-confirm action
                         (concat prompt " \"%s\"")
                         (concat prompt " %d files")
                         noabort files prompt-suffix))))

    (define (magit-confirm-make-prompt action)
      ;; `:848'.
      ;;--------------------------------------------------------------
      (let ((prompt (symbol->string action)))
        (string-replace "-" " "
                        (concat (upcase (%substring prompt 0 1))
                                (%substring prompt 1)))))

    (define (magit-read-number-string prompt . rest)
      "Like `read-number' but return value is a string.
DEFAULT may be a number or a numeric string."
      ;; `:854'.
      ;;--------------------------------------------------------------
      (let ((default (%magit-opt rest 0 #f)))
        (number-to-string
         (read-number prompt (if (stringp default)
                                 (string-to-number default)
                                 default)))))

    ;;----------------------------------------------------------------
    ;; Debug Utilities - `:862'
    ;;----------------------------------------------------------------
    ;; `magit-emacs-Q-command` is not carried - see the header: it is
    ;; built from `invocation-directory`/`invocation-name` and
    ;; `locate-library` over Emacs's package directories.

    ;;----------------------------------------------------------------
    ;; Text Utilities - `:900'
    ;;----------------------------------------------------------------

    (define-syntax magit-bind-match-strings
      ;; `:902': "(magit-bind-match-strings VARLIST STRING BODY...)".
      ;; Bind the symbols in VARLIST to submatches of the current match
      ;; data, starting with 1; a symbol whose name starts with `_` is
      ;; skipped but still counts. STRING is the string that was
      ;; matched, if any.
      (lambda (stx)
        (syntax-case stx ()
          ((_ varlist string body ...)
           (let* ((vars (syntax->datum #'varlist))
                  (s (gensym "string"))
                  (ss (datum->syntax stx s))
                  (binds
                   (let loop ((rest vars) (i 0) (acc '()))
                     (if (null? rest)
                         (reverse acc)
                         (let ((sym (car rest)) (n (+ i 1)))
                           (if (and (symbol? sym)
                                    (char=? (string-ref (symbol->string sym) 0)
                                            #\_))
                               (loop (cdr rest) n acc)
                               (loop (cdr rest) n
                                     (cons #`(#,(datum->syntax stx sym)
                                              (match-string-no-properties #,n #,ss))
                                           acc))))))))
             #`(let* ((#,ss #,#'string) #,@binds)
                 body ...))))))

    (define (magit-delete-line)
      "Delete the rest of the current line."
      ;; `:919'.
      ;;--------------------------------------------------------------
      (delete-region (point) (+ 1 (pos-eol))))

    (define (magit-delete-match . rest)
      "Delete text matched by last search.
If optional NUM is specified, only delete that subexpression."
      ;; `:923'.
      ;;--------------------------------------------------------------
      (let ((num (%magit-opt rest 0 #f)))
        (delete-region (match-beginning (or num 0))
                       (match-end (or num 0)))))

    (define (magit-file-line file)
      "Return the first line of FILE as a string."
      ;; `:929'.
      ;;--------------------------------------------------------------
      (and (file-regular-p file)
           (with-temp-buffer
             (insert-file-contents file)
             (magit--eol-substring))))

    (define (magit-file-lines file . rest)
      "Return a list of strings containing one element per line in FILE.
Unless optional argument KEEP-EMPTY-LINES is t, trim all empty lines."
      ;; `:936'.
      ;;--------------------------------------------------------------
      (let ((keep-empty-lines (%magit-opt rest 0 #f)))
        (and (file-regular-p file)
             (with-temp-buffer
               (insert-file-contents file)
               (split-string (buffer-string) "\n"
                             (not (%magit-nonnil keep-empty-lines)))))))

    (define (magit-set-header-line-format string)
      "Set `header-line-format' in the current buffer based on STRING.
Pad the left side of STRING so that it aligns with the text area."
      ;; `:944'. The variable is a buffer-local slot; **this renderer
      ;; draws no header line** (`window-header-line-height` is 0), so
      ;; the value is recorded and not shown - a named gap.
      ;;--------------------------------------------------------------
      ;; Emacs's `setq` answers the new value; a setter here answers
      ;; the unspecified value, so the value is returned explicitly.
      (let ((value (concat (propertize " " 'display '(space :align-to 0))
                           string)))
        (set-buffer-local-value! (current-buffer) 'header-line-format value)
        value))

    (define (magit--format-spec fmt specification)
      "Like `format-spec' but preserve text properties in SPECIFICATION."
      ;; `:951'. **The C's FORMAT parameter is `fmt` here**: a Lisp-1
      ;; parameter named `format` would shadow the procedure the
      ;; substitutions are built with.
      ;;--------------------------------------------------------------
      (with-temp-buffer
        (insert fmt)
        (goto-char (point-min))
        (let loop ()
          (if (search-forward "%" #f #t)
              (cond
               ;; Quoted percent sign.
               ((char=? (char-after) #\%)
                (delete-char 1)
                (loop))
               ;; Valid format spec.
               ((looking-at "\\([-0-9.]*\\)\\([a-zA-Z]\\)")
                (let* ((num (match-string-no-properties 1))
                       ;; `string-to-char` is `editfns.c`'s and
                       ;; answers the character *integer*; this
                       ;; library's specification alists key on
                       ;; characters (`format-spec.scm`'s convention),
                       ;; so the C's `(assq spec specification)` is
                       ;; `assv` over the character.
                       (spec (integer->char
                              (string-to-char (match-string-no-properties 2))))
                       (val (assv spec specification)))
                  (unless val
                    (error "Invalid format character: `%~a'" spec))
                  (set! val (cdr val))
                  ;; Pad result to desired length.
                  (let ((text (format (concat "%" num "s") val)))
                    ;; Insert first, to preserve text properties.
                    (if (next-property-change 0 (concat " " text))
                        ;; If the inserted text has properties, then
                        ;; preserve those.
                        (insert text)
                        ;; Otherwise preserve FORMAT's properties, like
                        ;; `format-spec'.
                        (insert-and-inherit text))
                    ;; Delete the specifier body.
                    (delete-region (+ (match-beginning 0) (%length text))
                                   (+ (match-end 0) (%length text)))
                    ;; Delete the percent sign.
                    (delete-region (- (match-beginning 0) 1)
                                   (match-beginning 0))
                    (loop))))
               ;; Signal an error on bogus format strings.
               (else (error "Invalid format string")))
              (buffer-string)))))

    ;;----------------------------------------------------------------
    ;; Missing from Emacs - `:986'
    ;;----------------------------------------------------------------

    (define (magit--separate pred lst)
      "Separate elements of LIST that do and don't satisfy PRED.
Return a list of two lists; the first containing the elements that
do satisfy PRED and the second containing the elements that don't."
      ;; `:988'. The C's `(push elt (if (funcall pred elt) y n))` is a
      ;; generalized-variable push, which this tree's `push` cannot
      ;; spell (`push` takes a variable); the two `set!`s are the same.
      ;;--------------------------------------------------------------
      ;; **The C's LIST parameter is `lst` here**: a Lisp-1 parameter
      ;; named `list` would shadow the procedure the answer is built
      ;; with.
      (let ((y '()) (n '()))
        (dolist (elt lst)
          (if (funcall pred elt)
              (push elt y)
              (push elt n)))
        (list (nreverse y)
              (nreverse n))))

    (define (magit--version> v1 v2)
      "Return t if version V1 is higher (younger) than V2.
This function should be named `version>' and be part of Emacs."
      ;; `:998'.
      ;;--------------------------------------------------------------
      (version-list-< (version-to-list v2) (version-to-list v1)))

    (define (magit--version>= v1 v2)
      "Return t if version V1 is higher (younger) than or equal to V2.
This function should be named `version>=' and be part of Emacs."
      ;; `:1003'.
      ;;--------------------------------------------------------------
      (version-list-<= (version-to-list v2) (version-to-list v1)))

    (define (magit--delete-text-properties string . rest)
      "Delete text properties PROPS from STRING and return it.
If PROPS is nil, remove all properties.  To leave STRING unchanged
and return a new string, instead use `magit--remove-text-properties'."
      ;; `:1008'.
      ;;--------------------------------------------------------------
      (let ((props (%magit-opt rest 0 #f)))
        (set-text-properties 0 (%length string) props string)
        string))

    (define (magit--remove-text-properties string . rest)
      "Return a copy of STRING with text properties PROPS removed.
If PROPS is nil, remove all properties."
      ;; `:1015'.
      ;;--------------------------------------------------------------
      (let ((props (%magit-opt rest 0 #f)))
        (magit--delete-text-properties (copy-sequence string) props)))

    (define (magit--eol-substring)
      "Return buffer content without properties from `point' to `pos-eol'."
      ;; `:1020'.
      ;;--------------------------------------------------------------
      (buffer-substring-no-properties (point) (pos-eol)))

    ;;----------------------------------------------------------------
    ;; Kludges for Emacs Bugs - `:1024'
    ;;----------------------------------------------------------------

    (define (magit-which-function)
      "Return current function name based on point, without caching.

This is a simple wrapper around `which-function', that resets
Imenu's potentially outdated and therefore unreliable cache by
setting `imenu--index-alist' to nil before calling that function."
      ;; `:1026'. `which-function` is `which-func.el`'s and that
      ;; package is not ported; signal it rather than improvising an
      ;; imenu walk.
      ;;--------------------------------------------------------------
      (error "magit-which-function: `which-function` (`which-func.el`) is not ported"))

    ;; The `static-when (version< emacs-version "31.1")` backport of
    ;; `dabbrev-capf` (`:1037`) is not carried: `dabbrev.el` is not
    ;; ported.

    ;;----------------------------------------------------------------
    ;; Kludges for Custom - `:1049'
    ;;----------------------------------------------------------------

    (define (magit-custom-initialize-reset symbol standard)
      "Initialize SYMBOL based on EXP.
Set the value of the variable SYMBOL, using `set-default'
\\(unlike `custom-initialize-reset', which uses the `:set'
function if any).  The value is either the symbol's current
value (as obtained using the `:get' function), if any, or
the value in the symbol's `saved-value' property if any, or
\\(last of all) the value of EXP."
      ;; `:1051'. **STANDARD is a thunk here** - this tree's
      ;; `define-custom` passes the initializers one - where Emacs's is
      ;; an expression it `eval`s. "Set-default" is the variable's
      ;; recorded setter, the tree's way to write a parameter without
      ;; going through its `:set' function.
      ;;--------------------------------------------------------------
      (let ((value (guard (ex (else (standard)))
                     (let ((getter (get symbol 'custom-get)))
                       (if getter
                           (getter symbol)
                           ((custom--getter symbol) symbol))))))
        ((custom--setter symbol) symbol value)
        value))

    (define (magit-hook-custom-get symbol)
      ;; `:1069'. Emacs first asks `(symbol-file symbol 'defvar)`
      ;; whether the declaration made the variable; a hook parameter is
      ;; always made by its declaration here, so that arm cannot arise
      ;; and the combination below is the whole of the function - it is
      ;; used as the `:get' of a hook defcustom, and the tree's
      ;; `custom-initialize-reset` calls it with the symbol.
      ;;--------------------------------------------------------------
      (let ((standard (or (custom--standard-value symbol) '()))
            (current ((custom--getter symbol) symbol))
            (value '()))
        (dolist (fn (or (get symbol 'custom-options) '()))
          (when (or (memq fn standard)
                    (memq fn current))
            (push fn value)))
        (dolist (fn current)
          (unless (memq fn value)
            (push fn value)))
        (nreverse value)))

    ;;----------------------------------------------------------------
    ;; Kludges for Info Manuals - `:1095'
    ;;----------------------------------------------------------------
    ;; The two autoloaded advances - `Info-follow-nearest-node` and
    ;; `org-man-export` - are not carried: their targets and the
    ;; packages their bodies call (`info.el`, `man.el`, `woman.el`,
    ;; `ol`) are not ported.

    ;;----------------------------------------------------------------
    ;; Kludges for Package Managers - `:1134'
    ;;----------------------------------------------------------------

    (define (magit--chase-links filename)
      "Chase links in FILENAME until a name that is not a link.

This is the same as `file-chase-links', except that it also handles
fake symlinks that are created by some source based package managers
\\(Elpaca and Straight) on Windows.

See <https://github.com/raxod502/straight.el/issues/520>."
      ;; `:1136'. The C's `when-let*` asks `bound-and-true-p` of
      ;; straight's and Elpaca's variables; neither package manager
      ;; exists here, so the binding fails on its first clause and the
      ;; C falls through to `file-chase-links`.
      ;;--------------------------------------------------------------
      (file-chase-links filename))

    ;;----------------------------------------------------------------
    ;; Miscellaneous - `:1161'
    ;;----------------------------------------------------------------

    (define (magit-message format-string . args)
      "Display a message at the bottom of the screen, or not.
Like `message', except that if the users configured option
`magit-no-message' to prevent the message corresponding to
FORMAT-STRING to be displayed, then don't."
      ;; `:1163'.
      ;;--------------------------------------------------------------
      ;; `unless-e`: Emacs's `unless` answers nil when the test is
      ;; true, where Scheme's answers the unspecified value.
      (unless-e (seq-find (lambda (prefix)
                            (string-prefix-p prefix format-string))
                          (magit-no-message))
        (apply message format-string args)))

    (define (magit-msg format-string . args)
      "Display a message at the bottom of the screen, but don't log it.
Like `message', except that `message-log-max' is bound to nil."
      ;; `:1171'.
      ;;--------------------------------------------------------------
      (parameterize ((*message-log-max* #f))
        (apply message format-string args)))

    (define-syntax magit--with-temp-position
      ;; `:1177': "(magit--with-temp-position BUF POS BODY...)".
      (lambda (stx)
        (syntax-case stx ()
          ((_ buf pos body ...)
           #`(with-current-buffer #,#'buf
               (save-excursion
                 (save-restriction
                   (widen)
                   (goto-char (or #,#'pos 1))
                   body ...)))))))

    (define (magit--ellipsis . rest)
      "Build an ellipsis always as string, depending on WHERE."
      ;; `:1186'. `magit-ellipsis` is a `define-custom` parameter, read
      ;; by calling it.
      ;;--------------------------------------------------------------
      (let ((where (%magit-opt rest 0 #f)))
        (cond-let
          ((stringp (magit-ellipsis))
           (magit-ellipsis))
          (#(pair (car (or (alist-get (or where #t) (magit-ellipsis))
                           (alist-get #t (magit-ellipsis)))))
           (pcase-let* ((`(,fancy . ,universal) pair)
                        (ellipsis (if (and fancy (char-displayable-p fancy))
                                      fancy
                                    universal)))
             ;; Emacs's characters are integers and `characterp` is
             ;; the C's range test; this tree's characters are
             ;; characters, so the test is `char?` - the option's
             ;; alist holds `#\…`.
             (if (char? ellipsis)
                 (char-to-string ellipsis)
                 ellipsis)))
          ((user-error "Variable magit-ellipsis is invalid")))))

    (define (magit--ext-regexp-quote string)
      "Like `reqexp-quote', but for Extended Regular Expressions."
      ;; `:1202'. **The C's `dolist` over a string signals**
      ;; (`wrong-type-argument listp`), so every call of this function
      ;; raises in Emacs; the explicit `car`/`cdr` walk reproduces that
      ;; rather than silently iterating the characters, which this
      ;; tree's `dolist` would do (it stops on a non-pair).
      ;;--------------------------------------------------------------
      (let ((special (string-to-list "[*.\\?+^$({"))
            (quoted '()))
        (let loop ((tail string))
          (cond
           ((not tail) #f)
           (else
            (let ((char (car tail)))
              (when (memq char special)
                (push #\\ quoted))
              (push char quoted)
              (loop (cdr tail))))))
        (concat (nreverse quoted))))

    (define (magit--find-buffer . plist)
      "Like `find-buffer' but take multiple VARIABLE-VALUE pairs."
      ;; `:1212'. `buffer-local-value`'s arguments are buffer then key
      ;; here (Emacs's are variable then buffer); a variable with no
      ;; buffer-local value answers nil, where Emacs signals
      ;; `void-variable`.
      ;;--------------------------------------------------------------
      (seq-find (lambda (buf)
                  (let ((plist plist))
                    (let loop ()
                      (when (and plist
                                 (equal? (buffer-local-value buf (car plist))
                                         (cadr plist)))
                        (set! plist (cddr plist))
                        (loop)))
                    (not plist)))
                (buffer-list))

    ))
)
