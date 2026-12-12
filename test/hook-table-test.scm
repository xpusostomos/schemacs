;; Tests for `(schemacs hook-table)' - the name index that stands in for
;; the part of Emacs's obarray a hook name needs. GNU Emacs reaches a hook
;; by symbol (`symbol-value`, `boundp`, `run-hooks`); here a hook is a
;; parameter held by its library, and this table is what turns the name
;; back into the storage.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs hook-table)
       register-hook! unregister-hook!
       hook-name-bound? hook-name-value set-hook-name-value!
       hook-name-parameter)
 (only (schemacs custom) define-custom)
 (only (schemacs subr) add-hook remove-hook run-hooks)
 (only (schemacs core easy-mmode) define-minor-mode))

(test-begin "schemacs_hook_table")

;;---------------------------------------------------------------
;; A parameter-backed hook - the shape `define-custom :type 'hook`
;; registers.
;;---------------------------------------------------------------

(define %param (make-parameter '()))
(register-hook! '%param-hook
                (lambda (symbol) (%param))
                (lambda (symbol value) (%param value))
                %param)

(test-assert "a registered name is bound"
  (hook-name-bound? '%param-hook))
(test-equal "its value is the parameter's"
  '() (hook-name-value '%param-hook))
(test-assert "the parameter object is carried"
  (eq? %param (hook-name-parameter '%param-hook)))

(%param '(a b))
(test-equal "writing the parameter is visible through the name"
  '(a b) (hook-name-value '%param-hook))

(set-hook-name-value! '%param-hook '(c))
(test-equal "and the name's setter writes the parameter"
  '(c) (%param))

;;---------------------------------------------------------------
;; A plain-list hook, as `magit-common-git-post-commit-functions` is.
;;---------------------------------------------------------------

(define %plain '())
(register-hook! '%plain-hook
                (lambda (symbol) %plain)
                (lambda (symbol value) (set! %plain value)))
(test-equal "a plain list reads through its getter"
  '() (hook-name-value '%plain-hook))
(set-hook-name-value! '%plain-hook '(d))
(test-equal "and its setter writes the variable"
  '(d) %plain)
(test-equal "a plain-list hook has no parameter"
  #f (hook-name-parameter '%plain-hook))

;;---------------------------------------------------------------
;; A strong table: the getter must survive a collection. (Guile's object
;; properties hold values weakly, which is why `get`/`put` do not use
;; them; this table must not repeat that.)
;;---------------------------------------------------------------

(define %gc-value (list 'x))
(register-hook! '%gc-hook (lambda (symbol) %gc-value))
(gc)
(gc)
(test-equal "the getter survives a GC"
  '(x) (hook-name-value '%gc-hook))

;;---------------------------------------------------------------
;; Unknown and removed names.
;;---------------------------------------------------------------

(test-assert "an unknown name is not bound"
  (not (hook-name-bound? 'no-such-hook)))
(test-equal "and reads as #f"
  #f (hook-name-value 'no-such-hook))
(test-equal "its setter answers #f"
  #f (set-hook-name-value! 'no-such-hook '(x)))

(unregister-hook! '%plain-hook)
(test-assert "unregistering removes the name"
  (not (hook-name-bound? '%plain-hook)))
(test-equal "and its value"
  #f (hook-name-value '%plain-hook))

;;---------------------------------------------------------------
;; `define-custom ... :type 'hook` registers itself.
;;---------------------------------------------------------------

(define-custom *hook-table-test-hook* '()
  "A test hook."
  :type 'hook)

(test-assert "a define-custom hook is registered by its symbol"
  (hook-name-bound? '*hook-table-test-hook*))
(*hook-table-test-hook* (list (lambda () 'ran)))
(test-equal "and reads the parameter"
  #t (procedure? (car (hook-name-value '*hook-table-test-hook*))))
(test-assert "the parameter object is recoverable"
  (eq? *hook-table-test-hook*
       (hook-name-parameter '*hook-table-test-hook*)))

;; With the parameter known, the Emacs spelling works for add/remove and
;; for running: the name is resolved before the hook machinery sees it.
(define %ran #f)
(define %test-fn (lambda () (set! %ran #t)))
(*hook-table-test-hook* '())
(add-hook '*hook-table-test-hook* %test-fn)
(run-hooks '*hook-table-test-hook*)
(test-assert "run-hooks takes a registered name" %ran)
(remove-hook '*hook-table-test-hook* %test-fn)
(test-equal "and remove-hook removes through the name"
  '() (hook-name-value '*hook-table-test-hook*))

;; A name with no parameter, and an unknown name, are refused rather than
;; silently acting on the symbol.
(test-assert "a plain-list name cannot be added to"
  (guard (e (#t #t))
    (add-hook '%plain-hook (lambda () #f))
    #f))
(test-assert "an unregistered name is refused"
  (guard (e (#t #t))
    (run-hooks 'no-such-hook)
    #f))

;;---------------------------------------------------------------
;; Starred parameter names: Emacs's unstarred spelling resolves too.
;;---------------------------------------------------------------

(define-custom *alias-test-hook* '()
  "An alias test hook."
  :type 'hook)

(test-assert "an unstarred lookup finds the starred parameter"
  (hook-name-bound? 'alias-test-hook))
(test-assert "and reads the same parameter"
  (eq? *alias-test-hook* (hook-name-parameter 'alias-test-hook)))

;;---------------------------------------------------------------
;; A plain-list hook with a setter can be mutated by name.
;;---------------------------------------------------------------

(define %setter-list '())
(register-hook! '%setter-hook
                (lambda (symbol) %setter-list)
                (lambda (symbol value) (set! %setter-list value)))
(define %setter-fn (lambda () #f))
(add-hook '%setter-hook %setter-fn)
(test-assert "a setter-backed name can be added to"
  (memq %setter-fn %setter-list))
(remove-hook '%setter-hook %setter-fn)
(test-equal "and removed from" '() %setter-list)

;;---------------------------------------------------------------
;; `define-minor-mode` registers the hook it generates.
;;---------------------------------------------------------------

(define-minor-mode %hook-table-minor-mode "A test minor mode.")

(test-assert "define-minor-mode's hook is registered"
  (hook-name-bound? '%hook-table-minor-mode-hook))
(test-assert "with its parameter"
  (eq? %hook-table-minor-mode-hook
       (hook-name-parameter '%hook-table-minor-mode-hook)))

(test-end "schemacs_hook_table")
