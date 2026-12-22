(define-library (schemacs vc vc-git)
  ;; A partial port of GNU Emacs's `lisp/vc/vc-git.el': the handful of
  ;; functions `project.el`'s VC-aware backend calls, so that a Git
  ;; repository is a real project here.
  ;;
  ;; Ported: `vc-git-program`, `vc-git--env-vars`,
  ;; `vc-git--program-version`, `vc-git--call`, `vc-git--out-ok`,
  ;; `vc-git--run-command-string`, `vc-git-command`, `vc-git-root`,
  ;; `vc-git-responsible-p`, `vc-git-find-ignore-file`,
  ;; `vc-git-registered` and the four backend registrations.
  ;;
  ;; Not carried, each because the full `vc-git.el` is not ported (see
  ;; `(schemacs vc vc)`'s header): the whole state/checkin/history/log
  ;; and diff interface, `vc-git--out-str`/`--out-match`, the
  ;; connection-local variables, the coding-system bindings in
  ;; `vc-git-command`/`vc-git--call` (this tree's subprocess output is
  ;; UTF-8), and `revert-buffer-in-progress`.

  (import
    (scheme base)
    (only (schemacs custom) define-custom)
    (only (schemacs vc vc)
          vc-find-root vc-do-command register-vc-backend-function!
          vc-file-setprop vc-file-getprop vc-responsible-backend)
    (only (schemacs fileio) expand-file-name file-name-as-directory
          directory-name-p file-exists-p)
    (only (schemacs files) file-relative-name executable-find)
    (only (schemacs buffer)
          with-current-buffer current-buffer
          default-directory call-with-buffer-local)
    (only (schemacs editfns)
          buffer-string with-output-to-string *standard-output*
          with-demoted-errors point-min point-max)
    (only (schemacs process) process-file)
    (only (schemacs env) *process-environment*)
    (only (schemacs search) string-match match-string)
    (only (schemacs subr) string-trim-right version<= cdr-safe car-safe
          with-temp-buffer)
    (only (schemacs fns) identity))

  (export
   *vc-git-program* *vc-git-use-literal-pathspecs*
   *vc-git-commits-coding-system* *vc-git-log-output-coding-system*
   *vc-git--program-version-cache*
   vc-git--program-version vc-git--env-vars vc-git--call vc-git--out-ok
   vc-git--run-command-string vc-git-command vc-git-root
   vc-git-responsible-p vc-git-find-ignore-file vc-git-registered)

  (begin

    (define-custom *vc-git-program* "git"
      "Name of the Git executable (excluding any arguments)."
      :version "24.1" :type 'string :group 'vc)

    (define-custom *vc-git-use-literal-pathspecs* #t
      "Non-nil to treat pathspecs in commands literally.
Good example of file name that needs this: \"test[56].xx\"."
      :type 'boolean :group 'vc)

    (define-custom *vc-git-commits-coding-system* 'utf-8
      "Name of the coding system for commit messages."
      :type 'coding-system :group 'vc)

    (define-custom *vc-git-log-output-coding-system* 'utf-8
      "Name of the coding system for output of git log."
      :type 'coding-system :group 'vc)

    (define *vc-git--program-version-cache* #f)
    ;; ^ `vc-git.el:324`'s `vc-git--program-version` variable, which
    ;; collides with the function of the same name in a Lisp-1. Unlike
    ;; Emacs's connection-local variable this is one global cell.

    (define (vc-git--env-vars subcommand)
      "Return env vars for the `process-environment' of Git processes."
      (append
       (list "GIT_DIR")
       (if (*vc-git-use-literal-pathspecs*)
           '("GIT_LITERAL_PATHSPECS=1")
           '())
       (if (equal? subcommand "status")
           '("GIT_OPTIONAL_LOCKS=0")
           '())))

    (define (vc-git--call infile buffer command . args)
      "Run `git COMMAND ARGS...' with INFILE and BUFFER."
      (parameterize ((*process-environment*
                      (append (vc-git--env-vars command)
                              (*process-environment*))))
        (apply process-file (*vc-git-program*) infile buffer #f
               "--no-pager" command args)))

    (define (vc-git--out-ok command . args)
      "Run `git COMMAND ARGS...' and insert standard output in current buffer.
Return whether the process exited with status zero."
      (let ((status (apply vc-git--call #f (list #t #f) command args)))
        (and (integer? status) (= status 0))))

    (define (vc-git--run-command-string file . args)
      "Run a git command on FILE and return its output as string.
FILE can be nil."
      (let* ((ok #t)
             (str (with-output-to-string
                    (with-current-buffer (*standard-output*)
                      (unless (apply vc-git--out-ok
                                     (if file
                                         (append args
                                                 (list (file-relative-name
                                                        file (default-directory))))
                                         args))
                        (set! ok #f))))))
        (and ok str)))

    (define (vc-git--program-version)
      "Return the Git program version as a string, or \"0\"."
      (or *vc-git--program-version-cache*
          (let ((version-string (vc-git--run-command-string #f "version")))
            (set! *vc-git--program-version-cache*
                  (if (and version-string
                           (string-match "git version \\([0-9][0-9.]+\\)"
                                         version-string))
                      (string-trim-right (match-string 1 version-string) "\\.")
                      "0"))
            *vc-git--program-version-cache*)))

    (define (vc-git-root file)
      "Return the root directory of the Git repository for FILE."
      (vc-find-root file ".git"))

    (define (vc-git-responsible-p file)
      "Indicate whether Git is responsible for FILE."
      (vc-git-root file))

    (define (vc-git-find-ignore-file file)
      "Return the git ignore file that controls FILE."
      (expand-file-name ".gitignore" (or (vc-git-root file) "")))

    (define (vc-git-registered file)
      "Check whether FILE is registered with git."
      (let ((dir (vc-git-root file)))
        (and dir
             ;; If git(1) isn't installed then the `with-demoted-errors'
             ;; below would echo an error about that with every
             ;; `find-file'; check up here first, as Emacs does.
             (executable-find (*vc-git-program*) #t)
             (with-temp-buffer
               (let* ((name (file-relative-name file dir))
                      (str (with-demoted-errors "Error: %S"
                             (call-with-buffer-local 'default-directory dir
                               (lambda ()
                                 (vc-git--out-ok "ls-files" "-c" "-z" "--" name)
                                 ;; If result is empty, use ls-tree to check
                                 ;; for deleted file.
                                 (when (= (point-min) (point-max))
                                   (vc-git--out-ok "ls-tree" "--name-only" "-z"
                                                   "HEAD" "--" name))
                                 (buffer-string))))))
                 (and str
                      (> (string-length str) (string-length name))
                      (string=? (substring str 0 (+ 1 (string-length name)))
                                (string-append name (string (integer->char 0))))))))))

    (define (vc-git-command buffer okstatus file-or-list . flags)
      "A wrapper around `vc-do-command' for use in vc-git.el.
The difference to `vc-do-command' is that this function always invokes
`vc-git-program'."
      ;; The coding-system bindings and `process-file-side-effects` are
      ;; not carried; `default-directory` is buffer-local here, so the
      ;; C's `let` of it is `call-with-buffer-local`.
      (let* ((file1 (and (not (pair? (cdr-safe file-or-list)))
                         (or (car-safe file-or-list) file-or-list)))
             (file-list-is-rootdir
              (and file1 (directory-name-p file1)
                   (equal? file1 (vc-git-root file1))))
             (run (lambda ()
                    (parameterize ((*process-environment*
                                    (append (vc-git--env-vars (car flags))
                                            (*process-environment*))))
                      (apply vc-do-command
                             (or buffer "*vc*") okstatus (*vc-git-program*)
                             (cond ((and file-list-is-rootdir
                                         (pair? flags)
                                         (member (car flags) '("checkout")))
                                    ".")
                                   ((not file-list-is-rootdir) file-or-list)
                                   (else #f))
                             (cons "--no-pager" flags))))))
        (if file-list-is-rootdir
            (call-with-buffer-local 'default-directory file1 run)
            (run))))

    (register-vc-backend-function! 'Git 'root vc-git-root)
    (register-vc-backend-function! 'Git 'responsible-p vc-git-responsible-p)
    (register-vc-backend-function! 'Git 'find-ignore-file
                                   vc-git-find-ignore-file)
    (register-vc-backend-function! 'Git 'registered vc-git-registered)

    ))
