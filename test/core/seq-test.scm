;; `seq.el`'s three functions this tree ported, and the subr/string
;; helpers the omarchy port was built on. Every expectation below is
;; GNU Emacs 31.1's own - `emacs -Q --batch' asked for the same calls.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs core seq) seq-filter seq-remove seq-find
              seq-reduce seq-every-p seq-empty-p seq-partition seq-take
              seq-drop seq-intersection)
        (only (schemacs subr)
              split-string replace-regexp-in-string shell-quote-argument
              string-trim string-trim-left string-trim-right)
        (only (schemacs simple) string-empty-p)
        (only (schemacs search) string-match))

(test-begin "schemacs_editor_seq")

;;------------------------------------------------------------------
;; seq.el
;;------------------------------------------------------------------

(test-equal '(1 3) (seq-filter odd? '(1 2 3 4)))
(test-equal '(2 4) (seq-remove odd? '(1 2 3 4)))
(test-equal 2 (seq-find even? '(1 2 3)))
(test-equal 'none (seq-find even? '(1 3) 'none))
;; the ambiguity its own docstring names: a found `#f` is not "not found"
(test-equal #f (seq-find (lambda (x) (eq? x #f)) '(1 #f 3) 'none))
(test-equal '() (seq-filter odd? '()))

;; seq-reduce and seq-every-p, measured on Emacs 31.1 (`(require 'seq)`):
;; `(6 (3 2 1) 42 t nil t)` for the calls below.
(test-equal "seq-reduce threads the accumulator left to right"
  '(6 (3 2 1) 42)
  (list (seq-reduce (lambda (a b) (+ a b)) '(1 2 3) 0)
        (seq-reduce (lambda (a b) (cons b a)) '(1 2 3) '())
        (seq-reduce (lambda (a b) (+ a b)) '() 42)))

(test-equal "seq-every-p is `#t` for all and for the empty list"
  (list #t #f #t)
  (list (seq-every-p (lambda (x) (= 0 (logand x 1))) '(2 4 6))
        (seq-every-p (lambda (x) (= 0 (logand x 1))) '(2 3))
        (seq-every-p (lambda (x) #t) '())))

;;------------------------------------------------------------------
;; subr.el - string-trim
;;
;; `string-trim` passes a nil START to `substring` when the leading trim
;; did not match, and Emacs's `substring` reads nil as 0. Guile's does
;; not, which is why `(string-trim "Ethereal\n")` raised
;; "Wrong type (expecting exact integer): #f" until the nil was resolved.
;;------------------------------------------------------------------

(test-equal "x" (string-trim "  x  "))
(test-equal "Ethereal" (string-trim "Ethereal\n"))
(test-equal "x  " (string-trim-left "  x  "))
(test-equal "  x" (string-trim-right "  x  "))
(test-equal "" (string-trim "   "))
(test-equal "abc" (string-trim "abc"))

;; ...and `string-match` with a nil START is a match from 0 (`search.c:384`)
(test-equal 1 (string-match "b" "abc" #f))
(test-equal 1 (string-match "b" "abc"))

;;------------------------------------------------------------------
;; subr.el - split-string
;;------------------------------------------------------------------

(test-equal '("a" "b") (split-string " a b "))
(test-equal '("a" "" "b") (split-string "a,,b" ","))
(test-equal '("a" "b" "") (split-string "a\nb\n" "\n"))

;;------------------------------------------------------------------
;; subr.el - replace-regexp-in-string and shell-quote-argument
;;
;; The shell quoting is the one that found a real bug in
;; `replace-match`: a `\\` in the replacement emitted two backslashes,
;; where `search.c:2693` emits one.
;;------------------------------------------------------------------

(test-equal "a b c d" (replace-regexp-in-string "[-_ ]+" " " "a-b_c d"))
(test-equal "a\\ b" (shell-quote-argument "a b"))
(test-equal "it\\'s" (shell-quote-argument "it's"))
(test-equal "''" (shell-quote-argument ""))

;;------------------------------------------------------------------
;; simple.el - string-empty-p
;;------------------------------------------------------------------

(test-assert (string-empty-p ""))
(test-assert (not (string-empty-p "a")))

(test-end "schemacs_editor_seq")

;;----------------------------------------------------------------------
;; seq-empty-p and seq-partition - seq.el:271/540
;;----------------------------------------------------------------------

(test-begin "schemacs_editor_seq_partition")

(test-equal "seq-empty-p"
  '(#t #f)
  (list (seq-empty-p '()) (seq-empty-p '(1))))
(test-equal "partition in threes, the last group short"
  '((1 2 3) (4 5))
  (seq-partition '(1 2 3 4 5) 3))
(test-equal "a group larger than the sequence"
  '((1 2 3))
  (seq-partition '(1 2 3) 5))
(test-equal "n below one is nil"
  '()
  (seq-partition '(1 2 3) 0))
(test-equal "and an empty sequence is nil"
  '()
  (seq-partition '() 2))

(test-end "schemacs_editor_seq_partition")

;; `seq-intersection' (measured on Emacs 31.1)
(test-begin "schemacs_editor_seq_intersection")
(test-equal "the elements in both, in sequence1's order"
  '(2 3)
  (seq-intersection '(1 2 3) '(2 3 4)))
(test-equal "with an explicit test"
  '("a" "c")
  (seq-intersection '("a" "b" "c") '("c" "a") string=?))
(test-equal "nothing in common is nil"
  '()
  (seq-intersection '() '(1)))
(test-end "schemacs_editor_seq_intersection")
