(define-library (schemacs external magit magit-bundle)
  ;; GNU Magit's `lisp/magit-bundle.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **A tracked bundle's tag message is this tree's data**, printed
  ;; with `prin1-to-string` and read with `read`; Emacs's is Elisp
  ;; printed by `pp-to-string`. Both are plain alists, so a tag written
  ;; by one is readable by the other as long as it holds no Elisp-only
  ;; syntax - the file header's named departure (the `cus-theme` writer
  ;; makes the same choice).
  ;;
  ;; **An interactive read of several refnames** (`magit-bundle-create-
  ;; tracked` and `magit-bundle-create`'s interactive spec) goes through
  ;; `magit-completing-read-multiple`, the named `crm.el` gap.
  (export magit-bundle magit-bundle-create magit-bundle-create-tracked
          magit-bundle-update-tracked magit-bundle-verify
          magit-bundle-list-heads magit-bundle--read-file-name
          magit-git-bundle)

  (import
    (scheme base)
    (scheme read)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (only (schemacs core let-alist) let-alist)
    (only (schemacs core pp) pp-to-string)
    (only (schemacs print) prin1-to-string)
    (only (schemacs core syntax-macros) push)
    (only (schemacs fns) concat)
    (only (schemacs subr) user-error with-temp-buffer)
    (only (schemacs editfns) format buffer-string)
    (only (schemacs lread) read-from-string)
    (only (schemacs buffer) current-buffer)
    (only (schemacs files) read-file-name)
    (only (schemacs fileio) file-regular-p)
    (only (schemacs fileio) file-name-nondirectory directory-file-name)
    (only (schemacs command) define-command)
    (only (schemacs transient)
          transient-define-prefix transient-setup transient-args
          transient-current-command)
    (only (schemacs external magit magit-base)
          magit-completing-read-multiple)
    (only (schemacs external magit magit-git)
          magit-git magit-git-insert magit-list-refnames magit-read-branch
          magit-read-tag magit-toplevel magit-convert-filename-for-git
          magit-get-current-branch magit-file-at-point)
    (only (schemacs external magit magit-process) magit-process-buffer)
    (only (schemacs external magit magit-log) magit-log:-n magit-log:--since
          magit-log:--until))

  (begin

    ;;----------------------------------------------------------------
    ;; Commands - `:29-155'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-bundle ()
      "Create or verify Git bundles."
      :man-page "git-bundle"
      #("Actions"
        ("c" "create"     magit-bundle-create)
        ("v" "verify"     magit-bundle-verify)
        ("l" "list-heads" magit-bundle-list-heads)))

    (transient-define-prefix magit-bundle-create (&optional file refs args)
      "Create a bundle."
      :man-page "git-bundle"
      #("Arguments"
        ("-a" "Include all refs" "--all")
        ("-b" "Include branches" "--branches=" :allow-empty #t)
        ("-t" "Include tags"     "--tags="     :allow-empty #t)
        ("-r" "Include remotes"  "--remotes="  :allow-empty #t)
        ("-g" "Include refs"     "--glob=")
        ("-e" "Exclude refs"     "--exclude=")
        (magit-log:-n)
        (magit-log:--since)
        (magit-log:--until))
      #("Actions"
        ("c" "create regular bundle" magit-bundle-create)
        ("t" "create tracked bundle" magit-bundle-create-tracked)
        ("u" "update tracked bundle" magit-bundle-update-tracked))
      (interactive
       (and (eq? (transient-current-command) 'magit-bundle-create)
            (list (read-file-name "Create bundle: " #f #f #f
                                  (concat (file-name-nondirectory
                                           (directory-file-name (magit-toplevel)))
                                          ".bundle"))
                  (magit-completing-read-multiple "Refnames (zero or more): "
                                                  (magit-list-refnames))
                  (transient-args 'magit-bundle-create))))
      (if file
          (magit-git-bundle "create" file refs args)
          (transient-setup 'magit-bundle-create)))

    (define-command (magit-bundle-create-tracked file tag branch refs args)
      "Create and track a new bundle."
      (interactive
       (let ((tag    (magit-read-tag "Track bundle using tag"))
             (branch (magit-read-branch "Bundle branch"))
             (refs   (magit-completing-read-multiple
                      "Additional refnames (zero or more): "
                      (magit-list-refnames))))
         (list (read-file-name "File: " #f #f #f (concat tag ".bundle"))
               tag branch
               (if (equal? branch (magit-get-current-branch))
                   (cons "HEAD" refs)
                   refs)
               (transient-args 'magit-bundle-create))))
      (magit-git-bundle "create" file (cons branch refs) args)
      (magit-git "tag" "--force" tag branch
                 "-m" (concat ";; git-bundle tracking\n"
                              (prin1-to-string `((file   . ,file)
                                                 (branch . ,branch)
                                                 (refs   . ,refs)
                                                 (args   . ,args))))))

    (define-command (magit-bundle-update-tracked tag)
      "Update a bundle that is being tracked using TAG."
      (interactive (list (magit-read-tag "Update bundle tracked by tag")))
      (let ((msg #f))
        (with-temp-buffer
          (magit-git-insert "for-each-ref" "--format=%(contents)"
                            (concat "refs/tags/" tag))
          (set! msg (buffer-string))
          (let-alist (car (read-from-string msg))
            (unless (and .file .branch)
              (error "Tag ~a does not appear to track a bundle" tag))
            (magit-git-bundle "create" .file
                              (cons (concat tag ".." .branch) .refs)
                              .args)
            (magit-git "tag" "--force" tag .branch "-m" msg)))))

    (define-command (magit-bundle-verify file)
      "Check whether FILE is valid and applies to the current repository."
      (interactive (list (magit-bundle--read-file-name "Verify bundle: ")))
      (magit-process-buffer)
      (magit-git-bundle "verify" file))

    (define-command (magit-bundle-list-heads file)
      "List the refs in FILE."
      (interactive (list (magit-bundle--read-file-name "List heads of bundle: ")))
      (magit-process-buffer)
      (magit-git-bundle "list-heads" file))

    (define (magit-bundle--read-file-name prompt)
      (read-file-name prompt #f #f #t (magit-file-at-point) file-regular-p))

    (define (magit-git-bundle command file . rest)
      (let ((refs (and (pair? rest) (car rest)))
            (args (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (magit-git "bundle" command (magit-convert-filename-for-git file)
                   refs args)))))
