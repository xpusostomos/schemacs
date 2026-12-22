(define-library (schemacs disp-table)
  ;; This library mirrors GNU Emacs's `disp-table.el` - the table that
  ;; says how a character is *drawn* as against how it is stored.
  ;;
  ;; GNU Emacs renders a control character in the buffer as its caret
  ;; notation: the carriage return (a single character) is drawn as the
  ;; two-cell glyph ^M, and point takes one keystroke to cross it. Tabs
  ;; are drawn as whitespace up to the next tab stop. This layer converts
  ;; buffer characters to screen glyphs and maps buffer columns to screen
  ;; columns, so that the renderer above it only ever deals in cells.
  ;;
  ;; A glyph is not always one cell wide, and that is the thing this
  ;; library exists to get right. A tab is several cells; a caret notation
  ;; is two; and a CJK ideograph is *one character* and *two cells*. So a
  ;; display string's length is not its width, and anything that walks a
  ;; line counting characters to find a screen column is wrong as soon as
  ;; the line holds a wide character. `char-display-width' is the width;
  ;; `line-display-offsets' and `expand-line-glyphs' are the two ways the
  ;; renderer walks a line without confusing the two. Emacs keeps the same
  ;; two facts apart in `struct glyph', which carries a display string and
  ;; a `pixel_width' and does not assume they agree.
  ;;
  ;; `*tab-width*' is `character.sld''s - defined there rather than here
  ;; because `char-width' of a tab is `tab-width', and that library cannot
  ;; import this one.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of.

  (import
    (scheme base)
    (scheme char)
    ;; `DISPLAY' is not in `(scheme base)'; forgetting it reports as an
    ;; unbound variable at run time, when the renderer first draws a
    ;; line - the same trap as a missing `(scheme case-lambda)' (see
    ;; ENGINE-FINDINGS.txt), and one that the unit tests do not catch
    ;; because they never render.
    (only (scheme write) display)
    ;; `char-width' is `character.c''s, and `*tab-width*' is defined there
    ;; too because `CHARACTER_WIDTH' reads it - see the note above.
    (only (schemacs character) *tab-width* char-width)
    ;; GNU Emacs's display tables (`disp-table.el'): a char-table with
    ;; purpose `display-table' and eighteen extra slots.
    (only (schemacs chartab)
          make-char-table char-table-p
          char-table-extra-slot set-char-table-extra-slot
          set-char-table-range)
    (only (schemacs symbol-props) get put)
    (only (schemacs faces) face-list face-id)
    (only (guile) ash logand logior))

  (export
   *tab-width*
   char-display-cursor-width
   char-display-glyph
   char-display-width
   display-text-width
   expand-line-display
   expand-line-glyphs
   line-display-offsets
   ;; `disp-table.el': display tables and glyph codes
   make-display-table
   display-table-slot set-display-table-slot
   make-glyph-code glyph-char glyph-face
   *standard-display-table*
   standard-display-unicode-special-glyphs
   standard-display-ascii standard-display-default)

  (begin

    ;; One-character strings, made once. `(string c)` for the ordinary
    ;; character is one heap allocation, and a redisplay makes one per
    ;; column of every row - 1,920 of them for an 80x24 frame, on every
    ;; keystroke. GNU Emacs has no such allocation to make: a
    ;; `CHAR_GLYPH` holds the character itself (`glyph->u.ch`), and the
    ;; string is built once per *run* when it is written. The cache is
    ;; the equivalent here for the common case - a printable character
    ;; below 256 - and the else branch still makes a fresh string for
    ;; anything else, and for tabs and caret notations, whose text
    ;; depends on the column or on the character.
    ;;
    ;; The 256 is ASCII plus Latin-1: both are single characters drawn as
    ;; themselves, and 256 entries is 2 KB.
    ;;--------------------------------------------------------------
    (define %char-glyph-cache (make-vector 256 #f))

    (define (char-display-glyph c col)
      ;; The display string for the buffer character C drawn at screen
      ;; column COL. This is *what is written*; how many cells it takes
      ;; up is `char-display-width', and the two differ for a wide
      ;; character, whose glyph is one character and two cells.
      ;;--------------------------------------------------------------
      (cond
       ((char=? c #\tab)
        (make-string
         (- (*tab-width*) (modulo col (*tab-width*)))
         #\space))
       ((and (char<? c #\space))
        (string #\^ (integer->char (+ 64 (char->integer c)))))
       ((= (char->integer c) 127)
        "^?")
       ((< (char->integer c) 256)
        (let* ((i (char->integer c))
               (s (vector-ref %char-glyph-cache i)))
          (or s
              (let ((new (string c)))
                (vector-set! %char-glyph-cache i new)
                new))))
       (else (string c))))

    (define (char-display-width c col)
      ;; How many screen cells C occupies drawn at column COL.
      ;;
      ;; For the characters `char-display-glyph' substitutes - a tab, a
      ;; caret notation - the glyph's *length* is its width: the spaces a
      ;; tab expands to, and the two characters of `^M'. For a character
      ;; drawn as itself it is `char-width', which is where a wide
      ;; character is wider than it is long.
      ;;
      ;; If `char-display-glyph' ever substitutes for another character,
      ;; this has to be told about it - the two conds must agree.
      ;;--------------------------------------------------------------
      (let ((ci (char->integer c)))
        (if (or (char=? c #\tab) (< ci #x20) (= ci 127))
            (string-length (char-display-glyph c col))
            (char-width c))))

    (define (char-display-cursor-width c col)
      ;; How many cells a cursor drawn over C at column COL takes up: the
      ;; width of C's *first* glyph.
      ;;
      ;; Emacs draws the cursor on the glyph at point, so a wide
      ;; character - one glyph, two cells - gets a two-cell cursor, while
      ;; a tab or a caret notation, which are several one-cell glyphs,
      ;; gets a one-cell one. `char-display-width' is the wrong answer
      ;; here: that is the width of the whole substitution. A zero-width
      ;; character, which has no glyph of its own, is given one cell so
      ;; that the cursor is always visible.
      ;;--------------------------------------------------------------
      (let ((ci (char->integer c)))
        (if (or (char=? c #\tab) (< ci #x20) (= ci 127))
            1
            (max 1 (char-width c)))))

    (define (expand-line-display str width)
      ;; Expand a whole line string into its display form (caret
      ;; notation for control characters, tabs to tab stops) up to WIDTH
      ;; screen cells: the concatenation of the line's glyphs. The glyph
      ;; that crosses WIDTH is still written whole, as it always was; the
      ;; renderer clips what it draws, and clipping by *column* is now
      ;; its business rather than a `string-length' in here.
      ;;--------------------------------------------------------------
      (call-with-port (open-output-string)
        (lambda (port)
          (let loop ((i 0) (col 0))
            (when (and (< i (string-length str)) (< col width))
              (let ((ch (string-ref str i)))
                (display (char-display-glyph ch col) port)
                (loop (+ i 1) (+ col (char-display-width ch col))))))
          (get-output-string port))))

    (define (expand-line-glyphs str)
      ;; STR as a list of its glyph strings, one per buffer character, in
      ;; order. `expand-line-display' is the concatenation of this; the
      ;; renderer wants it apart from that, because a *run* of characters
      ;; sharing a face is drawn as a slice of this list, and only the
      ;; character count indexes that slice. Slicing the concatenation
      ;; would mean indexing a string by a screen column, which is wrong
      ;; the moment a glyph is not one cell wide.
      ;;--------------------------------------------------------------
      (let loop ((i 0) (col 0) (acc '()))
        (if (>= i (string-length str))
            (reverse acc)
            (let ((ch (string-ref str i)))
              (loop (+ i 1)
                    (+ col (char-display-width ch col))
                    (cons (char-display-glyph ch col) acc))))))

    (define (line-display-offsets str)
      ;; Where each buffer column of STR is drawn, as a list of
      ;; LENGTH+1 screen columns - the last being the line's own display
      ;; width. `current-line-display-column' answers the same thing for
      ;; one column at a time; a line drawn in *runs* needs all of them at
      ;; once, because a run has to be cut in screen cells rather than in
      ;; buffer characters (a tab before the run has already moved the
      ;; text along).
      ;;--------------------------------------------------------------
      (let loop ((i 0) (col 0) (acc '()))
        (cond
         ((>= i (string-length str)) (reverse (cons col acc)))
         (else
          (let ((ch (string-ref str i)))
            (loop (+ 1 i)
                  (+ col (char-display-width ch col))
                  (cons col acc)))))))

    (define (display-text-width text col)
      ;; How many screen cells the string TEXT takes drawn from screen
      ;; column COL. A glyph's width is what `char-display-width' answers;
      ;; this is the same sum over a whole string, which is what a
      ;; `display' text property substituted for a character is made of -
      ;; and the string's own tabs expand from the column it starts at.
      ;;
      ;; **It is not `string-width'** (`character.c:466'): that one sums
      ;; `char-width' and knows nothing about the column, so a tab in it
      ;; is `tab-width' cells wherever it starts. This is the renderer's
      ;; measure and takes the column for that reason. The one caller
      ;; that wanted a plain string - `check_display_width'
      ;; (`indent.c:567'), which measures a `display' property from
      ;; column zero - uses `(schemacs character)''s
      ;; `string-width' instead, which is what the C does there too.
      ;;--------------------------------------------------------------
      (let loop ((i 0) (end col))
        (if (>= i (string-length text))
            (- end col)
            (let ((ch (string-ref text i)))
              (loop (+ i 1) (+ end (char-display-width ch end)))))))


    ;;----------------------------------------------------------------
    ;; Display tables and glyph codes (`disp-table.el')
    ;;----------------------------------------------------------------
    ;;
    ;; A display table is a char-table (`make-char-table') whose purpose
    ;; is `display-table'; the purpose symbol carries the extra-slot
    ;; count in its `char-table-extra-slots' property, as in Emacs.  The
    ;; slot names below are the C table's eighteen slots in order.
    (put 'display-table 'char-table-extra-slots 18)

    (define (make-display-table)
      ;; GNU Emacs's `make-display-table' (`disp-table.el:34'): "Return a
      ;; new, empty display table."
      ;;--------------------------------------------------------------
      (make-char-table 'display-table #f))

    (put 'truncation 'display-table-slot 0)
    (put 'wrap 'display-table-slot 1)
    (put 'escape 'display-table-slot 2)
    (put 'control 'display-table-slot 3)
    (put 'selective-display 'display-table-slot 4)
    (put 'vertical-border 'display-table-slot 5)
    (put 'box-vertical 'display-table-slot 6)
    (put 'box-horizontal 'display-table-slot 7)
    (put 'box-down-right 'display-table-slot 8)
    (put 'box-down-left 'display-table-slot 9)
    (put 'box-up-right 'display-table-slot 10)
    (put 'box-up-left 'display-table-slot 11)
    (put 'box-double-vertical 'display-table-slot 12)
    (put 'box-double-horizontal 'display-table-slot 13)
    (put 'box-double-down-right 'display-table-slot 14)
    (put 'box-double-down-left 'display-table-slot 15)
    (put 'box-double-up-right 'display-table-slot 16)
    (put 'box-double-up-left 'display-table-slot 17)

    (define (%display-table-slot-number slot)
      (if (number? slot)
          slot
          (or (get slot 'display-table-slot)
              (error "Invalid display-table slot name: ~a" slot))))

    (define (display-table-slot display-table slot)
      ;; GNU Emacs's `display-table-slot' (`disp-table.el:65'): "Return
      ;; the value of the extra slot in DISPLAY-TABLE named SLOT."
      ;;--------------------------------------------------------------
      (char-table-extra-slot display-table
                             (%display-table-slot-number slot)))

    (define (set-display-table-slot display-table slot value)
      ;; GNU Emacs's `set-display-table-slot' (`disp-table.el:84'): "Set
      ;; the value of the extra slot in DISPLAY-TABLE named SLOT to
      ;; VALUE."
      ;;--------------------------------------------------------------
      (set-char-table-extra-slot display-table
                                 (%display-table-slot-number slot)
                                 value))

    (define (make-glyph-code char . rest)
      ;; GNU Emacs's `make-glyph-code' (`disp-table.el:284'): "Return a
      ;; glyph code representing char CHAR with face FACE."  Emacs's
      ;; comment: "we have 32 - 3(LSB) - 1(SIGN) - 22(CHAR) = 6 bits for
      ;; face id" - a larger face id cannot be packed and is kept as a
      ;; cons, which `glyph-char' and `glyph-face' understand as Emacs's
      ;; do.
      ;;--------------------------------------------------------------
      (let ((face (if (pair? rest) (car rest) #f)))
        (if (not face)
            (if (char? char) (char->integer char) char)
            (let ((fid (face-id face))
                  (code (if (char? char) (char->integer char) char)))
              (if (< fid 64)
                  (logior code (ash fid 22))
                  (cons code fid))))))

    (define (glyph-char glyph)
      ;; GNU Emacs's `glyph-char' (`disp-table.el:322'): "Return the
      ;; character of glyph code GLYPH."
      ;;--------------------------------------------------------------
      (if (pair? glyph)
          (car glyph)
          (logand glyph #x3fffff)))

    (define (glyph-face glyph)
      ;; GNU Emacs's `glyph-face' (`disp-table.el:329'): "Return the face
      ;; of glyph code GLYPH, or nil if glyph has default face."
      ;;--------------------------------------------------------------
      (let ((face-id-number (if (pair? glyph) (cdr glyph) (ash glyph -22))))
        (and (> face-id-number 0)
             (let loop ((faces (face-list)))
               (cond ((null? faces) #f)
                     ((= (face-id (car faces)) face-id-number)
                      (car faces))
                     (else (loop (cdr faces))))))))

    (define *standard-display-table* (make-parameter #f))
    ;; ^ GNU Emacs's `standard-display-table' (`xdisp.c`), the table
    ;; used for every buffer that has no `buffer-display-table' of its
    ;; own.  It is named `*standard-display-table*' because dynamically
    ;; bound variables carry stars in this tree; `editfns.scm` imports
    ;; and re-exports it, and hideshow parameterizes it.

    (define (standard-display-unicode-special-glyphs)
      ;; GNU Emacs's `standard-display-unicode-special-glyphs'
      ;; (`disp-table.el:178'): display the box-drawing glyphs using
      ;; Unicode characters.
      ;;--------------------------------------------------------------
      (let ((table (or (*standard-display-table*)
                       (make-display-table))))
        (unless (*standard-display-table*)
          (*standard-display-table* table))
        (set-display-table-slot table 'vertical-border (make-glyph-code #x2502))
        (set-display-table-slot table 'box-vertical (make-glyph-code #x2502))
        (set-display-table-slot table 'box-horizontal (make-glyph-code #x2500))
        (set-display-table-slot table 'box-down-right (make-glyph-code #x250c))
        (set-display-table-slot table 'box-down-left (make-glyph-code #x2510))
        (set-display-table-slot table 'box-up-right (make-glyph-code #x2514))
        (set-display-table-slot table 'box-up-left (make-glyph-code #x2518))
        (set-display-table-slot table 'box-double-vertical (make-glyph-code #x2551))
        (set-display-table-slot table 'box-double-horizontal (make-glyph-code #x2550))
        (set-display-table-slot table 'box-double-down-right (make-glyph-code #x2554))
        (set-display-table-slot table 'box-double-down-left (make-glyph-code #x2557))
        (set-display-table-slot table 'box-double-up-right (make-glyph-code #x255a))
        (set-display-table-slot table 'box-double-up-left (make-glyph-code #x255d))))

    (define (standard-display-ascii c s)
      ;; GNU Emacs's `standard-display-ascii' (`disp-table.el:235'):
      ;; "Display character C using printable string S."
      ;;--------------------------------------------------------------
      (let ((table (or (*standard-display-table*)
                       (make-display-table))))
        (unless (*standard-display-table*)
          (*standard-display-table* table))
        (set-char-table-range table
                              (if (char? c) (char->integer c) c)
                              (list->vector (map char->integer (string->list s))))))

    (define (standard-display-default l h)
      ;; GNU Emacs's `standard-display-default' (`disp-table.el:219'):
      ;; "Display characters in the range L to H using the default
      ;; notation."
      ;;--------------------------------------------------------------
      (let ((table (or (*standard-display-table*)
                       (make-display-table))))
        (unless (*standard-display-table*)
          (*standard-display-table* table))
        (let loop ((i (if (char? l) (char->integer l) l))
                   (limit (if (char? h) (char->integer h) h)))
          (when (<= i limit)
            (when (and (>= i #x20) (<= i #x3fffff))
              (set-char-table-range table i #f))
            (loop (+ i 1) limit)))))
    ))
