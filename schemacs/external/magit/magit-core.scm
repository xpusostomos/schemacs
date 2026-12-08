;;; magit-core.scm --- Core functionality -*- scheme -*-
;;
;; A port of GNU Magit's `lisp/magit-core.el'
;; (<https://github.com/magit/magit>). The file is the libraries' face
;; and group registry: it requires every core library so that other
;; libraries can require this one, declares the customization groups,
;; and files the faces and options defined elsewhere into them.
;;--------------------------------------------------------------

(define-library (schemacs external magit magit-core)
  (import
    (scheme base)
    (only (schemacs custom) defgroup custom-add-to-group)
    ;; "This library requires several other libraries, so that yet other
    ;; libraries can just require this one." A `require' is an import:
    ;; the libraries are loaded for their effect.
    (schemacs external magit magit-base)
    (schemacs external magit magit-git)
    (schemacs external magit magit-mode)
    (schemacs external magit magit-margin)
    (schemacs external magit magit-process)
    (schemacs transient)
    (schemacs external magit magit-autorevert))

  (export magit magit-essentials magit-miscellaneous magit-commands
          magit-modes magit-buffers magit-refresh magit-faces
          magit-extensions magit-related)

  (begin

    (defgroup magit ()
      "Controlling Git from Emacs."
      :link '(url-link "https://magit.vc")
      :group 'tools)

    (defgroup magit-essentials ()
      "Options that every Magit user should briefly think about.

Each of these options falls into one or more of these categories:

* Options that affect Magit's behavior in fundamental ways.
* Options that affect safety.
* Options that affect performance.
* Options that are of a personal nature."
      :group 'magit)

    (defgroup magit-miscellaneous ()
      "Miscellaneous Magit options."
      :group 'magit)

    (defgroup magit-commands ()
      "Options controlling behavior of certain commands."
      :group 'magit)

    (defgroup magit-modes ()
      "Modes used or provided by Magit."
      :group 'magit)

    (defgroup magit-buffers ()
      "Options concerning Magit buffers."
      :group 'magit)

    (defgroup magit-refresh ()
      "Options controlling how Magit buffers are refreshed."
      :group 'magit
      :group 'magit-buffers)

    (defgroup magit-faces ()
      "Faces used by Magit."
      :group 'magit
      :group 'faces)

    (custom-add-to-group 'magit-faces 'diff-refine-added 'custom-face)
    (custom-add-to-group 'magit-faces 'diff-refine-removed 'custom-face)

    (defgroup magit-extensions ()
      "Extensions to Magit."
      :group 'magit)

    ;; The groups `git-commit', `git-rebase' and `with-editor' belong to
    ;; libraries this tree has not ported; Magit files their group
    ;; entries anyway, as Emacs lets a group member be a symbol that is
    ;; not (yet) a group.
    (custom-add-to-group 'magit-modes 'git-commit 'custom-group)
    (custom-add-to-group 'magit-faces 'git-commit-faces 'custom-group)
    (custom-add-to-group 'magit-modes 'git-rebase 'custom-group)
    (custom-add-to-group 'magit-faces 'git-rebase-faces 'custom-group)
    (custom-add-to-group 'magit 'magit-section 'custom-group)
    (custom-add-to-group 'magit-faces 'magit-section-faces 'custom-group)
    (custom-add-to-group 'magit-process 'with-editor 'custom-group)

    (defgroup magit-related ()
      "Options that are relevant to Magit but that are defined elsewhere."
      :group 'magit
      :group 'magit-extensions
      :group 'magit-essentials)

    (custom-add-to-group 'magit-related 'auto-revert-check-vc-info
                         'custom-variable)
    (custom-add-to-group 'magit-auto-revert 'auto-revert-check-vc-info
                         'custom-variable)

    ;; `ediff', `smerge' and `vc' are not ported; the members are
    ;; recorded, as Emacs records a member defined elsewhere.
    (custom-add-to-group 'magit-related 'ediff-window-setup-function
                         'custom-variable)
    (custom-add-to-group 'magit-related 'smerge-refine-ignore-whitespace
                         'custom-variable)
    (custom-add-to-group 'magit-related 'vc-follow-symlinks
                         'custom-variable)

    ))
