(define-library (schemacs net tramp-message)
  ;; GNU Emacs's `lisp/net/tramp-message.el' in the file's order: the
  ;; message levels, the debug buffer, the error/warning helpers and the
  ;; debug-message macro.
  ;;
  ;; Named departures and gaps:
  ;;   * The `tramp-file-name` struct (`cl-defstruct`, `:type list
  ;;     :named` from `tramp.el:1610`) and the prefix-format constants
  ;;     and `tramp-file-name-user-domain`/`-host-port` helpers are
  ;;     defined here because `tramp-message` needs them before
  ;;     `tramp.el` exists; `tramp.scm` will import and re-export them
  ;;     rather than redefine them.
  ;;   * `outline-mode`, `font-lock` outline keywords and
  ;;     `trace-function-background` are not ported; debug-buffer setup
  ;;     uses `special-mode-map` and font-lock keywords without the
  ;;     outline face, and `tramp-trace-add-package` is a no-op naming
  ;;     the missing `apropos-internal`.
  ;;   * `tramp-debug-message-buttonize` is a no-op: `help-function-def`
  ;;     and `symbol-file` are `find-func`'s, not ported.
  ;;   * `tramp-debug-message` prints an empty function name where the
  ;;     C walks `backtrace-frames`; Guile stacks are not Emacs frames.
  ;;     `tramp-backtrace` prints a placeholder line for the same reason.
  ;;   * `tramp-error` calls `signal` with the condition symbol and the
  ;;     formatted message, as `tramp-message.el:389` does.
  ;;   * `tramp-current-connection`, `tramp-inhibit-progress-reporter`
  ;;     and `tramp-debug-nesting` are parameters; the C `let`-binds the
  ;;     latter and `setcdr`s the former.
  ;;   * `tramp-get-connection-buffer`, `tramp-get-buffer-string`,
  ;;     `tramp-dissect-file-name`, `tramp-tramp-file-p`,
  ;;     `tramp-get-default-directory`, `tramp-file-name-unify` and
  ;;     `tramp-file-name-equal-p` are seams installed by `tramp.scm`;
  ;;     sensible defaults (identity unify, local get-default-directory,
  ;;     equal-p over the struct) let the message layer work alone.
  ;;   * `with-eval-after-load`/`unload-feature` hooks and `provide` are
  ;;     omitted as in `tramp-compat.scm`.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) while)
    (only (schemacs custom) define-custom)
    (only (schemacs core gv) setf)
    (only (schemacs core cl-macs) cl-defstruct)
    (only (schemacs version) emacs-version)
    (only (schemacs net tramp-compat) tramp-compat-temporary-file-directory)
    (only (schemacs net trampver)
          tramp-version tramp-repository-branch tramp-repository-version)
    (only (schemacs fns)
          concat string-equal nth substring-no-properties symbol-name)
    (only (schemacs subr)
          ignore-errors string-replace error-message-string user-error
          signal condition-case
          string-prefix-p add-to-list car-safe)
    (only (schemacs data) natnump string-to-number)
    (only (schemacs editfns)
          point point-min point-max goto-char insert buffer-substring
          save-excursion
          buffer-substring-no-properties buffer-string
          line-end-position line-beginning-position forward-line
          bobp bolp eobp format format-message message current-message
          system-name user-login-name
          *inhibit-message* delete-region)
    (only (schemacs buffer)
          current-buffer with-current-buffer bufferp buffer-live-p
          buffer-name get-buffer-create use-local-map
          set-buffer-modified-p buffer-local-value set-buffer-local-value!
          call-with-buffer-local default-directory)
    (only (schemacs files) delete-file write-region locate-library kill-buffer
          file-name-unquote)
    (only (schemacs fileio) expand-file-name file-name-absolute-p
          directory-file-name)
    (only (schemacs timefns) format-time-string current-time)
    (only (schemacs keyboard)
          sit-for discard-input local-set-key *last-read-event*)
    (only (schemacs window) pop-to-buffer save-window-excursion)
    (only (schemacs minibuffer) *enable-recursive-minibuffers*)
    (only (schemacs simple) buffer-disable-undo special-mode-map)
    (only (schemacs international mule-cmds)
          set-buffer-file-coding-system)
    (only (schemacs search)
          re-search-forward re-search-backward match-string
          match-beginning match-end save-match-data replace-match)
    (only (schemacs button)
          define-button-type make-text-button button-get)
    (only (schemacs mouse) mouse-event-p mouse-set-point)
    (only (schemacs core warnings) lwarn)
    (only (schemacs font-lock) set!font-lock-keywords!)
    (only (schemacs process)
          processp process-buffer process-get)
    (only (schemacs command) define-command quit-condition?)
    (only (schemacs marker) make-marker set-marker marker-position markerp)
    (only (schemacs symbol-props) get put)
    (only (schemacs xdisp) *message-log-max*))

  (export *tramp-verbose* *tramp-debug-to-file* *tramp-debug-command-messages*
          *tramp-debug-buffer-limit* *tramp-error-show-message-timeout*
          *tramp-trace-functions* tramp-trace-functions
          *tramp-current-connection* tramp-current-connection
          set!tramp-current-connection
          *tramp-inhibit-progress-reporter*
          *tramp-get-connection-buffer-function*
          *tramp-get-buffer-string-function*
          *tramp-file-name-unify-function* *tramp-dissect-file-name-function*
          *tramp-tramp-file-p-function* *tramp-get-default-directory-function*
          *tramp-file-name-equal-p-function*
          make-tramp-file-name tramp-file-name-p tramp-null-hop
          tramp-file-name-unify
          tramp-file-name-method tramp-file-name-user
          tramp-file-name-domain tramp-file-name-host
          tramp-file-name-port tramp-file-name-localname
          tramp-file-name-hop copy-tramp-file-name
          tramp-prefix-domain-format tramp-prefix-port-format
          tramp-file-name-user-domain tramp-file-name-host-port
          tramp-debug-outline-regexp tramp-debug-font-lock-keywords
          tramp-debug-outline-level tramp-debug-buffer-command-completion-p
          tramp-setup-debug-buffer tramp-debug-buffer-name
          tramp-get-debug-buffer tramp-get-debug-file-name
          tramp-trace-buffer-name tramp-trace-add-package
          tramp-debug-message tramp-message tramp-backtrace tramp-error
          tramp-error-with-buffer tramp-user-error
          tramp-with-demoted-errors tramp-warning tramp-test-message
          tramp-debug-button-action tramp-debug-button-type
          tramp-debug-link-messages tramp-debug-nesting
          *tramp-debug-nesting* set!tramp-debug-nesting
          tramp-debug-message-fnh-function
          *tramp-debug-message-fnh-function*
          set!tramp-debug-message-fnh-function
          tramp-debug-message-buttonize with-tramp-debug-message)

  (begin

    ;;------------------------------------------------------------------
    ;; The `tramp-file-name' struct (`tramp.el:1610') - placed here
    ;; because message is the first library that needs it.
    ;;------------------------------------------------------------------

    (cl-defstruct (tramp-file-name (:type list) :named)
      method user domain host port localname hop)

    (define tramp-null-hop
      (make-tramp-file-name
       ':method "local" ':user (user-login-name) ':host (system-name)))
    ;; ^ `tramp.el:1624'.  Defined here with the struct, since `tramp-cache'
    ;;   (below this library) uses it; `tramp.scm' imports and re-exports it.

    (define tramp-prefix-domain-format "%")
    (define tramp-prefix-port-format "#")
    ;; ^ `tramp.el:1076' and `:1154' constants.

    (define (tramp-file-name-user-domain vec)
      "Return user and domain components of VEC."
      (if (or (tramp-file-name-user vec) (tramp-file-name-domain vec))
          (concat (tramp-file-name-user vec)
                  (if (tramp-file-name-domain vec)
                      tramp-prefix-domain-format #f)
                  (tramp-file-name-domain vec))
          #f))

    (define (tramp-file-name-host-port vec)
      "Return host and port components of VEC."
      (if (or (tramp-file-name-host vec) (tramp-file-name-port vec))
          (concat (tramp-file-name-host vec)
                  (if (tramp-file-name-port vec)
                      tramp-prefix-port-format #f)
                  (tramp-file-name-port vec))
          #f))

    ;;------------------------------------------------------------------
    ;; Options and variables
    ;;------------------------------------------------------------------

    (define-custom *tramp-verbose* 3
      "Verbosity level for Tramp messages.
Any level x includes messages for all levels 1 .. x-1.  The levels are

 0  silent (no tramp messages at all)
 1  errors
 2  warnings
 3  connection to remote hosts (default level)
 4  activities
 5  internal
 6  sent and received strings
 7  connection properties
 8  file caching
 9  test commands
10  traces (huge)
11  call traces (maintainer only)."
      :group 'tramp
      :type 'integer
      :link '(info-link :tag "Tramp manual" "(tramp) Traces and Profiles"))

    (define-custom *tramp-debug-to-file* #f
      "Whether Tramp debug messages shall be saved to file.
The debug file has the same name as the debug buffer, written to
`tramp-compat-temporary-file-directory'."
      :group 'tramp
      :version "28.1"
      :type 'boolean
      :link '(info-link :tag "Tramp manual" "(tramp) Traces and Profiles"))

    (define-custom *tramp-debug-command-messages* #f
      "Whether to write only command messages to the debug buffer.
This increases `tramp-verbose' to 6 if necessary."
      :group 'tramp
      :version "30.1"
      :type 'boolean
      :link '(info-link :tag "Tramp manual" "(tramp) Traces and Profiles"))

    (define-custom *tramp-debug-buffer-limit* (* 100 1024 1024)
      "The upper limit of a Tramp debug buffer.
If the size of a debug buffer exceeds this limit, a warning is raised.
Set it to 0 if there is no limit."
      :group 'tramp
      :version "31.1"
      :type 'natnum
      :link '(info-link :tag "Tramp manual" "(tramp) Traces and Profiles"))

    (define tramp-debug-outline-regexp
      "[[:digit:]]+:[[:digit:]]+:[[:digit:]]+\\.[[:digit:]]+[[:blank:]]\\(?:\\(#<thread .+>\\)[[:blank:]]\\)?\\([[:alnum:]-]+\\) (\\([[:digit:]]+\\)) #")
    ;; ^ `tramp-message.el:105-113' (the `rx` expanded by Emacs 31.1:
    ;; groups 1 thread (optional), 2 function name, 3 verbosity).

    (define tramp-debug-font-lock-keywords
      ;; `tramp-message.el:119-128' evaluated: `outline-font-lock-face'
      ;; is not ported, so the function name gets
      ;; `font-lock-warning-face' and the rest stays plain.
      (list (list tramp-debug-outline-regexp
                  (list 1 'font-lock-warning-face #t #t))))

    (define (tramp-debug-outline-level)
      "Return the depth to which a statement is nested in the outline.
Point must be at the beginning of a header line.

The outline level is equal to the verbosity of the Tramp message."
      (+ 1 (string->number (match-string 3))))

    (define (tramp-debug-buffer-command-completion-p _symbol buffer)
      "A predicate for Tramp interactive commands.
They are completed by `M-x TAB' only in Tramp debug buffers."
      (with-current-buffer buffer
        (string-equal
         (buffer-substring (point-min)
                           (min (+ (point-min) 10) (point-max)))
         ";; Emacs:")))

    (define-command (tramp-setup-debug-buffer)
      "Function to setup debug buffers."
      (interactive)
      (set-buffer-file-coding-system 'utf-8 #f #f)
      (buffer-disable-undo)
      ;; `outline-mode' is not ported; its two buffer-locals are set so
      ;; that `tramp-debug-outline-level' is reachable if outline is
      ;; ported later. The direct temporary-directory binding is Emacs's
      ;; "We must prevent that local processes die".
      (call-with-buffer-local
       'default-directory tramp-compat-temporary-file-directory
       (lambda () #f))
      (set-buffer-local-value! (current-buffer) 'outline-level
                               tramp-debug-outline-level)
      (set!font-lock-keywords! tramp-debug-font-lock-keywords)
      (use-local-map special-mode-map)
      (set-buffer-modified-p #f)
      ;; `(local-set-key "\M-n" #'clone-buffer)' + clone hook: neither
      ;; `clone-buffer` nor `clone-buffer-hook` is ported.
      #f)

    (define (tramp-debug-buffer-name vec)
      "A name for the debug buffer of VEC."
      (let ((method (tramp-file-name-method vec))
            (user-domain (tramp-file-name-user-domain vec))
            (host-port (tramp-file-name-host-port vec)))
        (if (or (not user-domain) (string=? user-domain ""))
            (format "*debug tramp/%s %s*" method host-port)
            (format "*debug tramp/%s %s@%s*" method user-domain host-port))))

    (define (tramp-get-debug-buffer vec)
      "Get the debug buffer of VEC."
      (with-current-buffer (get-buffer-create (tramp-debug-buffer-name vec))
        (when (bobp)
          (tramp-setup-debug-buffer))
        (current-buffer)))

    (define (tramp-get-debug-file-name vec)
      "Get the debug file name for VEC."
      (expand-file-name
       (string-replace
        "/" " " (substring (tramp-debug-buffer-name vec) 1 -1))
       tramp-compat-temporary-file-directory))

    (define (tramp-trace-buffer-name vec)
      "A name for the trace buffer for VEC."
      (string-replace "*debug" "*trace" (tramp-debug-buffer-name vec)))

    (define *tramp-trace-functions* (make-parameter '()))
    (define (tramp-trace-functions)
      (*tramp-trace-functions*))

    (define (tramp-trace-add-package package)
      "Add all functions of PACKAGE to `tramp-trace-functions'."
      ;; `(apropos-internal (rx bos ...) #'functionp)` needs the obarray
      ;; walk (`apropos-internal`) and `(require package nil 'noerror)`;
      ;; neither is ported.
      #f)

    (define (%debug-buffer-limit)
      (buffer-local-value (current-buffer) 'tramp-debug-buffer-limit
                          (*tramp-debug-buffer-limit*)))

    ;;------------------------------------------------------------------
    ;; Debug messages (`tramp-message.el:221')
    ;;------------------------------------------------------------------

    (define (%tramp-debug-function-name)
      ;; `tramp-message.el:274-299' walks `backtrace-frames' to find the
      ;; first caller outside Tramp. Guile stacks are not Emacs frames;
      ;; a constant name keeps the outline format well-formed (named
      ;; departure).
      "tramp")

    (define (tramp-debug-message vec fmt-string . arguments)
      "Append message to debug buffer of VEC.
Message is formatted with FMT-STRING as control string and the remaining
ARGUMENTS to actually emit the message (if applicable)."
      (parameterize ((*inhibit-message* #t))
        (with-current-buffer (tramp-get-debug-buffer vec)
          (goto-char (point-max))
          (let ((point (point)))
            (when (bobp)
              ;; Headline.
              (insert
               (format
                ";; Emacs: %s Tramp: %s -*- mode: outline; coding: utf-8; -*-"
                emacs-version tramp-version))
              (when (>= (*tramp-verbose*) 10)
                (insert
                 (format
                  "\n;; Location: %s Git: %s/%s"
                  (or (locate-library "tramp") "")
                  (or tramp-repository-branch "")
                  (or tramp-repository-version ""))))
              ;; Traces (`trace-function-background`, `apropos-internal`)
              ;; are not ported.
              ;; Delete debug file. Announce its further existence.
              (when (and (*tramp-debug-to-file*) (tramp-get-debug-file-name vec))
                (ignore-errors (delete-file (tramp-get-debug-file-name vec)))
                (parameterize ((*message-log-max* #t))
                  (message
                   "Tramp debug file is \"%s\"" (tramp-get-debug-file-name vec)))))
            (unless (bolp)
              (insert "\n"))
            ;; Timestamp.
            (insert (format-time-string "%T.%6N "))
            ;; Calling Tramp function.
            (insert (format "%s " (%tramp-debug-function-name)))
            ;; The message.
            (insert (apply format-message fmt-string arguments))
            (if (*tramp-debug-command-messages*)
                ;; Add help function.
                (tramp-debug-message-buttonize point)
                ;; Write message to debug file.
                (when (*tramp-debug-to-file*)
                  (ignore-errors
                    (write-region point (point-max)
                                  (tramp-get-debug-file-name vec) 'append))))
            (when (and (natnump (%debug-buffer-limit))
                       (not (= 0 (%debug-buffer-limit)))
                       (> (point-max) (%debug-buffer-limit)))
              (set-buffer-local-value! (current-buffer)
                                       'tramp-debug-buffer-limit #f)
              (lwarn 'tramp ':warning
                     "Tramp debug buffer %S exceeds the limit"
                     (current-buffer))))
          #f)))

    (define *tramp-get-connection-buffer-function*
      (make-parameter
       (lambda (vec . rest)
         (error "tramp-get-connection-buffer is not available: load tramp.scm"))))
    (define *tramp-get-buffer-string-function*
      (make-parameter
       (lambda (buf)
         (and buf (buffer-live-p buf)
              (with-current-buffer buf (buffer-string))))))
    (define *tramp-file-name-unify-function*
      (make-parameter
       (lambda (vec . rest)
         ;; `tramp.el:1667' `tramp-file-name-unify', the default the
         ;; seam starts with: strip localname and hop, set LOCALNAME when
         ;; absolute, and answer `tramp-cache-undefined' (the symbol
         ;; `undef') for a relative one. `tramp.scm' installs the real
         ;; function, which is the same code.
         (let ((localname (if (pair? rest) (car rest) #f)))
           (if (and (string? localname)
                    (not (file-name-absolute-p localname)))
               'undef
               (let ((vec (or vec tramp-null-hop)))
                 (if (tramp-file-name-p vec)
                     (let ((copy (copy-tramp-file-name vec)))
                       (setf (tramp-file-name-localname copy)
                             (and (string? localname)
                                  (file-name-unquote
                                   (directory-file-name localname))))
                       (setf (tramp-file-name-hop copy) #f)
                       copy)
                     vec)))))))

    (define (tramp-file-name-unify vec . rest)
      (apply (*tramp-file-name-unify-function*) vec rest))
    ;; ^ `tramp.el:1668' goes through the seam installed by `tramp.scm'.
    (define *tramp-dissect-file-name-function*
      (make-parameter
       (lambda (name . rest)
         (error "tramp-dissect-file-name is not available: load tramp.scm"))))
    (define *tramp-tramp-file-p-function*
      (make-parameter (lambda (name) #f)))
    (define *tramp-get-default-directory-function*
      (make-parameter
       (lambda (buf) (buffer-local-value buf 'default-directory
                                         (default-directory)))))
    (define *tramp-file-name-equal-p-function*
      (make-parameter #f))
    (define (tramp-file-name-equal-p vec1 vec2)
      (let ((fn (*tramp-file-name-equal-p-function*)))
        (if fn
            (fn vec1 vec2)
            (and (tramp-file-name-p vec1) (tramp-file-name-p vec2)
                 (equal? ((*tramp-file-name-unify-function*) vec1)
                         ((*tramp-file-name-unify-function*) vec2))))))

    (define *tramp-current-connection* (make-parameter #f))
    (define (tramp-current-connection) (*tramp-current-connection*))
    (define (set!tramp-current-connection value)
      (*tramp-current-connection* value))
    (define *tramp-inhibit-progress-reporter* (make-parameter #f))

    (define (tramp-message vec-or-proc level fmt-string . arguments)
      "Emit a message depending on verbosity level.
VEC-OR-PROC identifies the Tramp buffer to use.  It can be either a
vector or a process.  LEVEL says to be quiet if `tramp-verbose' is
less than LEVEL.  The message is emitted only if `tramp-verbose' is
greater than or equal to LEVEL.

The message is also logged into the debug buffer when `tramp-verbose'
is greater than or equal 4."
      ;; `tramp-message.el:313'.
      (ignore-errors
        (let ((verbose (if (*tramp-debug-command-messages*)
                           (max (*tramp-verbose*) 6)
                           (*tramp-verbose*))))
          (when (<= level verbose)
            ;; Log only when there is a minimum level.
            (when (>= verbose 4)
              (parameterize ((*tramp-verbose* 0))
                (let ((fmt fmt-string)
                      (args arguments))
                  ;; Append connection buffer for error messages, if exists.
                  (when (= level 1)
                    (ignore-errors
                      (set! fmt (concat fmt "\n%s"))
                      (set! args
                            (append
                             args
                             (list
                              ((*tramp-get-buffer-string-function*)
                               (if (processp vec-or-proc)
                                   (process-buffer vec-or-proc)
                                   ((*tramp-get-connection-buffer-function*)
                                    vec-or-proc 'dont-create))))))))
                  ;; Translate proc to vec. Handle nil vec.
                  (when (processp vec-or-proc)
                    (set! vec-or-proc (process-get vec-or-proc 'tramp-vector)))
                  (set! vec-or-proc ((*tramp-file-name-unify-function*)
                                     vec-or-proc))
                  ;; Do it.
                  (when (and (tramp-file-name-p vec-or-proc)
                             (or (not (*tramp-debug-command-messages*))
                                 (= level 6)))
                    (apply tramp-debug-message
                           vec-or-proc
                           (concat (format "(%d) # " level) fmt)
                           args)))))
            ;; Display only when there is a minimum level, and the
            ;; progress reporter doesn't suppress further messages.
            (when (and (<= level 3) (not (*tramp-inhibit-progress-reporter*)))
              (apply message
                     (concat
                      (cond
                       ((= level 0) "")
                       ((= level 1) "")
                       ((= level 2) "Warning: ")
                       (else "Tramp: "))
                      fmt-string)
                     arguments))))))

    (put 'tramp-message 'tramp-suppress-trace #t)

    (define (tramp-backtrace . rest)
      "Dump a backtrace into the debug buffer.
If VEC-OR-PROC is nil, the buffer *debug tramp* is used.  FORCE
forces the backtrace even if `tramp-verbose' is less than 10.
This function is meant for debugging purposes."
      (let* ((vec-or-proc (if (pair? rest) (car rest) #f))
             (force (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
             (verbose (if force 10 (*tramp-verbose*))))
        (when (>= verbose 10)
          ;; `(backtrace)` is not ported; a placeholder line names it.
          (tramp-message
           vec-or-proc (if force 1 10)
           "\n%s" "(backtrace not available in this Scheme port)"))))

    (define (tramp-error vec-or-proc signal-name fmt-string . arguments)
      "Emit an error.
VEC-OR-PROC identifies the connection to use, SIGNAL is the
signal identifier to be raised, remaining arguments passed to
`tramp-message'.  Finally, signal SIGNAL is raised with
FMT-STRING and ARGUMENTS."
      (tramp-backtrace vec-or-proc)
      (let ((args arguments)
            (fmt fmt-string))
        (unless (pair? args)
          ;; FMT-STRING could be just a file name; it could contain `%'.
          (set! args (list fmt))
          (set! fmt "%s"))
        (let ((msg (apply format-message fmt args)))
          (tramp-message
           vec-or-proc 1 "%s"
           (error-message-string
            (list signal-name (get signal-name 'error-message) msg)))
          (signal signal-name (list (substring-no-properties msg))))))

    (define-custom *tramp-error-show-message-timeout* 30
      "Time to show the Tramp buffer in case of an error.
If it is bound to nil, the buffer is not shown.  This is used in
`tramp-tests.el'."
      :group 'tramp :type '(choice (const nil) integer))

    (define (tramp-error-with-buffer buf vec-or-proc signal fmt-string . arguments)
      "Emit an error, and show BUF.
If BUF is nil, show the connection buf.  Wait for 30\", or until
an input event arrives.  The other arguments are passed to `tramp-error'."
      (save-window-excursion
        (let* ((buf (or (and (bufferp buf) buf)
                        (and (processp vec-or-proc)
                             (process-buffer vec-or-proc))
                        (and (tramp-file-name-p vec-or-proc)
                             ((*tramp-get-connection-buffer-function*)
                              vec-or-proc))))
               (vec (or (and (tramp-file-name-p vec-or-proc) vec-or-proc)
                        (and buf
                             ((*tramp-dissect-file-name-function*)
                              ((*tramp-get-default-directory-function*) buf))))))
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (apply tramp-error vec-or-proc signal fmt-string arguments))
            (lambda ()
              ;; Save exit.
              (when (and buf
                         (natnump (*tramp-error-show-message-timeout*))
                         (not (= 0 (*tramp-verbose*)))
                         ;; Do not show when flagged from outside.
                         ;; (`non-essential` is not carried.)
                         ;; Show only when Emacs has started already.
                         (current-message))
                (parameterize ((*enable-recursive-minibuffers* #t)
                               (*inhibit-message* #f))
                  ;; `tramp-error` does not show messages. So we must do it
                  ;; ourselves.
                  (apply message fmt-string arguments)
                  ;; Show buffer.
                  (pop-to-buffer buf)
                  (discard-input)
                  (sit-for (*tramp-error-show-message-timeout*) 'nodisp)))
              ;; Reset timestamp.
              (let ((conn (*tramp-current-connection*)))
                (when (and (pair? conn)
                           (tramp-file-name-equal-p vec (car conn)))
                  (set-cdr! conn (current-time)))))))))

    (define (tramp-user-error vec-or-proc fmt-string . arguments)
      "Signal a user error (or \"pilot error\")."
      (dynamic-wind
        (lambda () #f)
        (lambda ()
          (apply tramp-error vec-or-proc 'user-error fmt-string arguments))
        (lambda ()
          (when (and (natnump (*tramp-error-show-message-timeout*))
                     (not (= 0 (*tramp-verbose*)))
                     ;; `non-essential` is not carried.
                     (current-message))
            (parameterize ((*enable-recursive-minibuffers* #t)
                           (*inhibit-message* #f))
              (apply message fmt-string arguments)
              (discard-input)
              (sit-for (*tramp-error-show-message-timeout*) 'nodisp)
              (let ((conn (*tramp-current-connection*)))
                (when (and (pair? conn)
                           (tramp-file-name-equal-p vec-or-proc (car conn)))
                  (set-cdr! conn (current-time)))))))))

    (define-syntax tramp-with-demoted-errors
      ;; "Execute BODY while redirecting the error message to `tramp-message'."
      (syntax-rules ()
        ((_ vec-or-proc format body ...)
         (let ((v vec-or-proc))
           (guard (err ((quit-condition? err) (raise err))
                       (else (tramp-message v 3 format err) #f))
             body ...)))))

    (define (tramp-warning vec-or-proc fmt-string . arguments)
      "Show a warning.
VEC-OR-PROC identifies the connection to use, remaining arguments passed
to `tramp-message'."
      (apply tramp-message vec-or-proc 2 fmt-string arguments)
      (apply lwarn 'tramp ':warning fmt-string arguments))

    (define (tramp-test-message fmt-string . arguments)
      "Emit a Tramp message according `default-directory'."
      (let ((conn (*tramp-current-connection*)))
        (cond
         (((*tramp-tramp-file-p-function*) (default-directory))
          (apply tramp-message
                 ((*tramp-dissect-file-name-function*)
                  (default-directory))
                 0 fmt-string arguments))
         ((tramp-file-name-p (car-safe conn))
          (apply tramp-message (car conn) 0 fmt-string arguments))
         (else (apply message fmt-string arguments)))))

    (define (tramp-debug-button-action button)
      "Goto the linked message in debug buffer at place."
      (when (mouse-event-p (*last-read-event*))
        (mouse-set-point (*last-read-event*)))
      (let ((point (button-get button 'position)))
        (when point
          (goto-char (if (markerp point) (marker-position point) point)))
        #f))

    (define-button-type 'tramp-debug-button-type
      'follow-link #t
      'mouse-face 'highlight
      'action tramp-debug-button-action)

    (define (tramp-debug-link-messages pos1 pos2)
      "Set links for two messages in current buffer.
The link buttons are in the verbosity level substrings."
      (save-excursion
        (let ((beg1 #f) (end1 #f) (beg2 #f) (end2 #f))
          (goto-char pos1)
          ;; Find positions.
          (while (not (re-search-forward
                       tramp-debug-outline-regexp (line-end-position) #t))
            (forward-line))
          (set! beg1 (- (match-beginning 3) 1))
          (set! end1 (+ (match-end 3) 1))
          (goto-char pos2)
          (while (not (re-search-forward
                       tramp-debug-outline-regexp (line-end-position) #t))
            (forward-line))
          (set! beg2 (- (match-beginning 3) 1))
          (set! end2 (+ (match-end 3) 1))
          ;; Create text buttons.
          (make-text-button
           beg1 end1 'type 'tramp-debug-button-type
           'position (set-marker (make-marker) beg2)
           'help-echo "mouse-2, RET: goto exit message")
          (make-text-button
           beg2 end2 'type 'tramp-debug-button-type
           'position (set-marker (make-marker) beg1)
           'help-echo "mouse-2, RET: goto entry message"))))

    (define *tramp-debug-nesting* (make-parameter ""))
    (define (tramp-debug-nesting) (*tramp-debug-nesting*))
    (define (set!tramp-debug-nesting value) (*tramp-debug-nesting* value))

    (define *tramp-debug-message-fnh-function* (make-parameter #f))
    (define (tramp-debug-message-fnh-function)
      (*tramp-debug-message-fnh-function*))
    (define (set!tramp-debug-message-fnh-function value)
      (*tramp-debug-message-fnh-function* value))

    (define (tramp-debug-message-buttonize position)
      "Buttonize function in current buffer, at next line starting after POSITION."
      ;; `help-function-def` button type and `symbol-file` are `find-func`'s,
      ;; not ported; nothing to buttonize.
      #f)

    (define (%with-tramp-debug-message vec message thunk)
      (if (*tramp-debug-command-messages*)
          (save-match-data
            (parameterize ((*tramp-debug-nesting*
                            (concat (*tramp-debug-nesting*) "#")))
              (let* ((nesting (*tramp-debug-nesting*))
                     (buf (tramp-get-debug-buffer vec))
                     (beg #f) (end #f)
                     (result #f))
                ;; Insert entry message.
                (with-current-buffer buf
                  (set! beg (point))
                  (tramp-debug-message
                   vec "(4) %s %s ..." nesting message)
                  (set! end (point)))
                (dynamic-wind
                  (lambda () #f)
                  (lambda ()
                    ;; Run BODY.
                    (set!tramp-debug-message-fnh-function #f)
                    (set! result (thunk)))
                  (lambda ()
                    (with-current-buffer buf
                      (if (= end (point-max))
                          (begin
                            (delete-region beg end)
                            (when (bobp) (kill-buffer)))
                          (begin
                            ;; Insert exit message.
                            (tramp-debug-message
                             vec "(5) %s %s ... %s" nesting message result)
                            ;; Adapt file name handler function.
                            (for-each
                             (lambda (pos)
                               (goto-char pos)
                               (when (and (tramp-debug-message-fnh-function)
                                          (re-search-backward
                                           "tramp-file-name-handler"
                                           (line-beginning-position) #t))
                                 (replace-match
                                  (symbol-name
                                   (tramp-debug-message-fnh-function)))
                                 (tramp-debug-message-buttonize
                                  (line-beginning-position))))
                             (list (point-max) end))
                            ;; Link related messages.
                            (goto-char (point-max))
                            (tramp-debug-link-messages
                             beg (line-beginning-position)))))))
                result)))
          (thunk)))

    (define-syntax with-tramp-debug-message
      ;; "Execute BODY, embedded with MESSAGE in the debug buffer of VEC.
      ;; If BODY does not raise a debug message, MESSAGE is ignored."
      (syntax-rules ()
        ((_ vec message body ...)
         (%with-tramp-debug-message vec message (lambda () body ...)))))

    ))
