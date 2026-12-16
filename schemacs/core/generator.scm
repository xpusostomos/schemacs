(define-library (schemacs core generator)
  ;; GNU Emacs's `lisp/emacs-lisp/generator.el' in function: generators
  ;; and iterators.
  ;;
  ;; **The representation is Guile's delimited continuations, not a CPS
  ;; source transformation.**  Emacs's `generator.el' compiles the body
  ;; of an `iter-defun'/`iter-lambda' into a continuation-passing state
  ;; machine because Emacs Lisp has no first-class continuations.  Scheme
  ;; has them, so this port implements the same public API directly with
  ;; `call-with-prompt' and `abort-to-prompt': a generator body runs
  ;; normally, `iter-yield' aborts to the prompt installed by `iter-next'
  ;; with the yielded value, the prompt handler stores the resumed
  ;; continuation on the iterator, and the next `iter-next' re-enters it.
  ;; The `cps-*' compiler and its state symbols therefore do not exist
  ;; here; they are dead code for a language that already has
  ;; continuations.  This is a deliberate host-language departure,
  ;; recorded in DEPARTURES.md.
  ;;
  ;; One semantic difference follows from that representation: an
  ;; `iter-yield' inside a Scheme `dynamic-wind' runs that wind's
  ;; after-thunk when it yields (and before-thunk on resume), because
  ;; leaving a dynamic extent through a continuation always runs its
  ;; wind.  Emacs's CPS version defers the unwind forms until the
  ;; iterator closes.  Eshell's generators do not use `dynamic-wind' in
  ;; their bodies.
  ;;
  ;; The public names are Emacs's: `iter-defun', `iter-lambda',
  ;; `iter-make', `iter-yield', `iter-yield-from', `iter-next',
  ;; `iter-close', `iter-do' and `iter-empty'.  Conditions are Scheme
  ;; records: `iter-end-of-sequence?' and `iter-end-of-sequence-value'
  ;; stand in for Emacs's `(signal 'iter-end-of-sequence VALUE)' /
  ;; `(condition-case err ... (iter-end-of-sequence (cdr err)))'.
  ;;
  ;; Reference: <https://git.savannah.gnu.org/cgit/emacs.git/tree/lisp/emacs-lisp/generator.el>

  (import (scheme base)
          (only (guile) call-with-prompt abort-to-prompt))

  (export iter-defun iter-lambda iter-make
          iter-yield iter-yield-from
          iter-next iter-close iter-do iter-empty
          iter-end-of-sequence?
          iter-end-of-sequence-value)

  (begin

    (define-record-type <iter-end-of-sequence>
      (make-iter-end-of-sequence value)
      iter-end-of-sequence?
      (value iter-end-of-sequence-value))
    ;; ^ Emacs's `(signal 'iter-end-of-sequence VALUE)'.  The value is
    ;; the generator's return value, or nil for `iter-empty'.

    (define-record-type <close-sentinel>
      (make-close-sentinel tag)
      close-sentinel?
      (tag close-sentinel-tag))

    (define-record-type <generator-state>
      (make-generator-state tag state resume return-value active)
      generator-state?
      (tag generator-state-tag)
      (state generator-state-state set-generator-state!)
      (resume generator-state-resume set-generator-state-resume!)
      (return-value generator-state-return-value
                    set-generator-state-return-value!)
      (active generator-state-active set-generator-state-active!))

    (define *current-generator*
      (make-parameter #f))
    ;; ^ The state of the generator currently executing, so `iter-yield'
    ;; finds its prompt.  Emacs's CPS code has the iterator's variables
    ;; lexically; a Scheme continuation keeps this dynamic binding
    ;; across a yield and resume.

    (define (make-iterator thunk)
      (let ((state (make-generator-state (list 'generator-tag) 'new #f #f '())))
        (define (close-active-subiterators!)
          (for-each iter-close
                    (reverse (generator-state-active state)))
          (set-generator-state-active! state '()))
        (define (iter op val)
          (cond
           ((eq? op 'next)
            (let ((st (generator-state-state state)))
              (cond
               ((eq? st 'done)
                (raise (make-iter-end-of-sequence
                        (generator-state-return-value state))))
               (else
                (parameterize ((*current-generator* state))
                  (let ((yielded #f))
                    (guard (e (else
                               (close-active-subiterators!)
                               (set-generator-state! state 'done)
                               (set-generator-state-resume! state #f)
                               (raise e)))
                      (let ((result
                             (call-with-prompt
                              (generator-state-tag state)
                              (lambda ()
                                (cond
                                 ((eq? st 'new)
                                  (set-generator-state! state 'running)
                                  (thunk))
                                 (else
                                  (let ((k (generator-state-resume state)))
                                    (set-generator-state-resume! state #f)
                                    (set-generator-state! state 'running)
                                    (k val)))))
                              (lambda (k v)
                                (set! yielded #t)
                                (set-generator-state-resume! state k)
                                (set-generator-state! state 'suspended)
                                v))))
                        (if yielded
                            result
                            (begin
                              (set-generator-state! state 'done)
                              (set-generator-state-resume! state #f)
                              (set-generator-state-return-value! state result)
                              (raise (make-iter-end-of-sequence result))))))))))))
           ((eq? op 'close)
            (let ((st (generator-state-state state)))
              (cond
               ((eq? st 'done) #f)
               ((eq? st 'new)
                (set-generator-state! state 'done)
                (set-generator-state-resume! state #f)
                #f)
               (else
                (close-active-subiterators!)
                (let ((close-tag (list 'close-tag)))
                  (parameterize ((*current-generator* state))
                    (guard (e (else
                               (set-generator-state! state 'done)
                               (set-generator-state-resume! state #f)
                               (raise e)))
                      (call-with-prompt
                       close-tag
                       (lambda ()
                         (call-with-prompt
                          (generator-state-tag state)
                          (lambda ()
                            ((generator-state-resume state)
                             (make-close-sentinel close-tag)))
                          (lambda (k v)
                            (set-generator-state-resume! state k)
                            v)))
                       (lambda (k v)
                         (set-generator-state! state 'done)
                         (set-generator-state-resume! state #f)
                         #f)))))))))
           (else (error "Unknown iterator operation ~a" op))))
        iter))

    (define (iter-yield value)
      "When used inside a generator, yield control to CALLER.
The caller of `iter-next' receives VALUE, and the next call to
`iter-next' resumes execution with the form immediately following this
`iter-yield' call."
      (let ((state (*current-generator*)))
        (if (not state)
            (error "`iter-yield' used outside a generator")
            (let ((sent (abort-to-prompt (generator-state-tag state) value)))
              (if (close-sentinel? sent)
                  (abort-to-prompt (close-sentinel-tag sent) #f)
                  sent)))))

    (define (iter-next iterator . rest)
      "Extract a value from an iterator.
YIELD-RESULT becomes the return value of `iter-yield' in the
context of the generator.

This routine raises the `iter-end-of-sequence' condition if the
iterator cannot supply more values."
      (iterator 'next (if (pair? rest) (car rest) #f)))

    (define (iter-close iterator)
      "Terminate an iterator early.
Run any `unwind-protect' handlers in scope at the point ITERATOR
is blocked."
      (iterator 'close #f))

    (define (iter-yield-from subiterator)
      "When used inside a generator function, delegate to a sub-iterator.
The values that the sub-iterator yields are passed directly to
the caller, and values supplied to `iter-next' are sent to the
sub-iterator.  `iter-yield-from' evaluates to the value that the
sub-iterator function returns via `iter-end-of-sequence'."
      (let ((state (*current-generator*)))
        (if (not state)
            (error "`iter-yield-from' used outside a generator")
            (begin
              (set-generator-state-active!
               state (cons subiterator (generator-state-active state)))
              (guard (e (else
                         (set-generator-state-active!
                          state
                          (let loop ((l (generator-state-active state)))
                            (cond ((null? l) '())
                                  ((eq? (car l) subiterator) (cdr l))
                                  (else (cons (car l) (loop (cdr l)))))))
                         (raise e)))
                (let loop ((sent #f))
                  (let ((r (guard (e ((iter-end-of-sequence? e)
                                      (cons 'done
                                            (iter-end-of-sequence-value e)))
                                    (else (raise e)))
                             (cons 'emit (iter-next subiterator sent)))))
                    (if (eq? (car r) 'done)
                        (begin
                          (set-generator-state-active!
                           state
                           (let drop ((l (generator-state-active state)))
                             (cond ((null? l) '())
                                   ((eq? (car l) subiterator) (cdr l))
                                   (else (cons (car l) (drop (cdr l)))))))
                          (cdr r))
                        (loop (iter-yield (cdr r)))))))))))

    (define (iter-empty op val)
      "Trivial iterator that always signals the end of sequence."
      (if (eq? op 'close)
          #f
          (raise (make-iter-end-of-sequence #f))))

    (define-syntax iter-make
      (syntax-rules ()
        ((_ body ...)
         (make-iterator (lambda () body ...)))))

    (define-syntax iter-lambda
      (syntax-rules (declare)
        ((_ formals (declare rest ...) body ...)
         (lambda formals
           (make-iterator (lambda () body ...))))
        ((_ formals body ...)
         (lambda formals
           (make-iterator (lambda () body ...))))))

    (define-syntax iter-defun
      (syntax-rules (declare)
        ((_ name formals (declare rest ...) body ...)
         (define (name . formals)
           (make-iterator (lambda () body ...))))
        ((_ name formals body ...)
         (define (name . formals)
           (make-iterator (lambda () body ...))))))

    (define (iter-do-proc iterator body)
      (let loop ()
        (let* ((r (guard (e ((iter-end-of-sequence? e)
                             (list 'done (iter-end-of-sequence-value e)))
                            (else (raise e)))
                     (list 'yield (iter-next iterator)))))
          (if (eq? (car r) 'done)
              (cadr r)
              (begin (body (cadr r)) (loop))))))

    (define-syntax iter-do
      (syntax-rules ()
        ((_ (var iterator) body ...)
         (iter-do-proc iterator (lambda (var) body ...)))))))
