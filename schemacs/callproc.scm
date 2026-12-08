(define-library (schemacs callproc)
  ;; GNU Emacs's `src/callproc.c', the synchronous subprocess call.
  ;;
  ;; **The mechanism is Guile's, the shape is the C's.** `call-process`
  ;; runs PROGRAM with ARGS and waits for it; this tree has no
  ;; `struct Lisp_Process`, no job control and no SIGCHLD handling, so
  ;; the child is Guile's `open-input-pipe`/`close-pipe` over `/bin/sh
  ;; -c`. That is a departure in mechanism with two visible
  ;; consequences, both named here:
  ;;
  ;;   * arguments are quoted for the shell with `shell-quote-argument`
  ;;     (`subr.sld`) rather than passed as an argv array, so a program
  ;;     with an unusual quoting requirement could differ from the C's
  ;;     `execvp`;
  ;;   * the shell is what lets the child's standard error be mixed into
  ;;     the destination, which is what `call-process` does ("Output here
  ;;     means both standard output and standard error output", and
  ;;     measured: a `sh -c "echo out; echo err >&2"` puts both in the
  ;;     buffer). Guile's pipe inherits stderr otherwise.
  ;;
  ;; The child reads `/dev/null` for standard input unless INFILE names
  ;; a file - the C's null device - and runs in `default-directory`.
  ;;
  ;; Only the synchronous call is ported. `call-process-region`,
  ;; `start-process`, `make-process` and the whole process-object
  ;; interface are not: nothing in this tree has a process to hold.

  (import (scheme base)
          (scheme file)
          (only (scheme cxr) caddr cdddr)
          (ice-9 popen)
          (ice-9 textual-ports)
          (only (guile) status:exit-val status:term-sig)
          (only (schemacs subr) shell-quote-argument with-temp-buffer ignore)
          (only (guile) delete-file)
          (only (schemacs buffer)
                current-buffer default-directory buffer-name bufferp
                get-buffer with-current-buffer)
          (only (schemacs editfns) insert goto-char buffer-substring point-min
                point-max delete-region widen buffer-substring-no-properties
                line-beginning-position line-end-position forward-line eobp)
          (only (schemacs fileio) make-temp-file-internal expand-file-name
                file-name-as-directory)
          (only (schemacs fns) identity mapconcat nreverse
                string-search concat)
          (only (schemacs env) *process-environment* getenv))

  (export call-process call-process-region call-process-shell-command
          call-shell-region process-lines-handling-status process-lines
          process-lines-ignore-status
          shell-file-name shell-command-switch
          *temporary-file-directory-function*)

  (begin

    (define *temporary-file-directory-function*
      ;; `callproc.c' reads `Vtemporary_file_directory' when it needs a
      ;; temp file for `call-process-region'. That variable is files.el's
      ;; (`temporary-file-directory'), and `files.scm' is above this
      ;; library, so it arrives through this seam - installed at load.
      ;; Until then the C's own fallback, `$TMPDIR' or /tmp.
      (make-parameter
       (lambda ()
         (let ((tmp (getenv "TMPDIR")))
           (if (and tmp (not (string=? tmp ""))) tmp "/tmp")))))

    (define (%callproc-opt args n default)
      (let loop ((rest args) (k n))
        (cond ((null? rest) default)
              ((= k 0) (car rest))
              (else (loop (cdr rest) (- k 1))))))

    (define (%child-environment dir)
      ;; `make_environment_block` (`callproc.c:1815'): the entries of
      ;; `process-environment`, with `PWD` corrected to DIR and the
      ;; entries without `=` dropped ("Remove variable names without
      ;; values", `:1936'). The C writes the block for `execve`
      ;; directly; the pipe runs a shell, so `env -i` takes the same
      ;; entries and clears the inherited environment. GNU `env` cannot
      ;; take a bare name, and the C removes those anyway, so they are
      ;; filtered here. A duplicated `NAME=VALUE` keeps its first
      ;; occurrence - what a child's libc `getenv` answers for the C's
      ;; environment vector.
      ;;--------------------------------------------------------------
      (let loop ((env (*process-environment*)) (seen '()) (out '()))
        (cond
         ((or (not (pair? env)) (not (string? (car env))))
          (reverse out))
         (else
          (let ((entry (car env)))
            (let ((eq (string-search "=" entry)))
              (cond
               ((not eq) (loop (cdr env) seen out))
               (else
                (let ((name (substring entry 0 eq)))
                  (if (member name seen)
                      (loop (cdr env) seen out)
                      (loop (cdr env)
                            (cons name seen)
                            (cons (if (equal? name "PWD")
                                      (concat "PWD=" (%pwd-value dir))
                                      entry)
                                  out))))))))))))

    (define (%pwd-value dir)
      ;; The C's `pwd_var`: DIR without trailing slashes, leaving "/"
      ;; and "//" alone (`callproc.c:1836').
      ;;--------------------------------------------------------------
      (let ((len (string-length dir)))
        (let loop ((i len))
          (if (and (> i 2) (char=? (string-ref dir (- i 1)) #\/))
              (loop (- i 1))
              (substring dir 0 i)))))

    (define (%join-quoted strings)
      ;; STRINGS as one shell command line, each quoted by
      ;; `shell-quote-argument` - `mapconcat` with it, in Emacs's idiom.
      ;;--------------------------------------------------------------
      (let loop ((rest strings) (out ""))
        (if (null? rest)
            out
            (loop (cdr rest)
                  (if (string=? out "")
                      (shell-quote-argument (car rest))
                      (string-append out " "
                                     (shell-quote-argument (car rest))))))))

    (define (call-process program . args)
      ;; GNU Emacs's `call-process` (`callproc.c`): "Call PROGRAM
      ;; synchronously in separate process."
      ;;
      ;; INFILE (first optional) is the child's standard input, nil for
      ;; the null device. DESTINATION (second) is t for the current
      ;; buffer, a buffer or its name, `(:file FILE)`, nil to discard
      ;; and 0 to discard; DISPLAY (third) asks for a redisplay, which
      ;; this tree's command loop already does after every command.
      ;; The rest are the command's arguments.
      ;;--------------------------------------------------------------
      (let* ((infile (%callproc-opt args 0 #f))
             (destination (%callproc-opt args 1 #f))
             (display (%callproc-opt args 2 #f))
             (program-args (if (>= (length args) 3) (cdddr args) '()))
             ;; "(REAL-BUFFER STDERR-FILE)": "REAL-BUFFER says what to do
             ;; with standard output ... STDERR-FILE says what to do with
             ;; standard error in the child. STDERR-FILE may be nil
             ;; (discard), t (mix it with ordinary output), or a file
             ;; name string" (`callproc.c:1081`).
             (dest-pair (and (pair? destination)
                             (not (eq? (car destination) ':file))))
             (real-destination (if dest-pair (car destination) destination))
             (stderr-file (if dest-pair (cadr destination) #t))
             (error-redirect
              (cond ((eq? stderr-file #t) " 2>&1")
                    ((string? stderr-file)
                     (string-append " 2> " (shell-quote-argument stderr-file)))
                    (else " 2>/dev/null")))
             (cmd (string-append
                   "cd " (shell-quote-argument (default-directory)) " && "
                   ;; The child's environment is `process-environment',
                   ;; as the C builds `envp` from it. The pipe runs the
                   ;; command through a shell, so `env -i` with the
                   ;; parameter's entries reproduces that environment
                   ;; for the program - the C's `make_environment_block`
                   ;; (`callproc.c:1815') does the same directly. An
                   ;; entry that is a lone NAME removes the variable,
                   ;; which is what a `setenv` with nil leaves and what
                   ;; `env` does with a bare name.
                   (%join-quoted (append (list "env" "-i")
                                         (%child-environment
                                          (default-directory))
                                         (list program)
                                         program-args))
                   " < " (if infile
                              (shell-quote-argument infile)
                              "/dev/null")
                   error-redirect))
             (port (open-input-pipe cmd))
             (output (or (get-string-all port) ""))
             (status (close-pipe port))
             (exit (status:exit-val status))
             (signal (status:term-sig status)))
        ;; Where the output goes: the C's DESTINATION cases, after a
        ;; `(REAL-BUFFER STDERR-FILE)' pair has been taken apart.
        (cond
         ((eq? real-destination #t)
          (insert output))
         ((and (pair? real-destination) (eq? (car real-destination) ':file))
          ;; `(:file FILE)': written over, as the C writes it.
          (call-with-output-file (cadr real-destination)
            (lambda (out) (put-string out output))
            #:encoding "UTF-8"))
         ((bufferp real-destination)
          (with-current-buffer real-destination (insert output)))
         ((and (string? real-destination) (get-buffer real-destination))
          (with-current-buffer (get-buffer real-destination) (insert output)))
         (else #t))
        ;; The answer: the exit status, or the signal that ended it.
        (cond (signal (string-append "signal " (number->string signal)))
              ((integer? exit) exit)
              (else #f))))

    (define shell-command-switch "-c"
      ;; GNU Emacs's `shell-command-switch' (`simple.el:4358'): "Switch
      ;; used to have the shell execute its command line argument."
      ;; **Placement**: `simple.el' owns it, but its only reader here -
      ;; `call-process-shell-command' - sits in this library (which
      ;; `simple.scm' is above and cannot be imported by), so it is
      ;; defined here and re-exported from `simple.scm'.
      )

    (define (call-process-shell-command command . args)
      ;; GNU Emacs's `call-process-shell-command' (`subr.el:5071'):
      ;; "Execute the shell command COMMAND synchronously in separate
      ;; process. ..." Emacs's home for it is `subr.el', which is
      ;; *below* this library and cannot call `call-process' - the
      ;; tree's usual placement departure.
      ;;
      ;; The declared calling convention is
      ;; `(command &optional infile buffer display)', with any further
      ;; arguments concatenated to COMMAND (an old convention the C
      ;; still honours).
      ;;--------------------------------------------------------------
      (let* ((infile (%callproc-opt args 0 #f))
             (buffer (%callproc-opt args 1 #f))
             (display (%callproc-opt args 2 #f))
             (more (if (>= (length args) 3) (cdddr args) '())))
        (call-process shell-file-name
                      infile buffer display
                      shell-command-switch
                      (mapconcat identity (cons command more) " "))))

    (define (call-shell-region start end command . rest)
      ;; GNU Emacs's `call-shell-region' (`subr.el:5116'): "Send text
      ;; from START to END as input to an inferior shell running
      ;; COMMAND.  Delete the text if fourth arg DELETE is non-nil. ...
      ;; Otherwise it waits for COMMAND to terminate and returns a
      ;; numeric exit status or a signal description string."
      ;;
      ;; Emacs's home for it is `subr.el', which is *below* this library
      ;; and cannot call `call-process-region' - the same placement
      ;; departure `call-process-shell-command' above carries. It is the
      ;; C's one call: `call_process_region' with the shell's program and
      ;; switch.
      ;;--------------------------------------------------------------
      (let ((delete (and (pair? rest) (car rest)))
            (buffer (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (call-process-region start end shell-file-name delete buffer #f
                             shell-command-switch command)))

    (define shell-file-name
      ;; GNU Emacs's `shell-file-name' (`callproc.c`'s DEFVAR_LISP,
      ;; `init_callproc' at `:2038'): "File name to load inferior shells
      ;; from. Initialized from the SHELL environment variable, or to a
      ;; system-dependent default." It was hardcoded to "/bin/sh",
      ;; which is not what Emacs answers under a user's shell - and the
      ;; menus and process buffers show whichever it is.
      (or (getenv "SHELL") "/bin/sh"))

    (define (call-process-region start end program . args)
      ;; GNU Emacs's `call-process-region' (`callproc.c:1063'): "Send
      ;; text from START to END to a synchronous process running
      ;; PROGRAM. ... If START is nil, that means to use the entire
      ;; buffer contents ... If START is a string, then send that string
      ;; ... Delete the text if fourth arg DELETE is non-nil."
      ;;
      ;; The region is written to a temporary file and the child's
      ;; standard input redirected from it - the C's `create_temp_file'
      ;; path; the deletion is done after writing it, before the child
      ;; runs, which is the C's order. DEPARTURE: the file is created
      ;; by `make-temp-file-internal' in `temporary-file-directory',
      ;; where the C uses `small-temporary-file-directory' and falls
      ;; back to a pipe for large regions; the visible behaviour is the
      ;; same.
      ;;--------------------------------------------------------------
      (let* ((delete (if (pair? args) (car args) #f))
             (destination (if (and (pair? args) (pair? (cdr args)))
                              (cadr args) #f))
             (display (if (and (pair? args) (pair? (cdr args))
                               (pair? (cddr args)))
                          (caddr args) #f))
             (program-args (if (and (pair? args) (pair? (cdr args))
                                    (pair? (cddr args)))
                               (cdddr args) '()))
             (text (cond ((string? start) start)
                         ((not start) (buffer-substring (point-min) (point-max)))
                         (else (buffer-substring start end))))
             (infile (if (= (string-length text) 0)
                         #f
                         ;; The C expands its temp-file pattern in
                         ;; `temporary-file-directory', so the name is
                         ;; absolute - the child runs after a `cd', and a
                         ;; relative name would be looked for there.
                         (make-temp-file-internal
                          (expand-file-name
                           "call-process-region"
                           (file-name-as-directory
                            ((*temporary-file-directory-function*))))
                          #f "" text))))
        (guard (e (#t (when infile (delete-file infile)) (raise e)))
          (when delete
            ;; "No need to save restrictions since we delete everything
            ;; anyway": START nil widens first; otherwise the C's
            ;; `Fdelete_region' is called and a string START is its
            ;; wrong-type error.
            (if (not start)
                (begin (widen) (delete-region (point-min) (point-max)))
                (delete-region start end)))
          (let ((status (apply call-process program infile destination display
                               program-args)))
            (when infile (delete-file infile))
            status))))

    ;;----------------------------------------------------------------
    ;; `process-lines-handling-status' and friends (`subr.el:3482'-`:3513')
    ;;----------------------------------------------------------------
    ;;
    ;; **Placement departure**: Emacs 31 has these in `subr.el', but
    ;; `subr.scm` is *below* this library and cannot reach `call-process`
    ;; - the same wall `call-process-shell-command` and
    ;; `call-shell-region` were placed here for. They are otherwise
    ;; Emacs's line for line: a temporary buffer, `call-process` with the
    ;; buffer as DESTINATION and nil as its INFILE, the status handler
    ;; or the C's "%s exited with status %s" error, then the buffer read
    ;; back a line at a time. `process-lines-ignore-status` passes
    ;; `#'ignore` as Emacs does.
    ;;--------------------------------------------------------------

    (define (process-lines-handling-status program status-handler . args)
      "Execute PROGRAM with ARGS, returning its output as a list of lines.
If STATUS-HANDLER is non-nil, it must be a function with one
argument, which will be called with the exit status of the
program before the output is collected.  If STATUS-HANDLER is
nil, an error is signaled if the program returns with a non-zero
exit status."
      (with-temp-buffer
        (let ((status (apply call-process program #f (current-buffer) #f args)))
          (if status-handler
              (status-handler status)
              (unless (eq? status 0)
                (error "~a exited with status ~a" program status)))
          (goto-char (point-min))
          (let loop ((lines '()))
            (if (not (eobp))
                (let ((line (buffer-substring-no-properties
                             (line-beginning-position)
                             (line-end-position))))
                  ;; The C's `(forward-line 1)` between the reads: it was
                  ;; missing, so the walk never moved and every line was
                  ;; the first one - a call with any output looped.
                  (forward-line 1)
                  (loop (cons line lines)))
                (nreverse lines))))))

    (define (process-lines program . args)
      "Execute PROGRAM with ARGS, returning its output as a list of lines.
Signal an error if the program returns with a non-zero exit status.
Also see `process-lines-ignore-status'."
      (apply process-lines-handling-status program #f args))

    (define (process-lines-ignore-status program . args)
      "Execute PROGRAM with ARGS, returning its output as a list of lines.
The exit status of the program is ignored.
Also see `process-lines'."
      (apply process-lines-handling-status program ignore args))

    ))
