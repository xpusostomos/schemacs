;; Tests for the first draw-path tranche: glyph strings and
;; `draw_glyphs`.
;;
;; `fill_glyph_string` groups a row's glyphs into runs of the same face,
;; voffset and padding; stretch runs are grouped by
;; `fill_stretch_glyph_string`; `draw_glyphs` builds the linked list,
;; calls `set_glyph_string_background_width` and hands every filled
;; string to the display backend's `draw-glyph-string`.
(import (scheme base)
        (only (srfi 64) test-begin test-end test-equal test-assert)
        (only (oop goops) make define-class define-method)
        (only (schemacs dispnew) current-display draw-glyph-string)
        (only (schemacs test-display) <test-display>)
        (only (schemacs frame) *current-frame* *echo-area-buffer* *default-frame-alist*
              new-frame frame-selected-window window-pixel-left
              window-box-left window-box-width window-box-top)
        (only (schemacs buffer) allocate-buffer *current-buffer*
              with-current-buffer)
        (only (schemacs editfns) insert)
        (only (schemacs glyph)
              make-glyph glyph-type-char glyph-type-stretch
              glyph-face-id glyph-pixel-width
              make-glyph-row
              glyph-row-fill-line? set-glyph-row-fill-line!
              glyph-row-ascent glyph-row-height
              glyph-area-text
              draw-normal-text draw-cursor
              glyph-string-x glyph-string-y glyph-string-ybase
              glyph-string-width glyph-string-background-width
              glyph-string-height glyph-string-nchars
              glyph-string-char2b glyph-string-face
              glyph-string-hl glyph-string-for-overlaps
              glyph-string-extends-to-end-of-line?
              glyph-string-first-glyph glyph-string-next
              glyph-string-prev glyph-string-row glyph-string-w
              glyph-string-f glyph-string-area)
        (only (schemacs xdisp) draw-glyphs))

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define-class <draw-test-display> (<test-display>)
  (strings #:init-value '() #:accessor draw-test-strings))

(define-method (draw-glyph-string (d <draw-test-display>) s)
  (set! (draw-test-strings d) (cons s (draw-test-strings d))))

(define (char-glyph code face width . rest)
  (make-glyph code face width glyph-type-char #f
              (if (pair? rest) (car rest) 0)))

(define (stretch-glyph width face . rest)
  (make-glyph 32 face width glyph-type-stretch #f
              (if (pair? rest) (car rest) 0)))

(test-begin "schemacs_editor_draw_glyphs")

(let* ((d (make <draw-test-display> #:rows 10 #:columns 30))
       (ed (allocate-buffer))
       (frame (parameterize ((current-display d))
                (new-frame ed 10 30)))
       (window (frame-selected-window frame)))
  (with-current-buffer ed (insert "abcdef\n"))
  (parameterize ((current-display d) (*current-frame* frame)
                 (*current-buffer* ed) (*echo-area-buffer* #f))
    (let* ((g1 (char-glyph (char->integer #\a) 1 1))
           (g2 (char-glyph (char->integer #\b) 1 1))
           (g3 (char-glyph (char->integer #\c) 2 1))
           (g4 (stretch-glyph 3 2))
           (row (make-glyph-row (vector g1 g2 g3 g4) 4 0 0 6 1 1 1 5 #f)))
      (let ((reached (draw-glyphs window 0 row glyph-area-text 0 4
                                   draw-normal-text 0)))
        (test-equal "draw-glyphs answers the x position reached"
          6 reached)
        (let ((strings (reverse (draw-test-strings d))))
          (test-equal "the glyphs become three glyph strings"
            3 (length strings))
          (let ((s1 (list-ref strings 0))
                (s2 (list-ref strings 1))
                (s3 (list-ref strings 2)))
            (test-equal "the first string groups the same-face characters"
              (list 0 2 2 1 glyph-area-text
                    (list (char->integer #\a) (char->integer #\b))
                    2 0 0)
              (list (glyph-string-x s1) (glyph-string-width s1)
                    (glyph-string-background-width s1)
                    (glyph-string-face s1)
                    (glyph-string-area s1)
                    (let ((v (glyph-string-char2b s1)))
                      (map (lambda (i) (vector-ref v i))
                           '(0 1)))
                    (glyph-string-nchars s1) (glyph-string-y s1)
                    (glyph-string-for-overlaps s1)))
            (test-assert "the first string names its window, frame, row and glyph"
              (and (eq? (glyph-string-w s1) window)
                   (eq? (glyph-string-f s1) frame)
                   (eq? (glyph-string-row s1) row)
                   (eq? (glyph-string-first-glyph s1) g1)))
            (test-equal "ybase is the row y plus its ascent"
              (+ (glyph-string-y s1) (glyph-row-ascent row))
              (glyph-string-ybase s1))
            (test-equal "a face change starts the second string at its x"
              (list 2 1 1 2)
              (list (glyph-string-x s2) (glyph-string-width s2)
                    (glyph-string-nchars s2) (glyph-string-face s2)))
            (test-equal "a stretch run is one string and carries its width"
              (list 3 3 1 #f)
              (list (glyph-string-x s3) (glyph-string-width s3)
                    (glyph-string-nchars s3) (glyph-string-char2b s3)))
            (test-assert "the strings are doubly linked in draw order"
              (and (eq? (glyph-string-next s1) s2)
                   (eq? (glyph-string-next s2) s3)
                   (not (glyph-string-next s3))
                   (not (glyph-string-prev s1))
                   (eq? (glyph-string-prev s2) s1)
                   (eq? (glyph-string-prev s3) s2)))
            (test-equal "the face override and overlaps are carried"
              (list draw-cursor 2)
              (let ((row2 (make-glyph-row
                           (vector (char-glyph 97 1 1)) 1 0 0 1 1 1 1 2 #f)))
                (set! (draw-test-strings d) '())
                (draw-glyphs window 0 row2 glyph-area-text 0 1
                             draw-cursor 2)
                (let ((s (car (draw-test-strings d))))
                  (list (glyph-string-hl s)
                        (glyph-string-for-overlaps s))))))))
      ;; A new drawing starts with its own list.
      (set! (draw-test-strings d) '())
      (test-equal "a subrange draws only that range, at the requested x"
        (list 1 5 (char->integer #\b))
        (let ((row (make-glyph-row
                    (vector (char-glyph 97 1 1)
                            (char-glyph 98 1 1)
                            (char-glyph 99 2 1))
                    3 0 0 3 1 1 1 4 #f)))
          (draw-glyphs window 5 row glyph-area-text 1 2 draw-normal-text 0)
          (let ((strings (reverse (draw-test-strings d))))
            (list (length strings) (glyph-string-x (car strings))
                  (vector-ref (glyph-string-char2b (car strings)) 0)))))
      ;; A fill-line row extends the last string's background to the
      ;; drawing area's right edge (the C's `last_x - x + 1`).
      (set! (draw-test-strings d) '())
      (let* ((row (make-glyph-row
                   (vector (char-glyph 97 1 2)) 1 0 0 2 1 1 1 2 #f))
             (row (begin (set-glyph-row-fill-line! row #t) row)))
        (draw-glyphs window 0 row glyph-area-text 0 1 draw-normal-text 0)
        (let ((s (car (draw-test-strings d)))
              (last-x (+ (window-pixel-left window)
                         (window-box-width window))))
          (test-equal "a fill-line row extends the final background"
            (list #t (+ last-x 1))
            (list (glyph-string-extends-to-end-of-line? s)
                  (glyph-string-background-width s))))))))
(test-end "schemacs_editor_draw_glyphs")
