;; Tests for `(schemacs vc ediff-merg)': the merge options, the combined
;; region, the state-of-diff classifier, the does-it-look-combined
;; reader, `ediff-combine-diffs', `ediff-do-merge', `ediff-re-merge',
;; `ediff-shrink-window-C' and `ediff-set-merge-mode'.
;;
;; Every expectation was measured on Emacs 31.1 with
;; `(require 'ediff-merg)' in `emacs -Q --batch' first; the fixtures
;; reach the functions' internals by cl-letf-ing Emacs's own functions,
;; and here by parameterizing the seam parameters those functions
;; became (the layer-crossing ones) or by setting the state the
;; accessor pairs read.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-merg)
       ediff-quit-merge-hook ediff-default-variant ediff-combination-pattern
       ediff-show-clashes-only
       ediff-skip-merge-regions-that-differ-from-default
       *ediff-get-region-contents-function* *ediff-copy-diff-function*
       *ediff-jump-to-difference-function* *ediff-recenter-function*
       ediff-merge-region-is-non-clash
       ediff-merge-region-is-non-clash-to-skip
       ediff-skip-merge-region-if-changed-from-default-p
       ediff-get-combined-region ediff-set-state-of-all-diffs-in-all-buffers
       ediff-set-state-of-diff-in-all-buffers ediff-set-merge-mode
       ediff-do-merge ediff-re-merge ediff-shrink-window-C
       ediff-combine-diffs ediff-looks-like-combined-merge
       ediff-merge-changed-from-default-p)
 (only (schemacs vc ediff-diff) *ediff-get-diff-posn-function*)
 (only (schemacs vc ediff-init)
       ediff-buffer-A set!ediff-buffer-A ediff-buffer-B set!ediff-buffer-B
       ediff-buffer-C set!ediff-buffer-C
       ediff-control-buffer set!ediff-control-buffer
       ediff-merge-job-value set!ediff-merge-job-value
       ediff-job-name set!ediff-job-name
       ediff-state-of-merge set!ediff-state-of-merge
       ediff-difference-vector-A set!ediff-difference-vector-A
       ediff-difference-vector-B set!ediff-difference-vector-B
       ediff-difference-vector-C set!ediff-difference-vector-C
       ediff-number-of-differences set!ediff-number-of-differences
       ediff-current-difference set!ediff-current-difference
       ediff-get-state-of-diff)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       with-current-buffer current-buffer get-buffer-create buffer-name
       erase-buffer buffer-local-value hook-value)
 (only (schemacs editfns) insert buffer-string point-min point-max
       goto-char)
 (only (schemacs files) *write-file-functions*)
 (only (schemacs subr) add-hook error-message-string)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>
       test-display-script set!test-display-script)
 (only (schemacs frame) new-frame *current-frame*)
 (only (oop goops) make))

(test-begin "schemacs_vc_ediff_merg")

;;----------------------------------------------------------------
;; The options (measured values)
;;----------------------------------------------------------------
(test-equal "the combination pattern is Emacs's default"
  '("<<<<<<< variant A" A ">>>>>>> variant B" B
    "####### Ancestor" Ancestor "======= end")
  (ediff-combination-pattern))

(test-equal "the default variant is combined" 'combined
  (ediff-default-variant))

(test-equal "the two toggle options start off" '(#f #f)
  (list (ediff-show-clashes-only)
        (ediff-skip-merge-regions-that-differ-from-default)))

(test-equal "the quit-merge hook is empty until ediff-util installs its default"
  '()
  (ediff-quit-merge-hook))

;;----------------------------------------------------------------
;; `ediff-get-combined-region' (measured string)
;;----------------------------------------------------------------
(define %ctl (allocate-buffer))
(set!ediff-control-buffer %ctl)

(define (in-ctl thunk)
  (parameterize ((*current-buffer* %ctl)) (thunk)))

(define (with-regions map thunk)
  (parameterize ((*ediff-get-region-contents-function*
                  (lambda (n spec ctl)
                    (let ((c (assq spec map)))
                      (if c (cdr c) (error "no region"))))))
    (thunk)))

(test-equal "the combined region is delimiters around the three variants"
  (string-append
   "<<<<<<< variant A\n" "aaa\n"
   ">>>>>>> variant B\n" "bbb\n"
   "####### Ancestor\n" "anc\n"
   "======= end\n")
  (in-ctl (lambda ()
            (with-regions '((A . "aaa\n") (B . "bbb\n") (Ancestor . "anc\n"))
                          (lambda () (ediff-get-combined-region 0))))))

;;----------------------------------------------------------------
;; `ediff-merge-changed-from-default-p' (measured rows)
;;----------------------------------------------------------------
(define (changed-with amap state optional)
  (in-ctl
   (lambda ()
     (set!ediff-state-of-merge (vector (vector state)))
     (with-regions amap
                   (lambda ()
                     (if optional
                         (ediff-merge-changed-from-default-p 0 'prefers-too)
                         (ediff-merge-changed-from-default-p 0)))))))

(test-equal "a default-A region unchanged is not a change"
  #f (changed-with '((A . "same") (B . "same") (C . "same"))
                   "default-A" #f))
(test-equal "a default-A region whose C differs is a change"
  #t (changed-with '((A . "a") (B . "b") (C . "c")) "default-A" #f))
(test-equal "a default-B region whose C differs is a change"
  #t (changed-with '((A . "a") (B . "c") (C . "b")) "default-B" #f))
(test-equal "a prefer-A region is not a change unless PREFERS-TOO"
  '(#f #t)
  (list (changed-with '((A . "a") (B . "b") (C . "prefer")) "prefer-A" #f)
        (changed-with '((A . "a") (B . "b") (C . "prefer")) "prefer-A" 'yes)))

;;----------------------------------------------------------------
;; `ediff-merge-region-is-non-clash' and its two relatives
;; (measured: the position of "prefer", or t/nil)
;;----------------------------------------------------------------
(define (with-job name state thunk)
  (in-ctl (lambda ()
            (set!ediff-job-name name)
            (set!ediff-merge-job-value (eq? name 'ediff-merge-files))
            (set!ediff-state-of-merge
             (if state (vector (vector state)) #f))
            (thunk))))

(test-equal "a prefer-A region is a clash (the match position)"
  0
  (with-job 'ediff-merge-files "prefer-A"
            (lambda () (ediff-merge-region-is-non-clash 0))))

(test-equal "a default-A region is no clash" #f
  (with-job 'ediff-merge-files "default-A"
            (lambda () (ediff-merge-region-is-non-clash 0))))

(test-equal "a region with no merge state is no clash" #f
  (with-job 'ediff-merge-files #f
            (lambda () (ediff-merge-region-is-non-clash 0))))

(test-equal "outside a merge job everything is a non-clash" #t
  (with-job 'ediff-files #f
            (lambda () (ediff-merge-region-is-non-clash 0))))

(test-equal "the to-skip question is silent unless show-clashes-only"
  '(#f 0)
  (list (with-job 'ediff-merge-files "prefer-A"
                  (lambda ()
                    (parameterize ((ediff-show-clashes-only #f))
                      (ediff-merge-region-is-non-clash-to-skip 0))))
        (with-job 'ediff-merge-files "prefer-A"
                  (lambda ()
                    (parameterize ((ediff-show-clashes-only #t))
                      (ediff-merge-region-is-non-clash-to-skip 0))))))

(test-equal "the skip-changed question is silent with the option off" #f
  (with-job 'ediff-merge-files "prefer-A"
            (lambda ()
              (parameterize
                  ((ediff-skip-merge-regions-that-differ-from-default #f))
                (ediff-skip-merge-region-if-changed-from-default-p 0)))))

;;----------------------------------------------------------------
;; `ediff-looks-like-combined-merge' (measured list of delimiter spans)
;;----------------------------------------------------------------
(define (looks-like text state)
  (let ((c (get-buffer-create "ediff-merg-test-C")))
    (with-current-buffer c
      (erase-buffer) (insert text))
    ;; The state is set in the *control* buffer: the accessors are
    ;; buffer-local, and setting them while C is current would write
    ;; C's own slot.
    (in-ctl
     (lambda ()
       (set!ediff-buffer-C c)
       (set!ediff-difference-vector-C (vector (vector #f #f #f state)))
       (parameterize ((*ediff-get-diff-posn-function*
                       (lambda (buf-type pos n)
                         (with-current-buffer c
                           (if (eq? pos 'beg) (point-min) (point-max))))))
         (with-job 'ediff-merge-files #f
                   (lambda () (ediff-looks-like-combined-merge 0))))))))

(test-equal "the delimiters of a combined merge are found, in order"
  '(1 18 23 40 45 61 66 77)
  (looks-like
   (string-append "<<<<<<< variant A\n" "aaa\n"
                  ">>>>>>> variant B\n" "bbb\n"
                  "####### Ancestor\n" "anc\n"
                  "======= end\n")
   "=diff(A+B)"))

(test-equal "a region with no (A+B) state is not combined" '()
  (looks-like "nothing" #f))

(test-equal "a region not marked combined is not searched" '()
  (looks-like "<<<<<<< variant A\naaa\n" "=diff(B)"))

(test-equal "outside a merge job nothing looks combined" #f
  (in-ctl (lambda ()
            (set!ediff-merge-job-value #f)
            (ediff-looks-like-combined-merge 0))))

;;----------------------------------------------------------------
;; `ediff-combine-diffs' (measured: the copy and jump calls)
;;----------------------------------------------------------------
(define (combine-args n optional)
  (let ((copied #f) (jumped #f))
    (in-ctl
     (lambda ()
       (with-regions '((A . "<A>") (B . "<B>") (Ancestor . "<Ancestor>"))
                     (lambda ()
                       (parameterize
                           ((*ediff-copy-diff-function*
                             (lambda (n from to batch . reg)
                               (set! copied (list n from to batch (car reg)))))
                            (*ediff-jump-to-difference-function*
                             (lambda (i) (set! jumped i))))
                         (if optional
                             (ediff-combine-diffs n 'batch)
                             (ediff-combine-diffs n)))))))
    (list copied jumped)))

(test-equal "combining region 2 copies region 1 and jumps to 2"
  (list (list 1 #f 'C #f
              (string-append "<<<<<<< variant A\n" "<A>"
                             ">>>>>>> variant B\n" "<B>"
                             "####### Ancestor\n" "<Ancestor>"
                             "======= end\n"))
        2)
  (combine-args 2 #f))

(test-equal "a batch combine does not move point" '((2 #f C batch
                                                     "<<<<<<< variant A\n<A>>>>>>>> variant B\n<B>####### Ancestor\n<Ancestor>======= end\n")
                                                    #f)
  (combine-args 3 'batch))

;;----------------------------------------------------------------
;; `ediff-do-merge' (measured: which regions are copied, from where)
;;----------------------------------------------------------------
(define (do-merge-calls state remerging regions)
  (let ((copies '()) (combined #f))
    (in-ctl
     (lambda ()
       (set!ediff-job-name 'ediff-merge-files)
       (set!ediff-merge-job-value #t)
       (set!ediff-number-of-differences 2)
       (set!ediff-state-of-merge
        (vector (vector state) (vector state)))
       (with-regions regions
                     (lambda ()
                       (parameterize
                           ((ediff-default-variant 'default-B)
                            (*ediff-copy-diff-function*
                             (lambda (n from to batch . reg)
                               (set! copies (cons (list n from to batch)
                                                  copies)))))
                         (ediff-do-merge 0 remerging))))))
    (list (reverse copies) combined)))

(test-equal "a default-A merge copies from A"
  '(((0 A C batch) (1 A C batch)) #f)
  (do-merge-calls "default-A" #f
                  '((A . "a") (B . "b") (C . "x"))))

(test-equal "a prefer-A merge copies from A"
  '(((0 A C batch) (1 A C batch)) #f)
  (do-merge-calls "prefer-A" #f
                  '((A . "a") (B . "b") (C . "x"))))

(test-equal "re-merging resets the default to the new variant and copies from it"
  '(((0 B C batch) (1 B C batch)) #f)
  (do-merge-calls "default-A" 'remerge
                  '((A . "a") (B . "b") (C . "a"))))

(test-equal "re-merging leaves a region the user edited alone" '(() #f)
  (let ((copies '()))
    (in-ctl
     (lambda ()
       (set!ediff-job-name 'ediff-merge-files)
       (set!ediff-merge-job-value #t)
       (set!ediff-number-of-differences 2)
       (set!ediff-state-of-merge
        (vector (vector "default-A") (vector "default-A")))
       (with-regions '((A . "a") (B . "b") (C . "edited"))
                     (lambda ()
                       (parameterize
                           ((*ediff-copy-diff-function*
                             (lambda (n from to batch . reg)
                               (set! copies (cons n copies)))))
                         (ediff-do-merge 0 'remerge))))))
    (list copies #f)))

(test-equal "a prefer region is not copied when re-merging" '(() #f)
  (let ((copies '()))
    (in-ctl
     (lambda ()
       (set!ediff-job-name 'ediff-merge-files)
       (set!ediff-merge-job-value #t)
       (set!ediff-number-of-differences 2)
       (set!ediff-state-of-merge
        (vector (vector "prefer-A") (vector "prefer-A")))
       (with-regions '((A . "a") (B . "b") (C . "x"))
                     (lambda ()
                       (parameterize
                           ((*ediff-copy-diff-function*
                             (lambda (n from to batch . reg)
                               (set! copies (cons n copies)))))
                         (ediff-do-merge 0 'remerge))))))
    (list copies #f)))

;;----------------------------------------------------------------
;; `ediff-set-state-of-diff-in-all-buffers'
;;----------------------------------------------------------------
(define (classify regions)
  (let ((a (allocate-buffer)) (b (allocate-buffer)) (c (allocate-buffer)))
    (in-ctl
     (lambda ()
       (set!ediff-buffer-A a) (set!ediff-buffer-B b) (set!ediff-buffer-C c)
       (set!ediff-number-of-differences 1)
       (set!ediff-difference-vector-A (vector (vector #f #f #f #f)))
       (set!ediff-difference-vector-B (vector (vector #f #f #f #f)))
       (set!ediff-difference-vector-C (vector (vector #f #f #f #f)))
       (with-regions regions
                     (lambda ()
                       (ediff-set-state-of-all-diffs-in-all-buffers %ctl)))
       (list (ediff-get-state-of-diff 0 'A)
             (ediff-get-state-of-diff 0 'B)
             (ediff-get-state-of-diff 0 'C))))))

(test-equal "all three equal gives the =diff(X) labels" '("=diff(B)" "=diff(C)" "=diff(A)")
  (classify '((A . "same") (B . "same") (C . "same"))))

(test-equal "A and B equal labels them and clears C" '("=diff(B)" "=diff(A)" #f)
  (classify '((A . "same") (B . "same") (C . "other"))))

(test-equal "A and C equal labels them and clears B" '("=diff(C)" #f "=diff(A)")
  (classify '((A . "same") (B . "other") (C . "same"))))

(test-equal "nothing equal clears all three" '(#f #f #f)
  (classify '((A . "a") (B . "b") (C . "c"))))

;;----------------------------------------------------------------
;; `ediff-set-merge-mode'
;;----------------------------------------------------------------
(test-equal "set-merge-mode removes itself from the local write-file-functions"
  '()
  (let ((b (get-buffer-create "ediff-merg-test-merge")))
    (with-current-buffer b
      (add-hook *write-file-functions* ediff-set-merge-mode #f #t)
      (ediff-set-merge-mode)
      (hook-value *write-file-functions*))))

;;----------------------------------------------------------------
;; `ediff-shrink-window-C' outside a merge job (measured message)
;;----------------------------------------------------------------
(test-equal "shrink-window-C refuses a non-merge job"
  "ediff-shrink-window-C can be used only for merging jobs"
  (in-ctl (lambda ()
            (set!ediff-merge-job-value #f)
            (guard (ex (else (error-message-string ex)))
              (ediff-shrink-window-C #f)))))

;;----------------------------------------------------------------
;; `ediff-re-merge' (driven through the minibuffer)
;;----------------------------------------------------------------
(define %rm-display (make <test-display>))
(current-display %rm-display)
(define %rm-frame (new-frame (get-buffer-create "ediff-merg-test") 24 80))

(define (type-string s)
  (map char->integer (string->list s)))

(test-equal "re-merge takes the new default from the prompt and re-merges"
  (list 'default-B '((0 B C batch)) #t)
  (parameterize ((ediff-default-variant 'combined))
    (let ((copies '()) (recentred #f))
      (set!test-display-script %rm-display
                               (append (type-string "default-B") (list 13)))
      (in-ctl
       (lambda ()
         (set!ediff-job-name 'ediff-merge-files)
         (set!ediff-merge-job-value #t)
         (set!ediff-number-of-differences 1)
         (set!ediff-current-difference 0)
         (set!ediff-state-of-merge (vector (vector "default-A")))
         (parameterize ((*current-frame* %rm-frame)
                        (*ediff-copy-diff-function*
                         (lambda (n from to batch . reg)
                           (set! copies (cons (list n from to batch) copies))))
                        (*ediff-recenter-function*
                         (lambda args (set! recentred #t))))
           (with-regions '((A . "a") (B . "b") (C . "a"))
                         (lambda () (ediff-re-merge))))))
      (list (ediff-default-variant) (reverse copies) recentred))))

(test-end "schemacs_vc_ediff_merg")
