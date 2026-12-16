;; Tests for `(schemacs eshell em-xtra)': GNU Emacs's
;; `lisp/eshell/em-xtra.el'.  Expectations marked Emacs were measured
;; on installed GNU Emacs 31.1 (`emacs -Q --batch`).

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs eshell em-xtra)
              *calc-eval-function* *find-name-dired-function*
              *find-grep-dired-function*
              eshell/expr eshell/substitute eshell/count eshell/mismatch
              eshell/union eshell/intersection eshell/set-difference
              eshell/set-exclusive-or eshell/ff eshell/gf)
        (only (schemacs eshell esh-util) eshell-alias-function-info))

(test-begin "schemacs_eshell_em_xtra")

;;------------------------------------------------------------------
;; The alias wrappers (all Emacs-measured answers for cl-* over equal).
;;------------------------------------------------------------------

(test-equal "eshell/substitute"
  '("x" "x" "b" "x")
  (eshell/substitute "x" "a" '("a" "x" "b" "a")))

(test-equal "eshell/count"
  2
  (eshell/count "a" '("a" "b" "a")))

(test-equal "eshell/count with :start"
  1
  (eshell/count "a" '("a" "b" "a") ':start 1))

(test-equal "eshell/mismatch"
  1
  (eshell/mismatch '("a" "b" "c") '("a" "x" "c")))

(test-equal "eshell/mismatch equal"
  #f
  (eshell/mismatch '("a" "b") '("a" "b")))

(test-equal "eshell/mismatch prefix"
  2
  (eshell/mismatch '("a" "b") '("a" "b" "c")))

(test-equal "eshell/mismatch from-end"
  1
  (eshell/mismatch '("a" "b" "c") '("a" "x" "c") ':from-end #t))

(test-equal "eshell/union"
  '("a" "b" "c")
  (sort (eshell/union '("a" "b") '("b" "c")) string<?))

(test-equal "eshell/intersection"
  '("b")
  (eshell/intersection '("a" "b") '("b" "c")))

(test-equal "eshell/set-difference"
  '("a")
  (eshell/set-difference '("a" "b") '("b" "c")))

(test-equal "eshell/set-exclusive-or"
  '("a" "c")
  (sort (eshell/set-exclusive-or '("a" "b") '("b" "c")) string<?))

;;------------------------------------------------------------------
;; Seams and alias registry.
;;------------------------------------------------------------------

(test-equal "eshell/expr uses the calc seam"
  "40 + 2 ; \n"
  (parameterize ((*calc-eval-function* (lambda (s) s)))
    (eshell/expr "40" "+" "2" ";" "\n")))

(test-assert "eshell/expr signals when calc is unset"
  (guard (e (#t #t))
    (parameterize ((*calc-eval-function* (lambda (s) (error "no calc"))))
      (eshell/expr "1+1"))
    #f))

(let ((seen '()))
  (parameterize ((*find-name-dired-function*
                  (lambda (dir pattern)
                    (set! seen (list dir pattern)))))
    (eshell/ff "/tmp" "*.c"))
  (test-equal "eshell/ff seam arguments" '("/tmp" "*.c") seen))

(let ((seen '()))
  (parameterize ((*find-grep-dired-function*
                  (lambda (dir regexp)
                    (set! seen (list dir regexp)))))
    (eshell/gf "/tmp" "foo"))
  (test-equal "eshell/gf seam arguments" '("/tmp" "foo") seen))

(test-assert "alias registry has the xtra commands"
  (and (eshell-alias-function-info "expr")
       (eshell-alias-function-info "substitute")
       (eshell-alias-function-info "count")
       (eshell-alias-function-info "mismatch")
       (eshell-alias-function-info "union")
       (eshell-alias-function-info "intersection")
       (eshell-alias-function-info "set-difference")
       (eshell-alias-function-info "set-exclusive-or")
       (eshell-alias-function-info "ff")
       (eshell-alias-function-info "gf")))

(test-end)
