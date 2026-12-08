(define-library (schemacs external llama llama)
  ;; Port of llama.el (Package-Version 1.0.6), the `##' macro -
  ;; "Compact syntax for short lambda".
  ;;
  ;; Upstream: https://github.com/tarsius/llama
  ;;
  ;; **The `##' spelling is not carried.** In Emacs `##' is read syntax
  ;; for the symbol whose name is the empty string, so `(##oref % hidden)'
  ;; reads as the two-element list `(## oref % hidden)' and calls the
  ;; macro named `""'. Guile's *reader* rejects `##' in source -
  ;; measured: `Unknown # object: "##"' - so no Scheme file can write
  ;; it. The port uses llama's own documented alternative name, which
  ;; `llama.el:186' provides for exactly this ("if you prefer to not use
  ;; this somewhat magical symbol at all, you can instead use the
  ;; alternative name `llama'"): every `(## FN BODY...)' becomes
  ;; `(llama FN BODY...)'. The expansion is identical.
  ;;
  ;; Not carried: `llama-fontify-mode' and its font-lock keywords
  ;; (`llama.el:287'-`:509'), the three `define-advice' forms that make
  ;; `##' complete and fontify in Emacs Lisp buffers (`:256'-`:283'),
  ;; and the `partial'/`rpartial' example block. Those are editing
  ;; conveniences for Emacs Lisp source, not behaviour of the macro.
  ;; `llama--left-apply-partially' and `llama--right-apply-partially'
  ;; are carried because the upstream file defines them for use with
  ;; `##'.
  ;;
  ;; **The one representational departure.** Emacs's generated `lambda'
  ;; has `&optional'/`&rest'; Scheme's has rest parameters and no
  ;; optionals. A form with optionals expands to
  ;;
  ;;   (lambda (MANDATORY... . G)
  ;;     (let ((O1 (%llama-optional-argument G 0)) ...)
  ;;       (FN BODY...)))
  ;;
  ;; so `%llama-optional-argument' and `%llama-rest-argument' are names
  ;; an expansion can mention; a library whose llama forms use `&'
  ;; placeholders must import them (a form with only `%' placeholders
  ;; never mentions them). An arity Elisp would reject (too many
  ;; arguments, no `&rest') is accepted and the extras are ignored -
  ;; the tree's `&optional'-as-rest-parameter convention.

  (import
    (scheme base)
    (only (guile) datum->syntax gensym syntax->datum)
    ;; `llama.el:215' keeps its placeholder test as a regexp; this is
    ;; the tree's Emacs regexp engine, so the regexp is the C's.
    (only (schemacs search) string-match match-string))

  (export llama
          %llama-optional-argument %llama-rest-argument
          llama--left-apply-partially llama--right-apply-partially)

  (begin

    ;;----------------------------------------------------------------
    ;; Helpers the expansion names
    ;;----------------------------------------------------------------

    (define (%llama-optional-argument args index)
      ;; The INDEXth optional argument of ARGS (zero-based), or #f when
      ;; the caller supplied fewer - the Elisp answer for an `&optional'
      ;; parameter that was not passed. Exported because the generated
      ;; code names it; see the header.
      ;;--------------------------------------------------------------
      (cond ((null? args) #f)
            ((= index 0) (car args))
            (else (%llama-optional-argument (cdr args) (- index 1)))))

    (define (%llama-rest-argument args count)
      ;; ARGS with its first COUNT elements removed - the Elisp `&rest'
      ;; parameter's value.
      ;;--------------------------------------------------------------
      (cond ((null? args) args)
            ((= count 0) args)
            (else (%llama-rest-argument (cdr args) (- count 1)))))

    ;;----------------------------------------------------------------
    ;; The collector - `llama.el:196'-`:252'
    ;;----------------------------------------------------------------

    (define *llama-unused-argument* (gensym "llama--unused-argument"))
    ;; ^ `llama--unused-argument' (`llama.el:194'): the sentinel a `_'
    ;; placeholder's occurrence is replaced with, so the parent list
    ;; drops it from the body while the parameter stays.

    (define (%llama-placeholder name)
      ;; `(string-match "\\`\\(_\\)?[%&]\\([1-9*]\\)?\\'" name)' and its
      ;; two groups: `(POSITION . UNUSED?)', or #f.
      ;;--------------------------------------------------------------
      (let ((found (string-match "\\`\\(_\\)?[%&]\\([1-9*]\\)?\\'" name)))
        (and found
             (cons (let ((digit (match-string 2 name)))
                     (cond ((equal? digit "*") 0)
                           ((not digit) 1)
                           (else (string->number digit))))
                   (and (match-string 1 name) #t)))))

    (define (%llama-collect expr args fnpos backquoted unquote)
      ;; GNU Emacs's `llama--collect': walk EXPR, recording each
      ;; placeholder in the slot ARGS names and answering EXPR with
      ;; unused placeholders replaced by the sentinel. `FPOS' is
      ;; whether EXPR is in function position (a `%' or `&' there is
      ;; not a placeholder), `BACKQUOTED' whether it is inside a
      ;; quasiquote and `UNQUOTE' whether inside an unquote there.
      ;;--------------------------------------------------------------
      (cond
       ((and (pair? expr) (memq (car expr) '(llama quote))) expr)
       ((and backquoted (symbol? expr)) expr)
       ((and backquoted (pair? expr)
             (memq (car expr) '(unquote unquote-splicing)))
        (list (car expr) (%llama-collect (cadr expr) args #f #f #t)))
       ((and (pair? expr) (memq (car expr) '(quasiquote unquote-splicing)))
        (list (car expr) (%llama-collect (cadr expr) args #f #t #f)))
       ((symbol? expr)
        (let ((placeholder (%llama-placeholder (symbol->string expr))))
          (if (not placeholder)
              expr
              (let ((pos (car placeholder)))
                (unless (and fnpos (not unquote) (memq expr '(% &)))
                  (let ((sym (vector-ref args pos)))
                    (when (and sym (not (equal? expr sym)))
                      (error "`~a' and `~a' are mutually exclusive" sym expr))
                    (vector-set! args pos expr)))
                (if (cdr placeholder) *llama-unused-argument* expr)))))
       ((or (pair? expr) (vector? expr))
        (%llama-collect-sequence expr args fnpos backquoted (vector? expr)))
       (else expr)))

    (define (%llama-last-pair pair)
      ;; The last pair of PAIR - SRFI-1's `last-pair'.
      ;;--------------------------------------------------------------
      (if (pair? (cdr pair)) (%llama-last-pair (cdr pair)) pair))

    (define (%llama-collect-sequence expr args fnpos backquoted vectorp)
      ;; The C's `((or (listp expr) (vectorp expr)) ...)' arm: collect
      ;; the elements left to right, stopping at an improper tail or
      ;; before an `unquote' (which a quasiquote's list must keep), then
      ;; attach the transformed remainder with `set-cdr', as the C's
      ;; `(setcdr (last ret) ...)' does.
      ;;--------------------------------------------------------------
      (let* ((lst (if vectorp (vector->list expr) expr))
             (fnpos (and (not vectorp) (not backquoted) #t))
             (ret '())
             (tail #f))
        (let loop ((rest lst) (fnpos fnpos))
          (cond
           ((pair? rest)
            (let ((elt (%llama-collect (car rest) args fnpos backquoted #f)))
              (unless (eq? elt *llama-unused-argument*)
                (set! ret (cons elt ret)))
              (let ((next (cdr rest)))
                (if (and (pair? next) (eq? (car next) 'unquote))
                    (set! tail next)
                    (loop next #f)))))
           (else (set! tail rest))))
        (let ((ret (reverse ret)))
          (when tail
            ;; `(setcdr (last ret) ...)': `last-pair' is SRFI-1's, not
            ;; `(scheme base)`'s.
            (set-cdr! (%llama-last-pair ret)
                      (%llama-collect tail args #f backquoted #f)))
          (if vectorp (list->vector ret) ret))))

    ;;----------------------------------------------------------------
    ;; The parameter list - `llama.el:149'-`:189'
    ;;----------------------------------------------------------------

    (define (%llama-optional-symbol? symbol)
      ;; `(string-match-p "\\`_?&" (symbol-name ...))'.
      ;;--------------------------------------------------------------
      (string-match "\\`_?&" (symbol->string symbol)))

    (define (%llama-mandatory-symbol? symbol)
      ;; `(string-match-p "\\`_?%" (symbol-name ...))'.
      ;;--------------------------------------------------------------
      (string-match "\\`_?%" (symbol->string symbol)))

    (define (%llama-positions args)
      ;; The C's first `mapcar': walk positions K..1, where K is the
      ;; highest one used, naming each empty slot `_%N' or `_&N' after
      ;; the optionality of the nearest non-empty slot above it; then
      ;; `(nreverse ...)' puts the names in position order.
      ;;--------------------------------------------------------------
      (let ((k (let loop ((i 9))
                 (cond ((= i 0) 0)
                       ((vector-ref args i) i)
                       (else (loop (- i 1)))))))
        (let loop ((i k) (opt #f) (acc '()))
          (if (= i 0)
              ;; Descending `cons' leaves the names in position order,
              ;; which is what the C's `(nreverse ...)' arrives at.
              acc
              (let ((slot (vector-ref args i)))
                (cond (slot
                       (loop (- i 1) (%llama-optional-symbol? slot)
                             (cons slot acc)))
                      (else
                       (loop (- i 1) opt
                             (cons (string->symbol
                                    (string-append (if opt "_&" "_%")
                                                   (number->string i)))
                                   acc)))))))))

    (define (%llama-partition names)
      ;; The C's second `mapcar': decide which positions are mandatory
      ;; and which optional (`%' after `&' is an error), answering
      ;; `(values MANDATORY OPTIONAL)' in position order.
      ;;--------------------------------------------------------------
      (let loop ((ns names) (opt #f) (mand '()) (opts '()))
        (cond ((null? ns) (values (reverse mand) (reverse opts)))
              ((%llama-mandatory-symbol? (car ns))
               (when opt
                 (error "`~a' cannot follow optional arguments" (car ns)))
               (loop (cdr ns) opt (cons (car ns) mand) opts))
              (else (loop (cdr ns) #t mand (cons (car ns) opts))))))

    ;;----------------------------------------------------------------
    ;; The macro - `llama.el:93'-`:189'
    ;;----------------------------------------------------------------

    (define (%llama-check-fn fn body)
      ;; `fn' must be a symbol, or - with no body - a quasiquote form,
      ;; which llama turns into the `quasiquote' call itself.
      ;;--------------------------------------------------------------
      (cond ((symbol? fn) (values fn body))
            ((and (pair? fn) (eq? (car fn) 'quasiquote) (null? body))
             (values 'quasiquote (cdr fn)))
            (else (error "Wrong type argument: symbolp ~a" fn))))

    (define (%llama-expand stx fn body)
      ;; Build the expansion as data and give it the *call site's*
      ;; lexical context, so the generated parameter names (`%1',
      ;; `&3', ...) bind the placeholders written in the body.
      ;;--------------------------------------------------------------
      (let-values (((fn body) (%llama-check-fn fn body)))
        (let* ((args (make-vector 10 #f))
               (collected (%llama-collect (cons fn body) args #f #f #f))
               (body (cdr collected))
               (rest (vector-ref args 0))
               (names (%llama-positions args)))
          (let-values (((mandatory optional) (%llama-partition names)))
            (let* ((g (gensym "llama-rest"))
                   (bindings
                    (append
                     (let loop ((os optional) (i 0) (acc '()))
                       (cond ((null? os) (reverse acc))
                             (else
                              (loop (cdr os) (+ i 1)
                                    (cons (list (car os)
                                                (list '%llama-optional-argument
                                                      g i))
                                          acc)))))
                     (if rest
                         (list (list rest
                                     (list '%llama-rest-argument g
                                           (length optional))))
                         '())))
                   (params (if (or (pair? optional) rest)
                               (append mandatory g)
                               mandatory))
                   (call (cons fn body))
                   (form (if (null? bindings)
                             (list 'lambda params call)
                             (list 'lambda params
                                   (list 'let bindings call)))))
              (datum->syntax stx form))))))

    (define-syntax llama
      (lambda (stx)
        ;; The transformer needs the form as *data* - the collector
        ;; walks it - and `syntax->datum' is what a syntax-case clause
        ;; would hand each piece; taking the whole form keeps it in one
        ;; expression (Guile refuses `(syntax fn)' for a pattern
        ;; variable outside a template: "reference to pattern variable
        ;; outside syntax form").
        (let ((form (syntax->datum stx)))
          (%llama-expand stx (cadr form) (cddr form)))))

    ;;----------------------------------------------------------------
    ;; Partial application - `llama.el:510'-`:565'
    ;;----------------------------------------------------------------

    (define (llama--left-apply-partially fn . args)
      ;; GNU Emacs's `llama--left-apply-partially': "Return a function
      ;; that is like FN, but with ARGS prepended." llama's example
      ;; binds it to `partial' with `(setq ...)'.
      ;;--------------------------------------------------------------
      (lambda extra-args
        (apply fn (append args extra-args))))

    (define (llama--right-apply-partially fn . args)
      ;; GNU Emacs's `llama--right-apply-partially': the same with ARGS
      ;; appended.
      ;;--------------------------------------------------------------
      (lambda extra-args
        (apply fn (append extra-args args))))))
