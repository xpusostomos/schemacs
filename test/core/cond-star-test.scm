;; Tests for `(schemacs core cond-star)': GNU Emacs's `cond*' macro
;; and the `match*' pattern engine (`lisp/emacs-lisp/cond-star.el'),
;; ported because `transient.el' writes its selector chains with
;; `cond*', `bind*' and `bind-and*'.
;;
;; Every expectation is Emacs 31.1's own answer, measured with
;; `emacs -Q --batch' first, with Elisp's nil written as #f and its t
;; as #t. The names `nil' and `t' inside a *pattern* are written #f
;; and #t here; the pattern engine accepts either spelling of nil.
;;
;; **One row is deliberately Emacs 32's answer, not the installed
;; 31.1's**: `(match* (vector a b) ...)` works here. Emacs 31.1's
;; cond-star has the `aref' arguments swapped (`(aref ,i ,data)`,
;; `cond-star.el:668' in its source) and raises `wrong-type-argument'
;; for every vector pattern; the source in `GITE/emacs' - which this
;; port follows - has `(aref ,data ,i)'. See DEPARTURES.md.
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs core cond-star)
 (only (schemacs search) match-string))

(test-begin "schemacs_core_cond_star")

;; -------------------------------------------------------------------------------------------------
;; Clauses and bindings

(test-equal "ordinary conditions and an exit"
            2
            (cond* (#f 1) (#t 2)))
(test-equal "a first clause starting with t is non-exit and falls through"
            2
            (cond* (#t 1) (#t 2)))
(test-equal "bind* binds for its body"
            10
            (cond* ((bind* (x 5)) (* x 2))))
(test-equal "bind*'s later bindings see the earlier ones"
            6
            (cond* ((bind* (x 5) (y (+ x 1))) y)))
(test-equal "a bare binding is bound to nil"
            'no
            (cond* ((bind* x) (if x 1 2)) (#t 'no)))
(test-equal "bind-and* binds all of them"
            7
            (cond* ((bind-and* (x 3) (y 4)) (+ x y))))
(test-equal "bind-and*'s later bindings see the earlier ones"
            6
            (cond* ((bind-and* (a 5) (b (+ a 1))) b) (#t 'no)))
(test-equal "and a bind-and* value may itself be a cond*"
            '((1 2) yes)
            (cond* ((bind-and* (a (list 1 2))
                               (b (cond* ((bind* (x 5)))
                                         ((= x 5) 'yes)
                                         (#t 'no))))
                    (list a b))
                   (#t 'no)))
(test-equal "a false bind-and* binding falls to the next clause"
            'yes
            (cond* ((bind-and* (x #f) (y 4)) 'no) (#t 'yes)))
(test-equal "a non-exit bind* runs its body and then the next clause"
            1
            (cond* ((bind* (x 10)) x) ((bind-and* (y 1)) y)))
(test-equal "the :non-exit keyword makes an ordinary clause non-exit"
            'second
            (cond* ((> 2 1) 'first :non-exit) (#t 'second)))
(test-equal "a final bind* whose first value is nil answers nil"
            #f
            (cond* ((bind* (x #f)) 'yes)))
(test-equal "user code keeps the caller's lexical bindings"
            'ok
            (let ((car 1)) (cond* ((= car 1) 'ok))))

;; -------------------------------------------------------------------------------------------------
;; match*

(test-equal "a list pattern destructures"
            '(1 2)
            (cond* ((match* (list a b) '(1 2)) (list a b))))
(test-equal "a cons pattern destructures"
            '(1 2)
            (cond* ((match* (cons a b) '(1 . 2)) (list a b))))
(test-equal "a quoted constant matches"
            'yes
            (cond* ((match* '(1 2) '(1 2)) 'yes) (#t 'no)))
(test-equal "an or pattern's first matching arm wins"
            '(1 2)
            (cond* ((match* (or (list a b) (list a)) '(1 2)) (list a b))))
(test-equal "a constrained variable binds when the predicate holds"
            5
            (cond* ((match* (integer? x) 5) x)))
(test-equal "a vector pattern destructures (Emacs 32's answer; see the header)"
            '(1 2)
            (cond* ((match* (vector a b) (vector 1 2)) (list a b))))
(test-equal "a string pattern is a whole-string regexp"
            'yes
            (cond* ((match* "foo" "foo") 'yes) (#t 'no)))
(test-equal "an rx pattern binds its groups"
            "123"
            (cond* ((match* (rx (group (+ digit))) "abc123")
                    (match-string 1 "abc123"))))

;; -------------------------------------------------------------------------------------------------
;; pcase*

(test-equal "pcase* binds a symbol pattern"
            7
            (cond* ((pcase* x 7) x)))

;; -------------------------------------------------------------------------------------------------
;; The helper functions - the C's own answers

(test-equal "a clause starting with t is non-exit"
            #t
            (cond*-non-exit-clause-p '(#t 1)))
(test-equal "a bind* clause is non-exit"
            #t
            (cond*-non-exit-clause-p '((bind* (x 1)) 2)))
(test-equal "a one-element match* clause answers the memq tail"
            '(match* pcase*)
            (cond*-non-exit-clause-p '((match* x y))))
(test-equal "a clause ending in :non-exit is non-exit"
            #t
            (cond*-non-exit-clause-p '((> 1 0) 1 :non-exit)))
(test-equal "an ordinary clause is not non-exit"
            #f
            (cond*-non-exit-clause-p '((> 1 0) 1)))
(test-equal "a one-element t clause is not non-exit"
            #f
            (cond*-non-exit-clause-p '(#t)))
(test-equal "the substance of a t clause keeps t first"
            '(#t 1)
            (cond*-non-exit-clause-substance '(#t 1)))
(test-equal "the substance drops a final :non-exit"
            '((> 1 0) 1)
            (cond*-non-exit-clause-substance '((> 1 0) 1 :non-exit)))
(test-equal "the substance of a bind* clause is the clause"
            '((bind* (x 1)) 2)
            (cond*-non-exit-clause-substance '((bind* (x 1)) 2)))
(test-equal "cond*and of nothing is t"
            #t
            (cond*-and '()))
(test-equal "cond*and removes t's"
            #t
            (cond*-and '(#t #t)))
(test-equal "cond*and of one form is that form"
            'a
            (cond*-and '(#t a)))
(test-equal "cond*and of several forms"
            '(and a b)
            (cond*-and '(a #t b)))
(test-equal "un-backquote-list* quotifies the last list's elements"
            '((a b) 'c 'd)
            (cond*-un-backquote-list* '((a b) '(c d))))

(test-end "schemacs_core_cond_star")
