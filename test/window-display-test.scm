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
       window-parameter delete-frame)
 (only (schemacs window)
       display-buffer display-buffer-same-window display-buffer-reuse-window
       display-buffer-pop-up-window display-buffer-use-some-window
       display-buffer-below-selected display-buffer-in-side-window
       *window-combination-resize*
       same-window-p same-window-buffer-names same-window-regexps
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

;;--------------------------------------------------------------------
;; The fallback action list (`display-buffer-fallback-action',
;; `window.el:8138') in the C's order: `display-buffer--maybe-same-window',
;; `display-buffer-reuse-window',
;; `display-buffer--maybe-pop-up-frame-or-window' (the split),
;; `display-buffer-in-previous-window', `display-buffer-use-some-window',
;; `display-buffer-pop-up-frame'.
;;
;; **The split comes before "some other window".** That is what makes a
;; buffer displayed with a nil ACTION open beside what is on screen
;; rather than replace another window - measured on Emacs 31.1 in batch:
;; an 80-column, 23-row window becomes two windows of 11 rows each, and a
;; 200-column window splits into 99 and 100 columns side by side.
;;--------------------------------------------------------------------

(test-begin "schemacs_window_display_fallback")

;; One window and a nil ACTION: the frame splits below, and the buffer
;; that was showing stays in the selected window.
(test-equal
 '(#t #t #t #t)
 (let ((frame (fresh-frame "dbf1-frame"))
       (buffer (get-buffer-create "dbf1-new"))
       (current (get-buffer-create "dbf1-cur")))
   (in-frame
    frame
    (lambda ()
      (set-window-buffer! (selected-window) current)
      (let* ((selected (selected-window))
             (shown (display-buffer buffer #f)))
        (list (= 2 (length (window-list)))
              (eq? buffer (window-buffer shown))
              (eq? current (window-buffer selected))
              (and (= (window-pixel-left selected)
                      (window-pixel-left shown))
                   (< (window-pixel-top selected)
                      (window-pixel-top shown)))))))))

;; A wide frame (200 columns - landscape by the terminal rule
;; `(> width (* 2 height))') splits side by side instead.
(test-equal
 '(#t #t #t #t)
 (let ((frame (new-frame (get-buffer-create "dbf2-cur") 24 200))
       (buffer (get-buffer-create "dbf2-new")))
   (in-frame
    frame
    (lambda ()
      (let* ((selected (selected-window))
             (shown (display-buffer buffer #f)))
        (list (= 2 (length (window-list)))
              (eq? buffer (window-buffer shown))
              (= (window-pixel-top selected) (window-pixel-top shown))
              (< (window-pixel-left selected) (window-pixel-left shown))))))))

;; `same-window-p' reads the two lists.
(test-equal
 '(#t #t #f #f)
 (parameterize ((same-window-buffer-names '("dbf3-name"))
                (same-window-regexps '("\\`dbf3-")))
   (list (same-window-p "dbf3-name")
         (same-window-p "dbf3-other")
         (same-window-p "no-match")
         (same-window-p 5))))

;; ...and a name matching one is shown in the selected window by the
;; fallback's first step, with no split.
(parameterize ((same-window-buffer-names '("dbf4-name")))
  (test-equal
   '(#t #t)
   (let ((frame (fresh-frame "dbf4-frame"))
         (name "dbf4-name"))
     (in-frame
      frame
      (lambda ()
        (set-window-buffer! (selected-window) (get-buffer-create "dbf4-cur"))
        (let ((window (display-buffer (get-buffer-create name) #f)))
          (list (= 1 (length (window-list)))
                (eq? (get-buffer-create name) (window-buffer window)))))))))

;; The old first-argument form - a non-list ACTION meaning "not the
;; selected window" - still splits when there is nowhere else.
(test-equal
 '(#t #t)
 (let ((frame (fresh-frame "dbf5-frame"))
       (buffer (get-buffer-create "dbf5-new")))
   (in-frame
    frame
    (lambda ()
      (set-window-buffer! (selected-window) (get-buffer-create "dbf5-cur"))
      (let ((window (display-buffer
                     buffer (list #f (cons 'inhibit-same-window #t)))))
        (list (= 2 (length (window-list)))
              (eq? buffer (window-buffer window))))))))

(test-end "schemacs_window_display_fallback")

;;----------------------------------------------------------------------
;; Side windows - `window.el:646-1310'.  The frame-wide bottom band is
;; what transient's menu is: `display-buffer-in-side-window' with
;; `(side . bottom)' splits the frame's MAIN window, not the selected
;; one, so a frame divided left and right gets one window across its
;; whole bottom.  With the window the menu was displayed in only the
;; bottom of one column, and empty.
(test-begin "schemacs_window_display_side")
(let* ((frame (new-frame (get-buffer-create "side-main") 34 120))
       (menu (get-buffer-create "*side-menu*"))
       (action (list 'display-buffer-in-side-window
                     (cons 'side 'bottom)
                     (cons 'dedicated #t)
                     (cons 'inhibit-same-window #t))))
  (in-frame
   frame
   (lambda ()
     (split-window #f #f 'right)
     (let ((w (display-buffer menu action)))
       (test-equal "a bottom side window spans the frame's whole width"
         (list 'bottom 0 0 (window-pixel-width (frame-root-window frame)))
         (list (window-parameter w 'window-side)
               (window-parameter w 'window-slot)
               (window-pixel-left w)
               (window-pixel-width w)))
       (test-equal "and shows the buffer it was asked to"
         menu (window-buffer w))
       (test-equal "a matching slot reuses the side window"
         #t
         (eq? w (display-buffer (get-buffer-create "*side-menu-2*")
                                action)))
       (test-assert "a side window cannot be split unless told to"
         (guard (e (else #t))
           (split-window w #f 'below)
           #f))
       ;; Splitting the frame's ROOT with a side window present splits
       ;; the main window instead (Bug#73627); the side window survives.
       (test-equal "splitting the root with a side window spares the side"
         'bottom
         (begin
           (split-window (frame-root-window frame) #f 'below)
           (window-parameter w 'window-side)))
       ;; Emacs's own answer to splitting a LIVE side window with
       ;; `window-combination-resize' bound to `side' is the side-config
       ;; error from the `window--check` at the split's end
       ;; (`window.el:5977'): "Window ... has same side bottom as window
       ;; ... but no common parent" - the two windows end up siblings of
       ;; the main window rather than children of a side root. Measured
       ;; on Emacs 31.1 in batch.
       (test-assert "splitting a side window into siblings signals"
         (guard (e (else #t))
           (parameterize ((*window-combination-resize* 'side))
             (split-window w #f 'below))
           #f))))))
(test-end "schemacs_window_display_side")
