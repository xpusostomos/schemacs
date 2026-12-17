(define-library (schemacs eshell esh-ext)
  ;; GNU Emacs's `lisp/eshell/esh-ext.el' in the file's order:
  ;; external commands - searching, explicit command syntax, script
  ;; interpreters and the `addpath` command.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;
  ;;   * Options are starred `define-custom' parameters; the hooks keep
  ;;     Emacs's unstarred names (`eshell-ext-load-hook',
  ;;     `eshell-alternate-command-hook').
  ;;   * `exec-suffixes' is `(schemacs files)''s `*exec-suffixes*'
  ;;     parameter, called once when the standard is built.
  ;;   * `eshell-explicit-command-char' is a Scheme character; strings
  ;;     are indexed with `string-ref' and compared with `char='.
  ;;   * `eshell-parse-command' (esh-cmd) is the seam
  ;;     `*eshell-parse-command-function*' until esh-cmd installs it;
  ;;     `eshell-invoke-batch-file` is Windows-only and unreachable.
  ;;   * The Windows defaults of `eshell-force-execution`,
  ;;     `eshell-windows-shell-file` and `eshell-interpreter-alist` are
  ;;     the POSIX constants `#f`/`#f`/`'()`.
  ;;   * `eshell-ext-initialize` adds to `eshell-named-command-hook` by
  ;;     symbol (the hook is registered by esh-cmd's `define-custom`
  ;;     when esh-cmd loads; esh-cmd requires esh-ext, so the hook is
  ;;     declared there and the form runs only at mode init).
  ;;   * `eshell-remote-command` binds `default-directory` with
  ;;     `call-with-buffer-local` (a buffer-local slot here, not a
  ;;     special variable), and `file-remote-p` is always nil in this
  ;;     tree so its remote branches are unreachable until TRAMP.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) catch throw while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros)
          when-e unless-e dolist)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core subr-x) string-join)
    (only (schemacs fns) concat)
    (only (schemacs data) functionp)
    (only (schemacs subr)
          flatten-tree add-hook run-hook-with-args-until-success
          string-prefix-p subst-char-in-string with-temp-buffer)
    (only (schemacs editfns) buffer-string)
    (only (schemacs buffer)
          current-buffer with-current-buffer call-with-buffer-local
          buffer-local-value set-buffer-local-value!
          default-directory)
    (only (schemacs search) string-match looking-at match-string)
    (only (schemacs fileio)
          expand-file-name file-exists-p file-executable-p file-readable-p
          file-regular-p file-directory-p file-name-directory
          file-name-absolute-p file-name-concat path-separator)
    (only (schemacs files)
          *exec-suffixes* file-name-quoted-p file-name-unquote
          insert-file-contents-literally)
    (only (schemacs diredc)
          file-attributes file-attribute-size)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs symbol-props) put)
    (only (schemacs eshell esh-util)
          eshell-under-windows-p eshell-get-path eshell-set-path
          eshell-stringify-list eshell-register-alias-function! eshell-alias-function-info)
    (only (schemacs eshell esh-io) eshell-printn)
    (only (schemacs eshell esh-arg) eshell-quote-argument)
    (only (schemacs eshell esh-opt) eshell-eval-using-options
          *eshell-external-command-function* *eshell-search-path-function*)
    (only (schemacs eshell esh-proc) eshell-gather-process-output))

  (export
   eshell-ext-load-hook
   *eshell-binary-suffixes*
   *eshell-force-execution*
   eshell-search-path
   *eshell-windows-shell-file*
   eshell-invoke-batch-file
   *eshell-interpreter-alist* eshell-interpreter-alist
   set!eshell-interpreter-alist
   eshell-alternate-command-hook
   *eshell-command-interpreter-max-length*
   *eshell-explicit-command-char*
   *eshell-explicit-remote-commands*
   eshell--local-prefix
   *eshell-parse-command-function*
   eshell-ext-initialize
   eshell-explicit-command--which eshell-explicit-command
   eshell-quoted-file-command--which eshell-quoted-file-command
   eshell-remote-command eshell-connection-local-command
   eshell-external-command--which eshell-external-command
   eshell/addpath
   eshell-script-interpreter
   eshell-find-interpreter)

  (begin

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (defgroup eshell-ext ()
      "External commands are invoked when operating system executables are
loaded into memory, thus beginning a new process."
      :tag "External commands"
      :group 'eshell)

    ;;----------------------------------------------------------------
    ;; User Variables
    ;;----------------------------------------------------------------

    (define-custom eshell-ext-load-hook '()
      "A hook that gets run when `eshell-ext' is loaded."
      :version "24.1"                    ; removed eshell-ext-initialize
      :type 'hook
      :group 'eshell-ext)

    (define-custom *eshell-binary-suffixes* (*exec-suffixes*)
      "A list of suffixes used when searching for executable files."
      :type '(repeat string)
      :group 'eshell-ext)

    (define-custom *eshell-force-execution* #f
      "If non-nil, try to execute files regardless of execute permissions.
This can be useful on systems like Windows, where the operating system
doesn't support the execution bit for shell scripts; or in cases where
you want to associate an interpreter with a particular kind of script
file, but the language won't let you but a `#!' interpreter line in
the file, and you don't want to make it executable since nothing else
but Eshell will be able to understand
`eshell-interpreter-alist'."
      :type 'boolean
      :group 'eshell-ext)

    (define (eshell-search-path name)
      "Search the environment path for NAME."
      (if (file-name-absolute-p name)
          name
          (let ((list (eshell-get-path))
                (suffixes #f)
                (n1 #f)
                (n2 #f)
                (file #f))
            (while (pair? list)
              (set! n1 (file-name-concat (car list) name))
              (set! suffixes (*eshell-binary-suffixes*))
              (while (pair? suffixes)
                (set! n2 (concat n1 (car suffixes)))
                (if (and (or (file-executable-p n2)
                             (and (%non-nil? (*eshell-force-execution*))
                                  (file-readable-p n2)))
                         (not (file-directory-p n2)))
                    (begin
                      (set! file n2)
                      (set! suffixes '())
                      (set! list '())))
                (if (pair? suffixes)
                    (set! suffixes (cdr suffixes))
                    #f))
              (if (pair? list)
                  (set! list (cdr list))
                  #f))
            file)))

    (define-custom *eshell-windows-shell-file* #f
      "The name of the shell command to use for DOS/Windows batch files.
This defaults to nil on non-Windows systems, where this variable is
wholly ignored."
      :type '(choice file (const nil))
      :group 'eshell-ext)

    ;; `eshell-parse-command' (esh-cmd) is installed through this seam.
    (define *eshell-parse-command-function*
      (make-parameter
       (lambda args
         (error "eshell-parse-command is not ported"))))

    (define (eshell-invoke-batch-file . args)
      "Invoke a .BAT or .CMD file on MS-DOS/MS-Windows systems."
      ;; since CMD.EXE can't handle forward slashes in the initial
      ;; argument...
      (set-car! args (subst-char-in-string #\/ #\\ (car args)))
      (throw 'eshell-replace-command
             ((*eshell-parse-command-function*)
              (eshell-quote-argument (*eshell-windows-shell-file*))
              (cons "/c" args))))

    (define-custom *eshell-interpreter-alist* '()
      "An alist defining interpreter substitutions.
Each member is a cons cell of the form:

  (MATCH . INTERPRETER)

MATCH should be a regexp, which is matched against the command
name, or a function of arity 2 receiving the COMMAND and its
ARGS (a list).  If either returns a non-nil value, then
INTERPRETER will be used for that command.

If INTERPRETER is a string, it will be called as the command name,
with the original command name passed as the first argument, with all
subsequent arguments following.  If INTERPRETER is a function, it will
be called with all of those arguments.  Note that interpreter
functions should throw `eshell-replace-command' with the alternate
command form, or they should return a value compatible with the
possible return values of `eshell-external-command', which see."
      :type '(repeat (cons (choice regexp (function :tag "Predicate"))
                           (choice string (function :tag "Interpreter"))))
      :group 'eshell-ext)

    (define-custom eshell-alternate-command-hook '()
      "A hook run whenever external command lookup fails.
If a functions wishes to provide an alternate command, they must throw
it using the tag `eshell-replace-command'.  This is done because the
substituted command need not be external at all, and therefore must be
passed up to a higher level for re-evaluation.

Or, if the function returns a filename, that filename will be invoked
with the current command arguments rather than the command specified
by the user on the command line."
      :type 'hook
      :group 'eshell-ext)

    (define (eshell-interpreter-alist . rest)
      ;; `setq-local eshell-interpreter-alist' in em-script.el makes the
      ;; option buffer-local; the parameter is the global default.
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-interpreter-alist
                            (*eshell-interpreter-alist*))))
    (define (set!eshell-interpreter-alist value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-interpreter-alist value)))

    (define-custom *eshell-command-interpreter-max-length* 256
      "The maximum length of any command interpreter string, plus args."
      :type 'integer
      :group 'eshell-ext)

    (define-custom *eshell-explicit-command-char* #\*
      "If this char occurs before a command name, call it externally.
That is, although `vi' may be an alias, `*vi' will always call the
external version."
      :type 'character
      :group 'eshell-ext)

    (define-custom *eshell-explicit-remote-commands* #t
      "If non-nil, support explicitly-remote commands.
These are commands with a full remote file name, such as
\"/ssh:host:whoami\".  If this is enabled, you can also explicitly run
commands on your local host by using the \"/local:\" prefix, like
\"/local:whoami\"."
      :type 'boolean
      :version "30.1"
      :group 'eshell-ext)

    ;;----------------------------------------------------------------
    ;; Functions
    ;;----------------------------------------------------------------

    (define eshell--local-prefix "/local:")

    (define (eshell-ext-initialize)     ;Called from `eshell-mode' via intern-soft!
      "Initialize the external command handling code."
      (add-hook 'eshell-named-command-hook
                eshell-quoted-file-command #f #t)
      (add-hook 'eshell-named-command-hook
                eshell-explicit-command #f #t))

    (define (eshell-explicit-command--which command)
      (if (and (> (string-length command) 1)
               (char=? (string-ref command 0)
                       (*eshell-explicit-command-char*)))
          (eshell-external-command--which (substring command 1))
          #f))

    (define (eshell-explicit-command command args)
      "If a command name begins with \"*\", always call it externally.
This bypasses all Lisp functions and aliases."
      (if (and (> (string-length command) 1)
               (char=? (string-ref command 0)
                       (*eshell-explicit-command-char*)))
          (let ((cmd (eshell-search-path (substring command 1))))
            (if cmd
                (or (eshell-external-command cmd args)
                    (error "~a: external command failed" cmd))
                (error "~a: external command not found"
                       (substring command 1))))
          #f))

    (put 'eshell-explicit-command 'eshell-which-function
         eshell-explicit-command--which)

    (define (eshell-quoted-file-command--which command)
      (if (file-name-quoted-p command)
          (eshell-external-command--which (file-name-unquote command))
          #f))

    (define (eshell-quoted-file-command command args)
      "If a command name begins with \"/:\", always call it externally.
Similar to `eshell-explicit-command', this bypasses all Lisp functions
and aliases, but it also ignores file name handlers."
      (if (file-name-quoted-p command)
          (eshell-external-command (file-name-unquote command) args)
          #f))

    (put 'eshell-quoted-file-command 'eshell-which-function
         eshell-quoted-file-command--which)

    (define (eshell-remote-command command args)
      "Insert output from a remote COMMAND, using ARGS.
A \"remote\" command in Eshell is something that executes on a different
machine.  If COMMAND is a remote file name, run it on the host for that
file; if COMMAND is a local file name, run it locally."
      (let* ((cwd-connection (file-remote-p (default-directory)))
             (command-connection (file-remote-p command))
             (dir (if (equal? cwd-connection command-connection)
                      (default-directory)
                      (or command-connection (expand-file-name "~"))))
             ;; Never use the remote connection here.  We don't want to
             ;; expand the local name!  Instead, we want it as the user
             ;; typed, so that if COMMAND is "/ssh:host:cat", we just get
             ;; "cat" as the result.
             (command-localname (or (file-remote-p command 'localname 'never)
                                    command)))
        (call-with-buffer-local 'default-directory dir
          (lambda ()
            (eshell-connection-local-command command-localname args)))))

    (define (eshell-connection-local-command command args)
      "Insert output from an external COMMAND, using ARGS.
This always runs COMMAND using the connection associated with the
current working directory."
      (set! args (eshell-stringify-list (flatten-tree args)))
      (let ((interp (eshell-find-interpreter
                     command
                     args
                     ;; `eshell-find-interpreter' does not work correctly
                     ;; for Tramp file name syntax.  But we don't need to
                     ;; know the interpreter in that case, therefore the
                     ;; check is suppressed.
                     (or (and (string? command) (file-remote-p command))
                         (file-remote-p (default-directory))))))
        (cl-assert interp)
        (if (functionp (car interp))
            (apply (car interp) (append (cdr interp) args))
            (eshell-gather-process-output
             (car interp) (append (cdr interp) args)))))

    (define (eshell-external-command--which command)
      (or (eshell-search-path command)
          (error "no ~a in (~a)" command
                 (string-join (eshell-get-path #t) path-separator))))

    (define (eshell-external-command command args)
      "Insert output from an external COMMAND, using ARGS."
      (cond
       ((and (%non-nil? (*eshell-explicit-remote-commands*))
             (file-remote-p command))
        (eshell-remote-command command args))
       ((and (%non-nil? (*eshell-explicit-remote-commands*))
             (string-prefix-p eshell--local-prefix command))
        (eshell-remote-command
         (substring command (string-length eshell--local-prefix)) args))
       (else
        (eshell-connection-local-command command args))))

    (define (eshell/addpath . args)
      "Add a set of paths to PATH."
      (eshell-eval-using-options
       "addpath" args
       '((#\b "begin" #f prepend "add to beginning of $PATH")
         (#\h "help" #f #f  "display this usage message")
         :usage "[-b] DIR...
Adds the given DIR to $PATH.")
       (let ((path (eshell-get-path #t)))
         (if (pair? args)
             (begin
               (set! path (if prepend
                              (append args path)
                              (append path args)))
               (eshell-set-path path)
               (string-join path path-separator))
             (dolist (dir path)
               (eshell-printn dir))))))

    (put 'eshell/addpath 'eshell-no-numeric-conversions #t)
    (put 'eshell/addpath 'eshell-filename-arguments #t)
    (eshell-register-alias-function! "addpath" eshell/addpath)

    (define (eshell-script-interpreter file)
      "Extract the script to run from FILE, if it has #!<interp> in it.
Return nil, or a list of the form:

  (INTERPRETER [ARGS] FILE)"
      (let ((maxlen (*eshell-command-interpreter-max-length*)))
        (if (and (file-readable-p file)
                 (file-regular-p file)
                 ;; If the file is zero bytes, it can't possibly have a
                 ;; shebang.
                 (> (file-attribute-size (file-attributes file)) 0))
            (with-temp-buffer
              (insert-file-contents-literally file #f 0 maxlen)
              (if (looking-at "#![ \t]*\\([^ \r\t\n]+\\)\\([ \t]+\\(.+\\)\\)?")
                  (if (match-string 3)
                      (list (match-string 1)
                            (match-string 3)
                            file)
                      (list (match-string 1)
                            file))
                  #f))
            #f)))

    (define (eshell-find-interpreter file args . rest)
      "Find the command interpreter with which to execute FILE.
If NO-EXAMINE-P is non-nil, FILE will not be inspected for a script
line of the form #!<interp>."
      (let ((no-examine-p (and (pair? rest) (car rest))))
        (let ((finterp
               (catch 'found
                 (lambda ()
                   (dolist (possible (eshell-interpreter-alist))
                     (cond
                      ((functionp (car possible))
                       (let ((fn (car possible)))
                         (if (fn file args)
                             (throw 'found (cdr possible))
                             #f)))
                      ((string? (car possible))
                       (if (string-match (car possible) file)
                           (throw 'found (cdr possible))
                           #f))
                      (else
                       (error "Invalid interpreter-alist test"))))
                   #f)
                 (lambda (key value) value))))
          (if finterp                         ; first check
              (list finterp file)
              (let ((fullname (if (file-name-directory file) file
                                  (eshell-search-path file)))
                    (suffixes (*eshell-binary-suffixes*)))
                (when (and (%non-nil? fullname)
                           (not (file-remote-p fullname))
                           (file-remote-p (default-directory)))
                  (set! fullname
                        (if (file-name-absolute-p fullname)
                            (concat (file-remote-p (default-directory))
                                    fullname)
                            (expand-file-name fullname
                                              (default-directory)))))
                (if (and (%non-nil? fullname)
                         (not (or (%non-nil? (*eshell-force-execution*))
                                  (file-executable-p fullname))))
                    (while (pair? suffixes)
                      (let ((try (concat fullname (car suffixes))))
                        (if (or (file-executable-p try)
                                (and (%non-nil? (*eshell-force-execution*))
                                     (file-readable-p try)))
                            (begin
                              (set! fullname try)
                              (set! suffixes '()))
                            (set! suffixes (cdr suffixes))))))
                (cond ((not (and (%non-nil? fullname)
                                 (file-exists-p fullname)))
                       (let ((name (or fullname file)))
                         (let ((alt (run-hook-with-args-until-success
                                     eshell-alternate-command-hook file)))
                           (if alt
                               (set! fullname alt)
                               (error "~a: command not found" name)))))
                      ((not (or (%non-nil? (*eshell-force-execution*))
                                (file-executable-p fullname)))
                       (error "~a: Permission denied" fullname)))
                (let ((interp #f))
                  (unless (%non-nil? no-examine-p)
                    (set! interp (eshell-script-interpreter fullname))
                    (if interp
                        (set! interp
                              (cons (car (eshell-find-interpreter
                                          (car interp) args #t))
                                    (cdr interp)))))
                  (or interp (list fullname))))))))

    ;; Install the seams `esh-opt' declares (its header names them).
    (*eshell-external-command-function* eshell-external-command)
    (*eshell-search-path-function* eshell-search-path)

))
