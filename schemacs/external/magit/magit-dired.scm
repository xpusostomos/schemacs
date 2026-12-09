(define-library (schemacs external magit magit-dired)
  ;; GNU Magit's `lisp/magit-dired.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **`magit-dired-am-apply-patches`'s `(magit-read-repository t)`** is
  ;; the Dired entry's repository reader; the C's second argument is
  ;; MUSTMATCH.
  (export magit-dired-jump magit-dired-stage magit-dired-unstage
          magit-dired-log magit-dired-am-apply-patches
          magit-do-async-shell-command)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (only (schemacs fns) concat mapcar)
    (only (schemacs core syntax-macros) push)
    (only (schemacs subr) user-error)
    (only (schemacs editfns) format message)
    (only (schemacs files) file-relative-name)
    (only (schemacs fileio) expand-file-name file-directory-p
          file-name-as-directory)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs buffer) default-directory call-with-buffer-local)
    (only (schemacs dired) dired-jump dired-get-marked-files)
    (only (schemacs dired-aux) dired-do-async-shell-command
          dired-read-shell-command)
    (only (schemacs core tabulated-list) tabulated-list-get-id)
    (only (schemacs external magit magit-git)
          magit-toplevel magit-get-current-branch magit-file-at-point
          magit--not-inside-repository-error)
    (only (schemacs external magit magit-apply)
          magit-stage-files magit-unstage-files)
    (only (schemacs external magit magit-log)
          magit-log-arguments magit-log-setup-buffer
          *magit-log-buffer-file-locked*)
    (only (schemacs external magit magit-mode) magit-status-setup-buffer)
    (only (schemacs external magit magit-repos) magit-read-repository)
    (only (schemacs external magit magit-sequence) magit-am-apply-patches)
    (only (schemacs external magit magit-files) magit-read-file))

  (begin

    ;;----------------------------------------------------------------
    ;; Open Dired from Magit - `:35-48'.
    ;;----------------------------------------------------------------

    (define-command (magit-dired-jump . other-window-arg)
      "Visit file at point using Dired.
With a prefix argument, visit in another window.  If there
is no file at point, then instead visit `default-directory'."
      (interactive "P")
      (let ((other-window (and (pair? other-window-arg)
                               (car other-window-arg))))
        (dired-jump other-window
                    (let ((file (if (derived-mode-p 'magit-repolist-mode)
                                    (tabulated-list-get-id)
                                    (magit-file-at-point))))
                      ;; The C's `and-let`: with no file, `dired-jump`
                      ;; is given nil and uses `default-directory`.
                      (and file
                           (expand-file-name
                            (if (file-directory-p file)
                                (file-name-as-directory file)
                                file)))))))

    ;;----------------------------------------------------------------
    ;; Commands for Dired Buffers - `:50-129'.
    ;;----------------------------------------------------------------

    (define-command (magit-dired-stage)
      "In Dired, staged all marked files or the file at point."
      (interactive '())
      (magit-stage-files (dired-get-marked-files)))

    (define-command (magit-dired-unstage)
      "In Dired, unstaged all marked files or the file at point."
      (interactive '())
      (magit-unstage-files (dired-get-marked-files)))

    (define-command (magit-dired-log . follow-arg)
      "In Dired, show log for all marked files or the directory if none are marked."
      (interactive "P")
      (let ((follow (and (pair? follow-arg) (car follow-arg))))
        (let ((topdir (magit-toplevel (default-directory))))
          (if topdir
              (let ((args (car (magit-log-arguments)))
                    (files (or (dired-get-marked-files #f 'marked)
                               (list (default-directory)))))
                (when (and follow
                           (not (member "--follow" args))
                           (not (pair? (cdr files))))
                  (push "--follow" args))
                (magit-log-setup-buffer
                 (list (or (magit-get-current-branch) "HEAD"))
                 args
                 (call-with-buffer-local 'default-directory topdir
                   (lambda ()
                     (mapcar file-relative-name files)))
                 (*magit-log-buffer-file-locked*)))
              (magit--not-inside-repository-error)))))

    (define-command (magit-dired-am-apply-patches repo . arg)
      "In Dired, apply the marked (or next ARG) files as patches.
If inside a repository, then apply in that.  Otherwise prompt
for a repository."
      (interactive (list (or (magit-toplevel)
                             (magit-read-repository #t))
                         (current-prefix-arg)))
      (let ((args (and (pair? arg) (car arg))))
        (let ((files (dired-get-marked-files #f args #f #f #t)))
          (magit-status-setup-buffer repo)
          (magit-am-apply-patches files))))

    ;;----------------------------------------------------------------
    ;; Miscellaneous Commands - `:83-129'.
    ;;----------------------------------------------------------------

    (define-command (magit-do-async-shell-command file)
      "Open FILE with `dired-do-async-shell-command'.
Interactively, open the file at point."
      (interactive (list (or (magit-file-at-point)
                             (magit-read-file "Act on file" #f #t))))
      (dired-do-async-shell-command
       (dired-read-shell-command "& on %s: " (current-prefix-arg) (list file))
       #f (list file)))))
