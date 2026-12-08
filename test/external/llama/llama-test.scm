;; `(schemacs external llama llama)' - llama.el's `##' macro.
;;
;; In Emacs `##' is read syntax for the symbol whose name is the empty
;; string, so `(##oref % type)' reads as `(## oref % type)'. Guile's
;; reader rejects `##' in source, so the port uses llama.el's own
;; documented alternative name: `(llama oref % type)'. The expansion is
;; identical; every expectation below was measured on Emacs 31.1 with
;; llama.el 1.0.6 loaded, using the `##' spelling there.

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) procedure-minimum-arity)
 (only (ice-9 exceptions) exception-message)
 (only (schemacs external llama llama)
       llama %llama-optional-argument %llama-rest-argument
       llama--left-apply-partially llama--right-apply-partially))

(define (try-expand form)
  ;; The message a bad form signals at expansion time.
  (guard (e (#t (exception-message e)))
    (procedure-minimum-arity
     (eval form (current-module)))
    "no error"))

(test-begin "schemacs_external_llama")

;;----------------------------------------------------------------
;; The body examples
;;----------------------------------------------------------------

(test-equal "the mandatory placeholders become the lambda's parameters"
            '(a c)
            ((llama list %1 %3) 'a 'b 'c))

(test-equal "`%' is `%1'"
            '(5 1)
            ((llama list % 1) 5))

(test-equal "a gap between mandatory placeholders is filled and unused"
            '(1)
            ((llama list %1 _%2) 1 2))

(test-equal "and a leading gap likewise"
            '(2)
            ((llama list _%1 %2) 1 2))

;; `(##list %1 _%3 &5 _&6)' is the docstring's example; Emacs answers
;; `(1 5)' for one, two, three, four, five.
(test-equal "the docstring's example"
            '(1 5)
            ((llama list %1 _%3 &5 _&6) 1 2 3 4 5))

;;----------------------------------------------------------------
;; Optional and rest placeholders
;;----------------------------------------------------------------

(test-equal "an omitted optional is #f"
            '(1 #f)
            ((llama list %1 &2) 1))
(test-equal "and a supplied one its value"
            '(1 2)
            ((llama list %1 &2) 1 2))

(test-equal "`&*' collects what follows"
            '(1 (2 3))
            ((llama list %1 &*) 1 2 3))
(test-equal "a missing rest is the empty list"
            '(1 ())
            ((llama list %1 &*) 1))

(test-equal "optionals and a rest together"
            '(1 2 (3))
            ((llama list %1 &2 &*) 1 2 3))
(test-equal "with the optionals short, the rest is empty"
            '(1 #f ())
            ((llama list %1 &2 &*) 1))

;; `(##list %1 &3)' numbers the *arguments*, so the second argument
;; lands in `_&2' and `&3' stays nil - measured Emacs answers `(1 3)',
;; `(1 nil)', `(1 nil)'.
(test-equal "an optional's position is the argument's"
            '(1 #f)
            ((llama list %1 &3) 1 3))
(test-equal "but it takes the third argument when given"
            '(1 3)
            ((llama list %1 &3) 1 2 3))

;; Explicitly unused optionals are dropped from the body (Emacs:
;; `(lambda (%1 &optional _&2 _&3 _&4 _&5 _&6) (list %1))').
(test-equal "an unused optional is not in the body"
            '(1)
            ((llama list %1 _&6) 1))

;;----------------------------------------------------------------
;; Quoting
;;----------------------------------------------------------------

(test-equal "a quoted `%' is data, not a placeholder"
            '(0 %)
            ((llama list 0 '%) ))
(test-equal "and such a lambda takes no arguments"
            '(0 0 #f)
            (procedure-minimum-arity (llama list 0 '%)))

(test-equal "an unquote inside a quasiquote is a placeholder"
            '((a 5))
            ((llama list `(a ,%)) 5))

;;----------------------------------------------------------------
;; Function position and nesting
;;----------------------------------------------------------------

(test-equal "`%' in function position is not a placeholder"
            '(0 0 #f)
            (procedure-minimum-arity (llama % foo)))

 ;; The outer form's own `%' is the one before the nested form; the
 ;; nested form's `%' belongs to the inner lambda, as in Emacs.
(test-assert "a nested llama form in argument position is a procedure"
             (procedure? (cadr ((llama list % (llama list % 1)) 5))))

(test-equal "and calling it uses its own placeholder"
            '(2 1)
            ((cadr ((llama list % (llama list % 1)) 5)) 2))

;;----------------------------------------------------------------
;; What the C rejects
;;----------------------------------------------------------------

(test-equal "`%1' and `&1' are mutually exclusive"
            "`~a' and `~a' are mutually exclusive"
            (try-expand '(llama list %1 &1)))

(test-equal "`%' and `%1' likewise"
            "`~a' and `~a' are mutually exclusive"
            (try-expand '(llama list % %1)))

(test-equal "a mandatory placeholder cannot follow an optional one"
            "`~a' cannot follow optional arguments"
            (try-expand '(llama list &1 %2)))

;;----------------------------------------------------------------
;; The partial-application helpers llama.el defines for use with `##'
;;----------------------------------------------------------------

(test-equal "left partial prepends"
            '(1 2 3)
            ((llama--left-apply-partially list 1 2) 3))
(test-equal "right partial appends"
            '(3 1 2)
            ((llama--right-apply-partially list 1 2) 3))

(test-end "schemacs_external_llama")
