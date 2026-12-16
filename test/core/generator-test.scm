;; Tests for `(schemacs core generator)'.  Emacs's `generator.el' is
;; implemented here over Guile's delimited continuations rather than a
;; CPS source transformation, so the expected values are the public
;; `iter-*' semantics from Emacs 31.1 (the iterator results, the
;; iter-end-of-sequence return value, sent values, `iter-yield-from',
;; `iter-close' and `iter-do').  The CPS internals (`cps-*') do not
;; exist in this port, as recorded in DEPARTURES.md.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs core generator)
              iter-defun iter-lambda iter-make iter-yield iter-yield-from
              iter-next iter-close iter-do iter-empty
              iter-end-of-sequence? iter-end-of-sequence-value))

(test-begin "schemacs_core_generator")

(iter-defun count-up (n)
  (let loop ((i 0))
    (if (< i n)
        (begin (iter-yield i) (loop (+ i 1)))
        'finished)))

(define (next-value it)
  (guard (e ((iter-end-of-sequence? e)
             (list 'end (iter-end-of-sequence-value e)))
            (else (raise e)))
    (iter-next it)))

(test-equal "iter-next yields the sequence and then raises iter-end-of-sequence with the return value"
  '(0 1 2 (end finished))
  (let ((it (count-up 3)))
    (list (iter-next it) (iter-next it) (iter-next it) (next-value it))))

(test-equal "iter-yield returns the value passed to the next iter-next"
  '(0 5 9)
  (let ((it ((iter-lambda ()
               (let loop ((x 0))
                 (set! x (iter-yield x))
                 (loop x))))))
    (list (iter-next it) (iter-next it 5) (iter-next it 9))))

(test-equal "iter-yield-from delegates values, sends and the sub-iterator's return value"
  '(a 0 1 (after finished) (end outer))
  (let* ((it ((iter-lambda ()
                (iter-yield 'a)
                (let ((r (iter-yield-from (count-up 2))))
                  (iter-yield (list 'after r)))
                'outer))))
    (list (iter-next it) (iter-next it) (iter-next it)
          (iter-next it) (next-value it))))

(test-equal "iter-do binds each value and returns the iterator's return value"
  '((0 1 2) finished)
  (let ((acc '()))
    (let ((r (iter-do (v (count-up 3))
               (set! acc (cons v acc)))))
      (list (reverse acc) r))))

(test-equal "iter-make produces an iterator"
  '(1 2 (end done))
  (let ((it (iter-make (iter-yield 1) (iter-yield 2) 'done)))
    (list (iter-next it) (iter-next it) (next-value it))))

(test-equal "iter-empty always ends with nil"
  '((end #f))
  (list (next-value iter-empty)))

(test-equal "iter-close stops a suspended iterator; a closed iterator stays ended"
  (list 0 #f (list 'end #f))
  (let ((it (count-up 5)))
    (list (iter-next it)
          (iter-close it)
          (next-value it))))

(test-equal "iter-close runs the continuation's cleanup and closes a sub-iterator"
  '((end #f) (end #f) #f #f)
  (let* ((sub (iter-make (iter-yield 1)
                         (let loop () (iter-yield 2) (loop))))
         (outer (iter-make
                 (iter-yield-from sub)
                 'done)))
    ;; Close the outer while it is suspended inside yield-from.
    (iter-next outer)
    (iter-close outer)
    ;; Both iterators are ended; iter-close is idempotent.
    (list (next-value outer) (next-value sub)
          (iter-close outer) (iter-close sub))))

(test-equal "an error in a generator ends it"
  '(1 error end)
  (let ((it (iter-make (iter-yield 1) (error "boom") (iter-yield 2))))
    (list (iter-next it)
          (guard (e (else 'error))
            (iter-next it))
          (guard (e ((iter-end-of-sequence? e) 'end)
                    (else 'error))
            (iter-next it)))))

(test-equal "nested generators do not interfere"
  '(0 1 0 1)
  (let* ((outer ((iter-lambda ()
                   (iter-yield-from (count-up 2))
                   (iter-yield-from (count-up 2))))))
    (list (iter-next outer) (iter-next outer)
          (iter-next outer) (iter-next outer))))

(test-end "schemacs_core_generator")
