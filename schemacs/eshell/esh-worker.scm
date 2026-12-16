(define-library (schemacs eshell esh-worker)
  ;; GNU Emacs 32's `lisp/eshell/esh-worker.el', in the file's order:
  ;; Lisp-based pipe targets ("workers") for Eshell.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;
  ;;   * `cl-defstruct' is written with the EIEIO `defclass' shim
  ;;     (`(schemacs core eieio)'): the structs are EIEIO classes so that
  ;;     `cl-defgeneric'/`cl-defmethod' can dispatch on them, their
  ;;     predicates accept subclasses as `cl-defstruct''s do, and
  ;;     `setf' on a slot accessor is registered through gv.
  ;;   * `eshell-complex-commands' is esh-cmd.el's defcustom, but
  ;;     esh-cmd requires this library, so its storage lives here (the
  ;;     Eshell ports' placement pattern) until esh-cmd imports and
  ;;     re-exports it.
  ;;   * `eshell-kill-process-function' is declared by Emacs with
  ;;     `declare-function' ("esh-proc"); it is imported here directly.
  ;;   * `eshell-set-exit-info' (esh-cmd) is called through esh-io's
  ;;     `*eshell-set-exit-info-function*' seam.
  ;;   * `eshell-current-handles' and `eshell-ensure-newline-p' are
  ;;     parameters here, so Emacs's `let' bindings are `parameterize'.
  ;;   * `generate-new-buffer' takes its optional INHIBIT-BUFFER-HOOKS
  ;;     argument (unused, there are no buffer hooks) so the source's
  ;;     `(generate-new-buffer " *eshell-worker*" t)' keeps its shape.
  ;;   * Keywords are quoted as data, as everywhere in this tree.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros) push when-e unless-e)
    (only (schemacs core subr-x) when-let*)
    (only (schemacs core eieio)
          defclass cl-defgeneric cl-defmethod oref oset)
    (only (schemacs core gv) gv-define-simple-setter setf)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs data) functionp)
    (only (schemacs fns)
          concat length> nreverse string-search symbol-name)
    (only (schemacs subr) error-message-string)
    (only (schemacs editfns) format insert buffer-string)
    (only (schemacs buffer)
          current-buffer with-current-buffer bufferp generate-new-buffer
          buffer-local-value set-buffer-local-value!)
    (only (schemacs eshell esh-util)
          eshell-condition-case eshell-convert-args eshell-mark-numeric-string
          eshell-stringify make-eshell-pipe-broken
          eshell-task-p eshell-task-status eshell-task-active-p)
    (only (schemacs eshell esh-arg) eshell-concat)
    (only (schemacs eshell esh-io)
          *eshell-current-handles* *eshell-ensure-newline-p*
          *eshell-set-exit-info-function*
          eshell-duplicate-handles eshell-close-handles
          eshell-print-maybe-n eshell-errorn
          eshell-get-target eshell-close-target
          eshell-output-object-to-target)
    (only (schemacs eshell esh-proc) eshell-kill-process-function))

  (export
   eshell-worker-initialize
   eshell-complex-commands
   set!eshell-complex-commands
   *eshell-complex-commands*
   <eshell-worker>
   eshell-worker-create eshell-worker-p
   eshell-worker-status
   eshell-worker-eshell-buffer
   eshell-worker-output-handles
   eshell-worker-ensure-newline-p
   eshell-get-pipe
   eshell-worker-name
   <eshell-accumulate-worker>
   eshell-accumulate-worker-create eshell-accumulate-worker-p
   eshell-accumulate-worker-function
   eshell-accumulate-worker-buffer-or-value
   eshell--apply-print
   eshell/accumulate
   <eshell-map-lines-worker>
   eshell-map-lines-worker-create eshell-map-lines-worker-p
   eshell-map-lines-worker-function
   eshell-map-lines-worker-current-line
   eshell-map-lines-worker--apply
   eshell/map-lines
   <eshell-apply-lines-worker>
   eshell-apply-lines-worker-create eshell-apply-lines-worker-p
   eshell-apply-lines-worker-args
   eshell/apply-lines)

  (begin

    ;; `eshell-complex-commands' is esh-cmd.el's defcustom; this library
    ;; is below it (esh-cmd requires esh-worker), so the storage is
    ;; declared here as a parameter plus a buffer-local accessor pair.
    (define-custom *eshell-complex-commands* '("ls")
      "A list of commands names or functions, that determine complexity.
That is, if a command is defined by a function named eshell/NAME,
and NAME is part of this list, it is invoked as a complex command.
Complex commands are always correct, but run much slower.  If a
command works fine without being part of this list, then it doesn't
need to be.

If an entry is a function, it will be called with the name, and should
return non-nil if the command is complex."
      :type '(repeat :tag "Commands"
                     (choice (string :tag "Name")
                             (function :tag "Predicate")))
      :group 'eshell)

    (define (eshell-complex-commands . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-complex-commands
                            (*eshell-complex-commands*))))
    (define (set!eshell-complex-commands value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value!
         buffer 'eshell-complex-commands value)))

    (defgroup eshell-worker ()
      "Eshell workers provide a way to construct process-like objects in Emacs
Lisp that can serve as pipe targets, allowing you to manipulate another
command's output with ordinary Lisp."
      :tag "Worker support"
      :group 'eshell)

    (define (eshell-worker-initialize)  ;Called from `eshell-mode' via intern-soft!
      "Initialize the Eshell worker code."
      (set!eshell-complex-commands
       (append '("accumulate" "apply-lines" "map-lines")
               (eshell-complex-commands))))

    ;; cl-defstruct `eshell-worker' as an EIEIO class. Its constructor is
    ;; `eshell-worker-create' (cl-defstruct's keyword-argument
    ;; constructor); the generated class-as-function is named
    ;; `eshell-worker' and stays internal.
    (defclass eshell-worker ()
      ((status :initarg :status :initform 'run)
       (eshell-buffer :initarg :eshell-buffer
                      :initform (begin
                                  (cl-assert (derived-mode-p 'eshell-mode))
                                  (current-buffer)))
       (output-handles :initarg :output-handles
                       :initform (eshell-duplicate-handles
                                  (*eshell-current-handles*)))
       (ensure-newline-p :initarg :ensure-newline-p :initform #t))
      "A structure representing an abstract process-like object.
This can be inherited from to define the behavior of a running
task in Eshell.")

    (define (eshell-worker-create . args)
      (apply eshell-worker args))
    (set! eshell-worker-p eshell-worker--eieio-childp)

    (define (eshell-worker-status object) (oref object status))
    (define (set!eshell-worker-status object value)
      (oset object status value))
    (define (eshell-worker-eshell-buffer object) (oref object eshell-buffer))
    (define (set!eshell-worker-eshell-buffer object value)
      (oset object eshell-buffer value))
    (define (eshell-worker-output-handles object) (oref object output-handles))
    (define (set!eshell-worker-output-handles object value)
      (oset object output-handles value))
    (define (eshell-worker-ensure-newline-p object)
      (oref object ensure-newline-p))
    (define (set!eshell-worker-ensure-newline-p object value)
      (oset object ensure-newline-p value))
    (gv-define-simple-setter eshell-worker-status set!eshell-worker-status)
    (gv-define-simple-setter eshell-worker-ensure-newline-p
                             set!eshell-worker-ensure-newline-p)

    (cl-defgeneric eshell-get-pipe (_object)
      "Get the pipe associated with OBJECT, if any."
      #f)

    (cl-defmethod eshell-get-pipe ((object eshell-worker)) object)
    (cl-defmethod eshell-get-pipe ((object buffer)) object)
    (cl-defmethod eshell-get-pipe ((object marker)) object)
    (cl-defmethod eshell-get-pipe ((object process)) object)

    (cl-defmethod eshell-get-pipe :extra "function" (object)
      (if (functionp object)
          (eshell/accumulate object)
          (cl-call-next-method)))

    (cl-defmethod eshell-task-p ((_object eshell-worker))
      #t)

    (cl-defmethod eshell-task-status ((task eshell-worker))
      (eshell-worker-status task))

    (cl-defmethod eshell-task-active-p ((task eshell-worker))
      (eq? (eshell-worker-status task) 'run))

    (cl-defmethod eshell-get-target ((raw-target eshell-worker) &optional _mode)
      "Convert a raw `eshell-worker' RAW-TARGET into a valid output target.
This just returns RAW-TARGET."
      raw-target)

    (cl-defgeneric eshell-worker-name (_worker)
      "Return the program name for WORKER."
      #f)

    (define (eshell-worker--error worker error)
      (eshell-errorn (format "%s: %s" (eshell-worker-name worker)
                             (error-message-string error))))

    (cl-defmethod eshell-output-object-to-target :around
      (_object (target eshell-worker))
      "Output OBJECT to the Eshell worker TARGET.
This method is called around any primary method and is responsible
for let-binding the proper value for `eshell-current-handles'."
      (unless (eq? (eshell-worker-status target) 'run)
        (raise (make-eshell-pipe-broken target)))
      (parameterize ((*eshell-current-handles*
                      (eshell-worker-output-handles target))
                     (*eshell-ensure-newline-p*
                      (eshell-worker-ensure-newline-p target)))
        (with-current-buffer (eshell-worker-eshell-buffer target)
          (eshell-condition-case err
              (cl-call-next-method)
            (error
             (eshell-worker--error target err)
             ((*eshell-set-exit-info-function*) 1))))
        (setf (eshell-worker-ensure-newline-p target)
              (*eshell-ensure-newline-p*))))

    (cl-defmethod eshell-close-target :around ((target eshell-worker) _status)
      "Close the worker PROC, passing STATUS as the result.
This method is called around any primary method and is responsible
for let-binding the proper value for `eshell-current-handles',
closing the handles when done, and calling
`eshell-kill-process-function'."
      (if (eq? (eshell-worker-status target) 'run)
          (let ((eshell-current-handles (eshell-worker-output-handles target))
                (eshell-ensure-newline-p (eshell-worker-ensure-newline-p target)))
            (parameterize ((*eshell-current-handles* eshell-current-handles)
                           (*eshell-ensure-newline-p* eshell-ensure-newline-p))
              (with-current-buffer (eshell-worker-eshell-buffer target)
                (dynamic-wind
                  (lambda () #t)
                  (lambda ()
                    (eshell-condition-case err
                        (cl-call-next-method)
                      (error
                       (eshell-worker--error target err)
                       ((*eshell-set-exit-info-function*) 1))))
                  (lambda ()
                    (setf (eshell-worker-status target) 'exit)
                    (eshell-close-handles)
                    ;; (declare-function eshell-kill-process-function
                    ;;                   "esh-proc" (proc status))
                    (eshell-kill-process-function target "finished\n"))))))
          #f))

    (define (eshell--apply-print function args)
      "Call FUNCTION with Eshell-converted ARGS and print the result."
      (when-let* ((result (apply function (eshell-convert-args args function))))
        (eshell-print-maybe-n result)
        result))

    ;; Accumulate worker

    (defclass eshell-accumulate-worker (eshell-worker)
      ((function :initarg :function :initform #f)
       (buffer-or-value :initarg :buffer-or-value :initform #f))
      "A worker that calls a Lisp function once with all output.
When outputting data to this worker, it will accumulate all the text,
calling a Lisp FUNCTION once at the end.

When outputting non-string data types to this worker (e.g. lists), it
will first convert the data to a string before concatenating it.  If
this structure only receives a single non-string value as input, it will
pass the value unaltered to FUNCTION.")

    (define (eshell-accumulate-worker-create . args)
      (apply eshell-accumulate-worker args))
    (set! eshell-accumulate-worker-p eshell-accumulate-worker--eieio-childp)

    (define (eshell-accumulate-worker-function worker)
      (oref worker function))
    (define (eshell-accumulate-worker-buffer-or-value worker)
      (oref worker buffer-or-value))
    (define (set!eshell-accumulate-worker-buffer-or-value worker value)
      (oset worker buffer-or-value value))
    (gv-define-simple-setter eshell-accumulate-worker-buffer-or-value
                             set!eshell-accumulate-worker-buffer-or-value)

    (define (eshell-accumulate-worker--make-buffer worker)
      "Ensure WORKER has an internal buffer to add strings to."
      (setf (eshell-accumulate-worker-buffer-or-value worker)
            (generate-new-buffer " *eshell-worker*" #t)))

    (cl-defmethod eshell-worker-name ((worker eshell-accumulate-worker))
      (symbol-name (eshell-accumulate-worker-function worker)))

    (cl-defmethod eshell-output-object-to-target
      (object (target eshell-accumulate-worker))
      "Send OBJECT to the accumulate-worker TARGET.
This calls the function associated with the worker.

The returned value is the OBJECT in the form that it was actually
sent to TARGET (e.g. a string representing OBJECT)."
      (let ((buf-or-val (eshell-accumulate-worker-buffer-or-value target)))
        (cond
         ((bufferp buf-or-val)
          (set! object (eshell-stringify object #t))
          (with-current-buffer buf-or-val
            (insert object)))
         (buf-or-val
          (cl-assert (list? buf-or-val))
          (set! object (eshell-concat #t (car buf-or-val) object))
          (with-current-buffer (eshell-accumulate-worker--make-buffer target)
            (insert object)))
         ((string? object)
          (with-current-buffer (eshell-accumulate-worker--make-buffer target)
            (insert object)))
         (else
          (setf (eshell-accumulate-worker-buffer-or-value target)
                (list object))))
        object))

    (cl-defmethod eshell-close-target ((target eshell-accumulate-worker) _status)
      "Close the accumulate-worker TARGET, flushing its buffer."
      (let* ((function (eshell-accumulate-worker-function target))
             (buf-or-val (eshell-accumulate-worker-buffer-or-value target))
             (input (if (bufferp buf-or-val)
                        (with-current-buffer buf-or-val
                          (eshell-mark-numeric-string (buffer-string)))
                        (if (pair? buf-or-val) (car buf-or-val) #f))))
        (eshell--apply-print function (list input))))

    (define (eshell/accumulate function)
      "Call FUNCTION once with all the accumulated Eshell output.
When outputting data to this worker, it will accumulate all the text,
calling a Lisp function once at the end.

When outputting non-string data types to this worker (e.g. lists), it
will first convert the data to a string before concatenating it.  If
this structure only receives a single non-string value as input, it will
pass the value unaltered to FUNCTION."
      (eshell-accumulate-worker-create ':function function))

    ;; Map-lines worker

    (defclass eshell-map-lines-worker (eshell-worker)
      ((function :initarg :function :initform #f)
       (current-line :initarg :current-line :initform #f))
      "A worker that calls a Lisp function once for each line.
When outputting string data to this worker, it will call a Lisp
FUNCTION once per line of text.  When outputting other data types to
this worker (e.g. lists), it will call FUNCTION once with the
specified value.")

    (define (eshell-map-lines-worker-create . args)
      (apply eshell-map-lines-worker args))
    (set! eshell-map-lines-worker-p eshell-map-lines-worker--eieio-childp)

    (define (eshell-map-lines-worker-function worker)
      (oref worker function))
    (define (eshell-map-lines-worker-current-line worker)
      (oref worker current-line))
    (define (set!eshell-map-lines-worker-current-line worker value)
      (oset worker current-line value))
    (gv-define-simple-setter eshell-map-lines-worker-current-line
                             set!eshell-map-lines-worker-current-line)

    (cl-defgeneric eshell-map-lines-worker--apply (line target)
      (let ((function (eshell-map-lines-worker-function target)))
        (eshell--apply-print function (list line))))

    (cl-defmethod eshell-worker-name ((worker eshell-map-lines-worker))
      (format "map-lines %s" (eshell-map-lines-worker-function worker)))

    (cl-defmethod eshell-output-object-to-target
      (object (target eshell-map-lines-worker))
      "Send OBJECT to the map-lines worker TARGET.
This calls the function associated with the worker.

The returned value is the OBJECT in the form that it was actually
sent to TARGET (e.g. a string representing OBJECT)."
      (if (string? object)
          (let (;; Prepend any saved text from the current line to the new text.
                (pending (concat (eshell-map-lines-worker-current-line target)
                                 object))
                (line-begin #f) (line-end #f) (line #f))
            ;; Pass each full line of text to FUNCTION.
            (let loop ()
              (set! line-end (string-search "\n" pending line-begin))
              (when line-end
                (set! line (eshell-mark-numeric-string
                            (substring pending (or line-begin 0) line-end)))
                (set! line-begin (+ line-end 1))
                (eshell-map-lines-worker--apply line target)
                (loop)))
            ;; Save any remaining text after the last newline for next time.
            (setf (eshell-map-lines-worker-current-line target)
                  (let ((start (or line-begin 0)))
                    (and (length> pending start)
                         (substring pending start)))))
          (eshell-map-lines-worker--apply object target))
      object)

    (cl-defmethod eshell-close-target ((target eshell-map-lines-worker) _status)
      (when-let* ((last-line (eshell-map-lines-worker-current-line target)))
        (eshell-map-lines-worker--apply (eshell-mark-numeric-string last-line)
                                        target)))

    (define (eshell/map-lines function)
      "Map each line of output of another command to FUNCTION.
When outputting string data to this worker, it will call FUNCTION once
per line of text.  When outputting other data types to this
worker (e.g. lists), it will call FUNCTION once with the specified
value."
      (eshell-map-lines-worker-create ':function function))

    ;; Apply-lines worker

    (defclass eshell-apply-lines-worker (eshell-map-lines-worker)
      ((args :initarg :args :initform '()))
      "A worker that calls a Lisp function with each line as an argument.
This worker calls a Lisp FUNCTION once, with each line of string data
corresponding to one argument passed to the fuction.  When outputting
other data types to this worker (e.g. lists), each object is passed as a
single argument to FUNCTION.")

    (define (eshell-apply-lines-worker-create . args)
      (apply eshell-apply-lines-worker args))
    (set! eshell-apply-lines-worker-p eshell-apply-lines-worker--eieio-childp)

    (define (eshell-apply-lines-worker-args worker)
      (oref worker args))
    (define (set!eshell-apply-lines-worker-args worker value)
      (oset worker args value))
    (gv-define-simple-setter eshell-apply-lines-worker-args
                             set!eshell-apply-lines-worker-args)

    (cl-defmethod eshell-worker-name ((worker eshell-apply-lines-worker))
      (format "apply-lines %s" (eshell-map-lines-worker-function worker)))

    (cl-defmethod eshell-map-lines-worker--apply
      (line (target eshell-apply-lines-worker))
      (push line (eshell-apply-lines-worker-args target)))

    (cl-defmethod eshell-close-target ((target eshell-apply-lines-worker) _status)
      (cl-call-next-method)
      (let ((function (eshell-map-lines-worker-function target)))
        (eshell--apply-print
         function (nreverse (eshell-apply-lines-worker-args target)))))

    (define (eshell/apply-lines function)
      "Call a Lisp FUNCTION with each line of output as an argument.
This worker calls a Lisp FUNCTION once, with each line of string data
corresponding to one argument passed to the fuction.  When outputting
other data types to this worker (e.g. lists), each object is passed as a
single argument to FUNCTION."
      (eshell-apply-lines-worker-create ':function function))
))
