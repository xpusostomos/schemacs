(import
 (scheme base)
 (scheme write)
 (only (oop goops) make)
 (only (srfi 64) test-assert test-eq test-equal test-eqv test-begin test-end)
 (only (guile) setvbuf)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame)
       *current-frame* *current-buffer* *frame-list* *default-frame-alist*
       new-frame frame-selected-window frame-root-window
       frame-text-width frame-text-height frame-native-width frame-native-height
       frame-position set-frame-position frame-edges frame-parent
       display-monitor-attributes-list frame-monitor-attributes
       frame-width frame-height frame-char-width frame-char-height
       modify-frame-parameters frame-parameter set-frame-parameter
       window-body-height window-width window-height
       window-live-p)
 (only (schemacs buffer) allocate-buffer)
 (only (schemacs editfns) insert)
 (only (schemacs xdisp) fit-frame-to-buffer fit-window-to-buffer
       *fit-frame-to-buffer*))

;; Regression tests for the frame geometry `fit-frame-to-buffer`
;; (`window.el:10089`) stands on: `frame.c`'s text and native sizes, the
;; position, the edges and the monitors, and the `modify-frame-parameters`
;; entries that apply a fitted size.
;;
;; The test display's cell is 1x1, so pixels, characters and columns are
;; the same numbers - the units `frame.c` answers on a text terminal
;; (measured: `emacs -nw -Q` in an 80x24 pty answers `(frame-pixel-width)
;; 80`, `(frame-text-height) 23` with its menu bar row).
;;
;; **A departure the numbers show**: `frame-text-width`/`-height` here
;; are the drawing area's size, which is the C's *native* size - the
;; tree draws the scroll bars and fringes inside the window boxes and
;; keeps nothing outside, so there is no separate text area to subtract.
;; `fit-frame-to-buffer`'s conversions cancel either way and the fitted
;; frame is Emacs's; only the reported number differs.

(setvbuf (current-output-port) 'none)

(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

;; A fresh display (80x24) and a frame filling it, with everything the
;; frame functions read pinned to them.
(define (with-frame thunk)
  (let* ((display (make <test-display>))
         (editor (allocate-buffer)))
    (current-display display)
    (let ((frame (new-frame editor 24 80)))
      (parameterize ((*current-frame* frame) (*current-buffer* editor)
                     (*frame-list* (list frame)))
        (thunk frame editor)))))

(test-begin "schemacs_editor_frame_geometry")

(with-frame
 (lambda (frame editor)
   ;; The sizes. `text' is the drawing area (the departure above).
   (test-eqv 80 (frame-text-width frame))
   (test-eqv 24 (frame-text-height frame))
   (test-eqv 80 (frame-native-width frame))
   (test-eqv 24 (frame-native-height frame))
   ;; The position starts at the origin and the edges are the frame's
   ;; rectangle, as measured on Emacs (`(frame-edges)` → `(0 0 80 24)`
   ;; in a batch frame).
   (test-equal '(0 . 0) (frame-position frame))
   (test-equal '(0 0 80 24) (frame-edges frame))
   (test-equal '(0 0 80 24) (frame-edges frame 'outer-edges))
   (test-equal '(0 0 80 24) (frame-edges frame 'inner-edges))
   ;; No child frames here, so every frame's parent is nil.
   (test-eq #f (frame-parent frame))
   ;; A position moves the rectangle. The C stores the numbers it asked
   ;; for (`f->left_pos`), and so does this.
   (test-eq #t (set-frame-position frame 5 7))
   (test-equal '(5 . 7) (frame-position frame))
   (test-equal '(5 7 85 31) (frame-edges frame))
   (test-equal 5 (frame-parameter frame 'left))
   ;; A `(- N)` coordinate is an offset from the right or bottom edge.
   (set-frame-parameter frame 'left '(- 10))
   (test-equal -10 (car (frame-position frame)))
   (set-frame-parameter frame 'left 0)
   (set-frame-parameter frame 'top 0)
   ;; The inner edges start below the tab bar, one row.
   (set-frame-parameter frame 'tab-bar-lines 1)
   (test-equal '(0 1 80 24) (frame-edges frame 'inner-edges))
   (test-equal 1 (frame-char-height frame))))

(test-end "schemacs_editor_frame_geometry")

(test-begin "schemacs_editor_frame_monitors")

(with-frame
 (lambda (frame editor)
   ;; One synthetic monitor whose geometry and workarea are the screen
   ;; in canonical units - Emacs's tty backend answer, measured:
   ;; `display-monitor-attributes-list` in an 80x24 batch frame is
   ;; `((geometry 0 0 80 24) (workarea 0 0 80 24) (mm-size nil nil) ...)`.
   (test-equal 1 (length (display-monitor-attributes-list frame)))
   (let ((attributes (frame-monitor-attributes frame)))
     (test-equal '(0 0 80 24) (cdr (assq 'geometry attributes)))
     (test-equal '(0 0 80 24) (cdr (assq 'workarea attributes)))
     ;; The frame is on this monitor, which is what
     ;; `frame-monitor-attributes` looks for.
     (test-equal (list frame) (cdr (assq 'frames attributes))))
   (test-equal 1 (length (display-monitor-attributes-list)))))

(test-end "schemacs_editor_frame_monitors")

(test-begin "schemacs_editor_frame_modify")

(with-frame
 (lambda (frame editor)
   ;; An integer width and height are character counts
   ;; (`gui_set_frame_parameters_1`, `frame.c:5391`), applied through
   ;; `adjust_frame_size`.
   (modify-frame-parameters frame '((width . 40) (height . 10)))
   (test-eqv 40 (frame-width frame))
   (test-eqv 10 (frame-height frame))
   ;; `(text-pixels . N)` is pixels; the other axis keeps its size.
   (modify-frame-parameters frame '((width . (text-pixels . 30))))
   (test-eqv 30 (frame-width frame))
   (test-eqv 10 (frame-height frame))
   (modify-frame-parameters frame '((height . (text-pixels . 5))))
   (test-eqv 5 (frame-height frame))
   ;; `left` and `top` are stored and answered, as Emacs's
   ;; `frame-parameters` reports them (measured under Xvfb:
   ;; `(modify-frame-parameters nil '((left . 40) (top . 30)))` then
   ;; `(assq 'left (frame-parameters))` is `(left . 40)`).
   (modify-frame-parameters frame '((left . 3) (top . 4)))
   (test-equal '(3 . 4) (frame-position frame))
   (test-equal 3 (frame-parameter frame 'left))))

(test-end "schemacs_editor_frame_modify")

(test-begin "schemacs_editor_frame_fit")

;; Fit a frame to a three-line buffer. The frame is 80x24; the root
;; window's body is 80 by 22 (the mode line and the mini window take
;; two rows); `window-text-pixel-size' of the buffer is `(3 . 3)'.
;;
;; The arithmetic is Emacs's: the height asked for is the body's 3 plus
;; `text-minus-body-height' (24 - 22 = 2), so the frame becomes 5 rows
;; tall and its body 3; the width is the longest line's 3 (the safe
;; minimum is 2, so the line wins) and `text-minus-body-width' is 0,
;; so the frame becomes 3 columns.
(with-frame
 (lambda (frame editor)
   (insert "aaa\nbbb\nccc\n")
   (fit-frame-to-buffer frame)
   (test-eqv 3 (frame-width frame))
   (test-eqv 5 (frame-height frame))
   (test-eqv 3 (window-body-height (frame-root-window frame)))
   (test-eqv 3 (window-width (frame-root-window frame)))))

;; ...and the option makes `fit-window-to-buffer' fit its frame instead
;; of a window, when the window is the frame's root window.
(with-frame
 (lambda (frame editor)
   (insert "aaa\nbbb\nccc\n")
   (parameterize ((*fit-frame-to-buffer* #t))
     (fit-window-to-buffer))
   (test-eqv 3 (frame-width frame))
   (test-eqv 5 (frame-height frame))))

;; With the option off, a root window is left alone (Emacs's `when
;; fit-frame-to-buffer` guard).
(with-frame
 (lambda (frame editor)
   (insert "aaa\nbbb\nccc\n")
   (test-eq #f (fit-window-to-buffer))
   (test-eqv 80 (frame-width frame))
   (test-eqv 24 (frame-height frame))))

(test-end "schemacs_editor_frame_fit")
