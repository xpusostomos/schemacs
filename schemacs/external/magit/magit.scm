(define-library (schemacs external magit magit)
  ;; GNU Magit's `lisp/magit.el' (Magit 4.7.2), ported whole: the
  ;; package's faces (which the other Magit libraries import from
  ;; here), the global key bindings, `magit-dispatch' and `magit-run',
  ;; the shell-command cluster, the shared infix arguments, the
  ;; font-lock keyword data, `magit-version' and the startup asserts.
  ;;
  ;; Magit is at <https://github.com/magit/magit>.
  ;;
  ;; **The trailing `require' block is `magit-all.scm'**, not imports
  ;; here: every command library imports this file for its faces, so
  ;; importing them back would close a cycle. See that library's
  ;; header.
  ;;
  ;; `:group` is written the way `magit-section.scm` writes it, quoted,
  ;; because the tree's `defface` is a procedure.

  (import (scheme base)
          (only (guile) make-parameter caddr)
          (only (schemacs custom) defgroup define-custom)
          (only (schemacs faces) defface)
          (only (schemacs transient) transient-define-argument
                transient-define-prefix)
          (only (schemacs fns) concat)
          (only (schemacs core regexp-opt) regexp-opt)
          (only (schemacs core syntax-macros) dolist)
          (rename (schemacs external cond-let cond-let)
                  (cond-let--when-let when-let)
                  (cond-let--if-let if-let))
          (only (schemacs keymap) define-key lookup-key make-sparse-keymap
                current-global-map)
          (only (schemacs character) kbd)
          (only (schemacs keyboard) where-is-internal)
          (only (schemacs subr) add-hook version< with-temp-buffer)
          (only (schemacs startup) *after-init-hook* system-type)
          (only (schemacs dispnew) after-init-time noninteractive)
          (only (schemacs version) emacs-version)
          (only (schemacs buffer) current-buffer buffer-file-name
                call-with-buffer-local default-directory)
          (only (schemacs fileio) file-name-nondirectory file-name-directory
                directory-file-name expand-file-name)
          (only (schemacs files) file-exists-p delete-file
                abbreviate-file-name file-name-parent-directory)
          (only (schemacs editfns) format message)
          (only (schemacs search) string-match)
          (rename (only (schemacs search) match-string-no-properties)
                  (match-string-no-properties match-str))
          (only (schemacs env) getenv setenv with-environment-variables)
          (only (schemacs files-x) with-connection-local-variables)
          (only (schemacs minibuffer) read-shell-command)
          (only (schemacs callproc) shell-file-name shell-command-switch)
          (only (schemacs simple) kill-new)
          (only (schemacs print) princ)
          (only (schemacs core warnings) display-warning)
          (only (schemacs help-fns) describe-mode)
          (only (schemacs command) define-command current-prefix-arg)
          (schemacs external llama llama)
          (only (schemacs external magit magit-base) magit--chase-links
                magit--minimal-emacs *magit-start-process-function*)
          (only (schemacs external magit magit-git) magit-get
                magit-with-editor magit-git-string magit-toplevel
                magit-git-global-arguments magit--safe-git-version
                magit-git-version-assert magit--not-inside-repository-error
                *magit-process-buffer-function*)
          )

  (export *magit-read-gpg-signing-key-function*
          %magit-read-gpg-signing-key
          *magit-define-global-key-bindings*
          magit-maybe-define-global-key-bindings magit-dispatch
          *magit-shell-command-verbose-prompt* magit-git-command-history
          magit-run magit-git-command magit-git-command-topdir
          magit-shell-command magit-shell-command-topdir
          magit--shell-command magit-read-shell-command
          magit-font-lock-keywords *locate-library-function*
          *load-file-function* magit-version-value
          set!magit-version-value magit-version magit-startup-asserts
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
    ;; Global Bindings - `magit.el:291-368'
    ;;----------------------------------------------------------------

    (define-custom *magit-define-global-key-bindings* 'default
      "Which set of key bindings to add to the global keymap, if any."
      :type '(choice (const :tag "Add no binding" nil)
                     (const :tag "Use default bindings" default)
                     (const :tag "Use recommended bindings" recommended)))

    (define (magit-maybe-define-global-key-bindings . rest)
      "See variable `magit-define-global-key-bindings'."
      (let ((force (and (pair? rest) (car rest))))
        (when (*magit-define-global-key-bindings*)
          (let ((map (current-global-map)))
            (dolist (pair (if (eq? (*magit-define-global-key-bindings*)
                                   'recommended)
                             '(("C-x g"   . magit-status)
                               ("C-c g"   . magit-dispatch)
                               ("C-c f"   . magit-file-dispatch))
                             '(("C-x g"   . magit-status)
                               ("C-x M-g" . magit-dispatch)
                               ("C-c M-g" . magit-file-dispatch))))
              (when (or force
                        (not (or (lookup-key map (kbd (car pair)))
                                 (where-is-internal (cdr pair)
                                                    (make-sparse-keymap) #t))))
                (define-key map (kbd (car pair)) (cdr pair))))))))

    (if after-init-time
        (magit-maybe-define-global-key-bindings)
        (add-hook *after-init-hook* magit-maybe-define-global-key-bindings #t))

    ;;----------------------------------------------------------------
    ;; Dispatch Menu - `magit.el:372-407'
    ;;
    ;; Every child is a command *symbol*: Emacs resolves it through the
    ;; obarray when the menu is set up, and a command this tree has not
    ;; ported yet (`magit-ediff-dwim', `magit-ediff') therefore stops
    ;; the setup exactly there, as Emacs's "suffix command not defined
    ;; or autoloaded" does. Those two name `magit-ediff.el', which is
    ;; blocked on `ediff.el'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-dispatch ()
      "Invoke a Magit command from a list of available commands."
      :info-manual "(magit)Top"
      #("Transient and dwim commands"
        #(("A" "Apply"          magit-cherry-pick)
          ("b" "Branch"         magit-branch)
          ("B" "Bisect"         magit-bisect)
          ("c" "Commit"         magit-commit)
          ("C" "Clone"          magit-clone)
          ("d" "Diff"           magit-diff)
          ("D" "Diff (change)"  magit-diff-refresh)
          ("e" "Ediff (dwim)"   magit-ediff-dwim)
          ("E" "Ediff"          magit-ediff)
          ("f" "Fetch"          magit-fetch)
          ("F" "Pull"           magit-pull)
          ("h" "Help"           magit-info)
          ("H" "Section info"   magit-describe-section :if-derived magit-mode))
        #(("i" "Ignore"         magit-gitignore)
          ("I" "Init"           magit-init)
          ("j" "Jump to section" magit-status-jump  :if-mode     magit-status-mode)
          ("j" "Display status" magit-status-quick :if-not-mode magit-status-mode)
          ("J" "Display buffer" magit-display-repository-buffer)
          ("l" "Log"            magit-log)
          ("L" "Log (change)"   magit-log-refresh)
          ("m" "Merge"          magit-merge)
          ("M" "Remote"         magit-remote)
          ("o" "Submodule"      magit-submodule)
          ("O" "Subtree"        magit-subtree)
          ("P" "Push"           magit-push)
          ("Q" "Command"        magit-git-command))
        #(("r" "Rebase"         magit-rebase)
          ("t" "Tag"            magit-tag)
          ("T" "Note"           magit-notes)
          ("V" "Revert"         magit-revert)
          ("w" "Apply patches"  magit-am)
          ("W" "Format patches" magit-patch)
          ("X" "Reset"          magit-reset)
          ("y" "Show Refs"      magit-show-refs)
          ("Y" "Cherries"       magit-cherry)
          ("z" "Stash"          magit-stash)
          ("Z" "Worktree"       magit-worktree)
          ("!" "Run"            magit-run)))
      #("Applying changes"
        :if-derived magit-mode
        #(("a" "Apply"          magit-apply)
          ("v" "Reverse"        magit-reverse)
          ("k" "Discard"        magit-discard))
        #(("s" "Stage"          magit-stage)
          ("u" "Unstage"        magit-unstage))
        #(("S" "Stage all"      magit-stage-modified)
          ("U" "Unstage all"    magit-unstage-all)))
      #("Essential commands"
        :if-derived magit-mode
        #(("g" "       Refresh current buffer"   magit-refresh)
          ("q" "       Bury current buffer"      magit-mode-bury-buffer)
          ("<tab>" "   Toggle section at point"  magit-section-toggle)
          ("<return>" "Visit thing at point"     magit-visit-thing))
        #(("C-x m"    "Show all key bindings"    describe-mode)
          ("C-x i"    "Show Info manual"         magit-info))))

    ;;----------------------------------------------------------------
    ;; Git Menu - `magit.el:409-494'
    ;;----------------------------------------------------------------

    (define-custom *magit-shell-command-verbose-prompt* #t
      "Whether to show the working directory when reading a command."
      :type 'boolean)

    (define magit-git-command-history '())

    (transient-define-prefix magit-run ()
      "Run git or another command, or launch a graphical utility."
      #(#("Run git subcommand"
          ("!" "in repository root"   magit-git-command-topdir)
          ("p" "in working directory" magit-git-command))
        #("Run shell command"
          ("s" "in repository root"   magit-shell-command-topdir)
          ("S" "in working directory" magit-shell-command))
        #("Launch"
          ("k" "gitk"                 magit-run-gitk)
          ("a" "gitk --all"           magit-run-gitk-all)
          ("b" "gitk --branches"      magit-run-gitk-branches)
          ("g" "git gui"              magit-run-git-gui)
          ("m" "git mergetool --gui"  magit-git-mergetool))))

    (define-command (magit-git-command command)
      "Execute COMMAND asynchronously; display output."
      (interactive (list (magit-read-shell-command #f "git ")))
      (magit--shell-command command))

    (define-command (magit-git-command-topdir command)
      "Execute COMMAND asynchronously; display output."
      (interactive (list (magit-read-shell-command #t "git ")))
      (magit--shell-command command (magit-toplevel)))

    (define-command (magit-shell-command command)
      "Execute COMMAND asynchronously; display output."
      (interactive (list (magit-read-shell-command)))
      (magit--shell-command command))

    (define-command (magit-shell-command-topdir command)
      "Execute COMMAND asynchronously; display output."
      (interactive (list (magit-read-shell-command #t)))
      (magit--shell-command command (magit-toplevel)))

    (define (magit--shell-command command . rest)
      (let ((directory (and (pair? rest) (car rest))))
        (call-with-buffer-local
         'default-directory (or directory (default-directory))
         (lambda ()
           (with-environment-variables (("GIT_PAGER" "cat"))
             (with-connection-local-variables
              (magit-with-editor
               (let ((start (*magit-start-process-function*)))
                 (if start
                     (start shell-file-name #f shell-command-switch command)
                     (error "magit-start-process: (schemacs external magit magit-process) is not loaded"))))))))
        (let ((pbuffer (*magit-process-buffer-function*)))
          (if pbuffer (pbuffer) (error "magit-process-buffer: not loaded")))))

    (define (magit-read-shell-command . rest)
      (let ((toplevel (and (pair? rest) (car rest)))
            (initial-input (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (call-with-buffer-local
         'default-directory
         (if (or toplevel (current-prefix-arg))
             (or (magit-toplevel)
                 (magit--not-inside-repository-error))
             (default-directory))
         (lambda ()
           (read-shell-command
            (if (*magit-shell-command-verbose-prompt*)
                (format "Async shell command in %s: "
                        (abbreviate-file-name (default-directory)))
                "Async shell command: ")
            initial-input 'magit-git-command-history)))))

    ;;----------------------------------------------------------------
    ;; Font-Lock Keywords - `magit.el:518-537'
    ;;
    ;; The C's `eval-when-compile' backquote is evaluated at load here,
    ;; because a Scheme datum cannot hold the `regexp-opt' call. The
    ;; registration with `emacs-lisp-mode' is not carried:
    ;; `font-lock-add-keywords' refuses a MODE argument here (a named
    ;; deletion).
    ;;----------------------------------------------------------------

    (define magit-font-lock-keywords
      (list
       (list (concat "(\\(magit-define-section-jumper\\)\\_>"
                     "[ \t'(]*"
                     "\\(\\(?:\\sw\\|\\s_\\)+\\)?")
             (list 1 'font-lock-keyword-face)
             (list 2 'font-lock-function-name-face #f #t))
       (cons (concat "(" (regexp-opt '("magit-insert-section"
                                       "magit-insert-heading"
                                       "magit-section-case"
                                       "magit-bind-match-strings"
                                       "magit-with-temp-index"
                                       "magit-with-blob"
                                       "magit-with-toplevel")
                                     #t)
                     "\\_>")
             1)))

    ;;----------------------------------------------------------------
    ;; Version - `magit.el:539-686'
    ;;
    ;; **Departures**: Emacs's variable `magit-version' and function
    ;; `magit-version' share a name in a Lisp-2; the variable is
    ;; `magit-version-value' here. `locate-library', `load-file',
    ;; `featurep 'package' and `lisp-mnt' have no counterparts in this
    ;; tree (a library is a Scheme module, not a `.el' file), so the
    ;; first is a seam whose default answers "not found" and the other
    ;; three are the #f constants their `fboundp'-guarded arms test.
    ;; With no installed `magit.el' the C's own fallback runs: the
    ;; variable becomes `error and the "Cannot determine Magit's
    ;; version" message is issued.
    ;;----------------------------------------------------------------

    (define *locate-library-function* (make-parameter #f))
    (define *load-file-function* (make-parameter #f))

    (define magit-version-value 'undefined)
    (define (set!magit-version-value value)
      (set! magit-version-value value))

    (define-command (magit-version . args)
      "Return the version of Magit currently in use."
      (interactive (list (if (current-prefix-arg) (current-buffer) #t) #t))
      (let ((print-dest (and (pair? args) (car args)))
            (interactive (and (pair? args) (pair? (cdr args)) (cadr args)))
            (nowarn (and (pair? args) (pair? (cdr args))
                         (pair? (cddr args)) (caddr args))))
        (parameterize ((magit-git-global-arguments '()))
          (let* ((toplib (or (buffer-file-name) #f))
                 (debug '()))
            (unless (and toplib
                         (member (file-name-nondirectory toplib)
                                 '("magit.el" "magit.el.gz")))
              (let ((locate (*locate-library-function*)))
                (set! toplib (and locate (locate "magit")))))
            (set! toplib (and toplib (magit--chase-links toplib)))
            (set! debug (cons toplib debug))
            (when toplib
              (let* ((topdir (file-name-directory toplib))
                     (gitdir (expand-file-name
                              ".git" (file-name-parent-directory topdir)))
                     (static ((or (*locate-library-function*) (lambda (a b c) #f))
                              "magit-version.el" #f (list topdir)))
                     (static (and static (magit--chase-links static))))
                (or (begin
                      (set! debug (cons 'repo debug))
                      (when (and (file-exists-p gitdir)
                                 (file-exists-p
                                  (expand-file-name "../lisp/magit.el" gitdir)))
                        (set! debug (cons #t debug))
                        (when (and static (not noninteractive))
                          (guard (e (else #f)) (delete-file static)))
                        (set!magit-version-value
                         (call-with-buffer-local
                          'default-directory topdir
                          (lambda ()
                            (magit-git-string "describe"
                                              "--tags" "--dirty" "--always"))))))
                    (begin
                      (set! debug (cons 'static debug))
                      (when (and static (file-exists-p static))
                        (set! debug (cons #t debug))
                        (let ((loadf (*load-file-function*)))
                          (when loadf (loadf static)))
                        magit-version-value))
                    ;; `(featurep 'package)' is false here: this tree
                    ;; has no package.el.
                    (begin
                      (set! debug (cons 'dirname debug))
                      (let ((dirname (file-name-nondirectory
                                      (directory-file-name topdir))))
                        (when (string-match "\\`magit-\\([0-9].*\\)" dirname)
                          (set!magit-version-value (match-str 1 dirname)))))
                    (begin
                      (set! debug (cons 'hash debug))
                      (when (and (file-exists-p gitdir)
                                 (file-exists-p
                                  (expand-file-name "../lisp/magit.el" gitdir)))
                        (set!magit-version-value
                         (call-with-buffer-local
                          'default-directory topdir
                          (lambda ()
                            (magit-git-string "rev-parse" "HEAD")))))))))
            (if (string? magit-version-value)
                (when print-dest
                  (let ((str (format
                              "Magit %s, Transient %s, Git %s, Emacs %s, %s"
                              (or magit-version-value "(unknown)")
                              "(unknown)"
                              (magit--safe-git-version)
                              emacs-version
                              system-type)))
                    (when interactive
                      (kill-new str))
                    (princ str (if (eq? print-dest #t) (current-buffer)
                                   print-dest))))
                (begin
                  (set! debug (reverse debug))
                  (set!magit-version-value 'error)
                  (when magit-version-value
                    (set! debug (cons magit-version-value debug)))
                  (unless (or nowarn (equal? (getenv "CI") "true"))
                    (message "Cannot determine Magit's version %S" debug))))
            magit-version-value))))

    ;;----------------------------------------------------------------
    ;; Startup Asserts - `magit.el:688-732'
    ;;----------------------------------------------------------------

    (define (magit-startup-asserts)
      (when-let ((val (getenv "GIT_DIR")))
        (setenv "GIT_DIR")
        (message
         "Magit unset $GIT_DIR (was %S).  See %s" val
         "https://github.com/magit/magit/wiki/Don't-set-$GIT_DIR-and-alike"))
      (when-let ((val (getenv "GIT_WORK_TREE")))
        (setenv "GIT_WORK_TREE")
        (message
         "Magit unset $GIT_WORK_TREE (was %S).  See %s" val
         "https://github.com/magit/magit/wiki/Don't-set-$GIT_DIR-and-alike"))
      ;; Git isn't required while building Magit (no byte-compiler here,
      ;; so `byte-compile-current-file' is always unbound).
      (magit-git-version-assert)
      (when (version< emacs-version magit--minimal-emacs)
        (display-warning
         'magit
         (format "Magit requires Emacs >= ~a, you are using ~a."
                 magit--minimal-emacs emacs-version)
         ':error)))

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
