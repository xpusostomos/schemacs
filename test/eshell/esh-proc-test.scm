;; Tests for `(schemacs eshell esh-proc)': GNU Emacs's
;; `lisp/eshell/esh-proc.el'.  Expectations were measured on Emacs 31.1
;; / read from GITE's Emacs 32 source where the installed 31.1 binary is
;; older (the `eshell-task-*' generics are in 32's esh-util.el).

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (oop goops) make)
        (only (schemacs test-display) <test-display>)
        (only (schemacs dispnew) current-display)
        (only (schemacs fns) nth)
        (only (guile) catch throw)
        (only (schemacs subr)
              with-temp-buffer error-message-string add-hook remove-hook kbd)
        (only (schemacs keymap) lookup-key)
        (only (schemacs editfns)
              insert point point-min point-max buffer-string)
        (only (schemacs buffer)
              get-buffer get-buffer-create with-current-buffer current-buffer
              buffer-live-p erase-buffer buffer-name)
        (only (schemacs process)
              make-process start-process make-pipe-process delete-process
              processp process-name process-id process-command process-buffer
              process-status process-exit-status process-live-p process-list
              process-get process-put accept-process-output get-process
              signal-process)
        (only (schemacs eshell esh-util)
              eshell-task-p eshell-task-status eshell-task-active-p
              eshell-pipe-broken? make-eshell-pipe-broken)
        (only (schemacs eshell esh-arg)
              eshell-special-ref-alist set!eshell-special-ref-alist
              *eshell-special-ref-default*)
        (only (schemacs eshell esh-io)
              eshell-create-handles *eshell-current-handles*
              *eshell-output-handle* *eshell-error-handle*
              *eshell-exit-success-p-function*
              *eshell-set-exit-info-function*
              *eshell-interactive-print-function*
              eshell-protect-handles eshell-close-handles
              eshell-interactive-output-p eshell-output-object
              eshell-output-file-buffer)
        (only (schemacs eshell esh-proc)
              eshell-proc-load-hook
              *eshell-process-wait-time* *eshell-process-wait-seconds*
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
              eshell-proc-initialize eshell-kill-process-function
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
              *eshell-interactive-output-filter-function*
              *eshell-reset-function* *list-processes-function*))

(test-begin "schemacs_eshell_esh_proc")

(define *td* (make <test-display>))
(current-display *td*)

(define (wait-for p . rest)
  (let ((limit (if (pair? rest) (car rest) 500)))
    (let loop ((i 0))
      (accept-process-output #f 0.02)
      (if (and (< i limit) (process-live-p p))
          (loop (+ i 1))
          #f))))

;;------------------------------------------------------------------
;; options
;;------------------------------------------------------------------

(test-equal "option defaults"
  (list 0.05 #t #t "^\\(interrupt\\|killed\\|quit\\|stopped\\)"
        5 '(SIGINT SIGQUIT SIGKILL) #f #t)
  (list (*eshell-process-wait-time*)
        (*eshell-done-messages-in-minibuffer*)
        (*eshell-delete-exited-processes*)
        (*eshell-reset-signals*)
        (*eshell-kill-process-wait-time*)
        (*eshell-kill-process-signals*)
        (*eshell-kill-processes-on-exit*)
        eshell-supports-asynchronous-processes))

(test-equal "proc mode map binds the process commands as symbols"
  '(eshell-insert-process eshell-interrupt-process eshell-kill-process
    eshell-send-eof-to-process list-processes eshell-quit-process)
  (map (lambda (k) (lookup-key eshell-proc-mode-map (kbd k)))
       '("C-c M-i" "C-c C-c" "C-c C-k" "C-c C-d" "C-c C-s" "C-c C-\\")))

;;------------------------------------------------------------------
;; eshell/wait and eshell/kill errors
;;------------------------------------------------------------------

(test-equal "eshell/wait rejects a non-task argument"
  "wait: invalid argument type: string"
  (guard (e (else (error-message-string e)))
    (eshell/wait "abc")))

(test-equal "eshell/kill rejects a non-positive pid"
  "kill: bad pid: 0"
  (guard (e (else (error-message-string e)))
    (eshell/kill "0")))

(test-equal "eshell/kill rejects an invalid type"
  "kill: invalid argument type: symbol"
  (guard (e (else (error-message-string e)))
    (eshell/kill ':foo)))

(test-equal "eshell/kill with signal 0 succeeds and leaves the process running"
  (list #f 'run)
  (let ((p (start-process "proc-kill0" #f "/bin/sleep" "5")))
    (let ((r (eshell/kill "-0" (number->string (process-id p)))))
      (let ((st (process-status p)))
        (delete-process p)
        (list r st)))))

;;------------------------------------------------------------------
;; task generics and waiting
;;------------------------------------------------------------------

(test-equal "task predicates and status on a process"
  (list #t 'run #t 'exit #f)
  (let ((p (start-process "proc-task" #f "/bin/sleep" "0.2")))
    (let ((a (list (eshell-task-p p) (eshell-task-status p)
                   (eshell-task-active-p p))))
      (wait-for p)
      (let ((b (list (eshell-task-status p) (eshell-task-active-p p))))
        (append a b)))))

(test-equal "wait-for-processes times out then completes"
  (list #f #t #t)
  (let ((p (start-process "proc-wait" #f "/bin/sleep" "0.2")))
    (let ((short (eshell-wait-for-processes (list p) 0.01)))
      ;; Let the service loop reap the child: a headless test display's
      ;; `sit-for` returns at once, so only the accept loop advances it.
      (wait-for p)
      (let ((long (eshell-wait-for-processes (list p) 2)))
        (delete-process p)
        (list short long (eshell-wait-for-process p))))))

;;------------------------------------------------------------------
;; process bookkeeping
;;------------------------------------------------------------------

(test-equal "record-process-object prints subjob message and records the entry"
  (list "printed" 1 #t '())
  (let ((out '())
        (p (start-process "proc-rec" #f "/bin/sleep" "1")))
    (let ((pid (process-id p)))
      (with-temp-buffer
        (set!eshell-process-list '())
        (parameterize ((*eshell-subjob-messages* #t)
                       (*eshell-current-subjob-p* #t)
                       (*eshell-interactive-print-function*
                        (lambda (s) (set! out (cons s out)) #f)))
          (eshell-record-process-object p)
          (let ((len (length (eshell-process-list)))
                (head (car (car (eshell-process-list))))
                (sub (cdr (car (eshell-process-list)))))
            (set!eshell-process-list '())
            (parameterize ((*eshell-subjob-messages* #f)
                           (*eshell-done-messages-in-minibuffer* #f))
              (eshell-remove-process-entry (cons p #t)))
            (delete-process p)
            (list (if (and (pair? out)
                           (string? (car out))
                           (string=? (car out)
                                     (string-append "[proc-rec] "
                                                    (number->string pid) "\n")))
                      "printed" out)
                  len (eq? head p) (eshell-process-list))))))))

(test-equal "remove-process-entry silences messages when subjob-messages is nil"
  (list #f '())
  (let ((message-called #f))
    (with-temp-buffer
      (let* ((p (start-process "proc-rm" #f "/bin/sleep" "1"))
             (entry (cons p #t)))
        (set!eshell-process-list (list entry))
        (parameterize ((*eshell-subjob-messages* #f)
                       (*eshell-done-messages-in-minibuffer* #t))
          (eshell-remove-process-entry entry))
        (delete-process p)
        (list message-called (eshell-process-list))))))

(test-equal "record-process-properties stores the four properties"
  (list 'handles 1 #f #f)
  (let ((p (start-process "proc-pr" #f "/bin/sleep" "1")))
    (parameterize ((*eshell-current-handles* 'handles)
                   (*eshell-output-handle* 1))
      (eshell-record-process-properties p)
      (let ((result (list (process-get p ':eshell-handles)
                          (process-get p ':eshell-handle-index)
                          (process-get p ':eshell-pending)
                          (process-get p ':eshell-busy))))
        (delete-process p)
        result))))

;;------------------------------------------------------------------
;; filters
;;------------------------------------------------------------------

(test-equal "eshell-insertion-filter writes pending text to the handle target"
  "abcd"
  (let* ((b (get-buffer-create " *proc-ins*"))
         (out (get-buffer-create " *proc-ins-out*"))
         (p (start-process "proc-ins" out "/bin/sleep" "1")))
    (with-current-buffer b (erase-buffer))
    (with-current-buffer out (erase-buffer))
    (let ((handles (eshell-create-handles out 'overwrite)))
      (parameterize ((*eshell-current-handles* handles))
        (eshell-record-process-properties p))
      (eshell-insertion-filter p "ab")
      (eshell-insertion-filter p "cd")
      (let ((s (with-current-buffer out (buffer-string))))
        (delete-process p)
        s))))

(test-equal "eshell-interactive-process-filter calls the output filter seam"
  '((#t "hi") (#t "yo"))
  (let ((seen '()))
    (with-temp-buffer
      (let ((cur (current-buffer)))
        (parameterize ((*eshell-interactive-output-filter-function*
                        (lambda (buffer string)
                          (set! seen (cons (list (eq? buffer cur) string)
                                           seen)))))
          (eshell-interactive-process-filter #f "hi")
          (eshell-interactive-process-filter #f "yo")))
      (reverse seen))))

;;------------------------------------------------------------------
;; eshell-gather-process-output
;;------------------------------------------------------------------

(test-equal "gather-process-output runs a command into the handles"
  (list "hello" '(0 #t) #t #t #f)
  (let* ((b (get-buffer-create " *proc-gather*"))
         (exec-seen #f)
         (kill-seen #f)
         (exit-info #f))
    (with-current-buffer b
      (erase-buffer)
      (let* ((handles (eshell-create-handles b 'overwrite))
             (exec-hook (lambda (proc) (set! exec-seen (processp proc))))
             (kill-hook (lambda (proc msg) (set! kill-seen (list (processp proc) msg)))))
        (add-hook eshell-exec-hook exec-hook)
        (add-hook eshell-kill-hook kill-hook)
        (guard (e (else
                   (remove-hook eshell-exec-hook exec-hook)
                   (remove-hook eshell-kill-hook kill-hook)
                   (raise e)))
          (parameterize ((*eshell-current-handles* handles)
                         (*eshell-exit-success-p-function* (lambda () #t))
                         (*eshell-set-exit-info-function*
                          (lambda (status result)
                            (set! exit-info (list status result))))
                         (*eshell-current-subjob-p* #f)
                         (*eshell-subjob-messages* #f)
                         (*eshell-in-pipeline-p* #f))
            (let ((p (eshell-gather-process-output
                      "/bin/sh" '("-c" "printf hello"))))
              (let loop ((i 0))
                (accept-process-output #f 0.02)
                (if (and (< i 200) (or (process-live-p p)
                                       (not exit-info)))
                    (loop (+ i 1))
                    #f))))
          (remove-hook eshell-exec-hook exec-hook)
          (remove-hook eshell-kill-hook kill-hook)
          (let ((text (buffer-string)))
            (list text
                  exit-info
                  exec-seen
                  (and (pair? kill-seen) (car kill-seen))
                  (and (pair? kill-seen) (not (string? (cadr kill-seen)))))))))))

(test-equal "gather-process-output separates stderr into its own target"
  (list "OUT" "ERR")
  (let* ((bo (get-buffer-create " *proc-g-out*"))
         (be (get-buffer-create " *proc-g-err*")))
    (with-current-buffer bo
      (erase-buffer)
      (with-current-buffer be (erase-buffer))
      (let* ((ho (eshell-create-handles bo 'overwrite be 'overwrite))
             (exit-info #f))
        (parameterize ((*eshell-current-handles* ho)
                       (*eshell-exit-success-p-function* (lambda () #t))
                       (*eshell-set-exit-info-function*
                        (lambda (s r) (set! exit-info (list s r))))
                       (*eshell-current-subjob-p* #f)
                       (*eshell-subjob-messages* #f)
                       (*eshell-in-pipeline-p* #f))
          (let ((p (eshell-gather-process-output
                    "/bin/sh" '("-c" "printf OUT; printf 'ERR' >&2"))))
            (let loop ((i 0))
              (accept-process-output #f 0.02)
              (if (and (< i 300)
                       (or (process-live-p p)
                           (not exit-info)
                           (eq? (process-status p) 'run)))
                  (loop (+ i 1))
                  #f))))
        (list (with-current-buffer bo (buffer-string))
              (with-current-buffer be (buffer-string)))))))

;;------------------------------------------------------------------
;; reset, commands and special references
;;------------------------------------------------------------------

(test-equal "reset-after-signal matches the configured signals only"
  (list '("killed\n") '("killed\n"))
  (let ((resets '()))
    (parameterize ((*eshell-reset-function*
                    (lambda () (set! resets (cons "killed\n" resets)))))
      (eshell--reset-after-signal "killed\n")
      (eshell--reset-after-signal "finished\n")
      (list resets resets))))

(test-equal "process commands reset when no foreground process exists"
  3
  (with-temp-buffer
    (set!eshell-process-list '())
    (let ((calls 0))
      (parameterize ((*eshell-reset-function*
                      (lambda () (set! calls (+ calls 1)))))
        (eshell-interrupt-process)
        (eshell-kill-process)
        (eshell-quit-process)
        calls))))

(test-equal "process commands return nil when no process is live"
  (list #f #f #f)
  (with-temp-buffer
    (set!eshell-process-list '())
    (parameterize ((*eshell-reset-function* (lambda () #f)))
      (list (eshell-interrupt-process)
            (eshell-kill-process)
            (eshell-quit-process)))))

(test-equal "eshell-insert-process inserts a quoted process reference"
  "#<process proc-insref>"
  (with-temp-buffer
    (let ((p (start-process "proc-insref" #f "/bin/sleep" "1")))
      (eshell-insert-process p)
      (let ((s (buffer-string)))
        (delete-process p)
        s))))

(test-equal "eshell-proc-initialize adds the process special reference"
  (list "process" 'creation-function 'insertion-function 'completion-function
        '())
  (with-temp-buffer
    (set!eshell-special-ref-alist *eshell-special-ref-default*)
    (eshell-proc-initialize)
    (let ((entry (car (eshell-special-ref-alist))))
      (list (car entry)
            (car (nth 1 entry))
            (car (nth 2 entry))
            (car (nth 3 entry))
            (eshell-process-list)))))

(test-equal "eshell/jobs calls list-processes only when processes exist"
  (list #f 'called)
  (with-temp-buffer
    (set!eshell-process-list '())
    (parameterize ((*list-processes-function* (lambda () 'called)))
      (let ((none (eshell/jobs)))
        (let ((p (start-process "proc-jobs" #f "/bin/sleep" "1")))
          (let ((some (eshell/jobs)))
            (delete-process p)
            (list none some)))))))

(test-end "schemacs_eshell_esh_proc")
