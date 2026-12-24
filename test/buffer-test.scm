(import
 (only (schemacs buffer) allocate-buffer)
 (only (schemacs editfns) insert delete-region narrow-to-region widen goto-char buffer-string)
 (only (schemacs simple) set-mark mark)
 ;; `make-overlay`'s ends "may be integers or markers" (`buffer.c:3650`),
 ;; and the wrong-buffer check is `marker.c`'s.
 (only (schemacs marker) make-marker set-marker marker-buffer marker-position)
 (only (schemacs eval) defvaralias)
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 
 (only (schemacs textprop) get-char-property get-text-property put-text-property)
 (only (schemacs frame)
       *current-frame* *echo-area-buffer* new-frame selected-window
       set-window-buffer! window-buffer)
 (schemacs buffer)
 )

;; Tests for the buffer list - `(schemacs buffer)', which mirrors
;; GNU Emacs's `buffer.c'.
;;
;; The library has no consumer in the editor yet, so these are the only
;; check it has; they are written the way the other suites are, and each
;; one states what Emacs does for the same call, because the point of the
;; library is that Elisp's buffer functions mean here what they mean there.

;;--------------------------------------------------------------------
;; Harness

(define (fresh-frame)
  ;; A frame with no buffer in its window yet, which is what a frame is
  ;; before `new-frame' is given one. `*buffer-list*' is bound empty for
  ;; every test: it is module state, so one test's buffers would otherwise
  ;; be the next test's.
  ;;--------------------------------------------------------------
  (new-frame (allocate-buffer) 24 80))

(define (with-buffers thunk)
  (let ((frame (fresh-frame)))
    (parameterize ((*current-frame* frame)
                   (*echo-area-buffer* #f)
                   (*buffer-list* '())
                   (*buffer-list-update-hook* '())
                   (*kill-buffer-query-functions* '())
                   (*current-buffer* #f))
      (thunk))))

(define (names) (map buffer-name (buffer-list)))

;;--------------------------------------------------------------------
;; Making buffers, and finding them by name

(test-begin "schemacs_editor_buffer")

;; `get-buffer-create' is the way to reach a buffer by name, and it answers
;; with the same buffer every time - which is what makes "*Completions*" a
;; thing two pieces of code can agree on.
(test-equal #t
  (with-buffers
   (lambda ()
     (let ((first (get-buffer-create "*scratch*")))
       (eq? first (get-buffer-create "*scratch*"))))))

(test-equal '(#f #t)
  (with-buffers
   (lambda ()
     (list (get-buffer "nope")
           (begin (get-buffer-create "yes") (bufferp (get-buffer "yes")))))))

;; `generate-new-buffer-name' appends `<N>', counting from 2 - GNU Emacs's
;; format, which the C in `buffer.c' gives as `name<2>'. It *skips* the
;; names that are taken rather than stopping at the first: with "taken",
;; "taken<2>" and "taken<3>" all existing, "taken" gives "taken<4>". And
;; the number goes on the name it was given, so "taken<2>" gives
;; "taken<2><2>".
(test-equal '("free" "taken<4>" "taken<2><2>" "taken<3><2>")
  (with-buffers
   (lambda ()
     (get-buffer-create "taken")
     (get-buffer-create "taken<2>")
     (get-buffer-create "taken<3>")
     (list (generate-new-buffer-name "free")
           (generate-new-buffer-name "taken")
           (generate-new-buffer-name "taken<2>")
           (generate-new-buffer-name "taken<3>")))))

;; A buffer just made is at the front of the list - Emacs's `buffer-list'
;; is in most-recently-used order, and making one is a use.
(test-equal '("new" "*scratch*")
  (with-buffers
   (lambda ()
     (get-buffer-create "*scratch*")
     (generate-new-buffer "new")
     (names))))

;; `rename-buffer' renames it in the list too, which is what makes the name
;; a buffer is found by afterwards.
(test-equal '(("renamed") #t #f)
  (with-buffers
   (lambda ()
     (let ((buffer (get-buffer-create "old")))
       (with-current-buffer buffer (rename-buffer "renamed"))
       (list (names) (eq? buffer (get-buffer "renamed")) (get-buffer "old"))))))

;; ... and with the UNIQUE argument it makes the name unique rather than
;; refusing it.
(test-equal "taken<2>"
  (with-buffers
   (lambda ()
     (get-buffer-create "taken")
     (with-current-buffer (get-buffer-create "other")
       (rename-buffer "taken" #t)))))

;; A name already in use is an error, as `rename-buffer' makes it one.
(test-equal #t
  (with-buffers
   (lambda ()
     (get-buffer-create "taken")
     (guard (ex (else #t))
       (with-current-buffer (get-buffer-create "other")
         (rename-buffer "taken"))
       #f))))

;;--------------------------------------------------------------------
;; The current buffer

;; `set-buffer' makes a buffer current without putting it in a window, and
;; `current-buffer' answers with it - while the frame's own notion (the
;; selected window's buffer) is untouched.
(test-equal '("other" "start" "other")
  (with-buffers
   (lambda ()
     (let* ((start (get-buffer-create "start"))
            (other (get-buffer-create "other")))
       (set-window-buffer! (selected-window) start)
       (set-buffer other)
       (list (buffer-name (current-buffer))
             ;; the window still shows what it showed: `set-buffer' does
             ;; not put a buffer in a window
             (buffer-name (window-buffer (selected-window)))
             ;; and `save-current-buffer' puts back the buffer that was
             ;; current when it was entered - `other', which `set-buffer'
             ;; set above - rather than the one it was given
             (begin (save-current-buffer (lambda () (set-buffer start)))
                    (buffer-name (current-buffer))))))))

;; `with-current-buffer' is a macro, as it is in Emacs, so the body reads
;; as if the buffer were simply current - and the buffer is restored
;; afterwards whatever the body does.
(test-equal '("inner" "outer" "outer")
  (with-buffers
   (lambda ()
     (let ((outer (get-buffer-create "outer"))
           (inner (get-buffer-create "inner")))
       (set-buffer outer)
       (list (with-current-buffer inner (buffer-name (current-buffer)))
             (buffer-name (current-buffer))
             (begin (guard (ex (else 'ignored))
                      (with-current-buffer inner (error "inside")))
                    (buffer-name (current-buffer))))))))

;;--------------------------------------------------------------------
;; The order of the list, and choosing another buffer

;; `bury-buffer' sends a buffer to the end, so `other-buffer' will not
;; choose it until there is nothing else.
(test-equal '(("a" "b") "a" "b")
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "b")))
       (get-buffer-create "a")
       (list (names)
             (begin (bury-buffer b) (buffer-name (car (buffer-list))))
             (buffer-name (other-buffer (get-buffer "a"))))))))

;; `other-buffer' answers with the most recently used buffer that is not
;; the one it was told to avoid.
(test-equal '("second" "first")
  (with-buffers
   (lambda ()
     (let ((first (get-buffer-create "first"))
           (second (get-buffer-create "second")))
       (list (buffer-name (other-buffer first))
             (buffer-name (other-buffer second)))))))

;; With no other buffer it makes `*scratch*' rather than answer with
;; nothing, so a window is never left showing a buffer that is not there.
(test-equal '("*scratch*" 2)
  (with-buffers
   (lambda ()
     (let ((only (get-buffer-create "only")))
       (list (buffer-name (other-buffer only))
             (length (buffer-list)))))))

;;--------------------------------------------------------------------
;; Killing

;; `kill-buffer' takes the buffer out of the list and answers with its
;; name, and the buffer stops being live though the object remains.
(test-equal '(("keep") "gone" #f #t)
  (with-buffers
   (lambda ()
     (let ((gone (get-buffer-create "gone")))
       (get-buffer-create "keep")
       (let ((name (%kill-buffer gone)))
         (list (names) name (buffer-live-p gone) (bufferp gone)))))))

;; A buffer shown in a window is not left there: the window is given
;; another buffer, as `replace-buffer-in-windows' does in Emacs.
(test-equal '("other")
  (with-buffers
   (lambda ()
     (let* ((doomed (get-buffer-create "doomed"))
            (window (selected-window)))
       (set-window-buffer! window doomed)
       (get-buffer-create "other")
       (%kill-buffer doomed)
       (list (buffer-name (window-buffer window)))))))

;; `kill-buffer-query-functions' can refuse the kill, and then nothing
;; happens at all - the buffer stays and the answer is false.
(test-equal '(#f #t ("kept") "kept")
  (with-buffers
   (lambda ()
     (let ((kept (get-buffer-create "kept")))
       (parameterize ((*kill-buffer-query-functions* (list (lambda () #f))))
         (let ((refused (%kill-buffer kept)))
           (list refused
                 (buffer-live-p kept)
                 (begin (*kill-buffer-query-functions* '())
                        (names))
                 (%kill-buffer kept))))))))

;;--------------------------------------------------------------------
;; The slots a buffer has besides its text

;; A buffer's own keymap is the one the lookup searches before the global
;; map, and it lives beside the buffer rather than in it - and goes when
;; the buffer is killed, because the table that holds it is weak.
(test-equal '(#f a-keymap #f 17)
  (with-buffers
   (lambda ()
     (let ((buffer (get-buffer-create "slots")))
       (let ((before (buffer-local-keymap buffer)))
         (set!buffer-local-keymap buffer 'a-keymap)
         (set-buffer-local-value! buffer 'a-variable 17)
         (let ((after (buffer-local-keymap buffer))
               (value (buffer-local-value buffer 'a-variable #f)))
           (%kill-buffer buffer)
           (list before after (buffer-local-keymap buffer) value)))))))

;;--------------------------------------------------------------------
;; Overlays - `buffer.c''s other half

;; `make-overlay' takes a range, and its two ends are *markers*: they
;; follow the text as it is edited, which is the difference between an
;; overlay and a text property.
(test-equal "an overlay spans the range it was made with"
  '(1 6)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (let ((o (make-overlay 1 6)))
           (list (overlay-start o) (overlay-end o))))))))

;; "BEG and END may be integers or markers" (`buffer.c:3650`), and the
;; absence of that coercion was a real failure: `occur--highlight-
;; occurrences` makes an overlay from the two markers of an
;; `occur-target`, and with markers reaching `min` a click on an Occur
;; line raised "Wrong type argument in position 1: #<marker>".
(test-equal "make-overlay takes markers"
  '(1 6)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (let ((m1 (make-marker))
               (m2 (make-marker)))
           (set-marker m1 1 b)
           (set-marker m2 6 b)
           (let ((o (make-overlay m1 m2)))
             (list (overlay-start o) (overlay-end o)))))))))

;; ...and a marker in *another* buffer is the C's "Marker points into
;; wrong buffer" (`buffer.c:3672`), not a silently wrong range.
(test-equal "make-overlay refuses a marker in another buffer"
  'signals
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt"))
           (other (get-buffer-create "other.txt")))
       (parameterize ((*current-buffer* b))
         (let ((m (make-marker)))
           (set-marker m 1 other)
           (guard (e (#t 'signals))
             (make-overlay m 2)
             'no-error)))))))

;; It follows the text: inserting at its *start*, with `front-advance'
;; nil, puts the new text inside it - the start stays and the end moves.
(test-equal "an overlay keeps text inserted at its start"
  '(1 9)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (let ((o (make-overlay 1 6)))
           (set-point b 1)
           (with-current-buffer b (insert "abc"))
           (list (overlay-start o) (overlay-end o))))))))

;; and `front-advance' says the opposite: the text inserted at the start
;; goes *before* it, so both ends move
(test-equal "an overlay with front-advance moves with text at its start"
  '(4 9)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (let ((o (make-overlay 1 6 #f #t)))   ; front-advance
           (set-point b 1)
           (with-current-buffer b (insert "abc"))
           (list (overlay-start o) (overlay-end o))))))))

;; and inserting at its end, with the default `rear-advance' nil, does
;; not extend it: the text goes *after* the overlay.
;;
;; **The 0 is clipped to 1**, as Emacs clips it (`make-overlay`:
;; "obeg = clip_to_bounds (BUF_BEG (b), XFIXNUM (beg), BUF_Z (b))").
;; Emacs 31.1 answers (1 5) for this buffer and these arguments; before
;; the clip was ported this tree kept the 0 - a departure, not a test.
(test-equal "an overlay does not swallow text inserted at its end"
  '(1 5)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (let ((o (make-overlay 0 5)))
           (set-point b 5)
           (with-current-buffer b (insert "XYZ"))
           (list (overlay-start o) (overlay-end o))))))))

(test-equal "overlay-put and overlay-get"
  '(bold (face bold))
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello"))
         (let ((o (make-overlay 0 3)))
           (overlay-put o 'face 'bold)
           (list (overlay-get o 'face) (overlay-properties o))))))))

;; `overlays-at' answers the overlays containing the character at POS -
;; and a zero-length overlay at POS is *not* one of them. The overlay is
;; 0..5 and is clipped to 1..5, so position 0 - which is before the
;; buffer's first position - contains nothing; Emacs 31.1 answers
;; `(0 1 0)' for this buffer and these arguments.
(test-equal "overlays-at, and an empty overlay is not at its own point"
  '(0 1 0)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (make-overlay 0 5)
         (make-overlay 8 8)
         (list (length (overlays-at 0))     ; before the first position
               (length (overlays-at 3))     ; the ranged one
               (length (overlays-at 8)))))))) ; the empty one is not

(test-equal "overlays-in answers the ones overlapping a region"
  '(1 0)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (make-overlay 0 5)
         (list (length (overlays-in 3 8))
               (length (overlays-in 6 9))))))))

;; The overlay is 1..5 after clipping, so the boundary before position 3
;; is its *start*, 1 - and when there is no boundary at all the answer
;; is `BEGV`, which is 1 here (`previous_overlay_change` starts `prev` at
;; `BEGV`, not at 0). Emacs 31.1 answers (5 1).
(test-equal "next- and previous-overlay-change"
  '(5 1)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (make-overlay 0 5)
         (list (next-overlay-change 2) (previous-overlay-change 3)))))))

;; `delete-overlay' detaches it: it is in no buffer and has no ends.
(test-equal "delete-overlay leaves nothing behind"
  '(#f 0)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (let ((o (make-overlay 0 5)))
           (delete-overlay o)
           (list (overlay-start o) (length (overlays-at 0)))))))))

;; `overlays-at' with SORTED answers them by *decreasing* priority, which
;; is what the docstring says and what the redisplay merges onto.
(test-equal "overlays-at sorts by decreasing priority"
  '(3 2 1)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (overlay-put (make-overlay 0 5) 'priority 1)
         (overlay-put (make-overlay 1 5) 'priority 3)
         (overlay-put (make-overlay 2 5) 'priority 2)
         (map (lambda (o) (overlay-get o 'priority))
              (overlays-at 3 #t)))))))

;; A deletion contracts an overlay into the deleted range, which is
;; `itree_delete_gap`: an end after POS moves back by the deleted length,
;; clipped at POS. The four answers are `emacs -Q --batch`'s on the same
;; buffer and text.
(test-equal "a deletion contracts an overlay, as itree_delete_gap says"
  '((3 6) (3 8) (1 1) (1 10))
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "abcdefghij"))
         (let ((o (make-overlay 3 8)))
           (delete-region 4 6)
           (let ((middle (list (overlay-start o) (overlay-end o))))
             (erase-buffer)
             (with-current-buffer b (insert "abcdefghij"))
             (move-overlay o 3 8)
             (delete-region 8 9)
             (let ((at-end (list (overlay-start o) (overlay-end o))))
               (erase-buffer)
               (with-current-buffer b (insert "abcdefghij"))
               (move-overlay o 3 8)
               (delete-region 1 11)
               (let ((all (list (overlay-start o) (overlay-end o))))
                 (erase-buffer)
                 (with-current-buffer b (insert "abcdefghij"))
                 (move-overlay o 1 11)
                 (delete-region 5 6)
                 (list middle at-end all
                       (list (overlay-start o) (overlay-end o))))))))))))

;; `evaporate` is the one property the tree itself does not know about:
;; `adjust_overlays_for_delete` deletes an empty overlay at the deletion
;; point afterwards. Emacs answers nil for all three of these.
(test-equal "an evaporating overlay dies when the deletion reaches it"
  '(#f #f #f)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "abcdefghij"))
         (let ((o (make-overlay 5 5)))
           (overlay-put o 'evaporate #t)
           (delete-region 4 6)
           (list (overlay-start o) (overlay-end o) (overlay-buffer o))))))))

;; ...and a *move* to an empty range does it too, which is the second
;; half of `move-overlay` (`buffer.c:3804`).
(test-equal "an evaporating overlay dies when moved to an empty range"
  '(#f #f)
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello"))
         (let ((o (make-overlay 1 3)))
           (overlay-put o 'evaporate #t)
           (move-overlay o 2 2)
           (list (overlay-start o) (overlay-buffer o))))))))

;; `get-char-property' reads the overlay *and* the text property, and the
;; overlay with the highest priority wins - which is the seam the
;; display's `face_at_buffer_position' reads.
(test-equal "get-char-property: the highest-priority overlay wins"
  'ov-face
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (overlay-put (make-overlay 1 6) 'face 'ov-face)
         (get-char-property 2 'face))))))

(test-equal "and the text property answers when no overlay has one"
  'text-face
  (with-buffers
   (lambda ()
     (let ((b (get-buffer-create "ov.txt")))
       (parameterize ((*current-buffer* b))
         (with-current-buffer b (insert "hello world"))
         (put-text-property 1 6 'face 'text-face)
         (overlay-put (make-overlay 1 6) 'priority 1)
         (get-char-property 2 'face))))))

(test-end "schemacs_editor_buffer")

;;--------------------------------------------------------------------
;; Variable aliases - `defvaralias' (`eval.c:631'), resolved by the two
;; buffer-slot accessors so that a buffer-local variable can be reached
;; through a second name (magit-mode's `magit-buffer-refname').

(test-begin "schemacs_editor_buffer_aliases")

(defvaralias 'alias-test-refname 'alias-test-revision)
(let ((buffer (get-buffer-create "*alias-test*")))
  (test-equal "an alias reads the base slot"
              'abc
              (begin (set-buffer-local-value! buffer 'alias-test-revision 'abc)
                     (buffer-local-value buffer 'alias-test-refname #f)))
  (test-equal "a write through the alias writes the base slot"
              'xyz
              (begin (set-buffer-local-value! buffer 'alias-test-refname 'xyz)
                     (buffer-local-value buffer 'alias-test-revision #f)))
  (test-equal "kill-local-variable through the alias clears the base"
              #f
              (with-current-buffer buffer
                (kill-local-variable 'alias-test-refname)
                (buffer-local-value buffer 'alias-test-revision #f))))

;; a loop is refused, as the C's `cyclic-variable-indirection' does
(test-assert "cyclic aliases are refused"
             (guard (e (#t #t))
               (defvaralias 'alias-test-a 'alias-test-b)
               (defvaralias 'alias-test-b 'alias-test-a)
               #f))

(test-end "schemacs_editor_buffer_aliases")

(test-begin "schemacs_editor_buffer_overlay_markers")

;; "POSITION may be a marker" - the C's `CHECK_FIXNUM_COERCE_MARKER' on
;; `overlays-at`, `overlays-in`, `next-overlay-change` and
;; `previous-overlay-change` (`buffer.c:3925', `:3979', `:4006',
;; `:4022'). Magit's graphical visibility indicator passes a section's
;; start *marker* to `overlays-at`, and the uncoerced `(+ pos 1)' there
;; raised "Wrong type argument in position 1: #<marker ...>" on a Gtk
;; frame.
(let ((b (allocate-buffer)))
  (with-current-buffer b
    (insert "abcdef")
    (let* ((o (make-overlay 2 4))
           (m (make-marker)))
      (set-marker m 3)
      (test-equal "overlays-at answers for a marker position"
        1 (length (overlays-at m)))
      (test-equal "overlays-in answers for marker positions"
        1 (length (overlays-in m m)))
      (test-equal "next-overlay-change accepts a marker"
        4 (next-overlay-change m))
      (test-equal "previous-overlay-change accepts a marker"
        2 (previous-overlay-change m)))))

(test-end "schemacs_editor_buffer_overlay_markers")


;; Indirect buffers - GNU Emacs's `make-indirect-buffer' (`buffer.c:807'):
;; the text, its marker chain and its interval tree are shared; point,
;; narrowing, overlays, buffer-locals and the name are each buffer's own.
;; Point moves with the text in the *other* buffer because both buffers'
;; PT/BEGV/ZV are markers in the shared chain, and the interval tree is
;; copied to every buffer on the text when its root changes.
(test-begin "schemacs_editor_buffer_indirect")
(with-buffers
 (lambda ()
   (let ((base (get-buffer-create "*ind-base*")))
     (with-current-buffer base (insert "abcdef") (goto-char 3))
     (let ((ind (make-indirect-buffer base "ind" #f)))
       (test-equal "an indirect buffer has its base and shares the text"
         (list #f #t #t #t)
         (list (buffer-base-buffer base)
               (eq? (buffer-base-buffer ind) base)
               (eq? (text-editor-text ind) (text-editor-text base))
               (string=? (buffer-name ind) "ind")))
       (test-equal "the indirect buffer starts at the base's point"
         3
         (buffer-pt ind))
       ;; An insert through the base moves the indirect buffer's point:
       ;; its PT is a marker in the same chain (`BUF_PT' reads it when it
       ;; is not current). Point 1 -> both at 2 after the insert.
       (with-current-buffer base (goto-char 1) (insert "Z"))
       (test-equal "an edit in the base moves the indirect buffer's point"
         (list "Zabcdef" 2 4)
         (list (with-current-buffer ind (buffer-string))
               (buffer-pt base)
               (buffer-pt ind)))
       ;; ... and an edit through the indirect buffer moves the base's.
       (with-current-buffer ind (goto-char 2) (insert "Q"))
       ;; The insertion is exactly at the base's point, and a marker
       ;; with insertion type nil stays before text inserted there - so
       ;; the base is still 2 (measured on Emacs 31.1).
       (test-equal "an edit in the indirect buffer leaves a base point at the same position"
         (list "ZQabcdef" 2 3)
         (list (with-current-buffer base (buffer-string))
               (buffer-pt base)
               (buffer-pt ind)))
       ;; Narrowing is per buffer (`BUF_BEGV'/`BUF_ZV' are fields; the
       ;; markers keep them right while the buffer is not current).
       (with-current-buffer ind (narrow-to-region 2 4))
       (test-equal "narrowing one buffer leaves the other whole"
         (list 2 4 1 9)
         (list (buffer-beg ind) (buffer-z ind)
               (buffer-beg base) (buffer-z base)))
       (with-current-buffer ind (widen))
       ;; The interval tree is shared: a property written through either
       ;; buffer is seen through the other.
       (with-current-buffer ind (put-text-property 2 4 'face 'bold))
       (test-equal "text properties are shared both ways"
         (list 'bold 'bold)
         (list (with-current-buffer base (get-text-property 2 'face))
               (with-current-buffer ind (get-text-property 2 'face))))
       (with-current-buffer base (put-text-property 4 6 'mouse-face 'highlight))
       (test-equal "a property made in the base is seen in the indirect"
         'highlight
         (with-current-buffer ind (get-text-property 4 'mouse-face)))
       ;; The undo list is the base's (`buffer.c:2381').
       (test-equal "the undo list is the base's"
         #t
         (eq? (text-editor-undo-list base)
              (text-editor-undo-list ind)))
       ;; **Killing unchains the markers** (`buffer.c:2135'): they stay
       ;; marker objects with their last position, but point nowhere.
       (let ((base-marker (make-marker))
             (an-ind-marker (make-marker)))
         (set-marker base-marker 2 base)
         (set-marker an-ind-marker 2 ind)
         ;; Killing the base kills its indirect buffers first
         ;; (`buffer.c:2019').
         (%kill-buffer base)
         (test-equal "killing the base kills the indirect buffer"
           (list #f #f)
           (list (buffer-live-p base) (buffer-live-p ind)))
         (test-equal "killing the base unchains the markers"
           (list #f #f)
           (list (marker-buffer base-marker) (marker-buffer an-ind-marker)))
         (test-equal "the indirect buffer has no base once dead"
           #f
           (buffer-base-buffer ind)))
       ;; And killing the indirect leaves the base.
       (let ((base2 (get-buffer-create "*ind-base-2*")))
         (let ((ind2 (make-indirect-buffer base2 "ind2" #f)))
           (%kill-buffer ind2)
           (test-equal "killing the indirect leaves the base live"
             (list #t #f)
             (list (buffer-live-p base2) (buffer-live-p ind2)))))))))
(test-end "schemacs_editor_buffer_indirect")


;; `INHIBIT-BUFFER-HOOKS` (`buffer.c:834`, the fourth argument, and
;; `:1992`'s guard): "the new buffer does not run the hooks
;; `kill-buffer-hook', `kill-buffer-query-functions', and
;; `buffer-list-update-hook'."
(test-begin "schemacs_editor_buffer_indirect_inhibit")
(with-buffers
 (lambda ()
   (let* ((base (get-buffer-create "*ind-inhibit-base*"))
          (list-hook-ran 0)
          (kill-hook-ran 0))
     (parameterize ((*buffer-list-update-hook*
                     (list (lambda () (set! list-hook-ran (+ list-hook-ran 1)))))
                    (*kill-buffer-hook*
                     (list (lambda () (set! kill-hook-ran (+ kill-hook-ran 1)))))
                    (*kill-buffer-query-functions* '()))
       (let ((quiet (make-indirect-buffer base "quiet" #f #t)))
         (test-equal "an inhibited indirect buffer does not run buffer-list-update-hook"
           (list #t 0)
           (list (eq? (buffer-base-buffer quiet) base) list-hook-ran))
         (%kill-buffer quiet)
         (test-equal "nor kill-buffer-hook"
           (list #f 0)
           (list (buffer-live-p quiet) kill-hook-ran)))
       (let ((loud (make-indirect-buffer base "loud" #f #f)))
         (test-equal "an ordinary indirect buffer does run buffer-list-update-hook"
           #t
           (> list-hook-ran 0))
         (%kill-buffer loud)
         (test-equal "and kill-buffer-hook"
           #t
           (> kill-hook-ran 0)))))))
(test-end "schemacs_editor_buffer_indirect_inhibit")


;; `clone_per_buffer_values` (`buffer.c:727'): cloning copies the
;; `local_flags` and every per-buffer object - the mark is rebuilt for
;; the clone, not shared, and the buffer-local variables are copied
;; rather than shared with the base.
(test-begin "schemacs_editor_buffer_indirect_clone")
(with-buffers
 (lambda ()
   (let ((base (get-buffer-create "*clone-base*")))
     (with-current-buffer base
       (insert "abcdef")
       (goto-char 1)
       (set-mark 4)
       (set!buffer-read-only base #t)
       (set-buffer-local-value! base 'my-var 10))
     (let ((ind (make-indirect-buffer base "clone-ind" #t)))
       (test-equal "a clone copies the mark, read-only flag and buffer-locals"
         '(4 #t 10)
         (with-current-buffer ind
           (list (mark #t) (buffer-read-only? ind)
                 (buffer-local-value ind 'my-var #f))))
       (with-current-buffer ind
         (set!buffer-read-only ind #f)
         (set-buffer-local-value! ind 'my-var 20))
       (test-equal "changing the clone leaves the base's read-only flag and locals alone"
         '(#t 10 #f 20)
         (list (buffer-read-only? base)
               (buffer-local-value base 'my-var #f)
               (buffer-read-only? ind)
               (buffer-local-value ind 'my-var #f)))
       ;; The clone's mark is its own marker: moving it does not move the
       ;; base's.
       (with-current-buffer ind (set-mark 2))
       (test-equal "the clone's mark is independent of the base's"
         '(4 2)
         (list (with-current-buffer base (mark #t))
               (with-current-buffer ind (mark #t))))))))
(test-end "schemacs_editor_buffer_indirect_clone")

;; Guile's `call/cc` re-enters `dynamic-wind` frames when a continuation
;; captured inside one is invoked from inside a nested one; `with-current-buffer`
;; has to still be current when it resumes.
(test-begin "schemacs_editor_buffer_with_current_buffer_escape")
(let ((outer (get-buffer-create "*wcb-outer*"))
      (inner (get-buffer-create "*wcb-inner*")))
  (with-current-buffer outer
    (let ((seen
           (call/cc
            (lambda (return)
              (with-current-buffer inner
                (return (list (eq? (current-buffer) inner)
                              (eq? (current-buffer) outer))))))))
      (test-equal "inside the nested with-current-buffer is the inner buffer"
        (list #t #f)
        seen)
      (test-equal "after the escape the outer with-current-buffer is current again"
        #t
        (eq? (current-buffer) outer)))))
(let ((named (get-buffer-create "*wcb-named*")))
  (with-current-buffer "*wcb-named*"
    (test-equal "a buffer name resolves to the buffer object"
      named (current-buffer))
    (let ((seen
           (call/cc
            (lambda (return)
              (with-current-buffer "*wcb-named*"
                (return (eq? (current-buffer) named)))))))
      (test-equal "and the escape keeps it current"
        #t seen)
      (test-equal "as the buffer object, not the name"
        named (current-buffer)))))
(test-end "schemacs_editor_buffer_with_current_buffer_escape")
