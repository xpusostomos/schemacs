(define-library (schemacs eshell eshell)
  ;; GNU Emacs's `lisp/eshell/eshell.el' in the file's order.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;   * Options are starred `define-custom' parameters, read by calling;
  ;;     the hooks keep Emacs's unstarred names.
  ;;   * `eshell-command-mode-exit' calls the `esh-hist' functions through
  ;;     the seams `*eshell-add-input-to-history-function*' and
  ;;     `*eshell--save-history-function*': `em-hist' installs them when
  ;;     that module is ported.  Until then the hooks are no-ops.
  ;;   * `eshell-command-result''s optional STATUS-VAR is a symbol in
  ;;     Emacs and is written with `set'; this tree has symbol variables
  ;;     only through the default-value table, so it is written with
  ;;     `set-default' (readable with `default-value').
  ;;   * `temp-buffer-resize-mode' and `resize-temp-buffer-window' are
  ;;     not ported (the mode is off by default); the branch is omitted.
  ;;   * `eshell-load-hook' is run at the end of the library; there is
  ;;     no `provide' counterpart.

  (import
    (scheme base)
    (only (guile) while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros) when-e unless-e cond-e)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core byte-run)
          define-obsolete-function-alias make-obsolete-variable)
    (only (schemacs core timer) run-at-time)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs data) symbolp set-default)
    (only (schemacs subr) run-hooks ignore with-temp-buffer)
    (only (schemacs character) kbd)
    (only (schemacs editfns)
          format message point-min point-max goto-char bobp bolp
          buffer-substring buffer-string save-excursion)
    (only (schemacs buffer)
          current-buffer with-current-buffer generate-new-buffer
          get-buffer-create get-buffer buffer-live-p set-buffer
          rename-buffer)
    (only (schemacs cmds) delete-char)
    (only (schemacs simple) count-lines)
    (only (schemacs files) kill-buffer rename-uniquely)
    (only (schemacs window)
          pop-to-buffer display-buffer display-buffer--same-window-action
          save-selected-window)
    (only (schemacs frame) select-window)
    (only (schemacs minibuffer)
          read-from-minibuffer minibuffer-with-setup-hook
          minibuffer-prompt-end exit-minibuffer
          shell-command--same-buffer-confirm)
    (only (schemacs keyboard) abort-recursive-edit)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs eshell esh-util)
          eshell-debug-command-start eshell-subgroups)
    (only (schemacs eshell esh-module)
          eshell-using-module eshell-unload-extension-modules
          eshell-unload-modules)
    (only (schemacs eshell esh-proc)
          eshell-wait-for-processes eshell-round-robin-kill)
    (only (schemacs eshell esh-cmd)
          eshell-foreground-command eshell-background-commands
          eshell-eval-command eshell-parse-command eshell-do-eval
          eshell-last-command-status)
    (only (schemacs eshell esh-mode)
          eshell-mode *eshell-non-interactive-p*))

  (export
   *eshell-buffer-name* *eshell-command-async-buffer*
   eshell-load-hook eshell-unload-hook
   eshell-command-mode eshell-command-mode-map eshell-command-mode-exit
   eshell-return-exits-minibuffer eshell-read-command
   eshell-command-buffer-name-async eshell-command-buffer-name-sync
   eshell eshell-command eshell-command-result eshell-unload-function
   *eshell-add-input-to-history-function*
   *eshell--save-history-function*)

  (begin

    (define (%nil? x)
      (or (not x) (null? x)))

    (define (%cadr x)
      (and (pair? x) (pair? (cdr x)) (cadr x)))

    (defgroup eshell ()
      "Command shell implemented entirely in Emacs Lisp.
It invokes no external processes beyond those requested by the
user, and is intended to be a functional replacement for command
shells such as bash, zsh, rc, 4dos."
      :link '(info-link "(eshell)Top")
      :version "21.1"
      :group 'applications)

    ;;--------------------------------------------------------------
    ;; User Options
    ;;--------------------------------------------------------------

    (define-custom eshell-load-hook '()
      "A hook run once Eshell has been loaded."
      :type 'hook
      :group 'eshell)

    (define-custom eshell-unload-hook '()
      "A hook run when Eshell is unloaded from memory."
      :type 'hook
      :group 'eshell)
    (make-obsolete-variable 'eshell-unload-hook #f "30.1")

    (define-custom *eshell-buffer-name* "*eshell*"
      "The basename used for Eshell buffers.
This is the default name used when running `eshell'.

With a numeric prefix argument to `eshell', the buffer name will
be the value of this variable followed by the number.  For
example, with the numeric prefix argument 2, the buffer would be
named \"*eshell*<2>\"."
      :type 'string
      :group 'eshell)

    (define-custom *eshell-command-async-buffer* 'confirm-new-buffer
      "What to do when the output buffer is used by another shell command.
This option specifies how to resolve the conflict where a new command
wants to direct its output to the buffer whose name is stored
in `eshell-command-buffer-name-async', but that buffer is already
taken by another running shell command.

The value `confirm-kill-process' is used to ask for confirmation before
killing the already running process and running a new process in the
same buffer, `confirm-new-buffer' for confirmation before running the
command in a new buffer with a name other than the default buffer name,
`new-buffer' for doing the same without confirmation,
`confirm-rename-buffer' for confirmation before renaming the existing
output buffer and running a new command in the default buffer,
`rename-buffer' for doing the same without confirmation."
      :type '(choice (const :tag "Confirm killing of running command"
                            confirm-kill-process)
                     (const :tag "Confirm creation of a new buffer"
                            confirm-new-buffer)
                     (const :tag "Create a new buffer"
                            new-buffer)
                     (const :tag "Confirm renaming of existing buffer"
                            confirm-rename-buffer)
                     (const :tag "Rename the existing buffer"
                            rename-buffer))
      :group 'eshell
      :version "31.1")

    ;;--------------------------------------------------------------
    ;; Running Eshell
    ;;--------------------------------------------------------------

    (define-command (eshell . rest)
      "Create an interactive Eshell buffer.
Start a new Eshell session, or switch to an already active
session.  Return the buffer selected (or created).

With a nonnumeric prefix arg, create a new session.

With a numeric prefix arg (as in \\[universal-argument] 42 \\[eshell]), switch
to the session with that number, or create it if it doesn't
already exist.

The buffer name used for Eshell sessions is determined by the
value of `eshell-buffer-name', which see.

Eshell is a shell-like command interpreter.  For more
information on Eshell, see Info node `(eshell)Top'."
      (interactive (list (current-prefix-arg)))
      (let ((arg (if (pair? rest) (car rest) #f)))
        (cl-assert (not (%nil? (*eshell-buffer-name*))))
        (let ((buf (cond ((number? arg)
                          (get-buffer-create
                           (format "%s<%d>" (*eshell-buffer-name*) arg)))
                         ((not (%nil? arg))
                          (generate-new-buffer (*eshell-buffer-name*)))
                         (else
                          (get-buffer-create (*eshell-buffer-name*))))))
          (cl-assert (and buf (buffer-live-p buf)))
          (pop-to-buffer
           buf
           (append display-buffer--same-window-action
                   '((category . comint))))
          (unless (derived-mode-p 'eshell-mode)
            (eshell-mode))
          buf)))

    ;; The two `esh-hist' entry points are seams: `em-hist' installs
    ;; them when that module is ported.
    (define *eshell-add-input-to-history-function*
      (make-parameter #f))
    (define *eshell--save-history-function*
      (make-parameter #f))

    (define-command (eshell-command-mode-exit)
      "Exit the `eshell-command-mode' minibuffer and save Eshell history."
      (interactive)
      (when (eshell-using-module 'eshell-hist)
        (let ((add (*eshell-add-input-to-history-function*)))
          (if add
              (add (buffer-substring (minibuffer-prompt-end) (point-max)))
              #f))
        (let ((save (*eshell--save-history-function*)))
          (if save (save) #f)))
      (exit-minibuffer))

    (define eshell-command-mode-map
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "C-g") 'abort-recursive-edit)
        (define-key map (kbd "C-m") 'eshell-command-mode-exit)
        (define-key map (kbd "C-j") 'eshell-command-mode-exit)
        (define-key map (kbd "C-M-m") 'eshell-command-mode-exit)
        map))

    (define-minor-mode eshell-command-mode
      "Minor mode for `eshell-command' input.
\\{eshell-command-mode-map}"
      :keymap eshell-command-mode-map)

    (define-obsolete-function-alias eshell-return-exits-minibuffer
      eshell-command-mode "28.1")

    (define (eshell-read-command . rest)
      "Read an Eshell command from the minibuffer, prompting with PROMPT."
      (let ((prompt (if (and (pair? rest) (not (%nil? (car rest))))
                        (car rest)
                        "Emacs shell command: ")))
        (parameterize ((*eshell-non-interactive-p* #t))
          ;; Enable `eshell-mode' only in this minibuffer.
          (minibuffer-with-setup-hook
           (lambda ()
             (eshell-mode)
             (eshell-command-mode 1))
           (lambda ()
             (read-from-minibuffer prompt))))))

    (define eshell-command-buffer-name-async
      "*Eshell Async Command Output*")
    (define eshell-command-buffer-name-sync
      "*Eshell Command Output*")

    (define-command (eshell-command command . rest)
      "Execute the Eshell command string COMMAND.
If OUTPUT-TARGET is t (interactively, with the prefix argument), write
the command's standard output to the current buffer at point.  If nil,
write the output to a new output buffer.  For any other value, output to
that Eshell target (see `eshell-get-target').

ERROR-TARGET is similar to OUTPUT-TARGET, except that it controls where
to write standard error, and a nil value means to write standard error
to the same place as standard output.  (To suppress standard error, you
can write to the Eshell virtual target \"/dev/null\".)

When \"&\" is added at end of command, the command is async and its
output appears in a specific buffer.  You can customize
`eshell-command-async-buffer' to specify what to do when this output
buffer is already taken by another running shell command."
      (interactive (list (eshell-read-command)
                         (if (current-prefix-arg) #t #f)))
      (let ((output-target (if (pair? rest) (car rest) #f))
            (error-target (if (and (pair? rest) (pair? (cdr rest)))
                              (cadr rest)
                              #f)))
        (save-excursion
          (let* ((stdout (cond ((eq? output-target #t) (current-buffer))
                               ((%nil? output-target) #t)
                               (else output-target)))
                 (stderr (if (eq? error-target #t)
                             (current-buffer)
                             error-target))
                 (buf (set-buffer (generate-new-buffer " *eshell cmd*"))))
            (parameterize ((*eshell-non-interactive-p* #t))
              (eshell-mode)
              (let* ((form (list 'eshell-with-handles
                                 (list (list 'quote stdout)
                                       (list 'quote 'insert)
                                       (list 'quote stderr)
                                       (list 'quote 'insert))
                                 (list 'let
                                       (list (list 'eshell-current-subjob-p))
                                       (eshell-parse-command command))))
                     (proc (eshell-eval-command form command))
                     (async (and (pair? proc)
                                 (eq? (car proc) ':eshell-background)))
                     (bufname (cond ((not (eq? stdout #t)) #f)
                                    (async eshell-command-buffer-name-async)
                                    (else eshell-command-buffer-name-sync)))
                     (unique #f))
                (when bufname
                  (when (buffer-live-p (get-buffer bufname))
                    (cond
                     ((with-current-buffer (get-buffer bufname)
                        (and (%nil? (eshell-foreground-command))
                             (%nil? (eshell-background-commands))))
                      ;; The old buffer is done executing; kill it so we can
                      ;; take its place.
                      (kill-buffer bufname))
                     ((eq? (*eshell-command-async-buffer*)
                           'confirm-kill-process)
                      (shell-command--same-buffer-confirm "Kill it")
                      (with-current-buffer (get-buffer bufname)
                        ;; Stop all the processes in the old buffer (there may
                        ;; be several).
                        (eshell-round-robin-kill))
                      (kill-buffer bufname))
                     ((eq? (*eshell-command-async-buffer*)
                           'confirm-new-buffer)
                      (shell-command--same-buffer-confirm "Use a new buffer")
                      (set! unique #t))
                     ((eq? (*eshell-command-async-buffer*) 'new-buffer)
                      (set! unique #t))
                     ((eq? (*eshell-command-async-buffer*)
                           'confirm-rename-buffer)
                      (shell-command--same-buffer-confirm "Rename it")
                      (with-current-buffer (get-buffer bufname)
                        (rename-uniquely)))
                     ((eq? (*eshell-command-async-buffer*) 'rename-buffer)
                      (with-current-buffer (get-buffer bufname)
                        (rename-uniquely)))))
                  (rename-buffer bufname unique))
                ;; things get a little coarse here, since the desire is to
                ;; make the output as attractive as possible, with no
                ;; extraneous newlines
                (unless async
                  (eshell-wait-for-processes
                   (%cadr (eshell-foreground-command)))
                  (cl-assert (%nil? (eshell-foreground-command)))
                  (goto-char (point-max))
                  (while (and (bolp) (not (bobp)))
                    (delete-char -1)))
                (cl-assert (and buf (buffer-live-p buf)))
                (unless bufname
                  (let ((len (if async
                                 2
                                 (count-lines (point-min) (point-max)))))
                    (cond
                     ((= len 0)
                      (message "(There was no command output)")
                      (kill-buffer buf))
                     ((= len 1)
                      (message "%s" (buffer-string))
                      (kill-buffer buf))
                     (else
                      (save-selected-window
                        (select-window (display-buffer buf))
                        (goto-char (point-min))
                        ;; `temp-buffer-resize-mode' is not ported (off by
                        ;; default); the Emacs resize arm is omitted here.
                        )))))))))))

    (define-command (eshell-command-result command . rest)
      "Execute the given Eshell COMMAND, and return the result.
The result might be any Lisp object.
If STATUS-VAR is a symbol, it will be set to the exit status of the
command.  This is the only way to determine whether the value returned
corresponding to a successful execution."
      (let ((status-var (if (pair? rest) (car rest) #f)))
        ;; a null command produces a null, successful result
        (if (%nil? command)
            (begin
              (if (and status-var (symbolp status-var))
                  (set-default status-var 0)
                  #f)
              #f)
            (with-temp-buffer
              (parameterize ((*eshell-non-interactive-p* #t))
                (eshell-mode)
                (eshell-debug-command-start command)
                (let ((result (eshell-do-eval
                               (list 'eshell-commands
                                     (list 'eshell-command-to-value
                                           (eshell-parse-command command)))
                               #t)))
                  (cl-assert (and (pair? result)
                                  (eq? (car result) 'quote)))
                  (if (and status-var (symbolp status-var))
                      (set-default status-var
                                   (eshell-last-command-status))
                      #f)
                  (%cadr result)))))))

    (define (eshell-unload-function)
      (eshell-unload-extension-modules)
      ;; Wait to unload core modules until after `eshell' has finished
      ;; unloading.  `eshell' depends on several of them, so they can't be
      ;; unloaded immediately.
      (run-at-time 0 #f eshell-unload-modules
                   (reverse (eshell-subgroups 'eshell)) 'core)
      #f)

    (run-hooks eshell-load-hook)))
