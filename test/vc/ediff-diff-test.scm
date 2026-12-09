;; Tests for `(schemacs vc ediff-diff)': the diff-line regexps, the
;; extractor `ediff-extract-diffs', the diff3 group reader, the word
;; helpers and the option merging.
;;
;; Every expectation was measured on Emacs 31.1 with `(require 'ediff)'
;; in `emacs -Q --batch' first.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-diff)
       ediff-diff-ok-lines-regexp ediff-match-diff-line ediff-diff3-ok-lines-regexp
       ediff-extract-diffs ediff-get-diff3-group ediff-same-file-contents
       ediff-same-contents ediff-delete-all-matches ediff-forward-word
       ediff-wordify ediff-goto-word
       ediff-set-actual-diff-options ediff-actual-diff-options
       ediff-diff-options ediff-ignore-case set!ediff-ignore-case
       ediff-default-variant)
 (only (schemacs vc ediff-init)
       ediff-buffer-A set!ediff-buffer-A ediff-buffer-B set!ediff-buffer-B
       ediff-buffer-C set!ediff-buffer-C
       ediff-3way-job-value set!ediff-3way-job-value
       ediff-word-mode set!ediff-word-mode ediff-narrow-bounds
       set!ediff-narrow-bounds)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       with-current-buffer current-buffer get-buffer-create buffer-name
       erase-buffer set-buffer-local-value!)
 (only (schemacs editfns) insert buffer-string point point-min point-max
       goto-char)
 (only (schemacs search) string-match)
 (only (schemacs files) make-temp-file)
 (only (schemacs fns) string-search)
 (only (schemacs core syntax-macros) dolist))

(test-begin "schemacs_vc_ediff_diff")

;;----------------------------------------------------------------
;; The line regexps (measured patterns)
;;----------------------------------------------------------------
(test-equal "the diff output line matcher accepts the three shapes"
  '(#t #t #t #f)
  (map (lambda (s) (and (string-match ediff-match-diff-line s) #t))
       '("1a2" "2,3c4,5" "5d4" "zz")))

(test-equal "the ok-lines matcher accepts a change line and a warning"
  '(#t #t)
  (list (and (string-match ediff-diff-ok-lines-regexp "1a2") #t)
        (and (string-match ediff-diff-ok-lines-regexp "diff: Warning: x") #t)))

(test-equal "the diff3 ok-lines matcher accepts a group line"
  #t
  (and (string-match (ediff-diff3-ok-lines-regexp) "1:1c") #t))

;;----------------------------------------------------------------
;; `ediff-extract-diffs'
;;----------------------------------------------------------------
(define %ctl (allocate-buffer))

(test-equal "a change between two buffers becomes one points diff"
  '(points (3 5 3 5 #f #f #f #f #f #f #f))
  (parameterize ((*current-buffer* %ctl))
    (let ((a (get-buffer-create "ediff-test-A"))
          (b (get-buffer-create "ediff-test-B"))
          (d (get-buffer-create "ediff-test-diff")))
      (with-current-buffer a
        (erase-buffer) (insert "a\nb\nc\n"))
      (with-current-buffer b
        (erase-buffer) (insert "a\nX\nc\n"))
      (with-current-buffer d
        (erase-buffer) (insert "2c2\n< b\n---\n> X\n"))
      (set!ediff-buffer-A a)
      (set!ediff-buffer-B b)
      (set!ediff-buffer-C #f)
      (set!ediff-3way-job-value #f)
      (set!ediff-narrow-bounds #f)
      (let ((r (ediff-extract-diffs d #f)))
        (cons (car r) (map (lambda (v) (vector->list v)) (cdr r)))))))

;;----------------------------------------------------------------
;; The diff3 group reader
;;----------------------------------------------------------------
(test-equal "each group's line range is read from the diff3 output"
  '((1 2) (1 2) (1 2))
  (parameterize ((*current-buffer* %ctl))
    (erase-buffer)
    (insert "====\n1:1c\n  a\n2:1c\n  b\n3:1c\n  c\n")
    (list (begin (goto-char (point-min)) (ediff-get-diff3-group "1"))
          (begin (goto-char (point-min)) (ediff-get-diff3-group "2"))
          (begin (goto-char (point-min)) (ediff-get-diff3-group "3")))))

;;----------------------------------------------------------------
;; Same contents
;;----------------------------------------------------------------
(define %d1 (string-append (make-temp-file "ediff-d1" #t) "/"))
(define %d2 (string-append (make-temp-file "ediff-d2" #t) "/"))
(dolist (spec (list (cons %d1 "same") (cons %d2 "same")))
  (call-with-output-file (string-append (car spec) "f.txt")
    (lambda (p) (display "one\n" p))))

(test-equal "identical files are the same; different ones are not"
  '(#t #f)
  (list (ediff-same-file-contents (string-append %d1 "f.txt")
                                  (string-append %d1 "f.txt"))
        (ediff-same-file-contents (string-append %d1 "f.txt")
                                  (string-append %d1 "nothere.txt"))))

(test-equal "directory comparison follows the recursion answer"
  '(#f #t)
  (parameterize ((*current-buffer* %ctl))
    (set-buffer-local-value! (current-buffer)
                             'ediff-recurse-to-subdirectories 'no)
    (let ((no (ediff-same-contents %d1 %d2)))
      (set-buffer-local-value! (current-buffer)
                               'ediff-recurse-to-subdirectories 'yes)
      (list no (ediff-same-contents %d1 %d2)))))

(test-equal "delete-all-matches drops the dot entries"
  '("/a/x" "/a/y")
  (ediff-delete-all-matches "^\\.\\.?$"
                            '("/a/." "/a/.." "/a/x" "/a/y")))

;;----------------------------------------------------------------
;; Word helpers
;;----------------------------------------------------------------
(test-equal "forward-word stops after a type-1 word"
  3
  (parameterize ((*current-buffer* %ctl))
    (erase-buffer)
    (insert "ab cd, e!")
    (goto-char (point-min))
    (ediff-forward-word)
    (point)))

(test-equal "wordify puts one word per line"
  ;; Emacs 31.1's own answer for "ab cd, e!": the punctuation words are
  ;; separated too (word-2 and word-3 have their own runs).
  "ab\ncd\n,\ne\n!\n"
  (parameterize ((*current-buffer* %ctl))
    (let ((in (get-buffer-create "ediff-test-in"))
          (out (get-buffer-create "ediff-test-out")))
      (with-current-buffer in
        (erase-buffer) (insert "ab cd, e!"))
      (ediff-wordify 1 10 in out)
      (with-current-buffer out (buffer-string)))))

(test-equal "goto-word moves to the start of the nth word"
  4
  (parameterize ((*current-buffer* %ctl))
    (let ((b (get-buffer-create "ediff-test-gw")))
      (with-current-buffer b
        (erase-buffer) (insert "ab cd, e!")
        (goto-char (point-min)))
      (ediff-goto-word 2 b))))

;;----------------------------------------------------------------
;; Option merging
;;----------------------------------------------------------------
(test-equal "ignoring case appends the diff option"
  " -i"
  (parameterize ((*current-buffer* %ctl))
    (set!ediff-ignore-case #t)
    (ediff-set-actual-diff-options)
    (ediff-actual-diff-options)))

(test-end "schemacs_vc_ediff_diff")
