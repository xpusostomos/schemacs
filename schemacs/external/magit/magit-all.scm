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
  ;;
  ;; **Not carried**, each because its dependency is not ported:
  ;; `magit-ediff` (`ediff.el`), `magit-bookmark` (`bookmark.el`).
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
    (schemacs external magit git-commit))
  (begin))
