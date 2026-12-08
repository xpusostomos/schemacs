;; The `display-buffer' action protocol (`window.el`) - the action
;; functions magit-mode's display functions call, and the dispatch that
;; finds them.
;;
;; The window shapes are this tree's own: `<test-display>` is 80x24
;; cells, `new-frame` gives a frame with one window, and the split
;; decisions come from the real thresholds (80 high / 150 wide), so a
;; 24-row frame splits vertically by the "only window" rule rather than
;; by `split-height-threshold`.

(import
 (scheme base)
 (scheme write)
 (only (oop goops) make)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) setvbuf)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame)
       *current-frame* *default-frame-alist*
       new-frame frame-selected-window frame-root-window
       set-window-buffer! select-window selected-window selected-frame
       window-buffer window-list window-pixel-top window-pixel-left
       window-pixel-width window-pixel-height window-width window-height
       delete-frame)
 (only (schemacs window)
       display-buffer display-buffer-same-window display-buffer-reuse-window
       display-buffer-pop-up-window display-buffer-use-some-window
       display-buffer-below-selected
       register-display-buffer-action!
       get-lru-window get-mru-window get-largest-window
       delete-other-windows-vertically
       split-window split-window-below split-window-right delete-window)
 (only (schemacs buffer) get-buffer-create buffer-name)
 (only (schemacs editfns) buffer-string))

(setvbuf (current-output-port) 'none)

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define (fresh-frame name)
  (new-frame (get-buffer-create name) 24 80))

(define (in-frame frame thunk)
  (parameterize ((*current-frame* frame))
    (thunk)))

(test-begin "schemacs_window_display_actions")

;; display-buffer-same-window uses the selected window, and refuses it
;; when the action alist says `inhibit-same-window'.
(let ((frame (fresh-frame "dbs-frame"))
      (buffer (get-buffer-create "dbs-buffer")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbs-cur"))
     (test-equal (selected-window)
                 (display-buffer-same-window buffer '()))
     (test-equal buffer (window-buffer (selected-window)))
     (test-equal #f (display-buffer-same-window
                     buffer '((inhibit-same-window . t))))))
  )

;; display-buffer-pop-up-window makes a new window on the frame and shows
;; the buffer there.  With one 24-row window both thresholds are too high
;; for a normal split, so the "only usable window" rule splits it
;; vertically anyway.
(let ((frame (fresh-frame "dbp-frame"))
      (buffer (get-buffer-create "dbp-buffer")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbp-cur"))
     (let ((window (display-buffer-pop-up-window buffer '())))
       (test-assert (if window #t #f))
       (test-equal 2 (length (window-list frame #f)))
       (test-equal buffer (window-buffer window))
       ;; the new window is below the selected one
       (test-assert (> (window-pixel-top window)
                       (window-pixel-top (selected-window)))))))
  )

;; display-buffer-reuse-window finds a window already showing the buffer.
(let ((frame (fresh-frame "dbr-frame"))
      (buffer (get-buffer-create "dbr-buffer")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbr-cur"))
     (let* ((window (display-buffer-pop-up-window buffer '()))
            (again (display-buffer-reuse-window buffer '())))
       (test-equal window again)
       (test-equal buffer (window-buffer again)))))
  )

;; display-buffer-use-some-window puts the buffer in an existing window.
(let ((frame (fresh-frame "dbu-frame"))
      (buffer (get-buffer-create "dbu-buffer")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbu-cur"))
     ;; make a second window, then show the buffer in some window
     (let* ((other (split-window (selected-window) #f))
            (window (display-buffer-use-some-window buffer '())))
       (test-assert (if window #t #f))
       (test-equal buffer (window-buffer window))
       (test-equal 2 (length (window-list frame #f))))))
  )

;; display-buffer-below-selected prefers a window below the selected one,
;; splitting when there is none.
(let ((frame (fresh-frame "dbbs-frame"))
      (buffer (get-buffer-create "dbbs-buffer")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbbs-cur"))
     (let ((window (display-buffer-below-selected buffer '())))
       (test-assert (if window #t #f))
       (test-equal buffer (window-buffer window))
       (test-assert (> (window-pixel-top window)
                       (window-pixel-top (selected-window)))))))
  )

;; display-buffer resolves an action list's function by symbol through
;; the registry, calls it with (BUFFER ALIST), and falls back to its
;; policy when the function answers nil.
(let ((frame (fresh-frame "dbf-frame"))
      (buffer (get-buffer-create "dbf-buffer"))
      (seen #f))
  (register-display-buffer-action!
   'test-recording-action
   (lambda (b alist)
     (set! seen (list b alist))
     #f))                          ; no window: the fallback must run
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbf-cur"))
     (let ((window (display-buffer
                    buffer (list 'test-recording-action (cons 'category 'test)))))
       (test-equal buffer (car seen))
       (test-equal 'test (cdr (assq 'category (cadr seen))))
       (test-assert (if window #t #f))
       (test-equal buffer (window-buffer window)))))
  )

;; a procedure in an action list is used as it stands, and its answer is
;; display-buffer's answer.
(let ((frame (fresh-frame "dbp2-frame"))
      (buffer (get-buffer-create "dbp2-buffer")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbp2-cur"))
     (test-equal (selected-window)
                 (display-buffer
                  buffer (list (lambda (b alist)
                                 (display-buffer-same-window b alist)))))))
  )

;; A bare procedure as ACTION is this tree's spelling of "one action
;; function" (dired's use of `display-buffer-below-selected`).
(let ((frame (fresh-frame "dbp3-frame"))
      (buffer (get-buffer-create "dbp3-buffer")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbp3-cur"))
     (let ((window (display-buffer buffer display-buffer-below-selected)))
       (test-assert (if window #t #f))
       (test-equal buffer (window-buffer window)))))
  )

;; get-largest-window answers the window with the largest pixel area.
(let ((frame (fresh-frame "dbg-frame")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbg-a"))
     (split-window (selected-window) 6)
     ;; `split-window' may select the new (smaller) window; the largest
     ;; is the other one, whichever that is.
     (test-assert (> (window-pixel-height (get-largest-window))
                     (window-pixel-height (selected-window)))))))

;; get-lru-window answers the least recently used window, and does not
;; answer the selected one when `not-selected' says so.
(let ((frame (fresh-frame "dbl-frame")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbl-a"))
     (let* ((one (selected-window))
            (two (split-window one #f)))
       ;; use ONE, then TWO, so ONE is least recently used
       (select-window one)
       (select-window two)
       (test-equal one (get-lru-window))
       ;; MRU is the most recently selected, which is the selected one
       (test-equal two (get-mru-window)))))
  )

;; delete-other-windows-vertically deletes the windows in the same
;; column as WINDOW, keeping the other columns.
(let ((frame (fresh-frame "dbd-frame")))
  (in-frame
   frame
   (lambda ()
     (set-window-buffer! (selected-window) (get-buffer-create "dbd-a"))
     ;; C-x 3: two side-by-side columns
     (let* ((right (split-window-right #f (selected-window)))
            ;; then split the right column below
            (below (split-window-below #f right)))
       (test-equal 3 (length (window-list frame #f)))
       (delete-other-windows-vertically below)
       (test-equal 2 (length (window-list frame #f))))))
  )

(test-end "schemacs_window_display_actions")
