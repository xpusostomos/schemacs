(define-library (schemacs eshell esh-cmd)
  ;; GNU Emacs 32's `lisp/eshell/esh-cmd.el' in the file's order:
  ;; command parsing, rewriting, the iterative evaluator and invocation.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;
  ;;   * **The data forms are Scheme data evaluated by our own evaluator.**
  ;;     `eshell-do-eval` interprets the same small special-form set
  ;;     (`quote', `if', `and', `or', `let', `progn', `prog1', `setq',
  ;;     `while'/`eshell--wrapped-while', `unwind-protect', `catch',
  ;;     `condition-case', `eshell-condition-case', `iter-do') and
  ;;     applies function symbols resolved from this library's module.
  ;;     Emacs's runtime `macrop'/`macroexpand' does not exist for Scheme
  ;;     syntax, so the Eshell command-form macros are runtime expanders
  ;;     in a table (`eshell-register-macro!'), and ordinary user Lisp
  ;;     forms are Scheme expressions evaluated by `eshell--eval'.
  ;;   * Dynamic variables are parameters (`*...*') or buffer-local
  ;;     accessor pairs; generated forms keep Emacs's unstarred names,
  ;;     and the evaluator's variable registry maps those names to the
  ;;     owning binding (`eshell-register-eval-variable!').
  ;;   * There is no function obarray: `eshell/NAME' alias functions live
  ;;     in the registry `(schemacs eshell esh-util)' provides, and
  ;;     functions a generated form calls are registered with
  ;;     `eshell-register-eval-function!' when they are not imported here.
  ;;   * There is no Lisp obarray for symbol values either.  A global
  ;;     binding `setq`/`set` makes for an undeclared symbol lives in
  ;;     `(schemacs data)`'s global variable table (`set-default` /
  ;;     `default-boundp`), the tree's stand-in for Emacs's symbol value
  ;;     cell; registered evaluator variables take precedence.
  ;;   * `eshell-complex-commands' is declared in esh-worker (below this
  ;;     library) and re-exported here; `eshell-in-pipeline-p' comes
  ;;     from esh-proc and is re-exported.
  ;;   * `eshell-reset' (esh-mode) is called through
  ;;     `*eshell-reset-function*'.
  ;;   * `elisp-get-fnsym-args-string' has no counterpart; the arity
  ;;     complaint names the command without a usage line.
  ;;   * `eshell-commands-forbidden' is a record condition, as
  ;;     `eshell-pipe-broken' is.
  ;;   * `eshell-last-output-end' (esh-mode's) is not used in this
  ;;     library and is not declared.
  ;;   * Reader syntax in `eshell-parse-lisp-argument' is Scheme's
  ;;     (`read-from-string'), as `eval-expression' is.  Exception:
  ;;     leading `#'' is translated to Emacs's `(function ...)' form,
  ;;     because Eshell's symbol-redirection target (`ls > #'foo'') is
  ;;     written that way and Guile's reader reads `#'' as `syntax'.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (scheme eval)
    (only (guile) catch throw while gensym make-hash-table hashq-ref
          hashq-set! resolve-module module-variable variable-ref
          current-module parameter? syntax-case syntax quasisyntax
          unsyntax unsyntax-splicing datum->syntax syntax->datum
          caddr procedure-name variable-bound?)
    (only (ice-9 exceptions) exception-kind exception?)
    (only (schemacs custom) define-custom defgroup custom-variable-names)
    (only (schemacs core syntax-macros)
          when-e unless-e cond-e push pop dolist dotimes unwind-protect)
    (only (schemacs core byte-run)
          define-obsolete-function-alias make-obsolete make-obsolete-variable
          define-obsolete-variable-alias)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core seq) seq-keep seq-some seq-every-p)
    (only (schemacs core generator)
          iter-defun iter-yield iter-yield-from iter-next
          iter-end-of-sequence? iter-end-of-sequence-value)
    (only (schemacs data) functionp symbolp default-boundp set-default)
    (only (schemacs fns)
          concat mapcar mapcan mapc %length %substring nth nthcdr nreverse nconc
          symbol-name length> identity)
    (only (schemacs subr)
          run-hooks run-hook-with-args run-hook-with-args-until-success
          add-hook remove-hook copy-tree remove error-message-string
          string-prefix-p string-trim-left last delq ignore)
    (only (schemacs search) string-match string-match-p looking-at match-end)
    (only (schemacs editfns)
          insert insert-and-inherit buffer-substring-no-properties
          point point-min point-max goto-char point-marker format
          format-message message forward-line with-output-to-string
          char-after)
    (only (schemacs print) princ)
    (only (schemacs buffer)
          current-buffer with-current-buffer default-directory
          buffer-local-value set-buffer-local-value! local-variable-p
          kill-local-variable save-current-buffer)
    (only (schemacs lread) read-from-string)
    (only (schemacs minibuf) all-completions)
    (only (schemacs eval) run-hook-wrapped funcall)
    (only (schemacs command) quit-condition? command-record-named command-api)
    (only (schemacs symbol-props) get put)
    (only (schemacs help-fns) help-fns-function-description-header)
    (only (schemacs eshell esh-util)
          *eshell-handle-errors* *eshell-debug-command*
          eshell-condition-case eshell-debug-command
          eshell-debug-command-start eshell-always-debug-command
          eshell--region-p eshell-with-temp-command eshell-stringify
          eshell-convert eshell-convert-args eshell-get-path
          eshell-range-p eshell-range-begin eshell-range-end
          eshell--range-string-p eshell--string-to-range
          eshell-alias-function-info eshell-register-alias-function!
          eshell-pipe-broken?
          eshell-find-delimiter eshell-make-task-list eshell-task-active-p
          eshell-subgroups)
    (only (schemacs eshell esh-arg)
          eshell-parse-arguments eshell-parse-argument eshell-arg-delimiter
          eshell-operator eshell-splice-args eshell-concat
          eshell-prepare-splice eshell-parse-argument-hook
          *eshell-current-argument* *eshell-current-quoted*
          *eshell-term-as-value-function* *eshell-special-chars-outside-quoting*
          *eshell-special-chars-inside-quoting*)
    (only (schemacs eshell esh-io)
          *eshell-current-handles* *eshell-ensure-newline-p*
          *eshell-output-handle* *eshell-error-handle*
          *eshell-exit-success-p-function* *eshell-set-exit-info-function*
          *eshell-post-rewrite-command-function*
          eshell-post-rewrite-command-function
          set!eshell-post-rewrite-command-function
          eshell-create-handles eshell-duplicate-handles
          eshell-protect-handles eshell-close-handles
          eshell-set-output-handle eshell-copy-output-handle
          eshell-set-all-output-handles
          eshell-output-object eshell-print eshell-printn
          eshell-error eshell-errorn eshell-print-maybe-n
          eshell-error-maybe-n %eshell-symbol-target-value
          eshell-get-target)
    (only (schemacs eshell esh-proc)
          *eshell-subjob-messages* *eshell-current-subjob-p*
          *eshell-in-pipeline-p* *eshell-tail-process-function*
          *eshell-reset-function* eshell-supports-asynchronous-processes
          eshell-wait-for-processes eshell-kill-hook
          *eshell-reset-signals*)
    (only (schemacs eshell esh-ext)
          eshell-external-command eshell-external-command--which
          eshell-search-path)
    (only (schemacs eshell esh-worker)
          eshell-worker-p eshell-get-pipe
          eshell-complex-commands set!eshell-complex-commands
          *eshell-complex-commands*)
    (only (schemacs eshell esh-module)
          eshell-using-module)
    (only (schemacs pcomplete)
          pcomplete-actual-arg *pcomplete-stub* *pcomplete-index*
          pcomplete-last-completion-raw set!pcomplete-last-completion-raw
          *pcomplete-try-first-hook*))

  (export
   ;; options and hooks
   *eshell-prefer-lisp-functions* *eshell-lexical-binding*
   *eshell-lisp-regexp* *eshell-lisp-form-nil-is-failure*
   eshell-pre-command-hook eshell-post-command-hook
   eshell-prepare-command-hook eshell-named-command-hook
   eshell-pre-rewrite-command-hook eshell-rewrite-command-hook
   eshell-post-rewrite-command-hook eshell-cmd-load-hook
   *eshell-subcommand-bindings*
   eshell-subcommand-bindings set!eshell-subcommand-bindings
   *eshell-complex-commands* eshell-complex-commands
   set!eshell-complex-commands
   *eshell-post-rewrite-command-function*
   eshell-post-rewrite-command-function
   set!eshell-post-rewrite-command-function
   *eshell-in-pipeline-p*
   ;; state
   *eshell-foreground-command* eshell-foreground-command
   set!eshell-foreground-command
   *eshell-background-commands* eshell-background-commands
   set!eshell-background-commands
   *eshell-command-name* eshell-command-name set!eshell-command-name
   *eshell-command-arguments* eshell-command-arguments
   set!eshell-command-arguments
   *eshell-last-arguments* eshell-last-arguments
   set!eshell-last-arguments
   *eshell-last-command-name* eshell-last-command-name
   set!eshell-last-command-name
   *eshell-last-command-status* eshell-last-command-status
   set!eshell-last-command-status
   *eshell-last-command-result* eshell-last-command-result
   set!eshell-last-command-result
   *eshell-in-subcommand-p* *eshell-allow-commands*
   *eshell--command-body* *eshell--test-body* *eshell--local-vars*
   *eshell--cmd* *eshell-this-command-hook*
   eshell--command-body eshell--test-body eshell--local-vars
   eshell--cmd eshell-this-command-hook
   eshell-deferrable-commands
   eshell-commands-forbidden? make-eshell-commands-forbidden
   eshell-commands-forbidden-kind
   ;; registry and evaluator hooks for libraries above
   eshell-register-eval-function! eshell-register-eval-variable!
   eshell-register-macro!
   eshell-eval-variable-value eshell-eval-variable-set!
   eshell-eval-variable-bound?
   ;; functions
   eshell-interactive-process-p eshell-head-process eshell-tail-process
   eshell-cmd-initialize eshell-complete-lisp-symbols
   eshell-add-command eshell-remove-command eshell-commands-for-process
   eshell-parse-command eshell-term-as-value eshell-debug-show-parsed-args
   eshell-no-command-conversion eshell-subcommand-arg-values
   eshell-rewrite-sexp-command eshell-rewrite-initial-subcommand
   eshell-rewrite-named-command eshell-invokify-arg
   eshell-for-iterate eshell-rewrite-for-command
   eshell-structure-basic-command eshell-silence-test-command
   eshell-rewrite-while-command eshell-rewrite-if-command
   eshell-set-exit-info eshell-exit-success-p eshell-parse-pipeline
   eshell-parse-subcommand-argument eshell-parse-lisp-argument
   eshell-split-commands eshell-separate-commands
   eshell--find-subcommands eshell--invoke-command-directly-p
   eshell-invoke-directly-p eshell-eval-argument eshell-eval-command
   eshell-resume-command eshell-resume-eval eshell--eval eshell-do-eval
   eshell/which eshell-named-command eshell-find-alias-function
   eshell--find-plain-lisp-command eshell-plain-command--which
   eshell-plain-command eshell-exec-lisp eshell-apply* eshell-funcall*
   eshell-eval* eshell-apply eshell-funcall eshell-eval eshell-applyn
   eshell-funcalln eshell-evaln eshell/funcall eshell-lisp-command)

  (begin

    ;;----------------------------------------------------------------
    ;; Small helpers
    ;;----------------------------------------------------------------

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (define (%nil? x)
      (or (not x) (null? x)))

    (define (%car x) (and (pair? x) (car x)))
    (define (%cdr x) (and (pair? x) (cdr x)))
    (define (%cadr x) (and (pair? x) (pair? (cdr x)) (cadr x)))
    (define (%caddr x)
      (and (pair? x) (pair? (cdr x)) (pair? (cddr x)) (caddr x)))
    (define (%cddr x) (and (pair? x) (pair? (cdr x)) (cddr x)))
    (define (%caar x)
      (and (pair? x) (pair? (car x)) (caar x)))
    (define (%caadr x)
      (and (pair? x) (pair? (cdr x)) (%car (cadr x))))
    (define (%cdar x)
      (and (pair? x) (pair? (car x)) (cdar x)))
    (define (%listp x)
      (or (not x) (null? x) (pair? x)))
    (define (%length x)
      (if (or (not x) (null? x)) 0 (length x)))
    (define (%nth n lst)
      (let loop ((i n) (l lst))
        (cond ((or (not l) (null? l)) #f)
              ((= i 0) (car l))
              (else (loop (- i 1) (cdr l))))))

    (define %eshell-ignore-proc (lambda () #f))

    ;;----------------------------------------------------------------
    ;; Options and hooks
    ;;----------------------------------------------------------------

    (defgroup eshell-cmd ()
      "Executing an Eshell command is as simple as typing it in and \
pressing \\<eshell-mode-map>\\[eshell-send-input].
There are several different kinds of commands, however."
      :tag "Command invocation"
      :group 'eshell)

    (define-custom *eshell-prefer-lisp-functions* #f
      "If non-nil, prefer Lisp functions to external commands."
      :type 'boolean :group 'eshell-cmd)

    (define-custom *eshell-lexical-binding* #t
      "If non-nil, use lexical binding when evaluating Eshell forms."
      :type 'boolean :group 'eshell-cmd)

    (define-custom *eshell-lisp-regexp* "\\([(`]\\|#'\\)"
      "A regexp which, if matched at beginning of an argument, means Lisp.
Such arguments will be passed to `read', and then evaluated."
      :type 'regexp :group 'eshell-cmd)

    (define-custom *eshell-lisp-form-nil-is-failure* #t
      "If non-nil, Lisp forms like (COMMAND ARGS) treat a nil result as failure."
      :type 'boolean :group 'eshell-cmd)

    (define-custom eshell-pre-command-hook '()
      "A hook run before each interactive command is invoked."
      :type 'hook :group 'eshell-cmd)

    (define-custom eshell-post-command-hook '()
      "A hook run after each interactive command is invoked."
      :type 'hook :group 'eshell-cmd)

    (define-custom eshell-prepare-command-hook '()
      "A set of functions called to prepare a named command.
The command name and its argument are in `eshell-last-command-name'
and `eshell-last-arguments'.  The functions on this hook can change
the value of these symbols if necessary.

To prevent a command from executing at all, set
`eshell-last-command-name' to nil."
      :type 'hook :group 'eshell-cmd)

    (define-custom eshell-named-command-hook '()
      "A set of functions called before a named command is invoked.
Each function will be passed the command name and arguments that were
passed to `eshell-named-command'.

If any of the functions returns a non-nil value, the named command
will not be invoked, and that value will be returned from
`eshell-named-command'.

In order to substitute an alternate command form for execution, the
hook function should throw it using the tag `eshell-replace-command'.
For example:

  (add-hook \\='eshell-named-command-hook #\\='subst-with-cd)
  (defun subst-with-cd (command args)
    (throw \\='eshell-replace-command
           (eshell-parse-command \"cd\" args)))

Although useless, the above code will cause any non-glob, non-Lisp
command (i.e., `ls' as opposed to `*ls' or `(ls)') to be replaced by a
call to `cd' using the arguments that were passed to the function.

When adding a function to this hook, you should also set the property
`eshell-which-function' for the function.  This property should hold a
function that takes a single COMMAND argument and returns a string
describing where Eshell will find the function."
      :type 'hook :group 'eshell-cmd)

    (define-custom eshell-pre-rewrite-command-hook '()
      "A hook run before command rewriting begins.
The terms of the command to be rewritten is passed as arguments, and
may be modified in place.  Any return value is ignored."
      :type 'hook :group 'eshell-cmd)

    (define-custom eshell-rewrite-command-hook '()
      "A set of functions used to rewrite the command argument.
Once parsing of a command line is completed, the next step is to
rewrite the initial argument into something runnable.

A module may wish to associate special behavior with certain argument
syntaxes at the beginning of a command line.  They are welcome to do
so by adding a function to this hook.  The first function to return a
substitute command form is the one used.  Each function is passed the
command's full argument list, which is a list of sexps (typically
forms or strings)."
      :type 'hook :group 'eshell-cmd)

    (define-custom eshell-post-rewrite-command-hook '()
      "A hook run after command rewriting is finished.
Each function is passed the symbol containing the rewritten command,
which may be modified directly.  Any return value is ignored."
      :type 'hook :group 'eshell-cmd)
    (make-obsolete-variable 'eshell-post-rewrite-command-hook
                            'eshell-post-rewrite-command-function "24.4")

    (define-custom eshell-cmd-load-hook '()
      "A hook that gets run when `eshell-cmd' is loaded."
      :version "24.1" :type 'hook :group 'eshell-cmd)

    (define-custom *eshell-subcommand-bindings*
      '((eshell-in-subcommand-p #t)
        (eshell-in-pipeline-p #f)
        (default-directory default-directory))
      "A list of `let' bindings for subcommand environments."
      :version "29.1" :type 'sexp :risky #t :group 'eshell-cmd)

    (define (eshell-subcommand-bindings . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-subcommand-bindings
                            (*eshell-subcommand-bindings*))))
    (define (set!eshell-subcommand-bindings value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-subcommand-bindings value)))

    ;;----------------------------------------------------------------
    ;; Internal variables (buffer-local state as accessor pairs, the
    ;; dynamic ones as parameters)
    ;;----------------------------------------------------------------

    (define *eshell-foreground-command* (make-parameter #f))
    (define (eshell-foreground-command . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-foreground-command
                            (*eshell-foreground-command*))))
    (define (set!eshell-foreground-command value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-foreground-command value)))

    (define *eshell-background-commands* (make-parameter '()))
    (define (eshell-background-commands . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-background-commands
                            (*eshell-background-commands*))))
    (define (set!eshell-background-commands value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-background-commands value)))

    (define *eshell-command-name* (make-parameter #f))
    (define (eshell-command-name . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-command-name
                            (*eshell-command-name*))))
    (define (set!eshell-command-name value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-command-name value)))

    (define *eshell-command-arguments* (make-parameter #f))
    (define (eshell-command-arguments . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-command-arguments
                            (*eshell-command-arguments*))))
    (define (set!eshell-command-arguments value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-command-arguments value)))

    (define *eshell-last-arguments* (make-parameter #f))
    (define (eshell-last-arguments . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-last-arguments
                            (*eshell-last-arguments*))))
    (define (set!eshell-last-arguments value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-last-arguments value)))

    (define *eshell-last-command-name* (make-parameter #f))
    (define (eshell-last-command-name . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-last-command-name
                            (*eshell-last-command-name*))))
    (define (set!eshell-last-command-name value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-last-command-name value)))

    (define *eshell-last-command-status* (make-parameter 0))
    (define (eshell-last-command-status . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-last-command-status
                            (*eshell-last-command-status*))))
    (define (set!eshell-last-command-status value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-last-command-status value)))

    (define *eshell-last-command-result* (make-parameter #f))
    (define (eshell-last-command-result . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-last-command-result
                            (*eshell-last-command-result*))))
    (define (set!eshell-last-command-result value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-last-command-result value)))

    (define *eshell-in-subcommand-p* (make-parameter #f))
    (define *eshell-allow-commands* (make-parameter #t))
    (define *eshell--command-body* (make-parameter #f))
    (define *eshell--test-body* (make-parameter #f))
    (define *eshell--local-vars* (make-parameter #f))
    (define *eshell--cmd* (make-parameter #f))
    (define *eshell-this-command-hook* (make-parameter #f))

    (define eshell-deferrable-commands '(eshell-deferrable))

    (define-record-type <eshell-commands-forbidden>
      (make-eshell-commands-forbidden kind)
      eshell-commands-forbidden?
      (kind eshell-commands-forbidden-kind))

    (define (eshell-interactive-process-p)
      "Return non-nil if there is a currently running command process."
      (eshell-foreground-command))

    (define (eshell-head-process)
      "Return the currently running process at the head of any pipeline.
This only returns external (non-Lisp) processes."
      (%caadr (eshell-foreground-command)))

    (define (eshell-tail-process)
      "Return the currently running process at the tail of any pipeline.
This only returns external (non-Lisp) processes."
      (%car (last (%cadr (eshell-foreground-command)))))

    (define-obsolete-function-alias eshell-interactive-process
      eshell-tail-process "29.1")

    (define (eshell-cmd-initialize)     ;Called from `eshell-mode' via intern-soft!
      "Initialize the Eshell command processing module."
      (set!eshell-foreground-command #f)
      (set!eshell-background-commands #f)
      (set!eshell-command-name #f)
      (set!eshell-command-arguments #f)
      (set!eshell-last-arguments #f)
      (set!eshell-last-command-name #f)

      (add-hook eshell-kill-hook eshell-resume-command #f #t)
      (add-hook eshell-parse-argument-hook
                eshell-parse-subcommand-argument #f #t)
      (add-hook eshell-parse-argument-hook
                eshell-parse-lisp-argument #f #t)

      (when (eshell-using-module 'eshell-cmpl)
        (add-hook *pcomplete-try-first-hook*
                  eshell-complete-lisp-symbols #f #t)))

    (define (eshell-complete-lisp-symbols)
      "If there is a Lisp symbol, complete it."
      (let ((arg (pcomplete-actual-arg)))
        (when (string-match (concat "\\`" (*eshell-lisp-regexp*)) arg)
          (*pcomplete-stub* (substring arg (match-end 0)))
          (set!pcomplete-last-completion-raw #t)
          (throw 'pcomplete-completions
                 ;; No obarray in this tree: complete over the custom
                 ;; variables' names, the only bound symbols registry
                 ;; there is (named departure).
                 (all-completions (*pcomplete-stub*)
                                  (map symbol->string
                                       (custom-variable-names)))))))

    ;; Current command management

    (define (eshell-add-command form . rest)
      "Add a command FORM to our list of known commands and return the new entry.
If non-nil, BACKGROUND indicates that this is a command running
in the background.  The result is a command entry in the
form (BACKGROUND FORM PROCESSES), where PROCESSES is initially
nil."
      (let ((background (if (pair? rest) (car rest) #f)))
        (cons (if background 'background #f)
              (if background
                  (let ((new (list form '())))
                    (set!eshell-background-commands
                     (cons new (or (eshell-background-commands) '())))
                    new)
                  (begin
                    (cl-assert (%nil? (eshell-foreground-command)))
                    (set!eshell-foreground-command (list form '())))))))

    (define (eshell-remove-command command)
      "Remove COMMAND from our list of known commands.
COMMAND should be a list of the form (BACKGROUND FORM PROCESSES),
as returned by `eshell-add-command' (which see)."
      (let ((background (car command))
            (entry (cdr command)))
        (if background
            (set!eshell-background-commands
             (delq entry (eshell-background-commands)))
            (begin
              (cl-assert (eq? (eshell-foreground-command) entry))
              (set!eshell-foreground-command #f)))))

    (define (eshell-commands-for-process process)
      "Return all commands associated with a PROCESS.
Each element will have the form (BACKGROUND FORM PROCESSES), as
returned by `eshell-add-command' (which see).

Usually, there should only be one element in this list, but it's
theoretically possible to have more than one associated command
for a given process."
      (nconc (if (memq process (or (%cadr (eshell-foreground-command)) '()))
                 (list (cons #f (eshell-foreground-command)))
                 '())
             (seq-keep (lambda (cmd)
                         (if (memq process (or (%cadr cmd) '()))
                             (cons 'background cmd)
                             #f))
                       (or (eshell-background-commands) '()))))

    ;;----------------------------------------------------------------
    ;; Command parsing
    ;;----------------------------------------------------------------

    (define (eshell-parse-command command . rest)
      "Parse the COMMAND, adding ARGS if given.
COMMAND can be a string, a cons cell (START . END) demarcating a
buffer region, or (:file . FILENAME) to parse the contents of
FILENAME.

TOPLEVEL, if non-nil, means that the outermost command (the
user's input command) is being parsed, and that pre and post
command hooks should be run before and after the command."
      (let* ((args (if (pair? rest) (car rest) #f))
             (toplevel (if (and (pair? rest) (pair? (cdr rest)))
                           (cadr rest) #f))
             (terms
              (append
               (if (eshell--region-p command)
                   (eshell-parse-arguments (car command) (cdr command))
                   (eshell-with-temp-command command
                     (goto-char (point-max))
                     (eshell-parse-arguments (point-min) (point-max))))
               args))
             ;; Split up our commands in reverse order.
             (split (eshell-split-commands terms "[&;]" #t #t))
             (sub-chains (car split))
             (sep-terms (cdr split))
             ;; The last command (first in our reversed list) is implicitly
             ;; terminated by ";".
             (sep-terms (cons ";" sep-terms))
             (commands
              (nreverse
               (mapcan
                (lambda (cmd)
                  (let ((sep (if (pair? sep-terms)
                                 (let ((s (car sep-terms)))
                                   (set! sep-terms (cdr sep-terms))
                                   s)
                                 #f)))
                    (if (null? cmd)
                        (if (equal? sep "&")
                            (error "Empty command before `&'")
                            '())
                        (begin
                          (set! cmd (eshell-parse-pipeline cmd))
                          (unless (%non-nil? (*eshell-in-pipeline-p*))
                            (set! cmd (list 'eshell-do-command cmd)))
                          ;; Copy I/O handles so each full statement can
                          ;; manipulate them if they like.
                          (set! cmd (list 'eshell-with-copied-handles cmd))
                          (when (equal? sep "&")
                            (set! cmd (list 'eshell-do-subjob cmd)))
                          (list cmd)))))
                sub-chains))))
        (if (%non-nil? toplevel)
            (list 'eshell-commands
                  (list 'progn
                        (list 'run-hooks (list 'quote 'eshell-pre-command-hook))
                        (list 'unwind-protect
                              (cons 'progn commands)
                              (list 'run-hooks
                                    (list 'quote
                                          'eshell-post-command-hook)))))
            (cond ((null? commands) #f)
                  ((null? (cdr commands)) (car commands))
                  (else (cons 'progn commands))))))

    (define (eshell-debug-show-parsed-args terms)
      "Display parsed arguments in the debug buffer."
      (eshell-debug-command 'form
        "parsed arguments\n\n%s" (eshell-stringify terms))
      #f)

    (define (eshell-no-command-conversion terms)
      "Don't convert the command argument."
      (when (and (%listp (car terms))
                 (eq? (%caar terms) 'eshell-convert))
        (set-car! terms (%cadr (car terms))))
      #f)

    (define (eshell-subcommand-arg-values terms)
      "Convert subcommand arguments {x} to ${x}, in order to take their values."
      ;; (declare (obsolete nil "31.1"))
      (set! terms (cdr terms))              ; skip command argument
      (while (pair? terms)
        (if (and (%listp (car terms))
                 (eq? (%caar terms) 'eshell-as-subcommand))
            (set-car! terms
                      (list 'eshell-convert
                            (list 'eshell-command-to-value (car terms)))))
        (set! terms (cdr terms))))

    (define (eshell-rewrite-sexp-command terms)
      "Rewrite a sexp in initial position, such as `(+ 1 2)'."
      ;; this occurs when a Lisp expression is in first position
      (if (and (%listp (car terms))
               (eq? (%caar terms) 'eshell-lisp-command))
          (car terms)
          #f))

    (define (eshell-rewrite-initial-subcommand terms)
      "Rewrite a subcommand in initial position, such as `{+ 1 2}'."
      (if (and (%listp (car terms))
               (eq? (%caar terms) 'eshell-as-subcommand))
          (car terms)
          #f))

    (define (eshell-rewrite-named-command terms)
      "If no other rewriting rule transforms TERMS, assume a named command."
      (when-e (%non-nil? terms)
        (set! terms
              (cons (car terms)
                    ;; Convert arguments to take their values.
                    (mapcar eshell-term-as-value (cdr terms))))
        (let* ((sym (if (%non-nil? (*eshell-in-pipeline-p*))
                        'eshell-named-command*
                        'eshell-named-command))
               (grouped-terms (eshell-prepare-splice terms)))
          (cond
           (grouped-terms
            (list 'let
                  (list (list 'new-terms
                              (cons 'append grouped-terms)))
                  (list sym (list 'car 'new-terms)
                        (list 'cdr 'new-terms))))
           ;; If no terms are spliced, use a simpler command form.
           ((%non-nil? (cdr terms))
            (list sym (car terms) (cons 'list (cdr terms))))
           (else
            (list sym (car terms)))))))

    (define (eshell-invokify-arg arg . rest)
      "Change ARG so it can be invoked from a structured command.

SHARE-OUTPUT, if non-nil, means this invocation should share the
current output stream, which is separately redirectable.  SILENT
means the user and/or any redirections shouldn't see any output
from this command.  If both SHARE-OUTPUT and SILENT are non-nil,
the second is ignored."
      ;; (declare (obsolete nil "31.1"))
      (let ((share-output (if (pair? rest) (car rest) #f))
            (silent (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f)))
        (if (and (%listp arg)
                 (eq? (car arg) 'eshell-convert)
                 (pair? (cadr arg))
                 (eq? (car (%cadr arg)) 'eshell-command-to-value))
            (if (%non-nil? share-output)
                (%cadr (%cadr arg))
                (list 'eshell-commands (%cadr (%cadr arg)) silent))
            arg)))

    (iter-defun eshell-for-iterate args
      "Iterate over the elements of each sequence in ARGS.
If ARGS is not a sequence, treat it as a list of one element."
      (dolist (arg args)
        (when (eshell--range-string-p arg)
          (set! arg (eshell--string-to-range arg)))
        (cond
         ((eshell-range-p arg)
          (let ((i (eshell-range-begin arg))
                (end (eshell-range-end arg)))
            ;; NOTE: We could support unbounded ranges here, but those
            ;; aren't very easy to use in Eshell yet.  (We'd need something
            ;; like the "break" statement for "for" loops.)
            (cl-assert (and i end))
            (while (< i end)
              (iter-yield i)
              (set! i (+ i 1)))))
         ((string? arg)
          (iter-yield arg))
         ((or (pair? arg) (null? arg))
          (dolist (i arg) (iter-yield i)))
         ((vector? arg)
          (let ((n (vector-length arg)))
            (let loop ((i 0))
              (when (< i n)
                (iter-yield (vector-ref arg i))
                (loop (+ i 1))))))
         (else
          (iter-yield arg)))))

    (define (eshell-rewrite-for-command terms)
      "Rewrite a `for' command into its equivalent Eshell command form.
Because the implementation of `for' relies upon conditional evaluation
of its argument (i.e., use of a Lisp special form), it must be
implemented via rewriting, rather than as a function."
      (if (and (equal? (car terms) "for")
               (equal? (%nth 2 terms) "in"))
          (let ((iter-symbol (string->symbol (%nth 1 terms)))
                (body (car (last terms))))
            ;; (setcdr (last terms 2) nil) in Elisp trims TERMS after the
            ;; "in" and its values?  It removes the final two cells;
            ;; reproduce by taking the list through the element before
            ;; the last body and the two elements `in'...'?'.
            (let* ((trimmed (let loop ((l terms) (acc '()))
                              (if (or (null? l) (null? (cdr l)))
                                  (reverse acc)
                                  (loop (cdr l) (cons (car l) acc)))))
                   (iterable (mapcar eshell-term-as-value (cdr (cddr trimmed)))))
              (list 'let
                    (list (list 'eshell--local-vars
                                (list 'cons (list 'quote iter-symbol)
                                      'eshell--local-vars)))
                    (list 'iter-do
                          (list iter-symbol
                                (cons 'eshell-for-iterate iterable))
                          body))))
          #f))

    (define (eshell-structure-basic-command func names keyword test . body)
      "With TERMS, KEYWORD, and two NAMES, structure a basic command.
The first of NAMES should be the positive form, and the second the
negative.  It's not likely that users should ever need to call this
function."
      ;; (declare (obsolete nil "31.1"))
      (unless (%non-nil? test)
        (error "Missing test for `%s' command" keyword))
      ;; If the test form is a subcommand, wrap it in `eshell-commands' to
      ;; silence the output.
      (when (memq (%car test) '(eshell-as-subcommand eshell-lisp-command))
        (set! test (list 'eshell-commands test #t)))
      ;; If the test form begins with `eshell-convert' or
      ;; `eshell-escape-arg', it means something data-wise will be
      ;; returned, and we should let that determine the truth of the
      ;; statement.
      (unless (memq (%car test) '(eshell-convert eshell-escape-arg))
        (set! test
              (list 'progn (list 'eshell-deferrable test)
                    (list 'eshell-exit-success-p))))
      ;; should we reverse the sense of the test?  This depends
      ;; on the `names' parameter.  If it's the symbol nil, yes.
      ;; Otherwise, it can be a pair of strings; if the keyword
      ;; we're using matches the second member of that pair (a
      ;; list), we should reverse it.
      (if (or (%nil? names)
              (and (%listp names)
                   (string=? keyword (%cadr names))))
          (set! test (list 'not test)))
      (cons func (cons test body)))

    (define (eshell-silence-test-command terms)
      "If TERMS is a subcommand, wrap it in `eshell-commands' to silence output."
      (if (memq (%car terms) '(eshell-as-subcommand eshell-lisp-command))
          (list 'eshell-command-success (list 'eshell-commands terms #t))
          terms))

    (define (eshell-rewrite-while-command terms)
      "Rewrite a `while' command into its equivalent Eshell command form.
Because the implementation of `while' relies upon conditional
evaluation of its argument (i.e., use of a Lisp special form), it
must be implemented via rewriting, rather than as a function."
      (when-e (and (string? (car terms))
                   (member (car terms) '("while" "until")))
        (unless (%cadr terms)
          (error "Missing test for `while' command"))
        (let ((condition (eshell-silence-test-command (%cadr terms))))
          (unless (string=? (car terms) "while")
            (set! condition (list 'not condition)))
          (list 'while condition (%caddr terms))))
      )

    (define (eshell-rewrite-if-command terms)
      "Rewrite an `if' command into its equivalent Eshell command form.
Because the implementation of `if' relies upon conditional
evaluation of its argument (i.e., use of a Lisp special form), it
must be implemented via rewriting, rather than as a function."
      (when-e (and (string? (car terms))
                   (member (car terms) '("if" "unless")))
        (unless (%cadr terms)
          (error "Missing test for `while' command"))
        (let ((condition (eshell-silence-test-command (%cadr terms)))
              (then (%caddr terms))
              (else (if (equal? (%nth 3 terms) "else")
                        ;; If there's an "else" keyword, allow chaining
                        ;; together multiple "if" forms...
                        (or (eshell-rewrite-if-command (nthcdr 4 terms))
                            (%nth 4 terms))
                        ;; ... otherwise, only allow a single "else" block
                        ;; (without the keyword) as before for compatibility.
                        (%nth 3 terms))))
          (unless (string=? (car terms) "if")
            (set! condition (list 'not condition)))
          (list 'if condition then else)))
      )

    (define (eshell-set-exit-info status . rest)
      "Set the exit status and result for the last command.
STATUS is the process exit code (zero, if the command completed
successfully).  RESULT is the value of the last command."
      (let ((result (if (pair? rest) (car rest) #f)))
        (when status
          (set!eshell-last-command-status status))
        (set!eshell-last-command-result result)))

    (define (eshell-exit-success-p)
      "Return non-nil if the last command was successful.
This means an exit code of 0."
      (= (eshell-last-command-status) 0))

    (define (eshell-parse-pipeline terms)
      "Parse a pipeline from TERMS, return the appropriate Lisp forms."
      (let* ((split (eshell-split-commands terms "\\(&&\\|||\\)" #f #t))
             (bigpieces (car split))
             (sep-terms (cdr split))
             (results '())
             (final #f))
        (dolist (subterms bigpieces)
          (let ((pieces (eshell-split-commands subterms "|")))
            (let loop ((p pieces))
              (when (pair? p)
                (let ((cmd (car p)))
                  (run-hook-with-args eshell-pre-rewrite-command-hook cmd)
                  (set! cmd (run-hook-with-args-until-success
                             eshell-rewrite-command-hook cmd))
                  (parameterize ((*eshell--cmd* cmd))
                    (run-hook-with-args eshell-post-rewrite-command-hook
                                        'eshell--cmd)
                    (set! cmd (*eshell--cmd*)))
                  (set! cmd ((eshell-post-rewrite-command-function) cmd))
                  (set-car! p cmd))
                (loop (cdr p))))
            (push (if (<= (%length pieces) 1)
                      (car pieces)
                      (begin
                        (cl-assert (not (%non-nil? (*eshell-in-pipeline-p*))))
                        (list 'eshell-execute-pipeline
                              (list 'quote pieces))))
                  results)))
        ;; `results' might be empty; this happens in the case of
        ;; multi-line input
        (set! final (car results))
        (set! results (cdr results))
        (set! sep-terms (nreverse sep-terms))
        (while (pair? results)
          (cl-assert (car sep-terms))
          (let ((sep (car sep-terms)))
            (set! sep-terms (cdr sep-terms))
            (let ((r (car results)))
              (set! results (cdr results))
              (set! final
                    (list (if (string=? sep "&&") 'and 'or)
                          (list 'eshell-command-success
                                (list 'eshell-deferrable r))
                          final)))))
        final))

    (define (eshell-parse-subcommand-argument)
      "Parse a subcommand argument of the form `{command}'."
      (if (and (not (%non-nil? (*eshell-current-argument*)))
               (not (%non-nil? (*eshell-current-quoted*)))
               (char=? (char-after) #\{)
               (or (= (point-max) (+ (point) 1))
                   (not (char=? (char-after (+ (point) 1)) #\}))))
          (let ((end (eshell-find-delimiter #\{ #\})))
            (unless end
              (throw 'eshell-incomplete "{"))
            (when (eshell-arg-delimiter (+ end 1))
              (let ((form (list 'eshell-as-subcommand
                                (eshell-parse-command
                                 (cons (+ (point) 1) end)))))
                (goto-char (+ end 1))
                form)))
          #f))

    (define (eshell-parse-lisp-argument)
      "Parse a Lisp expression which is specified as an argument."
      (if (and (not (%non-nil? (*eshell-current-argument*)))
               (not (%non-nil? (*eshell-current-quoted*)))
               (looking-at (*eshell-lisp-regexp*)))
          (let* ((here (point))
                 ;; Emacs's reader expands `#'X' to `(function X)'
                 ;; (`lread.c'), which the evaluator's `%eshell-result-value'
                 ;; turns back into the symbol named; Guile's reader reads
                 ;; `#'X' as `(syntax X)' instead.  Translate the leading
                 ;; `#'' so Eshell's standard symbol redirect target
                 ;; (`ls > #'foo') works as in Emacs.
                 (sharp-quote? (looking-at "#'"))
                 (read-start (if sharp-quote? (+ here 2) here))
                 (obj
                  (guard (e ((error-object? e)
                             (let ((msg (error-object-message e)))
                               (if (and (string? msg)
                                        (string-prefix-p "End of file" msg))
                                   (throw 'eshell-incomplete "(")
                                   (raise e)))))
                    (read-from-string
                     (buffer-substring-no-properties
                      read-start (point-max))))))
            (let ((datum (if sharp-quote?
                             (list 'function (car obj))
                             (car obj)))
                  (pos (+ (cdr obj) (if sharp-quote? 2 0))))
              (goto-char (+ here pos))
              (if (eshell-arg-delimiter)
                  (list 'eshell-lisp-command (list 'quote datum))
                  (begin (goto-char here) #f))))
          #f))

    (define (eshell-split-commands terms separator . rest)
      "Split TERMS using SEPARATOR.
If REVERSED is non-nil, the list of separated term groups will be
returned in reverse order.

If RETURN-SEPS is nil, return just the separated terms as a list;
otherwise, return both the separated terms and their separators
as a pair of lists."
      (let ((reversed (if (pair? rest) (car rest) #f))
            (return-seps (if (and (pair? rest) (pair? (cdr rest)))
                             (cadr rest) #f)))
        (let ((sub-chains '())
              (sub-terms '())
              (sep-terms '()))
          (dolist (term terms)
            (if (and (eq? (%car term) 'eshell-operator)
                     (string-match (concat "^" separator "$")
                                   (%nth 1 term)))
                (begin
                  (push (%nth 1 term) sep-terms)
                  (push (nreverse sub-terms) sub-chains)
                  (set! sub-terms '()))
                (push term sub-terms)))
          (when (%non-nil? terms)
            (push (nreverse sub-terms) sub-chains))
          (unless (%non-nil? reversed)
            (set! sub-chains (nreverse sub-chains))
            (set! sep-terms (nreverse sep-terms)))
          (if (%non-nil? return-seps)
              (cons sub-chains sep-terms)
              sub-chains))))

    (define (eshell-separate-commands terms separator . rest)
      "Separate TERMS using SEPARATOR.
If REVERSED is non-nil, the list of separated term groups will be
returned in reverse order.  If LAST-TERMS-SYM is a symbol, its value
will be set to a list of all the separator operators found (or (nil)
if none)."
      ;; (declare (obsolete eshell-split-commands "30.1"))
      (let* ((reversed (if (pair? rest) (car rest) #f))
             (last-terms-sym (if (and (pair? rest) (pair? (cdr rest)))
                                 (cadr rest) #f))
             (split-terms (eshell-split-commands terms separator reversed
                                                 last-terms-sym)))
        (if last-terms-sym
            (begin
              (%eshell-var-set! last-terms-sym (cdr split-terms))
              (car split-terms))
            split-terms)))

    ;;----------------------------------------------------------------
    ;; Command evaluation macros (runtime expanders)
    ;;----------------------------------------------------------------
    ;;
    ;; Emacs's runtime `macroexpand' expands the Eshell command-form
    ;; macros; Scheme syntax cannot be expanded at run time, so each
    ;; macro has a procedure here that builds its expansion from the
    ;; form data.  The evaluator expands top-level macro forms until the
    ;; head is no longer one of these.

    (define %eshell-macro-expanders (make-hash-table))

    (define (eshell-register-macro! name expander)
      "Register EXPANDER (FORM -> FORM) for command-form macro NAME."
      (hashq-set! %eshell-macro-expanders name expander)
      #t)

    (define (%eshell-progn-form body)
      (cond ((null? body) #f)
            ((null? (cdr body)) (car body))
            (else (cons 'progn body))))

    (define (%expand-with-handles form)
      (let* ((handle-args (%cadr form))
             (body (cddr form)))
        (list 'let
              (list (list 'eshell-current-handles
                          (cons 'eshell-create-handles handle-args)))
              (list 'unwind-protect
                    (%eshell-progn-form body)
                    (list 'eshell-close-handles)))))

    (define (%expand-with-copied-handles form)
      (let ((body (cdr form)))
        (list 'let
              (list (list 'eshell-current-handles
                          (list 'eshell-duplicate-handles
                                'eshell-current-handles)))
              (list 'unwind-protect
                    (%eshell-progn-form body)
                    (list 'eshell-close-handles)))))

    (define (%expand-do-subjob form)
      (let ((object (%cadr form)))
        (list 'let
              (list (list 'eshell-current-subjob-p #t)
                    (list 'eshell-subjob-messages #t))
              (list 'eshell-resume-eval
                    (list 'eshell-add-command
                          (list 'quote object)
                          (list 'quote 'background))))))

    (define (%expand-commands form)
      (let* ((object (%cadr form))
             (silent (%caddr form)))
        (list 'let
              (list 'eshell-current-subjob-p)
              (list 'eshell-with-handles
                    (list (if (%non-nil? silent) #f #t)
                          (list 'quote 'append))
                    object))))

    (define (%expand-command-success form)
      (list 'progn (%cadr form) (list 'eshell-exit-success-p)))

    (define (%expand-do-command form)
      (let ((object (%cadr form)))
        (list 'eshell-condition-case 'err
              (list 'let
                    (list (list 'eshell-this-command-hook
                                (list 'list (list 'quote %eshell-ignore-proc))))
                    (list 'unwind-protect
                          (list 'eshell-deferrable object)
                          (list 'mapc funcall 'eshell-this-command-hook)))
              (list 'error
                    (list 'eshell-errorn
                          (list 'error-message-string 'err))
                    (list 'eshell-set-exit-info 1)))))

    (define (%expand-protect form)
      (list 'progn
            (list 'eshell-protect-handles 'eshell-current-handles)
            (%cadr form)))

    (define (%pipeline-data arg)
      ;; the quote form generated by eshell-execute-pipeline
      (and (pair? arg) (eq? (car arg) 'quote) (pair? (cdr arg))
           (cadr arg)))

    (define (%expand-do-pipelines form)
      (let* ((arg (%cadr form))
             (notfirst (%caddr form))
             (pipeline (%pipeline-data arg)))
        (if (not (%non-nil? pipeline))
            #f
            (let* ((rest-pipeline (cdr pipeline))
                   (next-procs-form
                    (if (pair? rest-pipeline)
                        (list 'eshell-do-pipelines
                              (list 'quote rest-pipeline) #t)
                        ;; Emacs's nil: an empty list for `(cons proc
                        ;; next-procs)', not the false value.
                        (list 'quote '())))
                   (in-pipeline-form
                    (cond ((not (%non-nil? notfirst))
                           (list 'quote 'first))
                          ((pair? rest-pipeline) #t)
                          (else (list 'quote 'last))))
                   (body
                    (list 'let
                          (list (list 'next-procs next-procs-form)
                                (list 'eshell-in-pipeline-p in-pipeline-form))
                          (if (pair? rest-pipeline)
                              (list 'eshell-set-output-handle
                                    (*eshell-output-handle*)
                                    (list 'quote 'append)
                                    (list 'car 'next-procs))
                              #f)
                          (list 'let
                                (list (list 'proc (car pipeline)))
                                (list 'cons 'proc 'next-procs)))))
              (list 'eshell-with-copied-handles body)))))

    (define (%expand-do-pipelines-synchronously form)
      (let* ((arg (%cadr form))
             (pipeline (%pipeline-data arg)))
        (if (not (%non-nil? pipeline))
            #f
            (let* ((rest-pipeline (cdr pipeline))
                   (marker-form
                    (if (pair? rest-pipeline)
                        (list 'let
                              (list (list 'output-marker
                                          (list 'quote (point-marker))))
                              (list 'eshell-set-output-handle
                                    (*eshell-output-handle*)
                                    (list 'quote 'append)
                                    'output-marker))
                        #f))
                   (body
                    (list 'eshell-with-copied-handles
                          (list 'progn
                                marker-form
                                (list 'let
                                      (list (list 'eshell-in-pipeline-p
                                                  (if (pair? rest-pipeline) #t #f)))
                                      (car pipeline)))))
                   (rest-form
                    (if (pair? rest-pipeline)
                        (list 'eshell-do-pipelines-synchronously
                              (list 'quote rest-pipeline))
                        #f)))
              (list 'prog1 body rest-form)))))

    (define (%expand-execute-pipeline form)
      (let ((arg (%cadr form)))
        (if (%non-nil? eshell-supports-asynchronous-processes)
            (list 'remove #f (list 'eshell-do-pipelines arg))
            (list 'eshell-do-pipelines-synchronously arg))))

    (define (%expand-as-subcommand form)
      (list 'let (eshell-subcommand-bindings) (%cadr form)))

    (define (%expand-command-to-value form)
      (let* ((value (gensym "eshell-temp"))
             (command (%cadr form)))
        (list 'eshell-with-handles
              (list (list 'quote value) (list 'quote 'overwrite))
              (list 'let
                    (list (list 'eshell-in-pipeline-p #f))
                    command
                    value))))

    (define (%expand-do-command-to-value form)
      (let ((object (%cadr form)))
        (list 'let
              (list (list 'eshell-current-handles
                          (list 'eshell-create-handles
                                'value (list 'quote 'overwrite))))
              (list 'progn object (list 'symbol-value 'value)))))

    (eshell-register-macro! 'eshell-with-handles %expand-with-handles)
    (eshell-register-macro! 'eshell-with-copied-handles
                            %expand-with-copied-handles)
    (eshell-register-macro! 'eshell-copy-handles %expand-with-copied-handles)
    (eshell-register-macro! 'eshell-do-subjob %expand-do-subjob)
    (eshell-register-macro! 'eshell-commands %expand-commands)
    (eshell-register-macro! 'eshell-command-success %expand-command-success)
    (eshell-register-macro! 'eshell-do-command %expand-do-command)
    (eshell-register-macro! 'eshell-trap-errors %expand-do-command)
    (eshell-register-macro! 'eshell-protect %expand-protect)
    (eshell-register-macro! 'eshell-do-pipelines %expand-do-pipelines)
    (eshell-register-macro! 'eshell-do-pipelines-synchronously
                            %expand-do-pipelines-synchronously)
    (eshell-register-macro! 'eshell-execute-pipeline
                            %expand-execute-pipeline)
    (eshell-register-macro! 'eshell-as-subcommand %expand-as-subcommand)
    (eshell-register-macro! 'eshell-command-to-value %expand-command-to-value)
    (eshell-register-macro! 'eshell-do-command-to-value
                            %expand-do-command-to-value)

    (define (eshell-deferrable object)
      "A wrapper to mark a particular form as potentially deferrable.
If the wrapped form returns a process (or list thereof), Eshell will
wait for completion in the background for the process(es) to complete."
      object)

    (define-obsolete-function-alias eshell-process-identity identity "31.1")

    ;;----------------------------------------------------------------
    ;; Evaluator registry: functions and variables
    ;;----------------------------------------------------------------

    (define %eshell-eval-functions (make-hash-table))
    (define %eshell-eval-vars (make-hash-table))
    (define *eshell-eval-env* (make-parameter '()))

    (define (eshell-register-eval-function! name function)
      "Register FUNCTION as the procedure the evaluator calls by NAME."
      (hashq-set! %eshell-eval-functions name function)
      #t)

    (define (eshell-register-eval-variable! name getter setter)
      "Register GETTER/SETTER as the evaluator's access to variable NAME."
      (hashq-set! %eshell-eval-vars name (cons getter setter))
      #t)

    (define (%eshell-module-variable symbol)
      (let* ((module (resolve-module '(schemacs eshell esh-cmd) #f))
             (var (and module (module-variable module symbol))))
        (and var (variable-bound? var) (variable-ref var))))

    (define (%eshell-var-handler symbol)
      (or (hashq-ref %eshell-eval-vars symbol)
          (let ((value (%eshell-module-variable symbol)))
            (if (parameter? value)
                (cons (lambda () (value))
                      (lambda (new) (value new)))
                #f))))

    (define (%eshell-fn-lookup symbol)
      (or (hashq-ref %eshell-eval-functions symbol)
          (let ((value (%eshell-module-variable symbol)))
            (if (procedure? value) value #f))
          (let* ((module (current-module))
                 (var (and module (module-variable module symbol))))
            (if (and var (variable-bound? var) (procedure? (variable-ref var)))
                (variable-ref var)
                (error "Void function: ~a" symbol)))))

    (define (%eshell-eval-env-find symbol)
      (let loop ((env (*eshell-eval-env*)))
        (cond ((not (pair? env)) #f)
              ((and (pair? (car env)) (eq? (caar env) symbol))
               (car env))
              (else (loop (cdr env))))))

    (define (%eshell-var-read symbol)
      (let ((cell (%eshell-eval-env-find symbol)))
        (if cell
            (cdr cell)
            (let ((handler (%eshell-var-handler symbol)))
              (if handler
                  ((car handler))
                  (%eshell-symbol-target-value symbol))))))

    (define (%eshell-var-set! symbol value)
      (let ((cell (%eshell-eval-env-find symbol)))
        (if cell
            (set-cdr! cell value)
            (let ((handler (%eshell-var-handler symbol)))
              (if handler
                  ((cdr handler) value)
                  ;; GNU Emacs's `(set SYMBOL VALUE)' creates the
                  ;; variable's global binding if it had none.  This
                  ;; tree has no obarray; `data.scm`'s table is the
                  ;; symbol value cell `setq` on an undeclared variable
                  ;; keys.
                  (set-default symbol value)))))
      value)

    (define (eshell-eval-variable-value symbol)
      ;; The evaluator's `symbol-value' for libraries above (esh-var's
      ;; `eshell-get-variable' needs the dynamic bindings of a `let`).
      (%eshell-var-read symbol))

    (define (eshell-eval-variable-set! symbol value)
      ;; The evaluator's `set' for libraries above.
      (%eshell-var-set! symbol value))

    (define (eshell-eval-variable-bound? symbol)
      ;; Emacs's `boundp': true when the evaluator has a local cell, the
      ;; variable registry has it, or it names this module's parameter.
      (or (and (%eshell-eval-env-find symbol) #t)
          (and (%eshell-var-handler symbol) #t)
          (and (default-boundp symbol) #t)
          (and (%eshell-module-variable symbol) #t)))

    (define (%eshell-eval-atom form)
      (if (symbol? form)
          (%eshell-var-read form)
          form))

    (define (%eshell-result-value form)
      (cond ((and (pair? form) (eq? (car form) 'quote) (pair? (cdr form)))
             (%cadr form))
            ((and (pair? form) (eq? (car form) 'function) (pair? (cdr form)))
             (%cadr form))
            ((or (not (pair? form)) (null? form)) form)
            (else form)))

    (define (%eshell-eval-form form)
      ;; FORM's arguments are result forms; apply the head to their
      ;; values.
      (let ((head (car form))
            (args (map %eshell-result-value (cdr form))))
        (cond ((symbol? head)
               (apply (%eshell-fn-lookup head) args))
              ((procedure? head) (apply head args))
              (else (error "Invalid function: ~s" head)))))

    (define (%eshell-macroexpand form)
      (let loop ((f form) (n 0))
        (if (and (< n 100)
                 (pair? f)
                 (symbol? (car f))
                 (hashq-ref %eshell-macro-expanders (car f)))
            (loop ((hashq-ref %eshell-macro-expanders (car f)) f) (+ n 1))
            f)))

    (define (%eshell-control-exception? e)
      (and (exception? e)
           (memq (exception-kind e)
                 '(eshell-defer eshell-incomplete eshell-replace-command
                   eshell-arg-done eshell-ext-command eshell-usage
                   eshell-external eshell-null-device))))

    (define (%eshell-eval-sequence forms synchronous-p)
      (let loop ((fs forms) (result (list 'quote #f)))
        (if (not (pair? fs))
            result
            (loop (cdr fs) (eshell-do-eval (car fs) synchronous-p)))))

    (define-syntax eshell-manipulate
      (syntax-rules ()
        ((_ form tag body ...)
         (let ((%tag tag))
           (if (not (memq 'form (*eshell-debug-command*)))
               (begin body ...)
               (begin
                 (eshell-always-debug-command 'form "%s\n\n%s" %tag
                                              (eshell-stringify form))
                 (unwind-protect
                     (begin body ...)
                   (eshell-always-debug-command
                    'form "done %s\n\n%s" %tag
                    (eshell-stringify form)))))))))

    (define (eshell--eval form)
      "Evaluate FORM, respecting `eshell-lexical-binding'."
      ;; The evaluator is Scheme's; self-evaluating objects and symbols
      ;; bound in the evaluator environment are answered here, other
      ;; forms are passed to `(scheme eval)' in the current module.
      (cond ((or (not (pair? form)) (null? form))
             (if (symbol? form) (%eshell-var-read form) form))
            ((eq? (car form) 'quote) (%cadr form))
            ((eq? (car form) 'function) (%cadr form))
            (else (eval form (current-module)))))

    (define (%eshell-let-update-bindings! bindings)
      (let loop ((bs bindings))
        (when (pair? bs)
          (let* ((binding (car bs))
                 (sym (if (pair? binding) (car binding) binding))
                 (value (%eshell-var-read sym)))
            (set-car! bs (list sym (list 'quote value))))
          (loop (cdr bs)))))

    (define (eshell-do-eval form . rest)
      "Evaluate FORM, simplifying it as we go.
Unless SYNCHRONOUS-P is non-nil, throws `eshell-defer' if it needs to
be finished later after the completion of an asynchronous subprocess.

As this function evaluates FORM, it will gradually replace
subforms with the (quoted) result of evaluating them.  For
example, a function call is replaced with the result of the call.
This allows us to resume evaluation of FORM after something
inside throws `eshell-defer' simply by calling this function
again.  Any forms preceding one that throw `eshell-defer' will
have been replaced by constants."
      (let ((synchronous-p (if (pair? rest) (car rest) #f)))
        (cond
         ((or (not (pair? form)) (null? form))
          (list 'quote (%eshell-eval-atom form)))
         ((memq (car form) '(quote function))
          form)
         (else
          ;; skip past the call to `eshell-do-eval'
          (when (eq? (car form) 'eshell-do-eval)
            (set! form (%cadr (%cadr form))))
          ;; expand any macros directly into the form.
          (let ((expanded (%eshell-macroexpand form)))
            (when (and (not (eq? expanded form)) (pair? expanded) (pair? form))
              (eshell-manipulate form
                  (format-message "expanding macro `%s'" (symbol-name (car form)))
                (set-car! form (car expanded))
                (set-cdr! form (cdr expanded))))
            (when (pair? expanded)
              (set! form expanded)))
          (let ((args (cdr form)))
            (cond
             ((eq? (car form) 'while)
              ;; Wrap the `while' form with let-bindings for the command and
              ;; test bodies.  This helps us resume evaluation midway
              ;; through the loop.
              (let ((new-form
                     (copy-tree
                      (list 'let
                            (list (list 'eshell--command-body #f)
                                  (list 'eshell--test-body #f))
                            (cons 'eshell--wrapped-while args)))))
                (eshell-manipulate form "modifying while form"
                  (set-car! form (car new-form))
                  (set-cdr! form (cdr new-form)))
                (eshell-do-eval form synchronous-p)))
             ((eq? (car form) 'eshell--wrapped-while)
              (when (%non-nil? (*eshell--command-body*))
                (cl-assert (not (%non-nil? synchronous-p)))
                (eshell-do-eval (*eshell--command-body*) synchronous-p)
                (*eshell--command-body* #f)
                (*eshell--test-body* #f))
              (unless (%non-nil? (*eshell--test-body*))
                (*eshell--test-body* (copy-tree (car args))))
              (let loop ()
                (let ((test-result
                       (eshell-do-eval (*eshell--test-body*) synchronous-p)))
                  (when (%non-nil? (%eshell-result-value test-result))
                    (*eshell--command-body*
                     (if (%non-nil? (cddr args))
                         (cons 'progn (copy-tree (cdr args)))
                         (copy-tree (%cadr args))))
                    (eshell-do-eval (*eshell--command-body*) synchronous-p)
                    (*eshell--command-body* #f)
                    (*eshell--test-body* (copy-tree (car args)))
                    (loop))))
              (list 'quote #f))
             ((eq? (car form) 'if)
              (eshell-manipulate form "evaluating if condition"
                ;; Evaluate the condition and replace our `if' form with
                ;; THEN or ELSE as appropriate.
                (let* ((cond-result
                        (eshell-do-eval (car args) synchronous-p))
                       (new-form
                        (cond
                         ((%non-nil? (%eshell-result-value cond-result))
                          (%cadr args))
                         ((%non-nil? (cddr args))
                          (cons 'progn (cddr args)))
                         (else (%caddr args)))))
                  (unless (%non-nil? new-form)
                    (set! new-form #f))
                  (unless (pair? new-form)
                    (set! new-form (list 'progn new-form)))
                  (set-car! form (car new-form))
                  (set-cdr! form (cdr new-form))))
              (eshell-do-eval form synchronous-p))
             ((memq (car form) '(and or))
              (eshell-manipulate form
                  (format-message "evaluating %s form" (car form))
                (let* ((result (eshell-do-eval (car args) synchronous-p))
                       (value (%eshell-result-value result)))
                  (if (or (null? (cdr args))
                          (if (eq? (car form) 'or)
                              (%non-nil? value)
                              (not (%non-nil? value))))
                      result
                      (begin
                        (set-cdr! form (cdr args))
                        (eshell-do-eval form synchronous-p))))))
             ((eq? (car form) 'let)
              (let* ((bindings (car args))
                     (body (cdr args))
                     (old-env (*eshell-eval-env*))
                     (bound '())
                     (restores '())
                     (deferred #f)
                     (dvalue #f)
                     (result #f))
                (eshell-manipulate form "evaluating let args"
                  (let loop ((bs bindings))
                    (when (pair? bs)
                      (let ((binding (car bs)))
                        (if (pair? binding)
                            (let* ((sym (car binding))
                                   (result-form
                                    (eshell-do-eval (%cadr binding)
                                                    synchronous-p)))
                              (set-cdr! binding (list result-form))
                              (push (cons sym (%eshell-result-value result-form))
                                    bound))
                            (push (cons binding #f) bound)))
                      (loop (cdr bs)))))
                (let ((bound (nreverse bound)))
                  (dynamic-wind
                    (lambda ()
                      (set! restores '())
                      (let ((env old-env))
                        (dolist (b bound)
                          (let* ((sym (car b))
                                 (val (cdr b))
                                 (handler (%eshell-var-handler sym)))
                            (if handler
                                (begin
                                  (push (list handler ((car handler)))
                                        restores)
                                  ((cdr handler) val))
                                (set! env (cons (cons sym val) env)))))
                        (*eshell-eval-env* env)))
                    (lambda ()
                      (let ((caught
                             (catch 'eshell-defer
                               (lambda ()
                                 (set! result
                                       (%eshell-eval-sequence body synchronous-p))
                                 (cons 'done result))
                               (lambda (key val)
                                 (set! deferred #t)
                                 (set! dvalue val)
                                 (cons 'defer val)))))
                        (if deferred
                            (begin
                              (eshell-manipulate
                                  form "rebinding let args after `eshell-defer'"
                                (%eshell-let-update-bindings! bindings))
                              'deferred)
                            result)))
                    (lambda ()
                      (for-each (lambda (restore)
                                  ((cdar restore) (cadr restore)))
                                restores)
                      (*eshell-eval-env* old-env))))
                (if deferred
                    (throw 'eshell-defer dvalue)
                    result)))
             ((eq? (car form) 'iter-do)
              ;; Generator loop form: (iter-do (VAR ITERATOR) BODY...).
              (eshell-manipulate form "evaluating iter-do form"
                (let* ((spec (car args))
                       (var (car spec))
                       (iterator
                        (%eshell-result-value
                         (eshell-do-eval (%cadr spec) synchronous-p))))
                  (let loop ()
                    (let ((r (guard
                                 (e ((iter-end-of-sequence? e)
                                     (list 'done
                                           (iter-end-of-sequence-value e))))
                               (list 'yield (iter-next iterator)))))
                      (if (eq? (car r) 'done)
                          (list 'quote #f)
                          (begin
                            (parameterize
                                ((*eshell-eval-env*
                                  (cons (cons var (cadr r))
                                        (*eshell-eval-env*))))
                              (%eshell-eval-sequence (copy-tree (cdr args))
                                                     synchronous-p))
                            (loop))))))))
             ((memq (car form) '(catch condition-case))
              ;; `catch' and `condition-case' have to be handled specially,
              ;; because we only want to call `eshell-do-eval' on their
              ;; second forms.
              (if (eq? (car form) 'catch)
                  (let* ((tag (eshell-do-eval (car args) synchronous-p))
                         (tag-value (%eshell-result-value tag))
                         (caught #f)
                         (caught-value #f))
                    (let ((value
                           (catch (if (symbol? tag-value) tag-value 'catch)
                             (lambda ()
                               (%eshell-eval-sequence (cdr args) synchronous-p))
                             (lambda (key val)
                               (set! caught #t)
                               (set! caught-value val)
                               (list 'quote val)))))
                      (if caught
                          (list 'quote caught-value)
                          value)))
                  (let* ((var (car args))
                         (bodyform (%cadr args))
                         (handlers (cddr args)))
                    (guard (e
                            ((%eshell-control-exception? e) (raise e))
                            (else
                             (let loop ((hs handlers))
                               (if (not (pair? hs))
                                   (raise e)
                                   (let* ((handler (car hs))
                                          (cond-name (%car handler))
                                          (body (cdr handler)))
                                     (if (or (eq? cond-name 'error)
                                             (and (eq? cond-name 'quit)
                                                  (quit-condition? e))
                                             (and (eq? cond-name 'eshell-pipe-broken)
                                                  (eshell-pipe-broken? e)))
                                         (let ((cell (cons var e)))
                                           (parameterize
                                               ((*eshell-eval-env*
                                                 (cons cell (*eshell-eval-env*))))
                                             (%eshell-eval-sequence body synchronous-p)))
                                         (loop (cdr hs))))))))
                      (eshell-do-eval bodyform synchronous-p)))))
             ((eq? (car form) 'eshell-condition-case)
              ;; The eshell-util condition-case macro as a form: VAR
              ;; FORM (CONDITION BODY...).
              (let* ((var (car args))
                     (form0 (%cadr args))
                     (handlers (cddr args)))
                (if (not (%non-nil? (*eshell-handle-errors*)))
                    (eshell-do-eval form0 synchronous-p)
                    (guard (e
                            ((%eshell-control-exception? e) (raise e))
                            (else
                             (let loop ((hs handlers))
                               (if (not (pair? hs))
                                   (raise e)
                                   (let* ((handler (car hs))
                                          (cond-name (%car handler))
                                          (body (cdr handler)))
                                     (if (or (eq? cond-name 'error)
                                             (and (eq? cond-name 'quit)
                                                  (quit-condition? e))
                                             (and (eq? cond-name 'eshell-pipe-broken)
                                                  (eshell-pipe-broken? e)))
                                         (let ((cell (cons var e)))
                                           (parameterize
                                               ((*eshell-eval-env*
                                                 (cons cell (*eshell-eval-env*))))
                                             (%eshell-eval-sequence body synchronous-p)))
                                         (loop (cdr hs))))))))
                      (eshell-do-eval form0 synchronous-p)))))
             ((eq? (car form) 'unwind-protect)
              ;; `unwind-protect' has to be handled specially, because we
              ;; only want to call `eshell-do-eval' on its first form, and
              ;; we need to ensure we let `eshell-defer' through without
              ;; evaluating the unwind forms.
              (let ((deferred #f)
                    (dvalue #f)
                    (result #f))
                (dynamic-wind
                  (lambda () #t)
                  (lambda ()
                    (eshell-manipulate form "handling `unwind-protect' body form"
                      (let ((caught
                             (catch 'eshell-defer
                               (lambda ()
                                 (set! result
                                       (eshell-do-eval (car args)
                                                       synchronous-p))
                                 (set-car! args result)
                                 (cons 'done result))
                               (lambda (key val)
                                 (set! deferred #t)
                                 (set! dvalue val)
                                 (cons 'defer val)))))
                        caught)))
                  (lambda ()
                    (unless deferred
                      (eshell-manipulate
                          form "handling `unwind-protect' unwind forms"
                        (let loop ((us (cdr args)))
                          (when (pair? us)
                            (set-car! us (eshell-do-eval (car us)
                                                         synchronous-p))
                            (loop (cdr us))))))))
                (if deferred
                    (throw 'eshell-defer dvalue)
                    result)))
             ((eq? (car form) 'setq)
              (when (%non-nil? (cddr args))
                (error "Unsupported form (setq X1 E1 X2 E2..)"))
              (eshell-manipulate form "evaluating arguments to setq"
                (let* ((var (car args))
                       (vresult (eshell-do-eval (%cadr args) synchronous-p))
                       (value (%eshell-result-value vresult)))
                  (set-car! (cdr args) vresult)
                  (%eshell-var-set! var value)
                  (list 'quote value))))
             ((eq? (car form) 'progn)
              (if (null? args)
                  (list 'quote #f)
                  (begin
                    (let loop ((as args))
                      (when (pair? as)
                        (set-car! as (eshell-do-eval (car as) synchronous-p))
                        (loop (cdr as))))
                    (car (last args)))))
             ((eq? (car form) 'prog1)
              (if (null? args)
                  (list 'quote #f)
                  (begin
                    (let loop ((as args))
                      (when (pair? as)
                        (set-car! as (eshell-do-eval (car as) synchronous-p))
                        (loop (cdr as))))
                    (car args))))
             (else
              (if (and (pair? args) (not (eq? (car form) 'run-hooks)))
                  (eshell-manipulate form
                      (format-message "evaluating arguments to `%s'"
                                      (car form))
                    (let loop ((as args))
                      (when (pair? as)
                        (set-car! as (eshell-do-eval (car as) synchronous-p))
                        (loop (cdr as))))))
              (let* ((result #f)
                     (caught? #f)
                     (new-form #f))
                (catch 'eshell-replace-command
                  (lambda ()
                    (set! result (%eshell-eval-form form))
                    #f)
                  (lambda (key val)
                    (set! new-form val)
                    (set! caught? #t)
                    val))
                (if caught?
                    (begin
                      (eshell-manipulate form "substituting replacement form"
                        (set-car! form (car new-form))
                        (set-cdr! form (cdr new-form)))
                      (eshell-do-eval form synchronous-p))
                    (let ((procs (and (memq (car form)
                                            eshell-deferrable-commands)
                                      (eshell-make-task-list result))))
                      (if (%non-nil? procs)
                          (if (%non-nil? synchronous-p)
                              (eshell-wait-for-processes procs)
                              (begin
                                (eshell-manipulate form "inserting ignore form"
                                  (set-car! form 'ignore)
                                  (set-cdr! form '()))
                                (if (seq-some eshell-task-active-p procs)
                                    (throw 'eshell-defer procs)
                                    #f)))
                          (list 'quote result))))))))))))

    (define (eshell-term-as-value term)
      "Convert an Eshell TERM to take its value."
      (cond
       ((eq? (%car term) 'eshell-as-subcommand) ; {x} -> ${x}
        (list 'eshell-convert (list 'eshell-command-to-value term)))
       ((eq? (%car term) 'eshell-lisp-command)  ; (x) -> $(x)
        (list 'eshell-command-to-value term))
       (else term)))

    ;;----------------------------------------------------------------
    ;; Iterative evaluation entry points
    ;;----------------------------------------------------------------

    (iter-defun eshell--find-subcommands (haystack)
      "Recursively search for subcommand forms in HAYSTACK.
This yields the SUBCOMMANDs when found in forms like
\"(eshell-as-subcommand SUBCOMMAND)\"."
      (dolist (elem haystack)
        (cond
         ((eq? (%car elem) 'eshell-as-subcommand)
          (iter-yield (%cadr elem)))
         ((%listp elem)
          (iter-yield-from (eshell--find-subcommands elem))))))

    (define (eshell--invoke-command-directly-p command)
      "Determine whether the given COMMAND can be invoked directly.
COMMAND should be a non-top-level Eshell command in parsed form.

A command can be invoked directly if all of the following are true:

* The command is of the form
  (eshell-with-copied-handles
   (eshell-do-command (eshell-named-command NAME [ARGS]))).

* NAME is a string referring to an alias function and isn't a
  complex command (see `eshell-complex-commands').

* Any subcommands in ARGS can also be invoked directly."
      (if (and (%listp command)
               (eq? (%car command) 'eshell-with-copied-handles)
               (%listp (%cadr command))
               (eq? (%car (%cadr command)) 'eshell-do-command)
               (%listp (%cadr (%cadr command)))
               (memq (%car (%cadr (%cadr command)))
                     '(eshell-named-command eshell-named-command*)))
          (let* ((named (%cadr (%cadr command)))
                 (name (%cadr named))
                 (args (cddr named)))
            (and (%non-nil? name)
                 (string? name)
                 (not (member name (eshell-complex-commands)))
                 (catch 'simple
                   (lambda ()
                     (let loop ((preds (eshell-complex-commands)))
                       (if (not (pair? preds))
                           #t
                           (let* ((pred (car preds))
                                  (fn (cond ((procedure? pred) pred)
                                            ((symbol? pred)
                                             (guard (e (else #f))
                                               (%eshell-fn-lookup pred)))
                                            (else #f))))
                             (if (and fn (fn name))
                                 (throw 'simple #f)
                                 (loop (cdr preds)))))))
                   (lambda (key val) val))
                 (eshell-find-alias-function name)
                 (catch 'indirect-subcommand
                   (lambda ()
                     (let ((subcommands (eshell--find-subcommands
                                         (%car args))))
                       (let loop ()
                         (let ((r (guard (e ((iter-end-of-sequence? e)
                                             (list 'done
                                                   (iter-end-of-sequence-value e))))
                                      (list 'yield (iter-next subcommands)))))
                           (if (eq? (car r) 'done)
                               #t
                               (if (eshell--invoke-command-directly-p (cadr r))
                                   (loop)
                                   (throw 'indirect-subcommand #f)))))))
                   (lambda (key val) val))))
          #f))

    (define (eshell-invoke-directly-p command)
      "Determine whether the given COMMAND can be invoked directly.
COMMAND should be a top-level Eshell command in parsed form, as
produced by `eshell-parse-command'."
      (if (and (%listp command)
               (eq? (%car command) 'eshell-commands)
               (%listp (%cadr command))
               (eq? (%car (%cadr command)) 'progn)
               (%listp (%caddr (%cadr command)))
               (eq? (%car (%caddr (%cadr command))) 'unwind-protect)
               (%listp (%cadr (%caddr (%cadr command))))
               (eq? (%car (%cadr (%caddr (%cadr command)))) 'progn))
          (eshell--invoke-command-directly-p
           (%cadr (%cadr (%caddr (%cadr command)))))
          #f))

    (define (eshell-eval-argument argument)
      "Evaluate a single Eshell ARGUMENT and return the result."
      (let* ((form (eshell-with-temp-command argument
                     (eshell-parse-argument)))
             (result (eshell-do-eval form #t)))
        (cl-assert (eq? (car result) 'quote))
        (%cadr result)))

    (define (eshell-eval-command command . rest)
      "Evaluate the given COMMAND iteratively.
Return the process (or head and tail processes) created by
COMMAND, if any.  If COMMAND is a background command, return the
process(es) in a cons cell like:

  (:eshell-background . PROCESSES)"
      (let ((input (if (pair? rest) (car rest) #f)))
        (if (%non-nil? (eshell-foreground-command))
            (begin
              ;; We can just stick the new command at the end of the current
              ;; one, and everything will happen as it should.
              (set-cdr! (last (cdar (eshell-foreground-command)))
                        (list
                         (list 'let
                               (list (list 'here (list 'and (list 'eobp)
                                                       (list 'point))))
                               (if input
                                   (list 'insert-and-inherit
                                         (concat input "\n"))
                                   #f)
                               (list 'if 'here
                                     (list 'eshell-update-markers 'here))
                               (list 'eshell-do-eval
                                     (list 'quote command)))))
              (eshell-debug-command 'form
                "enqueued command form for %S\n\n%s"
                (or input "<no string>")
                (eshell-stringify (car (eshell-foreground-command)))))
            (begin
              (eshell-debug-command-start input)
              (let* ((result #f)
                     (delim (catch 'eshell-incomplete
                              (lambda ()
                                (set! result
                                      (eshell-resume-eval
                                       (eshell-add-command command)))
                                #f)
                              (lambda (key val) val))))
                (when (%non-nil? delim)
                  (error "Unmatched delimiter: ~S" delim))
                result)))))

    (define (eshell-resume-command proc status)
      "Resume the current command when a pipeline ends.
PROC is the process that invoked this from its sentinel, and
STATUS is its status."
      (when (%non-nil? proc)
        ;; Iterate over all the commands associated with this process.  Each
        ;; element is a list of the form (BACKGROUND FORM PROCESSES) (see
        ;; `eshell-add-command').
        (dolist (command (eshell-commands-for-process proc))
          (unless (seq-some eshell-task-active-p (or (%nth 2 command) '()))
            (set-car! (cddr command) #f) ; Clear processes from command.
            (if (and ;; Check STATUS to determine whether we want to resume or
                     ;; abort the command.
                     (string? status)
                     (not (string=? "stopped" status))
                     (not (string-match (*eshell-reset-signals*)
                                        status)))
                (eshell-resume-eval command)
                (begin
                  (eshell-remove-command command)
                  ;; Check if the command we just aborted is marked as a
                  ;; background command.  If not, we need to reset the prompt so
                  ;; the user can enter another command.
                  (unless (car command)
                    ;; (declare-function eshell-reset "esh-mode" (&optional no-hooks))
                    ((*eshell-reset-function*)))))))))

    (define (eshell-resume-eval command)
      "Destructively evaluate a COMMAND which may need to be deferred.
COMMAND is a command entry of the form (BACKGROUND FORM
PROCESSES) (see `eshell-add-command').

Return the result of COMMAND's FORM if it wasn't deferred.  If
BACKGROUND is non-nil and Eshell defers COMMAND, return a list of
the form (:eshell-background . PROCESSES)."
      (let ((retval #f)
            (procs #f)
            (result #f)
            (error-result #f))
        (guard (e ((%eshell-control-exception? e) (raise e))
                  (else
                   (set! error-result (list 'error (error-message-string e)))))
          (dynamic-wind
            (lambda () #t)
            (lambda ()
              (let ((caught
                     (catch 'eshell-defer
                       (lambda ()
                         (set! retval (eshell-do-eval (%cadr command)))
                         (cons 'done retval))
                       (lambda (key val)
                         (set! procs val)
                         (cons 'defer val)))))
                (when (eq? (car caught) 'done)
                  (set! retval (cdr caught)))
                (set! result
                      (cond
                       ((and (pair? retval) (eq? (car retval) 'quote))
                        (%cadr retval))
                       (retval (%cadr retval))
                       ((car command) (cons ':eshell-background procs))))))
            (lambda ()
              (if (%non-nil? procs)
                  (set-car! (cddr command) procs)
                  ;; If we didn't defer this command, clear it out.  This
                  ;; applies both when the command has finished normally,
                  ;; and when a signal or thrown value causes us to unwind.
                  (eshell-remove-command command)))))
        (if error-result
            (error "~a" (%cadr error-result))
            result)))

    ;;----------------------------------------------------------------
    ;; Command invocation
    ;;----------------------------------------------------------------

    (define (eshell/which command . names)
      "Identify the COMMAND, and where it is located."
      (let ((not-found #f))
        (dolist (name (cons command names))
          (guard (e (else
                     (eshell-error (format "which: %s\n" (error-message-string e)))
                     (set! not-found #t)))
            (eshell-printn
             (catch 'found
               (lambda ()
                 (run-hook-wrapped
                  (eshell-named-command-hook)
                  (lambda (hook)
                    (let* ((hook-name (and (procedure? hook)
                                           (procedure-name hook)))
                           (which-func (and hook-name
                                            (get hook-name
                                                 'eshell-which-function))))
                      (if (and which-func
                               (let ((result (which-func command)))
                                 (if result (throw 'found result) #f)))
                          #f
                          #f))))
                 (eshell-plain-command--which name))
               (lambda (key val) val)))))
        (when not-found (eshell-set-exit-info 1))
        #f))

    (put 'eshell/which 'eshell-no-numeric-conversions #t)

    (define (eshell-named-command command . rest)
      "Insert output from a plain COMMAND, using ARGS.
COMMAND may result in an alias being executed, or a plain command."
      (let ((args (if (pair? rest) (car rest) #f)))
        (unless (%non-nil? (*eshell-allow-commands*))
          (raise (make-eshell-commands-forbidden 'named)))
        ;; Strip off any leading nil values.  This can only happen if a
        ;; variable evaluates to nil, such as "$var x", where `var' is nil.
        ;; In that case, the command name becomes `x', for compatibility
        ;; with most regular shells (the difference is that they do an
        ;; interpolation pass before the argument parsing pass, but Eshell
        ;; does both at the same time).
        (while (and (not (%non-nil? command)) (pair? args))
          (set! command (car args))
          (set! args (cdr args)))
        (set!eshell-last-arguments args)
        (set!eshell-last-command-name (eshell-stringify command))
        (run-hook-with-args eshell-prepare-command-hook)
        (cl-assert (string? (eshell-last-command-name)))
        (if (%non-nil? (eshell-last-command-name))
            (or (run-hook-with-args-until-success
                 eshell-named-command-hook
                 (eshell-last-command-name)
                 (eshell-last-arguments))
                (eshell-plain-command (eshell-last-command-name)
                                      (eshell-last-arguments)))
            #f)))

    (define-obsolete-function-alias eshell-named-command*
      eshell-named-command "31.1")

    (define (eshell-find-alias-function name)
      "Check whether a function called `eshell/NAME' exists."
      ;; The alias registry in esh-util replaces the obarray/symbol-file
      ;; lookup; MODULE-SYM is the em-NAME module it belongs to.
      (let ((info (eshell-alias-function-info name)))
        (if info
            (let ((proc (car info))
                  (module-sym (cdr info)))
              (if (and (procedure? proc)
                       (or (not (%non-nil? module-sym))
                           (eshell-using-module module-sym)
                           (memq module-sym (eshell-subgroups 'eshell))))
                  (string->symbol (concat "eshell/" name))
                  #f))
            #f)))

    (define (%eshell-procedure-variable? symbol)
      ;; Emacs's `(fboundp sym)`: a function with this name is reachable.
      ;; This tree has no function obarray; ask the current module (and
      ;; this library's) for a bound procedure, and the command table.
      (or (let* ((module (current-module))
                 (var (and module (module-variable module symbol))))
            (and var (variable-bound? var)
                 (procedure? (variable-ref var))))
          (let ((value (%eshell-module-variable symbol)))
            (and (procedure? value) #t))))

    (define (eshell--find-plain-lisp-command command)
      "Look for `eshell/COMMAND' and return it when COMMAND should use it."
      (let* ((esym (eshell-find-alias-function command))
             (candidate (string->symbol command))
             (bound (or esym
                        (and (command-record-named command) candidate)
                        (and (%eshell-procedure-variable? candidate)
                             candidate))))
        (if (and bound
                 (or esym
                     (%non-nil? (*eshell-prefer-lisp-functions*))
                     (not (eshell-search-path command))))
            bound
            #f)))

    (define (eshell-plain-command--which command)
      (let ((sym (eshell--find-plain-lisp-command command)))
        (if (%non-nil? sym)
            (or (with-output-to-string
                  (princ (format "%s is " sym))
                  (help-fns-function-description-header sym))
                command)
            (eshell-external-command--which command))))

    (define (eshell-plain-command command args)
      "Insert output from a plain COMMAND, using ARGS.
COMMAND may result in either a Lisp function being executed by name,
or an external command."
      (let ((sym (eshell--find-plain-lisp-command command)))
        (if (%non-nil? sym)
            (eshell-lisp-command sym args)
            (eshell-external-command command args))))

    (define (eshell-exec-lisp printer errprint func-or-form args form-p)
      "Execute a Lisp FUNC-OR-FORM, maybe passing ARGS.
PRINTER and ERRPRINT are functions to use for printing regular
messages and errors, respectively.  FORM-P should be non-nil if
FUNC-OR-FORM represent a Lisp form; ARGS will be ignored in that
case."
      ;; Emacs's nil args list is `()' for `apply'; normalize the tree's #f.
      (set! args (if args args '()))
      (let ((result #f)
            (handled-error #f))
        (guard (e ((%eshell-control-exception? e) (raise e))
                  ((eshell-pipe-broken? e)
                   ;; If FUNC-OR-FORM tried and failed to write some output to a
                   ;; process, it will raise an `eshell-pipe-broken' signal (this
                   ;; is analogous to SIGPIPE on POSIX systems).  In this case,
                   ;; set the command status to some non-zero value to indicate
                   ;; an error; to match GNU/Linux, we use 141, which the
                   ;; numeric value of SIGPIPE on GNU/Linux (13) with the high
                   ;; bit (2^7) set.
                   (when (memq (*eshell-in-pipeline-p*) '(#f () last))
                     (eshell-set-exit-info 141))
                   (set! handled-error #t)
                   #f)
                  (else
                   (when (memq (*eshell-in-pipeline-p*) '(#f () last))
                     (eshell-set-exit-info 1))
                   (let ((msg (error-message-string e)))
                     (unless (%non-nil? form-p)
                       (let* ((fname (%eshell-function-name-of func-or-form))
                              (prog-name (string-trim-left
                                          (if (symbol? fname)
                                              (symbol-name fname)
                                              (format #f "~a" fname))
                                          "eshell/")))
                         msg))
                     (errprint msg))
                   (set! handled-error #t)
                   #f))
          (let ((value
                 (save-current-buffer
                  (lambda ()
                    (if (%non-nil? form-p)
                        (eshell--eval func-or-form)
                        (if (symbol? func-or-form)
                            (let* ((info (eshell-alias-function-info
                                          func-or-form)))
                              (if info
                                  (apply (car info) args)
                                  ;; Emacs `apply's the symbol's function
                                  ;; cell.  A command's is `command-api` in
                                  ;; this tree (the command table, not
                                  ;; `current-module', is where a command
                                  ;; name is reachable); other symbols are
                                  ;; Scheme bindings in the current module.
                                  (let ((record (command-record-named
                                                 (symbol->string
                                                  func-or-form))))
                                    (if record
                                        (apply (or (command-api record)
                                                   (error "Not a function: ~a"
                                                          func-or-form))
                                               args)
                                        (apply (eval func-or-form
                                                     (current-module))
                                               args)))))
                            (apply func-or-form args)))))))
            (set! result value)
            (when (%non-nil? value)
              (printer value))
            value))))

    (define (%eshell-function-name-of func)
      (cond ((symbol? func) func)
            ((procedure? func) (or (procedure-name func) func))
            (else func)))

    (define (eshell-apply* printer errprint func args)
      "Call FUNC, with ARGS, trapping errors and return them as output.
PRINTER and ERRPRINT are functions to use for printing regular
messages and errors, respectively."
      (eshell-exec-lisp printer errprint func args #f))

    (define (eshell-funcall* printer errprint func . args)
      "Call FUNC, with ARGS, trapping errors and return them as output.
PRINTER and ERRPRINT are functions to use for printing regular
messages and errors, respectively."
      (eshell-apply* printer errprint func args))

    (define (eshell-eval* printer errprint form)
      "Evaluate FORM, trapping errors and returning them.
PRINTER and ERRPRINT are functions to use for printing regular
messages and errors, respectively."
      (eshell-exec-lisp printer errprint form #f #t))

    (define (eshell-apply func args)
      "Call FUNC, with ARGS, trapping errors and return them as output.
Print the result using `eshell-print'; if an error occurs, print
it via `eshell-error'."
      (eshell-apply* eshell-print eshell-error func args))

    (define (eshell-funcall func . args)
      "Call FUNC, with ARGS, trapping errors and return them as output.
Print the result using `eshell-print'; if an error occurs, print
it via `eshell-error'."
      (eshell-apply func args))

    (define (eshell-eval form)
      "Evaluate FORM, trapping errors and returning them.
Print the result using `eshell-print'; if an error occurs, print
it via `eshell-error'."
      (eshell-eval* eshell-print eshell-error form))

    (define (eshell-applyn func args)
      "Call FUNC, with ARGS, trapping errors and return them as output.
Print the result using `eshell-printn'; if an error occurs, print it
via `eshell-errorn'."
      (eshell-apply* eshell-printn eshell-errorn func args))

    (define (eshell-funcalln func . args)
      "Call FUNC, with ARGS, trapping errors and return them as output.
Print the result using `eshell-printn'; if an error occurs, print it
via `eshell-errorn'."
      (eshell-applyn func args))

    (define (eshell-evaln form)
      "Evaluate FORM, trapping errors and returning them.
Print the result using `eshell-printn'; if an error occurs, print it
via `eshell-errorn'."
      (eshell-eval* eshell-printn eshell-errorn form))

    (define (eshell/funcall func . args)
      "Eshell built-in command for `funcall' (which see).
This simply calls FUNC with the specified ARGS.  FUNC may be a symbol or
a string naming a Lisp function."
      (when (string? func)
        (set! func (string->symbol func))
        (set! func (eval func (current-module))))
      (if (symbol? func)
          (apply (eval func (current-module)) args)
          (apply func args)))

    (define (eshell-lisp-command object . rest)
      "Insert Lisp OBJECT, using ARGS if a function."
      (let ((args (if (pair? rest) (car rest) #f)))
        (unless (%non-nil? (*eshell-allow-commands*))
          (raise (make-eshell-commands-forbidden 'lisp)))
        (catch 'eshell-external                  ; deferred to an external command
          (lambda ()
            (when (memq (*eshell-in-pipeline-p*) '(#f () last))
              (eshell-set-exit-info 0))
            (let* ((command-form-p
                    (and (symbolp object)
                         (or (functionp object)
                             (%eshell-procedure-variable? object)
                             (eshell-alias-function-info object))))
                   (literal-result (when command-form-p
                                     (get object 'eshell-literal-result)))
                   (result #f)
                   (worker-result #f)
                   (printer
                    (lambda (obj)
                      (set! worker-result
                            (cond
                             ((and (not (%non-nil? literal-result))
                                   (eshell-worker-p obj))
                              obj)
                             ((and (not (%non-nil? literal-result))
                                   (memq (*eshell-in-pipeline-p*) '(t last))
                                   (eshell-get-pipe obj))
                              (%eshell-fn-lookup 'eshell-get-pipe))
                             (else
                              (eshell-print-maybe-n obj)
                              #f))))))
              (parameterize ((*eshell-ensure-newline-p* #t))
              (if command-form-p
                  (begin
                    (set!eshell-last-arguments
                     (eshell-convert-args args object))
                    (set!eshell-last-command-name
                     (format "#<function %s>" (symbol-name object))))
                  (begin
                    (set!eshell-last-arguments args)
                    (set!eshell-last-command-name "#<Lisp object>")))
              (set! result
                    (eshell-exec-lisp
                     printer eshell-error-maybe-n
                     object
                     (eshell-last-arguments)
                     (not command-form-p)))
              (when (memq (*eshell-in-pipeline-p*) '(#f () last))
                (eshell-set-exit-info
                 ;; If `eshell-lisp-form-nil-is-failure' is non-nil, Lisp forms
                 ;; that succeeded but have a nil result should have an exit
                 ;; status of 2.
                 (and (%non-nil? (*eshell-lisp-form-nil-is-failure*))
                      (not command-form-p)
                      (= (eshell-last-command-status) 0)
                      (not (%non-nil? result)))
                 result)
                (when (and (%non-nil? (*eshell-lisp-form-nil-is-failure*))
                           (not command-form-p)
                           (not (%non-nil? result)))
                  (set!eshell-last-command-status 2)))
              worker-result)))
          (lambda (key val) val))))

    (define-obsolete-function-alias eshell-lisp-command*
      eshell-lisp-command "31.1")

    ;;----------------------------------------------------------------
    ;; Seams and evaluator registry setup
    ;;----------------------------------------------------------------

    (*eshell-exit-success-p-function* eshell-exit-success-p)
    (*eshell-set-exit-info-function* eshell-set-exit-info)
    (*eshell-term-as-value-function* eshell-term-as-value)
    (*eshell-tail-process-function* eshell-tail-process)

    (eshell-rewrite-command-hook
     (list eshell-rewrite-for-command
           eshell-rewrite-while-command
           eshell-rewrite-if-command
           eshell-rewrite-sexp-command
           eshell-rewrite-initial-subcommand
           eshell-rewrite-named-command))
    (eshell-pre-rewrite-command-hook
     (list eshell-no-command-conversion))

    ;; Variable registry: Emacs's unstarred names in generated forms map
    ;; to this library's parameters and buffer-local accessor pairs.
    (define (%reg-param name param)
      (eshell-register-eval-variable! name
        (lambda () (param))
        (lambda (value) (param value))))

    (%reg-param 'eshell-current-handles *eshell-current-handles*)
    (%reg-param 'eshell-ensure-newline-p *eshell-ensure-newline-p*)
    (%reg-param 'eshell-in-pipeline-p *eshell-in-pipeline-p*)
    (%reg-param 'eshell-current-subjob-p *eshell-current-subjob-p*)
    (%reg-param 'eshell-subjob-messages *eshell-subjob-messages*)
    (%reg-param 'eshell-in-subcommand-p *eshell-in-subcommand-p*)
    (%reg-param 'eshell-allow-commands *eshell-allow-commands*)
    (%reg-param 'eshell--command-body *eshell--command-body*)
    (%reg-param 'eshell--test-body *eshell--test-body*)
    (%reg-param 'eshell--local-vars *eshell--local-vars*)
    (%reg-param 'eshell--cmd *eshell--cmd*)
    (%reg-param 'eshell-this-command-hook *eshell-this-command-hook*)
    (%reg-param 'eshell-current-quoted *eshell-current-quoted*)

    (eshell-register-eval-function! 'symbol-value
      (lambda (symbol) (%eshell-symbol-target-value symbol)))

    (define (%reg-accessor name getter setter)
      (eshell-register-eval-variable! name
        (lambda () (getter))
        (lambda (value) (setter value))))

    (%reg-accessor 'eshell-foreground-command eshell-foreground-command
                   set!eshell-foreground-command)
    (%reg-accessor 'eshell-background-commands eshell-background-commands
                   set!eshell-background-commands)
    (%reg-accessor 'eshell-command-name eshell-command-name
                   set!eshell-command-name)
    (%reg-accessor 'eshell-command-arguments eshell-command-arguments
                   set!eshell-command-arguments)
    (%reg-accessor 'eshell-last-arguments eshell-last-arguments
                   set!eshell-last-arguments)
    (%reg-accessor 'eshell-last-command-name eshell-last-command-name
                   set!eshell-last-command-name)
    (%reg-accessor 'eshell-last-command-status eshell-last-command-status
                   set!eshell-last-command-status)
    (%reg-accessor 'eshell-last-command-result eshell-last-command-result
                   set!eshell-last-command-result)
    (%reg-accessor 'eshell-complex-commands eshell-complex-commands
                   set!eshell-complex-commands)
    (%reg-accessor 'eshell-subcommand-bindings eshell-subcommand-bindings
                   set!eshell-subcommand-bindings)

    (eshell-register-eval-variable! 'default-directory
      (lambda () (default-directory))
      (lambda (value)
        (set-buffer-local-value! (current-buffer) 'default-directory
                                 value)))

    ;; The eshell/ alias functions in this library are registered here,
    ;; as each library's own are in theirs (Emacs finds them through
    ;; `symbol-file' and the obarray).
    (eshell-register-alias-function! "which" eshell/which)
    (eshell-register-alias-function! "funcall" eshell/funcall)
))
