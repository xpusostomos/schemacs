;; Tests for `(schemacs eval)': GNU Emacs's `src/eval.c' pieces this
;; tree carries.  `func-arity' is exercised with Scheme procedures; a
;; procedure here is what Emacs calls a function.

(import (scheme base)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs eval) funcall func-arity)
        (only (schemacs subr) error-message-string))

(test-begin "schemacs_eval")

(test-equal "funcall applies a procedure"
  '(1 2 3)
  (funcall list 1 2 3))

(test-equal "func-arity of two required args"
  '(2 . 2)
  (func-arity (lambda (a b) #t)))

(test-equal "func-arity of one required and a rest arg"
  '(1 . many)
  (func-arity (lambda (a . rest) #t)))

(test-equal "func-arity of all-rest args"
  '(0 . many)
  (func-arity (lambda args #t)))

(test-equal "func-arity of zero args"
  '(0 . 0)
  (func-arity (lambda () #t)))

(test-equal "func-arity rejects a non-function"
  "Invalid function: 5"
  (guard (e (else (error-message-string e)))
    (func-arity 5)
    #f))

(test-end)
