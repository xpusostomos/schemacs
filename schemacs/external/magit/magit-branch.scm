(define-library (schemacs external magit magit-branch)
  ;; GNU Magit's `lisp/magit-branch.el' (Magit 4.7.2), ported whole: the
  ;; options, the `magit-branch' and `magit-branch-configure' prefixes,
  ;; the checkout/create/spin-off/reset/delete/rename/shelve commands,
  ;; and the per-branch Git variable infixes.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Two options live in magit-git.scm** as placement departures -
  ;; `magit-branch-prefer-remote-upstream' and
  ;; `magit-published-branches', declared there because magit-git's own
  ;; functions read them and this library did not exist; they are
  ;; imported and re-exported here.
  ;;
  ;; **Options are starred parameters read by calling**, and a transient
  ;; spec that names one gives the starred spelling
  ;; (`:if-non-nil *magit-branch-direct-configure*'), because
  ;; `transient--symbol-value' looks the reader up under the symbol in
  ;; the spec.
  ;;
  ;; **Function-valued infix slots are procedures** (`:scope
  ;; magit--read-branch-scope'), as in magit-remote.
  ;;
  ;; **The forge arm of `magit-branch-rename' is not carried**: forge is
  ;; not ported, so `magit-branch-rename-push-target' = `forge-only'
  ;; behaves like `local-only' - a named gap.
  ;;
  ;; `magit-worktree-checkout'/`magit-worktree-branch' are magit-worktree
  ;; commands referenced by symbol in the prefix; they resolve when that
  ;; library lands.
  (export *magit-branch-read-upstream-first*
          *magit-branch-name-suggestions*
          *magit-branch-adjust-remote-upstream-alist*
          *magit-branch-rename-push-target*
          *magit-branch-direct-configure*
          magit-branch-prefer-remote-upstream magit-published-branches
          magit-branch magit-branch-arguments magit-checkout
          magit--checkout magit-branch-create magit-branch-and-checkout
          magit-branch-or-checkout magit-branch-checkout
          magit-branch-maybe-adjust-upstream magit-branch-orphan
          magit-checkout-remote-ref magit-branch-read-args
          magit-branch--read-name magit-branch-spinout
          magit-branch-spinoff magit--branch-spinoff magit-branch-reset
          magit-branch-delete-never-verify magit-branch-delete
          magit-branch-maybe-delete-pr-remote
          magit-branch-unset-pushRemote
          magit-delete-remote-branch-sentinel magit-branch-rename
          magit-branch-shelve magit-branch-unshelve
          magit--rename-reflog-file magit-branch-configure
          magit--read-branch-scope magit-branch.<branch>.description
          magit--git-branch:upstream <magit--git-branch:upstream>
          magit-branch.<branch>.merge/remote magit-branch.<branch>.rebase
          magit-branch.<branch>.pushRemote magit-pull.rebase
          magit-remote.pushDefault magit-branch.autoSetupMerge
          magit-branch.autoSetupRebase)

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
    (only (schemacs custom) define-custom)
    (only (schemacs core syntax-macros) push dolist prog1 prog2)
    (only (schemacs core pcase) pcase pcase-let pcase-lambda)
    (only (schemacs core cl-lib) cl-pushnew)
    (only (schemacs core cl-seq) cl-set-difference)
    (only (schemacs core seq) seq-filter seq-some seq-remove seq-find
          seq-difference)
    (only (schemacs core eieio)
          defclass cl-defmethod oref oset)
    (only (schemacs fns) concat mapcar mapcan length= length> delete
          nconc copy-sequence mapc)
    (only (schemacs subr) string-prefix-p apply-partially user-error last)
    (only (schemacs editfns) format message propertize)
    (only (schemacs search) string-match string-match-p replace-match
          regexp-quote match-end)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs files) make-directory y-or-n-p)
    (only (schemacs fileio) expand-file-name file-exists-p
          file-name-directory rename-file)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs process) set-process-sentinel process-status
          process-exit-status process-put)
    (only (schemacs core timer) run-with-timer)
    (only (schemacs minibuffer) minibuffer-message)
    (only (schemacs format-spec) format-spec)
    (only (schemacs transient)
          transient-define-prefix transient-define-suffix
          transient-define-infix transient-setup transient-scope
          transient-current-command transient-current-prefix
          transient-args transient-arg-value transient--get-format
          transient-format-key transient-format-value
          transient-init-value transient-infix-read transient-infix-set
          transient-format)
    (only (schemacs external magit magit-transient)
          magit--git-variable <magit--git-variable>
          magit--git-variable:choices <magit--git-variable:choices>)
    (only (schemacs external magit magit-base)
          magit-read-string-ns magit-read-char-case magit-confirm
          magit-y-or-n-p magit-completing-read
          magit-completing-read--silent-default)
    (only (schemacs external magit magit-section) magit-region-values
          magit--propertize-face)
    (only (schemacs external magit magit-git)
          magit-get magit-get-all magit-set magit-git magit-git-string
          magit-git-success magit-git-lines magit-gitdir
          magit-get-current-branch magit-anything-modified-p
          magit-commit-p magit-rev-parse magit-rev-verify
          magit-rev-format magit-rev-eq magit-rev-ancestor-p
          magit-merge-base magit-ref-fullname magit-ref-ambiguous-p
          magit-ref-exists-p magit-list-local-branch-names
          magit-list-remote-branch-names magit-split-branch-name
          magit-remote-list-branches magit-get-upstream-branch
          magit-get-indirect-upstream-branch magit-get-push-branch
          magit-set-upstream-branch magit-branch-p magit-local-branch-p
          magit-remote-branch-p magit-branch-merged-p magit-main-branch
          magit-read-branch-or-commit magit-read-other-branch-or-commit
          magit-read-local-branch magit-read-shelved-branch
          magit-read-remote magit-read-upstream-branch
          magit-read-starting-point magit-read-local-branch
          magit-read-branch-prefer-other magit-read-other-local-branch
          magit-revision-history
          magit-branch-prefer-remote-upstream magit-published-branches
          magit-get-some-remote magit-list-remotes)
    (only (schemacs external magit magit-process)
          magit-run-git-async magit-run-git magit-run-git-with-editor
          magit-call-git magit-process-sentinel magit-this-process
          *magit-process-raise-error* set!magit-this-error)
    (only (schemacs external magit magit-reset)
          magit-reset-hard magit-reset)
    (only (schemacs external magit magit-mode) magit-refresh))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:36'
    ;;----------------------------------------------------------------

    (define-custom *magit-branch-read-upstream-first* #t
      "Whether to read upstream before name of new branch when creating a branch.

`nil'      Read the branch name first.
`t'        Read the upstream first.
`fallback' Read the upstream first, but if it turns out that the chosen
           value is not a valid upstream (because it cannot be resolved
           as an existing revision), then treat it as the name of the
           new branch and continue by reading the upstream next."
      :package-version '(magit . "2.2.0")
      :group 'magit-commands
      :type '(choice (const :tag "Read branch name first" nil)
                     (const :tag "Read upstream first" t)
                     (const :tag "Read upstream first, with fallback" fallback)))

    (define-custom *magit-branch-name-suggestions* '()
      "List of names and/or prefixes suggested when naming a new branch."
      :package-version '(magit . "4.6.0")
      :group 'magit-commands
      :type '(repeat string))

    (define-custom *magit-branch-adjust-remote-upstream-alist* '()
      "Alist of upstreams to be used when branching from remote branches.

When creating a local branch from an ephemeral branch located
on a remote, e.g., a feature or hotfix branch, then that remote
branch should usually not be used as the upstream branch, since
the push-remote already allows accessing it and having both the
upstream and the push-remote reference the same related branch
would be wasteful.  Instead a branch like \"maint\" or \"master\"
should be used as the upstream.

This option allows specifying the branch that should be used as
the upstream when branching certain remote branches.  The value
is an alist of the form ((UPSTREAM . RULE)...).  The first
element is used whose UPSTREAM exists and whose RULE matches
the name of the new branch.  Subsequent elements are ignored.

UPSTREAM is the branch to be used as the upstream for branches
specified by RULE.  It can be a local or a remote branch.

RULE can either be a regular expression, matching branches whose
upstream should be the one specified by UPSTREAM.  Or it can be
a list of the only branches that should *not* use UPSTREAM; all
other branches will.  Matching is done after stripping the remote
part of the name of the branch that is being branched from.

If you use a finite set of non-ephemeral branches across all your
repositories, then you might use something like:

  ((\"origin/master\" . (\"master\" \"next\" \"maint\")))

Or if the names of all your ephemeral branches contain a slash,
at least in some repositories, then a good value could be:

  ((\"origin/master\" . \"/\"))

Of course you can also fine-tune:

  ((\"origin/maint\" . \"\\\\\\=`hotfix/\")
   (\"origin/master\" . \"\\\\\\=`feature/\"))

UPSTREAM can be a local branch:

  ((\"master\" . (\"master\" \"next\" \"maint\")))

Because the main branch is no longer almost always named \"master\"
you should also account for other common names:

  ((\"main\"  . (\"main\" \"master\" \"next\" \"maint\"))
   (\"master\" . (\"main\" \"master\" \"next\" \"maint\")))

If you use remote branches as UPSTREAM, then you might also want
to set `magit-branch-prefer-remote-upstream' to a non-nil value.
However, I recommend that you use local branches as UPSTREAM."
      :package-version '(magit . "2.9.0")
      :group 'magit-commands
      :type '(alist :key-type (string :tag "Use upstream")
                    :value-type (choice :tag "For branches"
                                        (regexp :tag "Matching")
                                        (repeat :tag "Except"
                                                (string :tag "Branch")))))

    (define-custom *magit-branch-rename-push-target* #t
      "Whether the push-remote setup is preserved when renaming a branch.

The command `magit-branch-rename' renames a branch named OLD to
NEW.  This option controls how much of the push-remote setup is
preserved when doing so.

When nil, then preserve nothing and unset `branch.OLD.pushRemote'.

When `local-only', then set `branch.NEW.pushRemote' to the same
  value as `branch.OLD.pushRemote'.

When t, then additionally rename the branch named OLD on the
  remote specified by `branch.OLD.pushRemote' to NEW, provided
  OLD exists on that remote and unless NEW already exists on the
  remote.

When `forge-only' and the `forge' package is available, then
  behave like `t', iff the remote points to a repository on a
  forge (currently Github or Gitlab), otherwise like `local-only'."
      :package-version '(magit . "2.90.0")
      :group 'magit-commands
      :type '(choice
              (const :tag "Don't preserve push-remote setup" nil)
              (const :tag "Preserve push-remote setup" local-only)
              (const :tag "... and rename corresponding branch on remote" t)
              (const :tag "... but only if remote is on a forge" forge-only)))

    (define-custom *magit-branch-direct-configure* #t
      "Whether the command `magit-branch' shows Git variables.
When set to nil, no variables are displayed by this transient
command, instead the sub-transient `magit-branch-configure'
has to be used to view and change branch related variables."
      :package-version '(magit . "2.7.0")
      :group 'magit-commands
      :type 'boolean)

    ;;----------------------------------------------------------------
    ;; Commands - `:212'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-branch (branch)
      "Add, configure or remove a branch."
      :man-page "git-branch"
      :refresh-suffixes #t
      #(:if (lambda () (and (*magit-branch-direct-configure*)
                            (transient-scope)))
        :description (lambda ()
                       (concat (propertize "Configure " 'face 'transient-heading)
                               (propertize (transient-scope)
                                           'face 'magit-branch-local)))
        ("d" magit-branch.<branch>.description)
        ("u" magit-branch.<branch>.merge/remote)
        ("r" magit-branch.<branch>.rebase)
        ("p" magit-branch.<branch>.pushRemote))
      #(:if-non-nil *magit-branch-direct-configure*
        :description "Configure repository defaults"
        ("R" magit-pull.rebase)
        ("P" magit-remote.pushDefault)
        ("B" "Update default branch" magit-update-default-branch
         :inapt-if-not magit-get-some-remote))
      #("Arguments"
        (6 "-m" "Automatically merge conflicting local modifications" "--merge")
        (7 "-r" "Recurse submodules when checking out an existing branch"
           "--recurse-submodules"))
      #(#("Checkout"
          ("b" "branch/revision"   magit-checkout)
          ("l" "local branch"      magit-branch-checkout)
          (6 "o" "new orphan"      magit-branch-orphan)
          (0 "r" "remote ref"      magit-checkout-remote-ref))
        #(""
          ("c" "new branch"        magit-branch-and-checkout)
          ("s" "new spin-off"      magit-branch-spinoff)
          (5 "w" "new worktree"    magit-worktree-checkout))
        #("Create"
          ("n" "new branch"        magit-branch-create)
          ("S" "new spin-out"      magit-branch-spinout)
          (5 "W" "new worktree"    magit-worktree-branch))
        #("Do"
          ("C" "configure..."      magit-branch-configure)
          ("m" "rename"            magit-branch-rename)
          ("x" "reset"             magit-branch-reset)
          ("k" "delete"            magit-branch-delete))
        #(""
          (7 "h" "shelve"          magit-branch-shelve)
          (7 "H" "unshelve"        magit-branch-unshelve)))
      (interactive (list (magit-get-current-branch)))
      (transient-setup 'magit-branch #f #f ':scope branch))

    (define (magit-branch-arguments)
      (transient-args 'magit-branch))

    (define-command (magit-checkout commit . args-arg)
      "Checkout COMMIT, updating the index and the working tree.
If COMMIT is a local branch, then that becomes the current
branch.  If it is something else, then `HEAD' becomes detached.
Checkout fails if the working tree or the staging area contain
changes.
\n(git checkout COMMIT)."
      (interactive (list (magit-read-other-branch-or-commit "Checkout")
                         (magit-branch-arguments)))
      (let ((args (if (pair? args-arg) (car args-arg) #f)))
        (when (string-match "\\`heads/\\(.+\\)" commit)
          (set! commit (match-str 1 commit)))
        (magit-run-git-async "checkout" args commit)))

    (define (magit--checkout rev . args-arg)
      (let ((args (if (pair? args-arg) (car args-arg) #f)))
        (when (string-match "\\`heads/\\(.+\\)" rev)
          (set! rev (match-str 1 rev)))
        (magit-call-git "checkout" args rev)))

    (define-command (magit-branch-create branch start-point)
      "Create BRANCH at branch or revision START-POINT."
      (interactive (magit-branch-read-args "Create branch"))
      (magit-run-git-async "branch" branch start-point)
      (set-process-sentinel
       magit-this-process
       (lambda (process event)
         (when (memq (process-status process) '(exit signal))
           (magit-branch-maybe-adjust-upstream branch start-point)
           (magit-process-sentinel process event)))))

    (define-command (magit-branch-and-checkout branch start-point . args-arg)
      "Create and checkout BRANCH at branch or revision START-POINT."
      (interactive (append (magit-branch-read-args "Create and checkout branch")
                           (list (magit-branch-arguments))))
      (let ((args (if (pair? args-arg) (car args-arg) #f)))
        (if (string-match-p "^stash@{[0-9]+}$" start-point)
            (magit-run-git "stash" "branch" branch start-point)
            (begin
              (magit-run-git-async "checkout" args "-b" branch start-point)
              (set-process-sentinel
               magit-this-process
               (lambda (process event)
                 (when (memq (process-status process) '(exit signal))
                   (magit-branch-maybe-adjust-upstream branch start-point)
                   (magit-process-sentinel process event))))))))

    (define-command (magit-branch-or-checkout arg . start-point-arg)
      "Hybrid between `magit-checkout' and `magit-branch-and-checkout'.

Ask the user for an existing branch or revision.  If the user
input actually can be resolved as a branch or revision, then
check that out, just like `magit-checkout' would.

Otherwise create and checkout a new branch using the input as
its name.  Before doing so read the starting-point for the new
branch.  This is similar to what `magit-branch-and-checkout'
does."
      (interactive
        (let ((arg (magit-read-other-branch-or-commit "Checkout")))
          (list arg
                (and (not (magit-commit-p arg))
                     (magit-read-starting-point "Create and checkout branch"
                                                arg)))))
      (let ((start-point (if (pair? start-point-arg)
                             (car start-point-arg)
                             #f)))
        (when (string-match "\\`heads/\\(.+\\)" arg)
          (set! arg (match-str 1 arg)))
        (if start-point
            (magit-branch-and-checkout arg start-point)
            (begin
              (magit--checkout arg)
              (magit-refresh)))))

    (define-command (magit-branch-checkout branch . start-point-arg)
      "Checkout an existing or new local branch.

Read a branch name from the user offering all local branches and
a subset of remote branches as candidates.  Omit remote branches
for which a local branch by the same name exists from the list
of candidates.  The user can also enter a completely new branch
name.

- If the user selects an existing local branch, then check that
  out.

- If the user selects a remote branch, then create and checkout
  a new local branch with the same name.  Configure the selected
  remote branch as push target.

- If the user enters a new branch name, then create and check
  that out, after also reading the starting-point from the user.

In the latter two cases the upstream is also set.  Whether it is
set to the chosen START-POINT or something else depends on the
value of `magit-branch-adjust-remote-upstream-alist', just like
when using `magit-branch-and-checkout'."
      (interactive
        (let* ((current (magit-get-current-branch))
               (local   (magit-list-local-branch-names))
               (remote  (seq-filter
                         (lambda (x)
                           (and (string-match "[^/]+/" x)
                                (not (member (substring x (match-end 0))
                                             (cons "HEAD" local)))))
                         (magit-list-remote-branch-names)))
               (choices (nconc (delete current local) remote))
               (atpoint (magit-branch-at-point))
               (choice  (magit-completing-read
                         "Checkout branch" choices
                         #f #f #f magit-revision-history
                         (or (car (member atpoint choices))
                             (and atpoint
                                  (car (member (and (string-match "[^/]+/" atpoint)
                                                    (substring atpoint
                                                               (match-end 0)))
                                               choices)))))))
          (cond ((member choice remote)
                 (list (and (string-match "[^/]+/" choice)
                            (substring choice (match-end 0)))
                       choice))
                ((member choice local)
                 (list choice))
                (else
                 (list choice (magit-read-starting-point "Create" choice))))))
      (let ((start-point (if (pair? start-point-arg)
                             (car start-point-arg)
                             #f)))
        (cond
          ((not start-point)
           (magit--checkout branch (magit-branch-arguments))
           (magit-refresh))
          (else
           (when (and (magit-anything-modified-p #t)
                      (not (transient-arg-value "--merge"
                                                (magit-branch-arguments))))
             (user-error "Cannot checkout when there are uncommitted changes"))
           (magit-run-git-async "checkout" (magit-branch-arguments)
                                "-b" branch start-point)
           (set-process-sentinel
            magit-this-process
            (lambda (process event)
              (when (memq (process-status process) '(exit signal))
                (magit-branch-maybe-adjust-upstream branch start-point)
                (when (magit-remote-branch-p start-point)
                  (pcase-let ((`(,remote . ,remote-branch)
                               (magit-split-branch-name start-point)))
                    (when (and (equal? branch remote-branch)
                               (not (equal? remote
                                            (magit-get "remote.pushDefault"))))
                      (magit-set remote "branch" branch "pushRemote"))))
                (magit-process-sentinel process event))))))))

    (define (magit-branch-maybe-adjust-upstream branch start-point)
      (let ((upstream
             (or (and (magit-get-upstream-branch branch)
                      (magit-get-indirect-upstream-branch start-point))
                 (and (magit-remote-branch-p start-point)
                      (let ((name (cdr (magit-split-branch-name start-point))))
                        (seq-some
                         (lambda (pair)
                           (let ((up (car pair)) (rule (cdr pair)))
                             (and (magit-branch-p up)
                                  (if (list? rule)
                                      (not (member name rule))
                                      (string-match-p rule name))
                                  up)))
                         (*magit-branch-adjust-remote-upstream-alist*)))))))
        (when upstream
          (magit-call-git "branch"
                          (concat "--set-upstream-to=" upstream)
                          branch))))

    (define-command (magit-branch-orphan branch start-point)
      "Create and checkout an orphan BRANCH with contents from revision START-POINT."
      (interactive (magit-branch-read-args "Create and checkout orphan branch"))
      (magit-run-git "checkout" "--orphan" branch start-point))

    (define-command (magit-checkout-remote-ref remote ref)
      "Checkout reference REF from REMOTE.

This command queries the REMOTE for a list of its references.  After
the user has selected on of them, it fetches just that, and finally
it checks out \"FETCH_HEAD\", which now refers to the same commit as
REF does on REMOTE.

This is only useful if you usually only fetch a subset of the refs
from REMOTE.  Otherwise it is better to use `magit-checkout', as
that avoids a round-trip."
      (interactive
        (let ((remote (magit-read-remote "Checkout ref from remote" #f #t)))
          (list remote
                (magit-completing-read
                 "Fetch and checkout ref"
                 (prog2 (message "Fetching list of remote refs...")
                     (magit-remote-list-refs remote)
                   (message "Fetching list of remote refs...done"))))))
      (magit-run-git-async "fetch" remote ref)
      (set-process-sentinel
       magit-this-process
       (lambda (process _event)
         (when (memq (process-status process) '(exit signal))
           (magit--checkout "FETCH_HEAD")
           (magit-refresh)))))

    (define (magit-branch-read-args prompt . rest)
      (let ((default-start (if (pair? rest) (car rest) #f)))
        (cond-let
          ((not (*magit-branch-read-upstream-first*))
           (let ((name (magit-branch--read-name (concat prompt " named"))))
             (list name (magit-read-starting-point prompt name default-start))))
          (#(start (magit-read-starting-point prompt #f default-start)))
          ((magit-rev-verify start)
           (list (magit-branch--read-name
                  (if magit-completing-read--silent-default
                      (format "%s (starting at `%s')" prompt start)
                      "Name for new branch")
                  start)
                 start))
          ;; `[[name start]]' binds NAME to the value of START (the
          ;; input turned out not to be a revision, so it is the name).
          #(#(name start))
          ((eq? (*magit-branch-read-upstream-first*) 'fallback)
           (list name (magit-read-starting-point prompt name default-start)))
          ((user-error "Not a valid starting-point: %s" name)))))

    (define (magit-branch--read-name prompt . start-point-arg)
      (let ((start-point (if (pair? start-point-arg) (car start-point-arg) #f))
            (taken (magit-list-local-branch-names))
            (choices (*magit-branch-name-suggestions*)))
        (when (and start-point
                   (magit-remote-branch-p start-point)
                   (string-match "/" start-point))
          (cl-pushnew (substring start-point (match-end 0))
                      choices ':test equal?))
        (magit-completing-read
         prompt (seq-difference choices taken) #f
         ;; Ivy does not handle the PREDICATE correctly; it is not
         ;; ported here either, so the predicate is carried as if Ivy
         ;; were absent.
         (lambda rest
           (let ((choice (and (pair? rest) (car rest))))
             (cond
               ((not choice) #t)
               ((member choice taken)
                (run-with-timer
                 0 #f
                 (lambda ()
                   (minibuffer-message "conflicts with existing branch")))
                #f)
               ((not (magit-git-success "check-ref-format" "--branch" choice))
                (run-with-timer
                 0 #f
                 (lambda ()
                   (minibuffer-message "not a valid branch name")))
                #f)
               (else #t)))))))

    (define-command (magit-branch-spinout branch . from-arg)
      "Create new branch from the unpushed commits.
Like `magit-branch-spinoff' but remain on the current branch.
If there are any uncommitted changes, then behave exactly like
`magit-branch-spinoff'."
      (interactive (list (magit-read-string-ns "Spin out branch")
                         (car (last (magit-region-values 'commit)))))
      (magit--branch-spinoff branch
                             (if (pair? from-arg) (car from-arg) #f)
                             #f))

    (define-command (magit-branch-spinoff branch . from-arg)
      "Create new branch from the unpushed commits.

Create and checkout a new branch starting at and tracking the
current branch.  That branch in turn is reset to the last commit
it shares with its upstream.  If the current branch has no
upstream or no unpushed commits, then the new branch is created
anyway and the previously current branch is not touched.

This is useful to create a feature branch after work has already
began on the old branch (likely but not necessarily \"master\").

If the current branch is a member of the value of option
`magit-branch-prefer-remote-upstream' (which see), then the
current branch will be used as the starting point as usual, but
the upstream of the starting-point may be used as the upstream
of the new branch, instead of the starting-point itself.

If optional FROM is non-nil, then the source branch is reset
to `FROM~', instead of to the last commit it shares with its
upstream.  Interactively, FROM is only ever non-nil, if the
region selects some commits, and among those commits, FROM is
the commit that is the fewest commits ahead of the source
branch.

The commit at the other end of the selection actually does not
matter, all commits between FROM and `HEAD' are moved to the new
branch.  If FROM is not reachable from `HEAD' or is reachable
from the source branch's upstream, then an error is raised."
      (interactive (list (magit-read-string-ns "Spin off branch")
                         (car (last (magit-region-values 'commit)))))
      (magit--branch-spinoff branch
                             (if (pair? from-arg) (car from-arg) #f)
                             #t))

    (define (magit--branch-spinoff branch from checkout)
      (when (magit-branch-p branch)
        (user-error "Cannot spin off %s.  It already exists" branch))
      (when (and (not checkout)
                 (magit-anything-modified-p))
        (message "Staying on HEAD due to uncommitted changes")
        (set! checkout #t))
      (cond-let
        (#(current (magit-get-current-branch))
         (let ((tracked (magit-get-upstream-branch current))
              (base #f))
          (when from
            (unless (magit-rev-ancestor-p from current)
              (user-error "Cannot spin off %s.  %s is not reachable from %s"
                          branch from current))
            (when (and tracked
                       (magit-rev-ancestor-p from tracked))
              (user-error "Cannot spin off %s.  %s is ancestor of upstream %s"
                          branch from tracked)))
          (parameterize ((*magit-process-raise-error* #t))
            (if checkout
                (magit-call-git "checkout" "-b" branch current)
                (magit-call-git "branch" branch current)))
          (when$ (magit-get-indirect-upstream-branch current)
            (magit-call-git "branch" "--set-upstream-to" $ branch))
          (when (and tracked
                     (begin
                       (set! base
                             (if from
                                 (concat from "^")
                                 (magit-merge-base current tracked)))
                       base)
                     (not (magit-rev-eq base current)))
            (if checkout
                (magit-call-git "update-ref" "-m"
                                (format "reset: moving to %s" base)
                                (concat "refs/heads/" current) base)
                (magit-call-git "reset" "--hard" base)))))
        (checkout
         (magit-call-git "checkout" "-b" branch))
        ((magit-call-git "branch" branch)))
      (magit-refresh))

    (define-command (magit-branch-reset branch to . set-upstream-arg)
      "Reset a branch to the tip of another branch or any other commit.

When the branch being reset is the current branch, then do a
hard reset.  If there are any uncommitted changes, then the user
has to confirm the reset because those changes would be lost.

This is useful when you have started work on a feature branch but
realize it's all crap and want to start over.

When resetting to another branch and a prefix argument is used,
then also set the target branch as the upstream of the branch
that is being reset."
      (interactive
        (let ((branch (magit-read-local-branch
                       "Reset branch"
                       (magit-local-branch-at-point))))
          (list branch
                (magit-read-branch-or-commit
                 (format "Reset %s to" branch)
                 (magit-get-upstream-branch branch)
                 branch)
                (current-prefix-arg))))
      (let ((set-upstream (if (pair? set-upstream-arg)
                              (car set-upstream-arg)
                              #f)))
        (let ((*magit-inhibit-refresh* #t))
          (if (equal? branch (magit-get-current-branch))
              (if (and (magit-anything-modified-p)
                       (not (y-or-n-p
                             "Uncommitted changes will be lost.  Proceed? ")))
                  (user-error "Abort")
                  (magit-reset-hard to))
              (magit-call-git "update-ref"
                              "-m" (format "reset: moving to %s" to)
                              (magit-ref-fullname branch)
                              to))
          (when (and set-upstream (magit-branch-p to))
            (magit-set-upstream-branch branch to)
            (magit-branch-maybe-adjust-upstream branch to)))
        (magit-refresh)))

    (define magit-branch-delete-never-verify #f)
    ;; ^ `defvar magit-branch-delete-never-verify' (`:639'): "Whether
    ;; `magit-branch-delete' always pushes with \"--no-verify\"." A
    ;; user-settable `defvar' nothing here binds; read bare.

    (define-command (magit-branch-delete branches . force-arg)
      "Delete one or multiple branches.

If the region marks multiple branches, then offer to delete
those, otherwise prompt for a single branch to be deleted,
defaulting to the branch at point.

Require confirmation when deleting branches is dangerous in some
way.  Option `magit-no-confirm' can be customized to not require
confirmation in certain cases.  See its docstring to learn why
confirmation is required by default in certain cases or if a
prompt is confusing."
      (interactive
        (let ((branches (magit-region-values 'branch #t))
              (force (current-prefix-arg)))
          (if (length> branches 1)
              (magit-confirm #t #f "Delete %d branches" #f branches)
              (set! branches
                    (list (magit-read-branch-prefer-other
                           (if force "Force delete branch"
                               "Delete branch")))))
          (cond-let
            (force)
            (#(unmerged (seq-remove magit-branch-merged-p branches)))
            ((magit-confirm 'delete-unmerged-branch
                            "Delete unmerged branch %s"
                            "Delete %d unmerged branches"
                            'noabort unmerged)
             (set! force branches))
            ((begin (set! branches
                          (cl-set-difference branches unmerged ':test equal?))
                    branches))
            ((user-error "Abort")))
          (list branches force)))
      (let ((force (if (pair? force-arg) (car force-arg) #f))
            (refs '()))
        (set! refs (mapcar magit-ref-fullname branches))
        (when-let ((ambiguous (seq-filter null? refs)))
          (user-error
           "%s ambiguous; please cleanup using git directly"
           (let ((len (length ambiguous)))
             (cond
               ((= len 1)
                (format "%s is"
                        (seq-find magit-ref-ambiguous-p branches)))
               ((= len (length refs))
                (format "These %s names are" len))
               (else
                (format "%s of these names are" len))))))
        (cond
          ((string-prefix-p "refs/remotes/"
                            (if (pair? refs) (car refs) ""))
           (let* ((remote (car (magit-split-branch-name
                                (substring (car refs) 13))))
                  (offset (+ 1 (length remote))))
             (cond
               ((magit-confirm 'delete-branch-on-remote
                               (list "Deleting local %s.  Also delete on %s"
                                     (magit-ref-fullname (car branches))
                                     remote)
                               (list "Deleting %d local refs.  Also delete on %s"
                                     (length refs)
                                     remote)
                               'noabort refs)
                ;; The ref may actually point at another rev on the
                ;; remote, but this is better than nothing.
                (dolist (ref refs)
                  (message "Delete %s (was %s)" ref
                           (magit-rev-parse "--short" ref)))
                ;; Assume the branches actually still exist on the remote.
                (magit-run-git-async
                 "push" "--delete"
                 (and (or force magit-branch-delete-never-verify)
                      "--no-verify")
                 remote
                 (mapcar (lambda (x) (concat "refs/heads/"
                                             (substring x offset)))
                         branches))
                ;; If that is not the case, then this deletes the
                ;; tracking branches.
                (set-process-sentinel
                 magit-this-process
                 (apply-partially magit-delete-remote-branch-sentinel
                                  remote refs)))
               (else
                (dolist (ref refs)
                  (message "Delete %s (was %s)" ref
                           (magit-rev-parse "--short" ref))
                  (magit-call-git "update-ref" "-d" ref))
                (magit-refresh)))))
          ((length> branches 1)
           (set! branches (delete (magit-get-current-branch) branches))
           (mapc magit-branch-maybe-delete-pr-remote branches)
           (mapc magit-branch-unset-pushRemote branches)
           (magit-run-git "branch" (if force "-D" "-d") branches))
          (else ; And now for something completely different.
           (let* ((branch (car branches))
                  (prompt (format "Branch %s is checked out.  " branch))
                  (target (magit-get-indirect-upstream-branch branch #t)))
             (when (equal? branch (magit-get-current-branch))
               (when (or (equal? branch target)
                         (not target))
                 (set! target (magit-main-branch)))
               (let ((answer
                      (if (or (equal? branch target)
                              (not target))
                          (magit-read-char-case prompt #f
                            (#\d "[d]etach HEAD & delete" 'detach)
                            (#\a "[a]bort"                'abort))
                          (magit-read-char-case prompt #f
                            (#\d "[d]etach HEAD & delete" 'detach)
                            (#\c (format "[c]heckout %s & delete" target)
                                 'target)
                            (#\a "[a]bort" 'abort)))))
                 (pcase answer
                   ('detach
                    (unless (or (equal? force '(4))
                                (member branch force)
                                (magit-branch-merged-p branch #t))
                      (magit-confirm 'delete-unmerged-branch
                        "Delete unmerged branch %s" ""
                        #f (list branch)))
                    (magit-call-git "checkout" "--detach"))
                   ('target
                    (unless (or (equal? force '(4))
                                (member branch force)
                                (magit-branch-merged-p branch target))
                      (magit-confirm 'delete-unmerged-branch
                        "Delete unmerged branch %s" ""
                        #f (list branch)))
                    (magit-call-git "checkout" target))
                   ('abort (user-error "Abort"))))
               (set! force #t))
             (magit-branch-maybe-delete-pr-remote branch)
             (magit-branch-unset-pushRemote branch)
             (magit-run-git "branch" (if force "-D" "-d") branch))))))

    (define (magit-branch-maybe-delete-pr-remote branch)
      (let ((remote (magit-get "branch" branch "pullRequestRemote")))
        (when remote
          (let* ((variable (format "remote.%s.fetch" remote))
                 (refspecs (magit-get-all variable)))
            (unless (member (format "+refs/heads/*:refs/remotes/%s/*" remote)
                            refspecs)
              (let ((refspec
                     (if (equal? (magit-get "branch" branch "pushRemote") remote)
                         (format "+refs/heads/%s:refs/remotes/%s/%s"
                                 branch remote branch)
                         (let ((merge (magit-get "branch" branch "merge")))
                           (and merge
                                (string-prefix-p "refs/heads/" merge)
                                (begin
                                  (set! merge (substring merge 11))
                                  (format "+refs/heads/%s:refs/remotes/%s/%s"
                                          merge remote merge)))))))
                (when (member refspec refspecs)
                  (if (and (length= refspecs 1)
                           (magit-confirm 'delete-pr-remote
                             (list "Also delete remote %s (%s)" remote
                                   "no pull-request branch remains")
                             #f #t))
                      (magit-call-git "remote" "rm" remote)
                      (magit-call-git "config" "--unset-all" variable
                                      (format "^%s$" (regexp-quote refspec)))))))))))

    (define (magit-branch-unset-pushRemote branch)
      (magit-set #f "branch" branch "pushRemote"))

    (define (magit-delete-remote-branch-sentinel remote refs process event)
      (cond-let*
        ((not (memq (process-status process) '(exit signal))))
        (#(_ (= (process-exit-status process) 1))
         #(on-remote (mapcar (lambda (x)
                               (concat "refs/remotes/" remote "/" x))
                             (magit-remote-list-branches remote)))
         #(rest (seq-filter (lambda (x)
                              (and (not (member x on-remote))
                                   (magit-ref-exists-p x)))
                            refs))
         (process-put process 'inhibit-refresh #t)
         (magit-process-sentinel process event)
         (set!magit-this-error #f)
         (message "Some remote branches no longer exist.  %s"
                  "Deleting just the local tracking refs instead...")
         (dolist (ref rest)
           (magit-call-git "update-ref" "-d" ref))
         (magit-refresh)
         (message "Deleting local remote-tracking refs...done"))
        ((magit-process-sentinel process event))))

    (define-command (magit-branch-rename old new . force-arg)
      "Rename the branch named OLD to NEW.

With a prefix argument FORCE, rename even if a branch named NEW
already exists.

If `branch.OLD.pushRemote' is set, then unset it.  Depending on
the value of `magit-branch-rename-push-target' (which see) maybe
set `branch.NEW.pushRemote' and maybe rename the push-target on
the remote."
      (interactive
        (let ((branch (magit-read-local-branch "Rename branch")))
          (list branch
                (magit-read-string-ns (format "Rename branch '%s' to" branch)
                                      #f magit-revision-history)
                (current-prefix-arg))))
      (let ((force (if (pair? force-arg) (car force-arg) #f)))
        (when (string-match "\\`heads/\\(.+\\)" old)
          (set! old (match-str 1 old)))
        (cond ((equal? old new)
               (user-error "Old and new branch names are the same"))
              ((and (magit-local-branch-p new) (not force))
               (user-error "Branch `%s' already exists" new)))
        (let* ((push-branch  (magit-get-push-branch old))
               (push-remote  (magit-get "branch" old "pushRemote"))
               (push-default (magit-get "remote.pushDefault"))
               (remote       (or push-remote push-default)))
          (magit-call-git "branch" (if force "-M" "-m") old new)
          (when push-remote
            (magit-set #f "branch" old "pushRemote")
            (magit-set push-remote "branch" new "pushRemote"))
          (when (and (magit-rev-verify (concat remote "/" old))
                     (not (magit-rev-verify (concat remote "/" new)))
                     (or (eq? (*magit-branch-rename-push-target*) #t)
                         ;; `forge-only' behaves like `local-only' here:
                         ;; forge is not ported (a named gap).
                         #f)
                     (magit-y-or-n-p (format "Also rename %S to %S on \"%s\"?"
                                             old new remote)))
            (magit-call-git "push" "-v" remote
                            (format "%s:refs/heads/%s" push-branch new)
                            (format ":refs/heads/%s" old))))
        (magit-refresh)))

    (define-command (magit-branch-shelve branch)
      "Shelve a BRANCH.
Rename \"refs/heads/BRANCH\" to \"refs/shelved/YYYY-MM-DD-BRANCH\",
and also rename the respective reflog file."
      (interactive (list (magit-read-other-local-branch "Shelve branch")))
      (let ((old (concat "refs/heads/" branch))
            (new (format "refs/shelved/%s-%s"
                         (magit-rev-format "%cs" branch)
                         branch)))
        (magit-git "update-ref" new old "")
        (magit--rename-reflog-file old new)
        (magit-branch-unset-pushRemote branch)
        (magit-run-git "branch" "-D" branch)))

    (define-command (magit-branch-unshelve branch)
      "Unshelve a BRANCH.
Rename \"refs/shelved/BRANCH\" to \"refs/heads/BRANCH\".  If BRANCH
is prefixed with \"YYYY-MM-DD\", then drop that part of the name.
Also rename the respective reflog file."
      (interactive (list (magit-read-shelved-branch "Unshelve branch")))
      (let ((old (concat "refs/shelved/" branch))
            (new (concat "refs/heads/"
                         (if (string-match-p
                              "\\`[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}-"
                              branch)
                             (substring branch 11)
                             branch))))
        (magit-git "update-ref" new old "")
        (magit--rename-reflog-file old new)
        (magit-run-git "update-ref" "-d" old)))

    (define (magit--rename-reflog-file old new)
      (let* ((dir (magit-gitdir))
             (old (expand-file-name (concat "logs/" old) dir))
             (new (expand-file-name (concat "logs/" new) dir)))
        (when (file-exists-p old)
          (make-directory (file-name-directory new) #t)
          (rename-file old new #t))))

    ;;----------------------------------------------------------------
    ;; Configure - `:903'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-branch-configure (branch)
      "Configure a branch."
      :man-page "git-branch"
      #(:description (lambda ()
                       (concat (propertize "Configure " 'face 'transient-heading)
                               (propertize (transient-scope)
                                           'face 'magit-branch-local)))
        ("d" magit-branch.<branch>.description)
        ("u" magit-branch.<branch>.merge/remote)
        ("r" magit-branch.<branch>.rebase)
        ("p" magit-branch.<branch>.pushRemote))
      #("Configure repository defaults"
        ("R" magit-pull.rebase)
        ("P" magit-remote.pushDefault)
        ("B" "Update default branch" magit-update-default-branch
         :inapt-if-not magit-get-some-remote))
      #("Configure branch creation"
        ("a m" magit-branch.autoSetupMerge)
        ("a r" magit-branch.autoSetupRebase))
      (interactive
        (list (or (and (not (current-prefix-arg))
                       (not (and (*magit-branch-direct-configure*)
                                 (eq? transient-current-command 'magit-branch)))
                       (magit-get-current-branch))
                  (magit--read-branch-scope))))
      (transient-setup 'magit-branch-configure #f #f ':scope branch))

    (define (magit--read-branch-scope . obj-arg)
      (let ((obj (if (pair? obj-arg) (car obj-arg) #f)))
        (magit-read-local-branch
         (if obj
             (format "Set %s for branch"
                     (format (oref obj variable) "<name>"))
             "Configure branch"))))

    (transient-define-suffix magit-branch.<branch>.description (branch)
      "Edit the description of BRANCH."
      :class 'magit--git-variable
      :transient #f
      :variable "branch.%s.description"
      (interactive (list (oref transient-current-prefix scope)))
      (magit-run-git-with-editor "branch" "--edit-description" branch))

    (defclass magit--git-branch:upstream (magit--git-variable)
      ((format            :initform " %k %m %M\n   %r %R")
       (accessible-format :initform "%k %m is %M and %r is %R")))

    (transient-define-infix magit-branch.<branch>.merge/remote ()
      :class 'magit--git-branch:upstream)

    (cl-defmethod transient-init-value ((obj magit--git-branch:upstream))
      (when-let* ((branch (transient-scope))
                  (remote (magit-get "branch" branch "remote"))
                  (merge  (magit-get "branch" branch "merge")))
        (oset obj value (list remote merge))))

    (cl-defmethod transient-infix-read ((obj magit--git-branch:upstream))
      (if (oref obj value)
          (oset obj value #f)
          (magit-read-upstream-branch (transient-scope) "Upstream")))

    (cl-defmethod transient-infix-set ((obj magit--git-branch:upstream) refname)
      (magit-set-upstream-branch (transient-scope) refname)
      (oset obj value
            (and-let* ((branch (transient-scope))
                       (r (magit-get "branch" branch "remote"))
                       (m (magit-get "branch" branch "merge")))
              (list r m)))
      (magit-refresh))

    (cl-defmethod transient-format ((obj magit--git-branch:upstream))
      (let ((branch (transient-scope)))
        (format-spec
         (transient--get-format obj)
         (list (cons #\k (transient-format-key obj))
               (cons #\r (format "branch.%s.remote" branch))
               (cons #\m (format "branch.%s.merge" branch))
               (cons #\R (transient-format-value obj car))
               (cons #\M (transient-format-value obj cadr))))))

    (cl-defmethod transient-format-value ((obj magit--git-branch:upstream) key)
      (let ((value (key (oref obj value))))
        (if value
            (propertize value 'face 'transient-argument)
            (propertize "unset" 'face 'transient-inactive-argument))))

    (transient-define-infix magit-branch.<branch>.rebase ()
      :class 'magit--git-variable:choices
      :scope magit--read-branch-scope
      :variable "branch.%s.rebase"
      :fallback "pull.rebase"
      :choices '("true" "merges" "interactive" "false")
      :default "false")

    (transient-define-infix magit-branch.<branch>.pushRemote ()
      :class 'magit--git-variable:choices
      :scope magit--read-branch-scope
      :variable "branch.%s.pushRemote"
      :fallback "remote.pushDefault"
      :choices magit-list-remotes)

    (transient-define-infix magit-pull.rebase ()
      :class 'magit--git-variable:choices
      :variable "pull.rebase"
      :choices '("true" "merges" "interactive" "false")
      :default "false")

    (transient-define-infix magit-remote.pushDefault ()
      :class 'magit--git-variable:choices
      :variable "remote.pushDefault"
      :choices magit-list-remotes)

    (transient-define-infix magit-branch.autoSetupMerge ()
      :class 'magit--git-variable:choices
      :variable "branch.autoSetupMerge"
      :choices '("always" "true" "false")
      :default "true")

    (transient-define-infix magit-branch.autoSetupRebase ()
      :class 'magit--git-variable:choices
      :variable "branch.autoSetupRebase"
      :choices '("always" "local" "remote" "never")
      :default "never")
    ))
