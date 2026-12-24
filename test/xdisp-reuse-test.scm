;; Tests for the Phase 3 row-reuse helpers: `rotate_matrix`,
;; `increment_row_positions`, `row_containing_pos`, the unchanged-row
;; finders and `adjust_window_ends`.
(import (scheme base)
        (only (srfi 64) test-begin test-end test-equal test-assert)
        (only (oop goops) make define-class define-method)
        (only (schemacs dispnew) current-display
              window-system-display? scroll-window-bits!
              set-windows-or-buffers-changed!)
        (only (schemacs test-display) <test-display>)
        (only (schemacs frame)
              *current-frame* *current-buffer* *echo-area-buffer*
              *default-frame-alist* *frame-list* new-frame
              frame-selected-window
              %window-end-pos set!%window-end-pos
              %window-end-vpos set!%window-end-vpos
              %window-end-valid? set!%window-end-valid?
              window-cursor-x window-cursor-y
              window-cursor-hpos set!window-cursor-hpos
              window-cursor-vpos set!window-cursor-vpos
              %window-start-set! window-start window-box-left)
        (only (schemacs buffer) allocate-buffer with-current-buffer
              buffer-beg buffer-z buffer-begv buffer-zv text-editor-text
              set-point buffer-pt)
        (only (schemacs editfns) insert propertize)
        (only (schemacs textprop) put-text-property get-text-property)
        (only (schemacs buffer-text)
              buffer-text-beg-unchanged set!buffer-text-beg-unchanged
              buffer-text-end-unchanged set!buffer-text-end-unchanged
              buffer-text-z)
        (only (schemacs glyph)
              make-glyph make-glyph-row glyph-type-char
              make-display-pos
              glyph-row-start glyph-row-end glyph-row-height
              glyph-row-used glyph-row-displays-text? set-glyph-row-displays-text!
              glyph-row-continued? set-glyph-row-continued!
              glyph-row-ends-at-zv? set-glyph-row-ends-at-zv!
              glyph-row-exact-window-width-line?
              set-glyph-row-enabled! glyph-row-enabled?
              glyph-row-visible-height set-glyph-row-visible-height!
              glyph-row-x glyph-row-y
              glyph-row-minpos glyph-row-maxpos
              set-glyph-row-start! set-glyph-row-end!
              glyph-charpos set-glyph-charpos! glyph-object set-glyph-object!
              glyph-pixel-width
              display-pos-pos)
        (only (schemacs matrix)
              make-glyph-matrix glyph-matrix-rows
              window-current-matrix window-desired-matrix
              glyph-matrix-no-scrolling?
              set-window-current-matrix!
              set-window-desired-matrix!
              rotate-matrix increment-row-positions increment-matrix-positions)
        (only (schemacs xdisp)
              render! row-containing-pos
              find-last-unchanged-at-beg-row
              find-first-unchanged-at-end-row
              adjust-window-ends
              single-display-spec-string-p display-prop-string-p
              string-buffer-position-lim string-buffer-position
              cursor-row-p set-cursor-from-row
              try-window-reusing-current-matrix try-window-id))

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

;; `set_cursor_from_row` (`xdisp.c:18634`) and the helpers it uses.
(test-begin "schemacs_editor_cursor_from_row")
(let* ((ed (allocate-buffer))
       (_ (with-current-buffer ed (insert "abcdefghij")))
       (g0 (make-glyph 97 0 5 glyph-type-char #f 0))
       (g1 (make-glyph 98 0 5 glyph-type-char #f 0))
       (g2 (make-glyph 99 0 5 glyph-type-char #f 0))
       (g3 (make-glyph 100 0 5 glyph-type-char #f 0))
       (g4 (make-glyph 101 0 5 glyph-type-char #f 0))
       (row (make-glyph-row (vector g0 g1 g2 g3 g4) 5 2 10 25 1 1 1 6 #f))
       (matrix (make-glyph-matrix (vector row) 80 1))
       (frame (new-frame ed 24 80))
       (w (frame-selected-window frame)))
  (parameterize ((*current-frame* frame) (*current-buffer* ed)
                 (*echo-area-buffer* #f) (*frame-list* (list frame)))
    (for-each (lambda (g pos)
                (set-glyph-charpos! g pos)
                (set-glyph-object! g ed))
              (list g0 g1 g2 g3 g4) '(1 2 3 4 5))
    (set-glyph-row-displays-text! row #t)
    (set-glyph-row-enabled! row #t)
    (set-window-desired-matrix! w matrix)
    (set!window-cursor-vpos w -1)
    (set-point ed 3)
    (test-assert "set_cursor_from_row answers true on a plain row"
      (set-cursor-from-row w row matrix 0 0 0 0))
    (test-equal "point on the third glyph: hpos, x, vpos and y"
      (list 2 12 0 10)
      (list (window-cursor-hpos w) (window-cursor-x w)
            (window-cursor-vpos w) (window-cursor-y w)))
    ;; A previous candidate row that already holds an exact match is kept.
    (let* ((r0 (make-glyph-row (vector g0 g1 g2 g3 g4) 5 2 10 25 1 1 1 6 #f))
           (r1 (make-glyph-row (vector g0 g1 g2 g3 g4) 5 2 26 25 1 1 1 6 #f))
           (m2 (make-glyph-matrix (vector r0 r1) 80 2)))
      (for-each (lambda (r)
                  (set-glyph-row-displays-text! r #t)
                  (set-glyph-row-enabled! r #t))
                (list r0 r1))
      (set-window-desired-matrix! w m2)
      (set!window-cursor-vpos w 0)
      (set!window-cursor-hpos w 1)
      (set-point ed 2)
      (test-equal "an exact previous candidate makes set_cursor_from_row decline"
        #f
        (set-cursor-from-row w r1 m2 0 0 0 0))
      ;; A closer (exact) match in the new row replaces the old candidate.
      (set!window-cursor-hpos w 0)
      (set-point ed 3)
      (set-glyph-row-start! r0 (make-display-pos 1 -1 -1 -1))
      (set-glyph-charpos! g0 1)
      (test-assert "an exact match in the new row wins"
        (set-cursor-from-row w r1 m2 0 0 0 0))
      (test-equal "the new candidate is row 1"
        (list 1 2)
        (list (window-cursor-vpos w) (window-cursor-hpos w))))))
(test-end "schemacs_editor_cursor_from_row")

(test-begin "schemacs_editor_cursor_from_row_render")
(let ((cases (list (list "abcdef\nghij\nklmno\n" 4 '(3 0 3 0))
                   (list "abcdef\nghij\nklmno\n" 7 '(6 0 6 0))
                   (list "abcdef\nghij\nklmno\n" 11 '(3 1 3 1))
                   (list "ab\n\ncd\n" 4 '(0 1 0 1)))))
  (for-each
   (lambda (case)
     (let* ((text (car case)) (pt (cadr case)) (expected (caddr case))
            (ed (allocate-buffer))
            (frame (new-frame ed 24 80)))
       (with-current-buffer ed (insert text))
       (parameterize ((*current-frame* frame) (*current-buffer* ed)
                      (*echo-area-buffer* #f) (*frame-list* (list frame)))
         (set-point ed pt)
         (render! frame)
         (let ((w (frame-selected-window frame)))
           (test-equal (format #f "cursor for ~s at ~a" text pt)
             expected
             (list (window-cursor-x w) (window-cursor-y w)
                   (window-cursor-hpos w) (window-cursor-vpos w)))))))
   cases))
(test-end "schemacs_editor_cursor_from_row_render")

(test-begin "schemacs_editor_cursor_helpers")
(test-equal "single display spec string identity"
  (list #t #t #f)
  (let ((s "XY"))
    (list (single-display-spec-string-p s s)
          (single-display-spec-string-p (list 'when #t s) s)
          (single-display-spec-string-p s "other"))))
(test-equal "a vector of display specs holds the string"
  #t
  (let ((s "XY"))
    (display-prop-string-p (vector s (list 'when #t "Z")) s)))
(with-window "abcdef"
  (lambda (ed frame w)
    (with-current-buffer ed
      (let ((s (propertize "XXXX" 'cursor 2)))
        (put-text-property 2 3 'display s)
        (test-equal "display-prop-string-p sees a buffer display property"
          #t (display-prop-string-p (get-text-property 2 'display ed) s))
        (test-equal "string-buffer-position-lim finds the property's position"
          2 (string-buffer-position-lim s 2 5 #f))
        (test-equal "string-buffer-position walks forward and back"
          (list 2 2)
          (list (string-buffer-position s 2)
                (string-buffer-position-lim s 4 1 #t)))
        (test-equal "no match answers zero"
          0 (string-buffer-position-lim "nope" 1 6 #f))))))
(let* ((ed (allocate-buffer))
       (frame (new-frame ed 24 80))
       (w (frame-selected-window frame)))
  (with-current-buffer ed (insert "abc"))
  (parameterize ((*current-frame* frame) (*current-buffer* ed)
                 (*echo-area-buffer* #f) (*frame-list* (list frame)))
    (let ((r (row-with-pos 1 3 0)))
      (set-point ed 2)
      (test-equal "cursor-row-p accepts a position inside the row"
        #t (cursor-row-p r 2))
      (test-equal "cursor-row-p refuses the row end"
        #f (cursor-row-p r 3)))))
(test-end "schemacs_editor_cursor_helpers")

;; `try_window_reusing_current_matrix` (`xdisp.c:21796`), driven through a
;; real `render!` on a window-system test display so the current matrix is
;; an actual layout.
(define-class <reuse-test-display> (<test-display>))
(define-method (window-system-display? (d <reuse-test-display>)) #t)
(define-method (scroll-window-bits! (d <reuse-test-display>) x from-y to-y
                                    width height)
  #t)

(define (reuse-test-lines n)
  (let loop ((i 1) (acc ""))
    (if (> i n)
        acc
        (loop (+ i 1)
              (string-append acc "line" (number->string i) "\n")))))

(define (reuse-line-start n)
  ;; The start position of line N in `reuse-test-lines` output: lines
  ;; 1..9 are six characters each ("lineN\n"), line 10 on seven.
  (if (<= n 9)
      (+ 1 (* (- n 1) 6))
      (+ 55 (* (- n 10) 7))))

(define (with-reuse-window display text start-pos point-pos proc)
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80)))
    (with-current-buffer ed (insert text))
    (parameterize ((current-display display)
                   (*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f) (*frame-list* (list frame)))
      (let ((w (frame-selected-window frame)))
        (set-point ed point-pos)
        (%window-start-set! w start-pos)
        (render! frame)
        (set-windows-or-buffers-changed! #f)
        (proc ed frame w)))))

(test-begin "schemacs_editor_try_window_reusing")
(let ((display (make <reuse-test-display>))
      (text (reuse-test-lines 50)))
  ;; The new start is after the current start: reuse the old rows from the
  ;; row starting at the new start and display new rows at the bottom.
  (with-reuse-window display text 1 (+ (reuse-line-start 10) 2)
    (lambda (ed frame w)
      (%window-start-set! w (reuse-line-start 3))
      (test-assert "branch 2 succeeds"
        (try-window-reusing-current-matrix w))
      (test-assert "branch 2 sets no_scrolling_p"
        (glyph-matrix-no-scrolling? (window-desired-matrix w)))
      (let ((cur (glyph-matrix-rows (window-current-matrix w)))
            (des (glyph-matrix-rows (window-desired-matrix w))))
        (test-equal "the first reused current row is line 3 at y 0"
          (list (reuse-line-start 3) 0 #t)
          (list (glyph-row-minpos (vector-ref cur 0))
                (glyph-row-y (vector-ref cur 0))
                (glyph-row-enabled? (vector-ref cur 0))))
        (test-equal "the new desired rows are lines 22..24 at y 19..21"
          (list (list (reuse-line-start 22) 19)
                (list (reuse-line-start 23) 20)
                (list (reuse-line-start 24) 21))
          (let loop ((i 19) (out '()))
            (if (>= i 22)
                (reverse out)
                (let ((r (vector-ref des i)))
                  (loop (+ i 1)
                        (if (glyph-row-enabled? r)
                            (cons (list (glyph-row-minpos r) (glyph-row-y r))
                                  out)
                            out))))))
        (test-equal "the cursor is on line 10's row and keeps its column"
          (list 2 7 7 (+ (window-box-left w) 2))
          (list (window-cursor-hpos w) (window-cursor-vpos w)
                (window-cursor-y w) (window-cursor-x w))))
      ;; Point above the new start is not in any reused or displayed row.
      (set-point ed 3)
      (%window-start-set! w (reuse-line-start 3))
      (test-equal "a point outside the rows makes branch 2 decline" #f
        (try-window-reusing-current-matrix w))
      (test-equal "the declined desired matrix is cleared"
        #f (glyph-matrix-no-scrolling? (window-desired-matrix w)))))
  ;; The new start is before the current start: display new rows at the
  ;; top until they align with a reusable old row.
  (with-reuse-window display text (reuse-line-start 4)
    (+ (reuse-line-start 10) 2)
    (lambda (ed frame w)
      (%window-start-set! w (reuse-line-start 2))
      (test-assert "branch 1 succeeds"
        (try-window-reusing-current-matrix w))
      (let ((cur (glyph-matrix-rows (window-current-matrix w)))
            (des (glyph-matrix-rows (window-desired-matrix w))))
        (test-equal "the old first row moves to index 2 at y 2"
          (list (reuse-line-start 4) 2 #t)
          (list (glyph-row-minpos (vector-ref cur 2))
                (glyph-row-y (vector-ref cur 2))
                (glyph-row-enabled? (vector-ref cur 2))))
        (test-equal "the new desired rows are lines 2 and 3 at y 0 and 1"
          (list (list (reuse-line-start 2) 0 #t)
                (list (reuse-line-start 3) 1 #t))
          (list (let ((r (vector-ref des 0)))
                  (list (glyph-row-minpos r) (glyph-row-y r)
                        (glyph-row-enabled? r)))
                (let ((r (vector-ref des 1)))
                  (list (glyph-row-minpos r) (glyph-row-y r)
                        (glyph-row-enabled? r)))))
        (test-equal "the cursor is on line 10's row after the shift"
          (list 2 8 8)
          (list (window-cursor-hpos w) (window-cursor-vpos w)
                (window-cursor-y w)))))))
(test-end "schemacs_editor_try_window_reusing")


;; `try_window_id` (`xdisp.c:22603`), driven through a real `render!` on
;; a window-system test display: the current matrix is an actual layout
;; and `update-window!` has cleared the desired matrix, as the C's
;; `update_window` does.
(define (with-id-window display text start-pos point-pos proc)
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80)))
    (with-current-buffer ed (insert text))
    (parameterize ((current-display display)
                   (*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f) (*frame-list* (list frame)))
      (let ((w (frame-selected-window frame)))
        (set-point ed point-pos)
        (%window-start-set! w start-pos)
        (render! frame)
        (set-windows-or-buffers-changed! #f)
        (proc ed frame w)))))

(define (id-gap4-window display proc)
  ;; The text has had "XYZ" inserted at position 1 before the render,
  ;; so the gap sits at position 4 and the window's unchanged counts
  ;; describe a real unchanged tail. The window starts at line 5 and
  ;; point is on line 10 (both shifted by the 3 inserted characters).
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80)))
    (with-current-buffer ed (insert (reuse-test-lines 50)))
    (parameterize ((current-display display)
                   (*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f) (*frame-list* (list frame)))
      (let ((w (frame-selected-window frame)))
        (set-point ed 1)
        (insert "XYZ")
        (set-point ed (+ (reuse-line-start 10) 2 3))
        (%window-start-set! w (+ (reuse-line-start 5) 3))
        (render! frame)
        (set-windows-or-buffers-changed! #f)
        (proc ed frame w)))))

(test-begin "schemacs_editor_try_window_id")
(let ((display (make <reuse-test-display>)))
  ;; Changes all below the displayed window, point in the window:
  ;; shortcut 2 updates window_end_pos and finds the cursor.
  (with-id-window display (reuse-test-lines 50) 1 (+ (reuse-line-start 10) 2)
    (lambda (ed frame w)
      (let ((old-end-pos (%window-end-pos w))
            (pt (buffer-pt ed)))
        (set-point ed (buffer-z ed))
        (insert "tail\n")
        (set-point ed pt)
        (test-equal "changes below the window answer 2"
          2 (try-window-id w))
        (test-equal "window_end_pos moves with the added text"
          (+ old-end-pos 5) (%window-end-pos w))
        (test-equal "window_end_valid stays true"
          #t (%window-end-valid? w))
        (test-equal "the cursor is unchanged"
          (list 2 9 2 9)
          (list (window-cursor-hpos w) (window-cursor-vpos w)
                (window-cursor-x w) (window-cursor-y w))))))
  ;; Stealth changes in front of the window, no text added: shortcut 1
  ;; returns 1 without moving positions.
  (id-gap4-window display
    (lambda (ed frame w)
      (test-equal "the cursor starts on line 10"
        (list 2 5 2 5)
        (list (window-cursor-hpos w) (window-cursor-vpos w)
              (window-cursor-x w) (window-cursor-y w)))
      (with-current-buffer ed (put-text-property 5 7 'face 'bold))
      (test-equal "a property change in front of the window answers 1"
        1 (try-window-id w))
      (test-equal "a property change leaves window_end_valid true"
        #t (%window-end-valid? w))
      (test-equal "the rows keep their positions"
        28 (glyph-row-minpos
            (vector-ref (glyph-matrix-rows (window-current-matrix w)) 0)))
      (test-equal "the cursor is unchanged"
        (list 2 5 2 5)
        (list (window-cursor-hpos w) (window-cursor-vpos w)
              (window-cursor-x w) (window-cursor-y w)))))
  ;; Stealth insertion at the gap in front of the window: Z grew by one,
  ;; so the whole current matrix shifts by z-delta 1.
  (id-gap4-window display
    (lambda (ed frame w)
      (let ((pt (buffer-pt ed)))
        (set-point ed 4)
        (insert "Q")
        (set-point ed (+ pt 1)))
      (test-equal "an insertion in front of the window answers 1"
        1 (try-window-id w))
      (let ((cur (glyph-matrix-rows (window-current-matrix w))))
        (test-equal "the first row shifted by z-delta"
          29 (glyph-row-minpos (vector-ref cur 0)))
        (test-equal "a later row shifted by z-delta"
          87 (glyph-row-minpos (vector-ref cur 9))))
      (test-equal "the cursor is unchanged"
        (list 2 5 2 5)
        (list (window-cursor-hpos w) (window-cursor-vpos w)
              (window-cursor-x w) (window-cursor-y w)))))
  ;; Full path: a second insertion at point, with the gap already there,
  ;; rebuilds the middle row and reuses the rows below with delta 1.
  (id-gap4-window display
    (lambda (ed frame w)
      (with-current-buffer ed (insert "A"))
      (render! frame)
      (set-windows-or-buffers-changed! #f)
      (with-current-buffer ed (insert "B"))
      (test-equal "an insertion in the middle answers 3"
        3 (try-window-id w))
      (test-equal "window_end_valid is cleared"
        #f (%window-end-valid? w))
      (test-equal "window_end_pos and vpos come from the reused last row"
        (list 168 21)
        (list (%window-end-pos w) (%window-end-vpos w)))
      (test-equal "the desired matrix has only the rebuilt middle row"
        (list (list 5 58 5))
        (let ((des (glyph-matrix-rows (window-desired-matrix w)))
              (out '()))
          (let loop ((i 0))
            (when (< i (vector-length des))
              (let ((r (vector-ref des i)))
                (when (glyph-row-enabled? r)
                  (set! out (cons (list i (glyph-row-minpos r)
                                        (glyph-row-y r)) out))))
              (loop (+ i 1))))
          (reverse out)))
      (test-equal "the rows above keep their positions"
        (list 28 58)
        (let ((cur (glyph-matrix-rows (window-current-matrix w))))
          (list (glyph-row-minpos (vector-ref cur 0))
                (glyph-row-minpos (vector-ref cur 5)))))
      (test-equal "the reused rows below shifted by delta"
        (list 67 172)
        (let ((cur (glyph-matrix-rows (window-current-matrix w))))
          (list (glyph-row-minpos (vector-ref cur 6))
                (glyph-row-minpos (vector-ref cur 21)))))
      (test-equal "the cursor is on line 10 after the insert"
        (list 4 5 4 5)
        (list (window-cursor-hpos w) (window-cursor-vpos w)
              (window-cursor-x w) (window-cursor-y w)))
      (test-equal "the desired matrix suppresses scrolling"
        #t (glyph-matrix-no-scrolling? (window-desired-matrix w)))))
  ;; A point before the window start gives up.
  (with-id-window display (reuse-test-lines 50) (reuse-line-start 5)
    (+ (reuse-line-start 10) 2)
    (lambda (ed frame w)
      (set-point ed 1)
      (test-equal "point before the window start gives up"
        #f (try-window-id w))
      (set-point ed (+ (reuse-line-start 10) 2))
      (set-windows-or-buffers-changed! #t)
      (test-equal "windows_or_buffers_changed gives up"
        #f (try-window-id w))
      (set-windows-or-buffers-changed! #f))))
(test-end "schemacs_editor_try_window_id")

;; The start-position decision in `display-window!`, driven through
;; `render!`: a change below the window takes the `try_window_id`
;; shortcut (2); a new window start on an unchanged buffer takes
;; `try_window_reusing_current_matrix`; the desired matrix is clear
;; after the update.
(test-begin "schemacs_editor_render_start_decision")
(let ((display (make <reuse-test-display>)))
  (with-id-window display (reuse-test-lines 50) 1 (+ (reuse-line-start 10) 2)
    (lambda (ed frame w)
      (set-windows-or-buffers-changed! #f)
      (test-equal "the first render leaves the display accurate"
        #t (%window-end-valid? w))
      (let ((old-end-pos (%window-end-pos w))
            (pt (buffer-pt ed)))
        (set-point ed (buffer-z ed))
        (insert "tail\n")
        (set-point ed pt)
        (render! frame)
        (test-equal "a change below the window updates window_end_pos"
          (+ old-end-pos 5) (%window-end-pos w))
        (test-equal "and leaves the window end valid"
          #t (%window-end-valid? w))
        (test-equal "the cursor stays on line 10"
          (list 2 9 2 9)
          (list (window-cursor-hpos w) (window-cursor-vpos w)
                (window-cursor-x w) (window-cursor-y w))))
      ;; A new start with an unchanged buffer goes through
      ;; `try_window_reusing_current_matrix` inside display-window!.
      (set-point ed (+ (reuse-line-start 10) 2))
      (set-windows-or-buffers-changed! #f)
      (%window-start-set! w (reuse-line-start 4))
      (render! frame)
      (test-equal "a new start reuses the current matrix rows"
        (list (reuse-line-start 4) 0)
        (let ((r (vector-ref (glyph-matrix-rows (window-current-matrix w)) 0)))
          (list (glyph-row-minpos r) (glyph-row-y r))))
      (test-equal "the desired matrix is cleared after the update"
        #f
        (let ((des (glyph-matrix-rows (window-desired-matrix w))))
          (let loop ((i 0))
            (cond ((>= i (vector-length des)) #f)
                  ((glyph-row-enabled? (vector-ref des i)) #t)
                  (else (loop (+ i 1)))))))
      (test-equal "the cursor is placed on line 10"
        (list 2 6 2 6)
        (list (window-cursor-hpos w) (window-cursor-vpos w)
              (window-cursor-x w) (window-cursor-y w))))))
(test-end "schemacs_editor_render_start_decision")
