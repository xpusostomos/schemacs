(define-library (schemacs external magit magit-stash)
  ;; GNU Magit's `lisp/magit-stash.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **`magit-buffer-refname' is a `defvaralias' of
  ;; `magit-buffer-revision'** (magit-mode.scm), so the stashes mode's
  ;; setup binding and reads use `magit-buffer-revision' - the reflog
  ;; mode's substitution.
  ;;
  ;; **`magit-stash-read-message' reads with `read-from-minibuffer'**:
  ;; `(scheme base)` exports Guile's `read-string` and it wins an
  ;; import, so the tree's own `read-string` is called through its body,
  ;; with the C's DEFAULT-VALUE list (a "future history" list).
  ;;
  ;; `magit-stash-push`'s `--` infix is a class spec with its own
  ;; reader: the reader is a named procedure because a `:reader` is the
  ;; procedure itself here, not a symbol resolved later.
  ;;
  ;; The seams this library installs: `*magit-stash-show-function*`
  ;; (magit-diff.scm), `*magit--maybe-update-stash-buffer-function*`
  ;; (magit-status.scm), and the stash-margin registry.
  (export magit-stash-sections-hook magit-stashes-margin
          magit-stash-read-message-function
          magit-stash magit-stash-arguments magit-stash-both
          magit-stash-index magit-stash-worktree magit-stash-keep-index
          magit-stash-read-args magit-stash-read-message
          magit-stash-read-message-traditional magit-stash-read-untracked
          magit-snapshot-both magit-snapshot-index magit-snapshot-worktree
          magit-snapshot-read-args magit-snapshot-save magit-stash-push
          magit-stash-apply magit-stash-pop magit-stash--apply
          magit-stash--apply-1 magit--run-git-stash magit-stash-drop
          magit-stash-clear magit-stash-branch magit-stash-branch-here
          magit-stash-format-patch magit-stash-save magit-stash-store
          magit-stash-create magit-stash-summary
          magit-stashes-section-map magit-stash-section-map
          magit-insert-stashes magit-jump-to-stashes
          magit-stash-list magit-stashes-mode magit-stashes-mode-map
          magit-stashes-setup-buffer magit-stashes-refresh-buffer
          magit-stashes-mode-hook magit-stash-mode-hook
          magit-stashes-maybe-update-stash-buffer
          magit--maybe-update-stash-buffer magit--update-stash-buffer
          magit-stash-show magit-stash-mode magit-stash-mode-map
          magit-stash-setup-buffer magit-stash-refresh-buffer
          magit-stash-insert-section magit-insert-stash-notes
          magit-insert-stash-index magit-insert-stash-worktree
          magit-insert-stash-untracked)

  (import
    (scheme base)
    (only (guile) make-parameter cdddr)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (only (schemacs custom) define-custom)
    (only (schemacs core syntax-macros) dolist prog1)
    (only (schemacs core pcase) pcase pcase-let pcase-let*)
    (only (schemacs core cl-seq) cl-union)
    (only (schemacs core seq) seq-filter)
    (only (schemacs core eieio) cl-defmethod oref)
    (only (schemacs core timer) run-with-idle-timer)
    (only (schemacs fns) %length concat mapconcat nth delete sort
          string< length> nreverse nconc)
    (only (schemacs data) atom)
    (only (schemacs subr) user-error apply-partially split-string
          with-temp-buffer)
    (only (schemacs editfns) format message insert propertize point
          point-min point-max buffer-string save-excursion goto-char)
    (only (schemacs casefiddle) capitalize)
    (only (schemacs search) string-match looking-at)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs buffer) call-with-buffer-local default-directory
          with-current-buffer buffer-live-p current-buffer)
    (only (schemacs files) with-temp-file)
    (only (schemacs command) define-command current-prefix-arg
          prefix-numeric-value with-local-quit)
    (only (schemacs keymap) defvar-keymap make-sparse-keymap)
    (only (schemacs frame) recenter)
    (only (schemacs faces) face-attribute)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs minibuffer) read-from-minibuffer)
    (only (schemacs env) with-environment-variables)
    (only (schemacs eval) funcall)
    (only (schemacs intervals) put)
    (only (schemacs transient) transient-define-prefix transient-args
          transient-setup transient-current-command)
    (only (schemacs external magit magit-base)
          magit-read-string-ns magit-read-string magit-read-char-case
          magit-confirm magit-y-or-n-p magit--ellipsis magit-no-confirm
          magit-update-other-window-delay magit-custom-initialize-reset
          magit-set-header-line-format)
    (only (schemacs external magit magit-section)
          magit--register-section-jumper!
          magit-insert-section magit-insert-heading magit-run-section-hook
          magit-register-section-hook! magit-menu-item magit-cancel-section
          magit-section-value-if magit-section-show magit--imenu-group-types
          set!magit--imenu-group-types magit-section-ident
          magit-root-section magit-get-section)
    (only (schemacs external magit magit-mode)
          magit-mode magit-setup-buffer magit-setup-buffer-internal
          magit-hack-dir-local-variables magit-get-mode-buffer
          magit-display-buffer *magit-display-buffer-noselect*
          magit-refresh magit-direct-use-buffer-arguments
          magit-buffer-revision magit-buffer-revision-oid
          set!magit-buffer-revision-oid
          register-magit-mode-function! register-magit-refresh-buffer!
          register-magit-setup-buffer!)
    (only (schemacs external magit magit-git)
          magit-get-current-branch magit-rev-format magit-rev-verify
          magit-rev-parse magit-git-items magit-git-lines magit-git-insert
          magit-git-wash magit-with-toplevel magit-toplevel
          magit-update-ref magit-commit-tree magit-with-temp-index
          magit-update-files magit-unstaged-files magit-staged-files
          magit-untracked-files magit-modified-files magit-read-stash
          magit-stash-at-point magit-git-version< magit-git-executable
          magit-process-git-arguments magit-commit-oid
          magit-git-global-arguments)
    (only (schemacs external magit magit-process)
          magit-process-git magit-process-buffer magit-process-finish-section
          magit-process-insert-section
          magit-run-git magit-call-git magit-run-git-with-input)
    (only (schemacs external magit magit-apply) magit-stage-1)
    (only (schemacs external magit magit-branch)
          magit-branch-maybe-adjust-upstream)
    (only (schemacs external magit magit-sequence) magit-rebase--get-state-lines)
    (only (schemacs external magit magit-merge) magit-merge-in-progress-p)
    (only (schemacs external magit magit-diff)
          *magit-stash-show-function* magit-diff-arguments
          magit-show-commit--arguments magit--insert-diff magit-read-files
          magit-buffer-diff-range magit-buffer-diff-args
          magit-buffer-diff-files magit-diff-mode
          magit:--)
    (only (schemacs external magit magit-log)
          magit-log-wash-log magit-log-format-margin *magit-log-margin*)
    (only (schemacs external magit magit-margin)
          magit-make-margin-overlay magit-margin-set-variable
          magit-log-margin--custom-type)
    (only (schemacs external magit magit-reflog)
          magit-reflog-mode magit-reflog-mode-map))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:33-82'.
    ;;----------------------------------------------------------------

    ;; Declared empty and defaulted at the end, where the inserters
    ;; exist (a `define-custom` evaluates STANDARD when it is declared).
    (define-custom magit-stash-sections-hook '()
      "Hook run to insert sections into stash diff buffers."
      :package-version '(magit . "2.1.0")
      :group 'magit-stash
      :type 'hook)

    (define-custom magit-stashes-mode-hook '()
      "Hook run after entering Magit-Stashes mode."
      :group 'magit-log
      :type 'hook)

    (define-custom magit-stash-mode-hook '()
      "Hook run after entering Magit-Stash mode."
      :group 'magit-diff
      :type 'hook)

    (define-custom magit-stashes-margin
      (list (nth 0 (*magit-log-margin*))
            (nth 1 (*magit-log-margin*))
            'magit-log-margin-width #f
            (nth 4 (*magit-log-margin*)))
      "Format of the margin in `magit-stashes-mode' buffers.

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
      :group 'magit-stash
      :group 'magit-margin
      :type magit-log-margin--custom-type
      :initialize magit-custom-initialize-reset
      :set-after '(magit-log-margin)
      :set (apply-partially magit-margin-set-variable 'magit-stashes-mode))

    ;;----------------------------------------------------------------
    ;; Commands - `:88-424'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-stash ()
      "Stash uncommitted changes."
      :man-page "git-stash"
      #("Arguments"
        ("-u" "Also save untracked files" ("-u" "--include-untracked"))
        ("-a" "Also save untracked and ignored files" ("-a" "--all")))
      #(#("Stash"
          ("z" "both"          magit-stash-both)
          ("i" "index"         magit-stash-index)
          ("w" "worktree"      magit-stash-worktree)
          ("x" "keeping index" magit-stash-keep-index)
          ("P" "push"          magit-stash-push :level 5))
        #("Snapshot"
          ("Z" "both"          magit-snapshot-both)
          ("I" "index"         magit-snapshot-index)
          ("W" "worktree"      magit-snapshot-worktree)
          ("r" "to wip ref"    magit-wip-commit))
        #("Use"
          ("a" "Apply"         magit-stash-apply)
          ("p" "Pop"           magit-stash-pop)
          ("k" "Drop"          magit-stash-drop))
        #("Inspect"
          ("l" "List"          magit-stash-list)
          ("v" "Show"          magit-stash-show))
        #("Transform"
          ("b" "Branch"        magit-stash-branch)
          ("B" "Branch here"   magit-stash-branch-here)
          ("f" "Format patch"  magit-stash-format-patch))))

    (define (magit-stash-arguments)
      (transient-args 'magit-stash))

    (define-command (magit-stash-both message . include-untracked-arg)
      "Create a stash of the index and working tree.
Untracked files are included according to infix arguments.
One prefix argument is equivalent to \"--include-untracked\"
while two prefix arguments are equivalent to \"--all\"."
      (interactive
        (begin
          (when (and (magit-merge-in-progress-p)
                     (not (magit-y-or-n-p "\
Stashing and resetting during a merge conflict.  \
Applying the resulting stash won't restore the merge state.  \
Proceed anyway? ")))
            (user-error "Abort"))
          (magit-stash-read-args)))
      (magit-stash-save message #t #t
                        (if (pair? include-untracked-arg)
                            (car include-untracked-arg)
                            #f)
                        #t))

    (define-command (magit-stash-index message)
      "Create a stash of the index only.
Unstaged and untracked changes are not stashed.  The stashed
changes are applied in reverse to both the index and the
worktree.  This command can fail when the worktree is not clean.
Applying the resulting stash has the inverse effect."
      (interactive (list (funcall magit-stash-read-message-function)))
      (magit-stash-save message #t #f #f #t 'worktree))

    (define-command (magit-stash-worktree message . include-untracked-arg)
      "Create a stash of unstaged changes in the working tree.
Untracked files are included according to infix arguments.
One prefix argument is equivalent to \"--include-untracked\"
while two prefix arguments are equivalent to \"--all\"."
      (interactive (magit-stash-read-args))
      (magit-stash-save message #f #t
                        (if (pair? include-untracked-arg)
                            (car include-untracked-arg)
                            #f)
                        #t 'index))

    (define-command (magit-stash-keep-index message . include-untracked-arg)
      "Create a stash of the index and working tree, keeping index intact.
Untracked files are included according to infix arguments.
One prefix argument is equivalent to \"--include-untracked\"
while two prefix arguments are equivalent to \"--all\"."
      (interactive (magit-stash-read-args))
      (magit-stash-save message #t #t
                        (if (pair? include-untracked-arg)
                            (car include-untracked-arg)
                            #f)
                        #t 'index))

    (define (magit-stash-read-args)
      (list (funcall magit-stash-read-message-function)
            (magit-stash-read-untracked)))

    (define (magit-stash-read-message)
      "Read a message from the minibuffer, to be used for a stash.

The message that Git would have picked, is available as the
default (used when the user enters the empty string) and as
the first future history element.  The second future history
element is just \"On BRANCH: \".  Future history elements can
be accessed using \\<minibuffer-local-map>\\[next-history-element])."
      (let ((branch (or (magit-get-current-branch) "(no branch)"))
            (ellipsis (magit--ellipsis)))
        (read-from-minibuffer
         (format "Stash message (default: On%s:%s): " ellipsis ellipsis)
         #f #f #f #f
         (list (format "On %s: %s" branch (magit-rev-format "%h %s"))
               (format "On %s: " branch)))))

    (define (magit-stash-read-message-traditional)
      "Read a message from the minibuffer, to be used for a stash.

If the user confirms the initial-input unmodified, then the
abbreviated commit hash and commit summary are appended.
The resulting message is what Git would have used."
      (let* ((default (format "On %s: "
                              (or (magit-get-current-branch) "(no branch)")))
             (input (magit-read-string "Stash message" default)))
        (if (equal? input default)
            (concat default (magit-rev-format "%h %s"))
            input)))

    (define magit-stash-read-message-function magit-stash-read-message)

    (define (magit-stash-read-untracked)
      (let ((prefix (prefix-numeric-value (current-prefix-arg)))
            (args   (magit-stash-arguments)))
        (cond ((or (= prefix 16) (member "--all" args)) 'all)
              ((or (= prefix  4) (member "--include-untracked" args)) #t)
              (else #f))))

    (define-command (magit-snapshot-both . include-untracked-arg)
      "Create a snapshot of the index and working tree.
Untracked files are included according to infix arguments.
One prefix argument is equivalent to \"--include-untracked\"
while two prefix arguments are equivalent to \"--all\"."
      (interactive (magit-snapshot-read-args))
      (magit-snapshot-save #t #t
                           (if (pair? include-untracked-arg)
                               (car include-untracked-arg)
                               #f)
                           #t))

    (define-command (magit-snapshot-index)
      "Create a snapshot of the index only.
Unstaged and untracked changes are not stashed."
      (interactive)
      (magit-snapshot-save #t #f #f #t))

    (define-command (magit-snapshot-worktree . include-untracked-arg)
      "Create a snapshot of unstaged changes in the working tree.
Untracked files are included according to infix arguments.
One prefix argument is equivalent to \"--include-untracked\"
while two prefix arguments are equivalent to \"--all\"."
      (interactive (magit-snapshot-read-args))
      (magit-snapshot-save #f #t
                           (if (pair? include-untracked-arg)
                               (car include-untracked-arg)
                               #f)
                           #t))

    (define (magit-snapshot-read-args)
      (list (magit-stash-read-untracked)))

    (define (magit-snapshot-save index worktree untracked . refresh-arg)
      (magit-stash-save (concat "WIP on " (magit-stash-summary))
                        index worktree untracked
                        (if (pair? refresh-arg) (car refresh-arg) #f)
                        #t))

    (define (magit-stash-push-read-files prompt initial-input history)
      ;; Emacs's `:reader (lambda (prompt initial-input history)
      ;; (magit-read-files prompt initial-input history
      ;; #'magit-modified-files))' - a named procedure here because a
      ;; `:reader' is the procedure itself.
      (magit-read-files prompt initial-input history magit-modified-files))

    (transient-define-prefix magit-stash-push (&optional transient args)
      "Create stash using \"git stash push\".
This differs from Magit's other stashing commands, which don't
use \"git stash\" and are generally more flexible but don't allow
specifying a list of files to be stashed."
      :man-page "git-stash"
      #("Arguments"
        (magit:-- :reader magit-stash-push-read-files)
        ("-u" "Also save untracked files" ("-u" "--include-untracked"))
        ("-a" "Also save untracked and ignored files" ("-a" "--all"))
        ("-k" "Keep index" ("-k" "--keep-index"))
        ("-K" "Don't keep index" "--no-keep-index"))
      #("Actions"
        ("P" "push" magit-stash-push))
      (interactive
        (if (eq? transient-current-command 'magit-stash-push)
            (list #f (transient-args 'magit-stash-push))
            (list #t)))
      (if transient
            (transient-setup 'magit-stash-push)
            (magit-run-git "stash" "push"
                           (seq-filter atom args)
                           (assoc "--" args))))

    (define-command (magit-stash-apply stash)
      "Apply a stash to the working tree.

When using a Git release before v2.38.0, simply run \"git stash
apply\" or with a prefix argument \"git stash apply --index\".

When using Git v2.38.0 or later, behave more intelligently:

First try \"git stash apply --index\", which tries to preserve the
index stored in the stash, if any.  This may fail because applying
the stash could result in conflicts and those have to be stored in
the index, making it impossible to also store the stash's index
there.

If \"git stash\" fails, then potentially fall back to using \"git
apply\".  If the stash does not touch any unstaged files, then pass
\"--3way\" to that command.  Otherwise ask the user whether to use
that argument or \"--reject\".  Customize `magit-no-confirm' if you
want to fall back to using \"--3way\", without being prompted."
      (interactive (list (magit-read-stash "Apply stash")))
      (magit-stash--apply "apply" stash))

    (define-command (magit-stash-pop stash)
      "Apply a stash to the working tree, on success remove it from stash list.

When using a Git release before v2.38.0, simply run \"git stash
pop\" or with a prefix argument \"git stash pop --index\".

When using Git v2.38.0 or later, behave more intelligently:

First try \"git stash apply --index\", which tries to preserve the
index stored in the stash, if any.  This may fail because applying
the stash could result in conflicts and those have to be stored in
the index, making it impossible to also store the stash's index
there.

If \"git stash\" fails, then potentially fall back to using \"git
apply\".  If the stash does not touch any unstaged files, then pass
\"--3way\" to that command.  Otherwise ask the user whether to use
that argument or \"--reject\".  Customize `magit-no-confirm` if you
want to fall back to using \"--3way\", without being prompted."
      (interactive (list (magit-read-stash "Pop stash")))
      (magit-stash--apply "pop" stash))

    (define (magit-stash--apply action stash)
      (if (magit-git-version< "2.38.0")
          (magit-run-git "stash" action stash
                         (and (current-prefix-arg) "--index"))
          (begin
            (magit-stash--apply-1 action stash)
            (magit-refresh))))

    (define (magit-stash--apply-1 action stash)
      (or
       (magit--run-git-stash action "--index" stash)
       ;; The stash's index could not be applied, so always keep the stash.
       (magit--run-git-stash "apply" stash)
       (let* ((range (format "%s^..%s" stash stash))
              (stashed (magit-git-items "diff" "-z" "--name-only" range "--"))
              (conflicts (sort (cl-union (magit-unstaged-files #t stashed)
                                         (magit-untracked-files #t stashed)
                                         ':test equal?)
                               ':lessp string<))
              (arg (if (or (not conflicts)
                           (memq 'stash-apply-3way (magit-no-confirm)))
                       "--3way"
                       (magit-read-char-case
                           (concat
                            "Could not apply stash because of unstaged changes.\n\n"
                            "To do a three-way merge, these files have to be staged\n"
                            (mapconcat (lambda (%) (format "  %s" %)) conflicts "\n")
                            "\n")
                           #f
                         (#\s (format
                               "\n[s] stage file%s and apply with \"git apply --3way\""
                               (if (length> conflicts 1) "s" ""))
                              "--3way")
                         (#\r "\n[r] apply with \"git apply --reject\"" "--reject")
                         (#\c "\n[c] cancel" #f)))))
         (when arg
           (when (and (equal? arg "--3way") conflicts)
             (magit-stage-1 #f conflicts))
           (with-temp-buffer
             (magit-git-insert "diff" range)
             (magit-run-git-with-input "apply" arg "-"))))))

    (define (magit--run-git-stash . args)
      (with-temp-buffer
        (let* ((exit (save-excursion
                       (with-environment-variables (("LC_ALL" "en_US.utf8"))
                         (magit-process-git #t "stash" args))))
               (buffer (current-buffer))
               (failed (looking-at "\\`error: ")))
          (with-current-buffer (magit-process-buffer #t)
            (magit-process-finish-section
             (magit-process-insert-section (default-directory) (magit-git-executable)
                                           (magit-process-git-arguments args)
                                           exit buffer)
             exit))
          ;; Emacs's three `pcase` clauses on `(list exit failed)`:
          ;; `(0 _)` no conflict, `(1 nil)` conflict installed, else no.
          (cond ((equal? exit 0) #t)
                ((and (equal? exit 1) (not failed)) #t)
                (else #f)))))

    (define-command (magit-stash-drop stash)
      "Remove a stash from the stash list.
When the region is active offer to drop all contained stashes."
      (interactive
        (list (if-let ((values (magit-region-values 'stash)))
                  (magit-confirm 'drop-stashes #f "Drop %d stashes" #f values)
                  (magit-read-stash "Drop stash"))))
      (dolist (stash (if (list? stash)
                         (nreverse stash)
                         (list stash)))
        (message "Deleted refs/%s (was %s)" stash
                 (magit-rev-parse "--short" stash))
        (magit-call-git "rev-parse" stash)
        (magit-call-git "stash" "drop" stash))
      (magit-refresh))

    (define-command (magit-stash-clear ref)
      "Remove all stashes saved in REF's reflog by deleting REF."
      (interactive
        (let ((ref (or (magit-section-value-if 'stashes) "refs/stash")))
          (magit-confirm 'drop-stashes
            (list "Drop all stashes in %s" ref))
          (list ref)))
      (magit-run-git "update-ref" "-d" ref))

    (define-command (magit-stash-branch stash branch)
      "Create and checkout a new BRANCH from an existing STASH.
The new branch starts at the commit that was current when the
stash was created.  If the stash applies cleanly, then drop it."
      (interactive (list (magit-read-stash "Branch stash")
                         (magit-read-string-ns "Branch name")))
      (magit-run-git "stash" "branch" branch stash))

    (define-command (magit-stash-branch-here stash branch)
      "Create and checkout a new BRANCH from an existing STASH.
Use the current branch or `HEAD' as the starting-point of BRANCH.
Then apply STASH, dropping it if it applies cleanly."
      (interactive (list (magit-read-stash "Branch stash")
                         (magit-read-string-ns "Branch name")))
      (let ((start-point (or (magit-get-current-branch) "HEAD")))
        (magit-call-git "checkout" "-b" branch start-point)
        (magit-branch-maybe-adjust-upstream branch start-point))
      (magit-stash-apply stash))

    (define-command (magit-stash-format-patch stash)
      "Create a patch from STASH."
      (interactive (list (magit-read-stash "Create patch from stash")))
      (with-temp-file (magit-rev-format "0001-%f.patch" stash)
        (magit-git-insert "stash" "show" "-p" stash))
      (magit-refresh))

    ;;----------------------------------------------------------------
    ;; Plumbing - `:424-487'.
    ;;----------------------------------------------------------------

    (define (magit-stash-save message index worktree untracked . rest)
      (let ((refresh (if (pair? rest) (car rest) #f))
            (keep (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
            (noerror (if (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)))
                         (car (cddr rest))
                         #f))
            (ref (if (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                          (pair? (cdddr rest)))
                     (car (cdddr rest))
                     #f)))
        (if (or (and index     (magit-staged-files #t))
                (and worktree  (magit-unstaged-files #t))
                (and untracked (magit-untracked-files (eq? untracked 'all))))
            (magit-with-toplevel
              (magit-stash-store message (or ref "refs/stash")
                                 (magit-stash-create message index worktree untracked))
              (if (eq? keep 'worktree)
                  (with-temp-buffer
                    (magit-git-insert "diff" "--cached" "--no-ext-diff")
                    (magit-run-git-with-input
                     "apply" "--reverse" "--cached" "--ignore-space-change" "-")
                    (magit-run-git-with-input
                     "apply" "--reverse" "--ignore-space-change" "-"))
                  (begin
                    (unless (eq? keep #t)
                      (if (eq? keep 'index)
                          (magit-call-git "checkout" "--" ".")
                          (magit-call-git "reset" "--hard" "HEAD" "--"))
                      (when untracked
                        (magit-call-git "clean" "--force" "-d"
                                        (and (eq? untracked 'all) "-x"))))))
              (when refresh
                (magit-refresh)))
            (unless noerror
              (user-error "No %s changes to save"
                          (cond ((not index)  "unstaged")
                                ((not worktree) "staged")
                                (else "local")))))))

    (define (magit-stash-store message ref rev)
      (magit-update-ref ref message rev))

    (define (magit-stash-create message index worktree untracked)
      (unless (magit-rev-parse "--verify" "HEAD")
        (error "You do not have the initial commit yet"))
      (call-with-buffer-local
       'default-directory (magit-toplevel)
       (lambda ()
         (parameterize ((magit-git-global-arguments
                         (nconc (list "-c" "commit.gpgsign=false")
                                (magit-git-global-arguments))))
           (let ((summary (magit-stash-summary))
                 (head "HEAD"))
             (when (and worktree (not index))
               (set! head (or (magit-commit-tree "pre-stash index" #f "HEAD")
                              (error "Cannot save the current index state"))))
             (or (begin
                   (set! index (magit-commit-tree
                                (concat "index on " summary) #f head))
                   index)
                 (error "Cannot save the current index state"))
             (and untracked
                  (begin
                    (set! untracked (magit-untracked-files (eq? untracked 'all)))
                    (set! untracked (magit-with-temp-index
                                        #f #f
                                      (or (and (magit-update-files untracked)
                                               (magit-commit-tree
                                                (concat "untracked files on " summary)))
                                          (error "Cannot save the untracked files"))))))
             (magit-with-temp-index index "-m"
               (when worktree
                 (or (magit-update-files (magit-git-items "diff" "-z" "--name-only" head))
                     (error "Cannot save the current worktree state")))
               (or (magit-commit-tree message #f head index untracked)
                   (error "Cannot save the current worktree state"))))))))

    (define (magit-stash-summary)
      (concat (or (magit-get-current-branch) "(no branch)")
              ": " (magit-rev-format "%h %s")))

    ;;----------------------------------------------------------------
    ;; Sections - `:489-540'.
    ;;----------------------------------------------------------------

    (defvar-keymap magit-stashes-section-map
      :doc "Keymap for `stashes' section."
      "<remap> <magit-delete-thing>" 'magit-stash-clear
      "<remap> <magit-visit-thing>"  'magit-stash-list
      "<2>" (magit-menu-item "Clear %t" 'magit-stash-clear)
      "<1>" (magit-menu-item "List %t"  'magit-stash-list))

    (defvar-keymap magit-stash-section-map
      :doc "Keymap for `stash' sections."
      "<remap> <magit-cherry-pick>"  'magit-stash-pop
      "<remap> <magit-cherry-apply>" 'magit-stash-apply
      "<remap> <magit-delete-thing>" 'magit-stash-drop
      "<remap> <magit-visit-thing>"  'magit-stash-show
      "<4>" (magit-menu-item "Pop %M"    'magit-stash-pop)
      "<3>" (magit-menu-item "Apply %M"  'magit-stash-apply)
      "<2>" (magit-menu-item "Delete %M" 'magit-stash-drop)
      "<1>" (magit-menu-item "Visit %v"  'magit-stash-show))

    ;; `magit-define-section-jumper` is not hygienic across a library
    ;; (magit-log.scm's note), so the jumper is written out.
    (define-command (magit-jump-to-stashes . args)
      "Jump to the section \"Stashes\".
With a prefix argument also expand it."
      (interactive "P")
      (let ((section (magit-get-section
                      (cons (cons 'stashes "refs/stash")
                            (magit-section-ident (magit-root-section))))))
        (if section
            (begin
              (goto-char (oref section start))
              (when (and (pair? args) (car args))
                (with-local-quit (magit-section-show section))
                (recenter 0)))
            (message "Section \"%s\" wasn't found" "Stashes"))))

    (define (magit-insert-stashes . rest)
      "Insert `stashes' section showing reflog for \"refs/stash\".
If optional REF is non-nil, show reflog for that instead.
If optional HEADING is non-nil, use that as section heading
instead of \"Stashes:\"."
      (let* ((ref (if (pair? rest) (car rest) "refs/stash"))
             (heading (if (and (pair? rest) (pair? (cdr rest)))
                          (cadr rest)
                          "Stashes:"))
             (verified (magit-rev-verify ref))
             (autostash (magit-rebase--get-state-lines "autostash")))
        (when (or autostash verified)
          (magit-insert-section (stashes ref)
            (magit-insert-heading heading)
            (when autostash
              (pcase-let ((`(,author ,date ,msg)
                           (split-string
                            (car (magit-git-lines
                                  "show" "-q" "--format=%aN%x00%at%x00%s"
                                  autostash))
                            "\x00")))
                (magit-insert-section (stash autostash)
                  (insert (propertize "AUTOSTASH" 'font-lock-face 'magit-hash))
                  (insert " " msg "\n")
                  (magit-log-format-margin autostash author date))))
            (if verified
                (magit-git-wash (apply-partially magit-log-wash-log 'stash)
                  "reflog" "--format=%gd%x0c%aN%x0c%at%x0c%gs" ref)
                (begin
                  (insert "\n")
                  (magit-make-margin-overlay)))))))

    ;;----------------------------------------------------------------
    ;; List Stashes - `:540-598'.
    ;;----------------------------------------------------------------

    (define-command (magit-stash-list)
      "List all stashes in a buffer."
      (interactive)
      (magit-stashes-setup-buffer))

    (define magit-stashes-mode-map (make-sparse-keymap))

    (define-derived-mode (magit-stashes-mode magit-reflog-mode "Magit Stashes"
                                             magit-stashes-mode-map
                                             magit-stashes-mode-hook)
      "Mode for looking at lists of stashes."
      :interactive #f
      :group 'magit-log
      (magit-hack-dir-local-variables))

    (define (magit-stashes-setup-buffer)
      (magit-setup-buffer 'magit-stashes-mode #f
        (magit-buffer-revision "refs/stash")))

    (define (magit-stashes-refresh-buffer)
      (magit-insert-section (stashesbuf)
        (magit-insert-heading #t
          (if (equal? (magit-buffer-revision) "refs/stash")
              "Stashes"
              (format "Stashes [%s]" (magit-buffer-revision))))
        (magit-git-wash (apply-partially magit-log-wash-log 'stash)
          "reflog" "--format=%gd%x0c%aN%x0c%at%x0c%gs"
          (magit-buffer-revision))))

    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-stashes-mode))
      (magit-buffer-revision))

    (define magit--update-stash-buffer #f)

    (define (magit-stashes-maybe-update-stash-buffer . _)
      "When moving in the stashes buffer, update the stash buffer.
If there is no stash buffer in the same frame, then do nothing.
See also info node `(magit)Section Movement'."
      (when (derived-mode-p 'magit-stashes-mode)
        (magit--maybe-update-stash-buffer)))

    (define (magit--maybe-update-stash-buffer)
      (when-let* ((stash  (magit-section-value-if 'stash))
                  (buffer (magit-get-mode-buffer 'magit-stash-mode #f #t)))
        (if magit--update-stash-buffer
            (set! magit--update-stash-buffer (list stash buffer))
            (begin
              (set! magit--update-stash-buffer (list stash buffer))
              (run-with-idle-timer
               magit-update-other-window-delay #f
               (let ((args (with-current-buffer buffer
                             (parameterize ((magit-direct-use-buffer-arguments
                                            'selected))
                               (magit-show-commit--arguments)))))
                 (lambda ()
                   (pcase-let ((`(,stash ,buf) magit--update-stash-buffer))
                     (set! magit--update-stash-buffer #f)
                     (when (buffer-live-p buf)
                       (parameterize ((*magit-display-buffer-noselect* #t))
                         (apply magit-stash-show stash args))))
                   (set! magit--update-stash-buffer #f))))))))

    ;;----------------------------------------------------------------
    ;; Show Stash - `:598-683'.
    ;;----------------------------------------------------------------

    (define-command (magit-stash-show stash . rest)
      "Show all diffs of a stash in a buffer."
      (interactive
        (cons (or (and (not (current-prefix-arg))
                       (magit-stash-at-point))
                  (magit-read-stash "Show stash"))
              (pcase-let ((`(,args ,files)
                           (magit-diff-arguments 'magit-stash-mode)))
                (list (delete "--stat" args) files))))
      (magit-stash-setup-buffer stash
                                (if (pair? rest) (car rest) #f)
                                (if (and (pair? rest) (pair? (cdr rest)))
                                    (cadr rest)
                                    #f)))

    (define magit-stash-mode-map (make-sparse-keymap))

    (define-derived-mode (magit-stash-mode magit-diff-mode "Magit Stash"
                                           magit-stash-mode-map
                                           magit-stash-mode-hook)
      "Mode for looking at individual stashes."
      :interactive #f
      :group 'magit-diff
      (magit-hack-dir-local-variables)
      (set!magit--imenu-group-types '(commit)))

    (put 'magit-stash-mode 'magit-diff-default-arguments
         '("--no-ext-diff"))

    (define (magit-stash-setup-buffer stash args files)
      (magit-setup-buffer 'magit-stash-mode #f
        (magit-buffer-revision stash)
        (magit-buffer-diff-range (format "%s^..%s" stash stash))
        (magit-buffer-diff-args args)
        (magit-buffer-diff-files files)))

    (define (magit-stash-refresh-buffer)
      (magit-set-header-line-format
       (concat (capitalize (magit-buffer-revision)) " "
               (propertize (magit-rev-format "%s" (magit-buffer-revision))
                           'font-lock-face
                           (list ':weight 'normal ':foreground
                                 (face-attribute 'default ':foreground)))))
      (set!magit-buffer-revision-oid
       (magit-commit-oid (magit-buffer-revision)))
      (magit-insert-section (stash)
        (magit-run-section-hook 'magit-stash-sections-hook)))

    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-stash-mode))
      (magit-buffer-revision))

    (define (magit-stash-insert-section rev range message . files-arg)
      (magit-insert-section (commit rev)
        (magit-insert-heading message)
        (magit--insert-diff #f
          "diff" range "-p" "--no-prefix" (magit-buffer-diff-args)
          "--" (or (if (pair? files-arg) (car files-arg) #f)
                   (magit-buffer-diff-files)))))

    (define (magit-insert-stash-notes)
      "Insert section showing notes for a stash.
This shows the notes for stash@{N} but not for the other commits
that make up the stash."
      (magit-insert-section (note)
        (magit-insert-heading #t "Notes")
        (magit-git-insert "notes" "show" (magit-buffer-revision))
        (magit-cancel-section 'if-empty)
        (insert "\n")))

    (define (magit-insert-stash-index)
      "Insert section showing staged changes of the stash."
      (magit-stash-insert-section
       (format "%s^2" (magit-buffer-revision))
       (format "%s^..%s^2" (magit-buffer-revision) (magit-buffer-revision))
       "Staged"))

    (define (magit-insert-stash-worktree)
      "Insert section showing unstaged changes of the stash."
      (magit-stash-insert-section
       (magit-buffer-revision)
       (format "%s^2..%s" (magit-buffer-revision) (magit-buffer-revision))
       "Unstaged"))

    (define (magit-insert-stash-untracked)
      "Insert section showing the untracked files commit of the stash."
      (let ((stash (magit-buffer-revision))
            (rev (concat (magit-buffer-revision) "^3")))
        (when (magit-rev-verify rev)
          (magit-stash-insert-section (format "%s^3" stash)
                                      (format "%s^..%s^3" stash stash)
                                      "Untracked files"
                                      (magit-git-items "ls-tree" "-z" "--name-only"
                                                       "-r" "--full-tree" rev)))))

    (magit-stash-sections-hook
     (list magit-insert-stash-notes
           magit-insert-stash-worktree
           magit-insert-stash-index
           magit-insert-stash-untracked))
    (magit-register-section-hook! 'magit-stash-sections-hook
                                  magit-stash-sections-hook)
    (register-magit-mode-function! 'magit-stashes-mode magit-stashes-mode)
    (register-magit-mode-function! 'magit-stash-mode magit-stash-mode)
    (register-magit-refresh-buffer! 'magit-stashes-mode
                                    magit-stashes-refresh-buffer)
    (register-magit-refresh-buffer! 'magit-stash-mode
                                    magit-stash-refresh-buffer)
    ;; The seams this library fills.
    (*magit-stash-show-function* magit-stash-show)
    (register-magit-setup-buffer! 'magit-stash-mode magit-stash-setup-buffer)
    (register-magit-setup-buffer! 'magit-stashes-mode
                                  magit-stashes-setup-buffer)

    ;; The transient half of `magit-define-section-jumper'
    ;; (`magit-stash.el:509'): the body is written out above.
    (magit--register-section-jumper!
     magit-jump-to-stashes "Stashes" 'stashes "refs/stash"
     magit-insert-stashes)

    ))
