(define-library (schemacs external magit magit-pull)
  ;; GNU Magit's `lisp/magit-pull.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **The fetch suffixes in the prefix resolve through the command
  ;; table**: they are magit-fetch.el's commands, autoloaded in Emacs
  ;; and registered here only once that library loads - Emacs's own
  ;; "suffix command not defined or autoloaded" until then.
  (export *magit-pull-or-fetch* magit-pull magit-pull-arguments
          magit-pull:--rebase magit-pull-from-pushremote
          magit-pull--pushbranch-description magit-pull-from-upstream
          magit-pull--upstream-description magit-pull-into-upstream
          magit-pull--upstreams magit-pull-branch)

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
    (only (schemacs core pcase) pcase-let pcase-let*)
    (only (schemacs fns) concat)
    (only (schemacs subr) user-error run-hooks)
    (only (schemacs editfns) format propertize)
    (only (schemacs process) set-process-sentinel process-status)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs transient)
          transient-define-prefix transient-define-suffix
          transient-define-infix transient-setup transient-args)
    (only (schemacs external magit magit-git)
          magit-get magit-get-current-branch magit-get-push-branch
          magit-get-push-remote magit-get-upstream-branch
          magit-split-branch-name magit-get-tracked
          magit-local-branch-p magit-remote-branch-p
          magit-list-remotes
          magit--unnamed-upstream-p magit--valid-upstream-p
          magit-read-remote-branch magit-read-upstream-branch
          magit-set-upstream-branch)
    (only (schemacs external magit magit-section) magit--propertize-face)
    (only (schemacs external magit magit-branch) magit-branch.<branch>.rebase
          magit-branch-configure)
    (only (schemacs external magit magit-remote)
          magit--push-remote-variable magit--select-push-remote)
    (only (schemacs external magit magit-process)
          *magit-credential-hook* magit-run-git-async magit-run-git-with-editor
          magit-this-process))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:31-37'.
    ;;----------------------------------------------------------------

    (define-custom *magit-pull-or-fetch* #f
      "Whether `magit-pull' also offers some fetch suffixes."
      :package-version '(magit . "3.0.0")
      :group 'magit-commands
      :type 'boolean)

    ;;----------------------------------------------------------------
    ;; Commands - `:41-222'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-pull ()
      "Pull from another repository."
      :man-page "git-pull"
      :incompatible '(("--ff-only" "--rebase=true" "--rebase=merges"
                       "--rebase=interactive"))
      #(:description
        (lambda () (if (*magit-pull-or-fetch*) "Pull arguments" "Arguments"))
        ("-f" "Fast-forward only" "--ff-only")
        ("-r" magit-pull:--rebase)
        ("-A" "Autostash" "--autostash" :level 7)
        ("-F" "Force" ("-f" "--force")))
      #(:description
        (lambda ()
          (let ((branch (magit-get-current-branch)))
            (if branch
                (concat
                 (propertize "Pull into " 'face 'transient-heading)
                 (propertize branch       'face 'magit-branch-local)
                 (propertize " from"      'face 'transient-heading))
                (propertize "Pull from" 'face 'transient-heading))))
        ("p" magit-pull-from-pushremote)
        ("u" magit-pull-from-upstream)
        ("e" "elsewhere"         magit-pull-branch))
      #(:description
        (lambda ()
          (format (propertize "Pull into %s from" 'face 'transient-heading)
                  (magit-get-upstream-branch)))
        ("U" magit-pull-into-upstream :level 7))
      #("Fetch from"
        :if-non-nil *magit-pull-or-fetch*
        ("f" "remotes"           magit-fetch-all-no-prune)
        ("F" "remotes and prune" magit-fetch-all-prune))
      #("Fetch"
        :if-non-nil *magit-pull-or-fetch*
        ("o" "another branch"    magit-fetch-branch)
        ("s" "explicit refspec"  magit-fetch-refspec)
        ("m" "submodules"        magit-fetch-modules))
      #("Configure"
        ("r" magit-branch.<branch>.rebase :if magit-get-current-branch)
        ("C" "variables..." magit-branch-configure))
      (interactive '())
      (transient-setup 'magit-pull #f #f ':scope (magit-get-current-branch)))

    (define (magit-pull-arguments)
      (transient-args 'magit-pull))

    (transient-define-infix magit-pull:--rebase ()
      :class 'transient-option
      :description "Rebase local commits"
      :argument "--rebase="
      :shortarg "-r"
      :choices '("true" "merges" "interactive" "false"))

    ;; The two descriptions and `magit-pull--upstreams` sit above the
    ;; suffixes that name them: a `:description`/`:if` slot value is the
    ;; procedure and must exist when the macro's expansion runs.
    (define (magit-pull--pushbranch-description)
      ;; Also used by `magit-rebase-onto-pushremote'.
      (let* ((branch (magit-get-current-branch))
             (target (magit-get-push-branch branch #t))
             (remote (magit-get-push-remote branch))
             (v (magit--push-remote-variable branch #t)))
        (cond (target)
              ((member remote (magit-list-remotes))
               (format "%s, replacing non-existent" v))
              (remote
               (format "%s, replacing invalid" v))
              ((format "%s, setting that" v)))))

    (transient-define-suffix magit-pull-from-pushremote (args)
      "Pull from the push-remote of the current branch.

With a prefix argument or when the push-remote is either not
configured or unusable, then let the user first configure the
push-remote."
      :if magit-get-current-branch
      :description magit-pull--pushbranch-description
      (interactive (list (magit-pull-arguments)))
      (let* ((sel (magit--select-push-remote "pull from there"))
             (branch (car sel))
             (remote (cadr sel)))
        (run-hooks *magit-credential-hook*)
        (magit-run-git-with-editor "pull" args remote branch)))

    (define (magit-pull--upstream-description)
      (and-let ((branch (magit-get-current-branch)))
        (or (magit-get-upstream-branch branch)
            (let ((remote (magit-get "branch" branch "remote"))
                  (merge  (magit-get "branch" branch "merge"))
                  (u (magit--propertize-face "@{upstream}" 'bold)))
              (cond
                ((magit--unnamed-upstream-p remote merge)
                 (format "%s of %s"
                         (magit--propertize-face merge 'magit-branch-remote)
                         (magit--propertize-face remote 'bold)))
                ((magit--valid-upstream-p remote merge)
                 (concat u ", replacing non-existent"))
                ((or remote merge)
                 (concat u ", replacing invalid"))
                ((concat u ", setting that")))))))

    (transient-define-suffix magit-pull-from-upstream (args)
      "Pull from the upstream of the current branch.

With a prefix argument or when the upstream is either not
configured or unusable, then let the user first configure
the upstream."
      :if magit-get-current-branch
      :description magit-pull--upstream-description
      (interactive (list (magit-pull-arguments)))
      (let* ((branch (or (magit-get-current-branch)
                         (user-error "No branch is checked out")))
             (remote (magit-get "branch" branch "remote"))
             (merge  (magit-get "branch" branch "merge")))
        (when (or (current-prefix-arg)
                  (not (or (magit-get-upstream-branch branch)
                           (magit--unnamed-upstream-p remote merge))))
          (magit-set-upstream-branch
           branch (magit-read-upstream-branch
                   branch (format "Set upstream of %s and pull from there" branch)))
          (set! remote (magit-get "branch" branch "remote"))
          (set! merge  (magit-get "branch" branch "merge")))
        (run-hooks *magit-credential-hook*)
        (magit-run-git-with-editor "pull" args remote merge)))


    (define (magit-pull--upstreams)
      (and-let* ((up1 (magit-get-upstream-branch))
                 (_   (magit-local-branch-p up1))
                 (up2 (magit-get-upstream-branch up1))
                 (_   (magit-remote-branch-p up2)))
        (cons up1 up2)))

    (transient-define-suffix magit-pull-into-upstream ()
      "Update the upstream of the current branch from its own upstream.

If the upstream of the current branch is a local branch, and the
upstream of that is a remote branch, then update the local upstream.
This makes it possible to update the upstream branch, without having
to first check it out."
      :if (llama magit-pull--upstreams)
      :description (llama cdr (magit-pull--upstreams))
      (interactive '())
      (let ((upstreams (magit-pull--upstreams)))
        (if upstreams
            (let* ((up1 (car upstreams))
                   (up2 (cdr upstreams))
                   (split (magit-split-branch-name up2))
                   (remote (car split))
                   (branch (cdr split)))
              (magit-run-git-async "fetch" remote branch)
              (set-process-sentinel
               magit-this-process
               (lambda (process _event)
                 (when (memq (process-status process) '(exit signal))
                   (magit-run-git-async "update-ref" (concat "refs/heads/" up1)
                                        "FETCH_HEAD")))))
            (user-error "Cannot perform background update of upstream branch"))))


    (define-command (magit-pull-branch source args)
      "Pull from a branch read in the minibuffer."
      (interactive (list (magit-read-remote-branch "Pull" #f #f #f #t)
                         (magit-pull-arguments)))
      (run-hooks *magit-credential-hook*)
      (let ((tracked (magit-get-tracked source)))
        (magit-run-git-with-editor "pull" args (car tracked) (cdr tracked))))))
