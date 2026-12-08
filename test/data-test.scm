;; Tests for `(schemacs data)' - `src/data.c's predicates.
;; Every expectation is `emacs -Q --batch''s own answer.
(import
 (scheme base)
 (only (srfi 64) test-equal test-begin test-end)
 (only (schemacs data) atom))

(test-begin "schemacs_editor_data")

;; `atom' (`data.c:597'): "Return t if OBJECT is not a cons. This is
;; the same as `(not (consp object))'." A vector, a string and a
;; record are atoms; the empty list is one in Emacs and here.
(test-equal "atom"
  '(#t #t #t #t #t #f)
  (list (atom 'a)
        (atom 1)
        (atom "s")
        (atom #(1 2))
        (atom '())
        (atom '(a))))

(test-end "schemacs_editor_data")
