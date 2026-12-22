(define-library (schemacs errors)
  ;; GNU Emacs's error and condition system - `src/eval.c`'s `signal`,
  ;; `signal_or_quit`, `find_handler_clause` and `condition-case`,
  ;; `lisp/subr.el`'s `define-error`, `error`, `user-error`,
  ;; `error-type-p` and `condition-case-unless-debug`, and
  ;; `src/print.c`'s `error-message-string` / `print_error_message`.
  ;;
  ;; Guile's exception system is the transport.  An Emacs condition is a
  ;; composed Guile exception carrying a `&emacs-condition` component
  ;; with the Emacs condition symbol and its data list, plus a `&message`
  ;; component with the rendered message and a `&irritants` component
  ;; with the Emacs data.  It is therefore simultaneously:
  ;;
  ;;   * an Emacs error descriptor `(ERROR-SYMBOL . DATA)` for
  ;;     `condition-case`, `error-type-p`, `error--p` and
  ;;     `error-message-string`;
  ;;   * a Guile exception object for `raise`, `guard`,
  ;;     `with-exception-handler`, `error-object?`,
  ;;     `error-object-message` and `error-object-irritants`.
  ;;
  ;; A plain Guile error (`(error "~a" x)` from code not yet migrated) is
  ;; classified as Emacs's `error` with the rendered message when it
  ;; reaches `condition-case` or `error-message-string`.  Record
  ;; conditions from before this library existed are classified by their
  ;; record type name for compatibility.
  ;;
  ;; `error-message-string` lives here (its Emacs home is `print.c`)
  ;; because `signal` needs the rendered message for the `&message`
  ;; component and `subr.scm` imports this library.  `subr.scm`
  ;; re-exports it, so its users do not move.
  ;;
  ;; Departures:
  ;;   * The evaluator is Guile's, so `condition-case` expands to Guile
  ;;     `guard` rather than a C jump; handler bodies run after
  ;;     unwinding, as Emacs's do.
  ;;   * `signal`'s omitted-DATA form re-signals a descriptor pair; the
  ;;     C's two-argument function has the same shape.
  ;;   * `Vsignaling_function` and `signal-hook-function` are not called
  ;;     from `signal` yet; the former is not carried by the tree.
  ;;   * `error-message-string` prints data with a seam installed by
  ;;     `(schemacs subr)` from `(schemacs print)`; a standalone load
  ;;     uses Guile's `write`/`display` as the fallback.
  ;;--------------------------------------------------------------

  (import
    (except (scheme base) error)
    (scheme write)
    (scheme char)
    (only (guile)
          string-index
          caddr cdddr cadddr cddddr call-with-output-string exact->inexact
          record? struct-vtable record-type-name struct-ref
          syntax-case syntax quasisyntax unsyntax unsyntax-splicing
          datum->syntax syntax->datum eval-when gensym
          open-output-string get-output-string)
    (rename (only (ice-9 format) format) (format %gformat))
    (only (ice-9 exceptions)
          &exception define-exception-type
          make-exception make-exception-with-message
          make-exception-with-irritants
          exception? exception-message exception-irritants)
    (only (schemacs symbol-props) get put))

  (export
   error user-error signal define-error
   error-type-p error--p error-type error-has-type-p error-slot-value
   error-message-string
   condition-case condition-case-unless-debug
   ignore-errors ignore-error
   *error-format-message-function*
   *error-print-function* *error-princ-function*
   *substitute-command-keys-function*
   *condition-case-debugger-function*
   %condition-exception %condition-symbol %condition-data
   %condition-descriptor %condition-matches?
   %condition-object %condition-object?)

  (begin

    ;;------------------------------------------------------------------
    ;; The exception component carrying Emacs's condition symbol/data
    ;;------------------------------------------------------------------

    (define-exception-type &emacs-condition &exception
      make-emacs-condition emacs-condition-component?
      (condition emacs-condition-condition)
      (data emacs-condition-data))

    (define (%condition-symbol ex)
      ;; The Emacs condition symbol of EX, or #f when EX is not one of
      ;; this library's condition exceptions.  Guile's exception
      ;; predicate/accessors walk a composed exception's components.
      (and (exception? ex)
           (guard (e (else #f))
             (and (emacs-condition-component? ex)
                  (emacs-condition-condition ex)))))

    (define (%condition-data ex)
      (and (exception? ex)
           (guard (e (else '()))
             (if (emacs-condition-component? ex)
                 (emacs-condition-data ex)
                 '()))))

    (define (%condition-object? x)
      (and (exception? x) (%condition-symbol x) #t))

    ;;------------------------------------------------------------------
    ;; Condition type registry - `define-error`, `error-type-p` and
    ;; friends (`subr.el:554-594`)
    ;;------------------------------------------------------------------

    (define (%delete-dups list)
      (let loop ((rest list) (out '()))
        (cond ((not (pair? rest)) (reverse out))
              ((memq (car rest) out) (loop (cdr rest) out))
              (else (loop (cdr rest) (cons (car rest) out))))))

    (define (%builtin-error! name message parent-conditions)
      (put name 'error-conditions (cons name parent-conditions))
      (put name 'error-message message))

    (define %error-tail '(error))
    (%builtin-error! 'error "error" '())
    (%builtin-error! 'quit "Quit" '())
    (%builtin-error! 'minibuffer-quit "Quit" '(quit))
    (%builtin-error! 'user-error "" %error-tail)
    (%builtin-error! 'wrong-length-argument "Wrong length argument" %error-tail)
    (%builtin-error! 'wrong-type-argument "Wrong type argument" %error-tail)
    (%builtin-error! 'type-mismatch "Types do not match" %error-tail)
    (%builtin-error! 'args-out-of-range "Args out of range" %error-tail)
    (%builtin-error! 'void-function "Symbol's function definition is void" %error-tail)
    (%builtin-error! 'cyclic-function-indirection
                     "Symbol's chain of function indirections contains a loop"
                     %error-tail)
    (%builtin-error! 'cyclic-variable-indirection
                     "Symbol's chain of variable indirections contains a loop"
                     %error-tail)
    (%builtin-error! 'circular-list "List contains a loop" %error-tail)
    (%builtin-error! 'void-variable "Symbol's value as variable is void" %error-tail)
    (%builtin-error! 'setting-constant "Attempt to set a constant symbol" %error-tail)
    (%builtin-error! 'trapping-constant "Attempt to trap writes to a constant symbol"
                     %error-tail)
    (%builtin-error! 'invalid-read-syntax "Invalid read syntax" %error-tail)
    (%builtin-error! 'invalid-function "Invalid function" %error-tail)
    (%builtin-error! 'wrong-number-of-arguments "Wrong number of arguments" %error-tail)
    (%builtin-error! 'malformed-keyword-arg-list
                     "Keyword lacks a corresponding value" %error-tail)
    (%builtin-error! 'no-catch "No catch for tag" %error-tail)
    (%builtin-error! 'end-of-file "End of file during parsing" %error-tail)
    (%builtin-error! 'arith-error "Arithmetic error" %error-tail)
    (%builtin-error! 'beginning-of-buffer "Beginning of buffer" %error-tail)
    (%builtin-error! 'end-of-buffer "End of buffer" %error-tail)
    (%builtin-error! 'buffer-read-only "Buffer is read-only" %error-tail)
    (%builtin-error! 'text-read-only "Text is read-only"
                     (cons 'buffer-read-only %error-tail))
    (%builtin-error! 'inhibited-interaction
                     "User interaction while inhibited" %error-tail)
    (%builtin-error! 'domain-error "Arithmetic domain error"
                     (cons 'arith-error %error-tail))
    (%builtin-error! 'range-error "Arithmetic range error"
                     (cons 'arith-error %error-tail))
    (%builtin-error! 'singularity-error "Arithmetic singularity error"
                     (cons 'domain-error (cons 'arith-error %error-tail)))
    (%builtin-error! 'overflow-error "Arithmetic overflow error"
                     (cons 'range-error (cons 'arith-error %error-tail)))
    (%builtin-error! 'underflow-error "Arithmetic underflow error"
                     (cons 'range-error (cons 'arith-error %error-tail)))
    (%builtin-error! 'recursion-error "Excessive recursive calling error" %error-tail)
    (%builtin-error! 'excessive-lisp-nesting
                     "Lisp nesting exceeds `max-lisp-eval-depth'"
                     (cons 'recursion-error %error-tail))
    (%builtin-error! 'excessive-variable-binding
                     "Variable binding depth exceeds max-specpdl-size"
                     (cons 'recursion-error %error-tail))
    (%builtin-error! 'scan-error "Scan error" %error-tail)
    (%builtin-error! 'search-failed "Search failed" %error-tail)
    (%builtin-error! 'user-search-failed "Search failed"
                     (list 'user-error 'search-failed 'error))
    (%builtin-error! 'invalid-regexp "Invalid regexp" %error-tail)
    (%builtin-error! 'file-error "File error" %error-tail)
    (%builtin-error! 'file-already-exists "File already exists"
                     (list 'file-error 'error))
    (%builtin-error! 'file-date-error "Cannot set file date"
                     (list 'file-error 'error))
    (%builtin-error! 'file-missing "File is missing"
                     (list 'file-error 'error))
    (%builtin-error! 'permission-denied "Cannot access file or directory"
                     (list 'file-error 'error))
    (%builtin-error! 'file-notify-error "File notification error"
                     (list 'file-error 'error))
    (%builtin-error! 'remote-file-error "Remote file error"
                     (list 'file-error 'error))
    (%builtin-error! 'file-supersession "File has changed since visited/autosaved"
                     (list 'file-error 'error))
    (%builtin-error! 'file-locked "File is locked"
                     (list 'file-error 'error))
    (%builtin-error! 'mark-inactive "The mark is not active now" %error-tail)
    (%builtin-error! 'eshell-pipe-broken "Pipe broken" %error-tail)
    (%builtin-error! 'bookmark-error-no-filename
                     "Bookmark does not specify a file name" %error-tail)
    (%builtin-error! 'server-running-external
                     "External server running" %error-tail)
    (%builtin-error! 'tramp-cache-file-error
                     "Tramp cache file error" %error-tail)
    (%builtin-error! 'iter-end-of-sequence
                     "Iteration terminated" %error-tail)

    (define (define-error name message . rest)
      "Define NAME as a new error signal.
MESSAGE is a string that will be output to the echo area if such an error
is signaled without being caught by a `condition-case'.
PARENT is either a signal or a list of signals from which it inherits.
Defaults to `error'."
      (let* ((given (if (pair? rest) (car rest) #f))
             (parent (if (or (not given) (null? given)) 'error given))
             (parents (if (pair? parent) parent (list parent)))
             (conditions
              (if (pair? parent)
                  (apply append
                         (map (lambda (p)
                                (let ((pc (get p 'error-conditions)))
                                  (if (pair? pc)
                                      (cons p pc)
                                      (error "Unknown signal `%s'" p))))
                              parents))
                  (cons parent (or (get parent 'error-conditions) '())))))
        (put name 'error-conditions
             (%delete-dups (cons name conditions)))
        (when message
          (put name 'error-message message))
        name))

    (define (error-type-p symbol)
      "Return non-nil if SYMBOL is a condition type."
      (get symbol 'error-conditions))

    (define (error--p object)
      "Return non-nil if OBJECT looks like a valid error descriptor."
      (let ((type (and (pair? object) (car object))))
        (and type (symbol? type) (list? (cdr object))
             (error-type-p type))))

    (define (error-type error)
      "Return the symbol which represents the type of ERROR."
      (car error))

    (define (error-has-type-p error condition)
      "Return non-nil if ERROR is of type CONDITION (or a subtype of it)."
      (unless (error--p error)
        (signal 'wrong-type-argument (list 'error--p error)))
      (or (eq? condition 't)
          (memq condition (get (car error) 'error-conditions))))

    (define (error-slot-value error slot)
      "Access the SLOT of object ERROR.
Slots are specified by position, and slot 0 is the error symbol."
      (list-ref error slot))

    ;;------------------------------------------------------------------
    ;; Formatting of `error' / `user-error' messages
    ;;------------------------------------------------------------------
    ;;
    ;; Emacs's `error` calls `format-message` on its arguments.  This
    ;; library is below `editfns.scm` and cannot import it; `editfns.scm`
    ;; installs the real function here as it loads.  The compatibility
    ;; branch keeps the tree's older Guile-style error strings
    ;; (`"~a: ~a"`) working where they remain, and a small `%`
    ;; formatter covers a standalone load.

    (define *error-format-message-function* (make-parameter #f))

    (define (%string-contains-char? string ch)
      (let loop ((i 0))
        (cond ((>= i (string-length string)) #f)
              ((char=? (string-ref string i) ch) #t)
              (else (loop (+ i 1))))))

    (define (%simple-percent-format fmt args)
      (define (next-arg args)
        (if (pair? args)
            (values (car args) (cdr args))
            (values "" args)))
      (let ((out (open-output-string)))
        (let loop ((i 0) (args args))
          (cond
           ((>= i (string-length fmt))
            (get-output-string out))
           ((char=? (string-ref fmt i) #\%)
            (if (< (+ i 1) (string-length fmt))
                (let ((c (string-ref fmt (+ i 1))))
                  (cond
                   ((char=? c #\%) (write-char #\% out) (loop (+ i 2) args))
                   ((or (char=? c #\s) (char=? c #\d) (char=? c #\o)
                        (char=? c #\x) (char=? c #\X) (char=? c #\c)
                        (char=? c #\S) (char=? c #\f) (char=? c #\e)
                        (char=? c #\g))
                    (let-values (((arg rest) (next-arg args)))
                      (case c
                        ((#\s) (display arg out))
                        ((#\S) (write arg out))
                        ((#\d) (display (if (number? arg) arg 0) out))
                        ((#\o) (display (number->string (if (number? arg) arg 0) 8) out))
                        ((#\x) (display (number->string (if (number? arg) arg 0) 16) out))
                        ((#\X) (display (string-upcase
                                         (number->string (if (number? arg) arg 0) 16))
                                        out))
                        ((#\c) (if (char? arg)
                                   (write-char arg out)
                                   (display arg out)))
                        ((#\f #\e #\g)
                         (if (number? arg)
                             (display (exact->inexact arg) out))))
                      (loop (+ i 2) rest)))
                   (else (write-char #\% out) (loop (+ i 1) args))))
                (begin (write-char #\% out) (loop (+ i 1) args))))
           (else (write-char (string-ref fmt i) out) (loop (+ i 1) args))))))

    (define (%error-format-message fmt args)
      ;; FMT and ARGS; ARGS is the list of arguments after FMT.
      (cond
       ((not (string? fmt))
        (%gformat #f "~a" fmt))
       ((null? args) fmt)
       ;; Existing tree code passes Guile format strings (`"~a: ~a"`) to
       ;; `error`; Emacs's `format-message` does not interpret those.
       ;; Keep them working after `editfns.scm` installs the seam, but
       ;; prefer an Emacs `%` directive when the string uses one.
       ((and (%string-contains-char? fmt #\~)
             (not (%string-contains-char? fmt #\%)))
        (guard (e (else fmt))
          (apply %gformat #f fmt args)))
       ((procedure? (*error-format-message-function*))
        (apply (*error-format-message-function*) fmt args))
       (else
        (%simple-percent-format fmt args))))

    (define (error format-string . args)
      "Signal an error, making a message by passing ARGS to `format-message'.
Errors cause entry to the debugger when `debug-on-error' is non-nil.
This can be overridden by `debug-ignored-errors'."
      (signal 'error (list (%error-format-message format-string args))))

    (define (user-error format-string . args)
      "Signal a user error, making a message by passing ARGS to `format-message'.
This is like `error' except that a user error comes from an incorrect
manipulation by the user, not from an actual problem."
      (signal 'user-error (list (%error-format-message format-string args))))

    ;;------------------------------------------------------------------
    ;; `signal` and descriptor/classification
    ;;------------------------------------------------------------------

    (define (%condition-object condition data)
      (let* ((data (if (pair? data) data '()))
             (descriptor (cons condition data))
             (message (let ((m (%default-error-message descriptor)))
                        (if (string? m) m ""))))
        (make-exception
         (make-emacs-condition condition data)
         (make-exception-with-message message)
         (make-exception-with-irritants data))))

    (define (signal error-symbol . rest)
      "Signal an error.  Args are ERROR-SYMBOL and associated DATA.
This function does not return.

When signaling a new error, the DATA argument is mandatory.
When re-signaling an error to propagate it to further handlers,
DATA has to be omitted and the first argument has to be the whole
error descriptor."
      (let* ((re-signal (and (pair? error-symbol) (null? rest)))
             (symbol (if re-signal (car error-symbol) error-symbol))
             (data (cond
                    (re-signal (cdr error-symbol))
                    ((null? rest) '())
                    ((null? (car rest)) '())
                    ((not (car rest)) '())
                    ((pair? (car rest)) (car rest))
                    (else (list (car rest))))))
        (cond
         ((not (symbol? symbol))
          (signal 'error (list "Invalid error symbol" symbol)))
         ((not (get symbol 'error-conditions))
          (signal 'error (list "Invalid error symbol" symbol)))
         (else
          (let* ((data (if (pair? data) data '()))
                 (descriptor (cons symbol data))
                 (message (let ((m (error-message-string descriptor)))
                            (if (string? m) m "")))
                 (ex (make-exception
                      (make-emacs-condition symbol data)
                      (make-exception-with-message message)
                      (make-exception-with-irritants data))))
            (raise ex))))))

    (define (%condition-maybe-legacy-record ex)
      (and (record? ex)
           (let ((name (record-type-name (struct-vtable ex))))
             (case name
               ((<quit-condition>) (cons 'quit '()))
               ((<scan-error>)
                (list 'scan-error
                      (struct-ref ex 0) (struct-ref ex 1) (struct-ref ex 2)))
               ((<search-failed>)
                (list 'search-failed (struct-ref ex 0)))
               ((<file-already-exists>)
                (list 'file-already-exists (struct-ref ex 0) (struct-ref ex 1)))
               ((<eshell-pipe-broken>)
                (list 'eshell-pipe-broken (struct-ref ex 0)))
               ((<regexp-compile-error>)
                (list 'invalid-regexp "Invalid regular expression"))
               ((<bookmark-error-no-filename>)
                (list 'bookmark-error-no-filename (struct-ref ex 0)))
               ((<server-running-external>)
                (list 'server-running-external (struct-ref ex 0)))
               ((<tramp-cache-file-error>)
                (list 'tramp-cache-file-error))
               (else #f)))))

    (define (%guile-error-rendered-message ex)
      (let* ((message (guard (e (else #f))
                        (error-object-message ex)))
             (irritants (guard (e (else '()))
                          (error-object-irritants ex))))
        (if (and (string? message)
                 (pair? irritants)
                 (%string-contains-char? message #\~))
            (guard (e (else message))
              (apply %gformat #f message irritants))
            (if (string? message) message
                (guard (e (else (%gformat #f "~a" ex)))
                  (exception-message ex))))))

    (define (%condition-descriptor ex)
      (cond
       ((%condition-object? ex)
        (cons (%condition-symbol ex) (%condition-data ex)))
       ((and (pair? ex) (symbol? (car ex))
             (or (eq? (car ex) 'error)
                 (error-type-p (car ex))))
        ex)
       (else
        (let ((legacy (%condition-maybe-legacy-record ex)))
          (cond
           (legacy legacy)
           ((exception? ex)
            (cons 'error (list (%guile-error-rendered-message ex))))
           (else
            (cons 'error (list (guard (e (else "%s"))
                                 (%gformat #f "~a" ex))))))))))

    (define (%condition-matches? conditions descriptor)
      (let ((actual (get (car descriptor) 'error-conditions)))
        (let loop ((cs conditions))
          (cond
           ((not (pair? cs)) #f)
           ((eq? (car cs) 't) #t)
           ((eq? (car cs) #t) #t)
           ((memq (car cs) actual) #t)
           (else (loop (cdr cs)))))))

    ;;------------------------------------------------------------------
    ;; `condition-case` and `condition-case-unless-debug`
    ;;------------------------------------------------------------------

    (define *condition-case-debugger-function* (make-parameter #f))

    (define (%condition-case-maybe-debug descriptor)
      (let ((f (*condition-case-debugger-function*)))
        (and f (f descriptor))))

    (eval-when (expand load eval)
      (define (%cc-syntax-list forms)
        (syntax-case forms ()
          (() '())
          ((h . rest) (cons #'h (%cc-syntax-list #'rest)))))

      (define (%cc-quoted datum ctx)
        (datum->syntax ctx (list 'quote datum)))

      (define (%cc-var? var)
        (let ((d (syntax->datum var)))
          (and (symbol? d)
               (not (eq? d 'nil))
               (not (eq? d '_)))))

      (define (%cc-condition-names head)
        (let ((d (syntax->datum head)))
          (cond
           ((symbol? d) (list d))
           ((pair? d) d)
           ((eq? d #t) (list 't))
           (else (list d)))))

      (define (%cc-parse-handler h unless-debug?)
        (syntax-case h ()
          ((head b ...)
           (let ((d (syntax->datum (syntax head))))
             (if (eq? d ':success)
                 (cons 'success (syntax (b ...)))
                 (let* ((head-syn (syntax head))
                        (names (%cc-condition-names head-syn))
                        (names (if (and unless-debug?
                                        (not (memq 'debug names)))
                                   (cons 'debug names)
                                   names))
                        (has-debug? (and (memq 'debug names) #t)))
                   (list 'handler head-syn (syntax (b ...))
                         names has-debug?)))))))

      (define (%cc-cond-clause var-syn has-var? d-id entry)
        (let* ((head-syn (cadr entry))
               (body-syn (caddr entry))
               (names (cadddr entry))
               (has-debug? (car (cddddr entry)))
               (conds-syn (%cc-quoted names head-syn))
               (body-forms (%cc-syntax-list body-syn))
               (inner (if has-var?
                          (quasisyntax
                           (let ((#,var-syn (unsyntax d-id)))
                             #,@body-forms))
                          (quasisyntax (begin #,@body-forms)))))
          (quasisyntax
           ((%condition-matches? (unsyntax conds-syn) (unsyntax d-id))
            (values 'handled
                    (unsyntax
                     (if has-debug?
                         (quasisyntax
                          (begin
                            (%condition-case-maybe-debug (unsyntax d-id))
                            (unsyntax inner)))
                         inner)))))))

      (define (%cc-expand stx unless-debug?)
        (syntax-case stx ()
          ((_ var body handler ...)
           (let* ((var-syn (syntax var))
                  (has-var? (%cc-var? var-syn))
                  (handlers (%cc-syntax-list (syntax (handler ...))))
                  (d-id (datum->syntax stx '%cc-descriptor))
                  (kind-id (datum->syntax stx '%cc-kind))
                  (val-id (datum->syntax stx '%cc-value)))
             (let loop ((hs handlers) (clauses '()) (success #f))
               (if (null? hs)
                   (let* ((cond-clauses
                           (map (lambda (entry)
                                  (%cc-cond-clause var-syn has-var? d-id entry))
                                (reverse clauses)))
                          (sforms (and success (%cc-syntax-list (cdr success))))
                          (normal-expr
                           (if success
                               (if has-var?
                                   (quasisyntax
                                    (let ((#,var-syn (unsyntax val-id)))
                                      #,@sforms))
                                   (quasisyntax (begin #,@sforms)))
                               val-id)))
                     (quasisyntax
                      (call-with-values
                          (lambda ()
                            (guard (ex
                                    (else
                                     (let ((#,d-id (%condition-descriptor ex)))
                                       (cond
                                        #,@cond-clauses
                                        (else (raise ex))))))
                              (values 'normal body)))
                        (lambda ((unsyntax kind-id) (unsyntax val-id))
                          (if (eq? (unsyntax kind-id) 'normal)
                              (unsyntax normal-expr)
                              (unsyntax val-id))))))
                   (let ((entry (%cc-parse-handler (car hs) unless-debug?)))
                     (if (eq? (car entry) 'success)
                         (loop (cdr hs) clauses entry)
                         (loop (cdr hs) (cons entry clauses) success)))))))))
)

    (define-syntax condition-case
      (lambda (stx)
        (%cc-expand stx #f)))

    (define-syntax condition-case-unless-debug
      (lambda (stx)
        (%cc-expand stx #t)))

    (define-syntax ignore-errors
      (syntax-rules ()
        ((_ body ...)
         (condition-case nil (begin body ...) (error #f)))))

    (define-syntax ignore-error
      (syntax-rules ()
        ((_ condition body ...)
         (condition-case nil (begin body ...) (condition #f)))))

    ;;------------------------------------------------------------------
    ;; `error-message-string` - `print.c:1037` / `print_error_message`
    ;;------------------------------------------------------------------

    (define *error-print-function* (make-parameter #f))
    (define *error-princ-function* (make-parameter #f))
    (define *substitute-command-keys-function* (make-parameter #f))

    (define (%default-error-printer obj)
      (cond
       ((string? obj)
        (call-with-output-string (lambda (p) (write obj p))))
       ((not obj) "nil")
       ((null? obj) "nil")
       ((eq? obj #t) "t")
       (else
        (call-with-output-string (lambda (p) (write obj p))))))

    (define (%default-error-princer obj)
      (cond
       ((string? obj) obj)
       ((not obj) "nil")
       ((null? obj) "nil")
       ((eq? obj #t) "t")
       (else
        (call-with-output-string (lambda (p) (display obj p))))))

    (define (%print-error-obj obj)
      (let ((f (*error-print-function*)))
        (if (procedure? f) (f obj) (%default-error-printer obj))))

    (define (%princ-error-obj obj)
      (let ((f (*error-princ-function*)))
        (if (procedure? f) (f obj) (%default-error-princer obj))))

    (define (%default-error-message obj)
      (cond
       ((and (pair? obj) (eq? (car obj) 'error)
             (pair? (cdr obj)) (string? (cadr obj))
             (null? (cddr obj)))
        (cadr obj))
       ((%condition-object? obj)
        (%default-error-message (%condition-descriptor obj)))
       ((and (pair? obj) (symbol? (car obj))
             (or (eq? (car obj) 'error)
                 (error-type-p (car obj))))
        (let* ((errname (car obj))
               (data (cdr obj))
               (file-error? (and (memq 'file-error
                                       (get errname 'error-conditions))
                                 #t))
               (errmsg
                (if (eq? errname 'error)
                    (let ((d (if (pair? data) data '())))
                      (and (pair? d) (car d)))
                    (let ((m (get errname 'error-message)))
                      (if (string? m)
                          (let ((f (*substitute-command-keys-function*)))
                            (if (procedure? f)
                                (guard (e (else m))
                                  (let ((s (f m))) (if s s m)))
                                m))
                          #f))))
               (tail (if (eq? errname 'error)
                         (let ((d (if (pair? data) data '())))
                           (if (pair? d) (cdr d) '()))
                         (if (pair? data) data '())))
               (tail (if (and file-error? (pair? tail))
                         (begin
                           (set! errmsg (car tail))
                           (cdr tail))
                         tail)))
          (let ((out (open-output-string)))
            (cond
             ((not (string? errmsg))
              (write-string "peculiar error" out))
             ((> (string-length errmsg) 0)
              (write-string errmsg out)))
            (let ((sep (if (and (string? errmsg)
                                (> (string-length errmsg) 0))
                           ": "
                           (if (not (string? errmsg)) ": " #f))))
              (let loop ((rest tail) (sep sep))
                (when (pair? rest)
                  (when sep (write-string sep out))
                  (let ((item (car rest)))
                    (if (or file-error?
                            (eq? errname 'end-of-file)
                            (eq? errname 'user-error))
                        (write-string (%princ-error-obj item) out)
                        (write-string (%print-error-obj item) out)))
                  (loop (cdr rest) ", "))))
            (get-output-string out))))
       ((error-object? obj)
        (%guile-error-rendered-message obj))
       ((exception? obj)
        (%guile-error-rendered-message obj))
       ((record? obj)
        (let ((what (%condition-maybe-legacy-record obj)))
          (if what
              (%default-error-message what)
              (%gformat #f "~a" obj))))
       (else
        (if (string? obj) obj (%gformat #f "~a" obj)))))

    (define (error-message-string obj)
      "Convert an error value (ERROR-SYMBOL . DATA) to an error message.
See Info anchor `(elisp)Definition of signal' for some details on how this
error message is constructed."
      (%default-error-message obj))

    ;;------------------------------------------------------------------
    ;; Public alias names used by the macro and by the special
    ;; condition constructors in other libraries
    ;;------------------------------------------------------------------

    (define (%condition-exception condition data)
      (%condition-object condition data))

    ) ;; end begin
  )
