;; `(schemacs external cond-let cond-let)' - cond-let.el 1.1.5.
;;
;; The shorthand imports below are this file's translation of the
;; `read-symbol-shorthands' block that ends the Emacs file (and every
;; magit file that uses it); the library exports the private names, and
;; a port maps them to the conceptual names in its import.
;;
;; Every expectation below was measured on Emacs 31.1 with cond-let.el
;; loaded from https://github.com/tarsius/cond-let, using the private
;; `cond-let--...' names there; `/tmp/gen-condlet-diff.py' is the
;; differential that covered the same forms (65 cases, identical).

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (rename (schemacs external cond-let cond-let)
         (cond-let--and$ and$)
         (cond-let--and> and>)
         (cond-let--thread$ thread$)
         (cond-let--when$ when$)
         (cond-let--and-let* and-let*)
         (cond-let--and-let and-let)
         (cond-let--if-let* if-let*)
         (cond-let--if-let if-let)
         (cond-let--when-let* when-let*)
         (cond-let--when-let when-let)
         (cond-let--while-let* while-let*)
         (cond-let--while-let while-let)))

(test-begin "schemacs_external_cond_let_basics")

;;----------------------------------------------------------------
;; `cond-let' - plain clauses
;;----------------------------------------------------------------

(test-equal "the first true plain clause wins"
            'yes
            (cond-let (#f 'no) (#t 'yes)))
(test-equal "a lone condition is the clause's value"
            42
            (cond-let (42)))
(test-equal "a lone nil condition falls through"
            5
            (cond-let (#f) (5)))
(test-equal "a `t' clause with no body is t"
            #t
            (cond-let (t)))
(test-equal "a `t' clause's body is the answer"
            'b
            (cond-let (#f 'a) (t 'b)))
(test-equal "a `t' clause with clauses after it wins by throwing"
            2
            (cond-let (#f 1) (t 2) (t 3)))
(test-equal "several body forms return the last"
            'two
            (cond-let ((+ 1 2) 'one 'two)))
(test-equal "no clauses is nil"
            #f
            (cond-let))

;;----------------------------------------------------------------
;; `cond-let' - binding clauses
;;----------------------------------------------------------------

(test-equal "a binding clause binds for its body"
            '(1 2)
            (cond-let (#(x 1) #(y 2) (list x y))))
(test-equal "a nil valueform fails the clause"
            'fell
            (cond-let (#(x 1) #(y #f) 'no) (#t 'fell)))
(test-equal "the next clause is tried"
            '(2)
            (cond-let (#(x #f) 'no) (#(y 2) (list y))))
(test-equal "a clause throwing nil still throws"
            #f
            (cond-let (#(x 1) #f) (#t 'next)))
(test-equal "underscore bindings are unused"
            2
            (cond-let* (#(_ 1) #(x 2) x)))

;;----------------------------------------------------------------
;; `cond-let' - the global binding vector
;;----------------------------------------------------------------

(test-equal "a binding vector clause extends to later clauses"
            '(2 1)
            (cond-let #(#(x 1) #(y 2)) (#t (list y x))))
(test-equal "and its let's value is the later clause's"
            'ok
            (cond-let #(#(x 1) #(y 2)) (#t 'ok)))
(test-equal "a lone condition in the let sees the binding"
            5
            (cond-let #(#(x 5)) (x)))
(test-equal "a failing later clause falls out of the let"
            #f
            (cond-let #(#(x 5)) (#f 'never)))
(test-equal "a global vector clause binds sequentially with `cond-let*'"
            2
            (cond-let* #(#(x 1) #(y (+ x 1))) (y)))

;;----------------------------------------------------------------
;; `cond-let' (let) versus `cond-let*' (let*)
;;----------------------------------------------------------------

(test-equal "`cond-let' evaluates valueforms before binding"
            '(10 1)
            (let ((y 10))
              (cond-let (#(x y) #(y 1) (list x y)))))
(test-equal "`cond-let*' lets a valueform see the earlier binding"
            '(1 2)
            (cond-let* (#(x 1) #(y (+ x 1)) (list x y))))
(test-equal "a lone true condition answers its value"
            5
            (cond-let* (#f 'a) (5) (#t 'b)))

;;----------------------------------------------------------------
;; Truth - Elisp's nil is #f and ()
;;----------------------------------------------------------------

(test-equal "a binding of the empty list fails"
            #f
            (when-let* (#(x '())) (list x)))
(test-equal "a binding of 0 succeeds"
            0
            (when-let* (#(x 0)) x))
(test-equal "a binding of the empty string succeeds"
            ""
            (when-let* (#(x "")) x))

(test-end "schemacs_external_cond_let_basics")

(test-begin "schemacs_external_cond_let_dollar")

;;----------------------------------------------------------------
;; `and$', `thread$' and `when$'
;;----------------------------------------------------------------

(test-equal "`and$' threads through $"
            4
            (and$ 1 (+ $ 1) (* $ 2)))
(test-equal "`and$' stops at a nil form"
            #f
            (and$ 1 #f (* $ 2)))
(test-equal "`and$' with a nil first form"
            #f
            (and$ #f 2))
(test-equal "`and$' with two forms is the second"
            2
            (and$ 1 2))
(test-equal "0 is non-nil"
            2
            (and$ 0 2))
(test-equal "a nil in the middle stops the chain"
            #f
            (and$ 1 #f 3))
(test-equal "a nil last form is replaced by the second"
            2
            (and$ 1 2 #f))
;; Emacs answers nil here and returns the empty list's value: `'()`,
;; which is not #f in Scheme (the tree's standing data-model gap).
(test-assert "`and$' with an empty-list form answers that value"
             (null? (and$ 1 '())))
(test-equal "`and$' shadows an outer $ and leaves it"
            '(2 9)
            (let (($ 9)) (list (and$ 1 (+ $ 1)) $)))
(test-equal "`thread$' passes the value without testing"
            4
            (thread$ 1 (+ $ 1) (* $ 2)))
(test-equal "`thread$' threads nil too"
            2
            (thread$ #f 2))
(test-equal "`thread$' with a nil last form takes the second"
            2
            (thread$ 1 2 #f))
(test-equal "`when$' binds $ for the body"
            '(5)
            (when$ 5 (list $)))
(test-equal "`when$' with nil does not run the body"
            #f
            (when$ #f (list $)))
(test-equal "`when$' treats 0 as true"
            0
            (when$ 0 $))

(test-end "schemacs_external_cond_let_dollar")

(test-begin "schemacs_external_cond_let_conditionals")

;;----------------------------------------------------------------
;; `if-let' and `if-let*'
;;----------------------------------------------------------------

(test-equal "`if-let*' runs THEN with the bindings"
            '(5)
            (if-let* (#(x 5)) (list x) 'no))
(test-equal "`if-let*' runs ELSE without them"
            'no
            (if-let* (#(x #f)) (list x) 'no))
(test-equal "`if-let*' with no ELSE is nil"
            #f
            (if-let* (#(x #f)) (list x)))
(test-equal "several ELSE forms return the last"
            'end
            (if-let* (#(x #f)) x (list 'a) 'end))
(test-equal "`if-let' runs THEN with the bindings"
            '(5)
            (if-let (#(x 5)) (list x) 'no))
(test-equal "`if-let' evaluates valueforms in parallel"
            'no
            (if-let (#(x #f) #(y 2)) (list x y) 'no))
(test-equal "`if-let' with an underscore binding"
            'then
            (if-let (#(_ 5)) 'then 'else))
(test-equal "`if-let' with no bindings runs THEN"
            'then
            (if-let () 'then 'else))
(test-equal "`if-let*' with no bindings runs ELSE (Emacs answers else)"
            'else
            (if-let* () 'then 'else))
(test-equal "`if-let' still binds for THEN"
            '(1 2)
            (if-let (#(x 1) #(y 2)) (list x y) 'no))

;;----------------------------------------------------------------
;; `when-let' and `when-let*'
;;----------------------------------------------------------------

(test-equal "`when-let*' runs the body"
            '(5)
            (when-let* (#(x 5)) (list x)))
(test-equal "`when-let*' with a nil valueform is nil"
            #f
            (when-let* (#(x #f)) (list x)))
(test-equal "`when-let*' binds sequentially"
            '(2)
            (when-let* (#(x 1) #(y (+ x 1))) (list y)))
(test-equal "`when-let' binds in parallel"
            '(1 10)
            (let ((x 10))
              (when-let (#(x 1) #(y x)) (list x y))))
(test-equal "`when-let*' with list bindings (magit's spelling)"
            '(2)
            (when-let* ((x 1) (y (+ x 1))) (list y)))
(test-equal "`when-let*' with a list underscore binding"
            2
            (when-let* ((_ 1) (x 2)) x))
(test-equal "`when-let' with an underscore binding"
            2
            (when-let (#(_ 1) #(x 2)) x))
(test-equal "`when-let*' with an empty varlist is nil"
            #f
            (when-let* () 'body))

;;----------------------------------------------------------------
;; `and-let' and `and-let*'
;;----------------------------------------------------------------

(test-equal "`and-let*' without a body answers the value"
            5
            (and-let* (#(x 5))))
(test-equal "`and-let*' with a nil value answers nil"
            #f
            (and-let* (#(x #f))))
(test-equal "`and-let' without a body answers the value"
            5
            (and-let (#(x 5))))
(test-equal "`and-let*' with a body"
            '(5)
            (and-let* (#(x 5)) (list x)))
(test-equal "`and-let' binds in parallel"
            '(1 2)
            (and-let (#(x 1) #(y 2)) (list x y)))
(test-equal "`and-let' with an underscore binding"
            '(1)
            (and-let (#(x 1) #(_ 2)) (list x)))
(test-equal "`and-let*' with an empty varlist is nil"
            #f
            (and-let* () 'body))
(test-equal "`and-let' with an empty varlist is nil"
            #f
            (and-let () 'body))

(test-end "schemacs_external_cond_let_conditionals")

(test-begin "schemacs_external_cond_let_loops")

;;----------------------------------------------------------------
;; `while-let' and `while-let*'
;;----------------------------------------------------------------

(test-equal "`while-let*' loops until the valueform is nil"
            3
            (let ((n 0))
              (while-let* (#(x (and (< n 3) (begin (set! n (+ n 1)) n))))
                'body)
              n))
(test-equal "`while-let*' with an underscore binding"
            2
            (let ((n 0))
              (while-let* (#(_ (and (< n 2) (begin (set! n (+ n 1)) n))))
                #f)
              n))
(test-equal "`while-let*' with no body still loops"
            2
            (let ((n 0))
              (while-let* (#(x (and (< n 2) (begin (set! n (+ n 1)) n)))))
              n))
(test-equal "`while-let' binds in parallel and loops"
            3
            (let ((n 0) (x 5))
              (while-let (#(y (and (< n 3) (begin (set! n (+ n 1)) n)))
                          #(z (* 2 x)))
                'body)
              n))
(test-equal "`while-let' answers nil"
            #f
            (let ((n 0))
              (while-let (#(x (and (< n 1) (begin (set! n (+ n 1)) n))))
                'body)))

(test-end "schemacs_external_cond_let_loops")

(test-begin "schemacs_external_cond_let_integration")

;;----------------------------------------------------------------
;; Hygiene: user identifiers keep the caller's lexical context
;;----------------------------------------------------------------

(test-equal "a clause body sees the enclosing lexical variables"
            '(1 11)
            (let ((n 10))
              (cond-let* (#(x 1) #(y (+ x n)) (list x y)))))
(test-equal "a binding shadows an outer variable of the same name"
            1
            (let ((x 10))
              (when-let* (#(x 1)) x)))
(test-equal "the outer variable is back afterwards"
            10
            (let ((x 10))
              (when-let* (#(x 1)) x)
              x))
(test-equal "a clause body may call a procedure from the caller's scope"
            '(4)
            (let ((double (lambda (v) (* 2 v))))
              (when-let (#(x 2)) (list (double x)))))
(test-equal "a user variable named loop is the user's"
            3
            (let ((loop 3))
              (let ((n 0) (seen #f))
                (while-let (#(x (and (< n 1) (begin (set! n (+ n 1)) n))))
                  (set! seen loop))
                seen)))
(test-equal "user variables named key and value are the user's"
            '(1 2)
            (let ((key 1) (value 2))
              (if-let (#(x 5)) (list key value) 'no)))
(test-equal "a user variable named anon is the user's"
            7
            (let ((anon 7))
              (and-let* (#(x 1)) anon)))

;;----------------------------------------------------------------
;; Nesting, and the tags not colliding
;;----------------------------------------------------------------

(test-equal "a nested cond-let's throw is its own"
            'inner
            (cond-let ((+ 1 2) (cond-let (#f 1) (#t 'inner)))))
(test-equal "an inner lone-condition clause answers"
            7
            (cond-let ((+ 1 2) (cond-let (7)))))
(test-equal "`cond-let*' inside a `when-let*' body"
            '(2 3)
            (when-let* (#(x 1))
              (cond-let* (#(y (+ x 1)) #(z 3) (list y z)))))
(test-equal "`and$' nested in `and$'"
            6
            (and$ 1 (and$ $ (+ $ 2)) (* $ 2)))

;;----------------------------------------------------------------
;; The `and>' alias (`cond-let.el:564')
;;----------------------------------------------------------------

(test-equal "`and>' is `and$'"
            4
            (and> 1 (+ $ 1) (* $ 2)))

(test-end "schemacs_external_cond_let_integration")
