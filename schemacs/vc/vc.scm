(define-library (schemacs vc vc)
  ;; A partial port of GNU Emacs's `lisp/vc/vc-hooks.el' and
  ;; `lisp/vc/vc.el': the VC core project.el's VC-aware backend uses.
  ;;
  ;; **The full VC subsystem is not ported** (plans/NOT-PORTED-AUDIT.md
  ;; Tier 4). What is here is:
  ;;
  ;;   * the three options and the per-file property store of
  ;;     `vc-hooks.el` (`vc-handled-backends`, `vc-ignore-dir-regexp`,
  ;;     `vc-directory-exclusion-list`, `vc-file-getprop`/`setprop`);
  ;;   * `vc-find-root`, `vc-call-backend` and `vc-responsible-backend`
  ;;     over a hash-table registry, because this tree has no function
  ;;     obarray to find `vc-BACKEND-FUNCTION` in;
  ;;   * `vc-do-command` (from `vc-dispatcher.el`) only as far as the
  ;;     two backend commands and `project-list-files` need it;
  ;;   * `vc-default-responsible-p` and
  ;;     `vc-default-ignore-completion-table` (vc.el);
  ;;   * `vc-dir` as a signalling stub (vc-dir.el is not ported).
  ;;
  ;; `vc-registered` and `vc-backend` follow `vc-hooks.el`.  The unported
  ;; backend files (RCS, CVS, SVN, SCCS, SRC, Bzr) and Hg have no
  ;; `vc-BACKEND-registered` here; `vc-default-registered` answers nil
  ;; (its `vc-BACKEND-master-templates` arm is not carried), so they are
  ;; reported unregistered.  Git's `vc-git-registered` is in `vc-git.scm`.
  ;; The commands, the merge/edit machinery and the rest of the
  ;; dispatcher are named gaps.  The backend bits for Git and Mercurial
  ;; live in their mirrored files beside this one.
  ;;
  ;; **The obarray stand-in.** Emacs resolves a backend function by
  ;; interning a name like `vc-git-root`; here a backend registers its
  ;; procedures under `(BACKEND . FUNCTION)` and a default under
  ;; `('default . FUNCTION)`. That is the same rule as `vc-find-backend-
  ;; function`, with a table instead of a function cell.
  ;;
  ;; **Placement departures**: `vc-file-prop-obarray` is a hash table
  ;; keyed by expanded file name, not an obarray of interned symbols;
  ;; `vc-do-command` is in this file rather than a `vc-dispatcher`
  ;; library.

  (import
    (scheme base)
    (scheme char)
    (only (guile) make-hash-table hash-ref hash-set! hash-remove!)
    (only (schemacs custom) define-custom)
    (only (schemacs files)
          expand-file-name locate-dominating-file
          locate-dominating-stop-dir-regexp file-relative-name
          insert-file-contents file-exists-p)
    (only (schemacs buffer) get-buffer-create get-buffer
          bufferp current-buffer default-directory)
    (only (schemacs editfns) buffer-string)
    (only (schemacs subr) split-string string-prefix-p with-temp-buffer)
    (only (schemacs search) string-match)
    (only (schemacs fns) mapcar identity sort)
    (only (schemacs process) process-file)
    (only (schemacs fileio) file-name-as-directory file-directory-p
          file-name-directory find-file-name-handler)
    (only (schemacs data) stringp))

  (export
   *vc-handled-backends* *vc-ignore-dir-regexp* *vc-directory-exclusion-list*
   vc-file-prop-obarray vc-file-getprop vc-file-setprop vc-file-clearprops
   vc-find-root vc-make-backend-sym
   register-vc-backend-function! register-vc-default-function!
   vc-find-backend-function vc-call-backend
   vc-registered vc-backend vc-responsible-backend
   vc-default-registered vc-default-responsible-p vc-default-ignore-completion-table
   vc--read-lines vc-do-command vc-dir)

  (begin

    (define-custom *vc-ignore-dir-regexp*
      locate-dominating-stop-dir-regexp
      "Regexp matching directory names that are not under VC's control.
The default regexp prevents fruitless and time-consuming attempts
to determine the VC status in directories in which filenames are
interpreted as hostnames."
      :type 'regexp :group 'vc)

    (define-custom *vc-handled-backends*
      '(RCS CVS SVN SCCS SRC Bzr Git Hg)
      "List of version control backends for which VC will be used.
Entries in this list will be tried in order to determine whether a
file is under that sort of version control.
Removing an entry from the list prevents VC from being activated
when visiting a file managed by that backend.
An empty list disables VC altogether."
      :type '(repeat symbol) :version "25.1" :group 'vc)

    (define-custom *vc-directory-exclusion-list*
      '("SCCS" "RCS" "CVS" "MCVS" ".src" ".svn" ".git" ".hg" ".bzr"
        "_MTN" "_darcs" "{arch}" ".repo" ".jj")
      "List of directory names to be ignored when walking directory trees."
      :type '(repeat string) :group 'vc :version "31.1")

    ;;----------------------------------------------------------------
    ;; Per-file properties (`vc-hooks.el`)
    ;;----------------------------------------------------------------

    (define vc-file-prop-obarray (make-hash-table))
    ;; ^ GNU Emacs's `vc-file-prop-obarray` (`vc-hooks.el:241`). A
    ;; hash table from expanded file name to an alist of properties.

    (define (vc-file-setprop file property value)
      "Set per-file VC PROPERTY for FILE to VALUE."
      (let* ((key (expand-file-name file))
             (al (hash-ref vc-file-prop-obarray key '()))
             (cell (assq property al)))
        (if cell
            (set-cdr! cell value)
            (hash-set! vc-file-prop-obarray key
                       (cons (cons property value) al)))
        value))

    (define (vc-file-getprop file property)
      "Get per-file VC PROPERTY for FILE."
      (let* ((al (hash-ref vc-file-prop-obarray
                           (expand-file-name file) '()))
             (cell (assq property al)))
        (and cell (cdr cell))))

    (define (vc-file-clearprops file)
      "Clear all VC properties of FILE."
      (hash-remove! vc-file-prop-obarray (expand-file-name file))
      #f)

    ;;----------------------------------------------------------------
    ;; Backend registry and dispatch
    ;;----------------------------------------------------------------

    (define %vc-backend-functions (make-hash-table))
    (define %vc-default-functions (make-hash-table))

    (define (register-vc-backend-function! backend function proc)
      "Register PROC as BACKEND's implementation of FUNCTION for `vc-call-backend`."
      (hash-set! %vc-backend-functions (cons backend function) proc)
      proc)

    (define (register-vc-default-function! function proc)
      "Register PROC as the default implementation of FUNCTION for `vc-call-backend`."
      (hash-set! %vc-default-functions function proc)
      proc)

    (define (vc-make-backend-sym backend sym)
      "Return BACKEND-specific version of VC symbol SYM."
      (string->symbol
       (string-append "vc-" (string-downcase (symbol->string backend))
                      "-" (symbol->string sym))))

    (define (vc-find-backend-function backend fun)
      "Return BACKEND-specific implementation of FUN, or the default one."
      (let ((direct (hash-ref %vc-backend-functions (cons backend fun) #f)))
        (or direct
            (let ((def (hash-ref %vc-default-functions fun #f)))
              (and def (cons def backend))))))

    (define (vc-call-backend backend function-name . args)
      "Call BACKEND's implementation of FUNCTION-NAME with arguments ARGS."
      (let ((f (vc-find-backend-function backend function-name)))
        (cond
         ((not f)
          (error "VC backend ~a does not support ~a"
                 backend function-name))
         ((pair? f)
          (apply (car f) (cdr f) args))
         (else (apply f args)))))

    (define (vc-find-root file witness)
      "Find the root of a checked out project."
      ;; Emacs binds `locate-dominating-stop-dir-regexp` to
      ;; `vc-ignore-dir-regexp` here; this tree's `locate-dominating-file`
      ;; reads the plain variable, and the two defaults are equal. A
      ;; customized `vc-ignore-dir-regexp` does not reach the walk - a
      ;; named departure of this partial port.
      (locate-dominating-file file witness))

    (define (vc-registered file)
      "Return non-nil if FILE is registered in a version control system.

This function performs the check each time it is called.  To rely
on the result of a previous call, use `vc-backend` instead.  If the
file was previously registered under a certain backend, then that
backend is tried first."
      (let ((dir (file-name-directory file)))
        (cond
         ((and dir (string-match (*vc-ignore-dir-regexp*) dir))
          #f)
         (else
          (let ((handler (find-file-name-handler file 'vc-registered)))
            (if handler
                (handler 'vc-registered file)
                (let ((backend (vc-file-getprop file 'vc-backend)))
                  (let ((backends (if (or (not backend)
                                          (null? backend)
                                          (eq? backend 'none))
                                      (*vc-handled-backends*)
                                      (cons backend (*vc-handled-backends*)))))
                    (let loop ((bs backends))
                      (cond
                       ((null? bs)
                        (vc-file-setprop file 'vc-backend 'none)
                        #f)
                       ((vc-call-backend (car bs) 'registered file)
                        (vc-file-setprop file 'vc-backend (car bs))
                        #t)
                       (else (loop (cdr bs)))))))))))))

    (define (vc-backend file-or-list)
      "Return the version control type of FILE-OR-LIST, nil if it's not registered.
If the argument is a list, the files must all have the same back end.

This function returns cached information.  To query the VCS regarding
whether FILE-OR-LIST is registered or unregistered, use `vc-registered`."
      (cond
       ((stringp file-or-list)
        (let ((property (vc-file-getprop file-or-list 'vc-backend)))
          ;; Note that internally, Emacs remembers unregistered files by
          ;; setting the property to `none'.
          (cond
           ((eq? property 'none) #f)
           (property property)
           ;; vc-registered sets the vc-backend property
           (else (and (vc-registered file-or-list)
                      (vc-file-getprop file-or-list 'vc-backend))))))
       ((pair? file-or-list)
        (vc-backend (car file-or-list)))
       (else #f)))

    (define (vc-default-registered _backend _file)
      "Check if FILE is registered in BACKEND using `vc-BACKEND-master-templates`."
      ;; The master-template variables and `vc-check-master-templates`
      ;; are not carried (the unported backends define them); nothing is
      ;; registered under a master template here.
      #f)

    (define (vc-responsible-backend file . rest)
      "Return the name of a backend system that is responsible for FILE.
If FILE is already registered, return the backend of FILE. Otherwise,
the first backend in `vc-handled-backends` that declares itself
responsible for FILE is returned."
      (let ((no-error (and (pair? rest) (car rest))))
        (or (and (not (file-directory-p file)) (vc-backend file))
            (let* ((file (expand-file-name file))
                   (dirs
                    (let loop ((bs (*vc-handled-backends*)) (acc '()))
                      (cond
                       ((null? bs) acc)
                       (else
                        (let ((dir (vc-call-backend (car bs) 'responsible-p file)))
                          (loop (cdr bs)
                                (if dir
                                    (cons (cons (car bs) (expand-file-name dir))
                                          acc)
                                    acc)))))))
                   (sorted
                    (sort dirs
                          (lambda (a b)
                            (< (string-length (cdr b))
                               (string-length (cdr a)))))))
              (and (pair? sorted) (caar sorted)))
            (unless no-error
              (error "No VC backend is responsible for ~a" file)))))

    (define (vc-default-responsible-p _backend _file)
      "Indicate whether BACKEND is responsible for FILE.
The default is to return nil always."
      #f)

    (define (vc--read-lines file)
      "Return a list of lines of FILE."
      (with-temp-buffer
        (insert-file-contents file)
        (split-string (buffer-string) "\n" #t)))

    (define (vc-default-ignore-completion-table backend file)
      "Return the list of ignored files under BACKEND."
      (let* ((ignore-file (vc-call-backend backend 'find-ignore-file file))
             (lines (and ignore-file (file-exists-p ignore-file)
                         (vc--read-lines ignore-file))))
        (let loop ((rest (or lines '())) (acc '()))
          (cond
           ((null? rest) (reverse acc))
           ((or (string-prefix-p "#" (car rest))
                (string-match "\\`[ \t\r\n]*\\'" (car rest)))
            (loop (cdr rest) acc))
           (else (loop (cdr rest) (cons (car rest) acc)))))))

    ;; `vc-do-command` is `vc-dispatcher.el`'s. Only the shape the
    ;; backend commands need is carried: run COMMAND in the current
    ;; directory, destination as `call-process` takes it, files made
    ;; relative.
    (define (vc-do-command destination okstatus command file-or-list . flags)
      "Execute an inferior command, notifying user and checking for errors."
      (let* ((dest (or destination "*vc*"))
             (dest-buffer (cond ((eq? dest #t) (current-buffer))
                                ((bufferp dest) dest)
                                ((string? dest)
                                 (or (get-buffer dest)
                                     (get-buffer-create dest)))
                                (else dest)))
             (files (if file-or-list
                        (mapcar (lambda (f)
                                  (file-relative-name
                                   (expand-file-name f)))
                                (if (pair? file-or-list) file-or-list
                                    (list file-or-list)))
                        '()))
             (args (append (mapcar (lambda (f) (if f f "")) flags)
                           files))
             (status (apply process-file command #f dest-buffer #f args)))
        (if (and (integer? status) (not (= status 0))
                 (not (eq? okstatus #t)))
            (error "VC command failed: ~a" command))
        status))

    (define (vc-dir dir)
      "Run VC-Dir in the current project's root."
      ;; `vc-dir.el` is not ported.
      (error "vc-dir is not ported"))

    (register-vc-default-function! 'registered vc-default-registered)
    (register-vc-default-function! 'responsible-p vc-default-responsible-p)
    (register-vc-default-function! 'ignore-completion-table
                                   vc-default-ignore-completion-table)

    ))
