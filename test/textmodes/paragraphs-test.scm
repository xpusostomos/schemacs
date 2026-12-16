;; Tests for `use-hard-newlines`' mode (`paragraphs.el:36`), the mode
;; whose `:extra-args (insert)` is what `define-minor-mode` now carries.
;;
;; Every expectation is `emacs -Q --batch`'s, measured on the same text
;; first: with "a\n\nb\n", `(use-hard-newlines 1 'always)` and 'guess
;; mark positions 2, 3 and 5 hard, and 'never marks none.

(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) setvbuf map)
 (only (schemacs buffer) allocate-buffer with-current-buffer)
 (only (schemacs editfns) insert)
 (only (schemacs textprop) get-text-property)
 (only (schemacs textmodes paragraphs) use-hard-newlines))

(setvbuf (current-output-port) 'none)

(define (hard-flags arg)
  (let ((ed (allocate-buffer)))
    (with-current-buffer ed
      (insert "a\n\nb\n")
      (use-hard-newlines 1 arg)
      (map (lambda (i) (if (get-text-property i 'hard) 1 0))
           (list 1 2 3 4 5)))))

(test-begin "schemacs_editor_paragraphs_hard_newlines")

(test-equal "always and guess mark the paragraph boundaries hard"
  '((0 1 1 0 1) (0 1 1 0 1))
  (list (hard-flags 'always) (hard-flags 'guess)))

(test-equal "never marks none" '(0 0 0 0 0)
  (hard-flags 'never))

(test-equal "the mode's variable reads back through the place" #t
  (let ((ed (allocate-buffer)))
    (with-current-buffer ed
      (use-hard-newlines 1 'always)
      (use-hard-newlines))))

(test-end "schemacs_editor_paragraphs_hard_newlines")
