;; Tests for tranche 1 of `(schemacs vc smerge-mode)': the conflict
;; model, the keep commands, the navigation and `smerge-ediff'.
;;
;; Every expectation was measured on Emacs 31.1 with
;; `(require 'smerge-mode)' in `emacs -Q --batch' first, on the same two
;; fixtures (a 2-way and a 3-way conflict).
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc smerge-mode)
       smerge-match-conflict smerge-check smerge-keep-upper smerge-keep-all
       smerge-keep-base smerge-next smerge-ediff smerge-mode)
 (only (schemacs vc ediff-init) ediff-quit-hook ediff-buffer-A
       ediff-buffer-B)
 (only (schemacs buffer) generate-new-buffer get-buffer-create hook-value
       current-buffer with-current-buffer buffer-name
       buffer-file-name set!buffer-file-name)
 (only (schemacs editfns) insert point point-min goto-char buffer-string
       forward-line)
 (only (schemacs search) match-data)
 (only (schemacs fns) %length)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer*)
 (only (oop goops) make))

(test-begin "schemacs_vc_smerge_mode")

(define %two "<<<<<<< HEAD\nupper\n=======\nlower\n>>>>>>> other\n")
(define %three
  "<<<<<<< HEAD\nU\n||||||| base\nB\n=======\nL\n>>>>>>> other\n")

(define (make-conflict-buffer text)
  (let ((b (generate-new-buffer "*smerge*")))
    (with-current-buffer b
      (insert text)
      (set!buffer-file-name (current-buffer) "/tmp/conf.txt")
      (smerge-mode 1))
    b))

(define (at-upper b)
  (with-current-buffer b
    (goto-char (point-min))
    (forward-line 2)))

;; The 2-way conflict's match data, `smerge-check`'s two answers, and
;; the keep commands' texts, against Emacs's own numbers and strings.
(test-equal "the 2-way conflict's match data is Emacs's"
  '(5 52 18 24 #f #f 32 38 #f #f 31 32)
  (let ((b (make-conflict-buffer (string-append "top\n" %two "end\n"))))
    (at-upper b)
    (with-current-buffer b
      (smerge-match-conflict)
      (match-data))))

(test-equal "smerge-check answers the upper region's start, and nil without a base"
  '(18 #f)
  (let ((b (make-conflict-buffer (string-append "top\n" %two "end\n"))))
    (at-upper b)
    (with-current-buffer b
      (list (smerge-check 1) (smerge-check 2)))))

(test-equal "keeping the upper version"
  "top\nupper\nend\n"
  (let ((b (make-conflict-buffer (string-append "top\n" %two "end\n"))))
    (at-upper b)
    (with-current-buffer b
      (smerge-keep-upper)
      (buffer-string))))

(test-equal "keeping all versions"
  "top\nupper\nlower\nend\n"
  (let ((b (make-conflict-buffer (string-append "top\n" %two "end\n"))))
    (at-upper b)
    (with-current-buffer b
      (smerge-keep-all)
      (buffer-string))))

(test-equal "keeping the base version of a 3-way conflict"
  "top\nB\nend\n"
  (let ((b (make-conflict-buffer (string-append "top\n" %three "end\n"))))
    (at-upper b)
    (with-current-buffer b
      (smerge-keep-base)
      (buffer-string))))

(test-equal "smerge-next moves to the conflict's beginning"
  5
  (let ((b (make-conflict-buffer (string-append "top\n" %two "end\n"))))
    (with-current-buffer b
      (goto-char (point-min))
      (smerge-next)
      (point))))

;;------------------------------------------------------------------------
;; `smerge-ediff': the three buffers it builds and hands to Ediff.
;;------------------------------------------------------------------------
(define %display (make <test-display>))
(current-display %display)
(define %frame (new-frame (get-buffer-create "*SMerge*") 24 80))

(define %ediff-state
  (let ((b (make-conflict-buffer (string-append "top\n" %two "end\n"))))
    (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                   (*echo-area-buffer* #f))
      (at-upper b)
      (with-current-buffer b
        (smerge-ediff)
        (list (buffer-name)
              (buffer-name (ediff-buffer-A))
              (buffer-name (ediff-buffer-B))
              (%length (hook-value ediff-quit-hook))
              (with-current-buffer (ediff-buffer-A) (buffer-string))
              (with-current-buffer (ediff-buffer-B) (buffer-string)))))))

(test-equal "smerge-ediff hands Ediff the upper and lower buffers"
  (list "*Ediff Control Panel*"
        "*conf.txt UPPER=HEAD*"
        "*conf.txt LOWER=other*"
        2
        "top\nupper\nend\n"
        "top\nlower\nend\n")
  %ediff-state)

(test-end "schemacs_vc_smerge_mode")
