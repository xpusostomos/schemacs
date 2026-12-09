(define-library (schemacs external magit magit-wip)
  ;; GNU Magit's `lisp/magit-wip.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; The two run-functions (`magit-run-before-change-functions' and
  ;; `magit-run-after-apply-functions') live here, as in Emacs;
  ;; `magit-apply' imports them rather than owning a no-op seam (its
  ;; header used to say they were seams until this library landed).
  ;;
  ;; magit-mode.scm declares the three seams this library installs at
  ;; the end of the file: the mode variable, `magit-wip-get-ref' and
  ;; `magit-wip-commit-worktree'.
  ;;
  ;; `magit-common-git-post-commit-functions' is a plain list in
  ;; magit-commit.scm; adding to it is a cross-library write, so that
  ;; library exports `set!magit-common-git-post-commit-functions' and
  ;; this mode uses it.
  (export *magit-wip-mode-lighter* *magit-wip-merge-branch*
          *magit-wip-namespace* *magit-wip-debug*
          magit-wip-mode magit-wip-mode-variable magit-wip-mode-hook
          magit-wip-commit-buffer-file
          magit-wip-buffer-backed-up set!magit-wip-buffer-backed-up
          magit-wip-commit-initial-backup magit-wip-post-commit
          magit-wip-commit magit-wip-commit-index magit-wip-commit-worktree
          magit-wip-update-wipref magit-wip-get-ref magit-wip-get-parent
          magit--wip-index-ref magit--wip-wtree-ref
          magit-wip-log-index magit-wip-log-worktree magit-wip-log-current
          magit-wip-log magit-wip-log-get-tips magit-wip-purge)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core syntax-macros) push dolist while-e)
    (only (schemacs core gv) decf)
    (only (schemacs core subr-x) thread-last)
    (only (schemacs core seq) seq-remove)
    (only (schemacs core cl-seq) cl-member cl-set-difference)
    (only (schemacs command) define-command current-prefix-arg
          prefix-numeric-value)
    (only (schemacs subr) string-prefix-p ensure-list delq add-hook
          remove-hook)
    (only (schemacs fns) concat nreverse nconc delete %length)
    (only (schemacs data) string-to-number)
    (only (schemacs search) string-match string-match-p
          match-string-no-properties)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs process) *default-process-coding-system*)
    (only (schemacs symbol-props) put)
    (only (schemacs buffer) current-buffer buffer-file-name
          buffer-local-value set-buffer-local-value!)
    (only (schemacs editfns) format message)
    (only (schemacs files) file-relative-name *after-save-hook*
          *before-save-hook*)
    (only (schemacs fileio) file-directory-p)
    (only (schemacs external magit magit-base) magit-confirm
          magit-read-string magit-completing-read)
    (only (schemacs external magit magit-git)
          magit-git-string magit-git-lines magit-git-failure
          magit-git-executable magit-rev-verify magit-rev-ancestor-p
          magit-merge-base magit-list-refs magit-list-local-branch-names
          magit-get-current-branch magit-inside-worktree-p
          magit-file-tracked-p magit-toplevel magit-file-relative-name
          magit-with-temp-index magit-with-toplevel magit-branch-at-point
          magit-process-git-arguments magit-process-file
          magit--process-coding-system magit-revision-history
          *magit--refresh-cache*)
    (only (schemacs external magit magit-process) magit-call-process
          magit-call-git)
    (only (schemacs external magit magit-mode) magit-refresh
          *magit-wip-mode* *magit-wip-get-ref* *magit-wip-commit-worktree*
          *magit-save-repository-buffers* *magit--wip-inhibit-autosave*)
    (only (schemacs external magit magit-commit)
          magit-common-git-post-commit-functions
          set!magit-common-git-post-commit-functions)
    (only (schemacs external magit magit-apply)
          *magit-run-before-change-functions*
          *magit-run-after-apply-functions*)
    (only (schemacs external magit magit-log) magit-log-arguments
          magit-log-setup-buffer))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:37-87'
    ;;----------------------------------------------------------------

    (defgroup magit-wip ()
      "Automatically commit to work-in-progress refs."
      :link '(info-link "(magit)Wip Modes")
      :group 'magit-modes
      :group 'magit-essentials)

    (define-custom *magit-wip-mode-lighter* " Wip"
      "Lighter for Magit-Wip mode."
      :type 'string)

    (define-custom *magit-wip-merge-branch* #f
      "Whether to merge the current branch into its wip ref."
      :type 'boolean)

    (define-custom *magit-wip-namespace* "refs/wip/"
      "Namespace used for work-in-progress refs."
      :type 'string)

    (define-custom *magit-wip-debug* #f
      "Whether to record commands used to update wip refs."
      :type 'boolean)

    ;;----------------------------------------------------------------
    ;; Mode - `:89-145'
    ;;----------------------------------------------------------------

    (define (magit-wip-buffer-backed-up)
      ;; GNU Emacs's `magit-wip-buffer-backed-up' (`:135'), a
      ;; `defvar-local`; `put ... 'permanent-local` is `:136'.
      (buffer-local-value (current-buffer) 'magit-wip-buffer-backed-up #f))

    (define (set!magit-wip-buffer-backed-up value)
      (set-buffer-local-value! (current-buffer) 'magit-wip-buffer-backed-up value))

    (put 'magit-wip-buffer-backed-up 'permanent-local #t)

    (define-minor-mode magit-wip-mode
      "Automatically save uncommitted changes to work-in-progress refs."
      :lighter (*magit-wip-mode-lighter*)
      :global #t
      ;; Emacs's body adds and removes the hooks `add-hook`-style; this
      ;; tree's hooks are parameter objects, and the post-commit list is
      ;; a plain list written through its setter.
      (cond
       ((magit-wip-mode-variable)
        (add-hook *after-save-hook* magit-wip-commit-buffer-file)
        (*magit-run-after-apply-functions* magit-wip-commit)
        (*magit-run-before-change-functions* magit-wip-commit)
        (add-hook *before-save-hook* magit-wip-commit-initial-backup)
        (set!magit-common-git-post-commit-functions
         (cons magit-wip-post-commit
               magit-common-git-post-commit-functions)))
       (else
        (remove-hook *after-save-hook* magit-wip-commit-buffer-file)
        (*magit-run-after-apply-functions* #f)
        (*magit-run-before-change-functions* #f)
        (remove-hook *before-save-hook* magit-wip-commit-initial-backup)
        (set!magit-common-git-post-commit-functions
         (delq magit-wip-post-commit
               magit-common-git-post-commit-functions)))))

    (define-command (magit-wip-commit-buffer-file . msg-arg)
      "Commit visited file to a worktree work-in-progress ref."
      (interactive (list "save %s snapshot"))
      (let ((msg (and (pair? msg-arg) (car msg-arg))))
        (when (magit-wip--commitable-p)
          (magit-wip-commit-worktree
           (magit-wip-get-ref)
           (list (buffer-file-name))
           (format (or msg "autosave %s after save")
                   (magit-file-relative-name (buffer-file-name)))))))

    (define (magit-wip-commit-initial-backup)
      (when (magit-wip--commitable-p)
        (parameterize ((*magit-save-repository-buffers* #f))
          (magit-wip-commit-buffer-file "autosave %s before save"))
        (set!magit-wip-buffer-backed-up #t)))

    (define (magit-wip-post-commit . _)
      (magit-wip-commit))

    ;;----------------------------------------------------------------
    ;; Core - `:147-283'
    ;;----------------------------------------------------------------

    (define-command (magit-wip-commit . args)
      "Commit all tracked files to the work-in-progress refs."
      (interactive
       (list #f (if (current-prefix-arg)
                    (magit-read-string "Wip commit message")
                    "wip-save tracked files")))
      (let ((files (and (pair? args) (car args)))
            (msg (and (pair? args) (pair? (cdr args)) (cadr args))))
        (when-let ((ref (magit-wip-get-ref)))
          (magit-wip-commit-index ref files msg)
          (magit-wip-commit-worktree ref files msg))))

    (define (magit-wip-commit-index ref files msg)
      (let* ((wipref (magit--wip-index-ref ref))
             (parent (magit-wip-get-parent ref wipref))
             (tree (magit-git-string "write-tree")))
        (magit-wip-update-wipref ref wipref tree parent files msg "index")))

    (define (magit-wip-commit-worktree ref files msg)
      (when (or (not files)
                ;; "git update-index" either ignores (before Git v2.32.0)
                ;; or fails, when passed directories. This is relevant for
                ;; the untracked files code paths.
                (let ((filtered (seq-remove file-directory-p files)))
                  (set! files filtered)
                  filtered))
        (let* ((wipref (magit--wip-wtree-ref ref))
               (parent (magit-wip-get-parent ref wipref))
               (tree (guard (err
                             (else
                              (message "Index locked; no worktree wip commit created")
                              #f))
                       (magit-with-temp-index parent (list "--reset" "-i")
                         (if files
                             ;; Use "git update-index" instead of "git add"
                             ;; because the latter fails if a file is already
                             ;; deleted in the temporary index.
                             (magit-wip--git "update-index" "--add" "--remove"
                                             "--ignore-skip-worktree-entries"
                                             "--" files)
                             (magit-with-toplevel
                               (magit-wip--git "add" "-u" ".")))
                         (magit-git-string "write-tree")))))
          (when tree
            (magit-wip-update-wipref ref wipref tree parent
                                     files msg "worktree")))))

    (define (magit-wip--git . args)
      (if (*magit-wip-debug*)
          (parameterize ((*default-process-coding-system*
                          (magit--process-coding-system)))
            (apply magit-call-process
                   (magit-git-executable)
                   (magit-process-git-arguments args)))
          (apply magit-process-file
                 (magit-git-executable) #f #f #f
                 (magit-process-git-arguments args))))

    (define (magit-wip-update-wipref ref wipref tree parent files msg start-msg)
      (cond
       ((and (not (equal? parent wipref))
             (or (not (*magit-wip-merge-branch*))
                 (not (magit-rev-verify wipref))))
        (set! start-msg (concat "start autosaving " start-msg))
        (magit-wip--update-ref wipref start-msg
                               (magit-git-string "commit-tree" "--no-gpg-sign"
                                                 "-p" parent "-m" start-msg
                                                 (concat parent "^{tree}")))
        (set! parent wipref))
       ((and (*magit-wip-merge-branch*)
             (or (not (magit-rev-ancestor-p ref wipref))
                 (not (magit-rev-ancestor-p
                       (concat (magit-git-string "log" "--format=%H"
                                                 "-1" "--merges" wipref)
                               "^2")
                       ref))))
        (set! start-msg (format "merge %s into %s" ref start-msg))
        (magit-wip--update-ref wipref start-msg
                               (magit-git-string "commit-tree" "--no-gpg-sign"
                                                 "-p" wipref "-p" ref
                                                 "-m" start-msg
                                                 (concat ref "^{tree}")))
        (set! parent wipref)))
      (when (magit-git-failure "diff-tree" "--quiet" parent tree "--" files)
        (unless (and msg (not (char=? (string-ref msg 0) #\space)))
          (let ((len (if files (%length files) 0)))
            (set! msg (concat
                       (cond ((= len 0) "autosave tracked files")
                             ((> len 1) (format "autosave %s files" len))
                             (else (concat "autosave "
                                           (file-relative-name (car files)
                                                               (magit-toplevel)))))
                       msg))))
        (magit-wip--update-ref wipref msg
                               (magit-git-string "commit-tree" "--no-gpg-sign"
                                                 "-p" parent "-m" msg tree))))

    (define (magit-wip--update-ref ref message rev)
      (parameterize ((*magit--refresh-cache* #f))
        (unless (zero? (magit-wip--git "update-ref" "--create-reflog"
                                       "-m" message ref rev))
          (error "Cannot update ~a with ~a" ref rev))))

    (define (magit-wip-get-ref)
      (let ((ref (or (magit-git-string "symbolic-ref" "HEAD") "HEAD")))
        (and (magit-rev-verify ref)
             ref)))

    (define (magit-wip-get-parent ref wipref)
      (if (and (magit-rev-verify wipref)
               (equal? (magit-merge-base wipref ref)
                       (magit-rev-verify ref)))
          wipref
          ref))

    (define (magit--wip-index-ref . ref-arg)
      (magit--wip-ref "index/" (and (pair? ref-arg) (car ref-arg))))

    (define (magit--wip-wtree-ref . ref-arg)
      (magit--wip-ref "wtree/" (and (pair? ref-arg) (car ref-arg))))

    (define (magit--wip-ref namespace . ref-arg)
      (let ((ref (and (pair? ref-arg) (car ref-arg))))
        (concat (*magit-wip-namespace*) namespace
                (or (and ref (string-prefix-p "refs/" ref) ref)
                    (and-let ((_ (not (equal? ref "HEAD")))
                              (branch (or ref (magit-get-current-branch))))
                      (concat "refs/heads/" branch))
                    "HEAD"))))

    (define (magit-wip--commitable-p)
      (and (not (*magit--wip-inhibit-autosave*))
           (buffer-file-name)
           (magit-inside-worktree-p #t)
           (magit-file-tracked-p (buffer-file-name))
           (magit-wip-get-ref)))

    ;;----------------------------------------------------------------
    ;; Log - `:285-348'
    ;;----------------------------------------------------------------

    (define-command (magit-wip-log-index args files)
      "Show log for the index wip ref of the current branch."
      (interactive (magit-log-arguments))
      (magit-log-setup-buffer (list (magit--wip-index-ref)) args files))

    (define-command (magit-wip-log-worktree args files)
      "Show log for the worktree wip ref of the current branch."
      (interactive (magit-log-arguments))
      (magit-log-setup-buffer (list (magit--wip-wtree-ref)) args files))

    (define-command (magit-wip-log-current branch args files count)
      "Show log for the current branch and its wip refs."
      (interactive
       (nconc (list (or (magit-get-current-branch) "HEAD"))
              (magit-log-arguments)
              (list (prefix-numeric-value (current-prefix-arg)))))
      (magit-wip-log branch args files count))

    (define-command (magit-wip-log branch args files count)
      "Show log for a branch and its wip refs."
      (interactive
       (nconc (list (magit-completing-read
                     "Log branch and its wip refs"
                     (nconc (magit-list-local-branch-names)
                            (list "HEAD"))
                     #f #t #f 'magit-revision-history
                     (or (magit-branch-at-point)
                         (magit-get-current-branch)
                         "HEAD")))
              (magit-log-arguments)
              (list (prefix-numeric-value (current-prefix-arg)))))
      (magit-log-setup-buffer (nconc (list branch)
                                     (magit-wip-log-get-tips
                                      (magit--wip-wtree-ref branch)
                                      (abs count))
                                     (and (>= count 0)
                                          (magit-wip-log-get-tips
                                           (magit--wip-index-ref branch)
                                           (abs count))))
                              args files))

    (define (magit-wip-log-get-tips wipref count)
      (and-let ((reflog (magit-git-lines "reflog" wipref)))
        (let ((tips '()))
          (while-e (and (pair? reflog) (> count 1))
            ;; "start autosaving ..." is the current message, but it used
            ;; to be "restart autosaving ...", and those messages may
            ;; still be around (e.g., if gc.reflogExpire is set to "never").
            (set! reflog (cl-member "^[^ ]+ [^:]+: \\(?:re\\)?start autosaving"
                                    reflog ':test string-match-p))
            (when (and (pair? reflog)
                       (pair? (cdr reflog))
                       (string-match "^[^ ]+ \\([^:]+\\)" (cadr reflog)))
              (push (match-str 1 (cadr reflog)) tips))
            ;; Emacs's `(cddr nil)` is nil; a one-element tail here is
            ;; the matched line itself.
            (set! reflog (if (pair? (cdr reflog)) (cddr reflog) '()))
            (decf count))
          (cons wipref (nreverse tips)))))

    (define-command (magit-wip-purge)
      "Ask to delete all wip-refs that no longer have a corresponding ref."
      (interactive '())
      (cond-let
        (#(wiprefs (thread-last
                    (cl-set-difference (magit-list-refs "refs/wip/")
                                       (magit-list-refs)
                                       ':test (llama equal? (substring %1 15) %2))
                    (delete "refs/wip/index/HEAD")
                    (delete "refs/wip/wtree/HEAD")))
         (magit-confirm 'purge-dangling-wiprefs
                        "Delete wip-ref %s without corresponding ref"
                        "Delete %d wip-refs without corresponding ref"
                        #f wiprefs)
         (message "Deleting wip-refs...")
         (dolist (wipref wiprefs)
           (magit-call-git "update-ref" "-d" wipref))
         (message "Deleting wip-refs...done")
         (magit-refresh))
        ((message "All wip-refs have a corresponding ref"))))

    ;;----------------------------------------------------------------
    ;; The seams magit-mode.scm declares, installed as this library loads
    ;;----------------------------------------------------------------

    (*magit-wip-mode* magit-wip-mode-variable)
    (*magit-wip-get-ref* magit-wip-get-ref)
    (*magit-wip-commit-worktree* magit-wip-commit-worktree)))
