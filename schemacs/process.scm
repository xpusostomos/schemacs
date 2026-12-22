(define-library (schemacs process)
  ;; GNU Emacs's `src/process.c', the asynchronous subprocess half: the
  ;; process object, `make-process'/`start-process', the filters and
  ;; sentinels, `accept-process-output', the wait loop, and the send
  ;; side.  It exists so that `comint.el' - and through it
  ;; `inf-groovy' - has what Emacs's comint stands on.
  ;;
  ;; **The mechanism is Guile's and libc's, the shape is the C's.**
  ;; `primitive-fork' and `execlp' are Guile's; `pipe(2)',
  ;; `openpty(3)', `read(2)', `write(2)' and `strsignal(3)' are called
  ;; through `(system foreign)' because Guile's port layer buffers and
  ;; retries non-blocking reads (measured: `get-bytevector-some' on an
  ;; empty O_NONBLOCK pipe blocks), which a select-driven loop cannot
  ;; have.  The FFI is the technique `pgtk.scm' already uses.
  ;;
  ;; **Named departures**, each where it is used as well as here:
  ;;
  ;;   * **Network stream processes are carried; serial and datagram
  ;;     ones are not.**  `make-network-process' (local and ipv4
  ;;     streams, a listening server and client connections) is the
  ;;     part `server.el' stands on, built over Guile's socket
  ;;     primitives; the datagram and serial halves of process.c need
  ;;     features nothing here asks for, and are absent rather than
  ;;     stubbed.  Emacs's asynchronous connect is synchronous here (a
  ;;     `:nowait' client is connected before it is answered), and the
  ;;     accepted connection's status is 'run internally and 'open
  ;;     through `process-status', as the C's NETCONN1_P remapping is.
  ;;
  ;;   * **`SIGCHLD` is a Scheme `sigaction' handler that sets a flag.**
  ;;     Emacs's handler reaps with `waitpid' inside the signal.  A
  ;;     Scheme handler runs at the VM's safe point, so this one only
  ;;     flags; the reaping is `%reap-children!', which the wait loops
  ;;     call.  Measured: SIGCHLD does interrupt a blocking `select'
  ;;     (it returns an empty ready set, with the handler run), so a
  ;;     front end's `select' services it exactly as Emacs's `pselect'
  ;;     does.
  ;;
  ;;   * **The exec-failure pipe is not carried.**  Emacs makes a third
  ;;     pipe so the child can report an `exec' failure to the parent;
  ;;     here the program is located first (`%locate-program', the
  ;;     `openp' call in `make-process') and an exec failure in the
  ;;     child exits 127.
  ;;
  ;;   * **`:stderr' and `make-pipe-process' are carried** over
  ;;     `pipe(2)`: a pipe process's read end is read by the process
  ;;     service loop and its write end is dup2'd to descriptor 2 in a
  ;;     child (`process.c:2277`).  `:stderr` accepts a pipe process or
  ;;     a buffer name string (which makes one as Emacs does).  The pipe
  ;;     process's descriptors are close-on-exec; Emacs closes the
  ;;     unnecessary descriptors in the child explicitly.
  ;;
  ;;   * **The connection type is a pty or a pipe.**  `:connection-type'
  ;;     is read as the C reads it (`pty', `pipe', nil for the
  ;;     `process-connection-type' default, or a cons for a type per
  ;;     direction), and a pty is `openpty(3)' plus `setsid' and
  ;;     `TIOCSCTTY' in the child - the C's `allocate_pty' and
  ;;     `emacs_spawn' pty branch.  `openpty' searches for a free pty,
  ;;     so the C's `pty_name' search loop has nothing to do here.
  ;;
  ;;   * **The keyword plist is data.**  Scheme's `:name' is not a
  ;;     self-evaluating keyword (measured: `:name' is an unbound
  ;;     variable), so callers pass the keywords quoted -
  ;;     `(make-process ':name "x" ':command '("cat"))' - and
  ;;     `start-process' is the ordinary spelling.
  ;;
  ;;   * `list-system-processes' and `process-attributes' are the
  ;;     GNU/Linux implementations of `sysdep.c' (the DEFUNs are
  ;;     `process.c:8557' and `:8575'). The `start'/`etime'/`pcpu'
  ;;     fields need `CLOCK_BOOTTIME' and `_SC_CLK_TCK'; both are libc
  ;;     calls through the FFI below, as the rest of the spawn path is.
  ;;   * `list-processes', `set-process-window-size' and
  ;;     `make-pipe-process' are not carried: nothing here reads them.
  ;;     `process-contact' and `format-network-address' are, for the
  ;;     network half.
  (import
    (scheme base)
    (scheme char)
    (scheme cxr)
    (srfi srfi-4)
    (only (guile)
          logand logior lognot ash
          ;; the child and the descriptors
          primitive-fork primitive-exit execlp chdir setsid dup2
          close-fdes open-fdes fcntl F_GETFL F_SETFL F_GETFD F_SETFD FD_CLOEXEC O_NONBLOCK O_WRONLY
          waitpid WNOHANG WUNTRACED
          status:exit-val status:term-sig status:stop-sig
          select kill sleep
          sigaction SIGCHLD SIGINT SIGKILL SIGQUIT SIGTSTP SIGCONT
          stat stat:type stat:uid stat:gid access? X_OK getcwd getenv environ
          string-prefix?
          opendir readdir closedir string-index string-rindex
          getpwuid getgrgid passwd:name group:name
          ;; the network half
          socket AF_UNIX AF_INET SOCK_STREAM bind listen accept connect
          close-port port->fdes inet-pton inet-ntop getsockname
          getpeername shutdown
          dynamic-link dynamic-func)
    (only (system foreign)
          pointer->procedure
          make-c-struct parse-c-struct bytevector->pointer
          pointer->string string->pointer
          int long unsigned-long size_t ssize_t pointer? null-pointer?
          void %null-pointer)
    (only (scheme time) current-second)
    (only (scheme file) open-input-file)
    (only (ice-9 textual-ports) get-string-all)
    (only (schemacs timefns) make-lisp-time current-time time-subtract
          time-add float-time)
    (only (schemacs buffer)
          current-buffer bufferp buffer-live-p buffer-name
          get-buffer get-buffer-create set-buffer save-current-buffer
          buffer-zv buffer-read-only? set!buffer-read-only
          buffer-local-value set-buffer-local-value! default-directory)
    (only (schemacs editfns) point point-max goto-char message format
          buffer-substring insert)
    (only (schemacs insdel) insert-from-string)
    (only (schemacs marker) make-marker set-marker marker-position
          marker-buffer)
    (only (schemacs buffer-text) code-point->char)
    (only (schemacs coding) decode-coding-bytes encode-coding-string
          *coding-system-for-read* *coding-system-for-write*)
    (only (schemacs command) define-command maybe-quit *inhibit-quit*)
    (only (schemacs fileio) expand-file-name find-file-name-handler)
    (only (schemacs search) save-match-data)
    (only (schemacs subr) error-message-string split-string
          run-hook-with-args-until-success)
    ;; `callproc.c`'s two variables, which `start-process-shell-command`
    ;; needs; the tree has them in the synchronous library.
    (only (schemacs env) *process-environment* %child-environment)
    (only (schemacs callproc) shell-file-name shell-command-switch
          call-process)
    (only (schemacs fns) concat plist-get plist-put mapconcat identity)
    (only (schemacs core timer) timer-next-delay run-at-time cancel-timer)
    ;; `timer_check' is `keyboard.c''s, and the tree put it where the C
    ;; has it: `(schemacs keyboard)'.
    (only (schemacs keyboard) timer-check!)
    (only (schemacs core gv) gv-define-simple-setter)
    (only (schemacs hook-table) register-hook!)
    (only (schemacs xdisp) *mode-line-process-status-function*))

  (export
   make-process start-process start-process-shell-command start-file-process
   start-file-process-shell-command process-file process-file-shell-command
   process-query-on-exit-flag set-process-query-on-exit-flag
   num-processors
   internal-default-interrupt-process internal-default-signal-process
   *interrupt-process-functions* *signal-process-functions*
   interrupt-process kill-process quit-process stop-process continue-process
   processp process-name process-command process-buffer set-process-buffer
   process-get process-put process-plist set-process-plist
   process-mark set-process-mark process-filter set-process-filter
   process-sentinel set-process-sentinel process-status process-exit-status
   process-type process-id process-live-p process-list get-process get-buffer-process
   delete-process signal-process process-send-string process-send-region
   process-send-eof accept-process-output process-tty-name
   internal-default-process-filter internal-default-process-sentinel
   process-coding-system set-process-coding-system
   *process-connection-type* *process-environment* *exec-path*
   *delete-exited-processes* *default-process-coding-system*
   process-wait-descriptors process-service-ready! process-service!
   process-service-ready-now!
   process-alive-processes? *process-event-function*
   list-system-processes process-attributes
   make-network-process process-contact format-network-address
   make-pipe-process)

  (begin

    ;;----------------------------------------------------------------
    ;; The C bindings.
    ;;----------------------------------------------------------------

    (define %libc (dynamic-link))
    (define (%c-func return name args)
      (pointer->procedure return (dynamic-func name %libc) args))

    (define %c-pipe (%c-func int "pipe" (list '*)))
    (define %c-dup2 (%c-func int "dup2" (list int int)))
    (define %c-read (%c-func ssize_t "read" (list int '* size_t)))
    (define %c-write (%c-func ssize_t "write" (list int '* size_t)))
    (define %c-openpty (%c-func int "openpty" (list '* '* '* '* '*)))
    (define %c-ioctl (%c-func int "ioctl" (list int unsigned-long '*)))
    (define %c-ptsname (%c-func '* "ptsname" (list int)))
    (define %c-errno-location (%c-func '* "__errno_location" '()))
    (define %c-strsignal (%c-func '* "strsignal" (list int)))
    (define %c-clearenv (%c-func int "clearenv" '()))
    (define %c-putenv (%c-func int "putenv" (list '*)))

    (define (errno)
      ;; `__errno_location''s int, this thread's errno.
      (car (parse-c-struct (%c-errno-location) (list int))))

    (define EINTR 4)
    (define EAGAIN 11)
    (define EPIPE 32)
    ;; ^ Linux's numbers; the three errno values this file tests.

    (define TIOCSCTTY #x540E)
    ;; ^ `asm-generic/ioctls.h'; the ioctl that makes the pty the
    ;; child's controlling terminal, as `emacs_spawn' does.

    (define SIGKILL 9)

    (define %read-process-output-max 65536)
    ;; ^ Emacs's `read-process-output-max' default (`process.c'), the
    ;; most bytes read from one process at a time.

    (define %read-buffer (make-bytevector %read-process-output-max))
    ;; ^ One buffer shared by every read: reads are serialized on this
    ;; thread, and a fresh 64 KB allocation per read is the per-keystroke
    ;; garbage the redisplay work spent a pass removing.

    (define (%make-pipe)
      ;; `pipe(2)': (READ-FD . WRITE-FD), raw descriptors.
      (let* ((p (make-c-struct (list int int) (list 0 0)))
             (rc (%c-pipe p)))
        (if (= rc 0)
            (let ((v (parse-c-struct p (list int int))))
              (cons (car v) (cadr v)))
            (error "Creating pipe failed"))))

    (define (%open-pty)
      ;; `openpty(3)': (MASTER SLAVE NAME), or #f.
      (let* ((m (make-c-struct (list int) (list 0)))
             (s (make-c-struct (list int) (list 0)))
             (rc (%c-openpty m s %null-pointer %null-pointer %null-pointer)))
        (if (= rc 0)
            (let* ((master (car (parse-c-struct m (list int))))
                   (slave (car (parse-c-struct s (list int))))
                   (name (%c-ptsname master)))
              (list master slave
                    (and name (not (null-pointer? name))
                         (pointer->string name))))
            #f)))

    (define (ioctl% fd request arg)
      (%c-ioctl fd request (make-c-struct (list int) (list arg))))

    ;;----------------------------------------------------------------
    ;; The process object - `struct Lisp_Process`, the fields this tree
    ;; uses.
    ;;----------------------------------------------------------------

    (define-record-type <process>
      (make<process> name)
      process?
      (name process-name)
      (tty-name %process-tty-name %set-process-tty-name!)
      (command %process-command %set-process-command!)
      (filter %process-filter %set-process-filter!)
      (sentinel %process-sentinel %set-process-sentinel!)
      (buffer %process-buffer %set-process-buffer!)
      (plist %process-plist %set-process-plist!)
      (type %process-type %set-process-type!)
      (mark %process-mark %set-process-mark!)
      (status %process-status %set-process-status!)
      (decode-coding %process-decode-coding %set-process-decode-coding!)
      (encode-coding %process-encode-coding %set-process-encode-coding!)
      (pid %process-pid %set-process-pid!)
      (infd %process-infd %set-process-infd!)
      (outfd %process-outfd %set-process-outfd!)
      (alive %process-alive %set-process-alive!)
      (raw-status %process-raw-status %set-process-raw-status!)
      (tick %process-tick %set-process-tick!)
      (update-tick %process-update-tick %set-process-update-tick!)
      (nbytes-read %process-nbytes-read %set-process-nbytes-read!)
      (write-queue %process-write-queue %set-process-write-queue!)
      (kill-without-query %process-kill-without-query
                          %set-process-kill-without-query!)
      (pty-in %process-pty-in %set-process-pty-in!)
      (pty-out %process-pty-out %set-process-pty-out!)
      ;; The network half: KIND is #f for a subprocess and 'network
      ;; for a stream connection or server; CONTACT is the plist
      ;; `process-contact' answers; SERVER marks a listening socket;
      ;; PARENT is the server an accepted connection came from; SOCK
      ;; is the Guile socket port, kept so it is not collected (the
      ;; raw descriptor is what the read and write paths use).
      (kind %process-kind %set-process-kind!)
      (contact %process-contact %set-process-contact!)
      (server %process-server %set-process-server!)
      (parent %process-parent %set-process-parent!)
      (sock %process-sock %set-process-sock!))
    ;; ^ Field names take no `?': `define-record-type' appends `!' to make
    ;; the setter, so `alive?' would give `set-alive?!' (the tree's own
    ;; recorded trap).

    (define %process-alist '())
    ;; ^ `Vprocess_alist': ((NAME . PROCESS) ...), newest first.

    (define *process-event-function*
      (make-parameter #f))
    ;; ^ A front end's "a process event happened, wake this loop" thunk
    ;; for a loop a `SIGCHLD' cannot interrupt (the Gtk one).  The
    ;; terminal needs none - its `select' returns.

    (define *process-connection-type* (make-parameter #t))
    ;; ^ `process-connection-type': `pty' (or t) for a pty, `pipe' (or
    ;; nil) for a pipe.  Emacs's default is t.

    (define *exec-path*
      (make-parameter
       (map (lambda (d) (if (string=? d "") "." d))
            (split-string (or (getenv "PATH") "") ":"))))

    (define *delete-exited-processes* (make-parameter #t))
    ;; ^ `delete-exited-processes'.

    (define *default-process-coding-system*
      (make-parameter (cons 'undecided-unix 'undecided-unix)))
    ;; ^ `default-process-coding-system': (DECODE . ENCODE), Emacs's
    ;; own default.

    (define %status-changed #f)
    ;; ^ Whether the last `status_notify` had anything to report - set
    ;; whenever a process's tick was handled, so a caller can redisplay
    ;; for a *sentinel's* output too, not only for bytes read.

    (define %process-tick-count 0)
    ;; ^ `process_tick' (`process.c:7917'): every status change raises
    ;; it.  The name carries `-count' because the record's accessor is
    ;; `%process-tick' - a duplicate would make the accessor call a
    ;; number ("Wrong type to apply: 1", measured).

    (define (%tick!)
      (set! %process-tick-count (+ %process-tick-count 1))
      %process-tick-count)

    (define (processp object) (process? object))

    (define (get-process name)
      ;; GNU Emacs's `get-process': the process named NAME, or nil.
      (let ((cell (assoc name %process-alist)))
        (and cell (cdr cell))))

    (define (process-list) (map cdr %process-alist))

    (define (process-id process)
      ;; `process-id': the child's pid, nil for a non-child.
      (let ((pid (%process-pid process)))
        (and pid (> pid 0) pid)))

    (define (process-live-p process)
      ;; `subr.el''s: live statuses are run, stop, open, listen, connect.
      (let ((status (process-status process)))
        (and (memq status '(run stop open listen connect)) #t)))

    (define (process-type process) (%process-type (%get-process-x process)))
    (define (process-command process) (%process-command process))
    (define (process-buffer process) (%process-buffer process))
    (define (process-mark process) (%process-mark process))
    (define (process-filter process) (%process-filter process))
    (define (process-sentinel process) (%process-sentinel process))
    (define (process-tty-name process) (%process-tty-name process))

    (define (process-contact process . rest)
      ;; GNU Emacs's `process-contact' (`process.c:1478'): "Return
      ;; information about network or serial PROCESS.  Initially this is
      ;; a list of keywords and values, but some of the values can be
      ;; changed by `set-network-process-option'.  When this function is
      ;; used with one or more arguments, it returns the value of the
      ;; specified KEY."
      (let* ((p (%get-process-x process))
             (key (%arg rest 0))
             (contact
              (if (eq? (%process-kind p) 'network)
                  (%process-contact p)
                  ;; The subprocess plist the C's childp holds.
                  (list ':buffer (%process-buffer p)
                        ':filter (%process-filter p)
                        ':sentinel (%process-sentinel p)
                        ':pid (%process-pid p)
                        ':command (%process-command p)))))
        (if key
            (let ((cell (memq key contact)))
              (and cell (pair? (cdr cell)) (cadr cell)))
            contact)))

    (define (process-plist process)
      ;; GNU Emacs's `process-plist' (`process.c`): "Return the plist
      ;; of PROCESS." Magit stores its own bookkeeping there
      ;; (`section', `command-buf', `default-dir', `inhibit-refresh').
      (%process-plist process))

    (define (set-process-plist process plist)
      (%set-process-plist! process plist))

    (define (process-get process prop)
      ;; GNU Emacs's `process-get' (`process.c`): "Get the value of
      ;; PROCESS's PROP property."
      (plist-get (%process-plist process) prop))

    (define (process-put process prop val)
      ;; GNU Emacs's `process-put' (`process.c`): "Set one property of
      ;; PROCESS: give it the value VAL for the property PROP. Return
      ;; VAL."
      (%set-process-plist! process
        (plist-put (or (%process-plist process) '()) prop val))
      val)

    (define (set-process-mark process marker)
      ;; `process.c:1372': "Set PROCESS's mark to MARKER."
      (%set-process-mark! process marker)
      marker)

    (define (process-status process)
      ;; `process.c:1205'.
      (let ((process (if (string? process) (get-process process) process)))
        (if (not (process? process))
            #f
            (begin
              (%update-status! process)
              (let* ((raw (%process-status process))
                     (status (if (pair? raw) (car raw) raw)))
                (cond ((eq? (%process-kind process) 'network)
                       ;; `NETCONN1_P''s remapping (`process.c:1246'):
                       ;; run is `open' and exit is `closed'.
                       (cond ((eq? status 'run) 'open)
                             ((eq? status 'exit) 'closed)
                             (else status)))
                      ((eq? (%process-kind process) 'pipe)
                       ;; `PIPECONN1_P''s remapping (`process.c:1239'):
                       ;; exit is `closed', run is `open', and a pipe
                       ;; started with `:stop' (COMMAND `t') answers
                       ;; `stop'.
                       (cond ((eq? status 'exit) 'closed)
                             ((eq? (%process-command process) #t) 'stop)
                             ((eq? status 'run) 'open)
                             (else status)))
                      (else status)))))))

    (define (process-exit-status process)
      ;; `process.c:1251': the exit code or the signal number, 0 before.
      (begin
        (%update-status! process)
        (let ((status (%process-status process)))
          (if (pair? status) (cadr status) 0))))

    (define (%update-status! process)
      ;; `update_status': the raw `waitpid' word becomes the status list.
      (if (%process-raw-status process)
          (begin
            (%set-process-status!
             process (%status-convert (%process-raw-status process)))
            (%set-process-raw-status! process #f))))

    (define (%status-convert w)
      ;; `status_convert' (`process.c:760').  The three Guile accessors
      ;; answer the value or #f, so each is tested against #f.
      (cond ((status:stop-sig w) (list 'stop (status:stop-sig w) #f))
            ((not (not (status:exit-val w)))
             (list 'exit (status:exit-val w) #f))
            ((status:term-sig w)
             (list 'signal (status:term-sig w)
                   (not (zero? (logand w #x80)))))
            (else 'run)))
    ;; ^ `status:exit-val' answers #f for "did not exit normally" and 0
    ;; for a normal exit, so the test is `not #f', not truthiness.

    (define (%decode-status status)
      ;; `decode_status' -> (SYMBOL CODE COREDUMP).
      (if (symbol? status)
          (list status 0 #f)
          (list (car status) (cadr status)
                (and (pair? (cddr status)) (car (cddr status))))))

    (define (%status-message process)
      ;; `status_message' (`process.c:813'): what the sentinel is given.
      (let* ((parts (%decode-status (%process-status process)))
             (symbol (car parts))
             (code (cadr parts))
             (coredump (caddr parts)))
        (cond
         ((memq symbol '(signal stop))
          (let ((name (%strsignal code)))
            (concat (if (and name (> (string-length name) 0))
                        (string-append
                         (string (char-downcase (string-ref name 0)))
                         (substring name 1))
                        "unknown")
                    (if coredump " (core dumped)\n" "\n"))))
         ((eq? symbol 'exit)
          (if (eq? (%process-kind process) 'network)
              (if (= code 0)
                  "deleted\n"
                  "connection broken by remote peer\n")
              (if (= code 0)
                  "finished\n"
                  (format "exited abnormally with code %d%s\n"
                          code (if coredump " (core dumped)" "")))))
         ((eq? symbol 'failed)
          (format "failed with code %s\n" code))
         (else (concat (symbol->string symbol) "\n")))))

    (define (%strsignal n)
      (let ((p (%c-strsignal n)))
        (and p (not (null-pointer? p)) (pointer->string p))))

    ;;----------------------------------------------------------------
    ;; Servicing: what a front end's wait asks of this library.
    ;;----------------------------------------------------------------

    (define (process-alive-processes?)
      (let loop ((al %process-alist))
        (cond ((null? al) #f)
              ((%process-alive (cdar al)) #t)
              (else (loop (cdr al))))))

    (define (%install-child-signal!)
      ;; `child_signal_init': flag the change and wake the front end if
      ;; it can be woken; the reaping is `%reap-children!'.
      (sigaction SIGCHLD
                 (lambda (sig)
                   (let ((wake (*process-event-function*)))
                     (when wake (wake))))))

    (define (%reap-children!)
      ;; `handle_child_signal''s loop (`process.c:7780'): every live
      ;; child that has changed is reaped and its raw status recorded,
      ;; which raises its tick for `%status-notify'.
      (for-each
       (lambda (cell)
         (let ((p (cdr cell)))
           (when (and (%process-alive p) (%process-pid p)
                      (> (%process-pid p) 0))
             (let ((r (waitpid (%process-pid p) (logior WNOHANG WUNTRACED))))
               (when (not (zero? (car r)))
                 (%set-process-raw-status! p (cdr r))
                 (when (or (not (not (status:exit-val (cdr r))))
                           (status:term-sig (cdr r)))
                   (%set-process-alive! p #f))
                 (%set-process-tick! p (%tick!)))))))
       %process-alist))

    (define (%process-by-fd fd)
      ;; **FD may be a port**: a front end's `select` ready set can hold
      ;; the back door's wake port beside the raw descriptors, and `=`
      ;; on a port raises (measured: "Wrong type argument in position 1:
      ;; #<input: read pipe>").  Only descriptors can name a process.
      (if (not (integer? fd))
          #f
          (let loop ((al %process-alist))
            (cond ((null? al) #f)
                  ((= (%process-infd (cdar al)) fd) (cdar al))
                  (else (loop (cdr al)))))))

    (define (process-wait-descriptors)
      ;; The readable descriptors a front end's `select' watches: the
      ;; process half of `compute_input_wait_mask'.
      (let loop ((al %process-alist) (acc '()))
        (cond ((null? al) (reverse acc))
              (else
               (let ((p (cdar al)))
                 (loop (cdr al)
                       (if (and (%process-alive p)
                                (>= (%process-infd p) 0)
                                (not (eq? (%process-filter p) 't)))
                           (cons (%process-infd p) acc)
                           acc)))))))

    (define (%service-fd! process)
      ;; One readable descriptor's work: a listening socket accepts a
      ;; connection (`server_accept_connection'), anything else reads.
      (if (%process-server process)
          (begin (%accept-network-connection! process) 0)
          (%read-process-output process)))

    (define (process-service-ready! ready)
      ;; Read what `select' said is readable, then report status
      ;; changes - the C's two steps after `pselect'.  Answers the bytes
      ;; read, so a front end knows whether there is something to
      ;; redisplay (Emacs's `got_some_output').
      (let ((total -1))
        (for-each
         (lambda (fd)
           (let ((p (%process-by-fd fd)))
             (when p
               (let ((n (%service-fd! p)))
                 (when (> n 0)
                   (set! total (max total (+ (if (> total 0) total 0) n))))))))
         ready)
        (let ((n (%status-notify #f #f)))
          (if %status-changed (max n 1) (max total n)))))

    (define %process-poll-timer #f)
    (define %process-poll-delay 0.2)
    ;; ^ **The reaper, when `SIGCHLD` does not arrive.**  Emacs reaps
    ;; from its SIGCHLD handler and a signal interrupts `pselect`;
    ;; Guile runs `sigaction` handlers on a thread of its own, and in
    ;; the editor a SIGCHLD did **not** end the terminal's `select`
    ;; (measured: a child dead for four seconds still answered `run`).
    ;; The timer is armed while any process exists, so the command
    ;; loop's read wakes on it (`timer-next-delay`), runs
    ;; `timer-check!`, and the timer reaps and reports - and the loop
    ;; redisplays when a timer ran, which is what shows a sentinel's
    ;; message.

    (define (process-service-ready-now!)
      ;; Read whatever is readable *now* and report status changes. This
      ;; is the half of `process-service-ready!` that needs no `ready`
      ;; list from a waiting `select`: a descriptor with bytes or a
      ;; pending connection is found with a zero-timeout `select`.
      ;;
      ;; **The Gtk front end has no `select` to wait on descriptors**, so
      ;; its poll timer runs this; without it an idle windowed editor
      ;; never read asynchronous process output and **never accepted an
      ;; Emacs server connection** - which is why `git commit` from Magit
      ;; opened no COMMIT_EDITMSG there (`emacsclient` connected to the
      ;; listening socket and nobody accepted it). The terminal's own
      ;; read still calls `process-service-ready!` for its `ready` set;
      ;; this call is then a harmless zero-timeout second opinion.
      ;;--------------------------------------------------------------
      (let* ((descs (process-wait-descriptors))
             (ready (and (pair? descs)
                         (car (select descs '() '() 0)))))
        (if (pair? ready)
            (process-service-ready! ready)
            0)))

    (define (ensure-process-poll!)
      (unless %process-poll-timer
        (set! %process-poll-timer
              (run-at-time %process-poll-delay %process-poll-delay
                           (lambda ()
                             (process-service-ready-now!)
                             (process-service!)
                             (unless (process-alive-processes?)
                               (when %process-poll-timer
                                 (cancel-timer %process-poll-timer))
                               (set! %process-poll-timer #f)))))))

    (define (process-service!)
      ;; The same without descriptors to go on: reap and report.
      ;; **A status change counts as something to draw**: a sentinel's
      ;; message is output too, and Emacs redisplays after
      ;; `status_notify` whether or not bytes came with it.
      (%reap-children!)
      (let ((n (%status-notify #f #f)))
        (if %status-changed (max n 1) n)))

    ;;----------------------------------------------------------------
    ;; Creating: `make-process', `create_process' and the child.
    ;;----------------------------------------------------------------

    (define (%plist-get plist key)
      (let loop ((rest plist))
        (cond ((null? rest) #f)
              ((eq? (car rest) key) (and (pair? (cdr rest)) (cadr rest)))
              (else (loop (cddr rest))))))

    (define (%plist-member? plist key)
      (let loop ((rest plist))
        (cond ((null? rest) #f)
              ((eq? (car rest) key) #t)
              (else (loop (cddr rest))))))

    (define (%is-pty-from-symbol sym)
      ;; `is_pty_from_symbol' (`process.c:1381').
      (cond ((eq? sym 'pty) #t)
            ((eq? sym 'pipe) #f)
            ((not sym) (if (*process-connection-type*) #t #f))
            (else (error "Unknown connection type: ~a" sym))))

    (define (%directory? path)
      (and (access? path 0)
           (let ((st (stat path)))
             (eq? 'directory (stat:type st)))))

    (define (%file-executable? path)
      (and (access? path X_OK)
           (let ((st (stat path)))
             (not (eq? 'directory (stat:type st))))))

    (define (%locate-program program)
      ;; The `openp' call in `make-process' (`process.c:2040'): an
      ;; absolute name is used as it stands; anything else is searched
      ;; for in `exec-path'.
      (define (absolute? name)
        (and (> (string-length name) 0)
             (char=? (string-ref name 0) #\/)))
      (guard (e (else
                 (error "Searching for program: No such file or directory, %s"
                        program)))
        (if (absolute? program)
            (if (%directory? program)
                (error "Specified program for new process is a directory")
                program)
            (let loop ((dirs (*exec-path*)))
              (cond
               ((null? dirs)
                (error "Searching for program: No such file or directory, %s"
                       program))
               (else
                (let* ((dir (car dirs))
                       (path (string-append
                              dir
                              (if (char=? (string-ref dir
                                                      (- (string-length dir) 1))
                                          #\/)
                                  "" "/")
                              program)))
                  (if (%file-executable? path)
                      path
                      (loop (cdr dirs))))))))))

    (define (%unique-process-name name)
      ;; `make_process': NAME, NAME<1>, NAME<2>, ... until unused.
      (let loop ((candidate name) (i 1))
        (if (get-process candidate)
            (loop (string-append name "<" (number->string i) ">") (+ i 1))
            candidate)))

    (define (%update-process-mark! process)
      ;; `update_process_mark'.
      (let ((buffer (%process-buffer process)))
        (if (and buffer (buffer-live-p buffer))
            (set-marker (%process-mark process) (buffer-zv buffer) buffer)
            (set-marker (%process-mark process) #f))))

    (define (make-process . args)
      ;; GNU Emacs's `make-process' (`process.c:1813').  ARGS is the
      ;; keyword plist as data - see the header on quoting.
      (if (null? args)
          #f
          (let ((fh (and (%plist-get args ':file-handler)
                         (find-file-name-handler (default-directory)
                                                 'make-process))))
            (if fh
                (apply fh 'make-process args)
                (let* ((contact args)
                 (name (%plist-get contact ':name))
                 (buffer-arg (%plist-get contact ':buffer))
                 (buffer (and buffer-arg (get-buffer-create buffer-arg)))
                 (command (%plist-get contact ':command))
                 (program (and (pair? command) (car command))))
            (when (not (string? name))
              (error "make-process: :name must be a string"))
            (let* ((xstderr (%plist-get contact ':stderr))
                   (stderrproc
                    (cond ((process? xstderr)
                           (unless (eq? (%process-kind xstderr) 'pipe)
                             (error "Process is not a pipe process"))
                           xstderr)
                          ((and xstderr (string? xstderr))
                           (make-pipe-process
                            ':name (string-append name " stderr")
                            ':buffer (get-buffer-create xstderr)
                            ':noquery (%plist-get contact ':noquery)))
                          (else #f)))
                   (proc (make<process> (%unique-process-name name))))
              (%set-process-tty-name! proc #f)
              (%set-process-command! proc
                                     (if (pair? command) (list-copy command) #f))
              (%set-process-buffer! proc buffer)
              (%set-process-sentinel!
               proc (or (%plist-get contact ':sentinel)
                        internal-default-process-sentinel))
              (%set-process-filter!
               proc (or (%plist-get contact ':filter)
                        internal-default-process-filter))
              (%set-process-type! proc 'real)
              (%set-process-plist! proc '())
              (%set-process-status! proc 'run)
              (%set-process-mark! proc (make-marker))
              (%set-process-alive! proc #f)
              (%set-process-raw-status! proc #f)
              (%set-process-tick! proc 0)
              (%set-process-update-tick! proc 0)
              (%set-process-nbytes-read! proc 0)
              (%set-process-write-queue! proc '())
              (%set-process-infd! proc -1)
              (%set-process-outfd! proc -1)
              (%set-process-pid! proc 0)
              (%set-process-kill-without-query!
               proc (%plist-get contact ':noquery))
              (let ((type (%plist-get contact ':connection-type)))
                (if (pair? type)
                    (begin (%set-process-pty-in! proc
                                                 (%is-pty-from-symbol (car type)))
                           (%set-process-pty-out! proc
                                                  (%is-pty-from-symbol (cdr type))))
                    (let ((pty (%is-pty-from-symbol type)))
                      (%set-process-pty-in! proc pty)
                      (%set-process-pty-out! proc pty))))
              (%set-process-kind! proc #f)
              (%set-process-contact! proc '())
              (%set-process-server! proc #f)
              (%set-process-parent! proc #f)
              (%set-process-sock! proc #f)
              (let* ((coding (%plist-get contact ':coding))
                     (decode (if (pair? coding)
                                 (car coding)
                                 (or coding (*coding-system-for-read*)
                                     (car (*default-process-coding-system*)))))
                     (encode (if (pair? coding)
                                 (cdr coding)
                                 (or coding (*coding-system-for-write*)
                                     (cdr (*default-process-coding-system*))))))
                (%set-process-decode-coding! proc decode)
                (%set-process-encode-coding! proc encode))
              (%update-process-mark! proc)
              (set! %process-alist
                    (cons (cons (process-name proc) proc) %process-alist))
              (%create-process! proc program (and (pair? command) (cdr command))
                                (and stderrproc (%process-outfd stderrproc)))
              (when (and stderrproc (>= (%process-outfd stderrproc) 0))
                (close-fdes (%process-outfd stderrproc))
                (%set-process-outfd! stderrproc -1))
              proc))))))

    (define (make-pipe-process . args)
      ;; GNU Emacs's `make-pipe-process' (`process.c:2441'): "Create
      ;; and return a bidirectional pipe process."  The pipe's read end
      ;; is the process's input descriptor and its write end is given
      ;; to a child as `:stderr' (`make-process' above).
      (if (null? args)
          #f
          (let* ((contact args)
                 (name (%plist-get contact ':name)))
            (unless (string? name)
              (error "make-pipe-process: :name must be a string"))
            (let* ((buffer-specified? (%plist-member? contact ':buffer))
                   (buffer-arg (%plist-get contact ':buffer))
                   (buffer (cond ((not buffer-specified?)
                                  (get-buffer-create name))
                                 ((not buffer-arg) #f)
                                 (else (get-buffer-create buffer-arg))))
                   (pipe (%make-pipe))
                   (infd (car pipe))
                   (outfd (cdr pipe)))
              (fcntl infd F_SETFL (logior (fcntl infd F_GETFL) O_NONBLOCK))
              (fcntl outfd F_SETFL (logior (fcntl outfd F_GETFL) O_NONBLOCK))
              (fcntl infd F_SETFD (logior (fcntl infd F_GETFD) FD_CLOEXEC))
              (fcntl outfd F_SETFD (logior (fcntl outfd F_GETFD) FD_CLOEXEC))
              (let ((proc (make<process> (%unique-process-name name))))
                (%set-process-tty-name! proc #f)
                (%set-process-command! proc
                                       (if (%plist-get contact ':stop) #t #f))
                (%set-process-buffer! proc buffer)
                (%set-process-filter!
                 proc (or (%plist-get contact ':filter)
                          internal-default-process-filter))
                (%set-process-sentinel!
                 proc (or (%plist-get contact ':sentinel)
                          internal-default-process-sentinel))
                (%set-process-type! proc 'pipe)
                (%set-process-kind! proc 'pipe)
                (%set-process-contact! proc '())
                (%set-process-server! proc #f)
                (%set-process-parent! proc #f)
                (%set-process-sock! proc #f)
                (%set-process-mark! proc (make-marker))
                (%set-process-status! proc 'run)
                (%set-process-alive! proc #t)
                (%set-process-raw-status! proc #f)
                (%set-process-tick! proc 0)
                (%set-process-update-tick! proc 0)
                (%set-process-nbytes-read! proc 0)
                (%set-process-write-queue! proc '())
                (%set-process-infd! proc infd)
                (%set-process-outfd! proc outfd)
                (%set-process-pid! proc 0)
                (%set-process-kill-without-query!
                 proc (%plist-get contact ':noquery))
                (%set-process-pty-in! proc #f)
                (%set-process-pty-out! proc #f)
                (%set-process-plist! proc '())
                (let* ((coding (%plist-get contact ':coding))
                       (decode (if (pair? coding)
                                   (car coding)
                                   (or coding (*coding-system-for-read*)
                                       (car (*default-process-coding-system*)))))
                       (encode (if (pair? coding)
                                   (cdr coding)
                                   (or coding (*coding-system-for-write*)
                                       (cdr (*default-process-coding-system*))))))
                  (%set-process-decode-coding! proc decode)
                  (%set-process-encode-coding! proc encode))
                (%update-process-mark! proc)
                (set! %process-alist
                      (cons (cons (process-name proc) proc) %process-alist))
                (ensure-process-poll!)
                proc)))))

    ;;----------------------------------------------------------------
    ;; Network stream processes - `make-network-process'
    ;; (`process.c:3542'), the part `server.el' stands on.
    ;;----------------------------------------------------------------
    ;;
    ;; **The mechanism is Guile's socket layer**, the shape is the
    ;; C's: `socket', `bind', `listen', `accept' and `connect' are the
    ;; calls `setup_server_socket' and `connect_server' make.  The
    ;; descriptor is what the read, write and `select' paths use,
    ;; exactly as for a subprocess, so the service loop needs no second
    ;; mechanism.

    (define %network-connect-counter 0)
    ;; ^ `connect_counter' (`process.c'): the identification an accepted
    ;; connection with no IP address is named by.

    (define (%network-family family host service)
      ;; The C's family defaulting: an explicit :family wins; otherwise
      ;; a string service that looks like a path is a local socket, and
      ;; everything else is ipv4.
      (cond ((eq? family 'local) AF_UNIX)
            ((eq? family 'ipv4) AF_INET)
            ((eq? family 'ipv6)
             (error "make-network-process: :family ipv6 is not carried"))
            (family (error "make-network-process: unknown :family %s" family))
            ((and (string? service) (string-index service #\/)) AF_UNIX)
            (else AF_INET)))

    (define (%inet-host host)
      ;; `:host nil' and `:host local' mean loopback; a string is looked
      ;; up with `inet-pton'.
      (cond ((or (not host) (eq? host 'local)) "127.0.0.1")
            ((string? host) host)
            (else (error "make-network-process: bad :host %s" host))))

    (define (%inet-port service)
      (cond ((eq? service 't) 0)
            ((not service) 0)
            ((integer? service) service)
            ((string? service) (or (string->number service)
                                   (error "make-network-process: bad :service %s"
                                          service)))
            (else (error "make-network-process: bad :service %s" service))))

    (define (%net-nonblock! fd)
      (fcntl fd F_SETFL (logior (fcntl fd F_GETFL) O_NONBLOCK)))

    (define (%unix-address-string path)
      ;; Guile's AF_UNIX address is a NUL-padded `sun_path'; Emacs's
      ;; `conv_sockaddr_to_lisp' stops at the NUL.
      (if (not (string? path))
          path
          (let ((nul (string-index path #\nul)))
            (if nul (substring path 0 nul) path))))

    (define (%sock-address->contact sock)
      ;; `conv_sockaddr_to_lisp': a local socket's path, an ipv4
      ;; `[ADDR PORT]' vector, or nil.
      (let ((n (getsockname sock)))
        (let ((fam (vector-ref n 0)))
          (cond ((= fam AF_UNIX) (%unix-address-string (vector-ref n 1)))
                ((= fam AF_INET) (vector (vector-ref n 1) (vector-ref n 2)))
                (else #f)))))

    (define (%sock-peer->contact sock)
      (let ((n (getpeername sock)))
        (let ((fam (vector-ref n 0)))
          (cond ((= fam AF_UNIX) (%unix-address-string (vector-ref n 1)))
                ((= fam AF_INET) (vector (vector-ref n 1) (vector-ref n 2)))
                (else #f)))))

    (define (%network-coding proc contact)
      ;; The coding pair, read as `make-process' reads its own.
      (let ((coding (%plist-get contact ':coding)))
        (values (if (pair? coding)
                    (car coding)
                    (or coding (*coding-system-for-read*)
                        (car (*default-process-coding-system*))))
                (if (pair? coding)
                    (cdr coding)
                    (or coding (*coding-system-for-write*)
                        (cdr (*default-process-coding-system*)))))))

    (define (%init-network-process! proc contact)
      ;; The fields every network process shares, set before its status.
      (%set-process-tty-name! proc #f)
      (%set-process-command! proc #f)
      (%set-process-type! proc 'network)
      (%set-process-kind! proc 'network)
      (%set-process-pid! proc 0)
      (%set-process-mark! proc (make-marker))
      (%set-process-alive! proc #f)
      (%set-process-raw-status! proc #f)
      (%set-process-tick! proc 0)
      (%set-process-update-tick! proc 0)
      (%set-process-nbytes-read! proc 0)
      (%set-process-write-queue! proc '())
      (%set-process-infd! proc -1)
      (%set-process-outfd! proc -1)
      (%set-process-pty-in! proc #f)
      (%set-process-pty-out! proc #f)
      (%set-process-kill-without-query! proc (%plist-get contact ':noquery))
      (let-values (((decode encode) (%network-coding proc contact)))
        (%set-process-decode-coding! proc decode)
        (%set-process-encode-coding! proc encode)))

    (define (%open-network-socket family host service server?)
      ;; `setup_server_socket' or `connect_server' in miniature.
      ;; Answers the Guile socket port.
      (let ((sock (socket (if (= family AF_UNIX) AF_UNIX AF_INET)
                          SOCK_STREAM 0)))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (if server?
                (begin
                  (if (= family AF_UNIX)
                      (bind sock AF_UNIX service)
                      (bind sock AF_INET
                            (inet-pton AF_INET (%inet-host host))
                            (%inet-port service)))
                  (listen sock 5))
                (if (= family AF_UNIX)
                    (connect sock AF_UNIX service)
                    (connect sock AF_INET
                             (inet-pton AF_INET (%inet-host host))
                             (%inet-port service))))
            sock)
          (lambda () #f))))

    (define (make-network-process . args)
      ;; GNU Emacs's `make-network-process' (`process.c:3542').  ARGS
      ;; is the keyword plist as data, as `make-process''s is.
      (let* ((name (%plist-get args ':name))
             (buffer-arg (%plist-get args ':buffer))
             (family (%plist-get args ':family))
             (host (%plist-get args ':host))
             (service (%plist-get args ':service))
             (server? (%plist-get args ':server))
             (type (%plist-get args ':type)))
        (when (not (string? name))
          (error "make-network-process: :name must be a string"))
        (when (and type (not (eq? type 'stream)))
          (error "make-network-process: :type %s is not carried" type))
        (when (not service)
          (error "make-network-process: :service is required"))
        (let* ((fam (%network-family family host service))
               (proc (make<process> (%unique-process-name name)))
               (contact (list ':name name
                              ':buffer buffer-arg
                              ':family family
                              ':host host
                              ':service service
                              ':server server?
                              ':plist (%plist-get args ':plist)
                              ':filter (%plist-get args ':filter)
                              ':sentinel (%plist-get args ':sentinel)
                              ':coding (%plist-get args ':coding)
                              ':noquery (%plist-get args ':noquery))))
          (%init-network-process! proc contact)
          (%set-process-buffer! proc (and buffer-arg
                                          (get-buffer-create buffer-arg)))
          (%set-process-sentinel!
           proc (or (%plist-get args ':sentinel)
                    internal-default-process-sentinel))
          (%set-process-filter!
           proc (or (%plist-get args ':filter)
                    internal-default-process-filter))
          (%set-process-plist! proc (list-copy (or (%plist-get args ':plist) '())))
          (%set-process-server! proc (not (not server?)))
          (%set-process-parent! proc #f)
          (let ((sock (%open-network-socket fam host service server?)))
            (let ((fd (port->fdes sock)))
              (%set-process-sock! proc sock)
              (%set-process-infd! proc fd)
              (%set-process-outfd! proc fd)
              (%net-nonblock! fd)
              (%set-process-alive! proc #t)
              (%set-process-status! proc (if server? 'listen 'run))
              (%set-process-contact!
               proc (list ':server (not (not server?))
                          ':family (if (= fam AF_UNIX) 'local 'ipv4)
                          ':host host
                          ':service service
                          ':local (%sock-address->contact sock)
                          ':remote (and (not server?)
                                        (%sock-peer->contact sock))))
              (%update-process-mark! proc)
              (set! %process-alist
                    (cons (cons (process-name proc) proc) %process-alist))
              (when (not server?) (ensure-process-poll!))
              proc)))))

    (define (%accept-network-connection! server)
      ;; `server_accept_connection' (`process.c:5016').  The accepted
      ;; connection inherits the server's filter, sentinel, plist and
      ;; coding systems; its status is `run' internally, which
      ;; `process-status' answers as `open'.
      ;; Guile's `accept' answers `(SOCKET . ADDRESS)'.
      (let* ((accepted (accept (%process-sock server)))
             (sock (car accepted))
             (addr (cdr accepted)))
        (set! %network-connect-counter (+ %network-connect-counter 1))
        (let* ((remote
                (cond ((and (vector? addr) (= (vector-ref addr 0) AF_UNIX))
                       (%unix-address-string (vector-ref addr 1)))
                      ((and (vector? addr) (= (vector-ref addr 0) AF_INET))
                       (vector (vector-ref addr 1) (vector-ref addr 2)))
                      (else #f)))
               (ident (if (vector? remote)
                          (%format-network-address remote)
                          (number->string %network-connect-counter)))
               (base (let ((b (%process-buffer server)))
                       (if (and b (buffer-live-p b))
                           (buffer-name b)
                           (process-name server))))
               (name (string-append base " <" ident ">"))
               (proc (make<process> (%unique-process-name name)))
               (filter (%process-filter server)))
          (%init-network-process! proc '())
          (%set-process-buffer!
           proc (if (eq? filter internal-default-process-filter)
                    (get-buffer-create name)
                    #f))
          (%set-process-filter! proc filter)
          (%set-process-sentinel! proc (%process-sentinel server))
          (%set-process-plist! proc (list-copy (or (%process-plist server) '())))
          (%set-process-server! proc #f)
          (%set-process-parent! proc server)
          (let ((fd (port->fdes sock)))
            (%set-process-sock! proc sock)
            (%set-process-infd! proc fd)
            (%set-process-outfd! proc fd)
            (%net-nonblock! fd)
            (%set-process-decode-coding! proc (%process-decode-coding server))
            (%set-process-encode-coding! proc (%process-encode-coding server))
            (%set-process-alive! proc #t)
            (%set-process-status! proc 'run)
            (%set-process-contact!
             proc (list ':server #f
                        ':family (if (vector? remote) 'ipv4 'local)
                        ':remote remote
                        ':local (%sock-address->contact sock)))
            (%update-process-mark! proc)
            (set! %process-alist
                  (cons (cons (process-name proc) proc) %process-alist))
            (ensure-process-poll!)
            proc))))

    (define (%format-network-address address)
      ;; The body of the DEFUN below, shared with the accepted
      ;; connection's name.
      (cond ((string? address) address)
            ((vector? address)
             (let ((ip (vector-ref address 0))
                   (port (and (> (vector-length address) 1)
                              (vector-ref address 1))))
               (string-append (inet-ntop AF_INET ip)
                              (if port
                                  (string-append ":" (number->string port))
                                  ""))))
            (else #f)))

    (define (format-network-address address . rest)
      ;; GNU Emacs's `format-network-address' (`process.c:3298'):
      ;; "Convert network ADDRESS from internal format to a string...
      ;; If optional argument OMIT-PORT is non-nil, don't include a port
      ;; number in the string; in this case, make a "%d.%d.%d.%d"
      ;; formatted string."
      (let ((omit (%arg rest 0)))
        (if (and omit (vector? address))
            (inet-ntop AF_INET (vector-ref address 0))
            (%format-network-address address))))

    ;;----------------------------------------------------------------
    ;; Spawning: `posix_spawn' for a pipe, `forkpty' for a pty.
    ;;----------------------------------------------------------------
    ;;
    ;; **Guile's `primitive-fork' is not usable here.** Installing a
    ;; Scheme `sigaction' handler starts Guile's signal-handling
    ;; thread, and `scm_fork' then aborts the process (measured: a
    ;; SIGABRT inside `scm_fork' from `pthread_once'; two processes,
    ;; parent and child, core-dumped).  Emacs itself prefers
    ;; `posix_spawn' and only forks for a pty; here `posix_spawn' does
    ;; the pipe case and libc's `forkpty' the pty case - both are C
    ;; forks that never enter Guile's fork wrapper, and the child runs
    ;; exactly one or two primitives before `execv'.

    (define %c-posix-spawn
      (%c-func int "posix_spawn"
               (list '* '* '* '* '* '*)))
    (define %c-fa-init
      (%c-func int "posix_spawn_file_actions_init" (list '*)))
    (define %c-fa-destroy
      (%c-func int "posix_spawn_file_actions_destroy" (list '*)))
    (define %c-fa-adddup2
      (%c-func int "posix_spawn_file_actions_adddup2" (list '* int int)))
    (define %c-fa-addclose
      (%c-func int "posix_spawn_file_actions_addclose" (list '* int)))
    (define %c-fa-addchdir
      (let ((f (dynamic-func "posix_spawn_file_actions_addchdir_np" %libc)))
        (and f (pointer->procedure int f (list '* '*)))))
    (define %c-forkpty
      (%c-func int "forkpty" (list '* '* '* '*)))
    (define %c-execve (%c-func int "execve" (list '* '* '*)))
    (define %c-chdir-guard (%c-func int "chdir" (list '*)))

    (define (%file-actions)
      ;; A zeroed `posix_spawn_file_actions_t'.  glibc's struct is
      ;; `{int allocated; int used; void *actions; int pad[16];}' - 80
      ;; bytes; 128 is enough and stays 8-byte aligned, which
      ;; `make-c-struct' guarantees.
      (let ((fa (make-c-struct (make-list 32 int) (make-list 32 0))))
        (%c-fa-init fa)
        fa))

    (define (%string-array strings)
      ;; STRINGS as a NULL-terminated `char *[]'.  Answers
      ;; `(ARRAY POINTERS STRINGS)'.  **The original strings must be
      ;; kept alive**: `string->pointer' answers GC-managed memory, and
      ;; a `char *[]' of dangling pointers makes the child read freed
      ;; bytes - measured as an environment entry truncated to its
      ;; first two characters after a collection between the call and
      ;; the spawn.
      (let* ((ptrs (map string->pointer strings))
             (arr (make-c-struct (append (make-list (length ptrs) '*) (list '*))
                                 (append ptrs (list %null-pointer)))))
        (list arr ptrs strings)))

    (define (%free-string-array! pair)
      ;; Nothing to free: `string->pointer' hands back GC-managed
      ;; memory, and `free' on it corrupts the heap - measured, "free():
      ;; invalid size" and a core dump after about a hundred spawns.
      ;; The array is GC memory too, and everything becomes collectable
      ;; as soon as the spawn returns.
      #t)

    (define (%spawn-error what code)
      (error "%s: %s" what (%strerror code)))

    (define (%strerror code)
      (let ((p ((%c-func '* "strerror" (list int)) code)))
        (if (and p (not (null-pointer? p))) (pointer->string p) "?")))

    (define (%ptsname master)
      (let ((p (%c-ptsname master)))
        (and p (not (null-pointer? p)) (pointer->string p))))

    (define (%install-process-running! process pid inchannel outchannel)
      ;; The C's "Record this as an active process, with its channels."
      (%set-process-pid! process pid)
      (%set-process-alive! process #t)
      (%set-process-infd! process inchannel)
      (%set-process-outfd! process outchannel)
      (%set-process-status! process 'run))

    (define %c-tcgetattr (%c-func int "tcgetattr" (list int '*)))
    (define %c-tcsetattr (%c-func int "tcsetattr" (list int int '*)))

    (define (%child-setup-tty fd)
      ;; `child_setup_tty' (`sysdep.c:528'): output postprocessing on,
      ;; NL-to-CR-NL mapping off, no output delays, echo off, signals
      ;; on, eight bits. Without it a pty child's every newline arrives
      ;; as CR LF, which a Magit process filter reads as a carriage
      ;; return at the end of each line. glibc's struct termios is four
      ;; `tcflag_t' followed by 44 bytes of line discipline and speeds;
      ;; the whole 60 bytes are 15 ints, so the opaque tail is carried
      ;; through untouched.
      (let* ((types (make-list 15 int))
             (s (make-c-struct types (make-list 15 0))))
        (when (= (%c-tcgetattr fd s) 0)
          (let* ((v (parse-c-struct s types))
                 (oflag (logand (logior (list-ref v 1) 1)   ; OPOST
                                (lognot (logior 4 2 #x100 #x600 #x1800
                                                #x8000 #x4000 #x10000))))
                 (lflag (logior (logand (list-ref v 3) (lognot 8)) 1))
                 (cflag (logior (logand (list-ref v 2) (lognot #x30)) #x30)))
            (list-set! v 1 oflag)
            (list-set! v 2 cflag)
            (list-set! v 3 lflag)
            (%c-tcsetattr fd 0 (make-c-struct types v))))))

    (define (%spawn-pty! path cwd argv envp . rest)
      ;; `forkpty(3)': openpty, fork and `login_tty' in C - the pty
      ;; branch of `emacs_spawn' (setsid, TIOCSCTTY and the three
      ;; descriptors), none of it in Scheme.  Answers the master fd in
      ;; the parent; the child either execs the program or exits 127.
      ;; Optional STDERR-FD is the write end of a stderr pipe process;
      ;; in the child it becomes descriptor 2 (`create_pty' and
      ;; `create_process' both `dup2' the stderr process's descriptors,
      ;; `process.c:2277').
      (let* ((stderr-fd (and (pair? rest) (car rest)))
             (fd (if (and stderr-fd (>= stderr-fd 0)) stderr-fd -1))
             (m (make-c-struct (list int) (list 0)))
             (pid (%c-forkpty m %null-pointer %null-pointer %null-pointer)))
        (cond
         ((= pid 0)
          (when cwd (%c-chdir-guard (string->pointer cwd)))
          (%child-setup-tty 1)
          (when (>= fd 0)
            (%c-dup2 fd 2)
            (when (> fd 2) (close-fdes fd)))
          ;; **`execve`, not `execv`**: `execv` takes two arguments and
          ;; leaves the child the parent's environment, which silently
          ;; ignored every entry `process-environment` held - measured as
          ;; a child's new variable being unset.
          (%c-execve (string->pointer path) (car argv) (car envp))
          (primitive-exit 127))
         ((< pid 0)
          (error "Opening pty failed"))
         (else
          (let ((master (car (parse-c-struct m (list int)))))
            (fcntl master F_SETFL
                   (logior (fcntl master F_GETFL) O_NONBLOCK))
            ;; **Host race fix (DEPARTURES.md, 2026-12-23 seventh pass).**
            ;; `forkpty` returns to the parent before the child has run
            ;; `%child-setup-tty`, so data sent immediately (as a test or
            ;; Magit can) is echoed by the line discipline's default
            ;; ECHO and then again by the child: `dumb\r\ndumb\n`.
            ;; Emacs closes this with its exec-monitor pipe
            ;; (`process.c:2369`); applying the same termios to the
            ;; master here before returning is the C's DONT_REOPEN_PTY
            ;; location (`process.c:2406`) and gives the parent the
            ;; configured pty before it can write.
            (%child-setup-tty master)
            (cons pid master))))))

    (define (%spawn-pipe! path cwd argv envp . rest)
      ;; `posix_spawn' with the C's pipe descriptors as file actions -
      ;; Emacs's preferred mechanism for a subprocess, and the one that
      ;; never enters Guile's fork wrapper.  Answers (PID . (IN .
      ;; OUT)) with the parent's two ends.  Optional STDERR-FD becomes
      ;; descriptor 2 in the child (`process.c:2277`).
      (let* ((stderr-fd (and (pair? rest) (car rest)))
             (fd (if (and stderr-fd (>= stderr-fd 0)) stderr-fd -1))
             (stdin-pipe (%make-pipe))
             (stdout-pipe (%make-pipe))
             (forkin (car stdin-pipe))
             (outchannel (cdr stdin-pipe))
             (inchannel (car stdout-pipe))
             (forkout (cdr stdout-pipe))
             (fa (%file-actions))
             (pid (make-c-struct (list int) (list 0)))
             (rc 0))
        (fcntl inchannel F_SETFL
               (logior (fcntl inchannel F_GETFL) O_NONBLOCK))
        (fcntl outchannel F_SETFL
               (logior (fcntl outchannel F_GETFL) O_NONBLOCK))
        (%c-fa-adddup2 fa forkin 0)
        (%c-fa-adddup2 fa forkout 1)
        (if (>= fd 0)
            (begin
              (%c-fa-adddup2 fa fd 2)
              (%c-fa-addclose fa fd))
            (%c-fa-adddup2 fa forkout 2))
        (%c-fa-addclose fa forkin)
        (%c-fa-addclose fa forkout)
        (%c-fa-addclose fa outchannel)
        (%c-fa-addclose fa inchannel)
        (when (and %c-fa-addchdir cwd)
          (%c-fa-addchdir fa (string->pointer cwd)))
        (set! rc (%c-posix-spawn pid (string->pointer path) fa %null-pointer
                                 (car argv) (car envp)))
        (%c-fa-destroy fa)
        (close-fdes forkin)
        (close-fdes forkout)
        (if (zero? rc)
            (cons (car (parse-c-struct pid (list int)))
                  (cons inchannel outchannel))
            (begin
              (close-fdes inchannel)
              (close-fdes outchannel)
              (%spawn-error "Searching for program" rc)))))

    (define (%create-process! process program args . rest)
      ;; `create_process' (`process.c:2206') on `emacs_spawn''s two
      ;; mechanisms: `forkpty' for a pty, `posix_spawn' for a pipe.
      (when (not program)
        (error "make-process: no :command"))
      (let* ((stderr-fd (and (pair? rest) (car rest)))
             (pty-in (%process-pty-in process))
             (pty-out (%process-pty-out process))
             ;; A mixed `:connection-type' (one direction pty, the
             ;; other pipe, as `eshell-in-pipeline-p''s `first'/`last'
             ;; cons asks for) is Emacs's openpty-plus-pipe spawn;
             ;; this tree's spawn is one or the other, so a mixed
             ;; request runs as a pipe.  Named departure.
             (pty (and pty-in pty-out #t))
             (path (%locate-program program))
             ;; Emacs's `get_current_directory` expands `~` and
             ;; appends a slash (`callproc.c:158`).
             (cwd (expand-file-name
                   (or (buffer-local-value (current-buffer)
                                           'default-directory #f)
                       (getcwd))))
             (argv (%string-array (cons path args)))
             (envp (%string-array (%child-environment cwd))))
        (%install-child-signal!)
        (cond
         (pty
          (let ((r (if (and stderr-fd (>= stderr-fd 0))
                       (%spawn-pty! path cwd argv envp stderr-fd)
                       (%spawn-pty! path cwd argv envp))))
            (%free-string-array! argv)
            (%free-string-array! envp)
            (%set-process-tty-name! process (%ptsname (cdr r)))
            (%install-process-running! process (car r) (cdr r) (cdr r))
            (ensure-process-poll!)))
         (else
          (let ((r (if (and stderr-fd (>= stderr-fd 0))
                       (%spawn-pipe! path cwd argv envp stderr-fd)
                       (%spawn-pipe! path cwd argv envp))))
            (%free-string-array! argv)
            (%free-string-array! envp)
            (%install-process-running! process (car r)
                                       (cadr r) (cddr r))
            (ensure-process-poll!))))))

    (define (start-process name buffer program . args)
      ;; GNU Emacs's `start-process' (`subr.el`): `make-process' with a
      ;; command list.
      (make-process ':name name ':buffer buffer ':command (cons program args)))

    (define (start-process-shell-command name buffer command)
      ;; GNU Emacs's `start-process-shell-command' (`process.c`).
      (make-process ':name name ':buffer buffer
                    ':command (list shell-file-name shell-command-switch command)
                    ':connection-type 'pipe))

    (define (start-file-process name buffer program . program-args)
      ;; GNU Emacs's `start-file-process` (`simple.el:5293'): "Start a
      ;; program in a subprocess. Return the process object for it.
      ;; Similar to `start-process', but may invoke a file name handler
      ;; based on `default-directory'."
      ;;
      ;; **A placement departure**: Emacs has it in `simple.el`, and
      ;; `simple.scm` is above this library (it imports `keyboard`,
      ;; which imports `process` for `timer-check!`), so a definition
      ;; there would close the cycle - the `%kill-buffer` rule.  The
      ;; handler on `default-directory` gets the first look, as Emacs's
      ;; `(if fh (apply fh ...) (apply #'start-process ...))` does.
      ;;--------------------------------------------------------------
      (let ((fh (find-file-name-handler (default-directory)
                                        'start-file-process)))
        (if fh
            (apply fh 'start-file-process name buffer program program-args)
            (apply start-process name buffer program program-args))))

    (define (process-file program . rest)
      ;; GNU Emacs's `process-file` (`simple.el:5235` in Emacs 32):
      ;; "Similar to `call-process', but may invoke a file name handler
      ;; based on `default-directory'."
      ;;
      ;; **A placement departure**, as for `start-file-process` below:
      ;; Emacs 32 has it in `simple.el`, which is above this library
      ;; here.  The handler arm is ported; in the local arm the
      ;; `file-local-copy` of INFILE and the temporary stderr file are
      ;; not carried (`files.scm` is above this library; the
      ;; `(BUFFER STDERR-FILE)` pair's temporary file is managed by
      ;; `call-process` itself, which already takes that form).
      ;;--------------------------------------------------------------
      (let* ((infile (if (pair? rest) (car rest) #f))
             (buffer (if (and (pair? rest) (pair? (cdr rest)))
                         (cadr rest) #f))
             (display (if (and (pair? rest) (pair? (cdr rest))
                               (pair? (cddr rest)))
                          (caddr rest) #f))
             (args (if (and (pair? rest) (pair? (cdr rest))
                            (pair? (cddr rest)))
                       (cdddr rest)
                       '())))
        (let ((fh (find-file-name-handler (default-directory) 'process-file)))
          (if fh
              (apply fh 'process-file program infile buffer display args)
              (apply call-process program infile buffer display args)))))

    (define (process-file-shell-command command . args)
      ;; GNU Emacs's `process-file-shell-command' (`subr.el:5104`).
      ;;
      ;; **A placement departure**, as for `process-file` above: Emacs
      ;; has it in `subr.el`, which is below this library here, and it
      ;; calls `process-file` (which consults the handler on
      ;; `default-directory`).  Emacs's `with-connection-local-variables`
      ;; arm is not carried, so the shell name is the plain
      ;; `shell-file-name`.
      (let* ((infile (if (pair? args) (car args) #f))
             (buffer (if (and (pair? args) (pair? (cdr args)))
                         (cadr args) #f))
             (display (if (and (pair? args) (pair? (cdr args))
                               (pair? (cddr args)))
                          (caddr args) #f))
             (more (if (and (pair? args) (pair? (cdr args))
                            (pair? (cddr args)))
                       (cdddr args) '())))
        (process-file shell-file-name infile buffer display shell-command-switch
                      (mapconcat identity (cons command more) " "))))

    (define (start-file-process-shell-command name buffer command)
      ;; GNU Emacs's `start-file-process-shell-command' (`subr.el:5063'):
      ;; "Similar to `start-process-shell-command', but calls
      ;; `start-file-process'."
      ;;
      ;; **A placement departure**, as for `start-file-process` above:
      ;; Emacs has it in `subr.el`, which is below this library here.
      ;; Emacs's `with-connection-local-variables` arm is not carried.
      ;;--------------------------------------------------------------
      (start-file-process name buffer shell-file-name shell-command-switch
                          command))

    ;;----------------------------------------------------------------
    ;; The accessors with a body.
    ;;----------------------------------------------------------------

    (define (set-process-buffer process buffer)
      ;; `process.c:1339'.
      (if (not (eq? (%process-buffer process) buffer))
          (begin
            (%set-process-buffer! process buffer)
            (%update-process-mark! process)))
      buffer)

    (define (set-process-filter process filter)
      ;; `process.c:1405'.  t means stop reading the process's output.
      (%set-process-filter! process (or filter internal-default-process-filter))
      (process-filter process))

    (define (set-process-sentinel process sentinel)
      ;; `process.c:1464'.
      (%set-process-sentinel! process
                              (or sentinel internal-default-process-sentinel))
      (process-sentinel process))

    (define (process-coding-system process)
      ;; `process.c:8085'.
      (cons (%process-decode-coding process) (%process-encode-coding process)))

    (define (set-process-coding-system process decoding encoding)
      ;; `process.c:8058'.
      (%set-process-decode-coding! process decoding)
      (%set-process-encode-coding! process encoding)
      #f)

    (define (get-buffer-process buffer)
      ;; `process.c:8455'.
      (let ((buffer (and buffer (get-buffer buffer))))
        (and buffer
             (let loop ((al %process-alist))
               (cond ((null? al) #f)
                     ((eq? (%process-buffer (cdar al)) buffer) (cdar al))
                     (else (loop (cdr al))))))))

    (define (%get-process-x name)
      ;; `get_process' (`process.c:1073'): the coercion the commands
      ;; with a PROCESS argument use.
      (cond
       ((string? name)
        (or (get-process name)
            (let ((buffer (get-buffer name)))
              (if buffer
                  (%get-process-x buffer)
                  (error "Process %s does not exist" name)))))
       ((not name) (%get-process-x (current-buffer)))
       ((bufferp name)
        (or (get-buffer-process name)
            (error "Buffer %s has no process"
                   (or (buffer-name name) "?"))))
       (else
        (when (not (process? name))
          (error "Wrong type argument: processp, %s" name))
        name)))

    ;;----------------------------------------------------------------
    ;; Output: `read_process_output' and the filters.
    ;;----------------------------------------------------------------

    (define (internal-default-process-filter process text)
      ;; `process.c:6686': "This inserts the process's output into its
      ;; buffer, if there is one.  Otherwise it discards the output."
      (let ((buffer (%process-buffer process)))
        (when (and buffer (buffer-live-p buffer))
          (save-current-buffer
           (lambda ()
             (set-buffer buffer)
             (let ((opoint (point))
                   (read-only (buffer-read-only? buffer))
                   (deactivate (buffer-local-value buffer 'deactivate-mark #f)))
               (set!buffer-read-only buffer #f)
               (let* ((marker (%process-mark process))
                      (before (if (marker-buffer marker)
                                  (begin (goto-char (marker-position marker))
                                         (point))
                                  (goto-char (point-max)))))
                 ;; `insert_from_string_before_markers': INHERIT false,
                 ;; BEFORE-MARKERS true.
                 (insert-from-string text #f #t)
                 (set-marker (%process-mark process) (point) buffer)
                 (goto-char (if (>= opoint before)
                                (+ opoint (- (point) before))
                                opoint)))
               (set!buffer-read-only buffer read-only)
               ;; "Handling the process output should not deactivate
               ;; the mark" (`read_process_output').
               (set-buffer-local-value! buffer 'deactivate-mark deactivate)))))
      #f))

    (define (internal-default-process-sentinel process msg)
      ;; `process.c:8007': the "\nProcess NAME MESSAGE" line in the
      ;; process's buffer.
      (let ((buffer (%process-buffer process)))
        (when (and buffer (buffer-live-p buffer)
                   (not (eq? (%process-status process) 'run)))
          (save-current-buffer
           (lambda ()
             (set-buffer buffer)
             (let ((opoint (point))
                   (read-only (buffer-read-only? buffer))
                   (deactivate (buffer-local-value buffer 'deactivate-mark #f)))
               (set!buffer-read-only buffer #f)
               (let* ((marker (%process-mark process))
                      (before (if (marker-buffer marker)
                                  (begin (goto-char (marker-position marker))
                                         (point))
                                  (goto-char (point-max)))))
                 (insert (concat "\nProcess " (process-name process) " " msg))
                 (set-marker (%process-mark process) (point) buffer)
                 (goto-char (if (>= opoint before)
                                (+ opoint (- (point) before))
                                opoint)))
               (set!buffer-read-only buffer read-only)
               (set-buffer-local-value! buffer 'deactivate-mark deactivate)))))
      #f))

    (define (%points->text points)
      ;; Decoded code points as a Scheme string.  A byte character
      ;; (`#x3FFF00 + byte') has no character to be - the standing
      ;; departure - so it becomes U+FFFD here; the buffer path is
      ;; lossless because `insert-from-string' takes the list itself.
      (list->string
       (map (lambda (cp) (if (> cp #x10FFFF) #\xfffd (code-point->char cp)))
            points)))

    (define (%read-process-output process)
      ;; `read_process_output' (`process.c:6279'): one read, disposed.
      (let ((fd (%process-infd process)))
        (if (< fd 0)
            -1
            (let ((n (%c-read fd (bytevector->pointer %read-buffer)
                              %read-process-output-max)))
              (cond
               ((< n 0) -1)              ; EAGAIN or EINTR: nothing now
               ((= n 0)
                ;; End of file.  For a network connection or a pipe
                ;; process the C marks it closed (status `(exit 0)') so
                ;; `status_notify' can run the sentinel; a subprocess
                ;; pipe's EOF is the child's exit.
                (if (memq (%process-kind process) '(network pipe))
                    (begin
                      (%set-process-raw-status! process 0)
                      (%set-process-alive! process #f)
                      (%set-process-tick! process (%tick!)))
                    #f)
                0)
               (else
                (let* ((bytes (bytevector-copy %read-buffer 0 n))
                       (points (decode-coding-bytes
                                bytes (%process-decode-coding process))))
                  (%set-process-nbytes-read!
                   process (+ (%process-nbytes-read process) n))
                  (%dispose-process-output process points)
                  n)))))))

    (define (%dispose-process-output process points)
      ;; `read_and_dispose_of_process_output' (`process.c:6559'): the
      ;; filter call, quit inhibited and errors wrapped.
      (let ((filter (%process-filter process)))
        (if (eq? filter 't)
            #f
            (let ((text (if (eq? filter internal-default-process-filter)
                            points
                            (%points->text points))))
              (parameterize ((*inhibit-quit* #t))
                (save-match-data
                 (%condition-case-report
                  "error in process filter: "
                  (lambda () (filter process text)))))))))

    (define (%condition-case-report prefix thunk)
      ;; `internal_condition_case_1' with `read_process_output_error_handler'
      ;; (`process.c:6248'): an error in a filter is reported and the
      ;; wait carries on.
      (guard (e (else
                 (message "%s%s" prefix
                          (if (error-object? e)
                              (error-message-string e)
                              (format "%s" e)))
                 #f))
        (thunk)))

    ;;----------------------------------------------------------------
    ;; Status changes: `status_notify' and the sentinels.
    ;;----------------------------------------------------------------

    (define (%status-notify deleting-process wait-process)
      ;; `status_notify' (`process.c:7917').  Returns how many bytes
      ;; were read (-1 for none).
      (let ((got -1))
        (set! %status-changed #f)
        (for-each
         (lambda (cell)
           (let ((p (cdr cell)))
             (when (not (= (%process-tick p) (%process-update-tick p)))
               (set! %status-changed #t)
               (%set-process-update-tick! p (%process-tick p))
               ;; "If process is still active, read any output that
               ;; remains."
               (let drain ()
                 ;; **The gate is the descriptor, not ALIVE.**  The C's
                 ;; `status_notify' reads "any output that remains"
                 ;; from a process whose status has *changed* - which
                 ;; is exactly the process that has just died - and
                 ;; gating on ALIVE dropped the last chunk whenever the
                 ;; child exited with output still in the pipe
                 ;; (measured: a flaky empty buffer in the suite).
                 (when (and (>= (%process-infd p) 0)
                            (not (eq? (%process-filter p) 't))
                            (not (eq? p deleting-process)))
                   (let ((n (%read-process-output p)))
                     (set! got (max got n))
                     (when (> n 0) (drain)))))
               (%update-status! p)
               (let ((msg (%status-message p)))
                 (let ((symbol (car (%decode-status (%process-status p)))))
                   (when (memq symbol '(signal exit closed))
                     (if (*delete-exited-processes*)
                         (%remove-process! p)
                         (%deactivate-process! p))))
                 (%set-process-update-tick! p (%process-tick p))
                 (%exec-sentinel p msg)))))
         %process-alist)
        got))

    (define (%exec-sentinel process reason)
      ;; `exec_sentinel' (`process.c:7844').
      (let ((sentinel (%process-sentinel process)))
        (parameterize ((*inhibit-quit* #t))
          (save-match-data
           (%condition-case-report
            "error in process sentinel: "
            (lambda () (sentinel process reason)))))))

    (define (%remove-process! process)
      ;; `remove_process' (`process.c:1023').
      (set! %process-alist
            (let loop ((al %process-alist) (acc '()))
              (cond ((null? al) (reverse acc))
                    ((eq? (cdar al) process) (loop (cdr al) acc))
                    (else (loop (cdr al) (cons (car al) acc))))))
      (%deactivate-process! process))

    (define (%deactivate-process! process)
      ;; `deactivate_process': close the descriptors.  A network
      ;; process's descriptor belongs to its Guile socket port, so the
      ;; port is closed and the raw descriptor is not closed twice.
      (if (and (eq? (%process-kind process) 'network)
               (%process-sock process))
          (begin
            (close-port (%process-sock process))
            (%set-process-sock! process #f)
            (%set-process-infd! process -1)
            (%set-process-outfd! process -1)))
      (when (>= (%process-infd process) 0)
        (close-fdes (%process-infd process)))
      (when (and (>= (%process-outfd process) 0)
                 (not (= (%process-outfd process) (%process-infd process))))
        (close-fdes (%process-outfd process)))
      (%set-process-infd! process -1)
      (%set-process-outfd! process -1))

    ;;----------------------------------------------------------------
    ;; Sending: `send_process' and the DEFUNs over it.
    ;;----------------------------------------------------------------

    (define (%string->u32vector string)
      (list->u32vector (map char->integer (string->list string))))

    (define (%send-text process text)
      ;; TEXT is a Scheme string; it goes out in the process's encoding.
      (%send-process process
                     (encode-coding-string (%string->u32vector text)
                                           (%process-encode-coding process))))

    (define (process-send-string process string)
      ;; `process.c:7032'.
      (%send-text (%get-process-x process) string)
      #f)

    (define (process-send-region process start end)
      ;; `process.c:6996'.
      (%send-text (%get-process-x process) (buffer-substring start end))
      #f)

    (define (%send-process process bytes)
      ;; `send_process' (`process.c:6767'): the write loop, with the
      ;; C's EAGAIN wait.
      (let ((outfd (%process-outfd process)))
        (when (< outfd 0)
          (error "Output file descriptor of %s is closed"
                 (process-name process)))
        (let ((len (bytevector-length bytes)))
          (let loop ((start 0))
            (when (< start len)
              (let ((n (%c-write outfd (bytevector->pointer bytes start)
                                 (- len start))))
                (cond
                 ((> n 0) (loop (+ start n)))
                 ((= n 0) (loop start))
                 (else
                  (let ((e (errno)))
                    (cond
                     ((= e EINTR) (loop start))
                     ((= e EAGAIN)
                      ;; The child's buffer is full: accept its output
                      ;; for a moment, then retry - the C's
                      ;; `wait_reading_process_output (0, 20ms, ...)'.
                      (process-service!)
                      (if (null? (car (select '() (list outfd) '() 0.02)))
                          (sleep 0)
                          #t)
                      (loop start))
                     ((= e EPIPE)
                      (if (eq? (%process-kind process) 'network)
                          (begin
                            (when (%process-sock process)
                              (close-port (%process-sock process))
                              (%set-process-sock! process #f))
                            (%set-process-infd! process -1))
                          (when (>= (%process-outfd process) 0)
                            (close-fdes (%process-outfd process))))
                      (%set-process-outfd! process -1)
                      (error "Process %s no longer connected to pipe; closed it"
                             (process-name process)))
                     (else
                      (error "Writing to process %s"
                             (process-name process)))))))))))))

    (define (process-send-eof . process-arg)
      ;; `process.c:7474' `(process-send-eof &optional PROCESS)': "^D on
      ;; a pty's input, or close the write end and give the slot
      ;; /dev/null." PROCESS nil means the current buffer's process, as
      ;; the C's `get_process` has it.
      (let* ((process (if (pair? process-arg) (car process-arg) #f))
             (process (or process (get-buffer-process (current-buffer))))
             (process (%get-process-x process)))
        (when (not (eq? (%process-status process) 'run))
          (error "Process %s not running: %s"
                 (process-name process) (%status-message process)))
        (if (eq? (%process-kind process) 'network)
            (begin
              (when (>= (%process-outfd process) 0)
                (shutdown (%process-outfd process) 1))
              #t)
        (if (%process-pty-in process)
            (%send-process process (bytevector 4))
            (begin
              (when (>= (%process-outfd process) 0)
                (close-fdes (%process-outfd process)))
              (%set-process-outfd! process (open-fdes "/dev/null" O_WRONLY 0)))))
        #f))

    (define %signal-names
      '((HUP . 1) (INT . 2) (QUIT . 3) (ILL . 4) (TRAP . 5) (ABRT . 6)
        (BUS . 7) (FPE . 8) (KILL . 9) (USR1 . 10) (SEGV . 11) (USR2 . 12)
        (PIPE . 13) (ALRM . 14) (TERM . 15) (STKFLT . 16) (CHLD . 17)
        (CONT . 18) (STOP . 19) (TSTP . 20) (TTIN . 21) (TTOU . 22)
        (URG . 23) (XCPU . 24) (XFSZ . 25) (VTALRM . 26) (PROF . 27)
        (WINCH . 28) (IO . 29) (PWR . 30) (SYS . 31)))

    (define (%signal-number sig)
      ;; Emacs's `signal-process` takes an integer, a symbol or a
      ;; string naming a signal (`process.c:7455`); Scheme's `kill` wants
      ;; the number.
      (cond ((integer? sig) sig)
            ((symbol? sig)
             (let* ((name (symbol->string sig))
                    (name (if (string-prefix? "SIG" name)
                              (substring name 3) name))
                    (cell (assoc name %signal-names)))
               (if cell (cdr cell) sig)))
            ((string? sig)
             (%signal-number (string->symbol sig)))
            (else sig)))

    (define *interrupt-process-functions* (make-parameter '()))
    (define *signal-process-functions* (make-parameter '()))
    ;; ^ GNU Emacs's `interrupt-process-functions` and
    ;;   `signal-process-functions` (`process.c:9003`, `:9010`).

    (define (internal-default-interrupt-process process current-group)
      "Default function to interrupt process PROCESS.
It shall be the last element in list `interrupt-process-functions`."
      ;; `process.c:7261'.
      (%process-send-signal process SIGINT current-group)
      process)

    (define (internal-default-signal-process process sigcode remote)
      "Default function to send PROCESS the signal with code SIGCODE.
It shall be the last element in list `signal-process-functions`."
      ;; `process.c:7398'.
      (let ((proc-or-pid
             (cond
              ((string? process)
               (or (get-process process)
                   (let ((n (string->number process)))
                     (and (integer? n) n))))
              ((number? process) process)
              (else (%get-process-x process)))))
        (if (not proc-or-pid)
            #f
            (let* ((pid
                    (if (number? proc-or-pid)
                        proc-or-pid
                        (let ((pid (%process-pid proc-or-pid)))
                          (if (and pid (> pid 0))
                              pid
                              (error "Cannot signal process ~a"
                                     (process-name proc-or-pid))))))
                   (signo
                    (cond
                     ((integer? sigcode) sigcode)
                     ((symbol? sigcode)
                      (let* ((name (symbol->string sigcode))
                             (upper (string-upcase name))
                             (abbr (if (string-prefix? "SIG" upper)
                                       (substring upper 3)
                                       upper))
                             (cell (assoc abbr %signal-names)))
                        (if cell
                            (cdr cell)
                            (error "Undefined signal name ~a" name))))
                     (else
                      (error "Wrong type argument: symbolp, ~s" sigcode)))))
              (guard (e (#t -1))
                (kill pid signo)
                0)))))

    (define (signal-process process sigcode . rest)
      "Send PROCESS the signal with code SIGCODE.
See `signal-process` in GNU Emacs for the full description."
      ;; `process.c:7447'.
      (let ((remote (if (pair? rest) (car rest) #f)))
        (run-hook-with-args-until-success
         *signal-process-functions* process sigcode remote)))

    (define (num-processors . query-arg)
      ;; GNU Emacs's `num-processors` (`process.c:8643'): "Return the
      ;; number of processors, a positive integer. Each usable thread
      ;; execution unit counts as a processor. By default, count the
      ;; number of available processors, overridable via the
      ;; OMP_NUM_THREADS environment variable. If optional argument
      ;; QUERY is `current', ignore OMP_NUM_THREADS. If QUERY is `all',
      ;; also count processors not available."
      ;;
      ;; **The count comes from /proc/cpuinfo**, which lists every
      ;; processor the kernel sees; the C's `NPROC_CURRENT` narrows to
      ;; the affinity mask, and Guile exposes no `getaffinity` on this
      ;; build, so `current` and `all` answer the same number here -
      ;; the named departure.
      ;;--------------------------------------------------------------
      (let ((query (if (pair? query-arg) (car query-arg) #f)))
        (if (not (eq? query 'current))
            (let ((env (getenv "OMP_NUM_THREADS")))
              (if (and env (string->number env) (> (string->number env) 0))
                  (string->number env)
                  (%num-processors-from-proc)))
            (%num-processors-from-proc))))

    (define (%num-processors-from-proc)
      (let ((port (open-input-file "/proc/cpuinfo"))
            (count 0))
        (let loop ()
          (let ((line (read-line port)))
            (if (eof-object? line)
                (begin (close-port port) (if (> count 0) count 1))
                (begin
                  (if (string-prefix? "processor" line)
                      (set! count (+ count 1)))
                  (loop)))))))

    (define (process-query-on-exit-flag process)
      ;; GNU Emacs's `process-query-on-exit-flag` (`process.c:1604'):
      ;; "Return the current value of query-on-exit flag for PROCESS."
      ;;--------------------------------------------------------------
      (not (%process-kill-without-query process)))

    (define (set-process-query-on-exit-flag process flag)
      ;; GNU Emacs's `set-process-query-on-exit-flag` (`process.c:1590'):
      ;; "Specify if query is needed for PROCESS when Emacs is exited. If
      ;; the second argument FLAG is non-nil, Emacs will query the user
      ;; before exiting or killing a buffer if PROCESS is running. This
      ;; function returns FLAG." The stored field is the negation, as
      ;; the C's `kill_without_query = NILP (flag)' is.
      ;;--------------------------------------------------------------
      (%set-process-kill-without-query! process (not flag))
      flag)

    ;;----------------------------------------------------------------
    ;; The signal commands: `process.c:7126' `process_send_signal',
    ;; and the five DEFUNs at `:7273'-`:7360'.
    ;;----------------------------------------------------------------

    (define (%process-send-signal process signo current-group)
      ;; `process_send_signal`: PROCESS may be a process, a buffer or
      ;; the name of either, and nil is the current buffer's process.
      ;; The signal goes to the process's own group, or - with
      ;; CURRENT-GROUP set and a pty - to the terminal's current group,
      ;; which is how `C-c C-c' interrupts the subjob the shell is
      ;; running rather than the shell.
      ;;
      ;; **Not carried**: the `SIGNALS_VIA_CHARACTERS' arm, which writes
      ;; the terminal's VINTR/VQUIT/VSUSP byte instead of calling
      ;; `kill' (it needs `tcgetattr', and the tree has one terminal).
      ;; The `kill' path below is the C's own fallback for the same
      ;; signals and reaches the same group.
      ;;--------------------------------------------------------------
      (let ((proc (cond ((process? process) process)
                        ((bufferp process) (get-buffer-process process))
                        ((string? process)
                         (or (get-process process)
                             (and (get-buffer process)
                                  (get-buffer-process (get-buffer process)))))
                        ((not process) (get-buffer-process (current-buffer)))
                        (else #f))))
        (unless proc
          (error "Process %s does not exist" process))
        (unless (eq? (%process-type proc) 'real)
          (error "Process ~a is not a subprocess" (process-name proc)))
        (when (< (%process-infd proc) 0)
          (error "Process ~a is not active" (process-name proc)))
        (let* ((group (and current-group (%process-pty-in proc) #t))
               (pid (%process-pid proc)))
          (kill (if group (- pid) pid) signo))
        process))

    (define (interrupt-process . args)
      ;; GNU Emacs's `interrupt-process` (`process.c:7273'): "Interrupt
      ;; process PROCESS. PROCESS may be a process, a buffer, or the
      ;; name of a process or buffer. No arg or nil means current
      ;; buffer's process. Second arg CURRENT-GROUP non-nil means send
      ;; signal to the current process-group of the process's
      ;; controlling terminal rather than to the process's own process
      ;; group. If the process is a shell, this means interrupt current
      ;; subjob rather than the shell."
      ;;--------------------------------------------------------------
      (let ((process (if (pair? args) (car args) #f))
            (current-group (if (and (pair? args) (pair? (cdr args)))
                               (cadr args)
                               #f)))
        (run-hook-with-args-until-success
         *interrupt-process-functions* process current-group)))

    (define (kill-process . args)
      ;; GNU Emacs's `kill-process` (`process.c:7294'): "Kill process
      ;; PROCESS. May be process or name of one. See function
      ;; `interrupt-process' for more details on usage."
      ;;--------------------------------------------------------------
      (%process-send-signal (if (pair? args) (car args) #f)
                            SIGKILL
                            (if (and (pair? args) (pair? (cdr args)))
                                (cadr args) #f)))

    (define (quit-process . args)
      ;; GNU Emacs's `quit-process` (`process.c:7304'): "Send QUIT
      ;; signal to process PROCESS. May be process or name of one. See
      ;; function `interrupt-process' for more details on usage."
      ;;--------------------------------------------------------------
      (%process-send-signal (if (pair? args) (car args) #f)
                            SIGQUIT
                            (if (and (pair? args) (pair? (cdr args)))
                                (cadr args) #f)))

    (define (stop-process . args)
      ;; GNU Emacs's `stop-process` (`process.c:7313'): "Stop process
      ;; PROCESS. May be process or name of one. See function
      ;; `interrupt-process' for more details on usage."
      ;;
      ;; The C's network/serial/pipe "inhibit incoming traffic" arm has
      ;; nothing to do here: a pipe process's traffic is `select'ed,
      ;; and STATUS `stop' already makes `%read-process-output' leave
      ;; it alone.
      ;;--------------------------------------------------------------
      (%process-send-signal (if (pair? args) (car args) #f)
                            SIGTSTP
                            (if (and (pair? args) (pair? (cdr args)))
                                (cadr args) #f)))

    (define (continue-process . args)
      ;; GNU Emacs's `continue-process` (`process.c:7340'): "Continue
      ;; process PROCESS. May be process or name of one. See function
      ;; `interrupt-process' for more details on usage."
      ;;--------------------------------------------------------------
      (%process-send-signal (if (pair? args) (car args) #f)
                            SIGCONT
                            (if (and (pair? args) (pair? (cdr args)))
                                (cadr args) #f)))

    (*interrupt-process-functions* (list internal-default-interrupt-process))
    (*signal-process-functions* (list internal-default-signal-process))
    (register-hook! 'interrupt-process-functions
                    (lambda (symbol) (*interrupt-process-functions*))
                    (lambda (symbol value) (*interrupt-process-functions* value))
                    *interrupt-process-functions*)
    (register-hook! 'signal-process-functions
                    (lambda (symbol) (*signal-process-functions*))
                    (lambda (symbol value) (*signal-process-functions* value))
                    *signal-process-functions*)


    ;;----------------------------------------------------------------
    ;; `delete-process'.
    ;;----------------------------------------------------------------

    (define-command (delete-process process)
      "Delete PROCESS: kill it and forget about it immediately.
PROCESS may be a process, a buffer, the name of a process or buffer, or
nil, indicating the current buffer's process.

Interactively, it will kill the current buffer's process."
      (interactive (list 'message))
      (let ((mess (eq? process 'message))
            (p #f))
        (when mess (set! process #f))
        (set! p (%get-process-x process))
        (if (eq? (%process-kind p) 'network)
            ;; The C's NETCONN1_P arm (`process.c:1165'): status
            ;; `(exit 0)', notify (which runs the sentinel with
            ;; "deleted"), then forget it.
            (begin
              (when (%process-sock p)
                (close-port (%process-sock p))
                (%set-process-sock! p #f))
              (%set-process-infd! p -1)
              (%set-process-outfd! p -1)
              (%set-process-alive! p #f)
              (%set-process-status! p (list 'exit 0))
              (%set-process-tick! p (%tick!))
              (%status-notify p #f)
              (%remove-process! p)
              (when mess (message "Deleted process"))
              #f)
            (begin
              (let ((pid (%process-pid p)))
                (when (and pid (> pid 0) (%process-alive p))
                  (kill pid SIGKILL)
                  ;; Emacs records the pid and lets the SIGCHLD handler
                  ;; reap it; reaping here is what leaves no zombie.
                  (let ((r (waitpid pid 0)))
                    (when (not (zero? (car r)))
                      (%set-process-raw-status! p (cdr r))
                      (%set-process-alive! p #f)))))
              (%set-process-status! p (list 'signal SIGKILL #f))
              (%set-process-tick! p (%tick!))
              (%status-notify p #f)
              (%remove-process! p)
              (when mess (message "Deleted process"))
              #f))))

    ;;----------------------------------------------------------------
    ;; The wait: `wait_reading_process_output' and
    ;; `accept-process-output'.
    ;;----------------------------------------------------------------

    (define (wait-reading-process-output time-limit nsecs read-kbd
                                         wait-process just-wait-proc)
      ;; `wait_reading_process_output' (`process.c:5373'), the part a
      ;; subprocess-only tree needs.  Answers the bytes read from
      ;; WAIT-PROCESS (or from any process when it is #f), -1 for none.
      ;;
      ;; TIME-LIMIT and NSECS follow the C: negative means "gobble what
      ;; is ready and return"; both zero means wait for ever; a
      ;; positive total is a deadline.  READ-KBD is 0 here (the caller
      ;; owns the keyboard), so timers run and a pending quit is
      ;; raised only by the callers that ask for it.
      ;;--------------------------------------------------------------
      (let* ((waiting (cond ((or (< time-limit 0) (< nsecs 0)) 'minimum)
                            ((or (> time-limit 0) (> nsecs 0)) 'timeout)
                            (else 'forever)))
             (deadline (and (eq? waiting 'timeout)
                            (+ (current-second) time-limit (/ nsecs 1e9)))))
        (let loop ((got -1))
          (when (>= read-kbd 0) (maybe-quit))
          (%reap-children!)
          (set! got (max got (%status-notify #f wait-process)))
          (let ((status (and wait-process (%process-status wait-process))))
            (cond
             ;; "Don't wait for output from a non-running process.  Just
             ;; read whatever data has already been received."
             ((and wait-process
                   (not (%process-server wait-process))
                   (not (memq status '(run stop))))
              (let drain ((total 0))
                (let ((n (%read-process-output wait-process)))
                  (if (> n 0) (drain (+ total n)) (+ (max got 0) total)))))
             ((eq? waiting 'minimum)
              ;; The C still makes ONE zero-timeout pass over the
              ;; descriptors here; returning without selecting dropped
              ;; output that was already waiting (and a listening
              ;; socket's pending connection).
              ;;
              ;; `wait_reading_process_output` runs `timer_check` in
              ;; every pass when JUST-WAIT-PROC is not negative -
              ;; including this minimum pass (`process.c:5516') - which
              ;; is what lets a `with-timeout` or `run-at-time` timer
              ;; fire while a caller polls with a zero timeout
              ;; (`tramp-accept-process-output` does).
              (when (>= (if (number? just-wait-proc) just-wait-proc 0) 0)
                (timer-check!))
              (let* ((fds (if (and wait-process just-wait-proc)
                              (if (>= (%process-infd wait-process) 0)
                                  (list (%process-infd wait-process))
                                  '())
                              (process-wait-descriptors)))
                     (ready (if (null? fds)
                                '()
                                (car (select fds '() '() 0)))))
                (for-each
                 (lambda (fd)
                   (let ((p (%process-by-fd fd)))
                     (when p
                       (let ((n (%service-fd! p)))
                         (when (and (> n 0)
                                    (or (not wait-process)
                                        (eq? p wait-process)))
                           (set! got (max got (+ (max got 0) n))))))))
                 ready)
                (%reap-children!)
                (max got 0)))
             (else
              (let* ((timer-delay (timer-next-delay))
                     (remaining (and deadline (- deadline (current-second))))
                     (timeout (cond ((eq? waiting 'timeout) (max 0 remaining))
                                    (timer-delay (max 0 timer-delay))
                                    (else #f)))
                     (fds (if (and wait-process just-wait-proc)
                              (if (>= (%process-infd wait-process) 0)
                                  (list (%process-infd wait-process))
                                  '())
                              (process-wait-descriptors)))
                     (ready (if (null? fds)
                                (begin (when timeout (wait-sleep timeout)) '())
                                (car (select fds '() '() timeout)))))
                (when (null? ready)
                  ;; A signal (SIGCHLD), a timer, or the deadline.
                  (%reap-children!)
                  (set! got (max got (%status-notify #f wait-process)))
                  (timer-check!))
                (for-each
                 (lambda (fd)
                   (let ((p (%process-by-fd fd)))
                     (when p
                       (let ((n (%service-fd! p)))
                         (when (and (> n 0)
                                    (or (not wait-process)
                                        (eq? p wait-process)))
                           (set! got (max got (+ (max got 0) n))))))))
                 ready)
                (%reap-children!)
                (set! got (max got (%status-notify #f wait-process)))
                (let ((status (and wait-process
                                   (%process-status wait-process))))
                  (cond
                   ;; The process waited for has exited and been
                   ;; drained, or has produced output.
                   ((and wait-process
                         (not (%process-server wait-process))
                         (not (memq status '(run stop)))
                         (not (memq (%process-infd wait-process) ready)))
                    (max got 0))
                   ((and wait-process
                         (> (max got 0) 0))
                    (max got 0))
                   ((and deadline (>= (current-second) deadline))
                    (max got 0))
                   ((and (not ready) (eq? waiting 'timeout))
                    (max got 0))
                   (else (loop got)))))))))))

    (define (wait-sleep seconds)
      ;; `select' with a timeout and no descriptors: Guile allows the
      ;; empty set (measured), and unlike `sleep' a signal interrupts
      ;; it.
      (select '() '() '() (max 0 seconds)))

    (define (%arg args n)
      ;; The Nth of a rest argument list, #f when short.
      (let loop ((a args) (k n))
        (cond ((null? a) #f)
              ((= k 0) (car a))
              (else (loop (cdr a) (- k 1))))))

    (define (accept-process-output . args)
      ;; GNU Emacs's `accept-process-output' (`process.c:4909').
      (let* ((process (%arg args 0))
             (seconds (%arg args 1))
             (millisec (%arg args 2))
             (just-this-one (%arg args 3))
             (process (and process (%get-process-x process)))
             (just-this-one (if process just-this-one #f))
             (seconds (cond ((not millisec) seconds)
                            ((not seconds) (/ millisec 1000.0))
                            (else (+ seconds (/ millisec 1000.0)))))
             (time-limit (if (and (number? seconds) (> seconds 0)) seconds 0))
             (nsecs (cond ((not seconds) (if process 0 -1))
                          ((> seconds 0) 0)
                          (else -1))))
        (if (> (wait-reading-process-output
                time-limit nsecs 0 process
                (if just-this-one (if (number? just-this-one) -1 1) 0))
               0)
            #t
            #f)))

    ;; The mode line's `%s` construct (`xdisp.c:29824`) is this
    ;; library's: "no process" when the buffer has none, else
    ;; `symbol-name` of `process-status`.  `xdisp.scm` is below this
    ;; library, so it asks through the seam.
    (*mode-line-process-status-function*
     (lambda (buffer)
       (let ((proc (get-buffer-process buffer)))
         (if proc
             (symbol->string (process-status proc))
             "no process"))))

    ;;----------------------------------------------------------------
    ;; System processes - `process.c:8557' and `sysdep.c:3356'
    ;;----------------------------------------------------------------

    (define (%proc-read-file path)
      ;; The C's `emacs_open'/`emacs_read_quit' calls: the whole file,
      ;; or #f when it cannot be read.
      (guard (e (#t #f))
        (get-string-all (open-input-file path))))

    (define (%proc-hz)
      ;; `sysconf (_SC_CLK_TCK)' (`sysdep.c:3695'): the C uses the
      ;; system's jiffy rate rather than assuming 100.
      (let ((v ((%c-func long "sysconf" (list int)) 2)))
        (if (and (integer? v) (> v 0)) v 100)))

    (define (%jiffies-time ticks)
      ;; `put_jiffies' (`sysdep.c:3564'): TICKS at HZ, as a Lisp time.
      (let ((hz (%proc-hz)))
        (make-lisp-time (quotient ticks hz)
                        (* (remainder ticks hz) (quotient 1000000000 hz)))))

    (define (%host-uptime)
      ;; `get_host_uptime' (`sysdep.c:3487'): `clock_gettime
      ;; (CLOCK_BOOTTIME)', converted to a Lisp time. A failure answers
      ;; nil, as the C's does.
      (let* ((fn (%c-func int "clock_gettime" (list int '*)))
             (ts (make-c-struct (list long long) (list 0 0)))
             (rv (fn 7 ts)))
        (if (= rv 0)
            (let ((v (parse-c-struct ts (list long long))))
              (make-lisp-time (car v) (cadr v)))
            #f)))

    (define (%procfs-total-memory)
      ;; "Total usable RAM in KiB", `procfs_get_total_memory'
      ;; (`sysdep.c:3548'); 2 GiB when /proc/meminfo cannot be read.
      (let ((text (%proc-read-file "/proc/meminfo")))
        (if text
            (let ((line (car (split-string text "\n"))))
              (if (and line
                       (string-prefix? "MemTotal:" line))
                  (or (string->number
                       (cadr (split-string line)))
                      2097152)
                  2097152))
            2097152)))

    (define (%major d) (logand (ash d -8) #xfff))
    (define (%minor d)
      (logior (logand d #xff) (logand (ash (logand d #xfff00000) -12))))
    ;; ^ `MAJOR'/`MINOR' (`sysdep.c:3499').

    (define (%procfs-ttyname rdev)
      ;; `procfs_ttyname' (`sysdep.c:3502'): find the device in
      ;; /proc/tty/drivers and append its minor number to the name.
      (let ((text (%proc-read-file "/proc/tty/drivers")))
        (if (not text)
            ""
            (let loop ((lines (split-string text "\n")) (name ""))
              (cond
               ((null? lines) name)
               (else
                (let ((fields (split-string (car lines))))
                  (if (and (>= (length fields) 4)
                           (= (%major rdev)
                              (or (string->number (list-ref fields 2)) -1)))
                      (let* ((range (list-ref fields 3))
                             (dash (string-index range #\-))
                             (beg (string->number
                                   (if dash (substring range 0 dash) range)))
                             (end (if dash
                                      (string->number
                                       (substring range (+ dash 1)))
                                      beg)))
                        (if (and beg end
                                 (>= (%minor rdev) beg)
                                 (<= (%minor rdev) end))
                            (string-append (list-ref fields 1)
                                           (number->string (%minor rdev)))
                            (loop (cdr lines) name)))
                      (loop (cdr lines) name)))))))))

    (define (list-system-processes)
      ;; `list_system_processes' (`sysdep.c:3356'): every numeric
      ;; directory in /proc, read in `readdir' order and converted to a
      ;; number, as the C converts `directory_files_internal''s answer.
      ;; `default-directory''s file-name handler gets the first look
      ;; (`process.c:8567`).
      (let ((handler (find-file-name-handler (default-directory)
                                             'list-system-processes)))
        (if handler
            (handler 'list-system-processes)
            (let ((dir (opendir "/proc")) (out '()))
        (let loop ()
          (let ((n (readdir dir)))
            (if (eof-object? n)
                (begin (closedir dir) (reverse out))
                (let ((num (string->number n)))
                  (when num (set! out (cons num out)))
                  (loop)))))))))

    (define (%proc-pagesize)
      ;; `getpagesize' (`sysdep.c:3774', the RSS unit).
      ((%c-func int "getpagesize" '())))

    (define (%proc-args text comm)
      ;; The C's `/proc/PID/cmdline' walk (`sysdep.c:3793'): trailing
      ;; NULs dropped, the child's NUL separators written as spaces,
      ;; and whitespace and backslashes escaped. Empty means the C's
      ;; `"[COMM]"' fallback.
      (define (nul? c) (char=? c #\nul))
      (let ((end (let loop ((i (string-length text)))
                   (if (and (> i 0) (nul? (string-ref text (- i 1))))
                       (loop (- i 1))
                       i))))
        (if (= end 0)
            (string-append "[" comm "]")
            (let loop ((i 0) (pieces '()))
              (if (>= i end)
                  (apply string-append (reverse pieces))
                  (let ((c (string-ref text i)))
                    (cond ((nul? c)
                           (loop (+ i 1) (cons "\\ " pieces)))
                          ((or (char-whitespace? c) (char=? c #\\))
                           (loop (+ i 1)
                                 (cons (string c) (cons "\\" pieces))))
                          (else
                           (loop (+ i 1) (cons (string c) pieces))))))))))

    (define (process-attributes pid)
      ;; `system_process_attributes' (`sysdep.c:3589'), the GNU/Linux
      ;; arm. The alist is built by consing at the front in the C's
      ;; push order, so the answer has the C's order.  The handler on
      ;; `default-directory' gets the first look (`process.c:8635`).
      (let ((handler (find-file-name-handler (default-directory)
                                             'process-attributes)))
        (if handler
            (handler 'process-attributes pid)
            (let ((dir (string-append "/proc/" (number->string pid))))
        (guard (e (#t '()))
          (let* ((st (stat dir))
                 (uid (stat:uid st))
                 (gid (stat:gid st))
                 (attrs '())
                 (comm "???"))
            (define (push! key value)
              (set! attrs (cons (cons key value) attrs)))
            (push! 'euid uid)
            (let ((pw (getpwuid uid)))
              (when pw (push! 'user (passwd:name pw))))
            (push! 'egid gid)
            (let ((gr (getgrgid gid)))
              (when gr (push! 'group (group:name gr))))
            (let ((stat-text (%proc-read-file (string-append dir "/stat"))))
              (when stat-text
                (let* ((open (string-index stat-text #\())
                       (close (string-rindex stat-text #\))))
                  (when (and open close)
                    (set! comm (substring stat-text (+ open 1) close)))
                  (push! 'comm comm)
                  (when (and close (> (string-length stat-text) (+ close 2)))
                    (let ((fields (split-string
                                   (substring stat-text (+ close 2)))))
                      (when (>= (length fields) 22)
                        (let* ((num (lambda (i) (string->number (list-ref fields i))))
                               (state (list-ref fields 0))
                               (ppid (num 1)) (pgrp (num 2)) (sess (num 3))
                               (tty (num 4)) (tpgid (num 5))
                               (minflt (num 7)) (cminflt (num 8))
                               (majflt (num 9)) (cmajflt (num 10))
                               (utime (num 11)) (stime (num 12))
                               (cutime (num 13)) (cstime (num 14))
                               (pri (num 15)) (nice (num 16))
                               (thcount (num 17)) (start (num 19))
                               (vsize (num 20)) (rss (num 21))
                               (hz (%proc-hz)))
                          (push! 'state state)
                          (push! 'ppid ppid)
                          (push! 'pgrp pgrp)
                          (push! 'sess sess)
                          (push! 'ttname (%procfs-ttyname (or tty 0)))
                          (push! 'tpgid tpgid)
                          (push! 'minflt minflt)
                          (push! 'majflt majflt)
                          (push! 'cminflt cminflt)
                          (push! 'cmajflt cmajflt)
                          (push! 'utime (%jiffies-time utime))
                          (push! 'stime (%jiffies-time stime))
                          (push! 'time (%jiffies-time (+ utime stime)))
                          (push! 'cutime (%jiffies-time cutime))
                          (push! 'cstime (%jiffies-time cstime))
                          (push! 'ctime (%jiffies-time (+ cutime cstime)))
                          (let ((boot (%host-uptime)))
                            (when boot
                              (let* ((tstart (%jiffies-time start))
                                     (lstart (time-add boot tstart))
                                     (etime (time-subtract (%host-uptime) tstart))
                                     (seconds (float-time etime)))
                                (push! 'start lstart)
                                (push! 'etime etime)
                                (push! 'pcpu
                                       (if (> seconds 0)
                                           (/ (* 100.0 (+ utime stime))
                                              (* hz seconds))
                                           0.0)))))
                          (push! 'pri pri)
                          (push! 'nice nice)
                          (push! 'thcount thcount)
                          (push! 'vsize (quotient vsize 1024))
                          (let* ((rssk (* rss
                                          (quotient (%proc-pagesize)
                                                    1024))))
                            (push! 'rss rssk)
                            (push! 'pmem
                                   (min 100.0
                                        (* 100.0 (/ rssk
                                                    (%procfs-total-memory))))))))))))
            (let ((cmdline (%proc-read-file (string-append dir "/cmdline"))))
              (when cmdline
                (push! 'args (%proc-args cmdline comm))))
            attrs)))))))

    ;; `gv.el:419-420': process filter and sentinel are generalized
    ;; variables, so `add-function' can advise them in place -
    ;; `tramp-handle-shell-command' does both.
    (gv-define-simple-setter process-filter set-process-filter)
    (gv-define-simple-setter process-sentinel set-process-sentinel)

    ))
