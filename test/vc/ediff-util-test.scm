;; Tests for the first tranche of `(schemacs vc ediff-util)': the
;; buffer-name generator, the temp-file writer, the diff-region readers
;; and the bullet-proof overlay - and that the seam parameters below
;; them now point at these.
;;
;; Every expectation was measured on Emacs 31.1 with `(require 'ediff)'
;; in `emacs -Q --batch' first.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-util)
       ediff-unique-buffer-name ediff-make-temp-file
       ediff-get-region-contents ediff-get-diff-posn
       ediff-empty-diff-region-p ediff-whitespace-diff-region-p
       ediff-make-bullet-proof-overlay)
 (only (schemacs vc ediff-diff)
       *ediff-unique-buffer-name-function* *ediff-make-temp-file-function*
       *ediff-get-diff-posn-function* *ediff-empty-diff-region-p-function*
       *ediff-whitespace-diff-region-p-function*
       *ediff-make-bullet-proof-overlay-function*)
 (only (schemacs vc ediff-init)
       set!ediff-buffer-A set!ediff-buffer-C set!ediff-difference-vector-A
       ediff-current-difference set!ediff-current-difference
       ediff-number-of-differences set!ediff-number-of-differences)
 (only (schemacs buffer) get-buffer-create current-buffer *current-buffer*
       allocate-buffer erase-buffer make-overlay overlay-start overlay-end
       overlay-get move-overlay buffer-file-name set!buffer-file-name
       with-current-buffer)
 (only (schemacs editfns) insert buffer-string point-min point-max)
 (only (schemacs files) temporary-file-directory delete-file
       insert-file-contents)
 (only (schemacs fileio) file-exists-p file-name-directory)
 (only (schemacs fns) concat))

(test-begin "schemacs_vc_ediff_util")

;;----------------------------------------------------------------
;; `ediff-unique-buffer-name' (measured)
;;----------------------------------------------------------------
(test-equal "a free name is the name"
  "*Util-Foo*"
  (ediff-unique-buffer-name "*Util-Foo" "*"))

(test-equal "a taken name gets <2>, and a taken <2> gets <3>"
  '("*Util-Bar<2>*" "*Util-Bar<2>*" "*Util-Bar<3>*")
  (list (begin (get-buffer-create "*Util-Bar*")
               (ediff-unique-buffer-name "*Util-Bar" "*"))
        (ediff-unique-buffer-name "*Util-Bar" "*")
        (begin (get-buffer-create "*Util-Bar<2>*")
               (ediff-unique-buffer-name "*Util-Bar" "*"))))

;;----------------------------------------------------------------
;; `ediff-make-temp-file' (measured: a file in the temp directory,
;; holding the buffer's text)
;;----------------------------------------------------------------
(define %temp-result
  (let ((b (get-buffer-create "util-temp-src")))
    (with-current-buffer b (erase-buffer) (insert "hello\n"))
    (ediff-make-temp-file b "regA")))

(test-assert "the temp file exists" (file-exists-p %temp-result))
(test-equal "it is in the temporary directory"
  (temporary-file-directory)
  (file-name-directory %temp-result))

(test-equal "it holds the buffer's text"
  "hello\n"
  (let ((b (get-buffer-create "util-temp-dst")))
    (with-current-buffer b
      (erase-buffer)
      (insert-file-contents %temp-result)
      (buffer-string))))

(delete-file %temp-result)

;;----------------------------------------------------------------
;; `ediff-get-diff-posn' and `ediff-get-region-contents' (measured:
;; positions 2 and 5, the region "bcd")
;;----------------------------------------------------------------
(define %a (get-buffer-create "util-A"))
(define %ctl (allocate-buffer))
(with-current-buffer %a (erase-buffer) (insert "abcdefgh"))
(define %ov (make-overlay 2 5 %a))
(parameterize ((*current-buffer* %ctl))
  (set!ediff-buffer-A %a)
  (set!ediff-buffer-C #f)
  (set!ediff-difference-vector-A (vector (vector %ov #f #f #f)))
  (set!ediff-current-difference 0)
  (set!ediff-number-of-differences 1))

(test-equal "the region's beginning and end are the overlay's"
  '(2 5)
  (parameterize ((*current-buffer* %ctl))
    (list (ediff-get-diff-posn 'A 'beg 0)
          (ediff-get-diff-posn 'A 'end 0))))

(test-equal "the region's text is what lies between them"
  "bcd"
  (parameterize ((*current-buffer* %ctl))
    (ediff-get-region-contents 0 'A (current-buffer))))

(test-equal "a non-empty region is not empty" #f
  (parameterize ((*current-buffer* %ctl))
    (ediff-empty-diff-region-p 0 'A)))

;;----------------------------------------------------------------
;; `ediff-empty-diff-region-p' / `ediff-whitespace-diff-region-p'
;; (measured rows)
;;----------------------------------------------------------------
(with-current-buffer %a (erase-buffer) (insert "a   \nb"))
(move-overlay %ov 2 6 %a)

(test-equal "a region holding only blanks is whitespace" #t
  (parameterize ((*current-buffer* %ctl))
    (ediff-whitespace-diff-region-p 0 'A)))

(with-current-buffer %a (erase-buffer) (insert "aXY  \nb"))
(move-overlay %ov 2 6 %a)

(test-equal "a region holding text is not whitespace" #f
  (parameterize ((*current-buffer* %ctl))
    (ediff-whitespace-diff-region-p 0 'A)))

(with-current-buffer %a (erase-buffer) (insert "abcdefgh"))
(move-overlay %ov 3 3 %a)

(test-equal "a zero-width region is empty and whitespace" '(#t #t)
  (parameterize ((*current-buffer* %ctl))
    (list (ediff-empty-diff-region-p 0 'A)
          (ediff-whitespace-diff-region-p 0 'A))))

;;----------------------------------------------------------------
;; `ediff-make-bullet-proof-overlay' (measured: 2 5, evaporate nil,
;; diff number 0)
;;----------------------------------------------------------------
(test-equal "a bullet-proof overlay spans the region and never detaches"
  '(2 5 #f 0)
  (let ((b (get-buffer-create "util-bp")))
    (with-current-buffer b
      (erase-buffer) (insert "0123456789")
      (let ((o (ediff-make-bullet-proof-overlay 2 5 b)))
        (list (overlay-start o) (overlay-end o)
              (overlay-get o 'evaporate)
              (overlay-get o 'ediff-diff-num))))))

(test-equal "a dead buffer gives nil" #f
  (ediff-make-bullet-proof-overlay 2 5 #f))

;;----------------------------------------------------------------
;; The seams point at these functions now
;;----------------------------------------------------------------
(test-equal "the six diff-library seams are installed"
  '(#t #t #t #t #t #t)
  (list (eq? (*ediff-unique-buffer-name-function*)
             ediff-unique-buffer-name)
        (eq? (*ediff-make-temp-file-function*) ediff-make-temp-file)
        (eq? (*ediff-get-diff-posn-function*) ediff-get-diff-posn)
        (eq? (*ediff-empty-diff-region-p-function*)
             ediff-empty-diff-region-p)
        (eq? (*ediff-whitespace-diff-region-p-function*)
             ediff-whitespace-diff-region-p)
        (eq? (*ediff-make-bullet-proof-overlay-function*)
             ediff-make-bullet-proof-overlay)))

(test-end "schemacs_vc_ediff_util")
