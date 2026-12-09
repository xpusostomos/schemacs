(define-library (schemacs external magit magit-reflog)
  ;; GNU Magit's `lisp/magit-reflog.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; `magit-buffer-refname' is a `defvaralias` of `magit-buffer-revision`
  ;; (magit-mode.scm), so both the setup binding and the read use
  ;; `magit-buffer-revision` - the same substitution magit-log.scm's
  ;; cherry mode makes.
  (export *magit-reflog-limit* magit-reflog-margin magit-reflog-mode-hook
          magit-reflog-commit magit-reflog-amend magit-reflog-merge
          magit-reflog-checkout magit-reflog-reset magit-reflog-rebase
          magit-reflog-cherry-pick magit-reflog-remote magit-reflog-other
          magit-reflog-current magit-reflog-head
          magit-reflog-mode-map magit-reflog-mode magit-reflog-setup-buffer
          magit-reflog-refresh-buffer magit-reflog-labels
          magit-reflog-format-subject)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (only (schemacs custom) define-custom)
    (only (schemacs faces) defface)
    (only (schemacs fns) %length concat nth)
    (only (schemacs subr) user-error apply-partially delq)
    (only (schemacs core subr-x) string-join)
    (only (schemacs editfns) format)
    (only (schemacs search) string-match)
    (only (schemacs buffer) with-current-buffer)
    (only (schemacs command) define-command)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs core eieio) cl-defmethod)
    (only (schemacs external magit magit-base)
          magit-custom-initialize-reset magit-set-header-line-format)
    (only (schemacs external magit magit-section)
          set!magit--imenu-item-types magit-insert-section
          magit--propertize-face)
    (only (schemacs external magit magit-mode)
          magit-mode magit-setup-buffer magit-setup-buffer-internal
          magit-hack-dir-local-variables magit-buffer-value
          magit-buffer-revision
          register-magit-mode-function! register-magit-refresh-buffer!
          register-magit-setup-buffer!)
    (only (schemacs external magit magit-git)
          magit-get-current-branch magit-read-local-branch-or-ref
          magit-git-wash)
    (only (schemacs external magit magit-log)
          magit-log-mode-map magit-log-wash-log *magit-log-margin*
          magit-buffer-log-args magit-reflog-subject-re
          *magit-reflog-format-subject-function*)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs external magit magit-margin)
          magit-margin-settings magit-margin-set-variable
          magit-log-margin--custom-type))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:32-69'.
    ;;----------------------------------------------------------------

    (define-custom magit-reflog-mode-hook '()
      "Hook run after entering Magit-Reflog mode."
      :group 'magit-log
      :type 'hook)

    (define-custom *magit-reflog-limit* 256
      "Maximal number of entries initially shown in reflog buffers.
The limit in the current buffer can be changed using \"+\"
and \"-\"."
      :package-version '(magit . "3.0.0")
      :group 'magit-commands
      :type 'number)

    (define-custom magit-reflog-margin
      (list (nth 0 (*magit-log-margin*))
            (nth 1 (*magit-log-margin*))
            'magit-log-margin-width #f
            (nth 4 (*magit-log-margin*)))
      "Format of the margin in `magit-reflog-mode' buffers.

The value has the form (INIT STYLE WIDTH AUTHOR AUTHOR-WIDTH).

If INIT is non-nil, then the margin is shown initially.
STYLE controls how to format the author or committer date.
  It can be one of `age' (to show the age of the commit),
  `age-abbreviated' (to abbreviate the time unit to a character),
  or a string (suitable for `format-time-string') to show the
  actual date.  Option `magit-log-margin-show-committer-date'
  controls which date is being displayed.
WIDTH controls the width of the margin.  This exists for forward
  compatibility and currently the value should not be changed.
AUTHOR controls whether the name of the author is also shown by
  default.
AUTHOR-WIDTH has to be an integer.  When the name of the author
  is shown, then this specifies how much space is used to do so."
      :package-version '(magit . "2.9.0")
      :group 'magit-log
      :group 'magit-margin
      :type magit-log-margin--custom-type
      :initialize magit-custom-initialize-reset
      :set-after '(magit-log-margin)
      :set (apply-partially magit-margin-set-variable 'magit-reflog-mode))

    ;;----------------------------------------------------------------
    ;; Faces - `:71-113'.
    ;;----------------------------------------------------------------

    (defface 'magit-reflog-commit '((#t :foreground "green"))
      "Face for commit commands in reflogs."
      ':group 'magit-faces)

    (defface 'magit-reflog-amend '((#t :foreground "magenta"))
      "Face for amend commands in reflogs."
      ':group 'magit-faces)

    (defface 'magit-reflog-merge '((#t :foreground "green"))
      "Face for merge, checkout and branch commands in reflogs."
      ':group 'magit-faces)

    (defface 'magit-reflog-checkout '((#t :foreground "blue"))
      "Face for checkout commands in reflogs."
      ':group 'magit-faces)

    (defface 'magit-reflog-reset '((#t :foreground "red"))
      "Face for reset commands in reflogs."
      ':group 'magit-faces)

    (defface 'magit-reflog-rebase '((#t :foreground "magenta"))
      "Face for rebase commands in reflogs."
      ':group 'magit-faces)

    (defface 'magit-reflog-cherry-pick '((#t :foreground "green"))
      "Face for cherry-pick commands in reflogs."
      ':group 'magit-faces)

    (defface 'magit-reflog-remote '((#t :foreground "cyan"))
      "Face for pull and clone commands in reflogs."
      ':group 'magit-faces)

    (defface 'magit-reflog-other '((#t :foreground "cyan"))
      "Face for other commands in reflogs."
      ':group 'magit-faces)

    ;;----------------------------------------------------------------
    ;; Commands - `:115-135'.
    ;;----------------------------------------------------------------

    (define-command (magit-reflog-current)
      "Display the reflog of the current branch.
If `HEAD' is detached, then show the reflog for that instead."
      (interactive)
      (magit-reflog-setup-buffer (or (magit-get-current-branch) "HEAD")))

    (define-command (magit-reflog-other ref)
      "Display the reflog of a branch or another ref."
      (interactive (list (magit-read-local-branch-or-ref "Show reflog for")))
      (magit-reflog-setup-buffer ref))

    (define-command (magit-reflog-head)
      "Display the `HEAD' reflog."
      (interactive)
      (magit-reflog-setup-buffer "HEAD"))

    ;;----------------------------------------------------------------
    ;; Mode - `:137-190'.
    ;;----------------------------------------------------------------

    (defvar-keymap magit-reflog-mode-map
      :doc "Keymap for `magit-reflog-mode'."
      :parent magit-log-mode-map
      "C-c C-n" 'undefined
      "L" 'magit-margin-settings)

    (define-derived-mode (magit-reflog-mode magit-mode "Magit Reflog"
                                            magit-reflog-mode-map
                                            magit-reflog-mode-hook)
      "Mode for looking at Git reflog.

This mode is documented in info node `(magit)Reflog'.

\\<magit-mode-map>\\
Type \\[magit-refresh] to refresh the current buffer.
Type \\[magit-visit-thing] or \\[magit-diff-show-or-scroll-up] \\
to visit the commit at point.

Type \\[magit-cherry-pick] to apply the commit at point.
Type \\[magit-reset] to reset `HEAD' to the commit at point.

\\{magit-reflog-mode-map}"
      :interactive #f
      :group 'magit-log
      (magit-hack-dir-local-variables)
      (set!magit--imenu-item-types 'commit))

    (define (magit-reflog-setup-buffer ref)
      (magit-setup-buffer 'magit-reflog-mode #f
        (magit-buffer-revision ref)
        (magit-buffer-log-args (list (format "-n%s" (*magit-reflog-limit*))))))

    (define (magit-reflog-refresh-buffer)
      (magit-set-header-line-format (concat "Reflog for " (magit-buffer-revision)))
      (magit-insert-section (reflogbuf)
        (magit-git-wash (apply-partially magit-log-wash-log 'reflog)
          "reflog" "show" "--format=%h%x0c%aN%x0c%gd%x0c%gs" "--date=raw"
          (magit-buffer-log-args) (magit-buffer-revision) "--")))

    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-reflog-mode))
      (magit-buffer-revision))

    (define magit-reflog-labels
      '(("commit"      . magit-reflog-commit)
        ("amend"       . magit-reflog-amend)
        ("merge"       . magit-reflog-merge)
        ("checkout"    . magit-reflog-checkout)
        ("branch"      . magit-reflog-checkout)
        ("reset"       . magit-reflog-reset)
        ("rebase"      . magit-reflog-rebase)
        ("rewritten"   . magit-reflog-rebase)
        ("cherry-pick" . magit-reflog-cherry-pick)
        ("initial"     . magit-reflog-commit)
        ("pull"        . magit-reflog-remote)
        ("clone"       . magit-reflog-remote)
        ("autosave"    . magit-reflog-commit)
        ("restart"     . magit-reflog-reset)))

    (define (magit-reflog-format-subject subject)
      (let* ((match (string-match magit-reflog-subject-re subject))
             (command (and match (match-str 1 subject)))
             (option  (and match (match-str 2 subject)))
             (type    (and match (match-str 3 subject)))
             (label (if (string=? command "commit")
                        (or type command)
                        command))
             (text (if (string=? command "commit")
                       label
                       (string-join (delq #f (list command option type)) " "))))
        (format "%-16s "
                (magit--propertize-face
                 text (or (cdr (assoc label magit-reflog-labels))
                          'magit-reflog-other)))))

    ;; `magit-log-wash-rev`'s reflog arm calls this library's
    ;; `magit-reflog-format-subject` through the seam magit-log.scm
    ;; declares (magit-reflog.scm is above it).
    (*magit-reflog-format-subject-function* magit-reflog-format-subject)
    (register-magit-mode-function! 'magit-reflog-mode magit-reflog-mode)
    (register-magit-refresh-buffer! 'magit-reflog-mode
                                    magit-reflog-refresh-buffer)
    (register-magit-setup-buffer! 'magit-reflog-mode
                                  magit-reflog-setup-buffer)

    ))
