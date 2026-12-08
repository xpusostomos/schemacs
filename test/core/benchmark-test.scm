;; `benchmark.el''s forms, and alloc.c's two counters under them.
;;
;; Timings are hardware; what is pinned here is the *shape* Emacs
;; documents - `benchmark-call' answers `(TIME GC GCTIME)',
;; `benchmark-elapse' a number of seconds, the adaptive form prepends
;; the repetition count - and that the bodies run the number of times
;; the macros promise.  The counter and message rows are Emacs's own
;; observable behaviour.
;;
;; `benchmark-run-compiled' expands to a form naming `current-module',
;; so a user of it imports `(guile)''s (see the library header).

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) current-module gc)
        (only (schemacs alloc) gcs-done gc-elapsed)
        (only (schemacs editfns) *message-log-function*)
        (only (schemacs subr) string-prefix-p)
        (only (schemacs core benchmark)
              benchmark-elapse benchmark-call benchmark-run
              benchmark-run-compiled benchmark benchmark-progn))

(test-begin "schemacs_core_benchmark")

;; alloc.c's counters, as `(schemacs alloc)' reads them.
(test-assert (integer? (gcs-done)))
(test-assert (>= (gcs-done) 0))
(test-assert (number? (gc-elapsed)))
(test-assert (>= (gc-elapsed) 0))
(let ((before (gcs-done)))
  (gc)
  (test-assert (>= (gcs-done) before)))

;; benchmark-elapse is a number of seconds.
(let ((elapsed (benchmark-elapse (car (list 1)))))
  (test-assert (number? elapsed))
  (test-assert (>= elapsed 0)))

;; benchmark-call's answer is (TIME GC GCTIME), every field a number.
(let ((result (benchmark-call (lambda () 1))))
  (test-equal 3 (length result))
  (test-assert (number? (car result)))
  (test-assert (integer? (cadr result)))
  (test-assert (number? (caddr result))))
;; with an explicit repetition count
(let ((result (benchmark-call (lambda () 1) 10)))
  (test-equal 3 (length result))
  (test-assert (number? (car result))))
;; a float REPETITIONS is the adaptive form: (REPETITIONS TIME GC GCTIME).
;;
;; The target is below one call of this body, so the first reading
;; already exceeds it and the adaptive loop stops at REPETITIONS 1.
;; (Growing the count is not pinned: Emacs's own loop cannot always
;; progress either - `(max repetitions (min (ceiling missing-iter)
;; (* 10 repetitions)))' can settle below the target and repeat the
;; same count - and this tree's microsecond clock, unlike Emacs's
;; nanosecond one, has no start-up noise to bump the first reading.
;; DEPARTURES.md records both hazards under benchmark.el.)
(let ((result (benchmark-call
               (lambda ()
                 (let loop ((i 0)) (when (< i 20000) (loop (+ i 1)))))
               0.0001)))
  (test-equal 4 (length result))
  (test-assert (integer? (car result)))
  (test-assert (>= (car result) 1)))

;; benchmark-run runs the body exactly REPETITIONS times.
(let ((n 0))
  (benchmark-run 4 (set! n (+ n 1)))
  (test-equal 4 n))
;; a first argument that is neither a natural number nor a symbol is
;; the first body form, and the body runs once (benchmark.el:110).
(let ((n 0))
  (benchmark-run (set! n (+ n 1)))
  (test-equal 1 n))
;; no arguments at all: one repetition of the empty body, as Emacs's
;; `(lambda ())' does.
(test-equal 3 (length (benchmark-run)))

;; benchmark-run-compiled runs the compiled body the same way.  Its body
;; is compiled from data against the calling module, so - as with Emacs's
;; byte-compiled lambda - it sees module bindings and not a lexical
;; environment; a `let'-bound name would be `Unbound variable' in both
;; editors.  The counter is therefore a top-level definition.
(define compiled-n 0)
(benchmark-run-compiled 3 (set! compiled-n (+ compiled-n 1)))
(test-equal 3 compiled-n)
(test-equal 3 (length (benchmark-run-compiled)))

;; benchmark-progn answers the body's value and messages the elapsed
;; time.
(let ((messages '()))
  (parameterize ((*message-log-function*
                  (lambda (text) (set! messages (cons text messages)))))
    (test-equal 42 (benchmark-progn (+ 40 2))))
  (test-equal 1 (length messages))
  (test-assert (string-prefix-p "Elapsed time: " (car messages))))

;; the `benchmark' command takes a form, evaluates it as a lambda and
;; prints `Elapsed time:' the same way.
(let ((messages '()))
  (parameterize ((*message-log-function*
                  (lambda (text) (set! messages (cons text messages)))))
    (benchmark 2 '(+ 1 2)))
  (test-equal 1 (length messages))
  (test-assert (string-prefix-p "Elapsed time: " (car messages))))
(let ((messages '()))
  (parameterize ((*message-log-function*
                  (lambda (text) (set! messages (cons text messages)))))
    (benchmark 1 '(lambda () 42)))
  (test-equal 1 (length messages)))

(test-end "schemacs_core_benchmark")
