(define-library (schemacs ehelp)
  ;; GNU Emacs's `lisp/ehelp.el' - the electric-help facility.
  ;;
  ;; Partial port: `with-electric-help' is carried using the help window
  ;; plumbing (`with-help-window`), and the electric-help map/mode and
  ;; commands are carried where the primitives exist.  `Electric-command-loop'
  ;; (electric.el) is not ported - this tree's command loop owns dispatch -
  ;; so `with-electric-help` displays the help buffer and returns instead of
  ;; entering an electric command loop.  Named gap: interactive electric
  ;; scrolling/retaining in `*Help*' is done through ordinary help-mode
  ;; commands there.

  (import (scheme base)
          (only (guile) catch throw)
          (only (schemacs custom) define-custom defgroup)
          (only (schemacs core easy-mmode) define-minor-mode)
          (only (schemacs core syntax-macros) when-e)
          (only (schemacs buffer)
                current-buffer get-buffer-create erase-buffer
                with-current-buffer set!buffer-read-only buffer-local-value
                set-buffer-local-value! major-mode set!major-mode
                mode-name set!mode-name)
          (only (schemacs editfns) insert message point-min)
          (only (schemacs subr) with-temp-buffer add-hook remove-hook run-hooks)
          (only (schemacs keymap) define-key keymapp make-sparse-keymap)
          (only (schemacs help) with-help-window)
          (only (schemacs print) *standard-output*)
          (only (schemacs view) view-mode)
          (only (schemacs keyboard) *unread-command-events* this-command-keys)
          (only (schemacs command) define-command call-interactively)
          (only (schemacs fns) mapconcat)
          (only (schemacs character) kbd)
          (only (schemacs keymap) single-key-description)
          )

  (export electric-help-form-to-execute electric-help-shrink-window
          electric-help-mode-hook electric-help-map electric-help-mode
          with-electric-help electric-help-command-loop electric-help-exit
          electric-help-retain electric-help-undefined electric-help-help)

  (begin

    (define *electric-help-form-to-execute* (make-parameter #f))
    (define electric-help-form-to-execute
      (lambda args
        (if (pair? args)
            (*electric-help-form-to-execute* (car args))
            (*electric-help-form-to-execute*))))

    (defgroup electric-help ()
      "Electric help facility."
      :version "21.1"
      :group 'help)

    (define-custom *electric-help-shrink-window* #t
      "If set, adjust help window sizes to buffer sizes when displaying help."
      :type 'boolean
      :group 'electric-help)

    (define-custom electric-help-mode-hook '()
      "Hook run by `with-electric-help' after initializing the buffer."
      :type 'hook
      :group 'electric-help)

    (define (electric-help-mode)
      "`with-electric-help' temporarily places its buffer in this mode.
\(On exit from `with-electric-help', the original `major-mode' is restored.)"
      (set!buffer-read-only (current-buffer) #t)
      (set-buffer-local-value! (current-buffer) 'electric-help-orig-major-mode
                               (major-mode))
      (set!mode-name "Help")
      (set!major-mode 'help-mode))

    (define (with-electric-help thunk . rest)
      "Pop up an \"electric\" help buffer.
THUNK is a function of no arguments which is called to initialize the
contents of BUFFER.  BUFFER defaults to `*Help*'.  BUFFER will be
erased before THUNK is called unless NOERASE is non-nil.  THUNK will
be called while BUFFER is current and with `standard-output' bound to
the buffer specified by BUFFER.

If THUNK returns nil, we display BUFFER starting at the top, and shrink
the window to fit.  If THUNK returns non-nil, we don't do those things."
      (let* ((buffer (get-buffer-create
                      (or (and (pair? rest) (car rest)) "*Help*")))
             (noerase (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (with-help-window buffer
          (with-current-buffer buffer
            (unless noerase (erase-buffer))
            (parameterize ((*standard-output* buffer))
              (thunk))))))

    (define (electric-help-command-loop)
      ;; Named gap: Electric-command-loop is not ported.
      (throw 'exit #t))

    (define-command (electric-help-exit)
      "Exit `with-electric-help', restoring the previous window/buffer configuration.
\(The *Help* buffer will be buried.)"
      (interactive)
      (throw 'exit #t))

    (define-command (electric-help-retain)
      "Exit `with-electric-help', retaining the current window/buffer configuration.
\(The *Help* buffer will not be selected, but \\[switch-to-buffer-other-window] RET
will select it.)"
      (interactive)
      (throw 'exit '(retain)))

    (define-command (electric-help-undefined)
      (interactive)
      (error "~a is undefined -- Press ~a to exit"
             (mapconcat single-key-description (this-command-keys) " ")
             "q"))

    (define-command (electric-help-help)
      (interactive)
      (message "%s" "SPC scrolls up, DEL scrolls down, q exits burying help buffer, r exits"))

    (define electric-help-map (make-sparse-keymap))

    (define help-char 8)
    (define-key electric-help-map (kbd "q") electric-help-exit)
    (define-key electric-help-map (kbd "Q") electric-help-exit)
    (define-key electric-help-map (kbd "r") electric-help-retain)
    (define-key electric-help-map (kbd "R") electric-help-retain)
    (define-key electric-help-map (kbd "?") electric-help-help)))
