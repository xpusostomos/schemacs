(define-library (schemacs eshell em-script)
  ;; GNU Emacs's `lisp/eshell/em-script.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters; hooks keep
  ;;     Emacs's unstarred names.  `eshell-interpreter-alist' and
  ;;     `eshell-complex-commands' are buffer-local accessor pairs (the
  ;;     option parameters are their global defaults), matching the
  ;;     `setq-local' in `eshell-script-initialize'.
  ;;   * `eshell-princ-target' is an EIEIO class (the tree's stand-in for
  ;;     `cl-defstruct') and its methods are `cl-defmethod's on the esh-io
  ;;     generics.
  ;;   * `command-line-args-left' is not exposed by this tree's launcher;
  ;;     `eshell-batch-file' reads the parameter
  ;;     `*eshell-command-line-args-left*' (empty by default).
  ;;   * `eshell-source-file' is marked obsolete with `make-obsolete'.

  (import
    (scheme base)
    (only (scheme cxr) caddr)
    (only (guile) throw)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run) make-obsolete)
    (only (schemacs core syntax-macros) pop)
    (only (schemacs core eieio) defclass cl-defmethod oref)
    (only (schemacs subr) with-temp-buffer add-hook)
    (only (schemacs buffer) current-buffer)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs files) read-file-name)
    (only (schemacs fileio)
          expand-file-name file-regular-p file-readable-p
          file-name-nondirectory)
    (only (schemacs print) princ external-debugging-output)
    (only (schemacs symbol-props) put)
    (only (schemacs eshell esh-util)
          eshell-register-alias-function!)
    (only (schemacs eshell esh-io)
          eshell-generic-target <eshell-generic-target>
          eshell-output-object-to-target
          eshell-target-line-oriented-p eshell-close-target
          *eshell-virtual-targets*)
    (only (schemacs eshell esh-ext)
          eshell-interpreter-alist set!eshell-interpreter-alist)
    (only (schemacs eshell esh-cmd)
          eshell-do-eval eshell-parse-command
          eshell-complex-commands set!eshell-complex-commands)
    (only (schemacs eshell esh-mode)
          eshell-mode *eshell-non-interactive-p*
          *eshell-directory-name* eshell-after-initialize-hook)
    (only (schemacs eshell esh-module) *eshell-module-loading-messages*))

  (export
   eshell-script-load-hook *eshell-login-script* *eshell-rc-script*
   eshell-script-initialize eshell-run-startup-scripts
   eshell--source-file eshell-source-file eshell-execute-file
   eshell-princ-target eshell-princ-target-p
   eshell-princ-target--eieio-childp <eshell-princ-target>
   eshell-princ-target-create eshell-princ-target-printcharfun
   *eshell-command-line-args-left* eshell-batch-file
   eshell/source eshell/.)

  (begin

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (defgroup eshell-script ()
      "This module allows for the execution of files containing Eshell
commands, as a script file."
      :tag "Running script files."
      :group 'eshell-module)

    (define-custom eshell-script-load-hook '()
      "A list of functions to call when loading `eshell-script'."
      :version "24.1"
      :type 'hook
      :group 'eshell-script)

    (define-custom *eshell-login-script*
      (expand-file-name "login" (*eshell-directory-name*))
      "If non-nil, a file to invoke when starting up Eshell interactively.
This file should be a file containing Eshell commands, where comment
lines begin with `#'."
      :type 'file
      :group 'eshell-script)

    (define-custom *eshell-rc-script*
      (expand-file-name "profile" (*eshell-directory-name*))
      "If non-nil, a file to invoke whenever Eshell is started.
This includes when running `eshell-command'."
      :type 'file
      :group 'eshell-script)

    (define (eshell-script-initialize)  ;Called from `eshell-mode' via intern-soft!
      "Initialize the script parsing code."
      (set!eshell-interpreter-alist
       (cons (cons (lambda (file _args)
                     (and (file-regular-p file)
                          (string=? (file-name-nondirectory file)
                                    "eshell")))
                   'eshell/source)
             (eshell-interpreter-alist)))
      (set!eshell-complex-commands
       (append '("source" ".") (eshell-complex-commands)))
      ;; Run our startup scripts once this Eshell session has finished
      ;; initialization.
      (add-hook eshell-after-initialize-hook eshell-run-startup-scripts
                90 #t))

    (define (eshell-run-startup-scripts)
      "Run any necessary startup scripts for the current Eshell session."
      (when (and (not (*eshell-non-interactive-p*))
                 (*eshell-login-script*)
                 (file-readable-p (*eshell-login-script*)))
        (eshell-do-eval
         (list 'eshell-commands
               (eshell--source-file (*eshell-login-script*)))
         #t))
      (when (and (*eshell-rc-script*)
                 (file-readable-p (*eshell-rc-script*)))
        (eshell-do-eval
         (list 'eshell-commands
               (eshell--source-file (*eshell-rc-script*)))
         #t))
      #f)

    (define (eshell--source-file file . rest)
      "Return a Lisp form for executing the Eshell commands in FILE, passing ARGS.
If SUBCOMMAND-P is non-nil, execute this as a subcommand."
      (let* ((args (if (pair? rest) (car rest) #f))
             (subcommand-p (if (and (pair? rest) (pair? (cdr rest)))
                               (cadr rest)
                               #f))
             (cmd (eshell-parse-command (cons ':file file))))
        (when subcommand-p
          (set! cmd (list 'eshell-as-subcommand cmd)))
        (list 'let
              (list (list 'eshell-command-name (list 'quote file))
                    (list 'eshell-command-arguments (list 'quote args))
                    ;; Don't print subjob messages by default.  Otherwise, if
                    ;; this function was called as a subjob, then *all* commands
                    ;; in the script would print start/stop messages.
                    (list 'eshell-subjob-messages #f))
              cmd)))

    (define (eshell-source-file file . rest)
      "Execute a series of Eshell commands in FILE, passing ARGS.
Comments begin with `#'."
      (throw 'eshell-replace-command
             (eshell--source-file file
                                  (if (pair? rest) (car rest) #f)
                                  (if (and (pair? rest) (pair? (cdr rest)))
                                      (cadr rest)
                                      #f))))
    (make-obsolete 'eshell-source-file #f "30.1")

    ;;;;;###autoload
    (define-command (eshell-execute-file file . rest)
      "Execute a series of Eshell commands in FILE, passing ARGS.
If OUTPUT-TARGET is t (interactively, with the prefix argument), write
the command's standard output to the current buffer at point.  If nil,
don't write the output anywhere.  For any other value, output to that
Eshell target (see `eshell-get-target').

ERROR-TARGET is similar to OUTPUT-TARGET, except that it controls where
to write standard error, and a nil value means to write standard error
to the same place as standard output.  (To suppress standard error, you
can write to the Eshell virtual target \"/dev/null\".)

Comments begin with `#'."
      (interactive (list (read-file-name "Execute file: " #f #f #t)
                         #f
                         (if (current-prefix-arg) #t #f)))
      (let ((args (if (pair? rest) (car rest) #f))
            (output-target (if (and (pair? rest) (pair? (cdr rest)))
                               (cadr rest)
                               #f))
            (error-target (if (and (pair? rest) (pair? (cdr rest))
                                   (pair? (cddr rest)))
                              (caddr rest)
                              #f)))
        (parameterize ((*eshell-non-interactive-p* #t))
          (let ((stdout (if (eq? output-target #t)
                            (current-buffer)
                            output-target))
                (stderr (if (eq? error-target #t)
                            (current-buffer)
                            error-target)))
            (with-temp-buffer
              (eshell-mode)
              (eshell-do-eval
               (list 'eshell-with-handles
                     (list (list 'quote stdout) (list 'quote 'insert)
                           (list 'quote stderr) (list 'quote 'insert))
                     (list 'let
                           (list (list 'eshell-current-subjob-p))
                           (eshell--source-file file args)))
               #t))))))

    ;; `cl-defstruct' as an EIEIO class, as esh-io does for its targets.
    (defclass eshell-princ-target (eshell-generic-target)
      ((printcharfun :initarg :printcharfun :initform #f)))
    (set! eshell-princ-target-p eshell-princ-target--eieio-childp)

    (define (eshell-princ-target-create . rest)
      "Create an `eshell-princ-target' with optional PRINTCHARFUN."
      (eshell-princ-target
       ':printcharfun
       (if (pair? rest) (car rest) #f)))

    (define (eshell-princ-target-printcharfun target)
      (oref target printcharfun))

    (cl-defmethod eshell-output-object-to-target
      (object (target eshell-princ-target))
      "Output OBJECT to the `princ' function TARGET."
      (princ object (eshell-princ-target-printcharfun target)))

    (cl-defmethod eshell-target-line-oriented-p
      ((_target eshell-princ-target))
      "Return non-nil to indicate that the display is line-oriented."
      #t)

    (cl-defmethod eshell-close-target
      ((_target eshell-princ-target) _status)
      "Close the `princ' function TARGET."
      #f)

    (define *eshell-command-line-args-left* (make-parameter '()))
    ;; ^ The tree's launcher consumes the command line with SRFI 37 and
    ;; does not expose Emacs's `command-line-args-left'; this parameter
    ;; is the named replacement.

    ;;;;;###autoload
    (define (eshell-batch-file)
      "Execute an Eshell script as a batch script from the command line.
Inside your Eshell script file, you can add the following at the
top in order to make it into an executable script:

  #!/usr/bin/env -S emacs --batch -f eshell-batch-file"
      (let* ((left (*eshell-command-line-args-left*))
             (file (if (pair? left) (car left) #f))
             (args (if (pair? left) (cdr left) '())))
        (when (pair? left)
          (*eshell-command-line-args-left* (cdr left)))
        (parameterize ((*eshell-non-interactive-p* #t)
                       (*eshell-module-loading-messages* #f)
                       (*eshell-virtual-targets*
                        (append
                         (list (list "/dev/stdout"
                                     (eshell-princ-target-create) #f)
                               (list "/dev/stderr"
                                     (eshell-princ-target-create
                                      external-debugging-output)
                                     #f))
                         (*eshell-virtual-targets*))))
          (*eshell-command-line-args-left* '())
          (with-temp-buffer
            (eshell-mode)
            (eshell-do-eval
             (list 'eshell-with-handles
                   (list "/dev/stdout" (list 'quote 'append)
                         "/dev/stderr" (list 'quote 'append))
                   (list 'let
                         (list (list 'eshell-current-subjob-p))
                         (eshell--source-file file args)))
             #t)))))

    (define (eshell/source file . args)
      "Source a FILE in a subshell environment."
      (throw 'eshell-replace-command
             (eshell--source-file file args #t)))

    (put 'eshell/source 'eshell-no-numeric-conversions #t)

    (define (eshell/. file . args)
      "Source a FILE in the current environment."
      (throw 'eshell-replace-command
             (eshell--source-file file args)))

    (put 'eshell/. 'eshell-no-numeric-conversions #t)

    (eshell-register-alias-function! "source" eshell/source 'eshell-script)
    (eshell-register-alias-function! "." eshell/. 'eshell-script)))
