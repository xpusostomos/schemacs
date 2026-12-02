(define-library (schemacs core cl-seq)
  ;; This library mirrors GNU Emacs's `lisp/emacs-lisp/cl-seq.el' - the
  ;; Common Lisp sequence functions `cl-lib' renames. It carries the
  ;; four the cc-mode language constants are built with,
  ;; `c-filter-ops' (`cc-langs.el:214') and the `c--*' helpers in
  ;; `cc-defs.el' (`c--set-difference', `c--intersection',
  ;; `c--delete-duplicates'): `cl-set-difference', `cl-intersection',
  ;; `cl-delete-duplicates' and the `cl-member' they are built on; and
  ;; the three `dired-aux.el' searches its compression rules with,
  ;; `cl-find', `cl-find-if' and the `cl-position' `cl-find' is
  ;; defined over.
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
          (only (guile) list-head)
          ;; `length' and `elt' are `fns.c`'s, and `cl--position`'s
          ;; non-list arm reads a sequence through them.
          (only (schemacs fns) elt %length nthcdr))

  (export cl-member cl-set-difference cl-intersection cl-delete-duplicates
          cl-position cl-find cl-find-if cl-every cl-remove cl-remove-if)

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
      ;; `cl--parsing-keywords' (`cl-seq.el:50') for the keys these four
      ;; functions read. ALLOWED is the list of keyword symbols the
      ;; caller reads; any other keyword is Emacs's "Bad keyword
      ;; argument %s". A `:test-not' or `:if-not' sets the positive
      ;; slot and the `-not' flag, as the macro does.
      (let loop ((rest keys)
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
              (let ((v (cadr rest)))
                (case k
                  ((:test) (loop (cddr rest) v test-not key if-proc if-not
                                 start end from-end count))
                  ((:test-not) (loop (cddr rest) v #t key if-proc if-not
                                     start end from-end count))
                  ((:key) (loop (cddr rest) test test-not v if-proc if-not
                                start end from-end count))
                  ((:if) (loop (cddr rest) test test-not key v if-not
                               start end from-end count))
                  ((:if-not) (loop (cddr rest) test test-not key v #t
                                   start end from-end count))
                  ((:start) (loop (cddr rest) test test-not key if-proc
                                  if-not v end from-end count))
                  ((:end) (loop (cddr rest) test test-not key if-proc
                                if-not start v from-end count))
                  ((:from-end) (loop (cddr rest) test test-not key if-proc
                                     if-not start end v count))
                  ((:count) (loop (cddr rest) test test-not key if-proc
                                  if-not start end from-end v))))))))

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
                (let loop ((i 0) (rest seq) (out '()))
                  (cond ((null? rest) (reverse out))
                        ((and (pair? chosen) (= i (car chosen)))
                         (loop (+ i 1) (cdr rest) out))
                        (else
                         (loop (+ i 1) (cdr rest)
                               (cons (car rest) out))))))))))

    (define (cl-remove-if pred seq . cl-keys)
      ;; GNU Emacs's `cl-remove-if' (`cl-seq.el:277'): "Remove all items
      ;; satisfying PREDICATE in SEQ." The C is one `apply' of
      ;; `cl-remove' with `:test #'funcall'; a Scheme procedure is
      ;; applicable, so the equivalent test is this lambda (the
      ;; `cl-find-if' rule above).
      ;;--------------------------------------------------------------
      (apply cl-remove pred seq ':test (lambda (f x) (f x)) cl-keys))

    ))
