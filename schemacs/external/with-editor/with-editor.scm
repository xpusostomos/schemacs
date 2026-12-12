;;; with-editor.scm --- Use the Emacsclient as $EDITOR
;;
;; A port of with-editor.el (20261009.1315, upstream
;; https://github.com/magit/with-editor) in the file's order: the
;; options, the mode, the wrappers, the sleeping-editor filter and the
;; shell-command integration, over this tree's `(schemacs server)'.
;;
;; Adaptations, each also where it is made:
;;
;;  * **The editor-specific methods are one dispatch on `major-mode'.**
;;    Emacs's `with-editor--export-editor' is a `cl-defgeneric' with a
;;    method per editor (comint, term, eshell, vterm, eat).  Only
;;    comint-mode is ported here; the other four modes are not, and
;;    the dispatch answers a named error for them rather than
;;    pretending.  This is the `cl-defgeneric'-on-absent-classes
;;    problem the tree's eieio shim cannot paper over.
;;  * **Advice targets the defining library's module.** Emacs advises
;;    a symbol whose function cell is global; here `advice-add' is
;;    given `(schemacs server)' / `(schemacs process)' /
;;    `(schemacs minibuffer)' as the module so the shared variable the
;;    importers read is the one that changes, and `define-advice' is
;;    not used because its lambda-list wants Emacs's `&optional'/`&rest'.
;;  * `with-editor--envvar' is a parameter (`*with-editor--envvar*'),
;;    because the macros bind it dynamically.
;;  * `server-use-tcp', `server-name' and friends are parameters and
;;    are set by calling them, not by `setq'.
;;  * `process-environment' is the `(schemacs env)' parameter; the
;;    wrappers parameterize it.
;;--------------------------------------------------------------

(define-library (schemacs external with-editor with-editor)
  (import
    (scheme base)
    (scheme char)
    (scheme cxr)
    (only (guile) datum->syntax syntax-case syntax syntax->datum
          quasisyntax unsyntax unsyntax-splicing)
    (only (schemacs process)
          processp process-status process-get process-put process-filter
          set-process-filter process-live-p process-send-string process-mark
          accept-process-output delete-process make-process
          start-file-process internal-default-process-filter
          get-buffer-process process-file *exec-path*)
    (only (schemacs callproc) process-lines)
    (only (schemacs server)
          server-process *server-name* *server-use-tcp* *server-window*
          server-socket-dir *server-auth-dir* server-running-p
          server-start server-force-delete server-buffer-clients
          server-send-string server-done server-switch-buffer
          server-visit-files)
    (only (schemacs buffer)
          *current-buffer* current-buffer buffer-file-name set-buffer
          buffer-live-p with-current-buffer buffer-local-value
          set-buffer-local-value! default-directory get-buffer
          get-buffer-create erase-buffer kill-local-variable major-mode
          set!buffer-default-directory *kill-buffer-query-functions*
          *kill-buffer-hook*)
    (only (schemacs editfns)
          point point-min point-max goto-char forward-line message format
          insert buffer-string buffer-narrowed-p widen
          line-beginning-position bolp save-excursion emacs-pid)
    (only (schemacs files)
          find-file-noselect locate-file file-relative-name kill-buffer
          save-buffer delete-directory file-chase-links make-temp-file
          delete-file abbreviate-file-name)
    (only (schemacs fileio)
          expand-file-name file-directory-p directory-file-name
          file-name-absolute-p set-file-modes file-exists-p
          file-name-directory)
    (only (schemacs indentc) move-to-column)
    (only (schemacs window)
          current-window-configuration set-window-configuration
          window-configuration-frame switch-to-buffer pop-to-buffer)
    (only (schemacs frame) selected-frame)
    (only (schemacs keymap) define-key make-sparse-keymap)
    (only (schemacs subr)
          run-hooks run-hook-with-args-until-failure add-hook remove-hook
          shell-quote-argument string-prefix-p string-suffix-p split-string
          user-error kbd with-temp-buffer delq)
    (only (schemacs core subr-x) string-join)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core nadvice) advice-add)
    (only (schemacs core cl-extra) cl-subseq)
    (only (schemacs core cl-lib) cl-mapcon)
    (only (schemacs core cl-seq) cl-remove-duplicates cl-find-if)
    (only (schemacs core warnings) display-warning)
    (only (schemacs version) emacs-version invocation-name
          invocation-directory)
    (only (schemacs startup) system-type)
    (only (schemacs fns)
          concat plist-get plist-put nreverse string-search length> mapcan)
    (only (schemacs search)
          string-match string-match-p match-string match-end
          match-beginning save-match-data)
    (only (schemacs data) string-to-number stringp)
    (only (schemacs minibuffer)
          read-shell-command completing-read async-shell-command
          shell-command file-name-history)
    (only (schemacs command)
          define-command prefix-numeric-value current-prefix-arg)
    (only (schemacs simple) widen-automatically
          *shell-command-default-error-buffer*)
    (only (schemacs env)
          *process-environment* getenv setenv getenv-internal)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs comint) *comint-output-filter-functions*)
    (only (schemacs core timer) run-with-timer)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs dired) dired-get-filename)
    (only (schemacs custom) define-custom)
    (only (schemacs symbol-props) put)
    (only (schemacs core derived) derived-mode-p))

  (export *with-editor-emacsclient-executable*
          *with-editor-sleeping-editor*
          with-editor-finish-query-functions
          with-editor-cancel-query-functions
          *with-editor-mode-lighter* with-editor-server-window-alist
          set!with-editor-server-window-alist
          with-editor-file-name-history-exclude
          set!with-editor-file-name-history-exclude
          with-editor-cancel-alist set!with-editor-cancel-alist
          *with-editor-shell-command-use-emacsclient*
          with-editor-filter-visit-hook set!with-editor-filter-visit-hook
          with-editor-pre-finish-hook with-editor-pre-cancel-hook
          with-editor-post-finish-hook with-editor-post-cancel-hook
          with-editor-finish with-editor-cancel with-editor-return
          with-editor-mode with-editor-mode-variable with-editor
          with-editor* with-editor--setup with-editor-set-process-filter
          %with-editor-runtime
          with-editor-sleeping-editor-filter with-editor-process-filter
          with-editor-server-window with-editor-kill-buffer-noop
          with-editor-usage-message
          with-editor--format-export
          with-editor-export-editor with-editor-export-git-editor
          with-editor-export-hg-editor with-editor-output-filter
          with-editor-read-envvar shell-command-with-editor-mode
          with-editor-async-shell-command with-editor-shell-command
          with-editor-shell-command-read-args with-editor-debug)

  (begin
    ;;----------------------------------------------------------------
    ;; Options - `with-editor.el:112'-`:340'
    ;;----------------------------------------------------------------

    (define (with-editor-locate-emacsclient)
      ;; `with-editor.el:117'.
      (or (with-editor-locate-emacsclient-1
           (with-editor-emacsclient-path)
           (length (split-string emacs-version "\\.")))
          (begin
            (display-warning
             'with-editor
             "Cannot determine a suitable Emacsclient\n\nDetermining an Emacsclient executable suitable for the\ncurrent Emacs instance failed.  For more information\nplease see https://github.com/magit/magit/wiki/Emacsclient."
             ':warning)
            #f)))

    (define with-editor-emacsclient-program-suffixes
      (list "-snapshot" ".emacs-snapshot"))

    (define (with-editor-locate-emacsclient-1 path depth)
      ;; `with-editor.el:133'.
      (let* ((version-lst (cl-subseq (split-string emacs-version "\\.") 0 depth))
             (version-reg (concat "^" (string-join version-lst "\\."))))
        (or (locate-file
             (cond ((equal? (string-downcase invocation-name) "remacs")
                    "remacsclient")
                   (else "emacsclient"))
             path
             (mapcan
              (lambda (suffix)
                (map (lambda (s) (concat suffix s)) '("")))
              (append
               (cl-mapcon
                (lambda (ver)
                  (let ((ver (string-join (reverse ver) ".")))
                    (list ver (concat "-" ver) (concat ".emacs" ver))))
                (reverse version-lst))
               (cons "" with-editor-emacsclient-program-suffixes)))
             (lambda (exec)
               (guard (e (else #f))
                 (string-match-p version-reg
                                 (with-editor-emacsclient-version exec)))))
            (and (> depth 1)
                 (with-editor-locate-emacsclient-1 path (- depth 1))))))

    (define (with-editor-emacsclient-version exec)
      ;; `with-editor.el:159'.
      (guard (e (else #f))
        (let ((lines (process-lines exec "--version")))
          (and (pair? lines)
               (let ((parts (split-string (car lines))))
                 (and (pair? (cdr parts)) (cadr parts)))))))

    (define (with-editor-emacsclient-path)
      ;; `with-editor.el:164'.
      (let ((path (*exec-path*)))
        (when invocation-directory
          (set! path (cons (directory-file-name invocation-directory) path))
          (let* ((linkname (expand-file-name invocation-name
                                             invocation-directory))
                 (truename (file-chase-links linkname)))
            (unless (equal? truename linkname)
              (set! path (cons (directory-file-name
                                (file-name-directory truename))
                               path)))))
        (cl-remove-duplicates path ':test equal?)))

    (define-custom *with-editor-emacsclient-executable*
      (with-editor-locate-emacsclient)
      "The Emacsclient executable used by the `with-editor' macro."
      :type '(choice (string :tag "Executable")
                     (const :tag "Don't use Emacsclient" nil))
      :group 'external)

    (define %us (string (integer->char 31)))

    (define *with-editor-sleeping-editor*
      (string-append
       "sh -c '"
       "printf \"\\nWITH-EDITOR: $$ OPEN $0" %us "$1" %us
       " IN $(pwd)\\n\"; "
       "sleep 604800 & sleep=$!; "
       "trap \"kill $sleep; exit 0\" USR1; "
       "trap \"kill $sleep; exit 1\" USR2; "
       "wait $sleep'"))
    ;; ^ The sleeping editor, used when the Emacsclient cannot be used
    ;; (`with-editor.el:193`'s defcustom value).

    (define-custom with-editor-finish-query-functions '()
      "List of functions called to query before finishing session.

The buffer in question is current while the functions are called.
If any of them returns nil, then the session is not finished and
the buffer is not killed.  The user should then fix the issue and
try again."
      :group 'external
      :type 'hook)
    (put 'with-editor-finish-query-functions 'permanent-local #t)

    (define-custom with-editor-cancel-query-functions '()
      "List of functions called to query before canceling session.

The buffer in question is current while the functions are called.
If any of them returns nil, then the session is not canceled and
the buffer is not killed.  The user should then fix the issue and
try again."
      :group 'external
      :type 'hook)
    (put 'with-editor-cancel-query-functions 'permanent-local #t)

    (define-custom *with-editor-mode-lighter* " WE"
      "The mode-line lighter of the With-Editor mode."
      :group 'external
      :type '(choice (const :tag "No lighter" "") string))

    (define with-editor-server-window-alist '())
    (define with-editor-file-name-history-exclude '())

    ;; The three lists are mutated by the modes built on with-editor
    ;; (git-rebase adds itself to two and pushes onto the cancel alist);
    ;; a cross-library `set!` lands in that library's own module, so the
    ;; defining module publishes writers, like every other shared
    ;; dynamic value it cannot expose as a parameter.
    (define (set!with-editor-cancel-alist value)
      (set! with-editor-cancel-alist value))
    (define (set!with-editor-server-window-alist value)
      (set! with-editor-server-window-alist value))
    (define (set!with-editor-file-name-history-exclude value)
      (set! with-editor-file-name-history-exclude value))
    (define (set!with-editor-filter-visit-hook value)
      (set! with-editor-filter-visit-hook value))

    (define-custom *with-editor-shell-command-use-emacsclient* #t
      "Whether to use the emacsclient when running shell commands."
      :group 'external
      :type 'boolean)

    ;;----------------------------------------------------------------
    ;; Mode commands - `with-editor.el:326'-`:490'
    ;;----------------------------------------------------------------

    (define with-editor-pre-finish-hook (make-parameter '()))
    (define with-editor-pre-cancel-hook (make-parameter '()))
    (define with-editor-post-finish-hook (make-parameter '()))
    (define with-editor-post-finish-hook-1 (make-parameter '()))
    (define with-editor-post-cancel-hook '())
    (define with-editor-post-cancel-hook-1 '())
    (define with-editor-cancel-alist '())

    (define (with-editor-show-usage . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'with-editor-show-usage #t)))
    (define (set!with-editor-show-usage value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'with-editor-show-usage value)))
    (define (with-editor-cancel-message . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'with-editor-cancel-message #f)))
    (define (set!with-editor-cancel-message value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'with-editor-cancel-message value)))
    (define (with-editor-previous-winconf . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'with-editor-previous-winconf #f)))
    (define (set!with-editor-previous-winconf value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'with-editor-previous-winconf value)))
    (define (with-editor--pid . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'with-editor--pid #f)))
    (define (set!with-editor--pid value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'with-editor--pid value)))

    (define-command (with-editor-finish force)
      "Finish the current edit session."
      (interactive "P")
      (when (run-hook-with-args-until-failure
             with-editor-finish-query-functions force)
        (let ((post-finish-hook (with-editor-post-finish-hook))
              (dir (default-directory)))
          (run-hooks with-editor-pre-finish-hook)
          (with-editor-return #f)
          (accept-process-output #f 0.1)
          (with-temp-buffer
            (set!buffer-default-directory (current-buffer) dir)
            (set-buffer-local-value! (current-buffer)
                                     'with-editor-post-finish-hook
                                     post-finish-hook)
            (run-hooks post-finish-hook)))))

    (define-command (with-editor-cancel force)
      "Cancel the current edit session."
      (interactive "P")
      (when (run-hook-with-args-until-failure
             with-editor-cancel-query-functions force)
        (let ((msg (with-editor-cancel-message)))
          (when (procedure? msg) (set! msg (msg)))
          (let ((post-cancel-hook with-editor-post-cancel-hook)
                (with-editor-cancel-alist '())
                (dir (default-directory)))
            (run-hooks with-editor-pre-cancel-hook)
            (with-editor-return #t)
            (accept-process-output #f 0.1)
            (with-temp-buffer
              (set!buffer-default-directory (current-buffer) dir)
              (set-buffer-local-value! (current-buffer)
                                       'with-editor-post-cancel-hook
                                       post-cancel-hook)
              ;; The captured list, not `(with-editor-post-cancel-hook)`:
              ;; the latter is a *plain variable* here, and calling it
              ;; with no arguments applies the empty list ("Wrong type to
              ;; apply: ()"). Emacs runs the symbol, whose buffer-local
              ;; copy is this same captured value.
              (run-hooks post-cancel-hook))
            (message (or msg "Canceled by user"))))))

    (define (with-editor-return cancel)
      ;; `with-editor.el:389', with the terminal/frame arms reduced to
      ;; the window configuration, which is all this tree has.
      (let ((winconf (with-editor-previous-winconf))
            (clients (server-buffer-clients))
            (dir (default-directory))
            (pid (with-editor--pid)))
        (remove-hook *kill-buffer-query-functions*
                     with-editor-kill-buffer-noop #t)
        (if cancel
            (begin
              (save-buffer)
              (if (pair? clients)
                  (let ((buf (current-buffer)))
                    (for-each
                     (lambda (client)
                       (guard (e (else #f))
                         (server-send-string client "-error Canceled by user\n"))
                       (delete-process client))
                     clients)
                    (when (buffer-live-p buf) (kill-buffer buf)))
                  (begin
                    (guard (e (else #f)) (delete-file (buffer-file-name)))
                    (kill-buffer))))
            (begin
              (save-buffer)
              (if (pair? clients)
                  (server-done)
                  (kill-buffer))))
        (when pid
          (let ((dd (default-directory)))
            (set!buffer-default-directory (current-buffer) dir)
            (process-file "kill" #f #f #f "-s" (if cancel "USR2" "USR1") pid)
            (set!buffer-default-directory (current-buffer) dd)))
        (when (and winconf
                   (eq? (window-configuration-frame winconf) (selected-frame)))
          (set-window-configuration winconf))))

    (define with-editor-mode-map (make-sparse-keymap))
    (define-key with-editor-mode-map (kbd "C-c C-c") with-editor-finish)
    (define-key with-editor-mode-map (kbd "C-c C-k") with-editor-cancel)

    (define-minor-mode with-editor-mode
      "Edit a file as the $EDITOR of an external process."
      :lighter (*with-editor-mode-lighter*)
      :interactive #f
      (add-hook *kill-buffer-query-functions*
                with-editor-kill-buffer-noop #f #t)
      (when (with-editor-show-usage)
        (with-editor-usage-message)))

    (put 'with-editor-mode 'permanent-local #t)

    (define-command (with-editor-kill-buffer-noop)
      "Refuse to kill a With-Editor buffer; cancel it instead."
      (interactive)
      (user-error "%s"
                  (substitute-command-keys
                   (format "Don't kill this buffer %S.  Instead cancel using \\[with-editor-cancel]"
                           (current-buffer)))))

    (define (with-editor-usage-message . rest)
      (let ((buffer (current-buffer)))
        (run-with-timer
         0.05 #f
         (lambda ()
           (with-current-buffer buffer
             (message "%s"
                      (substitute-command-keys
                       (let ((v (buffer-local-value (current-buffer)
                                                    'with-editor-usage-message
                                                    #f)))
                         (or v "Type \\[with-editor-finish] to finish, or \\[with-editor-cancel] to cancel")))))))))
    ;;----------------------------------------------------------------
    ;; Wrappers - `with-editor.el:493'-`:620'
    ;;----------------------------------------------------------------

    (define *with-editor--envvar* (make-parameter #f))
    (define *with-editor--max-incomplete-length* 1000)

    (define (save-match-data-probe thunk)
      ;; `save-match-data` takes body forms; the caller passes a thunk.
      (save-match-data (thunk)))
    (define (save-excursion-probe thunk)
      (save-excursion (thunk)))

    (define (%with-editor-runtime envvar thunk)
      ;; The runtime half of the two macros: bind the envvar and a copy
      ;; of `process-environment', set the editor up, run the body.
      ;;
      ;; **Exported for the Magit process layer**, which holds a
      ;; *procedure* where Emacs splices the `with-editor*` macro into
      ;; `magit-with-editor`'s expansion (`magit-git.scm`: the seam is
      ;; `*magit-with-editor-function*`, called with an environment
      ;; variable's name and a thunk). Emacs has no such procedure;
      ;; reaching a `%`-named internal across libraries is the price of
      ;; the tree's module graph, not a second API.
      (parameterize ((*with-editor--envvar* envvar)
                     (*process-environment* (*process-environment*)))
        (with-editor--setup)
        (thunk)))

    (define-syntax with-editor
      ;; `with-editor.el:495': "(fn [ENVVAR] BODY...)"; a literal string
      ;; first form names the variable to export.  The head and the
      ;; lambda resolve in this library (they are literals of the
      ;; template); the body forms are spliced with the call site's
      ;; context so they see the caller's bindings.
      (lambda (stx)
        (syntax-case stx ()
          ((_ first rest ...)
           (let* ((ctx stx)
                  (first-datum (syntax->datum #'first))
                  (has-envvar (string? first-datum))
                  (body-forms
                   (if has-envvar
                       (syntax->datum #'(rest ...))
                       (syntax->datum #'(first rest ...))))
                  (body-syntax
                   (map (lambda (b) (datum->syntax ctx b)) body-forms))
                  (envval
                   (if has-envvar
                       (datum->syntax ctx (list 'quote first-datum))
                       #'(or (*with-editor--envvar*) "EDITOR"))))
             (quasisyntax
              (%with-editor-runtime
               (unsyntax envval)
               (lambda () (unsyntax-splicing body-syntax)))))))))

    (define-syntax with-editor*
      ;; `with-editor.el:510': ENVVAR is evaluated.
      (lambda (stx)
        (syntax-case stx ()
          ((_ envvar body ...)
           (let* ((ctx stx)
                  (body-syntax
                   (map (lambda (b) (datum->syntax ctx b))
                        (syntax->datum #'(body ...))))
                  (envval (datum->syntax ctx (syntax->datum #'envvar))))
             (quasisyntax
              (%with-editor-runtime
               (unsyntax envval)
               (lambda () (unsyntax-splicing body-syntax)))))))))

    (define (with-editor--setup)
      ;; `with-editor.el:523'.
      (if (or (not (*with-editor-emacsclient-executable*))
              (file-remote-p (default-directory)))
          (setenv (*with-editor--envvar*) *with-editor-sleeping-editor*)
          (begin
            ;; Make sure the server is running.
            (unless (process-live-p server-process)
              (when (server-running-p (*server-name*))
                (*server-name* (format "server%s" (emacs-pid)))
                (when (server-running-p (*server-name*))
                  (server-force-delete (*server-name*))))
              (server-start))
            ;; Tell $EDITOR to use the Emacsclient.
            (let* ((exe (*with-editor-emacsclient-executable*))
                   (exe (if (string-prefix-p "~" exe)
                            (concat (expand-file-name "~") (substring exe 1))
                            exe)))
              (setenv (*with-editor--envvar*)
                      (concat (shell-quote-argument exe)
                              (if (not (*server-use-tcp*))
                                  (concat " --socket-name="
                                          (shell-quote-argument
                                           (expand-file-name
                                            (*server-name*) server-socket-dir)))
                                  ""))))
            (when (*server-use-tcp*)
              (setenv "EMACS_SERVER_FILE"
                      (expand-file-name (*server-name*) (*server-auth-dir*))))
            ;; As last resort fallback to the sleeping editor.
            (setenv "ALTERNATE_EDITOR" *with-editor-sleeping-editor*)
            ;; `TERM' workaround for an Emacs < 31.1 server bug.
            (when (let ((term (getenv "TERM")))
                    (or (not term) (equal? term "")))
              (setenv "TERM" "dumb")))))

    (define (with-editor-server-window)
      ;; `with-editor.el:568'.
      (or (and (buffer-file-name)
               (let ((cell (cl-find-if
                            (lambda (pair)
                              (and (stringp (car pair))
                                   (string-match-p (car pair)
                                                   (buffer-file-name))))
                            with-editor-server-window-alist)))
                 (and cell (cdr cell))))
          (*server-window*)))

    (define (%server-switch-buffer@with-editor fn . args)
      ;; The `:around' advice on `server-switch-buffer'.
      (let ((next-buffer (if (pair? args) (car args) #f))
            (rest (if (pair? args) (cdr args) '())))
        (parameterize
            ((*server-window*
              (with-current-buffer (or next-buffer (current-buffer))
                (when (with-editor-mode-variable)
                  (set!with-editor-previous-winconf
                   (current-window-configuration)))
                (with-editor-server-window))))
          (apply fn args))))

    (define (%start-file-process@with-editor fn name buffer program . args)
      ;; The `:around' advice on `start-file-process'.
      (if (not (*with-editor--envvar*))
          (apply fn name buffer program args)
          (let ((program program)
                (args args))
            ;; Remote arm not carried: no file-name handlers here, so
            ;; `file-remote-p' is always false.
            (let ((process (apply fn name buffer program args)))
              (set-process-filter process with-editor-process-filter)
              (process-put process 'default-dir (default-directory))
              process))))

    (define (%make-process@with-editor fn . keys)
      ;; The `:around' advice on `make-process'.  KEYS is the quoted
      ;; keyword plist `make-process' takes here.
      (let ((file-handler (plist-get keys ':file-handler)))
        (if (or (not file-handler) (not (*with-editor--envvar*)))
            (apply fn keys)
            (let* ((command (plist-get keys ':command))
                   (filter (plist-get keys ':filter))
                   (wrapped (if filter
                                (lambda (process output)
                                  (filter process output)
                                  (with-editor-process-filter
                                   process output #t))
                                with-editor-process-filter)))
              (let ((process (apply fn (plist-put keys ':filter wrapped))))
                (process-put process 'default-dir (default-directory))
                process)))))

    (define (%server-visit-files@with-editor fn . args)
      ;; The `:after' advice on `server-visit-files'.
      (let ((result (apply fn args)))
        (let ((files (if (pair? args) (car args) '())))
          (for-each
           (lambda (file-cell)
             (let ((file (car file-cell)))
               (when (cl-find-if
                      (lambda (re)
                        (and (stringp re) (string-match-p re file)))
                      with-editor-file-name-history-exclude)
                 (set! file-name-history
                       (delq (abbreviate-file-name file) file-name-history)))))
           files))
        result))

    (define (with-editor-set-process-filter process filter)
      ;; `with-editor.el:653'.
      (set-process-filter
       process
       (if (eq? (process-filter process) with-editor-process-filter)
           (lambda (proc str)
             (filter proc str)
             (with-editor-process-filter proc str #t))
           filter)))

    ;;----------------------------------------------------------------
    ;; The sleeping editor filter - `with-editor.el:670'-`:758'
    ;;----------------------------------------------------------------

    (define with-editor-filter-visit-hook '())

    (define with-editor-sleeping-editor-regexp
      (string-append
       "^WITH-EDITOR: \\([0-9]+\\) OPEN \\([^" %us "]+?\\)"
       "\\(?:" %us "\\([^" %us "]*\\)\\)?"
       "\\(?:" %us " IN \\([^\r]+?\\)\\)?\r?$"))

    (define (with-editor-sleeping-editor-filter process string)
      ;; `with-editor.el:680'.
      (let ((incomplete (and process (process-get process 'incomplete))))
        (when incomplete
          (set! string (concat incomplete string)))
        (save-match-data-probe
         (lambda ()
           (cond
            ((and process (not (string-suffix-p "\n" string)))
             (let ((len (string-length string)))
               (when (> len *with-editor--max-incomplete-length*)
                 (set! string
                       (substring string (- len *with-editor--max-incomplete-length*))))
               (process-put process 'incomplete string)
               #f))
            ((string-match with-editor-sleeping-editor-regexp string)
             (when process (process-put process 'incomplete #f))
             (let ((pid (match-string 1 string))
                   (arg0 (match-string 2 string))
                   (arg1 (match-string 3 string))
                   (dir (match-string 4 string))
                   (file #f) (line #f) (column #f))
               (cond
                ((string-match "\\`\\+\\([0-9]+\\)\\(?::\\([0-9]+\\)\\)?\\'" arg0)
                 (set! file arg1)
                 (set! line (string-to-number (match-string 1 arg0)))
                 (set! column (match-string 2 arg0))
                 (set! column (and column (string-to-number column))))
                (else (set! file arg0)))
               (unless (file-name-absolute-p file)
                 (set! file (expand-file-name file dir)))
               (when (default-directory)
                 (set! file (concat (or (file-remote-p (default-directory)) "")
                                    file)))
               (with-current-buffer (find-file-noselect file)
                 (with-editor-mode 1)
                 (set!with-editor--pid pid)
                 (set!with-editor-previous-winconf
                  (current-window-configuration))
                 (when line
                   (let ((pos (save-excursion-probe
                               (lambda ()
                                 (goto-char (point-min))
                                 (forward-line (- line 1))
                                 (when column
                                   (move-to-column column))
                                 (point)))))
                     (when (and (buffer-narrowed-p) widen-automatically
                                (not (and (<= (point-min) pos)
                                          (<= pos (point-max)))))
                       (widen))
                     (goto-char pos)))
                 (run-hooks with-editor-filter-visit-hook)
                 ((or (with-editor-server-window) switch-to-buffer)
                  (current-buffer))
                 (kill-local-variable 'server-window)))
             #f)
            (else string))))))

    (define (with-editor-process-filter process string . no-default-arg)
      ;; `with-editor.el:736'.
      (let ((dd (process-get process 'default-dir)))
        (set-buffer-local-value! (current-buffer) 'default-directory dd)
        (with-editor-sleeping-editor-filter process string)
        (unless (if (pair? no-default-arg) (car no-default-arg) #f)
          (internal-default-process-filter process string))))

    (define (with-editor-output-filter string)
      ;; `with-editor.el:875'.
      (with-editor-sleeping-editor-filter #f string))

    ;;----------------------------------------------------------------
    ;; Exporting the editor - `with-editor.el:759'-`:920'
    ;;----------------------------------------------------------------

    (define-command (with-editor-export-editor . rest)
      "Teach subsequent commands to use current Emacs instance as editor.

Set and export the environment variable ENVVAR, by default \"EDITOR\"."
      (interactive)
      (let ((envvar (if (pair? rest) (car rest) "EDITOR"))
            (process (if (and (pair? rest) (pair? (cdr rest)))
                         (cadr rest) #f))
            (interactive (if (and (pair? rest) (pair? (cdr rest))
                                  (pair? (cddr rest)))
                             (list-ref rest 2) #f)))
        (with-editor--export-editor envvar interactive process)
        (message "Successfully exported %s" envvar)))

    (define (with-editor--export-editor envvar interactive process)
      ;; The `cl-defgeneric'.  Only comint-mode's method is carried;
      ;; term/eshell/vterm/eat are not ported, and each names itself.
      (cond
       ((derived-mode-p 'comint-mode)
        (let ((process (get-buffer-process (current-buffer))))
          (when process
            (goto-char (process-mark process))
            (process-send-string
             process (with-editor--format-export
                      envvar *with-editor-sleeping-editor* #t))
            (let loop ()
              (when (accept-process-output process 1)
                (loop)))
            (add-hook *comint-output-filter-functions*
                      with-editor-output-filter #f #t))))
       ((eq? (major-mode) 'term-mode)
        (user-error "Exporting the editor in term-mode is not ported"))
       ((eq? (major-mode) 'eshell-mode)
        (user-error "Exporting the editor in eshell-mode is not ported"))
       ((eq? (major-mode) 'vterm-mode)
        (user-error "Exporting the editor in vterm-mode is not ported"))
       ((eq? (major-mode) 'eat-mode)
        (user-error "Exporting the editor in eat-mode is not ported"))
       (else
        (user-error "Exporting the editor is not supported in this mode"))))

    (define (with-editor--format-export envvar val . lf-arg)
      ;; `with-editor.el:852'.
      (let ((lf (and (pair? lf-arg) (car lf-arg))))
        (format " export %s=%s%s" envvar
                (shell-quote-argument val)
                (if lf "\n" ""))))

    (define-command (with-editor-export-git-editor . rest)
      "Like `with-editor-export-editor' but always set `$GIT_EDITOR'."
      (interactive)
      (with-editor-export-editor "GIT_EDITOR"
                                 (if (pair? rest) (car rest) #f)
                                 (if (and (pair? rest) (pair? (cdr rest)))
                                     (cadr rest) #f)))

    (define-command (with-editor-export-hg-editor . rest)
      "Like `with-editor-export-editor' but always set `$HG_EDITOR'."
      (interactive)
      (with-editor-export-editor "HG_EDITOR"
                                 (if (pair? rest) (car rest) #f)
                                 (if (and (pair? rest) (pair? (cdr rest)))
                                     (cadr rest) #f)))

    (define with-editor-envvars '("EDITOR" "GIT_EDITOR" "HG_EDITOR"))

    (define (with-editor-read-envvar . rest)
      ;; `with-editor.el:888'.
      (let ((prompt (if (pair? rest) (car rest) "Set environment variable"))
            (default (if (and (pair? rest) (pair? (cdr rest)))
                         (cadr rest) "EDITOR")))
        (let ((reply (completing-read
                      (if default
                          (format "%s (%s): " prompt default)
                          (concat prompt ": "))
                      with-editor-envvars #f #f #f #f default)))
          (if (string=? reply "") (user-error "Nothing selected") reply))))

    ;;----------------------------------------------------------------
    ;; Shell commands - `with-editor.el:898'-`:965'
    ;;----------------------------------------------------------------

    (define-minor-mode shell-command-with-editor-mode
      "Teach `shell-command' to use current Emacs instance as editor."
      :global #t)

    (define-command (with-editor-async-shell-command command . rest)
      "Like `async-shell-command' but with `$EDITOR' set."
      (interactive)
      (let ((output-buffer (if (pair? rest) (car rest) #f))
            (error-buffer (if (and (pair? rest) (pair? (cdr rest)))
                              (cadr rest) #f))
            (envvar (if (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)))
                        (list-ref rest 2) #f)))
        (parameterize ((*with-editor--envvar* envvar))
          (%with-editor-runtime (or envvar "EDITOR")
                                (lambda ()
                                  (async-shell-command command
                                                       output-buffer
                                                       error-buffer))))))

    (define-command (with-editor-shell-command command . rest)
      "Like `shell-command' or `with-editor-async-shell-command'."
      (interactive)
      (let ((output-buffer (if (pair? rest) (car rest) #f))
            (error-buffer (if (and (pair? rest) (pair? (cdr rest)))
                              (cadr rest) #f))
            (envvar (if (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)))
                        (list-ref rest 2) #f)))
        (if (string-match "&[ \t]*\\'" command)
            (with-editor-async-shell-command command output-buffer
                                             error-buffer envvar)
            (shell-command command output-buffer error-buffer))))

    (define (with-editor-shell-command-read-args prompt . async-arg)
      ;; `with-editor.el:951'.
      (let* ((async (and (pair? async-arg) (car async-arg)))
             (command
              (read-shell-command
               prompt #f #f
               (let ((filename (or (buffer-file-name)
                                   (and (eq? (major-mode) 'dired-mode)
                                        (dired-get-filename #f #t)))))
                 (and filename (file-relative-name filename))))))
        (list command
              (if (or async (set! async (string-match-p "&[ \t]*\\'" command)))
                  (< (prefix-numeric-value (current-prefix-arg)) 0)
                  (current-prefix-arg))
              (*shell-command-default-error-buffer*)
              (and async (current-prefix-arg)
                   (with-editor-read-envvar)))))

    (define (%shell-command@with-editor fn . args)
      ;; The `:around' advice on `shell-command'.
      (let ((command (if (pair? args) (car args) ""))
            (output-buffer (if (and (pair? args) (pair? (cdr args)))
                               (cadr args) #f))
            (error-buffer (if (and (pair? args) (pair? (cdr args))
                                   (pair? (cddr args)))
                              (list-ref args 2) #f)))
        (cond
         ((and (string-suffix-p "&" command)
               (or (*with-editor--envvar*) (shell-command-with-editor-mode-variable)))
          (if (*with-editor--envvar*)
              (fn command output-buffer error-buffer)
              (%with-editor-runtime "EDITOR"
                                    (lambda ()
                                      (fn command output-buffer
                                          error-buffer))))
          (let ((process (get-buffer-process
                          (or (and (string? output-buffer)
                                   (get-buffer output-buffer))
                              (get-buffer "*Async Shell Command*")))))
            (when process
              (let ((old (process-filter process)))
                (set-process-filter
                 process
                 (lambda (proc str)
                   (old proc str)
                   (with-editor-process-filter proc str #t)))))
            process))
         (else (apply fn args)))))

    (define-command (with-editor-debug)
      "Debug configuration issues."
      (interactive)
      (with-current-buffer (get-buffer-create "*with-editor-debug*")
        (pop-to-buffer (current-buffer))
        (erase-buffer)
        (guard (e (else #f)) (%with-editor-runtime "EDITOR" (lambda () #f)))
        (insert
         (format "with-editor: %s\n" "schemacs/external/with-editor/with-editor.scm")
         (format "emacs: %s (%s)\n"
                 (expand-file-name invocation-name invocation-directory)
                 emacs-version)
         "system:\n"
         (format "  system-type: %s\n" system-type)
         "server:\n"
         (format "  server-running-p: %s\n" (server-running-p))
         (format "  server-process: %S\n" server-process)
         (format "  server-use-tcp: %s\n" (*server-use-tcp*))
         (format "  server-name: %s\n" (*server-name*))
         (format "  server-socket-dir: %s\n" server-socket-dir))
        (insert (format "  server-auth-dir: %s\n" (*server-auth-dir*)))
        (let ((val (*with-editor-emacsclient-executable*)))
          (insert "with-editor-emacsclient-executable:\n"
                  (format " value:   %s (%s)\n" val
                          (and val (with-editor-emacsclient-version val)))))
        (insert "path:\n"
                (format "  $PATH:     %s\n" (split-string (or (getenv "PATH") "") ":"))
                (format "  exec-path: %s\n" (*exec-path*)))
        (insert "  with-editor-emacsclient-path:\n")
        (for-each
         (lambda (dir)
           (insert (format "    %s\n" dir)))
         (with-editor-emacsclient-path))))

    ;; The advice, each attached to the library that defines the
    ;; function: this tree calls procedures, so the shared module
    ;; variable is the only place advice can take effect.
    (advice-add 'server-switch-buffer ':around %server-switch-buffer@with-editor
                '((name . server-switch-buffer@with-editor))
                '(schemacs server))
    (advice-add 'start-file-process ':around %start-file-process@with-editor
                '((name . start-file-process@with-editor))
                '(schemacs process))
    (advice-add 'make-process ':around %make-process@with-editor
                '((name . make-process@with-editor))
                '(schemacs process))
    (advice-add 'server-visit-files ':after %server-visit-files@with-editor
                '((name . server-visit-files@with-editor))
                '(schemacs server))
    (advice-add 'shell-command ':around %shell-command@with-editor
                '((name . shell-command@with-editor))
                '(schemacs minibuffer))
    ))
