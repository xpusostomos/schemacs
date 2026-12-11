(define-library (schemacs external magit magit-worktree)
  ;; GNU Magit's `lisp/magit-worktree.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Option placement**: `*magit-read-worktree-directory-function*`'s
  ;; Emacs standard is the later-defined `magit-read-worktree-directory-
  ;; sibling`; `define-custom` evaluates STANDARD at declaration, so the
  ;; option is declared with `#f` and the real standard installed after
  ;; the four readers, where Emacs has them (the two placements are
  ;; marked in place).
  ;;
  ;; **Gap**: the trash arm of `magit-worktree-delete` goes through
  ;; `delete-directory`'s TRASH argument, which signals
  ;; "move-file-to-trash is not ported" (files.scm's named gap).
  (export *magit-read-worktree-directory-function*
          *magit-read-worktree-offsite-directory*
          *magit-worktree-read-directory-name-function*
          magit-read-worktree-directory
          magit-read-worktree-directory-nested
          magit-read-worktree-directory-sibling
          magit-read-worktree-directory-offsite
          magit--read-worktree-directory
          magit-worktree magit-worktree-checkout magit-worktree-branch
          magit-worktree-move magit-worktree-delete magit-worktree-status
          magit--expand-worktree magit-worktree-section-map
          magit-insert-worktrees magit--insert-worktree)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (only (schemacs custom) define-custom)
    (only (schemacs core syntax-macros) push dolist)
    (only (schemacs core pcase) pcase pcase-let pcase-dolist)
    (only (schemacs core cl-seq) cl-delete)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs fns) concat mapcar %length nconc %substring nth length>)
    (only (schemacs subr) string-prefix-p user-error string-replace)
    (only (schemacs editfns) format message insert propertize)
    (only (schemacs search) string-match match-beginning)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs character) string-width)
    (only (schemacs env) getenv)
    (only (schemacs files) expand-file-name read-directory-name
          make-directory delete-directory file-equal-p
          kill-buffer file-relative-name abbreviate-file-name)
    (only (schemacs fileio) file-name-directory file-name-concat
          file-name-as-directory file-name-nondirectory make-temp-name
          file-exists-p directory-file-name file-directory-p)
    (only (schemacs command) define-command)
    (only (schemacs buffer) call-with-buffer-local default-directory)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs transient) transient-define-prefix)
    (only (schemacs external magit magit-base)
          magit-completing-read magit-confirm)
    (only (schemacs external magit magit-section)
          magit-insert-section magit-insert-heading magit-section-value-if
          magit-menu-item)
    (only (schemacs external magit magit-git)
          magit-toplevel magit-list-worktrees
          magit-convert-filename-for-git magit-get-current-branch
          magit-rev-abbrev magit-anything-modified-p magit-untracked-files
          magit-read-branch-or-commit)
    (only (schemacs external magit magit-process) magit-run-git magit-call-git)
    (only (schemacs external magit magit-mode) magit-refresh)
    (only (schemacs external magit magit-branch) magit-branch-read-args)
    (only (schemacs external magit magit-diff) magit-diff-visit-directory)
    (only (schemacs external magit magit-apply)
          *magit-delete-by-moving-to-trash*)
    (only (schemacs files) *delete-by-moving-to-trash*)
    (only (schemacs external magit magit-mode) magit-status-setup-buffer))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:34-73'.
    ;;----------------------------------------------------------------

    (define-custom *magit-read-worktree-directory-function* #f
      "Function used to read the directory to be used as a new worktree.
This is called with two arguments, the prompt and the commit to be
checked out."
      :package-version '(magit . "4.4.0")
      :group 'magit-commands
      :type '(radio (function-item magit-read-worktree-directory)
                    (function-item magit-read-worktree-directory-nested)
                    (function-item magit-read-worktree-directory-sibling)
                    (function-item magit-read-worktree-directory-offsite)
                    function))

    (define-custom *magit-read-worktree-offsite-directory*
      (expand-file-name "wtrees/" (or (getenv "XDG_DATA_HOME") "~/.local/share"))
      "Base directory used by `magit-read-worktree-directory-offsite'.
That function is suitable as `magit-read-worktree-directory-function',
but is not used by default."
      :package-version '(magit . "4.4.0")
      :group 'magit-commands
      :type 'directory)

    (define *magit-worktree-read-directory-name-function* #f)
    (make-obsolete-variable '*magit-worktree-read-directory-name-function*
                            'magit-read-worktree-directory-function
                            "Magit 4.4.0")

    ;;----------------------------------------------------------------
    ;; Functions - `:77-145'.
    ;;----------------------------------------------------------------

    (define (magit-read-worktree-directory prompt _commit)
      "Call `read-directory-name' with PROMPT, but ignoring _COMMIT."
      (read-directory-name prompt))

    (define (magit-read-worktree-directory-nested prompt commit)
      "Call `read-directory-name' in current worktree.
For `read-directory-name's INITIAL argument use a string based on
COMMIT, replacing slashes with dashes.  If COMMIT is nil, use nil
as INITIAL.  Always forward PROMPT as-is."
      (read-directory-name prompt #f #f #f
                           (and commit (string-replace "/" "-" commit))))

    (define (magit-read-worktree-directory-sibling prompt commit)
      "Call `read-directory-name' in parent directory of current worktree.
For `read-directory-name's INITIAL argument use a string based on the
name of the current worktree and BRANCH.  Use \"PREFIX_BRANCH\" where
PREFIX is the name of the current worktree, up to the first underscore,
and slashes in COMMIT are replaced with dashes.  If COMMIT is nil use
just \"PREFIX_\".  Always forward PROMPT as-is."
      (let* ((path (directory-file-name (default-directory)))
             (name (file-name-nondirectory path)))
        (read-directory-name
         prompt (file-name-directory path) #f #f
         (concat (if (string-match "_" name)
                     (%substring name 0 (match-beginning 0))
                   name)
                 "_"
                 (and commit (string-replace "/" "-" commit))))))

    (define (magit-read-worktree-directory-offsite prompt commit)
      "Call `read-directory-name' in a directory shared by all repositories.

Option `magit-read-worktree-offsite-directory' specifies that shared
base directory.

For `read-directory-name's INITIAL argument use a string based on the
name of the current worktree and BRANCH.  Use \"PREFIX_BRANCH\" where
PREFIX is the name of the current worktree, up to the first underscore,
and slashes in COMMIT are replaced with dashes.  If COMMIT is nil use
just \"PREFIX_\".  Always forward PROMPT as-is."
      (make-directory (*magit-read-worktree-offsite-directory*) #t)
      (read-directory-name
       prompt (*magit-read-worktree-offsite-directory*) #f #f
       (let* ((name (file-name-nondirectory
                     (directory-file-name (default-directory))))
              (name (if (string-match "_" name)
                        (%substring name 0 (match-beginning 0))
                      name))
              (name (concat name "_")))
         (if commit
             (concat name (string-replace "/" "-" commit))
           (file-name-nondirectory
            (make-temp-name
             (expand-file-name name (*magit-read-worktree-offsite-directory*))))))))

    (define (magit--read-worktree-directory rev)
      (call-with-buffer-local 'default-directory (magit-toplevel)
        (lambda ()
          (let ((prompt (format "Checkout %s in new worktree: " rev)))
            (if *magit-worktree-read-directory-name-function*
                (*magit-worktree-read-directory-name-function* prompt)
                ((*magit-read-worktree-directory-function*) prompt rev))))))

    ;; Emacs's standard for the option, installed where the function
    ;; exists (the placement note in the header).
    (*magit-read-worktree-directory-function*
     magit-read-worktree-directory-sibling)

    ;;----------------------------------------------------------------
    ;; Commands - `:149-282'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-worktree ()
      "Act on a worktree."
      :man-page "git-worktree"
      #(#("Create new"
          ("b" "worktree"              magit-worktree-checkout)
          ("c" "branch and worktree"   magit-worktree-branch))
        #("Commands"
          ("m" "Move worktree"         magit-worktree-move)
          ("k" "Delete worktree"       magit-worktree-delete)
          ("g" "Visit worktree"        magit-worktree-status))))

    (define-command (magit-worktree-checkout directory commit)
      "Checkout COMMIT in a new worktree in DIRECTORY.
COMMIT may, but does not have to be, a local branch.
Interactively, use `magit-read-worktree-directory-function'."
      (interactive
       (let ((commit (magit-read-branch-or-commit
                      "In new worktree; checkout" #f
                      (mapcar caddr (magit-list-worktrees)))))
         (list (magit--read-worktree-directory commit)
               commit)))
      (when (= 0 (magit-run-git "worktree" "add"
                                (magit--expand-worktree directory) commit))
        (magit-diff-visit-directory directory)))

    (define-command (magit-worktree-branch directory branch start-point)
      "Create a new BRANCH and check it out in a new worktree at DIRECTORY.
Interactively, use `magit-read-worktree-directory-function'."
      (interactive
       (let ((args (magit-branch-read-args
                    "In new worktree; checkout new branch")))
         (let ((branch (car args))
               (start-point (cadr args)))
           (list (magit--read-worktree-directory branch)
                 branch start-point))))
      (when (= 0 (magit-run-git "worktree" "add" "-b" branch
                                (magit--expand-worktree directory) start-point))
        (magit-diff-visit-directory directory)))

    (define-command (magit-worktree-move worktree directory)
      "Move existing WORKTREE directory to DIRECTORY."
      (interactive
       (list (magit-completing-read "Move worktree"
                                    (cdr (magit-list-worktrees))
                                    #f #t #f #f
                                    (magit-section-value-if 'worktree))
             (read-directory-name "Move worktree to: ")))
      (if (file-directory-p (expand-file-name ".git" worktree))
          (user-error "You may not move the main working tree")
          (let ((preexisting-directory (file-directory-p directory)))
            (when (and (= 0 (magit-call-git "worktree" "move" worktree
                                            (magit--expand-worktree directory)))
                       (not (file-exists-p (default-directory)))
                       (derived-mode-p 'magit-status-mode))
              (kill-buffer)
              (magit-diff-visit-directory
               (if preexisting-directory
                   (file-name-concat directory (file-name-nondirectory worktree))
                 directory)))
            (magit-refresh))))

    (define-command (magit-worktree-delete worktree)
      "Delete a worktree, defaulting to the worktree at point.
The primary worktree cannot be deleted."
      (interactive
       (list (magit-completing-read "Delete worktree"
                                    (mapcar car (cdr (magit-list-worktrees)))
                                    #f #t #f #f
                                    (magit-section-value-if 'worktree))))
      (if (file-directory-p (expand-file-name ".git" worktree))
          (user-error "Deleting %s would delete the shared .git directory" worktree)
          (let* ((wtrees (magit-list-worktrees))
                 (wtree (assoc worktree wtrees))
                 (locked (nth 5 wtree))
                 (primary (file-name-as-directory (caar wtrees))))
            (when locked
              (user-error "Cannot delete locked %s%s" worktree
                          (if (string? locked)
                              (format " [reason: %s]" locked)
                              "")))
            (when (file-exists-p worktree)
              (let ((uncommitted #f))
                (magit-confirm
                 (cond ((call-with-buffer-local
                         'default-directory worktree
                         (lambda ()
                           (or (magit-anything-modified-p)
                               (magit-untracked-files))))
                        (set! uncommitted 'danger))
                       ((*magit-delete-by-moving-to-trash*) 'trash)
                       (else 'delete))
                 (format "%s worktree \"%s\"%s"
                         (if (*magit-delete-by-moving-to-trash*) "Trash" "Delete")
                         (file-name-nondirectory (directory-file-name worktree))
                         (if uncommitted " despite uncommitted changes" ""))
                 #f #f (list worktree)))
              (if (*magit-delete-by-moving-to-trash*)
                  (parameterize ((*delete-by-moving-to-trash* #t))
                    (delete-directory worktree #t #t))
                  (magit-call-git "worktree" "remove" "--force" worktree)))
            (if (file-exists-p (default-directory))
                (magit-run-git "worktree" "prune")
                (begin
                  (let ((default-directory primary))
                    (magit-run-git "worktree" "prune"))
                  (when (derived-mode-p 'magit-status-mode)
                    (kill-buffer)
                    (magit-status-setup-buffer primary)))))))

    (define-command (magit-worktree-status worktree)
      "Show the status for the worktree at point.
If there is no worktree at point, then read one in the
minibuffer.  If the worktree at point is the one whose
status is already being displayed in the current buffer,
then show it in Dired instead."
      (interactive
       (list (or (magit-section-value-if 'worktree)
                 (magit-completing-read
                  "Show status for worktree"
                  (cl-delete (directory-file-name (magit-toplevel))
                             (magit-list-worktrees)
                             ':test equal? ':key car)
                  #f #t))))
      (magit-diff-visit-directory worktree))

    (define (magit--expand-worktree directory)
      (magit-convert-filename-for-git (expand-file-name directory)))

    ;;----------------------------------------------------------------
    ;; Sections - `:286-333'.
    ;;----------------------------------------------------------------

    (defvar-keymap magit-worktree-section-map
      :doc "Keymap for `worktree' sections."
      "<remap> <magit-delete-thing>" 'magit-worktree-delete
      "<remap> <magit-visit-thing>"  'magit-worktree-status
      "<4>" (magit-menu-item "Worktree commands..." 'magit-worktree)
      "<3>" '(menu-item "--")
      "<2>" (magit-menu-item "Delete %m" 'magit-worktree-delete)
      "<1>" (magit-menu-item "Visit %s" 'magit-worktree-status))

    (define (magit-insert-worktrees)
      "Insert sections for all worktrees.
If there is only one worktree, then insert nothing."
      (let ((worktrees (magit-list-worktrees)))
        (when (length> worktrees 1)
          (magit-insert-section (worktrees)
            (magit-insert-heading #t "Worktrees")
            (let* ((cols
                    (mapcar
                     (lambda (config)
                       (pcase-let ((`(,directory ,commit ,branch ,bare) config))
                         (cons (cond
                                 (branch
                                  (propertize
                                   branch 'font-lock-face
                                   (if (equal? branch (magit-get-current-branch))
                                       'magit-branch-current
                                     'magit-branch-local)))
                                 (commit
                                  (propertize
                                   (magit-rev-abbrev commit) 'font-lock-face
                                   (if (file-equal-p (default-directory) directory)
                                       '(magit-hash magit-branch-current)
                                     'magit-hash)))
                                 (else "(bare)"))
                               config)))
                     worktrees))
                   (align (+ 1 (apply max (mapcar
                                         (lambda (c)
                                           (string-width (car c)))
                                         cols)))))
              (pcase-dolist (`(,head . ,config) cols)
                (magit--insert-worktree
                 config
                 (concat head (make-string (- align (%length head)) #\space)))))
            (insert "\n")))))

    (define (magit--insert-worktree config head)
      "Insert worktree section for CONFIG.
See `magit-list-worktrees' for the format of CONFIG.  HEAD is
a prettified reference or revision representing the worktree,
with padding for alignment."
      ;; #4926 Before changing the signature, inform @vermiculus.
      (let ((path (car config)))
        (magit-insert-section (worktree path)
          (insert head)
          (insert (let ((relative (file-relative-name path))
                        (absolute (abbreviate-file-name path)))
                    (if (or (> (string-width relative) (string-width absolute))
                            (equal? relative "./"))
                        absolute
                      relative)))
          (insert "\n"))))))
