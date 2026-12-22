;; Tests for `(schemacs character)' and the width-aware half of
;; `(schemacs disp-table)'.
;;
;; These two things are one subject: how many *screen columns* a character
;; takes up, which is not how many characters it is written with. Getting
;; it wrong does not corrupt the buffer - the text is drawn, and the
;; terminal and the font both know the real width - so the symptom is
;; always a *position* being wrong: the cursor, the region fill, the mode
;; line's column, the continuation glyph. That is the class of bug the
;; pty battery sees and the unit suites did not, and these tests bring the
;; arithmetic under it.
;;
;; Every number below was taken from `emacs -Q --batch' rather than
;; reasoned out, because a width table is exactly the sort of table that is
;; plausible and wrong:
;;
;;     (char-width ?\t) => 8    (char-width ?\n) => 0
;;     (char-width 20013) => 2  (char-width #x301) => 0
;;     (char-width #x1F600) => 2
;;-------------------------------------------------------------
(import
 (scheme base)
 (scheme char)
 (only (guile) setvbuf)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (prefix (schemacs character) c:)
 (prefix (schemacs disp-table) d:)
 (only (schemacs chartab) char-table-range)
 (only (schemacs disp-table) *standard-display-table*))

(setvbuf (current-output-port) 'none)

(test-begin "schemacs_editor_character")

;;------------------------------------------------------------------
;; `char-width': GNU Emacs's `character.c'
;;------------------------------------------------------------------

(test-equal 1 (c:char-width #\a))
(test-equal 1 (c:char-width #\space))
;; a tab is `tab-width' wide, and a newline does not occupy a column at all
(test-equal 8 (c:char-width #\tab))
(test-equal 0 (c:char-width #\newline))
;; a control character is two cells in caret notation, DEL included
(test-equal 2 (c:char-width (integer->char 1)))
(test-equal 2 (c:char-width (integer->char 127)))
;; the table: East Asian Wide, a combining mark, an emoji, Hangul Jamo
(test-equal 2 (c:char-width (integer->char #x4E2D)))   ; 中
(test-equal 0 (c:char-width (integer->char #x0301)))   ; combining acute
(test-equal 2 (c:char-width (integer->char #x1F600)))  ; emoji
(test-equal 2 (c:char-width (integer->char #x1100)))   ; Hangul Jamo
(test-equal 2 (c:char-width (integer->char #x3000)))   ; ideographic space
(test-equal 0 (c:char-width (integer->char #x200B)))   ; zero width space
;; and one that is in no range at all: the default is 1
(test-equal 1 (c:char-width (integer->char #x00A0)))   ; no-break space
(test-equal 1 c:char-width-default)

;; `tab-width' is read, not baked in: `CHARACTER_WIDTH' takes it from the
;; buffer, so a buffer with another tab width answers differently.
(test-equal 4 (parameterize ((c:*tab-width* 4)) (c:char-width #\tab)))

;; `sanitize_char_width' clamps a broken width rather than letting
;; redisplay allocate nonsense from it.
(test-equal 1000 (c:sanitize-char-width 1001))
(test-equal 1000 (c:sanitize-char-width -1))
(test-equal 7 (c:sanitize-char-width 7))

;;------------------------------------------------------------------
;; The display table: what a glyph *is* against what it *measures*
;;------------------------------------------------------------------

;; A glyph and its width are two different things, which is the whole
;; point: `char-display-glyph' of a wide character is one character.
(test-equal "中" (d:char-display-glyph (integer->char #x4E2D) 0))
(test-equal 2 (d:char-display-width (integer->char #x4E2D) 0))
;; a tab's glyph is its cells, so its length *is* its width
(test-equal 8 (string-length (d:char-display-glyph #\tab 0)))
(test-equal 8 (d:char-display-width #\tab 0))
(test-equal 3 (d:char-display-width #\tab 5))
;; a caret notation is two characters and two cells
(test-equal 2 (d:char-display-width (integer->char 13) 0))

;; Where each buffer column of a line is drawn. The wide character takes
;; two cells, so the character after it starts at 3 and not at 2.
(test-equal '(0 1 2 3) (d:line-display-offsets "abc"))
(test-equal '(0 1 8 9) (d:line-display-offsets "a\tb"))
(test-equal '(0 1 3 4) (d:line-display-offsets "x中y"))

;; The same line's glyphs, one per buffer character - the vector the
;; renderer slices runs out of.
(test-equal '("x" "中" "y")
  (d:expand-line-glyphs "x中y"))
(test-equal (d:expand-line-display "a\tb" 10000)
  (apply string-append (d:expand-line-glyphs "a\tb")))

;; The cursor sits on the character at point, so over a wide one it is two
;; cells; over a tab or a caret notation, which are several glyphs, it is
;; one. A character with no width of its own still gets a visible cursor.
(test-equal 2 (d:char-display-cursor-width (integer->char #x4E2D) 0))
(test-equal 1 (d:char-display-cursor-width #\tab 0))
(test-equal 1 (d:char-display-cursor-width (integer->char 13) 0))
(test-equal 1 (d:char-display-cursor-width (integer->char #x0301) 0))

;;------------------------------------------------------------------
;; `characterp' - `character.h:166'
;;------------------------------------------------------------------
;;
;; `CHARACTERP (x)' is `FIXNUMP (x) && 0 <= x <= MAX_CHAR', and `MAX_CHAR'
;; is `#x3FFFFF' (`character.h:49') - *above* the last real character,
;; because the codes from `#x3FFF80' up are the raw eight-bit bytes
;; `byte8-to-char' makes. So it answers t for things nobody would call a
;; character, and that is the point of it: it is not the test that keeps
;; `M-x' out of `self-insert-command' (being unbound is).
;;
;; Measured in Emacs 31.1:
;;     (characterp 65) => t        (characterp 4194304) => nil
;;     (characterp 4194303) => t   (characterp 1114111) => t
;;     (characterp -1) => nil      (characterp 'a) => nil
(test-equal '(#t #t #t #f #f #f #f)
  (map c:characterp (list 65 #x3FFFFF 1114111 #x400000 -1 'a #f)))

;; The boundary is `*max-char*', and a byte character sits inside it.
(test-equal '(#t #t #f)
  (list (c:characterp c:*max-char*)
        (c:characterp (c:byte8-to-char #xFF))
        (c:characterp (+ 1 c:*max-char*))))

;;------------------------------------------------------------------
;; The symbolic event modifiers - `termhooks.h' and `keyboard.c'
;;------------------------------------------------------------------
;; `parse_modifiers' (`keyboard.c:6827') reads the `down', `drag' and
;; `click' words out of an event symbol, and `make_lispy_event' adds
;; `click' to `mouse-N' implicitly (`keyboard.c:6760'): "mouse-N" is a
;; *release* and its modifiers are (click), while down-mouse-N is (down).
;; Every expectation below is `emacs -Q --batch`'s own answer.

(test-equal '((click) (down) (control down) (click up) (drag)
              (click) () (double))
  (map c:event-modifiers
       '(mouse-1 down-mouse-1 C-down-mouse-1 up-mouse-1 drag-mouse-2
         wheel-up mouse-movement double-mouse-1)))

(test-equal '(mouse-1 mouse-1 mouse-1 mouse-1 mouse-2 wheel-up
              mouse-movement mouse-1)
  (map c:event-basic-type
       '(mouse-1 down-mouse-1 C-down-mouse-1 up-mouse-1 drag-mouse-2
         wheel-up mouse-movement double-mouse-1)))

;; And the way back - `event-convert-list' - writes `click' never: it is
;; implicit in `mouse-N'. Measured in Emacs 31.1:
;;     (event-convert-list '(control down click mouse-1)) => C-down-mouse-1
;;     (event-convert-list '(up click mouse-1))          => up-mouse-1
(test-equal '(C-down-mouse-1 down-mouse-1 mouse-1 up-mouse-1
              double-mouse-1 drag-mouse-3)
  (map c:event-convert-list
       '((control down click mouse-1) (down click mouse-1)
         (click mouse-1) (up click mouse-1) (double click mouse-1)
         (drag mouse-3))))


;; ------------------------------------------------------------------
;; The Unicode general categories and the five predicates
;; (`character.c:959-1069'). Every value is Emacs 31.1's; the whole
;; table was compared at every code point against Emacs's in
;; `tools/class-diff/'.
;; ------------------------------------------------------------------
(test-equal "the category numbers are the C's UNICODE_CATEGORY_*"
  '(1 2 6 9 23 30 28 30)
  (map c:unicode-category '(65 233 769 1632 160 65535 55296 1114112)))
(test-equal "alphabeticp is UTS #18's set"
  '(#t #t #t #f #f)
  (map c:alphabeticp '(65 233 769 178 65535)))
(test-equal "alphanumericp adds Nd"
  '(#t #t #f)
  (map c:alphanumericp '(1632 65 8364)))
(test-equal "graphicp excludes separators, controls, surrogates and unassigned"
  '(#t #f #f #f #f)
  (map c:graphicp '(65 160 8232 65535 55296)))
(test-equal "printablep excludes controls, surrogates and unassigned"
  '(#t #f #f)
  (map c:printablep '(160 65535 55296)))
(test-equal "blankp is Zs"
  '(#t #t #f)
  (map c:blankp '(160 12288 9)))

(test-end "schemacs_editor_character")

;; ------------------------------------------------------------------
;; Display tables and glyph codes (`disp-table.el')
;; ------------------------------------------------------------------
(test-begin "schemacs_editor_disp_table")
(let ((dt (d:make-display-table)))
  (test-equal "a new display table's selective-display slot is empty"
    #f (d:display-table-slot dt 'selective-display))
  (test-equal "a slot name and its number select the same slot"
    #f (d:display-table-slot dt 4))
  (let ((g (d:make-glyph-code #\a 'bold)))
    (test-equal "glyph-char answers the character code"
      97 (d:glyph-char g))
    (test-equal "glyph-face answers the face symbol"
      'bold (d:glyph-face g))
    (test-equal "a glyph with no face answers nil"
      #f (d:glyph-face (d:make-glyph-code #\a)))
    (d:set-display-table-slot dt 'selective-display (vector g)))
  (test-equal "the slot stores the vector"
    #(4194401) (d:display-table-slot dt 'selective-display))
  (test-assert "an invalid slot name signals"
    (guard (e (else #t))
      (d:display-table-slot dt 'not-a-slot)
      #f)))
(parameterize ((*standard-display-table* (d:make-display-table)))
  (d:standard-display-unicode-special-glyphs)
  (test-equal "box drawing glyphs are installed in the slots"
    #x2502
    (d:glyph-char (d:display-table-slot (*standard-display-table*)
                                        'vertical-border)))
  (d:standard-display-ascii #\a "xy")
  (test-equal "standard-display-ascii maps a character to its string"
    #(120 121)
    (char-table-range (*standard-display-table*) 97))
  (d:standard-display-default #\a #\a)
  (test-equal "standard-display-default clears the mapping"
    #f
    (char-table-range (*standard-display-table*) 97)))
(test-end "schemacs_editor_disp_table")
