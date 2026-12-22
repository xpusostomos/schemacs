(define-library (schemacs editfns)
  ;; This library mirrors GNU Emacs's `editfns.c': the primitives that
  ;; read and write *positions* in the buffer and the text between them -
  ;; `point', `point-min', `point-max', `goto-char', `insert',
  ;; `delete-region', `buffer-substring', `buffer-string', `char-after',
  ;; `bolp', `eolp', `save-excursion' - and the two that give the region
  ;; its edges.
  ;;
  ;; What is here so far is the region, because that is what is needed
  ;; now. The rest are the engine's under its own names for the moment
  ;; (`buffer-pt' is `point', `text-editor-insert' is
  ;; `insert', `make-buffer-string' is `buffer-substring'), because
  ;; the engine is `buffer.c' and `insdel.c' and the position arithmetic
  ;; had to live somewhere; they come here, under Emacs's names, when
  ;; something needs them by those names.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of, and
  ;; REGION-PLAN.txt for what it is part of.

  (import
    ;; `define-custom' - the C variables `cus-start.el' makes
    ;; customizable (see the declaration below).
    (only (schemacs custom) define-custom)
    ;; `message` is what the progress reporters display through
    ;; (`subr.scm` is below this library and cannot call it).
    (only (schemacs subr) *progress-reporter-message-function* user-error)
    (only (schemacs errors) *error-format-message-function*)
    (only (schemacs core syntax-macros) while-e)
    ;; The printer `%s' and `%S' substitute - print.c's `princ-to-string'
    ;; and `prin1-to-string'. `print.scm' is below this library and does
    ;; not import it.
    (only (schemacs print)
          *standard-output* *print-echo-function*
          prin1-to-string princ-to-string)
    (scheme base)
    (scheme case-lambda)
    ;; `string-upcase' is `%format-integer''s - `%X' and `%B' write the
    ;; digits upper case, as the C's sprintf does.
    (scheme char)
    ;; `format', `format-message' and `message' are this library's (they
    ;; are editfns.c's in Emacs 31), so the object printer they use is
    ;; spelled `%printf' here: it is Guile's `format', and it is *not*
    ;; exported - a name collision with Emacs's `format' would make the
    ;; whole library ambiguous.
    (rename (only (ice-9 format) format) (format %printf))
    ;; `princ'/`prin1' of an object, which `%s' and `%S' substitute, are
    ;; `display'/`write' on a string port.
    (only (scheme write) display write)
    ;; `current-buffer' and `set-buffer', which `save-excursion' saves
    ;; and restores beside point.
    (only (guile) caddr cadddr cadr cdddr cddddr call-with-output-string
          datum->syntax quasisyntax syntax syntax-case unsyntax
          unsyntax-splicing with-syntax
          exact->inexact inexact->exact string-index
          ;; the two bit vectors `replace-region-contents` records its
          ;; edits in (`set_bit`/`bit_is_set`, `editfns.c:2222`)
          logior logand ash
          ;; `user-login-name`'s passwd lookup (`editfns.c:92`, `:1139`)
          ;; and the uid/gid primitives (`editfns.c:1159-1205`).
          getenv getuid geteuid getgid getegid getpid getpwuid getpwnam
          getgrgid passwd:name passwd:uid passwd:gecos group:name
          ;; `system-name` (`editfns.c:1130`).
          gethostname)
    (only (schemacs buffer) bufferp buffer-name current-buffer set-buffer
          ;; `with-output-to-string` below makes a hidden buffer and
          ;; kills it again through the mechanism (`%kill-buffer`), as
          ;; Emacs's does through `kill-buffer` - which for a
          ;; non-interactive call on a buffer visiting no file is the
          ;; same function (see the macro's comment).
          generate-new-buffer %kill-buffer with-current-buffer
          *inhibit-read-only*
          ;; validating a *source* buffer's region is `validate_region`
          ;; with that buffer current, as the C's temporary
          ;; `set_buffer_internal` does (`editfns.c:2021`).
          *current-buffer*
          ;; `BUFFER_LIVE_P` - the labeled-restriction lookups answer nil
          ;; for a buffer that has been killed (`editfns.c:2748`).
          buffer-live-p
          ;; the seam `erase-buffer` drops a dead restriction's stack
          ;; through; installed at the bottom of this file.
          *labeled-restrictions-remove-function*
          ;; the seam `keyboard.scm` reads a click's `keymap`/`local-map`
          ;; text properties through; installed at the bottom of this file
          *get-local-map-function*
          ;; `get-pos-property` asks the overlays whether one would cover
          ;; a character inserted at POSITION.
          overlay-front-advance overlay-get overlay-rear-advance
          overlay-start overlay-end overlays-at
          ;; `FETCH_CHAR` (`buffer.h`) - the raw read of a named
          ;; buffer. It has no Lisp name, and it was the engine's
          ;; until 2026-10-13.
          fetch-char
          ;; `SET_PT` (`buffer.h:170`), the write below `goto-char` -
          ;; also the engine's until 2026-10-13, where it was
          ;; `text-editor-set-cursor`.
          set-point buffer-read-only? buffer-beg buffer-z buffer-pt
          ;; `buffer-local-value' is what `get-local-map''s
          ;; `local-map' fallback reads (`BVAR (buffer, keymap)').
          buffer-local-value
          ;; `BEGV' and `ZV' - what `narrow-to-region' sets and
          ;; `point-min'/`point-max' answer.
          buffer-begv set!buffer-begv buffer-zv set!buffer-zv
          ;; `b->clip_changed' (`buffer.h:705'): the per-buffer flag
          ;; `narrow-to-region' and `widen' set for the redisplay.
          set!buffer-clip-changed
          ;; `BEG`/`Z` themselves, for `widen`, `narrow-to-region`'s
          ;; range check and `buffer-size`
          text-editor-text
          ;; `validate_region` (`buffer.c:2504`), which `delete-region`
          ;; and both `buffer-substring`s open with
          validate-region
          ;; "does not record this change for undo" - the C binds the
          ;; buffer's undo list to `t' (`editfns.c:2352`)
          text-editor-undo-list set!text-editor-undo-list
          ;; the C's `if (SAVE_MODIFF == m - 1) SAVE_MODIFF = m`
          buffer-modified-tick text-editor-save-modiff
          set!text-editor-save-modiff
          ;; `char-equal`'s case folding reads it (`editfns.c:4437`)
          *case-fold-search*)
    (only (schemacs buffer-text)
          buffer-text-base buffer-text-z buffer-text-ref buffer-text-set!)
    ;; `narrow-to-region` is a redisplay event: it sets the buffer's own
    ;; `clip_changed` (`(schemacs buffer)`), reconciled per window in
    ;; `xdisp.scm` - see `%clip-changed!` below.
    (only (schemacs marker)
          build-marker copy-marker markerp marker-position set-marker
          set-marker-insertion-type marker-buffer)
    ;; `make-buffer-string` is `editfns.c:1561`'s and is
    ;; `intervals.scm`'s - it must live below `search.scm`, which
    ;; calls it and cannot import `editfns.scm` (2026-10-13).
    (only (schemacs intervals) make-buffer-string get put
          create-root-interval set!interval-plist string-intervals
          interval-only? interval-position interval-length interval-plist)
    
    ;; The scans `bol', `eol' and the line arithmetic below are built on -
    ;; `find_newline`, `scan_newline_from_point` and
    ;; `find_before_next_newline`. **They are `search.c`'s and this file
    ;; imports them from `search.scm`** (2026-10-12), which is the C's own
    ;; direction: `editfns.c` calls into `search.c`, so the scans sit
    ;; below this library. That is why `search.scm` must not import this
    ;; one, and why `editfns.scm` gave up its `search`-blocking imports.
    ;; `compare-buffer-substrings`' case folding: the current buffer's
    ;; CANON table, and `char_table_translate` (`character.h`) applied
    ;; through it.
    (only (schemacs casetab) case-canon-table)
    (only (schemacs chartab) char-table-translate)
    (only (schemacs disp-table) *standard-display-table*)
    (only (schemacs data) /=)
    (only (schemacs buffer) get-buffer)
    (only (schemacs search)
          scan-newline-from-point
          find-newline find-before-next-newline)
    ;; `mark-active' and `transient-mark-mode-value' are `buffer.c''s
    ;; variables, and `mark-even-if-inactive' is `callint.c''s, which is
    ;; where `region_limit' reads them from - the same three the C's
    ;; `region_limit' reads.
    (only (schemacs buffer)
          mark-active transient-mark-mode-value
          ;; `structure buffer''s own `mark' slot, which `mark-marker'
          ;; below hands out as the marker it is (`editfns.c:265').
          %mark-marker)
    (only (schemacs textprop) add-text-properties
          text-property-list add-text-properties-from-list
          get-char-property get-text-property
          next-single-char-property-change previous-single-char-property-change
          text-property-stickiness)
    ;; The insertion and the deletion themselves are `insdel.c`'s, in its
    ;; own library - `insert_1_both` and `del_range` are that file's, the
    ;; same way `Finsert` and `Fdelete_region` below are this one's.
    ;; The seam `syntax.scm''s `forward-word' calls; the C's
    ;; `Fconstrain_to_field' is this library's, and `syntax.scm' is below
    ;; it, so the installer is here (see the end of the file).
    (only (schemacs syntax) *constrain-to-field-function*)
    (only (schemacs insdel) del-range del-range-1 insert-from-string
          modify-text signal-after-change
          ;; `replace-region-contents`' apply phase: `replace_range` per
          ;; run, inside one `prepare_to_modify_buffer` /
          ;; `inhibit_modification_hooks` bracket.
          replace-range prepare-to-modify-buffer *inhibit-modification-hooks*)
    ;; `record_change` is what a *replacement* records, and
    ;; `subst-char-in-region` is its one caller here as it is in the C.
    ;; Its two halves are `undo.scm`'s; the function itself is below.
    ;; `replace-region-contents` is `lib/diffseq.h`'s engine over two
    ;; vectors of code points.
    (only (schemacs diffseq) make-diff-context compareseq)
    ;; `Fundo_boundary` before the apply loop (`editfns.c:2165`).
    (only (schemacs undo)
          record-insert record-delete text-editor-undo-boundary!)
    ;; `max-secs` is a Lisp time value, and the escape it arms compares
    ;; `current_timespec ()` against the deadline.
    (only (schemacs timefns) current-time float-time lisp-time-arguments)
    ;; `propertize' and the string paths: `propertize' copies through
    ;; `copy-sequence', and `buffer-substring' is the way text properties
    ;; cross from a buffer to a string. The other direction - a string
    ;; into a buffer - is `insert_from_string_1`'s graft and is no longer
    ;; called from here: it belongs where the C has it, inside the
    ;; insertion, before the after-change hooks run.
    ;; `line-number-at-pos' is `fns.c''s DEFUN (`fns.c:6688') and lives in
    ;; that library now, with the `count_lines' it calls; it is imported
    ;; and re-exported below so that this library's readers do not move.
    (only (schemacs fns) copy-sequence line-number-at-pos %count-lines)
    ;; `(only (schemacs intervals) copy-intervals-to-string)` stood
    ;; here for `buffer-substring`'s hand-copied properties; the copy is
    ;; `make_buffer_string_both`'s body and moved into `engine.scm` with
    ;; the PROPS argument (2026-10-12).
    (only (schemacs command)
          *mark-even-if-inactive*
          ;; `with-demoted-errors' re-raises a quit, as `condition-case`
          ;; never catches one.
          quit-condition?
          ;; the diff engine's per-character quit check
          maybe-quit
          *point-marker-function* *mark-marker-function*
          *format-message-function* *message-clear-function*
          ;; `narrow-to-region' and `widen' are commands in `editfns.c'
          ;; - their interactive specs are in the DEFUNs - so they are
          ;; `define-command`s here.
          define-command)
    ;; `narrow-map' is `bindings.el`'s and is made here, beside the two
    ;; commands it binds; `goto-line-relative` - its third key - is
    ;; `minibuffer.scm`'s, which adds it to this map.
    (only (schemacs keymap)
          make-sparse-keymap define-key *default-keymap* keymapp
          ;; `define-keymap`'s duplicate-key message, below.
          *define-keymap-warn-function*)
    ;; `kbd` is `character.scm`'s (`subr.scm` is above this library).
    (only (schemacs character) kbd char-byte8?)
    ;; **This library no longer imports `frame.scm'.**
    ;;
    ;; `message' puts its text in the echo area, which is the frame's -
    ;; Emacs's `message3' reaches the display the same way. That import
    ;; was here, and it pinned the frame *below* this library: every
    ;; library that must read a line position from above (`frame.scm`
    ;; itself, whose `window.c` code walks lines) then could not reach
    ;; one, because the arithmetic it needs is `editfns.c`'s and this is
    ;; where it belongs.
    ;;
    ;; The house seam instead, the arrangement `*current-editor-function*'
    ;; (`buffer.scm'), `*replace-buffer-in-windows-function*' and
    ;; `*adjust-suspend-auto-hscroll-function*' already use: the echo
    ;; area is reached through a parameter declared here and installed by
    ;; `frame.scm' as it loads, so the dependency runs frame -> editfns
    ;; and not both ways.
    )

  (export
bobp
   bolp
   eolp
   char-after string-to-char
   char-before
   following-char
   preceding-char
   line-beginning-position
   line-end-position
   ;; The C's field-free pair (`editfns.c:684', `:740'), which the two
   ;; above are the constrained versions of.
   pos-bol
   pos-eol
   delete-line
   ;; The internal pair the two above are built on (`editfns.c:665', `:723'),
   ;; exported as the C's are non-static, and the facade spellings of the
   ;; line arithmetic - all moved here from the engine 2026-10-12.
   bol
   eol
   text-editor-get-start-of-line
   text-editor-get-end-of-line
   text-editor-cursor-line
   text-editor-cursor-column
   buffer-substring
point-marker
   mark-marker
   buffer-size
   insert-char
   buffer-string with-output-to-string *standard-output*
   user-login-name user-uid user-real-uid group-name group-gid
   group-real-gid user-full-name emacs-pid system-name
   buffer-substring-no-properties
   compare-buffer-substrings
   propertize
   delete-and-extract-region reverse-region
   forward-line
   *inhibit-field-text-motion*
   constrain-to-field field-beginning field-end
   field-string field-string-no-properties field-at-pos
   get-pos-property
   get-local-map
   delete-region
   eobp
   goto-char
   insert
   insert-and-inherit
   insert-before-markers
   insert-before-markers-and-inherit
   fix-position
   subst-char-in-region
   char-equal
   line-number-at-pos
   point-max
   point-min
   point-min-marker point-max-marker
   point
   save-excursion
   ;; `replace-region-contents` - the DEFUN, and the two bit-vector
   ;; helpers under its apply loop are not exported.
   replace-region-contents
   base64-encode-region base64url-encode-region
   base64-encode-string base64url-encode-string
   base64-decode-region base64-decode-string
   ;; the restriction, `narrow-to-region` and its friends
   narrow-to-region widen narrow-map save-restriction buffer-narrowed-p
   ;; the labeled restrictions those three understand, the two internal
   ;; DEFUNs and the two `subr.el` macros over them
   internal--labeled-narrow-to-region internal--labeled-widen
   with-restriction without-restriction
   ;; the redisplay's bracket around them (`reset_outermost_restrictions`)
   %with-outermost-restrictions
   region-beginning
   region-end
   region-limit
   insert-buffer-substring insert-into-buffer
   *inhibit-message*
   *message-log-function*
   *message-function*
   *current-message-function*
   *standard-display-table*
   *text-quoting-style*
   default-to-grave-quoting-style
   current-message
   with-demoted-errors
   with-temp-message
   format
   format-message
   ngettext
   message
   message-clear
   text-quoting-style
   )

  (begin

    (define (insert-buffer-substring buffer . rest)
      ;; GNU Emacs's `insert-buffer-substring' (editfns.c:1710): "Insert
      ;; before point the contents of BUFFER." START and END are
      ;; one-based positions of the Emacs-named layer, and END is
      ;; exclusive, as in `buffer-substring'.  The C's `fix_position'
      ;; coerces markers, and the range is swapped when inverted and
      ;; validated against BUFFER's BEGV/ZV.
      ;;--------------------------------------------------------------
      (let* ((b (cond ((bufferp buffer) buffer)
                      ((string? buffer) (get-buffer buffer))
                      (else buffer)))
             (start (if (pair? rest) (car rest) #f))
             (end (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
             (fix (lambda (x) (if (markerp x) (marker-position x) x)))
             (start (if (or (not start) (null? start))
                         (buffer-beg b)
                         (fix start)))
             (end (if (or (not end) (null? end))
                      (buffer-z b)
                      (fix end)))
             (beg (min start end))
             (end (max start end)))
        (unless (and (<= (buffer-beg b) beg) (<= end (buffer-z b)))
          (error "Args out of range: ~a, ~a, ~a" buffer start end))
        (insert (make-buffer-string b beg end))))

    (define (insert-into-buffer buffer . rest)
      "Insert the contents of the current buffer into BUFFER.
If START/END, only insert that region from the current buffer.
Point in BUFFER will be placed after the inserted text."
      ;; GNU Emacs's `insert-into-buffer' (`subr.el:4940'). **Placement
      ;; departure**: Emacs has it in `subr.el', which is *below* this
      ;; library and cannot call `insert-buffer-substring' (editfns.c,
      ;; this file).
      ;;--------------------------------------------------------------
      (let ((start (and (pair? rest) (car rest)))
            (end (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((current (current-buffer)))
          (with-current-buffer buffer
            (insert-buffer-substring current start end)))))

    (define (region-limit beginning?)
      ;; GNU Emacs's `region_limit' (`editfns.c'): the start or the end
      ;; of the region, whichever of point and mark that is.
      ;;
      ;; It signals when there is no region to speak of - `mark-inactive'
      ;; ("The mark is not active now") when Transient Mark mode is on
      ;; and the mark is not active, and "The mark is not set now, so
      ;; there is no region" when it has never been set - which is why
      ;; the commands that act on the region ask `use-region-p' first.
      ;; (`mark-inactive' is `data.c''s condition symbol; there are no
      ;; condition symbols here yet, so it is the message alone.)
      ;;
      ;; The C clips the answer to the buffer's narrowing; nothing is
      ;; narrowed here, so there is nothing to clip to.
      ;;--------------------------------------------------------------
      (when (and (transient-mark-mode-value)
                 (not (*mark-even-if-inactive*))
                 (not (mark-active)))
        (error "The mark is not active now"))
      (let ((m (marker-position (mark-marker))))
        (unless m (error "The mark is not set now, so there is no region"))
        (let ((point (buffer-pt (current-buffer))))
          (if (eq? (< point m) beginning?) point m))))

    (define (delete-line)
      ;; GNU Emacs's `delete-line' (`subr.el:7910'): "Delete the
      ;; current line." Emacs keeps it in subr.el, whose `delete-region'
      ;; is this library's - a placement departure, as `count-lines'
      ;; and the labeled-restriction macros are.
      ;;--------------------------------------------------------------
      (delete-region (pos-bol) (pos-bol 2)))

    (define (delete-region start end)
      ;; GNU Emacs's `delete-region' (`editfns.c:2681'): "Delete the text
      ;; between START and END. This command deletes buffer text without
      ;; modifying the kill ring." It is the command `yank-pop' uses to
      ;; take back what `yank' inserted, and the one `kill-region' uses
      ;; once the text is safely in the ring.
      ;;
      ;; The whole of the C is three lines - `validate_region`, one
      ;; `del_range`, and `return Qnil` - and that is the whole of this
      ;; now. **It used to put the cursor at START and delete from
      ;; there**, because the only deleter was cursor-relative; `del_range`
      ;; leaves point where it was, moving it only when it was inside the
      ;; deleted text, which is not the same thing at all.
      ;;
      ;; `validate_region' (`editfns.c`) puts the two in order and checks
      ;; them against the buffer; `del_range_1` clips them to it, which
      ;; covers the second half - the raising is not ported.
      ;;
      ;; Both arguments go through `CHECK_FIXNUM_COERCE_MARKER' in the
      ;; C's `validate_region' (`buffer.c:2504`), so a marker is
      ;; accepted here as it is there - `fix-position` is this tree's
      ;; spelling of that coercion (`editfns.scm:1087`).
      ;;--------------------------------------------------------------
      (set! start (fix-position start))
      (set! end (fix-position end))
      (when (> start end)
        (let ((swap start)) (set! start end) (set! end swap)))
      ;; `validate_region` (`buffer.c:2504') sorts the two ends and
      ;; **signals** when either is outside the accessible portion:
      ;; `if (! (BEGV <= beg && end <= ZV)) args_out_of_range_3 (...)`. It
      ;; does not clip: `(delete-region 1 12)' in a buffer narrowed to
      ;; 3..5 is "Args out of range", measured on Emacs 31.1.
      (let-values (((start end) (validate-region start end)))
        (del-range start end))
      #f)

    (define (region-beginning)
      ;; GNU Emacs's `region-beginning' (editfns.c): "the integer value
      ;; of point or mark, whichever is smaller" - one-based, which is
      ;; what the engine answers as well.
      ;;--------------------------------------------------------------
      (region-limit #t))

    (define (region-end)
      ;; GNU Emacs's `region-end' (editfns.c): "the integer value of
      ;; point or mark, whichever is larger" - one-based, as
      ;; `region-beginning' is.
      ;;--------------------------------------------------------------
      (region-limit #f))


    ;; **`line-number-at-pos' has left, for `(schemacs fns)'.**
    ;; It is `fns.c''s DEFUN and this library had it under a comment
    ;; citing `editfns.c', which is where it is not. It is imported above
    ;; and still exported below, so this library's readers - and its
    ;; tests - do not move with it. What moved with it is the `count_lines'
    ;; it counts with, which is `xdisp.c''s and now sits beside it.

    ;;----------------------------------------------------------------
    ;; Point, its questions, and its preservation - the `editfns.c'
    ;; primitives under their own names. The engine has had them under
    ;; its own (`buffer-pt' is `point') since before this
    ;; library existed; these are the Emacs spellings the ports of the
    ;; .el files read as, so that a port can read like its source.
    ;;----------------------------------------------------------------

    (define (point)
      ;; GNU Emacs's `point' (editfns.c): the character position of the
      ;; cursor. It is the engine's cursor as it stands: both count
      ;; from one, so nothing stands between them.
      ;;--------------------------------------------------------------
      (buffer-pt (current-buffer)))

    (define (point-min)
      ;; GNU Emacs's `point-min' (editfns.c): "the minimum permissible
      ;; value of point in the current buffer. This is 1, unless
      ;; narrowing ... is in effect." It is `BEGV', which `narrow-to-region'
      ;; sets and `widen' puts back to `BEG'.
      ;;--------------------------------------------------------------
      (buffer-begv (current-buffer)))

    (define (point-max)
      ;; GNU Emacs's `point-max' (editfns.c): one past the last character
      ;; of the buffer - `ZV', which is the end of the *accessible*
      ;; portion. `buffer-size' is the one that answers the whole buffer.
      ;;--------------------------------------------------------------
      (buffer-zv (current-buffer)))

    (define (goto-char position)
      ;; GNU Emacs's `goto-char' (editfns.c): "Set point to POSITION,
      ;; a number or marker." A marker's position is the engine's
      ;; zero-based index; the number is one-based, as every position
      ;; answer of this library is.
      ;;--------------------------------------------------------------
      ;;
      ;; It *returns* the position, which the C's does - "Return
      ;; POSITION" - and which callers depend on: `(goto-char
      ;; (match-end 0))' and `(goto-char (next-single-property-change
      ;; ...))' read the answer, and `dired-move-to-end-of-filename'
      ;; returns its property branch's value outright.
      ;;--------------------------------------------------------------
      (let ((at (cond
                 ((markerp position) (marker-position position))
                 (else position))))
        ;; `clip_to_bounds (BEGV, XFIXNUM (position), ZV)' - the C's
        ;; first statement. A position outside the accessible portion is
        ;; pulled to its edge rather than refused.
        (let ((at (min (max at (point-min)) (point-max))))
          (set-point (current-buffer) at)
          at)))

    (define (general-insert-function inherit before-markers args)
      ;; GNU Emacs's `general_insert_function` (`editfns.c:1298`), the
      ;; body `insert', `insert-and-inherit', `insert-before-markers' and
      ;; `insert-before-markers-and-inherit' share. The C takes the two
      ;; insert functions as arguments because it has two pairs of them;
      ;; there is one string-insert here - see `insert-from-string-1` on
      ;; why - so the INHERIT and BEFORE-MARKERS flags are the whole of
      ;; the parameters, and they reach that one call the way the C's
      ;; choice of function reaches its two.
      ;;
      ;; A character is encoded into a one-character string and inserted,
      ;; which is what the C's `CHAR_STRING` does before calling
      ;; `insert_func`. INHERIT decides whether text that brings no
      ;; properties of its own *keeps* the neighbouring ones or has them
      ;; cleared off it, and it is read inside the graft;
      ;; BEFORE-MARKERS decides whether a marker sitting at the insertion
      ;; point ends up before the new text or after it (`advanced' in
      ;; `adjust_markers_for_insert`).
      ;;--------------------------------------------------------------
      (for-each
       (lambda (arg)
         (cond
          ((string? arg) (insert-from-string arg inherit before-markers))
          ((char? arg)
           (insert-from-string (string arg) inherit before-markers))
          ((integer? arg)
           (insert-from-string (string (integer->char arg)) inherit
                               before-markers))
          (else (error "Wrong type argument" arg))))
       args)
      #f)

    (define (insert . args)
      ;; GNU Emacs's `insert' (`editfns.c:1354`): "Insert the arguments,
      ;; either strings or characters, at point. Point and
      ;; after-insertion markers move forward to end up after the
      ;; inserted text.
      ;;
      ;; If the current buffer is multibyte, unibyte strings are converted
      ;; to multibyte for insertion (see `unibyte-char-to-multibyte').
      ;; If the current buffer is unibyte, multibyte strings are converted
      ;; to unibyte for insertion."
      ;;
      ;; The C's call is `general_insert_function (insert,
      ;; insert_from_string, **0**, ...)' - that false is the whole of
      ;; what makes this `insert' and not `insert-and-inherit'.
      ;;--------------------------------------------------------------
      ;; The graft used to be done here, after `insert-from-string'
      ;; returned and therefore after the after-change hooks had run.
      ;; `insert_from_string_1` does it now, which is where the C has it.
      (general-insert-function #f #f args))

    (define (insert-and-inherit . args)
      ;; GNU Emacs's `insert-and-inherit' (`editfns.c:1377`): "Insert the
      ;; arguments at point, inheriting properties from adjoining text."
      ;; The C's call is `general_insert_function (insert_and_inherit,
      ;; insert_from_string, **1**, ...)'.
      ;;
      ;; What it is for is the case `insert' handles by taking the
      ;; properties *off*: text inserted next to a propertized run keeps
      ;; the run's properties instead of coming in bare.
      ;; `internal_self_insert` is Emacs's caller - a typed character
      ;; inherits, which is why typing at the end of a propertized run
      ;; extends it - and so is `newline'.
      ;;--------------------------------------------------------------
      (general-insert-function #t #f args))

    (define (insert-before-markers . args)
      ;; GNU Emacs's `insert-before-markers' (`editfns.c:1388`): "Insert
      ;; text at point, relocating markers and inheriting properties" -
      ;; except that it does *not* inherit: the C's call is
      ;; `general_insert_function (insert_before_markers,
      ;; insert_from_string_before_markers, 0, ...)'. What it does do is
      ;; move the markers at the insertion point to *after* the new text,
      ;; where plain `insert' leaves them before it.
      ;;--------------------------------------------------------------
      (general-insert-function #f #t args))

    (define (insert-before-markers-and-inherit . args)
      ;; GNU Emacs's `insert-before-markers-and-inherit' (`editfns.c:1422`):
      ;; "Insert text at point, relocating markers and inheriting
      ;; properties. Point and all markers at or after the insertion
      ;; point move forward to end up after the inserted text."
      ;;
      ;; `fill-newline' is its caller in `fill.el' - "Markers that were
      ;; after the whitespace are now at point: insert before them so
      ;; they don't get stuck before the prefix."
      ;;--------------------------------------------------------------
      (general-insert-function #t #t args))

    (define (bobp)
      ;; GNU Emacs's `bobp' (editfns.c): "Return t if point is at the
      ;; beginning of the buffer."
      ;;--------------------------------------------------------------
      (= (point) (point-min)))

    (define (eobp)
      ;; GNU Emacs's `eobp' (editfns.c): "Return t if point is at the
      ;; end of the buffer."
      ;;--------------------------------------------------------------
      (= (point) (point-max)))

    (define (bolp)
      ;; GNU Emacs's `bolp' (editfns.c): "Return t if point is at the
      ;; beginning of a line."
      ;;--------------------------------------------------------------
      (let ((ed (current-buffer)))
        (or (= (point) (point-min))
            (eqv? (fetch-char ed (- (point) 1))
                  #\newline))))

    (define (eolp)
      ;; GNU Emacs's `eolp' (editfns.c): "Return t if point is at the
      ;; end of a line. `End of a line' includes point being at the end
      ;; of the buffer."
      ;;--------------------------------------------------------------
      (let ((ed (current-buffer)))
        (= (point) (text-editor-get-end-of-line ed))))

    (define (string-to-char string)
      ;; GNU Emacs's `string-to-char' (`editfns.c:176'): "Return the
      ;; first character in STRING." The C answers a fixnum - the
      ;; character *code* - and 0 for the empty string.
      ;;--------------------------------------------------------------
      (cond ((not (string? string))
             (error "Wrong type argument: stringp, ~s" string))
            ((= 0 (string-length string)) 0)
            (else (char->integer (string-ref string 0)))))

    (define (%char-after-1 pos-arg)
      ;; GNU Emacs's `char-after' (editfns.c): "Return character in
      ;; current buffer at position POSITION" - nil, this tree's #f,
      ;; when POSITION is past the end. POSITION is optional and nil
      ;; means point, as the C's `(char-after &optional POSITION)' has
      ;; it (this took a required argument until 2026-11-22, which made
      ;; Emacs's `(char-after)' an arity error).
      ;;--------------------------------------------------------------
      (let* ((position pos-arg)
             (ed (current-buffer))
             (pos (if position position (point))))
        (and (<= (point-min) pos) (< pos (point-max))
             (fetch-char ed pos))))
    (define char-after
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per call.
      (case-lambda
       ((arg) (%char-after-1 arg))
       (rest (%char-after-1 (if (pair? rest) (car rest) #f)))))

    (define (%char-before-1 pos-arg)
      ;; GNU Emacs's `char-before' (editfns.c:1070): "Return character in
      ;; current buffer preceding position POS. POS is an integer or a
      ;; marker and defaults to point. If POS is out of range, the value
      ;; is nil."
      ;;
      ;; POS is *optional* - the C's DEFUN is `0, 1, 0' - and
      ;; `(char-before)' is how the .el code this tree ports spells it.
      ;; A required POS answered "Wrong number of arguments" instead,
      ;; which `dired-move-to-end-of-filename''s symlink path - the
      ;; C's `(preceding-char)' - ran straight into the day that path
      ;; became reachable.
      ;;
      ;; "If POS is out of range, the value is nil": the C clips through
      ;; `BUF_BEGV' and `BUF_ZV', so POS may be 1 through ZV (= COUNT + 1)
      ;; and no further. `(char-before 100)' on a three-character buffer
      ;; is nil in Emacs and ran off the engine here, the upper bound
      ;; having no test at all.
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (position pos-arg)
             (pos (if position position (point))))
        (and (<= (+ (point-min) 1) pos)
             (<= pos (point-max))
             (fetch-char ed (- pos 1)))))
    (define char-before
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per call.
      (case-lambda
       ((arg) (%char-before-1 arg))
       (rest (%char-before-1 (if (pair? rest) (car rest) #f)))))

    (define (following-char)
      ;; GNU Emacs's `following-char' (editfns.c): "Return the
      ;; character following point, or nil if point is at the end."
      ;;--------------------------------------------------------------
      (char-after (point)))

    (define (preceding-char)
      ;; GNU Emacs's `preceding-char' (editfns.c): "Return the
      ;; character preceding point, or nil if point is at the
      ;; beginning."
      ;;--------------------------------------------------------------
      (char-before (point)))

    ;;----------------------------------------------------------------
    ;; Lines, by scanning: `bol', `eol', and the arithmetic on them
    ;;------------------------------------------------------------------
    ;; **This block moved here from the engine on 2026-10-12.** Every
    ;; name in it is `editfns.c`'s - `bol` (`:665'), `eol` (`:723'),
    ;; `line-beginning-position` (`:700'), `line-end-position` (`:755') -
    ;; or the facade spelling of one, and the engine had them only because
    ;; the scans they read were there too. The scans stay in the engine
    ;; (they are `search.c`'s, and `editfns.c` calls *into* `search.c`,
    ;; so they sit below this file); the arithmetic moved up to the file
    ;; that owns it.
    ;;
    ;; The direction is the point. Moving the scans up instead would have
    ;; put them above their only readers, and this tree's imports are a
    ;; directed acyclic graph.

    (define (bol ed n)
      ;; The position of the first character of the line N - 1 lines
      ;; forward - the internal `bol' (`editfns.c:665') that
      ;; `line-beginning-position', `beginning-of-line' and
      ;; `forward-line' are all built on. N false means the current
      ;; line. It does not move point.
      ;;--------------------------------------------------------------
      (call-with-values
          (lambda () (scan-newline-from-point ed (if n (- n 1) 0)))
        (lambda (pos _found) pos)))

    (define (eol ed n)
      ;; The position of the last character of the line N - 1 lines
      ;; forward - the internal `eol' (`editfns.c:723') that
      ;; `line-end-position', `end-of-line' and `forward-line' are built
      ;; on. N false means the current line. It does not move point.
      ;;--------------------------------------------------------------
      (let ((count (if n n 1)))
        (find-before-next-newline ed (buffer-pt ed)
                                  (- count (if (<= count 0) 1 0)))))

    (define (%bol-at ed pos)
      ;; The position of the first character of the line POSITION is on.
      ;; Emacs reaches this with `save-excursion' around
      ;; `line-beginning-position'; here the scan simply starts where it
      ;; is told to.
      ;;--------------------------------------------------------------
      (call-with-values
          (lambda ()
            (find-newline ed pos -1 (buffer-beg ed)))
        (lambda (found-pos _found) found-pos)))

        (define text-editor-get-start-of-line
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed arity clauses avoid a rest list per line.
      ;;
      ;; The position of the first character of the line point is on - or,
      ;; with POS, of the line POS is on. GNU Emacs's
      ;; `line-beginning-position' (`editfns.c:700'), which is
      ;; `(bol nil)'; with a POSITION the C reaches the same place with
      ;; `save-excursion' around `goto-char', the scan here simply starts
      ;; where it is told to. It does not move point.
      ;;--------------------------------------------------------------
      (case-lambda
       ((ed) (bol ed #f))
       ((ed pos) (%bol-at ed pos))
       ((ed pos . more) (%bol-at ed pos))))

        (define text-editor-get-end-of-line
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed arity clauses avoid a rest list per line.
      ;;
      ;; The position of the last character of the line point is on - or,
      ;; with POS, of the line POS is on. GNU Emacs's
      ;; `line-end-position' (`editfns.c:736'), which is `(eol nil)'; the
      ;; POSITION form is the same scan started where it is told to
      ;; rather than at point. At the end of the buffer it is `point-max',
      ;; as the C's is. It does not move point.
      ;;--------------------------------------------------------------
      (case-lambda
       ((ed) (eol ed #f))
       ((ed pos) (find-before-next-newline ed pos 1))
       ((ed pos . more) (find-before-next-newline ed pos 1))))

    (define (text-editor-cursor-line ed)
      ;; The line number point is on, counting from 1 - GNU Emacs's
      ;; `line-number-at-pos' (`fns.c:6688'), which is
      ;; `(count_lines BEGV PT) + 1'.
      ;;--------------------------------------------------------------
      (+ 1 (%count-lines ed (buffer-beg ed) (buffer-pt ed))))

    (define (text-editor-cursor-column ed)
      ;; How many characters point is from the start of its line,
      ;; counting from 0 - what the C's `current-column' (`indent.c:298')
      ;; answers for a line with no tab and no multi-column character in
      ;; it. The *display* column, which is what `current-column' really
      ;; answers, is `(schemacs indentc)''s
      ;; `current-line-display-column', and every caller that wants one
      ;; goes through it.
      ;;--------------------------------------------------------------
      (- (buffer-pt ed) (text-editor-get-start-of-line ed)))

    ;;----------------------------------------------------------------
    ;; Fields - `editfns.c`'s `find_field` and the motion it constrains
    ;;----------------------------------------------------------------

    (define *inhibit-field-text-motion* (make-parameter #f))
    ;; ^ GNU Emacs's `inhibit-field-text-motion' (`editfns.c`):
    ;; "Non-nil means text motion commands don't notice fields."
    ;; Nil, so `C-a` and `C-e` stop at a field's edge.

    (define (get-pos-property position prop . args)
      ;; GNU Emacs's `get-pos-property' (`editfns.c:275`): "Return the
      ;; value of POSITION's property PROP ... the property that a char
      ;; would inherit if it were inserted at POSITION."
      ;;
      ;; It is `get-char-property' with the *stickiness* rules applied:
      ;; an overlay answers only if it would cover a character inserted
      ;; here, and a text property answers from the character after
      ;; POSITION, the one before, or neither, by
      ;; `text-property-stickiness`.
      ;;
      ;; **This is the property `find_field` asks about a boundary**:
      ;; the minibuffer prompt is `rear-nonsticky`, so at its end the
      ;; `field` property an insertion would inherit is nil - the prompt
      ;; is the field *before* that position, and the text typed after
      ;; it is another field.
      ;;--------------------------------------------------------------
      ;; `CHECK_FIXNUM_COERCE_MARKER (position)' (`editfns.c:288'):
      ;; `find_field` asks this of a marker when the walk starts from
      ;; one. `fix-position` is the same coercion without the C macro's
      ;; current-buffer test.
      (let* ((position (fix-position position))
             (object (if (pair? args) (car args) (current-buffer))))
        ;; "pos-property only makes sense in buffers right now, since
        ;; strings have no overlays and no notion of insertion for which
        ;; stickiness could be obeyed" - so a string is
        ;; `get-text-property` and nothing else, which is the C's early
        ;; return.
        (if (not (bufferp object))
            (get-text-property position prop object)
        (let ((overlay-value
               (and (bufferp object)
                    (let loop ((ovs (overlays-at position #t)))
                      (cond ((null? ovs) #f)
                            ((and (overlay-get (car ovs) prop)
                                  ;; the C's "will not cover a char
                                  ;; inserted at point" test
                                  (let ((start (overlay-start (car ovs)))
                                        (end (overlay-end (car ovs))))
                                    (not (or (> start position)
                                             (< end position)
                                             (and (= start position)
                                                  (overlay-front-advance
                                                   (car ovs)))
                                             (and (= end position)
                                                  (not (overlay-rear-advance
                                                        (car ovs))))))))
                             (overlay-get (car ovs) prop))
                            (else (loop (cdr ovs))))))))
          (if overlay-value
              overlay-value
              (let ((stickiness (text-property-stickiness prop position object)))
                (cond ((> stickiness 0)
                       (get-text-property position prop object))
                      ((and (< stickiness 0)
                            (> position (buffer-beg (current-buffer))))
                       (get-text-property (- position 1) prop object))
                      (else #f))))))))

    (define (get-local-map position buffer type)
      ;; GNU Emacs's `get_local_map' (`intervals.c:2176'): "Return the
      ;; local keymap that should be used for POSITION in BUFFER."
      ;;
      ;; It reads the `keymap' or `local-map' *text property* at
      ;; POSITION - first as a character property ("when we click with
      ;; the mouse, the mouse pointer is really pointing to the CHAR
      ;; after POS"), then as a position property ("when editing a field
      ;; with a `local-map' property, we want insertion at the end to
      ;; obey the `local-map' property"). A value that is not a keymap is
      ;; ignored; with no property, `keymap' answers nil and `local-map'
      ;; answers the buffer's own map (`BVAR (buffer, keymap)').
      ;;
      ;; **A placement departure**: the C keeps this in intervals.c. Its
      ;; two readers, `get-char-property' and `get-pos-property', are
      ;; `textprop.scm''s and this library's respectively, and
      ;; `intervals.scm' is below both.
      ;;
      ;; The C widens around the two lookups ("Ignore narrowing, so that
      ;; a local map continues to be valid even if the visible region
      ;; contains no characters and hence no properties"); this tree's
      ;; property readers take an absolute position and do not consult
      ;; BEGV/ZV, so there is nothing to widen around.
      ;;--------------------------------------------------------------
      (let ((position (max (buffer-beg buffer)
                           (min position (buffer-z buffer)))))
        (let ((prop (get-char-property position type buffer)))
          (unless prop
            (set! prop (get-pos-property position type buffer)))
          (cond
           ((keymapp prop) prop)
           ((eq? type 'keymap) #f)
           (else (buffer-local-value buffer 'buffer-local-keymap #f))))))

    (define (find-field pos merge-at-boundary beg-limit end-limit)
      ;; GNU Emacs's `find_field' (`editfns.c:374'): "Find the field
      ;; surrounding POS in *BEG and *END." Answers the two as values.
      ;;
      ;; BEG-LIMIT and END-LIMIT bound the search without changing what
      ;; counts as a boundary, and MERGE-AT-BOUNDARY makes a POS at the
      ;; very start of a field belong to the *previous* one - and makes a
      ;; `boundary'-valued `field' between two fields be skipped, which is
      ;; how comint joins a prompt to what follows it.
      ;;--------------------------------------------------------------
      (let* ((pos (or pos (point)))
             (after-field (get-char-property pos 'field))
             (before-field (if (> pos (point-min))
                               (get-char-property (- pos 1) 'field)
                               ;; "Using nil here would be a more obvious
                               ;; choice, but it would fail when the
                               ;; buffer starts with a non-sticky field."
                               after-field))
             (at-field-start #f)
             (at-field-end #f))
        (unless merge-at-boundary
          (let ((field (get-pos-property pos 'field)))
            (unless (eq? field after-field) (set! at-field-end #t))
            (unless (eq? field before-field) (set! at-field-start #t))
            (when (and (not field) at-field-start at-field-end)
              ;; "If an inserted char would have a nil field while the
              ;; surrounding text is non-nil, we're probably not looking
              ;; at a zero-length field, but instead at a non-nil field
              ;; that's not intended for editing (such as comint's
              ;; prompts)."
              (set! at-field-start #f)
              (set! at-field-end #f))))
        (let ((beg
               (if at-field-start
                   ;; "POS is at the edge of a field, and we should
                   ;; consider it as the beginning of the following field."
                   pos
                   ;; "Find the previous field boundary."
                   (let ((p (if (and merge-at-boundary (eq? before-field 'boundary))
                                (previous-single-char-property-change
                                 pos 'field #f beg-limit)
                                pos)))
                     (let ((q (previous-single-char-property-change
                               p 'field #f beg-limit)))
                       (or q (point-min))))))
              (end
               (if at-field-end
                   pos
                   (let ((p (if (and merge-at-boundary (eq? after-field 'boundary))
                                (next-single-char-property-change
                                 pos 'field #f end-limit)
                                pos)))
                     (or (next-single-char-property-change p 'field #f end-limit)
                         (point-max))))))
          (values beg end))))

    (define (field-beginning . args)
      ;; GNU Emacs's `field-beginning' (`editfns.c`): "Return the
      ;; beginning of the field surrounding POS." ESCAPE-FROM-EDGE makes a
      ;; POS at the start of its field answer the *previous* field's
      ;; beginning; LIMIT caps the answer.
      ;;--------------------------------------------------------------
      (let ((pos (if (pair? args) (car args) #f))
            (escape (if (and (pair? args) (pair? (cdr args))) (cadr args) #f))
            (limit (if (and (pair? args) (pair? (cdr args)) (pair? (cddr args)))
                       (caddr args)
                       #f)))
        (call-with-values (lambda () (find-field pos escape limit #f))
          (lambda (beg _end) beg))))

    (define (field-end . args)
      ;; GNU Emacs's `field-end' (`editfns.c`): "Return the end of the
      ;; field surrounding POS." The mirror of `field-beginning`.
      ;;--------------------------------------------------------------
      (let ((pos (if (pair? args) (car args) #f))
            (escape (if (and (pair? args) (pair? (cdr args))) (cadr args) #f))
            (limit (if (and (pair? args) (pair? (cdr args)) (pair? (cddr args)))
                       (caddr args)
                       #f)))
        (call-with-values (lambda () (find-field pos escape #f limit))
          (lambda (_beg end) end))))

    (define (field-string . pos-arg)
      ;; GNU Emacs's `field-string` (`editfns.c:498'): "Return the
      ;; contents of the field surrounding POS as a string. A field is a
      ;; region of text with the same `field' property. If POS is nil,
      ;; the value of point is used for POS."
      ;;--------------------------------------------------------------
      (call-with-values
          (lambda ()
            (find-field (if (pair? pos-arg) (car pos-arg) #f) #f #f #f))
        (lambda (beg end) (buffer-substring beg end))))

    (define (field-string-no-properties . pos-arg)
      ;; GNU Emacs's `field-string-no-properties` (`editfns.c:510'):
      ;; "Return the contents of the field around POS, without text
      ;; properties."
      ;;--------------------------------------------------------------
      (call-with-values
          (lambda ()
            (find-field (if (pair? pos-arg) (car pos-arg) #f) #f #f #f))
        (lambda (beg end) (buffer-substring-no-properties beg end))))

    (define (field-at-pos pos)
      ;; GNU Emacs's `field-at-pos` (`subr.el:4802'): "Return the field
      ;; at position POS, taking stickiness etc into account."
      ;;
      ;; **A placement departure**: Emacs has this in `subr.el`, and
      ;; this library is that file's ancestor here (it owns
      ;; `field-beginning`) - the same seam `back-to-indentation` took.
      ;;--------------------------------------------------------------
      (let ((raw-field (get-char-property (field-beginning pos) 'field)))
        (if (eq? raw-field 'boundary)
            (get-char-property (- (field-end pos) 1) 'field)
            raw-field)))

    (define (constrain-to-field new-pos old-pos . args)
      ;; GNU Emacs's `constrain-to-field' (`editfns.c:551'): "Return the
      ;; position closest to NEW-POS that is in the same field as
      ;; OLD-POS." NEW-POS nil means "use and set point".
      ;;
      ;; **This is what makes `C-a` a prompt-aware command.** A line
      ;; motion computes a position and hands it here; if that position
      ;; is in another field, it is pulled back to the boundary between
      ;; them. ONLY-IN-LINE (which `line-beginning-position` passes) says
      ;; a constraint that would move to another *line* is no constraint
      ;; at all, so a field edge part way along a line does not stop a
      ;; vertical motion.
      ;;--------------------------------------------------------------
      ;; ESCAPE-FROM-EDGE, ONLY-IN-LINE and INHIBIT-CAPTURE-PROPERTY -
      ;; the first three of the arguments after the two positions
      (let* ((escape (and (pair? args) (car args)))
             (only-in-line (and (pair? args) (pair? (cdr args)) (cadr args)))
             (inhibit-capture (and (pair? args) (pair? (cdr args))
                                   (pair? (cddr args))
                                   (caddr args)))
             (orig-point (and (not new-pos) (point)))
             (new-pos (or new-pos (point)))
             (fwd (> new-pos old-pos))
             (prev-old (- old-pos 1))
             (prev-new (- new-pos 1))
             (fielded?
              (and (not (*inhibit-field-text-motion*))
                   (not (= new-pos old-pos))
                   (or (get-char-property new-pos 'field)
                       (get-char-property old-pos 'field)
                       (and (> new-pos (point-min))
                            (get-char-property prev-new 'field))
                       (and (> old-pos (point-min))
                            (get-char-property prev-old 'field)))
                   (or (not inhibit-capture)
                       (and (not (get-pos-property old-pos inhibit-capture))
                            (or (<= old-pos (point-min))
                                (not (get-char-property old-pos inhibit-capture))
                                (not (get-char-property prev-old
                                                        inhibit-capture))))))))
        (if fielded?
            (let* ((field-bound (if fwd
                                    (field-end old-pos escape new-pos)
                                    (field-beginning old-pos escape new-pos)))
                   (constrain?
                    (and (if (< field-bound new-pos) fwd (not fwd))
                         (or (not only-in-line)
                             ;; the C's ONLY-IN-LINE test: scan from
                             ;; NEW-POS to FIELD-BOUND and ask whether
                             ;; any line boundary was crossed
                             (call-with-values
                                 (lambda ()
                                   (find-newline (current-buffer) new-pos
                                                 (if fwd -1 1) field-bound))
                               (lambda (_pos counted) (= counted 0)))))))
              (when constrain? (set! new-pos field-bound))
              (when (and orig-point (not (= new-pos orig-point)))
                (goto-char new-pos))
              new-pos)
            (begin
              (when (and orig-point (not (= new-pos orig-point)))
                (goto-char new-pos))
              new-pos))))

    (define (%pos-bol-1 n-arg)
      ;; GNU Emacs's `pos-bol' (`editfns.c:684'): "Return the position
      ;; of the first character on the current line. ... This function
      ;; does not move point. Also see `line-beginning-position'."
      ;;
      ;; The C's whole body is `(make_fixnum (bol (n, NULL)))' - the
      ;; *unconstrained* answer, where `line-beginning-position' below
      ;; applies `constrain_to_field'. That difference is the whole
      ;; point of the pair, and it is why the field machinery's
      ;; presence cannot be tested with it.
      ;;--------------------------------------------------------------
      (bol (current-buffer) n-arg))
    (define pos-bol
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per call.
      (case-lambda
       ((arg) (%pos-bol-1 arg))
       (rest (%pos-bol-1 (if (pair? rest) (car rest) #f)))))

    (define (%line-beginning-position-1 n-arg)
      ;; GNU Emacs's `line-beginning-position' (`editfns.c:700'), whose
      ;; whole body is
      ;;
      ;;     ptrdiff_t count, charpos = bol (n, &count);
      ;;     return Fconstrain_to_field (make_fixnum (charpos), ...);
      ;;
      ;; - `bol' being `editfns.c:665', which this tree has as the
      ;; engine's `bol'. **The field constraint is carried now**: with
      ;; the minibuffer's prompt in the buffer (`read_minibuf',
      ;; `minibuf.c:858`) the prompt *is* a field, and without this
      ;; `C-a` in a prompt went to the start of the line, which is the
      ;; start of the prompt - where `C-k` then killed the prompt.
      ;;
      ;; What stood here was `forward-line' and then the line's start. It
      ;; answers the same for the Ns anyone passes and is a *second*
      ;; implementation of the walk `bol' already is - the shape that has
      ;; gone wrong twice in this tree (see `scan_for_column').
      ;;
      ;; "With argument N not nil or 1, move forward N - 1 lines first":
      ;; an absent N is the C's `count = 1', and 0 and negatives move
      ;; *back*, which is `bol''s `count - 1' scan.
      ;; The answer is one-based, as every position answer here is.
      ;;--------------------------------------------------------------
      (constrain-to-field
       (bol (current-buffer) n-arg)
       (point)
       ;; "(count != 0 ? Qt : Qnil)" - and COUNT is `bol`'s, which is
       ;; `n - 1` for a number and 0 for a nil N (`editfns.c:665`), so
       ;; ESCAPE-FROM-EDGE says "the scan crossed a line". **It is not
       ;; "N is non-zero"**: `(beginning-of-line 1)` is the ordinary key
       ;; and passes count 0, which is what makes `C-a` in a prompt stop
       ;; at the end of the prompt - measured on Emacs 31.1,
       ;; `(line-beginning-position)` at position 12 of a buffer whose
       ;; prompt is 1..11 answers 12 and not 1.
       (let ((n n-arg))
         (and (number? n) (not (= n 1))))
       #t
       #f))
    (define line-beginning-position
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per call.
      (case-lambda
       ((arg) (%line-beginning-position-1 arg))
       (rest (%line-beginning-position-1 (if (pair? rest) (car rest) #f)))))

    (define (%pos-eol-1 n-arg)
      ;; GNU Emacs's `pos-eol' (`editfns.c:740'): "Return the position
      ;; of the last character on the current line. ... This function
      ;; does not move point. Also see `line-end-position'."
      ;;
      ;; The C's whole body is `(make_fixnum (eol (n)))' - the
      ;; unconstrained answer, `line-end-position' below being the
      ;; field-constrained one.
      ;;--------------------------------------------------------------
      (eol (current-buffer) n-arg))
    (define pos-eol
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per call.
      (case-lambda
       ((arg) (%pos-eol-1 arg))
       (rest (%pos-eol-1 (if (pair? rest) (car rest) #f)))))

    (define (%line-end-position-1 n-arg)
      ;; GNU Emacs's `line-end-position' (`editfns.c:755'), whose whole
      ;; body is `(make_fixnum (eol (n)))' - `eol' being `editfns.c:723',
      ;; which this tree has as the engine's `eol' and which is where the
      ;; `count - (count <= 0)' adjustment lives.
      ;;
      ;; It was `forward-line (- n 1)' and then the line's end until
      ;; 2026-10-06, and that is *not* the same answer below N = 1:
      ;; `(line-end-position 0)' at the first line is position 1 in Emacs
      ;; - the backward scan runs off the beginning of the buffer and
      ;; stops there - and was the end of line 1, position 4, here.
      ;; Measured on Emacs 31.1. Nothing could see it while
      ;; `end-of-line' took no argument at all, which is why giving it one
      ;; is what found this.
      ;;
      ;; **Constrained to the field**, which is the C's
      ;; `Fconstrain_to_field (make_fixnum (eol (n)), make_fixnum (PT),
      ;; Qnil, Qt, Qnil)' (`editfns.c:772'): `C-e` in a prompt goes to
      ;; the end of what has been typed, not to the end of the line the
      ;; prompt is on.
      ;;--------------------------------------------------------------
      (constrain-to-field
       (eol (current-buffer) n-arg)
       (point) #f #t #f))
    (define line-end-position
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per call.
      (case-lambda
       ((arg) (%line-end-position-1 arg))
       (rest (%line-end-position-1 (if (pair? rest) (car rest) #f)))))

    (define (buffer-substring beg end)
      ;; GNU Emacs's `buffer-substring' (editfns.c:507), whose whole body
      ;; is `make_buffer_string (beg, end, 1)': "Return the contents of
      ;; part of the current buffer, as a string", properties included.
      ;;
      ;; The properties used to be copied here by hand, because
      ;; `make-buffer-string` had no PROPS argument - the C's fourth one,
      ;; which `buffer-substring-no-properties` below passes false. It has
      ;; it now (`engine.scm`), so this is the C's line.
      ;;
      ;; The positions are this layer's and the engine's alike - both
      ;; count from one - so nothing is converted.
      ;;
      ;; **`validate_region`** (`editfns.c:1674`) comes first, so a range
      ;; that reaches outside a narrowing is "Args out of range" -
      ;; measured on Emacs 31.1, in a buffer narrowed to 3..5,
      ;; `(buffer-substring 1 12)` signals and `(buffer-substring 3 5)` is
      ;; the text.
      ;;--------------------------------------------------------------
      (let-values (((beg end) (validate-region beg end)))
        (make-buffer-string (current-buffer) beg end #t)))

    (define (buffer-substring-no-properties beg end)
      ;; GNU Emacs's `buffer-substring-no-properties': "Return the
      ;; characters of part of the current buffer, without text
      ;; properties." Same `validate_region` as `buffer-substring`.
      ;;--------------------------------------------------------------
      (let-values (((beg end) (validate-region beg end)))
        (make-buffer-string (current-buffer) beg end)))

    (define (compare-buffer-substrings buffer1 start1 end1 buffer2 start2 end2)
      ;; GNU Emacs's `compare-buffer-substrings` (`editfns.c:1752'):
      ;; "Compare two substrings of two buffers; return result as
      ;; number. Return -N if first string is less after N-1 chars, +N
      ;; if first string is greater after N-1 chars, or 0 if strings
      ;; match. ... The value of `case-fold-search' in the current
      ;; buffer determines whether case is significant or ignored."
      ;;
      ;; The C walks the two buffers character by character, swapping
      ;; BEG and END when they arrive inverted, validating against
      ;; BEGV/ZV, and translating through the *current* buffer's CANON
      ;; table - which is what makes the folding the current buffer's
      ;; rather than either compared buffer's. Ported as it stands.
      ;;--------------------------------------------------------------
      (define (buffer-of buffer)
        (cond ((not buffer) (current-buffer))
              ((bufferp buffer) buffer)
              (else (let ((b (get-buffer buffer)))
                      (if b b (error "No buffer named ~a" buffer))))))
      ;; The C's `fix_position': START and END may be markers, which the
      ;; DEFUN coerces (`CHECK_FIXNUM_COERCE_MARKER`) - comint's
      ;; process-echo check passes the two input markers.
      (define (fix x) (if (markerp x) (marker-position x) x))
      (let* ((bp1 (buffer-of buffer1))
             (bp2 (buffer-of buffer2)))
        (unless (buffer-live-p bp1) (error "Selecting deleted buffer"))
        (unless (buffer-live-p bp2) (error "Selecting deleted buffer"))
        (let* ((vals1 (let ((b (if start1 (fix start1) (buffer-beg bp1)))
                            (e (if end1 (fix end1) (buffer-z bp1))))
                        (cons (min b e) (max b e))))
               (begp1 (car vals1))
               (endp1 (cdr vals1)))
          (unless (and (<= (buffer-beg bp1) begp1) (<= endp1 (buffer-z bp1)))
            (error "Args out of range: ~s ~s" start1 end1))
          (let* ((vals2 (let ((b (if start2 (fix start2) (buffer-beg bp2)))
                              (e (if end2 (fix end2) (buffer-z bp2))))
                          (cons (min b e) (max b e))))
                 (begp2 (car vals2))
                 (endp2 (cdr vals2)))
            (unless (and (<= (buffer-beg bp2) begp2) (<= endp2 (buffer-z bp2)))
              (error "Args out of range: ~s ~s" start2 end2))
            (let ((trt (and (*case-fold-search*) (case-canon-table)))
                  (chars 0))
              (define (codepoint-at buffer pos)
                (let ((c (fetch-char buffer pos)))
                  (if (char? c) (char->integer c) c)))
              (let loop ((i1 begp1) (i2 begp2) (chars 0))
                (if (and (< i1 endp1) (< i2 endp2))
                    (let* ((c1 (codepoint-at bp1 i1))
                           (c2 (codepoint-at bp2 i2))
                           (c1 (if trt (char-table-translate trt c1) c1))
                           (c2 (if trt (char-table-translate trt c2) c2)))
                      (if (/= c1 c2)
                          (if (< c1 c2) (- -1 chars) (+ chars 1))
                          (loop (+ i1 1) (+ i2 1) (+ chars 1))))
                    (cond ((< chars (- endp1 begp1)) (+ chars 1))
                          ((< chars (- endp2 begp2)) (- -1 chars))
                          (else 0)))))))))

    (define (propertize string . properties)
      ;; GNU Emacs's `propertize' (editfns.c:3296): "Return a copy of
      ;; STRING with text properties added. First argument is the string
      ;; to copy. Remaining arguments form a sequence of PROPERTY VALUE
      ;; pairs for text properties to add to the result."
      ;;
      ;; "Number of args must be odd" - the count includes the string, so
      ;; what must be odd is the *properties*, which are name/value pairs
      ;; and so must be even. The copy is `copy-sequence', so a string
      ;; that already had properties keeps them, and then
      ;; `add_text_properties' over the whole of it.
      ;;--------------------------------------------------------------
      ;; **The common shape is a whole-string property add.** A fresh
      ;; string has no interval tree, and a propertized string almost
      ;; always has one interval spanning all of it. In both cases the
      ;; answer is one root interval whose plist is the old plist with
      ;; the new properties merged in; building that directly avoids the
      ;; range validation and split/merge machinery of
      ;; `add-text-properties`, which the mode line hit dozens of times
      ;; per redisplay (~640 bytes a call before this path).
      ;;--------------------------------------------------------------
      (if (odd? (length properties))
          (error "Wrong number of arguments" 'propertize))
      (let* ((len (string-length string))
             (src (string-intervals string))
             (simple-src
              (and src
                   (interval-only? src)
                   (= (interval-position src) 0)
                   (= (interval-length src) len))))
        (if (or (= len 0) (null? properties) (and src (not simple-src)))
            ;; Empty text has no interval to carry properties (the C's
            ;; zero-length range), no properties means a plain copy, and a
            ;; multi-run tree goes through the general splitting path.
            (let ((result (copy-sequence string)))
              (if (and (> len 0) (pair? properties))
                  (add-text-properties 0 len properties result))
              result)
            (let* ((result (string-copy string))
                   (root (create-root-interval result))
                   (plist (if simple-src
                              (list-copy (interval-plist src))
                              '())))
              (let loop ((tail properties) (plist plist))
                (if (not (and (pair? tail) (pair? (cdr tail))))
                    (set!interval-plist root plist)
                    (let ((sym (car tail))
                          (val (cadr tail)))
                      (let find ((mine plist))
                        (cond
                         ((not (and (pair? mine) (pair? (cdr mine))))
                          (loop (cddr tail)
                                (cons sym (cons val plist))))
                         ((not (eq? (car mine) sym))
                          (find (cddr mine)))
                         ((eq? (cadr mine) val)
                          (loop (cddr tail) plist))
                         (else
                          (set-car! (cdr mine) val)
                          (loop (cddr tail) plist)))))))
              result))))

    (define (insert-char character count . rest)
      ;; GNU Emacs's `insert-char' (editfns.c): "Insert COUNT copies of
      ;; CHARACTER. Point, and before-insertion markers, are relocated
      ;; as usual."
      ;;
      ;; "Optional second arg INHERIT, if non-nil, means to inherit text
      ;; properties from the surrounding text" - the third argument here,
      ;; and insert-with-inherit is not ported, so only the plain arm is,
      ;; which is the one `indent-to' takes.
      ;;--------------------------------------------------------------
      (let ((count (if count count 1)))
        (if (<= count 0)
            #f
            (let loop ((left count))
              (when (> left 0)
                (insert (string character))
                (loop (- left 1)))))))

    (define (fix-position pos)
      ;; GNU Emacs's `fix_position` (`editfns.c:2281', static): "If POS is
      ;; a marker, return its position; otherwise, check that it is a
      ;; fixnum and return it." The C's `Fsubst_char_in_region` runs the
      ;; two arguments through `validate_region`, which does the same, and
      ;; this tree's `validate_region` cannot: `marker.scm` is above
      ;; `buffer.scm`. So the coercion lives here, where the C's own
      ;; `fix_position` is, and the callers that take an arbitrary object
      ;; call it.
      ;;--------------------------------------------------------------
      (if (markerp pos)
          (marker-position pos)
          pos))

    (define (%char-code character)
      ;; A character or a code point as a code point - the `CHECK_CHARACTER'
      ;; of the two DEFUNs below, and the same tolerance `syntax.scm''s
      ;; `%char-code` has: this tree's readers answer characters where the
      ;; C's answer integers, and both spellings reach these.
      ;;--------------------------------------------------------------
      (if (char? character) (char->integer character) character))

    (define (record-change beg length)
      ;; GNU Emacs's `record_change` (`undo.c:199`): "Record a change in
      ;; which characters from BEG to BEG+LENGTH are being replaced by
      ;; the same number of characters." It is exactly the C's two calls,
      ;; in the C's order - the deletion carrying the text that is about
      ;; to go, then the insertion of what replaces it.
      ;;
      ;; **It is `undo.c`'s and it lives here**, because the C's
      ;; `make_buffer_string` is what a deletion entry carries and
      ;; `undo.scm` sits *below* `intervals.scm` in this tree's graph -
      ;; `intervals` imports `insdel`, which imports `undo`, so the
      ;; direction that would put `make-buffer-string` in `undo.scm` is a
      ;; cycle. Both of the C's callers (`editfns.c:2417`, `:2626`) are
      ;; in this file, and the text properties on the entry matter for
      ;; exactly this operation: `subst-char-in-region` writes in place
      ;; and must undo back to the same propertized text.
      ;;--------------------------------------------------------------
      (record-delete beg (make-buffer-string (current-buffer) beg
                                             (+ beg length) #t))
      (record-insert beg length))

    (define (%character-length code)
      ;; The byte length of CHAR_STRING for CODE - Emacs's internal
      ;; `utf-8-emacs' encoding, where a raw byte (`CHAR_BYTE8_P') is two
      ;; bytes and everything else is one to five. Only the *length* is
      ;; wanted: `subst-char-in-region' refuses a replacement whose
      ;; character would change the text's byte length, and this tree's
      ;; store has one element per character, so nothing else of the
      ;; encoding is observable here.
      ;;--------------------------------------------------------------
      (cond ((< code #x3FFF00)
             (cond ((< code #x80) 1)
                   ((< code #x800) 2)
                   ((< code #x10000) 3)
                   ((< code #x200000) 4)
                   (else 5)))
            ((<= code #x3FFFFF) 2)
            (else 5)))

    ;;----------------------------------------------------------------
    ;; `replace-region-contents' - editfns.c:1922
    ;;----------------------------------------------------------------

    (define (%set-bit! v i)
      ;; `set_bit' (`editfns.c:2222'): "eassume (0 <= i); a[i / CHAR_BIT]
      ;; |= (1 << (i % CHAR_BIT));".
      ;;--------------------------------------------------------------
      (let ((byte (quotient i 8)))
        (bytevector-u8-set! v byte
                            (logior (bytevector-u8-ref v byte)
                                    (ash 1 (remainder i 8))))))

    (define (%bit-set? v i)
      ;; `bit_is_set' (`editfns.c:2229').
      ;;--------------------------------------------------------------
      (not (zero? (logand (bytevector-u8-ref v (quotient i 8))
                          (ash 1 (remainder i 8))))))

    (define (replace-region-contents beg end source . rest)
      ;; GNU Emacs's `replace-region-contents' (`editfns.c:1922'):
      ;; "Replace the region between BEG and END with that of SOURCE.
      ;; ... As far as possible the replacement is non-destructive, i.e.
      ;; existing buffer contents, markers, point, properties, and
      ;; overlays in the current buffer stay intact."
      ;;
      ;; SOURCE is a buffer, a string, a `[BUFFER BEG END]' vector, or a
      ;; function called with the buffer narrowed to BEG..END. The diff
      ;; itself is `lib/diffseq.h' (`diffseq.scm'): two vectors of code
      ;; points, one bytevector of deleted indices and one of inserted
      ;; ones, and the engine's partitions choosing where to replace.
      ;;
      ;; MAX-SECS, when a number, arms the C's time limit: the escape
      ;; goes through `call/cc' (`buffer_chars_equal`'s `sys_longjmp`),
      ;; and the whole thing falls back to a plain `replace_range` of
      ;; the source, answering nil. MAX-COSTS is the engine's
      ;; `too_expensive'. INHERIT is `graft_intervals_into_buffer`'s.
      ;;--------------------------------------------------------------
      (let ((max-secs (and (pair? rest) (car rest)))
            (max-costs (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (inherit (and (pair? rest) (pair? (cdr rest))
                          (pair? (cddr rest)) (caddr rest))))
        (let-values (((beg end) (validate-region beg end)))
          (let* ((buffer (current-buffer))
                 (min-a beg)
                 (size-a (- end beg))
                 (a-empty? (= size-a 0))
                 (source (if (procedure? source)
                             ;; "SOURCE can also be a function that will
                             ;; be called with no arguments and with
                             ;; current buffer narrowed to BEG..END."
                             (save-excursion
                               (save-restriction
                                 (narrow-to-region beg end)
                                 (source)))
                             source)))
            ;; SOURCE now has one of the three data forms.
            (let* ((b (cond ((string? source) #f)
                            ((bufferp source) source)
                            (else
                             (let ((v (vector-ref source 0)))
                               (unless (bufferp v)
                                 (error "Wrong type argument" v))
                               v))))
                   (min-b (cond ((string? source) 1)
                                ((bufferp source) (buffer-begv source))
                                (else 0)))
                   (size-b
                    (cond ((string? source) (string-length source))
                          ((bufferp source)
                           (- (buffer-zv source) (buffer-begv source)))
                          (else
                           (let-values (((sbeg send)
                                         (parameterize ((*current-buffer* b))
                                           (validate-region (vector-ref source 1)
                                                            (vector-ref source 2)))))
                             (set! min-b (+ 0 sbeg))
                             (- send sbeg))))))
              (when (and b (not (buffer-live-p b)))
                (error "Selecting deleted buffer"))
              (if (or a-empty? (= size-b 0)
                      (eqv? max-secs 0) (eqv? max-costs 0))
                  (begin
                    (replace-range min-a (+ min-a size-a) source
                                   #t #f (and inherit #t))
                    #t)
                  (begin
                    (when (eq? buffer b)
                      (error "Cannot replace a buffer with itself"))
                    (let* ((too-expensive
                            (cond ((not max-costs) 1000000)
                                  ((not (integer? max-costs))
                                   (error "Wrong type argument" max-costs))
                                  ((< max-costs 0) 0)
                                  (else max-costs)))
                           (time-limit
                            (and max-secs
                                 (let ((t (lisp-time-arguments max-secs)))
                                   (+ (float-time (current-time))
                                      (car t)
                                      (/ (cdr t) 1000000000000.0)))))
                           (a-text (text-editor-text buffer))
                           (b-text (and b (text-editor-text b)))
                           (chars-a
                            (let ((v (make-vector size-a 0)))
                              (let loop ((i 0))
                                (when (< i size-a)
                                  (vector-set! v i (buffer-text-ref a-text (+ min-a i)))
                                  (loop (+ i 1))))
                              v))
                           (chars-b
                            (let ((v (make-vector size-b 0)))
                              (if b
                                  (let loop ((i 0))
                                    (when (< i size-b)
                                      (vector-set! v i (buffer-text-ref b-text (+ min-b i)))
                                      (loop (+ i 1))))
                                  (let loop ((i 0))
                                    (when (< i size-b)
                                      (vector-set! v i (char->integer (string-ref source i)))
                                      (loop (+ i 1)))))
                              v))
                           (deletions (make-bytevector (+ (quotient size-a 8) 1) 0))
                           (insertions (make-bytevector (+ (quotient size-b 8) 1) 0))
                           (diags (+ size-a size-b 3))
                           (off (+ size-b 1))
                           (fdiag (make-vector diags -1))
                           (bdiag (make-vector diags 9223372036854775807))
                           (quitcounter 0)
                           (abort #f)
                           (ctx (make-diff-context
                                 chars-a chars-b fdiag bdiag off off #t too-expensive
                                 (lambda (x y)
                                   ;; `buffer_chars_equal': count, and
                                   ;; every 65536th comparison look at
                                   ;; the quit flag and the clock.
                                   (set! quitcounter (logand (+ quitcounter 1) #xffff))
                                   (when (= quitcounter 0)
                                     (maybe-quit)
                                     (when (and time-limit
                                                (< time-limit
                                                   (float-time (current-time))))
                                       (abort #t)))
                                   (= (vector-ref chars-a x)
                                      (vector-ref chars-b y)))
                                 (lambda (x) (%set-bit! deletions x))
                                 (lambda (y) (%set-bit! insertions y))
                                 (lambda ()
                                   (and time-limit
                                        (< time-limit
                                           (float-time (current-time))))))))
                      (let ((early
                             (call/cc
                              (lambda (k)
                                (set! abort k)
                                (compareseq 0 size-a 0 size-b #f ctx)))))
                        (if early
                            ;; "falls back to a plain `delete-region'
                            ;; and `insert-buffer-substring'" - the
                            ;; C's `replace_range' of the source.
                            (begin
                              (replace-range min-a (+ min-a size-a) source
                                             #t #f (and inherit #t))
                              #f)
                            (begin
                              (text-editor-undo-boundary! buffer)
                              ;; "We are going to make a lot of small
                              ;; modifications ... we announce a single
                              ;; modification for the entire modified
                              ;; region", unless the caller inhibited
                              ;; the hooks itself.
                              (let ((inhibited? (not (*inhibit-modification-hooks*))))
                                (when inhibited?
                                  (prepare-to-modify-buffer min-a (+ min-a size-a)))
                                (parameterize ((*inhibit-modification-hooks*
                                                (or inhibited?
                                                    (*inhibit-modification-hooks*))))
                                  ;; "Walk backwards through the lists of
                                  ;; changes." This also walks past the
                                  ;; matched character in front of each
                                  ;; run, which stays in the buffer
                                  ;; untouched.
                                  (let loop ((i size-a) (j size-b))
                                    (when (or (> i 0) (> j 0))
                                      (when (or (and (> i 0)
                                                     (%bit-set? deletions (- i 1)))
                                                (and (> j 0)
                                                     (%bit-set? insertions (- j 1))))
                                        (let ((end-a (+ min-a i))
                                              (end-b (+ min-b j)))
                                          (let shrink-a ()
                                            (when (and (> i 0)
                                                       (%bit-set? deletions (- i 1)))
                                              (set! i (- i 1))
                                              (shrink-a)))
                                          (let shrink-b ()
                                            (when (and (> j 0)
                                                       (%bit-set? insertions (- j 1)))
                                              (set! j (- j 1))
                                              (shrink-b)))
                                          (replace-range
                                           (+ min-a i) end-a
                                           (if b
                                               (vector b (+ min-b j) end-b)
                                               ;; `j'/`end-b' are buffer
                                               ;; positions; `substring'
                                               ;; counts from 0.
                                               (substring source j (- end-b 1)))
                                           #f (and inherit #t) #f)))
                                      (set! i (- i 1))
                                      (set! j (- j 1))
                                      (loop i j))))
                                (when inhibited?
                                  (signal-after-change min-a size-a size-b)))
                              #t)))))))))))

    (define (subst-char-in-region start end fromchar tochar . rest)
      ;; GNU Emacs's `subst-char-in-region' (`editfns.c:2294'): "From
      ;; START to END, replace FROMCHAR with TOCHAR each time it occurs.
      ;; If optional arg NOUNDO is non-nil, don't record this change for
      ;; undo and don't mark the buffer as really changed.
      ;; Both characters must have the same length of multi-byte form."
      ;;
      ;; **The hooks go around the whole region**: `modify_text' at the
      ;; first character that changes, `record_change' per character, and
      ;; one `signal_after_change' at the end - which is `casify_region''s
      ;; division too. The C `goto restart's after `modify_text' because
      ;; a before-change function may have moved the text; this does not,
      ;; which is the same departure the rest of the tree's writers carry.
      ;;--------------------------------------------------------------
      (let ((noundo (and (pair? rest) (car rest))))
        (let ((from (%char-code fromchar))
              (to (%char-code tochar))
              (buffer (current-buffer)))
          (if (not (and (exact-integer? from) (exact-integer? to)
                        (<= 0 from) (<= 0 to)))
              (error "Wrong type argument" fromchar))
          (if (not (= (%character-length from) (%character-length to)))
              (error "Characters in `subst-char-in-region' have different byte-lengths"))
          (let-values (((start end) (validate-region (fix-position start)
                                                     (fix-position end))))
            (if (= start end)
                #f
                (let ((saved-undo (text-editor-undo-list buffer)))
                  (if noundo (set!text-editor-undo-list buffer #t))
                  (let ((text (text-editor-text buffer))
                        (changed 0)
                        (last-changed 0))
                    (let loop ((pos start))
                      (if (< pos end)
                          (begin
                            (if (= (buffer-text-ref text pos) from)
                                (begin
                                  (if (= changed 0)
                                      (begin
                                        (set! changed pos)
                                        (modify-text pos end)
                                        (when noundo
                                          ;; "don't mark the buffer as
                                          ;; really changed" - the C's
                                          ;; `SAVE_MODIFF' nudge after
                                          ;; `modify_text' raised MODIFF.
                                          (let ((m (buffer-modified-tick
                                                    buffer)))
                                            (if (= (text-editor-save-modiff
                                                    buffer)
                                                   (- m 1))
                                                (set!text-editor-save-modiff
                                                 buffer m))))))
                                  (if (not noundo)
                                      (record-change pos 1))
                                  (buffer-text-set! text pos to)
                                  (set! last-changed (+ pos 1))))
                            (loop (+ pos 1)))))
                    (when (> changed 0)
                      (signal-after-change changed
                                           (- last-changed changed)
                                           (- last-changed changed)))
                    (if noundo
                        (set!text-editor-undo-list buffer saved-undo))
                    #f)))))))

    (define (%buffer-size-1 buffer-arg)
      ;; GNU Emacs's `buffer-size' (editfns.c:855): "Return the number of
      ;; characters in the current buffer. If BUFFER is not nil, return
      ;; the number of characters in that buffer instead. This does not
      ;; take narrowing into account."
      ;;--------------------------------------------------------------
      (let ((buffer buffer-arg))
        (let ((text (if buffer
                        (text-editor-text buffer)
                        (text-editor-text (current-buffer)))))
          (- (buffer-text-z text) (buffer-text-base text)))))
    (define buffer-size
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per call.
      (case-lambda
       ((arg) (%buffer-size-1 arg))
       (rest (%buffer-size-1 (if (pair? rest) (car rest) #f)))))

    (define (buffer-narrowed-p)
      ;; GNU Emacs's `buffer-narrowed-p` (`subr.el:4566', a `defsubst`):
      ;; "Return non-nil if the current buffer is narrowed."
      ;; `(/= (- (point-max) (point-min)) (buffer-size))' - the accessible
      ;; length against the whole one.
      ;;
      ;; **`subr.el`'s, and it lives here** because `subr.scm` is below
      ;; this library and the three answers it compares are this one's.
      ;; The same seam `locate-file-internal` took into `fileio.scm`.
      ;;--------------------------------------------------------------
      (not (= (- (point-max) (point-min)) (buffer-size))))

    (define (buffer-string)
      ;; GNU Emacs's `buffer-string' (editfns.c): "Return the contents
      ;; of the current buffer as a string."
      ;;--------------------------------------------------------------
      (buffer-substring (point-min) (point-max)))

    (define (%editfns-syn-list s)
      ;; A syntax object that is a proper list, as a list of syntax
      ;; objects - Guile exports no `syntax->list`.
      ;;--------------------------------------------------------------
      (syntax-case s ()
        (() '())
        ((a . d) (cons (syntax a) (%editfns-syn-list (syntax d))))))

    (define %user-login-name #f)
    ;; The cache `Vuser_login_name` is (`editfns.c:114`), filled on the
    ;; first call. Emacs also exposes it as the variable
    ;; `user-login-name`; here the function and the variable would be
    ;; one Scheme binding, so only the function is carried.

    (define (user-uid)
      ;; GNU Emacs's `user-uid' (`editfns.c:1159'): "Return the effective
      ;; uid of Emacs, as an integer."  The C calls `geteuid`; the port
      ;; called `getuid` (the real uid) until 2026-12-18.
      (geteuid))

    (define (user-real-uid)
      ;; GNU Emacs's `user-real-uid' (`editfns.c:1166'): "Return the real
      ;; uid of Emacs, as an integer."
      (getuid))

    (define (group-name gid)
      ;; GNU Emacs's `group-name' (`editfns.c:1175'): "Return the name of
      ;; the group whose numeric group ID is GID.  The argument GID
      ;; should be an integer or a float.  Return nil if a group with
      ;; such GID does not exists or is not known."
      ;;
      ;; A cons GID is a bignum representation in Emacs; Scheme's
      ;; integers are unbounded, so a cons can only be malformed here.
      (if (not (or (number? gid) (pair? gid)))
          (error "Invalid GID specification"))
      (let* ((id (cond ((pair? gid) (car gid)) (else gid)))
             (id (if (inexact? id) (inexact->exact id) id)))
        ;; Guile's `getgrgid` signals a system-error when the gid does not
        ;; exist; Emacs's C `getgrgid` answers NULL and `group-name` nil.
        (guard (e (else #f))
          (let ((gr (getgrgid id)))
            (and gr (group:name gr))))))

    (define (group-gid)
      ;; GNU Emacs's `group-gid' (`editfns.c:1193'): "Return the effective
      ;; gid of Emacs, as an integer."
      (getegid))

    (define (group-real-gid)
      ;; GNU Emacs's `group-real-gid' (`editfns.c:1200'): "Return the
      ;; real gid of Emacs, as an integer."
      (getgid))

    (define (emacs-pid)
      ;; GNU Emacs's `emacs-pid' (`editfns.c:1292'): "Return the process
      ;; ID of the Emacs process."
      (getpid))

    (define (system-name)
      ;; GNU Emacs's `system-name' (`editfns.c:1130'): "Return the name
      ;; of the machine you are running on, as a string."
      ;;
      ;; The C caches the `gethostname` answer; the runtime's call is
      ;; cheap enough that the cache is not carried, and no caller here
      ;; varies it.
      ;;--------------------------------------------------------------
      (gethostname))

    (define (%user-full-name uid)
      ;; The body of `user-full-name', over one passwd entry.
      (let ((pw (cond ((number? uid) (getpwuid uid))
                      ((string? uid) (getpwnam uid))
                      (else #f))))
        (and pw
             (let ((gecos (passwd:gecos pw)))
               (if (not gecos)
                   #f
                   ;; "Chop off everything after the first comma".
                   (let ((comma (string-index gecos #\,)))
                     (if comma (substring gecos 0 comma) gecos)))))))

    (define (user-full-name . uid-arg)
      ;; GNU Emacs's `user-full-name' (`editfns.c:1209'): "Return the
      ;; full name of the user logged in, as a string. If the full name
      ;; corresponding to Emacs's userid is not known, return
      ;; \"unknown\". If optional argument UID is an integer, return the
      ;; full name of the user with that uid, or nil if there is no such
      ;; user. If UID is a string, return the full name of the user with
      ;; that login name, or nil if there is no such user. If the full
      ;; name includes commas, remove everything starting with the first
      ;; comma, because the 'gecos' field of the '/etc/passwd' file is
      ;; in general a comma-separated list."
      ;;
      ;; **The `&' substitution is the C's AMPERSAND_FULL_NAME arm**:
      ;; glibc has it, and the name is capitalised.
      ;;--------------------------------------------------------------
      (if (pair? uid-arg)
          (let ((uid (car uid-arg)))
            (if (or (number? uid) (string? uid))
                (%user-full-name uid)
                (error "Invalid UID specification")))
          (or (%user-full-name (getuid)) "unknown")))

    (define (user-login-name . uid)
      ;; GNU Emacs's `user-login-name' (`editfns.c:1115'): "Return the
      ;; name under which the user logged in, as a string. This is based
      ;; on the effective uid, not the real uid. Also, if the
      ;; environment variables LOGNAME or USER are set, that determines
      ;; the value of this function. If optional argument UID is an
      ;; integer, return the login name of the user with that uid, or
      ;; nil if there is no such user."
      ;;--------------------------------------------------------------
      (let ((pw-name
             (lambda (id)
               ;; The C's `getpwuid' answers NULL for an unknown uid;
               ;; Guile's signals `entry not found', so the nil answer is
               ;; taken here.
               (guard (e (#t #f))
                 (let ((pw (getpwuid id)))
                   (and pw (passwd:name pw)))))))
        (if (pair? uid)
            (pw-name (car uid))
            (or %user-login-name
                (begin
                  (set! %user-login-name
                        (or (getenv "LOGNAME")
                            (getenv "USER")
                            (pw-name (geteuid))
                            "unknown"))
                  %user-login-name)))))

    (define-syntax with-output-to-string
      ;; GNU Emacs's `with-output-to-string' (`subr.el:5500'):
      ;; "Execute BODY, return the text it sent to `standard-output', as
      ;; a string."
      ;;
      ;; **Placement departure**: `subr.el`'s, but it makes a buffer and
      ;; reads back its text, and `subr.scm` is below both
      ;; `generate-new-buffer` and `buffer-string`.
      ;;
      ;; `standard-output` is `print.scm`'s parameter now, so the body's
      ;; `princ`/`prin1` reach the buffer this binds it to - the sink is
      ;; real rather than a binding nothing consulted. Emacs's
      ;; `(let ((standard-output (generate-new-buffer ... t)))
      ;; (unwind-protect ... (kill-buffer standard-output)))` is the
      ;; shape; `unwind-protect` is a `dynamic-wind` with a no-op before
      ;; thunk, and `kill-buffer` is the mechanism `%kill-buffer`, which
      ;; for a non-interactive call on a buffer visiting no file *is*
      ;; what Emacs runs.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ body ...)
         (let ((out (generate-new-buffer " *string-output*")))
           (parameterize ((*standard-output* out))
             (dynamic-wind
               (lambda () #f)
               (lambda ()
                 (with-current-buffer out
                   body ...
                   (buffer-string)))
               (lambda () (%kill-buffer out))))))))

    (define-command (reverse-region beg end)
      ;; GNU Emacs's `reverse-region' (`sort.el'), carried here with a
      ;; **placement departure**: sort.el is not ported; magit-log's
      ;; cherry wash is its only caller, and this is the library that
      ;; has the line and region primitives it is written with.
      "Reverse the order of lines in a region.
When called from Lisp, takes two point or marker arguments, BEG and END.
If BEG is not at the beginning of a line, the first line of those
to be reversed is the line starting after BEG.
If END is not at the end of a line, the last line to be reversed
is the one that ends before END."
      (when (> beg end)
        (let ((mid end)) (set! end beg) (set! beg mid)))
      (save-excursion
        ;; Put beg at the start of a line and end and the end of one --
        ;; the largest possible region which fits this criteria.
        (goto-char beg)
        (or (bolp) (forward-line 1))
        (set! beg (point))
        (goto-char end)
        ;; The test for bolp is for those times when end is on an empty
        ;; line; it is probably not the case that the line should be
        ;; included in the reversal; it isn't difficult to add it
        ;; afterward.
        (or (and (eolp) (not (bolp)))
            (begin (forward-line -1) (goto-char (line-end-position))))
        (set! end (point-marker))
        (when (<= (marker-position end) beg)
          (user-error "There are no full lines in the region"))
        ;; The real work.  This thing cranks through memory on large
        ;; regions.
        (let ((ll '()) (do #t))
          (while-e do
            (goto-char beg)
            (set! ll (cons (buffer-substring
                            (point)
                            (begin (goto-char (line-end-position)) (point)))
                           ll))
            (set! do (/= (point) (marker-position end)))
            (delete-region beg (if do (+ (point) 1) (point))))
          (while-e (pair? (cdr ll))
            (insert (car ll) "\n")
            (set! ll (cdr ll)))
          (insert (car ll)))))

    (define (delete-and-extract-region beg end)
      ;; GNU Emacs's `delete-and-extract-region' (editfns.c): "Delete
      ;; the text between START and END and return it" - `transpose-
      ;; subr-1' is what uses it.
      ;;--------------------------------------------------------------
      ;; The C is `del_range_1 (start, end, 1, 1)` - prepare the change,
      ;; and answer the text. The `1, 1` is why this is not
      ;; `delete-region`: that one discards what it deleted, and the
      ;; capture is what `del_range_2` does with its RET_STRING.
      ;;--------------------------------------------------------------
      (when (> beg end)
        (let ((swap beg)) (set! beg end) (set! end swap)))
      (del-range-1 beg end #t #t))

    (define (forward-line . rest)
      ;; GNU Emacs's `forward-line`, whose DEFUN is `(0, 1, "^p")`. Its C
      ;; is in `cmds.c:97`, and this is a **placement departure**: it lives
      ;; here, not there, because `indent.scm` and `indentc.scm` use it and
      ;; sit *below* `cmds.scm`, so moving it up would be an import cycle.
      ;; The body below is the C's, though:
      ;;
      ;;     counted = scan_newline_from_point (count, &pos, &pos_byte);
      ;;     SET_PT_BOTH (pos, pos_byte);
      ;;     shortage = count - (count <= 0) - counted;
      ;;     if (shortage != 0)
      ;;       shortage -= (count <= 0 ? -1
      ;;                    : (BEGV < ZV && PT != opoint
      ;;                       && FETCH_BYTE (PT_BYTE - 1) != '\n'));
      ;;     return shortage;
      ;;
      ;; **Two things were wrong with the version this replaced, and this
      ;; rewrite is both.** It scanned line by line with
      ;; `text-editor-get-end-of-line` where the C scans with
      ;; `scan_newline_from_point` - the one the `region_cache` backs, so a
      ;; long line is not walked a character at a time. And **its answer
      ;; was always zero**: the loop passed `moved` to itself unchanged
      ;; instead of counting, so a caller that tests the answer for "did I
      ;; run out of buffer" - `kill-line`'s `(unless (= 0 fail) (error
      ;; "End of buffer"))`, `paragraphs.scm`'s walks - was told every move
      ;; had succeeded. The C's answer is the **shortage**, "the count of
      ;; lines left to move": a move that ran out of buffer answers
      ;; non-zero.
      ;;
      ;; The `FETCH_BYTE (PT_BYTE - 1) != '\n'` clause is the docstring's
      ;; exception - "a non-empty line at the end of the buffer counts as
      ;; one line successfully moved" - which is why `(forward-line 1)` on
      ;; the last line of a buffer with no final newline still answers 0
      ;; while the same call at `point-max` answers 1.
      ;;
      ;; **Not carried**: the `excessive` branch, for a bignum N
      ;; (`BUF_BYTES_MAX` and the `Fnatnump` test); N here is a fixnum or
      ;; false, as it is everywhere else in this tree.
      "Move N lines forward (backward if N is negative).
Precisely, if point is on line I, move to the start of line I + N
(\"start of line\" in the logical order).
If there isn't room, go as far as possible (no error).

Returns the count of lines left to move.  If moving forward,
that is N minus number of lines moved; if backward, N plus number
moved."
      (let* ((ed (current-buffer))
             (n (if (and (pair? rest) (car rest)) (car rest) 1))
             (opoint (buffer-pt ed)))
        (call-with-values
            (lambda () (scan-newline-from-point ed n))
          (lambda (pos counted)
            (set-point ed pos)
            (let ((shortage (- n (if (<= n 0) 1 0) counted)))
              (if (= shortage 0)
                  shortage
                  (- shortage
                     (if (<= n 0)
                         -1
                         (let ((c (char-before)))
                           (if (and (< (buffer-beg ed) (buffer-z ed))
                                    (not (= (buffer-pt ed) opoint))
                                    (not (and c (char=? c #\newline))))
                               1
                               0))))))))))

(define (mark-marker)
      ;; GNU Emacs's `mark-marker' (`editfns.c:265'): "Return this
      ;; buffer's mark, as a marker object. Watch out! Moving this
      ;; marker changes the mark position. If you set the marker not to
      ;; point anywhere, the buffer will have no mark."
      ;;
      ;; **It takes no buffer, as the C's takes none** - the C is
      ;; `BVAR (current_buffer, mark)' and nothing else. It lived in
      ;; `engine.scm' until 2026-10-12, spelled with an ED argument; the
      ;; argument was an invention, and every caller passed the current
      ;; buffer.
      ;;
      ;; It is here rather than in `buffer.scm' because `editfns.c' is
      ;; where Emacs puts it, and `buffer.scm' is where the *slot* is
      ;; (`%mark-marker'). This file is above that one, which is the
      ;; direction the C's own data layout runs too.
      ;;--------------------------------------------------------------
      (%mark-marker (current-buffer)))

(define (point-marker)
      ;; GNU Emacs's `point-marker' (editfns.c): "Return value of point
      ;; as a marker object" - the bookkeeping `save-excursion''s
      ;; `save_excursion_save' does.
      ;;--------------------------------------------------------------
      (build-marker (current-buffer)
                   (buffer-pt (current-buffer))))

    (define (point-min-marker)
      ;; GNU Emacs's `point-min-marker' (`editfns.c:887'): "Return a new
      ;; marker pointing to the same place as `point-min', with no buffer
      ;; position info." The C's whole body is `build_marker
      ;; (current_buffer, BEGV, BEGV_BYTE)'.
      ;;--------------------------------------------------------------
      (build-marker (current-buffer) (buffer-begv (current-buffer))))

    (define (point-max-marker)
      ;; GNU Emacs's `point-max-marker' (`editfns.c:906'): the same for
      ;; `point-max' - `build_marker (current_buffer, ZV, ZV_BYTE)'.
      ;;--------------------------------------------------------------
      (build-marker (current-buffer) (buffer-zv (current-buffer))))

    (define (%whole-beg buffer)
      ;; `BEG' - the start of the buffer text, which narrowing does not
      ;; move. `buffer-beg' answers `BEGV'.
      ;;--------------------------------------------------------------
      (buffer-text-base (text-editor-text buffer)))

    (define (%whole-z buffer)
      ;; `Z' - the end of the buffer text, which narrowing does not move.
      ;;--------------------------------------------------------------
      (buffer-text-z (text-editor-text buffer)))

    ;;----------------------------------------------------------------
    ;; Labeled restrictions - `editfns.c:2716-2900'
    ;;
    ;; A `with-restriction' narrows *and names* the restriction. While it
    ;; is in effect, `narrow-to-region' and `widen' may not leave its
    ;; bounds; `without-restriction' with the same label is the way out.
    ;; The C keeps an alist of buffers to a stack of `(LABEL BEGV-MARKER
    ;; ZV-MARKER)' triplets, the last of which is the uninterned
    ;; `Qoutermost_restriction' recording the bounds that were current
    ;; when the first labeled restriction was entered.
    ;;
    ;; Every function below is a static of `editfns.c' except the two
    ;; `internal--labeled-*' DEFUNs, which are named as Emacs names them.
    ;;----------------------------------------------------------------

    (define %outermost-restriction (list 'outermost-restriction))
    ;; ^ `Qoutermost_restriction' (`editfns.c:2718'): a fresh cons stands
    ;; for the C's uninterned symbol - nothing a caller can name compares
    ;; `eq?` to it, which is all the C's `BASE_EQ` test needs.

    (define *labeled-restrictions* '())
    ;; ^ `static Lisp_Object labeled_restrictions' (`editfns.c:2716'):
    ;; an alist of `(BUFFER . TRIPLETS)`, triplets innermost first. A
    ;; plain variable, as the C's static is: process state, never
    ;; `let`-bound. The C's comment says why an alist rather than a
    ;; buffer-local - `reset_outermost_restrictions` runs every
    ;; redisplay and would otherwise walk every live buffer.

    (define (%labeled-restrictions-entry buffer)
      ;; The `(BUFFER . TRIPLETS)` cell for BUFFER - the C's
      ;; `assq_no_quit (buf, labeled_restrictions)`.
      ;;--------------------------------------------------------------
      (let loop ((rest *labeled-restrictions*))
        (cond ((null? rest) #f)
              ((eq? (car (car rest)) buffer) (car rest))
              (else (loop (cdr rest))))))

    (define (%labeled-restrictions-add buffer restrictions)
      ;; `labeled_restrictions_add` (`editfns.c:2721').
      ;;--------------------------------------------------------------
      (set! *labeled-restrictions*
            (cons (cons buffer restrictions) *labeled-restrictions*)))

    (define (%labeled-restrictions-remove buffer)
      ;; `labeled_restrictions_remove` (`editfns.c:2731`).
      ;;--------------------------------------------------------------
      (set! *labeled-restrictions*
            (let loop ((rest *labeled-restrictions*) (acc '()))
              (cond ((null? rest) (reverse acc))
                    ((eq? (car (car rest)) buffer)
                     (append (reverse acc) (cdr rest)))
                    (else (loop (cdr rest) (cons (car rest) acc)))))))

    (define (%labeled-restrictions-get-bound buffer begv? outermost?)
      ;; `labeled_restrictions_get_bound` (`editfns.c:2744`): the BEGV
      ;; marker (or the ZV one), of the outermost or innermost labeled
      ;; restriction, or #f when BUFFER is not live or has none.
      ;;--------------------------------------------------------------
      (if (not (buffer-live-p buffer))
          #f
          (let ((entry (%labeled-restrictions-entry buffer)))
            (if (not entry)
                #f
                (let* ((restrictions (cdr entry))
                       (triplet (if outermost?
                                    (let loop ((r restrictions))
                                      (if (eq? (car (car r))
                                               %outermost-restriction)
                                          (car r)
                                          (loop (cdr r))))
                                    (car restrictions)))
                       (bounds (cdr triplet)))
                  (if begv? (car bounds) (car (cdr bounds))))))))

    (define (%labeled-restrictions-peek-label buffer)
      ;; `labeled_restrictions_peek_label` (`editfns.c:2766`).
      ;;--------------------------------------------------------------
      (if (not (buffer-live-p buffer))
          #f
          (let ((entry (%labeled-restrictions-entry buffer)))
            (and entry (car (car (cdr entry)))))))

    (define (%labeled-restrictions-push buffer restriction)
      ;; `labeled_restrictions_push` (`editfns.c:2781`).
      ;;--------------------------------------------------------------
      (let ((entry (%labeled-restrictions-entry buffer)))
        (if (not entry)
            (%labeled-restrictions-add buffer (list restriction))
            (set-cdr! entry (cons restriction (cdr entry))))))

    (define (%labeled-restrictions-pop buffer)
      ;; `labeled_restrictions_pop` (`editfns.c:2795`): drop the
      ;; innermost, and when that one was the outermost's triplet, drop
      ;; the buffer's entry entirely - no labeled restriction is in
      ;; effect any more.
      ;;--------------------------------------------------------------
      (let ((entry (%labeled-restrictions-entry buffer)))
        (when entry
          (if (eq? (%labeled-restrictions-peek-label buffer)
                   %outermost-restriction)
              (%labeled-restrictions-remove buffer)
              (set-cdr! entry (cdr (cdr entry)))))))

    (define (%labeled-restrictions-save)
      ;; `labeled_restrictions_save` (`editfns.c:2874`): what
      ;; `save-restriction' puts back - `(BUFFER . TRIPLETS)`, with the
      ;; triplets copied so that a push inside the body is not saved.
      ;;--------------------------------------------------------------
      (let* ((buffer (current-buffer))
             (entry (%labeled-restrictions-entry buffer)))
        (cons buffer (if entry (list-copy (cdr entry)) '()))))

    (define (%labeled-restrictions-restore buf-and-restrictions)
      ;; `labeled_restrictions_restore` (`editfns.c:2885`).
      ;;--------------------------------------------------------------
      (let ((buffer (car buf-and-restrictions))
            (restrictions (cdr buf-and-restrictions)))
        (%labeled-restrictions-remove buffer)
        (unless (null? restrictions)
          (%labeled-restrictions-add buffer restrictions))))

    (define (%unwind-reset-outermost-restriction buffer)
      ;; `unwind_reset_outermost_restriction` (`editfns.c:2814'):
      ;; restore the innermost labeled bounds, or drop the entry if the
      ;; triplets went away while the caller was inside.
      ;;--------------------------------------------------------------
      (let ((begv (%labeled-restrictions-get-bound buffer #t #f))
            (zv (%labeled-restrictions-get-bound buffer #f #f)))
        (if (and begv zv)
            (begin (set!buffer-begv buffer (marker-position begv))
                   (set!buffer-zv buffer (marker-position zv)))
            (%labeled-restrictions-remove buffer))))

    (define (%with-outermost-restrictions thunk)
      ;; `reset_outermost_restrictions` (`editfns.c:2840') and the
      ;; unwind it records, as one bracket: "called when redisplay
      ;; starts, so that if a Lisp function executed during redisplay
      ;; calls (redisplay) while labeled restrictions are in effect,
      ;; these restrictions will not become visible on display."
      ;;
      ;; The C records a specpdl unwind per buffer; this is the same
      ;; pair around THUNK, restoring from the markers rather than from
      ;; what was saved, because a hook run during the redisplay may
      ;; have pushed or popped a restriction.
      ;;--------------------------------------------------------------
      (let ((buffers '()))
        (for-each
         (lambda (entry)
           (let* ((buffer (car entry))
                  (begv (%labeled-restrictions-get-bound buffer #t #t))
                  (zv (%labeled-restrictions-get-bound buffer #f #t)))
             (if (and begv zv)
                 (begin (set!buffer-begv buffer (marker-position begv))
                        (set!buffer-zv buffer (marker-position zv))
                        (set! buffers (cons buffer buffers)))
                 (%labeled-restrictions-remove buffer))))
         *labeled-restrictions*)
        (dynamic-wind
          (lambda () #f)
          thunk
          (lambda ()
            (for-each %unwind-reset-outermost-restriction buffers)
            #f))))

    (define-command (widen)
      ;; GNU Emacs's `widen' (`editfns.c:2901'): "Remove restrictions
      ;; (narrowing) from current buffer. ... This allows the buffer's
      ;; full text to be seen and edited.
      ;;
      ;; However, when restrictions have been set by `with-restriction'
      ;; with a label, `widen' restores the narrowing limits set by
      ;; `with-restriction'. To gain access to other portions of the
      ;; buffer, use `without-restriction' with the same label."
      ;;
      ;; The C's two branches: no label means the whole text, as before;
      ;; a label means the innermost labeled bounds, and when the label
      ;; *is* the outermost restriction's, the stack entry is popped so
      ;; no labeled restriction is in effect afterwards.
      ;;
      ;; The C's interactive spec is `(interactive)', so it is a command:
      ;; `C-x n w' (`bindings.el:1214', `narrow-map') reaches it.
      ;;--------------------------------------------------------------
      "Remove restrictions (narrowing) from current buffer.
This allows the buffer's full text to be seen and edited.

However, when restrictions have been set by `with-restriction' with a
label, `widen' restores the narrowing limits set by `with-restriction'.
To gain access to other portions of the buffer, use
`without-restriction' with the same label."
      (interactive)
      (let* ((buffer (current-buffer))
             (label (%labeled-restrictions-peek-label buffer)))
        (if (not label)
            (unless (and (= (buffer-begv buffer) (%whole-beg buffer))
                         (= (buffer-zv buffer) (%whole-z buffer)))
              (set!buffer-begv buffer (%whole-beg buffer))
              (set!buffer-zv buffer (%whole-z buffer))
              ;; `buf->clip_changed = 1': "Changing the buffer bounds
              ;; invalidates any recorded current column" and tells the
              ;; redisplay the window's start position may now be
              ;; invisible.
              (%clip-changed! buffer))
            (let ((begv (%labeled-restrictions-get-bound buffer #t #f))
                  (zv (%labeled-restrictions-get-bound buffer #f #f)))
              (let ((s (marker-position begv))
                    (e (marker-position zv)))
                (unless (and (= (buffer-begv buffer) s)
                             (= (buffer-zv buffer) e))
                  (set!buffer-begv buffer s)
                  (set!buffer-zv buffer e)
                  (%clip-changed! buffer)))
              ;; "If the only remaining bounds in labeled_restrictions
              ;; for current_buffer are the bounds that were set by the
              ;; user, no labeled restriction is in effect any more:
              ;; remove it from the labeled_restrictions alist."
              (when (eq? label %outermost-restriction)
                (%labeled-restrictions-pop buffer))))
        #f))

    (define-command (narrow-to-region start end)
      ;; GNU Emacs's `narrow-to-region' (`editfns.c:2948'): "Restrict
      ;; editing in this buffer to the current region. The rest of the
      ;; text becomes temporarily invisible and untouchable but is not
      ;; deleted; if you save the buffer in a file, the invisible text is
      ;; included in the file."
      ;;
      ;; The C: sort the two ends, refuse anything outside `BEG..Z',
      ;; store them as BEGV and ZV, and pull point inside.
      ;;
      ;; Its interactive spec is `"r"' (`editfns.c:2948'), so it is a
      ;; command: `C-x n n' (`narrow-map', `bindings.el:1214') reaches it.
      ;; Emacs also puts `(put 'narrow-to-region 'disabled t)'
      ;; (`bindings.el:1111') on it, so a key asks before narrowing; the
      ;; disabled-command machinery is not carried - see DEPARTURES.md.
      ;;--------------------------------------------------------------
      "Restrict editing in this buffer to the current region.
The rest of the text becomes temporarily invisible and untouchable
but is not deleted; if you save the buffer in a file, the invisible
text is included in the file.  \\[widen] makes all visible again.
See also `save-restriction'.

When calling from Lisp, pass two arguments START and END:
positions (integers or markers) bounding the text that should
remain visible.

However, when restrictions have been set by `with-restriction' with a
label, `narrow-to-region' can be used only within the limits of these
restrictions.  If the START or END arguments are outside these limits,
the corresponding limit set by `with-restriction' is used instead of the
argument.  To gain access to other portions of the buffer, use
`without-restriction' with the same label."
      (interactive "r")
      (let* ((buffer (current-buffer))
             (s (cond ((markerp start) (marker-position start)) (else start)))
             (e (cond ((markerp end) (marker-position end)) (else end))))
        (when (> s e)
          (let ((tem s)) (set! s e) (set! e tem)))
        ;; `if (!(BEG <= s && s <= e && e <= Z)) args_out_of_range'
        (unless (and (<= (%whole-beg buffer) s)
                     (<= s e)
                     (<= e (%whole-z buffer)))
          (error "Args out of range" start end))
        ;; "Limit the start and end positions to those of the innermost
        ;; labeled restriction." (`editfns.c:2974')
        (when (%labeled-restrictions-peek-label buffer)
          (let ((begv (marker-position
                       (%labeled-restrictions-get-bound buffer #t #f)))
                (zv (marker-position
                     (%labeled-restrictions-get-bound buffer #f #f))))
            (set! s (min (max s begv) zv))
            (set! e (min (max e begv) zv))))
        (unless (and (= (buffer-begv buffer) s) (= (buffer-zv buffer) e))
          (set!buffer-begv buffer s)
          (set!buffer-zv buffer e)
          (%clip-changed! buffer))
        (let ((pt (buffer-pt buffer)))
          (when (< pt s) (set-point buffer s)))
        (let ((pt (buffer-pt buffer)))
          (when (> pt e) (set-point buffer e)))
        #f))

    (define (internal--labeled-narrow-to-region start end label)
      ;; GNU Emacs's `internal--labeled-narrow-to-region'
      ;; (`editfns.c:3008'): "Restrict this buffer to START-END, and
      ;; label the restriction with LABEL."
      ;;
      ;; The C makes the outermost triplet *first*, from the bounds in
      ;; effect now, so that leaving the last labeled restriction goes
      ;; back to the user's own narrowing; then narrows; then records
      ;; the outermost (once) and the new labeled restriction.
      ;;--------------------------------------------------------------
      (let* ((buffer (current-buffer))
             (outermost (list %outermost-restriction
                              (point-min-marker)
                              (copy-marker (point-max) #t))))
        (narrow-to-region start end)
        (unless (%labeled-restrictions-peek-label buffer)
          (%labeled-restrictions-push buffer outermost))
        (%labeled-restrictions-push
         buffer
         (list label (point-min-marker) (copy-marker (point-max) #t))))
      #f)

    (define (internal--labeled-widen label)
      ;; GNU Emacs's `internal--labeled-widen' (`editfns.c:3023'): "Remove
      ;; the current restriction if it is labeled with LABEL, and widen."
      ;; The pop comes *before* the widen, because `widen' with the label
      ;; still in effect would narrow to that label's own bounds.
      ;;--------------------------------------------------------------
      (let ((buffer (current-buffer)))
        (when (eq? (%labeled-restrictions-peek-label buffer) label)
          (%labeled-restrictions-pop buffer)))
      (widen)
      #f)

    (define-syntax with-restriction
      ;; GNU Emacs's `with-restriction' (`subr.el:4571'): "Execute BODY
      ;; with restrictions set to START and END. ... When the optional
      ;; LABEL argument, which is evaluated to get the label to use and
      ;; must yield a non-nil value, is present, inside BODY,
      ;; `narrow-to-region' and `widen' can be used only within the
      ;; START and END limits."
      ;;
      ;; **A placement departure**: this macro is `subr.el`'s, and its
      ;; body calls `editfns.c`'s two `internal--labeled-*` DEFUNs -
      ;; `subr.scm` is below this library, so it lives here beside them.
      ;; The same is true of `without-restriction` below. The `:label`
      ;; keyword is matched as a `syntax-rules` literal, the way the
      ;; Elisp macro tests `(eq (car rest) :label)`.
      ;;--------------------------------------------------------------
      (syntax-rules (:label)
        ((with-restriction start end :label label body ...)
         (save-restriction
           (internal--labeled-narrow-to-region start end label)
           body ...))
        ((with-restriction start end body ...)
         (save-restriction (narrow-to-region start end) body ...))))

    (define-syntax without-restriction
      ;; GNU Emacs's `without-restriction' (`subr.el:4590'): "Execute
      ;; BODY without restrictions. ... When the optional LABEL argument
      ;; is present, the restrictions set by `with-restriction' with the
      ;; same LABEL argument are lifted."
      ;;--------------------------------------------------------------
      (syntax-rules (:label)
        ((without-restriction :label label body ...)
         (save-restriction (internal--labeled-widen label) body ...))
        ((without-restriction body ...)
         (save-restriction (widen) body ...))))

    (define narrow-map
      ;; GNU Emacs's `narrow-map' (`bindings.el:1214'): "Keymap for
      ;; narrowing commands." `n`, `w` and `g` - `goto-line-relative`,
      ;; which `simple.el` has and `minibuffer.scm` carries.
      ;;
      ;; Emacs puts the map in `ctl-x-map` as one event
      ;; (`(define-key ctl-x-map "n" narrow-map)') and lets the reader
      ;; descend into it. This tree's lookup walks a map's layers and the
      ;; maps beside it, not a submap (`lookup-keymaps`), which is the
      ;; `mule-keymap` departure the 2026-10-06 handoff records - so the
      ;; sequences are bound flat as well, and the map exists for
      ;; `where-is-internal` the way Emacs's does.
      ;;--------------------------------------------------------------
      (make-sparse-keymap))

    (define-key narrow-map (kbd "n") narrow-to-region)
    (define-key narrow-map (kbd "w") widen)

    ;; `C-x n n` and `C-x n w` - `narrow-map`, flat (see above).
    (define-key *default-keymap* (kbd "C-x n n") narrow-to-region)
    ;; `(put 'narrow-to-region 'disabled t)' (`bindings.el:1111'): Emacs
    ;; asks "Use this command?" before it narrows. The property is read
    ;; by `run-command` (`command.scm`), and the prompt is `novice.scm`'s
    ;; - with `novice.scm` not loaded, `disabled-command-function` is
    ;; nil and the command runs, exactly as Emacs's variable's default
    ;; of nil means "all commands work normally".
    (put 'narrow-to-region 'disabled #t)
    (define-key *default-keymap* (kbd "C-x n w") widen)

    (define (%clip-changed! buffer)
      ;; GNU Emacs's `current_buffer->clip_changed = 1' (`editfns.c:2989',
      ;; `:2994', `:3107', `:3124'): "Changing the buffer bounds
      ;; invalidates any recorded current column" and tells the redisplay
      ;; that the window's start may no longer be in the accessible
      ;; portion. It is a flag on the *buffer*, not a global redisplay
      ;; flag: a narrowing that is undone before the next redisplay (a
      ;; `save-restriction' around parsing, as Eshell's argument parser
      ;; does) leaves the bounds they were, and
      ;; `reconsider_clip_changes' (`xdisp.c:17293') clears the flag
      ;; without redrawing. What used to be here set
      ;; `windows-or-buffers-changed?`, which made every such temporary
      ;; narrowing clear the frame and throw away every window's glyph
      ;; matrix.
      ;;--------------------------------------------------------------
      (set!buffer-clip-changed buffer #t))

    (define-syntax save-restriction
      ;; GNU Emacs's `save-restriction' (`editfns.c:3150'): "Execute
      ;; BODY, saving and restoring current buffer's restrictions. ...
      ;; The old restrictions settings are restored even in case of
      ;; abnormal exit (throw or error)."
      ;;
      ;; The C saves a pair of *markers* (`save_restriction_save_1'),
      ;; the end one with an insertion type of 1 so that text inserted
      ;; exactly at the end is inside the restored restriction; the
      ;; restore puts them back only if BEGV/ZV have moved, and pulls
      ;; point inside (`save_restriction_restore_1').
      ;;
      ;; A macro as it is in Emacs, because the body is several forms.
      ;; `(%save-restriction-save)' is a procedure so that the markers
      ;; are made once, where the C makes them.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((save-restriction body ...)
         (let ((saved (%save-restriction-save)))
           (dynamic-wind
             (lambda () #f)
             (lambda () body ...)
             (lambda () (%save-restriction-restore saved)))))))

    (define (%save-restriction-save)
      ;; `save_restriction_save` (`editfns.c:3060'): the bounds pair, and
      ;; beside it "the current buffer's restrictions, including those
      ;; that were set by `with-restriction' with a label argument".
      ;;--------------------------------------------------------------
      (list (%save-restriction-save-1) (%labeled-restrictions-save)))

    (define (%save-restriction-save-1)
      ;; `save_restriction_save_1' (`editfns.c:3043'): the current buffer
      ;; itself when it is not narrowed, otherwise a pair of markers
      ;; bounding the accessible portion - the end one advancing on an
      ;; insertion at its own position.
      ;;--------------------------------------------------------------
      (let* ((buffer (current-buffer))
             (txt (text-editor-text buffer)))
        (if (and (= (buffer-begv buffer) (buffer-text-base txt))
                 (= (buffer-zv buffer) (buffer-text-z txt)))
            buffer
            (list (build-marker buffer (buffer-begv buffer))
                  (let ((end (build-marker buffer (buffer-zv buffer))))
                    (set-marker-insertion-type end #t)
                    end)))))

    (define (%save-restriction-restore saved)
      ;; `save_restriction_restore` (`editfns.c:3071'): the labeled
      ;; restrictions go back first, then the bounds - the C's two
      ;; statements in its own order.
      ;;--------------------------------------------------------------
      (%labeled-restrictions-restore (cadr saved))
      (%save-restriction-restore-1 (car saved)))

    (define (%save-restriction-restore-1 saved)
      ;; `save_restriction_restore_1' (`editfns.c:3067'), less the
      ;; labeled-restriction stack.  A buffer object means there was no
      ;; old restriction: if the body narrowed the buffer, widen it.
      ;;--------------------------------------------------------------
      (if (bufferp saved)
          (when (buffer-live-p saved)
            (let* ((txt (text-editor-text saved))
                   (b (buffer-text-base txt))
                   (z (buffer-text-z txt)))
              (unless (and (= (buffer-begv saved) b) (= (buffer-zv saved) z))
                (set!buffer-begv saved b)
                (set!buffer-zv saved z)
                (%clip-changed! saved))))
          (let* ((start (car saved))
                 (end (cadr saved))
                 (buffer (marker-buffer start)))
            (when buffer
              (let ((s (marker-position start))
                    (e (marker-position end)))
                (unless (and (= (buffer-begv buffer) s) (= (buffer-zv buffer) e))
                  (set!buffer-begv buffer s)
                  (set!buffer-zv buffer e)
                  (let ((pt (buffer-pt buffer)))
                    (when (or (< pt s) (> pt e))
                      (set-point buffer (min (max pt s) e))))
                  (%clip-changed! buffer))))
            ;; "Detach the markers, and free the cons"
            (set-marker start #f)
            (set-marker end #f)))
      #f)

(define-syntax save-excursion
      ;; GNU Emacs's `save-excursion' (editfns.c:818): "Save point, and
      ;; current buffer; execute BODY; restore those things. Executes
      ;; BODY just like `progn'. The values of point and the current
      ;; buffer are restored even in case of abnormal exit (throw or
      ;; error)."
      ;;
      ;; The C's `save_excursion_save' saves a POINT MARKER - which
      ;; moves with insertions and deletions, not a bare position -
      ;; and the selected window when it shows the current buffer;
      ;; `save_excursion_restore' goes back to the buffer, goes to
      ;; where the marker ended up, and sets that window's point if a
      ;; different window is selected now. This is that, as a macro
      ;; over `dynamic-wind' - the unwind-protect the C's specpdl is -
      ;; with the marker doing the following, and the buffer and
      ;; window-point restore beside it. What is not ported is
      ;; `Fset_window_point' for a *non-selected* window, there being
      ;; no per-window point yet that a different selected window
      ;; would show the buffer through.
      ;;
      ;; It is a macro as it is in Emacs - a special form there, and
      ;; `with-current-buffer''s precedent here - because the body is
      ;; several forms.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((save-excursion body ...)
         (let ((marker (point-marker))
               (saved-buffer (current-buffer)))
           (dynamic-wind
             (lambda () #f)
             (lambda () body ...)
             (lambda ()
               (set-buffer saved-buffer)
               ;; `Fgoto_char (marker)' - where the marker ended up
               ;; after BODY's edits, unchained once read
               (set-point
                saved-buffer (marker-position marker))
               (set-marker marker #f)))))))

    (define (ngettext msgid msgid-plural n)
      ;; GNU Emacs's `ngettext' (`editfns.c:3180'): "Return the
      ;; translation of MSGID (plural MSGID-PLURAL) depending on N. ...
      ;; If no message catalog is found, MSGID is returned if N is equal
      ;; to 1, otherwise MSGID-PLURAL."
      ;;
      ;; "Placeholder implementation until we get our act together" is
      ;; the C's own comment on its body, and it is the whole answer:
      ;; there are no message catalogs here either. `occur-1' reads it
      ;; for "match"/"matches" and "buffer"/"buffers".
      ;;--------------------------------------------------------------
      (if (= n 1) msgid msgid-plural))

    ;;----------------------------------------------------------------
    ;; `format', `format-message' and `message'
    ;;
    ;; GNU Emacs 31 has all three in `src/editfns.c': `Fformat_message'
    ;; (editfns.c:3422, over the static `styled_format') and `Fmessage'
    ;; (editfns.c:3197). Emacs 28 had `message' in `src/xdisp.c', which
    ;; is where the rest of this tree's echo-area code was read from;
    ;; the version ported here is the one in the Emacs in `../emacs'.
    ;;------------------------------------------------------------------

    (define-custom *text-quoting-style* #f
      "Style to use for single quotes in help and messages.\n\nThe value of this variable determines substitution of grave accents\nand apostrophes in help output (but not for display of Info\nmanuals) and in functions like ‘message’ and ‘format-message’, but not\nin ‘format’.\n\nThe value should be one of these symbols:\n  ‘curve’:    quote with curved single quotes ‘like this’.\n  ‘straight’: quote with straight apostrophes 'like this'.\n  ‘grave’:    quote with grave accent and apostrophe `like this';\n	      i.e., do not alter the original quote marks.\n  nil:        like ‘curve’ if curved single quotes are displayable,\n	      and like ‘grave’ otherwise.  This is the default.\n\nYou should never read the value of this variable directly from a Lisp\nprogram.  Use the function ‘text-quoting-style’ instead, as that will\ncompute the correct value for the current terminal in the nil case."
      :type '(choice (const :tag "Prefer ‘curved’ quotes, if possible" #f) (const :tag "‘Curved’ quotes" curved) (const :tag "‘Straight’ quotes" straight) (const :tag "‘Grave’ quotes (no translation)" grave))
      :group 'display)
    ;; ^ GNU Emacs's `text-quoting-style' (doc.c:652). Its default is
    ;; nil: "grave if curved quotes cannot be displayed, otherwise
    ;; curve", which `text-quoting-style' below resolves through
    ;; `default-to-grave-quoting-style'.

    ;; `*standard-display-table*' is `disp-table.scm`'s now (the C
    ;; variable and the table's constructors live together), imported and
    ;; re-exported so the names every existing importer uses still come
    ;; from here. `default-to-grave-quoting-style' below reads it.

    (define *inhibit-message* (make-parameter #f))
    ;; ^ GNU Emacs's `inhibit-message': "Non-nil means `message' should
    ;; not display a message, only log it in the `*Messages*' buffer."

    (define *message-log-function* (make-parameter (lambda (text) #f)))
    ;; ^ The seam to `message_dolog' (`xdisp.c:12340'), which is
    ;; `xdisp.scm`'s - the same device as `*message-function*' below and
    ;; for the same reason: `message' is `editfns.c`'s (`Fmessage`,
    ;; `:3197') and the log is `xdisp.c`'s, a library built on this one.
    ;;
    ;; **`message-log-max' and `messages-buffer-name' went with it.** They
    ;; were `*message-log-max*' here until 2026-10-14, "the variable
    ;; waiting for the buffer"; both are `xdisp.c`'s DEFVARs (`:38859',
    ;; `:38597') and `Fmessage' reads neither - `message_dolog' does.

    (define *message-function* (make-parameter (lambda (text) #f)))
    ;; ^ How a message reaches the echo area: `FRAME_MESSAGE_BUF' and the
    ;; `set-message!' that writes it are the frame's, and that is the
    ;; library built *on* this one, so the seam runs this way round.
    ;; `frame.scm' installs `(lambda (text) (set-message! (*current-frame*)
    ;; text))' as it loads, and the echo area is the frame's own - the
    ;; same place Emacs's `message3' puts it (`xdisp.c:11016').
    ;;
    ;; The default does nothing, which is the honest answer when there is
    ;; no frame: a script or a test may `message' with nothing on screen,
    ;; and the text is still returned to the caller.

    (define *current-message-function* (make-parameter (lambda () #f)))
    ;; ^ GNU Emacs's `current-message' (`xdisp.c'): the string the echo
    ;; area is showing, or nil when none. Read off the frame through this
    ;; seam for the reason above; with no frame installed the answer is
    ;; nil, as the C answers when the echo area is empty.

    (define (default-to-grave-quoting-style)
      ;; GNU Emacs's `default_to_grave_quoting_style' (doc.c:640):
      ;; whether `‘' has been given a display table entry that draws it
      ;; as a plain `\`' - which is what a terminal that cannot show the
      ;; curved quote is given. With no such table the answer is false,
      ;; and the style is `curve'. (The C's first test, a compile-time
      ;; `text_quoting_flag', is what a build with the feature left out
      ;; answers, and is not a run-time question.)
      ;;--------------------------------------------------------------
      (and (*standard-display-table*)
           ;; The non-nil arm is the C's `DISP_CHAR_VECTOR' of
           ;; `LEFT_SINGLE_QUOTATION_MARK': whether the table draws `‘'
           ;; as a bare `` ` ''. A display table is a C char-table of
           ;; glyph vectors and this tree has no such object - the
           ;; library called `disp-table' here is `disp-table.el''s
           ;; character-width table - so a non-nil value cannot arise,
           ;; and the answer that can is the C's for a nil variable:
           ;; false, which makes the style `curve'.
           #f))

    (define (text-quoting-style)
      ;; GNU Emacs's `text-quoting-style' (doc.c:652): "Return the
      ;; current effective text quoting style. If the variable
      ;; `text-quoting-style' is `grave', `straight' or `curve', just
      ;; return that value. If it is nil (the default), return `grave'
      ;; if curved quotes cannot be displayed ... otherwise `curve'.
      ;; Any other value is treated as `curve'."
      ;;--------------------------------------------------------------
      (cond ((not (*text-quoting-style*))
             (if (default-to-grave-quoting-style) 'grave 'curve))
            ((eq? (*text-quoting-style*) 'grave) 'grave)
            ((eq? (*text-quoting-style*) 'straight) 'straight)
            (else 'curve)))

    (define (%requote text)
      ;; The grave-accent/apostrophe substitution `format-message' makes:
      ;; under `curve' each ` becomes a left quote and each ' a right
      ;; quote; under `straight' each ` becomes '; under `grave' nothing
      ;; changes, the text already carrying the quotes it meant.
      ;; (editfns.c:3440 takes `quoting_style' from `Ftext_quoting_style'
      ;; only when MESSAGE is true, and the re-quoting is done by the walk
      ;; over the `discarded' table at the end of `styled_format'.)
      ;;
      ;; The C edits the result string in place, so its text properties
      ;; survive; a `string-map' would build a fresh string without
      ;; them (measured on Emacs 31.1: `format-message' of a propertized
      ;; string keeps the `face' property).
      ;;--------------------------------------------------------------
      (case (text-quoting-style)
        ((curve)
         (%requote-translate
          text (lambda (c) (case c ((#\`) #\‘) ((#\') #\’) (else c)))))
        ((straight)
         (%requote-translate text (lambda (c) (if (char=? c #\`) #\' c))))
        (else text)))

    (define (%requote-translate text map)
      (let ((copy (copy-sequence text)))
        (let loop ((i 0))
          (if (< i (string-length copy))
              (let ((new (map (string-ref copy i))))
                (unless (char=? new (string-ref copy i))
                  (string-set! copy i new))
                (loop (+ i 1)))
              copy))))

    (define (%object->string obj readable?)
      ;; The object OBJ as `%s' (READABLE? false) or `%S' (true) writes
      ;; it: `styled_format' sends a `%S' argument through `prin1' and a
      ;; `%s' argument through `princ' (editfns.c:3687), and print.c's
      ;; two string forms are those. (`print.scm`'s object printer is
      ;; Guile's `write`/`display`, the departure its header records.)
      ;;--------------------------------------------------------------
      ;; **This tree's booleans print as Emacs's here.** In this data
      ;; model Emacs's `t' is `#t' and `nil' is `#f' (or `'()'), and
      ;; `print.scm`'s string forms deliberately keep Guile's spelling
      ;; - the object printer is Guile's, and the Scheme data writers
      ;; (`dir-locals-to-string', the custom-file writer) rely on it.
      ;; `format` is the Emacs API, though: `(format "%s" t)' is "t"
      ;; and `(format "%S" nil)' is "nil" in Emacs 31.1 (measured), and
      ;; Magit's `magit-insert-heading' t branch depends on the former
      ;; (`" (t)"' is what `magit-insert-child-count' replaces), so the
      ;; two values are written as Emacs writes them here. Nested ones
      ;; still print Guile's spelling: the printer is Guile's.
      (cond ((eq? obj #t) "t")
            ((eq? obj #f) "nil")
            (readable? (prin1-to-string obj))
            (else (princ-to-string obj))))

    (define (%format-digits text i len)
      ;; The run of digits at I as a number, and the index after it:
      ;; the C's `str2num' as `styled_format' uses it.
      ;;--------------------------------------------------------------
      (let loop ((j i) (n 0))
        (if (and (< j len) (char-numeric? (string-ref text j)))
            (loop (+ j 1)
                  (+ (* n 10) (- (char->integer (string-ref text j)) 48)))
            (values n j))))

    (define (%format-flags text i len)
      ;; The flag run at I. `styled_format' collects the five flags and
      ;; then applies two C rules to them (editfns.c:3639): "Ignore flags
      ;; when sprintf ignores them" - `space' is dropped when `plus' is
      ;; there, and `zero' when `minus' is.
      ;;--------------------------------------------------------------
      (let loop ((j i) (minus #f) (plus #f) (space #f) (sharp #f) (zero #f))
        (if (>= j len)
            (values j minus plus (and space (not plus))
                    sharp (and zero (not minus)))
            (case (string-ref text j)
              ((#\-) (loop (+ j 1) #t plus space sharp zero))
              ((#\+) (loop (+ j 1) minus #t space sharp zero))
              ((#\space) (loop (+ j 1) minus plus #t sharp zero))
              ((#\#) (loop (+ j 1) minus plus space #t zero))
              ((#\0) (loop (+ j 1) minus plus space sharp #t))
              (else
               (values j minus plus (and space (not plus))
                       sharp (and zero (not minus))))))))

    (define (%format-pad text width minus zero prefix-length)
      ;; TEXT widened to WIDTH the way the C's sprintf does it: on the
      ;; right when `-' was given, with zeroes after the sign or radix
      ;; prefix when `0' was, and with spaces otherwise. PREFIX-LENGTH
      ;; says how many leading characters the zeroes must come after.
      ;;--------------------------------------------------------------
      (if (or (not width) (<= width (string-length text)))
          text
          (let ((pad (- width (string-length text))))
            (cond (minus
                   (string-append text (make-string pad #\space)))
                  (zero
                   (string-append (substring text 0 prefix-length)
                                  (make-string pad #\0)
                                  (substring text prefix-length
                                             (string-length text))))
                  (else
                   (string-append (make-string pad #\space) text))))))

    (define (%format-integer arg conversion minus plus space sharp zero
                             width precision)
      ;; ARG under a `%d', `%i', `%o', `%x', `%X', `%b' or `%B'
      ;; conversion. `%b' and `%B' are Emacs's own - C's printf has no
      ;; binary conversion - and are the reason this is not a call to
      ;; Guile's.
      ;;
      ;; The C hands all of this to sprintf, so the rules are sprintf's:
      ;; a precision is a minimum number of digits (and turns off the
      ;; `0' flag), `#' asks for the radix prefix, and the sign is the
      ;; `-' of a negative number, or `+' or a space where those flags
      ;; asked for it.
      ;;--------------------------------------------------------------
      (let* ((base (case conversion
                     ((#\d #\i) 10) ((#\o) 8) ((#\x #\X) 16)
                     ((#\b #\B) 2) (else 10)))
             (negative (and (< arg 0) (memv conversion '(#\d #\i))))
             (magnitude (abs arg))
             (digits (number->string magnitude base))
             (digits (if (and precision (< (string-length digits) precision))
                         (string-append
                          (make-string (- precision (string-length digits)) #\0)
                          digits)
                         digits))
             (digits (if (memv conversion '(#\X #\B))
                         (string-upcase digits)
                         digits))
             (radix (case conversion
                      ((#\o) (if sharp "0" ""))
                      ((#\x) (if sharp "0x" ""))
                      ((#\X) (if sharp "0X" ""))
                      ((#\b) (if sharp "0b" ""))
                      ((#\B) (if sharp "0B" ""))
                      (else "")))
             (sign (cond (negative "-") (plus "+") (space " ") (else "")))
             (body (string-append sign radix digits)))
        (%format-pad body width minus (and zero (not precision))
                     (+ (string-length sign) (string-length radix)))))

    (define (%parse-spec format-string start n)
      ;; The conversion specification at START, which is its `%'.
      ;; Answers: the index just after it, the argument count to carry
      ;; into the next specification, the conversion character, the
      ;; argument index it takes (or #f for `%%'), the five flags,
      ;; the field width and the precision - each of the last two #f
      ;; when it was not given.
      ;;
      ;; The grammar is the C's own comment (editfns.c:3610):
      ;;   '%' [field-number] [flags] [field-width] [precision] conversion
      ;; with field-number `N$', and a field number overriding the
      ;; count-to-next-argument the plain form uses (editfns.c:3624).
      ;;--------------------------------------------------------------
      (let* ((len (string-length format-string))
             (j (+ start 1))
             (numbered
              (and (< j len) (char-numeric? (string-ref format-string j))
                   (let-values (((num end)
                                 (%format-digits format-string j len)))
                     (and (< end len)
                          (char=? (string-ref format-string end) #\$)
                          (cons num (+ end 1))))))
             (j (if numbered (cdr numbered) j))
             (numbered-arg (and numbered (- (car numbered) 1)))
             (n (if numbered-arg numbered-arg n)))
        (let*-values (((j minus plus space sharp zero)
                       (%format-flags format-string j len))
                      ((width j)
                       (if (and (< j len)
                                (char-numeric? (string-ref format-string j)))
                           (let-values (((num end)
                                         (%format-digits format-string j len)))
                             (values num end))
                           (values #f j)))
                      ((precision j)
                       (if (and (< j len)
                                (char=? (string-ref format-string j) #\.))
                           (let-values (((num end)
                                         (%format-digits format-string
                                                         (+ j 1) len)))
                             (values num end))
                           (values #f j))))
          (when (>= j len)
            (error "Format string ends in middle of format specifier"))
          (let ((conversion (string-ref format-string j)))
            (values (+ j 1)
                    (cond (numbered-arg (+ numbered-arg 1))
                          ((char=? conversion #\%) n)
                          (else (+ n 1)))
                    conversion
                    (cond (numbered-arg numbered-arg)
                          ((char=? conversion #\%) #f)
                          (else n))
                    (list minus plus space sharp zero)
                    width precision)))))

    (define (%truncate-to-precision text precision)
      ;; A `%s' or `%c' argument cut to PRECISION characters, which for a
      ;; string conversion is what C's "%.3s" means.
      ;;--------------------------------------------------------------
      (if (and precision (< precision (string-length text)))
          (substring text 0 precision)
          text))

    (define (%float-no-bare-point text)
      ;; C's printf writes no `.` when the precision is zero - `%.0f' of
      ;; 3.7 is "4" - and Guile's `~f'/`~e' write the point anyway ("4.",
      ;; "0.E+0"). A point with no fraction is exactly what has to go.
      ;;--------------------------------------------------------------
      (let ((e-at (string-index text (lambda (c) (char=? c #\e)))))
        (cond ((and e-at (> e-at 0)
                    (char=? (string-ref text (- e-at 1)) #\.))
               (string-append (substring text 0 (- e-at 1))
                              (substring text e-at (string-length text))))
              ((and (not e-at) (< 0 (string-length text))
                    (char=? (string-ref text (- (string-length text) 1)) #\.))
               (substring text 0 (- (string-length text) 1)))
              (else text))))

    (define (%float-exponent text)
      ;; The decimal exponent in a `~e'-written TEXT, e.g. the 3 of
      ;; "1.234500E+3". `%g' needs it to choose between C's two styles.
      ;;--------------------------------------------------------------
      (let ((at (string-index text (lambda (c) (char=? c #\E)))))
        (string->number (substring text (+ at 1) (string-length text)))))

    (define (%float-exponent-text exponent)
      ;; An exponent the way C's printf writes it, which is not the way
      ;; Guile's does: at least two digits, lower-case `e', and a sign.
      ;;--------------------------------------------------------------
      (let* ((digits (number->string (abs exponent)))
             (digits (if (< (string-length digits) 2)
                         (string-append "0" digits)
                         digits)))
        (string-append (if (< exponent 0) "e-" "e+") digits)))

    (define (%float-strip-zeros text)
      ;; C's `%g' rule: "trailing zeros are removed from the fractional
      ;; portion of the result unless the `#' flag is used". The point
      ;; goes with them when nothing is left after it.
      ;;--------------------------------------------------------------
      (let* ((e-at (string-index text (lambda (c) (char=? c #\e))))
             (head (if e-at (substring text 0 e-at) text))
             (tail (if e-at (substring text e-at (string-length text)) ""))
             (dot (string-index head (lambda (c) (char=? c #\.)))))
        (if (not dot)
            text
            (let loop ((end (string-length head)))
              (cond ((and (< (+ dot 1) end)
                          (char=? (string-ref head (- end 1)) #\0))
                     (loop (- end 1)))
                    ((= end (+ dot 1)) (string-append (substring head 0 dot) tail))
                    (else (string-append (substring head 0 end) tail)))))))

    (define (%format-float arg conversion minus plus space sharp zero
                           width precision)
      ;; ARG under `%e', `%f' or `%g', the way the C's sprintf does it,
      ;; since that is what `styled_format' hands the specification to
      ;; (editfns.c:3865). The work is Guile's `~f'/`~e' at a given
      ;; precision - there is no C printf here to call - and the
      ;; adaptation around it is C's: `%e' and `%g' write a lower-case
      ;; `e' and at least two exponent digits, where Guile writes an
      ;; upper-case `E' and as few as one; and `%g' chooses between the
      ;; exponential and the decimal-point style by the decimal exponent
      ;; and then strips the trailing zeros (C's `%g' step 4).
      ;;--------------------------------------------------------------
      (let* ((p (if (and precision (= precision 0) (char=? conversion #\g))
                    1
                    (or precision 6)))
             (magnitude (abs arg))
             (sign (cond ((negative? arg) "-")
                         (plus "+")
                         (space " ")
                         (else "")))
             (body
              (case conversion
                ((#\f)
                 (%printf #f "~,vf" p magnitude))
                ((#\e)
                 (let* ((raw (%printf #f "~,ve" p magnitude))
                        (at (string-index raw (lambda (c) (char=? c #\E)))))
                   (string-append
                    (substring raw 0 at)
                    (%float-exponent-text
                     (string->number
                      (substring raw (+ at 1) (string-length raw)))))))
                (else
                 ;; `%g': the C's rule is "use the `%e' style if the
                 ;; exponent is less than -4 or greater than or equal to
                 ;; the precision, and the `%f' style otherwise", with
                 ;; one fewer digit after the point either way.
                 (let* ((raw (%printf #f "~,ve" (max 0 (- p 1)) magnitude))
                        (at (string-index raw (lambda (c) (char=? c #\E))))
                        (x (string->number
                            (substring raw (+ at 1) (string-length raw)))))
                   (let ((text (if (or (< x -4) (<= p x))
                                   (string-append (substring raw 0 at)
                                                  (%float-exponent-text x))
                                   (%printf #f "~,vf" (max 0 (- p 1 x))
                                            magnitude))))
                     (if sharp text (%float-strip-zeros text))))))))
        (%format-pad (string-append sign (%float-no-bare-point body))
                     width minus zero (string-length sign))))

    (define (%format-one conversion arg minus plus space sharp zero
                         width precision)
      ;; The text one conversion substitutes: the body of the C's
      ;; `styled_format' loop, with the parsing already done by
      ;; `%parse-spec'. Emacs keeps this in the one function; it is
      ;; separate here only so that the parse, the dispatch and the
      ;; assembly can each be read - the arms are the C's arms in the
      ;; C's order (editfns.c:3855).
      ;;--------------------------------------------------------------
      (case conversion
        ((#\s #\S)
         (%format-pad (%truncate-to-precision
                       (%object->string arg (char=? conversion #\S))
                       precision)
                      width minus #f 0))
        ((#\c)
         ;; "For 'c' ... if ARG is a fixnum that is not an ASCII
         ;; character, convert it to a string and treat it like 's'"
         ;; (editfns.c:3698) - so `%c' of 65 is `A'.
         (%format-pad (%truncate-to-precision
                       (if (integer? arg)
                           (string (integer->char arg))
                           (%object->string arg #f))
                       precision)
                      width minus #f 0))
        ((#\d #\i #\o #\x #\X #\b #\B)
         ;; `editfns.c:3843': an integer conversion accepts a fixnum, a
         ;; bignum *or a float* - and a float is truncated toward zero
         ;; (measured: `(format "%d" 1.9)' is "1", `(format "%d" -1.9)'
         ;; is "-1", and `(format "%d" 1e20)' prints every digit).  A
         ;; ratio is not one of the accepted types and signals.
         ;;
         ;; **`number?` is asked first, and `exact?` is bound to a
         ;; variable, because Guile 3.0.11's default optimization level
         ;; miscompiles the natural shape.** Measured on a two-line
         ;; library: `(if (integer? x) 'i (if (inexact? x) 'x 'o))'
         ;; compiled at -O2 raises "inexact?: Wrong type argument ...
         ;; 1.5" when called with a flonum, and a `cond` whose first
         ;; test is `(and (integer? x) (exact? x))` takes the else arm
         ;; for every float.  -O0 and -O1 are correct.  This shape is
         ;; correct at all three; it is not an idiom to copy blindly.
         (if (not (number? arg))
             (error "Format specifier doesn't match argument type")
             (let ((ex (exact? arg)))
               (if ex
                   (if (integer? arg)
                       (%format-integer arg conversion minus plus space
                                        sharp zero width precision)
                       (error "Format specifier doesn't match argument type"))
                   (%format-integer (inexact->exact (truncate arg))
                                    conversion minus plus space sharp zero
                                    width precision)))))
        ((#\e #\f #\g)
         (if (not (number? arg))
             (error "Format specifier doesn't match argument type")
             (%format-float (exact->inexact arg) conversion minus plus space
                            sharp zero width precision)))
        (else
         (error (string-append "Invalid format operation %"
                               (string conversion))))))

    (define (%styled-format format-string args message?)
      ;; GNU Emacs's `styled_format' (editfns.c:3440): FORMAT-STRING
      ;; with ARGS substituted into it, and - when MESSAGE? - the grave
      ;; accents and apostrophes requoted by `%requote'.
      ;;
      ;; The conversions are the C's list (editfns.c:3855): s S c d i o
      ;; x X b B e f g, and `%%'. One named departure from the C: the
      ;; float conversions are Guile's `~f'/`~e'/`~g' at a fixed
      ;; precision, so `%e' writes an upper-case `E' and a one-or-more
      ;; digit exponent where C writes a lower-case `e' and at least
      ;; two.
      ;;
      ;; **A `%s' string argument's own text properties are carried**
      ;; (`arg_intervals', editfns.c:3823; the copy at `:4393'), over
      ;; the field's right padding and not its left (`spec->start' is
      ;; after the left padding unless the format string itself has
      ;; properties, `:3786'-`:3800'). `%S', and `%s' of a non-string,
      ;; go through `prin1-to-string'/`princ', whose product has no
      ;; intervals to carry.
      ;;
      ;; **The FORMAT STRING's properties are carried**, as the C
      ;; carries them ("If the format string has text properties, ...
      ;; set up text properties of the result string",
      ;; editfns.c:4308): each emitted piece records the source range
      ;; it stands for and the output range it occupies, and a property
      ;; boundary is translated the way the C's `discarded'/`info'
      ;; walk translates it.
      ;;--------------------------------------------------------------
      (let ((len (string-length format-string))
            (nargs (length args))
            (fmt-props? (pair? (text-property-list format-string 0
                                                   (string-length format-string)
                                                   #f))))
        (let-values
            (((text segs arg-props)
              (let loop ((i 0) (n 0) (parts '()) (segs '()) (arg-props '())
                         (pos 0))
                (cond
                 ((>= i len)
                  (values (apply string-append (reverse parts))
                          (reverse segs)
                          (reverse arg-props)))
                 (else
                  (let ((ch (string-ref format-string i)))
                    (if (not (char=? ch #\%))
                        (loop (+ i 1) n (cons (string ch) parts)
                              (cons (list i (+ i 1) pos (+ pos 1)) segs)
                              arg-props
                              (+ pos 1))
                        (let*-values
                            (((next n conversion argn flags width precision)
                              (%parse-spec format-string i n)))
                          (if (char=? conversion #\%)
                              (loop next n (cons "%" parts)
                                    (cons (list i next pos (+ pos 1)) segs)
                                    arg-props
                                    (+ pos 1))
                              (begin
                                (when (>= argn nargs)
                                  (error "Not enough arguments for format string"))
                                (let* ((arg (list-ref args argn))
                                       (piece (%format-one
                                               conversion arg
                                               (list-ref flags 0)
                                               (list-ref flags 1)
                                               (list-ref flags 2)
                                               (list-ref flags 3)
                                               (list-ref flags 4)
                                               width precision))
                                       (arg-props
                                        (if (and (char=? conversion #\s)
                                                 (string? arg)
                                                 (pair? (text-property-list
                                                         arg 0
                                                         (string-length arg)
                                                         #f)))
                                            (cons (list arg precision
                                                        (list-ref flags 0)
                                                        width pos)
                                                  arg-props)
                                            arg-props)))
                                  (loop next n (cons piece parts)
                                        (cons (list i next pos
                                                    (+ pos (string-length piece)))
                                              segs)
                                        arg-props
                                        (+ pos (string-length piece))))))))))))))
          (define (translate p)
            ;; A source boundary as an output boundary. The C's
            ;; `discarded' arm: a literal position maps one to one (the
            ;; literal runs are one character each here), a spec's
            ;; start to its output's start, and a boundary strictly
            ;; inside a spec to after its whole output, because the
            ;; walk advances `position' by one and `translated' by the
            ;; field's whole length.
            (let loop ((ss segs))
              (cond ((null? ss) (string-length text))
                    (else
                     (let ((a (car (car ss))) (b (cadr (car ss)))
                           (os (caddr (car ss))) (oe (cadddr (car ss))))
                       (cond ((<= p a) os)
                             ((< p b) (if (= (- b a) 1)
                                          (+ os (- p a))
                                          oe))
                             (else (loop (cdr ss)))))))))
          (let ((props (text-property-list format-string 0 len #f)))
            (when (pair? props)
              ;; `text_property_list' conses the runs newest first; the
              ;; C reverses them into increasing order and translates
              ;; them in one scan (editfns.c:4325).
              (add-text-properties-from-list
               text
               (map (lambda (item)
                      (list (translate (car item))
                            (translate (cadr item))
                            (caddr item)))
                    (reverse props))
               0)))
          ;; The arguments' intervals, `editfns.c:4390-4407': each
          ;; string's output range is its field's start (after the left
          ;; padding unless the format string has properties) to the
          ;; end of the piece; a property is dropped when it starts at
          ;; or past the new length, and stretched to it when it ended
          ;; at the old one (`extend_property_ranges',
          ;; textprop.c:2123).
          (for-each
           (lambda (rec)
             (let* ((arg (car rec))
                    (precision (cadr rec))
                    (minus (caddr rec))
                    (width (cadddr rec))
                    (start-pos (car (cddddr rec)))
                    (shown (%truncate-to-precision arg precision))
                    (left (if (and (not minus) width
                                   (> width (string-length shown)))
                              (- width (string-length shown))
                              0))
                    (start (+ start-pos (if fmt-props? 0 left)))
                    (end (let loop ((ss segs))
                           (cond ((null? ss) (string-length text))
                                 ((= (caddr (car ss)) start-pos)
                                  (cadddr (car ss)))
                                 (else (loop (cdr ss))))))
                    (new-len (- end start))
                    (old-len (string-length arg))
                    (items (text-property-list arg 0 old-len #f)))
               (when (> new-len 0)
                 (add-text-properties-from-list
                  text
                  (let loop ((is items) (acc '()))
                    (cond
                     ((null? is) (reverse acc))
                     (else
                      (let* ((item (car is))
                             (beg (car item))
                             (finish (cadr item)))
                        (cond ((>= beg new-len) (loop (cdr is) acc))
                              ((or (> finish new-len)
                                   (and (= finish old-len)
                                        (not (= finish new-len))))
                               (loop (cdr is)
                                     (cons (list beg new-len (caddr item))
                                           acc)))
                              (else (loop (cdr is) (cons item acc))))))))
                  start))))
           arg-props)
          text)))

    (define (format format-string . args)
      ;; GNU Emacs's `format' (editfns.c, `Fformat' over the static
      ;; `styled_format' with MESSAGE false): "Format a string out of a
      ;; format-string and arguments. The first argument is a format
      ;; control string."
      ;;--------------------------------------------------------------
      (%styled-format format-string args #f))

    (define (format-message format-string . args)
      ;; GNU Emacs's `format-message' (editfns.c:3422): "This acts like
      ;; `format', except it also replaces each grave accent (`) by a
      ;; left quote, and each apostrophe (') by a right quote."
      ;;--------------------------------------------------------------
      (%requote (%styled-format format-string args #t)))

    (define (message format-string . args)
      ;; GNU Emacs's `message' (editfns.c:3197): "Display a message at
      ;; the bottom of the screen. The message also goes into the
      ;; `*Messages*' buffer, if `message-log-max' is non-nil. ... If
      ;; the first argument is nil or the empty string, the function
      ;; clears any existing message."
      ;;
      ;; The C's `message3' hands the text to the echo area and to
      ;; `message_dolog', which appends it to `*Messages*'. There is no
      ;; `*Messages*' buffer in this tree yet, so only the echo area end
      ;; is here, and `message-log-max' is the variable waiting for it.
      ;;--------------------------------------------------------------
      (if (or (not format-string)
              (and (string? format-string) (= 0 (string-length format-string))))
          (begin (message-clear) format-string)
          (let ((text (%requote (%styled-format format-string args #t))))
            ;; `message3' (`xdisp.c:12592') is `log_message' and *then* the
            ;; display, in that order - so a message the echo area will not
            ;; show still reaches `*Messages*', and one that is shown gets
            ;; its line into the log first.
            ((*message-log-function*) text)
            (unless (*inhibit-message*)
              ((*message-function*) text))
            text)))

    ;; `make-progress-reporter` reports through this: its echo-area
    ;; half is `subr.el`'s and this library is the one with `message`.
    (*progress-reporter-message-function*
     (lambda (text) (message "%s" text)))
    ;; ^ The reporter hands this a finished string that may itself contain
    ;; a percent sign ("50%"): formatted through "%s" so a literal `%' is
    ;; not read as a directive.

    (define-syntax with-demoted-errors
      ;; GNU Emacs's `with-demoted-errors' (`subr.el:5582'): "Run BODY
      ;; and demote any errors to simple messages. FORMAT is a string
      ;; passed to `message' to format any error message."
      ;;
      ;; **A named placement departure: `subr.el`'s function is here**
      ;; because its body calls `message`, and `(schemacs subr)` sits
      ;; below this library and cannot reach it. Emacs needs no seam - a
      ;; macro's expansion finds `message` in the obarray wherever it is
      ;; defined.
      ;;
      ;; The C expands to `condition-case-unless-debug`, whose `:debug`
      ;; handler annotation is how the debugger enters on a caught
      ;; condition; this tree's `guard` hands a condition to the
      ;; debugger nowhere (the debugger is offered by the command loop),
      ;; so what is carried is the message and the nil answer. A quit is
      ;; re-raised, as `condition-case` never catches one - the same rule
      ;; `ignore-errors` (`subr.scm`) states.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ format body ...)
         (guard (err ((quit-condition? err) (raise err))
                     (else (message format err) #f))
           body ...))))

    (define-syntax with-temp-message
      ;; GNU Emacs's `with-temp-message' (`subr.el:5438`): "Display
      ;; MESSAGE temporarily if non-nil while BODY is evaluated. The
      ;; original message is restored to the echo area after BODY has
      ;; finished. ... If MESSAGE is nil, the echo area and message log
      ;; buffer are unchanged. Use a MESSAGE of "" to temporarily clear
      ;; the echo area."
      ;;
      ;; **Placement departure**: Emacs defines this in `subr.el`, but
      ;; it calls `message` and `current-message`, which are
      ;; `editfns.c`'s and live here; `subr.scm` is below this library.
      ;; The macro's identifiers resolve in this library, so a caller
      ;; needs nothing imported. The C's `unwind-protect` is the
      ;; tree's `dynamic-wind`; a clean-up that runs does not change
      ;; the body's value, which is what `dynamic-wind` returns.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ msg body ...)
         (let ((temp-message msg)
               (saved-message #f))
           (dynamic-wind
             (lambda () #f)
             (lambda ()
               (when temp-message
                 (set! saved-message (current-message))
                 (message "%s" temp-message))
               body ...)
             (lambda ()
               (and temp-message
                    (if saved-message
                        (message "%s" saved-message)
                        (message #f)))))))))

    (define (message-clear)
      ;; The `message1 (0)' arm of `Fmessage' (editfns.c:3229): take any
      ;; message down, letting the minibuffer's own contents show.
      ;;--------------------------------------------------------------
      ((*message-function*) ""))

    (define (current-message)
      ;; GNU Emacs's `current-message' (xdisp.c): "Return the string
      ;; currently displayed in the echo area, or nil if none." The
      ;; echo area is the frame's message when it has not expired.
      ;;--------------------------------------------------------------
      ((*current-message-function*)))

    (define (char-equal c1 c2)
      ;; GNU Emacs's `char-equal' (`editfns.c:4418`): "Return t if two
      ;; characters match, optionally ignoring case.
      ;; Both arguments must be characters (i.e. integers).
      ;; Case is ignored if `case-fold-search' is non-nil in the current
      ;; buffer."
      ;;
      ;; The C's `CHECK_CHARACTER` runs first - a non-character is a
      ;; wrong-type-argument, not a nil - and the equality test comes
      ;; before the case-folding one, which is what makes the answer `t'
      ;; for two equal characters even with folding off.
      ;;
      ;; The C folds with `downcase', its case table's; here that is
      ;; `char-downcase' over the code point, which is the same table for
      ;; every character either can name - the tree's case tables are
      ;; `(ice-9 unicode)`'s (`casefiddle.scm`).
      ;;--------------------------------------------------------------
      (let ((i1 (%char-code c1))
            (i2 (%char-code c2)))
        (if (not (and (exact-integer? i1) (exact-integer? i2)
                      (<= 0 i1 #x3FFFFF) (<= 0 i2 #x3FFFFF)))
            (error "Wrong type argument" (if (exact-integer? i1) c2 c1)))
        (cond ((= i1 i2) #t)
              ((not (*case-fold-search*)) #f)
              ;; A byte character has no case, and `char-downcase` refuses
              ;; it by refusing the character: `integer->char` above
              ;; `#x10ffff` is outside Scheme's range, so both are
              ;; compared as they stand.
              ((or (> i1 #x10ffff) (> i2 #x10ffff)) #f)
              (else (= (char->integer
                        (char-downcase (integer->char i1)))
                       (char->integer
                        (char-downcase (integer->char i2))))))))


    (*point-marker-function* point-marker)
    (*mark-marker-function* mark-marker)
    ;; ^ The `d' and `m' interactive codes' readers (`callint.c:502',
    ;; `:623'). `command.scm` is below this library, so they arrive as
    ;; seams - the way `*barf-if-buffer-read-only-function*` arrives from
    ;; `keyboard.scm`. Both functions are the C's own, defined above.
    (*format-message-function* format-message)
    (*error-format-message-function* format-message)
    (*message-clear-function* message-clear)
    ;; ^ `callint.c:492`'s `message1_nolog (0)`, the echo clear the `c'
    ;; code does straight after reading its character. `message-clear` is
    ;; this file's; it does not log, as `message1_nolog` does not.
    ;; ^ `callint.c:448`'s `Fformat_message`, which turns a
    ;; specification's prompt into the string a code reads with - "the
    ;; arguments read so far" substituted into it.

    ;; The seam `buffer.scm`'s `erase-buffer` drops a buffer's labeled
    ;; restrictions through (`buffer.c:2490'). Installed here, where the
    ;; stack is; a library's own function is installed after its
    ;; definition, the same rule a `define-key` follows.
    (*labeled-restrictions-remove-function* %labeled-restrictions-remove)

    ;; The seam `keyboard.scm`'s `current_active_maps` reads a click's
    ;; buffer text properties through (`keymap.c:1771`): the C's
    ;; `get_local_map` is this library's, and `keyboard.scm` is below it.
    (*get-local-map-function* get-local-map)

    ;; The seam `syntax.scm''s `forward-word' (`syntax.c:1581') reads:
    ;; the C calls `Fconstrain_to_field', which is this library's, and
    ;; `syntax.scm' sits below it. Installed after the definition, as the
    ;; tree's rule says for a library's own functions.
    (*constrain-to-field-function* constrain-to-field)

    ;; `princ' with a destination of `t' prints into the echo area, which
    ;; is `message`'s - installed here, where `message` is defined, as the
    ;; tree's rule for a library's own functions says.
    (*print-echo-function* (lambda (string) (message "%s" string)))

    ;; `define-keymap` (`keymap.scm`) warns through this when one key is
    ;; defined twice; `message` is this library's, above keymap.scm.
    (*define-keymap-warn-function*
     (lambda (key keymap)
       (message "Duplicate definition for key: %S %s" key keymap)))


    ;;------------------------------------------------------------------
    ;; base64 (`fns.c:3979' and below) - placement departure: `fns.c`'s
    ;; family lives here because the region variants need this library's
    ;; editing primitives.
    ;;
    ;; Decoded bytes above 127 become eight-bit characters in the buffer
    ;; (`BYTE8_STRING`'s multibyte arm). `base64-decode-string` answers a
    ;; Unicode string of the bytes' code points 0..255 - the tree has no
    ;; unibyte strings (a named departure). Encoding accepts ASCII and
    ;; eight-bit characters as their bytes and signals "Multibyte
    ;; character in data for base64 encoding" for any other non-ASCII
    ;; character, as the C does.
    ;;------------------------------------------------------------------

    (define %base64-alphabet
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
    (define %base64url-alphabet
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

    (define (%base64-decode-table alphabet)
      (let ((table (make-vector 256 0)))
        ;; Whitespace is -1 ("ignorable"), valid symbols are 1 + value,
        ;; everything else 0 ("invalid") - the C's
        ;; `base64_char_to_value' tables (`fns.c:4008').
        (for-each (lambda (c) (vector-set! table c -1))
                  '(9 10 12 13 32))
        (let loop ((i 0))
          (when (< i (string-length alphabet))
            (vector-set! table (char->integer (string-ref alphabet i))
                         (+ i 1))
            (loop (+ i 1))))
        table))

    (define %base64-char-to-value
      (%base64-decode-table %base64-alphabet))
    (define %base64url-char-to-value
      (%base64-decode-table %base64url-alphabet))

    (define (%base64-code-to-byte code)
      (cond ((char-byte8? code) (- code #x3FFF00))
            ((< code 128) code)
            (else
             (error "Multibyte character in data for base64 encoding"))))

    (define (%base64-encode-bytes bytes line-break? pad? url?)
      ;; `base64_encode_1` (`fns.c:4224').  BYTES is a vector of 0..255.
      ;;--------------------------------------------------------------
      (let* ((alphabet (if url? %base64url-alphabet %base64-alphabet))
             (len (vector-length bytes))
             (chars '())
             (counter 0))
    (define (emit! ch) (set! chars (cons ch chars)))
    (define (emit-index! idx) (emit! (string-ref alphabet idx)))
    (define (maybe-newline!)
          (when line-break?
            (if (< counter 19)
                (set! counter (+ counter 1))
                (begin
                  (emit! #\newline)
                  (set! counter 1)))))
        (let loop ((i 0))
          (when (< i len)
            (maybe-newline!)
            (let* ((c (vector-ref bytes i))
                   (i (+ i 1)))
              (emit-index! (logand #x3f (ash c -2)))
              (let ((value (ash (logand #x03 c) 4)))
                (if (= i len)
                    (begin
                      (emit-index! value)
                      (when pad?
                        (emit! #\=)
                        (emit! #\=)))
                    (let* ((c2 (vector-ref bytes i))
                           (i (+ i 1)))
                      (emit-index! (logior value
                                           (logand #x0f (ash c2 -4))))
                      (set! value (ash (logand #x0f c2) 2))
                      (if (= i len)
                          (begin
                            (emit-index! value)
                            (when pad? (emit! #\=)))
                          (let* ((c3 (vector-ref bytes i))
                                 (i (+ i 1)))
                            (emit-index!
                             (logior value (logand #x03 (ash c3 -6))))
                            (emit-index! (logand #x3f c3))
                            (loop i)))))))))
        (list->string (reverse chars))))

    (define (%base64-decode-values input url? ignore-invalid?)
      ;; `base64_decode_1` (`fns.c:4433').  INPUT is a vector of code
      ;; points.  Answers a list of decoded bytes, or #f for invalid
      ;; data.
      ;;--------------------------------------------------------------
      (let* ((table (if url?
                        %base64url-char-to-value
                        %base64-char-to-value))
             (len (vector-length input))
             (bytes '())
             (f 0))
    (define (value-at i)
          (let ((c (vector-ref input i)))
            (if (and (exact-integer? c) (>= c 0) (< c 256))
                (vector-ref table c)
                0)))
    (define (read-v)
          ;; Skip ignorable characters; answer (v . c) or 'eof.
          (let skip ()
            (if (= f len)
                'eof
                (let* ((c (vector-ref input f))
                       (v (value-at f)))
                  (set! f (+ f 1))
                  (if (or (< v 0) (and (= v 0) ignore-invalid?))
                      (skip)
                      (cons v c))))))
    (define (emit! b) (set! bytes (cons b bytes)))
    (define (pad-rest)
          ;; After the third-position "=": skip to the final "=".
          (let loop ()
            (if (= f len)
                #f
                (let* ((c (vector-ref input f))
                       (v (value-at f)))
                  (set! f (+ f 1))
                  (if (< v 0)
                      (loop)
                      (if (= c 61) #t #f))))))
        (call/cc
         (lambda (return)
           (let loop ()
             (let ((r1 (read-v)))
               (if (eq? r1 'eof)
                   (return (reverse bytes))
                   (if (= (car r1) 0)
                       (return #f)
                       (let ((value (ash (- (car r1) 1) 18)))
                         (let ((r2 (read-v)))
                           (if (or (eq? r2 'eof) (= (car r2) 0))
                               (return #f)
                               (let ((value (+ value (ash (- (car r2) 1) 12))))
                                 (emit! (logand #xff (ash value -16)))
                                 (let ((r3 (read-v)))
                                   (cond
                                    ((eq? r3 'eof)
                                     (if (and (not url?) (not ignore-invalid?))
                                         (return #f)
                                         (return (reverse bytes))))
                                    ((and (= (car r3) 0) (= (cdr r3) 61))
                                     (if (pad-rest)
                                         (loop)
                                         (return #f)))
                                    ((= (car r3) 0) (return #f))
                                    (else
                                     (let ((value (+ value (ash (- (car r3) 1) 6))))
                                       (emit! (logand #xff (ash value -8)))
                                       (let ((r4 (read-v)))
                                         (cond
                                          ((eq? r4 'eof)
                                           (if (and (not url?) (not ignore-invalid?))
                                               (return #f)
                                               (return (reverse bytes))))
                                          ((and (= (car r4) 0) (= (cdr r4) 61))
                                           (loop))
                                          ((= (car r4) 0) (return #f))
                                          (else
                                           (let ((value (+ value (- (car r4) 1))))
                                             (emit! (logand #xff value))
                                             (loop)))))))))))))))))))))

    (define (%base64-region-code-points beg end)
      (let* ((store (text-editor-text (current-buffer)))
             (v (make-vector (- end beg) 0)))
        (let loop ((pos beg) (i 0))
          (when (< pos end)
            (vector-set! v i (buffer-text-ref store pos))
            (loop (+ pos 1) (+ i 1))))
        v))

    (define (%base64-replace-region beg end replacement)
      ;; Emacs's insert-then-delete, with its point restoration.
      (let* ((old-point (point))
             (len (if (string? replacement)
                      (string-length replacement)
                      (length replacement)))
             (old-len (- end beg)))
        (goto-char beg)
        (if (string? replacement)
            (insert replacement)
            (insert-from-string replacement))
        (delete-region (+ beg len) (+ end len))
        (let ((new-point
               (cond ((>= old-point end) (+ old-point (- len old-len)))
                     ((> old-point beg) beg)
                     (else old-point))))
          (when (> new-point (point-max)) (set! new-point (point-max)))
          (goto-char new-point))
        len))

    (define (base64-encode-region beg end . rest)
      "Base64-encode the region between BEG and END.
Return the length of the encoded data.

Optional third argument NO-LINE-BREAK means do not break long lines
into shorter lines."
      ;; `fns.c:4082'.
      (let-values (((beg end) (validate-region beg end)))
        (let* ((no-line-break (and (pair? rest) (car rest)))
               (points (%base64-region-code-points beg end))
               (bytes (make-vector (vector-length points) 0)))
          (let loop ((i 0))
            (when (< i (vector-length points))
              (vector-set! bytes i (%base64-code-to-byte (vector-ref points i)))
              (loop (+ i 1))))
          (%base64-replace-region
           beg end
           (%base64-encode-bytes bytes (not no-line-break) #t #f)))))

    (define (base64url-encode-region beg end . rest)
      "Base64url-encode the region between BEG and END.
Return the length of the encoded text.
Optional second argument NO-PAD means do not add padding char =."
      ;; `fns.c:4101'.
      (let-values (((beg end) (validate-region beg end)))
        (let* ((no-pad (and (pair? rest) (car rest)))
               (points (%base64-region-code-points beg end))
               (bytes (make-vector (vector-length points) 0)))
          (let loop ((i 0))
            (when (< i (vector-length points))
              (vector-set! bytes i (%base64-code-to-byte (vector-ref points i)))
              (loop (+ i 1))))
          (%base64-replace-region
           beg end
           (%base64-encode-bytes bytes #f (not no-pad) #t)))))

    (define (%base64-string-bytes string)
      (let* ((len (string-length string))
             (bytes (make-vector len 0)))
        (let loop ((i 0))
          (when (< i len)
            (vector-set! bytes i
                         (%base64-code-to-byte
                          (char->integer (string-ref string i))))
            (loop (+ i 1))))
        bytes))

    (define (base64-encode-string string . rest)
      "Base64-encode STRING and return the result.
Optional second argument NO-LINE-BREAK means do not break long lines
into shorter lines."
      ;; `fns.c:4170'.
      (let ((no-line-break (and (pair? rest) (car rest))))
        (%base64-encode-bytes (%base64-string-bytes string)
                              (not no-line-break) #t #f)))

    (define (base64url-encode-string string . rest)
      "Base64url-encode STRING and return the result.
Optional second argument NO-PAD means do not add padding char =."
      ;; `fns.c:4182'.
      (let ((no-pad (and (pair? rest) (car rest))))
        (%base64-encode-bytes (%base64-string-bytes string)
                              #f (not no-pad) #t)))

    (define (base64-decode-region beg end . rest)
      "Base64-decode the region between BEG and END.
Return the length of the decoded data.

If the region can't be decoded, signal an error and don't modify the buffer.
Optional third argument BASE64URL determines whether to use the URL variant
of the base 64 encoding, as defined in RFC 4648.
If optional fourth argument IGNORE-INVALID is non-nil invalid characters
are ignored instead of signaling an error."
      ;; `fns.c:4340'.
      (let-values (((beg end) (validate-region beg end)))
        (let* ((url? (and (pair? rest) (car rest)))
               (ignore-invalid?
                (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
               (input (%base64-region-code-points beg end))
               (decoded (%base64-decode-values input url? ignore-invalid?)))
          (unless decoded (error "Invalid base64 data"))
          (%base64-replace-region
           beg end
           (map (lambda (b) (if (>= b 128) (+ #x3FFF00 b) b)) decoded)))))

    (define (base64-decode-string string . rest)
      "Base64-decode STRING and return the result as a string.
Optional argument BASE64URL determines whether to use the URL variant of
the base 64 encoding, as defined in RFC 4648.
If optional third argument IGNORE-INVALID is non-nil invalid characters are
ignored instead of signaling an error."
      ;; `fns.c:4384'.  The answer is a Unicode string of the bytes'
      ;; code points; see the section comment.
      (let* ((url? (and (pair? rest) (car rest)))
             (ignore-invalid?
              (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (len (string-length string))
             (input (make-vector len 0)))
        (let loop ((i 0))
          (when (< i len)
            (vector-set! input i (char->integer (string-ref string i)))
            (loop (+ i 1))))
        (let ((decoded (%base64-decode-values input url? ignore-invalid?)))
          (unless decoded (error "Invalid base64 data"))
          (list->string (map integer->char decoded)))))

    ))
