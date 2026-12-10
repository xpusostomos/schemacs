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
       smerge-keep-base smerge-next smerge-ediff smerge-mode
       smerge-refine smerge-refine-exchange-point smerge-swap smerge-extend
       smerge-resolve smerge-resolve-all smerge-makeup-conflict
       smerge-resolve-function set!smerge-resolve-function
       *smerge-resolve-function*)
 (only (schemacs vc ediff-init) ediff-quit-hook ediff-buffer-A
       ediff-buffer-B)
 (only (schemacs buffer) generate-new-buffer get-buffer-create hook-value
       current-buffer with-current-buffer buffer-name
       buffer-file-name set!buffer-file-name
       overlays-at overlay-get overlay-start overlay-end)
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
;; Refined change highlighting (`smerge-mode.el:935'-`:1503'): the four
;; overlays `smerge-refine' builds on the 2-way fixture, the exchange
;; point, `smerge-swap', and `smerge-extend' in both directions. Every
;; expectation was measured on Emacs 31.1 in `emacs -Q --batch' on the
;; same fixtures.
;;------------------------------------------------------------------------
(define (refine-props b pos)
  (with-current-buffer b
    (map (lambda (o)
           (list (overlay-start o) (overlay-end o)
                 (overlay-get o 'smerge)
                 (if (overlay-get o 'smerge--refine-region) #t #f)
                 (overlay-get o 'font-lock-face)
                 (and (overlay-get o 'smerge--refine-other)
                      (overlay-start (overlay-get o 'smerge--refine-other)))
                 (overlay-get o 'smerge--refine-adjust)))
         (overlays-at pos))))

(test-equal "smerge-refine's two changed-word overlays are Emacs's"
  '((11 14 refine #f smerge-refined-removed 27 (0 . 0))
    (11 19 refine #t #f #f #f))
  (let ((b (make-conflict-buffer "<<<<<<< A\nabc def\n=======\nabd def\n>>>>>>> B\n")))
    (with-current-buffer b
      (goto-char (point-min))
      (smerge-refine))
    (refine-props b 12)))

(test-equal "smerge-refine-exchange-point goes to the matching word"
  27
  (let ((b (make-conflict-buffer "<<<<<<< A\nabc def\n=======\nabd def\n>>>>>>> B\n")))
    (with-current-buffer b
      (goto-char (point-min))
      (smerge-refine)
      (goto-char 12)
      (smerge-refine-exchange-point)
      (point))))

(test-equal "smerge-swap exchanges the upper and lower chunks"
  "<<<<<<< A\nxyz\n=======\nabc\n>>>>>>> B\n"
  (let ((b (make-conflict-buffer "<<<<<<< A\nabc\n=======\nxyz\n>>>>>>> B\n")))
    (with-current-buffer b
      (goto-char (point-min))
      (smerge-swap)
      (buffer-string))))

(test-equal "smerge-extend 2 copies the following lines into every chunk"
  (list "head\n<<<<<<< A\na\ntail1\ntail2\n=======\nb\ntail1\ntail2\n>>>>>>> B\n" 30)
  (let ((b (make-conflict-buffer "head\n<<<<<<< A\na\n=======\nb\n>>>>>>> B\ntail1\ntail2\n")))
    (with-current-buffer b
      (goto-char 10)
      (smerge-extend 2)
      (list (buffer-string) (point)))))

(test-equal "smerge-extend -1 copies the preceding line into every chunk"
  "<<<<<<< A\nhead\na\n=======\nhead\nb\n>>>>>>> B\ntail1\ntail2\n"
  (let ((b (make-conflict-buffer "head\n<<<<<<< A\na\n=======\nb\n>>>>>>> B\ntail1\ntail2\n")))
    (with-current-buffer b
      (goto-char 10)
      (smerge-extend -1)
      (buffer-string))))

;;------------------------------------------------------------------------
;; Intelligent resolution (`smerge-mode.el:504'-`:661'): Emacs 31.1's
;; answers for the four measured cases (a trivial non-conflict, a
;; whitespace-only local change, an unknown 2-way conflict and a
;; refined 2-way conflict), `smerge-resolve-all', the buffer-local
;; `smerge-resolve-function', and `smerge-makeup-conflict'.
;;------------------------------------------------------------------------
(define (resolve-text text)
  (let ((b (make-conflict-buffer text)))
    (with-current-buffer b
      (goto-char (point-min))
      (smerge-resolve)
      (list (buffer-string) (point)))))

(test-equal "smerge-resolve keeps the lower of two identical chunks"
  '("same\n" 1)
  (resolve-text "<<<<<<< A\nsame\n=======\nsame\n>>>>>>> B\n"))

(test-equal "smerge-resolve drops a local whitespace-only change"
  '("a  b\n" 1)
  (resolve-text "<<<<<<< A\na  b\n||||||| base\na b\n=======\na  b\n>>>>>>> B\n"))

(test-equal "smerge-resolve leaves an unknown conflict alone"
  (list "<<<<<<< A\nfoo\n=======\nbar\n>>>>>>> B\n" 37)
  (resolve-text "<<<<<<< A\nfoo\n=======\nbar\n>>>>>>> B\n"))

(test-equal "smerge-resolve leaves a refined 2-way conflict alone"
  (list "<<<<<<< A\na b c\n=======\na X c\n>>>>>>> B\n" 41)
  (resolve-text "<<<<<<< A\na b c\n=======\na X c\n>>>>>>> B\n"))

(test-equal "smerge-resolve-all resolves every conflict"
  "same\n"
  (let ((b (make-conflict-buffer "<<<<<<< A\nsame\n=======\nsame\n>>>>>>> B\n")))
    (with-current-buffer b
      (smerge-resolve-all)
      (buffer-string))))

(test-equal "smerge-resolve-function is buffer-local over a global default"
  (list (procedure? (*smerge-resolve-function*)) #t #t)
  (let ((b (make-conflict-buffer %two))
        (f (lambda args "mode-specific")))
    (list (procedure? (*smerge-resolve-function*))
          (procedure? (smerge-resolve-function))
          (with-current-buffer b
            (set!smerge-resolve-function f)
            (eq? (smerge-resolve-function) f)))))

(test-equal "smerge-makeup-conflict inserts the four markers around the lines"
  "<<<<<<< UPPER\none\n=======\ntwo\n>>>>>>> LOWER\nthree\n"
  (let ((b (make-conflict-buffer "one\ntwo\nthree\n")))
    (with-current-buffer b
      (smerge-makeup-conflict 1 5 9)
      (buffer-string))))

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
