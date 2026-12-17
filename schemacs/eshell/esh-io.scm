(define-library (schemacs eshell esh-io)
  ;; GNU Emacs's `lisp/eshell/esh-io.el' in the file's order: Eshell's
  ;; I/O management - redirections, file handles, targets, buffered
  ;; printing.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;
  ;;   * Options are starred `define-custom' parameters, read by calling
  ;;     `(*eshell-number-of-handles*)'.  The Emacs dynamic internal
  ;;     variables (`eshell-ensure-newline-p', `eshell-current-handles',
  ;;     `eshell--buffered-print-*') are parameters too, named with
  ;;     stars.
  ;;   * A buffer-local variable (`eshell-current-redirections',
  ;;     `eshell-output-file-buffer', `eshell-post-rewrite-command-function')
  ;;     is a parameter plus buffer-local accessor pair under Emacs's
  ;;     name, because Elisp `let'-binds or `setq-local's it.
  ;;   * `eshell-generic-target' and `eshell-function-target' are EIEIO
  ;;     classes (the tree's stand-in for `cl-defstruct'); the generic
  ;;     functions and their methods are `cl-defgeneric'/`cl-defmethod'
  ;;     and dispatch through `(schemacs core eieio)'.
  ;;   * `eshell-interactive-print' (esh-mode.el) and the two esh-cmd
  ;;     functions are seams: parameters installed by the libraries that
  ;;     define them, signalling until then.
  ;;   * `eshell-virtual-targets'' standard names functions defined
  ;;     later in the file; since `define-custom' evaluates its standard
  ;;     when it runs, the lambdas are built there and the helpers are
  ;;     defined below them, which is fine because the lambdas are not
  ;;     called at declaration time.
  ;;   * A symbol target reads and writes the tree's global variable
  ;;     table (`(schemacs data)''s `default-value'/`set-default', its
  ;;     stand-in for Emacs's symbol value cell).  The `t' target is
  ;;     `#t' (the tree's Elisp true).
  ;;   * `eshell-pipe-broken' is a record condition in `esh-util.scm',
  ;;     since the tree has no `define-error'.
  ;;   * `redisplay' is `(schemacs xdisp)'s `redisplay-frames!';
  ;;     `process-tty-name' takes no stream argument here.
  ;;   * `add-function :filter-return (local 'eshell-post-rewrite-command-function)'
  ;;     is written as a buffer-local wrapper installed in
  ;;     `eshell-io-initialize', because nadvice's `(local ...)' place
  ;;     is not carried.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) catch throw while caddr)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run)
          make-obsolete make-obsolete-variable)
    (only (schemacs core syntax-macros)
          when-e unless-e cond-e dolist dotimes)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core rx) rx)
    (only (schemacs core warnings) display-warning)
    (only (schemacs core eieio)
          defclass cl-defgeneric cl-defmethod oref
          eieio-object-p)
    (only (schemacs data) string-to-number aref aset default-value set-default)
    (only (schemacs fns)
          concat mapcar %length %assoc nth nconc nreverse identity)
    ;; ^ `%length' because `length' on a string is this tree's
    ;;   `%length'; `%assoc' because `assoc' here cannot shadow
    ;;   Guile's core one (the `%assq' rule in `fns.scm').
    (only (schemacs subr)
          string-suffix-p add-hook)
    (only (schemacs editfns)
          point point-max goto-char save-excursion
          insert-and-inherit buffer-substring point-marker)
    (only (schemacs buffer)
          current-buffer buffer-live-p set-buffer-modified-p
          set!buffer-read-only buffer-local-value
          set-buffer-local-value! with-current-buffer erase-buffer)
    (only (schemacs marker)
          set-marker marker-buffer marker-position)
    (only (schemacs files)
          get-file-buffer find-file-noselect
          buffer-file-read-only save-buffer kill-buffer)
    (only (schemacs process)
          processp process-live-p process-send-eof
          process-send-string process-send-region process-tty-name)
    (only (schemacs search) looking-at match-string match-end)
    (only (schemacs simple) kill-append kill-new)
    (only (schemacs select) *select-enable-clipboard*)
    (only (schemacs timefns) current-time time-add time-less-p)
    (only (schemacs command) quit-condition?)
    (only (schemacs xdisp) redisplay-frames!)
    (only (schemacs eshell esh-arg)
          eshell-finish-arg eshell-parse-argument-hook
          *eshell-current-argument* *eshell-current-quoted*
          *eshell-current-argument-plain*
          *eshell-term-as-value-function*)
    (only (schemacs eshell esh-util)
          eshell-stringify eshell-condition-case
          make-eshell-pipe-broken))

  (export
   eshell-io-load-hook
   *eshell-number-of-handles*
   *eshell-output-handle*
   *eshell-error-handle*
   *eshell-print-queue-size*
   *eshell-buffered-print-size*
   *eshell-buffered-print-redisplay-throttle*
   *eshell-virtual-targets*
   *eshell-ensure-newline-p*
   eshell-redirection-operators-alist
   *eshell-current-handles*
   eshell-output-file-buffer set!eshell-output-file-buffer
   eshell-print-count
   eshell-current-redirections set!eshell-current-redirections
   *eshell-interactive-print-function*
   *eshell-exit-success-p-function* *eshell-set-exit-info-function*
   *eshell-post-rewrite-command-function*
   eshell-post-rewrite-command-function
   set!eshell-post-rewrite-command-function
   eshell-io-initialize
   eshell-parse-redirection
   eshell-strip-redirections
   eshell--apply-redirections
   eshell-create-handles
   eshell-duplicate-handles
   eshell-protect-handles
   eshell-close-handles
   eshell-close-handle
   eshell-set-output-handle
   eshell-copy-output-handle
   eshell-set-all-output-handles
   eshell-kill-append eshell-clipboard-append
   eshell-interactive-output-p
   *eshell--buffered-print-queue*
   *eshell--buffered-print-current-size*
   *eshell--buffered-print-next-redisplay*
   eshell-print-queue eshell-print-queue-count
   eshell-print eshell-init-print-buffer eshell-flush
   eshell-buffered-print eshell-with-buffered-print
   eshell-error eshell-printn eshell-errorn
   eshell--output-maybe-n eshell-print-maybe-n eshell-error-maybe-n
   eshell-generic-target eshell-generic-target-p
   eshell-generic-target--eieio-childp <eshell-generic-target>
   eshell-function-target eshell-function-target-p
   eshell-function-target--eieio-childp <eshell-function-target>
   eshell-function-target-create
   eshell-function-target-output-function
   eshell-function-target-close-function
   eshell-get-target eshell-close-target eshell-send-eof-to-target
   eshell-output-object-to-target eshell-target-line-oriented-p
   eshell-output-region-to-target
   eshell-output-object eshell-maybe-output-newline
   %eshell-symbol-target-value)

  (begin

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (define (%nil? x)
      (or (not x) (null? x)))

    (defgroup eshell-io ()
      "Eshell's I/O management code provides a scheme for treating many
different kinds of objects -- symbols, files, buffers, etc. -- as
though they were files."
      :tag "I/O management"
      :group 'eshell)

    ;;----------------------------------------------------------------
    ;; User Variables
    ;;----------------------------------------------------------------

    (define-custom eshell-io-load-hook '()
      "A hook that gets run when `eshell-io' is loaded."
      :version "24.1"                    ; removed eshell-io-initialize
      :type 'hook
      :group 'eshell-io)

    (define-custom *eshell-number-of-handles* 3
      "The number of file handles that eshell supports.
Currently this is standard input, output and error.  But even all of
these Emacs does not currently support with asynchronous processes
\\(which is what eshell uses so that you can continue doing work in
other buffers)."
      :type 'integer
      :group 'eshell-io)

    (define-custom *eshell-output-handle* 1
      "The index of the standard output handle."
      :type 'integer
      :group 'eshell-io)

    (define-custom *eshell-error-handle* 2
      "The index of the standard error handle."
      :type 'integer
      :group 'eshell-io)

    (define-custom *eshell-print-queue-size* 5
      "The size of the print queue, for doing buffered printing.
This variable is obsolete.  You should use `eshell-buffered-print-size'
instead."
      :type 'integer
      :group 'eshell-io)
    (make-obsolete-variable '*eshell-print-queue-size*
                            '*eshell-buffered-print-size* "30.1")

    (define-custom *eshell-buffered-print-size* 2048
      "The size of the print queue in characters, for doing buffered printing.
Larger values for this option will generally result in faster execution
by reducing the overhead associated with each print operation, but will
increase the time it takes to see any progress in the output; smaller
values will do the reverse."
      :type 'integer
      :group 'eshell-io
      :version "30.1")

    (define-custom *eshell-buffered-print-redisplay-throttle* 0.025
      "The minimum time in seconds between redisplays when using buffered printing.
If nil, don't redisplay while printing."
      :type '(choice number
                     (const :tag "Don't redisplay" nil))
      :group 'eshell-io
      :version "30.1")

    ;; Seams installed by the libraries named below.
    (define *eshell-interactive-print-function*
      (make-parameter
       (lambda (string)
         (error "eshell-interactive-print is not ported"))))

    (define *eshell-exit-success-p-function*
      (make-parameter
       (lambda ()
         (error "eshell-exit-success-p is not ported"))))

    (define *eshell-set-exit-info-function*
      (make-parameter
       (lambda (status . rest)
         (error "eshell-set-exit-info is not ported"))))

    (define-custom *eshell-virtual-targets*
      (list
       ;; The literal string "/dev/null" is intentional here.  It just
       ;; provides compatibility so that users can redirect to
       ;; "/dev/null" no matter the actual value of `null-device'.
       (list "/dev/null"
             (lambda (_mode) (throw 'eshell-null-device #t))
             #t)
       (list "/dev/eshell"
             (lambda (string)
               ((*eshell-interactive-print-function*) string))
             #f)
       (list "/dev/kill"
             (lambda (mode)
               (when (eq? mode 'overwrite)
                 (kill-new ""))
               eshell-kill-append)
             #t)
       (list "/dev/clip"
             (lambda (mode)
               (when (eq? mode 'overwrite)
                 (parameterize ((*select-enable-clipboard* #t))
                   (kill-new "")))
               eshell-clipboard-append)
             #t))
      "Map virtual devices name to Emacs Lisp functions.
Each member is of the following form:

  (FILENAME OUTPUT-FUNCTION [PASS-MODE])

When the user specifies FILENAME as a redirection target, Eshell will
repeatedly call the OUTPUT-FUNCTION with the redirected output as
strings.  OUTPUT-FUNCTION can also be an `eshell-generic-target'
instance.  In this case, Eshell will repeatedly call the function in the
`output-function' slot with the string output; once the redirection has
completed, Eshell will then call the function in the `close-function'
slot, passing the exit status of the redirected command.

If PASS-MODE is non-nil, Eshell will pass the redirection mode as an
argument (which is the symbol `overwrite', `append' or `insert') to
OUTPUT-FUNCTION, which should return the real output function (either an
ordinary function or `eshell-generic-target' as described above)."
      :version "30.1"
      :type '(repeat
              (list (string :tag "Target")
                    function
                    (choice (const :tag "Func returns output-func" t)
                            (const :tag "Func is output-func" nil))))
      :risky #t
      :group 'eshell-io)

    ;; `eshell-pipe-broken' is defined in `esh-util.scm' (the tree has
    ;; no `define-error'); its record constructor is imported above.

    (define *eshell-ensure-newline-p* (make-parameter #f))
    ;; ^ "If non-nil, ensure that a newline is emitted after a Lisp form.
    ;; This can be changed by Lisp forms that are evaluated from the
    ;; Eshell command line.  This behavior only applies to line-oriented
    ;; output targets (see `eshell-target-line-oriented-p')."

    ;;----------------------------------------------------------------
    ;; Internal Variables
    ;;----------------------------------------------------------------

    (define eshell-redirection-operators-alist
      '(("<" . input)                  ; FIXME: Not supported yet.
        (">" . overwrite)
        (">>" . append)
        (">>>" . insert)))
    ;; ^ "An association list of redirection operators to symbols
    ;; describing the mode, e.g. for using with `eshell-get-target'."

    (define *eshell-current-handles* (make-parameter #f))

    (define (eshell-output-file-buffer . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-output-file-buffer #f)))
    (define (set!eshell-output-file-buffer value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-output-file-buffer value)))

    (define eshell-print-count #f)
    (define (eshell-current-redirections . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-current-redirections #f)))
    (define (set!eshell-current-redirections value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-current-redirections value)))

    (define *eshell-post-rewrite-command-function* (make-parameter identity))
    (define (eshell-post-rewrite-command-function . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-post-rewrite-command-function
                            (*eshell-post-rewrite-command-function*))))
    (define (set!eshell-post-rewrite-command-function value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-post-rewrite-command-function
                                 value)))

    ;;----------------------------------------------------------------
    ;; Functions
    ;;----------------------------------------------------------------

    (define (eshell-io-initialize)      ;Called from `eshell-mode' via intern-soft!
      "Initialize the I/O subsystem code."
      (add-hook eshell-parse-argument-hook
                eshell-parse-redirection #f #t)
      ;; `(make-local-variable 'eshell-current-redirections)':
      ;; the slot is made local in this buffer with its nil value.
      (set!eshell-current-redirections #f)
      (add-hook 'eshell-pre-rewrite-command-hook
                eshell-strip-redirections #f #t)
      ;; `(add-function :filter-return (local 'eshell-post-rewrite-command-function)
      ;;   #'eshell--apply-redirections)': nadvice's `(local ...)' place
      ;; is not carried, so install the wrapper in the buffer-local slot.
      (let ((old (eshell-post-rewrite-command-function)))
        (set!eshell-post-rewrite-command-function
         (lambda (cmd) (eshell--apply-redirections (old cmd))))))

    (define (%match-string-or n default)
      (let ((v (match-string n)))
        (if v v default)))

    (define (eshell-parse-redirection)
      "Parse an output redirection, such as `2>' or `>&'."
      (if (or (%non-nil? (*eshell-current-quoted*))
              (%non-nil? (*eshell-current-argument-plain*)))
          #f
        (cond
         ;; Copying a handle (e.g. `2>&1').
         ((looking-at (rx (? (group digit))
                          (group (or "<" ">"))
                          "&" (group digit)
                          (* (syntax whitespace))))
          (let ((source (string-to-number (%match-string-or 1 "1")))
                (mode (let ((cell (%assoc (match-string 2)
                                          eshell-redirection-operators-alist)))
                        (and cell (cdr cell))))
                (target (string-to-number (match-string 3))))
            (when (eq? mode 'input)
              (error "Eshell does not support input redirection"))
            (goto-char (match-end 0))
            (eshell-finish-arg (list 'eshell-copy-output-handle
                                     source target))))
         ;; Shorthand for redirecting both stdout and stderr (e.g. `&>').
         ((looking-at (rx (or (seq (group (** 1 3 ">")) "&")
                              (seq "&" (group-n 1 (** 1 3 ">"))))
                          (* (syntax whitespace))))
          (if (%non-nil? (*eshell-current-argument*))
              (eshell-finish-arg)
            (begin
              (goto-char (match-end 0))
              (eshell-finish-arg
               (let* ((ms (match-string 1))
                      (cell (%assoc ms eshell-redirection-operators-alist))
                      (mode (and cell (cdr cell))))
                 (list 'eshell-set-all-output-handles
                       (list 'quote mode)))))))
         ;; Shorthand for piping both stdout and stderr (i.e. `|&').
         ((looking-at (rx "|&" (* (syntax whitespace))))
          (if (%non-nil? (*eshell-current-argument*))
              (eshell-finish-arg)
            (begin
              (goto-char (match-end 0))
              (eshell-finish-arg
               '(eshell-copy-output-handle eshell-error-handle
                                           eshell-output-handle)
               '(eshell-operator "|")))))
         ;; Regular redirecting (e.g. `2>').
         ((looking-at (rx (? (group digit))
                          (group (or "<" (** 1 3 ">")))
                          (* (syntax whitespace))))
          (if (%non-nil? (*eshell-current-argument*))
              (eshell-finish-arg)
            (let* ((ms1 (match-string 1))
                   (source (if ms1
                               (string-to-number ms1)
                               (*eshell-output-handle*)))
                   (cell (%assoc (match-string 2)
                                 eshell-redirection-operators-alist))
                   (mode (and cell (cdr cell))))
              (when (eq? mode 'input)
                (error "Eshell does not support input redirection"))
              (goto-char (match-end 0))
              (eshell-finish-arg
               ;; Note: the target will be set later by
               ;; `eshell-strip-redirections'.
               (list 'eshell-set-output-handle
                     source (list 'quote mode))))))
         (else #f))))

    (define (eshell-strip-redirections terms)
      "Rewrite any output redirections in TERMS."
      (set!eshell-current-redirections (list #t))
      (let ((tl terms)
            (tt (cdr terms)))
        (while (%non-nil? tt)
          (cond
           ;; Strip `eshell-copy-output-handle'.
           ((and (pair? (car tt))
                 (eq? (caar tt) 'eshell-copy-output-handle))
            (nconc (eshell-current-redirections) (list (car tt)))
            (set-cdr! tl (cddr tt))
            (set! tt (cdr tt)))
           ;; Strip `eshell-set-output-handle' or
           ;; `eshell-set-all-output-handles' and the term immediately
           ;; after (the redirection target).
           ((and (pair? (car tt))
                 (memq (caar tt) '(eshell-set-output-handle
                                   eshell-set-all-output-handles)))
            (unless (pair? (cdr tt))
              (error "Missing redirection target"))
            (nconc (eshell-current-redirections)
                   (list (list 'ignore
                               (append (car tt)
                                       (list ((*eshell-term-as-value-function*)
                                              (cadr tt)))))))
            (set-cdr! tl (cddr tt))
            (set! tt (cddr tt)))
           (else
            (set! tt (cdr tt))
            (set! tl (cdr tl)))))
        (let ((redirs (cdr (eshell-current-redirections))))
          (set!eshell-current-redirections redirs)
          redirs)))

    (define (eshell--apply-redirections cmd)
      "Apply any redirection which were specified for COMMAND."
      (let ((redirs (eshell-current-redirections)))
        (if (%non-nil? redirs)
            (append (list 'progn) redirs (list cmd))
            cmd)))

    (define (eshell-create-handles stdout output-mode . rest)
      "Create a new set of file handles for a command.
The default target for standard output and standard error will
go to STDOUT and STDERR, respectively.  OUTPUT-MODE and
ERROR-MODE are either `overwrite', `append' or `insert'; a nil
value of mode defaults to `insert'.

The result is a vector of file handles.  Each handle is of the form:

  ((TARGETS . REF-COUNT) DEFAULT)

TARGETS is a list of destinations for output.  REF-COUNT is the
number of references to this handle (initially 1); see
`eshell-protect-handles' and `eshell-close-handles'.  DEFAULT is
non-nil if handle has its initial default value (always t after
calling this function)."
      (let* ((stderr (and (pair? rest) (car rest)))
             (error-mode (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (handles (make-vector (*eshell-number-of-handles*) #f))
             (output-target
              (let ((target (eshell-get-target stdout output-mode)))
                (cons (if (%non-nil? target) (list target) '()) 1)))
             (error-target
              (if (%non-nil? stderr)
                  (let ((target (eshell-get-target stderr error-mode)))
                    (cons (if (%non-nil? target) (list target) '()) 1))
                  (begin
                    (set-cdr! output-target (+ (cdr output-target) 1))
                    output-target))))
        (aset handles (*eshell-output-handle*) (list output-target #t))
        (aset handles (*eshell-error-handle*) (list error-target #t))
        handles))

    (define (eshell-duplicate-handles handles . rest)
      "Create a duplicate of the file handles in HANDLES.
This uses the targets of each handle in HANDLES, incrementing its
reference count by one.  These targets are shared between the original
set of handles and the new one, so the targets are only closed when the
reference count drops to 0 (see `eshell-close-handles').

This function also sets the DEFAULT field for each handle to
t (see `eshell-create-handles').  Unlike the targets, this value
is not shared with the original handles."
      (let ((steal-p (if (pair? rest) (car rest) #f)))
        (let ((dup-handles (make-vector (*eshell-number-of-handles*) #f)))
          (dotimes (idx (*eshell-number-of-handles*))
            (let ((handle (aref handles idx)))
              (when handle
                (unless (%non-nil? steal-p)
                  (set-cdr! (car handle) (+ (cdr (car handle)) 1)))
                (aset dup-handles idx (list (car handle) #t)))))
          dup-handles)))

    (define (eshell-protect-handles handles)
      "Protect the handles in HANDLES from a being closed."
      (dotimes (idx (*eshell-number-of-handles*))
        (let ((handle (aref handles idx)))
          (when handle
            (set-cdr! (car handle) (+ (cdr (car handle)) 1)))))
      handles)

    (define (eshell-close-handles . args)
      "Close all of the current HANDLES, taking refcounts into account.
If HANDLES is nil, use `eshell-current-handles'."
      (let* ((handles (if (pair? args) (car args) #f))
             (obsolete-1 (if (and (pair? args) (pair? (cdr args)))
                             (cadr args) #f))
             (obsolete-2 (if (and (pair? args) (pair? (cdr args))
                                  (pair? (cddr args)))
                             (caddr args) #f)))
        (when (or (%non-nil? obsolete-1) (%non-nil? obsolete-2)
                  (number? handles))
          ;; In addition to setting the advertised calling convention,
          ;; warn if we get here.  A caller may have called with the
          ;; right number of arguments but the wrong type.
          (display-warning '(eshell close-handles)
                           "Called `eshell-close-handles' with obsolete arguments")
          ;; Here, HANDLES is really the exit code.
          (when (or (%non-nil? handles) (%non-nil? obsolete-1))
            ((*eshell-set-exit-info-function*)
             (if (%non-nil? handles) handles 0)
             (and (pair? obsolete-1) (pair? (cdr obsolete-1))
                  (cadr obsolete-1))))
          (set! handles obsolete-2))
        (let ((handles (if (%non-nil? handles)
                           handles
                           (*eshell-current-handles*)))
              (succeeded ((*eshell-exit-success-p-function*))))
          (dotimes (idx (*eshell-number-of-handles*))
            (eshell-close-handle (aref handles idx) succeeded)))))

    (define (eshell-close-handle handle status)
      "Close a single HANDLE, taking refcounts into account.
This will pass STATUS to each target for the handle, which should
be a non-nil value on successful termination."
      (when handle
        (cl-assert (> (cdar handle) 0)
                   "Attempted to close a handle with 0 references")
        (when (and (> (cdar handle) 0)
                   (let ((new-count (- (cdar handle) 1)))
                     (set-cdr! (car handle) new-count)
                     (= new-count 0)))
          (dolist (target (or (caar handle) '()))
            (eshell-close-target target status))
          (set-car! (car handle) '()))))

    (define (eshell-set-output-handle index mode . rest)
      "Set handle INDEX for the current HANDLES to point to TARGET using MODE.
If HANDLES is nil, use `eshell-current-handles'.

If the handle is currently set to its default value (see
`eshell-create-handles'), this will overwrite the targets with
the new target.  Otherwise, it will append the new target to the
current list of targets."
      (let ((target (and (pair? rest) (car rest)))
            (handles (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (when (%non-nil? target)
          (let* ((handles (if (%non-nil? handles)
                              handles
                              (*eshell-current-handles*)))
                 (handle (or (aref handles index)
                             (aset handles index (list (cons '() 1) #f))))
                 (defaultp (cadr handle)))
            (when (%non-nil? defaultp)
              (set-cdr! (car handle) (- (cdar handle) 1))
              (set-car! handle (cons '() 1)))
            (let ((current (caar handle))
                  (where (eshell-get-target target mode)))
              (when (and (%non-nil? where)
                         (not (member where current)))
                (set-car! (car handle) (append current (list where)))))
            (set-car! (cdr handle) #f)))))

    (define (eshell-copy-output-handle index index-to-copy . rest)
      "Copy the handle INDEX-TO-COPY to INDEX for the current HANDLES.
If HANDLES is nil, use `eshell-current-handles'."
      (let* ((handles (if (pair? rest) (car rest) #f))
             (handles (if (%non-nil? handles)
                          handles
                          (*eshell-current-handles*)))
             (handle-to-copy (car (aref handles index-to-copy))))
        (when (%non-nil? handle-to-copy)
          (set-cdr! handle-to-copy (+ (cdr handle-to-copy) 1)))
        (eshell-close-handle (aref handles index) #f)
        (set-car! (aref handles index) handle-to-copy)))

    (define (eshell-set-all-output-handles mode . rest)
      "Set output and error HANDLES to point to TARGET using MODE.
If HANDLES is nil, use `eshell-current-handles'."
      (let ((target (and (pair? rest) (car rest)))
            (handles (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (eshell-set-output-handle (*eshell-output-handle*) mode target handles)
        (eshell-copy-output-handle (*eshell-error-handle*)
                                   (*eshell-output-handle*)
                                   handles)))

    (define (eshell-kill-append string)
      "Call `kill-append' with STRING, if it is indeed a string."
      (if (string? string)
          (kill-append string #f)
          #f))

    (define (eshell-clipboard-append string)
      "Call `kill-append' with STRING, if it is indeed a string."
      (if (string? string)
          (parameterize ((*select-enable-clipboard* #t))
            (kill-append string #f))
          #f))

    (define (eshell-interactive-output-p . rest)
      "Return non-nil if the specified handle is bound for interactive display.
HANDLES is the set of handles to check; if nil, use
`eshell-current-handles'.

INDEX is the handle index to check.  If nil, check
`eshell-output-handle'.  If `all', check both
`eshell-output-handle' and `eshell-error-handle'."
      (let ((index (and (pair? rest) (car rest)))
            (handles (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((handles (if (%non-nil? handles)
                           handles
                           (*eshell-current-handles*)))
              (index (if (%non-nil? index)
                         index
                         (*eshell-output-handle*))))
          (if (eq? index 'all)
              (and (equal? (caar (aref handles (*eshell-output-handle*)))
                           (list #t))
                   (equal? (caar (aref handles (*eshell-error-handle*)))
                           (list #t)))
              (equal? (caar (aref handles index)) (list #t))))))

    (define *eshell--buffered-print-queue* (make-parameter '()))
    (define *eshell--buffered-print-current-size* (make-parameter 0))
    (define *eshell--buffered-print-next-redisplay* (make-parameter #f))

    (define eshell-print-queue #f)
    (make-obsolete-variable 'eshell-print-queue
                            '*eshell--buffered-print-queue* "30.1")
    (define eshell-print-queue-count -1)
    (make-obsolete-variable 'eshell-print-queue-count
                            '*eshell--buffered-print-current-size* "30.1")

    (define (eshell-print object)
      "Output OBJECT to the standard output handle."
      (eshell-output-object object (*eshell-output-handle*)))

    (define (eshell-init-print-buffer)
      "Initialize the buffered printing queue."
      (*eshell--buffered-print-queue* '())
      (*eshell--buffered-print-current-size* 0))
    (make-obsolete 'eshell-init-print-buffer 'eshell-with-buffered-print "30.1")

    (define (eshell-flush . rest)
      "Flush out any text that has been queued for printing.
When printing interactively, this will call `redisplay' every
`eshell-buffered-print-redisplay-throttle' seconds so that the user can
see the progress.  If REDISPLAY-NOW is non-nil, call `redisplay' for
interactive output even if the throttle would otherwise prevent it."
      (let ((redisplay-now (and (pair? rest) (car rest))))
        (when (%non-nil? (*eshell--buffered-print-queue*))
          (eshell-print (apply concat (*eshell--buffered-print-queue*)))
          ;; When printing interactively (see `eshell-with-buffered-print'),
          ;; periodically redisplay so the user can see some progress.
          (when (and (%non-nil? (*eshell--buffered-print-next-redisplay*))
                     (or (%non-nil? redisplay-now)
                         (time-less-p (*eshell--buffered-print-next-redisplay*)
                                      (current-time))))
            (redisplay-frames!)
            (*eshell--buffered-print-next-redisplay*
             (time-add (*eshell--buffered-print-next-redisplay*)
                       (*eshell-buffered-print-redisplay-throttle*))))
          (*eshell--buffered-print-queue* '())
          (*eshell--buffered-print-current-size* 0))))

    (define (eshell-buffered-print . strings)
      "A buffered print -- *for strings only*.
When the buffer exceeds `eshell-buffered-print-size' in characters, this
will flush it using `eshell-flush' (which see)."
      (*eshell--buffered-print-queue*
       (nconc (*eshell--buffered-print-queue*) strings))
      (*eshell--buffered-print-current-size*
       (+ (*eshell--buffered-print-current-size*)
          (apply + (mapcar %length strings))))
      (when (> (*eshell--buffered-print-current-size*)
               (*eshell-buffered-print-size*))
        (eshell-flush)))

    ;; "Initialize buffered printing for Eshell, and then evaluate BODY.
    ;; Within BODY, call `eshell-buffered-print' to perform output."
    (define-syntax eshell-with-buffered-print
      (syntax-rules ()
        ((_ body ...)
         (parameterize ((*eshell--buffered-print-queue* '())
                        (*eshell--buffered-print-current-size* 0)
                        (*eshell--buffered-print-next-redisplay*
                         (let ((throttle
                                (*eshell-buffered-print-redisplay-throttle*)))
                           (and (%non-nil? throttle)
                                (eshell-interactive-output-p)
                                (time-add (current-time) throttle)))))
           (dynamic-wind
             (lambda () #f)
             (lambda () body ...)
             (lambda () (eshell-flush)))))))

    (define (eshell-error object)
      "Output OBJECT to the standard error handle."
      (eshell-output-object object (*eshell-error-handle*)))

    (define (eshell-printn object)
      "Output OBJECT followed by a newline to the standard output handle."
      (eshell-print object)
      (eshell-print "\n"))

    (define (eshell-errorn object)
      "Output OBJECT followed by a newline to the standard error handle."
      (eshell-error object)
      (eshell-error "\n"))

    (define (eshell--output-maybe-n object handle)
      "Output OBJECT to HANDLE.
For any line-oriented output targets on HANDLE, ensure the output
ends in a newline."
      (eshell-output-object object handle)
      (when (and (%non-nil? (*eshell-ensure-newline-p*))
                 (not (and (string? object)
                           (string-suffix-p "\n" object))))
        (eshell-maybe-output-newline handle)))

    (define (eshell-print-maybe-n object)
      "Output OBJECT to the standard output handle.
For any line-oriented output targets, ensure the output ends in a
newline."
      (eshell--output-maybe-n object (*eshell-output-handle*)))

    (define (eshell-error-maybe-n object)
      "Output OBJECT to the standard error handle.
For any line-oriented output targets, ensure the output ends in a
newline."
      (eshell--output-maybe-n object (*eshell-error-handle*)))

    ;; `cl-defstruct' as EIEIO classes: `eshell-generic-target' is the
    ;; empty base class, `eshell-function-target' its one subclass.
    (defclass eshell-generic-target () ())

    (defclass eshell-function-target (eshell-generic-target)
      ((output-function :initarg :output-function :initform #f)
       (close-function :initarg :close-function :initform #f)))

    ;; Emacs `cl-defstruct' predicates accept subclasses (measured:
    ;; `(eshell-generic-target-p (eshell-function-target-create ...))' is
    ;; t); the EIEIO shim's generated `NAME-p' is exact-class, so the
    ;; generic-target predicate is the child predicate.
    (set! eshell-generic-target-p eshell-generic-target--eieio-childp)

    (define (eshell-function-target-create output-function . rest)
      "Create an `eshell-function-target' calling OUTPUT-FUNCTION."
      (eshell-function-target
       ':output-function output-function
       ':close-function (if (pair? rest) (car rest) #f)))

    (define (eshell-function-target-output-function target)
      (oref target output-function))
    (define (eshell-function-target-close-function target)
      (oref target close-function))

    (cl-defgeneric eshell-get-target (raw-target &optional _mode)
      "Convert RAW-TARGET, which is a raw argument, into a valid output target.
MODE is either `overwrite', `append' or `insert'; if it is omitted or nil,
it defaults to `insert'."
      (error "Invalid redirection target: ~a" (eshell-stringify raw-target)))

    (cl-defmethod eshell-get-target ((raw-target string) &optional mode)
      "Convert a string RAW-TARGET into a valid output target using MODE.
If TARGET is a virtual target (see `eshell-virtual-targets'),
return an `eshell-generic-target' instance; otherwise, return a
marker for a file named TARGET."
      (let ((mode (if (%non-nil? mode) mode 'insert)))
        (let ((redir (%assoc raw-target (*eshell-virtual-targets*))))
          (if (%non-nil? redir)
              (let ((target #f))
                (catch 'eshell-null-device
                  (lambda ()
                    (set! target
                          (if (%non-nil? (nth 2 redir))
                              ((nth 1 redir) mode)
                              (nth 1 redir)))
                    (unless (eshell-generic-target-p target)
                      (set! target (eshell-function-target-create target)))
                    #f)
                  (lambda args #f))
                target)
              (let ((exists (get-file-buffer raw-target))
                    (buf (find-file-noselect raw-target #t)))
                (with-current-buffer buf
                  (when (buffer-file-read-only (current-buffer))
                    (error "Cannot write to read-only file `~a'" raw-target))
                  (set!buffer-read-only (current-buffer) #f)
                  (set!eshell-output-file-buffer
                   (if (eq? exists buf) 0 #t))
                  (cond ((eq? mode 'overwrite)
                         (erase-buffer))
                        ((eq? mode 'append)
                         (goto-char (point-max))))
                  (point-marker)))))))

    (cl-defmethod eshell-get-target ((raw-target buffer) &optional mode)
      "Convert a buffer RAW-TARGET into a valid output target using MODE.
This returns a marker for that buffer."
      (with-current-buffer raw-target
        (cond ((eq? mode 'overwrite)
               (erase-buffer))
              ((eq? mode 'append)
               (goto-char (point-max))))
        (point-marker)))

    (define (%eshell-symbol-target-value symbol)
      ;; GNU Emacs's `symbol-value' for a symbol output target: the
      ;; tree's global variable table is the symbol value cell.
      (default-value symbol))

    (cl-defmethod eshell-get-target ((raw-target symbol) &optional mode)
      "Convert a symbol RAW-TARGET into a valid output target using MODE.
This returns RAW-TARGET, with its value initialized to nil if MODE is
`overwrite'."
      (when (eq? mode 'overwrite)
        (set-default raw-target #f))
      raw-target)

    (cl-defmethod eshell-get-target ((raw-target (eql #t)) &optional _mode)
      "Convert a `t' RAW-TARGET into a valid output target.
This just returns RAW-TARGET."
      raw-target)

    (cl-defmethod eshell-get-target ((raw-target process) &optional _mode)
      "Convert a process RAW-TARGET into a valid output target.
This just returns RAW-TARGET."
      raw-target)

    (cl-defmethod eshell-get-target ((raw-target marker) &optional _mode)
      "Convert a marker RAW-TARGET into a valid output target.
This just returns RAW-TARGET."
      raw-target)

    (cl-defgeneric eshell-close-target (target status)
      "Close an output TARGET, passing STATUS as the result.
STATUS should be non-nil on successful termination of the output.")

    (cl-defmethod eshell-close-target ((_target symbol) _status)
      "Close a symbol TARGET."
      #f)

    (cl-defmethod eshell-close-target ((_target (eql #t)) _status)
      "Close a `t' TARGET."
      #f)

    (cl-defmethod eshell-close-target ((target marker) status)
      "Close a marker TARGET.
If TARGET was created from a file name, save and kill the buffer.
If status is nil, prompt before killing."
      (when (buffer-live-p (marker-buffer target))
        (with-current-buffer (marker-buffer target)
          (when (%non-nil? (eshell-output-file-buffer))
            (save-buffer)
            (when (eq? (eshell-output-file-buffer) #t)
              (unless (%non-nil? status)
                (set-buffer-modified-p #f))
              (kill-buffer))))))

    (cl-defmethod eshell-close-target ((target process) _status)
      "Close a process TARGET."
      ;; According to POSIX.1-2017, section 11.1.9, when communicating via
      ;; terminal, sending EOF causes all bytes waiting to be read to be
      ;; sent to the process immediately.  Thus, if there are any bytes
      ;; waiting, we need to send EOF twice: once to flush the buffer, and
      ;; a second time to cause the next read() to return a size of 0,
      ;; indicating end-of-file to the reading process.  However, some
      ;; platforms (e.g. Solaris) actually require sending a *third* EOF.
      ;; Since sending extra EOFs to a running process is a no-op, we'll
      ;; just send the maximum we'd ever need.  See bug#56025 for further
      ;; details.
      (catch 'done
        (lambda ()
          (dotimes (_ (if (%non-nil? (process-tty-name target)) 3 1))
            (unless (process-live-p target)
              (throw 'done #f))
            (process-send-eof target)))
        (lambda args #f)))

    (cl-defmethod eshell-close-target ((target eshell-function-target) status)
      "Close an Eshell function TARGET."
      (let ((close-function (eshell-function-target-close-function target)))
        (when (%non-nil? close-function)
          (close-function status))))

    (cl-defgeneric eshell-send-eof-to-target (target)
      "Send end-of-file to TARGET.
By default, this is equivalent to `eshell-close-target' with nil status."
      (eshell-close-target target #f))

    (cl-defmethod eshell-send-eof-to-target ((target process))
      "Send end-of-file to a TARGET process."
      (process-send-eof target))

    (cl-defgeneric eshell-output-object-to-target (object target)
      "Output OBJECT to TARGET.
Returns what was actually sent, or nil if nothing was sent.")

    (cl-defmethod eshell-output-object-to-target (object (_target (eql #t)))
      "Output OBJECT to the display."
      (let ((object (eshell-stringify object)))
        ((*eshell-interactive-print-function*) object)))

    (cl-defmethod eshell-output-object-to-target (object (target symbol))
      "Output OBJECT to the value of the symbol TARGET."
      (let ((value (%eshell-symbol-target-value target)))
        (if (%nil? value)
            (begin
              (set-default target object)
              object)
            (let ((object (eshell-stringify object)))
              (let ((old (if (string? value)
                             value
                             (eshell-stringify value))))
                (let ((new (concat old object)))
                  (set-default target new)
                  object))))))

    (cl-defmethod eshell-output-object-to-target (object (target marker))
      "Output OBJECT to the marker TARGET."
      (when (buffer-live-p (marker-buffer target))
        (with-current-buffer (marker-buffer target)
          (let ((moving (= (point) (marker-position target))))
            (save-excursion
              (goto-char target)
              (let ((object (if (string? object)
                                object
                                (eshell-stringify object))))
                (insert-and-inherit object)
                (set-marker target (point-marker))))
            (when moving
              (goto-char target)))))
      object)

    (cl-defmethod eshell-output-object-to-target (object (target process))
      "Output OBJECT to the process TARGET."
      (let ((object (if (string? object)
                        object
                        (eshell-stringify object))))
        (guard (e ((quit-condition? e) (raise e))
                  (else
                   (raise (make-eshell-pipe-broken target))))
          (process-send-string target object))
        object))

    (cl-defmethod eshell-output-object-to-target
      (object (target eshell-function-target))
      "Output OBJECT to the Eshell function TARGET."
      ((eshell-function-target-output-function target) object))

    (cl-defgeneric eshell-target-line-oriented-p (_target)
      "Return non-nil if the specified TARGET is line-oriented.
Line-oriented targets are those that expect a newline after
command output when `eshell-ensure-newline-p' is non-nil."
      #f)

    (cl-defmethod eshell-target-line-oriented-p ((_target (eql #t)))
      "Return non-nil to indicate that the display is line-oriented."
      #t)

    (cl-defgeneric eshell-output-region-to-target (start end target)
      "Output the region from START to END to TARGET."
      (eshell-output-object-to-target (buffer-substring start end) target))

    (cl-defmethod eshell-output-region-to-target
      (start end (target process))
      "Output the region from START to END to the process TARGET."
      (guard (e ((quit-condition? e) (raise e))
                (else
                 (raise (make-eshell-pipe-broken target))))
        (process-send-region target start end))
      #f)

    (define (eshell-output-object object . rest)
      "Insert OBJECT, using HANDLE-INDEX specifically.
If HANDLE-INDEX is nil, output to `eshell-output-handle'.
HANDLES is the set of file handles to use; if nil, use
`eshell-current-handles'."
      (let* ((handle-index (and (pair? rest) (car rest)))
             (handles (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (handles (if (%non-nil? handles)
                          handles
                          (*eshell-current-handles*)))
             (index (if (%non-nil? handle-index)
                        handle-index
                        (*eshell-output-handle*)))
             (targets (caar (aref handles index))))
        (dolist (target (or targets '()))
          (eshell-output-object-to-target object target))))

    (define (eshell-maybe-output-newline . rest)
      "Maybe insert a newline, using HANDLE-INDEX specifically.
This inserts a newline for all line-oriented output targets.

If HANDLE-INDEX is nil, output to `eshell-output-handle'.
HANDLES is the set of file handles to use; if nil, use
`eshell-current-handles'."
      (let* ((handle-index (and (pair? rest) (car rest)))
             (handles (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (handles (if (%non-nil? handles)
                          handles
                          (*eshell-current-handles*)))
             (index (if (%non-nil? handle-index)
                        handle-index
                        (*eshell-output-handle*)))
             (targets (caar (aref handles index))))
        (dolist (target (or targets '()))
          (when (eshell-target-line-oriented-p target)
            (eshell-output-object-to-target "\n" target)))))))
