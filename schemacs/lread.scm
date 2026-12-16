(define-library (schemacs lread)
  ;; GNU Emacs's `src/lread.c', so far as this tree needs it - today
  ;; that is `read-from-string' alone. The file is new here: the tree
  ;; had gone without an `lread' library, and `locate-file-internal'
  ;; (`lread.c:1590') was placed in `fileio.scm' because that is where
  ;; the `openp' it wraps lives. It stays there; the library exists now
  ;; because `read-from-string' is a *reader*, the one part of `lread.c'
  ;; that is not about files.
  ;;
  ;; **The reader is Scheme's.** `read-from-string' reads one datum with
  ;; this tree's reader (`read`, over a string port), exactly as
  ;; `eval-expression' (`M-:') does; Emacs reads Elisp. `#t'/'#f' take
  ;; the place of `t'/`nil', a character is `#\a' rather than `?a', and
  ;; `#(...)' is a vector in both. The returned pair's shape and the
  ;; START/END arithmetic are the C's, measured against Emacs 31.1.
  ;;
  ;; What is not carried from `lread.c', and what each waits for: the
  ;; `read' function itself (the host's reader can be called inside its
  ;; own reader; a ported one would be a whole-file job), `read-char' /
  ;; `read-event' (keyboard.c has them), `load' (Guile's), the
  ;; `read-circle' / `#N=' machinery, the uninterned-symbol syntax
  ;; (`#:'), the `read-symbol-shorthands' translation (the reader knows
  ;; nothing of it; `shorthands.scm' translates *names* that have
  ;; already been read), `read-string' (minibuffer.scm's, a prompt),
  ;; and `eval-buffer' / `eval-region' (simple.scm's).
  ;;------------------------------------------------------------

  (import
    (scheme base)
    ;; `read` is `(scheme read)`'s, not `(scheme base)`'s: R7RS puts
    ;; the datum reader in a library of its own.
    (scheme read)
    ;; `port-position` is `(rnrs io ports)`'s here, not `(guile)`s -
    ;; measured: the latter has no such binding (the same surprise
    ;; `put-u8` was, in the coding work).
    (only (rnrs io ports) port-position)
    ;; The error message's `~s` spelling is Guile's `format`, and
    ;; `string-contains` classifies a reader error (below).
    (only (guile) format string-contains %load-path getcwd)
    ;; `source-directory` is computed from the load path, where this
    ;; tree's libraries live (this is a named placement departure for a
    ;; build-time C variable; `fileio` is below and nothing it imports
    ;; reaches `lread`).
    (only (schemacs fileio) file-exists-p file-name-as-directory expand-file-name))

  (export read-from-string values values--store-value unintern
          source-directory)

  (begin

    (define source-directory
      ;; GNU Emacs's `source-directory` (`lread.c:5731`, a `DEFVAR_LISP`):
      ;; "Directory in which Emacs sources were found when Emacs was
      ;; built. You cannot count on them to still be there!" Emacs sets
      ;; it from its build-time load path; this tree finds the load-path
      ;; entry that holds its own sources. A named departure: there is
      ;; no build step to record it.
      ;;--------------------------------------------------------------
      (let loop ((paths %load-path))
        (cond
         ((not (pair? paths))
          (file-name-as-directory (or (getcwd) ".")))
         ((file-exists-p (expand-file-name "schemacs/version.scm" (car paths)))
          (file-name-as-directory (expand-file-name (car paths))))
         (else (loop (cdr paths))))))

    (define (%read-position-check value)
      ;; Emacs's `validate_subarray' type check: "Integer" - anything
      ;; else is the C's `wrong-type-argument integerp'. A nil START or
      ;; END is the default, which the caller has already replaced.
      ;;--------------------------------------------------------------
      (unless (integer? value)
        (error "Wrong type argument: integerp, ~a" value)))

    (define (%read-error-value value)
      ;; The C's message prints Elisp's nil and a string quoted; this
      ;; tree's nil is `#f', which `~s' would print as `#f'.
      ;;--------------------------------------------------------------
      (if value (format #f "~s" value) "nil"))

    (define (%read-datum port text)
      ;; Read one datum, mapping the host reader's errors to the two
      ;; conditions Emacs's `read` signals.
      ;;
      ;; Guile has no `end-of-file` datum condition: an unterminated
      ;; datum is a reader error whose message says the input ended
      ;; ("unexpected end of input ..."). That is the C's
      ;; `(end-of-file)` - "End of file during parsing" - and anything
      ;; else is `invalid-read-syntax`. **Departure**: Emacs's message
      ;; quotes the offending text from the failure point (`(read-from-
      ;; string ")")` answers `(invalid-read-syntax ")")`), this one
      ;; quotes the text the read began on, which is the same answer
      ;; whenever the caller hands exactly one datum, as every caller
      ;; here does.
      ;;--------------------------------------------------------------
      (guard (e ((read-error? e)
                 (let ((message (error-object-message e)))
                   (if (and (string? message)
                            (string-contains message
                                             "unexpected end of input"))
                       (error "End of file during parsing")
                       (error "Invalid read syntax: ~s" text)))))
        (read port)))

    ;;----------------------------------------------------------------
    ;; `values' and `values--store-value'
    ;;------------------------------------------------------------------

    (define values '())
    ;; ^ GNU Emacs's `values' (`lread.c:5562`, a `DEFVAR_LISP`):
    ;; "List of values of all expressions which were read, evaluated and
    ;; printed. Order is reverse chronological. This variable is
    ;; obsolete as of Emacs 28.1 and should not be used." A plain list
    ;; variable here (Emacs `setq`s it), started nil as a fresh Emacs's
    ;; is. Its only writer is `values--store-value' below.

    (define (values--store-value value)
      ;; GNU Emacs's `values--store-value' (`subr.el:2152'): "Store
      ;; VALUE in the obsolete `values' variable." **Placement
      ;; departure**: Emacs has it in `subr.el', but `subr.scm' is below
      ;; this library and cannot see the C variable `values' (whose home
      ;; is `lread.c', this file), so the function lives beside the
      ;; variable it writes.
      ;;--------------------------------------------------------------
      (set! values (cons value values))
      value)

    (define (read-from-string string . rest)
      ;; GNU Emacs's `read-from-string' (`lread.c:4012'): "Read one
      ;; Lisp expression which is represented as text by STRING. Returns
      ;; a cons: (OBJECT-READ . FINAL-STRING-INDEX). FINAL-STRING-INDEX
      ;; is an integer giving the position of the next remaining
      ;; character in STRING. START and END optionally delimit a
      ;; substring of STRING from which to read; they default to 0 and
      ;; (length STRING) respectively. Negative values are counted from
      ;; the end of STRING."
      ;;
      ;; The index the C returns is absolute in STRING whatever START is
      ;; (`read_internal_start` leaves `read_from_string_index' counting
      ;; from the string's beginning); so is this one. An empty string,
      ;; or one cut off inside a datum, is the C's `(end-of-file)`
      ;; condition, which this tree raises through `error` - the one
      ;; condition it signals - with Emacs's message.
      ;;--------------------------------------------------------------
      (unless (string? string)
        (error "Wrong type argument: stringp, ~a" string))
      (let* ((len (string-length string))
             ;; An absent optional argument on the C side is nil. Elisp's
             ;; nil is two objects here (`#f` and `'()`), so both mean
             ;; "the default" - neither is a valid position.
             (given-start (let ((v (and (pair? rest) (car rest))))
                            (if (or (not v) (null? v)) 0 v)))
             (given-end (let ((v (and (pair? rest) (pair? (cdr rest))
                                      (cadr rest))))
                          (if (or (not v) (null? v)) len v))))
        (%read-position-check given-start)
        (%read-position-check given-end)
        ;; Negative values count from the end; nil above is the
        ;; default. `validate_subarray` rejects a range that is not
        ;; 0 <= start <= end <= length with `args-out-of-range` and the
        ;; *original* arguments, which is what the message shows.
        (let ((start (if (< given-start 0) (+ len given-start) given-start))
              (end (if (< given-end 0) (+ len given-end) given-end)))
          (unless (and (<= 0 start) (<= start end) (<= end len))
            (error "Args out of range: ~a, ~a, ~a"
                   (%read-error-value string)
                   (%read-error-value given-start)
                   (%read-error-value (let ((v (and (pair? rest)
                                                    (pair? (cdr rest))
                                                    (cadr rest))))
                                        (if (null? v) #f v)))))
          (let* ((text (substring string start end))
                 (port (open-input-string text))
                 (object (%read-datum port text)))
            (if (eof-object? object)
                (error "End of file during parsing")
                (cons object (+ start (port-position port))))))))

    (define (unintern name obarray)
      ;; GNU Emacs's `unintern` (`lread.c:4828`): "Delete the symbol named
      ;; NAME, if any, from OBARRAY.  The value is t if a symbol was found
      ;; and deleted, nil otherwise.
      ;;
      ;; Named departure: there is no obarray here (`intern` is
      ;; `string->symbol`), and Guile symbols cannot be uninterned.
      ;; OBARRAY is accepted and ignored; the answer is t for a symbol or
      ;; string as Emacs returns for a symbol found in the obarray.  The
      ;; arity is the C's two required arguments, so `eshell/rm`'s
      ;; one-argument call signals exactly as in Emacs.
      ;;--------------------------------------------------------------
      (if (or (symbol? name) (string? name))
          #t
          (error "Wrong type argument: stringp, ~a" name)))
))
