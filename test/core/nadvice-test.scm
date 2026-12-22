;; Tests for `(schemacs core nadvice)' - the advice machinery
;; `magit-section.el' and llama.el's `define-advice' forms need. Every
;; expectation is Emacs 31.1's own answer, measured with `emacs -Q
;; --batch' `(require 'nadvice)' first (see DEPARTURES.md's 2026-12-04
;; section for the table).
;;
;; **Keywords are quoted here**: Elisp's `:around' is self-evaluating,
;; Guile's `:around' is an ordinary symbol.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs keyboard) command-error-function)
 (schemacs core nadvice))

(test-begin "schemacs_core_nadvice")

;;----------------------------------------------------------------------
;; `advice-add' with the common HOWs
;;----------------------------------------------------------------------
(define (nf x) (* 2 x))
(test-equal "plain call"
  6 (nf 3))
(define (before-one x) #f)
(advice-add 'nf ':around (lambda (old x) (+ 100 (old x))))
(test-equal "an around advice wraps the call"
  106 (nf 3))
(test-equal "advice-add answers nil, as Emacs's does"
  #f (advice-add 'nf ':before before-one))
(test-equal "advice-member-p finds the advice it was given"
  #t (if (advice-member-p before-one 'nf) #t #f))
(test-equal "advice-member-p answers nil for an advice not added"
  #f (if (advice-member-p (lambda (x) #f) 'nf) #t #f))

;;----------------------------------------------------------------------
;; `:filter-args' and `:filter-return'
;;----------------------------------------------------------------------
(define (ng x) (* 2 x))
(advice-add 'ng ':filter-args (lambda (args) (list (* 10 (car args)))))
(test-equal "filter-args receives and answers the argument list"
  60 (ng 3))
(define (nh x) (* 2 x))
(advice-add 'nh ':around (lambda (old x) (+ 1 (old x))))
(advice-add 'nh ':filter-return (lambda (r) (* 100 r)))
(test-equal "filter-return sees the advised answer"
  700 (nh 3))

;;----------------------------------------------------------------------
;; The `depth' property - nadvice.el:266
;;----------------------------------------------------------------------
(define (nk x) x)
(advice-add 'nk ':around (lambda (old x) (list 'outer (old x))))
(advice-add 'nk ':around (lambda (old x) (list 'inner (old x)))
            '((depth . -50)))
(test-equal "a shallower advice goes outermost"
  '(inner (outer 1))
  (nk 1))

;;----------------------------------------------------------------------
;; `define-advice' - nadvice.el:590
;;----------------------------------------------------------------------
(define (nm x) 'base)
(define-advice nm (:around (fn x) my-name)
  (list 'wrapped (fn x)))
(test-equal "define-advice installs a named advice"
  '(wrapped base)
  (nm 1))
(test-assert "the advice function is SYMBOL@NAME"
  (procedure? nm@my-name))
(advice-remove 'nm 'my-name)
(test-equal "advice-remove by name leaves the function"
  'base
  (nm 1))

;;----------------------------------------------------------------------
;; The pending advice - a symbol with no function yet
;;----------------------------------------------------------------------
(define (void-around old) 'never)
(advice-add 'nadvice-test-void ':around void-around)
(test-equal "advice on a void symbol is kept"
  #t
  (if (advice-member-p void-around 'nadvice-test-void) #t #f))
(test-equal "and the symbol stays unbound"
  #f
  (if (advice--function-cell 'nadvice-test-void) #t #f))
(test-assert "it is stored as pending advice"
  (advice--p (advice--symbol-function 'nadvice-test-void)))
(advice-remove 'nadvice-test-void void-around)

;;----------------------------------------------------------------------
;; `add-function' on a variable place
;;----------------------------------------------------------------------
(define hook-fn (lambda (x) (list 'orig x)))
(add-function :around (var hook-fn)
              (lambda (old x) (list 'advised (old x))))
(test-equal "add-function advises a variable's procedure"
  '(advised (orig 2))
  (hook-fn 2))

;; **An *imported* variable.** `module-variable` sees only a module's
;; own definitions, so a place lookup that stops there cannot advise a
;; variable a library exports - Emacs reaches every global through its
;; obarray. `advice--variable-in` follows `module-uses` now;
;; `command-error-function` is keyboard.scm's and imported here.
(add-function :around command-error-function
              (lambda (old data context fn)
                (list 'advised (old data context fn)))
              '((name . "test")))
(test-equal "add-function advises an imported variable"
  #t
  (if (advice--p command-error-function) #t #f))
(remove-function command-error-function "test")
(test-equal "remove-function removes it again"
  #f
  (if (advice--p command-error-function) #t #f))

;;----------------------------------------------------------------------
;; `add-function' on a generalized-variable place
;;----------------------------------------------------------------------
(define place-box (list (lambda (x) (+ x 1))))
(define place-filter (lambda (r) (* 10 r)))
(add-function ':filter-return (car place-box) place-filter)
(test-equal "add-function advises a gv place"
  50
  ((car place-box) 4))
(test-equal "and returns the advised function, as Emacs does"
  #t
  (if (advice--p (car place-box)) #t #f))
(test-equal "remove-function removes it from a gv place"
  5
  (begin
    (remove-function (car place-box) place-filter)
    ((car place-box) 4)))
(test-equal "removing advice that is not there answers nil"
  #f
  (remove-function (car place-box) place-filter))

(test-end "schemacs_core_nadvice")
