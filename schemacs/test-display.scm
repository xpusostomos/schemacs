(define-library (schemacs test-display)
  ;; A display with nothing behind it: the object a test uses when it
  ;; needs *a* display and does not care which one.
  ;;
  ;; Three suites were already doing this by borrowing a front end, each
  ;; with a comment saying so - `faces-tests.scm' and
  ;; `tty-editor-tests.scm' subclassed `<tty-display>' ("a terminal
  ;; object with nothing behind it - no curses is started"), and
  ;; `mouse-tests.scm' subclassed `<pgtk-display>' for its pixel
  ;; geometry. That is what put a front end's library in the *editor's*
  ;; test files, which is the one thing the platform split is supposed to
  ;; prevent. This is that object, said once.
  ;;
  ;; What it answers:
  ;;
  ;;   * the geometry is *fields* - `screen-size', `column-width',
  ;;     `line-height', `display-color-cells' - so a test can be a 24x80
  ;;     terminal (1x1 per character, as Emacs's `make_terminal_frame'
  ;;     makes it) or a window system's pixels, and the redisplay's
  ;;     arithmetic can be exercised either way;
  ;;   * `write-glyphs!' records what was drawn instead of drawing it,
  ;;     which is also useful in its own right: a test can ask what the
  ;;     redisplay wrote;
  ;;   * `delete-frame-display!' counts the frames it has been told about
  ;;     and destroys no surface, which is what a `terminal->delete_frame_hook'
  ;;     for a display with no window system answers - and what lets
  ;;     `delete-frame` be tested without one;
  ;;   * `read-input-event' answers the events a test has *scripted*, in
  ;;     order, and `#f' when they run out - which is what a timed-out
  ;;     read answers, so a script that ends is a read that timed out;
  ;;   * `key-event->key' names a *keycode* only as far as the terminal
  ;;     does the same thing to it, and no further. Naming a keycode is
  ;;     the *terminal's* table (`term.sld's `function-key-names''), so a
  ;;     test that feeds an ncurses keycode and asserts its name is
  ;;     testing the terminal and belongs with the terminal, not here.
  ;;
  ;;     **But a character is not a keycode, and it is normalised to its
  ;;     integer here** - the same clause the terminal has, for the same
  ;;     reason. `make_lispy_event' for a terminal is `keyboard.c:8301':
  ;;     "buf.kind = ASCII_KEYSTROKE_EVENT; buf.code = cbuf[i];" - *the
  ;;     byte is the event*, and `term.sld' says so with
  ;;     `((char? ev) (char->integer ev))'. Emacs has no character type
  ;;     at all (`?a' *is* 97), so a test written in the Emacs idiom
  ;;     feeds `(integer->char 21)' for `C-u' and `#\a' for `a', which is
  ;;     exactly what the terminal's display is given by `getch'.
  ;;
  ;;     Leaving them as characters is not a stub that draws nowhere, it
  ;;     is a stub that answers a value no display produces: a terminal
  ;;     hands up the byte *21*, and Emacs has no character type for it to
  ;;     be a character of. `keymap-index' does read a character as the
  ;;     event its code point names, so the stub is not fatal today - but a
  ;;     test written in the Emacs idiom feeds the integer, and one that
  ;;     feeds a character is asserting on this tree's own convenience
  ;;     rather than on the terminal's behaviour.
  ;;
  ;; The selection generics are not implemented here: `dispnew.sld' gives
  ;; `<display>' defaults that answer nil, which is what a display with no
  ;; clipboard has to say, and `select-tests.scm' subclasses this to hold
  ;; one.

  (import
    (scheme base)
    (oop goops)
    ;; The face-token interning below is Guile's hash table, as
    ;; `(schemacs minibuf)' uses it for the same job.
    (only (guile) hash-ref hash-set! make-hash-table)
    ;; The renderer's own cell measure, so the cell model's answer is
    ;; the one the row builder would give.
    (only (schemacs disp-table) display-text-width)
    (only (schemacs glyph)
          %glyph-char glyph-char->string glyph-face-id glyph-pixel-width glyph-row-y
          glyph-row-glyphs-areas
          glyph-area-left-margin glyph-area-right-margin
          glyph-string-row glyph-string-w glyph-string-area glyph-string-x
          glyph-string-glyph-range)
    (only (schemacs dispnew)
          <display>
          clear-frame-area! clear-end-of-line! ensure-surface!
          column-width
          delete-frame-display! glyphs->text
          display-cell-size display-color-cells display-set-size!
          *mouse-event-keys*
          face-metrics face-text-width
          draw-window-cursor! erase-window-cursor! flush-display!
          ;; The generic the `terminal-cursor` slot below records, so
          ;; the method attaches to the display interface's own.
          set-terminal-cursor!
          cursor-to! raw-cursor-to! clear-to-end! clear-frame!
          update-begin! update-end! set-terminal-modes! reset-terminal-modes!
          key-event->key line-height
          read-input-event realize-face resume-display! screen-size
          suspend-display! update-window-begin! update-window-end!
          write-glyphs! draw-glyph-string))

  ;; `(make <test-display> #:rows 24)' is the constructor - GOOPS gives
  ;; `<class>' and keyword arguments rather than the `make<...>' names the
  ;; R7RS records in this tree have - and `(is-a? ...)' the predicate.
  (export <test-display>
          test-display-rows set!test-display-rows
          test-display-columns set!test-display-columns
          test-display-line-height set!test-display-line-height
          test-display-column-width set!test-display-column-width
          test-display-color-cells set!test-display-color-cells
          test-display-script set!test-display-script
          test-display-glyphs set!test-display-glyphs
          test-display-cursor set!test-display-cursor
          test-display-terminal-cursor set!test-display-terminal-cursor
          test-display-frames-deleted set!test-display-frames-deleted)

  (begin

    (define-class <test-display> (<display>)
      ;; A terminal's geometry by default - `(cols) x (lines)' with one
      ;; character to a cell - so a suite that says nothing gets what
      ;; `tty-editor-tests.scm' used to borrow a `<tty-display>' for.
      (rows        #:init-value 24 #:init-keyword #:rows
                   #:accessor test-display-rows
                   #:setter set!test-display-rows)
      (columns     #:init-value 80 #:init-keyword #:columns
                   #:accessor test-display-columns
                   #:setter set!test-display-columns)
      (line-height #:init-value 1 #:init-keyword #:line-height
                   #:accessor test-display-line-height
                   #:setter set!test-display-line-height)
      (column-width #:init-value 1 #:init-keyword #:column-width
                    #:accessor test-display-column-width
                    #:setter set!test-display-column-width)
      (color-cells #:init-value 8 #:init-keyword #:color-cells
                   #:accessor test-display-color-cells
                   #:setter set!test-display-color-cells)
      ;; The events `read-input-event' answers with, in order; and what
      ;; has been drawn, most recent first.
      (script      #:init-value '() #:init-keyword #:script
                   #:accessor test-display-script
                   #:setter set!test-display-script)
      (glyphs      #:init-value '() #:accessor test-display-glyphs
                   #:setter set!test-display-glyphs)
      ;; The last cursor position asked for, as `(ROW COLUMN TYPE)'.
      (cursor      #:init-value #f #:accessor test-display-cursor
                   #:setter set!test-display-cursor)
      ;; Where the terminal's own cursor was *placed*, as `(ROW COLUMN)' -
      ;; `set-terminal-cursor!`'s record. It is a separate call from the
      ;; drawn cursor, and the two are fed from different arguments in
      ;; `render!`; a test that reads this one sees a mix-up between them.
      (terminal-cursor #:init-value #f #:accessor test-display-terminal-cursor
                       #:setter set!test-display-terminal-cursor)
      ;; How many frames have been deleted off this display - what
      ;; `delete-frame-display!' counts, which is a *terminal's* answer
      ;; (a tty keeps its frames and its surface; a window system
      ;; destroys the frame's window). Counting rather than drawing is
      ;; all a stub can do, and it is enough to see that the deletion
      ;; reached the display at all.
      (frames-deleted #:init-value 0
                      #:accessor test-display-frames-deleted
                      #:setter set!test-display-frames-deleted))

    (define-method (screen-size (d <test-display>))
      ;; **In pixels, which is the interface's unit** - Emacs's
      ;; `FRAME_PIXEL_WIDTH' and `FRAME_PIXEL_HEIGHT'. The display is
      ;; configured in *cells* (`#:columns', `#:rows') because that is
      ;; how a test thinks about a screen, and this multiplies them out
      ;; by the cell it was given, so that a display with a 9x20 cell
      ;; answers 720x480 for 80x24 - rather than answering in cells and
      ;; then being divided by the cell size again by
      ;; `display-rows-cols'.
      ;;
      ;; A terminal's cell is 1x1, so the two spellings coincide there,
      ;; which is why the `(cons columns rows)' this used to answer was
      ;; right for every test until one gave the display a real font.
      ;;--------------------------------------------------------------
      (cons (* (test-display-columns d) (test-display-column-width d))
            (* (test-display-rows d) (test-display-line-height d))))

    (define-method (column-width (d <test-display>)) (test-display-column-width d))
    (define-method (line-height (d <test-display>)) (test-display-line-height d))
    (define-method (face-metrics (d <test-display>) face-attrs)
      ;; One height for every face, like a terminal - unless a test asks
      ;; for otherwise, this display has no font to ask.
      ;;--------------------------------------------------------------
      (cons 0 (max 1 (test-display-line-height d))))

    (define-method (face-text-width (d <test-display>) face-attrs text)
      ;; The cell model: TEXT's display cells times the test display's
      ;; column width, which is what its glyph widths already are.
      ;;--------------------------------------------------------------
      (* (display-text-width text 0) (test-display-column-width d)))

    (define-method (display-set-size! (d <test-display>) width height)
      ;; A test display takes the size it is asked for, which is what lets
      ;; a test see `adjust-frame-size!' do something.
      ;;--------------------------------------------------------------
      (set!test-display-columns
       d (max 1 (quotient width (test-display-column-width d))))
      (set!test-display-rows
       d (max 1 (quotient height (test-display-line-height d))))
      #t)

    (define-method (display-cell-size (d <test-display>))
      ;; The real size of one character. It is asked by
      ;; `frame-char-height', which `text-scale-min-amount'
      ;; (`face-remap.el') is bounded by, and by `adjust-frame-size!',
      ;; which converts a pixel size into rows and columns.
      ;;--------------------------------------------------------------
      (cons (test-display-column-width d) (test-display-line-height d)))
    (define-method (display-color-cells (d <test-display>)) (test-display-color-cells d))

    (define-method (write-glyphs! (d <test-display>) window row area x
                                  glyphs len . rest)
      ;; Nothing is drawn anywhere; each run's cells and where they would
      ;; have gone are kept, newest first - joined, so that what a test
      ;; reads back is the run's text as a device would write it. The split
      ;; is the backend's, as it is in Emacs: a run is a maximal stretch of
      ;; one `face_id` (`fill_glyph_string`, `xdisp.c:31157`).
      ;;--------------------------------------------------------------
      ;; The optional START is the C's `glyph *string` pointer into the
      ;; row's glyph array: draw LEN glyphs beginning at index START.
      (let* ((start (if (pair? rest) (car rest) 0))
             (end-all (+ start len))
             (y (glyph-row-y row)))
        (let loop ((i start) (col x))
          (when (< i end-all)
            (let* ((g (vector-ref glyphs i))
                   (token (glyph-face-id g))
                   (end (let scan ((j (+ i 1)))
                          (if (and (< j end-all)
                                   (eqv? (glyph-face-id (vector-ref glyphs j))
                                         token))
                              (scan (+ j 1))
                              j)))
                   (parts (let build ((j i) (acc '()))
                            (if (>= j end)
                                (reverse acc)
                                (build (+ j 1)
                                       (cons (glyph-char->string
                                             (%glyph-char
                                              (vector-ref glyphs j)))
                                             acc)))))
                   (cells (let sum ((j i) (n 0))
                            (if (>= j end)
                                n
                                (sum (+ j 1)
                                     (+ n (glyph-pixel-width
                                           (vector-ref glyphs j))))))))
              (set!test-display-glyphs
               d (cons (list (apply string-append parts) y col token)
                       (test-display-glyphs d)))
              (loop end (+ col cells)))))))

    (define-method (draw-glyph-string (d <test-display>) s)
      ;; The recording backend's glyph-string painter: hand the string's
      ;; row slice to `write-glyphs!`, which records the run instead of
      ;; drawing it.
      ;;--------------------------------------------------------------
      (let* ((row (glyph-string-row s))
             (area-num (glyph-string-area s))
             (area (cond ((= area-num glyph-area-left-margin) 'left-margin)
                         ((= area-num glyph-area-right-margin) 'right-margin)
                         (else 'text)))
             (range (glyph-string-glyph-range s))
             (vec (vector-ref (glyph-row-glyphs-areas row) area-num)))
        (write-glyphs! d (glyph-string-w s) row area (glyph-string-x s)
                       vec (cdr range) (car range))))

    (define-method (ensure-surface! (d <test-display>)) #t)

    (define-method (clear-frame-area! (d <test-display>))
      (set!test-display-glyphs d '()))

    (define-method (clear-frame! (d <test-display>))
      ;; `tty_clear_frame`: the screen is wiped. A stub display has no
      ;; screen of its own, so its record of what was drawn is what goes -
      ;; the same answer `clear-frame-area!` gives, and for the same
      ;; reason: a test reading the script must see that the frame was
      ;; emptied.
      ;;--------------------------------------------------------------
      (set!test-display-glyphs d '()))

    (define-method (cursor-to! (d <test-display>) window vpos hpos)
      ;; `tty_cursor_to`: a stub display has no cursor to move, and the
      ;; *rows* it draws are placed by `write-glyphs!` from the row's own
      ;; y. Nothing to do - but the method has to exist, because the
      ;; redisplay calls it after a row that filled the width (GNU
      ;; Emacs's `write_row` ends with `cursor_to (f, vpos, 0)`).
      ;;--------------------------------------------------------------
      #t)

    (define-method (clear-end-of-line! (d <test-display>) window row area x
                                       width token)
      ;; Recorded as the spaces it would draw, so a test reading the
      ;; script can see that a row's tail was blanked.
      ;;--------------------------------------------------------------
      (let ((y (glyph-row-y row)))
        (when (> width 0)
          (set!test-display-glyphs
           d (cons (list (make-string width #\space) y x token)
                   (test-display-glyphs d))))))

    (define-method (update-window-begin! (d <test-display>)) #t)
    (define-method (update-window-end! (d <test-display>)) #t)

    (define-method (set-terminal-cursor! (d <test-display>) row column)
      ;; `render!` places the terminal's cursor once the frame is drawn,
      ;; from the saved cursor record. Recording it is what lets a test
      ;; see the two numbers that call is fed.
      ;;--------------------------------------------------------------
      (set!test-display-terminal-cursor d (list row column)))

    (define-method (erase-window-cursor! (d <test-display>) window row column
                                         width height ascent text token)
      (set!test-display-cursor d #f))

    (define-method (draw-window-cursor! (d <test-display>) window row column
                                        width height ascent type cursor-width
                                        text token)
      (set!test-display-cursor d (list row column type)))

    (define-method (flush-display! (d <test-display>)) #t)
    (define-method (suspend-display! (d <test-display>)) #t)
    (define-method (resume-display! (d <test-display>)) #t)

    (define-method (delete-frame-display! (d <test-display>))
      ;; A terminal's answer to Emacs's `terminal->delete_frame_hook`: the
      ;; frame goes and the display stays, because a tty's frames are
      ;; screens on one terminal and `tty_free_frame_resources' destroys
      ;; nothing. What a stub can do that a terminal cannot is *say* it was
      ;; asked, which is what makes `delete-frame`'s half of the pair
      ;; testable without a window system.
      ;;--------------------------------------------------------------
      (set!test-display-frames-deleted
       d (+ 1 (test-display-frames-deleted d)))
      #t)

    (define-method (read-input-event (d <test-display>) timeout)
      ;; The next scripted event, or #f when the script has run out -
      ;; which is the answer a read that timed out gives, so a test that
      ;; wants a timeout scripts nothing (or lets the script run out).
      ;;--------------------------------------------------------------
      (let ((script (test-display-script d)))
        (if (null? script)
            #f
            (begin (set!test-display-script d (cdr script))
                   (car script)))))

    (define-method (key-event->key (d <test-display>) ev)
      ;; A character is a byte is an event, which is the terminal's first
      ;; clause (`term.sld') and the C's `buf.code = cbuf[i]'; anything
      ;; else the test fed is already the event the tests mean. See the
      ;; header: the terminal's keycode *table* is deliberately not here,
      ;; but this one step is not the table.
      ;;--------------------------------------------------------------
      (cond ((char? ev) (char->integer ev))
            ;; A mouse event is a list whose head is the key symbol
            ;; (`(down-mouse-1 POSN)'), and `key-event->key' answers the
            ;; key - the same arm the Gtk display has.
            ((and (pair? ev) (memq (car ev) *mouse-event-keys*))
             (car ev))
            (else ev)))

    (define %face-tokens (make-hash-table))
    (define %next-face-token 0)

    (define-method (realize-face (d <test-display>) face-attrs)
      ;; **A token, and a number**, as both real displays answer: the
      ;; terminal interns to an ncurses attribute number (`term.sld`'s
      ;; `tty-face-attribute'), the GTK display to a drawing token
      ;; (`realize-face-token'). Equal attributes get the same token,
      ;; which is what makes two runs comparable, and the first one
      ;; realized - the default face, at startup - is 0.
      ;;
      ;; It used to hand FACE-ATTRS back unchanged, which reads as
      ;; reasonable for a display that draws nothing and is not: the
      ;; callers put the answer in a run as its ATTRIBUTE, compare runs
      ;; with `equal?' and tokens with `='.
      ;;--------------------------------------------------------------
      (or (hash-ref %face-tokens face-attrs)
          (let ((token %next-face-token))
            (set! %next-face-token (+ token 1))
            (hash-set! %face-tokens face-attrs token)
            token)))

    ))
