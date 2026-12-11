(define-library (schemacs core benchmark)
  ;; GNU Emacs's `lisp/emacs-lisp/benchmark.el'.
  ;;
  ;; The file is ported whole.  Two host-language facts shape it:
  ;;
  ;; `gcs-done' and `gc-elapsed' are alloc.c's C variables there; here
  ;; they are `(schemacs alloc)''s procedures answering a live reading
  ;; of Guile's own collector (see that library's header).
  ;;
  ;; `benchmark-run-compiled' has no byte compiler to call.  Emacs's
  ;; macro funnels FORMS through `byte-compile' (or `native-compile');
  ;; this port hands the same lambda to Guile's compiler, which is this
  ;; tree's analogue of "a compiled version of FORMS".  A use of the
  ;; macro must import `(guile)''s `current-module' - the expansion
  ;; names it to give the compiler the calling module - and the body is
  ;; compiled against that module, not a lexical environment (Emacs's
  ;; byte-compiled lambda is read as data too).
  ;;
  ;; `benchmark''s interactive spec is Emacs's (`"p\nxForm: "'); the
  ;; `x' code's reader is this tree's `read-minibuffer', and the form is
  ;; evaluated the way `eval-expression' evaluates one (in the current
  ;; module) - the same named departure that command carries.

  (import (scheme base)
          (scheme eval)
          (only (system base compile) compile)
          (only (guile) current-module datum->syntax quasisyntax
                syntax syntax->datum syntax-case unsyntax unsyntax-splicing
                with-syntax)
          (only (schemacs command) define-command)
          (only (schemacs alloc) gcs-done gc-elapsed)
          (only (schemacs editfns) message format)
          (only (schemacs eval) funcall)
          (only (schemacs fns) nth)
          (only (schemacs data) floatp)
          (only (schemacs subr) zerop)
          (only (schemacs core cl-lib) cl-mapcar)
          (only (schemacs timefns) current-time float-time)
          (only (schemacs calendar time-date) time-since))

  (export benchmark-elapse benchmark-call benchmark-run
          benchmark-run-compiled benchmark benchmark-progn)

  (begin

    (define (%syntax->list stx)
      ;; A syntax object that is a proper list, as a list of syntax
      ;; objects.  Guile has this function but does not export it from
      ;; `(guile)', so it is written out here (as easy-mmode.scm does).
      (let loop ((s stx) (out '()))
        (syntax-case s ()
          (() (reverse out))
          ((a . d) (loop (syntax d) (cons (syntax a) out)))
          (_ (reverse out)))))

    (define-syntax benchmark-elapse
      ;; GNU Emacs's `benchmark-elapse' (`benchmark.el:37'): "Return the
      ;; time in seconds elapsed for execution of FORMS."
      (syntax-rules ()
        ((_ form ...)
         (let ((t1 (current-time)))
           form ...
           (float-time (time-since t1))))))

    (define (benchmark-call func . rest)
      ;; GNU Emacs's `benchmark-call' (`benchmark.el:46').
      (let ((repetitions (if (pair? rest) (car rest) #f)))
        (if (floatp repetitions)
            (benchmark--adaptive func repetitions)
            (begin
              (unless repetitions (set! repetitions 1))
              (let ((gc (gc-elapsed))
                    (gcs (gcs-done))
                    (empty-func (lambda () 'empty-func)))
                (list
                 (if (> repetitions 1)
                     (- (benchmark-elapse
                         (let loop ((i 0))
                           (when (< i repetitions)
                             (funcall func)
                             (loop (+ i 1)))))
                        (benchmark-elapse
                         (let loop ((i 0))
                           (when (< i repetitions)
                             (funcall empty-func)
                             (loop (+ i 1))))))
                     (- (benchmark-elapse (funcall func))
                        (benchmark-elapse (funcall empty-func))))
                 (- (gcs-done) gcs)
                 (- (gc-elapsed) gc)))))))

    (define (benchmark--adaptive func time)
      ;; GNU Emacs's `benchmark--adaptive' (`benchmark.el:72'): "Measure
      ;; the run time of FUNC, calling it enough times to last TIME
      ;; seconds.  Result is (REPETITIONS . DATA) where DATA is as
      ;; returned by `benchmark-call'."  The C's `named-let' is a named
      ;; `let' here, as Scheme spells it.
      (let loop ((repetitions 1)
                 (data (let ((x (list 0))) (set-cdr! x x) x)))
        ;; (message "Running %d iteration" repetitions)
        (let ((newdata (benchmark-call func repetitions)))
          (if (<= (car newdata) 0)
              ;; This can happen if we're unlucky, e.g. the process got
              ;; preempted (or the GC ran) just during the empty-func
              ;; loop.  Just try again, hopefully this won't repeat
              ;; itself.
              (begin
                ;; (message "Ignoring the %d iterations" repetitions)
                (loop (* 2 repetitions) data))
              (let* ((sum (cl-mapcar + data (cons repetitions newdata)))
                     (totaltime (nth 1 sum)))
                (if (>= totaltime time)
                    sum
                    (let* ((iter-time (/ totaltime (car sum)))
                           (missing-time (- time totaltime))
                           (missing-iter (/ missing-time iter-time)))
                      ;; `iter-time' is approximate because of effects
                      ;; like the GC, so multiply at most by 10, in case
                      ;; we are wildly off the mark.
                      (loop (max repetitions
                                 (min (ceiling missing-iter)
                                      (* 10 repetitions)))
                            sum))))))))

    (define (%benchmark-run-args stx)
      ;; `benchmark-run''s reading of its argument list, shared by it
      ;; and `benchmark-run-compiled': Emacs's macro checks the first
      ;; argument at expansion time and moves it into the body when it
      ;; is neither a natural number nor a symbol.  Answer
      ;; (REPETITIONS . BODY-SYNTAXES), REPETITIONS a syntax object or
      ;; #f for Emacs's nil.
      (let* ((all (%syntax->list stx)))
        (cond ((null? all) (cons #f '()))
              (else
               (let* ((rep (car all))
                      (datum (syntax->datum rep))
                      (literal? (or (and (integer? datum) (>= datum 0))
                                    (symbol? datum))))
                 (if literal?
                     (cons rep (cdr all))
                     (cons #f all)))))))

    (define-syntax benchmark-run
      ;; GNU Emacs's `benchmark-run' (`benchmark.el:101').
      (lambda (stx)
        (syntax-case stx ()
          ((_ arg ...)
           (let* ((pair (%benchmark-run-args #'(arg ...)))
                  (rep (car pair))
                  (body (cdr pair)))
             (cond ((null? body)
                    ;; Emacs's `(lambda ())' has no body and answers
                    ;; nil; Scheme's `lambda' insists on one form.
                    (if rep
                        (with-syntax ((r rep))
                          #'(benchmark-call (lambda () #f) r))
                        #'(benchmark-call (lambda () #f) #f)))
                   (rep
                    (with-syntax ((r rep)
                                  ((form ...) body))
                      #'(benchmark-call (lambda () form ...) r)))
                   (else
                    (with-syntax (((form ...) body))
                      #'(benchmark-call (lambda () form ...) #f)))))))))

    (define (%benchmark-compile expression env)
      ;; The `(byte-compile ...)' of `benchmark-run-compiled', over
      ;; Guile's compiler (see the library header).
      (compile expression #:env env))

    (define-syntax benchmark-run-compiled
      ;; GNU Emacs's `benchmark-run-compiled' (`benchmark.el:116').
      (lambda (stx)
        (syntax-case stx ()
          ((_ arg ...)
           (let* ((pair (%benchmark-run-args #'(arg ...)))
                  (rep (car pair))
                  (body (cdr pair))
                  (datum (cons 'lambda
                               (cons '()
                                     (if (null? body)
                                         '(#f)
                                         (map syntax->datum body)))))
                  (quoted (datum->syntax #'here (list 'quote datum))))
             (if rep
                 (with-syntax ((r rep) (expr quoted))
                   #'(benchmark-call (%benchmark-compile expr (current-module))
                                     r))
                 (with-syntax ((expr quoted))
                   #'(benchmark-call (%benchmark-compile expr (current-module))
                                     #f))))))))

    (define-command (benchmark repetitions form)
      ;; GNU Emacs's `benchmark' (`benchmark.el:132').
      "Print the time taken for REPETITIONS executions of FORM.
Interactively, REPETITIONS is taken from the prefix arg, and
the command prompts for the form to benchmark.
For non-interactive use see also `benchmark-run' and
`benchmark-run-compiled'.
FORM can also be a function in which case we measure the time it takes
to call it without any argument."
      (interactive "p\nxForm: ")
      (let ((result (benchmark-call
                     (if (procedure? form)
                         form
                         (eval (if (and (pair? form) (eq? (car form) 'lambda))
                                   form
                                   (list 'lambda '() form))
                               (current-module)))
                     repetitions)))
        (if (zerop (nth 1 result))
            (message "Elapsed time: %fs" (car result))
            (message "Elapsed time: %fs (%fs in %d GCs)" (car result)
                     (nth 2 result) (nth 1 result)))))

    (define-syntax benchmark-progn
      ;; GNU Emacs's `benchmark-progn' (`benchmark.el:152').
      (syntax-rules ()
        ((_ body ...)
         (let ((gc (gc-elapsed))
               (gcs (gcs-done))
               (start (current-time))
               (value (begin body ...)))
           (message "Elapsed time: %fs%s"
                    (float-time (time-since start))
                    (if (> (- (gcs-done) gcs) 0)
                        (format " (%fs in %d GCs)"
                                (- (gc-elapsed) gc)
                                (- (gcs-done) gcs))
                        ""))
           ;; Return the value of the body.
           value))))))
