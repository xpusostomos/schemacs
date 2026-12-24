(define-library (schemacs glyph)
  ;; This library mirrors GNU Emacs's `struct glyph` and `struct
  ;; glyph_row` from `src/dispextern.h`, and the comparison macros that
  ;; sit beside them - `GLYPH_EQUAL_P` and `GLYPH_CHAR_AND_FACE_EQUAL_P` -
  ;; with `row_equal_p` (`dispnew.c:1272`) built on top.
  ;;
  ;; **Why this exists at all.** The redisplay here used to draw straight
  ;; from the buffer: `draw-line!` walked a line's characters, worked out
  ;; each run's face and wrote it, every frame, for every window. That is
  ;; fine until a keystroke has to be cheap, because a keystroke redraws
  ;; everything - measured at 16-25 ms per key on a 5000-line file.
  ;;
  ;; Emacs is cheap for a structural reason, and these two records are the
  ;; whole of it: **each window keeps the rows it has already drawn, and a
  ;; redisplay builds the rows it wants and diffs them.** A row is an
  ;; array of glyphs whose face is already resolved to an integer, so
  ;; comparing two rows is a walk over fixed-size values and drawing one
  ;; is a walk over the same - no property lookup, no face merge, no
  ;; string building on the draw path. A cursor move then changes one
  ;; glyph and the redisplay emits one cell.
  ;;
  ;; The records carry Emacs's fields, in Emacs's order, minus the ones
  ;; that describe machinery this tree does not have - bidi, fringes,
  ;; images, xwidgets, margins - each named on the field it would be.
  ;;--------------------------------------------------------------

  (import (scheme base)
          ;; `inexact->exact` is Guile's, and a folded face's `:height`
          ;; can be a flonum.
          (only (guile) inexact->exact))

  (export
   ;; the C's enums, as far as this tree reaches
   glyph-type-char glyph-type-stretch
   glyph-area-any glyph-area-left-margin glyph-area-text
   glyph-area-right-margin glyph-area-last
   ;; `struct glyph`
   <glyph> make-glyph glyph?
   glyph-charpos set-glyph-charpos!
   glyph-object set-glyph-object!
   glyph-frame set-glyph-frame!
   glyph-pixel-width set-glyph-pixel-width!
   glyph-ascent set-glyph-ascent!
   glyph-descent set-glyph-descent!
   glyph-voffset set-glyph-voffset!
   glyph-type set-glyph-type!
   glyph-multibyte? set-glyph-multibyte!
   glyph-left-box-line? set-glyph-left-box-line!
   glyph-right-box-line? set-glyph-right-box-line!
   glyph-overlaps-vertically? set-glyph-overlaps-vertically!
   glyph-padding? set-glyph-padding!
   glyph-not-available? set-glyph-not-available!
   glyph-avoid-cursor? set-glyph-avoid-cursor!
   glyph-resolved-level set-glyph-resolved-level!
   glyph-bidi-type set-glyph-bidi-type!
   glyph-face-id set-glyph-face-id!
   glyph-font-type set-glyph-font-type!
   %glyph-char set-glyph-char!
   glyph-char->string
   ;; `GLYPH_EQUAL_P` and `GLYPH_CHAR_AND_FACE_EQUAL_P`
   glyph-equal? glyph-char-and-face-equal?
   ;; `enum draw_glyphs_face` and `for_overlaps` (`dispextern.h`)
   draw-normal-text draw-inverse-video draw-cursor draw-mouse-face
   draw-image-raised draw-image-sunken
   overlaps-pred overlaps-succ overlaps-both overlaps-erased-cursor
   ;; `struct glyph_string` (`dispextern.h:1362`)
   <glyph-string> make-glyph-string glyph-string?
   glyph-string-x set-glyph-string-x!
   glyph-string-y set-glyph-string-y!
   glyph-string-ybase set-glyph-string-ybase!
   glyph-string-width set-glyph-string-width!
   glyph-string-background-width set-glyph-string-background-width!
   glyph-string-height set-glyph-string-height!
   glyph-string-left-overhang set-glyph-string-left-overhang!
   glyph-string-right-overhang set-glyph-string-right-overhang!
   glyph-string-f set-glyph-string-f!
   glyph-string-w set-glyph-string-w!
   glyph-string-row set-glyph-string-row!
   glyph-string-area set-glyph-string-area!
   glyph-string-char2b set-glyph-string-char2b!
   glyph-string-nchars set-glyph-string-nchars!
   glyph-string-hl set-glyph-string-hl!
   glyph-string-face set-glyph-string-face!
   glyph-string-font set-glyph-string-font!
   glyph-string-extends-to-end-of-line?
   set-glyph-string-extends-to-end-of-line!
   glyph-string-background-filled?
   set-glyph-string-background-filled!
   glyph-string-font-not-found? set-glyph-string-font-not-found!
   glyph-string-stippled? set-glyph-string-stippled!
   glyph-string-for-overlaps set-glyph-string-for-overlaps!
   glyph-string-padding? set-glyph-string-padding!
   glyph-string-first-glyph set-glyph-string-first-glyph!
   glyph-string-clip-head set-glyph-string-clip-head!
   glyph-string-clip-tail set-glyph-string-clip-tail!
   glyph-string-next set-glyph-string-next!
   glyph-string-prev set-glyph-string-prev!
   glyph-string-glyph-range
   ;; `struct glyph_row`
   <glyph-row> make-glyph-row glyph-row?
   glyph-row-glyphs-areas glyph-row-used-areas
   set-glyph-row-glyphs-areas! set-glyph-row-used-areas!
   glyph-row-glyphs glyph-row-used
   set-glyph-row-glyphs! set-glyph-row-used!
   set-glyph-row-x! set-glyph-row-y! set-glyph-row-ascent!
   set-glyph-row-height! set-glyph-row-pixel-width!
   glyph-row-x glyph-row-y glyph-row-ascent glyph-row-height
   glyph-row-pixel-width
   glyph-row-hash set-glyph-row-hash!
   glyph-row-left-margin-text set-glyph-row-left-margin-text!
   glyph-row-right-margin-text set-glyph-row-right-margin-text!
   glyph-row-enabled? set-glyph-row-enabled!
   glyph-row-mode-line? set-glyph-row-mode-line!
   glyph-row-truncated-on-right? set-glyph-row-truncated-on-right!
   glyph-row-continued? set-glyph-row-continued!
   glyph-row-displays-text? set-glyph-row-displays-text!
   glyph-row-ends-at-zv? set-glyph-row-ends-at-zv!
   glyph-row-fill-line? set-glyph-row-fill-line!
   ;; `row->continuation_lines_width > 0` (`dispextern.h:1300`): this row
   ;; is a later screen line of a wrapped line. The left fringe's
   ;; continuation bitmap reads it.
   glyph-row-continuation-line? set-glyph-row-continuation-line!
   ;; `fringe.c`'s per-row state (`struct glyph_row`, `dispextern.h`):
   ;; which physical bitmap each fringe shows and the face and offset it
   ;; is drawn with; the user `left-fringe`/`right-fringe` display
   ;; property's bitmap; the overlay arrow; and the logical indicators
   ;; `update_window_fringes` sets from the buffer-boundary and
   ;; empty-line display options.
   glyph-row-visible-height set-glyph-row-visible-height!
   glyph-row-truncated-on-left? set-glyph-row-truncated-on-left!
   glyph-row-indicate-bob? set-glyph-row-indicate-bob!
   glyph-row-indicate-top-line? set-glyph-row-indicate-top-line!
   glyph-row-indicate-eob? set-glyph-row-indicate-eob!
   glyph-row-indicate-bottom-line? set-glyph-row-indicate-bottom-line!
   glyph-row-indicate-empty-line? set-glyph-row-indicate-empty-line!
   glyph-row-left-user-fringe-bitmap set-glyph-row-left-user-fringe-bitmap!
   glyph-row-right-user-fringe-bitmap set-glyph-row-right-user-fringe-bitmap!
   glyph-row-left-user-fringe-face set-glyph-row-left-user-fringe-face!
   glyph-row-right-user-fringe-face set-glyph-row-right-user-fringe-face!
   glyph-row-left-fringe-bitmap set-glyph-row-left-fringe-bitmap!
   glyph-row-right-fringe-bitmap set-glyph-row-right-fringe-bitmap!
   glyph-row-left-fringe-face set-glyph-row-left-fringe-face!
   glyph-row-right-fringe-face set-glyph-row-right-fringe-face!
   glyph-row-left-fringe-offset set-glyph-row-left-fringe-offset!
   glyph-row-right-fringe-offset set-glyph-row-right-fringe-offset!
   glyph-row-fringe-bitmap-periodic? set-glyph-row-fringe-bitmap-periodic!
   glyph-row-overlay-arrow-bitmap set-glyph-row-overlay-arrow-bitmap!
   glyph-row-redraw-fringe-bitmaps? set-glyph-row-redraw-fringe-bitmaps!
   glyph-row-cursor-in-fringe? set-glyph-row-cursor-in-fringe!
   glyph-row-start glyph-row-end
   set-glyph-row-start! set-glyph-row-end!
   glyph-row-minpos glyph-row-maxpos
   set-glyph-row-minpos! set-glyph-row-maxpos!
   glyph-row-phys-ascent glyph-row-phys-height
   set-glyph-row-phys-ascent! set-glyph-row-phys-height!
   glyph-row-extra-line-spacing set-glyph-row-extra-line-spacing!
   glyph-row-extra-line-spacing-above
   set-glyph-row-extra-line-spacing-above!
   glyph-row-contains-overlapping-glyphs?
   set-glyph-row-contains-overlapping-glyphs!
   glyph-row-full-width? set-glyph-row-full-width!
   glyph-row-tab-line? set-glyph-row-tab-line!
   glyph-row-overlapped? set-glyph-row-overlapped!
   glyph-row-ends-in-middle-of-char? set-glyph-row-ends-in-middle-of-char!
   glyph-row-starts-in-middle-of-char?
   set-glyph-row-starts-in-middle-of-char!
   glyph-row-overlapping? set-glyph-row-overlapping!
   glyph-row-mouse-face? set-glyph-row-mouse-face!
   glyph-row-ends-in-newline-from-string?
   set-glyph-row-ends-in-newline-from-string!
   glyph-row-exact-window-width-line?
   set-glyph-row-exact-window-width-line!
   glyph-row-ends-in-ellipsis? set-glyph-row-ends-in-ellipsis!
   glyph-row-reversed? set-glyph-row-reversed!
   glyph-row-stipple? set-glyph-row-stipple!
   glyph-row-continuation-lines-width
   set-glyph-row-continuation-lines-width!
   ;; `struct display_pos` (`dispextern.h:351`), character positions only
   <display-pos> make-display-pos display-pos? copy-display-pos
   display-pos-pos set-display-pos-pos!
   display-pos-overlay-string-index set-display-pos-overlay-string-index!
   display-pos-string-pos set-display-pos-string-pos!
   display-pos-dpvec-index set-display-pos-dpvec-index!
   ;; `row_equal_p` and the hash it compares first
   row-equal? row-content-equal? row-hash
   glyph-row-for-charpos-p)

  (begin

    ;;----------------------------------------------------------------
    ;; The C's two enums
    ;;----------------------------------------------------------------
    ;;
    ;; `enum glyph_type` (`dispextern.h:431`) has six members and this
    ;; has one. `CHAR_GLYPH` is a character; the other five are
    ;; `COMPOSITE_GLYPH` (a composed sequence), `GLYPHLESS_GLYPH` (a
    ;; character no font has), `IMAGE_GLYPH`, `STRETCH_GLYPH` and
    ;; `XWIDGET_GLYPH`, and this redisplay draws none of them - there is
    ;; no composition table, no image support and no widget. The field is
    ;; kept anyway because `GLYPH_EQUAL_P` compares it first, and because
    ;; a future glyph kind has somewhere to go.
    ;;
    ;; `enum glyph_row_area` (`dispextern.h:881`): ANY_AREA is -1,
    ;; LEFT_MARGIN_AREA 0, TEXT_AREA 1, RIGHT_MARGIN_AREA 2, LAST_AREA 3.
    ;; A row carries the C's four-entry `glyphs` and `used` vectors.

    (define glyph-type-char 'char)
    (define glyph-type-stretch 'stretch)
    (define glyph-area-any -1)
    (define glyph-area-left-margin 0)
    (define glyph-area-text 1)
    (define glyph-area-right-margin 2)
    (define glyph-area-last 3)

    ;;----------------------------------------------------------------
    ;; `struct glyph`
    ;;----------------------------------------------------------------
    ;;
    ;; The C's fields, and what each is here:
    ;;
    ;;   charpos       the buffer position the glyph was drawn from, a
    ;;                 one-based position like every other in this tree
    ;;   object        the buffer; Emacs also allows a string, and this
    ;;                 redisplay only draws buffers
    ;;   frame         the frame the glyph was produced for - the C keeps
    ;;                 it "on tty frames only", because a `face_id` is an
    ;;                 index into *that frame's* face cache; here a face
    ;;                 token is interned per display, which is the same
    ;;                 scoping
    ;;   pixel_width   in pixels - the C's `short`, a fixnum here, and one
    ;;                 cell because this grid is one cell per pixel
    ;;                 (`column-width` is 1)
    ;;   ascent
    ;;   descent
    ;;   voffset       a raised or lowered glyph
    ;;   type          `glyph-type-char`
    ;;   multibyte_p   always true: every buffer here is multibyte
    ;;   padding_p     the second cell of a wide character
    ;;   face_id       the display's interned face token - **an
    ;;                 integer**, which is the point of the whole record
    ;;
    ;; Not carried, each because nothing here paints it: the box-line
    ;; flags (`:box` is drawn by `draw-box!` from the *face*, not from the
    ;; glyph), `overlaps_vertically_p`, `glyph_not_available_p` (a
    ;; missing font is Pango's problem and it draws the box for it),
    ;; `avoid_cursor_p`, the bidi fields, and the `slice`/`u` unions -
    ;; whose `ch` member is `char` here and whose other members belong to
    ;; the glyph kinds the enum does not carry.

    ;; The carried fields of `struct glyph` (`dispextern.h:472`), in
    ;; Emacs's order. The bidi fields and font_type are carried as
    ;; zeros/UNKNOWN; slice/u's image, composition and stretch members
    ;; are not carried (there are no images, compositions or widgets in
    ;; this tree), so the character member is the `char` field below.
    (define-record-type <glyph>
      (%make-glyph charpos object frame pixel-width ascent descent voffset
                   type multibyte? left-box-line? right-box-line?
                   overlaps-vertically? padding? not-available? avoid-cursor?
                   resolved-level bidi-type face-id font-type char)
      glyph?
      (charpos        glyph-charpos        set-glyph-charpos!)
      (object         glyph-object         set-glyph-object!)
      (frame          glyph-frame          set-glyph-frame!)
      (pixel-width    glyph-pixel-width    set-glyph-pixel-width!)
      (ascent         glyph-ascent         set-glyph-ascent!)
      (descent        glyph-descent        set-glyph-descent!)
      (voffset        glyph-voffset        set-glyph-voffset!)
      (type           glyph-type           set-glyph-type!)
      (multibyte?     glyph-multibyte?     set-glyph-multibyte!)
      (left-box-line? glyph-left-box-line? set-glyph-left-box-line!)
      (right-box-line? glyph-right-box-line? set-glyph-right-box-line!)
      (overlaps-vertically? glyph-overlaps-vertically?
                            set-glyph-overlaps-vertically!)
      (padding?       glyph-padding?       set-glyph-padding!)
      (not-available? glyph-not-available? set-glyph-not-available!)
      (avoid-cursor?  glyph-avoid-cursor?  set-glyph-avoid-cursor!)
      (resolved-level glyph-resolved-level set-glyph-resolved-level!)
      (bidi-type      glyph-bidi-type      set-glyph-bidi-type!)
      (face-id        glyph-face-id        set-glyph-face-id!)
      (font-type      glyph-font-type      set-glyph-font-type!)
      (char           %glyph-char          set-glyph-char!))

    (define (make-glyph char face-id pixel-width type padding? voffset)
      ;; The builder's short constructor; the fields not given here are
      ;; Emacs's zero/nil defaults and are filled by the redisplay as the
      ;; C's `append_glyph` fills its glyph.
      (%make-glyph 0 #f #f pixel-width 0 0 voffset type #t #f #f #f
                   padding? #f #f 0 0 face-id 0 char))

    (define (glyph-char->string code)
      ;; Host boundary: `struct glyph.u.ch` is an integer code point, and
      ;; a Scheme backend needs a string to paint. A code point outside
      ;; Guile's character range (an eight-bit byte character) is U+FFFD,
      ;; as everywhere else a byte character reaches a character.
      (string (if (and (integer? code) (>= code 0) (< code #x110000)
                       (not (<= #xD800 code #xDFFF)))
                  (integer->char code)
                  #\xfffd)))

    (define (glyph-equal? x y)
      ;; GNU Emacs's `GLYPH_EQUAL_P` (`dispextern.h:671`): "Are glyphs *X
      ;; and *Y displayed equal?"
      ;;
      ;;   ((X)->type == (Y)->type
      ;;    && (X)->u.val == (Y)->u.val
      ;;    && GLYPH_SLICE_EQUAL_P (X, Y)
      ;;    && (X)->face_id == (Y)->face_id
      ;;    && (X)->frame == (Y)->frame
      ;;    && (X)->padding_p == (Y)->padding_p
      ;;    && (X)->left_box_line_p == (Y)->left_box_line_p
      ;;    && (X)->right_box_line_p == (Y)->right_box_line_p
      ;;    && (X)->voffset == (Y)->voffset
      ;;    && (X)->pixel_width == (Y)->pixel_width)
      ;;
      ;; `u.val` is the union compared as one integer - the character, for
      ;; a `CHAR_GLYPH` - and `GLYPH_SLICE_EQUAL_P` is about images and
      ;; compositions, of which this tree draws none. The box and
      ;; `avoid_cursor` flags are not carried (above), so what is left is
      ;; the six that decide what appears.
      ;;--------------------------------------------------------------
      (and (eq? (glyph-type x) (glyph-type y))
           (eqv? (%glyph-char x) (%glyph-char y))
           (eqv? (glyph-face-id x) (glyph-face-id y))
           (eq? (glyph-frame x) (glyph-frame y))
           (eq? (glyph-padding? x) (glyph-padding? y))
           (eq? (glyph-left-box-line? x) (glyph-left-box-line? y))
           (eq? (glyph-right-box-line? x) (glyph-right-box-line? y))
           (eqv? (glyph-voffset x) (glyph-voffset y))
           (eqv? (glyph-pixel-width x) (glyph-pixel-width y))))

    (define (glyph-char-and-face-equal? x y)
      ;; GNU Emacs's `GLYPH_CHAR_AND_FACE_EQUAL_P` (`:685`): "Are
      ;; character codes, faces, padding_ps of glyphs *X and *Y equal?"
      ;; The weaker test `update_text_area` uses to decide that a run can
      ;; be left as it stands.
      ;;--------------------------------------------------------------
      (and (eqv? (%glyph-char x) (%glyph-char y))
           (eqv? (glyph-face-id x) (glyph-face-id y))
           (eq? (glyph-frame x) (glyph-frame y))
           (eq? (glyph-padding? x) (glyph-padding? y))))

    ;;----------------------------------------------------------------
    ;; Glyph strings - `dispextern.h:1348-1507`
    ;;----------------------------------------------------------------
    ;;
    ;; `struct glyph_string` is a run of glyphs drawn in one face: the
    ;; redisplay builds a list of them in `draw_glyphs` and the display
    ;; backend paints each one (`draw_glyph_string`). This is the
    ;; subset of the C record this tree's drawing reaches: the C's
    ;; `cmp`, `img`, `xwidget`, `slice`, `clip` and underline fields
    ;; belong to composition, images, widgets and clipping that are not
    ;; carried, and `font` is #f (faces here are display tokens, not C
    ;; face/font structs).
    (define draw-normal-text 0)
    (define draw-inverse-video 1)
    (define draw-cursor 2)
    (define draw-mouse-face 3)
    (define draw-image-raised 4)
    (define draw-image-sunken 5)
    (define overlaps-pred 1)
    (define overlaps-succ 2)
    (define overlaps-both 3)
    (define overlaps-erased-cursor 4)

    (define-record-type <glyph-string>
      (%make-glyph-string x y ybase width background-width height
                          left-overhang right-overhang f w row area
                          char2b nchars hl face font
                          extends-to-end-of-line? background-filled?
                          font-not-found? stippled? for-overlaps padding?
                          first-glyph clip-head clip-tail next prev)
      glyph-string?
      (x glyph-string-x set-glyph-string-x!)
      (y glyph-string-y set-glyph-string-y!)
      (ybase glyph-string-ybase set-glyph-string-ybase!)
      (width glyph-string-width set-glyph-string-width!)
      (background-width glyph-string-background-width
                        set-glyph-string-background-width!)
      (height glyph-string-height set-glyph-string-height!)
      (left-overhang glyph-string-left-overhang
                     set-glyph-string-left-overhang!)
      (right-overhang glyph-string-right-overhang
                      set-glyph-string-right-overhang!)
      (f glyph-string-f set-glyph-string-f!)
      (w glyph-string-w set-glyph-string-w!)
      (row glyph-string-row set-glyph-string-row!)
      (area glyph-string-area set-glyph-string-area!)
      (char2b glyph-string-char2b set-glyph-string-char2b!)
      (nchars glyph-string-nchars set-glyph-string-nchars!)
      (hl glyph-string-hl set-glyph-string-hl!)
      (face glyph-string-face set-glyph-string-face!)
      (font glyph-string-font set-glyph-string-font!)
      (extends-to-end-of-line? glyph-string-extends-to-end-of-line?
                               set-glyph-string-extends-to-end-of-line!)
      (background-filled? glyph-string-background-filled?
                          set-glyph-string-background-filled!)
      (font-not-found? glyph-string-font-not-found?
                       set-glyph-string-font-not-found!)
      (stippled? glyph-string-stippled? set-glyph-string-stippled!)
      (for-overlaps glyph-string-for-overlaps
                    set-glyph-string-for-overlaps!)
      (padding? glyph-string-padding? set-glyph-string-padding!)
      (first-glyph glyph-string-first-glyph set-glyph-string-first-glyph!)
      (clip-head glyph-string-clip-head set-glyph-string-clip-head!)
      (clip-tail glyph-string-clip-tail set-glyph-string-clip-tail!)
      (next glyph-string-next set-glyph-string-next!)
      (prev glyph-string-prev set-glyph-string-prev!))

    (define (make-glyph-string x y ybase width height f w row area
                               char2b nchars hl face first-glyph)
      ;; The fields `init_glyph_string` fills; the rest are the C's
      ;; zero/false defaults.
      (%make-glyph-string x y ybase width 0 height
                          0 0 f w row area
                          char2b nchars hl face #f
                          #f #f #f #f 0 #f
                          first-glyph #f #f #f #f))

    (define (glyph-string-glyph-range s)
      ;; The host spelling of the C's `s->first_glyph` pointer plus a
      ;; count: this tree's rows are vectors, so a backend asked to paint
      ;; glyph string S reconstructs `(FIRST-INDEX . NGLYPHS)` in its row
      ;; area. A character string covers NCHARS glyphs; a stretch string
      ;; covers the adjacent stretch glyphs `fill_stretch_glyph_string`
      ;; grouped (its NCHARS is 1, as in the C).
      ;;--------------------------------------------------------------
      (let* ((row (glyph-string-row s))
             (area (glyph-string-area s))
             (vec (vector-ref (glyph-row-glyphs-areas row) area))
             (used (vector-ref (glyph-row-used-areas row) area))
             (first (glyph-string-first-glyph s)))
        (let loop ((i 0))
          (cond
           ((>= i used) (cons 0 (glyph-string-nchars s)))
           ((eq? (vector-ref vec i) first)
            (let ((g (vector-ref vec i)))
              (if (eq? (glyph-type g) 'stretch)
                  (let scan ((j (+ i 1)))
                    (if (and (< j used)
                             (let ((g2 (vector-ref vec j)))
                               (and (eq? (glyph-type g2) 'stretch)
                                    (= (glyph-face-id g2) (glyph-face-id g))
                                    (= (glyph-voffset g2) (glyph-voffset g)))))
                        (scan (+ j 1))
                        (cons i (- j i))))
                  (cons i (glyph-string-nchars s)))))
           (else (loop (+ i 1)))))))

    ;;----------------------------------------------------------------
    ;; `struct glyph_row`
    ;;----------------------------------------------------------------
    ;;
    ;; A row is an array of glyphs plus the geometry it is drawn at.
    ;;
    ;;   glyphs        a vector of `<glyph>` - the C's `struct glyph *`
    ;;   used          how many of them there are
    ;;   x, y          the row's top-left in pixels, frame-relative
    ;;   pixel-width   its width
    ;;   ascent        where its baseline sits, from the row's top
    ;;   height        how many pixels tall
    ;;   hash          a checksum of the glyphs, so two rows are told
    ;;                 apart without walking them; the C keeps one
    ;;                 (`dispextern.h:942`) precisely so `row_equal_p`
    ;;                 can compare hashes before glyphs
    ;;   enabled?      "in a desired matrix, true means this row must be
    ;;                 updated; in a current matrix, false means the row
    ;;                 has been invalidated" (`:1040`)
    ;;   mode-line?    a mode or header line rather than text
    ;;   truncated-on-right? / continued?
    ;;                 which of `$` and `\` the last cell carries
    ;;   displays-text?  false for the blank row past the buffer's end
    ;;   ends-at-zv?   the row ends at the end of the buffer
    ;;   fill-line?    the last glyph's face runs to the window's edge
    ;;   start, end    the buffer positions this row begins and ends at
    ;;
    ;; Not carried: the three areas (no margins), the physical
    ;; ascent/height (this grid's rows are one height), `reversed_p` (no
    ;; bidi), and the per-row `redisplay` flag - `enabled?` is the one
    ;; `row_equal_p`'s callers actually read.
    ;;
    ;; The fringe fields are `fringe.c`'s: a bitmap is an index into
    ;; `(schemacs fringe)`'s registry, 0 meaning none; an overlay arrow
    ;; of -1 means "use the default arrow bitmap"; and the face fields
    ;; hold the face reference the bitmap is drawn in, #f for the
    ;; `fringe` face. They are on the row because `update_window_fringes`
    ;; compares them to decide whether the current matrix's fringes need
    ;; redrawing, and `fringe-bitmaps-at-pos` reads them back.

    ;;----------------------------------------------------------------
    ;; `struct display_pos` (`dispextern.h:351`)
    ;;----------------------------------------------------------------
    ;;
    ;; A position inside the display machinery: the buffer/string
    ;; position, whether it lies in an overlay string, the position
    ;; within that string, and the index into a display-table or
    ;; control-character translation. The C's `struct text_pos` pairs
    ;; charpos with bytepos; this tree has no byte positions, so each
    ;; text position is its one-based character position.
    (define-record-type <display-pos>
      (%make-display-pos pos overlay-string-index string-pos dpvec-index)
      display-pos?
      (pos display-pos-pos set-display-pos-pos!)
      (overlay-string-index display-pos-overlay-string-index
                            set-display-pos-overlay-string-index!)
      (string-pos display-pos-string-pos set-display-pos-string-pos!)
      (dpvec-index display-pos-dpvec-index set-display-pos-dpvec-index!))

    (define (make-display-pos pos overlay-string-index string-pos dpvec-index)
      (%make-display-pos pos overlay-string-index string-pos dpvec-index))

    (define (copy-display-pos p)
      (%make-display-pos (display-pos-pos p)
                         (display-pos-overlay-string-index p)
                         (display-pos-string-pos p)
                         (display-pos-dpvec-index p)))

    (define-record-type <glyph-row>
      ;; Fields follow GNU Emacs's `struct glyph_row` (`dispextern.h:930`)
      ;; in the C's order. The C's `glyphs[1 + LAST_AREA]` and
      ;; `used[1 + LAST_AREA]` are one vector and one count here until
      ;; the display iterator (Phase 2) partitions the three areas.
      ;; `start` and `end` are `struct display_pos` records (character
      ;; positions only - no byte positions); `minpos`/`maxpos` are the
      ;; C's `struct text_pos` as one-based character positions. The
      ;; margin strings at the end are the two display-margin carriers
      ;; this tree draws outside the row's glyphs (Emacs keeps them as
      ;; glyphs in the margin areas).
      (%make-glyph-row
       glyphs-areas used-areas hash x
       y pixel-width ascent height
       phys-ascent phys-height visible-height extra-line-spacing
       extra-line-spacing-above start end minpos
       maxpos overlay-arrow-bitmap left-user-fringe-bitmap right-user-fringe-bitmap
       left-fringe-bitmap right-fringe-bitmap left-user-fringe-face right-user-fringe-face
       left-fringe-face right-fringe-face left-fringe-offset right-fringe-offset
       fringe-bitmap-periodic redraw-fringe-bitmaps enabled truncated-on-left
       truncated-on-right continued displays-text ends-at-zv
       fill-line indicate-empty-line contains-overlapping-glyphs full-width
       mode-line tab-line overlapped ends-in-middle-of-char
       starts-in-middle-of-char overlapping mouse-face ends-in-newline-from-string
       exact-window-width-line cursor-in-fringe ends-in-ellipsis indicate-bob
       indicate-top-line indicate-eob indicate-bottom-line reversed
       stipple continuation-lines-width left-margin-text right-margin-text
      )
      glyph-row?
      (glyphs-areas glyph-row-glyphs-areas set-glyph-row-glyphs-areas!)
      (used-areas glyph-row-used-areas set-glyph-row-used-areas!)
      (hash glyph-row-hash set-glyph-row-hash!)      (x glyph-row-x set-glyph-row-x!)      (y glyph-row-y set-glyph-row-y!)      (pixel-width glyph-row-pixel-width set-glyph-row-pixel-width!)      (ascent glyph-row-ascent set-glyph-row-ascent!)      (height glyph-row-height set-glyph-row-height!)      (phys-ascent glyph-row-phys-ascent set-glyph-row-phys-ascent!)      (phys-height glyph-row-phys-height set-glyph-row-phys-height!)      (visible-height glyph-row-visible-height set-glyph-row-visible-height!)      (extra-line-spacing glyph-row-extra-line-spacing set-glyph-row-extra-line-spacing!)      (extra-line-spacing-above glyph-row-extra-line-spacing-above set-glyph-row-extra-line-spacing-above!)      (start glyph-row-start set-glyph-row-start!)      (end glyph-row-end set-glyph-row-end!)      (minpos glyph-row-minpos set-glyph-row-minpos!)      (maxpos glyph-row-maxpos set-glyph-row-maxpos!)      (overlay-arrow-bitmap glyph-row-overlay-arrow-bitmap set-glyph-row-overlay-arrow-bitmap!)      (left-user-fringe-bitmap glyph-row-left-user-fringe-bitmap set-glyph-row-left-user-fringe-bitmap!)      (right-user-fringe-bitmap glyph-row-right-user-fringe-bitmap set-glyph-row-right-user-fringe-bitmap!)      (left-fringe-bitmap glyph-row-left-fringe-bitmap set-glyph-row-left-fringe-bitmap!)      (right-fringe-bitmap glyph-row-right-fringe-bitmap set-glyph-row-right-fringe-bitmap!)      (left-user-fringe-face glyph-row-left-user-fringe-face set-glyph-row-left-user-fringe-face!)      (right-user-fringe-face glyph-row-right-user-fringe-face set-glyph-row-right-user-fringe-face!)      (left-fringe-face glyph-row-left-fringe-face set-glyph-row-left-fringe-face!)      (right-fringe-face glyph-row-right-fringe-face set-glyph-row-right-fringe-face!)      (left-fringe-offset glyph-row-left-fringe-offset set-glyph-row-left-fringe-offset!)      (right-fringe-offset glyph-row-right-fringe-offset set-glyph-row-right-fringe-offset!)      (fringe-bitmap-periodic glyph-row-fringe-bitmap-periodic? set-glyph-row-fringe-bitmap-periodic!)      (redraw-fringe-bitmaps glyph-row-redraw-fringe-bitmaps? set-glyph-row-redraw-fringe-bitmaps!)      (enabled glyph-row-enabled? set-glyph-row-enabled!)      (truncated-on-left glyph-row-truncated-on-left? set-glyph-row-truncated-on-left!)      (truncated-on-right glyph-row-truncated-on-right? set-glyph-row-truncated-on-right!)      (continued glyph-row-continued? set-glyph-row-continued!)      (displays-text glyph-row-displays-text? set-glyph-row-displays-text!)      (ends-at-zv glyph-row-ends-at-zv? set-glyph-row-ends-at-zv!)      (fill-line glyph-row-fill-line? set-glyph-row-fill-line!)      (indicate-empty-line glyph-row-indicate-empty-line? set-glyph-row-indicate-empty-line!)      (contains-overlapping-glyphs glyph-row-contains-overlapping-glyphs? set-glyph-row-contains-overlapping-glyphs!)      (full-width glyph-row-full-width? set-glyph-row-full-width!)      (mode-line glyph-row-mode-line? set-glyph-row-mode-line!)      (tab-line glyph-row-tab-line? set-glyph-row-tab-line!)      (overlapped glyph-row-overlapped? set-glyph-row-overlapped!)      (ends-in-middle-of-char glyph-row-ends-in-middle-of-char? set-glyph-row-ends-in-middle-of-char!)      (starts-in-middle-of-char glyph-row-starts-in-middle-of-char? set-glyph-row-starts-in-middle-of-char!)      (overlapping glyph-row-overlapping? set-glyph-row-overlapping!)      (mouse-face glyph-row-mouse-face? set-glyph-row-mouse-face!)      (ends-in-newline-from-string glyph-row-ends-in-newline-from-string? set-glyph-row-ends-in-newline-from-string!)      (exact-window-width-line glyph-row-exact-window-width-line? set-glyph-row-exact-window-width-line!)      (cursor-in-fringe glyph-row-cursor-in-fringe? set-glyph-row-cursor-in-fringe!)      (ends-in-ellipsis glyph-row-ends-in-ellipsis? set-glyph-row-ends-in-ellipsis!)      (indicate-bob glyph-row-indicate-bob? set-glyph-row-indicate-bob!)      (indicate-top-line glyph-row-indicate-top-line? set-glyph-row-indicate-top-line!)      (indicate-eob glyph-row-indicate-eob? set-glyph-row-indicate-eob!)      (indicate-bottom-line glyph-row-indicate-bottom-line? set-glyph-row-indicate-bottom-line!)      (reversed glyph-row-reversed? set-glyph-row-reversed!)      (stipple glyph-row-stipple? set-glyph-row-stipple!)      (continuation-lines-width glyph-row-continuation-lines-width set-glyph-row-continuation-lines-width!)      (left-margin-text glyph-row-left-margin-text set-glyph-row-left-margin-text!)      (right-margin-text glyph-row-right-margin-text set-glyph-row-right-margin-text!)      )

    ;; `row->glyphs[AREA]` and `row->used[AREA]` (`dispextern.h:932`).
    ;; The record stores the C's four-entry vectors; these procedures are
    ;; the macro access, with the text area as the default for the bridge
    ;; code that has one area.
    (define (glyph-row-glyphs row . rest)
      (let ((area (if (pair? rest) (car rest) glyph-area-text)))
        (vector-ref (glyph-row-glyphs-areas row) area)))

    (define (set-glyph-row-glyphs! row value . rest)
      (let ((area (if (pair? rest) (car rest) glyph-area-text)))
        (vector-set! (glyph-row-glyphs-areas row) area value)
        value))

    (define (glyph-row-used row . rest)
      (let ((area (if (pair? rest) (car rest) glyph-area-text)))
        (vector-ref (glyph-row-used-areas row) area)))

    (define (set-glyph-row-used! row value . rest)
      (let ((area (if (pair? rest) (car rest) glyph-area-text)))
        (vector-set! (glyph-row-used-areas row) area value)
        value))

    ;; The C's macro `MATRIX_ROW_CONTINUATION_LINE_P` is
    ;; `row->continuation_lines_width > 0` (`dispextern.h:1300`). The two
    ;; names the earlier bridge used remain as compatibility procedures
    ;; over the integer field; a true setter stores width 1.
    (define (glyph-row-continuation-line? row)
      (> (glyph-row-continuation-lines-width row) 0))

    (define (set-glyph-row-continuation-line! row value)
      (set-glyph-row-continuation-lines-width!
       row
       (if value
           (if (and (integer? value) (> value 0)) value 1)
           0)))

    (define (make-glyph-row glyphs used x y pixel-width ascent height
                            start end continuation-line)
      ;; The bridge constructor: every field of `struct glyph_row` is set
      ;; to the value `clear_glyph_row` leaves or to the row's own
      ;; geometry. START and END are integer character positions (the
      ;; bridge's one-field view of `struct display_pos`); they are
      ;; wrapped into plain `<display-pos>` records because the C's
      ;; `row->start`/`row->end` are `struct display_pos`. `visible_height`
      ;; is the row height until clipping says otherwise (`display_line`,
      ;; `xdisp.c`), and the physical height starts as the logical one.
      ;;--------------------------------------------------------------
      (%make-glyph-row
       (vector (vector) glyphs (vector) (vector))
       (vector 0 used 0 0)
       0
       x
       y
       pixel-width
       ascent
       height
       ascent
       height
       height
       0
       0
       (make-display-pos start -1 -1 -1)
       (make-display-pos end -1 -1 -1)
       start
       end
       0
       0
       0
       0
       0
       #f
       #f
       #f
       #f
       0
       0
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       #f
       (if continuation-line
                           (if (integer? continuation-line) continuation-line 1)
                           0)
       #f
       #f
       ))

    (define (row-hash row)
      ;; GNU Emacs's `hash_row` (`dispnew.c`): a checksum of the row's
      ;; glyphs, stored on the row as soon as `display_line` has built it
      ;; (`dispextern.h:942`). `row_equal_p` compares hashes first and
      ;; only walks the glyphs when they match, which is what makes an
      ;; unchanged row cost one integer comparison.
      ;;
      ;; The C's loop is
      ;;
      ;;   v = rows->hash;
      ;;   for (i = 0; i < used; ++i)  v = sxhash (glyphs[i].u.val, v);
      ;;
      ;; - a rolling hash over the glyph codes only, because the face and
      ;; the width are already implied by the code in Emacs's glyph table.
      ;; Here a character and a face are independent (the same character
      ;; in two faces is two glyphs), so both go in.
      ;;--------------------------------------------------------------
      (let loop ((i 0) (v 5381))
        (if (>= i (glyph-row-used row))
            v
            (let ((g (vector-ref (glyph-row-glyphs row) i)))
              (loop (+ i 1)
                    (modulo (+ (* v 33)
                               (glyph-text-hash (%glyph-char g))
                               (glyph-face-hash (glyph-face-id g)))
                            #x7fffffff))))))

    (define (glyph-face-hash face)
      ;; A glyph's face folded to one integer, so `row-hash` can add it.
      ;;
      ;; **The C's `glyph->face_id` is an integer index; this tree's token
      ;; is whatever `realize-face` answers**, and the terminal answers
      ;; the folded face plist (`struct face`'s fields), because that is
      ;; what `turn_on_face` reads. So the hash is over the plist's
      ;; values: two equal faces hash the same, and `row_equal_p`'s second
      ;; test - `glyph-equal?` - is what actually decides.
      ;;--------------------------------------------------------------
      (if (integer? face)
          face
          (let loop ((rest face) (v 5381))
            (cond ((not (pair? rest)) v)
                  ((null? (cdr rest)) (loop (cdr rest) v))
                  (else
                   (loop (cddr rest)
                         (modulo (+ (* v 33)
                                    (let ((e (cadr rest)))
                                      (cond ((not e) 0)
                                            ((number? e) (inexact->exact (abs e)))
                                            ((symbol? e) (string-length (symbol->string e)))
                                            (else 1))))
                                 #x7fffffff)))))))

    (define (glyph-text-hash code)
      ;; A glyph's character code, ready for `row-hash` to fold in.
      ;;--------------------------------------------------------------
      (if (integer? code) code 0))

    (define (glyph-row-for-charpos-p row charpos)
      ;; GNU Emacs's `row_for_charpos_p` (`xdisp.c:24990`): whether a row
      ;; whose end position equals CHARPOS should claim that position -
      ;; the end position of a row is the start of the next row, so the
      ;; next row owns it unless this one ends at ZV or continues.
      ;; The C's display-string property comparison is not carried here
      ;; (a non-continued row ending in a string claims its end only when
      ;; a matching `display` property is there); callers that need it
      ;; ask from the text-property layer. The common cases - a newline
      ;; row and a continued row - are exact.
      ;;--------------------------------------------------------------
      (let ((endp (display-pos-pos (glyph-row-end row))))
        (if (or (= charpos endp)
                (= charpos (glyph-row-maxpos row)))
            (if (>= (display-pos-string-pos (glyph-row-end row)) 0)
                (glyph-row-continued? row)
                (if (glyph-row-ends-in-middle-of-char? row)
                    (if (glyph-row-ends-in-ellipsis? row)
                        #f
                        (glyph-row-continued? row))
                    (glyph-row-ends-at-zv? row)))
            #t)))

    (define (row-content-equal? a b . rest)
      ;; GNU Emacs's `row_equal_p` (`dispnew.c:1272`): "Return true if the
      ;; glyph rows A and B have equal contents." The optional third
      ;; argument is the C's MOUSE_FACE_P. Unlike `row-equal?`, this is
      ;; the C comparison itself: it does not compare `y` or `pixel_width`
      ;; (the row hash covers every glyph field including the advance),
      ;; and `scrolling_window` leans on that - two rows equal in content
      ;; but at different y positions are exactly what it copies. The
      ;; extra comparisons beyond the C's list are this tree's row flags
      ;; and margin carriers, which stand in for row fields the C keeps
      ;; in its glyphs or draws without a hash of their own.
      ;;--------------------------------------------------------------
      (let ((mouse-face? (and (pair? rest) (car rest))))
        (if (eq? a b)
            #t
            (and (eqv? (glyph-row-hash a) (glyph-row-hash b))
                 (if mouse-face?
                     (eq? (glyph-row-mouse-face? a)
                          (glyph-row-mouse-face? b))
                     #t)
                 (eqv? (glyph-row-x a) (glyph-row-x b))
                 (eq? (glyph-row-mode-line? a) (glyph-row-mode-line? b))
                 (eq? (glyph-row-truncated-on-right? a)
                      (glyph-row-truncated-on-right? b))
                 (eq? (glyph-row-continued? a) (glyph-row-continued? b))
                 (eq? (glyph-row-displays-text? a)
                      (glyph-row-displays-text? b))
                 (eq? (glyph-row-ends-at-zv? a) (glyph-row-ends-at-zv? b))
                 (eq? (glyph-row-fill-line? a) (glyph-row-fill-line? b))
                 (eq? (glyph-row-exact-window-width-line? a)
                      (glyph-row-exact-window-width-line? b))
                 (eq? (glyph-row-overlapped? a) (glyph-row-overlapped? b))
                 (eq? (glyph-row-reversed? a) (glyph-row-reversed? b))
                 (eqv? (glyph-row-continuation-lines-width a)
                       (glyph-row-continuation-lines-width b))
                 (eqv? (glyph-row-visible-height a)
                       (glyph-row-visible-height b))
                 (eq? (glyph-row-truncated-on-left? a)
                      (glyph-row-truncated-on-left? b))
                 (eq? (glyph-row-cursor-in-fringe? a)
                      (glyph-row-cursor-in-fringe? b))
                 (eqv? (glyph-row-left-fringe-bitmap a)
                       (glyph-row-left-fringe-bitmap b))
                 (equal? (glyph-row-left-fringe-face a)
                         (glyph-row-left-fringe-face b))
                 (eqv? (glyph-row-left-fringe-offset a)
                       (glyph-row-left-fringe-offset b))
                 (eqv? (glyph-row-right-fringe-bitmap a)
                       (glyph-row-right-fringe-bitmap b))
                 (equal? (glyph-row-right-fringe-face a)
                         (glyph-row-right-fringe-face b))
                 (eqv? (glyph-row-right-fringe-offset a)
                       (glyph-row-right-fringe-offset b))
                 (eq? (glyph-row-fringe-bitmap-periodic? a)
                      (glyph-row-fringe-bitmap-periodic? b))
                 (eqv? (glyph-row-overlay-arrow-bitmap a)
                       (glyph-row-overlay-arrow-bitmap b))
                 (equal? (glyph-row-left-margin-text a)
                         (glyph-row-left-margin-text b))
                 (equal? (glyph-row-right-margin-text a)
                         (glyph-row-right-margin-text b))
                 (eq? (glyph-row-indicate-bob? a)
                      (glyph-row-indicate-bob? b))
                 (eq? (glyph-row-indicate-top-line? a)
                      (glyph-row-indicate-top-line? b))
                 (eq? (glyph-row-indicate-eob? a)
                      (glyph-row-indicate-eob? b))
                 (eq? (glyph-row-indicate-bottom-line? a)
                      (glyph-row-indicate-bottom-line? b))
                 (eq? (glyph-row-indicate-empty-line? a)
                      (glyph-row-indicate-empty-line? b))
                 (eqv? (glyph-row-ascent a) (glyph-row-ascent b))
                 (eqv? (glyph-row-phys-ascent a)
                       (glyph-row-phys-ascent b))
                 (eqv? (glyph-row-phys-height a)
                       (glyph-row-phys-height b))
                 (let area-loop ((area glyph-area-left-margin))
                   (if (>= area glyph-area-last)
                       #t
                       (let ((ua (glyph-row-used a area))
                             (ub (glyph-row-used b area)))
                         (and (eqv? ua ub)
                              (let glyph-loop ((i 0))
                                (cond ((>= i ua)
                                       (area-loop (+ area 1)))
                                      ((not (glyph-equal?
                                             (vector-ref (glyph-row-glyphs a area) i)
                                             (vector-ref (glyph-row-glyphs b area) i)))
                                       #f)
                                      (else (glyph-loop (+ i 1)))))))))))))

    (define (row-equal? a b . rest)
      ;; GNU Emacs's `row_equal_p` (`dispnew.c:1272`): "Return true if the
      ;; glyph rows A and B have equal contents." The optional third
      ;; argument is the C's MOUSE_FACE_P: compare `mouse_face_p` only
      ;; when the caller asks (redisplay does when cleaning up mouse-face).
      ;;
      ;;   if (a == b) return 1;
      ;;   else if (a->hash != b->hash) return 0;
      ;;   else { compare each area's glyphs with GLYPH_EQUAL_P }
      ;;
      ;; This tree's one glyph area is the C's TEXT_AREA (see the record
      ;; note above); the extra comparisons beyond the C's list are the
      ;; bridge builder's row flags, which have no separate caller test
      ;; until Phase 2's `update_text_area`. Geometry `y` and
      ;; `pixel_width` are checked here because every caller that skips a
      ;; row on equality must redraw one that moved.
      ;;--------------------------------------------------------------
      (let ((mouse-face? (and (pair? rest) (car rest))))
        (if (eq? a b)
            #t
            (and (eqv? (glyph-row-hash a) (glyph-row-hash b))
                 (if mouse-face?
                     (eq? (glyph-row-mouse-face? a)
                          (glyph-row-mouse-face? b))
                     #t)
                 (eqv? (glyph-row-x a) (glyph-row-x b))
                 (eqv? (glyph-row-y a) (glyph-row-y b))
                 (eqv? (glyph-row-pixel-width a) (glyph-row-pixel-width b))
                 (eq? (glyph-row-mode-line? a) (glyph-row-mode-line? b))
                 (eq? (glyph-row-truncated-on-right? a)
                      (glyph-row-truncated-on-right? b))
                 (eq? (glyph-row-continued? a) (glyph-row-continued? b))
                 (eq? (glyph-row-displays-text? a)
                      (glyph-row-displays-text? b))
                 (eq? (glyph-row-ends-at-zv? a) (glyph-row-ends-at-zv? b))
                 (eq? (glyph-row-fill-line? a) (glyph-row-fill-line? b))
                 (eq? (glyph-row-exact-window-width-line? a)
                      (glyph-row-exact-window-width-line? b))
                 (eq? (glyph-row-overlapped? a) (glyph-row-overlapped? b))
                 (eq? (glyph-row-reversed? a) (glyph-row-reversed? b))
                 (eqv? (glyph-row-continuation-lines-width a)
                       (glyph-row-continuation-lines-width b))
                 ;; `row_equal_p`'s fringe comparison (`dispnew.c:1307`):
                 ;; these flip without any glyph changing, which is what
                 ;; makes a boundary arrow appear on an unedited row.
                 (eqv? (glyph-row-visible-height a)
                       (glyph-row-visible-height b))
                 (eq? (glyph-row-truncated-on-left? a)
                      (glyph-row-truncated-on-left? b))
                 (eq? (glyph-row-cursor-in-fringe? a)
                      (glyph-row-cursor-in-fringe? b))
                 (eqv? (glyph-row-left-fringe-bitmap a)
                       (glyph-row-left-fringe-bitmap b))
                 (equal? (glyph-row-left-fringe-face a)
                         (glyph-row-left-fringe-face b))
                 (eqv? (glyph-row-left-fringe-offset a)
                       (glyph-row-left-fringe-offset b))
                 (eqv? (glyph-row-right-fringe-bitmap a)
                       (glyph-row-right-fringe-bitmap b))
                 (equal? (glyph-row-right-fringe-face a)
                         (glyph-row-right-fringe-face b))
                 (eqv? (glyph-row-right-fringe-offset a)
                       (glyph-row-right-fringe-offset b))
                 (eq? (glyph-row-fringe-bitmap-periodic? a)
                      (glyph-row-fringe-bitmap-periodic? b))
                 (eqv? (glyph-row-overlay-arrow-bitmap a)
                       (glyph-row-overlay-arrow-bitmap b))
                 (eq? (glyph-row-redraw-fringe-bitmaps? a)
                      (glyph-row-redraw-fringe-bitmaps? b))
                 (equal? (glyph-row-left-margin-text a)
                         (glyph-row-left-margin-text b))
                 (equal? (glyph-row-right-margin-text a)
                         (glyph-row-right-margin-text b))
                 (eq? (glyph-row-indicate-bob? a)
                      (glyph-row-indicate-bob? b))
                 (eq? (glyph-row-indicate-top-line? a)
                      (glyph-row-indicate-top-line? b))
                 (eq? (glyph-row-indicate-eob? a)
                      (glyph-row-indicate-eob? b))
                 (eq? (glyph-row-indicate-bottom-line? a)
                      (glyph-row-indicate-bottom-line? b))
                 (eq? (glyph-row-indicate-empty-line? a)
                      (glyph-row-indicate-empty-line? b))
                 (eqv? (glyph-row-ascent a) (glyph-row-ascent b))
                 (eqv? (glyph-row-phys-ascent a)
                       (glyph-row-phys-ascent b))
                 (eqv? (glyph-row-phys-height a)
                       (glyph-row-phys-height b))
                 (let area-loop ((area glyph-area-left-margin))
                   (if (>= area glyph-area-last)
                       #t
                       (let ((ua (glyph-row-used a area))
                             (ub (glyph-row-used b area)))
                         (and (eqv? ua ub)
                              (let glyph-loop ((i 0))
                                (cond ((>= i ua)
                                       (area-loop (+ area 1)))
                                      ((not (glyph-equal?
                                             (vector-ref (glyph-row-glyphs a area) i)
                                             (vector-ref (glyph-row-glyphs b area) i)))
                                       #f)
                                      (else (glyph-loop (+ i 1)))))))))))))
    ))
