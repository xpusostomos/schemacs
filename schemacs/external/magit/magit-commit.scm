(define-library (schemacs external magit magit-commit)
  ;; GNU Magit's `lisp/magit-commit.el' (Magit 4.7.2), ported whole:
  ;; the options, the commit prefix and its arguments, the create/edit/
  ;; reshelve/spread commands, the pending-diff machinery and the
  ;; post-commit hook.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **`this-command` is a procedure here**, where Emacs has its symbol.
  ;; The Magit code that *sets* it to a symbol (`magit-commit-create`,
  ;; `magit-commit-assert`) stores the symbol in `*this-command*` for
  ;; the dynamic extent of the command, and every comparison goes
  ;; through `%cmd-sym`, which answers a symbol for either shape.
  ;;
  ;; **Placement**: the in-file helpers come before the commands that
  ;; call them (the C defines `magit-commit-assert`,
  ;; `magit-commit-amend-assert` and `magit-commit-squash-internal`
  ;; after their callers).
  ;;
  ;; **Seams**: `with-editor-finish` is with-editor's, `server-switch-
  ;; hook` is server's; `magit-commit--reset-command`'s callers are in
  ;; magit-mode, which imports it.
  (export magit-commit-ask-to-stage *magit-commit-ask-to-stage*
          magit-commit-show-diff *magit-commit-show-diff*
          magit-commit-extend-override-date
          *magit-commit-extend-override-date*
          magit-commit-reword-override-date
          *magit-commit-reword-override-date*
          magit-commit-squash-confirm *magit-commit-squash-confirm*
          magit-commit-diff-inhibit-same-window
          *magit-commit-diff-inhibit-same-window*
          magit-common-git-post-commit-functions
          set!magit-common-git-post-commit-functions
          magit-commit magit-commit-arguments magit-commit:--date
          magit-commit:--reuse-message magit-commit:--reedit-message
          magit-read-reuse-message
          magit-commit-create magit-commit-extend magit-commit-amend
          magit-commit-reword magit-commit-fixup magit-commit-squash
          magit-commit-alter magit-commit-augment magit-commit-revise
          magit-commit-instant-fixup magit-commit-instant-squash
          magit-commit-squash-internal magit-commit-amend-assert
          magit-commit-assert magit-commit-reshelve
          magit--reshelve-history
          magit-commit-absorb-modules magit-commit-absorb
          magit-commit-autofixup magit-autofixup:--context
          magit-autofixup:--strict
          magit-commit-diff magit-commit-diff--args
          magit-commit-diff--show magit-commit--reset-command
          magit-commit-message-buffer magit-commit-add-log
          magit-commit-add-log-insert magit-commit-add-log-insert-function
          magit-post-commit-hook *magit-post-commit-hook*
          magit-post-commit-hook-commands magit-run-post-commit-hook)

  (import
    (scheme base)
    (only (guile) make-parameter format)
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
    (only (schemacs custom) defgroup define-custom)
    (only (schemacs hook-table) register-hook!)
    (only (schemacs core cl-lib) cl-pushnew)
    (only (schemacs core subr-x) string-pad)
    (only (schemacs core syntax-macros) prog1 dolist)
    (only (schemacs subr) user-error string-prefix-p string-suffix-p
          add-hook remove-hook run-hooks kbd)
    (only (schemacs fns) mapcar concat delete nconc string-search)
    (only (schemacs editfns) insert point point-min point-max goto-char
          save-restriction narrow-to-region with-demoted-errors
          pos-bol pos-eol format message save-excursion forward-line
          buffer-substring-no-properties propertize region-beginning
          region-end)
    (only (schemacs simple) atomic-change-group *this-command* *last-command*)
    (only (schemacs cmds) backward-char)
    (only (schemacs undo) undo-boundary)
    (only (schemacs search) string-match re-search-forward
          re-search-backward looking-at looking-back match-end
          match-string match-string-no-properties)
    (only (schemacs buffer) current-buffer buffer-local-value
          set-buffer-local-value! with-current-buffer major-mode
          buffer-list *inhibit-read-only* buffer-modified-p)
    (only (schemacs files) expand-file-name file-exists-p
          find-file-visit-truename insert-file-contents y-or-n-p)
    (only (schemacs keyboard) sit-for recursive-edit exit-recursive-edit)
    (only (schemacs command) define-command current-prefix-arg
          command-record-of command-name called-interactively?)
    (only (schemacs transient) transient-define-prefix
          transient-define-argument transient-args transient-read-date
          transient-read-number-N0 transient-read-number-N+
          transient-setup transient-augment-suffix transient-arg-value)
    (only (schemacs minibuffer) read-string completing-read read-number
          make<history> history-entries set!history-entries)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs core seq) seq-remove seq-find)
    (only (schemacs window) current-window-configuration
          set-window-configuration)
    (only (schemacs env) with-environment-variables)
    (only (schemacs data) string-to-number)
    (only (schemacs server) server-switch-hook)
    (only (schemacs vc add-log) add-log-current-defun)
    (only (schemacs external with-editor with-editor)
          with-editor-finish with-editor-mode
          with-editor-filter-visit-hook set!with-editor-filter-visit-hook
          with-editor-server-window-alist
          set!with-editor-server-window-alist)
    (only (schemacs external magit magit)
          magit:--gpg-sign magit:--signoff)
    (only (schemacs external magit magit-base)
          magit-completing-read magit-confirm
          magit-file-line magit-file-lines magit--with-temp-position
          magit-read-char-case)
    (only (schemacs external magit magit-git)
          magit-toplevel magit-gitdir magit-get-current-branch
          magit-rev-ancestor-p magit-rev-verify magit-rev-format
          magit-rev-abbrev magit-rev-author-p magit-list-refnames
          magit-list-publishing-branches magit-anything-staged-p
          magit-anything-unstaged-p magit-anything-unmerged-p
          magit-anything-modified-p magit-get-upstream-branch
          magit-merge-base magit-commit-at-point magit-read-branch-or-commit
          magit-commit-p magit-with-editor magit-with-toplevel
          magit-list-modified-modules magit-git-string magit-git
          magit-git-executable-find magit-file-relative-name)
    (only (schemacs external magit magit-process)
          magit-run-git-with-editor magit-run-git-async magit-call-git
          magit-run-git magit-run-git-sequencer magit-this-process
          magit-process-sentinel)
    (only (schemacs external magit magit-mode)
          magit-refresh magit-get-mode-buffer magit-mode-bury-buffer
          magit-repository-local-get magit-repository-local-set
          magit-repository-local-delete magit-hack-dir-local-variables
          *magit-display-buffer-noselect* *magit-inhibit-save-previous-winconf*)
    (only (schemacs external magit magit-section)
          magit-section-match magit-current-section magit-root-section
          magit-region-values)
    (only (schemacs external magit magit-diff)
          magit-diff-staged magit-diff-unstaged magit-diff-setup-buffer
          magit-diff-arguments magit-diff-visit-file--noselect
          magit-diff-while-committing)
    (only (schemacs external magit magit-log)
          magit-log-select)
    (only (schemacs external magit magit-sequence)
          magit-rebase-interactive-assert magit-rebase-interactive-1
          magit-rebase-in-progress-p)
    (only (schemacs external magit git-rebase)
          git-rebase-current-line)
    (only (schemacs external magit git-commit)
          git-commit-mode git-commit-mode-variable
          git-commit-filename-regexp
          git-commit--goto-insert-position git-commit--trailer-regexp)
    (only (schemacs window) *display-buffer-overriding-action*
          switch-to-buffer unrecord-window-buffer))

  (begin

    (define (%opt rest n)
      (let loop ((l rest) (i 0))
        (cond ((null? l) #f) ((= i n) (car l)) (else (loop (cdr l) (+ i 1))))))

    (define (%nil? x) (or (not x) (null? x)))

    (define (%match-str n) (match-string-no-properties n))

    (define (%cmd-sym c)
      ;; `this-command`/`last-command` are procedures here; Magit's
      ;; comparisons are against symbols, so both shapes resolve.
      (cond ((symbol? c) c)
            ((procedure? c)
             (let ((r (command-record-of c)))
               (and r (string->symbol (command-name r)))))
            (else #f)))

    ;;----------------------------------------------------------------
    ;; Options (`magit-commit.el:38-105')
    ;;----------------------------------------------------------------

    (defgroup magit-commit ()
      "Create commits.")

    (define-custom *magit-commit-ask-to-stage* 'verbose
      "Whether to ask to stage everything when committing and nothing is staged."
      :type '(choice (const :tag "Ask" t) (const :tag "Ask showing diff" verbose)
                     (const :tag "Stage without confirmation" stage)
                     (const :tag "Don't ask" nil))
      :group 'magit-commands)

    (define-custom *magit-commit-show-diff* #t
      "Whether the relevant diff is automatically shown when committing."
      :type 'boolean
      :group 'magit-commands)

    (define-custom *magit-commit-extend-override-date* #t
      "Whether using `magit-commit-extend' changes the committer date."
      :type 'boolean
      :group 'magit-commands)

    (define-custom *magit-commit-reword-override-date* #t
      "Whether using `magit-commit-reword' changes the committer date."
      :type 'boolean
      :group 'magit-commands)

    (define-custom *magit-commit-squash-confirm* #t
      "Whether the commit targeted by squash and fixup has to be confirmed.
When non-nil then the commit at point (if any) is used as default
choice, otherwise it has to be confirmed.  This option only
affects `magit-commit-squash' and `magit-commit-fixup'.  The
\"instant\" variants always require confirmation because making
an error while using those is harder to recover from."
      :type 'boolean
      :group 'magit-commands)

    (define-custom *magit-commit-diff-inhibit-same-window* #f
      "Whether to inhibit use of same window when showing diff while committing.

When writing a commit, then a diff of the changes to be committed
is automatically shown.  The idea is that the diff is shown in a
different window of the same frame and for most users that just
works.  In other words most users can completely ignore this
option because its value doesn't make a difference for them."
      :type 'boolean
      :group 'magit-commands)

    ;; Emacs's unstarred names alias the parameters.
    (define magit-commit-ask-to-stage *magit-commit-ask-to-stage*)
    (define magit-commit-show-diff *magit-commit-show-diff*)
    (define magit-commit-extend-override-date
      *magit-commit-extend-override-date*)
    (define magit-commit-reword-override-date
      *magit-commit-reword-override-date*)
    (define magit-commit-squash-confirm *magit-commit-squash-confirm*)
    (define magit-commit-diff-inhibit-same-window
      *magit-commit-diff-inhibit-same-window*)

    (define magit-common-git-post-commit-functions '())
    (define (set!magit-common-git-post-commit-functions value)
      ;; The setter magit-wip's mode needs: a cross-library write to a
      ;; plain list (Emacs's `add-hook' on a defvar).
      (set! magit-common-git-post-commit-functions value))
    ;; The Git hook script names this hook by *string* (githooks/config),
    ;; so it is indexed for the name lookup Magit's githook runner needs.
    (register-hook! 'magit-common-git-post-commit-functions
                    (lambda (symbol) magit-common-git-post-commit-functions)
                    (lambda (symbol value)
                      (set!magit-common-git-post-commit-functions value)))

    ;;----------------------------------------------------------------
    ;; Helpers (`magit-commit.el:439-490', `:490-521', `:536-560'),
    ;; moved up - see the header
    ;;----------------------------------------------------------------

    (define (magit-commit-amend-assert . rest)
      (let ((commit (and (pair? rest) (car rest))))
        (let ((branches (magit-list-publishing-branches commit)))
          (when (pair? branches)
            (let ((m1 "This commit has already been published to ")
                  (m2 ".\nDo you really want to modify it"))
              (magit-confirm 'amend-published
                             (concat m1 "%s" m2)
                             (concat m1 "%d public branches" m2)
                             #f branches))))))

    (define (magit-commit-assert args . rest)
      (let ((nopatch (and (pair? rest) (car rest)))
            (strict (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (cond
         (nopatch (or args (list "--")))
         ;; ARGS is Emacs's nil when the caller passed none, and a nil
         ;; list is `'()`/#f here - `member` must not receive it. (Emacs's
         ;; `(member x nil)` is nil; Guile's raises "expecting pair".) The
         ;; ask-to-stage path below is where it showed: `c c` with nothing
         ;; staged died here before the question was even asked.
         ((or (magit-anything-staged-p)
              (and (magit-anything-unstaged-p)
                   ;; ^ Everything of nothing is still nothing.
                   (member "--all" (or args '())))
              (and (not strict)
                   ;; ^ For amend variants that don't make sense
                   ;; otherwise.
                   (or (member "--amend" (or args '()))
                       (member "--allow-empty" (or args '()))
                       (member "--reset-author" (or args '()))
                       (member "--signoff" (or args '()))
                       (transient-arg-value "--author=" args)
                       (transient-arg-value "--date=" args))))
          (or args (list "--")))
         ((and (magit-rebase-in-progress-p)
               (not (magit-anything-unstaged-p))
               (y-or-n-p "Nothing staged.  Continue in-progress rebase? "))
          (*this-command* 'magit-rebase-continue)
          (magit-run-git-sequencer "rebase" "--continue")
          #f)
         ((file-exists-p (expand-file-name "MERGE_MSG" (magit-gitdir)))
          (cond ((magit-anything-unmerged-p)
                 (user-error "Unresolved conflicts"))
                ((and (magit-anything-unstaged-p)
                      (not (y-or-n-p
                            "Proceed with merge despite unstaged changes? ")))
                 (user-error "Abort"))
                ((or args (list "--")))))
         ((not (magit-anything-unstaged-p))
          (user-error "Nothing staged (or unstaged)"))
         ;; The C's clause condition is the *option* itself: with it
         ;; off there is no asking and the next `t' arm errors.  (The
         ;; bodies below are the intent of Emacs 4.7.2's
         ;; `(magit-commit-ask-to-stage DIFF STAGE)', a call to a name
         ;; that is only the defcustom - void-function there - as
         ;; recorded in DEPARTURES.md.)
         ((not (eq? (*magit-commit-ask-to-stage*) #f))
          (let ((verbose (eq? (*magit-commit-ask-to-stage*) 'verbose)))
            (when verbose
              (apply magit-diff-unstaged (magit-diff-arguments)))
            (prog1
                (when (or (eq? (*magit-commit-ask-to-stage*) 'stage)
                          (y-or-n-p
                           "Nothing staged.  Commit all uncommitted changes? "))
                  (*this-command* 'magit-commit--all)
                  (cons "--all" (or args (list "--"))))
              (when (and verbose (derived-mode-p 'magit-diff-mode))
                (magit-mode-bury-buffer #f)))))
         (else
          (user-error "Nothing staged")))))

    (define (magit-commit-squash-internal option commit args nopatch edit rebase
                                          . rest)
      (let ((confirmed (and (pair? rest) (car rest))))
        (let ((a (magit-commit-assert args nopatch (not edit))))
          (when a
            (set! args a)
            (when (and commit rebase
                       (not (magit-rev-ancestor-p commit "HEAD")))
              (set! rebase
                    (magit-read-char-case
                     (format "%s isn't an ancestor of HEAD.  " commit) #f
                     (#\c "[c]reate without rebasing" (begin (set! rebase #f) #t))
                     (#\s "[s]elect other" (begin (set! commit #f) #t))
                     (#\a "[a]bort" (user-error "Quit")))))
            (when commit
              (set! commit (magit-rebase-interactive-assert commit #t)))
            (if (and commit
                     (or confirmed
                         (not (or rebase
                                  (current-prefix-arg)
                                  (*magit-commit-squash-confirm*)))))
                (begin
                  (parameterize ((*magit-commit-show-diff* #f))
                    (set! args (cons (concat option commit) args))
                    (set! args (cons (if edit "--edit" "--no-edit") args))
                    (if rebase
                        (magit-with-editor
                         (magit-call-git
                          "commit" "--no-gpg-sign"
                          (seq-remove (lambda (a)
                                        (string-prefix-p "--gpg-sign=" a))
                                      args)))
                        (magit-run-git-with-editor "commit" args))
                    #t))
                (let ((winconf (and (*magit-commit-show-diff*)
                                    (current-window-configuration))))
                  (magit-log-select
                   (lambda (commit)
                     (when (and (magit-commit-squash-internal
                                 option commit args nopatch edit rebase #t)
                                rebase)
                       (magit-commit-amend-assert commit)
                       (magit-rebase-interactive-1
                        commit
                        (list "--autosquash" "--autostash" "--keep-empty")
                        "" "true" #f #t))
                     (when winconf
                       (set-window-configuration winconf)))
                   (format "Type %%p on a commit to %s into it,"
                           (substring option 2))
                   #f #f #f commit)
                  (when (and (*magit-commit-show-diff*) (not nopatch))
                    (parameterize ((*magit-display-buffer-noselect* #t))
                      (apply magit-diff-staged #f (magit-diff-arguments))))))))))

    (define-command (magit-commit-create . rest)
      "Create a new commit."
      (interactive (list (magit-commit-arguments)))
      (let ((args (and (pair? rest) (car rest))))
        (cond ((member "--all" args)
               (*this-command* 'magit-commit--all))
              ((member "--allow-empty" args)
               (*this-command* 'magit-commit--allow-empty)))
        (let ((a (magit-commit-assert args)))
          (when a
            (set! args a)
            (let ((default-directory (magit-toplevel)))
              (magit-run-git-with-editor "commit" args))))))

    ;;----------------------------------------------------------------
    ;; Prefix and arguments (`magit-commit.el:113-207')
    ;;----------------------------------------------------------------

    (define-command (magit-commit-editmsg)
      "Placeholder." (interactive '()) #f)

    (define (magit-commit-arguments)
      (transient-args 'magit-commit))

    (define (magit-read-reuse-message prompt . rest)
      (let ((default (and (pair? rest) (car rest)))
            (history (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if (current-prefix-arg)
            (let ((rev #f))
              (magit-log-select
               (lambda (r) (set! rev r) (exit-recursive-edit))
               "Type %p on a commit to reuse its message")
              (recursive-edit)
              rev)
            (magit-completing-read prompt (magit-list-refnames)
                                   #f #f #f history
                                   (or default
                                       (magit-commit-at-point)
                                       (and (magit-rev-verify "ORIG_HEAD")
                                            "ORIG_HEAD"))))))


    (transient-define-argument magit-commit:--date ()
      :description "Override the author date"
      :class 'transient-option
      :shortarg "-D"
      :argument "--date="
      :reader transient-read-date)

    (transient-define-argument magit-commit:--reuse-message ()
      :description "Reuse commit message"
      :class 'transient-option
      :shortarg "-C"
      :argument "--reuse-message="
      :reader magit-read-reuse-message
      :history-key 'magit-revision-history)

    (transient-define-argument magit-commit:--reedit-message ()
      :description "Reedit commit message"
      :class 'transient-option
      :shortarg "-c"
      :argument "--reedit-message="
      :reader magit-read-reuse-message
      :history-key 'magit-revision-history)

    (transient-define-prefix magit-commit ()
      "Create a new commit or replace an existing commit."
      :info-manual "(magit)Initiating a Commit"
      :man-page "git-commit"
      :value '("--verbose")
      #("Arguments"
        ("-a" "Stage all modified and deleted files"   ("-a" "--all"))
        ("-e" "Allow empty commit"                     "--allow-empty")
        ("-v" "Show diff of changes to be committed"   ("-v" "--verbose"))
        ("-n" "Disable hooks"                          ("-n" "--no-verify"))
        ("-R" "Claim authorship and reset author date" "--reset-author")
        (magit:--author :description "Override the author")
        (magit-commit:--date :level 7)
        (magit:--gpg-sign :level 5)
        (magit:--signoff)
        (magit-commit:--reuse-message)
        (magit-commit:--reedit-message))
      #(#("Create"
          ("c" "Commit"         magit-commit-create))
        #("Edit HEAD"
          ("e" "Extend"         magit-commit-extend)
          ""
          ("a" "Amend"          magit-commit-amend)
          ""
          ("w" "Reword"         magit-commit-reword)
          ("d" "Reshelve"       magit-commit-reshelve :level 0))
        #("Edit"
          ("f" "Fixup"          magit-commit-fixup)
          ("s" "Squash"         magit-commit-squash)
          ("A" "Alter"          magit-commit-alter)
          ("n" "Augment"        magit-commit-augment)
          ("W" "Revise"         magit-commit-revise))
        #("Edit and rebase"
          ("F" "Instant fixup"  magit-commit-instant-fixup)
          ("S" "Instant squash" magit-commit-instant-squash)
          ""
          ""
          ("R" "Reword past"    magit-rebase-reword-commit :level 0))
        #("Spread across commits"
          ("x" "Modified files"  magit-commit-autofixup :level 6)
          ("X" "Updated modules" magit-commit-absorb-modules :level 6)))
      (interactive)
      (let ((buffer (magit-commit-message-buffer)))
        (if buffer
            (switch-to-buffer buffer)
            (transient-setup 'magit-commit))))

    ;;----------------------------------------------------------------
    ;; Edit HEAD (`magit-commit.el:219-268')
    ;;----------------------------------------------------------------

    (define-command (magit-commit-extend . rest)
      "Amend staged changes to the last commit, without editing its message.

With a prefix argument do not update the committer date; without an
argument update it.  The option `magit-commit-extend-override-date'
can be used to inverse the meaning of the prefix argument.  Called
non-interactively, the optional OVERRIDE-DATE argument controls this
behavior, and the option is of no relevance."
      (interactive (list (magit-commit-arguments)
                         (if (current-prefix-arg)
                             (not (*magit-commit-extend-override-date*))
                             (*magit-commit-extend-override-date*))))
      (let ((args (and (pair? rest) (car rest)))
            (override-date (and (pair? rest) (pair? (cdr rest))
                                (cadr rest))))
        (let ((a (magit-commit-assert args)))
          (when a
            (set! args a)
            (magit-commit-amend-assert)
            (if override-date
                (magit-run-git-with-editor "commit" "--amend" "--no-edit" args)
                (with-environment-variables
                    (("GIT_COMMITTER_DATE" (magit-rev-format "%cD")))
                  (magit-run-git-with-editor "commit" "--amend" "--no-edit"
                                             args)))))))

    (define-command (magit-commit-amend . rest)
      "Amend staged changes (if any) to the last commit, and edit its message."
      (interactive (list (magit-commit-arguments)))
      (let ((args (and (pair? rest) (car rest))))
        (magit-commit-amend-assert)
        (magit-run-git-with-editor "commit" "--amend" args)))

    (define-command (magit-commit-reword . rest)
      "Reword the message of the last commit, without amending its tree.

With a prefix argument do not update the committer date; without an
argument update it.  The option `magit-commit-reword-override-date'
can be used to inverse the meaning of the prefix argument.  Called
non-interactively, the optional OVERRIDE-DATE argument controls this
behavior, and the option is of no relevance."
      (interactive (list (magit-commit-arguments)
                         (if (current-prefix-arg)
                             (not (*magit-commit-reword-override-date*))
                             (*magit-commit-reword-override-date*))))
      (let ((args (and (pair? rest) (car rest)))
            (override-date (and (pair? rest) (pair? (cdr rest))
                                (cadr rest))))
        (magit-commit-amend-assert)
        (cl-pushnew "--allow-empty" args ':test equal?)
        (if override-date
            (magit-run-git-with-editor "commit" "--amend" "--only" args)
            (with-environment-variables
                (("GIT_COMMITTER_DATE" (magit-rev-format "%cD")))
              (magit-run-git-with-editor "commit" "--amend" "--only" args)))))

    ;;----------------------------------------------------------------
    ;; Edit (`magit-commit.el:270-350')
    ;;----------------------------------------------------------------

    (define-command (magit-commit-fixup . rest)
      "Create a fixup commit, leaving the original commit message untouched.

If there is a reachable commit at point, target that.  Otherwise prompt
for a commit.  If `magit-commit-squash-confirm' is non-nil, always make
the user explicitly select a commit, in a buffer dedicated to that task.

During a later rebase, when this commit gets squashed into its targeted
commit, the original message of the targeted commit is used as-is.

In other words, call \"git commit --fixup=COMMIT --no-edit\"."
      (interactive (list (magit-commit-at-point)
                         (magit-commit-arguments)))
      (magit-commit-squash-internal "--fixup=" (and (pair? rest) (car rest))
                                    (and (pair? rest) (pair? (cdr rest))
                                         (cadr rest))
                                    #f #f #f))

    (define-command (magit-commit-squash . rest)
      "Create a squash commit, without the user authoring a commit message.

If there is a reachable commit at point, target that.  Otherwise prompt
for a commit.  If `magit-commit-squash-confirm' is non-nil, always make
the user explicitly select a commit, in a buffer dedicated to that task.

During a later rebase, when this commit gets squashed into its targeted
commit, the user is given a chance to edit the original message to take
the changes from the squash commit into account.

In other words, call \"git commit --squash=COMMIT --no-edit\"."
      (interactive (list (magit-commit-at-point)
                         (magit-commit-arguments)))
      (magit-commit-squash-internal "--squash=" (and (pair? rest) (car rest))
                                    (and (pair? rest) (pair? (cdr rest))
                                         (cadr rest))
                                    #f #f #f))

    (define-command (magit-commit-alter . rest)
      "Create a squash commit, authoring the final commit message now.

If there is a reachable commit at point, target that.  Otherwise prompt
for a commit.  If `magit-commit-squash-confirm' is non-nil, always make
the user explicitly select a commit, in a buffer dedicated to that task.

During a later rebase, when this commit gets squashed into its targeted
commit, the original message of the targeted commit is replaced with the
message of this commit, without the user automatically being given a
chance to edit again.

In other words, call \"git commit --fixup=amend:COMMIT --edit\"."
      (interactive (list (magit-commit-at-point)
                         (magit-commit-arguments)))
      (magit-commit-squash-internal "--fixup=amend:"
                                    (and (pair? rest) (car rest))
                                    (and (pair? rest) (pair? (cdr rest))
                                         (cadr rest))
                                    #f 'edit #f))

    (define-command (magit-commit-augment . rest)
      "Create a squash commit, authoring a new temporary commit message.

If there is a reachable commit at point, target that.  Otherwise prompt
for a commit.  If `magit-commit-squash-confirm' is non-nil, always make
the user explicitly select a commit, in a buffer dedicated to that task.

During a later rebase, when this commit gets squashed into its targeted
commit, the user is asked to write a final commit message, in a buffer
that starts out containing both the original commit message, as well as
the temporary commit message of the squash commit.

In other words, call \"git commit --squash=COMMIT --edit\"."
      (interactive (list (magit-commit-at-point)
                         (magit-commit-arguments)))
      (magit-commit-squash-internal "--squash=" (and (pair? rest) (car rest))
                                    (and (pair? rest) (pair? (cdr rest))
                                         (cadr rest))
                                    #f 'edit #f))

    (define-command (magit-commit-revise . rest)
      "Reword the message of an existing commit, without editing its tree.

If there is a reachable commit at point, target that.  Otherwise prompt
for a commit.  If `magit-commit-squash-confirm' is non-nil, always make
the user explicitly select a commit, in a buffer dedicated to that task.

During a later rebase, when this commit gets squashed into its targeted
commit, a combined commit is created which uses the message of the fixup
commit and the tree of the targeted commit.

In other words, call \"git commit --fixup=reword:COMMIT --edit\"."
      (interactive (list (magit-commit-at-point)
                         (magit-commit-arguments)))
      (magit-commit-squash-internal "--fixup=reword:"
                                    (and (pair? rest) (car rest))
                                    (and (pair? rest) (pair? (cdr rest))
                                         (cadr rest))
                                    'nopatch 'edit #f))

    (define-command (magit-commit-instant-fixup . rest)
      "Create a fixup commit, and immediately combine it with its target.

If there is a reachable commit at point, target that.  Otherwise prompt
for a commit.  If `magit-commit-squash-confirm' is non-nil, always make
the user explicitly select a commit, in a buffer dedicated to that task.

Leave the original commit message of the targeted commit untouched.

Like `magit-commit-fixup' but also run a \"--autofixup\" rebase."
      (interactive (list (magit-commit-at-point)
                         (magit-commit-arguments)))
      (magit-commit-squash-internal "--fixup=" (and (pair? rest) (car rest))
                                    (and (pair? rest) (pair? (cdr rest))
                                         (cadr rest))
                                    #f #f 'rebase))

    (define-command (magit-commit-instant-squash . rest)
      "Create a squash commit, and immediately combine it with its target.

If there is a reachable commit at point, target that.  Otherwise prompt
for a commit.  If `magit-commit-squash-confirm' is non-nil, always make
the user explicitly select a commit, in a buffer dedicated to that task.

Turing the rebase phase, when the two commits are being squashed, ask
the user to author the final commit message, based on the original
message of the targeted commit.

Like `magit-commit-squash' but also run a \"--autofixup\" rebase."
      (interactive (list (magit-commit-at-point)
                         (magit-commit-arguments)))
      (magit-commit-squash-internal "--squash=" (and (pair? rest) (car rest))
                                    (and (pair? rest) (pair? (cdr rest))
                                         (cadr rest))
                                    #f #f 'rebase))

    ;;----------------------------------------------------------------
    ;; Reshelve (`magit-commit.el:487-521')
    ;;----------------------------------------------------------------

    (define magit--reshelve-history (make<history> '()))

    (define-command (magit-commit-reshelve date update-author . rest)
      "Change committer (and possibly author) date of the last commit.

The current time is used as the initial minibuffer input and the
original author or committer date is available as the previous
history element.

Both the author and the committer dates are changed, unless one
of the following is true, in which case only the committer date
is updated:
- You are not the author of the commit that is being reshelved.
- The command was invoked with a prefix argument.
- Non-interactively if UPDATE-AUTHOR is nil."
      (interactive
       (let ((update-author (and (magit-rev-author-p "HEAD")
                                 (not (current-prefix-arg)))))
         (set!history-entries
          magit--reshelve-history
          (cons (magit-rev-format (if update-author "%ad" "%cd") "HEAD"
                                  (concat "--date=format:%F %T %z"))
                (history-entries magit--reshelve-history)))
         (list (read-string (if update-author
                                "Change author and committer dates to: "
                                "Change committer date to: ")
                            (cons (format-time-string "%F %T %z") 17)
                            magit--reshelve-history)
               update-author
               (magit-commit-arguments))))
      (with-environment-variables (("GIT_COMMITTER_DATE" date))
        (magit-run-git "commit" "--amend" "--no-edit"
                       (and update-author (concat "--date=" date))
                       (and (pair? rest) (car rest)))))

    ;;----------------------------------------------------------------
    ;; Spread (`magit-commit.el:525-680')
    ;;----------------------------------------------------------------

    (define-command (magit-commit-absorb-modules phase commit)
      "Spread modified modules across recent commits."
      (interactive (list 'select (magit-get-upstream-branch)))
      (let ((modules (magit-list-modified-modules)))
        (unless (pair? modules)
          (user-error "There are no modified modules that could be absorbed"))
        (when commit
          (set! commit (magit-rebase-interactive-assert commit #t)))
        (cond ((and commit (eq? phase 'run))
               (dolist (module modules)
                 (let ((msg (magit-git-string
                             "log" "-1" "--format=%s"
                             (concat commit "..") "--" module)))
                   (when msg
                     (magit-git "commit" "-m" (concat "fixup! " msg)
                                "--only" "--" module))))
               (magit-refresh)
               #t)
              ((magit-log-select
                (lambda (commit)
                  (magit-commit-absorb-modules 'run commit))
                #f #f #f #f commit)))))

    (transient-define-argument magit-autofixup:--context ()
      :description "Diff context lines"
      :class 'transient-option
      :shortarg "-c"
      :argument "--context="
      :reader transient-read-number-N0)

    (transient-define-argument magit-autofixup:--strict ()
      :description "Strictness"
      :class 'transient-option
      :shortarg "-s"
      :argument "--strict="
      :reader transient-read-number-N0)

    (transient-define-prefix magit-commit-absorb (phase commit args)
      "Spread staged changes across recent commits."
      :value '("-v")
      #("Arguments"
        ("-f" "Skip safety checks" ("-f" "--force"))
        ("-v" "Increase verbosity" ("-v" "--verbose")))
      #("Actions"
        ("x"  "Absorb" magit-commit-absorb))
      (interactive (if (current-prefix-arg)
                       (list 'transient #f #f)
                       (list 'select
                             (let ((up (magit-get-upstream-branch)))
                               (and up (magit-merge-base up "HEAD")))
                             (transient-args 'magit-commit-absorb))))
      (if (eq? phase 'transient)
          (transient-setup 'magit-commit-absorb)
          (begin
            (unless (magit-git-executable-find "git-absorb")
              (user-error "This command requires the git-absorb executable, which %s"
                          "is available from https://github.com/tummychow/git-absorb"))
            (unless (magit-anything-staged-p)
              (if (magit-anything-unstaged-p)
                  (if (y-or-n-p "Nothing staged.  Absorb all unstaged changes? ")
                      (magit-with-toplevel
                        (magit-run-git "add" "-u" "."))
                      (user-error "Abort"))
                  (user-error "There are no changes that could be absorbed")))
            (when commit
              (set! commit (magit-rebase-interactive-assert commit #t)))
            (if (and commit (eq? phase 'run))
                (prog1 #t (magit-run-git-async "absorb" args "-b" commit))
                (magit-log-select
                 (lambda (commit)
                   (magit-commit-absorb 'run commit args))
                 #f #f #f #f commit)))))

    (transient-define-prefix magit-commit-autofixup (phase commit args)
      "Spread staged or unstaged changes across recent commits."
      :value '("-vv")
      #("Arguments"
        (magit-autofixup:--context)
        (magit-autofixup:--strict)
        ("-v" "Increase verbosity" "-vv"))
      #("Actions"
        ("x"  "Absorb" magit-commit-autofixup))
      (interactive (if (current-prefix-arg)
                       (list 'transient #f #f)
                       (list 'select
                             (let ((up (magit-get-upstream-branch)))
                               (and up (magit-merge-base up "HEAD")))
                             (transient-args 'magit-commit-autofixup))))
      (if (eq? phase 'transient)
          (transient-setup 'magit-commit-autofixup)
          (begin
            (unless (magit-git-executable-find "git-autofixup")
              (user-error "This command requires the git-autofixup script, which %s"
                          "is available from https://github.com/torbiak/git-autofixup"))
            (unless (magit-anything-modified-p)
              (user-error "There are no changes that could be absorbed"))
            (when commit
              (set! commit (magit-rebase-interactive-assert commit #t)))
            (if (and commit (eq? phase 'run))
                (prog1 #t (magit-run-git-async "autofixup" args commit))
                (magit-log-select
                 (lambda (commit)
                   (magit-commit-autofixup 'run commit args))
                 #f #f #f #f commit)))))
    (transient-augment-suffix magit-commit-absorb :transient 'transient--do-exit)
    (transient-augment-suffix magit-commit-autofixup :transient 'transient--do-exit)

    ;;----------------------------------------------------------------
    ;; Pending Diff (`magit-commit.el:682-760')
    ;;----------------------------------------------------------------

    (define (magit-commit-diff)
      (magit-repository-local-set
       'this-commit-command
       (if (eq? (%cmd-sym (*this-command*)) 'with-editor-finish)
           'magit-commit--rebase
           (%cmd-sym (*last-command*))))
      (when (and (git-commit-mode-variable) (*magit-commit-show-diff*))
        ;; This signals an error if not inside a Git repository, but the
        ;; user may be visiting COMMIT_EDITMSG using a tool other than
        ;; git, which can be used outside a Git repository.  See #5527.
        (let ((diff-buffer (guard (e (#t #f))
                             (magit-get-mode-buffer 'magit-diff-mode))))
          (when diff-buffer
            ;; This window just started displaying the commit message
            ;; buffer.  Without unrecording that buffer would immediately
            ;; be replaced with the diff buffer.  See #2632.
            (unrecord-window-buffer #f diff-buffer)))
        (message "Diffing changes to be committed (C-g to abort diffing)")
        (let ((inhibit-quit #f))
          (guard (e (#t #f))
            (with-demoted-errors "Error showing commit diff: %S"
              (magit-commit-diff--show))))))

    (define (magit-commit-diff--args)
      (let* ((rev #f)
             (arg "--cached")
             (command (magit-repository-local-get 'this-commit-command))
             (staged (magit-anything-staged-p))
             (unstaged
              ;; Escape $GIT_DIR because `magit-anything-unstaged-p'
              ;; requires a working tree.
              (magit-with-toplevel (magit-anything-unstaged-p)))
             (squash (let ((f (expand-file-name
                               "rebase-merge/rewritten-pending"
                               (magit-gitdir))))
                       (and (file-exists-p f) (length (magit-file-lines f)))))
             (noalt #f))
        (cond
         ((not (magit-commit-p "HEAD^"))
          (set! rev "HEAD")
          (set! arg #f))
         ((and (eq? command 'magit-commit--rebase) (integer? squash))
          (set! rev (format "HEAD~%s" squash)))
         ((eq? command 'magit-commit-amend)
          (set! rev "HEAD^"))
         ((and (%nil? staged) (%nil? unstaged)
               (eq? command 'magit-commit--allow-empty))
          (set! rev "HEAD")
          (set! arg #f))
         ((or (eq? command 'magit-commit-reword)
              (and (%nil? staged) (%nil? unstaged)))
          (set! rev "HEAD^..HEAD")
          (set! arg #f))
         ((and staged (eq? command 'magit-commit--all))
          (set! rev "HEAD")
          (set! arg #f))
         ((and (%nil? staged) unstaged
               (eq? (%cmd-sym (*last-command*)) 'handle-switch-frame))
          ;; Either --all or --allow-empty. Assume it is the former.
          (set! rev "HEAD")
          (set! arg #f)))
        (cond
         ((not
           (and (eq? (%cmd-sym (*this-command*)) 'magit-diff-while-committing)
                (let ((buf (magit-get-mode-buffer 'magit-diff-mode #f 'selected)))
                  (and buf
                       (equal? rev (buffer-local-value buf
                                                       'magit-buffer-diff-range
                                                       #f))
                       (equal? arg (buffer-local-value buf
                                                       'magit-buffer-diff-typearg
                                                       #f))))))
          #f)
         ((eq? command 'magit-commit-amend)
          (set! rev #f))
         ((or squash
              (file-exists-p (expand-file-name "rebase-merge/amend"
                                               (magit-gitdir))))
          (set! rev "HEAD^"))
         (else (set! noalt #t)))
        (list rev arg noalt)))

    (define (magit-commit-diff--show)
      (let ((args (magit-commit-diff--args)))
        (let ((rev (car args))
              (arg (cadr args))
              (noalt (car (cddr args))))
          (if noalt
              (message "No alternative diff while committing")
              (parameterize ((*magit-inhibit-save-previous-winconf* 'unset)
                             (*magit-display-buffer-noselect* #t)
                             (*display-buffer-overriding-action*
                              (if (*magit-commit-diff-inhibit-same-window*)
                                  '(nil (inhibit-same-window . t))
                                  (*display-buffer-overriding-action*))))
                (magit-diff-setup-buffer
                 rev arg (car (magit-diff-arguments)) #f
                 (cond ((equal? rev "HEAD") 'staged)
                       ((equal? rev "HEAD^..HEAD") 'committed)
                       (else 'undefined))))))))

    (add-hook server-switch-hook magit-commit-diff #f)
    ;; `with-editor-filter-visit-hook` is a plain list here (its own
    ;; `run-hooks` reads the value); a cross-library push needs its
    ;; setter.
    (set!with-editor-filter-visit-hook
     (cons magit-commit-diff with-editor-filter-visit-hook))

    (set!with-editor-server-window-alist
     (cons (cons git-commit-filename-regexp 'switch-to-buffer)
           with-editor-server-window-alist))

    (define (magit-commit--reset-command)
      (magit-repository-local-delete 'this-commit-command))

    ;;----------------------------------------------------------------
    ;; Message Utilities (`magit-commit.el:762-845')
    ;;----------------------------------------------------------------

    (define (magit-commit-message-buffer)
      ;; git uses the truename of COMMIT_EDITMSG, and the option is
      ;; Emacs's dynamic variable - a parameter here, bound with
      ;; `parameterize` (`magit-toplevel` reads it in magit-git's module,
      ;; so a Scheme `let` would shadow only this library's binding and
      ;; change nothing there).
      (parameterize ((find-file-visit-truename #t))
        (let ((topdir (magit-toplevel)))
          (seq-find (lambda (buffer)
                      (equal? topdir
                              (with-current-buffer buffer
                                (and (git-commit-mode-variable)
                                     (magit-toplevel)))))
                    ;; Emacs's `(append (buffer-list (selected-frame))
                    ;; (buffer-list))`; there is one buffer list here.
                    (buffer-list)))))

    ;; Function installed after its definition (`:766').
    (define magit-commit-add-log-insert-function #f)

    (define-command (magit-commit-add-log)
      "Add a stub for the current change into the commit message buffer.
If no commit is in progress, then initiate it.  Use the function
specified by variable `magit-commit-add-log-insert-function' to
actually insert the entry."
      (interactive '())
      (let* ((hunk (and (magit-section-match 'hunk)
                        (magit-current-section)))
             (log (magit-commit-message-buffer))
             (buf-pos (magit-diff-visit-file--noselect))
             (buf (car buf-pos))
             (pos (cadr buf-pos)))
        (unless log
          (unless (magit-commit-assert #f)
            (user-error "Abort"))
          (magit-commit-create)
          (let loop ()
            (unless (set! log (magit-commit-message-buffer))
              (sit-for 0.01)
              (loop))))
        (magit--with-temp-position buf pos
          (magit-commit-add-log-insert-function
           log
           (magit-file-relative-name)
           (and hunk (add-log-current-defun))))))

    (define (magit-commit-add-log-insert buffer file defun)
      (with-current-buffer buffer
        (undo-boundary)
        (goto-char (point-max))
        (git-commit--goto-insert-position #f)
        (let loop ()
          (when (re-search-backward (git-commit--trailer-regexp) #f #t)
            (loop)))
        (save-restriction
          (narrow-to-region (point-min) (point))
          (if (re-search-backward (format "* %s\\(?: (\\([^)]+\\))\\)?: " file)
                                  #f #t)
              (begin
                (when (equal? (%match-str 1) defun)
                  (set! defun #f))
                (re-search-forward ": "))
              (begin
                (when (re-search-backward "^[\\*(].+\n" #f #t)
                  (goto-char (match-end 0)))
                (let loop ()
                  (when (re-search-forward "^[^\\*\n].*\n" #f #t)
                    (loop)))
                (if defun
                    (begin (insert (format "* %s (%s): \n" file defun))
                           (set! defun #f))
                    (insert (format "* %s: \n" file)))
                (backward-char)
                (unless (looking-at "\n[\n\\']")
                  (insert "\n")
                  (backward-char))))
          (when defun
            (forward-line)
            (let ((limit (save-excursion
                           (and (re-search-forward "^\\*" #f #t)
                                (point)))))
              (unless (or (looking-back (format "(%s): " defun) (pos-bol))
                          (re-search-forward (format "^(%s): " defun) limit #t))
                (let loop ()
                  (when (re-search-forward "^[^\\*\n].*\n" limit #t)
                    (loop)))
                (insert (format "(%s): \n" defun))
                (backward-char)))))))

    (set! magit-commit-add-log-insert-function magit-commit-add-log-insert)

    ;;----------------------------------------------------------------
    ;; Post Hook (`magit-commit.el:847-877')
    ;;----------------------------------------------------------------

    (define-custom *magit-post-commit-hook* '()
      "Hook run after creating a commit without the user editing a message.

This hook is run by `magit-refresh' if `this-command' is a member
of `magit-post-commit-hook-commands'.  This only includes commands
named `magit-commit-*' that do *not* require that the user edits
the commit message in a buffer and then finishes by pressing
\\<with-editor-mode-map>\\[with-editor-finish].

Also see `git-commit-post-finish-hook'."
      :type 'hook
      :group 'magit-commands)

    (define magit-post-commit-hook *magit-post-commit-hook*)

    (define magit-post-commit-hook-commands
      (list magit-commit-extend magit-commit-fixup magit-commit-augment
            magit-commit-instant-fixup magit-commit-instant-squash))

    (define-command (magit-run-post-commit-hook)
      (interactive '())
      (when (and (not (*this-command*))
                 (memq (*last-command*) magit-post-commit-hook-commands))
        (run-hooks magit-post-commit-hook)))
  ))
