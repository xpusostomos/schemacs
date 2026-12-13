(import
 (scheme base)
 (scheme write)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) setvbuf)
 (only (schemacs buffer) allocate-buffer *current-buffer* with-current-buffer)
 (only (schemacs editfns) insert buffer-string point-min point-max
       point goto-char forward-line buffer-substring)
 (only (schemacs cmds) end-of-line)
 (only (schemacs syntax) skip-chars-forward)
 (only (schemacs data) string-to-number)
 (only (schemacs sort)
       *sort-fold-case* sort-lines sort-paragraphs sort-fields
       sort-numeric-fields sort-regexp-fields delete-duplicate-lines
       sort-subr))

;; Tests for `(schemacs sort)' - `lisp/sort.el'. Every expectation was
;; measured in `emacs -Q --batch' on the same text first; the sort
;; itself is Emacs's algorithm, not a reimplementation.

(setvbuf (current-output-port) 'none)

(define (with-buffer text thunk)
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b))
      (insert text)
      (thunk)
      (buffer-string))))

(test-begin "schemacs_sort")

(test-equal "sort-lines sorts a region's lines"
  "a\nb\nc\n"
  (with-buffer "b\na\nc\n"
               (lambda () (sort-lines #f (point-min) (point-max)))))

(test-equal "sort-lines with REVERSE counts down"
  "c\nb\na\n"
  (with-buffer "b\na\nc\n"
               (lambda () (sort-lines #t (point-min) (point-max)))))

(test-equal "case is significant by default"
  "B\na\n"
  (with-buffer "B\na\n"
               (lambda () (sort-lines #f (point-min) (point-max)))))

(test-equal "sort-fold-case ignores it"
  "a\nB\n"
  (with-buffer "B\na\n"
               (lambda ()
                 (parameterize ((*sort-fold-case* #t))
                   (sort-lines #f (point-min) (point-max))))))

(test-equal "sort-fields uses the ARGth whitespace-separated field"
  "a 1\nb 2\nc 3\n"
  (with-buffer "c 3\na 1\nb 2\n"
               (lambda () (sort-fields 1 (point-min) (point-max)))))

(test-equal "a negative field counts from the right"
  "a 1\nb 2\nc 3\n"
  (with-buffer "b 2\na 1\nc 3\n"
               (lambda () (sort-fields -1 (point-min) (point-max)))))

(test-equal "sort-numeric-fields compares numbers, not text"
  "x 1\nx 2\nx 10\n"
  (with-buffer "x 10\nx 2\nx 1\n"
               (lambda () (sort-numeric-fields 2 (point-min) (point-max)))))

(test-equal "sort-paragraphs keeps paragraphs together"
  "one\n\nthree\n\ntwo\n"
  (with-buffer "one\n\ntwo\n\nthree\n"
               (lambda () (sort-paragraphs #f (point-min) (point-max)))))

(test-equal "sort-regexp-fields sorts whole records on the whole match"
  "a 1\nb 2\nc 3\n"
  (with-buffer "c 3\na 1\nb 2\n"
               (lambda ()
                 (sort-regexp-fields #f "^.*$" "\\&"
                                     (point-min) (point-max)))))

(test-equal "delete-duplicate-lines keeps the first of each line"
  "d\nb\nc\na\n"
  (with-buffer "d\nb\nc\nb\na\nb\n"
               (lambda ()
                 (delete-duplicate-lines (point-min) (point-max)
                                         #f #f #f #f))))

(test-equal "sort-subr with a predicate sorts by the key"
  "1 a\n2 b\n3 c\n"
  (with-buffer "3 c\n1 a\n2 b\n"
               (lambda ()
                 (goto-char (point-min))
                 (sort-subr #f
                            (lambda () (forward-line 1))
                            (lambda () (end-of-line))
                            (lambda ()
                              (skip-chars-forward " \t")
                              (string->number
                               (buffer-substring (point)
                                                 (begin (skip-chars-forward "^ \t\n")
                                                        (point)))))
                            #f
                            #f))))
(test-end "schemacs_sort")
