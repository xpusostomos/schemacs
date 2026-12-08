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
  ;;   * `magit-sequence`, `magit-patch` and `magit-wip` - the four
  ;;     seams below. The two wip hooks are no-ops until magit-wip is
  ;;     ported, because the changes must still apply without it; the
  ;;     two commands signal by name.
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
   magit-apply magit-apply--section-content magit-apply-diffs
   magit-apply-diff magit-apply--adjust-hunk-new-starts
   magit-apply--adjust-hunk-new-start magit-apply-hunks magit-apply-hunk
   magit-apply-region magit-apply-patch magit-apply--get-selection
   magit-apply--get-diffs magit-apply--ignore-whitespace-p)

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
    (only (schemacs fns) mapcar mapconcat concat)
    (only (schemacs core subr-x) string-join)
    (only (schemacs command) define-command call-interactively
          current-prefix-arg command-record-of command-name)
    (only (schemacs simple) *this-command* kill-new)
    (only (schemacs buffer) current-buffer buffer-local-value
          set-buffer-local-value! with-current-buffer)
    (only (schemacs editfns) buffer-substring-no-properties insert point
          format)
    (only (schemacs search) string-match replace-match)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs core cl-seq) cl-find-if)
    (only (schemacs core eieio) oref)
    (only (schemacs external magit magit-base) magit-hunk-section-p)
    (only (schemacs external magit magit-mode) *magit-inhibit-refresh*
          magit-refresh)
    (only (schemacs external magit magit-section)
          magit-current-section magit-get-section magit-section-ident
          magit-root-section magit-region-sections magit-section-match)
    (only (schemacs external magit magit-diff)
          magit-diff-type magit-diff-scope magit-diff-get-context
          magit-diff-ignore-any-space-p magit-diff-context-p
          magit-diff--combined-p magit-diff-file-header
          magit-diff-hunk-region-patch diff-hunk-header-re-unified
          magit-buffer-diff-args)
    (only (schemacs external magit magit-process) magit-run-git-with-input))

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
                         (error "magit-am: (schemacs external magit magit-sequence) is not ported"))))
                  ((and (eq? type 'rebase-sequence) (eq? scope 'file))
                   (let ((patch-apply (*magit-patch-apply-function*)))
                     (if patch-apply
                         (patch-apply)
                         (error "magit-patch-apply: (schemacs external magit magit-patch) is not ported"))))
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

  ))
