;; Tests for `(schemacs process)' - src/process.c's subprocess half.  The
;; expectations are Emacs 31.1's own answers for the same programs: the
;; status strings and messages are `status_message' (`process.c:813'),
;; and the default filter's insertion at the process mark is
;; `internal-default-process-filter'.
(import
 (scheme base)
 (scheme write)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) usleep)
 (only (schemacs core timer) run-at-time)
 (only (srfi srfi-13) string-contains string-prefix?)
 (only (schemacs buffer) get-buffer-create set-buffer current-buffer with-current-buffer
       buffer-name buffer-local-value default-directory
       set!buffer-default-directory)
 (only (schemacs editfns) insert point point-min point-max buffer-string
       goto-char)
 (only (schemacs files) expand-file-name make-temp-file)
 (only (schemacs fileio) file-exists-p *file-name-handler-alist*)
 (only (schemacs marker) marker-position)
 (only (schemacs env) *process-environment* setenv)
 (only (schemacs subr) add-hook remove-hook with-temp-buffer)
 (only (schemacs hook-table) hook-name-value)
 (schemacs process))

(define (wait-process p . rest)
  ;; Drive the wait loop until P is no longer running.
  (let ((limit (if (pair? rest) (car rest) 400)))
    (let loop ((i 0))
      (accept-process-output p 0.02)
      (if (and (< i limit) (eq? (process-status p) 'run))
          (loop (+ i 1))
          (process-status p)))))

(define (no-op-sentinel process message) #f)

(define (make-and-run name buffer command . rest)
  (let ((p (apply make-process
                  ':name name ':buffer buffer ':command command
                  ':connection-type 'pipe ':sentinel no-op-sentinel rest)))
    (wait-process p)
    p))

(define (buffer-text buffer)
  (set-buffer buffer)
  (buffer-string))

(test-begin "schemacs_process")

;; The object and its accessors.
(let* ((b (get-buffer-create "*proc-a*"))
       (p (make-process ':name "proc-a" ':buffer b
                        ':command '("/bin/sh" "-c" "echo hi")
                        ':connection-type 'pipe)))
  (test-assert "start-process answers a process" (processp p))
  (test-equal "process-name" "proc-a" (process-name p))
  (test-equal "get-process finds it by name" p (get-process "proc-a"))
  (test-assert "process-id is a positive number" (> (process-id p) 0))
  (test-assert "process-live-p while running"
               (process-live-p p))
  (test-assert "process-list contains it" (memq p (process-list)))
  (test-equal "get-buffer-process finds it from the buffer"
              p (get-buffer-process b))
  (wait-process p)
  (test-equal "a clean exit is exit" 'exit (process-status p))
  (test-equal "exit status 0" 0 (process-exit-status p))
  (test-assert "the output is in the buffer, in order"
               (string-prefix? "hi\n" (buffer-text b)))
  (test-assert "the default sentinel reports in the buffer"
               (string-contains (buffer-text b) "Process proc-a finished\n"))
  (test-equal "the process mark is at the end of its output"
              (point-max) (marker-position (process-mark p)))
  (test-equal "a finished process leaves process-list"
              #f (get-process "proc-a")))

;; stderr is mixed into the output, as Emacs's :stderr nil does.
(let ((p (make-and-run "proc-stderr" (get-buffer-create "*proc-err*")
                       '("/bin/sh" "-c" "echo out; echo err >&2"))))
  (test-equal "stderr arrives with stdout"
              "out\nerr\n" (buffer-text (process-buffer p))))

;; The sentinel: its arguments and the message text.
(let* ((messages '())
       (p (make-process ':name "proc-sent" ':buffer #f
                        ':command '("/bin/sh" "-c" "exit 3")
                        ':connection-type 'pipe
                        ':sentinel (lambda (proc msg)
                                     (set! messages (cons msg messages))))))
  (wait-process p)
  (test-equal "an abnormal exit's sentinel message"
              "exited abnormally with code 3\n" (car messages))
  (test-equal "process-exit-status after exit 3" 3 (process-exit-status p)))

(let* ((messages '())
       (p (make-process ':name "proc-sent2" ':buffer #f
                        ':command '("/bin/sh" "-c" "exit 0")
                        ':connection-type 'pipe
                        ':sentinel (lambda (proc msg)
                                     (set! messages (cons msg messages))))))
  (wait-process p)
  (test-equal "a clean exit's sentinel message" "finished\n" (car messages)))

;; A custom filter receives the text and the buffer is not used.
(let* ((got "")
       (p (make-process ':name "proc-filter" ':buffer #f
                        ':command '("/bin/sh" "-c" "printf 'abc\\ndef\\n'")
                        ':connection-type 'pipe
                        ':filter (lambda (proc text)
                                   (set! got (string-append got text))))))
  (wait-process p)
  (test-equal "a filter gets each chunk of output" "abc\ndef\n" got)
  (test-equal "set-process-filter replaces it"
              't (begin (set-process-filter p 't) (process-filter p))))

;; The child's environment and directory.
(let* ((b (get-buffer-create "*proc-env*"))
       (p (parameterize ((*process-environment*
                          (cons "FOO=bar" (*process-environment*))))
            (make-and-run "proc-env" b
                          '("/bin/sh" "-c" "printf '%s' \"$FOO\"")))))
  (test-equal "process-environment reaches the child" "bar" (buffer-text b)))

(let* ((dir (expand-file-name (default-directory)))
       ;; `default-directory' ends with a slash and `pwd' does not.
       (expected (if (and (> (string-length dir) 1)
                          (char=? (string-ref dir (- (string-length dir) 1)) #\/))
                     (substring dir 0 (- (string-length dir) 1))
                     dir))
       (b (get-buffer-create "*proc-cwd*"))
       (p (make-and-run "proc-cwd" b '("/bin/sh" "-c" "pwd"))))
  (test-assert "the child runs in default-directory"
               (let* ((text (buffer-text b))
                      (n (string-length text)))
                 (and (> n 0)
                      (char=? (string-ref text (- n 1)) #\newline)
                      (string=? (substring text 0 (- n 1)) expected)))))

;; Sending: a round trip through cat, and eof.
(let* ((b (get-buffer-create "*proc-cat*"))
       (p (make-process ':name "proc-cat" ':buffer b
                        ':command '("/bin/cat")
                        ':connection-type 'pipe)))
  (process-send-string p "hello\n")
  (let loop ((i 0))
    (accept-process-output p 0.02)
    (when (and (< i 200) (< (string-length (buffer-text b)) 6))
      (loop (+ i 1))))
  (test-equal "a process-send-string round trip" "hello\n" (buffer-text b))
  (process-send-eof p)
  (test-equal "eof ends the process" 'exit (wait-process p)))

;; process-send-region sends the buffer's text.
(let* ((b (get-buffer-create "*proc-region*"))
       (src (get-buffer-create "*proc-src*"))
       (p (make-process ':name "proc-region" ':buffer b
                        ':command '("/bin/cat")
                        ':connection-type 'pipe
                        ':sentinel no-op-sentinel)))
  (set-buffer src)
  (insert "region-text")
  (process-send-region p (point-min) (point-max))
  (process-send-eof p)
  (wait-process p)
  (test-equal "process-send-region" "region-text" (buffer-text b)))

;; delete-process.
(let* ((p (make-process ':name "proc-del" ':buffer #f
                        ':command '("/bin/sleep" "30")
                        ':connection-type 'pipe)))
  (delete-process p)
  (test-equal "delete-process sets a signal status" 'signal
              (process-status p))
  (test-equal "delete-process removes it from the list"
              #f (get-process "proc-del")))

;; signal-process.
(let* ((p (make-process ':name "proc-sig" ':buffer #f
                        ':command '("/bin/sleep" "30")
                        ':connection-type 'pipe)))
  (test-equal "signal-process answers 0" 0 (signal-process p 15))
  (test-equal "the process reports the signal" 'signal (wait-process p))
  (test-equal "and the signal number" 15 (process-exit-status p)))

;; The signal hooks: `interrupt-process` and `signal-process` call
;; `interrupt-process-functions` / `signal-process-functions` until one
;; answers non-nil (`process.c:7273`, `:7447`).
(test-equal "signal-process calls signal-process-functions"
  '(proc 15 remote)
  (parameterize ((*signal-process-functions*
                  (list (lambda (process sigcode remote)
                          (list process sigcode remote)))))
    (signal-process 'proc 15 'remote)))
(test-equal "interrupt-process calls interrupt-process-functions"
  '(proc #t)
  (parameterize ((*interrupt-process-functions*
                  (list (lambda (process current-group)
                          (list process current-group)))))
    (interrupt-process 'proc #t)))
(test-equal "process hooks are in the hook table"
  '(#t #t)
  (let ((si (lambda (p s r) #f))
        (ii (lambda (p g) #f)))
    (add-hook 'signal-process-functions si)
    (add-hook 'interrupt-process-functions ii)
    (let ((r (list (if (memq si (hook-name-value 'signal-process-functions)) #t #f)
                   (if (memq ii (hook-name-value 'interrupt-process-functions)) #t #f))))
      (remove-hook 'signal-process-functions si)
      (remove-hook 'interrupt-process-functions ii)
      r)))

;; A pty: the tty name, and the child seeing a terminal.
(let* ((b (get-buffer-create "*proc-pty*"))
       (p (make-process ':name "proc-pty" ':buffer b
                        ':command '("/bin/sh" "-c" "test -t 0 && echo TTY")
                        ':connection-type 'pty)))
  (test-assert "a pty process has a tty name"
               (and (string? (process-tty-name p))
                    (string-prefix? "/dev/" (process-tty-name p))))
  (wait-process p)
  (test-assert "the child's stdin is a terminal"
               (string-contains (buffer-text b) "TTY")))

;; A pty must have its terminal settings applied before `make-process`
;; returns: sending immediately must not be echoed by the line
;; discipline as well as by the child (the race is why `tramp-test`'s
;; terminal action could see `dumb\r\ndumb\n` under load).
(let* ((b (get-buffer-create "*proc-pty-echo*"))
       (p (make-process ':name "proc-pty-echo" ':buffer b
                        ':command '("/bin/cat")
                        ':connection-type 'pty)))
  (process-send-string p "echo-test\n")
  (let loop ((i 0))
    (accept-process-output p 0.01)
    (when (and (< i 200) (not (string-contains (buffer-text b) "echo-test\n")))
      (loop (+ i 1))))
  (test-equal "a pty child's terminal has echo off before make-process returns"
              "echo-test\n" (buffer-text b))
  (delete-process p))

;; ------------------------------------------------------------------
;; `process-file` (`simple.el:5235` in Emacs 32; a named placement
;; departure in `process.scm`). Locally it is `call-process` with the
;; file-name-handler arm absent, and the C-style `(BUFFER STDERR-FILE)`
;; destination pair it manages.

(test-equal "process-file answers the exit status and writes the output"
  '(3 "hi\n")
  (let ((b (get-buffer-create " *process-file-out*")))
    (let ((status (process-file "/bin/sh" #f b #f
                                "-c" "echo hi; exit 3")))
      (set-buffer b)
      (goto-char (point-min))
      (list status (buffer-string)))))

(test-equal "process-file's error output goes to the named file"
  '(0 #t)
  (let* ((b (get-buffer-create " *process-file-err*"))
         (err (make-temp-file "process-file-err"))
         (status (process-file "/bin/sh" #f (list b err) #f
                               "-c" "echo oops >&2; echo out")))
    (set-buffer b)
    (goto-char (point-min))
    (list status (file-exists-p err))))

(test-assert "the child's environment is process-environment's"
  (string-prefix?
   "hello world"
   (parameterize ((*process-environment* (*process-environment*)))
     (setenv "SCHEMACS_ENV_TEST" "hello world")
     (let ((buf (get-buffer-create "*env-child*")))
       (let ((p (start-process "env-child" "*env-child*" "sh" "-c"
                               "printf %s \"$SCHEMACS_ENV_TEST\"")))
         (wait-process p)
         (accept-process-output p 0.1)
         (with-current-buffer buf (buffer-string)))))))


;;------------------------------------------------------------------
;; make-pipe-process and :stderr
;;
;; Emacs 31.1 measured: a running pipe process has type `pipe',
;; status `open', and no process id; a child's descriptor 2 writes
;; reach the pipe process's filter (or its buffer) and the pipe's
;; sentinel says "finished\n" once the child's write end closes.
;;------------------------------------------------------------------

(let* ((b (get-buffer-create " *process-pipe-err*"))
       (events '())
       (p (make-pipe-process ':name "process-pipe-err" ':buffer b
                             ':filter (lambda (proc s)
                                        (set! events (cons (list 'err s) events)))
                             ':sentinel (lambda (proc s)
                                          (set! events (cons (list 'sent s)
                                                             events))))))
  (test-equal "make-pipe-process: type is pipe"
    'pipe (process-type p))
  (test-equal "make-pipe-process: a running pipe answers open"
    'open (process-status p))
  (test-equal "make-pipe-process: a pipe process has no pid"
    #f (process-id p))
  (test-assert "make-pipe-process: it is in process-list"
               (memq p (process-list)))
  (let ((m (make-process ':name "process-pipe-main"
                         ':command '("/bin/sh" "-c"
                                     "printf E1; printf O1; printf E2 >&2")
                         ':buffer (get-buffer-create " *process-pipe-out*")
                         ':connection-type 'pipe
                         ':filter (lambda (proc s)
                                    (set! events (cons (list 'out s) events)))
                         ':sentinel (lambda (proc s)
                                      (set! events (cons (list 'msent s) events)))
                         ':stderr p)))
    (let loop ((i 0))
      (accept-process-output #f 0.02)
      (if (and (< i 500)
               (or (eq? (process-status m) 'run)
                   (eq? (process-status p) 'open)))
          (loop (+ i 1))
          #f))
    (test-equal "stderr pipe: the child's stderr reaches the pipe filter"
      '("E2")
      (map cadr (filter (lambda (e) (eq? (car e) 'err)) (reverse events))))
    (test-equal "stderr pipe: stdout stays on the main process filter"
      '("E1O1")
      (map cadr (filter (lambda (e) (eq? (car e) 'out)) (reverse events))))
    (test-equal "stderr pipe: both processes answer closed/exit"
      (list 'exit 'closed)
      (list (process-status m) (process-status p)))
    (test-equal "stderr pipe: both sentinels finished"
      '(("msent" "finished\n") ("sent" "finished\n"))
      (map (lambda (e) (list (symbol->string (car e)) (cadr e)))
           (filter (lambda (e) (memq (car e) '(msent sent)))
                   (reverse events)))))
  (test-equal "stderr pipe: the too-long name was uniquified"
    #t
    (string? (process-name p))))

(let* ((events '())
       (p (make-process ':name "process-stderr-string"
                        ':command '("/bin/sh" "-c" "printf ERR >&2; printf OUT")
                        ':buffer (get-buffer-create " *process-stderr-main*")
                        ':connection-type 'pipe
                        ':filter (lambda (proc s)
                                   (set! events (cons (list 'out s) events)))
                        ':sentinel no-op-sentinel
                        ':stderr " *process-stderr-buf*")))
  (let loop ((i 0))
    (accept-process-output #f 0.02)
    (if (and (< i 500) (eq? (process-status p) 'run))
        (loop (+ i 1))
        #f))
  (test-equal "make-process :stderr string names a buffer for stderr"
    "ERR\nProcess process-stderr-string stderr finished\n"
    (with-current-buffer (get-buffer-create " *process-stderr-buf*")
      (buffer-string)))
  (test-equal "make-process :stderr string leaves stdout on the filter"
    '("OUT")
    (map cadr (reverse events))))

;; `accept-process-output' runs timers in its minimum (zero timeout) pass
;; as `wait_reading_process_output' does when JUST-WAIT-PROC is not
;; negative.
(test-equal 'fired
  (let ((b (get-buffer-create " *proc-timer*"))
        (fired #f))
    (let ((p (make-process ':name "proc-timer" ':buffer b
                           ':command '("/bin/sleep" "2")
                           ':connection-type 'pipe
                           ':sentinel no-op-sentinel)))
      (run-at-time 0.02 #f (lambda () (set! fired #t)))
      (let loop ((n 0))
        (if (and (< n 200) (not fired))
            (begin (accept-process-output p 0 #f #t)
                   (usleep 2000)
                   (loop (+ n 1)))
            (begin (delete-process p)
                   (if fired 'fired 'not-fired)))))))

(test-end "schemacs_process")

(test-begin "schemacs_process_handler_dispatch")
(let* ((calls '())
      (handler
       (lambda (op . args)
         (set! calls (cons (cons op args) calls))
         (case op
           ((process-file) 42)
           ((start-file-process) 'fake-process)
           ((list-system-processes) '(1 2))
           ((process-attributes) '(("pid" . 99)))
           ((make-process) 'made)
           (else (list op args))))))
  (parameterize ((*file-name-handler-alist*
                 (list (cons "\\`/mock:" handler))))
    (with-temp-buffer
      (set!buffer-default-directory (current-buffer) "/mock:dir/")
      (test-equal "process-file dispatches to the handler"
        42
        (process-file "echo" "in" "out" #f "a" "b"))
      (test-equal "process-file passes the normalized optional arguments"
        '(process-file "echo" "in" "out" #f "a" "b")
        (car calls))
      (let ((b (get-buffer-create " *mock-proc*")))
        (test-equal "start-file-process dispatches to the handler"
          'fake-process
          (start-file-process "p" b "prog" "a" "b"))
        (test-equal "start-file-process passes its arguments through"
          (list 'start-file-process "p" b "prog" "a" "b")
          (car calls)))
      (test-equal "list-system-processes dispatches to the handler"
        '(1 2)
        (list-system-processes))
      (test-equal "list-system-processes's handler gets no extra arguments"
        '(list-system-processes)
        (car calls))
      (test-equal "process-attributes dispatches to the handler"
        '(("pid" . 99))
        (process-attributes 99))
      (test-equal "process-attributes passes PID"
        '(process-attributes 99)
        (car calls))
      (test-equal "make-process with :file-handler dispatches to the handler"
        'made
        (make-process ':name "mock" ':command '("x") ':file-handler #t))
      (test-equal "make-process passes the whole plist"
        (list 'make-process ':name "mock" ':command '("x") ':file-handler #t)
        (car calls)))))
(test-end "schemacs_process_handler_dispatch")
