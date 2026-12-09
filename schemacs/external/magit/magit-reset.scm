(define-library (schemacs external magit magit-reset)
  ;; GNU Magit's `lisp/magit-reset.el' (Magit 4.7.2), ported whole: the
  ;; `magit-reset' prefix and the seven reset commands.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Two prefix children are other libraries' commands, by symbol** -
  ;; `magit-branch-reset` (magit-branch.el) and `magit-file-checkout`
  ;; (magit-files.el). Emacs autoloads both; here a transient child is a
  ;; command symbol resolved through the command table, so the item is
  ;; live once its library has loaded. magit-branch imports this
  ;; library, and magit-files does not import it, so neither reference
  ;; can be an import here without a cycle on magit-branch's side.
  ;;
  ;; `git-commit-major-mode` is the parameter `*git-commit-major-mode*`
  ;; (a procedure), so the C's `(when ... (funcall ...))` is a call.
  (export magit-reset
          magit-reset-mixed magit-reset-soft magit-reset-hard
          magit-reset-keep magit-reset-index magit-reset-worktree
          magit-reset-quickly magit-reset-read-branch-or-commit
          magit-reset-internal)

  (import
    (scheme base)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs editfns) format)
    (only (schemacs subr) with-temp-buffer)
    (only (schemacs fns) concat)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs transient) transient-define-prefix)
    (only (schemacs external magit magit-section) magit--propertize-face)
    (only (schemacs external magit magit-git)
          magit-get-current-branch magit-read-branch-or-commit
          magit-rev-parse magit-with-temp-index magit-git-insert
          magit-call-git)
    (only (schemacs external magit magit-process) magit-run-git)
    (only (schemacs external magit magit-apply)
          magit-run-before-change-functions
          magit-run-after-apply-functions)
    (only (schemacs external magit magit-mode) magit-refresh)
    (only (schemacs external magit git-commit)
          *git-commit-major-mode* git-commit-setup-font-lock
          git-commit-save-message))

  (begin

    ;;----------------------------------------------------------------
    ;; Commands - `:31'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-reset ()
      "Reset the `HEAD', index and/or worktree to a previous state."
      :man-page "git-reset"
      #(#("Reset"
          ("b" "branch" magit-branch-reset)
          ("f" "file"   magit-file-checkout))
        #("Reset this"
          ("m" "mixed    (HEAD and index)" magit-reset-mixed)
          ("s" "soft     (HEAD only)"      magit-reset-soft)
          ("h" "hard     (HEAD, index and worktree)" magit-reset-hard)
          ("k" "keep     (HEAD and index, keeping uncommitted)" magit-reset-keep)
          ("i" "index    (only)"           magit-reset-index)
          ("w" "worktree (only)"           magit-reset-worktree))))

    (define-command (magit-reset-mixed commit)
      "Reset the `HEAD' and index to COMMIT, but not the working tree.
\n(git reset --mixed COMMIT)"
      (interactive (list (magit-reset-read-branch-or-commit "Reset %s to")))
      (magit-reset-internal "--mixed" commit))

    (define-command (magit-reset-soft commit)
      "Reset the `HEAD' to COMMIT, but not the index and working tree.
\n(git reset --soft COMMIT)"
      (interactive (list (magit-reset-read-branch-or-commit "Soft reset %s to")))
      (magit-reset-internal "--soft" commit))

    (define-command (magit-reset-hard commit)
      "Reset the `HEAD', index, and working tree to COMMIT.
\n(git reset --hard COMMIT)"
      (interactive (list (magit-reset-read-branch-or-commit
                          (concat (magit--propertize-face "Hard" 'bold)
                                  " reset %s to"))))
      (magit-reset-internal "--hard" commit))

    (define-command (magit-reset-keep commit)
      "Reset the `HEAD' and index to COMMIT, while keeping uncommitted changes.
\n(git reset --keep COMMIT)"
      (interactive (list (magit-reset-read-branch-or-commit "Reset %s to")))
      (magit-reset-internal "--keep" commit))

    (define-command (magit-reset-index commit)
      "Reset the index to COMMIT.
Keep the `HEAD' and working tree as-is, so if COMMIT refers to the
head this effectively unstages all changes.
\n(git reset COMMIT .)"
      (interactive (list (magit-read-branch-or-commit "Reset index to")))
      (magit-reset-internal #f commit "."))

    (define-command (magit-reset-worktree commit)
      "Reset the worktree to COMMIT.
Keep the `HEAD' and index as-is."
      (interactive (list (magit-read-branch-or-commit "Reset worktree to")))
      (magit-run-before-change-functions #f "reset")
      (magit-with-temp-index commit #f
        (magit-call-git "checkout-index" "--all" "--force"))
      (magit-run-after-apply-functions #f "reset")
      (magit-refresh))

    (define-command (magit-reset-quickly commit . hard-arg)
      "Reset the `HEAD' and index to COMMIT, and possibly the working tree.
With a prefix argument reset the working tree otherwise don't.
\n(git reset --mixed|--hard COMMIT)"
      (interactive (list (magit-reset-read-branch-or-commit
                          (if (current-prefix-arg)
                              (concat (magit--propertize-face "Hard" 'bold)
                                      " reset %s to")
                            "Reset %s to"))
                         (current-prefix-arg)))
      (magit-reset-internal (if (and (pair? hard-arg) (car hard-arg))
                                "--hard" "--mixed")
                            commit))

    (define (magit-reset-read-branch-or-commit prompt)
      "Prompt for and return a ref to reset HEAD to.

PROMPT is a format string, where either the current branch name
or \"detached head\" will be substituted for %s."
      (magit-read-branch-or-commit
       (format prompt (or (magit-get-current-branch) "detached head"))))

    (define (magit-reset-internal arg commit . path-arg)
      (let ((path (if (pair? path-arg) (car path-arg) #f)))
        (when (and (not (member arg '("--hard" #f)))
                   (equal? (magit-rev-parse commit)
                           (magit-rev-parse "HEAD~")))
          (with-temp-buffer
            (magit-git-insert "show" "-s" "--format=%B" "HEAD")
            (when (*git-commit-major-mode*)
              ((*git-commit-major-mode*)))
            (git-commit-setup-font-lock)
            (git-commit-save-message)))
        (let ((cmd (if (and (equal? commit "HEAD") (not arg)) "unstage" "reset")))
          (magit-run-before-change-functions #f cmd)
          (magit-run-git "reset" arg commit "--" path)
          (when (equal? cmd "unstage")
            (magit-run-after-apply-functions #f "unstage")))))
    ))
