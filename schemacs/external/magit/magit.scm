(define-library (schemacs external magit magit)
  ;; GNU Magit's `lisp/magit.el' - the part of it that defines the
  ;; package's faces, which the other Magit libraries (and this tree's
  ;; themes) refer to by name.
  ;;
  ;; Magit is at <https://github.com/magit/magit>.  The rest of
  ;; `magit.el' - the global key bindings, `magit-version', the
  ;; OpenPGP helpers, the status/dispatch commands and the package's
  ;; `define-globalized-minor-mode' entry point - waits on
  ;; `magit-status.el', transient dispatch and gpg; it is not carried
  ;; here and each piece is named in the library that ports it.
  ;;
  ;; The one option in the face section's neighbourhood,
  ;; `magit-openpgp-default-signing-key', is carried as a
  ;; `define-custom' so its declaration (and the group membership) is
  ;; not lost; nothing reads it until the signature commands land.
  ;;
  ;; `:group` is written the way `magit-section.scm` writes it, quoted,
  ;; because the tree's `defface` is a procedure.

  (import (scheme base)
          (only (guile) make-parameter)
          (only (schemacs custom) defgroup define-custom)
          (only (schemacs faces) defface)
          (only (schemacs transient) transient-define-argument)
          (only (schemacs fns) concat)
          (schemacs external llama llama)
          (only (schemacs external magit magit-git) magit-get))

  (export *magit-read-gpg-signing-key-function*
          %magit-read-gpg-signing-key
          magit:--gpg-sign magit:--signoff
          magit-openpgp-default-signing-key
          magit-header-line magit-header-line-key magit-dimmed magit-hash
          magit-tag magit-branch-remote magit-branch-remote-head
          magit-branch-local magit-branch-current magit-branch-upstream
          magit-branch-warning magit-head magit-refname
          magit-refname-stash magit-refname-wip magit-refname-pullreq
          magit-keyword magit-keyword-squash
          magit-signature-good magit-signature-bad
          magit-signature-untrusted magit-signature-expired
          magit-signature-expired-key magit-signature-revoked
          magit-signature-error magit-cherry-unmatched
          magit-cherry-equivalent magit-filename)

  (begin

    (defgroup magit-faces ()
      "Fonts and colors for Magit.")

    (define-custom magit-openpgp-default-signing-key
      #f
      "Fingerprint of your default Openpgp key used for signing.
If the specified primary key has signing capacity then it is used
as the value of the \"--gpg-sign\" argument without prompting, even
when other such keys exist.  To be able to select another key you
must then use a prefix argument."
      :type 'string
      :group 'magit-commands)

    (defface 'magit-header-line
      '((#t :inherit magit-section-heading))
      "Face for the `header-line' in some Magit modes.
Note that some modes, such as `magit-log-select-mode', have their
own faces for the `header-line', or for parts of the
`header-line'."
      ':group 'magit-faces)

    (defface 'magit-header-line-key
      '((#t :inherit font-lock-builtin-face))
      "Face for keys in the `header-line'."
      ':group 'magit-faces)

    (defface 'magit-dimmed
      '((((class color) (background light)) :foreground "grey50")
        (((class color) (background dark)) :foreground "grey50"))
      "Face for text that shouldn't stand out."
      ':group 'magit-faces)

    (defface 'magit-hash
      '((((class color) (background light)) :foreground "grey60")
        (((class color) (background dark)) :foreground "grey40"))
      "Face for the commit object name in the log output."
      ':group 'magit-faces)

    (defface 'magit-tag
      '((((class color) (background light)) :foreground "Goldenrod4")
        (((class color) (background dark)) :foreground "LightGoldenrod2"))
      "Face for tag labels shown in log buffer."
      ':group 'magit-faces)

    (defface 'magit-branch-remote
      '((((class color) (background light)) :foreground "DarkOliveGreen4")
        (((class color) (background dark)) :foreground "DarkSeaGreen2"))
      "Face for remote branch head labels shown in log buffer."
      ':group 'magit-faces)

    (defface 'magit-branch-remote-head
      '((((supports (:box #t))) :inherit magit-branch-remote :box #t)
        (#t :inherit magit-branch-remote :inverse-video #t))
      "Face for current branch."
      ':group 'magit-faces)

    (defface 'magit-branch-local
      '((((class color) (background light)) :foreground "SkyBlue4")
        (((class color) (background dark)) :foreground "LightSkyBlue1"))
      "Face for local branches."
      ':group 'magit-faces)

    (defface 'magit-branch-current
      '((((supports (:box #t))) :inherit magit-branch-local :box #t)
        (#t :inherit magit-branch-local :inverse-video #t))
      "Face for current branch."
      ':group 'magit-faces)

    (defface 'magit-branch-upstream
      '((#t :slant italic))
      "Face for upstream branch."
      ':group 'magit-faces)

    (defface 'magit-branch-warning
      '((#t :inherit warning))
      "Face for warning about (missing) branch."
      ':group 'magit-faces)

    (defface 'magit-head
      '((((class color) (background light)) :inherit magit-branch-local)
        (((class color) (background dark)) :inherit magit-branch-local))
      "Face for the symbolic ref `HEAD'."
      ':group 'magit-faces)

    (defface 'magit-refname
      '((((class color) (background light)) :foreground "grey30")
        (((class color) (background dark)) :foreground "grey80"))
      "Face for refnames without a dedicated face."
      ':group 'magit-faces)

    (defface 'magit-refname-stash
      '((#t :inherit magit-refname))
      "Face for stash refnames."
      ':group 'magit-faces)

    (defface 'magit-refname-wip
      '((#t :inherit magit-refname))
      "Face for wip refnames."
      ':group 'magit-faces)

    (defface 'magit-refname-pullreq
      '((#t :inherit magit-refname))
      "Face for pullreq refnames."
      ':group 'magit-faces)

    (defface 'magit-keyword
      '((#t :inherit font-lock-string-face))
      "Face for parts of commit messages inside brackets."
      ':group 'magit-faces)

    (defface 'magit-keyword-squash
      '((#t :inherit font-lock-warning-face))
      "Face for squash! and similar keywords in commit messages."
      ':group 'magit-faces)

    (defface 'magit-signature-good
      '((#t :foreground "green"))
      "Face for good signatures."
      ':group 'magit-faces)

    (defface 'magit-signature-bad
      '((#t :foreground "red" :weight bold))
      "Face for bad signatures."
      ':group 'magit-faces)

    (defface 'magit-signature-untrusted
      '((#t :foreground "medium aquamarine"))
      "Face for good untrusted signatures."
      ':group 'magit-faces)

    (defface 'magit-signature-expired
      '((#t :foreground "orange"))
      "Face for signatures that have expired."
      ':group 'magit-faces)

    (defface 'magit-signature-expired-key
      '((#t :inherit magit-signature-expired))
      "Face for signatures made by an expired key."
      ':group 'magit-faces)

    (defface 'magit-signature-revoked
      '((#t :foreground "violet red"))
      "Face for signatures made by a revoked key."
      ':group 'magit-faces)

    (defface 'magit-signature-error
      '((#t :foreground "light blue"))
      "Face for signatures that cannot be checked (e.g., missing key)."
      ':group 'magit-faces)

    (defface 'magit-cherry-unmatched
      '((#t :foreground "cyan"))
      "Face for unmatched cherry commits."
      ':group 'magit-faces)

    (defface 'magit-cherry-equivalent
      '((#t :foreground "magenta"))
      "Face for equivalent cherry commits."
      ':group 'magit-faces)

    (defface 'magit-filename
      '((#t :weight normal))
      "Face for filenames."
      ':group 'magit-faces)

    ;;----------------------------------------------------------------
    ;; The shared infix arguments (`magit.el:495-516')
    ;;
    ;; These two are used by several Magit prefixes (`magit-merge',
    ;; `magit-rebase', ...), so they live in the file that owns them.
    ;; `magit-read-gpg-signing-key' itself needs `epa.el', which is not
    ;; ported: it arrives through a seam and signals naming `epa' until
    ;; a port installs it.
    ;;----------------------------------------------------------------

    (define *magit-read-gpg-signing-key-function* (make-parameter #f))

    (define (%magit-read-gpg-signing-key prompt . rest)
      (let ((f (*magit-read-gpg-signing-key-function*)))
        (if f
            (apply f prompt rest)
            (error "magit-read-gpg-signing-key: (schemacs epa) is not ported"))))

    (transient-define-argument magit:--signoff ()
      :description "Add Signed-off-by trailer"
      :class 'transient-switch
      :key "+s"
      :shortarg "-s"
      :argument "--signoff"
      :level 6)

    (transient-define-argument magit:--gpg-sign ()
      :description (llama concat "Sign using "
                          (or (magit-get "gpg.format") "openpgp"))
      :class 'transient-option
      :shortarg "-S"
      :argument "--gpg-sign="
      :allow-empty #t
      :reader %magit-read-gpg-signing-key
      :level 5)
  ))
