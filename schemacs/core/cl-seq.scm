(define-library (schemacs core cl-seq)
  ;; This library mirrors GNU Emacs's `lisp/emacs-lisp/cl-seq.el' - the
  ;; Common Lisp sequence functions `cl-lib' renames. It carries the
  ;; four the cc-mode language constants are built with,
  ;; `c-filter-ops' (`cc-langs.el:214') and the `c--*' helpers in
  ;; `cc-defs.el' (`c--set-difference', `c--intersection',
  ;; `c--delete-duplicates'): `cl-set-difference', `cl-intersection',
  ;; `cl-delete-duplicates' and the `cl-member' they are built on; the
  ;; three `dired-aux.el' searches its compression rules with,
  ;; `cl-find', `cl-find-if' and the `cl-position' `cl-find' is
  ;; defined over; and the set and list helpers `magit-section.el'
  ;; needs (`cl-union', `cl-adjoin' with its `cl--adjoin', and the
  ;; `-if-not' twins of `cl-find-if' and `cl-remove-if').
  ;;
  ;; **`cl-adjoin' is placed here against its file.** Emacs has it in
  ;; `cl-lib.el' and its worker `cl--adjoin' in `cl-seq.el'; that
  ;; worker is built on this library's `cl-member' and keyword parser,
  ;; so putting `cl-adjoin' in `cl-lib.scm' would make `cl-lib' depend
  ;; on `cl-seq' while `cl-union' (here) depends on `cl-adjoin' - a
  ;; cycle. Both live here, and `cl-lib.scm' imports them.
  ;;
  ;; **Which of these Emacs actually calls.** `cc-defs.el''s macros
  ;; test `(fboundp 'set-difference)'; measured on Emacs 31.1 with
  ;; `cl-lib' loaded it is nil (`cl-set-difference' is the fboundp one),
  ;; so the `cl-' spellings are the code paths behind the `c--*'
  ;; macros, and they are what is ported.
  ;
  ;; **The algorithms are `cl-seq.el''s, including two quirks that look
  ;; like bugs and are not ours to fix:**
  ;;
  ;;   * the default test is `eql' (`cl--check-test-nokey'), which in
  ;;     Scheme is `eqv?' - so two `equal' strings are *not* duplicates
  ;;     unless they are the same object, which is exactly what Emacs
  ;;     does, and `c--delete-duplicates' without a `:test' relies on
  ;;     it;
  ;;   * `cl-set-difference' and `cl-intersection' take the `memq' path
  ;;     when no keyword was given and the element is not a number
  ;;     (`(or cl-keys (numberp (car list)))'), and `cl-member''s own
  ;;     no-keyword default is `memql'. Numbers therefore compare by
  ;;     value on both paths where strings and other objects compare by
  ;;     identity on the `memq' path.
  ;;
  ;; `cl-intersection''s result is in the *reverse* of LIST2's order -
  ;; no `nreverse', as `cl-seq.el:896' has none - and `cl-delete-
  ;; duplicates' keeps the last of a run of duplicates (the first with
  ;; `:from-end'). Both are measured, not assumed.
  ;;
  ;; **A `:test` is a procedure.** Emacs's cl-lib accepts the *symbol* of
  ;; one (`:test 'string-equal`) and `funcall`s it through the obarray;
  ;; a symbol is not applicable here, so the ported call passes the
  ;; procedure itself, which is how the translated `cc-langs.el` VALs
  ;; are written.
  ;;
  ;; **Not carried, each because nothing here uses it:** `:start',
  ;; `:end', `:if' and `:if-not' (the three functions accept them in
  ;; Emacs; a call with one signals a clear error here rather than
  ;; silently ignoring it), the vector/string arms of `cl-delete-
  ;; duplicates', and `cl-member''s `:if'/`:if-not'. `cl-delete-
  ;; duplicates' is non-destructive here although Emacs's is not: a
  ;; Scheme quoted list need not be mutable, and no caller in the tree
  ;; observes the mutation.

  (import (scheme base)
          ;; `list-head' is `cl-remove''s `:count' selection - R7RS has
          ;; `list-tail' but no counterpart for the front of a list.
          (only (guile) list-head hash-clear! while)
          ;; `length' and `elt' are `fns.c`'s, and `cl--position`'s
          ;; non-list arm reads a sequence through them; `%assq' and
          ;; `%assoc' are the Emacs-faithful association walks
          ;; `cl-assoc` falls back to when no keyword was given.
          (only (schemacs fns) elt %length nthcdr %assq %assoc rassq
                             copy-sequence clrhash))

  (export cl-member cl-assoc cl-rassoc cl-subsetp
          cl-set-difference cl-intersection cl-delete-duplicates
          cl-position cl-find cl-find-if cl-find-if-not
          cl-adjoin cl--adjoin cl-union
          cl-substitute cl-nsubstitute
          cl-count cl-count-if cl-count-if-not cl-mismatch
          cl-set-exclusive-or
          cl-every cl-some cl-remove cl-delete cl-remove-if cl-remove-if-not
          cl-remove-duplicates
          clrhash)

  (begin

    (define-record-type <cl-sequence-keys>
      (%make-cl-sequence-keys test test-not key if-proc if-not start end
                              from-end count)
      cl-sequence-keys?
      (test cl-sequence-keys-test)
      (test-not cl-sequence-keys-test-not)
      (key cl-sequence-keys-key)
      (if-proc cl-sequence-keys-if)
      (if-not cl-sequence-keys-if-not)
      (start cl-sequence-keys-start)
      (end cl-sequence-keys-end)
      (from-end cl-sequence-keys-from-end)
      (count cl-sequence-keys-count))

    (define (%cl-parse-keywords keys allowed)
      ;; `cl--parsing-keywords' (`cl-seq.el:50') for the keys these
      ;; functions read. ALLOWED is the list of keyword symbols the
      ;; caller reads; any other keyword is Emacs's "Bad keyword
      ;; argument %s". A `:test-not' or `:if-not' sets the positive
      ;; slot and the `-not' flag, as the macro does.
      ;;
      ;; **The first occurrence of a keyword wins.** Emacs's macro reads
      ;; each slot with `(car (cdr (memq ',var cl-keys)))', and `memq'
      ;; finds the first; a later duplicate is ignored. `cl-substitute'
      ;; depends on it: it prepends its own `:count'/`:start' to the
      ;; caller's keyword list, and the caller's pair is then the one
      ;; that would win if this were later-wins.
      ;;--------------------------------------------------------------
      (let loop ((rest keys) (seen '())
                 (test #f) (test-not #f) (key #f)
                 (if-proc #f) (if-not #f)
                 (start #f) (end #f) (from-end #f) (count #f))
        (if (null? rest)
            (%make-cl-sequence-keys test test-not key if-proc if-not
                                    start end from-end count)
            (let ((k (car rest)))
              (unless (memq k allowed)
                (error "Bad keyword argument ~a" k))
              (unless (pair? (cdr rest))
                (error "Bad keyword argument ~a" k))
              (if (memq k seen)
                  (loop (cddr rest) seen test test-not key if-proc if-not
                        start end from-end count)
                  (let ((v (cadr rest))
                        (seen (cons k seen)))
                    (case k
                      ((:test) (loop (cddr rest) seen v test-not key if-proc
                                     if-not start end from-end count))
                      ((:test-not) (loop (cddr rest) seen v #t key if-proc
                                         if-not start end from-end count))
                      ((:key) (loop (cddr rest) seen test test-not v if-proc
                                    if-not start end from-end count))
                      ((:if) (loop (cddr rest) seen test test-not key v if-not
                                   start end from-end count))
                      ((:if-not) (loop (cddr rest) seen test test-not key
                                       v #t start end from-end count))
                      ((:start) (loop (cddr rest) seen test test-not key
                                      if-proc if-not v end from-end count))
                      ((:end) (loop (cddr rest) seen test test-not key
                                    if-proc if-not start v from-end count))
                      ((:from-end) (loop (cddr rest) seen test test-not key
                                         if-proc if-not start end v count))
                      ((:count) (loop (cddr rest) seen test test-not key
                                      if-proc if-not start end from-end v)))))))))

    (define (%cl-check-key keys x)
      ;; `cl--check-key' (`cl-seq.el:80'): the `:key' function applied.
      (if (cl-sequence-keys-key keys)
          ((cl-sequence-keys-key keys) x)
          x))

    (define (%cl-check-test-nokey keys item x)
      ;; `cl--check-test-nokey' (`cl-seq.el:84'): the `:test' or `:if'
      ;; function's answer, negated for the `-not' spellings; with
      ;; neither, Emacs's `eql' - `eqv?' here.
      (let ((test (cl-sequence-keys-test keys))
            (if-proc (cl-sequence-keys-if keys)))
        (cond (test (eq? (not (test item x))
                         (cl-sequence-keys-test-not keys)))
              (if-proc (eq? (not (if-proc x))
                            (cl-sequence-keys-if-not keys)))
              (else (eqv? item x)))))

    (define (%cl-check-test keys item x)
      ;; `cl--check-test' (`cl-seq.el:92').
      (%cl-check-test-nokey keys item (%cl-check-key keys x)))

    (define (cl-member item list . keys)
      ;; GNU Emacs's `cl-member' (`cl-seq.el:740'): "Find the first
      ;; occurrence of ITEM in LIST. Return the sublist of LIST whose
      ;; car is ITEM."
      ;;
      ;; With no keyword the C falls to `memql' - `memv' here - where
      ;; every other function on this page takes the `memq' path; both
      ;; answer the same for symbols and numbers and #f for two equal
      ;; strings, which is the behaviour the language constants are
      ;; built against.
      ;;--------------------------------------------------------------
      (if (pair? keys)
          (let ((parsed (%cl-parse-keywords keys '(:test :test-not :key
                                                   :if :if-not))))
            (let loop ((rest list))
              (cond ((null? rest) #f)
                    ((%cl-check-test parsed item (car rest)) rest)
                    (else (loop (cdr rest))))))
          (memv item list)))

    (define (cl-subsetp list1 list2 . cl-keys)
      ;; GNU Emacs's `cl-subsetp' (`cl-seq.el:992'): "Return true if
      ;; LIST1 is a subset of LIST2."
      ;;
      ;; The C's three open arms are `equal' on the two lists before any
      ;; keyword is read, which is why a `:test' cannot make equal
      ;; lists unequal; the rest walks LIST1 with `cl-member'. It
      ;; applies `:key' to the element *and* hands `cl-keys' to
      ;; `cl-member', so the key runs twice - Emacs's own shape.
      ;;--------------------------------------------------------------
      (cond ((null? list1) #t)
            ((null? list2) #f)
            ((equal? list1 list2) #t)
            (else
             (let ((parsed (%cl-parse-keywords cl-keys '(:test :test-not :key))))
               (let loop ((rest list1))
                 (cond ((null? rest) #t)
                       ((apply cl-member (%cl-check-key parsed (car rest))
                               list2 cl-keys)
                        (loop (cdr rest)))
                       (else #f)))))))

    (define (cl-assoc item alist . cl-keys)
      ;; GNU Emacs's `cl-assoc' (`cl-seq.el:795'): "Find the first item
      ;; whose car matches ITEM in LIST." With no keyword the C falls to
      ;; `(assq item alist)' - `(assoc item alist)' for a non-fixnum
      ;; number - and both walks step over a non-cons element.
      ;;--------------------------------------------------------------
      (if (pair? cl-keys)
          (let ((parsed (%cl-parse-keywords cl-keys '(:test :test-not :key
                                                      :if :if-not))))
            (let loop ((alist alist))
              (cond ((or (not alist) (null? alist)) #f)
                    ((or (not (pair? (car alist)))
                         (not (%cl-check-test parsed item (car (car alist)))))
                     (loop (cdr alist)))
                    (else (car alist)))))
          (if (and (number? item) (not (integer? item)))
              (%assoc item alist)
              (%assq item alist))))

    (define (cl-rassoc item alist . cl-keys)
      ;; GNU Emacs's `cl-rassoc' (`cl-seq.el:831'): "Find the first item
      ;; whose cdr matches ITEM in LIST." A number ITEM takes the
      ;; keyword walk even with no keywords, because `(rassq 3.0 ...)'
      ;; could not find a float the way `eql' does; the keyword-less
      ;; walk with no keywords compares with `eql' (`eqv?' here), which
      ;; is what `rassoc' does in Emacs for numbers.
      ;;--------------------------------------------------------------
      (if (or (pair? cl-keys) (number? item))
          (let ((parsed (%cl-parse-keywords cl-keys '(:test :test-not :key
                                                      :if :if-not))))
            (let loop ((alist alist))
              (cond ((or (not alist) (null? alist)) #f)
                    ((or (not (pair? (car alist)))
                         (not (%cl-check-test parsed item (cdr (car alist)))))
                     (loop (cdr alist)))
                    (else (car alist)))))
          (rassq item alist)))

    (define (cl-set-difference list1 list2 . keys)
      ;; GNU Emacs's `cl-set-difference' (`cl-seq.el:931'): "Combine
      ;; LIST1 and LIST2 using a set-difference operation. The resulting
      ;; list contains all items that appear in LIST1 but not LIST2."
      ;;--------------------------------------------------------------
      ;; Emacs's nil is this tree's `#f` as well as its `'()`, and a
      ;; caller may hand either (`c-font-lock-declarators' hands the
      ;; `c-typedef' property, which is `#f' until a typedef has been
      ;; seen). Normalise both before the walk.
      (let ((list1 (if (pair? list1) list1 '()))
            (list2 (if (pair? list2) list2 '())))
        (if (or (null? list1) (null? list2))
            list1
            (let ((parsed (%cl-parse-keywords keys '(:test :test-not :key))))
            (let loop ((rest list1) (res '()))
              (cond ((null? rest) (reverse res))
                    ((if (or (pair? keys) (number? (car rest)))
                         (apply cl-member (%cl-check-key parsed (car rest))
                                list2 keys)
                         (memq (car rest) list2))
                     (loop (cdr rest) res))
                    (else (loop (cdr rest) (cons (car rest) res)))))))))

    (define (cl-intersection list1 list2 . keys)
      ;; GNU Emacs's `cl-intersection' (`cl-seq.el:896'): "Combine LIST1
      ;; and LIST2 using a set-intersection operation."
      ;;
      ;; Emacs walks the *shorter* list and accumulates with `push',
      ;; never reversing, so the answer is in the reverse of that list's
      ;; order. Measured: `(cl-intersection '("a" "b" "c") '("b" "c"
      ;; "d"))' is `("c" "b")'.
      ;;--------------------------------------------------------------
      (and (pair? list1) (pair? list2)
           (if (equal? list1 list2)
               list1
               (let ((parsed (%cl-parse-keywords keys '(:test :test-not
                                                        :key))))
                 (if (>= (length list1) (length list2))
                     #f
                     (let ((tmp list1))
                       (set! list1 list2)
                       (set! list2 tmp)))
                 (let loop ((rest list2) (res '()))
                   (cond ((null? rest) res)
                         ((if (or (pair? keys) (number? (car rest)))
                              (apply cl-member (%cl-check-key parsed
                                                              (car rest))
                                     list1 keys)
                              (memq (car rest) list1))
                          (loop (cdr rest) (cons (car rest) res)))
                         (else (loop (cdr rest) res))))))))

    (define (cl-delete-duplicates seq . keys)
      ;; GNU Emacs's `cl-delete-duplicates' (`cl-seq.el:369'): "Remove
      ;; all duplicate elements from SEQ."
      ;;
      ;; The answer is Emacs's: without `:from-end' the *last* of a run
      ;; of duplicates survives, in its place in the order; with it the
      ;; first. `:start'/`:end'/`:if'/`:if-not' are not carried (see
      ;; this library's header).
      ;;--------------------------------------------------------------
      (unless (list? seq)
        (error "`cl-delete-duplicates' here takes a list, not ~a" seq))
      (let ((parsed (%cl-parse-keywords keys '(:test :test-not :key
                                               :from-end))))
        (when (or (cl-sequence-keys-start parsed)
                  (cl-sequence-keys-end parsed)
                  (cl-sequence-keys-if parsed)
                  (cl-sequence-keys-if-not parsed))
          (error "`cl-delete-duplicates': :start/:end/:if/:if-not are not carried"))
        (let loop ((rest seq) (out '()))
          (cond ((null? rest) (reverse out))
                ((%cl-delete-duplicates-present?
                  parsed (%cl-check-key parsed (car rest))
                  (if (cl-sequence-keys-from-end parsed)
                      (reverse out)       ; already-emitted elements
                      (cdr rest)))
                 (loop (cdr rest) out))
                (else (loop (cdr rest) (cons (car rest) out)))))))

    (define (%cl-delete-duplicates-present? keys item candidates)
      ;; Does ITEM match any of CANDIDATES - the direction Emacs's
      ;; `cl--position' scan asks, with the same `cl--check-test'.
      ;;--------------------------------------------------------------
      (let loop ((rest candidates))
        (cond ((null? rest) #f)
              ((%cl-check-test keys item (car rest)) #t)
              (else (loop (cdr rest))))))

    (define (%cl-position keys item seq start end from-end)
      ;; `cl--position' (`cl-seq.el'): "Find the first occurrence of
      ;; ITEM in SEQ." The C reads the `cl-*' keyword variables the
      ;; caller's `cl--parsing-keywords' bound; here the parsed keys
      ;; travel as the first argument, as `%cl-delete-duplicates-
      ;; present?' above takes them.
      ;;
      ;; The list arm stops at the *last* match under `:from-end' - the
      ;; C's loop condition `(or (null res) from-end)' - which is why
      ;; `res' is overwritten rather than returned on sight.
      ;;--------------------------------------------------------------
      (if (pair? seq)
          (let loop ((p (nthcdr start seq)) (i start) (res #f))
            (if (and (pair? p)
                     (or (not end) (< i end))
                     (or (not res) from-end))
                (loop (cdr p) (+ i 1)
                      (if (%cl-check-test keys item (car p)) i res))
                res))
          (begin
            (unless end (set! end (%length seq)))
            (if from-end
                (let loop ((e (- end 1)))
                  (cond ((< e start) #f)
                        ((%cl-check-test keys item (elt seq e)) e)
                        (else (loop (- e 1)))))
                (let loop ((s start))
                  (cond ((>= s end) #f)
                        ((%cl-check-test keys item (elt seq s)) s)
                        (else (loop (+ s 1)))))))))

    (define (cl-position item seq . cl-keys)
      ;; GNU Emacs's `cl-position' (`cl-seq.el'): "Find the first
      ;; occurrence of ITEM in SEQ. Return the index of the matching
      ;; item, or nil if not found."
      ;;--------------------------------------------------------------
      (let ((keys (%cl-parse-keywords
                   cl-keys
                   '(:test :test-not :key :if :if-not :start :end :from-end))))
        (%cl-position keys item seq
                      (or (cl-sequence-keys-start keys) 0)
                      (cl-sequence-keys-end keys)
                      (cl-sequence-keys-from-end keys))))

    (define (%cl-copy-sequence seq)
      ;; `copy-sequence` (`fns.c`): a new list, string or vector with
      ;; SEQ's elements.
      (cond ((string? seq) (string-copy seq))
            ((vector? seq) (vector-copy seq))
            (else (copy-sequence seq))))

    (define (%cl-set-elt! seq index value)
      ;; `(setf (elt SEQ INDEX) VALUE)' for the three sequences
      ;; `cl-nsubstitute' walks. A string here is always a fresh copy,
      ;; so `string-set!' is allowed; Emacs stores a character code, so
      ;; an integer VALUE is converted.
      (cond ((vector? seq) (vector-set! seq index value))
            ((pair? seq) (set-car! (list-tail seq index) value))
            (else
             (string-set! seq index
                          (if (char? value) value (integer->char value))))))

    (define (cl-nsubstitute new old seq . cl-keys)
      ;; GNU Emacs's `cl-nsubstitute' (`cl-seq.el:464'): "Substitute NEW
      ;; for OLD in SEQ. This is a destructive function; it reuses the
      ;; storage of SEQ whenever possible."
      ;;
      ;; A string is converted to a vector, substituted and converted
      ;; back (Emacs's `string-to-vector' then `concat'), so the
      ;; caller's string is untouched; lists and vectors are modified in
      ;; place.
      ;;
      ;; **Emacs's list walk is chosen when FROM-END is nil or COUNT
      ;; exceeds half the sequence, and it walks forward either way.**
      ;; A list with `:from-end t' and a large COUNT is therefore
      ;; substituted from the front, where a vector substitutes from the
      ;; end. That is measured Emacs behaviour and is copied, not
      ;; corrected. Equivalence of OLD and NEW is Emacs's `eq', spelled
      ;; `eqv?' here (the file's `eql').
      ;;--------------------------------------------------------------
      (let* ((keys (%cl-parse-keywords
                    cl-keys
                    '(:test :test-not :key :if :if-not :count
                      :start :end :from-end)))
             (start (or (cl-sequence-keys-start keys) 0))
             (from-end (cl-sequence-keys-from-end keys))
             (stringp (string? seq))
             ;; Emacs's `string-to-vector' answers character *codes*, and
             ;; its `eql' test compares the caller's `?x' (an integer)
             ;; against those; a vector of Guile characters would not
             ;; match. (`elt' on a string in `fns.scm' answers codes for
             ;; the same reason.)
             (work (if stringp
                       (list->vector
                        (map char->integer (string->list seq)))
                       seq))
             (len (%length work))
             (count (or (cl-sequence-keys-count keys) len)))
        (unless (or (eqv? old new) (<= count 0))
          (if (and (list? work)
                   (or (not from-end) (> count (quotient len 2))))
              (let ((p (nthcdr start work))
                    (end (- (or (cl-sequence-keys-end keys) len) start))
                    (left count))
                (let loop ()
                  (when (and (pair? p) (> end 0) (> left 0))
                    (when (%cl-check-test keys old (car p))
                      (set-car! p new)
                      (set! left (- left 1)))
                    (set! p (cdr p))
                    (set! end (- end 1))
                    (loop))))
              (let ((end (or (cl-sequence-keys-end keys) len)))
                (if from-end
                    (let loop ((e end) (left count))
                      (when (and (< start e) (> left 0))
                        (let ((e (- e 1)))
                          (if (%cl-check-test keys old (elt work e))
                              (begin (%cl-set-elt! work e new)
                                     (loop e (- left 1)))
                              (loop e left)))))
                    (let loop ((i start) (left count))
                      (when (and (< i end) (> left 0))
                        (if (%cl-check-test keys old (elt work i))
                            (begin (%cl-set-elt! work i new)
                                   (loop (+ i 1) (- left 1)))
                            (loop (+ i 1) left))))))))
        (if stringp
            (list->string
             (map (lambda (x) (if (char? x) x (integer->char x)))
                  (vector->list work)))
            work)))

    (define (cl-substitute new old seq . cl-keys)
      ;; GNU Emacs's `cl-substitute' (`cl-seq.el:419'):
      ;; "Substitute NEW for OLD in SEQ. This is a non-destructive
      ;; function; it makes a copy of SEQ if necessary to avoid
      ;; corrupting the original SEQ."
      ;;
      ;; The work is `cl-nsubstitute', as Emacs's is, and the keyword
      ;; list is passed through after `:count' and `:start' - so a
      ;; caller-supplied one of those wins in `%cl-parse-keywords''s
      ;; later-wins walk. Emacs's duplicate-keyword behaviour, measured:
      ;; `(cl-substitute 'x 'a '(a b a a) :start 1 :end 3 :count 2)' is
      ;; `(a b x a)'.
      ;;--------------------------------------------------------------
      (let* ((keys (%cl-parse-keywords
                    cl-keys
                    '(:test :test-not :key :if :if-not :count
                      :start :end :from-end)))
             (start (or (cl-sequence-keys-start keys) 0))
             (end (cl-sequence-keys-end keys))
             (from-end (cl-sequence-keys-from-end keys))
             (count (or (cl-sequence-keys-count keys) (%length seq)))
             (i (if (<= count 0)
                    #f
                    (%cl-position keys old seq start end #f))))
        (if (not i)
            seq
            (let ((copy (%cl-copy-sequence seq)))
              (unless from-end
                (%cl-set-elt! copy i new)
                (set! i (+ i 1))
                (set! count (- count 1)))
              (apply cl-nsubstitute new old copy
                     (append (list ':count count ':start i) cl-keys))))))

    (define (cl-find item seq . cl-keys)
      ;; GNU Emacs's `cl-find' (`cl-seq.el:520'): "Find the first
      ;; occurrence of ITEM in SEQ. Return the matching ITEM, or nil if
      ;; not found."
      ;;
      ;; The answer is the element at the index `cl-position' found;
      ;; index 0 is a real index, so the `and' is Scheme's #f test, as
      ;; in the C's own `(and pos (elt seq pos))'.
      ;;--------------------------------------------------------------
      (let ((pos (apply cl-position item seq cl-keys)))
        (and pos (elt seq pos))))

    (define (cl-find-if pred list . cl-keys)
      ;; GNU Emacs's `cl-find-if' (`cl-seq.el:530'): "Find the first
      ;; item satisfying PREDICATE in SEQ."
      ;;
      ;; Emacs passes `#'funcall' as the test, which calls PREDICATE
      ;; with the element; a Scheme procedure is applicable, so the
      ;; equivalent test is this lambda (`eval.scm''s funcall rule).
      ;;--------------------------------------------------------------
      (apply cl-find pred list ':test (lambda (f x) (f x)) cl-keys))

    (define (cl-find-if-not pred list . cl-keys)
      ;; GNU Emacs's `cl-find-if-not' (`cl-seq.el:539'): "Find the
      ;; first item not satisfying PREDICATE in SEQ." The `:test-not'
      ;; spelling of `cl-find-if' above.
      ;;--------------------------------------------------------------
      (apply cl-find pred list ':test-not (lambda (f x) (f x)) cl-keys))

    (define (cl-adjoin item list . keys)
      ;; GNU Emacs's `cl-adjoin' (`cl-lib.el:503'): "Return ITEM
      ;; consed onto the front of LIST only if it's not already there."
      ;;
      ;; **Placement departure**: `cl-adjoin' is `cl-lib.el''s, and it
      ;; calls `cl--adjoin' (`cl-seq.el:788'), which is built on this
      ;; library's `cl-member' and keyword parser. Both live here so
      ;; that `cl-lib.scm''s `cl-pushnew' can import them: `cl-lib' is
      ;; above `cl-seq', and the other direction would be a cycle.
      ;;
      ;; The test for the no-keyword path is Emacs's: a *number* item
      ;; takes the `member' (`equal') path, everything else the `memq'
      ;; path (so two equal strings are not the same item).
      ;;--------------------------------------------------------------
      (cond ((or (equal? keys '(:test eq))
                 (and (null? keys) (not (number? item))))
             (if (memq item list) list (cons item list)))
            ((or (equal? keys '(:test equal)) (null? keys))
             (if (member item list) list (cons item list)))
            (else (apply cl--adjoin item list keys))))

    (define (cl--adjoin item list . cl-keys)
      ;; GNU Emacs's `cl--adjoin' (`cl-seq.el:788'): parse `:key',
      ;; apply it to ITEM, then ask `cl-member' with the caller's full
      ;; keyword list - Emacs passes `cl-keys' through unmodified,
      ;; because `cl-member' parses them again.
      ;;--------------------------------------------------------------
      (let ((parsed (%cl-parse-keywords cl-keys '(:test :test-not :key))))
        (if (apply cl-member (%cl-check-key parsed item) list cl-keys)
            list
            (cons item list))))

    (define (cl-union list1 list2 . cl-keys)
      ;; GNU Emacs's `cl-union' (`cl-seq.el:861'): "Combine LIST1 and
      ;; LIST2 using a set-union operation. The resulting list contains
      ;; all items that appear in either LIST1 or LIST2."
      ;;
      ;; Emacs walks the *shorter* list onto the longer one (swapping
      ;; when LIST1 is shorter) and, without a keyword, uses `memq'
      ;; unless the element is a number - the same two-path quirk as
      ;; `cl-set-difference' and `cl-intersection'.
      ;;--------------------------------------------------------------
      (let ((list1 (if (pair? list1) list1 '()))
            (list2 (if (pair? list2) list2 '())))
        (cond ((null? list1) list2)
              ((null? list2) list1)
              ((and (null? cl-keys) (equal? list1 list2)) list1)
              (else
               (unless (>= (length list1) (length list2))
                 (let ((tmp list1))
                   (set! list1 list2)
                   (set! list2 tmp)))
               (let loop ((rest list2))
                 (if (null? rest)
                     list1
                     (begin
                       (set! list1
                             (if (or (pair? cl-keys) (number? (car rest)))
                                 (apply cl-adjoin (car rest) list1 cl-keys)
                                 (if (memq (car rest) list1)
                                     list1
                                     (cons (car rest) list1))))
                       (loop (cdr rest)))))))))

    (define (cl-count item seq . cl-keys)
      ;; GNU Emacs's `cl-count' (`cl-seq.el:597'): "Count the number of
      ;; occurrences of ITEM in SEQ." The C's `while' pops a list or
      ;; indexes a vector/string; the list walk steps a local `s'.
      ;;--------------------------------------------------------------
      (let ((keys (%cl-parse-keywords cl-keys
                                      '(:test :test-not :key :if :if-not
                                        :start :end))))
        (let ((start (or (cl-sequence-keys-start keys) 0))
              (end (cl-sequence-keys-end keys))
              (count 0))
          (or end (set! end (%length seq)))
          (let ((s (if (pair? seq) (nthcdr start seq) #f)))
            (while (< start end)
              (let ((x (if (pair? seq)
                           (let ((v (car s)))
                             (set! s (cdr s))
                             v)
                           (elt seq start))))
                (if (%cl-check-test keys item x)
                    (set! count (+ count 1))))
              (set! start (+ start 1))))
          count)))

    (define (cl-count-if pred list . cl-keys)
      ;; GNU Emacs's `cl-count-if' (`cl-seq.el:613'): "Count the number
      ;; of items satisfying PREDICATE in SEQ."
      ;;--------------------------------------------------------------
      (apply cl-count pred list ':test (lambda (f x) (f x)) cl-keys))

    (define (cl-count-if-not pred list . cl-keys)
      ;; GNU Emacs's `cl-count-if-not' (`cl-seq.el:621'): "Count the
      ;; number of items not satisfying PREDICATE in SEQ."
      ;;--------------------------------------------------------------
      (apply cl-count pred list ':test-not (lambda (f x) (f x)) cl-keys))

    (define (cl-mismatch seq1 seq2 . cl-keys)
      ;; GNU Emacs's `cl-mismatch' (`cl-seq.el:629'): "Compare SEQ1 with
      ;; SEQ2, return index of first mismatching element. Return nil if
      ;; the sequences match. If one sequence is a prefix of the other,
      ;; the return value indicates the end of the shorter sequence."
      ;;--------------------------------------------------------------
      (let loop ((rest cl-keys) (seen '())
                 (test #f) (test-not #f) (key #f) (from-end #f)
                 (start1 #f) (end1 #f) (start2 #f) (end2 #f))
        (if (null? rest)
            (let* ((allowed '(:test :test-not :key :from-end
                              :start1 :end1 :start2 :end2))
                   (keys (%make-cl-sequence-keys
                          test test-not key #f #f
                          start1 end1 from-end #f))
                   (start1 (or start1 0))
                   (start2 (or start2 0)))
              (or end1 (set! end1 (%length seq1)))
              (or end2 (set! end2 (%length seq2)))
              (let ((check-match
                     (lambda (x y)
                       (let ((kx (%cl-check-key keys x))
                             (ky (%cl-check-key keys y)))
                         (if test
                             (eq? (not (test kx ky)) test-not)
                             (eqv? kx ky))))))
                (if from-end
                    (begin
                      (while (and (< start1 end1) (< start2 end2)
                                  (check-match (elt seq1 (- end1 1))
                                               (elt seq2 (- end2 1))))
                        (set! end1 (- end1 1))
                        (set! end2 (- end2 1)))
                      (and (or (< start1 end1) (< start2 end2))
                           (- end1 1)))
                    (let ((p1 (and (or (null? seq1) (pair? seq1))
                                   (nthcdr start1 seq1)))
                          (p2 (and (or (null? seq2) (pair? seq2))
                                   (nthcdr start2 seq2))))
                      (while (and (< start1 end1) (< start2 end2)
                                  (check-match (if p1 (car p1) (elt seq1 start1))
                                               (if p2 (car p2) (elt seq2 start2))))
                        (set! p1 (and p1 (cdr p1)))
                        (set! p2 (and p2 (cdr p2)))
                        (set! start1 (+ start1 1))
                        (set! start2 (+ start2 1)))
                      (and (or (< start1 end1) (< start2 end2))
                           start1)))))
            (let* ((k (car rest))
                   (rest (cdr rest)))
              (unless (memq k '(:test :test-not :key :from-end
                                :start1 :end1 :start2 :end2))
                (error "Bad keyword argument ~a" k))
              (unless (pair? rest)
                (error "Bad keyword argument ~a" k))
              (let ((v (car rest)) (rest (cdr rest)))
                (if (memq k seen)
                    (loop rest seen test test-not key from-end
                          start1 end1 start2 end2)
                    (let ((seen (cons k seen)))
                      (case k
                        ((:test) (loop rest seen v test-not key from-end
                                       start1 end1 start2 end2))
                        ((:test-not) (loop rest seen test v key from-end
                                           start1 end1 start2 end2))
                        ((:key) (loop rest seen test test-not v from-end
                                      start1 end1 start2 end2))
                        ((:from-end) (loop rest seen test test-not key v
                                           start1 end1 start2 end2))
                        ((:start1) (loop rest seen test test-not key from-end
                                         v end1 start2 end2))
                        ((:end1) (loop rest seen test test-not key from-end
                                       start1 v start2 end2))
                        ((:start2) (loop rest seen test test-not key from-end
                                         start1 end1 v end2))
                        ((:end2) (loop rest seen test test-not key from-end
                                       start1 end1 start2 v))))))))))

    (define (cl-set-exclusive-or list1 list2 . cl-keys)
      ;; GNU Emacs's `cl-set-exclusive-or' (`cl-seq.el:964'): "Combine
      ;; LIST1 and LIST2 using a set-exclusive-or operation. The
      ;; resulting list contains all items appearing in exactly one of
      ;; LIST1, LIST2." The C's nil tests are `null' and `equal' opens.
      ;;--------------------------------------------------------------
      (let ((list1 (if (pair? list1) list1 '()))
            (list2 (if (pair? list2) list2 '())))
        (cond ((null? list1) list2)
              ((null? list2) list1)
              ((equal? list1 list2) '())
              (else
               (append (apply cl-set-difference list1 list2 cl-keys)
                       (apply cl-set-difference list2 list1 cl-keys))))))

    (define (cl-every pred seq . rest)
      ;; GNU Emacs's `cl-every' (`cl-extra.el:227'): "Return true if
      ;; PREDICATE is true of every element of SEQ or SEQs."
      ;;
      ;; Emacs's multiple-sequence arm goes through `cl-map'; this
      ;; library does not carry `cl-map', so the sequences are walked in
      ;; step here and the walk ends with the shortest - which is where
      ;; `cl-map''s does. `wid-edit.el' is the caller that needs this
      ;; function at all.
      ;;--------------------------------------------------------------
      (if (null? rest)
          (if (pair? seq)
              (let loop ((s seq))
                (cond ((null? s) #t)
                      ((pred (car s)) (loop (cdr s)))
                      (else #f)))
              (let loop ((i 0) (n (%length seq)))
                (cond ((>= i n) #t)
                      ((pred (elt seq i)) (loop (+ i 1) n))
                      (else #f))))
          (let loop ((seqs (cons seq rest)))
            (cond ((memq '() seqs) #t)
                  ((apply pred (map car seqs)) (loop (map cdr seqs)))
                  (else #f)))))

    (define (cl-some pred seq . rest)
      ;; GNU Emacs's `cl-some' (`cl-extra.el:214'): "Return true if
      ;; PREDICATE is true of any element of SEQ or SEQs." The answer is
      ;; the first true *value*, not merely t.
      ;;--------------------------------------------------------------
      (if (null? rest)
          (if (pair? seq)
              (let loop ((s seq))
                (if (null? s)
                    #f
                    (let ((v (pred (car s))))
                      (or v (loop (cdr s))))))
              (let loop ((i 0) (n (%length seq)))
                (if (>= i n)
                    #f
                    (let ((v (pred (elt seq i))))
                      (or v (loop (+ i 1) n))))))
          (let loop ((seqs (cons seq rest)))
            (cond ((memq '() seqs) #f)
                  ((apply pred (map car seqs)))
                  (else (loop (map cdr seqs)))))))

    (define (cl-remove item seq . cl-keys)
      ;; GNU Emacs's `cl-remove' (`cl-seq.el:229'): "Remove all
      ;; occurrences of ITEM in SEQ. This is a non-destructive function;
      ;; it makes a copy of SEQ if necessary to avoid corrupting the
      ;; original SEQ."
      ;;
      ;; The list arm, answering a new list where Emacs may share
      ;; structure - the same departure `cl-delete-duplicates' above
      ;; carries. The keywords are the ones the C documents for it:
      ;; `:test', `:test-not', `:key', `:if', `:if-not', `:count',
      ;; `:from-end', `:start' and `:end'. A `:count' removes the first
      ;; COUNT matches in the region, or with `:from-end' the last
      ;; COUNT; everything outside `[START, END)' is kept.
      ;;--------------------------------------------------------------
      (unless (list? seq)
        (error "`cl-remove' here takes a list, not ~a" seq))
      (let ((keys (%cl-parse-keywords cl-keys
                                      '(:test :test-not :key :if :if-not
                                        :count :from-end :start :end))))
        (let* ((len (length seq))
               (count (or (cl-sequence-keys-count keys) len))
               (start (or (cl-sequence-keys-start keys) 0))
               (end (or (cl-sequence-keys-end keys) len)))
          (if (<= count 0)
              seq
              (let* ((matches
                      (let loop ((i start) (rest (nthcdr start seq))
                                 (acc '()))
                        (if (or (null? rest) (>= i end))
                            (reverse acc)
                            (loop (+ i 1) (cdr rest)
                                  (if (%cl-check-test keys item (car rest))
                                      (cons i acc)
                                      acc)))))
                     (chosen (if (cl-sequence-keys-from-end keys)
                                 (list-tail matches
                                            (max 0 (- (length matches)
                                                      count)))
                                 (list-head matches
                                            (min count (length matches))))))
                ;; The walk must step through CHOSEN as the indices
                ;; pass them; comparing with `(car chosen)' every
                ;; position removed only the first match.
                (let loop ((i 0) (rest seq) (out '()) (rem chosen))
                  (cond ((null? rest) (reverse out))
                        ((and (pair? rem) (= i (car rem)))
                         (loop (+ i 1) (cdr rest) out (cdr rem)))
                        (else
                         (loop (+ i 1) (cdr rest)
                               (cons (car rest) out) rem)))))))))

    (define (cl-remove-if pred seq . cl-keys)
      ;; GNU Emacs's `cl-remove-if' (`cl-seq.el:277'): "Remove all items
      ;; satisfying PREDICATE in SEQ." The C is one `apply' of
      ;; `cl-remove' with `:test #'funcall'; a Scheme procedure is
      ;; applicable, so the equivalent test is this lambda (the
      ;; `cl-find-if' rule above).
      ;;--------------------------------------------------------------
      (apply cl-remove pred seq ':test (lambda (f x) (f x)) cl-keys))

    (define (cl-remove-if-not pred seq . cl-keys)
      ;; GNU Emacs's `cl-remove-if-not' (`cl-seq.el:288'): the
      ;; `:test-not' spelling of `cl-remove-if' above.
      ;;--------------------------------------------------------------
      (apply cl-remove pred seq ':test-not (lambda (f x) (f x)) cl-keys))

    (define (cl-delete item seq . cl-keys)
      ;; GNU Emacs's `cl-delete' (`cl-seq.el:297'): "Remove all
      ;; occurrences of ITEM in SEQ. This is a destructive function; it
      ;; reuses the storage of SEQ whenever possible."
      ;;
      ;; The *answers* are `cl-remove''s - Emacs's own `cl-remove' slow
      ;; path is `(apply #'cl-delete item (append seq nil) ...)', so
      ;; the two are one operation over the same parser and test. This
      ;; port's `cl-remove' answers a new list instead of reusing the
      ;; input (the `cl-delete-duplicates' departure: a Scheme literal
      ;; need not be mutable), so `cl-delete' is that call.
      ;; `magit-git.el' uses it as `(setq x (cl-delete ... x ...))',
      ;; which observes nothing but the answer.
      ;;--------------------------------------------------------------
      (apply cl-remove item seq cl-keys))

    (define (cl-remove-duplicates sequence . args)
      ;; GNU Emacs's `cl-remove-duplicates' (`cl-seq.el'): "Return a copy
      ;; of SEQUENCE with duplicate elements removed."
      (let* ((test (or (let loop ((a args))
                         (cond ((or (null? a) (null? (cdr a))) #f)
                               ((eq? (car a) ':test) (cadr a))
                               (else (loop (cddr a)))))
                       eqv?))
             (key (or (let loop ((a args))
                        (cond ((or (null? a) (null? (cdr a))) #f)
                              ((eq? (car a) ':key) (cadr a))
                              (else (loop (cddr a)))))
                      (lambda (x) x)))
             (seen '())
             (acc '()))
        (for-each
         (lambda (x)
           (let* ((k (key x))
                  (member? (let loop ((ss seen))
                             (cond ((null? ss) #f)
                                   ((test (car ss) k) #t)
                                   (else (loop (cdr ss)))))))
             (unless member?
               (set! seen (cons k seen))
               (set! acc (cons x acc)))))
         sequence)
        (reverse acc)))

    ))
