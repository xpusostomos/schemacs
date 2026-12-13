;; Tests for `(schemacs core shorthands)' - `lisp/emacs-lisp/
;; shorthands.el'.
;;
;; Every expectation is Emacs's own answer, measured with `emacs -Q
;; --batch' loading the same `shorthands.el' (the tree ports GITE's
;; Emacs 32 source, whose `shorthands-of-symbol' and friends are newer
;; than the installed 31.1's file) over the same mappings. In this
;; tree's data model a `nil' result prints as `()' and an
;; `intern-soft' miss is `#f'.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (schemacs font-lock) font-lock-keywords-alist)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs core shorthands)
       *read-symbol-shorthands* read-symbol-shorthands
       set!read-symbol-shorthands
       shorthands-of-symbol shorthands-to-longhand
       shorthands-intern shorthands-intern-soft
       shorthands-font-lock-shorthands
       elisp-shorthand-font-lock-face)
 (only (schemacs buffer) allocate-buffer *current-buffer*)
 (only (schemacs faces) facep)
)
(define %mappings
  '(("snu" . "some-very-long-name")
    ("my" . "my-")))

(define (in-buffer thunk)
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b))
      (set!read-symbol-shorthands %mappings)
      (thunk))))

(test-begin "schemacs_core_shorthands")

;;----------------------------------------------------------------------
;; The buffer-local binding, over the global parameter
;;----------------------------------------------------------------------
(test-equal "the global default is no shorthands"
  '()
  (*read-symbol-shorthands*))
(test-equal "a buffer's own value wins"
  %mappings
  (in-buffer (lambda () (read-symbol-shorthands))))
(test-equal "another buffer is unaffected"
  '()
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b))
      (read-symbol-shorthands))))

;;----------------------------------------------------------------------
;; The translations - shorthands.el:52 onward
;;----------------------------------------------------------------------
(test-equal "a symbol's shorthand spellings"
  '("snu-foo")
  (in-buffer (lambda ()
               (shorthands-of-symbol 'some-very-long-name-foo))))
(test-equal "a string argument works too"
  '("snufoo")
  (in-buffer (lambda ()
               (shorthands-of-symbol "some-very-long-namefoo"))))
(test-equal "no mapping, no shorthand"
  '()
  (in-buffer (lambda () (shorthands-of-symbol 'other))))
(test-equal "a shorthand becomes its longhand"
  "some-very-long-name-foo"
  (in-buffer (lambda () (shorthands-to-longhand "snu-foo"))))
(test-equal "a name with no shorthand is unchanged"
  "zzz"
  (in-buffer (lambda () (shorthands-to-longhand "zzz"))))
(test-equal "the second mapping applies to its own prefix"
  "my--x"
  (in-buffer (lambda () (shorthands-to-longhand "my-x"))))
(test-equal "intern obeys the shorthands"
  'some-very-long-name-foo
  (in-buffer (lambda () (shorthands-intern "snu-foo"))))
(test-equal "intern-soft finds the longhand that intern made"
  'some-very-long-name-foo
  (in-buffer (lambda () (shorthands-intern-soft "snu-foo"))))
(test-equal "intern-soft translates the name before the lookup"
  'some-very-long-name-not-there
  ;; Emacs answers nil here - nothing has interned that longhand - but
  ;; this tree's `intern-soft` has no obarray to miss in and always
  ;; answers a symbol (`subr.scm`'s named departure). What the
  ;; shorthand layer promises, the translated name, is what is tested.
  (in-buffer (lambda () (shorthands-intern-soft "snu-not-there"))))

;;----------------------------------------------------------------------
;; The face the matcher paints with
;;----------------------------------------------------------------------
(test-assert "the shorthand face exists"
  (facep 'elisp-shorthand-font-lock-face))

(test-end "schemacs_core_shorthands")

;; The registration at the end of `shorthands.el' - appended to
;; `emacs-lisp-mode''s keywords - carried now that
;; `font-lock-keywords-alist' is ported.
(test-begin "schemacs_core_shorthands_font_lock")
(test-assert "the shorthand matcher is registered for emacs-lisp-mode"
  (let ((cell (assq 'emacs-lisp-mode font-lock-keywords-alist)))
    (and cell
         (member (list (list shorthands-font-lock-shorthands))
                 (map car (cdr cell)))
         #t)))
(test-end "schemacs_core_shorthands_font_lock")
