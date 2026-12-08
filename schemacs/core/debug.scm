(define-library (schemacs core debug)
  ;; This library mirrors GNU Emacs's `lisp/emacs-lisp/debug.el': the
  ;; `debug` entry point, its `*Backtrace*' buffer and the commands that
  ;; leave it.
  ;;
  ;; **The reduced debugger, and what "reduced" means.** Emacs's debugger
  ;; can step (`d', `j'), flag frames (`b', `u'), return a value from a
  ;; frame (`r'), evaluate an expression in the debugged frame (`e') and
  ;; break on `debug-on-entry'. Every one of those needs the *evaluator's*
  ;; frames in a form Lisp can walk and re-enter; this tree's evaluator is
  ;; Guile's, so a frame is a stack entry that can be printed and not
  ;; resumed. What is carried is the part that needs only the stack: fill
  ;; `*Backtrace*' from the runtime's frames, enter a recursive edit, and
  ;; `c' or `q' to leave. The commands that are not here are listed with
  ;; what each would need in DEPARTURES.md's 2026-12-01 section.
  ;;
  ;; The *decision* to enter is `maybe-call-debugger`'s in
  ;; `(schemacs eval)`, which is `eval.c`'s file - the C calls the
  ;; debugger from `signal_or_quit`, not from debug.el. This library sets
  ;; `*debugger*` to `debug` as it loads, which is `loadup.el:569`'s
  ;; `(setq debugger #'debug)`.

  (import (scheme base)
          ;; Guile's backtrace machinery. Emacs asks its own evaluator for
          ;; the frames (`backtrace-get-frames`); here the frames are the
          ;; runtime's, taken before the unwinding - the same thing
          ;; `eval-expression`'s `*Backtrace*' has always done.
          (only (guile) display display-backtrace make-stack)
          (only (schemacs eval)
                *debugger* *inhibit-debugger*
                *debugger-may-continue*)
          ;; `debug`'s first guard: "If `inhibit-redisplay` is non-nil
          ;; when this function is called, the debugger will not be
          ;; entered" (`debug.el`). The variable is `xdisp.c`'s.
          (only (schemacs xdisp) *inhibit-redisplay*)
          ;; `recursive-edit` is the command loop's, and `*recursive-edit-exit*`
          ;; is how a command can tell it is inside one (`debugger-quit`'s
          ;; `(= (recursion-depth) 0)` test).
          (only (schemacs keyboard) recursive-edit-1 exit-recursive-edit
                *recursive-edit-exit*)
          (only (schemacs frame) *current-frame* selected-frame
                window-live-p window-buffer selected-window)
          (only (schemacs window) pop-to-buffer quit-window)
          (only (schemacs buffer)
                get-buffer-create current-buffer set-buffer erase-buffer
                with-current-buffer buffer-beg buffer-live-p
                *inhibit-read-only*)
          (only (schemacs editfns)
                insert goto-char point line-end-position char-after message)
          (only (schemacs search) search-forward)
          ;; `forward-char` is `cmds.c`'s command, not `editfns.c`'s.
          (only (schemacs cmds) forward-char)
          (only (schemacs subr) error-message-string)
          (only (schemacs command) define-command)
          (only (schemacs keymap) make-sparse-keymap define-key
                set-keymap-parent)
          (only (schemacs character) kbd)
          (only (schemacs simple) special-mode special-mode-map)
          (only (schemacs core derived) define-derived-mode)
          (only (schemacs custom) define-custom defgroup)
          (only (schemacs print) prin1-to-string))

  (export debug debugger-mode debugger-mode-map debugger-mode-hook
          debugger-continue debugger-quit
          debugger-buffer debugger-value debugger--last-error
          debugger-setup-buffer debugger--insert-header)

  (begin

    (defgroup debugger ()
      "Debugging Emacs."
      :prefix "debugger-"
      :group 'debug)

    ;; ^ GNU Emacs's `debugger` group (`debug.el:33`). The `debug` group
    ;; it belongs to is `cus-edit.el`'s and is not declared here (`defgroup
    ;; debug` is `cus-edit.el:397`); a group need not exist for an option
    ;; to be recorded in it.

    (define-custom *debugger-bury-or-kill* 'bury
      "What to do with the debugger buffer when exiting `debug'.
The value affects the behavior of operations on any window
previously showing the debugger buffer.

nil means that if its window is not deleted when exiting the
  debugger, invoking `switch-to-prev-buffer' will usually show
  the debugger buffer again.

`append' means that if the window is not deleted, the debugger
  buffer moves to the end of the window's previous buffers so
  it's less likely that a future invocation of
  `switch-to-prev-buffer' will switch to the debugger buffer.

`bury' means that if the window is not deleted, its buffer is
  removed from the window's list of previous buffers.  Also, it
  moves the buffer to the end of the frame's buffer list.  This
  value provides the most reliable remedy to not have
  `switch-to-prev-buffer' switch to the debugger buffer again
  without killing the buffer.

`kill' means to kill the debugger buffer."
      :type '(choice (const :tag "Bury" bury)
                     (const :tag "Append" append)
                     (const :tag "Kill" kill)
                     (const :tag "Leave" nil))
      :group 'debugger
      :version "25.1")

    (define-custom debugger-mode-hook '()
      "Hooks run when `debugger-mode' is turned on."
      :type 'hook
      :group 'debugger
      :version "20.3")

    (define debugger-value #f)
    ;; ^ GNU Emacs's `debugger-value' (`debug.el:101`): "Value for
    ;; `debugger-return-value' to return, a var so that it can be bound
    ;; outside of this file's functions". The `r' command that sets it is
    ;; not carried (frame resumption is not), so nothing assigns it; the
    ;; C's `(debugger--duplicate-p args)` arm answers it and so does this
    ;; file's duplicate check.

    (define debugger--last-error #f)
    ;; ^ GNU Emacs's `debugger--last-error' (`debug.el:157`): "Last error
    ;; that the debugger was entered for." `debugger--duplicate-p` reads
    ;; it so that an error that is signalled again after the debugger has
    ;; already run - the `handler-bind` in `eval-expression`, whose
    ;; error then reaches the command loop's handler and would call the
    ;; debugger a second time - answers `debugger-value` instead of
    ;; entering again.

    (define debugger-buffer #f)
    ;; ^ Not a `defvar` in Emacs (the buffer is the `let`-bound
    ;; `debugger-buffer` in `debug`); it is a global here so the tests and
    ;; the back door can name it, and it is the C's own name.

    (define debugger--exit-value 'continue)
    ;; ^ The tree's protocol out of the debugger, where the C has
    ;; `debugger-value` and `top-level`; see `debug`'s docstring and
    ;; DEPARTURES.md. `'quit` means "discard the error, go back to the
    ;; top level", anything else means "let the signal continue".

    (define (debugger--duplicate-p args)
      ;; GNU Emacs's `debugger--duplicate-p' (`debug.el:158`): "Return
      ;; non-nil if ARGS is a duplicate of the last error."
      ;;--------------------------------------------------------------
      (and (pair? args)
           (eq? (car args) 'error)
           (pair? (cdr args))
           (eq? (cadr args) debugger--last-error)))

    (define-command (debugger-continue)
      "Continue, evaluating this expression without stopping."
      (interactive)
      (unless (*debugger-may-continue*)
        (error "Cannot continue"))
      (message "Continuing.")
      (when (*recursive-edit-exit*)
        (set! debugger--exit-value 'continue))
      (exit-recursive-edit))

    (define-command (debugger-quit)
      "Quit debugging and return to the top level."
      (interactive)
      ;; GNU Emacs's `debugger-quit` (`debug.el:773`):
      ;;
      ;;   (if (= (recursion-depth) 0) (quit-window) (top-level))
      ;;
      ;; `top-level` is not ported; what the debugger needs from it is
      ;; "abandon the signal that entered me", and that is the exit value
      ;; the hook in `keyboard.scm` reads. A call at recursion depth 0 has
      ;; no signal to abandon, and takes Emacs's `quit-window` arm.
      ;;--------------------------------------------------------------
      (if (*recursive-edit-exit*)
          (begin
            (set! debugger--exit-value 'quit)
            (exit-recursive-edit))
          (quit-window)))

    (define debugger-mode-map
      ;; GNU Emacs's `debugger-mode-map` (`debug.el:574`), less the
      ;; stepper's keys (`d`, `j`, `b`, `u`, `r`), the frame evaluator
      ;; (`e`, `R`) and `l`: see the library header for why. `c` and `q`
      ;; are the commands that need only the recursive edit.
      ;;
      ;; Its parent is `special-mode-map`, as Emacs's is through
      ;; `backtrace-mode-map` (`backtrace.el:830`), so a printing
      ;; character is suppressed and says "x is undefined".
      ;;--------------------------------------------------------------
      (let ((map (make-sparse-keymap '*debugger-mode-map*)))
        (define-key map (kbd "c") debugger-continue)
        (define-key map (kbd "q") debugger-quit)
        (set-keymap-parent map special-mode-map)
        map))

    (define-derived-mode (debugger-mode special-mode "Debugger"
                                        debugger-mode-map debugger-mode-hook)
      "Mode for debugging Emacs Lisp using a backtrace.

Use \\[debugger-continue] to continue, and \\[debugger-quit] to quit
debugging and return to the top level.

The frames are the Scheme runtime's, and cannot be stepped or resumed;
see the library header.")

    ;; ^ GNU Emacs's `debugger-mode' (`debug.el:624`) derives from
    ;; `backtrace-mode' (`backtrace.el:830`) derives from `special-mode`.
    ;; `backtrace.el` is not ported, so this derives from `special-mode`
    ;; directly - a named placement departure. The C body's
    ;; `kill-buffer-hook` entry (`debug.el:674`, which top-levels when
    ;; the buffer is killed during a recursive edit) is not carried: it
    ;; needs `top-level`, the same gap `debugger-quit` names.

    (define (debugger--insert-header args)
      ;; GNU Emacs's `debugger--insert-header` (`debug.el:384`): "Insert
      ;; the header for the debugger's Backtrace buffer. Include the
      ;; reason for debugger entry from ARGS."
      ;;
      ;; Of the C's arms, the `'error` one is the debugger's, and the
      ;; user-call arm is what `M-x debug` and a direct call make. The
      ;; `'exit`, `'watchpoint`, `'lambda` and `'debug` arms belong to
      ;; the frame-resumption and stepping machinery this port does not
      ;; have.
      ;;
      ;; Emacs prints the *error object* with `prin1` - a Lisp list like
      ;; `(void-variable foo)`. Here the condition is a Guile object, and
      ;; `error-message-string` is how the tree renders one; the header
      ;; says "Scheme error" where Emacs says "Lisp error", the standing
      ;; evaluator departure, which the `*Backtrace*` buffer's old
      ;; eval-expression filler said too.
      ;;--------------------------------------------------------------
      (insert "Debugger entered")
      (let ((kind (and (pair? args) (car args))))
        (cond
         ((eq? kind 'error)
          (insert "--Scheme error: ")
          (insert (error-message-string (cadr args)))
          (insert "\n"))
         ((not kind)
          ;; `(debug)` with no arguments: Emacs prints `args`, which is
          ;; nil, so the line reads "Debugger entered: nil".
          (insert ": ")
          (insert (prin1-to-string args))
          (insert "\n"))
         (else
          (insert ": ")
          (insert (prin1-to-string (if (eq? kind 'nil) (cdr args) args)))
          (insert "\n")))))

    (define (debugger--frames-string stack)
      ;; The frames, as text. Emacs's `backtrace-print` walks its own
      ;; frames; `display-backtrace` writes the runtime's, which is the
      ;; whole of what makes this portable at all.
      ;;--------------------------------------------------------------
      (call-with-port
          (open-output-string)
        (lambda (port)
          (if stack
              (display-backtrace stack port)
              (display "no stack captured\n" port))
          (get-output-string port))))

    (define (debugger-setup-buffer args stack)
      ;; GNU Emacs's `debugger-setup-buffer` (`debug.el:350`):
      ;; "Initialize the `*Backtrace*' buffer for entry to the debugger.
      ;; That buffer should be current already and in `debugger-mode'."
      ;;--------------------------------------------------------------
      (parameterize ((*inhibit-read-only* #t))
        (erase-buffer)
        (debugger--insert-header args)
        (insert (debugger--frames-string stack)))
      ;; "Place point on \"stack frame 0\"" (`debug.el:372`), which is
      ;; what makes the buffer open showing *why* it is there rather than
      ;; its last frame:
      ;;
      ;;   (goto-char (point-min))
      ;;   (search-forward ":" (line-end-position) t)
      ;;   (when (and (< (point) (line-end-position))
      ;;              (= (char-after) ?\s))
      ;;     (forward-char))
      ;;--------------------------------------------------------------
      (goto-char (buffer-beg (current-buffer)))
      (search-forward ":" (line-end-position) #t)
      (when (and (< (point) (line-end-position))
                 (let ((c (char-after (point))))
                   (and c (char=? c #\space))))
        (forward-char)))

    (define-command (debug . args)
      "Enter debugger.  \\<debugger-mode-map>`\\[debugger-continue]' returns from the debugger.
In an interactive session, this switches to a backtrace buffer and shows
the Scheme backtrace of function calls there.

Arguments are mainly for use when this is called from the internals
of the evaluator: `(error CONDITION)` is how the command loop's hook
calls it, and the answer is `'quit` when \\[debugger-quit] was used
and `'continue` otherwise.

If `inhibit-redisplay` is non-nil when this function is called,
the debugger will not be entered."
      (interactive)
      ;; GNU Emacs's `debug` (`debug.el:161`). The C's
      ;; `non-interactive-frame` dump arm (batch mode's stderr backtrace)
      ;; is not carried: there is no batch mode here, and
      ;; `backtrace-on-error-noninteractive` has nothing to act on.
      ;;--------------------------------------------------------------
      (if (or (*inhibit-redisplay*) (debugger--duplicate-p args))
          ;; "Don't really try to enter debugger within an eval from
          ;; redisplay or if we already popped into the debugger for this
          ;; error". The variables the C's `let` shadows - `last-command`,
          ;; `unread-command-events`, `overriding-local-map`, the
          ;; minibuffer depth and so on - are the command loop's normal
          ;; ones here; a key pressed inside the debugger's recursive edit
          ;; is a key like any other, which is what the C allows too once
          ;; its bindings are out of the way.
          debugger-value
          (begin
            (set! debugger--last-error #f)
            (set! debugger--exit-value 'continue)
            (parameterize ((*inhibit-debugger* #t)
                           (*debugger-may-continue* #t))
              (let* ((frame (or (*current-frame*) (selected-frame)))
                     (stack (make-stack #t))
                     (old-buffer (current-buffer))
                     (buffer (get-buffer-create "*Backtrace*")))
                (set! debugger-buffer buffer)
                (message "Entering debugger...")
                (with-current-buffer buffer
                  (debugger-mode)
                  (debugger-setup-buffer args stack))
                (pop-to-buffer buffer)
                (message "")
                (let ((window (selected-window))
                      (result (recursive-edit-1 frame)))
                  ;; The C's unwind-protect: unshow the debugger's window
                  ;; - `quit-restore-window` with `debugger-bury-or-kill`
                  ;; is `quit-window`'s job here, and only its `kill` value
                  ;; can be passed through (the others differ in what
                  ;; `switch-to-prev-buffer` does with the buffer, which is
                  ;; a named departure) - and restore the buffer that was
                  ;; current when the debugger was entered.
                  (when (and (window-live-p window)
                             (eq? (window-buffer window) buffer))
                    (quit-window (eq? (*debugger-bury-or-kill*) 'kill)
                                 window))
                  (when (buffer-live-p old-buffer)
                    (set-buffer old-buffer))
                  ;; `recursive_edit_1`'s three non-value arms: `t` quits
                  ;; (`abort-recursive-edit`'s signal-quit thunk, which
                  ;; this runs so the quit is raised here, outside the
                  ;; edit), a string signals an error, and a function is
                  ;; called. Anything else is the `exit-recursive-edit`
                  ;; value and is ignored.
                  (cond
                   ((procedure? result) (result))
                   ((string? result) (error "%s" result))
                   (else #f)))
                (when (eq? (and (pair? args) (car args)) 'error)
                  (set! debugger--last-error (cadr args)))
                debugger--exit-value)))))

    ;; `loadup.el:569`'s `(setq debugger #'debug)`.
    (*debugger* debug)

    ))
