(import (scheme base)
        (only (srfi 64) test-begin test-end test-equal test-assert)
        (schemacs glyph)
        (only (schemacs matrix)
              make-glyph-matrix glyph-matrix?
              glyph-matrix-rows glyph-matrix-rows-allocated glyph-matrix-nrows
              glyph-matrix-width glyph-matrix-height glyph-matrix-pool
              glyph-matrix-matrix-x glyph-matrix-matrix-y
              glyph-matrix-matrix-w glyph-matrix-matrix-h
              glyph-matrix-window-pixel-left glyph-matrix-window-pixel-top
              glyph-matrix-window-height glyph-matrix-window-width
              glyph-matrix-window-vscroll glyph-matrix-left-margin-glyphs
              glyph-matrix-right-margin-glyphs glyph-matrix-no-scrolling?
              glyph-matrix-tab-line? glyph-matrix-header-line?
              glyph-matrix-buffer glyph-matrix-begv glyph-matrix-zv
              set-glyph-matrix-no-scrolling!
              clear-glyph-row clear-glyph-matrix clear-glyph-matrix-rows
              assign-row))
(test-begin "schemacs_editor_glyph_struct")

(test-equal "a glyph's character is an integer code point"
  65 (%glyph-char (make-glyph 65 3 9 glyph-type-char #f 0)))

(let ((g (make-glyph 65 3 9 glyph-type-char #f 0)))
  (test-equal "the carried Emacs fields default to zero/nil"
    (list 0 #f 65 3 9 0 0 0 #t #f 0 glyph-type-char)
    (list (glyph-charpos g) (glyph-object g) (%glyph-char g)
          (glyph-face-id g) (glyph-pixel-width g)
          (glyph-ascent g) (glyph-descent g) (glyph-voffset g)
          (glyph-multibyte? g) (glyph-padding? g) 0 (glyph-type g)))
  (set-glyph-charpos! g 7)
  (set-glyph-object! g 'buffer)
  (test-equal "charpos and object are writable"
    (list 7 'buffer)
    (list (glyph-charpos g) (glyph-object g))))

(test-assert "glyphs compare by character, face, frame and padding"
  (and (glyph-equal? (make-glyph 65 3 9 glyph-type-char #f 0)
                     (make-glyph 65 3 9 glyph-type-char #f 0))
       (not (glyph-equal? (make-glyph 65 3 9 glyph-type-char #f 0)
                          (make-glyph 66 3 9 glyph-type-char #f 0)))
       (glyph-char-and-face-equal?
        (make-glyph 65 3 9 glyph-type-char #f 0)
        (make-glyph 65 3 9 glyph-type-char #f 0))))

(test-equal "glyph-char->string converts code points at the backend boundary"
  (list "A" "�" "�")
  (list (glyph-char->string 65)
        (glyph-char->string #x3FFFE9)
        (glyph-char->string #xD800)))

(test-equal "row carries Emacs's glyph_row fields and area vectors"
  (list 9 11 0 0 5 9 0
        (list 0 2 0 0)
        #t 4)
  (let* ((text (vector (make-glyph 65 1 9 glyph-type-char #f 0)
                       (make-glyph 66 1 9 glyph-type-char #f 0)))
         (row (make-glyph-row text 2 1 2 18 9 11 5 9 #f)))
    (list (glyph-row-phys-ascent row) (glyph-row-phys-height row)
          (glyph-row-extra-line-spacing row)
          (glyph-row-extra-line-spacing-above row)
          (glyph-row-minpos row) (glyph-row-maxpos row)
          (glyph-row-continuation-lines-width row)
          (map (lambda (a) (glyph-row-used row a)) '(0 1 2 3))
          (eq? text (glyph-row-glyphs row))
          (vector-length (glyph-row-glyphs-areas row)))))

(let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
  (set-glyph-row-continuation-lines-width! row 7)
  (test-assert "continuation-lines-width drives MATRIX_ROW_CONTINUATION_LINE_P"
    (and (glyph-row-continuation-line? row)
         (= 7 (glyph-row-continuation-lines-width row))))
  (set-glyph-row-continuation-line! row #f)
  (test-equal "the bridge boolean setter clears the width"
    (list 0 #f)
    (list (glyph-row-continuation-lines-width row)
          (glyph-row-continuation-line? row)))
  (set-glyph-row-continuation-line! row #t)
  (test-equal "word wrap" 1 (glyph-row-continuation-lines-width row)))

(test-assert "row areas compare independently in row-equal?"
  (let* ((g (make-glyph 65 1 9 glyph-type-char #f 0))
         (a (make-glyph-row (vector g) 1 0 0 9 9 1 1 1 #f))
         (b (make-glyph-row (vector g) 1 0 0 9 9 1 1 1 #f))
         (c (make-glyph-row (vector g) 1 0 0 9 9 1 1 1 #f)))
    (set-glyph-row-hash! a 7)
    (set-glyph-row-hash! b 7)
    (set-glyph-row-hash! c 7)
    (set-glyph-row-glyphs! c (vector g) glyph-area-right-margin)
    (set-glyph-row-used! c 1 glyph-area-right-margin)
    (list (row-equal? a b)
          (row-equal? a c))))

(let* ((g (make-glyph 65 1 9 glyph-type-char #f 0))
       (row (make-glyph-row (vector g) 1 1 2 18 9 11 5 9 #t)))
  (set-glyph-row-used! row 3 glyph-area-right-margin)
  (set-glyph-row-mode-line! row #t)
  (set-glyph-row-phys-height! row 13)
  (clear-glyph-row row)
  (test-equal "clear-glyph-row zeroes every field except the glyph storage"
    (list 0 0 0 0 0 0 0 0 0 #f #f (list 0 0 0 0) 1)
    (list (glyph-row-used row) (glyph-row-x row) (glyph-row-y row)
          (glyph-row-height row) (glyph-row-phys-height row)
          (display-pos-pos (glyph-row-start row)) (glyph-row-minpos row)
          (glyph-row-continuation-lines-width row)
          (glyph-row-left-fringe-bitmap row)
          (glyph-row-left-margin-text row)
          (glyph-row-right-margin-text row)
          (map (lambda (a) (glyph-row-used row a)) '(0 1 2 3))
          (vector-length (glyph-row-glyphs row)))))

(test-equal "a glyph matrix carries Emacs's glyph_matrix fields"
  (list #t 2 3 2 3 0 0 2 3 0 0 0 0 0 0 0 #f #f #f #f 0 0)
  (let ((m (make-glyph-matrix (vector (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)
                                       (make-glyph-row (vector) 0 0 0 0 0 0 2 2 #f))
                              2 3)))
    (list (glyph-matrix? m)
          (glyph-matrix-rows-allocated m)
          (glyph-matrix-nrows m)
          (glyph-matrix-width m)
          (glyph-matrix-height m)
          (glyph-matrix-matrix-x m) (glyph-matrix-matrix-y m)
          (glyph-matrix-matrix-w m) (glyph-matrix-matrix-h m)
          (glyph-matrix-window-pixel-left m)
          (glyph-matrix-window-pixel-top m)
          (glyph-matrix-window-height m)
          (glyph-matrix-window-width m)
          (glyph-matrix-window-vscroll m)
          (glyph-matrix-left-margin-glyphs m)
          (glyph-matrix-right-margin-glyphs m)
          (glyph-matrix-no-scrolling? m)
          (glyph-matrix-tab-line? m)
          (glyph-matrix-header-line? m)
          (glyph-matrix-buffer m)
          (glyph-matrix-begv m)
          (glyph-matrix-zv m))))

(let* ((g1 (vector (make-glyph 65 1 9 glyph-type-char #f 0)))
       (r1 (make-glyph-row g1 1 1 2 9 9 10 5 9 #f))
       (r2 (make-glyph-row (vector) 0 3 4 9 9 10 6 9 #t))
       (m (make-glyph-matrix (vector r1 r2) 1 2)))
  (set-glyph-row-enabled! r1 #t)
  (set-glyph-row-enabled! r2 #t)
  (set-glyph-row-used! r1 1)
  (set-glyph-matrix-no-scrolling! m #t)
  (clear-glyph-matrix m)
  (test-assert "clear-glyph-matrix clears only enabled_p and no_scrolling_p"
    (list (glyph-row-enabled? r1) (glyph-row-enabled? r2)
          (glyph-row-used r1) (display-pos-pos (glyph-row-start r1))
          (glyph-matrix-no-scrolling? m)))
  (set-glyph-row-enabled! r1 #t)
  (set-glyph-row-enabled! r2 #t)
  (assign-row r2 r1)
  (test-equal "assign-row copies from x onward and swaps storage"
    (list 1 2 #t 5 (vector-length (glyph-row-glyphs r2)) 1
          0)
    (list (glyph-row-x r2) (glyph-row-y r2) (glyph-row-enabled? r2)
          (display-pos-pos (glyph-row-start r2))
          (vector-length (glyph-row-glyphs r2))
          (glyph-row-used r2) (glyph-row-used r1))))

(test-end "schemacs_editor_glyph_struct")
