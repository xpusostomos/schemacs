(define-library (schemacs minibuf)
  ;; This library mirrors GNU Emacs's `minibuf.c': the three functions
  ;; that answer a question about a *completion table* - what the text
  ;; could become, what it could become to, and whether it is already
  ;; valid - and the dispatch on what a table may be.
  ;;
  ;; The split from `(schemacs minibuffer)' is Emacs's own:
  ;; `minibuf.c' is these three functions and nothing else, and
  ;; `minibuffer.el' is everything built on them (the styles,
  ;; `completing-read', the commands). They are separate libraries here
  ;; for the same reason.
  ;;
  ;; What a COLLECTION may be, and which the three functions dispatch on:
  ;;
  ;;  * **a list**, or an *alist* - an element's car is the candidate,
  ;;    and an element that is not a pair is itself one;
  ;;  * **a hash table** - the keys that are strings or symbols;
  ;;  * **a function** - called with three arguments, `(STRING PREDICATE
  ;;    ACTION)', because the caller tells the table *which question* it
  ;;    is asking: ACTION is #f for `try-completion', #t for
  ;;    `all-completions', and the symbol `lambda' for `test-completion'
  ;;    - which is Emacs's own encoding of the three, not a flag.
  ;;
  ;; Not ported: **obarrays**, which are one of Emacs's four forms and
  ;; are a Lisp object - a vector of symbols with a Lisp name table
  ;; behind it - that this project has no analogue of. They belong to the
  ;; elisp layer, where a Lisp symbol table will live. Emacs's PREDICATE
  ;; may also be the symbol `commandp'; nothing here is a command in that
  ;; sense, so a predicate is a procedure.
  ;;
  ;; `completion-regexp-list' (`minibuf.c:2671') is a parameter,
  ;; `*completion-regexp-list*' by the project's naming convention, and
  ;; `try-completion', `all-completions' and `test-completion' filter
  ;; candidates through it as the C's `match_regexps' does.
  ;;
  ;; See COMPLETION-PLAN.txt for the plan this library is the first step
  ;; of.

  (import
    ;; `define-custom' - the C variables `cus-start.el' makes
    ;; customizable (see the declaration below).
    (only (schemacs custom) define-custom)
    (scheme base)
    (scheme char)
    ;; Guile's hash tables, which is what Emacs's hash-table form is.
    (only (guile) hash-table? hash-for-each)
    ;; `compare-strings' is fns.c's, and now lives in `fns.sld' - it is
    ;; still exported from here, so that the callers below and the tests
    ;; that reach it as `mb:compare-strings' do not move.
    (only (schemacs fns) compare-strings)
    ;; `completion-regexp-list' is matched with `string-match-p' under
    ;; `case-fold-search' bound to `completion-ignore-case' - the C's
    ;; `match_regexps' (`minibuf.c:1595').
    (only (schemacs search) string-match-p)
    ;; `get_minibuffer` (`minibuf.c:1044`) makes and resets the buffers
    ;; a prompt is read in, so it needs buffer.c's constructors and its
    ;; reset (`buffer.c`'s `reset_buffer`: erase, drop the local
    ;; variables, clear read-only).
    (only (schemacs buffer)
          get-buffer-create buffer-live-p erase-buffer with-current-buffer
          set!buffer-read-only kill-all-local-variables
          *case-fold-search*))

  (export
   *history-add-new-input*
   *history-delete-duplicates*
   *history-length*
   *read-buffer-function*
   *read-buffer-completion-ignore-case*
   all-completions
   compare-strings
   test-completion
   try-completion
   *completion-ignore-case*
   *completion-regexp-list*
   get-minibuffer
   )

  (begin

    (define *completion-ignore-case*
      ;; GNU Emacs's `completion-ignore-case': whether a candidate
      ;; matches the text whatever the case. Emacs makes it
      ;; buffer-local in `read-file-name' on a case-insensitive file
      ;; system; it is a parameter here, this project's spelling of
      ;; buffer-local until the value is the buffer's (see
      ;; `(schemacs buffer)''s `buffer-local-value').
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define *completion-regexp-list* (make-parameter '()))
    ;; ^ GNU Emacs's `completion-regexp-list' (`minibuf.c:2671'): "List of
    ;; regexps that should restrict possible completions.  The basic
    ;; completion functions only consider a completion acceptable if it
    ;; matches all regular expressions in this list, with
    ;; `case-fold-search' bound to the value of `completion-ignore-case'."
    ;; A parameter because Elisp `let`-binds it around completion calls,
    ;; and the project convention stars dynamic variables.
    ;;--------------------------------------------------------------

    (define (match-completion-regexps? string)
      ;; GNU Emacs's `match_regexps` (`minibuf.c:1595').
      ;;--------------------------------------------------------------
      (let loop ((regexps (*completion-regexp-list*)))
        (cond
         ((not (pair? regexps)) #t)
         ((not (string? (car regexps))) #f)
         (else
          (parameterize ((*case-fold-search* (*completion-ignore-case*)))
            (if (string-match-p (car regexps) string)
                (loop (cdr regexps))
                #f))))))

    ;; `buffer-name-history' is NOT here. It is `minibuf.c''s variable
    ;; (`:2515', where the C does `DEFSYM' and then `Fset (..., Qnil)') -
    ;; the same construct that makes `minibuffer-history' - but a history
    ;; in this tree is a `<history>' record and that type is
    ;; `minibuffer.sld''s, so both are defined there, beside
    ;; `file-name-history' and `read-number-history'. What *is* in this
    ;; file is `read-buffer-function' and
    ;; `read-buffer-completion-ignore-case', which are ordinary values.

    (define-custom *read-buffer-function* #f
      "If this is non-nil, ‘read-buffer’ does its work by calling this function.\nThe function is called with the arguments passed to ‘read-buffer’."
      :type '(choice (const #f) function)
      :group 'minibuffer)
    ;; ^ GNU Emacs's `read-buffer-function' (`minibuf.c:2544'): "If this is
    ;; non-nil, `read-buffer' does its work by calling this function. The
    ;; function is called with the arguments passed to `read-buffer'." Nil
    ;; by default, so `read-buffer' does the reading itself.

    (define-custom *read-buffer-completion-ignore-case* #f
      "Non-nil means completion ignores case when reading a buffer name."
      :type 'boolean
      :group 'minibuffer
      :version "23.1")
    ;; ^ GNU Emacs's `read-buffer-completion-ignore-case'
    ;; (`minibuf.c:2559'): "Non-nil means completion ignores case when
    ;; reading a buffer name." False as in Emacs - which is not the same
    ;; as `completion-ignore-case' above, and is why `read-buffer' binds
    ;; that one to this one for the length of its read.

    (define *history-delete-duplicates*
      ;; GNU Emacs's `history-delete-duplicates' (`minibuf.c'): whether
      ;; adding an element to a history list removes earlier copies of
      ;; it. Off, as in Emacs.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define *history-length*
      ;; GNU Emacs's `history-length' (`minibuf.c'): "maximum length of
      ;; history lists before truncation takes place", for the lists that
      ;; do not give one of their own. 100, as in Emacs.
      ;;--------------------------------------------------------------
      (make-parameter 100))

    (define *history-add-new-input*
      ;; GNU Emacs's `history-add-new-input' (`minibuf.c'): "Non-nil means
      ;; to add new elements in history. If set to nil, minibuffer reading
      ;; functions don't add new elements to the history list, so it is
      ;; possible to do this afterwards by calling `add-to-history'
      ;; explicitly."
      ;;
      ;; The reader adds the answer to its history when this is true, which
      ;; is what `read_minibuf' does with it (minibuf.c:984). The commands
      ;; that read a *series* of related answers - `query-replace' reads
      ;; FROM and TO into one history - turn it off and say where each
      ;; answer goes, which is how they keep a reader's automatic entry
      ;; from landing in a list the prompt was given to walk.
      ;;--------------------------------------------------------------
      (make-parameter #t))

    (define (collection-type collection)
      ;; Which of the table forms COLLECTION is: GNU Emacs's `type' in
      ;; `Ftry_completion'. A procedure is the function form, a pair or
      ;; the empty list is the list form, and a hash table is itself -
      ;; obarrays being the one form not represented here.
      ;;--------------------------------------------------------------
      (cond ((hash-table? collection) 'hash-table)
            ((procedure? collection) 'function)
            (else 'list)))

    (define (elements-of collection)
      ;; COLLECTION as a list of candidates, in the order the three
      ;; functions walk them: a list's elements with an alist element
      ;; reduced to its car, or a hash table's keys. Emacs walks the
      ;; three forms with one loop and picks the element out per type;
      ;; this reduces each form to the same list first.
      ;;--------------------------------------------------------------
      (cond
       ((not collection) '())
       ((hash-table? collection)
        (let ((acc '()))
          (hash-for-each (lambda (k v) (set! acc (cons k acc))) collection)
          (reverse acc)))
       ((procedure? collection) '())     ; the function form answers itself
       (else
        (let loop ((rest collection) (acc '()))
          (if (not (pair? rest))
              (reverse acc)
              (loop (cdr rest)
                    (cons (if (pair? (car rest)) (car (car rest)) (car rest))
                          acc)))))))

    (define (element-name elt)
      ;; ELT as the string to test a completion against, or #f when it is
      ;; not something that can be one: Emacs's
      ;; `(eltsring = CONSP (elt) ? XCAR (elt) : elt)' followed by its
      ;; "not a string or a symbol, skip" test.
      ;;--------------------------------------------------------------
      (cond ((string? elt) elt)
            ((symbol? elt) (symbol->string elt))
            (else #f)))

    (define (candidate-matches-string? string eltstring)
      ;; The C's "Is this element a possible completion?" test, which is
      ;; the gate everything else sits behind: the candidate must be at
      ;; least as long as what was typed, and must *start* with it. A
      ;; candidate that fails it is skipped outright - and leaving the
      ;; test out is not a small omission, because a skipped candidate is
      ;; one that cannot shrink the answer. Without it every candidate
      ;; that does *not* match still shortens the common prefix, and a
      ;; completion with no match at all answers the empty string instead
      ;; of nil.
      ;;--------------------------------------------------------------
      (and (<= (string-length string) (string-length eltstring))
           (eq? (compare-strings eltstring 0 (string-length string)
                                 string 0 (string-length string)
                                 (*completion-ignore-case*))
                #t)))

    (define (predicate-accepts? predicate elt)
      ;; Whether PREDICATE accepts ELT. Nothing here is a command, so
      ;; Emacs's `commandp' case does not arise.
      ;;--------------------------------------------------------------
      (or (not predicate) (and (predicate elt) #t)))

    (define (try-completion string collection . args)
      ;; GNU Emacs's `try-completion': what STRING can be completed to in
      ;; COLLECTION.
      ;;
      ;; #t when STRING is itself a candidate, so there is nothing to
      ;; add; #f when nothing matches; otherwise the longest prefix every
      ;; candidate that STRING starts agrees on - which is STRING itself
      ;; when they agree on nothing more.
      ;;
      ;; The running BESTMATCH-and-shrink loop is the C's, and so is the
      ;; early exit: once the match has shrunk to the length of what was
      ;; typed and there is more than one candidate, no later candidate
      ;; can lengthen it. The exception is the case-insensitive search,
      ;; which has to keep going to find the best-*cased* match.
      ;;--------------------------------------------------------------
      (let ((predicate (if (pair? args) (car args) #f)))
        (if (eq? (collection-type collection) 'function)
            (collection string predicate #f)
            (let loop ((rest (elements-of collection))
                       (bestmatch #f)
                       (bestmatchsize 0)
                       (matchcount 0))
              (cond
               ((null? rest)
                (cond
                 ((not bestmatch) #f)
                 ((and (= matchcount 1) (string=? bestmatch string)) #t)
                 (else (substring bestmatch 0 bestmatchsize))))
               (else
                (let ((eltstring (element-name (car rest))))
                  (if (or (not eltstring)
                          (not (candidate-matches-string? string eltstring))
                          (not (match-completion-regexps? eltstring))
                          (not (predicate-accepts? predicate (car rest))))
                      (loop (cdr rest) bestmatch bestmatchsize matchcount)
                      (cond
                       ((not bestmatch)
                        (loop (cdr rest) eltstring (string-length eltstring) 1))
                       (else
                        (let* ((compare (min bestmatchsize
                                             (string-length eltstring)))
                               (tem (compare-strings bestmatch 0 compare
                                                     eltstring 0 compare
                                                     (*completion-ignore-case*)))
                               (matchsize (if (eq? tem #t)
                                              compare
                                              (- (abs tem) 1)))
                               (old-bestmatch bestmatch)
                               (bestmatch (if (*completion-ignore-case*)
                                              (if (case-preferred? string
                                                                   old-bestmatch
                                                                   eltstring
                                                                   matchsize)
                                                  eltstring
                                                  bestmatch)
                                              bestmatch)))
                          (loop (cdr rest)
                                bestmatch
                                matchsize
                                (+ matchcount
                                   (if (or (not (= bestmatchsize
                                                   (string-length eltstring)))
                                           (not (= bestmatchsize matchsize))
                                           (and (*completion-ignore-case*)
                                                (not (eq? (compare-strings
                                                           old-bestmatch 0 compare
                                                           eltstring 0 compare
                                                           #f)
                                                          #t))))
                                       1
                                       0))))))))))))))))

    (define (case-preferred? string bestmatch eltstring matchsize)
      ;; The C's case-insensitive tie-break: prefer a candidate that
      ;; matches what was typed *exactly*, so that completing `foo'
      ;; against `Foo' and `foo' answers `foo' rather than `Foo'. It is
      ;; the `completion_ignore_case' branch of the C's loop.
      ;;--------------------------------------------------------------
      (let ((exact-elt (compare-strings eltstring 0 (string-length string)
                                        string 0 #f #f))
            (exact-best (compare-strings bestmatch 0 (string-length string)
                                         string 0 #f #f)))
        (or
         ;; A candidate the text matches *exactly* beats a longer one that
         ;; only shares the prefix - in Emacs's words, "if this is an exact
         ;; match except for case, use it as the best match rather than one
         ;; that is not an exact match".
         (and (= matchsize (string-length eltstring))
              (< matchsize (string-length bestmatch)))
         ;; Otherwise, when the two agree about whether they are exact
         ;; matches at all, prefer the one that matches the text *as
         ;; typed* - so completing `foo' against `Foo' and `foo' answers
         ;; `foo'.
         (and (= (if (= matchsize (string-length eltstring)) 1 0)
                 (if (= matchsize (string-length bestmatch)) 1 0))
              (eq? exact-elt #t)
              (not (eq? exact-best #t))))))

    (define (all-completions string collection . args)
      ;; GNU Emacs's `all-completions': every candidate in COLLECTION that
      ;; STRING is a prefix of, in the collection's order.
      ;;
      ;; The comparison runs over the *whole* candidate, so the answer is
      ;; #t-or-not rather than an index: a candidate matches when its
      ;; first `(string-length string)' characters are STRING's.
      ;;--------------------------------------------------------------
      (let ((predicate (if (pair? args) (car args) #f)))
        (if (eq? (collection-type collection) 'function)
            ;; A completion table's `t' answer may be a dotted
            ;; `(COMPLETIONS . BASE-SIZE)' (Emacs's
            ;; `completion-table-with-quoting' does this). The base-size
            ;; convention is for the completion-style machinery, which
            ;; this tree does not carry, so the list is made proper here.
            (let ((res (collection string predicate #t)))
              (if (and (pair? res) (not (list? res)))
                  (let loop ((rest res) (acc '()))
                    (if (pair? rest)
                        (loop (cdr rest) (cons (car rest) acc))
                        (reverse acc)))
                  res))
            (let loop ((rest (elements-of collection)) (acc '()))
              (cond
               ((null? rest) (reverse acc))
               (else
                (let ((eltstring (element-name (car rest))))
                  (if (and eltstring
                           (candidate-matches-string? string eltstring)
                           (match-completion-regexps? eltstring)
                           (predicate-accepts? predicate (car rest)))
                      (loop (cdr rest) (cons eltstring acc))
                      (loop (cdr rest) acc)))))))))

    (define (test-completion string collection . args)
      ;; GNU Emacs's `test-completion': whether STRING is *already* one of
      ;; the candidates - the question RET asks, and not the same one
      ;; `try-completion' answers. `try-completion' says what the text
      ;; could become; this says whether it will do as it stands.
      ;;--------------------------------------------------------------
      (let ((predicate (if (pair? args) (car args) #f)))
        (cond
         ((eq? (collection-type collection) 'function)
          (collection string predicate 'lambda))
         (else
          (let loop ((rest (elements-of collection)))
            (cond
             ((null? rest) #f)
             (else
              (let ((eltstring (element-name (car rest))))
                (if (and eltstring
                         (predicate-accepts? predicate (car rest))
                         ;; The *whole* candidate against the whole
                         ;; string: one that merely starts with it is a
                         ;; completion of it, not the same as it.
                         (eq? (compare-strings string 0 #f eltstring 0 #f
                                               (*completion-ignore-case*))
                              #t)
                         (match-completion-regexps? string))
                    #t
                    (loop (cdr rest)))))))))

    ))

    ;;----------------------------------------------------------------
    ;; The buffers a prompt is read in - `minibuf.c`'s
    ;; `Vminibuffer_list`/`get_minibuffer`
    ;;----------------------------------------------------------------

    ;; A top-level form after the `define-library` form, like
    ;; `case-preferred?`, `all-completions` and `test-completion` above it:
    ;; Guile evaluates what follows the library form in the library's own
    ;; module, and the `export` clause above names it.
    (define %minibuffer-list '())
    ;; ^ GNU Emacs's `Vminibuffer_list` (`minibuf.c`): one buffer per
    ;; minibuffer nesting *depth*, " *Minibuf-1*", " *Minibuf-2*", ...
    ;; **The leading space is load-bearing**: `BUFFER_HIDDEN_P`
    ;; (`buffer.h:1152`) is the test `other-buffer` makes before a
    ;; buffer may be shown in a window, and selecting the minibuffer
    ;; window records the prompt's buffer as the most recent one
    ;; (`Fselect_window`'s `record_buffer`, `window.c:575-583`) - as
    ;; Emacs does. This tree used to read prompts in an anonymous
    ;; `Untitled` engine buffer, so that recording put a non-hidden
    ;; buffer at the front of the list, and `C-x k` replaced a killed
    ;; buffer's window with the prompt's leftover text.

    (define (get-minibuffer depth)
      ;; GNU Emacs's `get-minibuffer` (`minibuf.c:1044`): "Return a
      ;; buffer to be used as the minibuffer at depth DEPTH. depth = 0
      ;; is the lowest allowed argument, and that is the value used for
      ;; nonrecursive minibuffer invocations."
      ;;
      ;; A buffer is created on first use and then *reused*, which is
      ;; why the reset is here: `read_minibuf` (`minibuf.c:667`) expects
      ;; an empty buffer, and `reset_buffer` (`buffer.c`) is what empties
      ;; it. The prompt's keymap and `default-directory` are set again by
      ;; `read-minibuffer-1`.
      ;;--------------------------------------------------------------
      (let loop ((n (length %minibuffer-list)))
        (if (<= n depth)
            (begin
              (set! %minibuffer-list (append %minibuffer-list (list #f)))
              (loop (+ n 1)))))
      (let ((buf (list-ref %minibuffer-list depth)))
        (if (and buf (buffer-live-p buf))
            (begin
              (with-current-buffer buf
                (set!buffer-read-only buf #f)
                (erase-buffer)
                (kill-all-local-variables))
              buf)
            (let ((new (get-buffer-create
                        (string-append " *Minibuf-"
                                       (number->string depth) "*"))))
              (set-car! (list-tail %minibuffer-list depth) new)
              new))))
