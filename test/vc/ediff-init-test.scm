;; Tests for `(schemacs vc ediff-init)': the `ediff-defvar-local' macro,
;; the buffer-type helpers, the job predicates and the small utilities.
;;
;; Every expectation was measured on Emacs 31.1 with `emacs -Q --batch'
;; `(require 'ediff)' first, in this tree's data model (nil prints as
;; `#f' or `()').
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-init) ediff-defvar-local
       ediff-buffer-A ediff-buffer-B set!ediff-buffer-A
       ediff-buffer-live-p ediff-get-buffer ediff-char-to-buftype
       ediff-get-value-according-to-buffer-type ediff-get-symbol-from-alist
       ediff-background-face ediff-abbrev-jobname ediff-strip-last-dir
       ediff-nonempty-string-p ediff-get-next-window ediff-listable-file
       ediff-odd-diff-face-alist ediff-even-diff-face-alist
       ediff-use-faces ediff-has-face-support-p
       ediff-current-diff-face-A ediff-fine-diff-face-A ediff-3way-job
       ediff-merge-job ediff-job-name set!ediff-job-name)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       with-current-buffer current-buffer)
 (only (schemacs fns) string-search)
 (only (schemacs frame) window-live-p *current-frame* *frame-list*
       new-frame frame-selected-window set-window-buffer!)
 (only (schemacs faces) *window-system* *display-color-cells*))

(test-begin "schemacs_vc_ediff_init")

;;----------------------------------------------------------------
;; The `ediff-defvar-local' macro: a buffer's own slot, with a default
;;----------------------------------------------------------------
(define %b1 (allocate-buffer))
(define %b2 (allocate-buffer))

(test-equal "an unset slot answers the default in every buffer"
  '(#f #f)
  (list (parameterize ((*current-buffer* %b1)) (ediff-buffer-A))
        (parameterize ((*current-buffer* %b2)) (ediff-buffer-A))))

(parameterize ((*current-buffer* %b1))
  (set!ediff-buffer-A "buf-a"))
(test-equal "a set slot is per buffer"
  '("buf-a" #f)
  (list (parameterize ((*current-buffer* %b1)) (ediff-buffer-A))
        (parameterize ((*current-buffer* %b2)) (ediff-buffer-A))))

(test-equal "the accessor takes an explicit buffer too"
  "buf-a"
  (ediff-buffer-A %b1))

;;----------------------------------------------------------------
;; Buffer-type helpers
;;----------------------------------------------------------------
(test-equal "a character picks its buffer type, as the C's ?a does"
  '(A B)
  (list (ediff-char-to-buftype (char->integer #\A))
        (ediff-char-to-buftype #\b)))

(test-equal "a buffer type indexes the per-buffer list"
  '(1 2)
  (list (ediff-get-value-according-to-buffer-type 'A '(1 2 3))
        (ediff-get-value-according-to-buffer-type 'B '(1 2 3))))

(test-equal "a buffer type resolves its symbol in an alist"
  'ediff-buffer-A
  (ediff-get-symbol-from-alist 'A '((A . ediff-buffer-A) (B . ediff-buffer-B))))

(test-equal "a dead or missing buffer is not live"
  '(#f #f)
  (list (ediff-buffer-live-p #f)
        (ediff-buffer-live-p "no-such-buffer")))

;;----------------------------------------------------------------
;; Faces
;;----------------------------------------------------------------
(test-equal "the even/odd background face follows cl-oddp of the C"
  '(ediff-even-diff-A ediff-odd-diff-A)
  (list (ediff-background-face 'A 1) (ediff-background-face 'A 2)))

(test-equal "the face alists name the face symbols"
  '(ediff-odd-diff-A ediff-even-diff-A)
  (list (cdr (assq 'A ediff-odd-diff-face-alist))
        (cdr (assq 'A ediff-even-diff-face-alist))))

(test-assert "the faces exist"
  (and (eq? ediff-current-diff-face-A 'ediff-current-diff-A)
       (eq? ediff-fine-diff-face-A 'ediff-fine-diff-A)))

(test-equal "face support follows the display's colour count"
  '(#f #t)
  ;; Emacs's own arms: a two-colour display has no faces; a colour one
  ;; does (`display-color-p` is the tree's parameterized answer).
  (list (parameterize ((*window-system* #f) (*display-color-cells* 2))
          (ediff-has-face-support-p))
        (parameterize ((*window-system* #f) (*display-color-cells* 8))
          (ediff-has-face-support-p))))

;;----------------------------------------------------------------
;; Utilities
;;----------------------------------------------------------------
(test-equal "the job name is abbreviated as Emacs does"
  '("Compare two files" "Windows Wordwise")
  (list (ediff-abbrev-jobname 'ediff-files)
        (ediff-abbrev-jobname 'ediff-windows-wordwise)))

(test-equal "stripping the last directory keeps the parent"
  "/tmp/a/"
  (ediff-strip-last-dir "/tmp/a/b/c"))

(test-equal "a nonempty string needs a string and a character"
  '(#t #f)
  (list (ediff-nonempty-string-p "x") (ediff-nonempty-string-p "")))

(define %frame (new-frame %b1 24 80))
(test-assert "the next window with no arguments is the selected one"
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame)))
    (window-live-p (ediff-get-next-window #f #f))))

(test-assert "a plain file is listable"
  (ediff-listable-file "/tmp/x"))

(test-equal "the job predicates read the job name"
  ;; Emacs's raw answers: `memq` returns the tail, and an `or` of two
  ;; of them returns it too.
  '((ediff-files3 ediff-buffers3) #f)
  (parameterize ((*current-buffer* %b1))
    (set!ediff-job-name 'ediff-files3)
    (list (ediff-3way-job) (ediff-merge-job))))

(test-end "schemacs_vc_ediff_init")
