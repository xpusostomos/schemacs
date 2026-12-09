(define-library (schemacs external magit magit-merge)
  ;; GNU Magit's `lisp/magit-merge.el' (Magit 4.7.2), ported whole: the
  ;; merge prefix and its argument machinery, the eight merge commands,
  ;; the conflict-side checkout, the utilities and the merge-log
  ;; section.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Placement**: Emacs defines the Utilities and Sections sections
  ;; after the commands; here the utilities come first, because a
  ;; Scheme library compiles in order and `magit-merge-assert' is
  ;; called by commands above its Emacs position. The prefix is
  ;; likewise last, after the argument definitions it names with call
  ;; forms.
  ;;
  ;; **Seams**: `magit-git-push' (magit-push.el), and magit-branch's
  ;; `magit-branch-maybe-delete-pr-remote' and
  ;; `magit-branch-unset-pushRemote' are `declare-function`s in Emacs;
  ;; here they are parameters that signal until their libraries are
  ;; ported.
  (export magit-sequencer-continue magit-sequencer-skip
          magit-sequencer-abort magit-sequencer-in-progress-p
          magit-merge-in-progress-p magit--merge-range magit-merge-assert
          magit-checkout-stage magit-checkout-read-stage
          magit-merge magit-merge-arguments magit-merge:--strategy
          magit-merge:--strategy-option magit-merge-plain
          magit-merge-editmsg magit-merge-nocommit magit-merge-dissolve
          magit-merge-absorb magit-merge-squash magit-merge-preview
          magit-merge-abort magit-insert-merge-log
          *magit-git-push-function*
          *magit-branch-maybe-delete-pr-remote-function*
          *magit-branch-unset-pushRemote-function*)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (only (guile) format) (format %gformat))
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let))
    (only (schemacs external cond-let cond-let) cond-let cond-let*)
    (only (schemacs core cl-lib) cl-pushnew)
    (only (schemacs core subr-x) string-join)
    (only (schemacs core syntax-macros) when-e)
    (only (schemacs subr) zerop user-error)
    (only (schemacs fns) mapcar delete concat)
    (only (schemacs editfns) format message)
    (only (schemacs files) file-exists-p expand-file-name)
    (only (schemacs process) set-process-sentinel process-status
          process-exit-status process-put)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs minibuffer) yes-or-no-p)
    (only (schemacs transient) transient-define-prefix
          transient-define-argument transient-args)
    (only (schemacs buffer) current-buffer)
    (only (schemacs external magit magit-base)
          magit-confirm magit-read-char-case magit-verbose-messages
          magit-file-lines)
    (only (schemacs external magit magit-git)
          magit-gitdir magit-get-current-branch magit-rev-parse
          magit-rev-verify magit-get-shortname magit-merge-base
          magit-main-branch magit-get-push-branch
          magit-get-local-upstream-branch magit-read-other-local-branch
          magit-read-other-branch-or-commit
          magit-read-other-branches-or-commits magit-file-status
          magit-unmerged-files magit-tracked-files
          magit-anything-modified-p magit-get
          magit-rev-ancestor-p)
    (only (schemacs external magit magit-files) magit-read-file-hist)
    (only (schemacs external magit magit-diff)
          magit-merge-preview-setup-buffer magit-diff:--diff-algorithm)
    (only (schemacs external magit magit-process)
          magit-run-git-async magit-run-git-with-editor magit-call-git
          magit-run-git magit-process-sentinel magit-this-process)
    (only (schemacs external magit magit-log)
          magit--insert-log magit-buffer-log-args)
    (only (schemacs external magit magit-section)
          magit-insert-section magit-insert-heading)
    (only (schemacs external magit magit)
          magit:--gpg-sign magit:--signoff))

  (begin

    ;;----------------------------------------------------------------
    ;; Seams (`declare-function' in the C)
    ;;----------------------------------------------------------------

    (define *magit-git-push-function* (make-parameter #f))
    (define *magit-branch-maybe-delete-pr-remote-function*
      (make-parameter #f))
    (define *magit-branch-unset-pushRemote-function* (make-parameter #f))

    ;;----------------------------------------------------------------
    ;; Utilities (`magit-merge.el:262-292'), moved up - see the header
    ;;----------------------------------------------------------------

    (define (magit-merge-in-progress-p)
      (file-exists-p (expand-file-name "MERGE_HEAD" (magit-gitdir))))

    (define (magit--merge-range . rest)
      (let ((head (and (pair? rest) (car rest))))
        (unless head
          (set! head (magit-get-shortname
                      (car (magit-file-lines
                            (expand-file-name "MERGE_HEAD"
                                              (magit-gitdir)))))))
        (and head
             (concat (magit-merge-base "HEAD" head "--octopus")
                     ".." head))))

    (define (magit-merge-assert)
      (or (not (magit-anything-modified-p #t))
          (magit-confirm 'merge-dirty
            "Merging with dirty worktree is risky.  Continue")))

    (define (magit-checkout-read-stage file)
      (magit-read-char-case (format "For %s checkout: " file) #t
        (#\o "[o]ur stage"   "--ours")
        (#\t "[t]heir stage" "--theirs")
        (#\c (if (magit-verbose-messages)
                 "restore [c]onflict"
                 "[c]onflict")
             "--merge")))

    ;;----------------------------------------------------------------
    ;; Commands (`magit-merge.el:84-260')
    ;;----------------------------------------------------------------

    (define-command (magit-merge-plain rev . rest)
      "Merge commit REV into the current branch; using default message.

Unless there are conflicts or a prefix argument is used create a
merge commit using a generic commit message and without letting
the user inspect the result.  With a prefix argument pretend the
merge failed to give the user the opportunity to inspect the
merge.

To create an octopus-merge, separate branches with commas.

\(git merge --no-edit|--no-commit [ARGS] REV)"
      (interactive (list (magit-read-other-branches-or-commits "Merge")
                         (magit-merge-arguments)
                         (current-prefix-arg)))
      (let ((args (and (pair? rest) (car rest)))
            (nocommit (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (magit-merge-assert)
        (magit-run-git-async "merge"
                             (if nocommit "--no-commit" "--no-edit")
                             args rev)))

    (define-command (magit-merge-editmsg rev . rest)
      "Merge commit REV into the current branch; and edit message.

Perform the merge and prepare a commit message but let the user
edit it.

To create an octopus-merge, separate branches with commas.

\(git merge --edit --no-ff [ARGS] REV)"
      (interactive (list (magit-read-other-branches-or-commits "Merge")
                         (magit-merge-arguments)))
      (let ((args (if (pair? rest) (car rest) '())))
        (magit-merge-assert)
        (cl-pushnew "--no-ff" args ':test equal?)
        (magit-run-git-with-editor "merge" "--edit"
                                   (delete "--ff-only" args) rev)))

    (define-command (magit-merge-nocommit rev . rest)
      "Merge commit REV into the current branch; pretending it failed.

Pretend the merge failed to give the user the opportunity to
inspect the merge and change the commit message.

To create an octopus-merge, separate branches with commas.

\(git merge --no-commit --no-ff [ARGS] REV)"
      (interactive (list (magit-read-other-branches-or-commits "Merge")
                         (magit-merge-arguments)))
      (let ((args (if (pair? rest) (car rest) '())))
        (magit-merge-assert)
        (cl-pushnew "--no-ff" args ':test equal?)
        (magit-run-git-async "merge" "--no-commit" args rev)))

    (define-command (magit-merge-dissolve branch . rest)
      "Merge the current branch into BRANCH and remove the former.

Before merging, force push the source branch to its push-remote,
provided the respective remote branch already exists, ensuring
that the respective pull-request (if any) won't get stuck on some
obsolete version of the commits that are being merged.  Finally
if `forge-branch-pullreq' was used to create the merged branch,
then also remove the respective remote branch."
      (interactive
       (list (let ((branch (magit-get-current-branch)))
               (magit-read-other-local-branch
                (format "Merge `%s' into"
                        (or branch (magit-rev-parse "HEAD")))
                #f
                (and branch (magit-get-local-upstream-branch branch))))
             (magit-merge-arguments)))
      (let ((args (if (pair? rest) (car rest) #f))
            (current (magit-get-current-branch))
            (head (magit-rev-parse "HEAD")))
        (when (zerop (magit-call-git "checkout" branch))
          (if current
              (magit--merge-absorb current args)
              (magit-run-git-with-editor "merge" args head)))))

    (define-command (magit-merge-absorb branch . rest)
      "Merge BRANCH into the current branch and remove the former.

Before merging, force push the source branch to its push-remote,
provided the respective remote branch already exists, ensuring
that the respective pull-request (if any) won't get stuck on some
obsolete version of the commits that are being merged.  Finally
if `forge-branch-pullreq' was used to create the merged branch,
then also remove the respective remote branch."
      (interactive (list (magit-read-other-local-branch "Absorb branch")
                         (magit-merge-arguments)))
      (magit--merge-absorb branch (if (pair? rest) (car rest) #f)))

    (define (magit--merge-absorb branch args . rest)
      ;; `msg', not the C's `message': the body's `(message ...)' is the
      ;; function, which a same-named Lisp-1 variable would shadow.
      (let ((msg (and (pair? rest) (car rest))))
        (when (equal? branch (magit-main-branch))
          (unless (yes-or-no-p
                   (format "Do you really want to merge `%s' into another branch? "
                           branch))
            (user-error "Abort")))
        (cond-let
          (#(target (magit-get-push-branch branch #t))
           (let ((f (*magit-git-push-function*)))
             (if f
                 (f branch target (list "--force-with-lease"))
                 (error "magit-git-push: (schemacs external magit magit-push) is not ported")))
           (set-process-sentinel
            magit-this-process
            (lambda (process event)
              (when (memq (process-status process) '(exit signal))
                (if (not (zerop (process-exit-status process)))
                    (magit-process-sentinel process event)
                    (begin
                      (process-put process 'inhibit-refresh #t)
                      (magit-process-sentinel process event)
                      (magit--merge-absorb-1 branch args))))
              (when msg
                (message msg)))))
          (#t
           (magit--merge-absorb-1 branch args)))))

    (define (magit--merge-absorb-1 branch args)
      (let ((pr (magit-get "branch" branch "pullRequest")))
        (if pr
            (magit-run-git-async
             "merge" args "-m"
             (format "Merge branch '%s'%s [#%s]"
                     branch
                     (let ((current (magit-get-current-branch)))
                       (if (equal? current (magit-main-branch))
                           ""
                           (format " into %s" current)))
                     pr)
             branch)
            (magit-run-git-async "merge" args "--no-edit" branch)))
      (set-process-sentinel
       magit-this-process
       (lambda (process event)
         (when (memq (process-status process) '(exit signal))
           (if (> (process-exit-status process) 0)
               (magit-process-sentinel process event)
               (begin
                 (process-put process 'inhibit-refresh #t)
                 (magit-process-sentinel process event)
                 (let ((f1 (*magit-branch-maybe-delete-pr-remote-function*))
                       (f2 (*magit-branch-unset-pushRemote-function*)))
                   (if f1
                       (f1 branch)
                       (error "magit-branch-maybe-delete-pr-remote: (schemacs external magit magit-branch) is not ported"))
                   (if f2
                       (f2 branch)
                       (error "magit-branch-unset-pushRemote: (schemacs external magit magit-branch) is not ported")))
                 (magit-run-git "branch" "-D" branch)))))))

    (define-command (magit-merge-squash rev)
      "Squash commit REV into the current branch; don't create a commit.
\n\(git merge --squash REV)"
      (interactive (list (magit-read-other-branch-or-commit "Squash")))
      (magit-merge-assert)
      (magit-run-git-async "merge" "--squash" rev))

    (define-command (magit-merge-preview rev)
      "Preview result of merging REV into the current branch."
      (interactive (list (magit-read-other-branch-or-commit "Preview merge")))
      (magit-merge-preview-setup-buffer rev))

    (define-command (magit-merge-abort)
      "Abort the current merge operation.
\n\(git merge --abort)"
      (interactive '())
      (unless (file-exists-p (expand-file-name "MERGE_HEAD" (magit-gitdir)))
        (user-error "No merge in progress"))
      (magit-confirm 'abort-merge)
      (magit-run-git-async "merge" "--abort"))

    (define-command (magit-checkout-stage file arg)
      "During a conflict checkout and stage side, or restore conflict."
      (interactive
       (let ((file (magit-completing-read "Checkout file"
                                          (magit-tracked-files) #f
                                          'any #f
                                          magit-read-file-hist
                                          (magit-current-file))))
         (cond ((member file (magit-unmerged-files))
                (list file (magit-checkout-read-stage file)))
               ((yes-or-no-p (format "Restore conflicts in %s? " file))
                (list file "--merge"))
               (else (user-error "Quit")))))
      (let* ((entry (car (magit-file-status file)))
             (status (cons arg
                           (if (pair? entry) (cddr entry) '())))
             (s0 (car status))
             (s1 (and (pair? (cdr status)) (cadr status)))
             (s2 (and (pair? (cddr status)) (car (cddr status)))))
        (cond
         ((or (and (equal? s0 "--ours") (equal? s1 68))
              (and (equal? s0 "--ours") (equal? s1 85) (equal? s2 65))
              (and (equal? s0 "--theirs") (equal? s2 68))
              (and (equal? s0 "--theirs") (equal? s1 65) (equal? s2 85)))
          (magit-run-git "rm" "--" file))
         (else
          (if (equal? arg "--merge")
              ;; This fails if the file was deleted on one
              ;; side.  And we cannot do anything about it.
              (magit-run-git "checkout" "--merge" "--" file)
              (begin
                (magit-call-git "checkout" arg "--" file)
                (magit-run-git "add" "-u" "--" file)))))))

    ;;----------------------------------------------------------------
    ;; The arguments and the prefix (`magit-merge.el:37-82')
    ;;----------------------------------------------------------------

    (define (magit-merge-arguments)
      (transient-args 'magit-merge))

    (transient-define-argument magit-merge:--strategy ()
      :description "Strategy"
      :class 'transient-option
      :key "-s"
      :argument "--strategy="
      :choices '("resolve" "recursive" "octopus" "ours" "subtree"))

    (transient-define-argument magit-merge:--strategy-option ()
      :description "Strategy Option"
      :class 'transient-option
      :key "-X"
      :argument "--strategy-option="
      :choices '("ours" "theirs" "patience"))

    (transient-define-prefix magit-merge ()
      "Merge branches."
      :man-page "git-merge"
      :incompatible '(("--ff-only" "--no-ff"))
      #("Arguments"
        :if-not magit-merge-in-progress-p
        ("-f" "Fast-forward only" "--ff-only")
        ("-n" "No fast-forward"   "--no-ff")
        (magit-merge:--strategy)
        (5 magit-merge:--strategy-option)
        (5 "-b" "Ignore changes in amount of whitespace"
           "-Xignore-space-change")
        (5 "-w" "Ignore whitespace when comparing lines"
           "-Xignore-all-space")
        (5 magit-diff:--diff-algorithm :argument "-Xdiff-algorithm=")
        (magit:--gpg-sign)
        (magit:--signoff))
      #("Actions"
        :if-not magit-merge-in-progress-p
        #(("m" "Merge"                  magit-merge-plain)
          ("e" "Merge and edit message" magit-merge-editmsg)
          ("n" "Merge but don't commit" magit-merge-nocommit)
          ("a" "Absorb"                 magit-merge-absorb))
        #(("p" "Preview merge"          magit-merge-preview)
          ""
          ("s" "Squash merge"           magit-merge-squash)
          ("d" "Dissolve"               magit-merge-dissolve)))
      #("Actions"
        :if magit-merge-in-progress-p
        ("m" "Commit merge" magit-commit-create)
        ("a" "Abort merge"  magit-merge-abort)))

    ;;----------------------------------------------------------------
    ;; Sections (`magit-merge.el:297-317')
    ;;----------------------------------------------------------------

    (define (magit-insert-merge-log)
      "Insert section for the on-going merge.
Display the heads that are being merged.
If no merge is in progress, do nothing."
      (when (magit-merge-in-progress-p)
        (let* ((heads (mapcar magit-get-shortname
                              (magit-file-lines
                               (expand-file-name "MERGE_HEAD"
                                                 (magit-gitdir)))))
               (range (magit--merge-range (car heads))))
          (magit-insert-section (unmerged range)
            (magit-insert-heading
             (format "Merging %s:" (string-join heads ", ")))
            (magit--insert-log #f range
              (let ((args (magit-buffer-log-args)))
                (unless (member "--decorate=full"
                                (magit-buffer-log-args))
                  (set! args (cons "--decorate=full" args)))
                args))))))
  ))
