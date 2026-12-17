(define-library (schemacs eshell esh-proc)
  ;; GNU Emacs's `lisp/eshell/esh-proc.el' in the file's order:
  ;; process management - running external commands asynchronously,
  ;; their filters and sentinels, the process bookkeeping and the
  ;; "process" special reference.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;
  ;;   * The dynamic variables (`eshell-subjob-messages',
  ;;     `eshell-current-subjob-p', `eshell-in-pipeline-p',
  ;;     `eshell-supports-asynchronous-processes') are parameters;
  ;;     `eshell-process-list' is a buffer-local accessor pair over a
  ;;     parameter because `eshell-proc-initialize' makes it local.
  ;;   * `eshell-environment-variables' (esh-var.el), `eshell-tail-process'
  ;;     and `eshell-set-exit-info' (esh-cmd.el), `eshell-reset' and
  ;;     `eshell-interactive-output-filter' (esh-mode.el), and
  ;;     `list-processes' are seams, installed by the libraries that
  ;;     define them (or by a test).  `eshell-in-pipeline-p' lives here as
  ;;     `*eshell-in-pipeline-p*' because esh-proc is the lower library
  ;;     and esh-cmd will import and re-export it.
  ;;   * `system-type' is not a tree variable, so the Windows-only arms
  ;;     (the locale coding system in `eshell-gather-process-output',
  ;;     SIGTERM for a broken pipe) are not carried; the remote-file
  ;;     arms are written but unreachable while `file-remote-p' is nil.
  ;;   * A symbol signal name passed to `signal-process' is converted to
  ;;     its number in `process.scm'; `fboundp' tests for functions that
  ;;     always exist here are direct calls.
  ;;   * `pcase' is written as `cond', `when-let*' as a `let' + `if',
  ;;     `unwind-protect' as `dynamic-wind'; `eshell-proc-mode-map' holds
  ;;     command symbols (resolved through the command table at key
  ;;     press), so it may be defined before the commands as in Emacs.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) catch throw while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run)
          make-obsolete make-obsolete-variable
          define-obsolete-function-alias)
    (only (schemacs core syntax-macros)
          when-e unless-e cond-e push pop dolist dotimes)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core eieio) cl-defmethod)
    (only (schemacs core timer) run-at-time)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs data)
          string-to-number number-to-string type-of natnump aref)
    (only (schemacs fns)
          concat mapcar mapconcat %length %assq nth nreverse)
    (only (schemacs subr)
          intern string-prefix-p shell-quote-argument
          run-hook-with-args add-hook remove-hook error-message-string delq)
    (only (schemacs search) string-match)
    (only (schemacs editfns)
          insert-and-inherit buffer-substring buffer-substring-no-properties
          point point-min point-max goto-char point-marker
          format format-message message forward-line)
    (only (schemacs buffer)
          current-buffer get-buffer get-buffer-create buffer-live-p
          buffer-name with-current-buffer erase-buffer set-buffer
          default-directory *case-fold-search* buffer-local-value
          set-buffer-local-value!)
    (only (schemacs marker) markerp set-marker)
    (only (schemacs files)
          file-truename file-local-name expand-file-name kill-buffer
          y-or-n-p)
    (only (schemacs fileio)
          file-name-nondirectory file-executable-p file-regular-p)
    (only (schemacs callproc) call-process-region)
    (only (schemacs process)
          make-process make-pipe-process processp process-name
          process-id process-command process-buffer process-type
          process-status process-exit-status process-live-p
          process-list get-process process-get process-put
          process-send-eof signal-process process-attributes
          process-coding-system set-process-coding-system
          interrupt-process kill-process quit-process
          *process-environment* *delete-exited-processes*)
    (only (schemacs coding)
          *coding-system-for-read* *coding-system-for-write*
          coding-system-change-eol-conversion coding-system-eol-type)
    (only (schemacs env) getenv)
    (only (schemacs timefns) current-time time-add time-less-p)
    (only (schemacs keyboard) input-pending-p sit-for discard-input)
    (only (schemacs window) save-window-excursion)
    (only (schemacs minibuffer) completing-read)
    (only (schemacs command)
          define-command current-prefix-arg uarg->integer)
    (only (schemacs pcomplete) pcomplete-here)
    (only (schemacs eval) funcall)
    (only (schemacs symbol-props) put)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs eshell esh-util)
          eshell-stringify eshell-debug-command
          eshell-processp eshell-task-p eshell-task-status
          eshell-task-active-p eshell-pipe-broken?
          eshell-get-path eshell-register-alias-function!)
    (only (schemacs eshell esh-opt) eshell-eval-using-options)
    (only (schemacs eshell esh-io)
          *eshell-current-handles*
          *eshell-output-handle* *eshell-error-handle*
          *eshell-interactive-print-function*
          *eshell-set-exit-info-function*
          eshell-protect-handles eshell-close-handles
          eshell-output-object eshell-interactive-output-p)
    (only (schemacs eshell esh-arg)
          eshell-special-ref-alist set!eshell-special-ref-alist
          eshell-quote-argument))

  (export
   eshell-proc-load-hook
   *eshell-process-wait-time*
   *eshell-process-wait-seconds*
   *eshell-process-wait-milliseconds*
   *eshell-done-messages-in-minibuffer*
   *eshell-delete-exited-processes*
   *eshell-reset-signals*
   eshell-exec-hook eshell-kill-hook
   eshell-supports-asynchronous-processes
   *eshell-subjob-messages* *eshell-current-subjob-p*
   *eshell-in-pipeline-p*
   eshell-process-list set!eshell-process-list
   eshell-proc-mode-map eshell-proc-mode
   eshell-proc-initialize
   eshell-kill-process-function
   eshell-wait-for-processes eshell-wait-for-process
   eshell/wait eshell/jobs eshell/kill
   eshell-record-process-object eshell-remove-process-entry
   eshell-record-process-properties
   eshell-scratch-buffer eshell-last-sync-output-start
   eshell-gather-process-output
   eshell-interactive-process-filter eshell-output-filter
   eshell-insertion-filter eshell-sentinel
   eshell-process-interact
   *eshell-kill-process-wait-time*
   *eshell-kill-process-signals*
   *eshell-kill-processes-on-exit*
   eshell-round-robin-kill eshell-query-kill-processes
   eshell--reset-after-signal
   eshell-interrupt-process eshell-kill-process
   eshell-quit-process
   eshell-read-process-name eshell-insert-process
   eshell-complete-process-ref
   *eshell-environment-variables-function*
   *eshell-tail-process-function*
   *eshell-reset-function*
   *eshell-interactive-output-filter-function*
   *list-processes-function*)

  (begin

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (define (%nil? x)
      (or (not x) (null? x)))

    (defgroup eshell-proc ()
      "When Eshell invokes external commands, it always does so
asynchronously, so that Emacs isn't tied up waiting for the process to
finish."
      :tag "Process management"
      :group 'eshell)

    ;;----------------------------------------------------------------
    ;; User Variables
    ;;----------------------------------------------------------------

    (define-custom eshell-proc-load-hook '()
      "A hook that gets run when `eshell-proc' is loaded."
      :version "24.1"                    ; removed eshell-proc-initialize
      :type 'hook
      :group 'eshell-proc)

    (define-custom *eshell-process-wait-time* 0.05
      "The number of seconds to delay waiting for a synchronous process."
      :version "30.1"
      :type 'number
      :group 'eshell-proc)

    (define-custom *eshell-process-wait-seconds* 0
      "The number of seconds to delay waiting for a synchronous process."
      :type 'integer
      :group 'eshell-proc)
    (make-obsolete-variable '*eshell-process-wait-seconds*
                            '*eshell-process-wait-time* "30.1")

    (define-custom *eshell-process-wait-milliseconds* 50
      "The number of milliseconds to delay waiting for a synchronous process."
      :type 'integer
      :group 'eshell-proc)
    (make-obsolete-variable '*eshell-process-wait-milliseconds*
                            '*eshell-process-wait-time* "30.1")

    (define-custom *eshell-done-messages-in-minibuffer* #t
      "If non-nil, subjob \"Done\" messages will display in minibuffer."
      :type 'boolean
      :group 'eshell-proc)

    (define-custom *eshell-delete-exited-processes* #t
      "If nil, process entries will stick around until `jobs' is run.
This variable sets the buffer-local value of `delete-exited-processes'
in Eshell buffers.

This variable causes Eshell to mimic the behavior of bash when set to
nil.  It allows the user to view the exit status of a completed subjob
\\(process) at their leisure, because the process entry remains in
memory until the user examines it using \\[list-processes].

Otherwise, if `eshell-done-messages-in-minibuffer' is nil, and this
variable is set to t, the only indication the user will have that a
subjob is done is that it will no longer appear in the
\\[list-processes] display.

Note that Eshell will have to be restarted for a change in this
variable's value to take effect."
      :type 'boolean
      :group 'eshell-proc)

    (define-custom *eshell-reset-signals*
      "^\\(interrupt\\|killed\\|quit\\|stopped\\)"
      "If a termination signal matches this regexp, the terminal will be reset."
      :type 'regexp
      :group 'eshell-proc)

    (define-custom eshell-exec-hook '()
      "Called each time a process is exec'd by `eshell-gather-process-output'.
It is passed one argument, which is the process that was just started.
It is useful for things that must be done each time a process is
executed in an eshell mode buffer (e.g., `set-process-query-on-exit-flag').
In contrast, `eshell-mode-hook' is only executed once, when the buffer
is created."
      :type 'hook
      :group 'eshell-proc)

    (define-custom eshell-kill-hook '()
      "Called when a process run by `eshell-gather-process-output' has ended.
It is passed two arguments: the process that was just ended, and the
termination status (as a string).  Note that the first argument may be
nil, in which case the user attempted to send a signal, but there was
no relevant process.  This can be used for displaying help
information, for example."
      :version "24.1"                    ; removed eshell-reset-after-proc
      :type 'hook
      :group 'eshell-proc)

    ;;----------------------------------------------------------------
    ;; Internal Variables
    ;;----------------------------------------------------------------

    (define eshell-supports-asynchronous-processes #t)
    ;; ^ `(fboundp 'make-process)' is t here.  A plain variable (with
    ;; the self-assignment marking it mutable) because esh-cmd's
    ;; `eshell-execute-pipeline' macro reads it.
    (set! eshell-supports-asynchronous-processes
          eshell-supports-asynchronous-processes)

    (define *eshell-subjob-messages* (make-parameter #t))
    (define *eshell-current-subjob-p* (make-parameter #f))

    ;; `eshell-in-pipeline-p' is esh-cmd.el's defvar; it lives here as
    ;; this parameter because esh-proc is the lower library that reads
    ;; it, and esh-cmd imports/re-exports the parameter.
    (define *eshell-in-pipeline-p* (make-parameter #f))

    (define *eshell-process-list* (make-parameter '()))
    (define (eshell-process-list . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (if buffer
            (buffer-local-value buffer 'eshell-process-list
                                (*eshell-process-list*))
            (*eshell-process-list*))))
    (define (set!eshell-process-list value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (if buffer
            (set-buffer-local-value! buffer 'eshell-process-list value)
            (*eshell-process-list* value))))

    ;; Seams installed by the libraries named in the header.
    (define *eshell-environment-variables-function*
      (make-parameter (lambda () (*process-environment*))))
    (define *eshell-tail-process-function*
      (make-parameter (lambda () #f)))
    (define *eshell-reset-function*
      (make-parameter (lambda args
                        (error "eshell-reset is not ported"))))
    (define *eshell-interactive-output-filter-function*
      (make-parameter (lambda (buffer string)
                        (error "eshell-interactive-output-filter is not ported"))))
    (define *list-processes-function*
      (make-parameter (lambda args
                        (error "list-processes is not ported"))))

    (defvar-keymap eshell-proc-mode-map
      "C-c M-i"  'eshell-insert-process
      "C-c C-c"  'eshell-interrupt-process
      "C-c C-k"  'eshell-kill-process
      "C-c C-d"  'eshell-send-eof-to-process
      "C-c C-s"  'list-processes
      "C-c C-\\" 'eshell-quit-process)

    ;;----------------------------------------------------------------
    ;; Functions
    ;;----------------------------------------------------------------

    (define (eshell-kill-process-function proc status)
      "Function run when killing a process.
Runs `eshell-reset-after-proc' and `eshell-kill-hook', passing arguments
PROC and STATUS to functions on the latter."
      ;; Was there till 24.1, but it is not optional.
      (remove-hook eshell-kill-hook eshell--reset-after-signal)
      ;; Only reset the prompt if this process is running interactively.
      (when (eq? proc ((*eshell-tail-process-function*)))
        (eshell--reset-after-signal status))
      (run-hook-with-args eshell-kill-hook proc status))
    (make-obsolete 'eshell-kill-process-function #f "30.1")

    (define-minor-mode eshell-proc-mode
      "Minor mode for the proc eshell module.

\\{eshell-proc-mode-map}"
      :keymap eshell-proc-mode-map)

    (define (eshell-proc-initialize)    ;Called from `eshell-mode' via intern-soft!
      "Initialize the process handling code."
      ;; `(make-local-variable 'eshell-process-list)':
      (set!eshell-process-list (eshell-process-list))
      (set!eshell-special-ref-alist
       (cons
        (list "process"
              (cons 'creation-function get-process)
              (cons 'insertion-function eshell-insert-process)
              (cons 'completion-function eshell-complete-process-ref))
        (eshell-special-ref-alist)))
      (eshell-proc-mode))

    (cl-defmethod eshell-task-p ((_proc process)) #t)
    (cl-defmethod eshell-task-status ((proc process))
      "Return the status of PROC, as with `process-status'."
      (process-status proc))

    (cl-defmethod eshell-task-active-p ((proc process))
      "Return non-nil if PROC is active.
This is like `process-live-p', but additionally checks whether
`eshell-sentinel' has finished all of its work yet."
      (or (process-live-p proc)
          ;; If we have handles, this is an Eshell-managed
          ;; process.  Wait until we're 100% done and have
          ;; cleared out the handles (see `eshell-sentinel').
          (process-get proc ':eshell-handles)))

    (define (eshell-wait-for-processes . args)
      "Wait until PROCS have completed execution.
If TIMEOUT is non-nil, wait at most that many seconds.  Return non-nil
if all the processes finished executing before the timeout expired."
      (let ((procs (if (pair? args) (car args) #f))
            (timeout (and (pair? args) (pair? (cdr args)) (cadr args))))
        (let ((expiration (if (%non-nil? timeout)
                              (time-add (current-time) timeout)
                              #f)))
          (catch 'timeout
            (lambda ()
              (dolist (proc (if (pair? procs) procs '()))
                (while (if (eshell-task-p proc)
                           (%non-nil? (eshell-task-active-p proc))
                           (%non-nil? (process-attributes proc)))
                  (when (input-pending-p)
                    (discard-input))
                  (when (and expiration
                             (not (time-less-p (current-time) expiration)))
                    (throw 'timeout #f))
                  (sit-for (*eshell-process-wait-time*))))
              #t)
            (lambda (key value) value)))))

    (define (eshell-wait-for-process . procs)
      "Wait until PROCS have completed execution."
      (eshell-wait-for-processes procs))
    (make-obsolete 'eshell-wait-for-process
                   'eshell-wait-for-processes "31.1")

    (define (eshell/wait . args)
      "Wait until processes have completed execution."
      (eshell-eval-using-options
       "wait" args
       '((#\h "help" #f #f "show this usage screen")
         (#\t "timeout" #t timeout "timeout in seconds")
         :preserve-args
         :show-usage
         :usage "[OPTION] PROCESS...
Wait until PROCESS(es) have completed execution.")
       (when (string? timeout)
         (set! timeout (string-to-number timeout)))
       (dolist (arg args)
         (unless (or (eshell-task-p arg) (natnump arg))
           (error "wait: invalid argument type: ~a" (type-of arg))))
       (unless (eshell-wait-for-processes args timeout)
         (error "wait: timed out after ~a seconds" timeout))))

    (define (eshell/jobs)
      "List processes, if there are any."
      (let ((ps (process-list)))
        (if (pair? ps)
            ((*list-processes-function*))
            #f)))

    (define (eshell/kill . args)
      "Kill processes.
Usage: kill [-<signal>] <pid>|<process> ...
Accepts PIDs and process objects.  Optionally accept signals
and signal names."
      (let ((signum 'SIGINT))
        (let ((arg (and (pair? args) (car args))))
          (when (string? arg)
            ;; If the first argument starts with a dash, treat it as the
            ;; signal specifier.
            (parameterize ((*case-fold-search* #f))
              (cond
               ((string-match "\\`-[[:digit:]]+\\'" arg)
                (set! signum (abs (string-to-number arg)))
                (set! args (cdr args)))
               ((string-match "\\`-\\([[:upper:]]+\\|[[:lower:]]+\\)\\'" arg)
                (set! signum (intern (substring arg 1)))
                (set! args (cdr args)))))))
        (dolist (proc args)
          (when (string? proc)
            (set! proc (string-to-number proc)))
          (let ((result
                 (cond
                  ((number? proc)
                   (when (<= proc 0)
                     (error "kill: bad pid: ~a" proc))
                   (signal-process proc signum
                                   (file-remote-p (default-directory))))
                  ((eshell-processp proc)
                   (signal-process proc signum))
                  (else
                   (error "kill: invalid argument type: ~a" (type-of proc))))))
            (when (= result -1)
              (error "kill: failed to kill process ~a" proc))))))

    (put 'eshell/kill 'eshell-no-numeric-conversions #t)

    (define (%eshell-interactive-print string)
      ((*eshell-interactive-print-function*) string))

    (define (eshell-record-process-object object)
      "Record OBJECT as now running."
      (when (and (%non-nil? (*eshell-subjob-messages*))
                 (%non-nil? (*eshell-current-subjob-p*))
                 (eshell-processp object))
        (%eshell-interactive-print
         (format "[%s] %d\n" (process-name object) (process-id object))))
      (set!eshell-process-list
       (cons (cons object (*eshell-current-subjob-p*))
             (eshell-process-list))))

    (define (eshell-remove-process-entry entry)
      "Record the process ENTRY as fully completed."
      (when (and (%non-nil? (*eshell-subjob-messages*))
                 (%non-nil? (*eshell-done-messages-in-minibuffer*))
                 (eshell-processp (car entry))
                 (%non-nil? (cdr entry)))
        (message "[%s]+ Done %s" (process-name (car entry))
                 (process-command (car entry))))
      (set!eshell-process-list
       (delq entry (eshell-process-list))))

    (define (eshell-record-process-properties process . rest)
      "Record Eshell bookkeeping properties for PROCESS.
`eshell-insertion-filter' and `eshell-sentinel' will use these to
do their jobs.

INDEX is the index of the output handle to use for writing; if
nil, write to `eshell-output-handle'."
      (let ((index (and (pair? rest) (car rest))))
        (process-put process ':eshell-handles (*eshell-current-handles*))
        (process-put process ':eshell-handle-index
                     (if (%non-nil? index) index (*eshell-output-handle*)))
        (process-put process ':eshell-pending #f)
        (process-put process ':eshell-busy #f)))

    (define eshell-scratch-buffer " *eshell-scratch*")
    ;; ^ "Scratch buffer for holding Eshell's input/output."
    (define eshell-last-sync-output-start #f)
    ;; ^ "A marker that tracks the beginning of output of the last
    ;; subprocess.  Used only on systems which do not support async
    ;; subprocesses."

    (define (%eshell-pipeline-end? pip)
      (or (%nil? pip) (eq? pip 'last)))

    (define (%eshell-pipeline-conn-type pip)
      ;; Emacs's pcase over `eshell-in-pipeline-p' (`esh-proc.el:396').
      (cond ((eq? pip 'first) (cons #f 'pipe))
            ((eq? pip 'last) (cons 'pipe #f))
            ((or (eq? pip 't) (eq? pip #t)) 'pipe)
            (else #f)))

    (define (eshell-gather-process-output command args)
      "Gather the output from COMMAND + ARGS."
      (unless (and (file-executable-p command)
                   (file-regular-p (file-truename command)))
        (error "~a: not an executable file" command))
      (let ((real-path (getenv "PATH"))
            (stderr-proc #f)
            (proc #f))
        (parameterize
            ((*process-environment* ((*eshell-environment-variables-function*)))
             (*coding-system-for-read* (*coding-system-for-read*))
             (*coding-system-for-write* (*coding-system-for-write*))
             (*delete-exited-processes*
              (if (%non-nil? (*eshell-current-subjob-p*))
                  (*eshell-delete-exited-processes*)
                  (*delete-exited-processes*))))
          ;; Emacs's remote-path and MS-Windows coding arms are not
          ;; carried: `file-remote-p' is always nil here and there is no
          ;; `system-type'.
          (if eshell-supports-asynchronous-processes
              (begin
                (unless (or (file-remote-p (default-directory))
                            (equal? (car (aref (*eshell-current-handles*)
                                               (*eshell-output-handle*)))
                                    (car (aref (*eshell-current-handles*)
                                               (*eshell-error-handle*)))))
                  (eshell-protect-handles (*eshell-current-handles*))
                  (set! stderr-proc
                        (make-pipe-process
                         ':name (concat (file-name-nondirectory command) "-stderr")
                         ':buffer (current-buffer)
                         ':filter (if (eshell-interactive-output-p (*eshell-error-handle*))
                                      eshell-interactive-process-filter
                                      eshell-insertion-filter)
                         ':sentinel eshell-sentinel))
                  (eshell-record-process-properties stderr-proc
                                                    (*eshell-error-handle*)))
                (eshell-protect-handles (*eshell-current-handles*))
                (set! proc
                      (let ((command-path (file-local-name
                                           (expand-file-name command)))
                            (conn-type
                             (%eshell-pipeline-conn-type
                              (*eshell-in-pipeline-p*))))
                        (make-process
                         ':name (file-name-nondirectory command-path)
                         ':buffer (current-buffer)
                         ':command (cons command-path args)
                         ':filter (if (eshell-interactive-output-p)
                                      eshell-interactive-process-filter
                                      eshell-insertion-filter)
                         ':sentinel eshell-sentinel
                         ':connection-type conn-type
                         ':stderr stderr-proc
                         ':file-handler #t)))
                (eshell-debug-command 'process
                  "started external process `%s'\n\n%s" proc
                  (mapconcat shell-quote-argument (process-command proc) " "))
                (eshell-record-process-object proc)
                (eshell-record-process-properties proc)
                ;; Don't set exit info for processes being piped elsewhere.
                (when (memq (*eshell-in-pipeline-p*) '(#f () last))
                  (process-put proc ':eshell-set-exit-info #t))
                (when stderr-proc
                  ;; Provide a shared flag between the primary and stderr
                  ;; processes.  This lets the primary process wait to clean up
                  ;; until stderr is totally finished (see `eshell-sentinel').
                  (let ((stderr-live (list #t)))
                    (process-put proc ':eshell-stderr-live stderr-live)
                    (process-put stderr-proc ':eshell-stderr-live stderr-live)))
                (run-hook-with-args eshell-exec-hook proc)
                (let ((coding-systems (process-coding-system proc)))
                  (let ((decoding (car coding-systems))
                        (encoding (cdr coding-systems))
                        (changed #f))
                    ;; If `make-process' decided to use some coding system for
                    ;; decoding data sent from the process and the coding system
                    ;; doesn't specify EOL conversion, we had better convert CRLF
                    ;; to LF.
                    (when (vector? (coding-system-eol-type decoding))
                      (set! decoding (coding-system-change-eol-conversion decoding 'dos))
                      (set! changed #t))
                    ;; Even if `make-process' left the coding system for encoding
                    ;; data sent to the process undecided, we had better use the
                    ;; same one as what we use for decoding.  But, we should
                    ;; suppress EOL conversion.
                    (when (and (%non-nil? decoding) (%nil? encoding))
                      (set! encoding (coding-system-change-eol-conversion decoding 'unix))
                      (set! changed #t))
                    (when changed
                      (set-process-coding-system proc decoding encoding))))
                proc)
              ;; No async subprocesses...
              (let ((oldbuf (current-buffer))
                    (interact-p (eshell-interactive-output-p))
                    (lbeg #f) (lend #f) (line #f) (proc-buf #f)
                    (exit-status #f))
                (unless (markerp eshell-last-sync-output-start)
                  (set! eshell-last-sync-output-start (point-marker)))
                (set! proc-buf (get-buffer-create eshell-scratch-buffer))
                (with-current-buffer proc-buf (erase-buffer))
                (with-current-buffer oldbuf
                  (run-hook-with-args eshell-exec-hook command))
                ;; XXX: This doesn't support sending stdout and stderr to
                ;; separate places.
                (set! exit-status
                      (apply call-process-region
                             (append (list eshell-last-sync-output-start
                                           (point)
                                           command #t
                                           eshell-scratch-buffer #f)
                                     args)))
                ;; When in a pipeline, record the place where the output of
                ;; this process will begin.
                (when (%non-nil? (*eshell-in-pipeline-p*))
                  (set-marker eshell-last-sync-output-start (point)))
                ;; Simulate the effect of the process filter.
                (when (number? exit-status)
                  (with-current-buffer proc-buf
                    (goto-char (point-min))
                    (set! lbeg (point))
                    (while (eq? 0 (forward-line 1))
                      (set! lend (point))
                      (set! line (buffer-substring-no-properties lbeg lend))
                      (with-current-buffer oldbuf
                        (if interact-p
                            (eshell-interactive-process-filter #f line)
                            (eshell-output-object line)))
                      (set! lbeg lend)
                      (set-buffer proc-buf))))
                ;; Simulate the effect of `eshell-sentinel'.
                ((*eshell-set-exit-info-function*)
                 (if (number? exit-status) exit-status -1)
                 (and (number? exit-status) (= exit-status 0)))
                (run-hook-with-args eshell-kill-hook command exit-status)
                (or (%non-nil? (*eshell-in-pipeline-p*))
                    (set! eshell-last-sync-output-start #f))
                (if (not (number? exit-status))
                    (error "~a: external command failed: ~a"
                           command exit-status)
                    (set! proc #t))
                proc)))))

    (define (eshell-interactive-process-filter process string)
      "Send the output from PROCESS (STRING) to the interactive display.
This is done after all necessary filtering has been done."
      (when (%non-nil? string)
        (eshell-debug-command 'process
          "received output from process `%s'\n\n%s" process string)
        ((*eshell-interactive-output-filter-function*)
         (if process (process-buffer process) (current-buffer))
         string)))

    (define-obsolete-function-alias eshell-output-filter
      eshell-interactive-process-filter "30.1")

    (define (eshell-insertion-filter proc string)
      "Insert a string into the eshell buffer, or a process/file/buffer.
PROC is the process for which we're inserting output.  STRING is the
output."
      (eshell-debug-command 'process
        "received output from process `%s'\n\n%s" proc string)
      (when (buffer-live-p (process-buffer proc))
        (with-current-buffer (process-buffer proc)
          (process-put proc ':eshell-pending
                       (concat (process-get proc ':eshell-pending)
                               string))
          (if (process-get proc ':eshell-busy)
              (eshell-debug-command 'process "i/o busy for process `%s'" proc)
              (dynamic-wind
                (lambda () #f)
                (lambda ()
                  (let ((handles (process-get proc ':eshell-handles))
                        (index (process-get proc ':eshell-handle-index)))
                    (let loop ()
                      (let ((data (process-get proc ':eshell-pending)))
                        (when (%non-nil? data)
                          (process-put proc ':eshell-pending #f)
                          (eshell-debug-command 'process
                            "forwarding output from process `%s'\n\n%s"
                            proc data)
                          (guard (e ((eshell-pipe-broken? e)
                                     ;; The output pipe broke, so send SIGPIPE
                                     ;; to the process.
                                     (cond
                                      ((process-get proc 'remote-pid)
                                       (run-at-time 0 #f
                                                    (lambda ()
                                                      (signal-process proc 'SIGPIPE))))
                                      (else
                                       (signal-process proc 'SIGPIPE)))))
                            (eshell-output-object data index handles))
                          (loop))))))
                (lambda ()
                  (process-put proc ':eshell-busy #f)))))))

    (define (eshell-sentinel proc string)
      "Generic sentinel for command processes.  Reports only signals.
PROC is the process that's exiting.  STRING is the exit message."
      (eshell-debug-command 'process
        "sentinel for external process `%s': %S" proc string)
      (when (and (buffer-live-p (process-buffer proc))
                 (not (string=? string "run")))
        (with-current-buffer (process-buffer proc)
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (let* ((handles (process-get proc ':eshell-handles))
                     (index (process-get proc ':eshell-handle-index))
                     (primary (= index (*eshell-output-handle*)))
                     (set-exit-info (process-get proc ':eshell-set-exit-info))
                     (data (process-get proc ':eshell-pending))
                     (stderr-live (process-get proc ':eshell-stderr-live)))
                ;; Write the exit message for the last process in the
                ;; foreground pipeline if its status is abnormal and
                ;; stderr is already writing to the terminal.
                (when (and (eq? proc ((*eshell-tail-process-function*)))
                           (eshell-interactive-output-p
                            (*eshell-error-handle*) handles)
                           (not (string-match "^\\(finished\\|exited\\)"
                                              string)))
                  (eshell-interactive-process-filter
                   (process-buffer proc) string))
                (process-put proc ':eshell-pending #f)
                ;; If we're in the middle of handling output from this
                ;; process then schedule the EOF for later.
                (letrec
                    ((wait-for-stderr (and primary
                                           (not (process-live-p proc))))
                     (finish-io
                      (lambda ()
                        (if (buffer-live-p (process-buffer proc))
                            (with-current-buffer (process-buffer proc)
                              (if (or (process-get proc ':eshell-busy)
                                      (and wait-for-stderr
                                           (%non-nil? stderr-live)
                                           (car stderr-live)))
                                  (begin
                                    (eshell-debug-command 'process
                                      "i/o busy for process `%s'" proc)
                                    (run-at-time 0 #f finish-io))
                                  (begin
                                    (when (%non-nil? data)
                                      (guard (e ((eshell-pipe-broken? e) #f))
                                        (eshell-output-object data index handles)))
                                    (when (%non-nil? set-exit-info)
                                      (let ((status (process-exit-status proc)))
                                        ((*eshell-set-exit-info-function*)
                                         status (= status 0))))
                                    (eshell-close-handles handles)
                                    ;; Clear the handles to mark that we're 100%
                                    ;; finished with the I/O for this process.
                                    (process-put proc ':eshell-handles #f)
                                    (eshell-debug-command 'process
                                      "finished external process `%s'" proc)
                                    (if primary
                                        (run-hook-with-args eshell-kill-hook
                                                            proc string)
                                        (set-car! stderr-live #f)))))
                            (eshell-debug-command 'process
                              "buffer for external process `%s' already killed"
                              proc)))))
                  (finish-io))))
            (lambda ()
              (let ((entry (%assq proc (eshell-process-list))))
                (when entry
                  (eshell-remove-process-entry entry))))))))

    (define (eshell-process-interact func . rest)
      "Interact with a process, using PROMPT if more than one, via FUNC.
If ALL is non-nil, background processes will be interacted with as well.
If QUERY is non-nil, query the user with QUERY before calling FUNC."
      (let ((all (and (pair? rest) (car rest)))
            (query (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (defunct '())
            (result #f))
        (dolist (entry (eshell-process-list))
          (if (and (process-live-p (car entry))
                   (or (%non-nil? all)
                       (not (%non-nil? (cdr entry))))
                   (or (not (%non-nil? query))
                       (y-or-n-p (format-message query
                                                 (process-name (car entry))))))
              (set! result (funcall func (car entry))))
          (unless (process-live-p (car entry))
            (set! defunct (cons entry defunct))))
        ;; clean up the process list; this can get dirty if an error
        ;; occurred that brought the user into the debugger, and then they
        ;; quit, so that the sentinel was never called.
        (dolist (d defunct)
          (eshell-remove-process-entry d))
        result))

    (define-custom *eshell-kill-process-wait-time* 5
      "Seconds to wait between sending termination signals to a subprocess."
      :type 'number
      :group 'eshell-proc)

    (define-custom *eshell-kill-process-signals*
      '(SIGINT SIGQUIT SIGKILL)
      "Signals used to kill processes when an Eshell buffer exits.
Eshell calls each of these signals in order when an Eshell buffer is
killed; if the process is still alive afterwards, Eshell waits a
number of seconds defined by `eshell-kill-process-wait-time', and
tries the next signal in the list."
      :type '(repeat symbol)
      :group 'eshell-proc)

    (define-custom *eshell-kill-processes-on-exit* #f
      "If non-nil, kill active processes when exiting an Eshell buffer.
Emacs will only kill processes owned by that Eshell buffer.

If nil, ownership of background and foreground processes reverts to
Emacs itself, and will die only if the user exits Emacs, calls
`kill-process', or terminates the processes externally.

If `ask', Emacs prompts the user before killing any processes.

If `every', it prompts once for every process.

If t, it kills all buffer-owned processes without asking.

Processes are first sent SIGHUP, then SIGINT, then SIGQUIT, then SIGKILL.
The variable `eshell-kill-process-wait-time' specifies how long to delay
between signals."
      :type '(choice (const :tag "Kill all, don't ask" t)
                     (const :tag "Ask before killing" ask)
                     (const :tag "Ask for each process" every)
                     (const :tag "Don't kill subprocesses" nil))
      :group 'eshell-proc)

    (define (eshell-round-robin-kill . rest)
      "Kill current process by trying various signals in sequence.
See the variable `eshell-kill-processes-on-exit'."
      (let ((query (and (pair? rest) (car rest))))
        (catch 'done
          (lambda ()
            (dolist (sig (*eshell-kill-process-signals*))
              (eshell-process-interact
               (lambda (proc) (signal-process proc sig)) #t query)
              (when (eshell-wait-for-processes
                     (mapcar car (eshell-process-list))
                     (*eshell-kill-process-wait-time*))
                (throw 'done #f))
              (set! query #f)))
          (lambda (key value) value))))

    (define (eshell-query-kill-processes)
      "Kill processes belonging to the current Eshell buffer, possibly with query."
      (when (and (%non-nil? (*eshell-kill-processes-on-exit*))
                 (%non-nil? (eshell-process-list)))
        (save-window-excursion
          ((*list-processes-function*))
          (if (or (not (eq? (*eshell-kill-processes-on-exit*) 'ask))
                  (y-or-n-p (format-message "Kill processes owned by `%s'? "
                                            (buffer-name))))
              (eshell-round-robin-kill
               (if (eq? (*eshell-kill-processes-on-exit*) 'every)
                   "Kill Eshell child process `%s'? "
                   #f)))
          (let ((buf (get-buffer "*Process List*")))
            (if (and buf (buffer-live-p buf))
                (kill-buffer buf)))
          (message #f))))

    (define (eshell--reset-after-signal status)
      "Reset the prompt after a signal when necessary.
STATUS is the status associated with the signal; if
`eshell-reset-signals' matches status, reset the prompt.

This is really only useful when \"signaling\" while there's no
foreground process.  Otherwise, `eshell-resume-command' handles
everything."
      (when (and (string? status)
                 (string-match (*eshell-reset-signals*) status))
        ((*eshell-reset-function*))))

    ;; Placement departure: Emacs's alias is at the top of the file, but
    ;; `define-obsolete-function-alias` resolves its target when the
    ;; form runs, and `eshell--reset-after-signal` is defined here.
    (define-obsolete-function-alias eshell-reset-after-proc
      eshell--reset-after-signal "30.1")

    (define-command (eshell-interrupt-process)
      "Interrupt a process."
      (interactive '())
      (unless (eshell-process-interact interrupt-process)
        (eshell--reset-after-signal "interrupt\n")))

    (define-command (eshell-kill-process)
      "Kill a process."
      (interactive '())
      (unless (eshell-process-interact kill-process)
        (eshell--reset-after-signal "killed\n")))

    (define-command (eshell-quit-process)
      "Send quit signal to process."
      (interactive '())
      (unless (eshell-process-interact quit-process)
        (eshell--reset-after-signal "quit\n")))

    ;;----------------------------------------------------------------
    ;; Special references
    ;;----------------------------------------------------------------

    (define (eshell-read-process-name prompt)
      "Read the name of a process from the minibuffer, using completion.
The prompt will be set to PROMPT."
      (completing-read prompt
                       (mapcar (lambda (proc) (cons (process-name proc) #t))
                               (process-list))
                       #f #t))

    (define-command (eshell-insert-process process)
      "Insert the name of PROCESS into the current buffer at point."
      (interactive (list (get-process
                          (eshell-read-process-name "Name of process: "))))
      (insert-and-inherit "#<process "
                          (eshell-quote-argument (process-name process))
                          ">"))

    (define (eshell-complete-process-ref)
      "Perform completion for process references."
      (pcomplete-here (mapcar process-name (process-list))))

    (eshell-register-alias-function! "wait" eshell/wait)
    (eshell-register-alias-function! "jobs" eshell/jobs)
    (eshell-register-alias-function! "kill" eshell/kill)

)
)
