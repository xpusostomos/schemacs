(define-library (schemacs buffer-text)
  ;; GNU Emacs's `struct buffer_text' (`buffer.h':240): the text of a
  ;; buffer - the characters, the gap, and where the gap sits.
  ;;
  ;; Emacs keeps this as a C struct of five fields and reaches into it
  ;; through macros - `BEG_ADDR', `GPT', `Z', `GAP_SIZE', and the
  ;; address macros that subtract `BEG_BYTE' on every access. This is
  ;; those same five fields as an object with methods. **Emacs has no
  ;; such class**, so the class itself is a deliberate structural
  ;; departure; everything inside it is the struct and the arithmetic,
  ;; named rather than smeared through pointer macros.
  ;;
  ;; The layout is Emacs's, exactly. With `base' 1:
  ;;
  ;;   store index   0 ......gpt-base......gpt-base+gap-size......z-base
  ;;   contents      |  before  |    the gap    |       after        |
  ;;
  ;; `z' is a *position* - it is `point-max' - so the character count
  ;; is `(- z base)' and the allocation is that plus `gap-size'. Indices
  ;; into the store are 0-based; positions are `base'-based. `base' is
  ;; added or subtracted only at this API's edge, so every caller above
  ;; speaks one coordinate system.
  ;;
  ;; `BASE' IS A CONVENTION, NOT A KNOB. It is a parameter only so the
  ;; convention is written down instead of being a bare `1' in the
  ;; arithmetic (Emacs hard-codes `BEG = 1'). Two buffer-texts with
  ;; different bases cannot exchange positions - and positions do
  ;; travel, through markers and `insert-buffer-substring' - so every
  ;; instance must be built with the same base. Pass 1.
  ;;
  ;; Why not tiered or chunked: this is the simple implementation, on
  ;; purpose. Emacs's own gap buffer is one array of bytes; ours is one
  ;; `u32vector' of code points, which is the same thing with the
  ;; encoding removed. Tiers (a narrower store while the text allows
  ;; it) and chunking would go *inside* this class and change nothing
  ;; above it - that is the whole point of the boundary.

  (import
    (scheme base)
    (scheme case-lambda)
    ;; The ranged copy. `u32vector-copy!' does not exist, `vector-copy!'
    ;; refuses a `u32vector', and `array-copy!' is whole-array only - so
    ;; the one shift this class does is `%array-copy-range!'.
    (only (schemacs arrays)
          %array-copy-range!
          )
    ;; `char-byte8?' is the eight-bit test, from `character.h' - the one
    ;; predicate that says "this code point is a byte, not a character".
    (only (schemacs character) char-byte8?)
    ;; The store's own type. `(scheme base)' has no generic array and R7RS
    ;; has no `u32vector' constructor at all, so the array is made with
    ;; Guile's `make-typed-array' - `(make-typed-array 'u32 0 N)' is a
    ;; zeroed `u32vector' of N elements, and `array-type' answers `u32'
    ;; back. This is what `engine.scm' does with the same type, and it
    ;; replaced `(schemacs vector)', a port of what Guile already has.
    (only (guile)
          make-typed-array
          make-weak-key-hash-table
          u32vector? u32vector-ref u32vector-set! u32vector-length)
    )

  (export
   new-buffer-text  buffer-text-type?
   buffer-text-base  buffer-text-z
   ;; The two a *scan* reads through - `BEG_ADDR' and `GPT' - see
   ;; `%at' for why they are exported.
   buffer-text-store  buffer-text-gpt
   buffer-text-length  buffer-text-allocation  buffer-text-gap-size
   buffer-text-ref  buffer-text-set!
   buffer-text-insert!  buffer-text-insert-code-points!
   code-point->char
   buffer-text-delete!  buffer-text-substring
   buffer-text-for-each
   buffer-text-to-code-points
   buffer-text-clear!
   buffer-text-beg-unchanged  set!buffer-text-beg-unchanged
   buffer-text-end-unchanged  set!buffer-text-end-unchanged
   buffer-text-unchanged-modified set!buffer-text-unchanged-modified
   buffer-text-overlay-unchanged-modified
   set!buffer-text-overlay-unchanged-modified
   buffer-text-compute-unchanged!
   buffer-text-markers set!buffer-text-markers
   buffer-text-intervals set!buffer-text-intervals
   buffer-text-modiff  buffer-text-chars-modiff buffer-text-overlay-modiff
   set!buffer-text-modiff  set!buffer-text-chars-modiff
   set!buffer-text-overlay-modiff
   *gap-bytes-dfl*  *gap-bytes-min*
   )

  (begin

    (define *gap-bytes-dfl* 2000)   ;; buffer.h:205
    (define *gap-bytes-min* 20)     ;; buffer.h:210

    (define-record-type <buffer-text-type>
      (make<buffer-text> base store gpt z gap-size beg-unchanged
                        end-unchanged unchanged-modified
                        overlay-unchanged-modified
                        modiff chars-modiff overlay-modiff
                        markers intervals)
      buffer-text-type?
      (base     buffer-text-base)
      ;; ^ The coordinate base of every *position* this class answers,
      ;; and of `gpt' and `z' below. Emacs's `BEG' is 1.
      (store    buffer-text-store   set!buffer-text-store)
      ;; ^ The backing `u32vector': code points, one per element.
      (gpt      buffer-text-gpt     set!buffer-text-gpt)
      ;; ^ The gap position - Emacs's `GPT'. Its store index is
      ;; `(- gpt base)'.
      (z        buffer-text-z       set!buffer-text-z)
      ;; ^ The end position - Emacs's `Z', the struct's own field and
      ;; the answer to `point-max'. The character count is `(- z base)'.
      (gap-size buffer-text-gap-size set!buffer-text-gap-size)
      ;; ^ The number of unused elements - Emacs's `GAP_SIZE'.
      (beg-unchanged buffer-text-beg-unchanged
                     set!buffer-text-beg-unchanged)
      (end-unchanged buffer-text-end-unchanged
                     set!buffer-text-end-unchanged)
      ;; ^ `beg_unchanged` and `end_unchanged` (`buffer.h:271`, `:274`):
      ;; "Minimum value of GPT - BEG since last redisplay that finished"
      ;; and "Minimum value of Z - GPT since last redisplay that
      ;; finished" - how many characters at the start and the end of the
      ;; text are known to be unchanged since the last redisplay.
      (unchanged-modified buffer-text-unchanged-modified
                          set!buffer-text-unchanged-modified)
      (overlay-unchanged-modified buffer-text-overlay-unchanged-modified
                                  set!buffer-text-overlay-unchanged-modified)
      ;; ^ `unchanged_modified` and `overlay_unchanged_modified`
      ;; (`buffer.h:278`, `:283`): the MODIFF and overlay_modiff the
      ;; two counts above are relative to. When they match the current
      ;; counters the counts carry no useful information (the next
      ;; `BUF_COMPUTE_UNCHANGED` starts them afresh), which is the C's
      ;; `BUF_COMPUTE_UNCHANGED` test.
      (markers buffer-text-markers set!buffer-text-markers)
      ;; ^ GNU Emacs's `struct buffer_text''s marker chain
      ;; (`buffer.h:142`: `BUF_MARKERS (buf) == buf->text->markers').
      ;; It lives on the *text*, not on a buffer, because every buffer
      ;; sharing the text shares its markers: an edit through an
      ;; indirect buffer adjusts the base buffer's markers and the other
      ;; way round, which is the whole point of sharing. A weak-key
      ;; table, so a marker nothing else refers to is collected and
      ;; drops out of the chain by itself.
      (intervals buffer-text-intervals set!buffer-text-intervals)
      ;; ^ GNU Emacs's `BUF_INTERVALS (buf) == buf->text->intervals'
      ;; (`buffer.h:143') - the root of the text-property interval tree,
      ;; shared with every buffer on the same text. The tree's structure
      ;; belongs to `(schemacs intervals)'; this field is the pointer and
      ;; nothing more, so the class needs no import of it.
      (modiff buffer-text-modiff set!buffer-text-modiff)
      ;; ^ GNU Emacs's `modiff' (`buffer.h'), a field of
      ;; `struct buffer_text': a counter raised on *every* modification,
      ;; by `modiff_incr' - and raised further for a larger change, but
      ;; only logarithmically, so a big edit does not race it away:
      ;; `len == 0 ? 1 : elogb (len) + 1' (`lisp.h:4142').
      ;;
      ;; `buffer-modified-p' is derived from it (`SAVE_MODIFF <
      ;; MODIFF'), and a great deal of redisplay freshness is too.
      (chars-modiff buffer-text-chars-modiff set!buffer-text-chars-modiff)
      (overlay-modiff buffer-text-overlay-modiff
                      set!buffer-text-overlay-modiff)

      ;; ^ GNU Emacs's `overlay_modiff` (`buffer.h:265'): "Counts
      ;; modifications to overlays." Its one reader in the C is
      ;; `window_outdated' (`window.c:231'), which compares it against
      ;; the window's remembered `w->last_overlay_modified' - an overlay
      ;; added, moved or given a property changes what a row draws
      ;; without changing a single character, so `modiff' alone cannot
      ;; see it.
      ;; ^ GNU Emacs's `chars_modiff': set to `modiff' when the change
      ;; was to the *characters*, and left alone when it was only to
      ;; their properties (`textprop.c:90' raises `MODIFF' and does not
      ;; touch this). The difference is what `buffer-chars-modified-tick'
      ;; answers, and it is the question jit-lock asks - "have the
      ;; characters moved under my fontification?" - so that a mere
      ;; property change does not force refontification.
      )

    ;;----------------------------------------------------------------
    ;; Positions and indices
    ;;
    ;; Everything below this line is 0-based store indices; everything
    ;; at the API is a `base'-based position. The conversion is these
    ;; two helpers and nothing else.

    (define (%index bt pos)
      ;; The store index of POSITION, ignoring the gap.
      (- pos (buffer-text-base bt))
      )

    (define (%position bt i)
      ;; The position of a store index.
      (+ i (buffer-text-base bt))
      )

    (define (%at bt i)
      ;; The store index of text index `I`, the gap taken into account -
      ;; Emacs's `BYTE_POS_ADDR' (buffer.h:1078) without the bytes.
      ;; Everything before the gap is where it says; everything after it
      ;; is `gap_size' further on.
      ;;--------------------------------------------------------------
      (let ((gpt-i (- (buffer-text-gpt bt) (buffer-text-base bt))))
        (if (< i gpt-i) i (+ i (buffer-text-gap-size bt)))
        ))

    ;;----------------------------------------------------------------
    ;; Sizes

    (define (buffer-text-length bt)
      ;; The number of characters - Emacs's `Z - BEG', and what
      ;; `buffer-size' answers. A *count*, so it does not shift with the
      ;; base.
      ;;--------------------------------------------------------------
      (- (buffer-text-z bt) (buffer-text-base bt))
      )

    (define (buffer-text-allocation bt)
      ;; How many elements the store holds: the characters plus the gap
      ;; - Emacs's `Z_BYTE - BEG_BYTE + GAP_SIZE'.
      ;;--------------------------------------------------------------
      (+ (buffer-text-length bt) (buffer-text-gap-size bt))
      )

    ;;----------------------------------------------------------------
    ;; Making one

    (define new-buffer-text
      ;; A new, empty buffer-text whose positions start at `BASE' and
      ;; whose store has room for `SIZE' characters. The gap starts at
      ;; the beginning, as Emacs's does in a fresh buffer.
      ;;--------------------------------------------------------------
      (case-lambda
       ((base) (new-buffer-text base 0))
       ((base size)
        ;; `modiff' and `chars_modiff' both start at 1, not 0: that is
        ;; what Emacs reports for a buffer that has just been made
        ;; (`(buffer-modified-tick)' on a fresh buffer is 1).
        ;; The C's `allocate_buffer` (`buffer.c:634`): modiff,
        ;; chars_modiff and overlay_modiff start at 1, and so do the two
        ;; "unchanged" ticks; the two counts start at 0.
        (make<buffer-text> base (make-typed-array 'u32 0 size) base base size 0
                           0 1 1
                           1 1 1
                           (make-weak-key-hash-table) #f)
        )))

    ;;----------------------------------------------------------------
    ;; Growing
    ;;
    ;; Emacs's `make_gap' + `make_gap_larger' (insdel.c:583, :467):
    ;;
    ;;     make_gap_larger (max (nbytes_added, (Z - BEG) / 64));
    ;;     nbytes_added = min (nbytes_added + GAP_BYTES_DFL, ...);
    ;;
    ;; "get enough to last a while" - at least a sixty-fourth of the
    ;; text, plus GAP_BYTES_DFL. There is no doubling anywhere in Emacs;
    ;; `/64' is a measured choice (the comment at :583-600) that wastes
    ;; at most 1.5% where a doubling wastes up to half.
    ;;
    ;; Emacs's other bound, `BUF_BYTES_MAX', has no analogue here.

    (define (%grow-size allocation length shortfall)
      (+ allocation (max shortfall (quotient length 64)) *gap-bytes-dfl*)
      )

    (define (%realloc! bt new-allocation)
      ;; Rebuild the store `NEW-ALLOCATION' elements long with the gap
      ;; in the same place and that much wider. The before-segment does
      ;; not move; the after-segment is copied to the far end, which is
      ;; where it belongs for the new gap - Emacs's `make_gap_larger'
      ;; reaches the same layout with an extra `gap_left'.
      ;;--------------------------------------------------------------
      (let*((base    (buffer-text-base bt))
            (old     (buffer-text-store bt))
            (gpt-i   (- (buffer-text-gpt bt) base))
            (z-i     (- (buffer-text-z bt) base))
            (after   (- z-i gpt-i))
            (gap     (buffer-text-gap-size bt))
            (new     (make-typed-array 'u32 0 new-allocation))
            )
        (when (< 0 gpt-i)
          (%array-copy-range! new 0 old 0 gpt-i)
          )
        ;; The characters after the gap end at `z + gap_size' - see
        ;; `BUF_Z_ADDR', which is `beg + gap_size + z_byte - BEG_BYTE' -
        ;; so they are the last `after' elements of the old store and
        ;; belong at the end of the new one.
        (when (< 0 after)
          (%array-copy-range! new (- new-allocation after)
                                   old (+ gpt-i gap) (+ z-i gap))
          )
        (set!buffer-text-store bt new)
        (set!buffer-text-gap-size bt (- new-allocation z-i))
        ))

    (define (%ensure! bt need)
      ;; Make sure `NEED' characters fit in the gap, growing as Emacs
      ;; does if they do not. `NEED' is the shortfall's whole amount,
      ;; as `insert_1_both' hands `make_gap' the amount it lacks
      ;; (insdel.c:915).
      ;;--------------------------------------------------------------
      (let ((shortfall (- need (buffer-text-gap-size bt))))
        (when (< 0 shortfall)
          (%realloc! bt (%grow-size (buffer-text-allocation bt)
                                    (buffer-text-length bt)
                                    shortfall))
          )))

    (define (buffer-text-compute-unchanged! bt start end)
      ;; GNU Emacs's `BUF_COMPUTE_UNCHANGED` (`buffer.h:1007`): "Compute
      ;; how many characters at the top and bottom of BUF are unchanged
      ;; when the range START..END is modified. This computation must be
      ;; done each time BUF is modified."
      ;;
      ;; When the two tick fields still hold the values from the last
      ;; finished redisplay, the counts before it are no longer useful
      ;; and are set afresh; otherwise the new values can only shrink
      ;; them. START and END are positions, in this text's coordinates.
      ;;--------------------------------------------------------------
      (let ((base (buffer-text-base bt))
            (z (buffer-text-z bt)))
        (if (and (= (buffer-text-unchanged-modified bt)
                    (buffer-text-modiff bt))
                 (= (buffer-text-overlay-unchanged-modified bt)
                    (buffer-text-overlay-modiff bt)))
            (begin
              (set!buffer-text-beg-unchanged bt (- start base))
              (set!buffer-text-end-unchanged bt (- z end)))
            (begin
              (when (< (- z end) (buffer-text-end-unchanged bt))
                (set!buffer-text-end-unchanged bt (- z end)))
              (when (< (- start base) (buffer-text-beg-unchanged bt))
                (set!buffer-text-beg-unchanged bt (- start base)))))))

    ;;----------------------------------------------------------------
    ;; Moving the gap
    ;;
    ;; Emacs's `move_gap_both' (insdel.c:94) - "Move gap to byte
    ;; position BYTEPOS". `gap_left' copies the characters above the new
    ;; gap position upwards, `gap_right' copies those below it
    ;; downwards; both are one `%array-copy-range!`, which gets the
    ;; overlap right in either direction.

    (define (%move-gap! bt pos)
      (let*((base  (buffer-text-base bt))
            (store (buffer-text-store bt))
            (gpt-i (- (buffer-text-gpt bt) base))
            (gap   (buffer-text-gap-size bt))
            (pos-i (%index bt pos))
            )
        (cond
         ((= pos-i gpt-i) (values))
         ((< pos-i gpt-i)
          ;; gap_left (`insdel.c:117'): the gap move marks the range
          ;; from POS to the old gap as changed, before the copy.
          (buffer-text-compute-unchanged! bt pos (buffer-text-gpt bt))
          ;; The characters between POS and the gap move up to sit just
          ;; past the gap's new end.
          (%array-copy-range! store (+ pos-i gap) store pos-i gpt-i)
          )
         (else
          ;; gap_right (`insdel.c:179'): the same range marking. The C
          ;; passes (charpos, GPT) in this order too.
          (buffer-text-compute-unchanged! bt pos (buffer-text-gpt bt))
          ;; The characters between the gap's end and POS move down to
          ;; sit just after the gap's new start.
          (%array-copy-range! store gpt-i store (+ gpt-i gap) (+ pos-i gap))
          ))
        (set!buffer-text-gpt bt (%position bt pos-i))
        ))

    ;;----------------------------------------------------------------
    ;; Reading and writing

    (define (buffer-text-ref bt pos)
      ;; The code point at POSITION. An exact integer, as Emacs's
      ;; `FETCH_CHAR' answers and as elisp has it, where a character is
      ;; an integer.
      ;;--------------------------------------------------------------
      (u32vector-ref (buffer-text-store bt) (%at bt (%index bt pos)))
      )

    (define (buffer-text-set! bt pos cp)
      (u32vector-set! (buffer-text-store bt) (%at bt (%index bt pos)) cp)
      )

    (define (code-point->char cp)
      ;; CP as a Scheme character, for the callers that must have one.
      ;;
      ;; **A *byte character* has no character to be**, and that is the one
      ;; place this class cannot be faithful. Emacs's strings hold its
      ;; characters, so `buffer-substring' gives back exactly what is in
      ;; the buffer however odd the character is; Guile's stop at
      ;; `#x10FFFF', and a byte character is `#x3FFF00 + byte' - above it
      ;; on purpose, so that no real character can collide with one
      ;; (`character.h:104'). What comes back here instead is U+FFFD, the
      ;; replacement character, which is what the byte *means*: a byte the
      ;; coding system could not decode.
      ;;
      ;; **Nothing that must be lossless goes through this.** Saving reads
      ;; the buffer with `text-editor-to-code-points', which is why a file
      ;; of undecodable bytes survives a round trip; this is for the
      ;; display, the kill ring and the other string-shaped callers, where
      ;; the value being unrepresentable is the caller's problem rather
      ;; than something to crash on. Before it existed, opening such a file
      ;; killed the editor while it drew the first line.
      ;;--------------------------------------------------------------
      (if (char-byte8? cp) #\xfffd (integer->char cp))
      )

    (define (buffer-text-substring bt from to)
      ;; The characters in positions `FROM' up to `TO' as a string -
      ;; Emacs's `buffer-substring', and the same half-open range.
      ;;--------------------------------------------------------------
      (let*((store (buffer-text-store bt))
            (n     (- to from))
            (first (%index bt from))
            (out   (make-string n #\space))
            )
        (let loop ((i 0))
          (cond
           ((< i n)
            (string-set! out i
                         (code-point->char
                          (u32vector-ref store (%at bt (+ first i)))))
            (loop (+ 1 i))
            ))
          )
        out
        ))

    (define (buffer-text-for-each bt proc)
      ;; Call `(PROC POSITION CODE-POINT)' for every character. The
      ;; positions come out in this class's coordinates, so the caller
      ;; never converts.
      ;;--------------------------------------------------------------
      (let*((store (buffer-text-store bt))
            (base  (buffer-text-base bt))
            (n     (buffer-text-length bt))
            )
        (let loop ((i 0))
          (cond
           ((< i n)
            (proc (%position bt i) (u32vector-ref store (%at bt i)))
            (loop (+ 1 i))
            ))
          )
        ))

    (define (buffer-text-to-code-points bt)
      ;; Every code point in BT, in order, as a list.
      ;;
      ;; **This one is this tree's and has no Emacs counterpart.** Emacs
      ;; needs none: its strings hold its characters, byte characters and
      ;; all, so a buffer comes out through `buffer-string'. A Scheme
      ;; string stops at `#x10FFFF' and a byte character is above it on
      ;; purpose (`character.sld''s `byte8-to-char'), so a file whose
      ;; bytes did *not* decode can only come back out as code points.
      ;; That is the save path's door, and it is why a file of undecodable
      ;; bytes survives a round trip.
      ;;
      ;; It was `text-editor-to-code-points' in `engine.scm' until
      ;; 2026-10-13, taking a buffer; it is the class's now, because the
      ;; walk is over the class's own store and there was nothing else in
      ;; it. The caller above names the buffer-text it means.
      ;;--------------------------------------------------------------
      (let ((acc '()))
        (buffer-text-for-each bt (lambda (pos cp) (set! acc (cons cp acc))))
        (reverse acc)))

    ;;----------------------------------------------------------------
    ;; Inserting and deleting
    ;;
    ;; Emacs's `insert_1_both' (insdel.c:906) and `del_range_2': move
    ;; the gap to where the edit goes, then adjust. Neither needs a
    ;; shift - `%move-gap!' has already done the only one there is.

    (define (buffer-text-insert! bt pos thing)
      ;; Insert the characters of `THING' at POSITION. `THING' is a
      ;; string: a Scheme string is a sequence of code points, and it is
      ;; what everything above here deals in, so the element type never
      ;; leaks out of this class.
      ;;--------------------------------------------------------------
      (cond
       ((not (string? thing)) (error "buffer-text-insert!: not a string" thing))
       ((= 0 (string-length thing)) (values))
       (else
        (let ((n (string-length thing)))
          (%ensure! bt n)
          (%move-gap! bt pos)
          (let*((base  (buffer-text-base bt))
                (store (buffer-text-store bt))
                (gpt-i (- (buffer-text-gpt bt) base))
                )
            (let loop ((i 0))
              (cond
               ((< i n)
                (u32vector-set! store (+ gpt-i i)
                                (char->integer (string-ref thing i)))
                (loop (+ 1 i))
                ))
              )
            ;; The characters took the front of the gap, so the gap
            ;; shrinks by exactly that much and the end moves with it.
            (set!buffer-text-gpt bt (+ (buffer-text-gpt bt) n))
            (set!buffer-text-z bt (+ (buffer-text-z bt) n))
            (set!buffer-text-gap-size bt (- (buffer-text-gap-size bt) n))
            ;; "The insert may have been in the unchanged region, so
            ;; check again" (`insdel.c:945`).
            (let ((tail (- (buffer-text-z bt) (buffer-text-gpt bt))))
              (when (< tail (buffer-text-end-unchanged bt))
                (set!buffer-text-end-unchanged bt tail)))
            )))))

    (define (buffer-text-insert-code-points! bt pos points)
      ;; The same insert over *code points* rather than the characters of a
      ;; string, which is the difference that matters: a byte character is
      ;; exactly the value a Scheme string cannot hold - `#x3FFFE9' is
      ;; above Guile's `#x10FFFF' - so decoding a file whose bytes no
      ;; charset can read has nowhere else to put it.
      ;;
      ;; `POINTS' is a `u32vector', the same type the store is, so this is
      ;; a copy rather than a conversion. Emacs needs no such pair: its
      ;; strings hold its characters, so `insert_from_string_1' is one
      ;; function. Here the string form is the special case.
      ;;--------------------------------------------------------------
      (cond
       ((not (u32vector? points)) (error "buffer-text-insert-code-points!: not a u32vector" points))
       ((= 0 (u32vector-length points)) (values))
       (else
        (let ((n (u32vector-length points)))
          (%ensure! bt n)
          (%move-gap! bt pos)
          (let*((base  (buffer-text-base bt))
                (store (buffer-text-store bt))
                (gpt-i (- (buffer-text-gpt bt) base))
                )
            (let loop ((i 0))
              (when (< i n)
                (u32vector-set! store (+ gpt-i i) (u32vector-ref points i))
                (loop (+ 1 i))))
            (set!buffer-text-gpt bt (+ (buffer-text-gpt bt) n))
            (set!buffer-text-z bt (+ (buffer-text-z bt) n))
            (set!buffer-text-gap-size bt (- (buffer-text-gap-size bt) n))
            (let ((tail (- (buffer-text-z bt) (buffer-text-gpt bt))))
              (when (< tail (buffer-text-end-unchanged bt))
                (set!buffer-text-end-unchanged bt tail)))
            )))))

    (define (buffer-text-delete! bt from to)
      ;; Delete the characters in positions `FROM' up to `TO'.
      ;;
      ;; No shift at all: `%move-gap!' puts the gap immediately before
      ;; them, so they are simply absorbed into it and the characters
      ;; after them are already in the right place.
      ;;--------------------------------------------------------------
      (let ((n (- to from)))
        (cond
         ((< n 0) (error "buffer-text-delete!: backwards range" from to))
         ((= n 0) (values))
         (else
          (%move-gap! bt from)
          (set!buffer-text-gap-size bt (+ (buffer-text-gap-size bt) n))
          (set!buffer-text-z bt (- (buffer-text-z bt) n))
          ;; `del_range_2` (`insdel.c:2060`): both ends are checked
          ;; after the deletion.
          (let ((base (buffer-text-base bt))
                (gpt (buffer-text-gpt bt))
                (z (buffer-text-z bt)))
            (when (< (- gpt base) (buffer-text-beg-unchanged bt))
              (set!buffer-text-beg-unchanged bt (- gpt base)))
            (when (< (- z gpt) (buffer-text-end-unchanged bt))
              (set!buffer-text-end-unchanged bt (- z gpt))))
          ))))

    (define (buffer-text-clear! bt)
      ;; Empty the text, keeping the allocation - Emacs's
      ;; `erase-buffer' (buffer.c:2472) with the store left sized.
      ;;--------------------------------------------------------------
      (let ((base  (buffer-text-base bt))
            ;; Read the allocation before emptying, since it is
            ;; derived from the length.
            (alloc (buffer-text-allocation bt))
            )
        (set!buffer-text-gpt bt base)
        (set!buffer-text-z bt base)
        (set!buffer-text-gap-size bt alloc)
        ))

    ))
