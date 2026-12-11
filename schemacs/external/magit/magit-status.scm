(define-library (schemacs external magit magit-status)
  ;; GNU Magit's `lisp/magit-status.el' (Magit 4.7.2), ported whole: the
  ;; options, `magit-init'/`magit-status'/`magit-status-here'/
  ;; `magit-status-quick'/`magit-parent-status', the mode and its jump
  ;; transient, `magit-status-setup-buffer' and the refresh function, and
  ;; the status buffer's section inserters.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Placement departures now resolved**: `magit-status-sections-hook'
  ;; stays in `magit-log.scm' because `magit-log.scm` itself reads it
  ;; (`magit-insert-unpushed-to-upstream-or-recent'), and this library
  ;; sets its standard; `*magit-status-use-buffer-arguments*' stays in
  ;; `magit-diff.scm' for the same reason. `magit-insert-error-header'
  ;; is back in its own file here; `magit-refs.scm' imports it.
  ;;
  ;; **Not carried, each waiting on the library it belongs to**:
  ;; * `magit-insert-bisect-output'/`-rest'/`-log' (magit-bisect.el) -
  ;;   omitted from the default `magit-status-sections-hook' (an entry
  ;;   that signals would break every refresh); put them back when that
  ;;   library is ported;
  ;; * `magit-dired-jump' (magit-dired.el) - the mode map's
  ;;   `<remap> <dired-jump>` binds the symbol, which is undefined until
  ;;   that library lands.
  ;;
  ;; `magit-define-section-jumper` is not hygienic across a library
  ;; (magit-log.scm's note), so the five file jumpers are written out.
  (export magit-status-mode-hook magit-status-headers-hook
          *magit-status-initial-section* *magit-status-goto-file-position*
          *magit-status-show-hashes-in-headers* magit-status-show-untracked-files
          *magit-status-file-list-limit* magit-status-margin
          magit-init magit-status magit magit-status-here
          magit-status-quick magit-parent-status
          magit-status-mode-map magit-status-jump magit-status-mode
          magit-status-setup-buffer magit-status-refresh-buffer
          magit-status--get-file-position magit-status--goto-file-position
          magit-status-goto-initial-section
          magit-status-maybe-update-revision-buffer
          magit-status-maybe-update-stash-buffer
          magit-status-maybe-update-blob-buffer
          magit-insert-status-headers magit-error-section-map
          magit-insert-error-header magit-insert-diff-filter-header
          magit-insert-head-branch-header magit-insert-upstream-branch-header
          magit-insert-push-branch-header magit-insert-tags-header
          magit-insert-user-header magit-insert-repo-header
          magit-insert-remote-header magit-untracked-section-map
          magit-jump-to-untracked magit-jump-to-tracked magit-jump-to-ignored
          magit-jump-to-skip-worktree magit-jump-to-assume-unchanged
          magit-insert-untracked-files magit-insert-tracked-files
          magit-insert-ignored-files magit-insert-skip-worktree-files
          magit-insert-assume-unchanged-files magit-insert-files)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let))
    (only (schemacs external cond-let cond-let) cond-let cond-let*)
    (only (schemacs custom) define-custom)
    (only (schemacs core syntax-macros) push pop dolist prog1 decf
          while-e)
    (only (schemacs core gv) incf decf)
    (only (schemacs core pcase) pcase pcase-let pcase-let*)
    (only (schemacs core cl-macs) cl-flet)
    (only (schemacs core seq) seq-some)
    (only (schemacs core eieio) oref oset)
    (only (schemacs fns) %length concat symbol-name nth nreverse)
    (only (schemacs core subr-x) string-join)
    (only (schemacs subr) user-error string-prefix-p apply-partially
          delete-dups)
    (only (schemacs editfns) format message insert propertize point
          point-min point-max buffer-string line-number-at-pos
          widen save-excursion goto-char)
    (only (schemacs indentc) current-column)
    (only (schemacs casefiddle) capitalize)
    (only (schemacs data) aref)
    (only (schemacs search) string-match match-string-no-properties)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs files) expand-file-name
          file-equal-p y-or-n-p read-directory-name
          file-name-parent-directory abbreviate-file-name)
    (only (schemacs fileio) file-name-as-directory)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs buffer) call-with-buffer-local default-directory)
    (only (schemacs command) define-command prefix-numeric-value
          define-alias current-prefix-arg call-interactively
          with-local-quit)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs intervals) put)
    (only (schemacs frame) recenter)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs eval) funcall)
    (only (schemacs transient) transient-define-prefix)
    (only (schemacs external magit magit-base)
          magit-bind-match-strings magit-custom-initialize-reset)
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs external magit magit-section)
          magit--register-section-jumper!
          magit-insert-section magit-insert-heading
          magit-root-section magit-section-ident
          magit-insert-section-body magit-run-section-hook
          magit-register-section-hook!
          magit-insert-headers magit-section-initial-visibility-alist
          magit-section-hide magit-section-show magit-section-reveal
          magit-section-siblings magit-current-section magit-get-section
          magit-menu-item magit--imenu-group-types
          set!magit--imenu-group-types magit-section-insert-in-reverse)
    (only (schemacs external magit magit-mode)
          magit-mode magit-mode-map magit-setup-buffer magit-display-buffer
          magit-get-mode-buffer magit-hack-dir-local-variables
          magit-setup-buffer-internal *magit-status-setup-buffer-function*
          *magit-inhibit-refresh* magit-save-repository-buffers
          register-magit-mode-function! register-magit-refresh-buffer!
          register-magit-setup-buffer!)
    (only (schemacs external magit magit-git)
          magit-toplevel magit-gitdir magit-call-git
          magit-convert-filename-for-git magit-git-version-assert
          magit-rev-verify magit-rev-format magit-get magit-get-boolean
          magit-get-current-branch magit-get-upstream-branch
          magit-get-push-branch magit-get-push-remote magit-remote-p
          magit--unnamed-upstream-p magit--valid-upstream-p
          magit-ignore-submodules-p magit-list-untracked-files
          magit-status-show-untracked-files
          magit-list-files magit-ignored-files magit-skip-worktree-files
          magit-assume-unchanged-files magit-get-current-tag
          magit-get-next-tag magit-get-some-remote magit-git-exit-code
          magit-file-relative-name magit-hash-range
          *magit--refresh-cache* magit--assert-usable-git)
    (only (schemacs external magit magit-diff)
          magit-diff--get-value magit-diff--locate-file-position
          *magit-status-use-buffer-arguments*
          magit-buffer-diff-args magit-buffer-diff-files
          magit-insert-unstaged-changes magit-insert-staged-changes
          magit-jump-to-unstaged magit-jump-to-staged
          *magit-format-file-function*)
    (only (schemacs external magit magit-log)
          magit-log--wash-summary magit-log--get-value
          magit-buffer-log-args magit-buffer-log-files
          magit-status-sections-hook
          magit-insert-unpushed-to-pushremote
          magit-insert-unpushed-to-upstream-or-recent
          magit-insert-unpulled-from-pushremote
          magit-insert-unpulled-from-upstream
          magit--maybe-update-revision-buffer
          magit--maybe-update-blob-buffer
          magit-jump-to-unpulled-from-upstream
          magit-jump-to-unpulled-from-pushremote
          magit-jump-to-unpushed-to-upstream
          magit-jump-to-unpushed-to-pushremote
          *magit-log-margin*)
    (only (schemacs external magit magit-stash)
          magit-insert-stashes magit--maybe-update-stash-buffer)
    (only (schemacs external magit magit-merge) magit-insert-merge-log)
    (only (schemacs external magit magit-sequence)
          magit-insert-rebase-sequence magit-insert-am-sequence
          magit-insert-sequencer-sequence)
    (only (schemacs external magit magit-process)
          magit-this-error set!magit-this-error magit-process-buffer
          *magit-show-process-buffer-hint*)
    (only (schemacs external magit magit-margin)
          magit-margin-set-variable magit-log-margin--custom-type)
    (only (schemacs external magit magit-repos) magit-read-repository))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:46-256'.
    ;;----------------------------------------------------------------

    (define-custom magit-status-mode-hook '()
      "Hook run after entering Magit-Status mode."
      :group 'magit-status
      :type 'hook)

    ;; Declared empty and defaulted at the end of the file: a
    ;; `define-custom` evaluates STANDARD where it is declared, and the
    ;; inserters do not exist yet (the magit-diff hooks' precedent).
    (define-custom magit-status-headers-hook '()
      "Hook run to insert headers into the status buffer.

This hook is run by `magit-insert-status-headers', which in turn
has to be a member of `magit-status-sections-hook' to be used at
all."
      :package-version '(magit . "2.1.0")
      :group 'magit-status
      :type 'hook)

    ;; The sections hook is magit-log.scm's (a placement departure:
    ;; that library reads it); its real standard is installed at the
    ;; end of this file, where the inserters exist. The standard lists
    ;; the ported inserters; the ones this tree cannot run yet are named
    ;; in the header.

    (define-custom *magit-status-initial-section* '(1)
      "The section point is placed on when a status buffer is created.

When such a buffer is merely being refreshed or being shown again
after it was merely buried, then this option has no effect.

If this is nil, then point remains on the very first section as
usual.  Otherwise it has to be a list of integers and section
identity lists.  The members of that list are tried in order
until a matching section is found.

An integer means to jump to the nth section, 1 for example
jumps over the headings.  To get a section's \"identity list\"
use \\[universal-argument] \\[magit-describe-section-briefly].

If, for example, you want to jump to the commits that haven't
been pulled from the upstream, or else the second section, then
use: (((unpulled . \"..@{upstream}\") (status)) 1).

See option `magit-section-initial-visibility-alist' for how to
control the initial visibility of the jumped to section."
      :package-version '(magit . "2.90.0")
      :group 'magit-status
      :type '(choice (const :tag "As usual" nil)
                     (repeat (choice (number :tag "Nth top-level section")
                                     (sexp   :tag "Section identity")))))

    (define-custom *magit-status-goto-file-position* #f
      "Whether to go to position corresponding to file position.

If this is non-nil and the current buffer is visiting a file,
then `magit-status' tries to go to the position in the status
buffer which corresponds to the position in the file-visiting
buffer.  This jumps into either the diff of unstaged changes
or the diff of staged changes.

If the previously current buffer does not visit a file, or if
the file has neither unstaged nor staged changes then this has
no effect.

The command `magit-status-here' tries to go to that position,
regardless of the value of this option."
      :package-version '(magit . "3.0.0")
      :group 'magit-status
      :type 'boolean)

    (define-custom *magit-status-show-hashes-in-headers* #f
      "Whether headers in the status buffer show hashes.
The functions which respect this option are
`magit-insert-head-branch-header',
`magit-insert-upstream-branch-header', and
`magit-insert-push-branch-header'."
      :package-version '(magit . "2.4.0")
      :group 'magit-status
      :type 'boolean)

    (define-custom *magit-status-file-list-limit* 100
      "How many files to list in file list sections in the status buffer.
For performance reasons, it is recommended that you do not
increase this limit."
      :package-version '(magit . "4.3.0")
      :group 'magit-status
      :type 'natnum)

    (define-custom magit-status-margin
      (list #f
            (nth 1 (*magit-log-margin*))
            'magit-log-margin-width #f
            (nth 4 (*magit-log-margin*)))
      "Format of the margin in `magit-status-mode' buffers.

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
      :group 'magit-status
      :group 'magit-margin
      :type magit-log-margin--custom-type
      :initialize magit-custom-initialize-reset
      :set-after '(magit-log-margin)
      :set (apply-partially magit-margin-set-variable 'magit-status-mode))

    ;;----------------------------------------------------------------
    ;; Commands - `:258-390'.
    ;;----------------------------------------------------------------

    (define-command (magit-init directory)
      "Initialize a Git repository, then show its status.

If the directory is below an existing repository, then the user
has to confirm that a new one should be created inside.  If the
directory is the root of the existing repository, then the user
has to confirm that it should be reinitialized.

Non-interactively DIRECTORY is (re-)initialized unconditionally."
      (interactive
        (let ((directory (file-name-as-directory
                          (expand-file-name
                           (read-directory-name "Create repository in: ")))))
          (when-let ((toplevel (magit-toplevel directory)))
            (set! toplevel (expand-file-name toplevel))
            (unless (y-or-n-p (if (file-equal-p toplevel directory)
                                  (format "Reinitialize existing repository %s? "
                                          directory)
                                  (format "%s is a repository.  Create another in %s? "
                                          toplevel directory)))
              (user-error "Abort")))
          (list directory)))
      ;; "git init" does not understand the meaning of "~"!
      (magit-call-git "init" (magit-convert-filename-for-git
                              (expand-file-name directory)))
      (magit-status-setup-buffer directory))

    (define-command (magit-status . args)
      "Show the status of the current Git repository in a buffer.

If the current directory isn't located within a Git repository,
then prompt for an existing repository or an arbitrary directory,
depending on option `magit-repository-directories', and show the
status of the selected repository instead.

* If that option specifies any existing repositories, then offer
  those for completion and show the status buffer for the
  selected one.

* Otherwise read an arbitrary directory using regular file-name
  completion.  If the selected directory is the top-level of an
  existing working tree, then show the status buffer for that.

* Otherwise offer to initialize the selected directory as a new
  repository.  After creating the repository show its status
  buffer.

These fallback behaviors can also be forced using one or more
prefix arguments:

* With two prefix arguments (or more precisely a numeric prefix
  value of 16 or greater) read an arbitrary directory and act on
  it as described above.  The same could be accomplished using
  the command `magit-init'.

* With a single prefix argument read an existing repository, or
  if none can be found based on `magit-repository-directories',
  then fall back to the same behavior as with two prefix
  arguments."
      (interactive
        (parameterize ((*magit--refresh-cache* (list (cons 0 0))))
          (list (and (or (current-prefix-arg) (not (magit-toplevel)))
                     (begin
                       (magit--assert-usable-git)
                       (magit-read-repository
                        (>= (prefix-numeric-value (current-prefix-arg)) 16))))
                (*magit--refresh-cache*))))
      ;; Emacs's signature is `(&optional directory cache)'; reading
      ;; CACHE as `(cadr args)` raised on a one-argument call, where
      ;; Emacs's `(cadr nil)` is nil.
      (let ((directory (if (pair? args) (car args) #f))
            (cache (or (if (and (pair? args) (pair? (cdr args)))
                          (cadr args)
                          #f)
                       (list (cons 0 0)))))
        (parameterize ((*magit--refresh-cache* cache))
          (if directory
              (let ((toplevel (magit-toplevel directory)))
                (set! directory (file-name-as-directory
                                 (expand-file-name directory)))
                (if (and toplevel (file-equal-p directory toplevel))
                    (magit-status-setup-buffer directory)
                    (when (y-or-n-p
                           (if toplevel
                               (format "%s is a repository.  Create another in %s? "
                                       toplevel directory)
                               (format "Create repository in %s? " directory)))
                      ;; Creating a new repository invalidates cached values.
                      (*magit--refresh-cache* #f)
                      (magit-init directory))))
              (magit-status-setup-buffer (default-directory))))))

    ;; `(put 'magit-status 'interactive-only 'magit-status-setup-buffer)'
    ;; is not carried: `interactive-only' is a byte-compiler hint, and
    ;; this tree has no byte compiler.

    (define-alias magit magit-status)

    (define-command (magit-status-here)
      "Like `magit-status' but with non-nil `magit-status-goto-file-position'.
Before doing so, save all file-visiting buffers belonging to the current
repository without prompting."
      (interactive)
      (parameterize ((*magit-inhibit-refresh* #t))
        (magit-save-repository-buffers #t))
      (parameterize ((*magit-status-goto-file-position* #t))
        (call-interactively magit-status)))

    (define-command (magit-status-quick . directory-arg)
      "Show the status of the current Git repository, maybe without refreshing.

If the status buffer of the current Git repository exists but
isn't being displayed in the selected frame, then display it
without refreshing it.

If the status buffer is being displayed in the selected frame,
then also refresh it.

Prefix arguments have the same meaning as for `magit-status',
and additionally cause the buffer to be refresh.

To use this function instead of `magit-status', add this to your
init file: (global-set-key (kbd \"C-x g\") \\='magit-status-quick).

Non-interactively another repository can be specified using the
optional DIRECTORY argument, which must then name the top-level
directory of an existing repository."
      (interactive)
      (let ((directory (if (pair? directory-arg) (car directory-arg) #f))
            (default-directory (default-directory)))
        (when-let*
            ((_ (begin directory directory))
             (toplevel (magit-toplevel directory))
             (directory (file-name-as-directory (expand-file-name directory)))
             (_ (file-equal-p directory toplevel)))
          (set! default-directory directory))
        (let ((buffer (and (not (current-prefix-arg))
                           (not (magit-get-mode-buffer 'magit-status-mode #f 'selected))
                           (magit-get-mode-buffer 'magit-status-mode))))
          (if buffer
              (magit-display-buffer buffer)
              (call-interactively magit-status)))))

    (define-command (magit-parent-status)
      "Show the status of the parent repository of the current Git repository.
If the current repository is a submodule, show the status buffer
of its super-repository.  Otherwise step outside the worktree of
the current repository, and if that takes us to another repository,
consider that the parent repository."
      (interactive)
      (cond-let*
        #(#(topdir (magit-toplevel)))
        ((not topdir)
         (user-error "Not inside a Git repository"))
        #(#(gitdir (magit-gitdir))
          #(parent (magit-toplevel (file-name-parent-directory gitdir))))
        ((and parent (not (file-equal-p parent topdir)))
         (magit-status-setup-buffer parent))
        #(#(default-directory (file-name-parent-directory topdir)))
        (#(parent (magit-toplevel))
         (magit-status-setup-buffer parent))
        (#t (user-error "No parent repository"))))

    ;;----------------------------------------------------------------
    ;; Mode - `:392-560'.
    ;;----------------------------------------------------------------

    (defvar-keymap magit-status-mode-map
      :doc "Keymap for `magit-status-mode'."
      :parent magit-mode-map
      "j" 'magit-status-jump
      "<remap> <dired-jump>" 'magit-dired-jump)

    (transient-define-prefix magit-status-jump ()
      "In a Magit-Status buffer, jump to a section."
      #(#("Jump to"
          ("z " magit-jump-to-stashes)
          ("t " magit-jump-to-tracked)
          ("n " magit-jump-to-untracked)
          ("i " magit-jump-to-ignored)
          ("u " magit-jump-to-unstaged)
          ("s " magit-jump-to-staged))
        #(""
          ("fu" magit-jump-to-unpulled-from-upstream)
          ("fp" magit-jump-to-unpulled-from-pushremote)
          ("pu" magit-jump-to-unpushed-to-upstream)
          ("pp" magit-jump-to-unpushed-to-pushremote)
          ("a " magit-jump-to-assume-unchanged)
          ("w " magit-jump-to-skip-worktree))
        #("Jump using"
          ("j" "Imenu" imenu))))

    (define-derived-mode (magit-status-mode magit-mode "Magit"
                                            magit-status-mode-map
                                            magit-status-mode-hook)
      "Mode for looking at Git status.

This mode is documented in info node `(magit)Status Buffer'.

\\<magit-mode-map>\\
Type \\[magit-refresh] to refresh the current buffer.
Type \\[magit-section-toggle] to expand or hide the section at point.
Type \\[magit-visit-thing] to visit the change or commit at point.

Type \\[magit-dispatch] to invoke major commands.

Staging and applying changes is documented in info node
`(magit)Staging and Unstaging' and info node `(magit)Applying'.

\\<magit-hunk-section-map>Type \\
\\[magit-apply] to apply the change at point, \\
\\[magit-stage] to stage,
\\[magit-unstage] to unstage, \\
\\[magit-discard] to discard, or \\
\\[magit-reverse] to reverse it.

\\<magit-status-mode-map>\\
Type \\[magit-commit] to create a commit.

\\{magit-status-mode-map}"
      :interactive #f
      :group 'magit-status
      (magit-hack-dir-local-variables)
      (set!magit--imenu-group-types '(not branch commit)))

    (put 'magit-status-mode 'magit-diff-default-arguments
         '("--no-ext-diff" "--ignore-submodules=none"))
    (put 'magit-status-mode 'magit-log-default-arguments
         '("-n256" "--decorate"))

    (define (magit-status-setup-buffer . directory-arg)
      (let ((directory (if (pair? directory-arg) (car directory-arg) #f)))
        (call-with-buffer-local
         'default-directory (or directory (default-directory))
         (lambda ()
           (when (file-remote-p (default-directory))
             (magit-git-version-assert))
           (pcase-let
               ((`(,dargs ,dfiles)
                 (magit-diff--get-value 'magit-status-mode 'status))
                (`(,largs ,lfiles)
                 (magit-log--get-value 'magit-status-mode 'status)))
             (magit-setup-buffer
                'magit-status-mode #f
              :initial-section magit-status-goto-initial-section
              :select-section
              (and$ (magit-status--get-file-position)
                    (lambda ()
                      (apply magit-status--goto-file-position $)))
              (magit-buffer-diff-args  dargs)
              (magit-buffer-diff-files dfiles)
              (magit-buffer-log-args   largs)
              (magit-buffer-log-files  lfiles)))))))

    (define (magit-status-refresh-buffer)
      (magit-git-exit-code "update-index" "--refresh")
      (magit-insert-section (status)
        (magit-run-section-hook 'magit-status-sections-hook)))

    (define (magit-status--get-file-position)
      (and-let* ((_ (*magit-status-goto-file-position*))
                 (file (magit-file-relative-name)))
        (save-excursion
          (widen)
          (list file (line-number-at-pos) (current-column)))))

    (define (magit-status--goto-file-position file line column)
      (pcase-let ((`(,upos ,uloc)
                   (magit-diff--locate-file-position file line column 'unstaged))
                  (`(,spos ,sloc)
                   (magit-diff--locate-file-position file line column 'staged)))
        (cond ((eq? uloc 'line) (goto-char upos))
              ((eq? sloc 'line) (goto-char spos))
              ((eq? uloc 'hunk) (goto-char upos))
              ((eq? sloc 'hunk) (goto-char spos))
              (upos            (goto-char upos))
              (spos            (goto-char spos)))
        (and (or upos spos)
             (begin (magit-section-reveal (magit-current-section))
                    #t))))

    (define (magit-status-goto-initial-section)
      "Jump to the section specified by `magit-status-initial-section'."
      (when-let ((section
                  (seq-some (lambda (initial)
                              (if (integer? initial)
                                  (nth (- initial 1)
                                       (magit-section-siblings
                                        (magit-current-section) 'next))
                                  (magit-get-section initial)))
                            (*magit-status-initial-section*))))
        (goto-char (oref section start))
        (when-let ((vis (let ((cell (assq 'magit-status-initial-section
                                          (magit-section-initial-visibility-alist))))
                          (and (pair? cell) (cdr cell)))))
          (if (eq? vis 'hide)
              (magit-section-hide section)
              (magit-section-show section)))))

    (define (magit-status-maybe-update-revision-buffer . _)
      "When moving in the status buffer, update the revision buffer.
If there is no revision buffer in the same frame, then do nothing.
See also info node `(magit)Section Movement'."
      (when (derived-mode-p 'magit-status-mode)
        (magit--maybe-update-revision-buffer)))

    (define (magit-status-maybe-update-stash-buffer . _)
      "When moving in the status buffer, update the stash buffer.
If there is no stash buffer in the same frame, then do nothing.
See also info node `(magit)Section Movement'."
      (when (derived-mode-p 'magit-status-mode)
        (magit--maybe-update-stash-buffer)))

    (define (magit-status-maybe-update-blob-buffer . _)
      "When moving in the status buffer, update the blob buffer.
If there is no blob buffer in the same frame, then do nothing.
See also info node `(magit)Section Movement'."
      (when (derived-mode-p 'magit-status-mode)
        (magit--maybe-update-blob-buffer)))

    ;;----------------------------------------------------------------
    ;; Sections - `:562-887'.
    ;;----------------------------------------------------------------

    (define (magit-insert-status-headers)
      "Insert header sections appropriate for `magit-status-mode' buffers.
The sections are inserted by running the functions on the hook
`magit-status-headers-hook'."
      (if (magit-rev-verify "HEAD")
          (magit-insert-headers magit-status-headers-hook)
          (insert "In the beginning there was darkness\n\n")))

    (defvar-keymap magit-error-section-map
      :doc "Keymap for `error' sections."
      "<remap> <magit-visit-thing>" 'magit-process-buffer
      "<1>" (magit-menu-item "Visit process output" 'magit-process-buffer))

    (define (magit-insert-error-header)
      "Insert the message about the Git error that just occurred.

This function is only aware of the last error that occur when Git
was run for side-effects.  If, for example, an error occurs while
generating a diff, then that error won't be inserted.  Refreshing
the status buffer causes this section to disappear again."
      (when (magit-this-error)
        (magit-insert-section (error 'git)
          (insert (propertize (format "%-10s" "GitError! ")
                              'font-lock-face 'magit-section-heading))
          (insert (propertize (magit-this-error) 'font-lock-face 'error))
          (when (*magit-show-process-buffer-hint*)
            (insert (substitute-command-keys
                     "  [Type \\[magit-process-buffer] for details]")))
          (insert "\n"))
        (set!magit-this-error #f)))

    (define (magit-insert-diff-filter-header)
      "Insert a header line showing the effective diff filters.

If any diff filters are in effect in the status buffer, they are
shown on a line beginning with \"Filter! ...\" as a reminder, so you
won't end up wondering why certain changes, which you expect to be
displayed, are not actually displayed.

Filters either come from arguments, which can be changed using \\
\\<magit-status-mode-map>\\[magit-diff-refresh],
or from Git variables, which are configured outside of Magit.

If you do not want this reminder to be shown, remove it like so:

  (remove-hook \\='magit-status-headers-hook
               \\='magit-insert-diff-filter-header)"
      (let ((ignore-modules (magit-ignore-submodules-p)))
        (when (or ignore-modules
                  (magit-buffer-diff-files))
          (magit-insert-section (diff-filter)
            (insert (propertize (format "%-10s" "Filter! ")
                                'font-lock-face 'magit-section-heading))
            (when ignore-modules
              (insert ignore-modules)
              (when (magit-buffer-diff-files)
                (insert " -- ")))
            (when (magit-buffer-diff-files)
              (insert (string-join (magit-buffer-diff-files) " ")))
            (insert (substitute-command-keys " \\
[\\[magit-diff-refresh] to change, \\[magit-describe-section] for help]\n"))))))

    ;;------------------------------------------------------------
    ;; Reference Headers
    ;;------------------------------------------------------------

    (define (magit-insert-head-branch-header . branch-arg)
      "Insert a header line about the current branch.
If `HEAD' is detached, then insert information about that commit
instead.  The optional BRANCH argument is for internal use only."
      (let ((branch (if (pair? branch-arg) (car branch-arg) #f)))
        (let ((output (magit-rev-format "%h %s" (or branch "HEAD"))))
          (string-match "^\\([^ ]+\\) \\(.*\\)" output)
          (magit-bind-match-strings (commit summary) output
            (when (equal? summary "")
              (set! summary "(no commit message)"))
            (if-let ((branch (or branch (magit-get-current-branch))))
                (magit-insert-section (branch branch)
                  (insert (format "%-10s" "Head: "))
                  (when (*magit-status-show-hashes-in-headers*)
                    (insert (propertize commit 'font-lock-face 'magit-hash) " "))
                  (insert (propertize branch 'font-lock-face 'magit-branch-local))
                  (insert " ")
                  (insert (magit-log--wash-summary summary))
                  (insert "\n"))
                (magit-insert-section (commit commit)
                  (insert (format "%-10s" "Head: "))
                  (insert (propertize commit 'font-lock-face 'magit-hash))
                  (insert " ")
                  (insert (magit-log--wash-summary summary))
                  (insert "\n")))))))

    (define (magit-insert-upstream-branch-header . args)
      "Insert a header line about the upstream of the current branch.
If no branch is checked out, then insert nothing.  The optional
arguments are for internal use only."
      (let ((branch (if (pair? args) (car args) #f))
            (upstream (if (and (pair? args) (pair? (cdr args)))
                          (cadr args)
                          #f))
            (keyword (if (and (pair? args) (pair? (cdr args))
                              (pair? (cddr args)))
                         (car (cddr args))
                         #f)))
        (when-let ((branch (or branch (magit-get-current-branch))))
          (let ((remote (magit-get "branch" branch "remote"))
                (merge  (magit-get "branch" branch "merge"))
                (rebase (magit-get "branch" branch "rebase")))
            (when (or remote merge)
              (unless upstream
                (set! upstream (magit-get-upstream-branch branch)))
              (magit-insert-section (branch upstream)
                (set! rebase
                      (pcase rebase
                        ("true" rebase)
                        ("false" #f)
                        (_ (magit-get-boolean "pull.rebase"))))
                (insert (format "%-10s" (or keyword (if rebase "Rebase: " "Merge: "))))
                (insert
                 (cond
                   (upstream
                    (concat (and (*magit-status-show-hashes-in-headers*)
                                 (concat (propertize (magit-rev-format "%h" upstream)
                                                     'font-lock-face 'magit-hash)
                                         " "))
                            upstream " "
                            (magit-log--wash-summary
                             (or (magit-rev-format "%s" upstream)
                                 "(no commit message)"))))
                   ((magit--unnamed-upstream-p remote merge)
                    (concat (propertize merge  'font-lock-face 'magit-branch-remote)
                            " from "
                            (propertize remote 'font-lock-face 'bold)))
                   ((magit--valid-upstream-p remote merge)
                    (if (equal? remote ".")
                        (concat
                         (propertize merge 'font-lock-face 'magit-branch-local) " "
                         (propertize "does not exist"
                                     'font-lock-face 'magit-branch-warning))
                        (format
                         "%s %s %s"
                         (propertize merge 'font-lock-face 'magit-branch-remote)
                         (propertize "does not exist on"
                                     'font-lock-face 'magit-branch-warning)
                         (propertize remote 'font-lock-face 'magit-branch-remote))))
                   (else
                    (propertize "invalid upstream configuration"
                                'font-lock-face 'magit-branch-warning))))
                (insert "\n")))))))

    (define (magit-insert-push-branch-header)
      "Insert a header line about the branch the current branch is pushed to."
      (when-let* ((branch (magit-get-current-branch))
                  (target (magit-get-push-branch branch)))
        (magit-insert-section (branch target)
          (insert (format "%-10s" "Push: "))
          (insert
           (cond-let
             ((magit-rev-verify target)
              (concat (and (*magit-status-show-hashes-in-headers*)
                           (concat (propertize (magit-rev-format "%h" target)
                                               'font-lock-face 'magit-hash)
                                   " "))
                      target " "
                      (magit-log--wash-summary
                       (or (magit-rev-format "%s" target)
                           "(no commit message)"))))
             (#(remote (magit-get-push-remote branch)))
             ((magit-remote-p remote)
              (concat target " "
                      (propertize "does not exist"
                                  'font-lock-face 'magit-branch-warning)))
             ((concat remote " "
                      (propertize "remote does not exist"
                                  'font-lock-face 'magit-branch-warning)))))
          (insert "\n"))))

    (define (magit-insert-tags-header)
      "Insert a header line about the current and/or next tag."
      (let* ((this-tag (magit-get-current-tag #f #t))
             (next-tag (magit-get-next-tag #f #t))
             (this-cnt (and (pair? this-tag) (cadr this-tag)))
             (next-cnt (and (pair? next-tag) (cadr next-tag)))
             (this-tag (and (pair? this-tag) (car this-tag)))
             (next-tag (and (pair? next-tag) (car next-tag)))
             (both-tags (and this-tag next-tag #t)))
        (when (or this-tag next-tag)
          (magit-insert-section (tag (or this-tag next-tag))
            (insert (format "%-10s" (if both-tags "Tags: " "Tag: ")))
            (cl-flet ((insert-count (tag count face)
                        (insert (concat (propertize tag 'font-lock-face 'magit-tag)
                                        (and (> count 0)
                                             (format " (%s)"
                                                     (propertize
                                                      (format "%s" count)
                                                      'font-lock-face face)))))))
              (when this-tag  (insert-count this-tag this-cnt 'magit-branch-local))
              (when both-tags (insert ", "))
              (when next-tag  (insert-count next-tag next-cnt 'magit-tag)))
            (insert "\n")))))

    ;;------------------------------------------------------------
    ;; Auxiliary Headers
    ;;------------------------------------------------------------

    (define (magit-insert-user-header)
      "Insert a header line about the current user."
      (let ((name  (magit-get "user.name"))
            (email (magit-get "user.email")))
        (when (and name email)
          (magit-insert-section (user name)
            (insert (format "%-10s" "User: "))
            (insert (propertize name 'font-lock-face 'magit-log-author))
            (insert " <" email ">\n")))))

    (define (magit-insert-repo-header)
      "Insert a header line showing the path to the repository top-level."
      (let ((topdir (magit-toplevel)))
        (magit-insert-section (repo topdir)
          (insert (format "%-10s%s\n" "Repo: " (abbreviate-file-name topdir))))))

    (define (magit-insert-remote-header)
      "Insert a header line about the remote of the current branch.

If no remote is configured for the current branch, then fall back
showing the \"origin\" remote, or if that does not exist the first
remote in alphabetic order."
      (when-let* ((name (magit-get-some-remote))
                  ;; Under certain configurations it's possible for
                  ;; url to be nil, when name is not, see #2858.
                  (url (magit-get "remote" name "url")))
        (magit-insert-section (remote name)
          (insert (format "%-10s" "Remote: "))
          (insert (propertize name 'font-lock-face 'magit-branch-remote) " ")
          (insert url "\n"))))

    ;;------------------------------------------------------------
    ;; File Sections
    ;;------------------------------------------------------------

    (defvar-keymap magit-untracked-section-map
      :doc "Keymap for the `untracked' section."
      "<remap> <magit-delete-thing>" 'magit-discard
      "<remap> <magit-stage-files>"  'magit-stage
      "<2>" (magit-menu-item "Discard files" 'magit-discard)
      "<1>" (magit-menu-item "Stage files"   'magit-stage))

    ;; `magit-define-section-jumper` is not hygienic across a library
    ;; (magit-log.scm's note), so the five jumpers are written out.
    (define (%magit-status-section-jump type heading expand)
      (let ((section (magit-get-section
                      (cons (cons type #f)
                            (magit-section-ident (magit-root-section))))))
        (if section
            (begin
              (goto-char (oref section start))
              (when expand
                (with-local-quit (magit-section-show section))
                (recenter 0)))
            (message "Section \"%s\" wasn't found" heading))))

    (define-command (magit-jump-to-untracked . args)
      "Jump to the section \"Untracked files\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-status-section-jump 'untracked "Untracked files"
                                  (and (pair? args) (car args))))

    (define-command (magit-jump-to-tracked . args)
      "Jump to the section \"Tracked files\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-status-section-jump 'tracked "Tracked files"
                                  (and (pair? args) (car args))))

    (define-command (magit-jump-to-ignored . args)
      "Jump to the section \"Ignored files\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-status-section-jump 'ignored "Ignored files"
                                  (and (pair? args) (car args))))

    (define-command (magit-jump-to-skip-worktree . args)
      "Jump to the section \"Skip-worktree files\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-status-section-jump 'skip-worktree "Skip-worktree files"
                                  (and (pair? args) (car args))))

    (define-command (magit-jump-to-assume-unchanged . args)
      "Jump to the section \"Assume-unchanged files\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-status-section-jump 'assume-unchanged "Assume-unchanged files"
                                  (and (pair? args) (car args))))

    (define (magit-insert-untracked-files)
      "Maybe insert a list of untracked files.

List files if `magit-status-show-untracked-files' is non-nil, but also
take the local value of Git variable `status.showUntrackedFiles' into
account.  The local value of the Lisp variable takes precedence over the
local value of the Git variable.  The global value of the Git variable
is always ignored."
      (magit-insert-files 'untracked magit-list-untracked-files))

    (define (magit-insert-tracked-files)
      "Insert a list of tracked files.
Honor the buffer's file filter, which can be set using \"D - -\"."
      (magit-insert-files 'tracked magit-list-files))

    (define (magit-insert-ignored-files)
      "Insert a list of ignored files.
Honor the buffer's file filter, which can be set using \"D - -\"."
      (magit-insert-files 'ignored (lambda (files)
                                     (magit-ignored-files "--directory" files))))

    (define (magit-insert-skip-worktree-files)
      "Insert a list of skip-worktree files.
Honor the buffer's file filter, which can be set using \"D - -\"."
      (magit-insert-files 'skip-worktree magit-skip-worktree-files))

    (define (magit-insert-assume-unchanged-files)
      "Insert a list of files that are assumed to be unchanged.
Honor the buffer's file filter, which can be set using \"D - -\"."
      (magit-insert-files 'assume-unchanged magit-assume-unchanged-files))

    (define (magit-insert-files type fn)
      (when-let ((files (funcall fn
                                 (and (magit-buffer-diff-files)
                                      (cons "--" (magit-buffer-diff-files))))))
        (magit-insert-section section ((eval type) #f #t)
          (magit-insert-heading (%length files)
            (let ((title (symbol-name type)))
              (format "%s%s files"
                      (string (capitalize (string-ref title 0)))
                      (substring title 1))))
          (magit-insert-section-body
            (call-with-buffer-local
             'magit-section-insert-in-reverse #t
             (lambda ()
               (let ((limit (*magit-status-file-list-limit*)))
                 (while-e (and (pair? files) (> limit 0))
                   (decf limit)
                   (let ((file (pop files)))
                     (magit-insert-section (file file)
                       (insert (funcall (*magit-format-file-function*)
                                        'list file 'magit-filename))
                       (insert "\n"))))
                 (when (pair? files)
                   (magit-insert-section (info)
                     (insert (propertize
                              (format "%s files not listed\n" (%length files))
                              'face 'warning)))))))
            (insert "\n")
            (oset section children (nreverse (oref section children)))))))

    ;; Emacs's `magit-define-section-jumper' gives each jumper its
    ;; transient description, an `:if' asking whether the current mode's
    ;; sections hook inserts the section, and an `:inapt-if-not' asking
    ;; whether the section is present. The four libraries write the
    ;; command bodies out (the macro could not be used before transient
    ;; was ported), so the same prototype is registered here.
    (magit--register-section-jumper!
     magit-jump-to-untracked "Untracked files" 'untracked #f
     magit-insert-untracked-files)
    (magit--register-section-jumper!
     magit-jump-to-tracked "Tracked files" 'tracked #f
     magit-insert-tracked-files)
    (magit--register-section-jumper!
     magit-jump-to-ignored "Ignored files" 'ignored #f
     magit-insert-ignored-files)
    (magit--register-section-jumper!
     magit-jump-to-skip-worktree "Skip-worktree files" 'skip-worktree #f
     magit-insert-skip-worktree-files)
    (magit--register-section-jumper!
     magit-jump-to-assume-unchanged "Assume-unchanged files"
     'assume-unchanged #f magit-insert-assume-unchanged-files)

    ;; The hook's standard, installed where the inserters exist. The
    ;; bisect inserters are omitted until magit-bisect.el lands (the
    ;; header lists them); stashes is here because magit-stash has.
    (magit-status-sections-hook
     (list magit-insert-status-headers
           magit-insert-merge-log
           magit-insert-rebase-sequence
           magit-insert-am-sequence
           magit-insert-sequencer-sequence
           magit-insert-untracked-files
           magit-insert-unstaged-changes
           magit-insert-staged-changes
           magit-insert-stashes
           magit-insert-unpushed-to-pushremote
           magit-insert-unpushed-to-upstream-or-recent
           magit-insert-unpulled-from-pushremote
           magit-insert-unpulled-from-upstream))

    (magit-status-headers-hook
     (list magit-insert-error-header
           magit-insert-diff-filter-header
           magit-insert-head-branch-header
           magit-insert-upstream-branch-header
           magit-insert-push-branch-header
           magit-insert-tags-header))

    (magit-register-section-hook! 'magit-status-sections-hook
                                  magit-status-sections-hook)
    (register-magit-mode-function! 'magit-status-mode magit-status-mode)
    (register-magit-refresh-buffer! 'magit-status-mode
                                    magit-status-refresh-buffer)
    (*magit-status-setup-buffer-function* magit-status-setup-buffer)
    (register-magit-setup-buffer! 'magit-status-mode
                                  magit-status-setup-buffer)

    ))
