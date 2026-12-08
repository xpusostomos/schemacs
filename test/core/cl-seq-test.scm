;; Tests for `(schemacs core cl-seq)' - the four `cl-lib' sequence
;; functions the cc-mode language constants are built with. Every
;; expectation here is Emacs 31.1's own answer, measured with
;; `emacs -Q --batch' (require 'cl-lib) before the port was written; the
;; quirks they pin are the ones cc-langs.el depends on.
;;--------------------------------------------------------------

(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs core cl-seq)
 (schemacs fns))

(test-begin "schemacs_editor_cl_seq")

;;----------------------------------------------------------------------
;; `cl-set-difference'
;;----------------------------------------------------------------------
(test-equal "set-difference keeps list1's order"
            '("a" "c")
            (cl-set-difference '("a" "b" "c") '("b") ':test string-equal))
(test-equal "set-difference with nothing to remove is list1"
            '("a" "b" "c")
            (cl-set-difference '("a" "b" "c") '("z") ':test string-equal))
(test-equal "set-difference answers nil when every member is in list2"
            '()
            (cl-set-difference '("a" "b") '("b" "a" "c") ':test string-equal))
(test-equal "set-difference keeps a nil list2 short-circuit"
            '("c" "b" "a")
            (cl-set-difference '("c" "b" "a") '()))
;; No keyword: the C's `memq' path for non-numbers, `memql' for numbers.
(test-equal "set-difference without :test compares with eq for symbols"
            '(a)
            (cl-set-difference '(a b) '(b)))
;; Fresh (non-interned) strings: a compiled file shares its literals, and
;; the test is about `eq' identity, which Emacs's reader never shares.
(test-equal "set-difference without :test does not see equal strings"
            '("a" "b")
            (cl-set-difference (list (string-copy "a") (string-copy "b"))
                               (list (string-copy "b"))))
(test-equal "set-difference without :test compares numbers by value"
            '(1 3)
            (cl-set-difference (list 1 2 3) (list 2)))

;;----------------------------------------------------------------------
;; `cl-intersection' - the answer is in the reverse of list2's order
;;----------------------------------------------------------------------
(test-equal "intersection is the reverse of list2's order"
            '("c" "b")
            (cl-intersection '("a" "b" "c") '("b" "c" "d") ':test string-equal))
(test-equal "intersection of disjoint lists is nil"
            '()
            (cl-intersection '("a" "b" "c") '("x" "y") ':test string-equal))
(test-equal "intersection without :test takes the memq path"
            '()
            (cl-intersection (map string-copy '("a" "b" "c"))
                             (map string-copy '("b" "c" "d"))))
(test-equal "intersection of equal lists answers list1 untouched"
            '("a" "b")
            (cl-intersection '("a" "b") '("a" "b")))

;;----------------------------------------------------------------------
;; `cl-delete-duplicates'
;;----------------------------------------------------------------------
(test-equal "delete-duplicates with string-equal keeps the LAST of a run"
            '("b" "a" "c")
            (cl-delete-duplicates '("a" "b" "a" "c") ':test string-equal))
(test-equal "delete-duplicates :from-end keeps the first"
            '("a" "b" "c")
            (cl-delete-duplicates '("a" "b" "a" "c") ':test string-equal
                                  ':from-end #t))
(test-equal "delete-duplicates without :test does not see equal strings"
            '("a" "b" "a" "c")
            (cl-delete-duplicates (map string-copy '("a" "b" "a" "c"))))
(test-equal "delete-duplicates without :test compares numbers by value"
            '(2 1 3)
            (cl-delete-duplicates (list 1 2 1 3)))
(test-equal "delete-duplicates removes duplicate symbols"
            '(b a c)
            (cl-delete-duplicates '(a b a c)))
(test-equal "delete-duplicates of an empty list"
            '()
            (cl-delete-duplicates '()))

;;----------------------------------------------------------------------
;; `cl-member'
;;----------------------------------------------------------------------
(test-equal "cl-member answers the tail"
            '("b" "c")
            (cl-member "b" '("a" "b" "c") ':test string-equal))
(test-assert "cl-member without keys compares with memql"
             (not (cl-member (string-copy "b")
                             (map string-copy '("a" "b" "c")))))
(test-equal "cl-member finds a number by value without keys"
            '(2 3)
            (cl-member 2 '(1 2 3)))
(test-assert "a bad keyword is refused"
             (catch #t
               (lambda () (cl-set-difference '(a) '(b) ':nonsense #t) #f)
               (lambda (k . args) #t)))

;;----------------------------------------------------------------------
;; `cl-position', `cl-find' and `cl-find-if' (`cl-seq.el:460', `:520',
;; `:530') - added for `dired-aux.el`'s compression rules.
;;
;; **A string's elements are character *codes* here, as `aref' gives
;; them in Emacs** (`(elt "abc" 1)' is 98), which is why the string rows
;; pass integers: Emacs's `?a` is 97; this tree's `#\a` is a character
;; object, and `eqv?' does not equate it with an integer.
;;----------------------------------------------------------------------
(test-equal "position finds a character code in a string"
  3 (cl-position 120 "abcx"))
(test-equal "position with :test finds a string"
  2 (cl-position "B" '("a" "b" "B") ':test string-equal))
(test-equal "position with :from-end takes the last match"
  3 (cl-position 97 "abca" ':from-end #t))
(test-equal "position with :start scans from there"
  3 (cl-position 97 "abca" ':start 3))
(test-equal "position with no match is #f"
  #f (cl-position 122 "abc"))
(test-equal "find answers the element, not the index"
  (list 98 "B" 4)
  (list (cl-find 98 "abc")
        (cl-find "B" '("a" "B") ':test string-equal)
        (cl-find-if (lambda (x) (> x 3)) '(1 2 4 5))))
(test-equal "find-if with no match is #f"
  #f (cl-find-if even? '(1 3 5)))

;;----------------------------------------------------------------------
;; `cl-find-if-not' and `cl-remove-if-not' - the magit additions.
;; Every expectation is Emacs 31.1's own answer.
;;----------------------------------------------------------------------
(test-equal "find-if-not answers the first element the predicate rejects"
  3 (cl-find-if-not even? '(2 3 4)))
(test-equal "find-if-not with no match is #f"
  #f (cl-find-if-not even? '(2 4)))
(test-equal "remove-if-not keeps the elements the predicate accepts"
  '(2 4) (cl-remove-if-not even? '(1 2 3 4)))
(test-equal "remove-if-not with nothing to keep is nil"
  '() (cl-remove-if-not even? '(1 3)))

;;----------------------------------------------------------------------
;; `cl-remove' removes *every* occurrence (Emacs 31.1: `(1 3 4)'); the
;; walk used to compare every position with the first match and keep
;; the rest.
;;----------------------------------------------------------------------
(test-equal "remove removes all occurrences"
  '(1 3 4) (cl-remove 2 '(1 2 3 2 4)))
(test-equal "remove with :count removes only that many"
  '(1 3 2 4) (cl-remove 2 '(1 2 3 2 4) ':count 1))
(test-equal "remove with :count and :from-end takes the last"
  '(1 2 3 4) (cl-remove 2 '(1 2 3 2 4) ':count 1 ':from-end #t))
(test-equal "delete-if removes every match"
  '(1 3) (cl-remove-if even? '(1 2 3 4)))

;;----------------------------------------------------------------------
;; `cl-adjoin' - cl-lib.el:503, built on `cl--adjoin'.
;;----------------------------------------------------------------------
(test-equal "adjoin conses a new item"
  '(1 2 3) (cl-adjoin 1 '(2 3)))
(test-equal "adjoin keeps a list that already holds the item"
  '(2 3) (cl-adjoin 2 '(2 3)))
(test-equal "adjoin compares strings by identity, so a copy is added"
  '("a" "a" "b") (cl-adjoin "a" '("a" "b")))
(test-equal "adjoin's number arm uses equal"
  '(1.0 2) (cl-adjoin 1.0 '(1.0 2)))
(test-equal "adjoin with :test"
  '("a" "A" "b") (cl-adjoin "a" '("A" "b") ':test string-equal))
(test-equal "adjoin with :key"
  '((a 1) (b 2))
  (cl-adjoin (list 'a 9) '((a 1) (b 2)) ':key car))

;;----------------------------------------------------------------------
;; `cl-union' - cl-seq.el:861; the ordering is Emacs's (measured).
;;----------------------------------------------------------------------
(test-equal "union combines both lists"
  '(3 1 2) (cl-union '(1 2) '(2 3)))
(test-equal "union walks the shorter list onto the longer"
  '(1 3 2) (cl-union '(3 2) '(1 2)))
(test-equal "union of equal lists is the first"
  '(1 2) (cl-union '(1 2) '(1 2)))
(test-equal "union with an empty list is the other"
  '(1 2) (cl-union '() '(1 2)))

(test-end "schemacs_editor_cl_seq")

;;----------------------------------------------------------------------
;; cl-delete, cl-assoc and cl-rassoc - cl-seq.el:297/795/831
;;----------------------------------------------------------------------
;;
;; Every row is Emacs 31.1's own `(require 'cl-lib)' answer.

(test-begin "schemacs_editor_cl_seq_delete_assoc")

(test-equal "cl-delete removes every occurrence"
  '(2 3)
  (cl-delete 1 '(1 2 1 3 1)))
(test-equal "with COUNT only that many"
  '(2 1 3 1)
  (cl-delete 1 '(1 2 1 3 1) ':count 1))
(test-equal "and :key selects what is compared"
  '((y . 2))
  (cl-delete 'x '((x . 1) (y . 2)) ':key car ':test eq?))
(test-equal "cl-delete answers a new list (the named departure)"
  #f
  (let ((l (list 1 2 1)))
    (cl-delete 1 l)
    (eq? (cl-delete 1 l) l)))
(test-equal "cl-assoc finds the matching element"
  '(b . 2)
  (cl-assoc 'b '((a . 1) (b . 2))))
(test-equal "with :test"
  '("b" . 2)
  (cl-assoc "B" '(("a" . 1) ("b" . 2)) ':test string-ci=?))
(test-equal "a non-cons element is stepped over"
  '(x . 3)
  (cl-assoc 'x '(foo (x . 3))))
(test-equal "a nil alist is nil"
  '(#f #f)
  (list (cl-assoc 'x #f) (cl-rassoc 'x '())))
(test-equal "cl-rassoc matches the cdr"
  '(a . 1)
  (cl-rassoc 1 '((a . 1) (b . 2))))
(test-equal "and takes the keyword walk for a number"
  '(a . 1.0)
  (cl-rassoc 1.0 '((a . 1.0) (b . 2.0))))

(test-end "schemacs_editor_cl_seq_delete_assoc")

;;----------------------------------------------------------------------
;; `cl-substitute' and `cl-nsubstitute'
;;----------------------------------------------------------------------
;;
;; The two the transient port's `transient-format-key' needs, ported
;; whole. Every expected value here is Emacs 31.1's own, measured with
;; `(require 'cl-lib)'. Two behaviours are worth the rows: the first
;; occurrence of a keyword wins (so `cl-substitute''s own `:count' is
;; overridden by the caller's), and `cl-nsubstitute' on a *list* with
;; `:from-end' and a count over half the length substitutes from the
;; front (a vector substitutes from the end) - Emacs's own quirk.
;;----------------------------------------------------------------------
(test-begin "schemacs_editor_cl_seq_substitute")

(test-equal "cl-substitute replaces every occurrence"
  '(x b x x)
  (cl-substitute 'x 'a '(a b a a)))
(test-equal "and is non-destructive"
  '(a b a a)
  (let ((seq (list 'a 'b 'a 'a)))
    (cl-substitute 'x 'a seq)
    seq))
(test-equal "a :count bounds the replacements"
  '(x b x a)
  (cl-substitute 'x 'a '(a b a a) ':count 2))
(test-equal "the first occurrence of a keyword wins, as Emacs's memq lookup does"
  '(a b x a)
  (cl-substitute 'x 'a '(a b a a) ':start 1 ':end 3 ':count 2))
(test-equal ":from-end takes the last matches"
  '(a b x x)
  (cl-substitute 'x 'a '(a b a a) ':from-end #t ':count 2))
(test-equal "a vector is substituted too"
  '#(1 2 5 1)
  (cl-substitute 5 1 '#(1 2 1 1) ':start 1 ':end 3 ':count 2))
(test-equal "a string's elements are character codes, as Emacs's aref"
  '("x2xx" "x2x1")
  (list (cl-substitute 120 49 "1211")
        (cl-substitute 120 49 "1211" ':count 2)))
(test-equal "strings compare with eql, so equal strings do not match"
  '("1" "2")
  (cl-substitute "x" "1" (list "1" "2")))
(test-equal "cl-nsubstitute mutates its list"
  '(x x x a)
  (let ((seq (list 'a 'a 'a 'a)))
    (cl-nsubstitute 'x 'a seq ':from-end #t ':count 3)
    seq))
(test-equal "a vector substitutes from the end where the list walked forward"
  '#(a x x x)
  (cl-nsubstitute 'x 'a '#(a a a a) ':from-end #t ':count 3))

(test-end "schemacs_editor_cl_seq_substitute")
