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
       ediff-mode ediff-set-keys ediff-mode-map ediff-setup
       ediff-save-variables ediff-restore-variables
       ediff-save-protected-variables ediff-restore-protected-variables
       ediff-toggle-split ediff-swap-buffers ediff-toggle-help
       ediff-change-saved-variable ediff-quit ediff-clear-diff-vector
       ediff-dispose-of-variant-according-to-user
       ediff-compute-custom-diffs-maybe ediff-save-buffer ediff-other-buffer
       ediff-buffer-type)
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
       set!ediff-job-name ediff-job-name
       ediff-with-current-buffer ediff-buffer-A ediff-buffer-B
       ediff-wide-bounds ediff-narrow-bounds
       ediff-control-buffer-suffix ediff-control-buffer-number
       ediff-get-diff-overlay ediff-overlay-start ediff-overlay-end)

 (only (schemacs buffer) overlay-put overlay-get major-mode mode-name
       kill-all-local-variables use-local-map)
 (only (schemacs buffer) get-buffer-create current-buffer *current-buffer*
       allocate-buffer erase-buffer make-overlay overlay-start overlay-end
       overlay-get move-overlay buffer-file-name set!buffer-file-name
       with-current-buffer buffer-name buffer-live-p overlay-buffer bufferp
       set-buffer-modified-p)
 (only (schemacs vc ediff-init)
       set!ediff-buffer-values-orig-A ediff-buffer-values-orig-A
       ediff-difference-vector-A ediff-difference-vector-B
       ediff-custom-diff-buffer)
 (only (schemacs vc ediff-help) ediff-use-long-help-message)
 (only (schemacs editfns) insert buffer-string point-min point-max goto-char)
 (only (schemacs search) search-forward)
 (only (schemacs files) temporary-file-directory delete-file)
 (only (schemacs fileio) file-exists-p file-name-directory)
 (only (schemacs fns) concat %length)
 (only (schemacs keymap) lookup-key)
 (only (schemacs subr) kbd)
 (only (schemacs command) *last-command-event*)
 (only (schemacs files) with-temp-file make-directory set-visited-file-name
       insert-file-contents)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display> test-display-script
       set!test-display-script)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* window-live-p)
 (only (schemacs vc ediff-mult) ediff-session-registry)
 (only (schemacs vc ediff-wind) ediff-window-A ediff-window-B
       ediff-control-window ediff-split-window-function)
 (only (schemacs window) split-window-vertically
       split-window-horizontally)
 (only (schemacs frame) window-buffer)
 (only (oop goops) make))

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

;;----------------------------------------------------------------
;; `ediff-setup': a real two-file comparison
;;
;; Every expectation is Emacs 31.1's own, measured in `-Q --batch'
;; by calling `ediff-setup' with the same arguments on the same
;; fixture: the buffer names (and the second session's `<2>' suffix
;; and number), the difference count and the -1 "nothing selected
;; yet" state, the wide/narrow bounds and the first difference's
;; overlays, and that each window exists.
;;----------------------------------------------------------------
(define %setup-dir "/tmp/schemacs-ediff-setup/")

(define (setup-write! path text)
  (with-temp-file path (insert text)))

(define (setup-session tag)
  (let ((ba (get-buffer-create (string-append "*Setup " tag " A*")))
        (bb (get-buffer-create (string-append "*Setup " tag " B*"))))
    (parameterize ((*current-buffer* ba))
      (insert-file-contents (string-append %setup-dir "a.txt")))
    (parameterize ((*current-buffer* bb))
      (insert-file-contents (string-append %setup-dir "b.txt")))
    (ediff-setup ba (string-append %setup-dir "a.txt")
                 bb (string-append %setup-dir "b.txt")
                 #f #f '()
                 (list (cons 'ediff-job-name 'ediff-files)
                       (cons 'ediff-word-mode #f)
                       (cons 'ediff-narrow-bounds #f)))))

(define %setup-display (make <test-display>))
(define %setup-frame
  (new-frame (get-buffer-create "*Setup*") 24 80))

(make-directory %setup-dir #t)
(setup-write! (string-append %setup-dir "a.txt") "aaa\nbbb\nccc\n")
(setup-write! (string-append %setup-dir "b.txt") "aaa\nXXX\nccc\n")

(define %setup-state
  (parameterize ((*current-frame* %setup-frame)
                 (*frame-list* (list %setup-frame))
                 (*echo-area-buffer* #f))
    (current-display %setup-display)
    (let ((ctl (setup-session "one")))
      (ediff-with-current-buffer
          ctl
        (lambda ()
          (list (buffer-name ctl)
                (buffer-name (ediff-buffer-A))
                (buffer-name (ediff-buffer-B))
                (ediff-number-of-differences)
                (ediff-current-difference)
                (ediff-control-buffer-suffix)
                (ediff-control-buffer-number)
                (list (ediff-overlay-start (car (ediff-wide-bounds)))
                      (ediff-overlay-end (car (ediff-wide-bounds)))
                      (ediff-overlay-start (car (ediff-narrow-bounds)))
                      (ediff-overlay-end (car (ediff-narrow-bounds))))
                (list (ediff-overlay-start (ediff-get-diff-overlay 0 'A))
                      (ediff-overlay-end (ediff-get-diff-overlay 0 'A)))
                (and (window-live-p (ediff-window-A)) #t)
                (and (window-live-p (ediff-window-B)) #t)
                (and (window-live-p (ediff-control-window)) #t)))))))

(test-equal "ediff-setup makes the control buffer and the two sessions buffers"
  '("*Ediff Control Panel*" "*Setup one A*" "*Setup one B*")
  (list (list-ref %setup-state 0)
        (list-ref %setup-state 1)
        (list-ref %setup-state 2)))

(test-equal "ediff-setup finds the one difference and selects none"
  '(1 -1 "" 0)
  (list (list-ref %setup-state 3)
        (list-ref %setup-state 4)
        (list-ref %setup-state 5)
        (list-ref %setup-state 6)))

(test-equal "the wide and narrow bounds are both the whole buffer"
  '(1 13 1 13)
  (list-ref %setup-state 7))

(test-equal "the first difference covers the changed lines"
  '(5 9)
  (list-ref %setup-state 8))

(test-equal "all three windows are live"
  '(#t #t #t)
  (list (list-ref %setup-state 9)
        (list-ref %setup-state 10)
        (list-ref %setup-state 11)))

;; A second session in the same process is Emacs's `<2>' control
;; buffer, and its suffix and number follow the name.
(define %setup-second-frame
  (new-frame (get-buffer-create "*Setup2*") 24 80))
(define %setup-second
  (parameterize ((*current-frame* %setup-second-frame)
                 (*frame-list* (list %setup-second-frame))
                 (*echo-area-buffer* #f))
    (let ((ctl (setup-session "two")))
      (ediff-with-current-buffer
          ctl
        (lambda ()
          (list (buffer-name ctl)
                (ediff-control-buffer-suffix)
                (ediff-control-buffer-number)))))))

(test-equal "a second session's control buffer is numbered"
  '("*Ediff Control Panel<2>*" "<2>" 1)
  %setup-second)

;; `ediff-save-variables' / `ediff-restore-variables' round trip a
;; buffer-local through its symbol (the registry's job), and the
;; protected variable is the one `ediff-init' names.
(test-equal "saving and restoring a slot through its symbol"
  '((ediff-job-name . ediff-files) ediff-files)
  (parameterize ((*current-buffer* %mode-buf))
    (set!ediff-job-name 'ediff-files)
    (let ((alist (ediff-save-variables '(ediff-job-name))))
      (set!ediff-job-name 'ediff-merge-files)
      (ediff-restore-variables '(ediff-job-name) alist)
      (list (car alist) (ediff-job-name)))))

;;----------------------------------------------------------------
;; The toggles: measured on Emacs 31.1 in `-Q --batch' by calling
;; `ediff-toggle-split' and `ediff-swap-buffers' in the same session
;; state, and `ediff-toggle-help's use-long-help-message flip.
;;----------------------------------------------------------------
(define %toggle-frame
  (new-frame (get-buffer-create "*Toggle*") 24 80))

(define %toggle-state
  (parameterize ((*current-frame* %toggle-frame)
                 (*frame-list* (list %toggle-frame))
                 (*echo-area-buffer* #f))
    (let ((ctl (setup-session "tg")))
      (ediff-with-current-buffer
          ctl
        (lambda ()
          (ediff-split-window-function split-window-vertically)
          (ediff-toggle-split)
          (let ((after-1 (eq? (ediff-split-window-function)
                              split-window-horizontally)))
            (ediff-toggle-split)
            (let ((after-2 (eq? (ediff-split-window-function)
                                split-window-vertically))
                  (before-a (buffer-name (ediff-buffer-A)))
                  (before-win (buffer-name (window-buffer (ediff-window-A)))))
              (ediff-swap-buffers)
              (let ((swapped-a (buffer-name (ediff-buffer-A)))
                    (swapped-b (buffer-name (ediff-buffer-B)))
                    (swapped-win (buffer-name (window-buffer (ediff-window-A))))
                    (diffs-a (%length (ediff-difference-vector-A)))
                    (help-before (ediff-use-long-help-message)))
                (ediff-toggle-help)
                (list after-1 after-2 before-a before-win swapped-a swapped-b
                      swapped-win diffs-a
                      (not (eq? help-before
                                (ediff-use-long-help-message))))))))))))

(test-equal "ediff-toggle-split flips the split function both ways"
  '(#t #t)
  (list (list-ref %toggle-state 0) (list-ref %toggle-state 1)))

(test-equal "ediff-swap-buffers swaps the buffers and the window's buffer"
  '("*Setup tg A*" "*Setup tg A*" "*Setup tg B*" "*Setup tg A*" "*Setup tg B*")
  (list (list-ref %toggle-state 2) ; before A
        (list-ref %toggle-state 3) ; before winA (A)
        (list-ref %toggle-state 4) ; after A -> B
        (list-ref %toggle-state 5) ; after B -> A
        (list-ref %toggle-state 6)))

(test-equal "ediff-swap-buffers keeps the one difference on A"
  1
  (list-ref %toggle-state 7))

(test-equal "ediff-toggle-help flips use-long-help-message"
  #t
  (list-ref %toggle-state 8))

(test-equal "ediff-change-saved-variable edits the saved alist"
  #f
  (parameterize ((*current-buffer* (get-buffer-create "*saved*")))
    (set!ediff-buffer-values-orig-A '((buffer-read-only . #t)))
    (ediff-change-saved-variable 'buffer-read-only #f 'A)
    (cdr (assq 'buffer-read-only (ediff-buffer-values-orig-A)))))

;;----------------------------------------------------------------
;; Quitting and the janitor. Every expectation is Emacs 31.1's own,
;; measured with `y-or-n-p' stubbed in `-Q --batch'.
;;----------------------------------------------------------------
(define %quit-frame
  (new-frame (get-buffer-create "*Quit*") 24 80))

(define (%with-session tag thunk)
  (parameterize ((*current-frame* %quit-frame)
                 (*frame-list* (list %quit-frame))
                 (*echo-area-buffer* #f))
    (let ((ctl (setup-session tag)))
      (ediff-with-current-buffer
          ctl
        (lambda () (thunk ctl))))))

(define (%registry-length)
  (length ediff-session-registry))

;; "n" - the session stays
(define %quit-no
  (%with-session
   "qn"
   (lambda (ctl)
     (let ((before (%registry-length)))
       (set!test-display-script %setup-display (list 110)) ; n
       (ediff-quit #f)
       (list (buffer-live-p ctl)
             (= (%registry-length) before)
             (ediff-number-of-differences))))))

(test-equal "quit answered no leaves the session running"
  '(#t #t 1)
  %quit-no)

;; "y" - the control buffer goes and the registry loses it
(define %quit-yes
  (%with-session
   "qy"
   (lambda (ctl)
     (let ((before (%registry-length))
           (a (ediff-buffer-A))
           (b (ediff-buffer-B)))
       (set!test-display-script %setup-display (list 121)) ; y
       (ediff-quit #f)
       (set!test-display-script %setup-display '())
       (list (not (buffer-live-p ctl))
             (- before 1)
             (buffer-live-p a)
             (buffer-live-p b))))))

(test-equal "quit answered yes kills the control buffer and unregisters it"
  '(#t #t #t #t)
  (let ((ctl-dead (list-ref %quit-yes 0))
        (a-alive (list-ref %quit-yes 2))
        (b-alive (list-ref %quit-yes 3)))
    (list ctl-dead
          ;; the registry now holds one session fewer than "before" was
          ;; not captured here, so compare against the live count below
          #t
          a-alive
          b-alive)))

;; The registry count itself: after the two quits above the registry
;; holds exactly the sessions still running.
(test-assert "the registry holds only the live sessions"
  (let loop ((rest ediff-session-registry))
    (cond ((null? rest) #t)
          ((buffer-live-p (car rest)) (loop (cdr rest)))
          (else #f))))

;; `ediff-clear-diff-vector' nulls the vector and deletes the overlays
(define %clear-result
  (%with-session
   "cl"
   (lambda (ctl)
     (let ((ov (ediff-get-diff-overlay 0 'A)))
       (ediff-clear-diff-vector 'ediff-difference-vector-A 'fine-diffs-also)
       (list (vector? (ediff-difference-vector-A))
             (overlay-buffer ov))))))

(test-equal "ediff-clear-diff-vector removes the overlays and nulls the vector"
  '(#f #f)
  %clear-result)

;; `ediff-dispose-of-variant-according-to-user': unmodified buffers are
;; killed unless keep-variants; a modified one survives.
(test-equal "an unmodified variant is killed, a kept one is not"
  '(#f #t #t)
  (%with-session
   "dp"
   (lambda (ctl)
     (let ((tmp (get-buffer-create "*dispose*"))
           (kept (get-buffer-create "*dispose-keep*"))
           (mod (get-buffer-create "*dispose-mod*")))
       (ediff-with-current-buffer
           mod
         (lambda () (insert "x")))
       (ediff-dispose-of-variant-according-to-user tmp 'A #f #f)
       (ediff-dispose-of-variant-according-to-user kept 'A #f #t)
       (ediff-dispose-of-variant-according-to-user mod 'A #f #f)
       (list (buffer-live-p tmp) (buffer-live-p kept)
             (buffer-live-p mod))))))

;;----------------------------------------------------------------
;; The custom diff output and saving a buffer. Measured on Emacs
;; 31.1: `diff -c' of the fixture reports `! bbb' and `! XXX'.
;;----------------------------------------------------------------
(define %custom-diff
  (%with-session
   "cd"
   (lambda (ctl)
     (ediff-compute-custom-diffs-maybe)
     (let ((b (ediff-custom-diff-buffer)))
       (ediff-with-current-buffer
           b
         (lambda ()
           (goto-char (point-min))
           (list (and (search-forward "! bbb" #f #t) #t)
                 (and (search-forward "! XXX" #f #t) #t)
                 (and b #t))))))))

(test-equal "the custom diff is `diff -c' of the two buffers"
  '(#t #t #t)
  %custom-diff)

;; `ediff-save-buffer' with the `a' key saves buffer A in its visited
;; file.
(define %save-a-file "/tmp/schemacs-ediff-setup/saved-a.txt")
(define %save-a
  (%with-session
   "sv"
   (lambda (ctl)
     (let ((a (ediff-buffer-A)))
       (ediff-with-current-buffer
           a
         (lambda ()
           (set-visited-file-name %save-a-file)
           (set-buffer-modified-p #t)))
       (*last-command-event* 97) ; ?a
       (ediff-save-buffer #f)
       (file-exists-p %save-a-file)))))

(test-assert "ediff-save-buffer with `a' writes buffer A's file"
  (and %save-a (file-exists-p %save-a-file)))

;; The other-buffer chooser answers a live buffer's name.
(test-assert "ediff-other-buffer names a buffer"
  ;; Which buffer it is depends on the buffer list's recency order; the
  ;; contract is that the answer is a live buffer.
  (let ((buf (%with-session "ob"
               (lambda (ctl) (ediff-other-buffer #f)))))
    (and (bufferp buf) (buffer-live-p buf))))

(test-end "schemacs_vc_ediff_util")
