(define-library (schemacs external magit magit-apply)
  ;; GNU Magit's `lisp/magit-apply.el' (Magit 4.7.2), ported in the
  ;; file's order: the commands that apply diffs to the working tree or
  ;; the index - apply, stage, unstage, discard and reverse - and the
  ;; smerge helpers at the end.
  ;;
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **What a reader has to know.**
  ;;
  ;;   * `defcustom' -> a starred parameter read by calling it; hooks
  ;;     keep Emacs's bare names and are parameters too.
  ;;   * `defun` -> `define`, with `(interactive ...)` -> `define-command`.
  ;;   * The file's read-symbol-shorthands block is the import renames
  ;;     the other magit libraries carry (`when$' and friends), and
  ;;     `##oref` becomes `(lambda (x) (oref x ...))`.
  ;;   * `this-command' is the bound *procedure* here; its name comes
  ;;     from the command registry (`%magit-apply-command-name').
  ;;
  ;; **Named gaps**, each for something this tree does not have:
  ;;
  ;;   * `magit-sequence` and `magit-patch` - the two seams below.
  ;;     `magit-wip`'s two hook functions are seams here
  ;;     (`*magit-run-before-change-functions*' and
  ;;     `*magit-run-after-apply-functions*'), because magit-wip is
  ;;     above this library in the import graph (files -> apply,
  ;;     commit -> sequence -> merge -> files); magit-wip's mode
  ;;     installs them.
  ;;   * `dired-rm-...` trash handling in discard (dired's trash
  ;;     machinery) - see the discard tranche.
  ;;
  ;; Ported so far: the options and the Apply commands (`:53-280').
  (export
   *magit-delete-by-moving-to-trash* *magit-unstage-committed*
   *magit-reverse-atomically* magit-post-stage-hook
   magit-post-unstage-hook
   *magit-am-function* *magit-patch-apply-function*
   *magit-run-before-change-functions* *magit-run-after-apply-functions*
   magit-run-before-change-functions magit-run-after-apply-functions
   magit-apply magit-apply--section-content magit-apply-diffs
   magit-apply-diff magit-apply--adjust-hunk-new-starts
   magit-apply--adjust-hunk-new-start magit-apply-hunks magit-apply-hunk
   magit-apply-region magit-apply-patch magit-apply--get-selection
   magit-apply--get-diffs magit-apply--ignore-whitespace-p
   magit-stage magit-stage-files magit-stage-modified magit-stage-1
   magit-stage-untracked magit-post-stage-hook-commands
   magit-run-post-stage-hook magit-unstage magit-unstage-files
   magit-unstage-1 magit-unstage-intent magit-unstage-all
   magit-post-unstage-hook-commands magit-run-post-unstage-hook
   magit-reverse magit-reverse-region magit-reverse-hunk magit-reverse-hunks
   magit-reverse-file magit-reverse-files magit-reverse-apply
   magit-reverse-in-index magit-copy-diff-as-kill
   ;; Discard and the smerge commands.
   magit-discard magit-discard-untracked magit-discard-region
   magit-discard-hunk magit-discard-hunks magit-discard-apply
   magit-discard-file magit-discard-files magit-discard-files--resolve
   magit-discard-files--resurrect magit-discard-files--delete
   magit-discard-files--rename magit-discard-files--discard
   *magit-checkout-stage-function* *magit-checkout-read-stage-function*
   *smerge-functions* magit-smerge-keep-current magit-smerge-keep-upper
   magit-smerge-keep-base magit-smerge-keep-lower magit-smerge-keep-all
   magit-call-smerge
   *magit-submodule-add-1-function*
   *magit-submodule-read-name-for-path-function*)

  (import
    (scheme base)
    (only (guile) parameterize make-parameter)
    (rename (only (guile) format) (format %gformat))
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$)
            (cond-let--thread$ thread$)
            (cond-let--when$ when$)
            (cond-let--and-let* and-let*)
            (cond-let--and-let and-let)
            (cond-let--if-let* if-let*)
            (cond-let--if-let if-let)
            (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let)
            (cond-let--and> cond-let--and>))
    (only (schemacs custom) define-custom)
    (only (schemacs data) atom string-to-number number-to-string)
    (only (schemacs subr) ensure-list with-temp-buffer user-error)
    (only (schemacs core syntax-macros) dolist)
    (only (schemacs fns) mapcar mapconcat concat length= mapc nreverse nth
          nconc)
    (only (schemacs core subr-x) string-join)
    (only (schemacs command) define-command call-interactively
          current-prefix-arg command-record-of command-name)
    (only (schemacs simple) *this-command* kill-new)
    (only (schemacs buffer) current-buffer buffer-local-value
          set-buffer-local-value! with-current-buffer default-directory)
    (only (schemacs editfns) buffer-substring-no-properties insert point
          format buffer-string goto-char save-excursion)
    (only (schemacs search) string-match replace-match)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs core cl-seq) cl-find-if)
    (only (schemacs core eieio) oref)
    (only (schemacs external magit magit-base) magit-hunk-section-p
          magit-file-section-p magit-confirm magit-confirm-files
          magit--separate magit-read-char-case)
    (only (schemacs external magit magit-mode) *magit-inhibit-refresh*
          magit-refresh magit-run-hook-with-benchmark magit-buffer-revision)
    (only (schemacs external magit magit-section)
          magit-current-section magit-get-section magit-section-ident
          magit-root-section magit-region-sections magit-section-match
          magit-region-values magit-section-value-if
          magit-section-parent-value)
    (only (schemacs external magit magit-diff)
          magit-diff-type magit-diff-scope magit-diff-get-context
          magit-diff-ignore-any-space-p magit-diff-context-p
          magit-diff--combined-p magit-diff-file-header
          magit-diff-hunk-region-patch diff-hunk-header-re-unified
          magit-buffer-diff-args magit-buffer-diff-files
          magit-buffer-diff-range magit-diff-visit-file--noselect)
    (only (schemacs external magit magit-process) magit-run-git-with-input
          magit-run-git)
    (only (schemacs external magit magit-git)
          magit-with-toplevel magit-ignored-files magit-unstaged-files
          magit-untracked-files magit-anything-staged-p
          magit-anything-unstaged-p magit-staged-files magit-no-commit-p
          magit-git-repo-p magit-get-some-remote magit-git-insert
          magit--with-temp-process-buffer magit-binary-files magit-get
          magit-toplevel magit-commit-at-point magit-list-untracked-files
          magit-file-status magit-call-git magit-git-string
          magit-file-at-point magit-anything-unmerged-p)
    (only (schemacs external magit magit-autorevert)
          magit-auto-revert-mode-variable
          magit-turn-on-auto-revert-mode-if-desired)
    (only (schemacs fileio) file-symlink-p directory-file-name
          file-name-concat file-name-as-directory expand-file-name
          rename-file file-exists-p file-name-directory)
    (only (schemacs core seq) seq-filter seq-remove)
    (only (schemacs files) delete-file make-directory save-buffer
          get-file-buffer kill-buffer)
    (only (schemacs dired) dired-delete-file dired-clean-up-after-deletion
          *dired-recursive-deletes*)
    (only (schemacs files) *delete-by-moving-to-trash*)
    (only (schemacs search) re-search-forward regexp-quote string-match-p)
    (only (schemacs editfns) point-max point-min widen save-restriction)
    (only (schemacs core derived) derived-mode-p))

  (begin
    ;;----------------------------------------------------------------
    ;; Options (`magit-apply.el:53-109').
    ;;----------------------------------------------------------------

    (define-custom *magit-delete-by-moving-to-trash* #t
      "Whether Magit uses the system's trash can.

You should absolutely not disable this and also remove `discard'
from `magit-no-confirm'.  You shouldn't do that even if you have
all of the Magit-Wip modes enabled, because those modes do not
track any files that are not tracked in the proper branch."
      :package-version '(magit . "2.1.0")
      :group 'magit-essentials
      :type 'boolean)

    (define-custom *magit-unstage-committed* #t
      "Whether unstaging a committed change reverts it instead.

A committed change cannot be unstaged, because staging and
unstaging are actions that are concerned with the differences
between the index and the working tree, not with committed
changes.

If this option is non-nil (the default), then typing \"u\"
\\(`magit-unstage') on a committed change, causes it to be
reversed in the index but not the working tree.  For more
information see command `magit-reverse-in-index'."
      :package-version '(magit . "2.4.1")
      :group 'magit-commands
      :type 'boolean)

    (define-custom *magit-reverse-atomically* #f
      "Whether to reverse changes atomically.

If some changes can be reversed while others cannot, then nothing
is reversed if the value of this option is non-nil.  But when it
is nil, then the changes that can be reversed are reversed and
for the other changes diff files are created that contain the
rejected reversals."
      :package-version '(magit . "2.7.0")
      :group 'magit-commands
      :type 'boolean)

    (define-custom magit-post-stage-hook '()
      "Hook run after staging changes.
This hook is run by `magit-refresh' if `this-command'
is a member of `magit-post-stage-hook-commands'."
      :package-version '(magit . "2.90.0")
      :group 'magit-commands
      :type 'hook)

    (define-custom magit-post-unstage-hook '()
      "Hook run after unstaging changes.
This hook is run by `magit-refresh' if `this-command'
is a member of `magit-post-unstage-hook-commands'."
      :package-version '(magit . "2.90.0")
      :group 'magit-commands
      :type 'hook)

    ;; Seams for `magit-sequence' / `magit-patch' / `magit-wip':
    ;; `declare-function`s in Emacs, none of which are ported. The two
    ;; wip hooks are no-ops until then - the commands must still apply
    ;; their changes.
    (define *magit-am-function* (make-parameter #f))
    (define *magit-patch-apply-function* (make-parameter #f))
    (define *magit-run-before-change-functions* (make-parameter #f))
    (define *magit-run-after-apply-functions* (make-parameter #f))

    (define (magit-run-before-change-functions files task)
      ;; Emacs's magit-wip function; a no-op until that library is
      ;; ported, because the change must apply without it.
      ;; Emacs's answer is nil; a `when` answers the unspecified value,
      ;; which is true.
      (let ((f (*magit-run-before-change-functions*)))
        (if f (f files task) #f)))

    (define (magit-run-after-apply-functions files task)
      (let ((f (*magit-run-after-apply-functions*)))
        (if f (f files task) #f)))

    (define (%magit-apply-command-name)
      ;; Emacs's `(symbol-name this-command)'; `*this-command*` is the
      ;; procedure here, so the name comes from its command record.
      (let ((command (*this-command*)))
        (and (procedure? command)
             (let ((record (command-record-of command)))
               (and record (command-name record))))))

    ;;----------------------------------------------------------------
    ;; Commands - Apply (`magit-apply.el:110-280').
    ;;----------------------------------------------------------------

    (define-command (magit-apply . args)
      "Apply the change at point to the working tree.
With a prefix argument fallback to a 3-way merge.  Doing
so causes the change to be applied to the index as well."
      (interactive (and (current-prefix-arg) (list "--3way")))
      (let ((selection (magit-apply--get-selection)))
        (when selection
          (let ((type (magit-diff-type))
                (scope (magit-diff-scope)))
            (cond ((memq type '(unstaged staged))
                   (user-error "Change is already in the working tree"))
                  ((and (eq? type 'untracked) (memq scope '(file files)))
                   (let ((am (*magit-am-function*)))
                     (if am
                         (am)
                         (error "magit-am: load `(schemacs external magit magit-all)' first"))))
                  ((and (eq? type 'rebase-sequence) (eq? scope 'file))
                   (let ((patch-apply (*magit-patch-apply-function*)))
                     (if patch-apply
                         (patch-apply)
                         (error "magit-patch-apply: load `(schemacs external magit magit-all)' first"))))
                  ((eq? scope 'region) (apply magit-apply-region selection args))
                  ((eq? scope 'hunk)   (apply magit-apply-hunk selection args))
                  ((eq? scope 'hunks)  (apply magit-apply-hunks selection args))
                  ((eq? scope 'file)   (apply magit-apply-diff selection args))
                  ((eq? scope 'files)  (apply magit-apply-diffs selection args)))))))

    (define (magit-apply--section-content section)
      (buffer-substring-no-properties (if (magit-hunk-section-p section)
                                          (oref section start)
                                        (oref section content))
                                      (oref section end)))

    (define (magit-apply-diffs sections . args)
      (let ((sections (magit-apply--get-diffs sections)))
        (magit-apply-patch sections args
                           (mapconcat
                            (lambda (section)
                              (concat (magit-diff-file-header section)
                                      (magit-apply--section-content section)))
                            sections ""))))

    (define (magit-apply-diff section . args)
      (let ((section (car (magit-apply--get-diffs (list section)))))
        (magit-apply-patch section args
                           (concat (magit-diff-file-header section)
                                   (magit-apply--section-content section)))))

    (define (magit-apply--adjust-hunk-new-starts hunks)
      "Adjust new line numbers in headers of HUNKS for partial application.
HUNKS should be a list of ordered, contiguous hunks to be applied
from a file.  For example, if there is a sequence of hunks with
the headers

  @@ -2,6 +2,7 @@
  @@ -10,6 +11,7 @@
  @@ -18,6 +20,7 @@

and only the second and third are to be applied, they would be
adjusted as \"@@ -10,6 +10,7 @@\" and \"@@ -18,6 +19,7 @@\"."
      (let* ((first-hunk (car hunks))
             (offset (if (string-match diff-hunk-header-re-unified first-hunk)
                         (- (string-to-number (match-str 3 first-hunk))
                            (string-to-number (match-str 1 first-hunk)))
                       (error "Header hunks have to be applied individually"))))
        (if (= offset 0)
            hunks
            (mapcar (lambda (hunk)
                      (if (string-match diff-hunk-header-re-unified hunk)
                          (replace-match (number-to-string
                                          (- (string-to-number (match-str 3 hunk))
                                             offset))
                                         #t #t hunk 3)
                        (error "Hunk does not have expected header")))
                    hunks))))

    (define (magit-apply--adjust-hunk-new-start hunk)
      (car (magit-apply--adjust-hunk-new-starts (list hunk))))

    (define (magit-apply-hunks hunks . args)
      (let ((file (oref (car hunks) parent)))
        (when (magit-diff--combined-p file)
          (user-error "Cannot un-/stage resolution hunks.  Stage the whole file"))
        (magit-apply-patch
         file args
         (concat (oref file header)
                 (string-join (magit-apply--adjust-hunk-new-starts
                               (mapcar magit-apply--section-content hunks)))))))

    (define (magit-apply-hunk hunk . args)
      (let ((file (oref hunk parent)))
        (when (magit-diff--combined-p file)
          (user-error "Cannot un-/stage resolution hunks.  Stage the whole file"))
        (let* ((header (car (oref hunk value)))
               (header (and (symbol? header) header))
               (content (magit-apply--section-content hunk)))
          (magit-apply-patch
           file args
           (concat (magit-diff-file-header hunk (not (eq? header 'rename)))
                   (if header
                       content
                     (magit-apply--adjust-hunk-new-start content)))))))

    (define (magit-apply-region hunk . args)
      (let ((file (oref hunk parent)))
        (when (magit-diff--combined-p file)
          (user-error "Cannot un-/stage resolution hunks.  Stage the whole file"))
        (magit-apply-patch
         file args
         (concat (magit-diff-file-header hunk)
                 (magit-apply--adjust-hunk-new-start
                  (magit-diff-hunk-region-patch hunk args))))))

    (define (magit-apply-patch section-s args patch)
      (let* ((files (if (atom section-s)
                        (list (oref section-s value))
                      (mapcar (lambda (section) (oref section value)) section-s)))
             (command (%magit-apply-command-name))
             (command (if (and command (string-match "^magit-\\([^-]+\\)" command))
                          (match-str 1 command)
                        "apply"))
             (context (magit-diff-get-context))
             (ignore-context (magit-diff-ignore-any-space-p)))
        (unless (magit-diff-context-p)
          (user-error "Not enough context to apply patch.  Increase the context"))
        (unless (*magit-inhibit-refresh*)
          (let ((run-before (*magit-run-before-change-functions*)))
            (when run-before (run-before files command))))
        ;; Elisp's `if' takes several ELSE forms; the refresh is the
        ;; second of them.
        (if (equal? command "copy-diff-as-kill")
            (kill-new patch)
            (begin
              (with-temp-buffer
                (insert patch)
                (parameterize ((*magit-inhibit-refresh* #t))
                  (magit-run-git-with-input
                   "apply" args "-p0"
                   (if ignore-context "-C0" (format "-C%s" context))
                   "--ignore-space-change" "-")))
              (unless (*magit-inhibit-refresh*)
                (let ((run-after (*magit-run-after-apply-functions*)))
                  (when run-after (run-after files command)))
                (magit-refresh))))))

    (define (magit-apply--get-selection . noerror-arg)
      (let ((noerror (and (pair? noerror-arg) (car noerror-arg))))
        (or (magit-region-sections '(hunk file module) #t)
            (let* ((section (magit-current-section))
                   (type (oref section type)))
              (cond ((memq type '(hunk file module)) section)
                    ((memq type '(staged unstaged stashed-index
                                 stashed-worktree stashed-untracked))
                     (oref section children))
                    ((eq? type 'untracked) #t)
                    (noerror #f)
                    (else (user-error "Cannot apply this, it's not a change")))))))

    (define (magit-apply--get-diffs sections)
      (if (magit-section-match '(file diffstat))
          (mapcar (lambda (section)
                    (or (magit-get-section
                         (append `((file . ,(oref section value)))
                                 (magit-section-ident (magit-root-section))))
                        (error "Cannot get required diff headers")))
                  sections)
          sections))

    (define (magit-apply--ignore-whitespace-p selection type scope)
      "Return t if it is necessary and possible to ignore whitespace.
It is necessary to do so when the diff ignores whitespace changes
and whole files are being applied.  It is possible when no binary
files are involved.  If it is both necessary and impossible, then
return nil, possibly causing whitespace changes to be applied."
      (and (memq type '(unstaged staged))
           (memq scope '(file files list))
           (cl-find-if (lambda (arg)
                         (member arg '("--ignore-space-at-eol"
                                       "--ignore-space-change"
                                       "--ignore-all-space"
                                       "--ignore-blank-lines")))
                       (magit-buffer-diff-args))
           (not (cl-find-if (lambda (section) (oref section binary))
                            (ensure-list selection)))))

    ;;----------------------------------------------------------------
    ;; Commands - Stage (`magit-apply.el:283-406').
    ;;----------------------------------------------------------------

    ;; `magit-submodule' and `borg' are not ported; the submodule
    ;; calls signal by name and the borg arms are the constant facts
    ;; Emacs's `boundp'/'fboundp' ask (a package that is not here).
    (define *magit-submodule-add-1-function* (make-parameter #f))
    (define *magit-submodule-read-name-for-path-function*
      (make-parameter #f))

    (define-command (magit-stage . intent-arg)
      "Add the change at point to the staging area.
With a prefix argument, INTENT, and an untracked file (or files)
at point, stage the file but not its content."
      (interactive "P")
      (let ((intent (and (pair? intent-arg) (car intent-arg))))
        (let ((s (and (derived-mode-p 'magit-mode)
                      (magit-apply--get-selection))))
          (if s
              (let* ((type (magit-diff-type))
                     (scope (magit-diff-scope))
                     (iw (magit-apply--ignore-whitespace-p s type scope)))
                (cond
                 ((eq? type 'untracked) (magit-stage-untracked intent))
                 ((and (eq? type 'unstaged) (eq? scope 'region))
                  (magit-apply-region s "--cached"))
                 ((and (eq? type 'unstaged) (eq? scope 'hunk))
                  (magit-apply-hunk s "--cached"))
                 ((and (eq? type 'unstaged) (eq? scope 'hunks))
                  (magit-apply-hunks s "--cached"))
                 ((and (eq? type 'unstaged) (eq? scope 'file) iw)
                  (magit-apply-diff s "--cached"))
                 ((and (eq? type 'unstaged) (memq scope '(files list)) iw)
                  (magit-apply-diffs s "--cached"))
                 ((and (eq? type 'unstaged) (eq? scope 'file))
                  (magit-stage-1 "-u" (list (oref s value))))
                 ((and (eq? type 'unstaged) (eq? scope 'files))
                  (magit-stage-1 "-u" (magit-region-values #f #t)))
                 ((and (eq? type 'unstaged) (eq? scope 'list))
                  (magit-stage-modified))
                 ((eq? type 'staged) (user-error "Already staged"))
                 ((eq? type 'committed)
                  (user-error "Cannot stage committed changes"))
                 ((eq? type 'undefined)
                  (user-error "Cannot stage this change"))))
              (call-interactively magit-stage-files)))))

    (define-command (magit-stage-files files . force-arg)
      "Read one or more files and stage all changes in those files.
With prefix argument FORCE, offer ignored files for completion."
      (interactive
       (let* ((force (current-prefix-arg))
              (choices (if force
                           (magit-ignored-files)
                           (nconc (magit-unstaged-files)
                                  (magit-untracked-files))))
              (default (or (magit-section-value-if 'file)
                           (magit-file-relative-name)))
              (default (car (member default choices))))
         (list (magit-completing-read-multiple
                (if force "Stage ignored file,s: " "Stage file,s: ")
                choices #f #t #f #f default)
               force)))
      (let ((force (and (pair? force-arg) (car force-arg))))
        (magit-with-toplevel
          (magit-stage-1 (and force "--force") files))))

    (define-command (magit-stage-modified . all-arg)
      "Stage all changes to files modified in the worktree.
Stage all new content of tracked files and remove tracked files
that no longer exist in the working tree from the index also.
With a prefix argument also stage previously untracked (but not
ignored) files."
      (interactive "P")
      (let ((all (and (pair? all-arg) (car all-arg))))
        (when (magit-anything-staged-p)
          (magit-confirm 'stage-all-changes))
        (magit-with-toplevel
          (magit-stage-1 (if all "--all" "-u") (magit-buffer-diff-files)))))

    (define (magit-stage-1 arg . files-arg)
      (let ((files (and (pair? files-arg) (car files-arg))))
        (magit-run-before-change-functions files "stage")
        (magit-run-git "add" arg (if files (cons "--" files) "."))
        (when (magit-auto-revert-mode-variable)
          (mapc magit-turn-on-auto-revert-mode-if-desired files))
        (magit-run-after-apply-functions files "stage")))

    (define (magit-stage-untracked . intent-arg)
      (let* ((intent (and (pair? intent-arg) (car intent-arg)))
             (section (magit-current-section))
             (scope (magit-diff-scope))
             (files (cond ((eq? scope 'file) (list (oref section value)))
                          ((eq? scope 'files) (magit-region-values #f #t))
                          ((eq? scope 'list) (magit-untracked-files))))
             (plain '()) (repos '()))
        (dolist (file files)
          (if (and (not (file-symlink-p file))
                   (magit-git-repo-p file #t))
              (set! repos (cons file repos))
              (set! plain (cons file plain))))
        (magit-run-before-change-functions files "stage")
        (when (pair? plain)
          (magit-run-git "add" (and intent "--intent-to-add")
                         "--" plain)
          (when (magit-auto-revert-mode-variable)
            (mapc magit-turn-on-auto-revert-mode-if-desired plain)))
        (dolist (repo repos)
          (save-excursion
            (let ((section (magit-get-section
                            `((file . ,repo) (untracked) (status)))))
              (when section
                (goto-char (oref section start))
                (let* ((topdir (magit-toplevel))
                       (url (parameterize
                                ((default-directory
                                  (file-name-as-directory
                                   (expand-file-name repo))))
                              (or (magit-get "remote"
                                             (magit-get-some-remote) "url")
                                  (file-name-concat "." repo))))
                       ;; `borg-user-emacs-directory' and borg's two
                       ;; functions are not bound here - Emacs's
                       ;; `boundp'/'fboundp' answer nil - so the borg
                       ;; arm is dead, as the constant `#f' says.
                       (package #f))
                  (let ((add (*magit-submodule-add-1-function*))
                        (read-name
                         (*magit-submodule-read-name-for-path-function*)))
                    (if (and add read-name)
                        (add url repo (read-name repo package))
                        (error "magit-submodule-add-1: load `(schemacs external magit magit-all)' first"))))))))
        (magit-run-after-apply-functions files "stage")))

    (define magit-post-stage-hook-commands
      '("magit-stage" "magit-stage-files" "magit-stage-modified"
        "magit-file-stage"))

    (define-command (magit-run-post-stage-hook)
      (interactive)
      (when (member (%magit-apply-command-name) magit-post-stage-hook-commands)
        (magit-run-hook-with-benchmark (magit-post-stage-hook))))

    ;; The Reverse section (`:684-742') is carried ahead of Unstage:
    ;; `magit-unstage''s committed branch calls `magit-reverse-in-index'
    ;; (the file's placement pattern).
    ;;----------------------------------------------------------------
    ;; Commands - Reverse (`magit-apply.el:684-742').
    ;;----------------------------------------------------------------

    (define-command (magit-reverse . args)
      "Reverse the change at point in the working tree.
With a prefix argument fallback to a 3-way merge.  Doing
so causes the change to be applied to the index as well."
      (interactive (and (current-prefix-arg) (list "--3way")))
      (let ((selection (magit-apply--get-selection)))
        (when selection
          (let ((type (magit-diff-type))
                (scope (magit-diff-scope)))
            (cond ((eq? type 'untracked)
                   (user-error "Cannot reverse untracked changes"))
                  ((eq? type 'unstaged)
                   (user-error "Cannot reverse unstaged changes"))
                  ((eq? scope 'region) (apply magit-reverse-region selection args))
                  ((eq? scope 'hunk)   (apply magit-reverse-hunk selection args))
                  ((eq? scope 'hunks)  (apply magit-reverse-hunks selection args))
                  ((eq? scope 'file)   (apply magit-reverse-file selection args))
                  ((memq scope '(files list))
                   (apply magit-reverse-files selection args)))))))

    (define (magit-reverse-region section args)
      (magit-confirm 'reverse "Reverse region")
      (magit-reverse-apply section magit-apply-region args))

    (define (magit-reverse-hunk section args)
      (magit-confirm 'reverse "Reverse hunk")
      (magit-reverse-apply section magit-apply-hunk args))

    (define (magit-reverse-hunks sections args)
      (magit-confirm 'reverse
        (list "Reverse %d hunks from %s"
              (length sections)
              (magit-section-parent-value (car sections))))
      (magit-reverse-apply sections magit-apply-hunks args))

    (define (magit-reverse-file section args)
      (magit-reverse-files (list section) args))

    (define (magit-reverse-files sections args)
      (let* ((bs (magit-binary-files
                  (cond ((derived-mode-p 'magit-revision-mode)
                         (magit-buffer-diff-range))
                        ((derived-mode-p 'magit-diff-mode)
                         (magit-buffer-diff-range))
                        (else "--cached"))))
             (split (magit--separate
                     (lambda (section) (member (oref section value) bs))
                     sections))
             (binaries (car split))
             (sections (cadr split)))
        (magit-confirm-files 'reverse (mapcar (lambda (section)
                                                (oref section value))
                                              sections))
        (cond ((length= sections 1)
               (magit-reverse-apply (car sections) magit-apply-diff args))
              ((pair? sections)
               (magit-reverse-apply sections magit-apply-diffs args)))
        (when binaries
          (user-error "Cannot reverse binary files"))))

    (define (magit-reverse-apply section-s apply args)
      (apply section-s "--reverse" args
             (and (not (*magit-reverse-atomically*))
                  (not (member "--3way" args))
                  "--reject")))

    (define-command (magit-reverse-in-index . args)
      "Reverse the change at point in the index but not the working tree.

Use this command to extract a change from `HEAD', while leaving
it in the working tree, so that it can later be committed using
a separate commit.  A typical workflow would be:

0. Optionally make sure that there are no uncommitted changes.
1. Visit the `HEAD' commit and navigate to the change that should
   not have been included in that commit.
2. Type \"u\" (`magit-unstage') to reverse it in the index.
   This assumes that `magit-unstage-committed' is non-nil.
3. Type \"c e\" to extend `HEAD' with the staged changes,
   including those that were already staged before.
4. Optionally stage the remaining changes using \"s\" or \"S\"
   and then type \"c c\" to create a new commit."
      (interactive)
      (magit-reverse (cons "--cached" args)))

    ;;----------------------------------------------------------------
    ;; Commands - Unstage (`magit-apply.el:408-484').
    ;;----------------------------------------------------------------

    (define-command (magit-unstage)
      "Remove the change at point from the staging area."
      (interactive)
      (let ((s (magit-apply--get-selection)))
        (when s
          (let* ((type (magit-diff-type))
                 (scope (magit-diff-scope))
                 (iw (magit-apply--ignore-whitespace-p s type scope)))
            (cond
             ((eq? type 'untracked)
              (user-error "Cannot unstage untracked changes"))
             ((and (eq? type 'unstaged) (eq? scope 'file))
              (magit-unstage-intent (list (oref s value))))
             ((and (eq? type 'unstaged) (eq? scope 'files))
              (magit-unstage-intent (magit-region-values #f #t)))
             ((eq? type 'unstaged) (user-error "Already unstaged"))
             ((and (eq? type 'staged) (eq? scope 'region))
              (magit-apply-region s "--reverse" "--cached"))
             ((and (eq? type 'staged) (eq? scope 'hunk))
              (magit-apply-hunk s "--reverse" "--cached"))
             ((and (eq? type 'staged) (eq? scope 'hunks))
              (magit-apply-hunks s "--reverse" "--cached"))
             ((and (eq? type 'staged) (eq? scope 'file) iw)
              (magit-apply-diff s "--reverse" "--cached"))
             ((and (eq? type 'staged) (memq scope '(files list)) iw)
              (magit-apply-diffs s "--reverse" "--cached"))
             ((and (eq? type 'staged) (eq? scope 'file))
              (magit-unstage-1 (list (oref s value))))
             ((and (eq? type 'staged) (eq? scope 'files))
              (magit-unstage-1 (magit-region-values #f #t)))
             ((and (eq? type 'staged) (eq? scope 'list))
              (magit-unstage-all))
             ((eq? type 'committed)
              (if (*magit-unstage-committed*)
                  (magit-reverse-in-index)
                  (user-error "Cannot unstage committed changes")))
             ((eq? type 'undefined)
              (user-error "Cannot unstage this change")))))))

    (define-command (magit-unstage-files files)
      "Read one or more files and unstage all changes to those files."
      (interactive
       (let* ((choices (magit-staged-files))
              (default (or (magit-section-value-if 'file)
                           (magit-file-relative-name)))
              (default (car (member default choices))))
         (list (magit-completing-read-multiple "Unstage file,s: " choices
                                               #f #t #f #f default))))
      (magit-with-toplevel
        (magit-unstage-1 files)))

    (define (magit-unstage-1 files)
      (magit-run-before-change-functions files "unstage")
      (if (magit-no-commit-p)
          (magit-run-git "rm" "--cached" "--" files)
          (magit-run-git "reset" "HEAD" "--" files))
      (magit-run-after-apply-functions files "unstage"))

    (define (magit-unstage-intent files)
      (let ((staged (magit-staged-files)))
        (let ((intent (and staged
                           (seq-filter (lambda (file) (member file staged))
                                       files))))
          (if intent
              (magit-unstage-1 intent)
              (user-error "Already unstaged")))))

    (define-command (magit-unstage-all)
      "Remove all changes from the staging area."
      (interactive)
      (unless (magit-anything-staged-p)
        (user-error "Nothing to unstage"))
      (when (or (magit-anything-unstaged-p)
                (magit-untracked-files))
        (magit-confirm 'unstage-all-changes))
      (magit-run-before-change-functions #f "unstage")
      (magit-run-git "reset" "HEAD" "--" (magit-buffer-diff-files))
      (magit-run-after-apply-functions #f "unstage"))

    (define magit-post-unstage-hook-commands
      '("magit-unstage" "magit-unstage-files" "magit-unstage-all"
        "magit-file-unstage"))

    (define-command (magit-run-post-unstage-hook)
      (interactive)
      (when (member (%magit-apply-command-name) magit-post-unstage-hook-commands)
        (magit-run-hook-with-benchmark (magit-post-unstage-hook))))

    ;;----------------------------------------------------------------
    ;; Smerge Support (`magit-apply.el:785-866').
    ;;
    ;; Carried ahead of Discard because `magit-discard-hunk' uses
    ;; `magit-smerge-keep-current' (the file's placement pattern).
    ;; smerge-mode is above this library: its five functions and its
    ;; `smerge-begin-re' come through `*smerge-functions*`, which
    ;; magit-all fills.
    ;;----------------------------------------------------------------

    (define *smerge-functions* (make-parameter '()))

    (define (%smerge-fn name)
      (let ((cell (assq name (*smerge-functions*))))
        (and (pair? cell) (cdr cell))))

    (define (%smerge-call name . args)
      (let ((f (%smerge-fn name)))
        (if f
            (apply f args)
            (error "%s: load `(schemacs external magit magit-all)' first" name))))

    (define-command (magit-smerge-keep-current)
      "Keep the current version of the conflict at point."
      (interactive)
      (magit-call-smerge 'smerge-keep-current))

    (define-command (magit-smerge-keep-upper)
      "Keep the upper/our version of the conflict at point."
      (interactive)
      (magit-call-smerge 'smerge-keep-upper))

    (define-command (magit-smerge-keep-base)
      "Keep the base version of the conflict at point."
      (interactive)
      (magit-call-smerge 'smerge-keep-base))

    (define-command (magit-smerge-keep-lower)
      "Keep the lower/their version of the conflict at point."
      (interactive)
      (magit-call-smerge 'smerge-keep-lower))

    (define-command (magit-smerge-keep-all)
      "Keep all versions of the conflict at point."
      (interactive)
      (magit-call-smerge 'smerge-keep-all))

    (define (magit-call-smerge fn)
      (let* ((file (magit-file-at-point #t #t))
             (keep (and file (get-file-buffer file)))
             (buf-pos (magit-diff-visit-file--noselect))
             (buf (car buf-pos))
             (pos (cadr buf-pos))
             (keep (eq? keep buf)))
        (with-current-buffer buf
          (save-excursion
            (save-restriction
              (unless (and (<= (point-min) pos) (<= pos (point-max)))
                (widen))
              (goto-char pos)
              ;; Emacs's `(condition-case nil (smerge-match-conflict)
              ;; (error ...))'.
              (if (guard (e (else #f)) (%smerge-call 'smerge-match-conflict) #t)
                  #t
                  (if (eq? fn 'smerge-keep-current)
                      (when (eq? (%magit-apply-command-name) "magit-discard")
                        (re-search-forward (or (%smerge-fn 'smerge-begin-re) "")
                                           #f #t)
                        (set! fn
                              (magit-read-char-case
                                  "Keep side: " #t
                                (#\o "[o]urs/upper" 'smerge-keep-upper)
                                (#\b "[b]ase" 'smerge-keep-base)
                                (#\t "[t]heirs/lower" 'smerge-keep-lower))))
                      (re-search-forward (or (%smerge-fn 'smerge-begin-re) "")
                                         #f #t)))
              (%smerge-call fn))
            (when (and keep (magit-anything-unmerged-p file))
              (%smerge-call 'smerge-start-session))
            (save-buffer))
          (unless keep
            (kill-buffer buf))
          (magit-refresh))))

    ;;----------------------------------------------------------------
    ;; Commands - Discard (`magit-apply.el:486-682').
    ;;----------------------------------------------------------------

    ;; `magit-merge.el''s two stage readers, `declare-function`s in
    ;; Emacs; that library is above this one and magit-all installs
    ;; both seams.
    (define *magit-checkout-stage-function* (make-parameter #f))
    (define *magit-checkout-read-stage-function* (make-parameter #f))

    (define-command (magit-discard)
      "Remove the change at point.

On a hunk or file with unresolved conflicts prompt which side to
keep (while discarding the other).  If point is within the text
of a side, then keep that side without prompting."
      (interactive)
      (let ((selection (magit-apply--get-selection)))
        (when selection
          (let ((type (magit-diff-type))
                (scope (magit-diff-scope)))
            (cond ((eq? type 'committed)
                   (user-error "Cannot discard committed changes"))
                  ((eq? type 'undefined)
                   (user-error "Cannot discard this change"))
                  ((and (eq? type 'untracked) (eq? scope 'list))
                   (magit-discard-untracked))
                  ((eq? scope 'region) (magit-discard-region selection))
                  ((eq? scope 'hunk)   (magit-discard-hunk selection))
                  ((eq? scope 'hunks)  (magit-discard-hunks selection))
                  ((eq? scope 'file)   (magit-discard-file selection))
                  ((eq? scope 'files)  (magit-discard-files selection))
                  ((eq? scope 'list)   (magit-discard-files selection)))))))

    (define (magit-discard-untracked)
      (magit-discard-files--delete
       (magit-with-toplevel (magit-list-untracked-files))
       #f)
      (magit-refresh))

    (define (magit-discard-region section)
      (magit-confirm 'discard "Discard region")
      (magit-discard-apply section magit-apply-region))

    (define (magit-discard-hunk section)
      (magit-confirm 'discard "Discard hunk")
      (let ((file (magit-section-parent-value section)))
        (if (equal? (cddr (car (magit-file-status file))) (list 85 85))
            (magit-smerge-keep-current)
            (magit-discard-apply section magit-apply-hunk))))

    (define (magit-discard-hunks sections)
      (magit-confirm 'discard
        (list "Discard %d hunks from %s"
              (length sections)
              (magit-section-parent-value (car sections))))
      (magit-discard-apply sections magit-apply-hunks))

    (define (magit-discard-apply section-s apply)
      (let ((primus (if (atom section-s) section-s (car section-s))))
        (cond ((eq? (magit-diff-type primus) 'unstaged)
               (apply section-s "--reverse"))
              ((magit-anything-unstaged-p
                #f (if (magit-file-section-p primus)
                       (oref primus value)
                     (magit-section-parent-value primus)))
               (let ((*magit-inhibit-refresh* #t))
                 (apply section-s "--reverse" "--cached")
                 (apply section-s "--reverse" "--reject"))
               (magit-refresh))
              (else (apply section-s "--reverse" "--index")))))

    (define (magit-discard-file section)
      (magit-discard-files (list section)))

    (define (magit-discard-files sections)
      (let ((auto-revert-verbose #f)
            (type (magit-diff-type (car sections)))
            (status (magit-file-status))
            (files '()) (delete '()) (resurrect '()) (rename '())
            (discard '()) (discard-new '()) (resolve '()))
        (dolist (section sections)
          (let ((file (oref section value)))
            (set! files (cons file files))
            (let* ((type-char (cond ((eq? type 'staged) 88)
                                    ((eq? type 'unstaged) 89)
                                    ((eq? type 'untracked) 90)
                                    (else #f)))
                   (entry (assoc file status))
                   (cdr2 (if entry (cddr entry) '()))
                   (x (and (pair? cdr2) (car cdr2)))
                   (y (and (pair? cdr2) (pair? (cdr cdr2)) (cadr cdr2))))
              (cond
               ((and (= type-char 90) (null? cdr2))
                (dolist (f (magit-untracked-files #f file))
                  (set! delete (cons f delete))))
               ((and (= type-char 90) (equal? cdr2 (list 32 32)))
                (set! delete (cons file delete)))
               ((and (= type-char 90) (equal? cdr2 (list 33 33)))
                (set! delete (cons file delete)))
               ((and (= type-char 90) (equal? cdr2 (list 68 32)))
                (set! delete (cons file delete)))
               ((equal? cdr2 (list 68 68))
                (set! resolve (cons file resolve)))
               ((or (equal? x 85) (equal? y 85))
                (set! resolve (cons file resolve)))
               ((equal? cdr2 (list 65 65))
                (set! resolve (cons file resolve)))
               ((and (= type-char 88) (equal? x 77)
                     (memq y '(32 77 68)))
                (set! discard (cons section discard)))
               ((and (= type-char 89) (equal? y 77))
                (set! discard (cons section discard)))
               ((and (= type-char 88) (equal? cdr2 (list 65 77)))
                (set! discard-new (cons file discard-new)))
               ((and (= type-char 88) (equal? cdr2 (list 67 77)))
                (set! discard-new (cons file discard-new)))
               ((and (= type-char 88) (equal? x 65) (memq y '(32 68)))
                (set! delete (cons file delete)))
               ((and (= type-char 88) (equal? x 67) (memq y '(32 68)))
                (set! delete (cons file delete)))
               ((and (= type-char 88) (equal? x 68) (memq y '(32 77)))
                (set! resurrect (cons file resurrect)))
               ((and (= type-char 89) (equal? y 68))
                (set! resurrect (cons file resurrect)))
               ((and (= type-char 88) (equal? x 82) (memq y '(32 77 68)))
                (set! rename (cons file rename)))))))
        ;; Emacs's `unwind-protect' is `dynamic-wind' here.
        (dynamic-wind
         (lambda () #f)
         (lambda ()
           (let ((*magit-inhibit-refresh* #t))
             (magit-run-before-change-functions files "discard")
             (when (pair? resolve)
               (magit-discard-files--resolve (nreverse resolve)))
             (when (pair? resurrect)
               (magit-discard-files--resurrect (nreverse resurrect)))
             (when (pair? delete)
               (magit-discard-files--delete (nreverse delete) status))
             (when (pair? rename)
               (magit-discard-files--rename (nreverse rename) status))
             (when (or (pair? discard) (pair? discard-new))
               (magit-discard-files--discard (nreverse discard)
                                             (nreverse discard-new)))
             (magit-run-after-apply-functions files "discard")))
         (lambda () (magit-refresh)))))

    (define (magit-discard-files--resolve files)
      (let ((arg (and (cdr files)
                      (magit-read-char-case
                          (format "For these %d files\n%s\ncheckout:\n"
                                  (length files)
                                  (mapconcat (lambda (file)
                                               (concat "  " file))
                                             files "\n"))
                          #t
                        (#\o "[o]ur stage" "--ours")
                        (#\t "[t]heir stage" "--theirs")
                        (#\c "[c]onflict" "--merge")
                        (#\i "decide [i]ndividually" #f)))))
        (if arg
            (dolist (file files)
              (let ((checkout (*magit-checkout-stage-function*)))
                (if checkout
                    (checkout file arg)
                    (error "magit-checkout-stage: load `(schemacs external magit magit-all)' first"))))
            (dolist (file files)
              (let ((read-stage (*magit-checkout-read-stage-function*)))
                (if read-stage
                    (let ((checkout (*magit-checkout-stage-function*)))
                      (if checkout
                          (checkout file (read-stage file))
                          (error "magit-checkout-stage: load `(schemacs external magit magit-all)' first")))
                    (error "magit-checkout-read-stage: load `(schemacs external magit magit-all)' first")))))))

    (define (magit-discard-files--resurrect files)
      (magit-confirm-files 'resurrect files)
      (if (eq? (magit-diff-type) 'staged)
          (magit-call-git "reset" "--" files)
          (magit-call-git "checkout" "--" files)))

    (define (magit-discard-files--delete files status)
      (magit-confirm-files (if (*magit-delete-by-moving-to-trash*) 'trash 'delete)
                           files)
      (parameterize ((*delete-by-moving-to-trash*
                      (*magit-delete-by-moving-to-trash*)))
        (dolist (file files)
          (when (string-match-p "\\`\\\\?~" file)
            (error "Refusing to delete %S, too dangerous" file))
          (let ((state (and status (nth 3 (assoc file status)))))
            (cond
             ((guard (e (else #f)) (memq (magit-diff-type) '(unstaged untracked)))
              (dired-delete-file file (*dired-recursive-deletes*)
                                 (*magit-delete-by-moving-to-trash*))
              (dired-clean-up-after-deletion file))
             ((equal? state 32)
              (delete-file file #t)
              (magit-call-git "rm" "--cached" "--" file))
             ((equal? state 77)
              (let ((temp (magit-git-string "checkout-index" "--temp" file)))
                (string-match
                 (format "\\(.+?\\)\t%s" (regexp-quote file)) temp)
                (rename-file (match-str 1 temp)
                             (begin (set! temp (concat file ".~{index}~")) temp))
                (delete-file temp #t))
              (magit-call-git "rm" "--cached" "--force" "--" file))
             ((equal? state 68)
              (magit-call-git "checkout" "--" file)
              (delete-file file #t)
              (magit-call-git "rm" "--cached" "--force" "--" file)))))))

    (define (magit-discard-files--rename files status)
      (magit-confirm 'rename "Undo rename %s" "Undo %d renames" #f
        (mapcar (lambda (file)
                  (let ((entry (assoc file status)))
                    (format "%s -> %s" (cadr entry) (car entry))))
                files))
      (dolist (file files)
        (let ((orig (cadr (assoc file status))))
          (if (file-exists-p file)
              (begin
                (when (file-name-directory orig)
                  (make-directory (file-name-directory orig) #t))
                (magit-call-git "mv" file orig))
              (begin
                (magit-call-git "rm" "--cached" "--" file)
                (magit-call-git "reset" "--" orig))))))

    (define (magit-discard-files--discard sections new-files)
      (let ((files (mapcar (lambda (section) (oref section value)) sections)))
        (magit-confirm-files 'discard (append files new-files)
                             (format "Discard %s changes in" (magit-diff-type)))
        (if (eq? (magit-diff-type (car sections)) 'unstaged)
            (magit-call-git "checkout" "--" files)
            (begin
              (when (pair? new-files)
                (magit-call-git "add" "--" new-files)
                (magit-call-git "reset" "--" new-files))
              (let ((binaries (magit-binary-files "--cached")))
                (when binaries
                  (set! sections
                        (seq-remove (lambda (section)
                                      (member (oref section value) binaries))
                                    sections)))
                (when (pair? sections)
                  (magit-discard-apply sections magit-apply-diffs))
                (when binaries
                  (let ((modified (magit-unstaged-files #t)))
                    (set! binaries
                          (magit--separate (lambda (file) (member file modified))
                                           binaries)))
                  (when (cadr binaries)
                    (magit-call-git "reset" "--" (cadr binaries)))
                  (when (car binaries)
                    (user-error
                     (concat
                      "Cannot discard staged changes to binary files, "
                      "which also have unstaged changes.  Unstage instead.")))))))))

    ;;----------------------------------------------------------------
    ;; Commands - Copy (`magit-apply.el:744-783').
    ;;----------------------------------------------------------------

    (define-command (magit-copy-diff-as-kill)
      "Save the diff at point to the kill ring.
This command can be used on staged and unstaged changes, and anywhere
`magit-apply' can be used.  Additionally, if there is no diff at point
but `magit-buffer-revision' is non-nil, or there is a commit at point,
the diff for that commit is saved."
      (interactive)
      (let ((selection (magit-apply--get-selection #t)))
        (cond
         (selection
          (let ((type (magit-diff-type))
                (scope (magit-diff-scope)))
            (cond ((and (eq? type 'untracked) (memq scope '(file files)))
                   (user-error "Cannot copy this as a diff"))
                  ((and (eq? type 'rebase-sequence) (eq? scope 'file))
                   (user-error "Cannot copy this as a diff"))
                  ((eq? scope 'region) (magit-apply-region selection))
                  ((eq? scope 'hunk)   (magit-apply-hunk selection))
                  ((eq? scope 'hunks)  (magit-apply-hunks selection))
                  ((eq? scope 'file)   (magit-apply-diff selection))
                  ((eq? scope 'files)  (magit-apply-diffs selection)))))
         ((let ((rev (or (magit-commit-at-point) (magit-buffer-revision))))
            (when rev
              (magit--with-temp-process-buffer
                (magit-git-insert "show" "-p" "--format=" rev)
                (kill-new (buffer-string)))
              #t)))
         (else (user-error "Cannot copy this as a diff")))))

  ))
