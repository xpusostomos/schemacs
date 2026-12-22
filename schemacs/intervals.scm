(define-library (schemacs intervals)
  ;; This library mirrors GNU Emacs's `intervals.c`: the interval tree
  ;; that holds text properties, and the operations on it.
  ;;
  ;; An *interval* is a run of characters that share a property list, and
  ;; the tree is a binary search tree of them ordered by position, each
  ;; node also counting the characters in its whole subtree
  ;; (`total-length'), so that the interval containing a position can be
  ;; found by descending once rather than by walking the runs. The tree is
  ;; *balanced by weight* - see `balance-an-interval' - which is not
  ;; red-black or AVL: the invariant is that no rotation can reduce the
  ;; difference between the sizes of a node's two subtrees, and the
  ;; rotations restore that. (So the tree can be deeper than a red-black
  ;; one; nothing observable depends on its shape.)
  ;;
  ;; Two things this library does not carry over from the C, both stated
  ;; where they matter:
  ;;
  ;;  * **Positions are Emacs's own.** A buffer's intervals are
  ;;    *one-based* - `create_root_interval' sets `new->position = BEG',
  ;;    which is 1 - and a string's are zero-based, because a string's
  ;;    interval positions *are* its character offsets. That is exactly
  ;;    what happens here: `create-root-interval' asks `object-beg-position'
  ;;    for the origin, and every position in `textprop.sld' is then a
  ;;    buffer position for a buffer and a string offset for a string.
  ;;    This library used to keep the buffer's origin at 0 as well,
  ;;    because the engine indexed characters from 0 - the engine counts
  ;;    from 1 now, so the departure is gone.
  ;;  * **The sticky bits are not cached.** `set_interval_plist' in the C
  ;;    copies four flags out of the plist onto the struct
  ;;    (`front_sticky', `rear_sticky', `write_protect', `visible') so
  ;;    that the checks in `intervals.h' are a field read rather than a
  ;;    list walk. The flags are always derivable from the plist, and a
  ;;    stale cache is a real bug class in the C (which is why those
  ;;    macros are documented as unreliable); here they are read from the
  ;;    plist each time.
  ;;
  ;; Not ported, with what each would need: `graft_intervals_into_buffer'
  ;; (inserting a string that *carries* properties into a buffer; the
  ;; properties must be on the inserted text already, so nothing here
  ;; needs it yet), `copy_intervals' and `copy_intervals_to_string' (the
  ;; same, for `buffer-substring'), the multibyte conversion
  ;; (`set_intervals_multibyte_1'), and the GC traversal
  ;; (`traverse_intervals', `reproduce_interval' and the rest), a real GC
  ;; having no use for them.
  ;;
  ;; The Lisp-level API over this tree is `(schemacs textprop)',
  ;; which mirrors `textprop.c', exactly as in Emacs.
  ;;
  ;; See FACES-PLAN.txt for the plan this library is the first step of.

  (import
    (scheme base)
    (scheme char)
    ;; `symbol-property' is Guile's name for the symbol properties that
    ;; `get' and `put' below are Emacs's names for, and
    ;; `make-object-property' is the weak side table a *string* keeps its
    ;; tree in - see "The string's tree" below.
    ;; `make-object-property' is still the right tool where the
    ;; *owner* is a string (`string-intervals-property' below) and the
    ;; weakness is the point; it is not used for symbol properties.
    (only (guile) hash-ref hash-set! make-hash-table make-object-property)
    ;; The weak reference a *string* owner is held by - see
    ;; `set-interval-object!'.
    (only (ice-9 weak-vector) list->weak-vector weak-vector-ref weak-vector?)
    ;; The buffer's own field accessors - `BEG', `Z' (`buffer.h:992') and
    ;; the text-properties slot - are `buffer.c''s and are read straight
    ;; from that library, not through `(schemacs editor engine)', which
    ;; only re-exported them. That import was the last edge from this
    ;; library *up* into the engine facade, and it is what stood between
    ;; `(schemacs fns)' and the engine: `fns' imports this library,
    ;; so a facade import here would have made `engine -> fns' a cycle the
    ;; day `%count-lines' moved down to `fns' (it is `xdisp.c''s, and
    ;; `fns.c''s `line-number-at-pos' is its only real user).
    (only (schemacs buffer)
          buffer-beg buffer-z text-editor-text
          ;; `overlay-get`'s `char-property-alias-alist` arm is a seam
          ;; into this library; see the install below.
          *overlay-property-alias-function*)
    ;; `make-buffer-string` below slices the text out of the store with
    ;; `buffer-text-substring` - `buffer-text` is a leaf, so this is a
    ;; downward edge like the two above.
    (only (schemacs buffer-text) buffer-text-substring
          buffer-text-length
          buffer-text-intervals set!buffer-text-intervals)
    ;; `get' and `put' are `fns.c''s and live in their own leaf so that
    ;; `custom' can sit below this library - see that library's header.
    ;; Re-exported here for the importers that have always come through
    ;; this one.
    (only (schemacs symbol-props) get put)
    ;; ... and the two seams are read straight from their own libraries,
    ;; which is where they are declared - `intervals.c` is below `insdel.c`
    ;; in Emacs's build order, so this is the direction the calls really
    ;; go, and there is no reason to route them through the engine.
    (only (schemacs insdel)
          *graft-intervals-function* *text-property-offset-function*))

  (export
   ;; the node
   <interval>
   make<interval>
   interval-type?
   interval-total-length
   interval-position
   interval-left
   interval-right
   interval-up
   interval-plist
   set!interval-total-length
   set!interval-position
   set!interval-left
   set!interval-right
   set!interval-up
   set!interval-plist
   ;; the measured fields, as `intervals.h' spells them
   interval-length
   interval-last-pos
   object-beg-position  object-end-position  object-last-position
   interval-left-total-length
   interval-right-total-length
   set-interval-object!
   interval-object
   ;; shape tests
   interval-right-child?
   interval-left-child?
   interval-parent?
   interval-left-child-of?
   interval-right-child-of?
   interval-root?
   interval-leaf?
   interval-only?
   interval-both-kids?
   interval-default?
   ;; the tree
   find-interval
   next-interval
   previous-interval
   update-interval
   split-interval-right
   split-interval-left
   merge-interval-right
   merge-interval-left
   delete-interval
   copy-properties
   merge-properties
   copy-interval-parent
   balance-an-interval
   balance-possible-root-interval
   balance-intervals
   intervals-equal?
   compare-string-intervals
   reproduce-interval
   reproduce-tree
   reproduce-tree-object
   copy-intervals
   copy-intervals-with-tail
   copy-concatenated-intervals
   make-buffer-string
   copy-intervals-to-string
   graft-intervals-into-buffer
   install-intervals-set-text-properties!
   merge-properties-sticky
   create-root-interval
   ;; the buffer's tree
   buffer-intervals
   set!buffer-intervals
   object-intervals
   object-length
   set-object-intervals
   ;; the string's tree
   string-intervals
   set!string-intervals
   offset-intervals
   adjust-intervals-for-insertion
   adjust-intervals-for-deletion
   interval-deletion-adjustment
   ;; properties, as this file has them (`textprop.c' has the rest)
   textget
   ;; `get' and `put' are `fns.c''s, and they are here for now because
   ;; `textget' was their only caller in the ported code - see the note
   ;; on them below. `files.sld''s `abbreviate-file-name' is the second:
   ;; its cache records the home directory as a property of the symbol
   ;; `abbreviated-home-dir', as Emacs's does.
   get
   put
   plist-member
   lookup-char-property
   interval-plist-get
   *text-property-default-nonsticky*
   *text-property-default-nonsticky-value-function*
   *char-property-alias-alist*
   *char-property-alias-alist-function*
   *default-text-properties*
   )

  (begin

    ;;----------------------------------------------------------------
    ;; The node

    (define-record-type <interval>
      ;; GNU Emacs's `struct interval' - see `intervals.h'. The fields
      ;; `write_protect', `visible', `front_sticky' and `rear_sticky' are
      ;; not here; they are plist reads, as the header explains.
      ;;--------------------------------------------------------------
      (make<interval> total-length position left right up plist)
      interval-type?
      (total-length interval-total-length set!interval-total-length)
      ;; ^ TOTAL_LENGTH (i): the characters this interval describes plus
      ;; every character in its two subtrees.
      (position     interval-position     set!interval-position)
      ;; ^ The 0-based index of this interval's first character. It is a
      ;; *cache*, and the C is emphatic about when it is valid: it is set
      ;; for the interval `find_interval', `next_interval',
      ;; `previous_interval' and `update_interval' settle on, and is not
      ;; to be relied on for the nodes they passed through on the way.
      (left         interval-left         set!interval-left)
      (right        interval-right        set!interval-right)
      (up           interval-up           set!interval-up)
      ;; ^ The interval holding this one, or - for the root - the object
      ;; the tree belongs to (here a `<text-editor>' from
      ;; `(schemacs editor engine)'), or #f for a tree with no object.
      ;; Emacs has one field and a bit saying which of the two it holds
      ;; (`up.interval' and `up_obj'); the bit is `interval?', tested
      ;; with `interval-parent?' and `interval-object' below.
      (plist        interval-plist        set!interval-plist)
      ;; ^ The property list for this run of characters.
      )

    (define (make-interval)
      ;; GNU Emacs's `make_interval' in `alloc.c': a node with everything
      ;; zeroed and no properties. The callers below fill it in.
      ;;--------------------------------------------------------------
      (make<interval> 0 0 #f #f #f '()))

    (define (interval-length i)
      ;; LENGTH (i): the characters I describes itself, which is its
      ;; whole subtree less its two children's.
      ;;--------------------------------------------------------------
      (- (interval-total-length i)
         (interval-right-total-length i)
         (interval-left-total-length i)))

    (define (interval-left-total-length i)
      ;; LEFT_TOTAL_LENGTH (i), which is 0 for a missing left child.
      ;;--------------------------------------------------------------
      (let ((left (interval-left i))) (if left (interval-total-length left) 0)))

    (define (interval-right-total-length i)
      ;; RIGHT_TOTAL_LENGTH (i).
      ;;--------------------------------------------------------------
      (let ((right (interval-right i))) (if right (interval-total-length right) 0)))

    (define (interval-last-pos i)
      ;; INTERVAL_LAST_POS (i): the position just past I's last
      ;; character. Needs I's position cache to be valid.
      ;;--------------------------------------------------------------
      (+ (interval-position i) (interval-length i)))

    (define (interval-right-child? i) (and (interval-right i) #t))
    (define (interval-left-child? i) (and (interval-left i) #t))

    (define (interval-parent? i)
      ;; INTERVAL_HAS_PARENT: `up' holds another interval.
      ;;--------------------------------------------------------------
      (and i (interval-type? (interval-up i)) #t))

    (define (interval-object i)
      ;; The object a root interval belongs to, or #f. Emacs's
      ;; INTERVAL_HAS_OBJECT / GET_INTERVAL_OBJECT pair.
      ;;
      ;; A *string* owner is reached through a weak vector, which is where
      ;; `set-interval-object!' puts it; this is where the two spellings
      ;; meet.
      ;;--------------------------------------------------------------
      (let ((up (and i (interval-up i))))
        (cond ((not up) #f)
              ((weak-vector? up) (weak-vector-ref up 0))
              ((interval-type? up) #f)
              (else up))))

    (define (set-interval-object! i object)
      ;; GNU Emacs's `set_interval_object'.
      ;;
      ;; A string is held *weakly*. The tree of a propertized string is the
      ;; value of a weak table keyed by that string - see "The string's
      ;; tree" below - and a value that reached its own key would root the
      ;; key and so keep both alive for ever. A buffer is held as itself: a
      ;; buffer is not a table key, and the engine already owns it.
      ;;--------------------------------------------------------------
      (set!interval-up i (if (string? object)
                             (list->weak-vector (list object))
                             object)))

    (define (object-length object)
      ;; How many characters OBJECT holds. Emacs has two macros for this
      ;; and picks between them the same way: `(BUF_Z (b) - BUF_BEG (b))'
      ;; for a buffer and `SCHARS' for a string.
      ;;
      ;; **`BUF_Z' and `BUF_BEG' are the *text's*, not the restriction's.**
      ;; `buffer-z' answers `ZV' since the narrowing work, and reading it
      ;; here made a tree created while the buffer was narrowed cover
      ;; only the narrowed text - an interval of 47 characters for a
      ;; 119-character buffer - after which every `split-interval-right'
      ;; past its end made a negative-length interval and the tree
      ;; corrupted. `buffer_text' owns the whole-text length.
      ;;--------------------------------------------------------------
      (if (string? object)
          (string-length object)
          (buffer-text-length (text-editor-text object))))

    (define (object-beg-position object)
      ;; The first position of OBJECT: a buffer's `BEGV', which is 1, and
      ;; a string's 0. Emacs spells this inline - `create_root_interval'
      ;; sets `new->position = BEG' - rather than as a function.
      ;;--------------------------------------------------------------
      (if (string? object) 0 1))

    (define (object-end-position object)
      ;; One past the last character of OBJECT: a buffer's `ZV', which is
      ;; `point-max', and a string's length. Emacs spells this inline too.
      ;;--------------------------------------------------------------
      (if (string? object)
          (string-length object)
          (buffer-z object)))

    (define (object-last-position object)
      ;; The position of OBJECT's last character, or its first position
      ;; when it holds none - `(max BEG (ZV - 1))', which is how the C
      ;; writes it in `next_single_property_change' and its mirror.
      ;;--------------------------------------------------------------
      (max (object-beg-position object)
           (- (object-end-position object) 1)))

    (define (object-intervals object)
      ;; GNU Emacs's `buffer_intervals' read of a *string* - the read half
      ;; of `set-object-intervals'. See "The string's tree" below.
      ;;--------------------------------------------------------------
      (if (string? object)
          (string-intervals object)
          (buffer-intervals object)))

    (define (set-object-intervals object tree)
      ;; GNU Emacs's `set_buffer_intervals' and `set_string_intervals',
      ;; chosen by what OBJECT is. The C makes the same choice inline -
      ;; `balance_possible_root_interval' (intervals.c:435) and
      ;; `delete_interval' - wherever a rotation has to put the new root
      ;; back where the old one came from.
      ;;--------------------------------------------------------------
      (if (string? object)
          (set!string-intervals object tree)
          (set!buffer-intervals object tree)))

    (define (interval-left-child-of? i)
      (let ((parent (and i (interval-up i))))
        (and (interval-type? parent) (eq? (interval-left parent) i) #t)))

    (define (interval-right-child-of? i)
      (let ((parent (and i (interval-up i))))
        (and (interval-type? parent) (eq? (interval-right parent) i) #t)))

    (define (interval-root? i)
      ;; ROOT_INTERVAL_P: no parent *interval* - an object or nothing is
      ;; not a parent.
      ;;--------------------------------------------------------------
      (not (interval-parent? i)))

    (define (interval-leaf? i)
      (and (not (interval-left i)) (not (interval-right i)) #t))

    (define (interval-only? i)
      (and (interval-root? i) (interval-leaf? i) #t))

    (define (interval-both-kids? i)
      (and (interval-left i) (interval-right i) #t))

    (define (interval-default? i)
      ;; DEFAULT_INTERVAL_P: no interval at all, or one with no
      ;; properties.
      ;;--------------------------------------------------------------
      (or (not i) (null? (interval-plist i))))

    (define (copy-interval-parent target source)
      ;; `copy_interval_parent': TARGET takes SOURCE's parent linkage.
      ;;--------------------------------------------------------------
      (set!interval-up target (interval-up source))
      target)

    (define (merge-properties source target)
      ;; GNU Emacs's `merge_properties' (intervals.c:132): "Merge
      ;; properties of both intervals. SOURCE is the interval we are
      ;; copying from, TARGET the interval we are copying to." A property
      ;; SOURCE has that TARGET does not is added to TARGET; one both have
      ;; keeps TARGET's value.
      ;;
      ;; This is the *inheriting* half of `graft_intervals_into_buffer':
      ;; `copy_properties' replaces TARGET's list, where this adds to it.
      ;;--------------------------------------------------------------
      (if (and (interval-default? source) (interval-default? target))
          target
          (let loop ((o (interval-plist source)))
            (if (not (pair? o))
                target
                (let ((sym (car o))
                      (rest (cdr o)))
                  (if (pair? rest)
                      (begin
                        (if (not (plist-member (interval-plist target) sym))
                            (set!interval-plist
                             target
                             (cons sym (cons (car rest)
                                             (interval-plist target)))))
                        (loop (cdr rest)))))))))

    (define (copy-properties source target)
      ;; GNU Emacs's `copy_properties': TARGET's properties become
      ;; SOURCE's, copied so that later changes to one do not show in the
      ;; other.
      ;;--------------------------------------------------------------
      (if (and (interval-default? source) (interval-default? target))
          target
          (set!interval-plist target (list-copy (interval-plist source))))
      target)

    ;;----------------------------------------------------------------
    ;; Properties, which `intervals.c' keeps here
    ;;
    ;; `textget' and its helper are `intervals.c''s in Emacs (line 1706)
    ;; even though they are about properties rather than about the tree,
    ;; which is why they are here too: `merge_properties_sticky' below
    ;; needs them, and there is no ordering in which `textprop.c' could
    ;; supply them.

    (define *default-text-properties*
      ;; GNU Emacs's `default-text-properties': property values seen for
      ;; every character that has no value of its own.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    (define *char-property-alias-alist*
      ;; GNU Emacs's `char-property-alias-alist': a property that stands
      ;; for others when it is absent. This is its *global* value; the
      ;; list is buffer-local in Emacs (`font-lock-default-function`
      ;; makes `font-lock-face` an alias of `face` in a buffer where the
      ;; mode is on) and a buffer's value is what the reader below
      ;; answers.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    (define *char-property-alias-alist-function*
      ;; The *effective* alias list for a property lookup: the current
      ;; buffer's own value in Emacs, because `lookup_char_property`
      ;; (`intervals.c:1733`) reads `Vchar_property_alias_alist`, which
      ;; is a buffer-local variable read in `current_buffer`'s context.
      ;;
      ;; **This library cannot read a buffer's slots** - it is *below*
      ;; `(schemacs buffer)` and imports it for the text - so the
      ;; reader arrives through this seam, as `*tab-width*` does.
      ;; `(schemacs textprop)` installs the real one at load; the
      ;; default answers the global value, which is Emacs's value in a
      ;; buffer with no local binding.
      ;;--------------------------------------------------------------
      (make-parameter (lambda () (*char-property-alias-alist*))))


    ;; `overlay-get` is `buffer.scm`'s and its `lookup_char_property`
    ;; arm consults this same alist (the C's `Foverlay_get` passes
    ;; TEXTPROP false). The seam is above this definition because the
    ;; reader is.
    (*overlay-property-alias-function*
     (lambda () ((*char-property-alias-alist-function*))))

    (define (plist-member plist prop)
      ;; GNU Emacs's `plist-member' in `fns.c': the tail of PLIST that
      ;; starts at PROP, or #f. `interval-plist-get' cannot answer this,
      ;; because a property that is present with the value #f would look
      ;; absent - and `merge_properties_sticky' needs to know the
      ;; difference, which is exactly the difference between "the left
      ;; side has this property with a nil value" and "the left side does
      ;; not have it".
      ;;--------------------------------------------------------------
      (let loop ((tail plist))
        (cond ((not (pair? tail)) #f)
              ((not (pair? (cdr tail))) #f)
              ((eq? (car tail) prop) tail)
              (else (loop (cddr tail))))))

    (define (%plist-pair sym plist)
      ;; SYM's `(SYM VAL)' pair in PLIST, or #f - the walk GNU Emacs's
      ;; `merge_properties_sticky' makes over it:
      ;;
      ;;     for (tail = pleft; CONSP (tail); tail = Fcdr (XCDR (tail)))
      ;;       if (EQ (sym, XCAR (tail))) ...
      ;;
      ;; **`assq' is the wrong function for this and the port used it**:
      ;; a property list is `(SYM VAL SYM VAL ...)`, not an association
      ;; list, so `assq' walks its *symbols* as if they were pairs and
      ;; raises "expecting association list" the first time a property is
      ;; merged beside an existing one. Every caller here wants presence
      ;; and value, so the pair is built.
      ;;--------------------------------------------------------------
      (let loop ((tail plist))
        (cond ((or (null? tail) (null? (cdr tail))) #f)
              ((eq? (car tail) sym) (list (car tail) (cadr tail)))
              (else (loop (cddr tail))))))

    (define (interval-plist-get plist prop)
      ;; `plist_get': the value of PROP in PLIST, or #f.
      ;;--------------------------------------------------------------
      (let loop ((tail plist))
        (cond ((null? tail) #f)
              ((null? (cdr tail)) #f)
              ((eq? (car tail) prop) (cadr tail))
              (else (loop (cddr tail))))))

    (define (lookup-char-property plist prop textprop?)
      ;; GNU Emacs's `lookup_char_property': PROP's value, or - when PROP
      ;; is absent - the value the plist's `category' symbol carries for
      ;; it, then an alias, then the default value.
      ;;
      ;; The `category' rule is what lets a whole class of text share
      ;; properties by naming a symbol once.
      ;;--------------------------------------------------------------
      (let loop ((tail plist) (fallback #f))
        (cond
         ((or (null? tail) (null? (cdr tail)))
          (cond
           (fallback fallback)
           (else
            (let ((alias (assq prop ((*char-property-alias-alist-function*)))))
              ;; no alias entry means an empty list of alternatives,
              ;; not a #f to take the cdr of
              (let aliases ((rest (if alias (cdr alias) '())) (found #f))
                (cond
                 (found found)
                 ((null? rest)
                  (if (and textprop? (pair? (*default-text-properties*)))
                      (interval-plist-get (*default-text-properties*) prop)
                      #f))
                 (else (aliases (cdr rest)
                                (interval-plist-get plist (car rest))))))))))
         ((eq? (car tail) prop) (cadr tail))
         (else
          (loop (cddr tail)
                (let ((sym (cadr tail)))
                  (if (and (eq? (car tail) 'category) (symbol? sym))
                      (let ((v (get sym prop))) (or v fallback))
                      fallback)))))))

    (define (textget plist prop)
      ;; GNU Emacs's `textget'.
      ;;--------------------------------------------------------------
      (lookup-char-property plist prop #t))

    ;;----------------------------------------------------------------
    ;; Balancing
    ;;
    ;; By weight, not by height: Emacs makes no promise about the depth of
    ;; the tree, only that no rotation would bring the two subtrees'
    ;; sizes closer together.

    (define (rotate-right A)
      ;; GNU Emacs's `rotate_right'. B is A's left child; B becomes the
      ;; parent and A B's right child, and B's right child c becomes A's
      ;; left child:
      ;;
      ;;       A            B
      ;;      / \          / \
      ;;     B   ->       c   A
      ;;    / \              / \
      ;;   c                ...
      ;;--------------------------------------------------------------
      (let* ((B (interval-left A))
             (c (interval-right B))
             (old-total (interval-total-length A)))
        ;; Deal with any parent of A: make it point to B.
        (unless (interval-root? A)
          (if (interval-left-child-of? A)
              (set!interval-left (interval-up A) B)
              (set!interval-right (interval-up A) B)))
        (copy-interval-parent B A)
        ;; Make B the parent of A.
        (set!interval-right B A)
        (set!interval-up A B)
        ;; Make A point to c.
        (set!interval-left A c)
        (when c (set!interval-up c A))
        ;; A's total length is decreased by the length of B and its left
        ;; child - which is C, the child saved before the reassignment
        ;; below. Reading B's right child *here* would read A, which has
        ;; just become it, and the arithmetic would then never settle.
        (set!interval-total-length
         A (- (interval-total-length A)
              (- (interval-total-length B)
                 (if c (interval-total-length c) 0))))
        ;; B must have the same total length A had.
        (set!interval-total-length B old-total)
        B))

    (define (rotate-left A)
      ;; GNU Emacs's `rotate_left', the mirror of `rotate-right'.
      ;;--------------------------------------------------------------
      (let* ((B (interval-right A))
             (c (interval-left B))
             (old-total (interval-total-length A)))
        (unless (interval-root? A)
          (if (interval-left-child-of? A)
              (set!interval-left (interval-up A) B)
              (set!interval-right (interval-up A) B)))
        (copy-interval-parent B A)
        (set!interval-left B A)
        (set!interval-up A B)
        (set!interval-right A c)
        (when c (set!interval-up c A))
        ;; C is B's *old* left child, saved above - see the same note in
        ;; `rotate-right'.
        (set!interval-total-length
         A (- (interval-total-length A)
              (- (interval-total-length B)
                 (if c (interval-total-length c) 0))))
        (set!interval-total-length B old-total)
        B))

    (define (balance-an-interval i)
      ;; GNU Emacs's `balance_an_interval': rotate I while a rotation
      ;; would make its two subtrees' sizes more nearly equal. The test is
      ;; "would the difference after the rotation be smaller than the
      ;; difference now", which is why this is not a height rule.
      ;;--------------------------------------------------------------
      (let ((old-diff (- (interval-left-total-length i)
                         (interval-right-total-length i))))
        (cond
         ((> old-diff 0)
          ;; Since the left child is longer, there must be one.
          (let* ((left (interval-left i))
                 (new-diff (- (+ (- (interval-total-length i)
                                    (interval-total-length left))
                                 (interval-right-total-length left))
                              (interval-left-total-length left))))
            (if (>= (abs new-diff) old-diff)
                i
                (let ((rotated (rotate-right i)))
                  (balance-an-interval (interval-right rotated))
                  (balance-an-interval rotated)))))
         ((< old-diff 0)
          (let* ((right (interval-right i))
                 (new-diff (- (+ (- (interval-total-length i)
                                    (interval-total-length right))
                                 (interval-left-total-length right))
                              (interval-right-total-length right))))
            (if (>= (abs new-diff) (- old-diff))
                i
                (let ((rotated (rotate-left i)))
                  (balance-an-interval (interval-left rotated))
                  (balance-an-interval rotated)))))
         (else i))))

    (define (balance-possible-root-interval interval)
      ;; GNU Emacs's `balance_possible_root_interval': balance INTERVAL,
      ;; and put the result back in whatever holds it when that is an
      ;; object rather than another interval - a rotation changes which
      ;; node is the root.
      ;;--------------------------------------------------------------
      (cond
       ((interval-object interval)
        ;; The root already belongs to its object, and `interval-object`
        ;; reads that from the weak vector in `up`. When balancing leaves
        ;; the root in place, re-storing the owner and the tree pointer
        ;; only allocated (a new weak vector per `find-interval`, ~256
        ;; bytes a call - `equal-including-properties` and every property
        ;; lookup pay it). Only a rotation that changed the root needs it.
        (let* ((owner (interval-object interval))
               (balanced (balance-an-interval interval)))
          (if (eq? balanced interval)
              balanced
              (begin
                (set-interval-object! balanced owner)
                ;; The rotation may have made a different node the root,
                ;; so the object has to be told which one it is now - the
                ;; C's `set_buffer_intervals (XBUFFER (parent), interval)`.
                ;; Without this the buffer goes on pointing at the old
                ;; root, and every later lookup starts from the wrong node.
                (set-object-intervals owner balanced)
                balanced))))
       ((not (interval-parent? interval)) interval)
       (else (balance-an-interval interval))))

    (define (balance-intervals-internal tree)
      ;; GNU Emacs's `balance_intervals_internal': balance within each
      ;; side, then balance the node.
      ;;--------------------------------------------------------------
      (when (interval-left tree)
        (balance-intervals-internal (interval-left tree)))
      (when (interval-right tree)
        (balance-intervals-internal (interval-right tree)))
      (balance-an-interval tree))

    (define (balance-intervals tree)
      ;; GNU Emacs's `balance_intervals'.
      ;;--------------------------------------------------------------
      (if tree (balance-intervals-internal tree) #f))

    ;;----------------------------------------------------------------
    ;; Splitting

    (define (split-interval-right interval offset)
      ;; GNU Emacs's `split_interval_right': INTERVAL keeps its first
      ;; OFFSET characters and a new interval takes the rest, which is
      ;; returned. The new interval has no properties: the caller decides
      ;; what they should be (`copy_properties' is the usual answer).
      ;;--------------------------------------------------------------
      (let* ((new (make-interval))
             (position (interval-position interval))
             (new-length (- (interval-length interval) offset)))
        (set!interval-position new (+ position offset))
        (set!interval-up new interval)
        (if (not (interval-right interval))
            (begin
              (set!interval-right interval new)
              (set!interval-total-length new new-length))
            ;; Insert the new node between INTERVAL and its right child.
            (begin
              (set!interval-right new (interval-right interval))
              (set!interval-up (interval-right interval) new)
              (set!interval-right interval new)
              (set!interval-total-length
               new (+ new-length (interval-total-length (interval-right new))))
              (balance-an-interval new)))
        (balance-possible-root-interval interval)
        new))

    (define (split-interval-left interval offset)
      ;; GNU Emacs's `split_interval_left': a new interval takes
      ;; INTERVAL's first OFFSET characters and is returned; INTERVAL
      ;; keeps the rest.
      ;;--------------------------------------------------------------
      (let* ((new (make-interval))
             (new-length offset))
        (set!interval-position new (interval-position interval))
        (set!interval-position interval (+ (interval-position interval) offset))
        (set!interval-up new interval)
        (if (not (interval-left interval))
            (begin
              (set!interval-left interval new)
              (set!interval-total-length new new-length))
            (begin
              (set!interval-left new (interval-left interval))
              (set!interval-up (interval-left new) new)
              (set!interval-left interval new)
              (set!interval-total-length
               new (+ new-length (interval-total-length (interval-left new))))
              (balance-an-interval new)))
        (balance-possible-root-interval interval)
        new))

    ;;----------------------------------------------------------------
    ;; Finding

    (define (interval-start-pos source)
      ;; GNU Emacs's `interval_start_pos': where positions begin in the
      ;; object the tree belongs to - `BEG', which is 1, for a buffer and
      ;; 0 for a string, and 0 for a tree with no object at all. This is
      ;; what `find_interval' subtracts on its way in, and it is a
      ;; property of the *object*, never of the root's cached position
      ;; field (which a tree copied out of a string may not have had
      ;; corrected yet).
      ;;--------------------------------------------------------------
      (let ((object (and source (interval-object source))))
        (if object (object-beg-position object) 0)))

    (define (%find-interval-loop tree relative position)
      ;; The descent of `find-interval', as a top-level procedure so the
      ;; per-search recursion allocates no closure (a named `let` here
      ;; was 80 bytes on every property lookup, and interval lookups run
      ;; per character through the redisplay).
      ;;--------------------------------------------------------------
      (cond
       ((< relative (interval-left-total-length tree))
        (%find-interval-loop (interval-left tree) relative position))
       ((and (interval-right tree)
             (>= relative
                 (- (interval-total-length tree)
                    (interval-right-total-length tree))))
        (%find-interval-loop
         (interval-right tree)
         (- relative
            (- (interval-total-length tree)
               (interval-right-total-length tree)))
         position))
       (else
        ;; Settled. `(- position relative)' is the absolute position of
        ;; the left edge of the subtree we are standing on, since RELATIVE
        ;; was reduced by exactly the amount each step to the right moved
        ;; that edge; adding the left subtree's size gives this interval's
        ;; own first character.
        (set!interval-position
         tree (+ (- position relative) (interval-left-total-length tree)))
        tree)))

    (define (find-interval tree position)
      ;; GNU Emacs's `find_interval': the interval containing POSITION.
      ;; A position at the end of the tree gives the interval holding the
      ;; last character.
      ;;
      ;; RELATIVE-POSITION is the distance from the left edge of the
      ;; subtree being looked at down to POSITION, and it is *reduced* on
      ;; the way down when the search goes right - which is what makes
      ;; this a single descent rather than a walk of the runs.
      ;;--------------------------------------------------------------
      (if (not tree)
          #f
          ;; The C keeps POSITION as it was given and carries the
          ;; distance from the object's first position separately -
          ;; `relative_position = position; ... relative_position -=
          ;; BUF_BEG'. Rebinding *position* to that distance, as this
          ;; did, was harmless while the origin was 0 and is not now:
          ;; the position the interval is given below has to be an
          ;; absolute one.
          ;; `interval-start-pos' must be read before balancing: a
          ;; rotation can move the object to the new root, leaving TREE
          ;; (the old root) with an interval as its `up', and Guile does
          ;; not promise which operand of a call is evaluated first.
          (let ((relative (- position (interval-start-pos tree))))
            (%find-interval-loop (balance-possible-root-interval tree)
                                 relative position))))

    (define (%next-interval-leftmost i position)
      (if (interval-left i)
          (%next-interval-leftmost (interval-left i) position)
          (begin (set!interval-position i position) i)))

    (define (%next-interval-parent i position)
      (cond
       ((not (interval-parent? i)) #f)
       ((interval-left-child-of? i)
        (let ((parent (interval-up i)))
          (set!interval-position parent position)
          parent))
       (else (%next-interval-parent (interval-up i) position))))

    (define (next-interval interval)
      ;; GNU Emacs's `next_interval': the interval after INTERVAL, with
      ;; its position cache set.
      ;;--------------------------------------------------------------
      (if (not interval)
          #f
          (let ((next-position (+ (interval-position interval)
                                  (interval-length interval))))
            (let ((i interval))
              (if (interval-right i)
                  (%next-interval-leftmost (interval-right i) next-position)
                  (%next-interval-parent i next-position))))))

    (define (previous-interval interval)
      ;; GNU Emacs's `previous_interval'.
      ;;--------------------------------------------------------------
      (if (not interval)
          #f
          (if (interval-left interval)
              (let loop ((i (interval-left interval)))
                (if (interval-right i)
                    (loop (interval-right i))
                    (begin (set!interval-position
                            i (- (interval-position interval) (interval-length i)))
                           i)))
              (let loop ((i interval))
                (cond
                 ((not (interval-parent? i)) #f)
                 ((interval-right-child-of? i)
                  (let ((parent (interval-up i)))
                    (set!interval-position
                     parent (- (interval-position interval) (interval-length parent)))
                    parent))
                 (else (loop (interval-up i))))))))

    (define (set-parent-position! i)
      ;; SET_PARENT_POSITION (i): keep I's parent's position cache in step
      ;; with I's.
      ;;--------------------------------------------------------------
      (let ((parent (interval-up i)))
        (if (interval-left-child-of? i)
            (set!interval-position
             parent (+ (interval-position i)
                       (interval-total-length i)
                       (- (interval-left-total-length i))))
            (set!interval-position
             parent (- (interval-position i)
                       (interval-left-total-length i)
                       (interval-length parent))))))

    (define (update-interval i pos)
      ;; GNU Emacs's `update_interval': the interval containing POS,
      ;; given some interval I of the same tree whose position cache is
      ;; right. The caches of the nodes walked through are corrected as it
      ;; goes.
      ;;--------------------------------------------------------------
      (if (not i)
          #f
          (let loop ((i i))
            (cond
             ((< pos (interval-position i))
              (cond
               ((>= pos (- (interval-position i) (interval-left-total-length i)))
                (let ((left (interval-left i)))
                  (set!interval-position
                   left (- (interval-position i)
                           (interval-total-length left)
                           (- (interval-left-total-length left))))
                  (loop left)))
               ((not (interval-parent? i))
                (error "Point before start of properties"))
               (else (set-parent-position! i) (loop (interval-up i)))))
             ((>= pos (interval-last-pos i))
              (cond
               ((< pos (+ (interval-last-pos i) (interval-right-total-length i)))
                (let ((right (interval-right i)))
                  (set!interval-position
                   right (+ (interval-last-pos i) (interval-left-total-length right)))
                  (loop right)))
               ((not (interval-parent? i))
                (error "Point after end of properties"))
               (else (set-parent-position! i) (loop (interval-up i)))))
             (else i)))))

    ;;----------------------------------------------------------------
    ;; Deleting

    (define (delete-node i)
      ;; GNU Emacs's `delete_node': remove I from its tree by merging its
      ;; two subtrees into one, and return the subtree that should take
      ;; I's place. The caller puts it in I's parent. The left subtree is
      ;; hung off the leftmost node of the right one, which is the
      ;; cheapest place to put it and keeps the order.
      ;;--------------------------------------------------------------
      (cond
       ((not (interval-left i)) (interval-right i))
       ((not (interval-right i)) (interval-left i))
       (else
        (let* ((migrate (interval-left i))
               (migrate-amt (interval-total-length migrate)))
          (set!interval-total-length
           (interval-right i)
           (+ (interval-total-length (interval-right i)) migrate-amt))
          (let loop ((this (interval-right i)))
            (if (interval-left this)
                (begin
                  (set!interval-total-length
                   (interval-left this)
                   (+ (interval-total-length (interval-left this)) migrate-amt))
                  (loop (interval-left this)))
                (begin
                  (set!interval-left this migrate)
                  (set!interval-up migrate this)
                  (interval-right i))))))))

    (define (delete-interval i)
      ;; GNU Emacs's `delete_interval': take I out of the tree. I is
      ;; presumed already empty - no adjustment is made for its length.
      ;;--------------------------------------------------------------
      (if (interval-root? i)
          (let* ((owner (interval-object i))
                 (parent (delete-node i)))
            (when parent (set-interval-object! parent owner))
            (when owner (set-object-intervals owner parent)))
          (let ((parent (interval-up i)))
            (if (interval-left-child-of? i)
                (begin
                  (set!interval-left parent (delete-node i))
                  (when (interval-left parent)
                    (set!interval-up (interval-left parent) parent)))
                (begin
                  (set!interval-right parent (delete-node i))
                  (when (interval-right parent)
                    (set!interval-up (interval-right parent) parent)))))))

    (define (interval-deletion-adjustment tree from amount)
      ;; GNU Emacs's `interval_deletion_adjustment': delete as much of
      ;; AMOUNT as this subtree can spare, starting FROM characters into
      ;; it, and answer how much was really deleted. An interval emptied
      ;; by this leaves the tree.
      ;;--------------------------------------------------------------
      (if (not tree)
          0
          (cond
           ;; Left branch.
           ((< from (interval-left-total-length tree))
            (let ((subtract (interval-deletion-adjustment
                             (interval-left tree) from amount)))
              (set!interval-total-length
               tree (- (interval-total-length tree) subtract))
              subtract))
           ;; Right branch.
           ((>= from (- (interval-total-length tree)
                        (interval-right-total-length tree)))
            (let ((subtract
                   (interval-deletion-adjustment
                    (interval-right tree)
                    (- from (- (interval-total-length tree)
                               (interval-right-total-length tree)))
                    amount)))
              (set!interval-total-length
               tree (- (interval-total-length tree) subtract))
              subtract))
           ;; Here: this node.
           (else
            (let* ((my-amount (- (- (interval-total-length tree)
                                    (interval-right-total-length tree))
                                 from))
                   (amount (if (> amount my-amount) my-amount amount)))
              (set!interval-total-length
               tree (- (interval-total-length tree) amount))
              (when (= 0 (interval-length tree))
                (delete-interval tree))
              amount)))))

    (define (adjust-intervals-for-deletion buffer start length)
      ;; GNU Emacs's `adjust_intervals_for_deletion': LENGTH characters
      ;; at START are gone from BUFFER.
      ;;
      ;; Each pass deletes what it can from one interval and then starts
      ;; again from the root, because an interval emptied on the way may
      ;; have taken the node the walk was standing on with it.
      ;;--------------------------------------------------------------
      (let ((tree (buffer-intervals buffer)))
        (if (not tree)
            #f
            (if (= length (interval-total-length tree))
                (set!buffer-intervals buffer #f)
                (if (interval-only? tree)
                    (set!interval-total-length
                     tree (- (interval-total-length tree) length))
                    ;; START is a buffer position and the walk below
                    ;; counts from the tree's own origin - the C's
                    ;; `offset', `BUF_BEG (buffer)', which
                    ;; `interval_deletion_adjustment' is handed
                    ;; `start - offset' of. Passing the position through
                    ;; unsubtracted started the walk one character in,
                    ;; so a deletion at `point-min' took one character
                    ;; from the run that should have gone and one from
                    ;; the run after it.
                    (let* ((offset (interval-start-pos tree))
                           (start (min start
                                       (+ offset (interval-total-length tree)))))
                      (let loop ((left-to-delete length))
                        (when (> left-to-delete 0)
                          (let* ((deleted (interval-deletion-adjustment
                                           tree (- start offset)
                                           left-to-delete))
                                 (tree (buffer-intervals buffer)))
                            (set! left-to-delete (- left-to-delete deleted))
                            (if (and tree (= left-to-delete
                                             (interval-total-length tree)))
                                (set!buffer-intervals buffer #f)
                                (loop left-to-delete)))))))))))

    (define (merge-interval-right i)
      ;; GNU Emacs's `merge_interval_right': I is absorbed by its
      ;; successor, which is returned and which keeps its own properties.
      ;; The caller must know I is not the rightmost interval.
      ;;--------------------------------------------------------------
      (let ((absorb (interval-length i)))
        (if (interval-right i)
            ;; It is below us: add ABSORB as we descend.
            (let loop ((successor (interval-right i)))
              (if (interval-left successor)
                  (begin
                    (set!interval-total-length
                     successor (+ (interval-total-length successor) absorb))
                    (loop (interval-left successor)))
                  (begin
                    (set!interval-total-length
                     successor (+ (interval-total-length successor) absorb))
                    (delete-interval i)
                    successor)))
            ;; Zero this interval out, then climb until we are a left
            ;; child.
            (begin
              (set!interval-total-length
               i (- (interval-total-length i) absorb))
              (let loop ((successor i))
                (cond
                 ((not (interval-parent? successor))
                  (error "merge-interval-right: the last interval"))
                 ((interval-left-child-of? successor)
                  (let ((parent (interval-up successor)))
                    (delete-interval i)
                    parent))
                 (else
                  (let ((parent (interval-up successor)))
                    (set!interval-total-length
                     parent (- (interval-total-length parent) absorb))
                    (loop parent)))))))))

    (define (merge-interval-left i)
      ;; GNU Emacs's `merge_interval_left': I is absorbed by its
      ;; predecessor, which is returned.
      ;;--------------------------------------------------------------
      (let ((absorb (interval-length i)))
        (if (interval-left i)
            (let loop ((predecessor (interval-left i)))
              (if (interval-right predecessor)
                  (begin
                    (set!interval-total-length
                     predecessor (+ (interval-total-length predecessor) absorb))
                    (loop (interval-right predecessor)))
                  (begin
                    (set!interval-total-length
                     predecessor (+ (interval-total-length predecessor) absorb))
                    (delete-interval i)
                    predecessor)))
            (begin
              (set!interval-total-length
               i (- (interval-total-length i) absorb))
              (let loop ((predecessor i))
                (cond
                 ((not (interval-parent? predecessor))
                  (error "merge-interval-left: the first interval"))
                 ((interval-right-child-of? predecessor)
                  (let ((parent (interval-up predecessor)))
                    (delete-interval i)
                    parent))
                 (else
                  (let ((parent (interval-up predecessor)))
                    (set!interval-total-length
                     parent (- (interval-total-length parent) absorb))
                    (loop parent)))))))))

    ;;----------------------------------------------------------------
    ;; Comparing

    (define (%intervals-find-property i1-val sym val use-equal?)
      ;; Search i1's property list for SYM and compare its value with VAL.
      ;; A top-level helper (not a named `let` inside `intervals-equal-1`)
      ;; because Guile allocates a closure for a named loop on every call
      ;; and this walk runs once per property of every interval pair -
      ;; ~8 KB per mode-line equality check when it was a closure.
      ;;--------------------------------------------------------------
      (cond
       ((not (pair? i1-val)) #f)
       ((eq? (car i1-val) sym)
        (let ((v (cdr i1-val)))
          (and (pair? v)
               (if use-equal?
                   (equal? (car v) val)
                   (eq? (car v) val)))))
       (else
        (let ((rest (cdr i1-val)))
          (if (not (pair? rest))
              #f
              (%intervals-find-property (cdr rest) sym val use-equal?))))))

    (define (%intervals-equal-loop i0-cdr i1-cdr i1-plist use-equal?)
      ;; The plist walk of `intervals-equal-1', as a top-level procedure
      ;; so the recursion allocates no closure. I1-PLIST is the whole
      ;; plist (searched from its start for each property), while I1-CDR
      ;; is the position the count check advances two elements at a time
      ;; - the C's original `i1_cdr` arithmetic.
      ;;--------------------------------------------------------------
      (cond
       ((not (and (pair? i0-cdr) (pair? i1-cdr)))
        (and (null? i0-cdr) (null? i1-cdr)))
       (else
        (let* ((i0-sym (car i0-cdr))
               (i0-rest (cdr i0-cdr)))
          (if (not (pair? i0-rest))
              #f
              (if (not (%intervals-find-property
                        i1-plist i0-sym (car i0-rest) use-equal?))
                  #f
                  (let ((next-i1 (cdr i1-cdr)))
                    (if (not (pair? next-i1))
                        #f
                        (%intervals-equal-loop
                         (cdr i0-rest) (cdr next-i1) i1-plist use-equal?)))))))))

    (define (intervals-equal-1 i0 i1 use-equal?)
      ;; GNU Emacs's `intervals_equal_1': whether two intervals carry the
      ;; same properties, whatever order the plists are in, comparing
      ;; values with `equal?' or `eq?'.
      ;;--------------------------------------------------------------
      (cond
       ((and (interval-default? i0) (interval-default? i1)) #t)
       ((or (interval-default? i0) (interval-default? i1)) #f)
       (else
        (let ((p1 (interval-plist i1)))
          (%intervals-equal-loop (interval-plist i0) p1 p1 use-equal?)))))

    (define (intervals-equal? i0 i1)
      ;; GNU Emacs's `intervals_equal'.
      ;;--------------------------------------------------------------
      (intervals-equal-1 i0 i1 #f))

    (define (compare-string-intervals s1 s2)
      ;; GNU Emacs's `compare_string_intervals' (`intervals.c`): whether
      ;; two strings' interval trees are the same - the property half of
      ;; `equal-including-properties', which `fns.c` adds to the
      ;; characters' comparison.
      ;;
      ;; It walks the two trees in step: at each position the distance to
      ;; the nearer interval end is how far the two can still be compared
      ;; as a pair, `intervals_equal_1' with USE-EQUAL? t compares that
      ;; pair's plists, and whichever interval ran out is advanced.
      ;;--------------------------------------------------------------
      (let ((t1 (string-intervals s1))
            (t2 (string-intervals s2)))
        ;; The common case: neither string has properties, or each has a
        ;; single interval covering the whole string (the shape
        ;; `propertize' makes). Comparing those two roots directly is
        ;; what `compare_string_intervals' amounts to without the walk,
        ;; and the redisplay's equality test runs it on every formatted
        ;; mode line and tab line each key. `find-interval' and
        ;; `next-interval' each build their own internal loop closure, so
        ;; the general walk allocated ~1 KB for a string with four
        ;; properties.
        (cond
         ((and (not t1) (not t2)) #t)
         ((and t1 t2 (interval-only? t1) (interval-only? t2))
          (intervals-equal-1 t1 t2 #t))
         ((or (not t1) (not t2))
          ;; One has properties and the other does not: the first
          ;; interval on the property side is compared against the
          ;; default, which fails unless it also carries no properties.
          (and (or (not t1) (interval-default? t1))
               (or (not t2) (interval-default? t2))))
         (else
          (let* ((end (string-length s1))
                 (i1 (find-interval t1 0))
                 (i2 (find-interval t2 0)))
            (let loop ((pos 0) (i1 i1) (i2 i2))
              (if (>= pos end)
                  #t
                  (let* ((len1 (- (if i1 (interval-last-pos i1) end) pos))
                         (len2 (- (if i2 (interval-last-pos i2) end) pos))
                         (distance (min len1 len2)))
                    (if (not (intervals-equal-1 i1 i2 #t))
                        #f
                        (loop (+ pos distance)
                              (if (= len1 distance) (next-interval i1) i1)
                              (if (= len2 distance) (next-interval i2) i2)))))))))))

    ;;----------------------------------------------------------------
    ;; Inheriting on insertion

    (define *text-property-default-nonsticky*
      ;; GNU Emacs's `text-property-default-nonsticky': an alist saying,
      ;; per property, how it behaves when text is inserted beside it.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    (define (tmem sym set)
      ;; The C's TMEM: a list means membership, and anything else - `t'
      ;; in particular - means every property.
      ;;--------------------------------------------------------------
      (if (pair? set) (and (memq sym set) #t) (and set #t)))

    (define *text-property-default-nonsticky-value-function*
      ;; The *buffer's* `text-property-default-nonsticky' list, which a
      ;; major mode can set buffer-locally (`c-basic-common-init' does).
      ;; A seam: this library is below the buffer, so it cannot read a
      ;; buffer slot; `textprop.scm', which can, installs the reader.
      ;; Until then the parameter is the value, as it was.
      ;;--------------------------------------------------------------
      (make-parameter (lambda () (*text-property-default-nonsticky*))))

    (define (default-nonsticky sym)
      ;; The `text-property-default-nonsticky' entry for SYM, or #f: a
      ;; pair whose cdr says whether the property is non-sticky by
      ;; default.
      ;;--------------------------------------------------------------
      (assq sym ((*text-property-default-nonsticky-value-function*))))

    (define (nonsticky-by-default? entry sym)
      ;; The `(and (consp tmp) (not (nilp (cdr tmp))))' test, which
      ;; appears three times in the C.
      ;;--------------------------------------------------------------
      (and entry (cdr entry) #t))

    (define (sticky-by-default? entry sym)
      ;; The `(and (consp tmp) (nilp (cdr tmp)))' test.
      ;;--------------------------------------------------------------
      (and entry (not (cdr entry)) #t))

    (define (merge-properties-sticky pleft pright)
      ;; GNU Emacs's `merge_properties_sticky': the properties that text
      ;; inserted *between* two runs should have.
      ;;
      ;; Each property is inherited from whichever side has a sticky face
      ;; turned towards the insertion point: from the left unless the left
      ;; is `rear-nonsticky' for it, from the right if the right is
      ;; `front-sticky' for it. When both sides offer it, the non-nil
      ;; value wins, and the left wins a tie. Inheriting a property
      ;; inherits its stickiness as well, which is what makes the next
      ;; insertion beside the new text behave the same way again.
      ;;
      ;; The C walks PRIGHT and then PLEFT with the same body twice, the
      ;; second time knowing the property is not in PRIGHT; this is the
      ;; same two walks written out, because the second one's conditions
      ;; are simpler rather than identical.
      ;;--------------------------------------------------------------
      (let ((lfront (textget pleft 'front-sticky))
            (lrear  (textget pleft 'rear-nonsticky))
            (rfront (textget pright 'front-sticky))
            (rrear  (textget pright 'rear-nonsticky)))

        ;; Walk PRIGHT: every property it has is offered to the insertion.
        (let right-loop ((tail pright) (props '()) (front '()) (rear '()))
          (if (null? tail)
              ;; Walk PLEFT for the properties PRIGHT did not have.
              (let left-loop ((tail pleft) (props props)
                              (front front) (rear rear))
                (if (null? tail)
                    (let* ((props (reverse props))
                           (props (if (null? rear)
                                      props
                                      (cons 'rear-nonsticky
                                            (cons (reverse rear) props))))
                           (cat (textget props 'category)))
                      ;; A `category' that is itself front-sticky does not
                      ;; need the properties spelled out.
                      (if (and (pair? front)
                               (not (and cat (symbol? cat)
                                         (eq? (get cat 'front-sticky) #t))))
                          (cons 'front-sticky (cons (reverse front) props))
                          props))
                    (let ((sym (car tail)))
                      (cond
                       ((or (eq? sym 'rear-nonsticky) (eq? sym 'front-sticky))
                        (left-loop (cddr tail) props front rear))
                       ;; Already considered in the PRIGHT walk.
                       ((%plist-pair sym pright)
                        (left-loop (cddr tail) props front rear))
                       (else
                        (let* ((lval (cadr tail))
                               (entry (default-nonsticky sym)))
                          ;; RVAL is known to be nil here, so the C's
                          ;; two-way test simplifies.
                          (cond
                           ((not (or (tmem sym lrear)
                                     (nonsticky-by-default? entry sym)))
                            (left-loop (cddr tail)
                                       (cons lval (cons sym props))
                                       (if (tmem sym lfront)
                                           (cons sym front)
                                           front)
                                       rear))
                           ((or (tmem sym rfront)
                                (sticky-by-default? entry sym))
                            ;; The value is nil, but the stickiness is
                            ;; still inherited from the right.
                            (left-loop (cddr tail) props
                                       (cons sym front)
                                       (if (tmem sym rrear)
                                           (cons sym rear)
                                           rear)))
                           (else
                            (left-loop (cddr tail) props front rear)))))))))
              (let ((sym (car tail)))
                (cond
                 ((or (eq? sym 'rear-nonsticky) (eq? sym 'front-sticky))
                  (right-loop (cddr tail) props front rear))
                 (else
                  (let* ((rval (cadr tail))
                         (lpair (%plist-pair sym pleft))
                         ;; Defined on the right for certain, since we are
                         ;; walking PRIGHT.
                         (lpresent (and lpair #t))
                         (lval (if lpair (cadr lpair) #f))
                         (entry (default-nonsticky sym))
                         (use-left (and lpresent
                                        (not (or (tmem sym lrear)
                                                 (nonsticky-by-default?
                                                  entry sym)))))
                         (use-right (or (tmem sym rfront)
                                        (sticky-by-default? entry sym)))
                         ;; When both sides offer it, a nil value on one
                         ;; side hands the property to the other; the left
                         ;; wins a tie between two non-nil values.
                         (use-left (if (and use-left use-right (not lval))
                                       #f
                                       use-left))
                         (use-right (if (and use-left use-right (not rval))
                                        #f
                                        use-right)))
                    (cond
                     (use-left
                      (right-loop (cddr tail)
                                  (cons lval (cons sym props))
                                  (if (tmem sym lfront)
                                      (cons sym front)
                                      front)
                                  (if (tmem sym lrear)
                                      (cons sym rear)
                                      rear)))
                     (use-right
                      (right-loop (cddr tail)
                                  (cons rval (cons sym props))
                                  (if (tmem sym rfront)
                                      (cons sym front)
                                      front)
                                  (if (tmem sym rrear)
                                      (cons sym rear)
                                      rear)))
                     (else (right-loop (cddr tail) props front rear)))))))))))

    ;;----------------------------------------------------------------
    ;; The buffer's tree

    (define (buffer-intervals buffer)
      ;; GNU Emacs's `buffer_intervals': the root of BUFFER's interval
      ;; tree, or #f when it has none. The slot is the engine's, which is
      ;; where the C keeps it too (`BVAR (buf, intervals)').
      ;;--------------------------------------------------------------
      (buffer-text-intervals (text-editor-text buffer)))

    (define (set!buffer-intervals buffer tree)
      ;; GNU Emacs's `set_buffer_intervals'.
      ;;--------------------------------------------------------------
      (set!buffer-text-intervals (text-editor-text buffer) tree))

    (define (create-root-interval parent)
      ;; GNU Emacs's `create_root_interval': a tree of one interval
      ;; covering all of PARENT, which is the object the tree belongs to.
      ;;--------------------------------------------------------------
      (let ((new (make-interval)))
        (set!interval-total-length new (object-length parent))
        (set!interval-position new (object-beg-position parent))
        (set-object-intervals parent new)
        (set-interval-object! new parent)
        new))

    (define (offset-intervals buffer start length)
      ;; GNU Emacs's `offset_intervals': the tree of BUFFER after LENGTH
      ;; characters have been added at START (LENGTH positive) or removed
      ;; from it (negative). This is the call `insdel.c' makes from every
      ;; insertion and deletion, and the engine makes from beside
      ;; `adjust-markers-for-insertion!' and
      ;; `adjust-markers-for-deletion!', which are the same fact about the
      ;; same edit.
      ;;--------------------------------------------------------------
      (let ((tree (buffer-intervals buffer)))
        (if (or (not tree) (= length 0))
            #f
            (if (> length 0)
                (adjust-intervals-for-insertion tree start length)
                (adjust-intervals-for-deletion buffer start (- length))))))

    (define (adjust-intervals-for-insertion tree position length)
      ;; GNU Emacs's `adjust_intervals_for_insertion': LENGTH characters
      ;; have been inserted at POSITION, so every interval that covers
      ;; them grows, and the new text takes the properties the sticky
      ;; rules say it should.
      ;;
      ;; The hard case is an insertion *between* two runs. The C extends
      ;; the left-hand run over the new text, then splits it again when
      ;; the sticky rules ask for something other than that run's
      ;; properties - which is why the merged property list is computed
      ;; and compared rather than decided up front.
      ;;--------------------------------------------------------------
      (let* ((offset (interval-start-pos tree))
             ;; "If inserting at point-max of a buffer, that position
             ;; will be out of range. Remember that buffer positions are
             ;; 1-based."
             (eobp (>= position (+ (interval-total-length tree) offset)))
             (position (if eobp (+ (interval-total-length tree) offset) position))
             (i (find-interval tree position)))

            ;; An insertion in the middle of a run: if any property there
            ;; is one that should not be extended over the new text, the
            ;; run is split at the insertion point first, so that the
            ;; extension happens at a boundary.
            (let ((i (if (or (= position (interval-position i)) eobp)
                         i
                         (let ((rear (textget (interval-plist i) 'rear-nonsticky))
                               (front (textget (interval-plist i) 'front-sticky)))
                           (let ((problem?
                                  (cond
                                   ;; All properties non-sticky: split.
                                   ((and rear (not (pair? rear))) #t)
                                   ;; All properties sticky: do not split.
                                   ((and front (not (pair? front))) #f)
                                   (else
                                    ;; Otherwise, one property at a time.
                                    (let loop ((tail (interval-plist i)))
                                      (cond
                                       ((not (and (pair? tail) (pair? (cdr tail))))
                                        #f)
                                       (else
                                        (let* ((prop (car tail))
                                               (entry (default-nonsticky prop)))
                                          (cond
                                           ((and (pair? front) (memq prop front))
                                            (loop (cddr tail)))
                                           ((and (pair? rear) (memq prop rear))
                                            #t)
                                           ((and entry (cdr entry)) #t)
                                           (else (loop (cddr tail))))))))))))
                             (if problem?
                                 (let ((temp (split-interval-right
                                              i (- position (interval-position i)))))
                                   (copy-properties i temp)
                                   temp)
                                 i))))))

              (if (or (= position (interval-position i)) eobp)
                  ;; Between two runs, or at the very end: extend the
                  ;; left one, then split off what the sticky rules give
                  ;; the new text.
                  (let* ((prev (cond ((= position offset) #f)
                                     (eobp i)
                                     (else (previous-interval i))))
                         (i (if eobp #f i)))
                    (let loop ((temp (if prev prev i)))
                      (when temp
                        (set!interval-total-length
                         temp (+ (interval-total-length temp) length))
                        (let ((balanced (balance-possible-root-interval temp)))
                          (loop (let ((up (interval-up balanced)))
                                  (if (interval-type? up) up #f))))))
                    ;; ^ the walk ends *here*, and what follows is its
                    ;; sibling and not part of it. It used to be nested
                    ;; inside, so the merge and the split below ran once
                    ;; per ancestor: at position 0 of a two-level tree the
                    ;; second ancestor split the interval the first had
                    ;; already moved, and the tree came apart - sometimes
                    ;; with an error, sometimes silently. The C has the
                    ;; walk and the merge as sequential statements.
                    (let* ((pleft (if prev (interval-plist prev) '()))
                           (pright (if i (interval-plist i) '()))
                           (newplist (merge-properties-sticky pleft pright))
                           (newi (make<interval> 0 0 #f #f #f newplist)))
                      (cond
                       ((not prev)
                        ;; Position 0: a new run at the front.
                        (unless (intervals-equal? i newi)
                          (let ((new (split-interval-left i length)))
                            (set!interval-plist new newplist))))
                       (else
                        (unless (intervals-equal? prev newi)
                          (let ((prev (split-interval-right
                                       prev (- position (interval-position prev)))))
                            (set!interval-plist prev newplist)
                            (when (and i (intervals-equal? prev i))
                              (merge-interval-right prev))))))))
                  ;; Otherwise: the new text is inside one run, which just
                  ;; grows.
                  (let loop ((temp i))
                    (when temp
                      (set!interval-total-length
                       temp (+ (interval-total-length temp) length))
                      (let ((balanced (balance-possible-root-interval temp)))
                        (loop (let ((up (interval-up balanced)))
                                (if (interval-type? up) up #f)))))))
              tree)))

    ;;----------------------------------------------------------------
    ;; The string's tree
    ;;
    ;; Emacs hangs the tree off the string object itself: `struct
    ;; Lisp_String' has an `intervals' field, and `string_intervals' /
    ;; `set_string_intervals' are a pointer read and a pointer write
    ;; (lisp.h:4035, 4043). A Scheme string has nowhere to put it, so it
    ;; goes in a Guile *object property* - `make-object-property' is a
    ;; weak `eq?'-keyed table wrapped in a procedure-with-setter
    ;; (boot-9.scm:844) - and a propertized string is therefore still a
    ;; string, with `string-length' and friends working on it, exactly as
    ;; in Emacs.
    ;;
    ;; Two consequences of that choice, both load-bearing:
    ;;
    ;;  * **A weak table holds its values strongly.** A tree that pointed
    ;;    back at its own string would root that string, and neither would
    ;;    ever be collected. `copy_intervals_to_string' therefore leaves
    ;;    the root's object unset, where the C sets it. The C does not
    ;;    care, because its collector walks the tree
    ;;    (`traverse_intervals'); this one does.
    ;;  * **The key is the object, not the text.** Two strings with the
    ;;    same characters are two keys, and a copy carries nothing until
    ;;    something copies it. That is Emacs's behaviour too - which is
    ;;    why `copy-sequence', `substring' and `concat' each call
    ;;    `copy_intervals' in the C, and why the three call sites are
    ;;    here as well.

    (define string-intervals-property (make-object-property))

    (define (string-intervals string)
      ;; GNU Emacs's `string_intervals' (lisp.h:4035): "Get text
      ;; properties of S."
      ;;--------------------------------------------------------------
      (string-intervals-property string))

    (define (set!string-intervals string tree)
      ;; GNU Emacs's `set_string_intervals' (lisp.h:4043): "Set text
      ;; properties of S to I."
      ;;--------------------------------------------------------------
      (set! (string-intervals-property string) tree)
      tree)

    ;;----------------------------------------------------------------
    ;; Copying, and grafting into a buffer
    ;;
    ;; Emacs has the same cycle these four are arranged around - an
    ;; insertion in `insdel.c' needs the tree from here, and the clearing
    ;; `graft_intervals_into_buffer' does needs `textprop.c', which is
    ;; *above* this library. C does not care; a library system does, so
    ;; the one call that would go upwards is handed over at load.

    (define %clear-interval-properties
      (lambda (start end properties buffer i)
        (error
         "intervals: textprop.sld's `set-text-properties-1' is not installed")))

    (define (install-intervals-set-text-properties! set-text-properties-1)
      ;; Called by textprop.sld at load. It is the same kind of seam as
      ;; `*text-property-offset-function*', which the engine holds for the
      ;; call this library cannot receive.
      ;;--------------------------------------------------------------
      (set! %clear-interval-properties set-text-properties-1))

    (define (reproduce-interval source)
      ;; GNU Emacs's `reproduce_interval' (intervals.c:1487): "an exact
      ;; copy of the tree that SOURCE is the root of", with the links
      ;; re-made so that the copy stands alone.
      ;;--------------------------------------------------------------
      (let ((target (make-interval)))
        (set!interval-total-length target (interval-total-length source))
        (set!interval-position target (interval-position source))
        (copy-properties source target)
        (if (interval-left source)
            (set!interval-left target (reproduce-tree (interval-left source) target)))
        (if (interval-right source)
            (set!interval-right target (reproduce-tree (interval-right source) target)))
        target))

    (define (reproduce-tree source parent)
      ;; GNU Emacs's `reproduce_tree' (intervals.c:1511).
      ;;--------------------------------------------------------------
      (let ((target (reproduce-interval source)))
        (set!interval-up target parent)
        target))

    (define (reproduce-tree-object source object)
      ;; GNU Emacs's `reproduce_tree_obj' (intervals.c:1520): the copy,
      ;; with its root belonging to OBJECT.
      ;;--------------------------------------------------------------
      (let ((target (reproduce-interval source)))
        (set-interval-object! target object)
        target))

    (define (copy-intervals tree start length)
      ;; GNU Emacs's `copy_intervals' (intervals.c:2227): "Produce an
      ;; interval tree reflecting the intervals in TREE from START to
      ;; START + LENGTH. The new interval tree has no parent and has a
      ;; starting-position of 0."
      ;;
      ;; #f is answered when there is nothing to copy: no tree, no
      ;; length, or a single default interval, which carries no
      ;; properties at all.
      ;;--------------------------------------------------------------
      (if (or (not tree) (<= length 0))
          #f
          (let ((i (find-interval tree start)))
            (if (and (< (+ (- start (interval-position i)) 1 length)
                         (interval-length i))
                     (interval-default? i))
                #f
                (let* ((new (make-interval))
                       ;; "got" is how many of LENGTH's characters the
                       ;; intervals walked so far account for.
                       (got (- (interval-length i)
                               (- start (interval-position i)))))
                  (set!interval-position new 0)
                  (set!interval-total-length new length)
                  (copy-properties i new)
                  (let loop ((i i) (t new) (got got) (prevlen got))
                    (if (>= got length)
                        (balance-an-interval new)
                        (let* ((i (next-interval i))
                               (t (split-interval-right t prevlen))
                               (prevlen (interval-length i)))
                          (copy-properties i t)
                          (loop i t (+ got prevlen) prevlen)))))))))

    (define (copy-intervals-with-tail tree start length tail)
      ;; `copy-intervals' for a string that is LENGTH characters of TREE's
      ;; properties followed by TAIL plain characters: the copied tree is
      ;; given a default interval for the tail so it still covers the
      ;; whole result string. `copy-intervals' alone leaves the tree
      ;; shorter than the string, which interval walks assume cannot
      ;; happen (`find-interval' past the end is undefined). A host
      ;; helper for `concat' (Emacs's `concat' builds a full string first
      ;; and adds each piece's property list at its offset).
      ;;--------------------------------------------------------------
      (let ((copy (copy-intervals tree start length)))
        (if (or (not copy) (<= tail 0))
            copy
            (let* ((last (find-interval copy (- length 1)))
                   (node (split-interval-right
                          last (interval-length last))))
              (set!interval-total-length node tail)
              (let loop ((p (interval-up node)))
                (when (interval-type? p)
                  (set!interval-total-length
                   p (+ (interval-total-length p) tail))
                  (loop (interval-up p))))
              (balance-an-interval copy)))))

    (define (%concat-add-run len plist acc)
      ;; Prepend a run to the reversed run list ACC, coalescing with the
      ;; previous run when the property lists are equal.
      ;;--------------------------------------------------------------
      (cond
       ((<= len 0) acc)
       ((and (pair? acc) (equal? (cdar acc) plist))
        (cons (cons (+ len (caar acc)) (cdar acc)) (cdr acc)))
       (else
        (cons (cons len (if (null? plist)
                            '()
                            (list-copy plist)))
              acc))))

    (define (%concat-collect-piece piece acc)
      ;; Add PIECE's interval runs, as `(LEN . PLIST)' entries with the
      ;; plain stretches filled in, to reversed list ACC.
      ;;--------------------------------------------------------------
      (let ((plen (string-length piece))
            (tree (string-intervals piece)))
        (cond
         ((<= plen 0) acc)
         ((not tree) (%concat-add-run plen '() acc))
         (else
          (let loop ((i (find-interval tree 0)) (pos 0) (acc acc))
            (cond
             ((>= pos plen) acc)
             ((not i) (%concat-add-run (- plen pos) '() acc))
             (else
              (let* ((start (interval-position i))
                     (end (min plen (+ start (interval-length i))))
                     (len (- end pos)))
                (if (<= len 0)
                    (loop (next-interval i) plen acc)
                    (loop (next-interval i)
                          end
                          (%concat-add-run len (interval-plist i) acc)))))))))))

    (define (%concat-build-node starts plists lo hi)
      ;; One node of the balanced tree over the run arrays STARTS/PLISTS:
      ;; the middle run, with its left and right subtrees.
      ;;--------------------------------------------------------------
      (if (>= lo hi)
          #f
          (let* ((mid (quotient (+ lo hi) 2))
                 (node (make-interval))
                 (left (%concat-build-node starts plists lo mid))
                 (right (%concat-build-node starts plists (+ mid 1) hi)))
            (set!interval-position node (vector-ref starts mid))
            (set!interval-total-length
             node (- (vector-ref starts hi) (vector-ref starts lo)))
            (set!interval-plist node (vector-ref plists mid))
            (set!interval-left node left)
            (set!interval-right node right)
            (when left (set!interval-up left node))
            (when right (set!interval-up right node))
            node)))

    (define (%concat-build-tree runs total)
      ;; Build a balanced interval tree over RUNS, a list of `(LEN .
      ;; PLIST)' in order covering TOTAL characters, starting at position
      ;; zero. The root has no object yet; the caller installs it.
      ;;--------------------------------------------------------------
      (let* ((n (length runs))
             (plists (make-vector n '()))
             (starts (make-vector (+ n 1) 0)))
        (let fill ((r runs) (i 0) (pos 0))
          (if (pair? r)
              (let ((entry (car r)))
                (vector-set! plists i (cdr entry))
                (vector-set! starts i pos)
                (fill (cdr r) (+ i 1) (+ pos (car entry))))
              (vector-set! starts n pos)))
        (%concat-build-node starts plists 0 n)))

    (define (copy-concatenated-intervals string pieces)
      ;; Build STRING's interval tree from the intervals of PIECES,
      ;; concatenated in order - `concat`'s property half. Plain pieces
      ;; contribute a default run; adjacent runs with equal plists are
      ;; coalesced; the tree is built balanced in one pass.
      ;; **Host helper (not in Emacs; DEPARTURES.md, 2026-12-23,
      ;; "concat's interval tree built once" section).** Emacs's `concat`
      ;; adds each piece's `text_property_list`
      ;; through `add_text_properties_from_list`, splitting and balancing
      ;; the result tree once per run - for `format-mode-line`'s
      ;; many-piece joins that was thousands of bytes per call.
      ;;--------------------------------------------------------------
      (if (<= (string-length string) 0)
          #f
          (let ((rev-runs
                 (let loop ((ps pieces) (acc '()))
                   (if (null? ps)
                       acc
                       (loop (cdr ps)
                             (%concat-collect-piece (car ps) acc))))))
            (let ((tree (%concat-build-tree (reverse rev-runs)
                                            (string-length string))))
              (when tree
                (set-interval-object! tree string)
                (set!string-intervals string tree))
              tree))))

    (define (make-buffer-string ed start end . rest)
      ;; The buffer's text between the positions START and END, as a
      ;; string - GNU Emacs's `make_buffer_string`, **`editfns.c:1561`**
      ;; and *not* `buffer-substring`: the fourth argument is the C's
      ;; PROPS, and the C has it because its callers differ about it.
      ;; `buffer-substring` (`editfns.c:507') passes true - "the
      ;; properties are copied too" - and `buffer-substring-no-properties`
      ;; (`:518') passes false.
      ;;
      ;; **It is in this library and not in `editfns.scm`, and that is a
      ;; placement departure of the kind `forward-line` already carries
      ;; in `editfns.scm`.** `search.scm` calls it twelve times and may
      ;; not import `editfns.scm` - that cut is what broke the
      ;; `editfns -> search -> casefiddle -> editfns` cycle in Emacs's
      ;; own file graph, which a DAG cannot have. So a function that is
      ;; editfns.c's but is called from search.c has to live *below*
      ;; `search.scm`, and this is the lowest library that can hold it:
      ;; `editfns.c` is where the C puts it, `intervals.c` is where the
      ;; half of it that is not a plain slice comes from
      ;; (`copy_intervals_to_string`, below), and this library is below
      ;; every caller.
      ;;
      ;; It was `engine.scm`'s until 2026-10-13, and its docstring there
      ;; named `insdel.c:1918' - the wrong file, found by the
      ;; grep-the-source sweep the corrected endgame table demands.
      ;;
      ;; The positions are one-based and the same half-open range the C
      ;; uses (START in, END out). Arguments may be given in either
      ;; order; the empty range returns "".
      ;;--------------------------------------------------------------
      (let ((start (min start end))
            (end (max start end))
            (props (and (pair? rest) (car rest))))
        (let ((result (buffer-text-substring (text-editor-text ed)
                                             start end)))
          (when props
            ;; The C's `copy_intervals_to_string (result, current_buffer,
            ;; start, end - start)': the fourth argument is a *length*,
            ;; not an end position, and passing the end position walks
            ;; the tree off its last interval.
            (copy-intervals-to-string result ed start (- end start)))
          result)))

    (define (copy-intervals-to-string string buffer position length)
      ;; GNU Emacs's `copy_intervals_to_string' (intervals.c:2267):
      ;; "Give STRING the properties of BUFFER from POSITION to LENGTH."
      ;;
      ;; "The C follows its `copy_intervals' with `set_interval_object
      ;; (interval_copy, string)'" - the root is made to point at the
      ;; string. That is done here too, and is safe because
      ;; `set-interval-object!' holds a string *weakly*: were it strong,
      ;; the tree - which is the value of a weak table keyed by that
      ;; string - would root its own key and neither would ever be
      ;; collected.
      ;;--------------------------------------------------------------
      (let ((interval-copy (copy-intervals (buffer-intervals buffer)
                                           position length)))
        (if interval-copy
            (begin
              (set-interval-object! interval-copy string)
              (set!string-intervals string interval-copy)))
        interval-copy))

    (define (graft-intervals-into-buffer source position length buffer inherit)
      ;; GNU Emacs's `graft_intervals_into_buffer' (intervals.c:1566):
      ;; "Insert the intervals of SOURCE into BUFFER at POSITION. LENGTH
      ;; is the length of the text in SOURCE."
      ;;
      ;; SOURCE is the tree of the string that was inserted, or #f for
      ;; text that carries none. The text itself is already in the buffer;
      ;; this is the properties catching up with it.
      ;;--------------------------------------------------------------
      (let ((tree (buffer-intervals buffer)))
        (if (not source)
            ;; "If the new text has no properties, then with inheritance
            ;; it becomes part of whatever interval it was inserted into.
            ;; To prevent inheritance, we must clear out the properties
            ;; of the newly inserted text."
            (begin
              (if (and (not inherit) tree (> length 0))
                  (%clear-interval-properties position (+ position length) '()
                                              buffer (find-interval tree position)))
              ;; "Shouldn't be necessary. --Stef"
              ;;
              ;; **It is `buffer_balance_intervals`, which re-reads the
              ;; buffer's root** - the C's three lines are
              ;; `i = buffer_intervals (b); if (i) set_buffer_intervals (b,
              ;; balance_an_interval (i))'. Balancing the TREE this
              ;; function read at its top is not the same thing: the clear
              ;; above splits the root (`set_text_properties_1` splits at
              ;; START), so that node can be an interior interval by the
              ;; time this runs - and making the *buffer's* root an
              ;; interior node silently discards every interval outside
              ;; its subtree. Measured on `*Completions*`: a fill that
              ;; ends with an insertion at `point-min` left a 146-character
              ;; buffer with an interval tree totalling 41, and the next
              ;; whole-buffer delete of it never terminated
              ;; (`adjust_intervals_for_deletion` cannot make progress
              ;; against a tree that does not cover the text).
              (let ((root (buffer-intervals buffer)))
                (if root
                    (set!buffer-intervals buffer (balance-an-interval root))))
              #f)
            (if (= (buffer-text-length (text-editor-text buffer)) length)
                ;; "The inserted text constitutes the whole buffer, so
                ;; simply copy over the interval structure." The C then
                ;; re-states the root's position - `buffer_intervals
                ;; (buffer)->position = BUF_BEG (buffer)' - because the
                ;; tree it just copied came from a *string*, whose
                ;; positions are offsets from 0.
                (begin
                  (set!buffer-intervals buffer (reproduce-tree-object source buffer))
                  (set!interval-position (buffer-intervals buffer)
                                         (object-beg-position buffer))
                  #f)
                (let* ((tree (if tree tree (create-root-interval buffer)))
                       ;; "Insertion is now at beginning of UNDER. The
                       ;; inserted text `sticks' to the interval UNDER,
                       ;; which means it gets those properties. The
                       ;; properties of under are the result of
                       ;; adjust_intervals_for_insertion, so stickiness has
                       ;; already been taken care of."
                       (under (find-interval tree position)))
                  ;; "Here for insertion in the middle of an interval.
                  ;; Split off an equivalent interval to the right, then
                  ;; don't bother with it any more."
                  (if (> position (interval-position under))
                      (let ((end-unchanged
                             (split-interval-left
                              under (- position (interval-position under)))))
                        (copy-properties under end-unchanged)
                        (set!interval-position under position)))
                  ;; "OVER is the interval we are copying from next.
                  ;; OVER_USED says how many characters' worth of OVER
                  ;; have already been copied into target intervals.
                  ;; UNDER is the next interval in the target."
                  (let loop ((over (find-interval source (interval-start-pos source)))
                             (under under)
                             (over-used 0))
                    (if (not over)
                        (if (buffer-intervals buffer)
                            (set!buffer-intervals
                             buffer (balance-an-interval (buffer-intervals buffer))))
                        (let ((this (if (< (- (interval-length over) over-used)
                                           (interval-length under))
                                        ;; "If UNDER is longer than OVER, split it."
                                        (let ((this (split-interval-left
                                                     under
                                                     (- (interval-length over)
                                                        over-used))))
                                          (copy-properties under this)
                                          this)
                                        under)))
                          ;; "THIS is now the interval to copy or merge
                          ;; into. OVER covers all of it."
                          (if inherit
                              (merge-properties over this)
                              (copy-properties over this))
                          (if (= (interval-length this)
                                 (- (interval-length over) over-used))
                              ;; "If THIS and OVER end at the same place,
                              ;; advance OVER to a new source interval."
                              (loop (next-interval over) (next-interval this) 0)
                              ;; "Otherwise just record that more of OVER
                              ;; has been used."
                              (loop over
                                    (next-interval this)
                                    (+ over-used (interval-length this))))))))))))

    ;; Install the seam the engine calls on every edit. `intervals.c' is
    ;; called from `insdel.c' directly in C; here the engine cannot import
    ;; this library (this library imports the engine), so it calls
    ;; whatever this parameter holds, and what it holds is
    ;; `offset-intervals'. See `*text-property-offset-function*'.
    (*text-property-offset-function*
     (lambda (buffer start length) (offset-intervals buffer start length)))

    ;; The other half of the same edge: `replace_range` grafts the *new*
    ;; text's own tree into the buffer once, where an insert and a delete
    ;; would each bring their own - and `insert_from_string_1` grafts the
    ;; inserted string's, which is the C's `string_intervals (string)`.
    ;; The argument is the text and not its tree, so that
    ;; `string-intervals` - intervals.c's own reader, and this library's -
    ;; is what finds it.
    ;;
    ;; **A code-point list is the C's null tree**, which is the branch
    ;; that clears the new text's properties when INHERIT is false. That
    ;; is this tree's own case and Emacs has none: a Scheme string cannot
    ;; hold a byte character, so a file whose bytes no charset can read
    ;; arrives as a list (see `insert-from-string-1`).
    (*graft-intervals-function*
     (lambda (text position length buffer inherit)
       (graft-intervals-into-buffer (if (string? text) (string-intervals text) #f)
                                    position length buffer inherit)))

    ))
