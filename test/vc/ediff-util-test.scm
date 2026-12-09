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
       ediff-make-bullet-proof-overlay ediff-diff-at-point ediff-copy-diff
       ediff-place-flags-in-buffer1 ediff-remove-flags-from-buffer
       ediff-mode ediff-set-keys ediff-mode-map)
 (only (schemacs vc ediff-diff)
       *ediff-unique-buffer-name-function* *ediff-make-temp-file-function*
       *ediff-get-diff-posn-function* *ediff-empty-diff-region-p-function*
       *ediff-whitespace-diff-region-p-function*
       *ediff-make-bullet-proof-overlay-function*)
 (only (schemacs vc ediff-init)
       set!ediff-buffer-A set!ediff-buffer-B set!ediff-buffer-C
       set!ediff-control-buffer
       set!ediff-difference-vector-A set!ediff-difference-vector-B
       ediff-current-difference set!ediff-current-difference
       ediff-number-of-differences set!ediff-number-of-differences
       ediff-killed-diffs-alist
       ediff-highlighting-style set!ediff-highlighting-style
       *ediff-before-flag-bol*
       *ediff-after-flag-eol* *ediff-before-flag-mol* *ediff-after-flag-mol*
       set!ediff-job-name ediff-job-name)

 (only (schemacs buffer) overlay-put overlay-get major-mode mode-name
       kill-all-local-variables use-local-map)
 (only (schemacs buffer) get-buffer-create current-buffer *current-buffer*
       allocate-buffer erase-buffer make-overlay overlay-start overlay-end
       overlay-get move-overlay buffer-file-name set!buffer-file-name
       with-current-buffer)
 (only (schemacs editfns) insert buffer-string point-min point-max)
 (only (schemacs files) temporary-file-directory delete-file
       insert-file-contents)
 (only (schemacs fileio) file-exists-p file-name-directory)
 (only (schemacs fns) concat)
 (only (schemacs keymap) lookup-key)
 (only (schemacs subr) kbd))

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

;;----------------------------------------------------------------
;; `ediff-diff-at-point' (measured rows: the user's diff numbers)
;;----------------------------------------------------------------
(define %dap-A (get-buffer-create "util-dap-A"))
(define %dap-ctl (allocate-buffer))
(with-current-buffer %dap-A (erase-buffer) (insert "abcdefghijklmnop"))
(define %dap-o1 (make-overlay 2 5 %dap-A))
(define %dap-o2 (make-overlay 10 12 %dap-A))
(parameterize ((*current-buffer* %dap-ctl))
  (set!ediff-buffer-A %dap-A)
  (set!ediff-buffer-C #f)
  (set!ediff-control-buffer %dap-ctl)
  (set!ediff-difference-vector-A
   (vector (vector %dap-o1 (vector) #f #f)
           (vector %dap-o2 (vector) #f #f)))
  (set!ediff-number-of-differences 2)
  (set!ediff-current-difference 0))

(define (dap p which)
  (parameterize ((*current-buffer* %dap-ctl))
    (if which
        (ediff-diff-at-point 'A p which)
        (ediff-diff-at-point 'A p))))

(test-equal "the diff at a point, asking after/before/neither"
  '((1 0 0) (2 1 2) (2 1 2) (3 2 2) (3 2 2))
  (map (lambda (p) (list (dap p 'after) (dap p 'before) (dap p #f)))
       '(1 3 6 11 16)))

;;----------------------------------------------------------------
;; `ediff-copy-diff' (measured: B becomes A's region, nothing saved
;; for a batch copy)
;;----------------------------------------------------------------
(define %cp-A (get-buffer-create "util-cp-A"))
(define %cp-B (get-buffer-create "util-cp-B"))
(define %cp-ctl (allocate-buffer))
(with-current-buffer %cp-A (erase-buffer) (insert "abcdefgh"))
(with-current-buffer %cp-B (erase-buffer) (insert "abcXYZgh"))
(define %cp-oa (make-overlay 4 7 %cp-A))
(define %cp-ob (make-overlay 4 7 %cp-B))

(test-equal "copying region A over B replaces its text; a batch copy saves nothing"
  (list "abcdefgh" #f)
  (parameterize ((*current-buffer* %cp-ctl))
    (set!ediff-buffer-A %cp-A)
    (set!ediff-buffer-B %cp-B)
    (set!ediff-buffer-C #f)
    (set!ediff-control-buffer %cp-ctl)
    (set!ediff-difference-vector-A (vector (vector %cp-oa (vector) #f #f)))
    (set!ediff-difference-vector-B (vector (vector %cp-ob (vector) #f #f)))
    (set!ediff-number-of-differences 1)
    (set!ediff-current-difference 0)
    (ediff-copy-diff 0 'A 'B 'batch)
    (list (with-current-buffer %cp-B (buffer-string))
          (ediff-killed-diffs-alist))))

;;----------------------------------------------------------------
;; The ASCII flags (their values are the options' own)
;;----------------------------------------------------------------
(test-equal "a placed flag is the option's string, and removal clears both"
  (list #t #t #f #f)
  (parameterize ((*current-buffer* %cp-ctl))
    (set!ediff-highlighting-style 'ascii)
    (with-current-buffer %cp-A
      (ediff-place-flags-in-buffer1 'A %cp-ctl 0))
    (let ((o %cp-oa)
          (before (overlay-get %cp-oa 'before-string))
          (after (overlay-get %cp-oa 'after-string)))
      (let ((ok1 (string? before))
            (ok2 (string? after)))
        (ediff-remove-flags-from-buffer %cp-A o)
        (list ok1 ok2
              (overlay-get %cp-oa 'before-string)
              (overlay-get %cp-oa 'after-string))))))

;;----------------------------------------------------------------
;; `ediff-mode' and the control-buffer keymap (measured lookups)
;;----------------------------------------------------------------
(define %mode-buf (allocate-buffer))

(test-equal "ediff-mode sets the major mode and mode name"
  '(ediff-mode "Ediff")
  (parameterize ((*current-buffer* %mode-buf))
    (ediff-mode)
    (set!ediff-job-name 'ediff-files)
    (list (major-mode) (mode-name))))

(test-equal "the two-way map binds n, q, SPC and the copy keys"
  '(ediff-next-difference ediff-quit ediff-next-difference
    ediff-copy-A-to-B ediff-copy-B-to-A ediff-recenter)
  (parameterize ((*current-buffer* %mode-buf))
    (set!ediff-job-name 'ediff-files)
    (ediff-set-keys)
    (let ((m (ediff-mode-map)))
      (list (lookup-key m "n")
            (lookup-key m "q")
            (lookup-key m "SPC")
            (lookup-key m "a")
            (lookup-key m "b")
            (lookup-key m (kbd "C-l"))))))

(test-equal "a merge job's map copies A->C and B->C instead"
  '(ediff-copy-A-to-C ediff-copy-B-to-C ediff-restore-diff-in-merge-buffer)
  ;; A fresh control buffer: `ediff-set-keys' keeps an existing map, as
  ;; Emacs's does (each session makes its own buffer).
  (parameterize ((*current-buffer* (allocate-buffer)))
    (set!ediff-job-name 'ediff-merge-files)
    (ediff-set-keys)
    (let ((m (ediff-mode-map)))
      (list (lookup-key m "a")
            (lookup-key m "b")
            (lookup-key m "r")))))

(test-end "schemacs_vc_ediff_util")
