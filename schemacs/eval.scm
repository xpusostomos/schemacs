(define-library (schemacs eval)
  ;; This library mirrors GNU Emacs's `src/eval.c', of which the pieces
  ;; the tree needs so far are `funcall' and `run-hook-wrapped'. (The evaluator itself
  ;; is Guile's, the same departure `eval-expression' and `eval-region'
  ;; carry; `called-interactively-p' is `command.scm''s.)
  ;;
  ;; **A function here is a procedure.** Emacs's `Ffuncall` dispatches on
  ;; a symbol (through its function cell) or a function object; a Scheme
  ;; symbol is not applicable, and this tree's keymaps and menu items
  ;; already hold procedures where Emacs holds symbols, so a caller that
  ;; hands `funcall' a symbol is asking for something no Scheme can do.
  ;; It signals rather than guessing at a registry.

  (import (scheme base)
          ;; A hook may be handed over as its parameter object; `hook-value`
          ;; dereferences it and merges a buffer-local half, exactly as the
          ;; `run-hooks` family in `subr.scm` does.
          (only (guile) parameter? procedure-minimum-arity caddr)
          (only (schemacs buffer) hook-value set-variable-alias!)
          ;; The debugger's variables are `cus-start.el`'s entries for this
          ;; file's DEFVARs, and are declared the way every `defcustom` is
          ;; (`debug-on-error`, `debug-ignored-errors`, `debug-on-quit`,
          ;; `debug-on-signal` - `cus-start.el:268-277`).
          (only (schemacs custom) define-custom)
          ;; `signal_quit_p`'s test, and the two record conditions this
          ;; tree signals by name - `<scan-error>` and `<search-failed>` -
          ;; which take the place of the C's `error-conditions` property
          ;; for those two. See `%debug-conditions`.
          (only (schemacs command) quit-condition?
                command-record-named command-value-of)
          (only (schemacs search) string-match)
          ;; `skip_debugger` asks `error-message-string` for the message a
          ;; regexp element of `debug-ignored-errors` is matched against
          ;; (`print.c:1037`), and the condition system's descriptor and
          ;; condition-type lookup give the debugger the same condition
          ;; lattice `signal_or_quit` reads from `error-conditions`.
          (only (schemacs subr) error-message-string error-type-p)
          (only (schemacs errors) %condition-descriptor
                %condition-object? %condition-symbol
                *condition-case-debugger-function*))

  (export funcall func-arity defvaralias run-hook-wrapped
          *inhibit-debugger* debug-on-error debug-ignored-errors
          debug-on-quit debug-on-signal *debugger*
          *debugger-may-continue*
          signal-quit-p wants-debugger skip-debugger maybe-call-debugger)

  (begin

    (define (funcall function . arguments)
      ;; GNU Emacs's `funcall' (`eval.c:3185`): "Call first argument as
      ;; a function, passing remaining arguments to it. Return the value
      ;; that function returns."
      ;;--------------------------------------------------------------
      (apply function arguments))

    (define (func-arity function)
      ;; GNU Emacs's `func-arity' (`eval.c:3476'): "Return minimum and
      ;; maximum number of args allowed for FUNCTION. FUNCTION must be a
      ;; function of some kind. The returned value is a cons cell
      ;; (MIN . MAX). MIN is the minimum number of args. MAX is the
      ;; maximum number, or the symbol `many', for a function with
      ;; `&rest' args, or `unevalled' for a special form."
      ;;
      ;; A function here is a procedure, so `procedure-minimum-arity'
      ;; answers Guile's `(required optional rest?)' list; a symbol
      ;; naming a command resolves through the command table (Emacs's
      ;; function cell), and another symbol is no function at all.
      ;;--------------------------------------------------------------
      (cond
       ((procedure? function)
        (let ((arity (procedure-minimum-arity function)))
          (cons (car arity)
                (if (caddr arity)
                    'many
                    (+ (car arity) (cadr arity))))))
       ((symbol? function)
        (let ((record (command-record-named function)))
          (if record
              (func-arity (command-value-of record))
              (error "Invalid function: ~a" function))))
       (else
        (error "Invalid function: ~a" function))))

    (define (defvaralias new-alias base-variable . rest)
      ;; GNU Emacs's `defvaralias' (`eval.c:631'): "Make NEW-ALIAS a
      ;; variable alias for symbol BASE-VARIABLE. ... The return value
      ;; is BASE-VARIABLE."  Here a variable is a buffer slot or a
      ;; parameter rather than a symbol cell; the slot aliases live in
      ;; `(schemacs buffer)''s table, which both of its accessors
      ;; resolve.  The C's docstring copy and its losing-value warning
      ;; are not carried; a parameter is aliased by sharing its object
      ;; (`define-obsolete-variable-alias`).
      ;;--------------------------------------------------------------
      (unless (symbol? new-alias)
        (error "Wrong type argument: symbolp, ~a" new-alias))
      (unless (symbol? base-variable)
        (error "Wrong type argument: symbolp, ~a" base-variable))
      (set-variable-alias! new-alias base-variable))

    (define (run-hook-wrapped hook wrap-function . args)
      ;; GNU Emacs's `run-hook-wrapped' (`eval.c:2981'): "Run HOOK,
      ;; passing each function through WRAP-FUNCTION. I.e. instead of
      ;; calling each function FUN directly with arguments ARGS, it
      ;; calls WRAP-FUNCTION with arguments FUN and ARGS. As soon as a
      ;; call to WRAP-FUNCTION returns non-nil, `run-hook-wrapped'
      ;; aborts and returns that value."
      ;;
      ;; HOOK is the hook's *value* - the list of procedures - for the
      ;; reason `(schemacs subr)'s `run-hooks' family takes it so: a
      ;; hook is a parameter here, and its value is what is to hand. A
      ;; hook that is one procedure is treated as a one-element list,
      ;; as `run_hook_with_args' does with a FUNCTIONP value. A
      ;; *parameter* is dereferenced first.
      ;;--------------------------------------------------------------
      (let ((hook (if (parameter? hook) (hook-value hook) hook)))
        (let loop ((rest (cond ((not hook) '())
                               ((procedure? hook) (list hook))
                               (else hook))))
          (cond ((null? rest) #f)
                (else
                 (let ((value (apply wrap-function (car rest) args)))
                   (if value value (loop (cdr rest)))))))))

    ;;----------------------------------------------------------------
    ;; The debugger's variables, and `maybe_call_debugger' - `eval.c'
    ;;----------------------------------------------------------------
    ;;
    ;; GNU Emacs calls the debugger from `signal_or_quit' when the signal
    ;; is about to run the command loop's own `error' handler
    ;; (`eval.c:2043-2061'), and asks `maybe_call_debugger' whether to
    ;; (`:2217'). The decision is here; the debugger itself - the
    ;; `*Backtrace*' buffer and its commands - is `(schemacs core
    ;; debug)', which installs `*debugger*' as it loads. The variable is
    ;; `Vdebugger' and is what `loadup.el:569`'s `(setq debugger #'debug)'
    ;; sets; a parameter is how one library hands a procedure to another
    ;; in this tree (the seam rule), and #f - no debugger loaded - is not
    ;; a value Emacs has.
    ;;--------------------------------------------------------------

    (define *inhibit-debugger* (make-parameter #f))
    ;; ^ GNU Emacs's `inhibit-debugger' (`eval.c:4479`): "Non-nil means
    ;; never enter the debugger. Normally set while the debugger is
    ;; already active, to avoid recursive invocations."

    (define-custom debug-on-error #f
      "Non-nil means enter debugger if an error is signaled.
Does not apply to errors handled by `condition-case' or those
matched by `debug-ignored-errors'.
If the value is a list, an error only means to enter the debugger
if one of its condition symbols appears in the list.
When you evaluate an expression interactively, this variable
is temporarily non-nil if `eval-expression-debug-on-error' is non-nil.
The command `toggle-debug-on-error' toggles this.
See also the variable `debug-on-quit' and `inhibit-debugger'."
      :type '(choice (const :tag "off")
                     (repeat :menu-tag "When" :value (nil)
                             (symbol :format "%v"))
                     (const :tag "always" t))
      :group 'debug)

    (define-custom debug-ignored-errors
      ;; `bindings.el:1042''s default list. It is the STANDARD here,
      ;; beside the declaration - a `setq' after it left the standard
      ;; empty and `customize-rogue' reported the option at startup.
      '(beginning-of-line beginning-of-buffer end-of-line
        end-of-buffer end-of-file buffer-read-only
        file-supersession mark-inactive
        user-error)
      "List of errors for which the debugger should not be called.
Each element may be a condition-name or a regexp that matches error messages.
If any element applies to a given error, that error skips the debugger
and just returns to top level.
If you invoke Emacs with --debug-init, and want to remove some
elements from the default value of this variable, use `setq' to
change the value of the variable to a new list, rather than `delq'
to remove some errors from it.
This overrides the variable `debug-on-error'.
It does not apply to errors handled by `condition-case'."
      :type '(repeat (choice symbol regexp))
      :group 'debug)

    (define-custom debug-on-quit #f
      "Non-nil means enter debugger if quit is signaled (C-g, for example).
Does not apply if quit is handled by a `condition-case'."
      :type 'boolean
      :group 'debug)

    (define-custom debug-on-signal #f
      "Non-nil means call the debugger regardless of condition handlers.
Note that `debug-on-error', `debug-on-quit' and friends
still determine whether to handle the particular condition."
      :type 'boolean
      :group 'debug)

    (define *debugger* (make-parameter #f))
    ;; ^ `Vdebugger' (`eval.c:4524`): "Function to call to invoke debugger."
    ;; `(schemacs core debug)` sets it to `debug` as it loads, which is
    ;; `loadup.el:569`'s line. Emacs's default is `debug-early`, a
    ;; bootstrap dump-backtrace function; there is no dump here.

    (define *debugger-may-continue* (make-parameter #t))
    ;; ^ `debugger-may-continue' (`eval.c:4535`): "Non-nil means debugger
    ;; may continue execution. This is nil when the debugger is called
    ;; under circumstances where it might not be safe to continue." The C
    ;; binds it nil when the debugger is entered during a redisplay; this
    ;; tree does not enter the debugger from a redisplay at all
    ;; (`debug`'s `*inhibit-redisplay*' guard is Emacs's own first test),
    ;; so the value is always Emacs's true one.

    (define %debug-conditions-by-message
      ;; The stand-in for `error-conditions` on the signals this tree
      ;; makes with a plain `error` and an Emacs message. Each pair is
      ;; one message this tree really raises, and the condition name
      ;; Emacs's own signal of it carries - the names `bindings.el`'s
      ;; default `debug-ignored-errors` lists.
      ;;
      ;; Emacs's list also names `beginning-of-line`, `end-of-line`,
      ;; `end-of-file` and `file-supersession`; this tree has no signal
      ;; that carries those messages (its beginning/end of line do not
      ;; signal, its reader is Guile's, and there is no file
      ;; supersession check), so there is nothing for them to match.
      ;;
      ;; The messages are the ones `cmds.scm`'s `%move-point`,
      ;; `simple.scm`'s bounds commands, `buffer.scm`'s
      ;; `barf-if-buffer-read-only` and `editfns.scm`'s `region_limit`
      ;; make. Catching a bounds error by its message is the adaptation
      ;; `kill-whole-line` already documents for the same reason.
      ;;--------------------------------------------------------------
      '(("Beginning of buffer" . beginning-of-buffer)
        ("End of buffer" . end-of-buffer)
        ("Buffer is read-only" . buffer-read-only)
        ("The mark is not active now" . mark-inactive)
        ("The mark is not set now, so there is no region" . mark-inactive)
        ("The mark is not set now" . mark-inactive)))

    (define (%debug-conditions condition)
      ;; GNU Emacs's `conditions = Fget (real_error_symbol,
      ;; Qerror_conditions)` (`eval.c:1979`): the condition names an
      ;; error belongs to, which `wants_debugger` and `skip_debugger`
      ;; both walk.
      ;;
      ;; A condition object carries its symbol, and the registry answers
      ;; `error-conditions`; a plain Guile error is Emacs's `error`, with
      ;; the message table below adapting the tree's message-only signals
      ;; to the condition names Emacs would have used.
      ;;--------------------------------------------------------------
      (let* ((descriptor (%condition-descriptor condition))
             (symbol (car descriptor)))
        (if (eq? symbol 'error)
            (let* ((message (error-message-string condition))
                   (named (assoc message %debug-conditions-by-message)))
              (if named
                  (list (cdr named) 'error)
                  '(error)))
            (let ((conditions (error-type-p symbol)))
              (if (pair? conditions) conditions '(error))))))

    (define (signal-quit-p condition)
      ;; GNU Emacs's `signal_quit_p` (`eval.c:2196`): "Say whether SIGNAL
      ;; is a `quit' error (or inherits from it)."
      ;;--------------------------------------------------------------
      (let* ((descriptor (%condition-descriptor condition))
             (symbol (car descriptor))
             (conditions (error-type-p symbol)))
        (or (eq? symbol 'quit)
            (and (pair? conditions) (memq 'quit conditions) #t))))

    (define (wants-debugger list conditions)
      ;; GNU Emacs's `wants_debugger' (`eval.c:2141`): "Return true if
      ;; LIST is a non-nil atom or a list containing one of CONDITIONS."
      ;;--------------------------------------------------------------
      (cond ((not list) #f)
            ((not (pair? list)) #t)
            (else
             (let loop ((cs conditions))
               (cond ((not (pair? cs)) #f)
                     ((memq (car cs) list) #t)
                     (else (loop (cdr cs))))))))

    (define (skip-debugger conditions condition)
      ;; GNU Emacs's `skip_debugger' (`eval.c:2165`): "Return true if an
      ;; error with condition-symbols CONDITIONS, and described by
      ;; SIGNAL-DATA, should skip the debugger according to
      ;; `debugger-ignored-errors'."
      ;;
      ;; A string element is a regexp matched against the error's
      ;; message; anything else is compared with the condition names.
      ;; The message is only computed when a string is reached, as the
      ;; C's `first_string` flag does.
      ;;--------------------------------------------------------------
      (let loop ((tail (debug-ignored-errors)) (message #f))
        (cond
         ((not (pair? tail)) #f)
         (else
          (let ((element (car tail)))
            (cond
             ((string? element)
              (let ((message (or message
                                 (error-message-string condition))))
                (if (string-match element message)
                    #t
                    (loop (cdr tail) message))))
             ((memq element conditions) #t)
             (else (loop (cdr tail) message))))))))

    (define (maybe-call-debugger condition)
      ;; GNU Emacs's `maybe_call_debugger' (`eval.c:2217`): "Call the
      ;; debugger if calling it is currently enabled for CONDITIONS."
      ;; Returns what the debugger answered, through the protocol
      ;; `(schemacs core debug)` documents: `'quit` when it was told to go
      ;; to top level, `'continue` when it ran and execution should go
      ;; on, and #f when it was not entered at all.
      ;;
      ;; Three of the C's tests are not carried, each because the thing
      ;; it tests has no counterpart here: `input_blocked_p` (input is
      ;; never blocked in this editor), `when_entered_debugger <
      ;; num_nonmacro_input_events` (the per-event suppression - the
      ;; debugger's own `debugger--last-error` duplicate check covers the
      ;; case it was added for, the re-signal of an error the debugger
      ;; has just handled), and `Vdebug_on_signal` itself - which the C
      ;; consults in `signal_or_quit` to decide *whether* to call this
      ;; function, and which cannot be honoured here because a condition
      ;; an inner handler caught never reaches the command loop's hook.
      ;;--------------------------------------------------------------
      (let ((conditions (%debug-conditions condition)))
        (if (and (not (*inhibit-debugger*))
                 (if (signal-quit-p condition)
                     (debug-on-quit)
                     (wants-debugger (debug-on-error) conditions))
                 (not (skip-debugger conditions condition))
                 (*debugger*))
            (let ((answer ((*debugger*) 'error condition)))
              (if (eq? answer 'quit) 'quit 'continue))
            #f)))


    ;; `condition-case-unless-debug`'s debugger offer: the macro in
    ;; `(schemacs errors)` calls this with the error descriptor when a
    ;; handler clause names `debug`.
    (*condition-case-debugger-function*
     (lambda (descriptor) (maybe-call-debugger descriptor)))

    ))
