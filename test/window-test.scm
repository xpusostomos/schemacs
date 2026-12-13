(import
 (scheme base)
 (scheme write)
 (only (oop goops) make)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) setvbuf)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame)
       *current-frame* *current-buffer* *default-frame-alist*
       new-frame new-frame-on frame-selected-window
       frame-change-stamp frame-window-change change-frame-size
       frame-root-window
       window-pixel-width window-pixel-height
       set-window-pixel-width!
       set-window-buffer! select-window select-frame
       selected-frame selected-window
       window-buffer window-parent window-combination-axis window-combined-p
       window-width window-left window-height window-list
       window-body-width set-window-margins window-margins
       window-normal-size frame-minibuffer-window grow-mini-window
       delete-frame
       resize-frame-windows!)
 (only (schemacs window)
       split-window split-window-below delete-window delete-other-windows
       quit-window
       get-buffer-window-list
       adjust-window-trailing-edge
       current-window-configuration set-window-configuration
       *window-configuration-change-hook*
       run-window-change-functions
       set-window-buffer-start-and-point)
 (only (schemacs frame) window-point window-start
       set-window-start set-window-force-start?! window-force-start?
       window-live-p window-old-buffer)
 (only (schemacs editfns) insert)
 (only (schemacs marker) make-marker set-marker)
 (only (schemacs buffer) get-buffer-create buffer-list buffer-name
       record-buffer! set-buffer-local-value!))

;; Regression tests for `run_window_change_functions` (`window.c:4111`) -
;; the mechanism that decides when `window-configuration-change-hook`
;; runs, and so when `tab-bar-history-mode` records a change.
;;
;; **Every expectation here is Emacs 31.1's**, measured in an `emacs -nw`
;; pty by counting the hook's calls after a `redisplay`:
;;
;;   split                            1
;;   no-op set-window-configuration   0
;;   real set-window-configuration    1
;;   select-window (same window)      0
;;   set-window-buffer (different)    1
;;   set-window-buffer (same buffer)  0
;;
;; The zero for a no-op restore is the interesting one: `FRAME_WINDOW_CHANGE`
;; is set by the restore, but the hook is gated on a window really having
;; changed buffer or size or been deleted, which a restore of the layout
;; the frame already has does not do.

(setvbuf (current-output-port) 'none)

(define *test-display* (make <test-display>))
(current-display *test-display*)

(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define hook-calls 0)

(define (count-hook-call . _)
  (set! hook-calls (+ hook-calls 1)))

(define (fresh-frame)
  (new-frame (get-buffer-create "window-tests") 24 80))

;; Run THUNK as one command would, with a hook that counts, and answer how
;; many times the hook ran. `run-window-change-functions` is what the
;; redisplay calls, in the place `redisplay_internal` calls it.
(define (hook-calls-after thunk)
  (set! hook-calls 0)
  (parameterize ((*window-configuration-change-hook*
                  (cons count-hook-call (*window-configuration-change-hook*))))
    (thunk)
    (run-window-change-functions))
  hook-calls)

(test-begin "schemacs_editor_window")


;; A split is a window change.
(test-equal 1
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (hook-calls-after (lambda ()
                          (split-window (frame-selected-window frame) -12 #f))))))

;; **And restoring the layout the frame already has is not.** The C's
;; `Fset_window_configuration` sets `FRAME_WINDOW_CHANGE` unconditionally
;; (`window.c:3715`) and the hook still does not run, because no window
;; changed buffer or size and none was deleted.
;;
;; The prime first is what a frame has by the time a user is typing: its
;; windows were recorded when they were made (`set_window_buffer` sets the
;; flag and a frame's first redisplay records them). A frame that has
;; never been recorded counts every window as new - in Emacs too.
(test-equal 0
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (run-window-change-functions)
      (hook-calls-after
       (lambda ()
         (set-window-configuration (current-window-configuration)))))))

;; A restore that really changes the layout is one.
(test-equal 1
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (split-window (frame-selected-window frame) -12 #f)
      (run-window-change-functions)
      (let ((cfg (current-window-configuration)))
        (delete-other-windows (frame-selected-window frame))
        (run-window-change-functions)
        (hook-calls-after (lambda () (set-window-configuration cfg)))))))

;; Deleting a window is a change even though nothing changed buffer or
;; size: the frame simply has fewer windows than it did.
(test-equal 1
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (split-window (frame-selected-window frame) -12 #f)
      (run-window-change-functions)
      (hook-calls-after
       (lambda () (delete-window (frame-selected-window frame)))))))

;; Selecting the window that is already selected is not a change.
(test-equal 0
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (hook-calls-after
       (lambda () (select-window (frame-selected-window frame)))))))

;; A window showing a different buffer is a "buffer change", which the C
;; counts as a size change as well (`window.c:4186`'s comment: "A buffer
;; change implies a size change because either this window didn't show the
;; buffer before or this window didn't show the buffer the last time").
(test-equal 1
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (hook-calls-after
       (lambda ()
         (set-window-buffer! (frame-selected-window frame)
                             (get-buffer-create "window-tests-other")))))))

;; ... and setting the buffer it already shows is not.
(test-equal 0
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (let ((window (frame-selected-window frame)))
        (set-window-buffer! window (get-buffer-create "window-tests-other"))
        (run-window-change-functions)
        (hook-calls-after
         (lambda ()
           (set-window-buffer! window (get-buffer-create "window-tests-other"))))))))

;; `window_change_record` is the C's `record_unwind_protect_void`
;; (`window.c:4122`), so the flag goes down even when a hook signals. That
;; is what keeps a failing hook from running on every redisplay for ever.
(test-equal #f
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (split-window (frame-selected-window frame) -12 #f)
      (guard (e (#t #f))
        (parameterize ((*window-configuration-change-hook*
                        (cons (lambda () (error "hook failed"))
                              (*window-configuration-change-hook*))))
          (run-window-change-functions)))
      (frame-window-change frame))))

;; The hook runs with FRAME selected, as `run_window_configuration_change_hook`
;; arranges (`window.c:3826`).
(test-equal #t
  (let ((frame (fresh-frame))
        (calls-on-frame #f))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (parameterize ((*window-configuration-change-hook*
                      (cons (lambda () (set! calls-on-frame (selected-frame)))
                            (*window-configuration-change-hook*))))
        (split-window (frame-selected-window frame) -12 #f)
        (run-window-change-functions))
      (eq? calls-on-frame frame))))

;; The stamp moves once per run that recorded something, the flag goes
;; down with it, and a run with nothing to do does neither.
(test-equal '(#t #f 1 1)
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (split-window (frame-selected-window frame) -12 #f)
      (let* ((before (frame-change-stamp frame))
             (flag-at-start (frame-window-change frame)))
        (run-window-change-functions)
        (let ((after-first (- (frame-change-stamp frame) before)))
          (run-window-change-functions)
          (list flag-at-start
                (frame-window-change frame)
                after-first
                (- (frame-change-stamp frame) before)))))))


;;----------------------------------------------------------------
;; A combination's axis is stored, not guessed
;;----------------------------------------------------------------
;; Emacs keeps it in `w->vchild' / `w->hchild' and `WINDOW_VERTICAL_COMBINATION_P`
;; reads that field. This tree inferred it from the children's
;; rectangles, which a combination down to *one* child cannot answer -
;; and a session that had one (a drag on the vertical line) then treated
;; it as horizontal and tried to resize a frame-wide window: "Failed
;; adjusting window". The axis is stored now, set by the split that makes
;; the combination.
(test-begin "schemacs_editor_window_combination_axis")

(let* ((frame (fresh-frame))
       (a (frame-selected-window frame))
       (b (split-window a #f 'below)))
  (test-equal "a split below makes a vertical combination"
              'vertical (window-combination-axis (window-parent a)))
  (test-equal "the upper window is in a vertical combination"
              #t (window-combined-p a))
  (test-equal "and not in a horizontal one"
              #f (window-combined-p a 'horizontal))
  (let* ((b2 (split-window b #f 'right))
         (parent (window-parent b)))
    (test-equal "a split on the right makes a horizontal combination"
                'horizontal (window-combination-axis parent))
    (test-equal "the outer combination is still vertical"
                'vertical (window-combination-axis (window-parent a)))
    ;; A horizontal drag on the lower pair changes the pair's widths and
    ;; leaves the frame-wide window alone.
    (let ((aw (window-width a))
          (w1 (window-width b))
          (w2 (window-width b2)))
      (adjust-window-trailing-edge b 1 #t #f)
      (test-equal "the pair's left window widened by one"
                  (+ w1 1) (window-width b))
      (test-equal "its sibling gave up one"
                  (- w2 1) (window-width b2))
      (test-equal "the window above the pair keeps the frame's width"
                  aw (window-width a)))))

(test-end "schemacs_editor_window_combination_axis")

;;----------------------------------------------------------------------
;; `get-buffer-window-list' (`window.el:2656')
;;----------------------------------------------------------------------
;; Emacs 31.1, measured in `emacs -Q --batch' on the same layout: the
;; answer keeps `window-list' order, `no-mini' and `t' add nothing when
;; the minibuffer is not showing the buffer, and a buffer shown nowhere
;; answers nil.
(test-begin "schemacs_editor_window_get_buffer_window_list")
(let* ((frame (fresh-frame))
       (b (get-buffer-create "gbl-probe"))
       (w1 (frame-selected-window frame)))
  (parameterize ((*current-frame* frame) (*current-buffer* #f))
    (set-window-buffer! w1 b)
    (test-equal "one window on the buffer"
                (list w1) (get-buffer-window-list b))
    (let ((w2 (split-window (frame-selected-window frame) -12 #f)))
      (set-window-buffer! w2 b)
      ;; Compared by identity, not `equal?': a window record holds its
      ;; frame and the frame holds its windows, so `equal?' would walk
      ;; the cycle (the menu-bar work's trap).
      (test-assert "both windows, in window-list order"
                   (let ((r (get-buffer-window-list b)))
                     (and (= (length r) 2)
                          (eq? (car r) w1) (eq? (cadr r) w2))))
      (test-assert "no-mini over all frames adds nothing"
                   (let ((r (get-buffer-window-list b 'no-mini #t)))
                     (and (= (length r) 2)
                          (eq? (car r) w1) (eq? (cadr r) w2)))))
  (test-equal "a buffer shown nowhere answers nil"
              '() (get-buffer-window-list (get-buffer-create "gbl-other")))))
(test-end "schemacs_editor_window_get_buffer_window_list")



(test-end "schemacs_editor_window")

;;------------------------------------------------------------------
;; A frame resize keeps the split's ratio
;;
;; GNU Emacs's `resize_frame_windows` (`window.c:5046`) hands the root
;; window the pixel difference and lets `window--resize-this-window`
;; distribute it by the children's stored normal sizes. A ratio walk
;; that recomputed each child's share from the cell heights it had at
;; that moment rounded on every step, so a 50:50 split drifted: Chris
;; saw 75:25 after a huge font then a tiny one. The engine keeps the
;; normals, so the ratio comes back when the frame does.
;;------------------------------------------------------------------
(test-begin "schemacs_window_resize_ratio")

(let* ((frame (fresh-frame))
       (upper (frame-selected-window frame))
       (lower (parameterize ((*current-frame* frame))
                (split-window upper #f #f))))
  (define (heights)
    (map window-height (window-list frame)))
  (let ((start (heights)))
    (test-equal "a fresh split is half and half"
      '(12 11) start)
    ;; A frame that shrinks the way a huge font's cell count does, then
    ;; grows back.
    (parameterize ((*current-frame* frame))
      (resize-frame-windows! frame 24 80 8 80))
    (test-equal "the split shrinks proportionally" '(4 3) (heights))
    (parameterize ((*current-frame* frame))
      (resize-frame-windows! frame 8 80 24 80))
    (test-equal "and growing back restores the split"
      start (heights))))

(test-end "schemacs_window_resize_ratio")

;;----------------------------------------------------------------------
;; `select-window` records the window's buffer, and NORECORD does not
;;
;; `Fselect_window`'s tail (`window.c:575-583`): selecting a window
;; makes its buffer the most recently used one unless NORECORD is
;; non-nil. Five commands here used to call `record_buffer` by hand to
;; stand in for it - and the mouse click, which calls `select-window`
;; directly, had none at all. Measured on Emacs 31.1 with
;; `(buffer-list)`.
;;----------------------------------------------------------------------
(test-begin "schemacs_window_select_record")
(let* ((frame (fresh-frame))
       (a (get-buffer-create "select-record-a"))
       (b (get-buffer-create "select-record-b")))
  (parameterize ((*current-frame* frame) (*current-buffer* #f))
    (set-window-buffer! (frame-selected-window frame) a)
    (split-window-below 8 (frame-selected-window frame))
    (let* ((windows (window-list frame))
           (wa (car windows))
           (wb (cadr windows)))
      (set-window-buffer! wb b)
      (record-buffer! a)
      (test-equal "the setup has A the most recent buffer"
        "select-record-a" (buffer-name (car (buffer-list))))
      (select-window wb 'norecord)
      (test-equal "NORECORD still selects B's window"
        b (window-buffer (selected-window)))
      (test-equal "NORECORD leaves the buffer order alone"
        "select-record-a" (buffer-name (car (buffer-list))))
      (select-window wb)
      (test-equal "selecting B records it as the most recent"
        "select-record-b" (buffer-name (car (buffer-list))))
      (record-buffer! a)
      (select-window wa)
      (test-equal "and selecting A records A"
        "select-record-a" (buffer-name (car (buffer-list)))))))

;; `do_switch_frame` ends with `Fselect_window (f->selected_window,
;; norecord)`, so a frame switch records the frame's buffer unless
;; NORECORD is given.
(let* ((fa (new-frame (get-buffer-create "frame-record-a") 24 80))
       (fb (new-frame (get-buffer-create "frame-record-b") 24 80)))
  (parameterize ((*current-frame* fa) (*current-buffer* #f))
    (record-buffer! (window-buffer (frame-selected-window fa)))
    (select-frame fb 'norecord)
    (test-equal "select-frame NORECORD leaves the buffer order alone"
      "frame-record-a" (buffer-name (car (buffer-list))))
    (select-frame fb)
    (test-equal "select-frame records the frame's buffer"
      "frame-record-b" (buffer-name (car (buffer-list))))))

;; **A split copies the orthogonal axis to the pixel.**
;; `Fsplit_window_internal`'s "Directly assign orthogonal coordinates and
;; sizes" (`window.c:5615`): after a vertical split both children have
;; OLD's exact `pixel_width`, and after a horizontal one both have OLD's
;; `pixel_height` - not the size their column or line count implies.
;;
;; **A frame's inner size is not always a whole number of columns.** A
;; 725-pixel-wide frame at 9-pixel columns is 80 columns and five pixels
;; over; a window made from the column count alone is 720. Measured on a
;; Gtk frame, that five-pixel disagreement was enough to break every
;; later *horizontal* resize: `window_resize_check` requires an
;; ortho-combination's children to match their parent, they did not, and
;; `resize_frame_windows`' "play safe" arm dropped the whole resize - the
;; frame got wider and its windows stayed put, leaving the right half of
;; the screen blank. Emacs never sees that tree, because it assigns the
;; pixels here.
;;
;; **Last in the file and deleted afterwards**: the extra frame's pending
;; window change would otherwise be counted by every
;; `run_window_change_functions` test above.
(test-equal '(725 725 900 900)
  (let* ((d (make <test-display> #:columns 80 #:rows 24
                  #:column-width 9 #:line-height 20))
         (frame (new-frame-on d (get-buffer-create "ortho") 24 80)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (let* ((root (frame-root-window frame))
             (wins (begin
                     (set-window-pixel-width! root 725)
                     (split-window root 10 #f)
                     (window-list frame))))
        (let ((split (map window-pixel-width wins)))
          (change-frame-size frame 100 20 #f #f)
          (let ((answer (append split (map window-pixel-width
                                           (window-list frame)))))
            (delete-frame frame)
            answer))))))
(test-end "schemacs_window_select_record")

;;--------------------------------------------------------------------
;; A proportional resize must not store its temporary working factors as
;; the children's normal sizes.
;;
;; `window--resize-child-windows' computes, per child, `size /
;; parent-total - old-normal' as a scratch value while it distributes
;; DELTA, and then clears it: "Reset new normal size fields so
;; `window-resize-apply' won't use them" (`window.el:3274'). The port's
;; loops bound `best-window' with a named `let', shadowing the variable
;; the reset tests, so the reset never ran and the scratch values were
;; applied as the real normal sizes - collapsing the shares to ~0.
;;
;; The minibuffer takes this path whenever the window above it cannot
;; give the prompt a row (it is already at its minimum), which is what a
;; split editor in a tall, narrow frame looks like. The next frame
;; resize then has no shares to distribute by, `window_resize_check'
;; fails, and the window tree stops filling the frame - the body windows
;; stay their old size with blank space below them.
;;
;; The numbers here are the shape of the report: after a prompt's grow
;; and shrink the shares were `(0.0 0.0 -5.5e-17)' and the next frame
;; grow could no longer tile the windows.
;;--------------------------------------------------------------------
(test-begin "schemacs_window_resize_normals")
(let* ((d (make <test-display> #:columns 80 #:rows 20
                #:column-width 9 #:line-height 20))
       (frame (new-frame-on d (get-buffer-create "normals") 20 80)))
  (parameterize ((*current-frame* frame) (*current-buffer* #f))
    ;; Three windows: 8 rows, 7 rows, and one at the four-row minimum,
    ;; so the minibuffer's growth cannot take its rows from the bottom
    ;; window alone and the proportional path runs.
    (split-window-below 8 (frame-selected-window frame))
    (let ((lower (cadr (window-list frame #f))))
      (select-window lower #f)
      (split-window-below 7 lower))
    (let* ((before (map (lambda (w) (window-normal-size w #f))
                        (window-list frame #f)))
           (mini (frame-minibuffer-window frame)))
      (grow-mini-window mini 2)
      (grow-mini-window mini -2)
      (test-equal "a prompt's grow and shrink keep the children's normal sizes"
        before
        (map (lambda (w) (window-normal-size w #f))
             (window-list frame #f)))
      (test-equal "and the windows still fill the root"
        (window-pixel-height (frame-root-window frame))
        (apply + (map window-pixel-height (window-list frame #f)))))
    (delete-frame frame)))
(test-end "schemacs_window_resize_normals")

;;----------------------------------------------------------------------
;; `set-window-buffer-start-and-point` takes "a number or marker"
;; (`window.el:4670`). `window-prev-buffers` entries carry markers, while
;; a `quit-restore` record carries INTEGER positions
;; (`display-buffer-record-window`, `window.el:4043`) - and calling
;; `marker-position` on the integer raised "Wrong type argument in
;; position 1 (expecting struct): 1" out of Magit's
;; `magit-commit-assert` -> `quit-restore-window`, so `c c` never opened
;; COMMIT_EDITMSG window.
(test-begin "schemacs_window_set_buffer_start_and_point")
(let* ((b1 (get-buffer-create "*wsbp-1*"))
       (b2 (get-buffer-create "*wsbp-2*"))
       (frame (new-frame b1 24 80))
       (w (frame-selected-window frame)))
  (parameterize ((*current-buffer* b1)) (insert "abcdef\nghijkl\n"))
  (parameterize ((*current-frame* frame) (*current-buffer* b2))
    (insert "abcdef\nghijkl\n")
    (test-equal "a quit-restore record's integer start and point are accepted"
      '(4 9)
      (begin
        (set-window-buffer-start-and-point w b2 4 9)
        (list (window-start w) (window-point w))))
    (test-equal "and so are the markers of a buffer-history entry"
      '(2 7)
      (let ((ms (make-marker)) (mp (make-marker)))
        (set-marker ms 2 b2)
        (set-marker mp 7 b2)
        (set-window-buffer-start-and-point w b1 ms mp)
        (list (window-start w) (window-point w))))))
(test-end "schemacs_window_set_buffer_start_and_point")

;; `set-window-start`'s NOFORCE (`window.c:1914'): non-nil leaves
;; `w->force_start` alone, nil sets it. Magit's buffer setup passes `t`,
;; and the port dropped the argument - every Magit refresh forced the
;; start.
(test-begin "schemacs_window_set_start_noforce")
(let* ((b (get-buffer-create "*wsnoforce*"))
       (frame (new-frame b 24 80))
       (w (frame-selected-window frame)))
  (parameterize ((*current-frame* frame) (*current-buffer* b))
    (insert "abc\ndef\n")
    (set-window-force-start?! w #f)
    (test-equal "NOFORCE non-nil leaves force_start alone, and answers POS"
      '(3 #f)
      (list (set-window-start w 3 #t) (window-force-start? w)))
    (test-equal "and a plain call forces the start"
      '(2 #t)
      (list (set-window-start w 2) (window-force-start? w)))))
(test-end "schemacs_window_set_start_noforce")

;; GNU Emacs's `delete_window_internal` disconnects the window from its
;; buffer: `wset_old_buffer`, `unshow_buffer`, the three markers
;; unchained, `wset_buffer (w, Qnil)` (`window.c:5776-5785`). That nil is
;; what `WINDOW_LIVE_P` reads, so a deleted window is *not* live; a port
;; that left the buffer in place answered live, and Magit's `q`
;; (`magit-mode-quit-window`) guards a follow-up `delete-window` with
;; `window-live-p` - the deleted window has no parent, so the command
;; signalled "Attempt to delete minibuffer or sole ordinary window"
;; instead of finishing quietly.
(test-begin "schemacs_window_delete_contents")
(let* ((b1 (get-buffer-create "*wdel-1*"))
       (b2 (get-buffer-create "*wdel-2*"))
       (frame (new-frame b1 24 80))
       (w1 (frame-selected-window frame))
       (w2 (split-window w1 -12 #f)))
  (parameterize ((*current-frame* frame) (*current-buffer* b1))
    (set-window-buffer! w2 b2)
    (select-window w2)
    (delete-window w2)
    (test-equal "a deleted window has no buffer and keeps its old one"
      '(#f #f #t)
      (list (window-live-p w2)
            (window-buffer w2)
            (eq? (window-old-buffer w2) b2)))
    (test-equal "the sibling takes the frame back"
      (list w1) (window-list))
    ;; `window--delete`'s `(delete-window window)` is what
    ;; `quit-restore-window` runs for a window it is done with, and
    ;; Magit's `q` only calls `delete-window` when the window is still
    ;; live. A deleted window that kept its buffer made that guard true
    ;; and `delete-window` signalled, because a deleted window has no
    ;; parent (Emacs's Lisp `delete-window` checks that too,
    ;; `window.el:4363`).
    (test-assert "the window is not live, so a live-guarded delete is skipped"
      (not (window-live-p w2)))))
(test-end "schemacs_window_delete_contents")

;; GNU Emacs's `set-window-margins` (`window.c:8467`) and the
;; `set_window_margins` it wraps: a margin width is a non-negative
;; integer or nil for none, the request is refused when the text area
;; would fall below `MIN_SAFE_WINDOW_PIXEL_WIDTH` (2 columns), and the
;; answer says whether anything changed. `set-window-buffer!` fills the
;; margins from the buffer's own `left-margin-width`/`right-margin-width`
;; unless KEEP-MARGINS is non-nil (`window.c:4411`, `:4400`).
;;
;; Every expectation below was measured on GNU Emacs 31.1 in a
;; `emacs -nw` frame of 80 columns: 3+3 leaves a 74-column body, 39+39
;; still fits (2 columns remain) and 40+40 does not.
(test-begin "schemacs_window_margins")
(let* ((buffer (get-buffer-create "*window-margins*"))
       (frame (new-frame buffer 24 80))
       (w (frame-selected-window frame)))
  (parameterize ((*current-frame* frame) (*current-buffer* buffer))
    (test-equal "a new window has no margins"
      (list (cons #f #f) 80)
      (list (window-margins w) (window-body-width w)))
    (test-equal "setting 3 and 3 takes six columns from the body"
      (list #t '(3 . 3) 74)
      (list (set-window-margins w 3 3) (window-margins w) (window-body-width w)))
    (test-equal "setting the same margins again changes nothing"
      #f
      (set-window-margins w 3 3))
    (test-equal "a nil width clears both margins"
      (list #t (cons #f #f) 80)
      (list (set-window-margins w #f #f) (window-margins w) (window-body-width w)))
    (test-equal "39 and 39 fit: two columns remain"
      (list #t '(39 . 39))
      (list (set-window-margins w 39 39) (window-margins w)))
    (test-equal "40 and 40 are refused and leave the margins alone"
      (list #f '(39 . 39))
      (list (set-window-margins w 40 40) (window-margins w)))
    (test-equal "a non-integer width signals"
      'error
      (guard (e (else 'error)) (set-window-margins w 1.5 0)))
    ;; The buffer's own widths decide the margins of a window that
    ;; starts showing it ...
    (set-buffer-local-value! buffer 'left-margin-width 5)
    (set-window-buffer! w buffer)
    (test-equal "set-window-buffer! takes the buffer's margin widths"
      '(5 . #f)
      (window-margins w))
    ;; ... unless the caller asks for the window's to be kept.
    (set-window-margins w 3 0)
    (set-window-buffer! w buffer #t)
    (test-equal "KEEP-MARGINS leaves the window's margins alone"
      '(3 . #f)
      (window-margins w))))
(test-end "schemacs_window_margins")
