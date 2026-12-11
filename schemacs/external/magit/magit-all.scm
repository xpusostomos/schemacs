(define-library (schemacs external magit magit-all)
  ;; The assembly `magit.el` performs at its end: its
  ;; `(cl-eval-when (load eval) (require 'magit-status) ...)` block.
  ;;
  ;; **Why a second library.** A Guile library cannot require in the
  ;; middle of another library's body, and `magit.el`'s own file here
  ;; is `magit.scm`, which every command library imports for the faces
  ;; it defines - so `magit.scm` importing the commands back would
  ;; close an import cycle. This library is the `require` block, and
  ;; nothing imports it but a user (or a front end) that wants the
  ;; whole of Magit loaded.
  (export)
  (import
    (scheme base)
    (schemacs external magit magit)
    (schemacs external magit magit-core)
    (schemacs external magit magit-status)
    (schemacs external magit magit-refs)
    (schemacs external magit magit-files)
    (schemacs external magit magit-reset)
    (schemacs external magit magit-branch)
    (schemacs external magit magit-merge)
    (schemacs external magit magit-tag)
    (schemacs external magit magit-worktree)
    (schemacs external magit magit-notes)
    (schemacs external magit magit-sequence)
    (schemacs external magit magit-commit)
    (schemacs external magit magit-remote)
    (schemacs external magit magit-clone)
    (schemacs external magit magit-fetch)
    (schemacs external magit magit-pull)
    (schemacs external magit magit-push)
    (schemacs external magit magit-bisect)
    (schemacs external magit magit-stash)
    (schemacs external magit magit-blame)
    (schemacs external magit magit-bookmark)
    (schemacs external magit magit-submodule)
    (schemacs external magit magit-patch)
    (schemacs external magit magit-subtree)
    (schemacs external magit magit-gitignore)
    (schemacs external magit magit-sparse-checkout)
    (schemacs external magit magit-extras)
    (schemacs external magit magit-dired)
    (schemacs external magit git-rebase)
    (schemacs external magit magit-wip)
    (schemacs external magit magit-repos)
    (schemacs external magit magit-ediff)
    (schemacs external magit git-commit)
    ;; The library of each seam below, for the parameters this file
    ;; installs (the libraries above do not all export them upward).
    (only (schemacs command) call-interactively command-record-named)
    (only (schemacs external magit magit-apply)
          *magit-am-function* *magit-patch-apply-function*
          *magit-submodule-add-1-function*
          *magit-submodule-read-name-for-path-function*
          *magit-checkout-stage-function* *magit-checkout-read-stage-function*
          *smerge-functions*)
    (only (schemacs external magit magit-diff)
          *magit-merge-in-progress-p-function* *magit--merge-range-function*
          *magit-commit-message-buffer-function*
          *magit-commit-diff--show-function*
          *smerge-start-session-function*)
    (only (schemacs external magit magit-git)
          *magit-current-blame-chunk-function*)
    (only (schemacs external magit magit-log)
          *magit-insert-head-branch-header-function*
          *magit-insert-upstream-branch-header-function*
          *magit-rebase--get-state-lines-function*)
    (only (schemacs external magit magit-mode) *magit--blob-cache-zap*)
    (only (schemacs external magit magit-extras)
          *magit--insert-modules-overview-function*)
    (only (schemacs vc smerge-mode)
          smerge-start-session smerge-match-conflict
          smerge-keep-current smerge-keep-upper smerge-keep-base
          smerge-keep-lower smerge-keep-all smerge-begin-re))
  (begin
    ;;----------------------------------------------------------------
    ;; The seams, installed.
    ;;
    ;; GNU Magit crosses between its libraries with plain function
    ;; calls: Emacs has one obarray, so `magit-diff' may call
    ;; `magit-stash-show' although `magit-stash' requires `magit-diff'
    ;; (and not the other way round).  Here every such crossing is a
    ;; parameter, because a Scheme library cannot import a library
    ;; that imports it; each parameter's default signals and names the
    ;; library that would install it.
    ;;
    ;; **This file is where that happens.**  It is the `(require
    ;; 'magit)' block - every library is loaded by the imports above -
    ;; so it is the one place that can see both sides.  A caller that
    ;; loads a single library still gets the signalling default, which
    ;; now means "not loaded", not "not ported".  The libraries that
    ;; can install their own seams (magit-process's runners,
    ;; magit-stash's `magit-stash-show', magit-files' blob seams)
    ;; still do; this block fills the rest.
    ;;--------------------------------------------------------------
    (*magit-stash-apply-function* magit-stash-apply)
    (*magit-commit-amend-assert-function* magit-commit-amend-assert)
    (*magit--select-push-remote-function* magit--select-push-remote)
    (*magit-branch-read-args-function* magit-branch-read-args)
    (*magit-pull--pushbranch-description-function*
     magit-pull--pushbranch-description)
    (*magit-git-push-function* magit-git-push)
    (*magit-branch-unset-pushRemote-function* magit-branch-unset-pushRemote)
    (*magit-branch-maybe-delete-pr-remote-function*
     magit-branch-maybe-delete-pr-remote)
    (*magit-git-fetch-function* magit-git-fetch)
    (*magit-merge-in-progress-p-function* magit-merge-in-progress-p)
    (*magit--merge-range-function* magit--merge-range)
    (*magit-commit-message-buffer-function* magit-commit-message-buffer)
    (*magit-commit-diff--show-function* magit-commit-diff--show)
    (*magit-insert-head-branch-header-function*
     magit-insert-head-branch-header)
    (*magit-insert-upstream-branch-header-function*
     magit-insert-upstream-branch-header)
    (*magit-rebase--get-state-lines-function* magit-rebase--get-state-lines)
    (*magit-current-blame-chunk-function* magit-current-blame-chunk)
    (*magit-submodule-add-1-function* magit-submodule-add-1)
    (*magit-submodule-read-name-for-path-function*
     magit-submodule-read-name-for-path)
    (*magit-checkout-stage-function* magit-checkout-stage)
    (*magit-checkout-read-stage-function* magit-checkout-read-stage)
    (*magit--blob-cache-zap* magit--blob-cache-zap)
    (*magit--insert-modules-overview-function*
     magit--insert-modules-overview)
    ;; Emacs calls these two with `call-interactively'
    ;; (`magit-apply.el:123-125'), because both read arguments; a
    ;; command's procedure must not be applied directly when its
    ;; interactive specification is what supplies them.
    (*magit-am-function*
     (lambda args (call-interactively (command-record-named "magit-am"))))
    (*magit-patch-apply-function*
     (lambda args
       (call-interactively (command-record-named "magit-patch-apply"))))
    ;; smerge-mode, whose five commands and one regexp `magit-apply'
    ;; looks up by name (`%smerge-call'): the registry Emacs does not
    ;; need because `funcall'/'symbol-value' reach them directly.
    (*smerge-start-session-function* smerge-start-session)
    (*smerge-functions*
     (list (cons 'smerge-match-conflict smerge-match-conflict)
           (cons 'smerge-keep-current smerge-keep-current)
           (cons 'smerge-keep-upper smerge-keep-upper)
           (cons 'smerge-keep-base smerge-keep-base)
           (cons 'smerge-keep-lower smerge-keep-lower)
           (cons 'smerge-keep-all smerge-keep-all)
           (cons 'smerge-start-session smerge-start-session)
           (cons 'smerge-begin-re smerge-begin-re)))))
