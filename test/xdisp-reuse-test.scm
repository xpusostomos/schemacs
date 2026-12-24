;; Tests for the Phase 3 row-reuse helpers: `rotate_matrix`,
;; `increment_row_positions`, `row_containing_pos`, the unchanged-row
;; finders and `adjust_window_ends`.
(import (scheme base)
        (only (srfi 64) test-begin test-end test-equal test-assert)
        (only (oop goops) make)
        (only (schemacs dispnew) current-display)
        (only (schemacs test-display) <test-display>)
        (only (schemacs frame)
              *current-frame* *current-buffer* *echo-area-buffer*
              *default-frame-alist* *frame-list* new-frame
              frame-selected-window
              %window-end-pos set!%window-end-pos
              %window-end-vpos set!%window-end-vpos
              %window-end-valid? set!%window-end-valid?)
        (only (schemacs buffer) allocate-buffer with-current-buffer
              buffer-beg buffer-z buffer-begv buffer-zv text-editor-text)
        (only (schemacs editfns) insert)
        (only (schemacs buffer-text)
              buffer-text-beg-unchanged set!buffer-text-beg-unchanged
              buffer-text-end-unchanged set!buffer-text-end-unchanged
              buffer-text-z)
        (only (schemacs glyph)
              make-glyph make-glyph-row glyph-type-char
              make-display-pos
              glyph-row-start glyph-row-end glyph-row-y glyph-row-height
              glyph-row-used glyph-row-displays-text? set-glyph-row-displays-text!
              glyph-row-continued? set-glyph-row-continued!
              glyph-row-ends-at-zv? set-glyph-row-ends-at-zv!
              glyph-row-exact-window-width-line?
              set-glyph-row-enabled! glyph-row-enabled?
              glyph-row-visible-height set-glyph-row-visible-height!
              set-glyph-row-start! set-glyph-row-end!
              glyph-charpos set-glyph-charpos! set-glyph-object!
              display-pos-pos)
        (only (schemacs matrix)
              make-glyph-matrix glyph-matrix-rows
              set-window-current-matrix! set-window-desired-matrix!
              rotate-matrix increment-row-positions increment-matrix-positions)
        (only (schemacs xdisp)
              render! row-containing-pos
              find-last-unchanged-at-beg-row
              find-first-unchanged-at-end-row
              adjust-window-ends))

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define (row-with-pos start end y)
  (let ((row (make-glyph-row (vector) 0 0 y 0 1 1 start end #f)))
    (set-glyph-row-enabled! row #t)
    (set-glyph-row-displays-text! row #t)
    (set-glyph-row-visible-height! row 1)
    row))

;; `rotate_matrix` (`dispnew.c:678`)
(test-begin "schemacs_editor_rotate_matrix")
(let* ((a (row-with-pos 1 2 0))
       (b (row-with-pos 2 3 1))
       (c (row-with-pos 3 4 2))
       (d (row-with-pos 4 5 3))
       (m (make-glyph-matrix (vector a b c d) 1 4)))
  (rotate-matrix m 0 4 -1)
  (test-equal "rotate left by one"
    (list b c d a)
    (vector->list (glyph-matrix-rows m)))
  (rotate-matrix m 0 4 1)
  (test-equal "rotate right by one restores the order"
    (list a b c d)
    (vector->list (glyph-matrix-rows m)))
  (rotate-matrix m 1 4 -1)
  (test-equal "rotate a sub-range left"
    (list a c d b)
    (vector->list (glyph-matrix-rows m))))
(test-end "schemacs_editor_rotate_matrix")

;; `increment_row_positions` / `increment_matrix_positions` (`dispnew.c:702`, `:931`)
(test-begin "schemacs_editor_increment_positions")
(let* ((ed (allocate-buffer))
       (g1 (make-glyph 65 0 1 glyph-type-char #f 0))
       (g2 (make-glyph 66 0 1 glyph-type-char #f 0))
       (g3 (make-glyph 67 0 1 glyph-type-char #f 0))
       (row (make-glyph-row (vector g1 g2 g3) 3 0 0 3 1 1 1 4 #f)))
  (set-glyph-charpos! g1 1)
  (set-glyph-object! g1 ed)
  (set-glyph-charpos! g2 2)
  (set-glyph-object! g2 "string")
  (set-glyph-charpos! g3 3)
  (set-glyph-object! g3 ed)
  (set-glyph-row-enabled! row #t)
  (increment-row-positions row 10 0)
  (test-equal "buffer glyph positions and row ends move; string glyphs do not"
    (list 11 2 13 11 14)
    (list (glyph-charpos g1) (glyph-charpos g2) (glyph-charpos g3)
          (display-pos-pos (glyph-row-start row))
          (display-pos-pos (glyph-row-end row))))
  (set-glyph-row-enabled! row #f)
  (increment-row-positions row 5 0)
  (test-equal "a disabled row only moves its start and end"
    (list 11 2 13 16 19)
    (list (glyph-charpos g1) (glyph-charpos g2) (glyph-charpos g3)
          (display-pos-pos (glyph-row-start row))
          (display-pos-pos (glyph-row-end row)))))
(let* ((g (make-glyph 65 0 1 glyph-type-char #f 0))
       (row (make-glyph-row (vector g) 0 0 0 0 1 1 5 5 #f)))
  (set-glyph-charpos! g 5)
  (set-glyph-row-displays-text! row #t)
  (set-glyph-row-enabled! row #t)
  (increment-row-positions row 2 0)
  (test-equal "an empty text row displaying text moves its line-end glyph"
    7
    (glyph-charpos g)))
(let* ((r1 (row-with-pos 1 2 0))
       (r2 (row-with-pos 2 3 1))
       (m (make-glyph-matrix (vector r1 r2) 1 2)))
  (increment-matrix-positions m 0 2 10 0)
  (test-equal "increment_matrix_positions walks the range"
    (list 11 12 12 13)
    (list (display-pos-pos (glyph-row-start r1))
          (display-pos-pos (glyph-row-end r1))
          (display-pos-pos (glyph-row-start r2))
          (display-pos-pos (glyph-row-end r2)))))
(test-end "schemacs_editor_increment_positions")

;; The window-level helpers on synthetic current matrices.
(define (with-window text thunk)
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80)))
    (with-current-buffer ed (insert text))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f) (*frame-list* (list frame)))
      (thunk ed frame (frame-selected-window frame)))))

(test-begin "schemacs_editor_row_containing_pos")
(with-window "0123456789abcdefghij"
  (lambda (ed frame w)
    (let* ((r0 (row-with-pos 1 6 0))
           (r1 (row-with-pos 6 11 1))
           (r2 (row-with-pos 11 21 2))
           (m (make-glyph-matrix (vector r0 r1 r2) 20 3)))
      (set-window-current-matrix! w m)
      (test-equal "inside row 0" r0 (row-containing-pos w 3 r0 #f 0))
      (test-equal "a row end belongs to the next row" r1
        (row-containing-pos w 6 r0 #f 0))
      (test-equal "inside the last row" r2
        (row-containing-pos w 15 r0 #f 0))
      (test-equal "past the rows" #f
        (row-containing-pos w 30 r0 #f 0))
      (test-equal "an explicit end row is exclusive" #f
        (row-containing-pos w 8 r0 r1 0))
      (test-equal "dy beyond the window bottom gives up" #f
        (row-containing-pos w 3 r0 #f 100))
      ;; A continued pair: glyph scan picks the row whose glyph matches.
      (let* ((g0 (make-glyph 65 0 1 glyph-type-char #f 0))
             (g1 (make-glyph 66 0 1 glyph-type-char #f 0))
             (c0 (make-glyph-row (vector g0) 1 0 3 0 1 1 1 6 #f))
             (c1 (make-glyph-row (vector g1) 1 0 4 0 1 1 6 11 #f))
             (mc (make-glyph-matrix (vector c0 c1) 20 2)))
        (set-glyph-charpos! g0 5)
        (set-glyph-object! g0 ed)
        (set-glyph-charpos! g1 6)
        (set-glyph-object! g1 ed)
        (set-glyph-row-displays-text! c0 #t)
        (set-glyph-row-displays-text! c1 #t)
        (set-glyph-row-enabled! c0 #t)
        (set-glyph-row-enabled! c1 #t)
        (set-glyph-row-continued! c0 #t)
        (set-glyph-row-visible-height! c0 1)
        (set-glyph-row-visible-height! c1 1)
        (set-window-current-matrix! w mc)
        (test-equal "at a continued boundary the exact glyph row wins" c1
          (row-containing-pos w 6 c0 #f 0))))))
(test-end "schemacs_editor_row_containing_pos")

(test-begin "schemacs_editor_unchanged_rows")
(with-window "0123456789"
  (lambda (ed frame w)
    (let* ((text (text-editor-text ed))
           (r0 (row-with-pos 1 6 0))
           (r1 (row-with-pos 9 11 1))
           (m (make-glyph-matrix (vector r0 r1) 20 2)))
      (set-window-current-matrix! w m)
      (set!buffer-text-beg-unchanged text 5)
      (test-equal "the last row before the first changed position" r0
        (find-last-unchanged-at-beg-row w))
      (set!buffer-text-beg-unchanged text 4)
      (test-equal "no row is wholly before the change" #f
        (find-last-unchanged-at-beg-row w))
      (set!buffer-text-beg-unchanged text 5)
      (set-glyph-row-ends-at-zv! r0 #t)
      (test-equal "a row ending at ZV is not unchanged" #f
        (find-last-unchanged-at-beg-row w))
      (set-glyph-row-ends-at-zv! r0 #f)
      (set!buffer-text-end-unchanged text 3)
      (set!%window-end-pos w 0)
      (set!%window-end-vpos w 1)
      (let-values (((row delta delta-bytes)
                    (find-first-unchanged-at-end-row w)))
        (test-equal "the last unchanged row and delta"
          (list r1 0 0)
          (list row delta delta-bytes)))
      ;; The threshold is Z - end_unchanged + BEG = 11 - 3 + 1 = 9.
      (set-glyph-row-start! r1 (make-display-pos 9 -1 -1 -1))
      (let-values (((row delta delta-bytes)
                    (find-first-unchanged-at-end-row w)))
        (test-equal "a row starting at the last unchanged position is found"
          (list r1 0 0)
          (list row delta delta-bytes)))
      (set-glyph-row-start! r1 (make-display-pos 6 -1 -1 -1))
      (test-equal "no row starts at or after the last unchanged position" #f
        (find-first-unchanged-at-end-row w))
      (test-equal "window_end_pos at or past end_unchanged gives up" #f
        (begin
          (set-glyph-row-start! r1 (make-display-pos 9 -1 -1 -1))
          (set!%window-end-pos w 3)
          (let-values (((row _delta _db)
                        (find-first-unchanged-at-end-row w)))
            row)))
      ;; Delta: window_end_pos 1 with row end 9 means old Z 10; Z 11.
      (set!buffer-text-end-unchanged text 3)
      (set-glyph-row-end! r1 (make-display-pos 9 -1 -1 -1))
      (set!%window-end-pos w 1)
      (let-values (((row delta delta-bytes)
                    (find-first-unchanged-at-end-row w)))
        (test-equal "delta is Z minus the old Z"
          (list r1 1 0)
          (list row delta delta-bytes))))))
(test-end "schemacs_editor_unchanged_rows")

(test-begin "schemacs_editor_adjust_window_ends")
(with-window "0123456789"
  (lambda (ed frame w)
    (let* ((r0 (row-with-pos 1 6 0))
           (r1 (row-with-pos 6 11 1))
           (dc (make-glyph-matrix (vector r0 r1) 20 2))
           (dd (make-glyph-matrix (vector (row-with-pos 1 6 0)
                                          (row-with-pos 6 11 1)) 20 2)))
      (set-window-current-matrix! w dc)
      (set-window-desired-matrix! w dd)
      (set!%window-end-pos w 99)
      (set!%window-end-vpos w 99)
      (adjust-window-ends w r1 #t)
      (test-equal "current matrix: distance from text Z and vpos"
        (list 0 1)
        (list (%window-end-pos w) (%window-end-vpos w)))
      (let ((desired-row (vector-ref (glyph-matrix-rows dd) 1)))
        (adjust-window-ends w desired-row #f)
        (test-equal "desired matrix row uses the desired vpos"
          (list 0 1)
          (list (%window-end-pos w) (%window-end-vpos w))))
      (set-glyph-row-end! r1 (make-display-pos 9 -1 -1 -1))
      (adjust-window-ends w r1 #t)
      (test-equal "a shorter row leaves the rest of the text as distance"
        2
        (%window-end-pos w)))))
(test-end "schemacs_editor_adjust_window_ends")
