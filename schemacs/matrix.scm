(define-library (schemacs matrix)
  ;; This library mirrors GNU Emacs's `struct glyph_matrix` and the
  ;; update machinery of `src/dispnew.c` that operates on a pair of them:
  ;; `update_window` (`:4400`), `row_equal_p` (`:1272`) and
  ;; `assign_row`/`swap_glyph_pointers` (`:1009`, `:1035`).
  ;;
  ;; **The idea is one sentence**: a window keeps the rows it has already
  ;; drawn (`current-matrix`) and a redisplay builds the rows it wants
  ;; (`desired-matrix`); the update walks the two together and emits only
  ;; the rows that differ. A cursor move changes one glyph in one row, so
  ;; a cursor move costs one glyph.
  ;;
  ;; What that needs from the rest of the editor:
  ;;
  ;;   * rows are made of `<glyph>` records with the face *already* an
  ;;     integer (see `(schemacs glyph)`) - which is what makes a
  ;;     row cheap to compare and cheap to draw;
  ;;   * the frame's surface is **not** cleared between frames, because a
  ;;     row that was not re-drawn is still on it. That is the piece whose
  ;;     absence made a redraw-skip impossible before.
  ;;
  ;; Both matrices live on the window, as they do in `struct window`
  ;; (`window.h`), and are adjusted when the window's size changes.
  ;;--------------------------------------------------------------

  (import (scheme base)
          ;; `caddr` is not resolved through `(scheme base)` by the
          ;; library compiler, as elsewhere in this tree.
          (only (guile) caddr)
          (schemacs glyph)
          ;; `increment_row_positions` tests BUFFERP on a glyph's object.
          (only (schemacs buffer) bufferp))

  (export
   <glyph-matrix> make-glyph-matrix glyph-matrix?
   glyph-matrix-pool set-glyph-matrix-pool!
   glyph-matrix-rows set-glyph-matrix-rows!
   glyph-matrix-rows-allocated set-glyph-matrix-rows-allocated!
   glyph-matrix-nrows set-glyph-matrix-nrows!
   glyph-matrix-matrix-x set-glyph-matrix-matrix-x!
   glyph-matrix-matrix-y set-glyph-matrix-matrix-y!
   glyph-matrix-matrix-w set-glyph-matrix-matrix-w!
   glyph-matrix-matrix-h set-glyph-matrix-matrix-h!
   glyph-matrix-window-pixel-left set-glyph-matrix-window-pixel-left!
   glyph-matrix-window-pixel-top set-glyph-matrix-window-pixel-top!
   glyph-matrix-window-height set-glyph-matrix-window-height!
   glyph-matrix-window-width set-glyph-matrix-window-width!
   glyph-matrix-window-vscroll set-glyph-matrix-window-vscroll!
   glyph-matrix-left-margin-glyphs set-glyph-matrix-left-margin-glyphs!
   glyph-matrix-right-margin-glyphs set-glyph-matrix-right-margin-glyphs!
   glyph-matrix-no-scrolling? set-glyph-matrix-no-scrolling!
   glyph-matrix-tab-line? set-glyph-matrix-tab-line!
   glyph-matrix-header-line? set-glyph-matrix-header-line!
   glyph-matrix-buffer set-glyph-matrix-buffer!
   glyph-matrix-begv set-glyph-matrix-begv!
   glyph-matrix-zv set-glyph-matrix-zv!
   ;; Emacs's `matrix_w`/`matrix_h`, under the bridge's names
   glyph-matrix-width set-glyph-matrix-width!
   glyph-matrix-height set-glyph-matrix-height!
   glyph-matrix-row glyph-matrix-row-ref
   adjust-glyph-matrix
   clear-glyph-matrix clear-glyph-matrix-rows clear-glyph-matrix-row
   clear-glyph-row
   ;; the update, `update_window`
   matrix-diff-rows assign-row matrix-mark-current!
   ;; `dispnew.c`'s row/position movers
   reverse-rows! rotate-matrix
   increment-row-positions increment-matrix-positions
   ;; `w->current_matrix` / `w->desired_matrix` on a window
   window-current-matrix window-desired-matrix
   set-window-current-matrix! set-window-desired-matrix!
   ensure-window-matrices!)

  (begin

    ;;----------------------------------------------------------------
    ;; `struct glyph_matrix`
    ;;----------------------------------------------------------------
    ;;
    ;; The C's fields, and what each is here:
    ;;
    ;;   rows            a vector of `<glyph-row>`
    ;;   rows-allocated  its length
    ;;   nrows           how many the window uses
    ;;   matrix-w, matrix-h
    ;;                   the grid, in cells
    ;;
    ;; Not carried: `pool` (the C allocates glyphs from a shared arena so
    ;; that a `memcpy` of a pool is a whole frame's worth of glyphs; a
    ;; Scheme vector of records needs no arena), the `matrix_x/y` origin
    ;; within a frame matrix (this tree has one matrix per *window*, never
    ;; a frame matrix), the `window_pixel_*` and vscroll bookkeeping
    ;; (`adjust_glyph_matrix` uses it to reuse rows; here the matrices are
    ;; simply resized), the marginal-area counts (no margins), and the
    ;; `no_scrolling_p`/`tab_line_p`/`header_line_p` flags, none of which
    ;; this redisplay consults.

    (define-record-type <glyph-matrix>
      ;; GNU Emacs's `struct glyph_matrix` (`dispextern.h:795`) in the
      ;; C's order. `rows` is the Scheme vector of `<glyph-row>` (the
      ;; C's pointer into the pool); `pool` is not used here because
      ;; each row owns its vector. The `window-*`, marginal-area and
      ;; flag fields are state for `adjust_glyph_matrix` and
      ;; `update_window`; the bridge preserves them, and Phase 3's
      ;; `dispnew.c` port consumes them.
      (%make-glyph-matrix
       pool rows rows-allocated nrows
       matrix-x matrix-y matrix-w matrix-h
       window-pixel-left window-pixel-top window-height window-width
       window-vscroll left-margin-glyphs right-margin-glyphs
       no-scrolling tab-line header-line buffer begv zv)
      glyph-matrix?
      (pool glyph-matrix-pool set-glyph-matrix-pool!)
      (rows glyph-matrix-rows set-glyph-matrix-rows!)
      (rows-allocated glyph-matrix-rows-allocated
                      set-glyph-matrix-rows-allocated!)
      (nrows glyph-matrix-nrows set-glyph-matrix-nrows!)
      (matrix-x glyph-matrix-matrix-x set-glyph-matrix-matrix-x!)
      (matrix-y glyph-matrix-matrix-y set-glyph-matrix-matrix-y!)
      (matrix-w glyph-matrix-matrix-w set-glyph-matrix-matrix-w!)
      (matrix-h glyph-matrix-matrix-h set-glyph-matrix-matrix-h!)
      (window-pixel-left glyph-matrix-window-pixel-left
                         set-glyph-matrix-window-pixel-left!)
      (window-pixel-top glyph-matrix-window-pixel-top
                        set-glyph-matrix-window-pixel-top!)
      (window-height glyph-matrix-window-height
                     set-glyph-matrix-window-height!)
      (window-width glyph-matrix-window-width
                    set-glyph-matrix-window-width!)
      (window-vscroll glyph-matrix-window-vscroll
                      set-glyph-matrix-window-vscroll!)
      (left-margin-glyphs glyph-matrix-left-margin-glyphs
                          set-glyph-matrix-left-margin-glyphs!)
      (right-margin-glyphs glyph-matrix-right-margin-glyphs
                           set-glyph-matrix-right-margin-glyphs!)
      ;; Field names carry no `?`; the accessors do.
      (no-scrolling glyph-matrix-no-scrolling?
                    set-glyph-matrix-no-scrolling!)
      (tab-line glyph-matrix-tab-line? set-glyph-matrix-tab-line!)
      (header-line glyph-matrix-header-line? set-glyph-matrix-header-line!)
      (buffer glyph-matrix-buffer set-glyph-matrix-buffer!)
      (begv glyph-matrix-begv set-glyph-matrix-begv!)
      (zv glyph-matrix-zv set-glyph-matrix-zv!))

    (define (make-glyph-matrix rows width height)
      ;; The bridge constructor: the schema tests build a matrix of ROWS
      ;; directly. `rows_allocated` is the vector length, `nrows`/`matrix_h`
      ;; are HEIGHT, `matrix_w` is WIDTH, and every Emacs window/origin
      ;; field starts zero/empty as in `make_glyph_matrix`.
      (%make-glyph-matrix #f rows (vector-length rows) height
                          0 0 width height
                          0 0 0 0 0 0 0
                          #f #f #f #f 0 0))

    (define (glyph-matrix-width matrix)
      (glyph-matrix-matrix-w matrix))

    (define (set-glyph-matrix-width! matrix width)
      (set-glyph-matrix-matrix-w! matrix width))

    (define (glyph-matrix-height matrix)
      (glyph-matrix-matrix-h matrix))

    (define (set-glyph-matrix-height! matrix height)
      (set-glyph-matrix-matrix-h! matrix height))

    (define (glyph-matrix-row-ref matrix n)
      ;; `MATRIX_ROW (matrix, n)` (`dispextern.h:1163`) - the row, or #f
      ;; when the matrix has no such row. The C's debug build asserts;
      ;; this answers #f, which every caller here treats the same way the
      ;; C's bounds check does.
      ;;--------------------------------------------------------------
      (and matrix
           (>= n 0)
           (< n (vector-length (glyph-matrix-rows matrix)))
           (vector-ref (glyph-matrix-rows matrix) n)))

    (define glyph-matrix-row glyph-matrix-row-ref)

    (define (blank-row n)
      ;; A row with nowhere to be and nothing on it: the C's
      ;; `clear_glyph_row` over a row that `adjust_glyph_matrix` has just
      ;; made.
      ;;--------------------------------------------------------------
      (make-glyph-row (vector) 0 0 0 0 0 1 n n #f))

    (define (adjust-glyph-matrix matrix width height)
      ;; GNU Emacs's `adjust_glyph_matrix` (`dispnew.c:361`), the parts
      ;; that do not depend on a window: enlarge the row vector, keep the
      ;; existing row objects, set `rows_allocated`, `nrows`, `matrix_w`
      ;; and `matrix_h`. The C also lays the rows out in a frame pool and
      ;; records the window's pixel geometry; this tree's matrices own
      ;; one vector per row and the window state is carried on the matrix
      ;; for Phase 3.
      ;;--------------------------------------------------------------
      (let* ((old (glyph-matrix-rows matrix))
             (old-n (if old (vector-length old) 0))
             (new (make-vector height #f)))
        (let loop ((i 0))
          (when (< i height)
            (vector-set! new i
                         (if (< i old-n) (vector-ref old i) (blank-row i)))
            (loop (+ i 1))))
        (set-glyph-matrix-rows! matrix new)
        (set-glyph-matrix-rows-allocated! matrix height)
        (set-glyph-matrix-nrows! matrix height)
        (set-glyph-matrix-matrix-w! matrix width)
        (set-glyph-matrix-matrix-h! matrix height)))

    (define (clear-glyph-row row)
      ;; GNU Emacs's `clear_glyph_row` (`dispnew.c:889`): zero everything
      ;; after the glyph pointers. The row keeps its glyph vector so
      ;; `prepare_desired_row` writes into the same storage.
      ;;--------------------------------------------------------------
      ;; `clear_glyph_row` memsets the whole `used[1 + LAST_AREA]` array.
      (let loop ((area 0))
        (when (< area 4)
          (set-glyph-row-used! row 0 area)
          (loop (+ area 1))))
      (set-glyph-row-hash! row 0)
      (set-glyph-row-x! row 0)
      (set-glyph-row-y! row 0)
      (set-glyph-row-pixel-width! row 0)
      (set-glyph-row-ascent! row 0)
      (set-glyph-row-height! row 0)
      (set-glyph-row-phys-ascent! row 0)
      (set-glyph-row-phys-height! row 0)
      (set-glyph-row-visible-height! row 0)
      (set-glyph-row-extra-line-spacing! row 0)
      (set-glyph-row-extra-line-spacing-above! row 0)
      (set-glyph-row-start! row (make-display-pos 0 -1 -1 -1))
      (set-glyph-row-end! row (make-display-pos 0 -1 -1 -1))
      (set-glyph-row-minpos! row 0)
      (set-glyph-row-maxpos! row 0)
      (set-glyph-row-overlay-arrow-bitmap! row 0)
      (set-glyph-row-left-user-fringe-bitmap! row 0)
      (set-glyph-row-right-user-fringe-bitmap! row 0)
      (set-glyph-row-left-fringe-bitmap! row 0)
      (set-glyph-row-right-fringe-bitmap! row 0)
      (set-glyph-row-left-user-fringe-face! row #f)
      (set-glyph-row-right-user-fringe-face! row #f)
      (set-glyph-row-left-fringe-face! row #f)
      (set-glyph-row-right-fringe-face! row #f)
      (set-glyph-row-left-fringe-offset! row 0)
      (set-glyph-row-right-fringe-offset! row 0)
      (set-glyph-row-fringe-bitmap-periodic! row #f)
      (set-glyph-row-redraw-fringe-bitmaps! row #f)
      (set-glyph-row-enabled! row #f)
      (set-glyph-row-truncated-on-left! row #f)
      (set-glyph-row-truncated-on-right! row #f)
      (set-glyph-row-continued! row #f)
      (set-glyph-row-displays-text! row #f)
      (set-glyph-row-ends-at-zv! row #f)
      (set-glyph-row-fill-line! row #f)
      (set-glyph-row-indicate-empty-line! row #f)
      (set-glyph-row-contains-overlapping-glyphs! row #f)
      (set-glyph-row-full-width! row #f)
      (set-glyph-row-mode-line! row #f)
      (set-glyph-row-tab-line! row #f)
      (set-glyph-row-overlapped! row #f)
      (set-glyph-row-ends-in-middle-of-char! row #f)
      (set-glyph-row-starts-in-middle-of-char! row #f)
      (set-glyph-row-overlapping! row #f)
      (set-glyph-row-mouse-face! row #f)
      (set-glyph-row-ends-in-newline-from-string! row #f)
      (set-glyph-row-exact-window-width-line! row #f)
      (set-glyph-row-cursor-in-fringe! row #f)
      (set-glyph-row-ends-in-ellipsis! row #f)
      (set-glyph-row-indicate-bob! row #f)
      (set-glyph-row-indicate-top-line! row #f)
      (set-glyph-row-indicate-eob! row #f)
      (set-glyph-row-indicate-bottom-line! row #f)
      (set-glyph-row-reversed! row #f)
      (set-glyph-row-stipple! row #f)
      (set-glyph-row-continuation-lines-width! row 0)
      (set-glyph-row-left-margin-text! row #f)
      (set-glyph-row-right-margin-text! row #f))

    ;; `clear_glyph_row` under the name the matrix API already exported.
    (define clear-glyph-matrix-row clear-glyph-row)

    (define (clear-glyph-matrix-rows matrix start end)
      ;; GNU Emacs's `clear_glyph_matrix_rows` (`dispnew.c:720`): clear
      ;; only the enabled flags in the row range.
      ;;--------------------------------------------------------------
      (let ((rows (glyph-matrix-rows matrix)))
        (let loop ((i start))
          (when (< i end)
            (when (< i (vector-length rows))
              (set-glyph-row-enabled! (vector-ref rows i) #f))
            (loop (+ i 1))))))

    (define (clear-glyph-matrix matrix)
      ;; GNU Emacs's `clear_glyph_matrix` (`dispnew.c:735`): clear the
      ;; enabled flags and reset `no_scrolling_p`. A desired row is
      ;; cleared for real by `prepare_desired_row` when it is built.
      ;;--------------------------------------------------------------
      (when matrix
        (clear-glyph-matrix-rows matrix 0 (glyph-matrix-nrows matrix))
        (set-glyph-matrix-no-scrolling! matrix #f)))

    ;;----------------------------------------------------------------
    ;; The update - `assign_row` and `swap_glyph_pointers`
    ;;----------------------------------------------------------------

    (define (assign-row current desired)
      ;; GNU Emacs's `assign_row` (`dispnew.c:1035`): swap the glyph
      ;; storage, `used` and `hash`, then copy every field from `x`
      ;; onward (`copy_row_except_pointers`, `dispnew.c:1018`).
      ;;--------------------------------------------------------------
      (let ((to-glyphs (glyph-row-glyphs-areas current))
            (from-glyphs (glyph-row-glyphs-areas desired))
            (to-used (glyph-row-used-areas current))
            (from-used (glyph-row-used-areas desired))
            (to-hash (glyph-row-hash current))
            (from-hash (glyph-row-hash desired)))
        (set-glyph-row-glyphs-areas! current from-glyphs)
        (set-glyph-row-glyphs-areas! desired to-glyphs)
        (set-glyph-row-used-areas! current from-used)
        (set-glyph-row-used-areas! desired to-used)
        (set-glyph-row-hash! current from-hash)
        (set-glyph-row-hash! desired to-hash))
      (set-glyph-row-x! current (glyph-row-x desired))
      (set-glyph-row-y! current (glyph-row-y desired))
      (set-glyph-row-pixel-width! current (glyph-row-pixel-width desired))
      (set-glyph-row-ascent! current (glyph-row-ascent desired))
      (set-glyph-row-height! current (glyph-row-height desired))
      (set-glyph-row-phys-ascent! current (glyph-row-phys-ascent desired))
      (set-glyph-row-phys-height! current (glyph-row-phys-height desired))
      (set-glyph-row-visible-height! current
                                     (glyph-row-visible-height desired))
      (set-glyph-row-extra-line-spacing!
       current (glyph-row-extra-line-spacing desired))
      (set-glyph-row-extra-line-spacing-above!
       current (glyph-row-extra-line-spacing-above desired))
      (set-glyph-row-start! current (copy-display-pos (glyph-row-start desired)))
      (set-glyph-row-end! current (copy-display-pos (glyph-row-end desired)))
      (set-glyph-row-minpos! current (glyph-row-minpos desired))
      (set-glyph-row-maxpos! current (glyph-row-maxpos desired))
      (set-glyph-row-overlay-arrow-bitmap!
       current (glyph-row-overlay-arrow-bitmap desired))
      (set-glyph-row-left-user-fringe-bitmap!
       current (glyph-row-left-user-fringe-bitmap desired))
      (set-glyph-row-right-user-fringe-bitmap!
       current (glyph-row-right-user-fringe-bitmap desired))
      (set-glyph-row-left-fringe-bitmap!
       current (glyph-row-left-fringe-bitmap desired))
      (set-glyph-row-right-fringe-bitmap!
       current (glyph-row-right-fringe-bitmap desired))
      (set-glyph-row-left-user-fringe-face!
       current (glyph-row-left-user-fringe-face desired))
      (set-glyph-row-right-user-fringe-face!
       current (glyph-row-right-user-fringe-face desired))
      (set-glyph-row-left-fringe-face!
       current (glyph-row-left-fringe-face desired))
      (set-glyph-row-right-fringe-face!
       current (glyph-row-right-fringe-face desired))
      (set-glyph-row-left-fringe-offset!
       current (glyph-row-left-fringe-offset desired))
      (set-glyph-row-right-fringe-offset!
       current (glyph-row-right-fringe-offset desired))
      (set-glyph-row-fringe-bitmap-periodic!
       current (glyph-row-fringe-bitmap-periodic? desired))
      (set-glyph-row-redraw-fringe-bitmaps!
       current (glyph-row-redraw-fringe-bitmaps? desired))
      (set-glyph-row-enabled! current (glyph-row-enabled? desired))
      (set-glyph-row-truncated-on-left!
       current (glyph-row-truncated-on-left? desired))
      (set-glyph-row-truncated-on-right!
       current (glyph-row-truncated-on-right? desired))
      (set-glyph-row-continued! current (glyph-row-continued? desired))
      (set-glyph-row-displays-text!
       current (glyph-row-displays-text? desired))
      (set-glyph-row-ends-at-zv! current (glyph-row-ends-at-zv? desired))
      (set-glyph-row-fill-line! current (glyph-row-fill-line? desired))
      (set-glyph-row-indicate-empty-line!
       current (glyph-row-indicate-empty-line? desired))
      (set-glyph-row-contains-overlapping-glyphs!
       current (glyph-row-contains-overlapping-glyphs? desired))
      (set-glyph-row-full-width! current (glyph-row-full-width? desired))
      (set-glyph-row-mode-line! current (glyph-row-mode-line? desired))
      (set-glyph-row-tab-line! current (glyph-row-tab-line? desired))
      (set-glyph-row-overlapped! current (glyph-row-overlapped? desired))
      (set-glyph-row-ends-in-middle-of-char!
       current (glyph-row-ends-in-middle-of-char? desired))
      (set-glyph-row-starts-in-middle-of-char!
       current (glyph-row-starts-in-middle-of-char? desired))
      (set-glyph-row-overlapping! current (glyph-row-overlapping? desired))
      (set-glyph-row-mouse-face! current (glyph-row-mouse-face? desired))
      (set-glyph-row-ends-in-newline-from-string!
       current (glyph-row-ends-in-newline-from-string? desired))
      (set-glyph-row-exact-window-width-line!
       current (glyph-row-exact-window-width-line? desired))
      (set-glyph-row-cursor-in-fringe!
       current (glyph-row-cursor-in-fringe? desired))
      (set-glyph-row-ends-in-ellipsis!
       current (glyph-row-ends-in-ellipsis? desired))
      (set-glyph-row-indicate-bob! current (glyph-row-indicate-bob? desired))
      (set-glyph-row-indicate-top-line!
       current (glyph-row-indicate-top-line? desired))
      (set-glyph-row-indicate-eob! current (glyph-row-indicate-eob? desired))
      (set-glyph-row-indicate-bottom-line!
       current (glyph-row-indicate-bottom-line? desired))
      (set-glyph-row-reversed! current (glyph-row-reversed? desired))
      (set-glyph-row-stipple! current (glyph-row-stipple? desired))
      (set-glyph-row-continuation-lines-width!
       current (glyph-row-continuation-lines-width desired))
      (set-glyph-row-left-margin-text!
       current (glyph-row-left-margin-text desired))
      (set-glyph-row-right-margin-text!
       current (glyph-row-right-margin-text desired)))

    (define (reverse-rows! matrix start end)
      ;; GNU Emacs's `reverse_rows` (`dispnew.c:646`): reverse the rows
      ;; in [START, END) - swapping the row records in the matrix's row
      ;; vector, which is the C's struct assignment through `temp`.
      ;;--------------------------------------------------------------
      (let ((rows (glyph-matrix-rows matrix)))
        (let loop ((i start) (j (- end 1)))
          (when (< i j)
            (let ((tmp (vector-ref rows i)))
              (vector-set! rows i (vector-ref rows j))
              (vector-set! rows j tmp))
            (loop (+ i 1) (- j 1))))))

    (define (rotate-matrix matrix first last by)
      ;; GNU Emacs's `rotate_matrix` (`dispnew.c:678`): rotate rows
      ;; FIRST .. LAST-1 by BY positions; negative BY rotates towards
      ;; lower indices (up), positive towards higher (down). Kernighan's
      ;; three-reversal construction, as the C has it.
      ;;--------------------------------------------------------------
      (cond
       ((< by 0)
        (let ((n (- by)))
          (reverse-rows! matrix first (+ first n))
          (reverse-rows! matrix (+ first n) last)
          (reverse-rows! matrix first last)))
       ((> by 0)
        (reverse-rows! matrix (- last by) last)
        (reverse-rows! matrix first (- last by))
        (reverse-rows! matrix first last))))

    (define (increment-row-positions row delta delta-bytes)
      ;; GNU Emacs's `increment_row_positions` (`dispnew.c:931`): add
      ;; DELTA to the row's start and end positions and to the charpos of
      ;; every glyph that came from a buffer. Byte positions are not
      ;; carried here, so DELTA-BYTES is ignored (named departure).
      ;;--------------------------------------------------------------
      (set-display-pos-pos! (glyph-row-start row)
                            (+ (display-pos-pos (glyph-row-start row))
                               delta))
      (set-display-pos-pos! (glyph-row-end row)
                            (+ (display-pos-pos (glyph-row-end row))
                               delta))
      ;; GNU Emacs's `MATRIX_ROW_START_CHARPOS`/`END_CHARPOS` are
      ;; `row->minpos`/`row->maxpos` (`dispextern.h:1212`, `:1220`), a
      ;; separate pair from `row->start.pos`/`end.pos`; the C's
      ;; `increment_row_positions` moves both pairs.
      (set-glyph-row-minpos! row (+ (glyph-row-minpos row) delta))
      (set-glyph-row-maxpos! row (+ (glyph-row-maxpos row) delta))
      (when (glyph-row-enabled? row)
        (let area-loop ((area 0))
          (when (< area 4)
            (let* ((vec (glyph-row-glyphs row area))
                   (used (glyph-row-used row area)))
              (let glyph-loop ((i 0))
                (when (< i used)
                  (let ((g (vector-ref vec i)))
                    (when (and (bufferp (glyph-object g))
                               (> (glyph-charpos g) 0))
                      (set-glyph-charpos! g (+ (glyph-charpos g) delta))))
                  (glyph-loop (+ i 1)))))
            (area-loop (+ area 1))))
        ;; Capture the case of rows displaying a line end.
        (when (and (= (glyph-row-used row glyph-area-text) 0)
                   (glyph-row-displays-text? row))
          (let* ((vec (glyph-row-glyphs row glyph-area-text)))
            (when (> (vector-length vec) 0)
              (set-glyph-charpos! (vector-ref vec 0)
                                  (+ (glyph-charpos (vector-ref vec 0))
                                     delta)))))))

    (define (increment-matrix-positions matrix start end delta delta-bytes)
      ;; GNU Emacs's `increment_matrix_positions` (`dispnew.c:702`).
      ;;--------------------------------------------------------------
      (let loop ((i start))
        (when (< i end)
          (increment-row-positions (glyph-matrix-row-ref matrix i)
                                   delta delta-bytes)
          (loop (+ i 1)))))

    (define (matrix-diff-rows current desired)
      ;; GNU Emacs's `update_window` (`dispnew.c:4400`) reduced to what it
      ;; decides: for each row, "does the desired row differ from the one
      ;; on the screen?" A row the C calls `enabled_p` in the desired
      ;; matrix is one that was built this redisplay; a desired row that
      ;; is *not* enabled has not been built and is the C's
      ;; `swap_glyph_pointers` case - it keeps what the screen shows.
      ;;
      ;; The answer is the list of row indices to draw, and it is the
      ;; whole of the performance win: a `C-n` changes the cursor cell and
      ;; the mode line, so this returns two or three indices out of
      ;; twenty-four instead of every row of every window.
      ;;--------------------------------------------------------------
      (let ((height (min (glyph-matrix-height desired)
                         (glyph-matrix-height current))))
        (let loop ((i 0) (out '()))
          (if (>= i height)
              (reverse out)
              (let ((d (glyph-matrix-row-ref desired i))
                    (c (glyph-matrix-row-ref current i)))
                (loop (+ i 1)
                      ;; `update_window_line` (`dispnew.c:4749`): "If rows
                      ;; are at different X or Y, or rows have different
                      ;; height, or the current row is marked invalid,
                      ;; write the entire line."
                      ;;
                      ;; **`!current_row->enabled_p` is the one that was
                      ;; missing**, and it is not a detail: a row the
                      ;; current matrix has never held compares *equal* to
                      ;; a blank desired row, so the diff skipped it and
                      ;; whatever was on the screen under it stayed. A
                      ;; window whose matrix grew - a window that took
                      ;; over the rows of one deleted beside it - kept the
                      ;; deleted window's text and mode line. Measured,
                      ;; `C-x C-b` then `q` left the buffer list on screen
                      ;; below the file, and the same for the completions
                      ;; window.
                      (if (and d c
                               (glyph-row-enabled? c)
                               (eqv? (glyph-row-ascent d)
                                     (glyph-row-ascent c))
                               (eqv? (glyph-row-height d)
                                     (glyph-row-height c))
                               (row-equal? c d))
                          out
                          (cons i out))))))))

    (define (matrix-mark-current! current desired)
      ;; After a row has been drawn, the current matrix holds it - the C's
      ;; `assign_row` at the end of `update_window`'s per-row branch, and
      ;; its `current_row->enabled_p = true` (`dispnew.c:2865`).
      ;;--------------------------------------------------------------
      (let ((height (min (glyph-matrix-height desired)
                         (glyph-matrix-height current))))
        (let loop ((i 0))
          (when (< i height)
            (let ((d (glyph-matrix-row-ref desired i))
                  (c (glyph-matrix-row-ref current i)))
              (when (and d c (glyph-row-enabled? d))
                (assign-row c d)))
            (loop (+ i 1))))))

    ;;----------------------------------------------------------------
    ;; The two matrices on a window
    ;;----------------------------------------------------------------
    ;;
    ;; `w->current_matrix` and `w->desired_matrix` are fields of `struct
    ;; window` (`window.h`). This tree's `<window>` is a record in
    ;; `(schemacs frame)`, which is *below* this library - the
    ;; redisplay is built on the frame, not the other way round - so the
    ;; pair lives in a table here, keyed by the window. That is a
    ;; placement departure and it is named where it is made: the C keeps
    ;; them on the window because there is nowhere else to put them, and
    ;; a table keyed by the window is the same state with the same
    ;; lifetime.

    (define *window-matrices* (make-parameter '()))
    ;; ^ `((WINDOW CURRENT DESIRED) ...)`

    (define (window-matrix-entry window)
      (let loop ((rest (*window-matrices*)))
        (cond ((null? rest) #f)
              ((eq? (caar rest) window) (car rest))
              (else (loop (cdr rest))))))

    (define (window-current-matrix window)
      (let ((e (window-matrix-entry window)))
        (and e (cadr e))))

    (define (window-desired-matrix window)
      (let ((e (window-matrix-entry window)))
        (and e (caddr e))))

    (define (set-window-current-matrix! window m)
      (let ((e (window-matrix-entry window)))
        (if e
            (set-car! (cdr e) m)
            (*window-matrices*
             (cons (list window m #f) (*window-matrices*))))))

    (define (set-window-desired-matrix! window m)
      (let ((e (window-matrix-entry window)))
        (if e
            (set-car! (cddr e) m)
            (*window-matrices*
             (cons (list window #f m) (*window-matrices*))))))

    (define (ensure-window-matrices! window width height)
      ;; The C's `ensure_glyphs_for_window` (`dispnew.c:1829`): give WINDOW
      ;; its pair of matrices, sized WIDTH by HEIGHT, making them the first
      ;; time and resizing them after. A window that keeps its size keeps
      ;; its matrices, which is what lets the next redisplay skip rows.
      ;;--------------------------------------------------------------
      (let ((current (window-current-matrix window))
            (desired (window-desired-matrix window)))
        (if current
            (begin
              (unless (and (= width (glyph-matrix-width current))
                           (= height (glyph-matrix-height current)))
                (adjust-glyph-matrix current width height)
                (adjust-glyph-matrix desired width height))
              current)
            (let ((c (make-glyph-matrix (vector) 0 0))
                  (d (make-glyph-matrix (vector) 0 0)))
              (adjust-glyph-matrix c width height)
              (adjust-glyph-matrix d width height)
              (set-window-current-matrix! window c)
              (set-window-desired-matrix! window d)
              c))))

    ))
