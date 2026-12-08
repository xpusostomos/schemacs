;; Tests for `(schemacs core macroexp)': the helpers of GNU Emacs's
;; `lisp/emacs-lisp/macroexp.el' this tree carries. Every expectation
;; is Emacs 31.1's own answer, measured with `emacs -Q --batch' first,
;; with Elisp's nil written as #f (and an empty list in a generated
;; *expression* as `(quote ())' - see macroexp-quote below).
;;
;; Two rows are deliberately not the installed binary's answer:
;;
;; - `macroexp-if' with a non-nil ELSE builds the `cond' Emacs 32's
;;   source builds; the installed 31.1 `.elc' agrees (measured).
;; - `macroexp-quote' of the empty list answers `(quote ())', because
;;   `()' is not a self-evaluating expression in Scheme while Emacs's
;;   nil is. That is the one data-model departure of the library.
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs core macroexp))

(test-begin "schemacs_core_macroexp")

;; -------------------------------------------------------------------------------------------------
;; `macroexp-progn' and `macroexp-unprogn'

(test-equal "progn of nothing is nil"
            #f
            (macroexp-progn '()))
(test-equal "progn of one form is that form"
            'a
            (macroexp-progn '(a)))
(test-equal "progn of several forms"
            '(progn a b)
            (macroexp-progn '(a b)))
(test-equal "unprogn of nil is one nil"
            (list #f)
            (macroexp-unprogn #f))
(test-equal "unprogn of a form is that form in a list"
            '(a)
            (macroexp-unprogn 'a))
(test-equal "unprogn of an empty progn is one nil"
            (list #f)
            (macroexp-unprogn '(progn)))
(test-equal "unprogn of a progn is its body"
            '(a b)
            (macroexp-unprogn '(progn a b)))

;; -------------------------------------------------------------------------------------------------
;; `macroexp-let*'

(test-equal "let* with no bindings is its body"
            'x
            (macroexp-let* '() 'x))
(test-equal "let* merges into a let* body"
            '(let* ((a 1) (b 2)) a b)
            (macroexp-let* '((a 1)) '(let* ((b 2)) a b)))
(test-equal "let* around an ordinary form"
            '(let* ((a 1)) a)
            (macroexp-let* '((a 1)) 'a))

;; -------------------------------------------------------------------------------------------------
;; `macroexp-if'

(test-equal "if without an else gets an explicit false"
            '(if c (+ x y) #f)
            (macroexp-if 'c '(+ x y) #f))
(test-equal "if with an else"
            '(if c (+ x y) z)
            (macroexp-if 'c '(+ x y) 'z))
(test-equal "if whose then is an if is inverted into a cond"
            '(cond ((not c) z) (d e))
            (macroexp-if 'c '(if d e) 'z))
(test-equal "if sharing the else's then"
            '(if (or c d) e #f)
            (macroexp-if 'c 'e '(if d e)))
(test-equal "if sharing the then's forms"
            '(if (or c (not d)) x e)
            (macroexp-if 'c 'x '(if d e x)))
(test-equal "if whose else is an if without extra else forms becomes a cond"
            '(cond (c x) (d y))
            (macroexp-if 'c 'x '(if d y)))
(test-equal "the cond keeps the else's extra else forms"
            '(cond (c x) (d y) (#t z))
            (macroexp-if 'c 'x '(if d y z)))
(test-equal "if with a cond else"
            '(cond (c x) (d y) (e z))
            (macroexp-if 'c 'x '(cond (d y) (e z))))

;; -------------------------------------------------------------------------------------------------
;; `macroexp-quote'

(test-equal "quote a symbol"
            '(quote x)
            (macroexp-quote 'x))
(test-equal "a number quotes to itself"
            42
            (macroexp-quote 42))
(test-equal "a keyword quotes to itself"
            ':k
            (macroexp-quote ':k))
(test-equal "the symbol t quotes to itself"
            't
            (macroexp-quote 't))
(test-equal "the empty list is quoted (a Scheme expression cannot be ())"
            '(quote ())
            (macroexp-quote '()))
(test-equal "false is self-evaluating"
            #f
            (macroexp-quote #f))

;; -------------------------------------------------------------------------------------------------
;; `macroexp-warn-and-return'

(test-equal "the form is returned unchanged"
            '(ok)
            (macroexp-warn-and-return "test warning" '(ok)))

;; -------------------------------------------------------------------------------------------------
;; `macroexp--fgrep'

(test-equal "the bindings a sexp might use, in Emacs's push order"
            '((y . 2) (x . 1))
            (macroexp--fgrep '((x . 1) (y . 2)) '(+ x y)))
(test-equal "the same for the other order"
            '((x . 1) (y . 2))
            (macroexp--fgrep '((x . 1) (y . 2)) '(+ y x)))
(test-equal "an unused binding is not reported"
            '()
            (macroexp--fgrep '((x . 1) (y . 2)) '(+ z 1)))
(test-equal "a vector's elements are searched"
            '((x . 1))
            (macroexp--fgrep '((x . 1)) (vector 'a 'x)))

(test-end "schemacs_core_macroexp")
