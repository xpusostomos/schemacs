;;; magit-gitignore.scm --- Gitignore commands  -*- scheme -*-
;;
;; A port of GNU Magit's `lisp/magit-gitignore.el'
;; (<https://github.com/magit/magit>), in the file's order: the
;; transient prefix, the four gitignore commands, their pattern reader
;; and the skip-worktree / assume-unchanged commands.
;;
;; Placement departure: `magit-read-file-choice' and its
;; `magit-read-file-hist' are `magit-files.el''s (`:756', `:801') and
;; magit-files is not ported; they live here with their first caller
;; and move home when magit-files lands.
;;--------------------------------------------------------------

(define-library (schemacs external magit magit-gitignore)
  (import
    (scheme base)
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
            (cond-let--while-let while-let))
    (only (schemacs external cond-let cond-let) cond-let cond-let*)
    (schemacs external llama llama)
    (only (schemacs core pcase) pcase)
    (only (schemacs core cl-lib) cl-pushnew)
    (only (schemacs core cl-seq) cl-set-difference)
    (only (schemacs transient)
          transient-define-prefix transient-define-suffix)
    (only (schemacs minibuffer) make<history>)
    (only (schemacs external magit magit-base) magit-completing-read)
    (only (schemacs external magit magit-git)
          magit-current-file magit-toplevel magit-gitdir
          magit-convert-filename-for-git magit-with-toplevel
          magit-untracked-files magit--untracked-directories
          magit-skip-worktree-files magit-assume-unchanged-files
          magit-list-files magit-get)
    (only (schemacs external magit magit-process) magit-run-git)
    (only (schemacs external magit magit-mode) magit-refresh)
    (only (schemacs editfns) insert goto-char point-max bolp)
    (only (schemacs subr) replace-regexp-in-string user-error with-temp-buffer)
    (only (schemacs search) string-match)
    (only (schemacs files)
          write-region insert-file-contents read-directory-name
          file-relative-name make-directory file-name-extension)
    (only (schemacs fileio)
          expand-file-name file-exists-p file-name-directory
          directory-file-name file-name-as-directory)
    (only (schemacs fns) nconc sort string< mapcar concat)
    ;; `format' is what the transient `lam' description's `llama format'
    ;; reaches: `editfns.scm`'s Emacs-format.
    (only (schemacs editfns) format)
    (only (schemacs command) define-command))

  (export
    magit-gitignore magit-gitignore-in-topdir magit-gitignore-in-subdir
    magit-gitignore-in-gitdir magit-gitignore-on-system
    magit--gitignore magit-gitignore-read-pattern magit--gitignore-patterns
    magit-skip-worktree magit-no-skip-worktree
    magit-assume-unchanged magit-no-assume-unchanged
    magit-read-file-choice magit-read-file-hist)

  (begin

    ;;----------------------------------------------------------------
    ;; Transient - `:37'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-gitignore ()
      "Instruct Git to ignore a file or pattern."
      :man-page "gitignore"
      #("Gitignore"
        ("t" magit-gitignore-in-topdir)
        ("s" magit-gitignore-in-subdir)
        ("p" magit-gitignore-in-gitdir)
        ("g" magit-gitignore-on-system))
      #("Skip worktree"
        (7 "w" "do skip worktree" magit-skip-worktree)
        (7 "W" "do not skip worktree" magit-no-skip-worktree))
      #("Assume unchanged"
        (7 "u" "do assume unchanged" magit-assume-unchanged)
        (7 "U" "do not assume unchanged" magit-no-assume-unchanged)))

    ;;----------------------------------------------------------------
    ;; Gitignore Commands - `:57'
    ;;----------------------------------------------------------------

    (transient-define-suffix magit-gitignore-in-topdir (rule)
      "Add the Git ignore RULE to the top-level \".gitignore\" file."
      :description "shared at toplevel (.gitignore)"
      (interactive (list (magit-gitignore-read-pattern)))
      (magit--gitignore rule (expand-file-name ".gitignore" (magit-toplevel)) #t))

    (transient-define-suffix magit-gitignore-in-subdir (rule directory)
      "Add the Git ignore RULE to a \".gitignore\" file in DIRECTORY."
      :description "shared in subdirectory (path/to/.gitignore)"
      (interactive
       (let ((dir (expand-file-name
                   (read-directory-name
                    "Limit rule to files in: "
                    (and$ (magit-current-file)
                          (file-name-directory
                           (expand-file-name $ (magit-toplevel))))))))
         (list (magit-gitignore-read-pattern dir) dir)))
      (magit--gitignore rule (expand-file-name ".gitignore" directory) #t))

    (transient-define-suffix magit-gitignore-in-gitdir (rule)
      "Add the Git ignore RULE to \"$GIT_DIR/info/exclude\"."
      :description "privately (.git/info/exclude)"
      (interactive (list (magit-gitignore-read-pattern)))
      (magit--gitignore
       rule
       (expand-file-name "info/exclude" (magit-gitdir #f #t))))

    (transient-define-suffix magit-gitignore-on-system (rule)
      "Add the Git ignore RULE to the file specified by `core.excludesFile'."
      :inapt-if-not (llama magit-get "core.excludesfile")
      :description (llama format "privately for all repositories (%s)"
                           (or (magit-get "core.excludesFile")
                               "core.excludesfile is not set"))
      (interactive (list (magit-gitignore-read-pattern)))
      (if-let ((file (magit-get "core.excludesFile")))
        (magit--gitignore rule file)
        (error "Variable `core.excludesFile' isn't set")))

    (define (magit--gitignore rule file . rest)
      (let ((stage (and (pair? rest) (car rest))))
        (when$ (file-name-directory file)
          (make-directory $ #t))
        (with-temp-buffer
          (when (file-exists-p file)
            (insert-file-contents file))
          (goto-char (point-max))
          (unless (bolp)
            (insert "\n"))
          (insert (replace-regexp-in-string "\\(\\\\*\\)" "\\1\\1" rule))
          (insert "\n")
          (write-region #f #f file))
        (if stage
            (magit-with-toplevel
              (magit-run-git "add" (magit-convert-filename-for-git file)))
            (magit-refresh))))

    (define (magit-gitignore-read-pattern . rest)
      (let ((directory (and (pair? rest) (car rest))))
        (let ((choices (magit--gitignore-patterns directory))
              (default (magit-current-file)))
          (when default
            (when directory
              (set! default
                    (substring default
                               (string-length
                                (file-relative-name directory
                                                    (magit-toplevel))))))
            (set! default (concat "/" default))
            (unless (member default choices)
              (set! default (concat "*." (file-name-extension default)))
              (unless (member default choices)
                (set! default #f))))
          (magit-completing-read "File or pattern to ignore"
                                 choices #f 'any #f #f default))))

    (define (magit--gitignore-patterns . rest)
      (let* ((directory (and (pair? rest) (car rest)))
             (topdir (magit-toplevel))
             (default-directory (or directory topdir))
             (files (magit-untracked-files #f directory))
             ;; Include directories that contain only untracked files.
             (dirs (magit--untracked-directories #f directory))
             (globs '())
             (dirglobs '()))
        (when directory
          (let ((beg (string-length (file-relative-name directory topdir))))
            (set! files (mapcar (llama substring % beg) files))
            (set! dirs (mapcar (llama substring % beg) dirs))))
        (for-each
         (lambda (file)
           (let ((ext (file-name-extension file)))
             (when ext
               (set! globs (cl-pushnew (concat "*." ext) globs ':test equal?))
               (let ((dir (file-name-directory file)))
                 (when dir
                   (set! dirglobs
                         (cl-pushnew (concat dir "*." ext) dirglobs
                                     ':test equal?)))))))
         files)
        (sort (nconc globs
                     (mapcar (llama concat "/" %)
                             (nconc files dirs dirglobs)))
              string<)))

    ;;----------------------------------------------------------------
    ;; Skip Worktree Commands - `:161'
    ;;----------------------------------------------------------------

    (define-command (magit-skip-worktree file)
      "Call \"git update-index --skip-worktree -- FILE\"."
      (interactive
       (list (magit-read-file-choice
              "Skip worktree for"
              (cl-set-difference (magit-list-files)
                                 (magit-skip-worktree-files)
                                 ':test equal?))))
      (magit-with-toplevel
        (magit-run-git "update-index" "--skip-worktree" "--" file)))

    (define-command (magit-no-skip-worktree file)
      "Call \"git update-index --no-skip-worktree -- FILE\"."
      (interactive
       (list (magit-read-file-choice "Do not skip worktree for"
                                     (magit-skip-worktree-files))))
      (magit-with-toplevel
        (magit-run-git "update-index" "--no-skip-worktree" "--" file)))

    ;;----------------------------------------------------------------
    ;; Assume Unchanged Commands - `:181'
    ;;----------------------------------------------------------------

    (define-command (magit-assume-unchanged file)
      "Call \"git update-index --assume-unchanged -- FILE\"."
      (interactive
       (list (magit-read-file-choice
              "Assume file to be unchanged"
              (cl-set-difference (magit-list-files)
                                 (magit-assume-unchanged-files)
                                 ':test equal?))))
      (magit-with-toplevel
        (magit-run-git "update-index" "--assume-unchanged" "--" file)))

    (define-command (magit-no-assume-unchanged file)
      "Call \"git update-index --no-assume-unchanged -- FILE\"."
      (interactive
       (list (magit-read-file-choice "Do not assume file to be unchanged"
                                     (magit-assume-unchanged-files))))
      (magit-with-toplevel
        (magit-run-git "update-index" "--no-assume-unchanged" "--" file)))

    ;;----------------------------------------------------------------
    ;; Placement: `magit-files.el:756' and `:801'
    ;;----------------------------------------------------------------

    (define magit-read-file-hist (make<history> '()))

    (define (magit-read-file-choice prompt files . rest)
      ;; GNU Magit's `magit-read-file-choice' (`magit-files.el:801').
      ;; **Placement departure**: magit-files.el is not ported; this is
      ;; its first caller. A history argument here is the `<history>'
      ;; record (see magit-base's header), not Emacs's history symbol.
      ;;--------------------------------------------------------------
      (let ((error-message (and (pair? rest) (car rest)))
            (default (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (pcase (length files)
          (0 (user-error (or error-message "No file choices")))
          (1 (car files))
          (_ (magit-completing-read
              prompt files #f #t #f magit-read-file-hist
              (car (member (or default (magit-current-file)) files)))))))

    ))
