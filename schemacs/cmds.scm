(define-library (schemacs cmds)
  ;; This library mirrors GNU Emacs's `cmds.c': the simple editing
  ;; commands and the one subroutine they run through.
  ;;
  ;; What is here so far is `self-insert-command' (`cmds.c:263') and
  ;; `internal-self-insert' (`cmds.c:312') beneath it, which is where
  ;; overwrite mode lives - the whole of the ` Ovwrt' behaviour is that
  ;; function's overwrite branch and nothing else.
  ;;
  ;; Not ported from `cmds.c': its other commands (`forward-char',
  ;; `backward-char', `newline', `delete-char', `kill-line', ...) still
  ;; live in `simple.sld', where the original author put them. They belong
  ;; here; moving them is its own piece of work, and this library is the
  ;; seat they will move to. Also not ported: the abbrev expansion at the
  ;; top of `internal_self_insert' (`expand-abbrev' and the
  ;; `no-self-insert' property), because `abbrev-mode' is not here, and
  ;; the `auto-fill-function' call after the insert, because auto fill is
  ;; not here either. Both are marked at the point they would go.

  (import
    (scheme base)
    (scheme char)
    (only (guile) format most-positive-fixnum)
    (only (schemacs character) char-width characterp)
    ;; `auto-fill-chars` is a char-table, and `chartab.scm` is where
    ;; char-tables live.
    (only (schemacs chartab) char-table? char-table-range
          make-char-table set-char-table-range)
    (only (schemacs buffer)
          buffer-overwrite-mode current-buffer set-point buffer-pt buffer-beg
          buffer-z buffer-auto-fill-function buffer-read-only?)
    (only (schemacs editfns)
          char-after char-before delete-region goto-char insert
          insert-and-inherit
          line-beginning-position line-end-position point point-min point-max)
    ;; `replace_range`, which the overwrite branch is: the C replaces the
    ;; characters being covered in **one** change, where a delete and an
    ;; insert would be two. `del-range` is what `delete-char` below is
    ;; built on - the C's `del_range` - so it comes from the same library.
    (only (schemacs insdel) replace-range del-range)
    ;; `internal_self_insert`'s abbreviation branch (`cmds.c:412'): the
    ;; syntax of the character being typed and of the one before it, and
    ;; the expansion itself.
    (only (schemacs syntax) char-syntax)
    (only (schemacs abbrev) abbrev-mode-variable expand-abbrev)
    (only (schemacs indentc) current-column move-to-column)
    ;; "Barf if the key that invoked this was not a character": Emacs's
    ;; `bitch_at_user` is `(ding)`.
    (only (schemacs dispnew) ding)
    (only (schemacs command)
          define-command uarg->integer current-prefix-arg
          *last-command-event*)
    
    )

  (export
   internal-self-insert auto-fill-chars *internal-auto-fill-function*
   *post-self-insert-hook*
   backward-char beginning-of-line delete-char end-of-line forward-char
   self-insert-command self-insert-tab
   )

  (begin

    (define *post-self-insert-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `post-self-insert-hook' (`cmds.c:524'): "Hook run at
    ;; the end of `self-insert-command'.  This is run after inserting the
    ;; character." A parameter because Elisp `let`-binds it (`newline`
    ;; binds it to one entry for a programmatic call) and because a hook
    ;; list here is a value, not a symbol's function cell.
    ;;
    ;; **It lives here, beside the one thing that runs it**, and for the
    ;; same reason `auto-fill-chars` does: `subr.scm` - where `run-hooks`
    ;; is - is above `buffer.scm`, which this library imports, so the
    ;; hook is run by a plain `for-each`, as `insdel.scm` runs the change
    ;; hooks.

    (define (internal-self-insert c n)
      ;; GNU Emacs's `internal_self_insert' (`cmds.c:312'): "Insert N
      ;; times character C. If this insertion is suitable for direct
      ;; output (completely simple), return 0. A value of 1 indicates
      ;; this *might* not have been simple. A value of 2 means this did
      ;; things that call for an undo boundary."
      ;;
      ;; The return value is not read here: its two non-zero answers are
      ;; about undo amalgamation and hooks (`Qundo_auto__this_command_
      ;; amalgamating' and the `before/after-change-functions' test), and
      ;; neither is ported. It is answered anyway, because it is what the
      ;; function means.
      ;;
      ;; The overwrite branch in the middle is the whole of overwrite
      ;; mode. Two things about it are worth keeping in view because they
      ;; are easy to get wrong:
      ;;
      ;;   - it works by *moving point with `move-to-column'* and then
      ;;     asking how far it went. What has to be deleted is not simply
      ;;     N characters: it is however many characters it takes to
      ;;     cover the columns the new text will occupy, which is what
      ;;     makes overwriting a wide character with a narrow one (or the
      ;;     reverse) leave the rest of the line where it was.
      ;;   - it puts point back before doing anything (`SET_PT_BOTH (pos,
      ;;     pos_byte)'), because the move was a measurement and not a
      ;;     move.
      ;;
      ;; `Fchar_width' is `char-width', which is 0 for a newline, so the
      ;; `cwidth != 0' test is what makes a newline insert rather than
      ;; overwrite - as does the `c2 != '\n'' test for the character
      ;; already there.
      ;;--------------------------------------------------------------
      (let ((ed (current-buffer))
            (chars-to-delete 0)
            (spaces-to-insert 0)
            (hairy 0))
        (let ((overwrite (buffer-overwrite-mode ed)))
          (when (and overwrite (< (point) (point-max)))
            ;; "This is the character after point."
            (let ((c2 (char-after (point))))
              (cond
               ;; "Overwriting in binary-mode always replaces C2 by C."
               ((eq? overwrite 'overwrite-mode-binary)
                (set! chars-to-delete n))
               ;; "Overwriting in textual-mode doesn't always do that.
               ;; It inserts newlines in the usual way, and inserts any
               ;; character at end of line or before a tab if it doesn't
               ;; use the whole width of the tab."
               ((and (not (char=? c #\newline))
                     (not (char=? c2 #\newline))
                     (not (= (char-width c) 0)))
                (let ((cwidth (char-width c))
                      (curcol (current-column)))
                  ;; The C's overflow guard, `n <= (min (MOST_POSITIVE_
                  ;; FIXNUM, PTRDIFF_MAX) - curcol) / cwidth'. It exists
                  ;; so that `curcol + n * cwidth' cannot overflow; with
                  ;; exact integers it can only be reached by an absurd
                  ;; repeat count, but the guard is the C's and dropping
                  ;; it would be a departure.
                  (when (<= n (quotient (- most-positive-fixnum curcol) cwidth))
                    (let* ((pos (point))
                           ;; "Column the cursor should be placed at
                           ;; after this insertion."
                           (target-clm (+ curcol (* n cwidth)))
                           ;; "The actual cursor position after the trial
                           ;; of moving to column TARGET_CLM. It is
                           ;; greater than TARGET_CLM if the TARGET_CLM
                           ;; is middle of multi-column character. In
                           ;; that case, the new point is set after that
                           ;; character."
                           (actual-clm (move-to-column target-clm #f)))
                      (set! chars-to-delete (- (point) pos))
                      (when (> actual-clm target-clm)
                        ;; "We will delete too many columns. Let's fill
                        ;; columns by spaces so that the remaining text
                        ;; won't move."
                        (let ((before (char-before)))
                          (if (and before (char=? before #\tab))
                              ;; "Rather than add spaces, let's just keep
                              ;; the tab."
                              (set! chars-to-delete (- chars-to-delete 1))
                              (set! spaces-to-insert (- actual-clm target-clm)))))
                      ;; the measurement is over: put point back
                      (goto-char pos))))))))
          ;; "Before insertion, `expand-abbrev' is executed if the
          ;; inserted character does not have word syntax and the
          ;; preceding character has" (`cmds.c:412'). The C then reads a
          ;; `no-self-insert' property off the abbreviation's hook symbol
          ;; to let it suppress the typed character; an abbreviation's
          ;; hook is a procedure here (abbrev.scm's named departure), so
          ;; that arm is not carried.
          (when (and (abbrev-mode-variable)
                     (not (char=? (char-syntax c) #\w))
                     (not (buffer-read-only? ed))
                     (> (point) (point-min))
                     (char=? (char-syntax (char-before)) #\w))
            (expand-abbrev))
          (if (> chars-to-delete 0)
              ;; The C's `replace_range (PT, to, string, true, true,
              ;; false)' followed by `Fforward_char (n)': the region is
              ;; replaced in **one** change by the character repeated N
              ;; times and the padding spaces, and point ends *after the
              ;; N characters* and before the spaces - which is what
              ;; leaves the cursor where the typed character is.
              ;;
              ;; The two `true's are `run_mod_hooks' and **`inherit'** -
              ;; the overwrite path inherits too.
              (let* ((start (point))
                     (string (string-append (make-string n c)
                                            (if (> spaces-to-insert 0)
                                                (make-string spaces-to-insert #\space)
                                                ""))))
                (replace-range start (+ start chars-to-delete) string
                               #t #t #f)
                (forward-char n))
              ;; `insert_and_inherit` (`cmds.c:471', `:475'), not
              ;; `insert`: a typed character takes the properties of the
              ;; text it lands next to, which is why typing at the end of
              ;; a propertized run extends the run.
              (when (> n 0)
                (insert-and-inherit (make-string n c))))
          ;; `internal_self_insert`'s last act before the hooks
          ;; (`cmds.c:482'): "if the character is in `auto-fill-chars`
          ;; and the buffer's `auto-fill-function` is non-nil", call
          ;; `internal-auto-fill`. The newline case moves point back over
          ;; the line break first, "so that filling and justification, if
          ;; any, know where the end is going to be" (`:488'), and steps
          ;; forward again afterwards.
          ;;
          ;; `internal-auto-fill` is `simple.el`'s and `simple.scm` is
          ;; above this library, so it arrives as a seam - the way
          ;; `*barf-if-buffer-read-only-function*` does. Nothing is
          ;; installed until `fill.scm` loads.
          (if (and (> n 0)
                   (let ((table auto-fill-chars))
                     (if (char-table? table)
                         (char-table-range table (char->integer c))
                         (memv c (list #\space #\newline))))
                   (buffer-auto-fill-function ed)
                   (*internal-auto-fill-function*))
              (let ((newline? (char=? c #\newline)))
                (if newline?
                    (set-point ed (- (buffer-pt ed) 1)))
                (let ((result ((*internal-auto-fill-function*))))
                  ;; "Test PT < ZV in case the auto-fill-function is
                  ;; strange."
                  (if (and newline?
                           (< (buffer-pt ed) (buffer-z ed))
                           (char=? (char-after (buffer-pt ed)) #\newline))
                      (set-point ed (+ (buffer-pt ed) 1)))
                  (if result (set! hairy 2)))))
          ;; `post-self-insert-hook` (`cmds.c:498'): "Run hooks for
          ;; electric keys." - the last thing the C does, and after the
          ;; auto-fill branch, so `newline`'s own post-processing runs
          ;; when the insertion it triggered has settled.
          (for-each (lambda (f) (f)) (*post-self-insert-hook*))
          hairy)))

    (define auto-fill-chars
      ;; GNU Emacs's `auto-fill-chars' (`character.c:1107'): "A char-table
      ;; for characters which invoke auto-filling. Such characters have
      ;; the value t in this table."
      ;;
      ;; **`character.c`'s, and it lives here**, next to its only reader:
      ;; `internal_self_insert`'s test is the whole of its use, and
      ;; `character.scm` cannot hold it - a char-table brings
      ;; `chartab.scm` in, which brings `intervals.scm`, which imports
      ;; `buffer.scm`, whose `buffer-text` imports `character.scm`: a
      ;; cycle. `cmds.c` is where the test is.
      ;;--------------------------------------------------------------
      (let ((table (make-char-table 'auto-fill-chars #f)))
        ;; The C sets `' '` and `'\n'`, which are integers there; a
        ;; range here is an integer too.
        (set-char-table-range table (char->integer #\space) #t)
        (set-char-table-range table (char->integer #\newline) #t)
        table))

    (define *internal-auto-fill-function* (make-parameter #f))
    ;; ^ `simple.el`'s `internal-auto-fill`, installed by `fill.scm` as
    ;; it loads (`(*internal-auto-fill-function* internal-auto-fill)`).
    ;; A parameter, like `*barf-if-buffer-read-only-function*`: it is a
    ;; value crossing from a library above into this one, and a
    ;; parameter's setter is the only way to write another module's
    ;; binding.


    ;;------------------------------------------------------------------
    ;; The commands
    ;;------------------------------------------------------------------

    (define-command (self-insert-command count . char-arg)
      ;; GNU Emacs's `self-insert-command' (`cmds.c:263'). Its interactive
      ;; spec is
      ;;
      ;;   "(list (prefix-numeric-value current-prefix-arg)
      ;;          last-command-event)"
      ;;
      ;; - the character is **the event that invoked the command**, handed
      ;; to it as an argument, and the body is `internal_self_insert''s
      ;; one level up.
      ;;
      ;; **The character used to be re-derived here instead**, from the
      ;; chord in the frame's keymap lookup state, through the helper that
      ;; has since been deleted (`keymap-index-to-char'). It worked, and it
      ;; was a departure with
      ;; two costs: the command loop had to store the lookup state *before*
      ;; the lookup so that this command could still find it (a coupling
      ;; Emacs does not have, and there was a NOTE saying so), and a caller
      ;; that ran the command without a keymap lookup in progress got
      ;; nothing at all. `digit-argument' re-derived its digit the same
      ;; way, and the same one variable fixes both.
      ;;
      ;; Not carried: `translate_char (Vtranslation_table_for_input, c)',
      ;; because there is no `keyboard-translate-table' here (nor a
      ;; `translation-table-for-input' to consult); and
      ;; `call0 (Qundo_auto_amalgamate)', the undo amalgamation for a
      ;; repeated self-insert (`internal-self-insert' does the undo work
      ;; it can). `bitch_at_user' is `(ding)` (`cmds.c:292`), and the
      ;; branch below rings as Emacs rings.
      "Insert the character you type.
Whichever character C you type to run this command is inserted.
The numeric prefix argument N says how many times to repeat the insertion.
Before insertion, `expand-abbrev' is executed if the inserted character does
not have word syntax and the previous character in the buffer does.
After insertion, `internal-auto-fill' is called if
`auto-fill-function' is non-nil and if the `auto-fill-chars' table has
a non-nil value for the inserted character.  At the end, it runs
`post-self-insert-hook'."
      (interactive (list (uarg->integer 1 (current-prefix-arg))
                         (*last-command-event*)))
      ;; **CHAR is optional**, as the C's one optional ARG is: Emacs's
      ;; `self-insert-command` takes only the count and reads the
      ;; character from `last-command-event`, and a programmatic
      ;; `(self-insert-command N)` does the same. The interactive spec
      ;; below still passes the event explicitly - this tree's spelling,
      ;; and what the tests drive - and an explicit CHAR wins.
      (let ((char (if (pair? char-arg) (car char-arg)
                      (*last-command-event*))))
      ;; "if (XFIXNUM (n) < 0) error ("Negative repetition argument %d", n)"
      ;; - one formatted string, so the count is in the message and not an
      ;; irritant. Measured: "Negative repetition argument -1".
      (when (< count 0)
        (error (format #f "Negative repetition argument ~a" count)))
      ;; "Barf if the key that invoked this was not a character."
      ;;
      ;; `characterp' is the C's `CHARACTERP', so this is false for a
      ;; *named* key - but it is true for things the C's own
      ;; `internal_self_insert' can still be handed and this tree cannot:
      ;; a raw eight-bit byte character (`#x3FFF80' to `#x3FFFFF', which
      ;; is what the top of `MAX_CHAR' is for) and a *modified* event like
      ;; `M-x' (134217752, also below `MAX_CHAR'). `internal_self_insert
      ;; (int c, ...)' takes the code and its first act is `CHAR_STRING
      ;; (c, str)', which makes bytes out of any of them.
      ;;
      ;; This tree's `internal-self-insert' takes a *Scheme character*, and
      ;; Guile has none above `#x10FFFF' (measured: `(integer->char
      ;; #x10FFFF)' is the last one that works and `#x110000' raises), so
      ;; those events do nothing here rather than erroring. Emacs inserts
      ;; their bytes. It is the same gap `buffer-text.scm' names as "a byte
      ;; character has no character to be" - and `M-x' cannot reach this
      ;; command from the keymap, since a char-table cannot be indexed by
      ;; an event with modifier bits.
      ;;
      ;; Measured: `(self-insert-command 1 (logior 134217728 ?x))' inserts
      ;; nothing in Emacs 31.1 either, by a route that is `translate_char'
      ;; and `CHAR_STRING''s rather than this one.
      (if (or (not (characterp char)) (> char #x10FFFF))
          ;; "Barf if the key that invoked this was not a character" -
          ;; `bitch_at_user ()` is `(ding)`, and the insertion is
          ;; skipped; the command answers nil, as the C's `return Qnil`
          ;; after the branch does.
          (begin (ding) #f)
          (internal-self-insert (integer->char char) count))))

    ;; Not an Emacs command: Emacs binds C-i to
    ;; `indent-for-tab-command', which indents. This inserts a tab,
    ;; which is what a terminal's TAB does here until that is ported.
    (define-command (self-insert-tab count)
      "Insert N tab characters at point."
      (interactive "p")
      (let loop ((i 0))
        (when (< i count)
          (insert #\tab)
          (loop (+ 1 i)))))

    (define (%move-point n forward)
      ;; GNU Emacs's `move_point' (`cmds.c:40'), which `forward-char' and
      ;; `backward-char' below both are:
      ;;
      ;;     if (NILP (n)) XSETFASTINT (n, 1); else CHECK_FIXNUM (n);
      ;;     new_point = PT + (forward ? XFIXNUM (n) : - XFIXNUM (n));
      ;;     if (new_point < BEGV) { SET_PT (BEGV); xsignal0 (Qbeginning_of_buffer); }
      ;;     if (new_point > ZV)   { SET_PT (ZV);   xsignal0 (Qend_of_buffer); }
      ;;     SET_PT (new_point);
      ;;
      ;; Three things there, and until 2026-10-06 this tree had none of
      ;; them: N is *optional* and a nil N is 1; the move stops at the
      ;; boundary; and it then **signals** - "On reaching end or beginning
      ;; of buffer, stop and signal error" - so a command that runs off
      ;; the end fails with `end-of-buffer' rather than quietly clamping.
      ;; The tree's `text-editor-move-cursor' clamped and said nothing;
      ;; it is gone (2026-10-13), and this is the only move there is.
      ;;
      ;; Emacs signals `beginning-of-buffer' and `end-of-buffer'; the
      ;; messages their error symbols carry, measured, are "Beginning of
      ;; buffer" and "End of buffer".
      ;;--------------------------------------------------------------
      (let ((n (if (or (not n) (eq? n #f)) 1 n)))
        (let* ((ed (current-buffer))
               (pt (buffer-pt ed))
               (new (if forward (+ pt n) (- pt n)))
               (low (buffer-beg ed))
               (high (buffer-z ed)))
          (cond
           ((< new low)
            (set-point ed low)
            (error "Beginning of buffer"))
           ((> new high)
            (set-point ed high)
            (error "End of buffer"))
           (else
            (set-point ed new)
            #f)))))

    (define-command (forward-char . rest)
      ;; GNU Emacs's `forward-char' (`cmds.c:69'), whose DEFUN is
      ;; `(0, 1, "^p")' - **N is optional**, and "If N is omitted or nil,
      ;; move point 1 character forward". It was a required parameter
      ;; here, so `(forward-char)' was a "Wrong number of arguments"
      ;; error where Emacs moves one character - which is how the bug was
      ;; found, by the backtrace port calling `(forward-char)' the way
      ;; Emacs's `debugger-setup-buffer' does.
      "Move point N characters forward (backward if N is negative).
On reaching end or beginning of buffer, stop and signal error.
Interactively, N is the numeric prefix argument.
If N is omitted or nil, move point 1 character forward."
      (interactive "p")
      (%move-point (if (pair? rest) (car rest) #f) #t))

    (define-command (backward-char . rest)
      ;; ...and its mirror, `(0, 1, "^p")' the same way: it is
      ;; `(move_point (n, 0))', so every word of the above holds with the
      ;; sign turned round.
      "Move point N characters backward (forward if N is negative).
On attempt to pass beginning or end of buffer, stop and signal error.
Interactively, N is the numeric prefix argument.
If N is omitted or nil, move point 1 character backward."
      (interactive "p")
      (%move-point (if (pair? rest) (car rest) #f) #f))

    (define-command (beginning-of-line . rest)
      ;; GNU Emacs's `beginning-of-line' (`cmds.c:148'), whose DEFUN is
      ;; `(0, 1, "^p")' and which is
      ;;
      ;;     if (NILP (n)) XSETFASTINT (n, 1); else CHECK_FIXNUM (n);
      ;;     SET_PT (XFIXNUM (Fline_beginning_position (n)));
      ;;
      ;; - so the whole of it is the N-line arithmetic `line-beginning-
      ;; position' does, and the movement. Ours took **no argument at
      ;; all**, which made `(beginning-of-line 2)' an error *and* left the
      ;; behaviour out: N moves forward N - 1 lines first, and 0 and
      ;; negatives move back, which is `bol`'s `count - 1' scan
      ;; (`editfns.c:665').
      "Move point to beginning of current line (in the logical order).
With argument N not nil or 1, move forward N - 1 lines first.
If point reaches the beginning or end of buffer, it stops there."
      (interactive "p")
      (goto-char (line-beginning-position (if (pair? rest) (car rest) #f))))

    (define-command (end-of-line . rest)
      ;; ...and `(0, 1, "^p")' the same way, over `line-end-position'.
      ;;
      ;; The C's `while (1)' loop around it (`cmds.c:186') is the
      ;; intangible-text dance - "If we skipped over a newline that
      ;; follows an invisible intangible run..." - and there is no
      ;; intangibility or invisibility here for it to correct for.
      "Move point to end of current line (in the logical order).
With argument N not nil or 1, move forward N - 1 lines first.
If point reaches the beginning or end of buffer, it stops there."
      (interactive "p")
      (goto-char (line-end-position (if (pair? rest) (car rest) #f))))

    (define-command (delete-char count)
      ;; GNU Emacs's `delete-char` (`cmds.c:221`), whose DEFUN is
      ;; `(1, 2, "p\nP")`:
      ;;
      ;;     if (eabs (n) < 2) call0 (Qundo_auto_amalgamate);
      ;;     pos = PT + XFIXNUM (n);
      ;;     if (NILP (killflag))
      ;;       { if (n < 0) { if (pos < BEGV) xsignal0 (Qbeginning_of_buffer);
      ;;                      else del_range (pos, PT); }
      ;;         else       { if (pos > ZV)   xsignal0 (Qend_of_buffer);
      ;;                      else del_range (PT, pos); } }
      ;;     return Qnil;
      ;;
      ;; **The clamp is a signal now.** It delegated to
      ;; `text-editor-delete-from-cursor`, which *clamped* at the buffer's
      ;; end and answered the number of characters deleted; the C stops and
      ;; signals - `beginning-of-buffer` for a backward delete that would
      ;; run off the front, `end-of-buffer` for a forward one off the back.
      ;; Measured on Emacs 31.1: `(delete-char -1)` at `point-min` signals
      ;; `(beginning-of-buffer)`; `(delete-char 1)` at `point-max` signals
      ;; `(end-of-buffer)`. The messages are the ones `%move-point` above
      ;; already signals with.
      ;;
      ;; **Not carried**, each named: KILLFLAG, the optional second argument
      ;; (`"p\nP"`), and with it `kill_forward_chars` - it calls
      ;; `kill-region`, which is `simple.el`'s and lives in a library
      ;; *above* this one, so the kill path needs a seam nothing else here
      ;; wants yet; the effect is that `C-u 3 C-d` deletes where Emacs
      ;; kills. And `undo_auto_amalgamate`, which is not ported either - the
      ;; single-character amalgamation is done by this tree's own
      ;; `place-undo-boundary!` in `simple.scm`.
      "Delete N characters after point (previous if N is negative)."
      (interactive "p")
      (let* ((ed (current-buffer))
             (pt (buffer-pt ed))
             (pos (+ pt count)))
        (if (< count 0)
            (if (< pos (buffer-beg ed))
                (error "Beginning of buffer")
                (del-range pos pt))
            (if (> pos (buffer-z ed))
                (error "End of buffer")
                (del-range pt pos))))
      #f)

    ))
