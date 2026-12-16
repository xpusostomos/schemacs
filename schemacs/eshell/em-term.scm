(define-library (schemacs eshell em-term)
  ;; GNU Emacs's `lisp/eshell/em-term.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom` parameters read by calling;
  ;;     `eshell-term-load-hook` keeps its bare hook name.
  ;;   * `eshell-parent-buffer` is a starred parameter plus a buffer-local
  ;;     accessor pair.
  ;;   * The term interaction is `(schemacs term)`'s port, with the same
  ;;     buffer-local term variables and accessor names.

  (import
    (scheme base)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs fns) %length concat)
    (only (schemacs subr) flatten-tree)
    (only (schemacs buffer)
          current-buffer buffer-local-value set-buffer-local-value!
          generate-new-buffer set-buffer save-current-buffer buffer-live-p
          call-with-buffer-local)
    (only (schemacs window) switch-to-buffer)
    (only (schemacs fileio) file-name-nondirectory)
    (only (schemacs files) kill-buffer)
    (only (schemacs process)
          get-buffer-process set-process-sentinel process-status
          process-exit-status process-buffer)
    (only (schemacs core cl-seq) cl-intersection)
    (only (schemacs eshell esh-util) eshell-stringify-list)
    (only (schemacs eshell esh-io) eshell-interactive-output-p)
    (only (schemacs eshell esh-ext)
          eshell-interpreter-alist set!eshell-interpreter-alist
          eshell-find-interpreter)
    (only (schemacs term)
          term-mode term-exec term-char-mode term-sentinel
          term-set-escape-char term-escape-char
          set!term-escape-char term-term-name set!term-term-name))

  (export eshell-term-initialize eshell-visual-command-p
          eshell-exec-visual eshell-term-sentinel
          *eshell-visual-commands* *eshell-visual-subcommands*
          *eshell-visual-options* *eshell-term-name*
          *eshell-escape-control-x*
          *eshell-destroy-buffer-when-process-dies*
          eshell-term-load-hook
          *eshell-parent-buffer* eshell-parent-buffer
          set!eshell-parent-buffer)

  (begin

    (defgroup eshell-term ()
      "This module causes visual commands (e.g., `vi') to be executed by
the `term' package, which comes with Emacs.  This package handles most
of the ANSI control codes, allowing curses-based applications to run
within an Emacs window.  The variable `eshell-visual-commands' defines
which commands are considered visual in nature."
      :tag "Running visual commands"
      :group 'eshell-module)

    (define-custom eshell-term-load-hook '()
      "A list of functions to call when loading `eshell-term'."
      :version "24.1"
      :type 'hook)

    (define-custom *eshell-visual-commands*
      '("vi" "vim" "nvim"
        "screen" "tmux" "top" "htop"
        "less" "more"
        "lynx" "links" "ncftp"
        "ncmpcpp"
        "mutt" "pine" "tin" "trn" "elm")
      "A list of commands that present their output in a visual fashion.

Commands listed here are run in a term buffer.

See also `eshell-visual-subcommands' and `eshell-visual-options'."
      :type '(repeat string)
      :version "30.1")

    (define-custom *eshell-visual-subcommands* '()
      "An alist of subcommands that present their output in a visual fashion.

An alist of the form

  ((COMMAND1 SUBCOMMAND1 SUBCOMMAND2...)
   (COMMAND2 SUBCOMMAND1 ...))

of commands with subcommands that present their output in a
visual fashion.  A likely entry is

  (\"git\" \"log\" \"diff\" \"show\")

because git shows logs and diffs using a pager by default.

See also `eshell-visual-commands' and `eshell-visual-options'."
      :type '(repeat (cons (string :tag "Command")
                           (repeat (string :tag "Subcommand"))))
      :version "24.4")

    (define-custom *eshell-visual-options* '()
      "An alist of commands that present their output in a visual fashion.
It has this form:

  ((COMMAND1 OPTION1 OPTION2...)
   (COMMAND2 OPTION1 ...))

For example, a sensible entry would be

  (\"git\" \"--help\" \"--paginate\")

because \"git <command> --help\" shows the command's
documentation using a pager, and \"git --paginate <command>\"
always uses a pager for output.

See also `eshell-visual-commands' and `eshell-visual-subcommands'."
      :type '(repeat (cons (string :tag "Command")
                           (repeat (string :tag "Option"))))
      :version "24.4")

    (define-custom *eshell-term-name* "eterm-color"
      "Name to use for the TERM variable when running visual commands."
      :version "24.3"
      :type 'string)

    (define-custom *eshell-escape-control-x* #t
      "If non-nil, allow <C-x> to be handled by Emacs key in visual buffers."
      :type 'boolean)

    (define-custom *eshell-destroy-buffer-when-process-dies* #f
      "If non-nil, term buffers are destroyed after their processes die."
      :version "25.1"
      :type 'boolean)

    (define *eshell-parent-buffer* (make-parameter #f))
    (define (eshell-parent-buffer)
      (buffer-local-value (current-buffer) 'eshell-parent-buffer
                          (*eshell-parent-buffer*)))
    (define (set!eshell-parent-buffer v)
      (set-buffer-local-value! (current-buffer) 'eshell-parent-buffer v))

    (define (eshell-term-initialize)
      "Initialize the `term' interface code."
      (set!eshell-interpreter-alist
       (cons (cons eshell-visual-command-p 'eshell-exec-visual)
             (eshell-interpreter-alist))))

    (define (eshell-visual-command-p command args)
      "Return non-nil when given a visual command."
      (let ((command (file-name-nondirectory command)))
        (and (eshell-interactive-output-p 'all)
             (or (member command (*eshell-visual-commands*))
                 (let ((c (assoc command (*eshell-visual-subcommands*))))
                   (and c (member (car args) (cdr c))))
                 (let ((c (assoc command (*eshell-visual-options*))))
                   (and c (pair? (cl-intersection args (cdr c)
                                                  ':test string=?))))))))

    (define (eshell-exec-visual . args)
      "Run the specified PROGRAM in a terminal emulation buffer."
      (call-with-buffer-local
       'eshell-interpreter-alist '()
       (lambda ()
         (let* ((interp (eshell-find-interpreter (car args) (cdr args)))
                (program (car interp))
                (args (flatten-tree
                       (eshell-stringify-list
                        (append (cdr interp) (cdr args)))))
                (term-buf (generate-new-buffer
                           (concat "*" (file-name-nondirectory program) "*")))
                (eshell-buf (current-buffer)))
           (save-current-buffer
            (lambda ()
              (switch-to-buffer term-buf)
              (term-mode)
              (set!term-term-name (*eshell-term-name*))
              (set!eshell-parent-buffer eshell-buf)
              (term-exec term-buf program program #f args)
              (let ((proc (get-buffer-process term-buf)))
                (if (and proc (eq? 'run (process-status proc)))
                    (set-process-sentinel proc eshell-term-sentinel)
                    (error "Failed to invoke visual command")))
              (term-char-mode)
              (when (*eshell-escape-control-x*)
                (let ((old (term-escape-char)))
                  (set!term-escape-char #f)
                  (term-set-escape-char (integer->char 24))
                  (set!term-escape-char old))))))
         #f)))

    (define (eshell-term-sentinel proc msg)
      "Clean up the buffer visiting PROC."
      (term-sentinel proc msg)
      (when (*eshell-destroy-buffer-when-process-dies*)
        (let ((proc-buf (process-buffer proc)))
          (when (and proc-buf (buffer-live-p proc-buf)
                     (not (eq? 'run (process-status proc)))
                     (= (process-exit-status proc) 0))
            (if (eq? (current-buffer) proc-buf)
                (let ((buf (buffer-local-value proc-buf 'eshell-parent-buffer #f)))
                  (if (and buf (buffer-live-p buf))
                      (switch-to-buffer buf))))
            (kill-buffer proc-buf)))))

    ))
