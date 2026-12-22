(define-library (schemacs core subr-x)
  ;; GNU Emacs's `lisp/emacs-lisp/subr-x.el', so far as this tree has
  ;; needed it. The tree had gone without a `subr-x` library at all: the
  ;; subr-x functions it needed before now were placed beside their
  ;; lowest callers, each with a note saying so (`string-pixel-width` in
  ;; `xdisp.scm`, `string-empty-p` in `simple.scm`,
  ;; `with-buffer-unmodified-if-unchanged` in `textmodes/fill.scm`).
  ;;
  ;; What is here now:
  ;;
  ;;   * `string-limit` - `subr-x.el:178`;
  ;;   * `string-join` - `subr-x.el:106`;
  ;;   * `thread-first` - `subr-x.el:53`;
  ;;   * `when-let*` and `and-let*` - **they are in `subr.el` in Emacs
  ;;     31** (`subr.el:2893`, `:2907`), and are carried here because
  ;;     this tree has no `subr.el` library with room for macros that
  ;;     expand into `let` forms and the tree's `subr.scm` is below the
  ;;     libraries that would use them. `if-let*` and the obsolete
  ;;     `if-let`/`when-let` are not carried; nothing here calls them.
  ;;     The expansion is Emacs's `internal--build-binding(s)` followed
  ;;     by the one `let*` and `if`/`and` it produces - including the
  ;;     three binding shapes (a plain symbol is a test, `_` binds a
  ;;     gensym, `(VALUE)` is `(_ VALUE)`).
  ;;
  ;; **What is not carried from subr-x.el**: the `string-chop`/
  ;; `string-fill` family (`string-pad` is carried below), `string-glyph-split` (composition is
  ;; not ported), `string-replace` (which is `subr.el`'s here),
  ;; `hash-table-*` convenience functions, `named-let`,
  ;; `add-display-text-property`, `read-shell-command` (in
  ;; `minibuffer.scm`), the `internal--` helpers and number-to-roman.
  ;; Nothing here calls them yet.
  ;;
  ;; **`string-limit`'s CODING-SYSTEM arm is not carried**, and it is
  ;; the only branch of the function that is not. That arm binary-
  ;; searches over `string-glyph-split`'s glyphs so that the cut never
  ;; lands inside a multi-byte character or a composed cluster; the
  ;; glyph split asks `find-composition-internal` (`composite.c`), and
  ;; composition is not ported at all. The char-based arm - which is the
  ;; one every caller here uses, including `comint-watch-for-password-
  ;; prompt` - is Emacs's line for line. A call with a CODING-SYSTEM
  ;; signals, naming the missing primitive rather than returning a
  ;; byte-count-limited answer that would be wrong at a character
  ;; boundary.
  ;;------------------------------------------------------------
  (import
    (scheme base)
    (only (guile) syntax-case syntax quasisyntax unsyntax unsyntax-splicing
          syntax->datum datum->syntax gensym)
    (only (schemacs data) natnump)
    ;; `string-suffix-p` is `subr.el`'s; `subr.scm` imports neither this
    ;; library nor anything that imports it, so this is not a cycle.
    (only (schemacs subr) string-prefix-p string-suffix-p string-trim
          replace-regexp-in-string)
    (only (schemacs search) string-match-p)
    (only (schemacs fns) %substring mapconcat maphash))

  (export string-limit string-pad string-join string-remove-prefix
          string-remove-suffix
          string-clean-whitespace string-chop-newline string-truncate-left
          string-blank-p hash-table-keys
          when-let* if-let* and-let* thread-first thread-last)

  (begin

    ;; `subr-x.el:91' `hash-table-keys' as a `defsubst': the keys in the
    ;; order `maphash' walks them. Emacs builds the list with `push';
    ;; this conses directly.
    (define (hash-table-keys hash-table)
      (let ((keys '()))
        (maphash (lambda (k _v) (set! keys (cons k keys))) hash-table)
        keys))

    ;;----------------------------------------------------------------
    ;; `when-let*' and `and-let*' (`subr.el:2893', `:2907')
    ;;
    ;; Emacs builds each clause's value with `internal--build-binding'
    ;; and then one guarded `let*`. That is what this does, and the three
    ;; binding shapes are Emacs's (`subr.el:2827'): a plain symbol tests
    ;; itself, `_` and a one-element `(VALUE)` discard the value into a
    ;; generated name, and `(VAR VALUE)` binds VAR.
    ;;
    ;; **The clauses are examined as data**, which is why the binding
    ;; list is rebuilt from the form's datum rather than matched by a
    ;; `syntax-rules` pattern: a pattern cannot say "this clause is a
    ;; symbol rather than a list", and without that test the bare-symbol
    ;; clause matches every two-element binding. A caller's identifiers
    ;; keep the call site's context (they come back through
    ;; `datum->syntax' on the whole form); the library's own
    ;; `let*`/`if`/`and`/`begin` come from the templates below.
    ;;------------------------------------------------------------

    (define (%build-binding binding prev)
      ;; GNU Emacs's `internal--build-binding' (`subr.el:2827') over
      ;; datums: answers `(VAR (and PREV VALUE))'. PREV is `#t' at the
      ;; start, where Emacs writes the symbol `t' - a symbol would be a
      ;; variable reference here, and `t' is unbound in Scheme.
      ;;--------------------------------------------------------------
      (let ((binding
             (cond
              ((symbol? binding)
               (list binding binding))
              ((and (pair? binding) (null? (cdr binding)))
               (list (gensym "s") (car binding)))
              ((and (pair? binding) (eq? (car binding) '_))
               (list (gensym "s") (cadr binding)))
              (else binding))))
        (when (> (length binding) 2)
          (error "`let' bindings can have only one value-form: ~a" binding))
        (list (car binding) (list 'and prev (cadr binding)))))

    (define (%build-bindings bindings)
      ;; GNU Emacs's `internal--build-bindings' (`subr.el:2847').
      ;;--------------------------------------------------------------
      (let loop ((rest bindings) (prev #t) (acc '()))
        (if (null? rest)
            (reverse acc)
            (let ((b (%build-binding (car rest) prev)))
              (loop (cdr rest) (car b) (cons b acc))))))

    (define-syntax when-let*
      (lambda (stx)
        (syntax-case stx ()
          ((_ bindings . body)
           (let* ((vars (%build-bindings (syntax->datum #'bindings)))
                  (bvars (datum->syntax stx vars))
                  (has-body (pair? (syntax->datum #'body))))
             (cond
              ((null? vars)
               ;; `subr.el:2913': the empty VARLIST case is `(let* ()
               ;; BODY)' - and `when-let*' with an empty body is nil.
               (if has-body #`(begin #,@#'body) #'#f))
              (else
               (let ((lastvar (datum->syntax stx (car (car (reverse vars))))))
                 ;; **The test is `!NILP`, not Scheme truth**: Elisp's nil
                 ;; is `#f` *and* `'()` here, and `'()` is true in
                 ;; Scheme. `warnings.el`'s `(when-let* ((new (cdr
                 ;; (assq ...)))) ...)` is the caller that stated the
                 ;; rule - a nil CDR must not run the body.
                 (if has-body
                     #`(let* #,bvars
                         (if (or (not #,lastvar) (null? #,lastvar))
                             #f
                             (begin #,@#'body)))
                     #`(let* #,bvars #f))))))))))

    (define-syntax if-let*
      ;; GNU Emacs's `if-let*' (`subr.el:2864'): "Bind variables
      ;; according to VARLIST and evaluate THEN or ELSE. Evaluate each
      ;; binding in turn, as in `let*', stopping if a binding value is
      ;; nil. If all are non-nil return the value of THEN, otherwise the
      ;; value of the last form in ELSE, or nil if there are none."
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ bindings then else ...)
           ;; A pattern variable cannot be spliced into a quasisyntax
           ;; template directly; the form is re-wrapped with this macro
           ;; call's context, as `when-let*' re-wraps its body.
           (let* ((vars (%build-bindings (syntax->datum #'bindings)))
                  (bvars (datum->syntax stx vars))
                  (then-id (datum->syntax stx (syntax->datum #'then)))
                  (else-forms (syntax->datum #'(else ...))))
             (if (null? vars)
                 (quasisyntax (let () #,then-id))
                 (let ((lastvar
                        (datum->syntax stx (car (car (reverse vars))))))
                   (quasisyntax
                    (let* #,bvars
                      (if (or (not #,lastvar) (null? #,lastvar))
                          #,(if (null? else-forms)
                                (syntax #f)
                                (quasisyntax (begin #,@#'(else ...))))
                          #,then-id))))))))))

    (define-syntax and-let*
      (lambda (stx)
        (syntax-case stx ()
          ((_ bindings . body)
           (let* ((vars (%build-bindings (syntax->datum #'bindings)))
                  (bvars (datum->syntax stx vars))
                  (has-body (pair? (syntax->datum #'body))))
             (cond
              ((null? vars)
               ;; `subr.el:2929': the empty VARLIST case is the body, or
               ;; `t' when there is none.
               (if has-body #`(begin #,@#'body) #'#t))
              (else
               (let ((lastvar (datum->syntax stx (car (car (reverse vars))))))
                 ;; The Elisp `!NILP` test, as in `when-let*` above.
                 (if has-body
                     #`(let* #,bvars
                         (if (or (not #,lastvar) (null? #,lastvar))
                             #f
                             (and #,lastvar #,@#'body)))
                     #`(let* #,bvars #,lastvar))))))))))
    ;;----------------------------------------------------------------
    ;; `string-limit` (`subr-x.el:178')
    ;;----------------------------------------------------------------

    (define (string-chop-newline string)
      "Remove the final newline (if any) from STRING."
      (string-remove-suffix "\n" string))

    (define (string-clean-whitespace string)
      "Clean up whitespace in STRING."
      (let ((blank "[[:blank:]\r\n]+"))
        (string-trim (replace-regexp-in-string blank " " string #t #t)
                     blank blank)))

    (define (string-pad string length . rest)
      ;; GNU Emacs's `string-pad' (`subr-x.el:260'): "Pad STRING to
      ;; LENGTH using PADDING.  If PADDING is nil, the space character
      ;; is used.  If not nil, it should be a character.  If STRING is
      ;; longer than the absolute value of LENGTH, no padding is done.
      ;; If START is nil (or not present), the padding is done to the
      ;; end of the string, and if non-nil, padding is done to the start
      ;; of the string." The `natnump` guard is Emacs's.
      ;;--------------------------------------------------------------
      (let ((padding (and (pair? rest) (car rest)))
            (start (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (unless (and (exact-integer? length) (>= length 0))
          (error "Wrong type argument: natnump ~s" length))
        (let ((pad-length (- length (string-length string))))
          (cond ((<= pad-length 0) string)
                (start (string-append
                        (make-string pad-length (or padding #\space))
                        string))
                (else (string-append
                       string
                       (make-string pad-length (or padding #\space))))))))

    (define (string-truncate-left string length)
      ;; GNU Emacs's `string-truncate-left' (`subr-x.el:116'): "If STRING
      ;; is longer than LENGTH, return a truncated version. When
      ;; truncating, \"...\" is always prepended to the string, so the
      ;; resulting string may be longer than the original if LENGTH is 3
      ;; or smaller."
      ;;--------------------------------------------------------------
      (let ((strlen (string-length string)))
        (if (<= strlen length)
            string
            (let ((length (max 0 (- length 3))))
              (string-append
               "..."
               (substring string
                          (min (- strlen 1)
                               (max 0 (- strlen length)))))))))

    (define (string-limit string length . rest)
      "Return a substring of STRING that is (up to) LENGTH characters long.
If STRING is shorter than or equal to LENGTH characters, return the
entire string unchanged.

If STRING is longer than LENGTH characters, return a substring
consisting of the first LENGTH characters of STRING.  If END is
non-nil, return the last LENGTH characters instead.

If CODING-SYSTEM is non-nil, STRING will be encoded before
limiting, and LENGTH is interpreted as the number of bytes to
limit the string to.  The result will be a unibyte string that is
shorter than LENGTH, but will not contain \"partial\"
characters (or glyphs), even if CODING-SYSTEM encodes characters
with several bytes per character.  If the coding system specifies
prefix like the byte order mark (aka \"BOM\") or a shift-in sequence,
their bytes will be normally counted as part of LENGTH.  This is
the case, for instance, with `utf-16'.  If this isn't desired, use a
coding system that doesn't specify a BOM, like `utf-16le' or `utf-16be'.

When shortening strings for display purposes,
`truncate-string-to-width' is almost always a better alternative
than this function."
      ;; `subr-x.el:178'. The declaration `(declare (important-return-
      ;; value t))' has no counterpart here. The natnump test is the
      ;; C's `(unless (natnump length) (signal 'wrong-type-argument
      ;; (list 'natnump length)))'; this tree has one error type, so the
      ;; text is Emacs's.
      ;;------------------------------------------------------------
      (let ((end (and (pair? rest) (car rest)))
            (coding-system (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (unless (natnump length)
          (error "Wrong type argument: natnump, ~a" length))
        (if coding-system
            (error "string-limit: CODING-SYSTEM is not supported (needs `string-glyph-split`, and `find-composition-internal` is not ported)")
            ;; The char-based version, the C's last `cond`.
            (cond
             ((<= (string-length string) length) string)
             (end (%substring string (- (string-length string) length)))
             (else (%substring string 0 length))))))

    ;;----------------------------------------------------------------
    ;; `string-join' (`subr-x.el:106')
    ;;----------------------------------------------------------------

    (define (string-join strings . rest)
      "Join all STRINGS using SEPARATOR.
Optional argument SEPARATOR must be a string, a vector, or a list of
characters; nil stands for the empty string."
      ;; `subr-x.el:106', a `defsubst': `(mapconcat #'identity strings
      ;; separator)`. `mapconcat` (`fns.c`) takes a nil separator as the
      ;; empty string, so the C's optional-argument rule is its own.
      ;;------------------------------------------------------------
      (mapconcat (lambda (s) s) strings (if (pair? rest) (car rest) #f)))

    ;;----------------------------------------------------------------
    ;; `string-remove-suffix' (`subr-x.el')
    ;;----------------------------------------------------------------

    (define (string-blank-p string)
      "Check whether STRING is either empty or only whitespace.
The following characters count as whitespace here: space, tab, newline and
carriage return."
      (string-match-p "\\`[ \t\n\r]*\\'" string))

    (define (string-remove-prefix prefix string)
      "Remove PREFIX from STRING if present."
      ;; `subr-x.el:137', a `defsubst`. `%substring` keeps the properties.
      (if (string-prefix-p prefix string)
          (%substring string (string-length prefix))
          string))

    (define (string-remove-suffix suffix string)
      "If STRING ends with SUFFIX, remove that suffix.
Otherwise, just return STRING."
      ;; `subr-x.el`'s, over this file's `string-suffix-p` - `subr.el`'s,
      ;; which `subr-x.el` itself requires. `%substring` copies the
      ;; properties, as Emacs's `substring` does.
      ;;--------------------------------------------------------------
      (if (string-suffix-p suffix string)
          (%substring string 0 (- (string-length string)
                                  (string-length suffix)))
          string))

    (define-syntax thread-first
      ;; GNU Emacs's `thread-first' (`subr-x.el:53'): "Thread FORMS
      ;; elements as the first argument of their successor. ... Note how
      ;; the single `-' got converted into a list before threading."
      ;;
      ;; The C's walk builds `(fn FORM ARGS...)`, the accumulator first;
      ;; a bare symbol becomes `(fn FORM)`. Each step is this macro
      ;; again, which is what the template names.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ form)
           #'form)
          ((_ form (fn arg ...) rest ...)
           #'(thread-first (fn form arg ...) rest ...))
          ((_ form fn rest ...)
           #'(thread-first (fn form) rest ...)))))

    (define-syntax thread-last
      ;; GNU Emacs's `thread-last' (`subr-x.el:42'): "Thread FORMS
      ;; elements as the last argument of their successor. ... Note how
      ;; the single `-' got converted into a list before threading."
      ;; The accumulator goes last; a bare symbol becomes `(fn FORM)'.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ form)
           #'form)
          ((_ form (fn arg ...) rest ...)
           #'(thread-last (fn arg ... form) rest ...))
          ((_ form fn rest ...)
           #'(thread-last (fn form) rest ...)))))

    ))
