(define-library (schemacs external magit magit-ediff)
  ;; GNU Magit's `lisp/magit-ediff.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Placement**: Emacs defines `magit-ediff-dwim' before the
  ;; `show-*' suffixes it names only as quoted symbols; here the
  ;; commands are referred to by their command *symbols* (this tree's
  ;; menu/binding currency) and resolved through the command table, so
  ;; the file keeps Emacs's order and the forward references are data.
  ;;
  ;; **Departures.**
  ;;
  ;;   * `magit-ediff-quit-hook` loses its `:get magit-hook-custom-get`
  ;;     (the reader is where a hook's value is read; `define-custom`
  ;;     stores the standard list and `hook-value` merges the local
  ;;     one).
  ;;   * `magit-ediff-dwim-resolve-function` is declared empty and
  ;;     defaulted after `magit-ediff-resolve-rest` is defined (a
  ;;     `define-custom` evaluates STANDARD at declaration).
  ;;   * `(setq-local ediff-quit-hook nil)` and its sibling are
  ;;     `set-buffer-local-value!` calls on the hook *parameters*.
  ;;   * `ediff-use-indirect-buffers` calls `make-indirect-buffer`,
  ;;     which this tree does not have; the link is carried and guarded,
  ;;     and its arm signals by name.
  ;;   * `magit-ediff-dwim`'s `(eq command #'magit-ediff-X)` tests are
  ;;     symbol comparisons, as the commands are stored as symbols here.
  ;;--------------------------------------------------------------
  (import
    (scheme base)
    (only (guile) make-parameter cdddr)
    (rename (only (guile) format) (format %gformat))
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros) push dolist prog1 while-e)
    (only (schemacs core pcase) pcase pcase-let pcase-let* pcase-exhaustive)
    (only (schemacs core eieio) oref)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs core cl-seq) cl-find-if)
    (only (schemacs core cl-macs) cl-case)
    (only (schemacs core subr-x) thread-last)
    (only (schemacs fns) concat mapcar mapconcat %length nth
          string-search)
    (only (schemacs subr) string-prefix-p user-error ignore-errors
          with-temp-buffer last replace-regexp-in-string string-replace
          string-trim add-hook run-hooks)
    (only (schemacs data) string-to-number)
    (only (schemacs cmds) delete-char beginning-of-line)
    (only (schemacs editfns) format message line-number-at-pos point
          buffer-substring-no-properties insert pos-eol pos-bol goto-char
          propertize bolp buffer-string save-excursion insert-buffer-substring
          point-min)
    (only (schemacs search) string-match string-match-p re-search-backward
          re-search-forward looking-at match-end)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs buffer) buffer-file-name buffer-read-only?
          set!buffer-read-only current-buffer with-current-buffer
          default-directory major-mode get-buffer buffer-name
          buffer-live-p buffer-modified-p set-buffer-modified-p
          buffer-local-value set-buffer-local-value! find-buffer-visiting
          generate-new-buffer-name erase-buffer
          set!buffer-default-directory)
    (only (schemacs simple) kill-new copy-region-as-kill previous-line
          next-line push-mark transient-mark-mode use-region-p
          deactivate-mark)
    (only (schemacs files) expand-file-name read-file-name find-file
          find-file-noselect file-equal-p delete-file
          save-buffer file-exists-p y-or-n-p kill-buffer)
    (only (schemacs fileio) file-name-directory file-name-as-directory
          rename-file make-temp-name)
    (only (schemacs minibuffer) yes-or-no-p make<history> read-buffer
          read-from-minibuffer)
    (only (schemacs window) current-window-configuration
          set-window-configuration delete-window)
    (only (schemacs frame) window-live-p window-frame frame-live-p
          delete-frame display-graphic-p select-frame)
    (only (schemacs command) command-record-named command-procedure
          call-interactively define-command current-prefix-arg)
    (only (schemacs transient) transient-define-prefix
          transient-define-suffix)
    (only (schemacs external magit magit-base)
          magit-confirm magit-read-char-case magit-verbose-messages
          magit-file-lines magit-hook-custom-get magit-completing-read)
    (only (schemacs external magit magit-git)
          magit-gitdir magit-get-current-branch magit-rev-parse
          magit-tracked-files magit-with-toplevel
          magit-commit-oid magit-name-branch magit-merge-base
          magit--rev-file-name magit-anything-unmerged-p
          magit-anything-modified-p magit-anything-staged-p
          magit-anything-unstaged-p magit-changed-files
          magit-revision-files magit-renamed-files magit-current-file
          magit-split-range magit-staged-files magit-unstaged-files
          magit-modified-files magit-read-stash magit-list-stashes)
    (only (schemacs external magit magit-section)
          magit-root-section magit-section-case)
    (only (schemacs external magit magit-files)
          magit-find-file-noselect magit-blob-mode magit-update-index
          magit-read-unmerged-file magit-read-file-choice)
    (only (schemacs external magit magit-diff)
          magit-diff--dwim magit-diff-type magit-buffer-diff-range
          magit-diff-read-range-or-commit)
    (only (schemacs external magit magit-log)
          magit-buffer-log-files magit-buffer-log-args)
    (only (schemacs external magit magit-apply) magit-stage-files)
    (only (schemacs external magit magit-extras) magit-git-mergetool)
    (only (schemacs external magit magit-git)
          magit-read-branch-or-commit magit-get-current-branch)
    (only (schemacs vc ediff) ediff-buffers-internal)
    (only (schemacs vc ediff-merg) ediff-quit-merge-hook)
    (only (schemacs vc ediff-ptch) ediff-patch-diagnostics)
    (only (schemacs vc ediff-init)
          ediff-buffer-A ediff-buffer-B ediff-buffer-C ediff-ancestor-buffer
          ediff-quit-hook ediff-buffer-live-p
          ediff-control-buffer ediff-diff-buffer ediff-custom-diff-buffer
          ediff-fine-diff-buffer ediff-error-buffer ediff-msg-buffer
          ediff-debug-buffer ediff-tmp-buffer ediff-kill-buffer-carefully)
    (only (schemacs vc ediff-wind)
          ediff-get-visible-buffer-window ediff-control-frame ediff-window-A
          ediff-window-B)
    (only (schemacs vc smerge-mode) smerge-ediff smerge-ediff-buf
          smerge-ediff-windows))
  (export magit-ediff magit-ediff-resolve-all magit-ediff-resolve-rest
          magit-ediff-stage magit-ediff-compare magit-ediff-read-files
          magit-ediff-dwim magit-ediff-show-staged
          magit-ediff-show-unstaged magit-ediff-show-working-tree
          magit-ediff-show-commit magit-ediff-show-stash
          magit-ediff-buffers magit-ediff--find-file
          magit-ediff--cleanup-buffers magit-ediff--bury-buffer
          magit-ediff-restore-previous-winconf
          *magit-ediff-quit-hook* *magit-ediff-dwim-resolve-function*
          *magit-ediff-dwim-show-on-hunks*
          *magit-ediff-show-stash-with-index* magit-ediff-use-indirect-buffers
          magit-ediff-previous-winconf
          set!magit-ediff-previous-winconf)
  (begin
    (defgroup magit-ediff ()
      "Ediff support for Magit."
      :group 'magit-extensions)

    (define-custom *magit-ediff-quit-hook* '()
      "Hooks to run after finishing Ediff, when that was invoked using Magit.
The hooks are run in the Ediff control buffer.  This is similar
to `ediff-quit-hook' but takes the needs of Magit into account.
The `ediff-quit-hook' is ignored by Ediff sessions which were
invoked using Magit."
      :type 'hook
      ;; `:options` and `:get` (magit-hook-custom-get) are not modelled
      ;; by this tree's Custom; see the header.
      )

    (define-custom *magit-ediff-dwim-resolve-function* #f
      "The function `magit-ediff-dwim' uses to resolve conflicts."
      :type '(choice (const magit-ediff-resolve-rest)
                     (const magit-ediff-resolve-all)
                     (const magit-git-mergetool)))

    (define-custom *magit-ediff-dwim-show-on-hunks* #f
      "Whether `magit-ediff-dwim' runs show variants on hunks.
If non-nil, `magit-ediff-show-staged' or
`magit-ediff-show-unstaged' are called based on what section the
hunk is in.  Otherwise, `magit-ediff-dwim' runs
`magit-ediff-stage' when point is on an uncommitted hunk."
      :type 'boolean)

    (define-custom *magit-ediff-show-stash-with-index* #t
      "Whether `magit-ediff-show-stash' shows the state of the index.

If non-nil, use a third Ediff buffer to distinguish which changes
in the stash were staged.  In cases where the stash contains no
staged changes, fall back to a two-buffer Ediff."
      :type 'boolean)

    (define magit-ediff-use-indirect-buffers #f)
    ;; ^ `(defvar magit-ediff-use-indirect-buffers nil ...)': plain, and
    ;; its arm signals because `make-indirect-buffer` is not ported.

    ;; `magit-ediff-previous-winconf` is `let`-bound in the quit hook
    ;; (`magit-ediff.el:519'), so it is a parameter.
    (define *magit-ediff-previous-winconf* (make-parameter #f))

    ;;----------------------------------------------------------------
    ;; The prefix
    ;;----------------------------------------------------------------
    (transient-define-prefix magit-ediff ()
      "Show differences using the Ediff package."
      :info-manual "(ediff)"
      #("Ediff"
        #("" ("E" "Dwim"  magit-ediff-dwim)
              ("s" "Stage" magit-ediff-stage))
        #("" ("m" "Resolve rest"          magit-ediff-resolve-rest)
              ("M" "Resolve all conflicts" magit-ediff-resolve-all)
              ("t" "Resolve using mergetool" magit-git-mergetool))
        #("" ("u" "Show unstaged" magit-ediff-show-unstaged)
              ("i" "Show staged"   magit-ediff-show-staged)
              ("w" "Show worktree" magit-ediff-show-working-tree))
        #("" ("c" "Show commit" magit-ediff-show-commit)
              ("r" "Show range"  magit-ediff-compare)
              ("z" "Show stash"  magit-ediff-show-stash))))

    ;;----------------------------------------------------------------
    ;; Resolve
    ;;----------------------------------------------------------------
    (transient-define-suffix magit-ediff-resolve-all (file)
      "Resolve all conflicts in the FILE at point using Ediff.

If there is no file at point or if it doesn't have any unmerged
changes, then prompt for a file."
      :inapt-if-not (llama magit-anything-unmerged-p)
      (interactive (list (magit-read-unmerged-file)))
      (magit-with-toplevel
        (let* ((dir   (magit-gitdir))
               (revA  (or (magit-name-branch "HEAD")
                          (magit-commit-oid "HEAD")))
               (revB  (cl-find-if (llama file-exists-p
                                         (expand-file-name % dir))
                                  (list "MERGE_HEAD" "CHERRY_PICK_HEAD"
                                        "REVERT_HEAD")))
               (revB  (or (magit-name-branch revB)
                          (magit-commit-oid revB)))
               (revC  (magit-commit-oid (magit-merge-base revA revB)))
               (fileA (magit--rev-file-name file revA revB))
               (fileB (magit--rev-file-name file revB revA))
               (fileC (or (magit--rev-file-name file revC revA)
                          (magit--rev-file-name file revC revB))))
          ;; Ediff assumes that the FILE where it is going to store the
          ;; merge result does not exist yet, so move the existing file
          ;; out of the way. If a buffer visits FILE, then we have to
          ;; kill that upfront.
          (when-let ((buffer (find-buffer-visiting file)))
            (when (and (buffer-modified-p buffer)
                       (not (y-or-n-p
                             (%gformat #f "Save buffer ~a ~a? "
                                       (buffer-name buffer)
                                       "(cannot continue otherwise)"))))
              (user-error "Abort"))
            (kill-buffer buffer))
          (let ((orig (concat file ".ORIG")))
            (when (file-exists-p orig)
              (rename-file orig (make-temp-name (concat orig "_"))))
            (rename-file file orig))
          (let ((setup (lambda ()
                         ;; Use the same conflict marker style as Git
                         ;; uses.
                         (set-buffer-local-value!
                          (current-buffer) 'ediff-combination-pattern
                          (list "<<<<<<< HEAD" 'A
                                (%gformat #f "||||||| ~a" revC) 'Ancestor
                                "=======" 'B
                                (%gformat #f ">>>>>>> ~a" revB)))))
                (quit  (lambda ()
                         ;; For merge jobs Ediff switches buffer names
                         ;; around. At this point `ediff-buffer-C` no
                         ;; longer refers to the ancestor buffer but to
                         ;; the merge result buffer.
                         (when (buffer-live-p (ediff-buffer-C))
                           (with-current-buffer (ediff-buffer-C)
                             (save-buffer)
                             (save-excursion
                               (goto-char (point-min))
                               (if (not (re-search-forward "^<<<<<<< " #f #t))
                                   (magit-stage-files (list file)))))))))
            (magit-ediff-buffers
             (magit-ediff--find-file revA fileA)
             (magit-ediff--find-file revB fileB)
             (and fileC (magit-ediff--find-file revC fileC))
             setup quit file)))))

    (transient-define-suffix magit-ediff-resolve-rest (file)
      "Resolve outstanding conflicts in the FILE at point using Ediff.

If there is no file at point or if it doesn't have any unmerged
changes, then prompt for a file."
      :inapt-if-not (llama magit-anything-unmerged-p)
      (interactive (list (magit-read-unmerged-file)))
      (magit-with-toplevel
        (let ((winconf (current-window-configuration)))
          (with-current-buffer (find-file-noselect file)
            (smerge-ediff)
            (set-buffer-local-value!
             (current-buffer) 'ediff-quit-merge-hook #f)
            (set-buffer-local-value! (current-buffer) 'ediff-quit-hook #f)
            (add-hook
             ediff-quit-hook
             (lambda ()
               (let ((bufC (ediff-buffer-C))
                     (bufS (smerge-ediff-buf)))
                 (with-current-buffer bufS
                   (when (yes-or-no-p
                          (%gformat
                           #f "Conflict resolution finished; save ~a? "
                           (buffer-file-name)))
                     (erase-buffer)
                     (insert-buffer-substring bufC)
                     (save-buffer)))))
             #t #t)
            (add-hook ediff-quit-hook
                      (llama magit-ediff--cleanup-buffers #t) #t #t)
            (add-hook
             ediff-quit-hook
             (lambda ()
               (parameterize
                   ((*magit-ediff-previous-winconf* winconf))
                 (run-hooks (*magit-ediff-quit-hook*))))
             #t #t)))))

    ;;----------------------------------------------------------------
    ;; Stage
    ;;----------------------------------------------------------------
    (transient-define-suffix magit-ediff-stage (file)
      "Stage and unstage changes to FILE using Ediff.
FILE has to be relative to the top directory of the repository."
      :inapt-if-not (llama magit-anything-modified-p)
      (interactive
       (let ((files (magit-tracked-files)))
         (list (magit-completing-read
                "Selectively stage file" files #f #t #f #f
                (car (member (magit-current-file) files))))))
      (magit-with-toplevel
        (let* ((bufC (magit-ediff--find-file "{worktree}" file))
               ;; Use the same encoding for all three buffers or we may
               ;; end up changing the file in an unintended way.
               (bufA (magit-ediff--find-file "HEAD" file))
               (bufB (magit-ediff--find-file "{index}" file))
               (lockB (buffer-local-value (current-buffer)
                                          'buffer-read-only #f))
               (modeB (buffer-local-value (current-buffer)
                                          'magit-blob-mode #f)))
          (with-current-buffer bufB
            ;; Make writable and don't shadow self-insert-command.
            (magit-blob-mode -1))
          (magit-ediff-buffers
           bufA bufB bufC #f
           (lambda ()
             (when (buffer-live-p (ediff-buffer-B))
               (when lockB
                 (with-current-buffer bufB
                   (if modeB
                       (magit-blob-mode 1)
                       (begin
                         (set!buffer-read-only (current-buffer) #t)
                         (set-buffer-local-value!
                          (current-buffer) 'read-only-mode--state #t)))))
               (when (buffer-modified-p (ediff-buffer-B))
                 (with-current-buffer (ediff-buffer-B)
                   (magit-update-index))))
             (when (and (buffer-live-p (ediff-buffer-C))
                        (buffer-modified-p (ediff-buffer-C)))
               (with-current-buffer (ediff-buffer-C)
                 (when (y-or-n-p
                        (%gformat #f "Save file ~a? " (buffer-file-name)))
                   (save-buffer)))))))))

    ;;----------------------------------------------------------------
    ;; Compare
    ;;----------------------------------------------------------------
    (transient-define-suffix magit-ediff-compare (revA revB fileA fileB)
      "Compare REVA:FILEA with REVB:FILEB using Ediff.

FILEA and FILEB have to be relative to the top directory of the
repository."
      (interactive
       (pcase-let ((`(,revA ,revB)
                    (magit-ediff-compare--read-revisions
                     #f (current-prefix-arg))))
         (append (list revA revB)
                 (magit-ediff-read-files revA revB))))
      (magit-ediff-buffers
       (magit-ediff--find-file revA fileA)
       (magit-ediff--find-file revB fileB)))

    (define (magit-ediff-compare--read-revisions . rest)
      (let ((arg (and (pair? rest) (car rest)))
            (mbase (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((input (or arg (magit-diff-read-range-or-commit
                              "Compare range or commit"
                              #f mbase))))
          (if-let ((range (magit-split-range input)))
              (list (car range) (cdr range))
              (list input "{worktree}")))))

    (define (magit-ediff-read-files revA revB . rest)
      "Read file in REVB, return it and the corresponding file in REVA."
      (let ((fileB (and (pair? rest) (car rest))))
        (when (equal? revA "{worktree}") (set! revA #f))
        (when (equal? revB "{worktree}") (set! revB #f))
        (if (not (and fileB (member fileB (magit-revision-files revB))))
            (set! fileB
                  (or (and fileB
                           (magit-buffer-log-files)
                           (derived-mode-p 'magit-log-mode)
                           (member "--follow" (magit-buffer-log-args))
                           (cdr (assoc fileB
                                       (magit-renamed-files
                                        revB
                                        (oref (car (oref (magit-root-section)
                                                         children))
                                              value)))))
                      (magit-read-file-choice
                       (%gformat #f "File to compare between ~a and ~a"
                                 revA (or revB "the working tree"))
                       (magit-changed-files revA revB)
                       (%gformat #f "No changed files between ~a and ~a"
                                 revA (or revB "the working tree"))))))
        (list (or (car (member fileB (magit-revision-files revA)))
                  (cdr (assoc fileB (magit-renamed-files revB revA)))
                  (magit-read-file-choice
                   (%gformat #f "File in ~a to compare with ~a in ~a"
                             revA fileB (or revB "the working tree"))
                   (magit-changed-files revB revA)
                   (%gformat #f "No files have changed between ~a and ~a"
                             revA revB)))
              fileB)))

    ;;----------------------------------------------------------------
    ;; Dwim
    ;;----------------------------------------------------------------
    (transient-define-suffix magit-ediff-dwim ()
      "Compare, stage, or resolve using Ediff.
This command tries to guess what file, and what commit or range
the user wants to compare, stage, or resolve using Ediff."
      (interactive '())
      (magit-section-case
        (hunk (save-excursion
                (goto-char (oref (oref it parent) start))
                (magit-ediff-dwim)))
        (else
         (let ((range (magit-diff--dwim))
               (file (magit-current-file))
               (command #f) (revA #f) (revB #f))
           (pcase range
             ((and (guard (not (*magit-ediff-dwim-show-on-hunks*)))
                   (or 'unstaged 'staged))
              (set! command
                    (if (magit-anything-unmerged-p)
                        (*magit-ediff-dwim-resolve-function*)
                        'magit-ediff-stage)))
             ('unstaged (set! command 'magit-ediff-show-unstaged))
             ('staged (set! command 'magit-ediff-show-staged))
             (`(commit . ,value)
              (set! command 'magit-ediff-show-commit)
              (set! revB value))
             (`(stash . ,value)
              (set! command 'magit-ediff-show-stash)
              (set! revB value))
             ((pred string?)
              (pcase-let ((`(,a ,b)
                           (magit-ediff-compare--read-revisions range #f)))
                (set! command 'magit-ediff-compare)
                (set! revA a)
                (set! revB b)))
             (_
              (when (derived-mode-p 'magit-diff-mode)
                (pcase (magit-diff-type)
                  ('committed
                   (pcase-let ((`(,a ,b)
                                (magit-ediff-compare--read-revisions
                                 (magit-buffer-diff-range) #f)))
                     (set! revA a)
                     (set! revB b)))
                  ((guard (not (*magit-ediff-dwim-show-on-hunks*)))
                   (set! command 'magit-ediff-stage))
                  ('unstaged (set! command 'magit-ediff-show-unstaged))
                  ('staged (set! command 'magit-ediff-show-staged))
                  ('undefined (set! command #f))
                  (_ (set! command #f))))))
           (cond
            ((not command)
             (call-interactively
              (let ((choice (magit-read-char-case
                                "Failed to read your mind; do you want to " #t
                              (#\c "[c]ommit"  'magit-ediff-show-commit)
                              (#\r "[r]ange"   'magit-ediff-compare)
                              (#\s "[s]tage"   'magit-ediff-stage)
                              (#\m "[m] resolve remaining conflicts"
                                   'magit-ediff-resolve-rest)
                              (#\M "[M] resolve all conflicts"
                                   'magit-ediff-resolve-all))))
                (%command-procedure choice))))
            ((eq? command 'magit-ediff-compare)
             (apply (%command-procedure command)
                    (append (list revA revB)
                            (magit-ediff-read-files revA revB file))))
            ((eq? command 'magit-ediff-show-commit)
             ((%command-procedure command) revB))
            ((eq? command 'magit-ediff-show-stash)
             ((%command-procedure command) revB))
            (file
             ((%command-procedure command) file))
            (else (call-interactively command)))))))

    (define (%command-procedure symbol-or-proc)
      ;; A command here is a symbol (the tree's binding currency) or
      ;; already a procedure; resolve the former through the table.
      (if (procedure? symbol-or-proc)
          symbol-or-proc
          (let ((rec (command-record-named (symbol->string symbol-or-proc))))
            (and rec (command-procedure rec)))))

    ;;----------------------------------------------------------------
    ;; Show
    ;;----------------------------------------------------------------
    (transient-define-suffix magit-ediff-show-staged (file)
      "Show staged changes using Ediff.

This only allows looking at the changes; to stage, unstage, and
discard changes using Ediff, use `magit-ediff-stage'.

FILE must be relative to the top directory of the repository."
      :inapt-if-not (llama magit-anything-staged-p)
      (interactive
       (list (magit-read-file-choice "Show staged changes for file"
                                     (magit-staged-files)
                                     "No staged files")))
      (magit-ediff-buffers (magit-ediff--find-file "HEAD" file)
                           (magit-ediff--find-file "{index}" file)))

    (transient-define-suffix magit-ediff-show-unstaged (file)
      "Show unstaged changes using Ediff.

This only allows looking at the changes; to stage, unstage, and
discard changes using Ediff, use `magit-ediff-stage'.

FILE must be relative to the top directory of the repository."
      :inapt-if-not (llama magit-anything-unstaged-p)
      (interactive
       (list (magit-read-file-choice "Show unstaged changes for file"
                                     (magit-unstaged-files)
                                     "No unstaged files")))
      (magit-ediff-buffers (magit-ediff--find-file "{index}" file)
                           (magit-ediff--find-file "{worktree}" file)))

    (transient-define-suffix magit-ediff-show-working-tree (file)
      "Show changes between `HEAD' and working tree using Ediff.
FILE must be relative to the top directory of the repository."
      :inapt-if-not (llama magit-anything-modified-p)
      (interactive
       (list (magit-read-file-choice "Show changes in file"
                                     (magit-modified-files)
                                     "No changed files")))
      (magit-ediff-buffers (magit-ediff--find-file "HEAD" file)
                           (magit-ediff--find-file "{worktree}" file)))

    (transient-define-suffix magit-ediff-show-commit (commit)
      "Show changes introduced by COMMIT using Ediff."
      (interactive (list (magit-read-branch-or-commit "Revision")))
      (let ((revA (concat commit "^"))
            (revB commit))
        (apply magit-ediff-compare
               (append (list revA revB)
                       (magit-ediff-read-files revA revB
                                               (magit-current-file))))))

    (transient-define-suffix magit-ediff-show-stash (stash)
      "Show changes introduced by STASH using Ediff.
`magit-ediff-show-stash-with-index' controls whether a three-buffer
Ediff is used in order to distinguish changes in the stash that were
staged."
      :inapt-if-not (llama magit-list-stashes)
      (interactive (list (magit-read-stash "Stash")))
      (pcase-let* ((revA (concat stash "^1"))
                   (revB (concat stash "^2"))
                   (revC stash)
                   (`(,fileA ,fileC) (magit-ediff-read-files revA revC))
                   (fileB fileC))
        (if (and (*magit-ediff-show-stash-with-index*)
                 (member fileA (magit-changed-files revB revA)))
            (magit-ediff-buffers
             (magit-ediff--find-file revA fileA)
             (magit-ediff--find-file revB fileB)
             (magit-ediff--find-file revC fileC))
            (magit-ediff-compare revA revC fileA fileC))))

    ;;----------------------------------------------------------------
    ;; Setup
    ;;----------------------------------------------------------------
    (define (magit-ediff-buffers a b . rest)
      "Run Ediff on two or three buffers A, B and C.

If optional FILE is non-nil, then perform a merge. The merge result
is put in FILE.

Neutralize the hooks `ediff-quit-hook' and `ediff-quit-merge-hook`
because they usually feature functions that do not work for Magit.
Instead run optional QUIT (if non-nil), `magit-ediff--cleanup-buffers`
and `magit-ediff-quit-hook`, with no arguments.

Optional SETUP, if non-nil, is called with no arguments after Ediff
is done setting up buffers."
      (let ((c (and (pair? rest) (car rest)))
            (setup (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (quit (and (pair? rest) (pair? (cdr rest))
                       (pair? (cddr rest)) (car (cddr rest))))
            (file (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                       (pair? (cdddr rest)) (car (cdddr rest)))))
        (magit-with-toplevel
          (ediff-buffers-internal
           a b c
           (let ((winconf (current-window-configuration)))
             (list (lambda ()
                     (when setup
                       (setup))
                     (set-buffer-local-value!
                      (current-buffer) 'ediff-quit-merge-hook #f)
                     (set-buffer-local-value!
                      (current-buffer) 'ediff-quit-hook #f)
                     (when quit
                       (add-hook ediff-quit-hook quit #f #t))
                     (add-hook ediff-quit-hook
                               magit-ediff--cleanup-buffers #t #t)
                     (add-hook
                      ediff-quit-hook
                      (lambda ()
                        (parameterize
                            ((*magit-ediff-previous-winconf* winconf))
                          (run-hooks (*magit-ediff-quit-hook*))))
                      #t #t))))
           (cond ((and (not c) (not file)) 'ediff-buffers)
                 ((and (not c) file) 'ediff-merge-buffers)
                 ((and c (not file)) 'ediff-buffers3)
                 (else 'ediff-merge-buffers-with-ancestor))
           file))))

    (define (magit-ediff--find-file rev file)
      (let ((buffer (magit-find-file-noselect rev file #t 'ediff)))
        (when magit-ediff-use-indirect-buffers
          (error "make-indirect-buffer is not ported (magit-ediff-use-indirect-buffers)"))
        buffer))

    ;;----------------------------------------------------------------
    ;; Quit
    ;;----------------------------------------------------------------
    (define (magit-ediff--cleanup-buffers . rest)
      (let ((smerge (and (pair? rest) (car rest))))
        (cond
         (smerge
          (when (buffer-live-p (ediff-buffer-A)) (kill-buffer (ediff-buffer-A)))
          (when (buffer-live-p (ediff-buffer-B)) (kill-buffer (ediff-buffer-B)))
          (when (buffer-live-p (ediff-buffer-C)) (kill-buffer (ediff-buffer-C)))
          (when (buffer-live-p (ediff-ancestor-buffer))
            (kill-buffer (ediff-ancestor-buffer))))
         (else
          (magit-ediff--bury-buffer (ediff-buffer-A))
          (magit-ediff--bury-buffer (ediff-buffer-B))
          (magit-ediff--bury-buffer (ediff-buffer-C))
          (magit-ediff--bury-buffer (ediff-ancestor-buffer)))))
      (let* ((ctl-buf (ediff-control-buffer))
             (ctl-win (ediff-get-visible-buffer-window ctl-buf))
             (ctl-frm (ediff-control-frame))
             (main-frame (cond ((window-live-p (ediff-window-A))
                                (window-frame (ediff-window-A)))
                               ((window-live-p (ediff-window-B))
                                (window-frame (ediff-window-B)))
                               (else #f))))
        (ediff-kill-buffer-carefully (ediff-diff-buffer))
        (ediff-kill-buffer-carefully (ediff-custom-diff-buffer))
        (ediff-kill-buffer-carefully (ediff-fine-diff-buffer))
        (ediff-kill-buffer-carefully ediff-tmp-buffer)
        (ediff-kill-buffer-carefully (ediff-error-buffer))
        (ediff-kill-buffer-carefully ediff-msg-buffer)
        (ediff-kill-buffer-carefully (ediff-debug-buffer))
        (when (ediff-patch-diagnostics)
          (ediff-kill-buffer-carefully (ediff-patch-diagnostics)))
        (cond ((and (display-graphic-p)
                    (frame-live-p ctl-frm))
               (delete-frame ctl-frm))
              ((window-live-p ctl-win)
               (delete-window ctl-win)))
        (ediff-kill-buffer-carefully ctl-buf)
        (when (frame-live-p main-frame)
          (select-frame main-frame))))

    (define (magit-ediff--bury-buffer buffer)
      (when (and (ediff-buffer-live-p buffer)
                 (eq? (buffer-local-value buffer 'magit-buffer--volatile #f)
                      'ediff))
        (kill-buffer (get-buffer buffer))))

    (define (magit-ediff-restore-previous-winconf)
      (set-window-configuration (*magit-ediff-previous-winconf*)))

    ;; The two defaults that name functions defined above (a
    ;; `define-custom` evaluates its STANDARD at declaration).
    (*magit-ediff-quit-hook*
     (list magit-ediff-restore-previous-winconf))
    (*magit-ediff-dwim-resolve-function* magit-ediff-resolve-rest)))
