;;; server.scm --- Lisp code for this editor running as a server process
;;
;; A port of GNU Emacs's `lisp/server.el' in the file's order: the
;; options, the client bookkeeping, the emacsclient protocol, the
;; commands and `server-eval-at'.  The network half it stands on
;; (`make-network-process', a local socket server and the accepted
;; connections) is `(schemacs process)'s.
;;
;; Named departures, each also where it is made:
;;
;;  * **There are no terminal objects and no tty frames.**  Emacs's
;;    server can put a client's editor on the client's own tty
;;    (`-tty DEVICE TYPE'); this tree has one terminal per process and
;;    its frames are windows on that terminal, so `server-create-tty-frame'
;;    signals `server-tty-unsupported' and the client is told
;;    "-window-system-unsupported" the way Emacs answers a display it
;;    cannot make frames on.  The terminal deletion, suspend/resume and
;;    `-suspend'/`-resume' arms are correspondingly not carried.
;;  * `make-frame-on-display' does not exist; `server-select-display'
;;    is therefore a no-op and the `-display' command only influences
;;    the frame's parameters.
;;  * Daemon mode (`daemonp') is the constant `#f' - this editor has no
;;    daemon startup - so `server-stop-automatically' can never fire;
;;    its timer and `delete-frame' helper are carried for shape.
;;  * **`condition-case' is this tree's `guard'.**  The single error
;;    type means every `(quit error)' / `file-error' handler catches
;;    every condition; `server-running-external' is a record raised for
;;    the one distinction `server-start' makes, because a symbol
;;    condition cannot be caught by name here.
;;  * There is no file-name coding system: `file-name-coding-system' is
;;    `#f' here, so the `decode-coding-string' calls of the C are the
;;    identity, and the client's text arrives as a Scheme string.
;;  * The console encoding for `-emacs-pid'/`-print' is `utf-8-unix',
;;    this tree's terminal encoding, where Emacs uses the locale's.
;;--------------------------------------------------------------

(define-library (schemacs server)
  (import
    (scheme base)
    (scheme char)
    (scheme cxr)
    (scheme case-lambda)
    (only (guile) random string-index string-rindex getenv logand eval
          resolve-module)
    (only (schemacs process)
          make-network-process processp process-status process-name
          process-buffer process-plist process-get process-put
          process-attributes
          process-contact process-query-on-exit-flag
          set-process-query-on-exit-flag process-list process-live-p
          delete-process process-send-string accept-process-output
          process-filter format-network-address)
    (only (schemacs buffer)
          *current-buffer* current-buffer set-buffer get-buffer
          get-buffer-create buffer-live-p bufferp buffer-name
          buffer-file-name buffer-modified-p set-buffer-modified-p
          buffer-list buffer-local-value set-buffer-local-value!
          save-current-buffer bury-buffer default-directory
          erase-buffer *kill-buffer-hook*
          set!buffer-default-directory buffer-zv with-current-buffer
          local-variable-p call-with-buffer-local)
    (only (schemacs editfns)
          point point-min point-max goto-char forward-line
          insert buffer-substring buffer-string buffer-size
          message format emacs-pid user-uid user-full-name
          buffer-substring-no-properties line-beginning-position
          line-end-position bolp)
    (only (schemacs indentc) move-to-column)
    (only (schemacs files)
          find-file-noselect get-file-buffer
          revert-buffer write-file save-buffer save-some-buffers
          save-buffers-kill-emacs make-directory file-name-history--add
          find-alternate-file-dont-kill-client locate-user-emacs-file
          abbreviate-file-name y-or-n-p kill-buffer insert-file-contents
          default-file-modes with-file-modes delete-file delete-directory
          with-temp-file *kill-emacs-hook*
          *kill-emacs-query-functions*)
    (only (schemacs minibuffer)
          read-from-minibuffer yes-or-no-p minibuffer-depth minibufferp)
    (only (schemacs window)
          switch-to-buffer pop-to-buffer get-buffer-window
          get-window-with-predicate one-window-p)
    (only (schemacs dispnew) daemonp)
    (only (schemacs frame)
          frame-list selected-frame select-frame make-frame frame-live-p
          delete-frame frame-parameter set-frame-parameter framep
          window-frame frame-selected-window window-live-p
          window-minibuffer-p selected-window set-window-buffer!
          window-buffer frame-first-window select-frame-set-input-focus
          select-window window-dedicated-p next-window window-list
          window-list-1 *pre-command-hook* *post-command-hook*
          display-graphic-p *current-frame*)
    (only (schemacs keymap) define-key make-sparse-keymap
          *default-keymap*)
    (only (schemacs keyboard) top-level sit-for *last-nonmenu-event*
          abort-recursive-edit)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs core warnings) display-warning)
    (only (schemacs core timer) run-with-timer cancel-timer)
    (only (schemacs lread) read-from-string)
    (only (schemacs cus-edit) customize-set-variable)
    (only (schemacs core pp) pp pp-to-string)
    (only (schemacs coding) decode-coding-string)
    (only (schemacs fns)
          concat plist-get nconc nth nreverse length> length=)
    (only (schemacs subr)
          run-hooks add-hook remove-hook nthcdr nbutlast split-string
          delq assq-delete-all kbd *global-minor-modes* error-message-string
          with-temp-buffer)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs search)
          string-match string-match-p match-string match-end
          match-beginning re-search-forward looking-at)
    (only (schemacs syntax) skip-chars-forward)
    (only (schemacs data) string-to-number number-to-string stringp)
    (only (schemacs fileio)
          expand-file-name file-exists-p file-directory-p file-modes
          directory-file-name file-name-as-directory
          file-name-directory visited-file-modtime
          verify-visited-file-modtime set-default-file-modes)
    (only (schemacs diredc)
          file-attributes file-attribute-user-id file-attribute-type)
    (only (schemacs command) define-command with-local-quit)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs custom) define-custom)
    (only (schemacs startup)
          command-line-normalize-file-name initial-buffer-choice
          get-scratch-buffer-create)
    (only (schemacs timefns) current-time-string)
    (only (schemacs env) getenv-internal *process-environment*))

  (export *server-use-tcp* *server-host* *server-port* *server-auth-dir*
          *server-auth-key* *server-raise-frame* server-visit-hook
          server-switch-hook server-after-make-frame-hook
          server-done-hook *server-window* *server-temp-file-regexp*
          *server-kill-new-buffers* *server-name*
          *server-client-instructions*
          server-process server-clients server-buffer-clients
          server-existing-buffer server-socket-dir server-auth-dir
          server-log server-clients-with server-add-client
          server-delete-client server-sentinel server-quote-arg
          server-unquote-arg server-ensure-safe-dir server-generate-key
          server-get-auth-key server-stop server-start server-force-stop
          server-force-delete server-running-p server-mode
          server-mode-variable server-send-string server-reply-print
          server-process-filter server--process-filter-pending
          server-execute-continuation server-eval-and-print
          server-eval-at server-execute server-return-error
          server-goto-line-column server-visit-files
          server-kill-buffer server-buffer-done server-temp-file-p
          server-done server-kill-emacs-query-function server-edit
          server-edit-abort server-switch-buffer
          server-save-buffers-kill-terminal server-stop-automatically
          server-quote-arg server-unquote-arg *server-name*
          server-buffer server--external-socket-initialized)

  (begin
    ;;----------------------------------------------------------------
    ;; Options - `server.el:81'-`:292'
    ;;----------------------------------------------------------------

    (define internal--daemon-sockname #f)
    ;; ^ The C variable (`emacs.c`): the socket name a daemon was started
    ;; with. There is no daemon here, so it is always nil.

    (define-custom *server-use-tcp* #f
      "If non-nil, use TCP sockets instead of local sockets."
      :type 'boolean
      :version "22.1"
      :group 'external)

    (define-custom *server-host* #f
      "The name or IP address to use as host address of the server process.
If set, the server accepts remote connections; otherwise it is local.

DO NOT give this a non-nil value unless you know what you are doing!
On unsecured networks, accepting remote connections is very dangerous,
because server-client communication (including session authentication)
is not encrypted."
      :type '(choice
              (string :tag "Name or IP address")
              (const :tag "Local" nil))
      :version "22.1"
      :group 'external)

    (define-custom *server-port* #f
      "The port number that the server process should listen on.
This variable only takes effect when the Emacs server is using TCP
instead of local sockets.  A nil value means to use a random
port number."
      :type '(choice
              (string :tag "Port number")
              (const :tag "Random" nil))
      :version "24.1"
      :group 'external)

    (define-custom *server-auth-dir* (locate-user-emacs-file "server/")
      "Directory for server authentication files.
We only use this if `server-use-tcp' is non-nil.
Otherwise we use `server-socket-dir'.

NOTE: On FAT32 filesystems, directories are not secure;
files can be read and modified by any user or process.
It is strongly suggested to set `server-auth-dir' to a
directory residing in a NTFS partition instead."
      :type 'directory
      :version "22.1"
      :group 'external)

    (define-custom *server-auth-key* #f
      "Server authentication key.
This is only used if `server-use-tcp' is non-nil.

Normally, the authentication key is randomly generated when the
server starts.  It is recommended to leave it that way.  Using a
long-lived shared key will decrease security (especially since
the key is transmitted as plain-text).

In some situations however, it can be difficult to share randomly
generated passwords with remote hosts (e.g., no shared directory),
so you can set the key with this variable and then copy the
server file to the remote host (with possible changes to IP
address and/or port if that applies).

Note that the usual security risks of using the server over
remote TCP, arising from the fact that client-server
communications are unencrypted, still apply.

The key must consist of 64 ASCII printable characters except for
space (this means characters from ! to ~; or from code 33 to
126).  You can use \\[server-generate-key] to get a random key."
      :type '(choice
              (const :tag "Random" nil)
              (string :tag "Password"))
      :version "24.3"
      :group 'external)

    (define-custom *server-raise-frame* #t
      "If non-nil, raise frame when switching to a buffer."
      :type 'boolean
      :version "22.1"
      :group 'external)

    (define-custom server-visit-hook '()
      "Hook run when visiting a file for the Emacs server."
      :type 'hook
      :group 'external)

    (define-custom server-switch-hook '()
      "Hook run when switching to a buffer for the Emacs server."
      :type 'hook
      :group 'external)

    (define-custom server-after-make-frame-hook '()
      "Hook run when the Emacs server starts using a client frame.
The client frame is selected when the hook is called.
The client frame could be a newly-created frame, or an
existing frame reused for this purpose."
      :type 'hook
      :version "27.1"
      :group 'external)

    (define-custom server-done-hook '()
      "Hook run when done editing a buffer for the Emacs server."
      :type 'hook
      :group 'external)

    (define-custom *server-window* #f
      "Specification of the window to use for selecting Emacs server buffers.
If nil, use the selected window.
If it is a function, it should take one argument (a buffer) and
display and select it.  A common value is `pop-to-buffer'.
If it is a window, use that.
If it is a frame, use the frame's selected window.

It is not meaningful to set this to a specific frame or window with Custom.
Only programs can do it."
      :version "22.1"
      :type '(choice (const :tag "Use selected window" :match (lambda (widget value) (not (procedure? value))) nil)
                     (procedure :tag "Other function"))
      :group 'external)

    (define-custom *server-temp-file-regexp* "\\`/tmp/Re\\|/draft\\'"
      "Regexp matching names of temporary files.
These are deleted and reused after each edit by the programs that
invoke the Emacs server."
      :type 'regexp
      :group 'external)

    (define-custom *server-kill-new-buffers* #t
      "Whether to kill buffers when done with them.
If non-nil, kill a buffer unless it already existed before editing
it with the Emacs server.  If nil, kill only buffers as specified by
`server-temp-file-regexp'.
Please note that only buffers that still have a client are killed,
i.e. buffers visited with \"emacsclient --no-wait\" are never killed
in this way."
      :type 'boolean
      :version "21.1"
      :group 'external)

    (define server-process #f)
    ;; ^ `server-process': the listening process, or nil.

    (define server-clients '())
    ;; ^ `server-clients': the live client connections.

    (define (server-buffer-clients . rest)
      ;; `server-buffer-clients' (`server.el:229'): the clients waiting
      ;; on this buffer, buffer-local.
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        ;; Answer `#f` for "no clients", which is Emacs's nil: the slot
        ;; is `'()` here when every client has gone, and `'()` is true
        ;; in Scheme - `(unless (server-buffer-clients) ...)' then never
        ;; fires. `with-editor-return` also `for-each`es this list, so
        ;; the *empty* answer must not be a list.
        (let ((value (buffer-local-value buffer 'server-buffer-clients #f)))
          (and (pair? value) value))))
    (define (set!server-buffer-clients value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'server-buffer-clients value)))
    ;; ^ `(put 'server-buffer-clients 'permanent-local t)' keeps
    ;; `kill-all-local-variables' from erasing it; buffer slots here
    ;; survive a major-mode change unless the mode clears them.

    (define (server-existing-buffer . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'server-existing-buffer #f)))
    (define (set!server-existing-buffer value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'server-existing-buffer value)))

    (define *server--external-socket-initialized* #f)
    ;; ^ `server--external-socket-initialized'. TCP only, and there is no
    ;; daemon socket here.

    (define-custom *server-name*
      (if internal--daemon-sockname
          (let* ((s internal--daemon-sockname)
                 (slash (string-rindex s #\/)))
            (if slash (substring s (+ slash 1)) s))
          "server")
      "The name of the Emacs server, if this Emacs process creates one.
The command `server-start' makes use of this.  It should not be
changed while a server is running.
If this is a file name with no leading directories, Emacs will
create a socket file by that name under `server-socket-dir'
if `server-use-tcp' is nil, else under `server-auth-dir'.
If this is an absolute file name, it specifies where the socket
file will be created.  To have emacsclient connect to the same
socket, use the \"-s\" switch for local non-TCP sockets, and
the \"-f\" switch otherwise."
      :type 'string
      :version "23.1"
      :group 'external)

    (define-custom *server-client-instructions* #t
      "If non-nil, display instructions on how to exit the client on connection.
If nil, no instructions are displayed."
      :version "28.1"
      :type 'boolean
      :group 'external)

    (define *server-stop-automatically* #f)
    ;; ^ `server-stop-automatically', defined near the file's end in
    ;; Emacs; the `defvar' is here because `server-stop' reads it.
    (define server-stop-automatically--timer #f)

    (define server-socket-dir
      ;; `server.el:266': `$XDG_RUNTIME_DIR/emacs', or
      ;; `/tmp/emacs<uid>'.  The `featurep' test is true: the network
      ;; half exists.
      (if internal--daemon-sockname
          (let* ((s internal--daemon-sockname)
                 (slash (string-rindex s #\/)))
            (and slash (substring s 0 (+ slash 1))))
          (let ((runtime-dir (getenv "XDG_RUNTIME_DIR")))
            (if runtime-dir
                (expand-file-name "emacs" runtime-dir)
                (expand-file-name
                 (string-append "emacs" (number->string (user-uid)))
                 (or (getenv "TMPDIR") "/tmp"))))))

    (define-record-type <server-running-external>
      (make-server-running-external message)
      server-running-external?
      (message server-running-external-message))
    ;; ^ `(define-error 'server-running-external ...)': a record, because
    ;; this tree has one error type and no way to catch a symbol
    ;; condition by name.

    (define (server-clients-with property value)
      ;; `server.el:293': clients whose PROPERTY is VALUE.
      (let loop ((rest server-clients) (acc '()))
        (cond ((null? rest) (reverse acc))
              ((equal? value (process-get (car rest) property))
               (loop (cdr rest) (cons (car rest) acc)))
              (else (loop (cdr rest) acc)))))

    (define (server-add-client proc)
      ;; `server.el:303': "Create a client for process PROC, if it doesn't
      ;; already have one. New clients have no properties."
      (unless (memq proc server-clients)
        (set! server-clients (cons proc server-clients))))

    (define (server-delete-client proc . noframe-arg)
      ;; `server.el:314': "Delete PROC, including its buffers, terminals
      ;; and frames.  If NOFRAME is non-nil, let the frames live. ..."
      ;; There are no terminals here; its arms are not carried.
      (let ((noframe (if (pair? noframe-arg) (car noframe-arg) #f)))
        (when (memq proc server-clients)
          (let ((buffers (process-get proc 'buffers)))
            (for-each
             (lambda (buf)
               (when (buffer-live-p buf)
                 (with-current-buffer buf
                   (when (and (equal? (server-buffer-clients) (list proc))
                              (or (and (*server-kill-new-buffers*)
                                       (not (server-existing-buffer)))
                                  (server-temp-file-p))
                              (not (buffer-modified-p)))
                     (let ((flag #f))
                       (dynamic-wind
                         (lambda () (set!server-buffer-clients #f))
                         (lambda ()
                           (kill-buffer (current-buffer))
                           (set! flag #t))
                         (lambda ()
                           (unless flag
                             (set!server-buffer-clients (list proc))))))))))
             buffers)
            (unless noframe
              (for-each
               (lambda (frame)
                 (when (and (frame-live-p frame)
                            (equal? proc (frame-parameter frame 'client)))
                   (set-frame-parameter frame 'client #f)
                   (delete-frame frame)))
               (frame-list)))
            (unless (eq? noframe 'dont-kill-client)
              (set! server-clients (delq proc server-clients)))
            (unless (eq? noframe 'dont-kill-client)
              (if (eq? (process-status proc) 'open)
                  (delete-process proc))
              (server-log "Deleted" proc))))))

    (define server-log #f)
    ;; ^ `server-log': log the protocol when non-nil.

    (define server-log-time-function current-time-string)

    (define (server-log string . client-arg)
      ;; `server.el:430': "If option `server-log' is non-nil, log STRING
      ;; to `server-buffer'."
      (let ((client (if (pair? client-arg) (car client-arg) #f)))
        (when server-log
          (with-current-buffer (get-buffer-create server-buffer)
            (goto-char (point-max))
            (insert (server-log-time-function))
            (insert (cond
                     ((not client) " ")
                     ((list? client) (format " %s: " (car client)))
                     (else (format " %s: " client))))
            (insert string)
            (unless (bolp) (insert "\n"))))))

    (define server-buffer " *server*")
    ;; ^ `server-buffer': the process filter's safe current buffer.

    (define (server-sentinel proc msg)
      ;; `server.el:461': "The process sentinel for Emacs server
      ;; connections."
      (when (and (eq? (process-status proc) 'open)
                 (process-query-on-exit-flag proc))
        (set-process-query-on-exit-flag proc #f))
      (and (process-contact proc ':server)
           (eq? (process-status proc) 'closed)
           (not internal--daemon-sockname)
           (guard (e (else #f))
             (delete-file (process-get proc ':server-file))))
      (server-log (format "Status changed to %s: %s"
                          (process-status proc) msg)
                  proc)
      (server-delete-client proc))

    (define-syntax server-with-environment
      ;; `server.el:322': "Evaluate BODY with environment variables VARS
      ;; set to those in ENV. The environment variables are then
      ;; restored to their previous values."
      (syntax-rules ()
        ((_ env vars body ...)
         (let ((%env env))
           (parameterize
               ((*process-environment*
                 (append
                  (map (lambda (var)
                         (let ((value (getenv-internal var %env)))
                           (if (string? value)
                               (string-append var "=" value)
                               var)))
                       (quote vars))
                  (*process-environment*))))
             body ...)))))

    (define (server-unquote-arg arg)
      (let ((out (open-output-string))
            (i 0)
            (n (string-length arg)))
        (let loop ()
          (if (>= i n)
              (get-output-string out)
              (let ((c (string-ref arg i)))
                (if (and (char=? c #\&) (< (+ i 1) n))
                    (let ((next (string-ref arg (+ i 1))))
                      (write-string
                       (cond ((char=? next #\&) "&")
                             ((char=? next #\-) "-")
                             ((char=? next #\n) "\n")
                             (else " "))
                       out)
                      (set! i (+ i 2))
                      (loop))
                    (begin
                      (write-char c out)
                      (set! i (+ i 1))
                      (loop))))))))

    (define (server-quote-arg arg)
      (let ((out (open-output-string)))
        (let loop ((i 0) (n (string-length arg)))
          (unless (>= i n)
            (let ((c (string-ref arg i)))
              (write-string
               (cond ((char=? c #\&) "&&")
                     ((char=? c #\-) "&-")
                     ((char=? c #\newline) "&n")
                     ((char=? c #\space) "&_")
                     (else (string c)))
               out)
              (loop (+ i 1) n))))
        (get-output-string out)))

    (define (server-send-string proc string)
      ;; `server.el:553': "A wrapper around `process-send-string' for
      ;; logging."
      (server-log (concat "Sent " string) proc)
      (process-send-string proc string))

    (define (server-reply-print qtext proc)
      ;; `server.el:904': "Send a `-print QTEXT' command to client
      ;; PROC.  QTEXT must be already quoted."
      (server-send-string proc (concat "-print " qtext "\n")))

    (define (server-ensure-safe-dir dir)
      ;; `server.el:558': "Make sure DIR is a directory with no
      ;; race-condition issues."
      (set! dir (directory-file-name dir))
      (let ((attrs (file-attributes dir 'integer)))
        (unless attrs
          (with-file-modes #o700
            (make-directory dir #t))
          (set! attrs (file-attributes dir 'integer)))
        (let* ((uid (file-attribute-user-id attrs))
               (w32 #f)
               (unsafe
                (cond
                 ((not (eq? #t (file-attribute-type attrs)))
                  (if (not attrs)
                      "its attributes can't be checked"
                      (format "it is a %s"
                              (if (string? (file-attribute-type attrs))
                                  "symlink" "file"))))
                 ((and w32 (zero? uid)) #f)
                 ((and (not (= uid (user-uid)))
                       (not w32))
                  (format "it is not owned by you (owner = %s (%d))"
                          (user-full-name uid) uid))
                 (w32 #f)
                 (else
                  (let ((modes (file-modes dir 'nofollow)))
                    (and (not (zero? (logand (or modes 0) #o077)))
                         (format "it is accessible by others (%03o)" modes)))))))
          (when unsafe
            (error "`%s' is not a safe directory because %s"
                   (expand-file-name dir) unsafe)))))

    (define-command (server-generate-key)
      ;; `server.el:603': "Generate and return a random authentication
      ;; key."  Emacs's `cl-loop ... concat` answers the string.
      "Generate and return a random authentication key."
      (interactive)
      (let ((chars (let loop ((i 0) (acc '()))
                     (if (>= i 64)
                         (list->string (reverse acc))
                         (loop (+ i 1)
                               (cons (integer->char (+ 33 (random 94))) acc))))))
        (insert chars)
        chars))

    (define (server-get-auth-key)
      ;; `server.el:614': "Return server's authentication key."
      (let ((key (*server-auth-key*)))
        (if key
            (if (string-match-p "^[!-~]\\{64\\}$" key)
                key
                (error "The key `%s' is invalid" key))
            (server-generate-key))))

    (define (server--file-name)
      ;; `server.el:623': "Return the file name to use for the server
      ;; socket."
      (expand-file-name (*server-name*)
                        (if (*server-use-tcp*) (*server-auth-dir*)
                            server-socket-dir)))

    (define (server-stop . noframe-arg)
      ;; `server.el:628': "If this Emacs process has a server
      ;; communication subprocess, stop it."
      (let ((noframe (if (pair? noframe-arg) (car noframe-arg) #f))
            (server-file (server--file-name))
            (stopped-p #f))
        (when server-process
          (guard (e (else #f)) (delete-process server-process))
          (server-log "Stopped server")
          (set! stopped-p #t)
          (set! server-process #f)
          (set!server-mode-variable! #f)
          (*global-minor-modes* (delq 'server-mode (*global-minor-modes*)))
          (server-apply-stop-automatically))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (if (not (eq? #t (server-running-p (*server-name*))))
                (guard (e (else #f))
                  (delete-file server-file)
                  (when (equal? (file-name-directory
                                 (directory-file-name
                                  (file-name-directory server-file)))
                                "/tmp/")
                    (guard (e (else #f))
                      (delete-directory
                       (file-name-directory server-file)))))
                (raise (make-server-running-external
                        (format "The existing Emacs server, called \"%s\", could not be stopped."
                                (*server-name*))))))
          (lambda ()
            (let loop ()
              (when (pair? server-clients)
                (server-delete-client (car server-clients) noframe)
                (loop)))))
        stopped-p))

    (define-command (server-start . rest)
      ;; `server.el:671': "Allow this Emacs process to be a server for
      ;; client processes."
      "Allow this Emacs process to be a server for client processes.
This starts a server communications subprocess through which client
\"editors\" can send your editing commands to this Emacs job.
To use the server, set up the program `emacsclient' in the Emacs
distribution as your standard \"editor\"."
      (interactive "P")
      (let ((leave-dead (if (pair? rest) (car rest) #f))
            (inhibit-prompt (if (and (pair? rest) (pair? (cdr rest)))
                                (cadr rest) #f)))
        (when (or (not (pair? server-clients))
                  (cond ((and (daemonp) #f) leave-dead)
                        (inhibit-prompt #t)
                        (else (yes-or-no-p
                               "The current server still has clients; delete them? "))))
          (guard (err
                  ((server-running-external? err)
                   (cond
                    ((not leave-dead)
                     (display-warning
                      'server
                      (concat "Unable to start the Emacs server.\n"
                              (server-running-external-message err)
                              (substitute-command-keys
                               (concat "\nTo start the server in this Emacs session, stop "
                                       "the existing server or call \\[server-force-delete] "
                                       "to forcibly disconnect it.")))
                      ':warning)
                     (set! leave-dead #t))
                    (else
                     (display-warning
                      'server
                      (concat "Unable to stop the Emacs server.\n"
                              (server-running-external-message err)
                              (substitute-command-keys
                               (concat "\n(Perhaps it was run from a different Emacs session?)\n"
                                       "You can try stopping the server forcibly by calling \\[server-force-delete].")))
                      ':warning)))))
            (if (and internal--daemon-sockname
                     (not *server--external-socket-initialized*))
                (set! *server--external-socket-initialized* #t)
                (when (server-stop)
                  (message (if leave-dead "Stopped server" "Restarting server")))))
          (unless leave-dead
            (let ((server-file (server--file-name)))
              (server-ensure-safe-dir (file-name-directory server-file))
              (with-file-modes #o700
                ;; `delete-frame-functions' and `suspend-tty-functions'
                ;; are not carried (frame.scm's header): there is one
                ;; terminal and no client frames to delete by hand.
                (add-hook *kill-emacs-query-functions*
                          (lambda () (server-kill-emacs-query-function)))
                (add-hook *kill-emacs-hook*
                          (lambda () (server-force-stop)) #t)
                (set! server-process
                      (apply make-network-process
                             (append
                              (list ':name (*server-name*)
                                    ':server #t
                                    ':noquery #t
                                    ':sentinel server-sentinel
                                    ':filter server-process-filter
                                    ':coding (cons 'raw-text-unix 'utf-8-unix))
                              (if (*server-use-tcp*)
                                  (list ':family 'ipv4
                                        ':service (or (*server-port*) #t)
                                        ':host (or (*server-host*) 'local)
                                        ':plist '(:authenticated #f))
                                  (list ':family 'local
                                        ':service server-file
                                        ':plist '(:authenticated #t))))))
                (server-apply-stop-automatically)
                (unless server-process (error "Could not start server process"))
                (server-log "Started server")
                (process-put server-process ':server-file server-file)
                (set!server-mode-variable! #t)
                (*global-minor-modes* (cons 'server-mode (*global-minor-modes*)))
                (when (*server-use-tcp*)
                  (let ((auth-key (server-get-auth-key)))
                    (process-put server-process ':auth-key auth-key)
                    (with-temp-file server-file
                      (insert (format-network-address
                               (process-contact server-process ':local))
                              " " (number-to-string (emacs-pid))
                              "\n" auth-key))))))))))
    (define (server-force-stop)
      ;; `server.el:760': "Kill all connections to the current server."
      (guard (e (else #f)) (server-stop 'noframe)))

    (define-command (server-force-delete . name-arg)
      ;; `server.el:767': "Unconditionally delete connection file for
      ;; server NAME."
      "Unconditionally delete connection file for server NAME.
If server is running, it is first stopped.
NAME defaults to `server-name'.  With argument, ask for NAME."
      (interactive "P")
      (let* ((ask (if (pair? name-arg) (car name-arg) #f))
             (name (if ask
                       (read-from-minibuffer
                        (format "Server name (default %s): " (*server-name*))
                        #f #f #f (*server-name*))
                       (*server-name*)))
             (file (expand-file-name name
                                     (if (*server-use-tcp*)
                                         (*server-auth-dir*)
                                         server-socket-dir))))
        (when (server-mode-variable)
          (guard (e (else #f)) (server-mode -1)))
        (guard (e (else (message "No connection file %S" file)))
          (delete-file file)
          (message "Connection file %S deleted" file))))

    (define (server-running-p . name-arg)
      ;; `server.el:785': "Test whether server NAME is running."
      (let ((name (or (and (pair? name-arg) (car name-arg)) (*server-name*))))
        (guard (e (else #f))
          (if (*server-use-tcp*)
              (with-temp-buffer
                (set!buffer-default-directory (current-buffer) (*server-auth-dir*))
                ;; `insert-file-contents-literally' is not ported; the auth file is
                ;; ASCII, so decoding it changes nothing.
                (insert-file-contents (expand-file-name name))
                (or (and (looking-at "127\\.0\\.0\\.1:[0-9]+ \\([0-9]+\\)")
                         (assq 'comm
                               (process-attributes
                                (string-to-number (match-string 1))))
                         #t)
                    'other))
              (begin
                (delete-process
                 (make-network-process
                  ':name "server-client-test" ':family 'local ':server #f
                  ':noquery #t
                  ':service (expand-file-name name server-socket-dir)))
                #t)))))

    (define server-mode-map (make-sparse-keymap))

    (define-minor-mode server-mode
      "Toggle Server mode.

Server mode runs a process that accepts commands from the
`emacsclient' program.  See Info node `Emacs server' and
`server-start' for details."
      :global #t
      :version "22.1"
      :keymap server-mode-map
      (server-start (not (server-mode-variable))))

    (define (server-eval-and-print expr proc)
      ;; `server.el:822': "Eval EXPR and send the result back to client
      ;; PROC."
      (let ((v (with-local-quit
                 (eval (car (read-from-string expr))
                       (resolve-module '(guile-user))))))
        (when proc
          (server-reply-print (server-quote-arg
                               (pp-to-string v))
                              proc))))

    (define-command (server-edit . arg)
      ;; `server.el:1770': "Switch to next server editing buffer; say
      ;; \"Done\" for current buffer."
      "Switch to next server editing buffer; say \"Done\" for current buffer."
      (interactive "P")
      (let ((arg (if (pair? arg) (car arg) #f)))
        (cond
         ((or arg
              (not server-process)
              (memq (process-status server-process) '(signal exit)))
          (server-mode 1))
         ((pair? server-clients)
          (apply server-switch-buffer (server-done)))
         (else (message "No server editing buffers exist")))))

    (define-command (server-edit-abort)
      ;; `server.el:1798': "Abort editing the current client buffer."
      "Abort editing the current client buffer."
      (interactive)
      (if (pair? server-clients)
          (for-each
           (lambda (proc)
             (server-send-string
              proc (concat "-error "
                           (server-quote-arg "Aborted by the user") "\n")))
           server-clients)
          (message "This buffer has no clients")))

    ;;----------------------------------------------------------------
    ;; Frames - the parts this tree can make.
    ;;----------------------------------------------------------------

    (define (server-create-tty-frame tty type proc . parameters)
      ;; `server.el:910': Emacs puts the client on its own tty.  There is
      ;; one terminal here, so a tty frame cannot be made - the named
      ;; gap this file's header records.
      (unless tty (error "Invalid terminal device"))
      (unless type (error "Invalid terminal type"))
      (error "Terminal frames are not supported by this editor"))

    (define (server-create-window-system-frame display nowait proc parent-id
                                               . parameters)
      ;; `server.el:942': make a GUI frame on DISPLAY, or tell the client
      ;; the window system is unsupported.
      (let* ((display (or display
                          (frame-parameter #f 'display)
                          (error "Please specify display")))
             (parameters (if (pair? parameters) (car parameters) '())))
        (guard (e (else
                   (server-log "Window system unsupported" proc)
                   (server-send-string proc "-window-system-unsupported \n")
                   #f))
          (server--create-frame nowait proc parameters))))

    (define (server-create-dumb-terminal-frame nowait proc . parameters)
      ;; `server.el:975': the client is on a dumb terminal, so use the
      ;; selected terminal's frame instead.
      (let ((frame (server--create-frame
                    nowait proc (if (pair? parameters) (car parameters) '()))))
        (process-put proc 'no-delete-terminal #t)
        frame))

    (define (server--create-frame nowait proc parameters)
      ;; `server.el:987'.
      (let ((frame (make-frame
                    (append (list (cons 'client (if nowait 'nowait proc))
                                  (cons 'environment (process-get proc 'env)))
                            (or parameters '())))))
        (server-log (format "%s created" frame) proc)
        (select-frame frame)
        (process-put proc 'frame frame)
        (process-put proc 'terminal (frame-parameter frame 'display))
        frame))

    (define (server-select-display display)
      ;; `server.el:1040': `make-frame-on-display' has no counterpart,
      ;; and with one display there is nothing to select.
      #f)

    (define (server-unselect-display frame)
      ;; `server.el:1070': delete a temporary frame that is still only
      ;; showing its dummy buffer.
      (when (frame-live-p frame)
        (let ((buffer (frame-parameter frame 'server-dummy-buffer)))
          (if (and (one-window-p 'nomini frame)
                   (eq? (window-buffer (frame-first-window frame)) buffer))
              (delete-frame frame)
              (begin
                (set-frame-parameter frame 'visibility #t)
                (set-frame-parameter frame 'server-dummy-buffer #f)))
          (when (buffer-live-p buffer)
            (kill-buffer buffer)))))

    (define (server-goto-toplevel proc)
      ;; `server.el:1018': leave isearch and the minibuffer first.
      (guard (e (else (message #f)))
        (for-each
         (lambda (buffer)
           (with-current-buffer buffer
             (when (and (local-variable-p 'isearch-mode (current-buffer))
                        (buffer-local-value (current-buffer)
                                            'isearch-mode #f))
               (abort-recursive-edit))))
         (buffer-list)))
      (when (> (minibuffer-depth) 0)
        (run-with-timer 0 #f (lambda () (server-execute-continuation proc)))
        (top-level)))

    (define (server-execute-continuation proc)
      ;; `server.el:1065'.
      (let ((continuation (process-get proc 'continuation)))
        (process-put proc 'continuation #f)
        (if continuation (guard (e (else #f)) (continuation)))))

    (define server--process-filter-pending '())
    (define server--process-filter-active #f)

    (define (server-process-filter proc string)
      ;; `server.el:1092': queue and run the pending filters in order.
      (set! server--process-filter-pending
            (nconc server--process-filter-pending (list (cons proc string))))
      (unless server--process-filter-active
        (server--process-filter-all-pending)))

    (define (server--process-filter-all-pending)
      ;; `server.el:1130'.
      (let ((server--process-filter-active #t))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (let loop ()
              (when (pair? server--process-filter-pending)
                (let ((oldest (car server--process-filter-pending)))
                  (set! server--process-filter-pending
                        (cdr server--process-filter-pending))
                  (server--process-filter-1 (car oldest) (cdr oldest))
                  (loop)))))
          (lambda ()
            (when (pair? server--process-filter-pending)
              (run-with-timer 0 #f server--process-filter-all-pending))))))

    (define (server--message-sit-for time . args)
      ;; `server.el:1142'.
      (apply message args)
      (unless (pair? server--process-filter-pending)
        (sit-for time)))

    (define (%with-default-directory directory thunk)
      (let ((buffer (current-buffer))
            (saved (default-directory)))
        (dynamic-wind
          (lambda () (set!buffer-default-directory buffer directory))
          thunk
          (lambda () (set!buffer-default-directory buffer saved)))))

    (define (server--process-filter-1 proc string)
      ;; `server.el:1151', the emacsclient protocol.
      (server-log (concat "Received " string) proc)
      (call/cc
       (lambda (return)
         ;; Authentication first.
         (unless (process-get proc ':authenticated)
           (if (and (string-match "-auth \\([!-~]+\\)[ \n]?" string)
                    (equal? (match-string 1 string)
                            (process-get proc ':auth-key)))
               (begin
                 (set! string (substring string (match-end 0)))
                 (process-put proc ':authenticated #t)
                 (server-log "Authentication successful" proc))
               (begin
                 (server-log "Authentication failed" proc)
                 (server--message-sit-for 2 "Authentication failed")
                 (server-send-string
                  proc (concat "-error "
                               (server-quote-arg "Authentication failed")
                               "\n"))
                 (run-with-timer 1 #f (lambda () (delete-process proc)))
                 (return #f))))
         (let ((prev (process-get proc 'previous-string)))
           (when prev
             (set! string (concat prev string))
             (process-put proc 'previous-string #f)))
         (guard (err (else (server-return-error proc err)))
           (server-add-client proc)
           (server-send-string proc (concat "-emacs-pid "
                                            (number-to-string (emacs-pid))
                                            "\n"))
           (if (not (string-match "\n" string))
               (when (> (string-length string) 0)
                 (process-put proc 'previous-string string))
               (begin
                 (let* ((request (substring string 0 (match-beginning 0)))
                        (nowait #f)
                        (frame #f)
                        (display #f)
                        (parent-id #f)
                        (dontkill #f)
                        (commands '())
                        (evalexprs '())
                        (dir #f)
                        (use-current-frame #f)
                        (frame-parameters '())
                        (tty-name #f)
                        (tty-type #f)
                        (files '())
                        (filepos #f)
                        (string (substring string (match-end 0))))
                   (when (or (= (string-length request) 0)
                             (not (char=? (string-ref request
                                                      (- (string-length request) 1))
                                          #\space)))
                     (error "emacsclient request did not end in SPC: %S" request))
                   (let ((args-left
                          (map server-unquote-arg
                               (nbutlast (split-string request " ")))))
                     (let loop ()
                       (unless (null? args-left)
                         (let ((arg (car args-left)))
                           (set! args-left (cdr args-left))
                           (cond
                            ((string=? arg "-version") (set! args-left (cdr args-left)))
                            ((string=? arg "-nowait") (set! nowait #t))
                            ((string=? arg "-current-frame") (set! use-current-frame #t))
                            ((string=? arg "-frame-parameters")
                             (let ((alist (car args-left)))
                               (set! args-left (cdr args-left))
                               (set! frame-parameters
                                     (car (read-from-string alist)))))
                            ((string=? arg "-display")
                             (set! display (car args-left))
                             (set! args-left (cdr args-left))
                             (when (= (string-length display) 0)
                               (set! display #f)))
                            ((string=? arg "-parent-id")
                             (set! parent-id (car args-left))
                             (set! args-left (cdr args-left))
                             (when (= (string-length parent-id) 0)
                               (set! parent-id #f)))
                            ((string=? arg "-window-system")
                             (when (display-graphic-p (*current-frame*))
                               (set! dontkill #t)
                               (set! tty-name 'window-system)))
                            ((string=? arg "-resume")
                             (set! dontkill #t)
                             (set! commands
                                   (cons (lambda () #f) commands)))
                            ((string=? arg "-suspend")
                             (set! dontkill #t)
                             (set! commands
                                   (cons (lambda () #f) commands)))
                            ((string=? arg "-ignore")
                             (set! dontkill #t)
                             (set! args-left (cdr args-left)))
                            ((string=? arg "-tty")
                             (set! tty-name (car args-left))
                             (set! tty-type (cadr args-left))
                             (set! args-left (cddr args-left))
                             (set! dontkill
                                   (or dontkill (not use-current-frame))))
                            ((string=? arg "-position")
                             (let ((a (car args-left)))
                               (set! args-left (cdr args-left))
                               (if (not (string-match "\\+\\([0-9]+\\)\\(?::\\([0-9]+\\)\\)?" a))
                                   (error "Invalid -position command in client args"))
                               (set! filepos
                                     (cons (string-to-number (match-string 1 a))
                                           (string-to-number
                                            (or (match-string 2 a) ""))))))
                            ((string=? arg "-file")
                             (let ((file (car args-left)))
                               (set! args-left (cdr args-left))
                               (set! file (expand-file-name file dir))
                               (set! files (cons (cons file filepos) files))
                               (server-log
                                (format "New file: %s %s"
                                        file (or filepos ""))
                                proc))
                             (set! filepos #f))
                            ((string=? arg "-eval")
                             (if use-current-frame
                                 (set! use-current-frame 'always))
                             (let ((expr (car args-left)))
                               (set! args-left (cdr args-left))
                               (set! evalexprs (cons expr evalexprs))
                               (set! filepos #f)))
                            ((string=? arg "-env")
                             (let ((var (car args-left)))
                               (set! args-left (cdr args-left))
                               (process-put proc 'env
                                            (cons var (process-get proc 'env)))))
                            ((string=? arg "-dir")
                             (set! dir (car args-left))
                             (set! args-left (cdr args-left))
                             (set! dir (command-line-normalize-file-name dir))
                             (process-put proc 'server-client-directory dir))
                            (else (error "Unknown command: %s" arg))))
                           (loop))))
                   ;; Both -nowait and -tty with files or expressions:
                   ;; use an existing frame.
                   (when (and nowait
                              (not (eq? tty-name 'window-system))
                              (or (pair? files) (pair? commands) (pair? evalexprs)))
                     (set! use-current-frame #t))
                   (set! frame
                         (cond
                          ((and use-current-frame
                                (or (eq? use-current-frame 'always)
                                    (not (and (daemonp)
                                              (null? (cdr (frame-list)))))))
                           (set! tty-name #f)
                           (set! tty-type #f)
                           (if display (server-select-display display))
                           #f)
                          ((equal? tty-type "dumb")
                           (server-create-dumb-terminal-frame
                            nowait proc frame-parameters))
                          ((eq? tty-name 'window-system)
                           (server-create-window-system-frame
                            display nowait proc parent-id frame-parameters))
                          (tty-name
                           (server-create-tty-frame tty-name tty-type proc
                                                    frame-parameters))
                          (else #f)))
                   (process-put
                    proc 'continuation
                    (lambda ()
                      (with-current-buffer (get-buffer-create server-buffer)
                        (%with-default-directory
                         (if (and dir (file-directory-p dir))
                             dir
                             (default-directory))
                         (lambda ()
                           (server-execute proc files nowait commands
                                           evalexprs dontkill frame tty-name))))))
                   (when (or frame (pair? files))
                     (server-goto-toplevel proc))
                   (server-execute-continuation proc))))))))
    (define (server-execute proc files nowait commands evalexprs dontkill frame tty-name)
      ;; `server.el:1503'.
      (with-local-quit
       (guard (err (else (server-return-error proc err)))
         (let ((buffers (server-visit-files files proc nowait)))
           (for-each (lambda (command) (command)) (nreverse commands))
           (let loop ((exprs (nreverse evalexprs)))
             (when (pair? exprs)
               (server-eval-and-print (car exprs) proc)
               (loop (cdr exprs))))
           (unless (or (pair? files) (pair? commands) (pair? evalexprs))
             (let ((buf
                    (let ((choice initial-buffer-choice))
                      (cond ((string? choice) (find-file-noselect choice))
                            ((procedure? choice) (choice))
                            (else #f)))))
               (switch-to-buffer
                (if (buffer-live-p buf) buf (get-scratch-buffer-create))
                'norecord)))
           (cond
            (nowait
             (server-log "Close nowait client" proc)
             (server-delete-client proc))
            ((and (not dontkill) (null? buffers))
             (server-log "Close empty client" proc)
             (server-delete-client proc)))
           (cond
            ((or (buffer-local-value (current-buffer) 'isearch-mode #f)
                 (minibufferp))
             #f)
            ((and frame (null? buffers))
             (run-hooks server-after-make-frame-hook)
             (when (*server-client-instructions*)
               (message "%s"
                        (substitute-command-keys
                         "When done with this frame, type \\[delete-frame]"))))
            ((pair? buffers)
             (run-hooks server-after-make-frame-hook)
             (server-switch-buffer
              (car buffers) #f (cdr (car files)) 'this-frame)
             (run-hooks server-switch-hook)
             (when (and (not nowait) (*server-client-instructions*))
               (message "%s"
                        (substitute-command-keys
                         "When done with a buffer, type \\[server-edit]")))))
           (when (and frame (not tty-name))
             (server-unselect-display frame))))))

    (define (server-return-error proc err)
      ;; `server.el:1568'.
      (guard (e (else #f))
        (server--message-sit-for 2 (error-message-string err))
        (server-send-string
         proc (concat "-error "
                      (server-quote-arg (error-message-string err))
                      "\n"))
        (server-log (error-message-string err) proc)
        (run-with-timer 5 #f (lambda () (delete-process proc)))))

    (define (server-goto-line-column line-col)
      ;; `server.el:1590'.
      (when line-col
        (goto-char (point-min))
        (forward-line (- (car line-col) 1))
        (let ((column-number (cdr line-col)))
          (when (> column-number 0)
            (move-to-column (- column-number 1))))))

    (define (server-visit-files files proc . nowait-arg)
      ;; `server.el:1599'.
      (let ((nowait (and (pair? nowait-arg) (car nowait-arg)))
            (client-record '()))
        (parameterize ((*last-nonmenu-event* #t))
          (save-current-buffer
           (lambda ()
             (for-each
              (lambda (file)
                (let* ((filen (car file))
                       (obuf (get-file-buffer filen)))
                  (file-name-history--add filen)
                  (if (not obuf)
                      (begin
                        (run-hooks *pre-command-hook*)
                        (set-buffer (find-file-noselect filen)))
                      (begin
                        (set-buffer obuf)
                        (run-hooks *pre-command-hook*)
                        (cond
                         ((file-exists-p filen)
                          (unless (verify-visited-file-modtime obuf)
                            (revert-buffer #t #f)))
                         ((pair? (visited-file-modtime))
                          (when (y-or-n-p
                                 (concat "File no longer exists: " filen
                                         ", write buffer to file? "))
                            (write-file filen #f))))
                        (unless (server-buffer-clients)
                          (set!server-existing-buffer #t))))
                  (server-goto-line-column (cdr file))
                  (run-hooks server-visit-hook)
                  (run-hooks *post-command-hook*))
                (unless nowait
                  (add-hook *kill-buffer-hook* server-kill-buffer #f #t)
                  (set!server-buffer-clients
                   (cons proc (or (server-buffer-clients) '()))))
                (set! client-record (cons (current-buffer) client-record)))
              files)))
          (unless nowait
            (process-put proc 'buffers
                         (nconc (process-get proc 'buffers) client-record)))
          client-record)))

    (define server-kill-buffer-running #f)

    (define (server-buffer-done buffer . for-killing-arg)
      ;; `server.el:1666'.
      (let ((for-killing (and (pair? for-killing-arg) (car for-killing-arg)))
            (next-buffer #f)
            (killed #f))
        (for-each
         (lambda (proc)
           (let ((buffers (process-get proc 'buffers)))
             (or next-buffer
                 (set! next-buffer (nth 1 (memq buffer buffers))))
             (when buffers
               (set! buffers (delq buffer buffers))
               (for-each
                (lambda (b)
                  (when (and (bufferp b) (not (buffer-live-p b)))
                    (set! buffers (delq b buffers))))
                buffers)
               (process-put proc 'buffers buffers)
               (unless (pair? buffers)
                 (server-log "Close" proc)
                 (if for-killing
                     (save-current-buffer
                      (lambda ()
                        (server-delete-client
                         proc find-alternate-file-dont-kill-client)))
                     (server-delete-client proc))))))
         server-clients)
        (when (and (bufferp buffer) (buffer-name buffer))
          (let ((server-kill-buffer-running #t))
            (with-current-buffer buffer
              (set!server-buffer-clients #f)
              (run-hooks server-done-hook))
            (if (not (buffer-name buffer))
                (set! killed #t)
                (unless for-killing
                  (when (and (not killed)
                             (*server-kill-new-buffers*)
                             (with-current-buffer buffer
                               (not (server-existing-buffer))))
                    (set! killed #t)
                    (bury-buffer buffer)
                    (with-current-buffer buffer
                      (set-buffer-modified-p #f))
                    (kill-buffer buffer))
                  (unless killed
                    (if (server-temp-file-p buffer)
                        (begin
                          (with-current-buffer buffer
                            (set-buffer-modified-p #f))
                          (kill-buffer buffer)
                          (set! killed #t))
                        (bury-buffer buffer)))))))
        (list next-buffer killed)))

    (define (server-temp-file-p . buffer-arg)
      ;; `server.el:1730'.
      (let ((buffer (if (pair? buffer-arg) (car buffer-arg) (current-buffer))))
        (let ((file (buffer-file-name buffer)))
          (and file
               (string-match-p (*server-temp-file-regexp*) file)))))

    (define (server-done)
      ;; `server.el:1742'.
      (when (server-buffer-clients)
        (if (server-temp-file-p)
            (save-buffer)
            (when (and (buffer-modified-p)
                       (buffer-file-name)
                       (y-or-n-p (concat "Save file "
                                         (buffer-file-name) "? ")))
              (save-buffer)))
        (server-buffer-done (current-buffer))))

    (define (server-kill-emacs-query-function)
      ;; `server.el:1760'.
      (let ((this-client (frame-parameter (*current-frame*) 'client)))
        (or (not (let loop ((rest server-clients))
                   (cond ((null? rest) #f)
                         ((not (eq? (car rest) this-client))
                          (let inner ((bs (process-get (car rest) 'buffers)))
                            (cond ((null? bs) (loop (cdr rest)))
                                  ((buffer-live-p (car bs)) #t)
                                  (else (inner (cdr bs))))))
                         (else (loop (cdr rest))))))
            (yes-or-no-p
             "This Emacs session has other clients; exit anyway? "))))

    (define (server-kill-buffer)
      ;; `server.el:1773'.
      (or server-kill-buffer-running
          (and (server-buffer-clients)
               (let ((server-kill-buffer-running #t))
                 (when server-process
                   (server-buffer-done (current-buffer) #t))))))

    (define (server-switch-buffer . args)
      ;; `server.el:1808'.
      (let ((next-buffer (if (pair? args) (car args) #f))
            (killed-one (if (and (pair? args) (pair? (cdr args)))
                            (cadr args) #f))
            (filepos (if (and (pair? args) (pair? (cdr args))
                              (pair? (cddr args)))
                         (list-ref args 2) #f))
            (this-frame-only (if (and (pair? args) (pair? (cdr args))
                                      (pair? (cddr args))
                                      (pair? (cdddr args)))
                                 (list-ref args 3) #f)))
        (if (not next-buffer)
            (begin
              (let loop ((rest server-clients))
                (unless (or (null? rest) next-buffer)
                  (let ((proc (car rest)))
                    (when (or (not (process-get proc 'frame))
                              (eq? (process-get proc 'frame) (selected-frame)))
                      (set! next-buffer (car (process-get proc 'buffers))))
                    (loop (cdr rest)))))
              (and next-buffer (server-switch-buffer next-buffer killed-one))
              (unless (or next-buffer killed-one (window-dedicated-p))
                (message "No server buffers remain to edit")))
            (if (not (buffer-live-p next-buffer))
                (apply server-switch-buffer (server-buffer-done next-buffer))
                (begin
                  (if (procedure? (*server-window*))
                      ((*server-window*) next-buffer)
                      (let ((win (get-buffer-window next-buffer
                                                    (if this-frame-only #f 0))))
                        (if (and win (not (*server-window*)))
                            (begin
                              (select-window win)
                              (set-buffer next-buffer)
                              (when filepos
                                (server-goto-line-column filepos)))
                            (begin
                              (cond ((window-live-p (*server-window*))
                                     (select-window (*server-window*)))
                                    ((and (framep (*server-window*))
                                          (frame-live-p (*server-window*)))
                                     (select-window
                                      (frame-selected-window (*server-window*))))
                                    ((framep (*server-window*))
                                     (let ((f (make-frame)))
                                       (select-window (frame-selected-window f))))
                                    (else #f))
                              (when (window-minibuffer-p)
                                (select-window (next-window #f 'nomini
                                                            (if this-frame-only #f 0))))
                              (when (window-dedicated-p)
                                (let ((w (get-window-with-predicate
                                          (lambda (w)
                                            (not (window-dedicated-p w)))
                                          'nomini 'visible (selected-window))))
                                  (when w (select-window w))))
                              (guard (e (else (pop-to-buffer next-buffer)))
                                (switch-to-buffer next-buffer))))))
                  (when (*server-raise-frame*)
                    (select-frame-set-input-focus (window-frame (selected-window)))))))))

    (define (server-save-buffers-kill-terminal arg)
      ;; `server.el:1892', called from `save-buffers-kill-terminal'.
      (let ((stop-automatically
             (and (daemonp)
                  (memq *server-stop-automatically*
                        '(kill-terminal delete-frame))))
            (proc (frame-parameter (*current-frame*) 'client)))
        (cond
         ((eq? proc 'nowait)
          (if (length> (frame-list) (if stop-automatically 2 1))
              (begin (save-some-buffers arg #f) (delete-frame))
              (save-buffers-kill-emacs arg)))
         ((processp proc)
          (let ((other-client-frame
                 (let loop ((frames (frame-list)))
                   (cond ((null? frames) #f)
                         (else
                          (let ((p (frame-parameter (car frames) 'client)))
                            (if (and p (not (eq? proc p)))
                                #t
                                (loop (cdr frames)))))))))
            (if (or (not stop-automatically)
                    (length> server-clients 1)
                    other-client-frame)
                (let ((buffers (process-get proc 'buffers)))
                  (save-some-buffers
                   arg (if (pair? buffers)
                           (lambda () (memq (current-buffer) buffers))
                           (and arg #t))))
                (save-buffers-kill-emacs arg))
            (server-delete-client proc)))
         (else (error "Invalid client frame")))))

    (define (server-stop-automatically--handle-delete-frame frame)
      ;; `server.el:1937'.
      (when (null? (cddr (frame-list)))
        (let ((*server-stop-automatically* #f))
          (save-buffers-kill-emacs #t))))

    (define (server-stop-automatically--maybe-kill-emacs)
      ;; `server.el:1944'.
      (unless (pair? (cdr (frame-list)))
        (when (and
               (not (let loop ((bs (buffer-list)))
                      (cond ((null? bs) #f)
                            ((and (buffer-file-name (car bs))
                                  (buffer-modified-p (car bs))) #t)
                            (else (loop (cdr bs))))))
               (not (let loop ((ps (process-list)))
                      (cond ((null? ps) #f)
                            ((and (memq (process-status (car ps))
                                        '(run stop open listen))
                                  (process-query-on-exit-flag (car ps)))
                             #t)
                            (else (loop (cdr ps)))))))
          (save-buffers-kill-emacs #t))))

    (define (server-apply-stop-automatically)
      ;; `server.el:1969'.
      (when (daemonp)
        (let ((empty-timer-p #f)
              (delete-frame-p #f))
          (when server-process
            (cond ((eq? *server-stop-automatically* 'empty)
                   (set! empty-timer-p #t))
                  ((eq? *server-stop-automatically* 'delete-frame)
                   (set! delete-frame-p #t))))
          (if empty-timer-p
              (unless server-stop-automatically--timer
                (set! server-stop-automatically--timer
                      (run-with-timer
                       10 2 (lambda ()
                              (server-stop-automatically--maybe-kill-emacs)))))
              (when server-stop-automatically--timer
                (cancel-timer server-stop-automatically--timer)
                (set! server-stop-automatically--timer #f)))
          (if delete-frame-p
              (add-hook 'delete-frame-functions
                        (lambda (frame)
                          (server-stop-automatically--handle-delete-frame frame)))
              (remove-hook 'delete-frame-functions
                           (lambda (frame)
                             (server-stop-automatically--handle-delete-frame frame))))))
      *server-stop-automatically*)

    (define-custom *server-stop-automatically* #f
      "If non-nil, stop the server under the requested conditions.

If this is the symbol `empty', stop the server when it has no
remaining clients, no remaining unsaved file-visiting buffers,
and no running processes with a `query-on-exit' flag.

If this is the symbol `delete-frame', ask the user when the last
frame is deleted whether each unsaved file-visiting buffer must
be saved and each running process with a `query-on-exit' flag
can be stopped, and if so, stop the server itself.

If this is the symbol `kill-terminal', ask the user when the
terminal is killed with \\[save-buffers-kill-terminal] \
whether each unsaved file-visiting
buffer must be saved and each running process with a `query-on-exit'
flag can be stopped, and if so, stop the server itself."
      :type '(choice
              (const :tag "Never" nil)
              (const :tag "When no clients, unsaved files, or processes"
                     empty)
              (const :tag "When killing last terminal" kill-terminal)
              (const :tag "When killing last terminal or frame" delete-frame))
      :version "29.1"
      :group 'external)

    (define-command (server-stop-automatically value)
      ;; `server.el:2001'.
      "Automatically stop the Emacs server as specified by VALUE.
This sets the variable `server-stop-automatically' (which see)."
      (interactive "P")
      (customize-set-variable '*server-stop-automatically* value)
      value)

    ;; `server.el:2007`'s `(define-key ctl-x-map "#" 'server-edit)'.
    ;; This tree has no `ctl-x-map' (C-x chords are flat); the binding is
    ;; flat as well, and `server-edit' is `C-x #'.
    (define-key *default-keymap* (kbd "C-x #") server-edit)

    (define (server-unload-function)
      ;; `server.el:2010'.
      (guard (e (else #f)) (server-stop 'noframe))
      (save-current-buffer
       (lambda ()
         (for-each
          (lambda (buffer)
            (set-buffer buffer)
            (remove-hook 'kill-buffer-hook server-kill-buffer #t))
          (buffer-list))))
      #f)

    (define (server-eval-at server form)
      ;; `server.el:2027': contact the server named SERVER and evaluate
      ;; FORM there.
      (let* ((server-dir (if (*server-use-tcp*)
                             (*server-auth-dir*)
                             server-socket-dir))
             (server-file (expand-file-name server server-dir))
             (address #f)
             (port #f)
             (secret #f)
             (process #f))
        (unless (file-exists-p server-file)
          (error "No such server: %s" server))
        (with-temp-buffer
          (when (*server-use-tcp*)
            (insert-file-contents server-file)
            (unless (looking-at "\\([0-9.]+\\):\\([0-9]+\\)")
              (error "Invalid auth file"))
            (set! address (match-string 1))
            (set! port (string-to-number (match-string 2)))
            (forward-line 1)
            (set! secret (buffer-substring (point) (line-end-position)))
            (erase-buffer))
          (unless (set! process
                        (make-network-process
                         ':name "eval-at"
                         ':buffer (current-buffer)
                         ':host address
                         ':service (if (*server-use-tcp*) port server-file)
                         ':family (if (*server-use-tcp*) 'ipv4 'local)
                         ':noquery #t))
            (error "Unable to contact the server"))
          (if (*server-use-tcp*)
              (process-send-string process (concat "-auth " secret "\n")))
          (process-send-string process
                               (concat "-eval "
                                       (server-quote-arg
                                        (format "%S" form))
                                       " \n"))
          (let loop ()
            (when (memq (process-status process) '(open run))
              (accept-process-output process 0.01)
              (loop)))
          (goto-char (point-min))
          (let ((answer ""))
            (let loop ()
              (when (re-search-forward "\n-print\\(-nonl\\)? " #f #t)
                (set! answer
                      (concat answer
                              (buffer-substring
                               (point)
                               (begin (skip-chars-forward "^\n")
                                      (point)))))
                (loop)))
            (if (not (equal? answer ""))
                (guard (e (else
                           (error "Emacs server returned unreadable result of evaluation: %s"
                                  (error-message-string e))))
                  (car (read-from-string (server-unquote-arg answer))))
                #f)))))

    ))
