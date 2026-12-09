(define-library (schemacs external magit magit-fetch)
  ;; GNU Magit's `lisp/magit-fetch.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  (export magit-fetch magit-fetch-arguments magit-git-fetch
          magit-fetch-from-pushremote magit-fetch--pushremote-description
          magit-fetch-from-upstream magit-fetch-other magit-fetch-branch
          magit-fetch-refspec magit-fetch-all magit-fetch-all-prune
          magit-fetch-all-no-prune magit-fetch-modules)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (schemacs external llama llama)
    (only (schemacs core syntax-macros) push)
    (only (schemacs fns) concat)
    (only (schemacs subr) user-error run-hooks)
    (only (schemacs editfns) format message)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs transient)
          transient-define-prefix transient-define-suffix
          transient-setup transient-args transient-read-number-N+)
    (only (schemacs external magit magit-git)
          magit-get magit-get-push-branch magit-get-push-remote
          magit-get-current-branch magit-get-current-remote
          magit-set magit-list-remotes
          magit-read-remote magit-read-remote-or-url magit-read-remote-branch
          magit-read-refspec magit-with-toplevel)
    (only (schemacs external magit magit-branch) magit-branch-configure)
    (only (schemacs external magit magit-remote) magit--push-remote-variable)
    (only (schemacs external magit magit-process)
          *magit-credential-hook* magit-run-git-async))

  (begin

    ;;----------------------------------------------------------------
    ;; Commands - `:29-204'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-fetch ()
      "Fetch from another repository."
      :man-page "git-fetch"
      #("Arguments"
        ("-p" "Prune deleted branches" ("-p" "--prune"))
        ("-t" "Fetch all tags" ("-t" "--tags"))
        ("-u" "Fetch full history" "--unshallow" :level 7)
        ("-F" "Force" ("-f" "--force")))
      #("Fetch from"
        ("p" magit-fetch-from-pushremote)
        ("u" magit-fetch-from-upstream)
        ("e" "elsewhere"        magit-fetch-other)
        ("a" "all remotes"      magit-fetch-all))
      #("Fetch"
        ("o" "another branch"   magit-fetch-branch)
        ("r" "explicit refspec" magit-fetch-refspec)
        ("m" "submodules"       magit-fetch-modules))
      #("Configure"
        ("C" "variables..." magit-branch-configure)))

    (define (magit-fetch-arguments)
      (transient-args 'magit-fetch))

    (define (magit-git-fetch remote args)
      (run-hooks *magit-credential-hook*)
      (magit-run-git-async "fetch" remote args))

    ;; `magit-fetch--pushremote-description` sits above its suffix: a
    ;; `:description` slot value is the procedure and must exist when the
    ;; macro's expansion runs (the `:reader` rule).
    (define (magit-fetch--pushremote-description)
      (let* ((branch (magit-get-current-branch))
             (remote (magit-get-push-remote branch))
             (v (magit--push-remote-variable branch #t)))
        (cond
          ((member remote (magit-list-remotes)) remote)
          (remote
           (format "%s, replacing invalid" v))
          ((format "%s, setting that" v)))))

    (transient-define-suffix magit-fetch-from-pushremote (args)
      "Fetch from the current push-remote.

With a prefix argument or when the push-remote is either not
configured or unusable, then let the user first configure the
push-remote."
      :description magit-fetch--pushremote-description
      (interactive (list (magit-fetch-arguments)))
      (let ((remote (magit-get-push-remote)))
        (when (or (current-prefix-arg)
                  (not (member remote (magit-list-remotes))))
          (let ((var (magit--push-remote-variable)))
            (set! remote
                  (magit-read-remote (format "Set %s and fetch from there" var)))
            (magit-set remote var)))
        (magit-git-fetch remote args)))


    (transient-define-suffix magit-fetch-from-upstream (remote args)
      "Fetch from the \"current\" remote, usually the upstream.

If the upstream is configured for the current branch and names
an existing remote, then use that.  Otherwise try to use another
remote: If only a single remote is configured, then use that.
Otherwise if a remote named \"origin\" exists, then use that.

If no remote can be determined, then this command is not available
from the `magit-fetch' transient prefix and invoking it directly
results in an error."
      :if (llama magit-get-current-remote #t)
      :description (llama magit-get-current-remote #t)
      (interactive (list (magit-get-current-remote #t)
                         (magit-fetch-arguments)))
      (unless remote
        (error "The \"current\" remote could not be determined"))
      (magit-git-fetch remote args))

    (define-command (magit-fetch-other remote args)
      "Fetch from another repository."
      (interactive (list (magit-read-remote "Fetch remote")
                         (magit-fetch-arguments)))
      (magit-git-fetch remote args))

    (define-command (magit-fetch-branch remote branch args)
      "Fetch a BRANCH from a REMOTE."
      (interactive
       (let ((remote (magit-read-remote-or-url "Fetch from remote or url")))
         (list remote
               (magit-read-remote-branch "Fetch branch" remote)
               (magit-fetch-arguments))))
      (magit-git-fetch remote (cons branch args)))

    (define-command (magit-fetch-refspec remote refspec args)
      "Fetch a REFSPEC from a REMOTE."
      (interactive
       (let ((remote (magit-read-remote-or-url "Fetch from remote or url")))
         (list remote
               (magit-read-refspec "Fetch using refspec" remote)
               (magit-fetch-arguments))))
      (magit-git-fetch remote (cons refspec args)))

    (define-command (magit-fetch-all args)
      "Fetch from all remotes."
      (interactive (list (magit-fetch-arguments)))
      (magit-git-fetch #f (cons "--all" args)))

    (define-command (magit-fetch-all-prune)
      "Fetch from all remotes, and prune.
Prune remote tracking branches for branches that have been
removed on the respective remote."
      (interactive '())
      (run-hooks *magit-credential-hook*)
      (magit-run-git-async "remote" "update" "--prune"))

    (define-command (magit-fetch-all-no-prune)
      "Fetch from all remotes."
      (interactive '())
      (run-hooks *magit-credential-hook*)
      (magit-run-git-async "remote" "update"))

    (transient-define-prefix magit-fetch-modules (&optional transient args)
      "Fetch all populated submodules.

Fetching is done using \"git fetch --recurse-submodules\", which
means that the super-repository and recursively all submodules
are also fetched.

To set and potentially save other arguments invoke this command
with a prefix argument."
      :man-page "git-fetch"
      :value (list "--verbose" "--jobs=4")
      #("Arguments"
        ("-v" "verbose"        "--verbose")
        ("-j" "number of jobs" "--jobs=" :reader transient-read-number-N+))
      #("Action"
        ("m" "fetch modules" magit-fetch-modules))
      (interactive (if (current-prefix-arg)
                       (list #t)
                       (list #f (transient-args 'magit-fetch-modules))))
      (if transient
          (transient-setup 'magit-fetch-modules)
          (begin
            (magit-with-toplevel
              (magit-run-git-async "fetch" "--recurse-submodules" args))
            ;; Tried anyway; a future Git release may fix this defect.
            (unless (magit-list-remotes)
              (message "Cannot fetch modules if super-repository has no remotes")))))))
