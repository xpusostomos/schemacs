;; Tests for `(schemacs core let-alist)': the four helpers and the
;; macro's bindings, accesses, missing keys and the `..' escape.
;;
;; Every expectation is Emacs 31.1's behaviour for the same input. The
;; one data-model difference: a missing key answers `#f` here where
;; Emacs answers nil, and GITE 32's source spells a numeric access with
;; `elt` where 31.1 uses `nth` (the port follows the source).
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs core let-alist)
       let-alist let-alist--deep-dot-search let-alist--access-sexp
       let-alist--list-to-sexp let-alist--remove-dot))

(test-begin "schemacs_core_let_alist")

;;--------------------------------------------------------------
;; The helpers - `let-alist.el:59-116'.
;;--------------------------------------------------------------
(test-equal "the deep search finds dotted symbols, vectors included"
  '((.a . a) (.b . b) (.c.0 . c.0) (.v . v))
  (let-alist--deep-dot-search '((.a .b) .c.0 #(.v))))

(test-equal "an access nests cdr and assq"
  '(cdr (assq 'contents (cdr (assq 'site v))))
  (let-alist--access-sexp '.site.contents 'v))

(test-equal "a numeric component is an elt"
  '(elt (cdr (assq 'title v)) 0)
  (let-alist--access-sexp '.title.0 'v))

(test-equal "the list-to-sexp walk is right to left"
  '(cdr (assq 'site (cdr (assq 'contents v))))
  (let-alist--list-to-sexp '(site contents) 'v))

(test-equal "one leading dot is removed"
  '.x
  (let-alist--remove-dot '..x))

(test-equal "a double dot is left for the escape"
  '.foo
  (let-alist--access-sexp '..foo 'v))

;;--------------------------------------------------------------
;; The macro - `let-alist.el:120-172'.
;;--------------------------------------------------------------
(test-equal "the documented example"
  '(2 ((contents . "C")) "C")
  (let-alist '((title . ("a" "b")) (body . 2) (site . ((contents . "C"))))
    (if (and .title.0 .body)
        (list .body .site .site.contents)
      .site)))

(test-equal "a missing key is the tree's nil"
  #f
  (let-alist '((a . 1)) .b))

(test-equal "a numeric access on a missing key is nil too"
  '(#f)
  (let-alist '((a . 1)) (list .b.0)))

(test-equal "two dots refer to the outer variable"
  '(42)
  (let ((.outer 42))
    (let-alist '((x . 1)) (list ..outer))))

(test-equal "a later binding can use the alist expression's value once"
  '(1 2)
  (let-alist '((a . 1) (b . 2)) (list .a .b)))

(test-assert "an unused dotted symbol still compiles"
  (let-alist '((a . 1)) #t))

(test-end "schemacs_core_let_alist")
