(define-library (schemacs coding)
  ;; This library mirrors GNU Emacs's `src/coding.c': the coding systems,
  ;; which are the rule for turning a buffer's characters into a file's
  ;; bytes and back.
  ;;
  ;; **The codecs are Guile's, and that is the whole point of the shape
  ;; here.** `coding.c' is twelve thousand lines because it *implements*
  ;; the encodings - the UTF-8 machinery, the ISO-2022 state machines, the
  ;; composition handling. Guile has iconv, which has them all, so what is
  ;; ported is the layer Emacs has and iconv does not:
  ;;
  ;;   * a coding system as a *named thing* - `utf-8-unix' rather than
  ;;     "UTF-8" - carrying its base, its end-of-line convention and the
  ;;     encoding name the codec call takes (`coding-system-plist',
  ;;     `coding-system-base', `coding-system-eol-type');
  ;;   * `decode-coding-string' / `encode-coding-string' as the one place
  ;;     a buffer's characters meet bytes;
  ;;   * and `no-conversion' / `raw-text', which are the one case iconv
  ;;     cannot express: "do not convert" is not a charset conversion.
  ;;     They are the eight-bit representation in `character.sld'.
  ;;
  ;; This is the substitution AGENTS.md allows for a facility Guile
  ;; already has, the same way the line-break conventions lean on Guile's
  ;; ports. What is *not* substituted is the vocabulary: the names, the
  ;; EOL half of them, and which one a buffer is using are Emacs's.
  ;;
  ;; Not carried from `coding.c', each with what it would need:
  ;;
  ;;   * `utf-8-emacs', Emacs's own extended UTF-8 with a five-byte form
  ;;     for its byte characters. iconv has no such encoding, so it is the
  ;;     one case where a codec would have to be written by hand - on top
  ;;     of the eight-bit pair, which it uses.
  ;;   * The UTF-16 family. iconv has them, so they are table entries when
  ;;     something wants them; Emacs's `utf-16le-with-signature' versus
  ;;     `utf-16le' is exactly the BOM question its `:coding-type'
  ;;     distinguishes.
  ;;   * `undecided' as a *deferred* choice, which needs `set-auto-coding'
  ;;     (the `-*- coding: -*-' tag, the local-variables block, the BOM).
  ;;   * `:charset-list', `:mime-charset', `:ascii-compatible-p' and the
  ;;     rest of the plist: nothing here asks, and `charset.c' is not
  ;;     ported.
  ;;   * The ISO-2022 and CJK families, and the `utf-8-emacs-unix' style
  ;;     aliasing between a coding system and its EOL variants beyond the
  ;;     three below.

  (import
    ;; `define-custom' - the C variables `cus-start.el' makes
    ;; customizable (see the declaration below).
    (only (schemacs custom) define-custom)
    (scheme base)
    (scheme char)
    ;; The codec. `string->bytevector' / `bytevector->string' take the
    ;; encoding *name* iconv knows, which is what a coding system carries
    ;; beside its Lisp name.
    (ice-9 iconv)
    ;; `make-typed-array' is Guile's, not R7RS's: the answer is a
    ;; `u32vector' of code points and that is how one is made.
    ;; `make-typed-array', `array-ref' and `array-set!' are Guile's, not
    ;; R7RS's - `(scheme base)' has no generic array. NOTE that
    ;; `array-set!' takes the *value before the index*, which is the
    ;; opposite of `vector-set!'. `put-u8' / `get-u8' and the three port
    ;; settings are Guile's too.
    (only (guile) array-length array-ref array-set! ash catch logand logior lognot list-head
          make-hash-table hashq-set! hashq-ref hash-map->list
          make-typed-array
          ;; the two conversions `decode-coding-string' and
          ;; `encode-coding-string' make around `decode-eol' / `encode-eol',
          ;; which walk *lists* because the file path in `files.sld' hands
          ;; them one
          list->u32vector u32vector->list
          set-port-conversion-strategy! set-port-encoding!)
    (only (rnrs io ports) get-u8 put-u8)
    (only (schemacs character)
          byte8-to-char char-byte8? char-to-byte8 unibyte-to-char)
    ;; `find-operation-coding-system' matches a file name against the
    ;; alist's regexps, which is the same engine `string-match' reads.
    (only (schemacs search) string-match)
    ;; `detect-coding-region' and `decode-coding-region' need buffer access.
    ;; These imports sit below this library in Emacs's own graph
    ;; (`coding.c' calls into editfns/insdel), and none of them imports
    ;; coding, so there is no cycle here.
    (only (schemacs buffer) bufferp current-buffer text-editor-text
          validate-region with-current-buffer)
    (only (schemacs buffer-text) buffer-text-ref)
    (only (schemacs editfns) buffer-substring-no-properties delete-region insert
          point point-min point-max goto-char save-excursion)
    (only (schemacs insdel) insert-from-string)
    )

  (export
   ;; Reading and writing a stream one character at a time
   coding-setup-port! coding-read-char coding-write-char
   ;; The coding systems
   coding-system? make-coding-system
   coding-system-name coding-system-base coding-system-eol-type
   coding-system-iconv-name coding-system-raw?
   coding-system-mnemonic coding-system-bom
   coding-system-doc-string coding-system-aliases coding-system-list
   define-coding-system-alias
   check-coding-system
   coding-system-p
   ;; The registry lookup, Emacs's `CODING_SYSTEM_SPEC'. It is here for
   ;; the tests; nothing outside this file needs it, because the public
   ;; accessors take a name and do it themselves.
   find-coding-system
   coding-system-base-name coding-system-change-eol-conversion
   coding-system-change-text-conversion
   *coding-system-table*
   ;; The end-of-line half
   *max-eol-check-count* detect-eol bytes-have-null? adjust-coding-eol-type
   decode-eol encode-eol
   *last-coding-system-used*
   *coding-system-for-read* *coding-system-for-write*
   ;; Choosing by file name
   *file-coding-system-alist* find-operation-coding-system
   ;; Which coding system a file's bytes are in
   detect-coding-bytes detect-coding-system
   detect-coding-region detect-coding-string
   *coding-category-priority* *coding-categories-bound*
   ;; Converting
   decode-coding-string encode-coding-string
   decode-coding-region
   ;; The byte-stream form (`decode_coding' over a file's or a
   ;; process's bytes) - `coding.c' has one decoder, and both callers
   ;; use it.
   decode-coding-bytes
   )

  (begin

    (define-record-type <coding-system>
      ;; GNU Emacs keeps a coding system as a *symbol with a plist* -
      ;; `coding-system-plist' - so that `(coding-system-p 'utf-8-unix)'
      ;; and `buffer-file-coding-system' holding the symbol are the same
      ;; question. A record is this tree's spelling of that; the NAME it
      ;; carries is the symbol, so a coding system can be named and
      ;; compared the way Emacs's can.
      ;;
      ;;   NAME         the Lisp name, `utf-8-unix'
      ;;   BASE         the coding system this is a variant of,
      ;;                `utf-8' - Emacs's `coding-system-base'
      ;;   EOL-TYPE     `unix', `dos', `mac' or #f, the C's
      ;;                `:eol-type', which is what the `-unix' in the
      ;;                name means
      ;;   ICONV-NAME   the name iconv knows it by, or #f for the raw
      ;;                pair
      ;;   RAW?         #t for `no-conversion' and `raw-text', which are
      ;;                not a conversion at all
      ;;   MNEMONIC     the character the mode line shows for it - the
      ;;                C's `coding_attr_mnemonic', which `%z' reads
      ;;   BOM          the byte order mark this coding system writes, as
      ;;                a bytevector, or #f for one without - the C's
      ;;                `:bom', which `utf-8-with-signature' and the two
      ;;                `utf-16*-with-signature' systems carry. The mark is
      ;;                *consumed* on reading and written back on encoding,
      ;;                so a file that arrived with one leaves with one.
      ;;
      ;;                Emacs spells `:bom' as `t' and lets the codec know
      ;;                its own bytes (`utf-16le-with-signature' is
      ;;                `:endian 'little' + `:bom t'); the bytes are here
      ;;                because the codec is iconv's, which exposes no
      ;;                "what is your signature" question. Writing them is
      ;;                what keeps the byte order the file arrived in - an
      ;;                earlier version leaned on iconv's "UTF-16" and got
      ;;                the host's order instead.
      (make-coding-system name base eol-type iconv-name raw? mnemonic bom
                          docstring)
      coding-system?
      ;; The generated accessors are `-of' because they take the *record*:
      ;; the public names above take a coding system *name*, which is what
      ;; every caller has.
      (name coding-system-name-of)
      (base coding-system-base-of)
      (eol-type coding-system-eol-type-of)
      (iconv-name coding-system-iconv-name-of)
      (raw? coding-system-raw?-of)
      (mnemonic coding-system-mnemonic-of)
      (bom coding-system-bom-of)
      (docstring coding-system-docstring-of))

    (define *coding-system-table* (make-parameter #f))
    ;; ^ The registry, coding system *name* to `<coding-system>`. A
    ;; parameter so that a test can bind an empty one -
    ;; `*command-table*''s reason.
    ;;
    ;; **A hash table keyed by the symbol, which is GNU Emacs's shape** -
    ;; its `Vcoding_system_hash_table' is keyed by the coding system
    ;; symbol and `CODING_SYSTEM_SPEC' is one `Fgethash'. It was a list
    ;; with a linear walk, which is a different thing: measured, a
    ;; `hashq-ref' on a symbol is 0.017 us against 0.19 us for the walk,
    ;; and it does not get slower as the table grows.

    (define (%table)
      (or (*coding-system-table*)
          (let ((t (make-hash-table)))
            (*coding-system-table* t)
            t)))

    (define (register-coding-system! cs)
      ;; Put one in the registry under its own name. Emacs's
      ;; `Fputhash (this_name, this_spec, Vcoding_system_hash_table)'.
      ;;--------------------------------------------------------------
      (%table)
      (hashq-set! (*coding-system-table*) (coding-system-name-of cs) cs)
      cs)

    (define (coding-system-p thing)
      ;; GNU Emacs's `coding-system-p' (`coding.c:8594'): "Return t if
      ;; OBJECT is nil or a coding-system."
      ;;
      ;; **"or nil", and ours used to answer #f for it.** The docstring
      ;; this was copied from has those words in its first line and they
      ;; were dropped on the way in. Emacs reads a nil coding system as
      ;; "none named", which passes every check it makes - and
      ;; `check-coding-system' below answers nil for it too, so what a nil
      ;; then means on a save is the `undecided' case this tree carries as
      ;; the `undecided' coding system.
      ;;--------------------------------------------------------------
      (cond ((not thing) #t)
            ((symbol? thing) (if (find-coding-system thing) #t #f))
            (else #f)))

    (define (check-coding-system coding-system)
      ;; GNU Emacs's `check-coding-system' (`coding.c:8605'): "Check
      ;; validity of CODING-SYSTEM. If valid, return CODING-SYSTEM, else
      ;; signal a `coding-system-error' error. It is valid if it is nil or
      ;; a symbol defined as a coding system by the function
      ;; `define-coding-system'."
      ;;
      ;; Measured on Emacs 31.1: nil answers nil; a symbol that names
      ;; nothing signals with the message "Invalid coding system: X"; and
      ;; anything that is not a symbol at all - a string, a number - is a
      ;; `wrong-type-argument' *before* the lookup, which is why a string
      ;; is an error here where `coding-system-p' merely answers nil.
      ;;
      ;; Two departures, both named rather than hidden: Emacs's
      ;; `coding-system-error' is a condition *type* a caller can catch by
      ;; name, and this raises through `error', the one condition this
      ;; tree signals; and the offending object is not shown in the
      ;; type-error message, because printing an arbitrary Scheme object
      ;; the Emacs way needs `prin1', which lives above this library.
      ;; The callers that care are `set-buffer-file-coding-system' and
      ;; `select-safe-coding-system', both in `mule-cmds.sld'.
      ;;--------------------------------------------------------------
      (cond ((not coding-system) coding-system)
            ((not (symbol? coding-system))
             (error "Wrong type argument: symbolp"))
            ((find-coding-system coding-system) coding-system)
            (else
             (error (string-append "Invalid coding system: "
                                   (symbol->string coding-system))))))

    (define (find-coding-system name)
      ;; The `<coding-system>` NAME names, or #f.
      ;;
      ;; Emacs's `CODING_SYSTEM_SPEC (coding_system_symbol)', which is
      ;; `Fgethash' on the hash table - one lookup, no walk.
      ;;--------------------------------------------------------------
      (let ((table (*coding-system-table*)))
        (and table (hashq-ref table name))))

    (define (%coding-of name)
      ;; NAME as a `<coding-system>` record, or an error. The one place a
      ;; *record* is reached for, and it is internal: everything outside
      ;; this file names a coding system with its symbol, as Emacs does.
      ;;--------------------------------------------------------------
      (or (find-coding-system name)
          (error (string-append "Unknown coding system: "
                                (if (symbol? name)
                                    (symbol->string name)
                                    "?")))))

    ;;------------------------------------------------------------------
    ;; Reading a coding system's attributes
    ;;------------------------------------------------------------------
    ;;
    ;; **These take the *name*, which is the whole of the shape.** GNU
    ;; Emacs's `coding-system-eol-type' takes `utf-8-unix' and takes
    ;; `buffer-file-coding-system' - one shape, because a coding system in
    ;; Emacs *is* the symbol. Ours were `define-record-type' accessors
    ;; taking the record, so every caller had to know which of two things
    ;; it held, and the seven places that guessed wrong got a silent #f
    ;; followed by "expecting struct: #f" somewhere else.
    ;;
    ;; The record is now what the table *stores* and nothing more: the
    ;; lookup below is Emacs's `CODING_ATTR_*' over `CODING_SYSTEM_SPEC'.

    (define (coding-system-name cs)
      ;; The coding system's own name - the symbol it is registered under,
      ;; which is Emacs's `CODING_ID_NAME' reading the hash *key*.
      ;;--------------------------------------------------------------
      (if (find-coding-system cs)
          cs
          (error "Not a coding system:" cs)))

    (define (coding-system-base cs)
      ;; GNU Emacs's `coding-system-base': "Return the base coding system
      ;; of CODING-SYSTEM" - a *name*, and for a base it is its own:
      ;; `(coding-system-base 'utf-8)' is `utf-8'.
      ;;
      ;; The record's BASE field holds the base's *name* for a base and the
      ;; base's <coding-system> for a variant - Emacs's own shape, where a
      ;; variant's spec points at its parent - and this is the one place
      ;; that distinction is read.
      ;;--------------------------------------------------------------
      (let ((b (and cs (coding-system-base-of (%coding-of cs)))))
        (and b (if (coding-system? b) (coding-system-name-of b) b))))

    (define (coding-system-eol-type cs)
      ;; GNU Emacs's `coding-system-eol-type' (`coding.c:11657'): "Return
      ;; eol-type of CODING-SYSTEM. An eol-type is an integer 0, 1, 2, or
      ;; a vector of coding systems." Emacs answers a *number*; this tree
      ;; has always spoken the names `unix', `dos' and `mac', which is
      ;; what the C's integers are spelled with everywhere else in it.
      ;;--------------------------------------------------------------
      (coding-system-eol-type-of (%coding-of cs)))

    (define (coding-system-iconv-name cs)
      (coding-system-iconv-name-of (%coding-of cs)))

    (define (coding-system-raw? cs)
      (coding-system-raw?-of (%coding-of cs)))

    (define (coding-system-bom cs)
      ;; GNU Emacs's `:bom' (`coding.c'): the byte order mark CODING-SYSTEM
      ;; writes, or #f for one that writes none. Its
      ;; `utf-8-with-signature' and the two `utf-16*-with-signature'
      ;; systems are what it is for.
      ;;
      ;; The *bytes*, not a flag: Emacs's `:bom' is `t' and the codec knows
      ;; the mark from its `:endian', which iconv cannot be asked. See the
      ;; BOM field's note on the record.
      ;;--------------------------------------------------------------
      (coding-system-bom-of (%coding-of cs)))

    (define (coding-system-doc-string cs)
      ;; GNU Emacs's `coding-system-doc-string' (`mule.el:1045'): the
      ;; documentation string CODING-SYSTEM was defined with, or #f.
      ;;
      ;; Emacs's is in `mule.el' and reads the `:docstring' attribute; the
      ;; text is `*coding-system-docstrings*' above, which is Emacs 31.1's
      ;; own.
      ;;--------------------------------------------------------------
      (coding-system-docstring-of (%coding-of cs)))

    (define *coding-system-aliases* (make-hash-table))
    ;; ^ The alias list of each coding system, keyed by its canonical
    ;; name. Emacs keeps it in the spec (`AREF (spec, 1)`) with the
    ;; canonical name first and every alias appended; the record here is
    ;; shared by an alias and its target - as it is in Emacs, where both
    ;; names map to the *same* spec object - so the canonical name is a
    ;; key and this is the table.

    (define (coding-system-aliases cs)
      ;; GNU Emacs's `coding-system-aliases': "Return the list of aliases
      ;; of CODING-SYSTEM. The first element is CODING-SYSTEM itself."
      ;;
      ;; Measured on Emacs 31.1: `(coding-system-aliases 'utf-8)` is
      ;; `(utf-8 mule-utf-8 cp65001)` and `(coding-system-aliases 'dos)`
      ;; is `(undecided-dos dos)` - so an alias answers its *target's*
      ;; canonical name first, which is what `(car ...)` gives its one
      ;; caller (`print-coding-system-briefly`).
      ;;--------------------------------------------------------------
      (let* ((record (%coding-of cs))
             (name (coding-system-name-of record))
             (extra (hashq-ref *coding-system-aliases* name)))
        (cons name (if extra (list-copy extra) '()))))

    (define (define-coding-system-alias alias coding-system)
      ;; GNU Emacs's `define-coding-system-alias` (`coding.c:11612`):
      ;; "Define ALIAS as an alias for CODING-SYSTEM."
      ;;
      ;; The alias shares the target's *spec* - `Fputhash (alias, spec,
      ;; Vcoding_system_hash_table)` - so every accessor answers for it
      ;; exactly what it answers for the target, and the name the caller
      ;; used is not something the spec remembers. That is why the alias
      ;; list is a side table here (above) and why `coding-system-name`
      ;; still answers the name that was asked for.
      ;;
      ;; **A target whose eol is a vector gets subsidiaries**: the C's
      ;; `make_subsidiaries (alias)` makes `ALIAS-unix`, `ALIAS-dos` and
      ;; `ALIAS-mac` and defines each as an alias of the corresponding
      ;; variant - so `(define-coding-system-alias 'foo 'utf-8)` makes
      ;; `foo-unix` work. A coding system with a *fixed* eol (this tree's
      ;; `no-conversion`, whose eol-type is the symbol rather than `#f`)
      ;; has no variants and so gets none.
      ;;--------------------------------------------------------------
      (%define-coding-system-alias-1 alias (%coding-of coding-system))
      #f)

    (define (%define-coding-system-alias-1 alias record)
      (unless (symbol? alias)
        (error "Wrong type argument: symbolp" alias))
      (let ((canonical (coding-system-name-of record)))
        (hashq-set! *coding-system-aliases* canonical
                    (append (or (hashq-ref *coding-system-aliases* canonical) '())
                            (list alias)))
        (hashq-set! (*coding-system-table*) alias record)
        ;; The C recurses only for a vector eol type - our `#f`, the
        ;; marker a base carries - and `make_subsidiaries` builds each
        ;; name from the alias's own spelling.
        (unless (coding-system-eol-type-of record)
          (for-each
           (lambda (eol)
             (%define-coding-system-alias-1
              (string->symbol
               (string-append (symbol->string alias) "-" (symbol->string eol)))
              (%coding-of
               (string->symbol
                (string-append (symbol->string canonical) "-"
                               (symbol->string eol))))))
           '(unix dos mac))))
      alias)

    (define (coding-system-list . args)
      ;; GNU Emacs's `coding-system-list': every coding system name in the
      ;; registry, or - with a true BASE-ONLY - only the names that are
      ;; their own base, which is every name that is not an
      ;; `-unix'/`-dos'/`-mac' variant.
      ;;
      ;; The order is the table's and is not sorted; Emacs's own caller
      ;; sorts what it gets with `sort-coding-systems'.
      ;;--------------------------------------------------------------
      (let ((base-only (and (pair? args) (car args)))
            (names (map car (hash-map->list (lambda (k v) (cons k v))
                                            (*coding-system-table*)))))
        (if base-only
            (let loop ((n names) (acc '()))
              (cond ((null? n) (reverse acc))
                    ((eq? (coding-system-base (car n)) (car n))
                     (loop (cdr n) (cons (car n) acc)))
                    (else (loop (cdr n) acc))))
            names)))

    (define (coding-system-mnemonic cs)
      ;; GNU Emacs's `coding-system-mnemonic' (`mule.el:1019'): "Return
      ;; the mnemonic character of CODING-SYSTEM" - the one character the
      ;; mode line shows for it through `%z'. Emacs answers a *character*;
      ;; this answers the same, and the caller makes a string of it.
      ;;--------------------------------------------------------------
      (coding-system-mnemonic-of (%coding-of cs)))

    (define *coding-system-docstrings*
      ;; GNU Emacs's `coding-system-doc-string' (`mule.el:1045'). The text
      ;; each coding system was defined with - **Emacs 31.1's own words**,
      ;; emitted by a script that read them out of a running Emacs, the
      ;; method the charset registry's data used as well. Two of them
      ;; (`no-conversion' and `raw-text') are multi-line paragraphs, which
      ;; is why this is a table and not an argument at each call.
      ;;
      ;; A coding system with no entry here - every `-with-signature' one,
      ;; and `undecided' - answers #f, as Emacs answers nil for one
      ;; defined without a docstring.
      ;;--------------------------------------------------------------
      '((utf-8 . "UTF-8 (no signature (BOM))")
    (iso-latin-1 . "ISO 2022 based 8-bit encoding for Latin-1 (MIME:ISO-8859-1).")
    (iso-8859-1 . "ISO 2022 based 8-bit encoding for Latin-1 (MIME:ISO-8859-1).")
    (us-ascii . "Encode ASCII as-is and encode non-ASCII characters to `?'.")
    (no-conversion . "Do no conversion.\n\nWhen you visit a file with this coding, the file is read into a\nunibyte buffer as is, thus each byte of a file is treated as a\ncharacter.")
    (raw-text . "Raw text, which means text contains random 8-bit codes.\nEncoding text with this coding system produces the actual byte\nsequence of the text in buffers and strings.  An exception is made for\ncharacters from the `eight-bit' character set.  Each of them is encoded\ninto a single byte.\n\nWhen you visit a file with this coding, the file is read into a\nunibyte buffer as is (except for EOL format), thus each byte of a file\nis treated as a character.")
    (undecided . "No conversion on encoding, automatic conversion on decoding.")
    (japanese-shift-jis . "Shift-JIS 8-bit encoding for Japanese (MIME:SHIFT_JIS)")
    (chinese-big5 . "BIG5 8-bit encoding for Chinese (MIME:Big5)")
    (utf-8-with-signature . "UTF-8 (with signature (BOM))")
    (utf-16le-with-signature . "UTF-16 (little endian, with signature (BOM)).")
    (utf-16be-with-signature . "UTF-16 (big endian, with signature (BOM)).")
    (utf-16 . "UTF-16 (detect endian on decoding, use big endian on encoding with BOM).")
    (utf-16le . "UTF-16LE (little endian, no signature (BOM)).")
    (utf-16be . "UTF-16BE (big endian, no signature (BOM)).")))

    (define (%define-coding-system name eol-type iconv-name raw? mnemonic . rest)
      ;; REST is the optional byte order mark - `(coding-system-bom)`, a
      ;; bytevector. An optional argument rather than a required one
      ;; because only three entries in the whole table carry a mark.
      ;; One entry, and with it the two EOL variants Emacs derives. Its
      ;; naming is the C's: the base is the bare name, and a variant is
      ;; `NAME-EOLTYPE' - so `utf-8' gives `utf-8-unix', `utf-8-dos' and
      ;; `utf-8-mac', and each is a coding system in its own right, which
      ;; is why `buffer-file-coding-system' can hold either.
      ;;--------------------------------------------------------------
      (let* ((bom (if (pair? rest) (car rest) #f))
             ;; The `:docstring' attribute, from the table below - Emacs's
             ;; definition carries it inline, and it is a table here because
             ;; two of them are multi-line paragraphs.
             (docstring (let ((e (assq name *coding-system-docstrings*)))
                          (and e (cdr e))))
             (base (make-coding-system name name eol-type iconv-name raw?
                                       mnemonic bom docstring)))
        (register-coding-system! base)
        (for-each
         (lambda (eol)
           (register-coding-system!
            (make-coding-system
             (string->symbol (string-append (symbol->string name)
                                            "-" (symbol->string eol)))
             base eol iconv-name raw? mnemonic bom docstring)))
         '(unix dos mac))
        base))

    (define (%define-fixed-eol-coding-system name eol-type iconv-name raw? mnemonic)
      ;; GNU Emacs's *other* kind of `:eol-type' (`coding.c'): an integer
      ;; and not a vector of three. A coding system defined that way has
      ;; that one end of line and **no `-unix'/`-dos'/`-mac' variants** -
      ;; so Emacs's `find-file' names a NUL file's coding system the bare
      ;; `no-conversion', and there is no `no-conversion-unix' for it to
      ;; name. Measured: `(coding-system-eol-type 'no-conversion)' is `0'
      ;; and `(coding-system-p 'no-conversion-unix)' is nil, where
      ;; `raw-text' answers a *vector* of the three variants.
      ;;
      ;; `%define-coding-system' above is the vector case, which is nearly
      ;; every coding system; this is the integer case, which is exactly
      ;; one. Nothing else in the table is defined this way.
      ;;--------------------------------------------------------------
      (let ((cs (make-coding-system name name eol-type iconv-name raw?
                                    mnemonic #f
                                    (let ((e (assq name *coding-system-docstrings*)))
                                      (and e (cdr e))))))
        (register-coding-system! cs)
        cs))

    ;;------------------------------------------------------------------
    ;; The coding systems
    ;;------------------------------------------------------------------
    ;;
    ;; The core of `coding.c''s list. `nil' as the EOL of the base is the
    ;; C's: the bare name is the base, and every actual use is one of its
    ;; three variants.

    ;; The mnemonic each carries is Emacs 31.1's own answer for it -
    ;; `(coding-system-mnemonic 'utf-8)' is `?U', `iso-latin-1' `?1',
    ;; `us-ascii' `?-' and `no-conversion' `?=' - and it is the character
    ;; `%z' puts in the mode line.
    (define utf-8 (%define-coding-system 'utf-8 #f "UTF-8" #f #\U))
    (define iso-latin-1 (%define-coding-system 'iso-latin-1 #f "ISO-8859-1" #f #\1))
    (define iso-8859-1 (%define-coding-system 'iso-8859-1 #f "ISO-8859-1" #f #\1))
    (define us-ascii (%define-coding-system 'us-ascii #f "US-ASCII" #f #\-))
    ;; `no-conversion' and `raw-text' are the same bytes; they differ in
    ;; what Emacs does with the *end of line* - `raw-text' converts a CRLF
    ;; that looks like a DOS line end where `no-conversion' leaves every
    ;; byte alone - and that difference is in the EOL half, not the codec.
    ;; `no-conversion' is the one entry with a *fixed* eol and no
    ;; variants - see `%define-fixed-eol-coding-system'. Its end of line
    ;; is `unix' in Emacs's sense (the integer `0'), which is what makes
    ;; `adjust-coding-eol-type' leave the name alone and a NUL file's
    ;; coding system come out `no-conversion' rather than
    ;; `no-conversion-unix'.
    (define no-conversion
      (%define-fixed-eol-coding-system 'no-conversion 'unix #f #t #\=))
    (define raw-text (%define-coding-system 'raw-text #f #f #t #\t))
    ;; The UTF-16 family, which iconv has and Emacs names by whether the
    ;; byte order mark is written: `utf-16' is
    ;; `utf-16-with-signature', and the two explicit ones are the BOM
    ;; kept as a character - measured, `(decode-coding-string #vu8(255 254
    ;; 65 0 66 0) 'utf-16)' is `(65 66)' and `utf-16le' is `(65279 65 66)'.
    ;; `undecided' is the coding system that says nothing about the text
    ;; conversion - Emacs reads an all-ASCII file that declares nothing as
    ;; `undecided-unix', and its mnemonic is `-' (measured), which is the
    ;; `-' the mode line shows for such a file. Emacs carries it as a
    ;; *deferred* choice that a later operation can re-decide; here it
    ;; resolves at once, which is the departure named in this file's
    ;; header. The codec it resolves to is UTF-8, which is what Emacs 31
    ;; answers for it with `utf-8' preferred.
    (define undecided (%define-coding-system 'undecided #f "UTF-8" #f #\-))
    ;; `japanese-shift-jis' - the coding system the `sjis' category is
    ;; bound to, and the one Emacs reads the `encoding-test-files'
    ;; fixture `cp865.txt' as: its `\x8a' is a C1 control, which the
    ;; `charset' category rejects, and this is the next category that
    ;; matches. The *codec* is iconv's ("SHIFT-JIS"); what had to be
    ;; ported is the detector, below.
    (define japanese-shift-jis
      (%define-coding-system 'japanese-shift-jis #f "SHIFT-JIS" #f #\S))
    ;; `chinese-big5' - the `big5' category's coding system, and the same
    ;; story: iconv has the codec ("BIG5" - `a4 a4' is `\u4e2d', measured)
    ;; and what was missing is the detector.
    (define chinese-big5
      (%define-coding-system 'chinese-big5 #f "BIG5" #f #\B))
    ;; **The three `-with-signature' names**, whose mark is written from
    ;; this table rather than by the codec - see the BOM field on the
    ;; record and `write-file-code-points'.
    ;;
    ;; Emacs's own definitions (`mule-conf.el:1388-1456') are what the
    ;; triad mirrors: `utf-8-with-signature' is `:bom t' over the plain
    ;; UTF-8 codec, and the two UTF-16 ones are `:bom t' over the
    ;; *little*/*big* codec, which is why iconv's explicit-order names
    ;; carry them here and iconv's auto-detecting "UTF-16" does not.
    (define utf-8-with-signature
      (%define-coding-system 'utf-8-with-signature #f "UTF-8" #f #\U
                             #vu8(#xEF #xBB #xBF)))
    (define utf-16le-with-signature
      (%define-coding-system 'utf-16le-with-signature #f "UTF-16LE" #f #\U
                             #vu8(#xFF #xFE)))
    (define utf-16be-with-signature
      (%define-coding-system 'utf-16be-with-signature #f "UTF-16BE" #f #\U
                             #vu8(#xFE #xFF)))
    ;; `utf-16' is Emacs's `:endian 'big' with a `:bom' *cons* - "detect
    ;; endian on decoding, use big endian on encoding with BOM"
    ;; (`mule-conf.el:1458') - and iconv's "UTF-16" is exactly that codec:
    ;; measured, it reads either mark and writes `FE FF' plus big-endian
    ;; text. So it carries no mark of its own here; the codec's is the
    ;; right one, and adding another would double it.
    (define utf-16 (%define-coding-system 'utf-16 #f "UTF-16" #f #\U))
    (define utf-16le (%define-coding-system 'utf-16le #f "UTF-16LE" #f #\U))
    (define utf-16be (%define-coding-system 'utf-16be #f "UTF-16BE" #f #\U))

    ;; `mule-conf.el`'s four aliases (`:1324-1327`), which are what
    ;; `mode-line-change-eol` names when it asks for a bare `dos` or
    ;; `mac`. Emacs defines them where the coding systems are defined
    ;; and this table is that place. `binary` is included because it is
    ;; one of the four and costs nothing: `(coding-system-p 'binary)` is
    ;; t in Emacs.
    ;;
    ;; `iso-8859-1` is *not* an alias here: it is a coding system of its
    ;; own in this table, a departure named beside its definition above.
    (define-coding-system-alias 'binary 'no-conversion)
    (define-coding-system-alias 'unix 'undecided-unix)
    (define-coding-system-alias 'dos 'undecided-dos)
    (define-coding-system-alias 'mac 'undecided-mac)

    ;; The rest of `mule-conf.el`'s aliases whose targets this tree
    ;; carries (`:1370-1598`), so that `coding-system-aliases` and the
    ;; help text `print-coding-system-briefly` prints are Emacs's.
    ;; `iso-8859-1` is left out because it is a coding system of its own
    ;; here (the departure named beside its definition), and the ISO-2022,
    ;; CCL, `utf-8-emacs` and compound-text aliases because their targets
    ;; are not carried.
    (define-coding-system-alias 'latin-1 'iso-latin-1)
    (define-coding-system-alias 'mule-utf-8 'utf-8)
    (define-coding-system-alias 'cp65001 'utf-8)
    (define-coding-system-alias 'utf-16-le 'utf-16le-with-signature)
    (define-coding-system-alias 'utf-16-be 'utf-16be-with-signature)
    (define-coding-system-alias 'ascii 'us-ascii)
    (define-coding-system-alias 'iso-safe 'us-ascii)

    ;;------------------------------------------------------------------
    ;; Converting
    ;;------------------------------------------------------------------

    ;;------------------------------------------------------------------
    ;; A stream, one character at a time
    ;;------------------------------------------------------------------
    ;;
    ;; GNU Emacs's `coding.c' converts a *stream* with a state machine -
    ;; `decode_coding' and `encode_coding' - and the shape here is the
    ;; same walk: read or write one character, and where the coding system
    ;; cannot handle what it meets, put or take the raw byte instead.
    ;;
    ;; The mechanism is a Guile port that is both binary and encoded, and
    ;; it is worth writing down because it is not obvious: `put-u8' writes
    ;; a byte *unconverted* while `write-char' on the same port goes
    ;; through the encoding, and on the reading side `get-u8' takes a raw
    ;; byte while `read-char' decodes. Measured, both directions - a port
    ;; with "UTF-8" set wrote `61 e9 c3 a9 7a' from a char, a raw byte, a
    ;; char and a char, and read the four back as themselves.
    ;;
    ;; The one thing that has to be turned on is the *conversion
    ;; strategy*: by default a byte the encoding cannot decode is silently
    ;; replaced by U+FFFD, which is the mangling this whole layer exists
    ;; to stop, and there is then no way to tell that it happened.
    ;; `(set-port-conversion-strategy! port 'error)' makes `read-char'
    ;; signal instead, and the offending byte is still on the port - which
    ;; is what makes the recovery below exact rather than approximate.

    (define (coding-setup-port! port coding)
      ;; The port half of `setup_coding_system': what the port converts
      ;; with, and that a byte it cannot decode is an error rather than a
      ;; substitution.
      ;;
      ;; A `no-conversion' or `raw-text' port is left with no encoding at
      ;; all - nothing here calls `read-char' or `write-char' on one, so
      ;; there is nothing for an encoding to spoil.
      ;;--------------------------------------------------------------
      (if (coding-system-raw? coding)
            port
            (begin
              (set-port-encoding! port (coding-system-iconv-name coding))
              (set-port-conversion-strategy! port 'error)
              port)))

    (define (%error-port rest)
      ;; The port out of a `decoding-error''s arguments, where the byte
      ;; that could not be read still is.
      ;;--------------------------------------------------------------
      (let loop ((r rest))
        (cond ((null? r) #f)
              ((port? (car r)) (car r))
              (else (loop (cdr r))))))

    (define (coding-read-char port coding)
      ;; One character from PORT, decoded by CODING. EOF is the eof
      ;; object, as `read-char''s is.
      ;;
      ;; **A byte the coding system cannot decode becomes its byte
      ;; character**, which is Emacs's rule and not a recovery invented
      ;; here: measured on Emacs 31.1, the bytes `41 c3 28 42' read as
      ;; `utf-8' give `(65 4194243 40 66)' - `0x3FFFC3' for the C3, and
      ;; then `0x28' as an ordinary `(' because the scan *carries on from
      ;; the next byte*. The truncated `41 e2 82 42' gives
      ;; `0x3FFFE2, 0x3FFF82' - two byte characters - because 0x82 alone
      ;; is not a valid start either.
      ;;
      ;; Guile's recovery is the same, byte for byte, and that is what
      ;; makes this a port rather than an approximation: measured over the
      ;; same three files it answers `#\A (bad 195) #\( #\B',
      ;; `#\A (bad 226) (bad 130) #\B' and `#\A #\é #\B'.
      ;;--------------------------------------------------------------
      (if (coding-system-raw? coding)
            (let ((b (get-u8 port)))
              (if (eof-object? b) b (unibyte-to-char b)))
            ;; `char->integer' so that *every* answer is a code point:
            ;; `read-char' gives a character and `byte8-to-char' an
            ;; integer, and a caller walking a buffer must not have to ask
            ;; which it got - a byte character is precisely the one that
            ;; cannot be a character.
            (catch 'decoding-error
              (lambda ()
                (let ((c (read-char port)))
                  (if (eof-object? c) c (char->integer c))))
              (lambda (key . rest)
                (let ((err (%error-port rest)))
                  (if err
                      (let ((b (get-u8 err)))
                        (if (eof-object? b) b (byte8-to-char b)))
                      (error "coding-read-char: decoding error with no port")))))))

    (define (coding-write-char port c coding)
      ;; One code point to PORT, encoded by CODING - and a *byte character*
      ;; written as its raw byte instead, which is how the bytes above come
      ;; back out unchanged.
      ;;
      ;; The test is `char-byte8?' and not a caught error, because a
      ;; character the charset cannot represent is *not* an error: Emacs
      ;; answers `"?"' for `(encode-coding-string "é" 'us-ascii)' and
      ;; Guile's port does the same by the same strategy setting. The byte
      ;; characters are a different thing - a reserved range that is not a
      ;; character at all - and they take the byte branch before any
      ;; encoding sees them.
      ;;--------------------------------------------------------------
      (if (or (coding-system-raw? coding) (char-byte8? c))
          (put-u8 port (char-to-byte8 c))
          ;; `write-char' takes the *character first* and the port
          ;; second - the opposite of `put-u8'.
          (write-char (integer->char c) port))
      c)

    (define (decode-coding-string bytes coding)
      ;; GNU Emacs's `decode-coding-string' (`coding.c'): "Decode the
      ;; specified coding system... Return the decoded text as a string."
      ;;
      ;; **The answer is a `u32vector' of code points and not a Scheme
      ;; string, and it cannot be a string.** Emacs's answer is a string
      ;; because an Emacs string is a sequence of its characters, and its
      ;; characters include the eight-bit ones. Guile's do not: `(integer->
      ;; char 4194281)' is out of range, `#x3FFFE9' being far above
      ;; `#x10FFFF'. So the one value this whole layer exists to carry -
      ;; the raw byte that no charset could read - fits the *buffer* and
      ;; not a string, which is deviation #3 showing at the API rather than
      ;; in the store.
      ;;
      ;; This is also the type the buffer holds (`(schemacs editor
      ;; buffer-text)'), so `decode-coding-region' - which Emacs has and
      ;; this does not yet - is a copy rather than a conversion.
      ;;
      ;; `no-conversion' and `raw-text' are the eight-bit representation:
      ;; every byte becomes the code point `0x3FFF00 + byte', which is what
      ;; makes a file whose bytes are not valid in any charset survive a
      ;; round trip. Everything else is iconv's, by name.
      ;;--------------------------------------------------------------
      ;; CS is the *record*, because this is where the fields are read in
      ;; bulk; the `-of' accessors take it and the public ones take a name.
      ;;
      ;; **The line ends are converted last**, because that is where the C
      ;; puts it: `decode_coding' runs the codec over the bytes and then
      ;; `decode_eol' over what it produced. It is easy to leave out here
      ;; because the *file* path in `files.sld' applies it itself - so
      ;; every file read and written was right while this API was not, and
      ;; `(decode-coding-string "a\r\nb" 'utf-8-dos)' answered the CR as
      ;; well as the LF. Measured on Emacs 31.1: `utf-8-dos' gives
      ;; `(97 10 98)', `utf-8-unix' `(97 13 10 98)', `utf-8-mac'
      ;; `(97 10 10 98)', `raw-text' `(97 10 98)' and `no-conversion'
      ;; `(97 13 10 98)'.
      (let* ((bv (if (string? bytes) (string->utf8 bytes) bytes))
             ;; **A coding system that has not named an end of line gets
             ;; one from the text**, which is the C's `detect_eol' inside
             ;; the decoder: `coding->eol_type' is a *vector* for an
             ;; undecided one and the C settles it from the bytes. Measured
             ;; on Emacs 31.1, `(decode-coding-string "a\r\nb" 'utf-8)' is
             ;; `(97 10 98)' and so are the CR-only and LF-only forms -
             ;; every line ending comes back as LF.
             ;;
             ;; **The NUL rule is *not* applied here, and that is
             ;; measured.** `coding-system-for-file' turns a NUL into
             ;; `unix' so a binary file's line ends are left alone - that
             ;; is `detect_coding_system''s rule - but this function still
             ;; converts: Emacs answers `(97 0 10 98)' for `"a\0\r\nb"'
             ;; read as `utf-8' or as `raw-text', the CRLF gone.
             (coding (if (coding-system-eol-type coding)
                         coding
                         (or (adjust-coding-eol-type coding (detect-eol bv))
                             coding)))
             (cs (%coding-of coding))
             (out
              (cond
               ((coding-system-raw?-of cs)
                (let* ((n (bytevector-length bv))
                       (out (make-typed-array 'u32 0 n)))
                  (let loop ((i 0))
                    (if (>= i n)
                        out
                        (begin
                          ;; `UNIBYTE_TO_CHAR' and not `BYTE8_TO_CHAR': ASCII
                          ;; is itself. Measured - Emacs decodes the Latin-1
                          ;; file with `no-conversion' to `(99 97 102 4194281
                          ;; ...)', the letters unchanged and only the two high
                          ;; bytes as byte characters.
                          (array-set! out (unibyte-to-char (bytevector-u8-ref bv i)) i)
                          (loop (+ i 1)))))))
               (else
                (guard (e (#t (%decode-with-fallback bv cs)))
                  (let* ((str (bytevector->string bv (coding-system-iconv-name-of cs)))
                         (n (string-length str))
                         (out (make-typed-array 'u32 0 n)))
                    (let loop ((i 0))
                      (if (>= i n)
                          out
                          (begin
                            (array-set! out (char->integer (string-ref str i)) i)
                            (loop (+ i 1)))))))))))
        (list->u32vector (decode-eol (u32vector->list out) coding))))

    (define (%decode-with-fallback bv cs)
      ;; What a coding system does with a byte its charset cannot read.
      ;;
      ;; **It does not fail**, and that is Emacs's rule rather than a
      ;; leniency here: `(decode-coding-string (unibyte-string 99 97 102
      ;; 233) 'utf-8)' answers the *eight-bit* character for the 233, and
      ;; reading the same bytes from a file with `utf-8' gives the same
      ;; answer - measured, `(99 97 102 4194281 ...)' where 4194281 is
      ;; `#x3FFFE9'. The C reaches it through
      ;; `DECODE_COMPOSITION_FAILURE' (`coding.c'), which writes the raw
      ;; bytes out as byte-8 characters and carries on rather than
      ;; signalling.
      ;;
      ;; Guile's iconv is strict, so this walks the bytes *only when it
      ;; has refused the whole input*: at each position the longest
      ;; sequence that decodes on its own is taken, and a byte that
      ;; decodes as nothing is its eight-bit character. The common case
      ;; never comes here, which is why the walk can afford to ask iconv
      ;; once per character.
      ;;--------------------------------------------------------------
      (let* ((enc (coding-system-iconv-name-of cs))
             (n (bytevector-length bv))
             (acc '()))
        (let loop ((i 0) (out '()))
          (if (>= i n)
              (let* ((lst (reverse out))
                     (m (length lst))
                     (v (make-typed-array 'u32 0 m)))
                (let fill ((j 0) (l lst))
                  (if (null? l)
                      v
                      (begin (array-set! v (car l) j) (fill (+ j 1) (cdr l)))))
                (set! acc v)
                acc)
              (let try ((len (min 4 (- n i))))
                (cond
                 ((<= len 0)
                  ;; nothing here decodes: the byte is itself
                  (loop (+ i 1)
                        (cons (byte8-to-char (bytevector-u8-ref bv i)) out)))
                 (else
                  (let ((piece (guard (e (#t #f))
                                 (bytevector->string
                                  (bytevector-copy bv i (+ i len)) enc))))
                    (if (and piece (= 1 (string-length piece)))
                        (loop (+ i len)
                              (cons (char->integer (string-ref piece 0)) out))
                        (try (- len 1)))))))))))


    (define (decode-coding-bytes bytes coding)
      ;; BYTES through CODING: the code points out, with the coding
      ;; system's end-of-line conversion applied - GNU Emacs's
      ;; `decode_coding', which `after-insert-file-set-coding' runs over
      ;; what `insert-file-contents' put in the buffer.
      ;;
      ;; The answer is a *list of code points* rather than a string, and
      ;; it has to be: a byte the coding system cannot decode becomes a
      ;; byte character, and `#x3FFFE9' is above Guile's `#x10FFFF', so
      ;; there is no string that holds it.
      ;;
      ;; **The byte order mark is consumed here**, as the C's
      ;; `decode_coding' consumes it for a `-with-signature' coding system:
      ;; it is a signature on the byte stream and not text, so it is not in
      ;; the buffer and cannot come back out of it. Guile's ports do this
      ;; themselves for UTF-8, but *not* for the explicit-endian codecs -
      ;; measured, `"UTF-16LE"' on `FF FE 41 00' answers `(65279 65)'
      ;; where `"UTF-16"' answers `(65)' - so it is done at the byte level
      ;; here for every coding system that carries one.
      ;;--------------------------------------------------------------
      (let* ((mark (coding-system-bom coding))
             (n (if mark (bytevector-length mark) 0))
             (bytes (if (and mark
                             (>= (bytevector-length bytes) n)
                             (equal? (bytevector-copy bytes 0 n) mark))
                        ;; `mark' is the signature the coding system declares,
                        ;; so a match *is* the mark - no search, and no
                        ;; stripping of a U+FEFF that is really text.
                        (bytevector-copy bytes n (bytevector-length bytes))
                        bytes)))
        (call-with-port (open-input-bytevector bytes)
            (lambda (port)
              (coding-setup-port! port coding)
              (let loop ((acc '()))
                (let ((c (coding-read-char port coding)))
                  (if (eof-object? c)
                      (decode-eol (reverse acc) coding)
                      (loop (cons c acc)))))))))

    (define (encode-coding-string string coding)
      ;; GNU Emacs's `encode-coding-string': STRING is the buffer's
      ;; characters and the answer is the file's *bytes*. A bytevector and
      ;; not a string, because Emacs's answer is a unibyte string - a
      ;; string of bytes - and this tree has no such thing.
      ;;
      ;; **The line ends go in first**, the mirror of the read and for the
      ;; same reason: `encode_coding' runs `encode_eol' and then the codec.
      ;; Measured on Emacs 31.1, `"a\nb"' out: `utf-8-dos' gives
      ;; `(97 13 10 98)', `utf-8-unix' `(97 10 98)', and both `raw-text'
      ;; and `no-conversion' `(97 10 98)'.
      ;;--------------------------------------------------------------
      (let* ((cs (%coding-of coding))
             ;; TEXT is a `u32vector' of code points, as a string's
             ;; characters are - see the note on `decode-coding-string' for
             ;; why it cannot be a Scheme string. The round trip through a
             ;; list is `encode-eol''s, which walks one because the file
             ;; path in `files.sld' hands it one.
             (string (list->u32vector (encode-eol (u32vector->list string) coding)))
             (n (array-length string)))
        (cond
         ((coding-system-raw?-of cs)
          (let ((out (make-bytevector n)))
            (let loop ((i 0))
              (if (>= i n)
                  out
                  (begin
                    (bytevector-u8-set! out i (char-to-byte8 (array-ref string i)))
                    (loop (+ i 1)))))))
         (else
          (let ((s (make-string n)))
            (let loop ((i 0))
              (if (>= i n)
                  (string->bytevector s (coding-system-iconv-name-of cs))
                  (let ((c (array-ref string i)))
                    (if (> c #x10FFFF)
                        (error (string-append
                                "Character out of range for "
                                (symbol->string (coding-system-name-of cs))
                                ": " (number->string c)))
                        (begin
                          (string-set! s i (integer->char c))
                          (loop (+ i 1))))))))))))

    ;;------------------------------------------------------------------
    ;; The end-of-line half
    ;;------------------------------------------------------------------
    ;;
    ;; Emacs keeps the line-end convention *inside* the coding system -
    ;; that is what the `-unix' in `utf-8-unix' is - and so does this:
    ;; `coding-system-eol-type' answers `unix', `dos' or `mac', and
    ;; `decode-eol' and `encode-eol' below are the whole of applying it.
    ;;
    ;; **The two functions that used to sit here are gone** -
    ;; `eol-type->line-break' and `line-break->eol-type', which mapped an
    ;; EOL type to `(schemacs editor engine)`'s old `line-break-*' values
    ;; and back. Nothing called them (not this library, not the tests),
    ;; and the values they named went with the engine's line-break state
    ;; machine the engine no longer has.

    (define coding-system-base-name coding-system-base)
    ;; ^ The same function under the name it had before `coding-system-base'
    ;; was written - Emacs's `CODING_ATTR_BASE_NAME''s spelling. Kept so
    ;; that the eol helper below and the tests read as they did.

    (define (%eol-variant name eol-type)
      ;; `NAME-EOLTYPE`, if the table has it. Emacs's `(aref orig-eol-type
      ;; i)` reaches the variant through the base's vector; ours are names
      ;; in the table, as everywhere else.
      ;;--------------------------------------------------------------
      (let ((n (string->symbol
                (string-append (symbol->string name) "-"
                               (symbol->string eol-type)))))
        (and (coding-system-p n) n)))

    (define (coding-system-change-eol-conversion coding-system eol-type)
      ;; GNU Emacs's `coding-system-change-eol-conversion'
      ;; (`mule-cmds.el:182`): "Return a coding system which differs from
      ;; CODING-SYSTEM in EOL conversion." EOL-TYPE is `unix`, `dos`,
      ;; `mac`, or nil for "detect it".
      ;;
      ;; Emacs's three `cond` branches are its `(vectorp orig-eol-type)`
      ;; test - here "the eol is not settled", which is the `#f` a base
      ;; carries - and the two number cases. **The vector case answers
      ;; the *variant* of the coding system asked for**, so `(utf-8 dos)`
      ;; is `utf-8-dos`; the number case strips back to the base when no
      ;; eol is given.
      ;;
      ;; A variant's record points at its base's record, while a base's
      ;; (and a fixed-eol coding system's, like `no-conversion`) points at
      ;; its own *name* - and that is the distinction the last branch
      ;; needs: only a variant has variants to switch between.
      ;;--------------------------------------------------------------
      (let* ((record (%coding-of coding-system))
             (base (coding-system-base coding-system))
             (orig-eol (coding-system-eol-type-of record))
             (variant? (coding-system? (coding-system-base-of record))))
        (cond
         ((not orig-eol)
          (if (not eol-type)
              coding-system
              (%eol-variant (coding-system-name-of record) eol-type)))
         ((not eol-type) base)
         ((eq? eol-type orig-eol) coding-system)
         (variant? (%eol-variant base eol-type))
         (else #f))))

    (define (coding-system-change-text-conversion coding-system coding)
      ;; GNU Emacs's `coding-system-change-text-conversion'
      ;; (`mule-cmds.el:213`): "Return a coding system which differs from
      ;; CODING-SYSTEM in text conversion."
      ;;
      ;; It is `coding-system-change-eol-conversion` with CODING as the
      ;; base and the *old* eol carried over - which is how `dos` (an
      ;; alias of `undecided-dos`) becomes `utf-8-dos` when merged with a
      ;; UTF-8 buffer. The C spells the eol as a number and looks it up in
      ;; `[unix dos mac]`; ours is already the symbol.
      ;;--------------------------------------------------------------
      (let ((eol-type (coding-system-eol-type coding-system)))
        (coding-system-change-eol-conversion
         (if coding coding 'undecided)
         (if (symbol? eol-type) eol-type #f))))

    ;;------------------------------------------------------------------
    ;; Which end of line a file uses
    ;;------------------------------------------------------------------
    ;;
    ;; GNU Emacs's `detect_eol' (`coding.c:6374') and `adjust_coding_eol_type'
    ;; (`:6470'). **The convention is detected only when the coding system
    ;; has not already named one** - the C's `(VECTORP (eol_type))', the
    ;; eol-type of an `undecided' coding system - so a file that says
    ;; `-*- coding: utf-8-unix -*-' keeps UNIX whatever its bytes look
    ;; like, and a file that says only `utf-8' gets what it turns out to
    ;; be. Measured on Emacs 31.1: a CRLF file with `-*- coding: utf-8 -*-'
    ;; is `utf-8-dos', and the same file with `-*- coding: utf-8-unix -*-'
    ;; is `utf-8-unix'.

    (define *max-eol-check-count* 3)   ;; coding.c:6371

    (define (%eol-seen seen this)
      ;; The C's inner rule: the first break sets the answer, an agreeing
      ;; one changes nothing, a stray CR in a DOS file is forgiven (CR
      ;; followed by CRLF is CRLF), and any other disagreement collapses
      ;; to LF and stops the scan.
      ;;
      ;; The C `break's on the collapse; this does not, and that is the
      ;; same answer - `'lf' can never be changed to anything else by the
      ;; rules above, so carrying on reads the same as stopping.
      ;;--------------------------------------------------------------
      (cond ((eq? seen 'none) this)
            ((eq? seen this) seen)
            ((or (and (eq? seen 'cr) (eq? this 'crlf))
                 (and (eq? seen 'crlf) (eq? this 'cr)))
             'crlf)
            (else 'lf)))

    (define (%eol-seen->eol-type seen)
      ;; The mapping `adjust_coding_eol_type' makes (`coding.c:6476'):
      ;; the C's `detect_eol' answers a bitmask - `EOL_SEEN_LF',
      ;; `EOL_SEEN_CRLF' or `EOL_SEEN_CR' - and this is the coding
      ;; system's eol type it stands for.
      ;;
      ;; Leaving it out is not a small omission: `'lf' is not a coding
      ;; system's eol type, so the name built from it is `utf-8-lf', which
      ;; no table has - and the failure surfaces as "Unknown coding
      ;; system: ?" from three functions away.
      ;;--------------------------------------------------------------
      (case seen
        ((lf) 'unix)
        ((crlf) 'dos)
        ((cr) 'mac)
        (else 'unix)))

    (define (detect-eol bytes)
      ;; GNU Emacs's `detect_eol': the end-of-line convention BYTES use,
      ;; as `'unix', `'dos' or `'mac'.
      ;;
      ;; It is not "the first break wins": up to `MAX_EOL_CHECK_COUNT'
      ;; breaks are read, and a file whose breaks disagree is a UNIX file.
      ;; Emacs reads whole *bytes* here rather than characters, and so
      ;; does this - the scan runs before anything has been decoded, which
      ;; is the point of it.
      ;;
      ;; The C's UTF-16 half is not carried: it is the same scan looking
      ;; every other byte, and it needs the coding system's byte order,
      ;; which is what `detect_coding' decided just above it.
      ;;--------------------------------------------------------------
      (%eol-seen->eol-type (%detect-eol-raw bytes)))

    (define (%detect-eol-raw bytes)
      ;; The C's `detect_eol' answer before `adjust_coding_eol_type': one
      ;; of the symbols `'none', `'lf', `'crlf' or `'cr'. `detect-eol'
      ;; above maps the no-break case to `'unix' for its callers, while
      ;; `detect-coding-system' must keep `'none' distinct: Emacs answers
      ;; `(utf-8)' rather than `(utf-8-unix)' for a region with no line
      ;; break.
      ;;--------------------------------------------------------------
      (let ((n (bytevector-length bytes)))
        (let loop ((i 0) (total 0) (seen 'none))
          (if (or (>= i n) (= total *max-eol-check-count*))
              seen
              (let ((b (bytevector-u8-ref bytes i)))
                (cond
                 ((and (= b 13) (< (+ i 1) n)
                       (= (bytevector-u8-ref bytes (+ i 1)) 10))
                  (loop (+ i 2) (+ total 1) (%eol-seen seen 'crlf)))
                 ((= b 10) (loop (+ i 1) (+ total 1) (%eol-seen seen 'lf)))
                 ((= b 13) (loop (+ i 1) (+ total 1) (%eol-seen seen 'cr)))
                 (else (loop (+ i 1) total seen))))))))

    (define (bytes-have-null? bytes)
      ;; Whether a NUL byte appears - the C's `null_byte_found'
      ;; (`coding.c:8930'): "if the text contains NUL, it is binary, so
      ;; end of line is UNIX and there is nothing to convert."
      ;;--------------------------------------------------------------
      (let ((n (bytevector-length bytes)))
        (let loop ((i 0))
          (cond ((>= i n) #f)
                ((= 0 (bytevector-u8-ref bytes i)) #t)
                (else (loop (+ i 1)))))))

    (define (adjust-coding-eol-type coding eol-type)
      ;; GNU Emacs's `adjust_coding_eol_type' (`coding.c:6470'): CODING
      ;; with EOL-TYPE settled - which it does *only* when CODING has not
      ;; named one already, that being what the C's `(VECTORP
      ;; (eol_type))' test says.
      ;;--------------------------------------------------------------
      (cond ((not coding) #f)
            ;; `(coding-system-eol-type coding)' is #f when the name does
            ;; not settle the eol - which is what "undecided" is here, and
            ;; is the C's `(VECTORP (eol_type))' test.
            ((coding-system-eol-type coding) coding)
            ((eq? eol-type 'none) coding)
            (else (coding-system-change-eol-conversion coding eol-type))))

    ;;------------------------------------------------------------------
    ;; Converting the line ends of a value
    ;;------------------------------------------------------------------
    ;;
    ;; GNU Emacs's `decode_eol' and `encode_eol' (`coding.c'): the EOL
    ;; half of a coding system, run over what the codec produced - a
    ;; whole-value pass in the C too, not part of the character state
    ;; machine. Measured on Emacs 31.1, both directions:
    ;;
    ;;   decode `utf-8-dos'   "a\r\nb" -> (97 10 98)
    ;;   decode `utf-8-unix'  "a\r\nb" -> (97 13 10 98)   ; the CR stays
    ;;   decode `utf-8-mac'   "a\rb"   -> (97 10 98)
    ;;   encode `utf-8-dos'   "a\nb"   -> (97 13 10 98)
    ;;   encode `utf-8-mac'   "a\nb"   -> (97 13 98)
    ;;
    ;; The `unix' case is the C's first line - "if UNIX, return" - which
    ;; is why a UNIX coding system never touches a CR.

    (define (decode-eol points coding)
      ;; The characters the file's line ends become: every CR of a CR-LF
      ;; pair goes for `dos', every CR goes for `mac', and `unix' is left
      ;; alone. POINTS is a list of code points.
      ;;--------------------------------------------------------------
      (let ((eol (coding-system-eol-type coding)))
        (case eol
          ((mac) (map (lambda (c) (if (= c 13) 10 c)) points))
          ((dos)
           (let loop ((p points) (acc '()))
             (cond ((null? p) (reverse acc))
                   ((and (= (car p) 13) (pair? (cdr p)) (= (cadr p) 10))
                    (loop (cdr p) acc))
                   (else (loop (cdr p) (cons (car p) acc))))))
          (else points))))

    (define (encode-eol points coding)
      ;; ... and back out: every LF becomes CR-LF for `dos' and CR for
      ;; `mac'. A CR of its own is left where it is, exactly as the C
      ;; leaves it - the round trip is then the identity for a file whose
      ;; only CRs are DOS line ends.
      ;;--------------------------------------------------------------
      (let ((eol (coding-system-eol-type coding)))
        (case eol
          ((mac) (map (lambda (c) (if (= c 10) 13 c)) points))
          ((dos)
           ;; ACC is built backwards and reversed at the end, so the CR-LF
           ;; pair goes on in *reverse* - the LF first, then the CR. The
           ;; other way round reads correctly and writes `10 13'.
           (let loop ((p points) (acc '()))
             (cond ((null? p) (reverse acc))
                   ((= (car p) 10) (loop (cdr p) (cons 10 (cons 13 acc))))
                   (else (loop (cdr p) (cons (car p) acc))))))
          (else points))))

    ;;------------------------------------------------------------------
    ;; Which coding system a file's bytes are in
    ;;------------------------------------------------------------------
    ;;
    ;; GNU Emacs's `detect_coding_system' (`coding.c:8686'): the bytes in,
    ;; the coding system that could have produced them out. This is the
    ;; *statistical* detector, which `set-auto-coding' is not: a
    ;; declaration a file makes is used as given and this is never
    ;; consulted, so a file saying `-*- coding: latin-1 -*-' is right even
    ;; when its bytes would score as UTF-8.
    ;;
    ;; **It is a walk over *categories*, each with a detector**, and each
    ;; detector is asked only what the ones before it have not settled.
    ;; The three masks are the C's own: `checked' (this detector has run),
    ;; `rejected' (this category cannot be it) and `found' (it can).
    ;;
    ;; **What is not carried, and what each thing would actually take.**
    ;; Written this way because the first version of this paragraph said
    ;; the unbound categories were "a configuration the C already has a
    ;; branch for" - which is true of the code and tells you nothing about
    ;; the work, and which turned out to hide five detectors that are 40
    ;; to 80 lines of arithmetic behind one that is a state machine.
    ;;
    ;;   `detect_coding_iso_2022'   259 lines, and it *is* a state
    ;;                              machine. The one genuinely large
    ;;                              detector. iconv has the codecs
    ;;                              (`ISO-2022-JP' works), so the
    ;;                              detector is the whole of the cost.
    ;;   `emacs-mule'               80 lines, and *no iconv equivalent
    ;;                              exists* - Emacs's own encoding. The
    ;;                              detector alone would be useless.
    ;;   `detect_coding_utf_16'     79 lines, plus the `utf-16-auto'
    ;;                              mapping in the walk and two category
    ;;                              bindings. Would close BOM-less UTF-16,
    ;;                              which currently falls to `undecided'.
    ;;   `ccl'                      38 lines - and **Emacs has nothing
    ;;                              bound to this category either**
    ;;                              (`coding-system-priority-list' has no
    ;;                              ccl entry). Not a gap at all: the
    ;;                              unbound branch is Emacs's own answer.
    ;;   `sjis', `big5'             50 and 42 lines, arithmetic, no
    ;;                              charsets. **Both ported** - they were
    ;;                              never in the hard group.
    ;;
    ;; What is left is therefore iso-2022, emacs-mule, and the BOM-less
    ;; UTF-16 detection. A file whose bytes none of them can read still
    ;; falls to `no-conversion', in which the *bytes* survive.

    (define *coding-categories*
      ;; The categories in the C's enum order (`coding.c:476'), because a
      ;; mask is a bit position and the order has to be the C's.
      '(iso-7 iso-7-tight iso-8-1 iso-8-2 iso-7-else iso-8-else
        utf-8-auto utf-8-nosig utf-8-sig
        utf-16-auto utf-16-be utf-16-le utf-16-be-nosig utf-16-le-nosig
        charset sjis big5 ccl emacs-mule
        raw-text undecided))

    (define (%category-index category)
      (let loop ((cs *coding-categories*) (i 0))
        (cond ((null? cs) #f)
              ((eq? (car cs) category) i)
              (else (loop (cdr cs) (+ i 1))))))

    (define (%mask category)
      (expt 2 (%category-index category)))

    (define (%category-mask-through last)
      ;; The C's masks-as-a-union idiom: the OR of every category up to
      ;; and including LAST in the enum order.
      (let loop ((cs *coding-categories*) (m 0))
        (cond ((null? cs) m)
              (else (let ((m (logior m (%mask (car cs)))))
                      (if (eq? (car cs) last) m (loop (cdr cs) m)))))))

    (define *category-mask-utf-8*
      ;; `CATEGORY_MASK_UTF_8': the three UTF-8 categories are one
      ;; question - a detector rejects or accepts all three at once.
      (%category-mask-through 'utf-8-sig))

    (define *category-mask-any*
      ;; `CATEGORY_MASK_ANY': every category that *has* a detector.
      ;; `raw-text''s is NULL (`coding.c:5856'), which is why the walk
      ;; stops before it and why it is not in here.
      (%category-mask-through 'emacs-mule))

    (define *category-mask-utf-16*
      ;; `CATEGORY_MASK_UTF_16': the five UTF-16 categories are one
      ;; question, and this is the one detector that answers *which* byte
      ;; order as well as whether - so it sets and clears the five
      ;; separately rather than all at once as the UTF-8 one does.
      (let loop ((cs '(utf-16-auto utf-16-be utf-16-le
                       utf-16-be-nosig utf-16-le-nosig))
                 (m 0))
        (if (null? cs) m (loop (cdr cs) (logior m (%mask (car cs)))))))

    (define *category-mask-not-utf-16*
      ;; The C's `~CATEGORY_MASK_UTF_16` - every category *except* the
      ;; five, which is what a NUL byte rules out. Intersected with
      ;; `CATEGORY_MASK_ANY' because the C's `~' also covers the
      ;; categories the walk never visits, and those cannot matter.
      (logand *category-mask-any* (lognot *category-mask-utf-16*)))

    (define *category-mask-charset* (%mask 'charset))
    (define *category-mask-raw-text* (%mask 'raw-text))

    (define *coding-category-priority*
      ;; `coding-category-list' as Emacs 31.1 answers it, measured rather
      ;; than taken from the C - the list is Emacs's to change, and this
      ;; is the order every answer below was checked against.
      '(utf-8-nosig iso-7 charset iso-7-else iso-8-else emacs-mule
        raw-text iso-7-tight iso-8-1 iso-8-2
        utf-8-auto utf-8-sig
        utf-16-auto utf-16-be utf-16-le utf-16-be-nosig utf-16-le-nosig
        sjis big5 ccl))

    (define *coding-categories-bound*
      ;; Which coding system each category has, which is Emacs's
      ;; `(coding-system-priority-list)' - `utf-8 iso-2022-7bit
      ;; iso-latin-1 ...' - narrowed to the coding systems this tree
      ;; carries. A category not here has *nothing* bound to it, which is
      ;; the C's `this->id < 0' case.
      '((utf-8-nosig . utf-8)
        (charset     . iso-latin-1)
        (sjis        . japanese-shift-jis)
        (big5        . chinese-big5)
        ;; The UTF-16 family. Emacs names the three with-signature ones
        ;; apart - `utf-16-with-signature', `utf-16be-with-signature',
        ;; `utf-16le-with-signature' - because its `:coding-type' carries
        ;; the byte order *and* whether a mark is written. iconv's "UTF-16"
        ;; is one codec that reads whichever mark is there, so all three
        ;; answer it here; the detector still tells the walk which order it
        ;; saw, which is what the `utf-16-auto' mapping below is for. The
        ;; two `-nosig' ones are the explicit-order codecs, which is what
        ;; iconv's "UTF-16BE"/"UTF-16LE" are.
        (utf-16-auto . utf-16)
        (utf-16-be   . utf-16)
        (utf-16-le   . utf-16)
        (utf-16-be-nosig . utf-16be)
        (utf-16-le-nosig . utf-16le)
        (raw-text    . raw-text)))

    (define-record-type <detection-info>
      ;; GNU Emacs's `struct coding_detection_info': the three masks a
      ;; walk carries between its detectors.
      (make-detection-info checked rejected found)
      detection-info?
      (checked detection-info-checked set!detection-info-checked)
      (rejected detection-info-rejected set!detection-info-rejected)
      (found detection-info-found set!detection-info-found))

    (define (%reject! info mask)
      ;; **`logior', not `+`.** The C's masks are bit sets and it writes
      ;; them with `|=`. Summed, a bit that is set twice carries into the
      ;; one above it - and the utf-8 detector's mask overlaps the
      ;; per-category bits the walk sets beside it, so the carries land
      ;; immediately. The symptoms are not subtle and not near the cause:
      ;; `(logand rejected CATEGORY_MASK_ANY) == CATEGORY_MASK_ANY' then
      ;; never holds, so a file no detector accepted was *not* reported as
      ;; `no-conversion'.
      ;;--------------------------------------------------------------
      (set!detection-info-rejected info
        (logior (detection-info-rejected info) mask)))

    (define (%found! info mask)
      (set!detection-info-found info
        (logior (detection-info-found info) mask)))

    (define (%utf-8-bom? bytes)
      ;; The three bytes of a UTF-8 byte order mark, which the C requires
      ;; to be at the head of the source (`coding.c:5818').
      (and (<= 3 (bytevector-length bytes))
           (= (bytevector-u8-ref bytes 0) #xEF)
           (= (bytevector-u8-ref bytes 1) #xBB)
           (= (bytevector-u8-ref bytes 2) #xBF)))

    (define (%utf-8-lead-length c)
      ;; The C's `UTF_8_2/3/4_OCTET_LEADING_P': how many bytes the lead C
      ;; opens, or 0 for a byte that leads nothing. The C's five-octet
      ;; case (`UTF_8_5_OCTET_LEADING_P (c) && c <
      ;; MAX_MULTIBYTE_LEADING_CODE') can never be taken - a five-octet
      ;; lead has bit 3 of the top nibble set, and
      ;; `MAX_MULTIBYTE_LEADING_CODE' is `0xF8' (`character.h:65') - so a
      ;; five-byte form is refused, exactly as the C refuses it.
      ;;--------------------------------------------------------------
      (cond ((= (logand c #xE0) #xC0) 2)
            ((= (logand c #xF0) #xE0) 3)
            ((= (logand c #xF8) #xF0) 4)
            (else 0)))

    (define (%utf-8-extra-octet? c)
      ;; The C's `UTF_8_EXTRA_OCTET_P': a continuation byte, `10xxxxxx'.
      ;;--------------------------------------------------------------
      (= (logand c #xC0) #x80))

    (define (detect-coding-utf-8 bytes head-ascii info last-block?)
      ;; GNU Emacs's `detect_coding_utf_8' (`coding.c:1130'): whether BYTES
      ;; could be UTF-8. It sets the masks on INFO and answers whether the
      ;; source ran out before anything invalid was found.
      ;;
      ;; **The scan is the C's, octet by octet**, not a classification of
      ;; the lead byte: the C reads the next octet and only *then* asks
      ;; which length the lead opened -
      ;;
      ;;     ONE_MORE_BYTE (c1);
      ;;     if (c1 < 0 || ! UTF_8_EXTRA_OCTET_P (c1)) break;
      ;;     if (UTF_8_2_OCTET_LEADING_P (c)) { nchars++; continue; }
      ;;     ONE_MORE_BYTE (c2); ...
      ;;
      ;; - so a byte that leads nothing is still *consumed* as a lead, and
      ;; the scan gives up only when the next octet is missing or wrong.
      ;; That is what separates this from a scan that classifies the lead
      ;; first: `a1 a1' is taken as a lead and one octet, and the input
      ;; then ends.
      ;;
      ;; **`last-block?' is `CODING_MODE_LAST_BLOCK'**, and it decides what
      ;; running out means. In the last block a sequence cut off by the end
      ;; of the input is a rejection; anywhere else it is inconclusive, and
      ;; the scan ends the way a clean end of input does. The read path is
      ;; the anywhere else: `insert-file-contents' decodes through
      ;; `decode_coding_gap', which never sets the flag, so a file Emacs
      ;; reads as UTF-8 need not be valid UTF-8 at all.
      ;; `detect-coding-region' goes through `detect_coding_system', which
      ;; sets it, which is why the two disagree on short input.
      ;;--------------------------------------------------------------
      (set!detection-info-checked info
        (logior (detection-info-checked info) *category-mask-utf-8*))
      (let* ((n (bytevector-length bytes))
             (bom? (and (= head-ascii 0) (< (+ 3 0) n) (%utf-8-bom? bytes)))
             (start (if bom? 3 head-ascii))
             (byte-at (lambda (i)
                        (if (< i n) (bytevector-u8-ref bytes i) -1))))
        (define (bad)
          ;; The C's `break', which falls out of the loop onto an
          ;; unconditional rejection.
          (%reject! info *category-mask-utf-8*)
          #f)
        (define (no-more-source src-base i nchars)
          ;; The C's `no_more_source', which `ONE_MORE_BYTE' jumps to. The
          ;; `src_base < src' test is the C's: running out *between*
          ;; characters is not a bad sequence, only running out inside one
          ;; can be - and only in the last block.
          (if (and (< src-base i) last-block?)
              (bad)
              (begin
                (cond
                 (bom?
                  ;; "The first character 0xFFFE doesn't necessarily mean
                  ;; a BOM." - with one, all three categories are possible.
                  (%found! info *category-mask-utf-8*))
                 (else
                  (%reject! info (%mask 'utf-8-sig))
                  (when (< nchars n)
                    ;; Fewer characters than source bytes: a valid
                    ;; non-ASCII character was read.
                    (%found! info (+ (%mask 'utf-8-auto)
                                     (%mask 'utf-8-nosig))))))
                #t)))
        (let loop ((i start) (nchars (if bom? (+ head-ascii 1) head-ascii)))
          (let ((src-base i))
            (let ((c (byte-at i)))
              (if (= c -1)
                  (no-more-source src-base i nchars)
                  (let ((i (+ i 1)))
                    (if (< c #x80)
                        ;; `UTF_8_1_OCTET_P'. A CR-LF pair is two bytes and
                        ;; one character, the C's own bookkeeping.
                        (loop (if (and (= c 13) (< i n)
                                       (= (bytevector-u8-ref bytes i) 10))
                                  (+ i 1)
                                  i)
                              (+ nchars 1))
                        ;; The C's chain of reads and class tests.
                        (let octet ((k 1) (i i))
                          (let ((ck (byte-at i)))
                            (cond
                             ((= ck -1)
                              (no-more-source src-base i nchars))
                             ((not (%utf-8-extra-octet? ck)) (bad))
                             (else
                              (let ((i (+ i 1)))
                                (cond
                                 ((= k 1)
                                  (if (= 2 (%utf-8-lead-length c))
                                      (loop i (+ nchars 1))
                                      (octet 2 i)))
                                 ((= k 2)
                                  (if (= 3 (%utf-8-lead-length c))
                                      (loop i (+ nchars 1))
                                      (octet 3 i)))
                                 ((= k 3)
                                  (if (= 4 (%utf-8-lead-length c))
                                      (loop i (+ nchars 1))
                                      (octet 4 i)))
                                 (else (bad))))))))))))))))

    (define (%latin-extra-code? byte)
      ;; GNU Emacs's `latin-extra-code-table' (`charset.c'), which is nil
      ;; for every byte in this Emacs - measured, 0x80, 0x85, 0x9F and
      ;; 0xA0 all answer nil. It is what makes `check_latin_extra' reject
      ;; the C1 range for an `iso-8859-*' coding system, and it is why a
      ;; file holding one is *not* read as Latin-1: Emacs answers
      ;; `japanese-shift-jis-unix' for `a\205b', measured.
      ;;--------------------------------------------------------------
      #f)

    (define (%iso-8859-start-byte? byte)
      ;; Whether BYTE can begin a character of the charset this coding
      ;; system uses. Emacs asks the charset's `code_space'
      ;; (`charset->code_space', `charset.c'); `charset.c' is not ported,
      ;; so what this asks is the question for the one charset family
      ;; this tree has a coding system for - `iso-8859-1', whose code
      ;; space is `0x00-0xFF' and whose dimension is 1. Every byte can
      ;; begin a character, so the answer is always yes and the C1 rule
      ;; below is what actually decides.
      ;;--------------------------------------------------------------
      #t)

    (define (detect-coding-charset bytes head-ascii info last-block?)
      ;; LAST-BLOCK? is taken and not used: `detect_coding_charset' is not
      ;; one of the four detectors that consult `CODING_MODE_LAST_BLOCK'
      ;; (utf-8, emacs-mule, sjis, big5 - `coding.c:1215', `:1908',
      ;; `:4618', `:4665'), and every detector is called alike.
      ;; GNU Emacs's `detect_coding_charset' (`coding.c:5900'): whether
      ;; BYTES could be text in the charset the `charset' category's
      ;; coding system uses.
      ;;
      ;; A byte in the C1 range (0x80-0x9F) is *rejected* for an
      ;; `iso-8859-*' or `iso-latin-*' coding system unless
      ;; `latin-extra-code-table' allows it - the C's `check_latin_extra',
      ;; whose test is that the coding system's name begins `iso-8859-' or
      ;; `iso-latin-'.
      ;;
      ;; `found' is 0 until a byte with the high bit set is seen, so an
      ;; all-ASCII input is *accepted* (the source ran out cleanly) while
      ;; claiming nothing - which is what the C does, and is why the walk
      ;; does not stop at `charset' for an ASCII file.
      ;;--------------------------------------------------------------
      (set!detection-info-checked info
        (logior (detection-info-checked info) *category-mask-charset*))
      (let* ((name (symbol->string 'iso-latin-1))
             (check-latin-extra
              (or (and (<= 9 (string-length name))
                       (string=? "iso-8859-" (substring name 0 9)))
                  (and (<= 10 (string-length name))
                       (string=? "iso-latin-" (substring name 0 10)))))
             (n (bytevector-length bytes)))
        (let loop ((i head-ascii) (found 0))
          (cond
           ((>= i n)
            (%found! info found)
            #t)
           (else
            (let ((c (bytevector-u8-ref bytes i)))
              (cond
               ((not (%iso-8859-start-byte? c))
                (%reject! info *category-mask-charset*)
                #f)
               ((and (>= c #x80) (< c #xA0)
                     check-latin-extra (not (%latin-extra-code? c)))
                ;; **The `(>= c #x80)' is the C's and it is easy to drop**:
                ;; the whole test sits inside the C's `if (c >= 0x80)', so
                ;; what it says is 0x80-0x9F and nothing else. Written as a
                ;; bare `(< c #xA0)' it also rejects every ASCII control
                ;; byte, and then *no* Latin-1 file is ever detected -
                ;; every one of them holds a line feed.
                (%reject! info *category-mask-charset*)
                #f)
               (else (loop (+ i 1)
                           (if (>= c #x80) *category-mask-charset* found))))))))))

    (define *sjis-max-first-byte*
      ;; `detect_coding_sjis''s `max_first_byte_of_2_byte_code'
      ;; (`coding.c:5888'): `list_length (charset_list) <= 3 ? 0xEF : 0xFC'.
      ;; `japanese-shift-jis''s `:charset-list' is `(ascii
      ;; katakana-jisx0201 japanese-jisx0208)' - three, measured on Emacs
      ;; 31.1 - so it is 0xEF.
      ;;--------------------------------------------------------------
      #xEF)

    (define (detect-coding-sjis bytes head-ascii info last-block?)
      ;; GNU Emacs's `detect_coding_sjis' (`coding.c:5885'): whether BYTES
      ;; could be Shift-JIS. The same shape as the UTF-8 detector - set
      ;; the masks on INFO, and answer whether the source ran out before
      ;; anything invalid was found.
      ;;
      ;; No charsets are needed: the code space is arithmetic on the byte,
      ;; which is why this one *is* portable where `detect_coding_charset'
      ;; is not. A byte in 0x81-0x9F or 0xE0-0xEF leads a two-byte
      ;; character whose second byte is 0x40-0xFC except 0x7F; a byte in
      ;; 0xA0-0xDF is a single-byte character on its own.
      ;;--------------------------------------------------------------
      (set!detection-info-checked info
        (logior (detection-info-checked info) (%mask 'sjis)))
      (let ((n (bytevector-length bytes)))
        (let loop ((i head-ascii) (found 0))
          (cond
           ((>= i n) (%found! info found) #t)
           (else
            (let ((c (bytevector-u8-ref bytes i)))
              (cond
               ((< c #x80) (loop (+ i 1) found))
               ((or (and (>= c #x81) (<= c #x9F))
                    (and (>= c #xE0) (<= c *sjis-max-first-byte*)))
                (if (>= (+ i 1) n)
                    ;; `ONE_MORE_BYTE' ran out inside a two-byte character:
                    ;; the C's `no_more_source', which rejects only in the
                    ;; last block (`CODING_MODE_LAST_BLOCK') and otherwise
                    ;; ends the scan having found what it found.
                    (if last-block?
                        (begin (%reject! info (%mask 'sjis)) #f)
                        (begin (%found! info found) #t))
                    (let ((c1 (bytevector-u8-ref bytes (+ i 1))))
                      (if (or (< c1 #x40) (= c1 #x7F) (> c1 #xFC))
                          (begin (%reject! info (%mask 'sjis)) #f)
                          (loop (+ i 2) (%mask 'sjis))))))
               ((and (>= c #xA0) (< c #xE0)) (loop (+ i 1) (%mask 'sjis)))
               (else (%reject! info (%mask 'sjis)) #f))))))))

    (define (detect-coding-big5 bytes head-ascii info last-block?)
      ;; GNU Emacs's `detect_coding_big5' (`coding.c:5900'): whether BYTES
      ;; could be Big5. A byte at or above 0xA1 leads a two-byte
      ;; character whose second byte is 0x40-0x7E or 0xA1-0xFE; anything
      ;; below 0x80 is ASCII; anything else is not Big5.
      ;;
      ;; **The C returns without rejecting on one of those paths**, and
      ;; that is copied rather than tidied: a *bad second byte*
      ;; (`c < 0x40 || (c >= 0x7F && c <= 0xA0)') returns 0 having set
      ;; neither `found' nor `rejected', where the "not a lead byte" path
      ;; below it rejects. The category is still marked `checked', so the
      ;; walk treats it as run and moves on - and it is left out of the
      ;; rejected set, which only matters in `%finish-detection''s
      ;; last-resort branch.
      ;;--------------------------------------------------------------
      (set!detection-info-checked info
        (logior (detection-info-checked info) (%mask 'big5)))
      (let ((n (bytevector-length bytes)))
        (let loop ((i head-ascii) (found 0))
          (cond
           ((>= i n) (%found! info found) #t)
           (else
            (let ((c (bytevector-u8-ref bytes i)))
              (cond
               ((< c #x80) (loop (+ i 1) found))
               ((>= c #xA1)
                (if (>= (+ i 1) n)
                    ;; `ONE_MORE_BYTE' ran out inside a two-byte character:
                    ;; the C's `no_more_source', rejecting only in the last
                    ;; block and otherwise ending the scan as it found it.
                    (if last-block?
                        (begin (%reject! info (%mask 'big5)) #f)
                        (begin (%found! info found) #t))
                    (let ((c1 (bytevector-u8-ref bytes (+ i 1))))
                      (cond ((< c1 #x40) #f)          ; the C's bare `return 0'
                            ((and (>= c1 #x7F) (<= c1 #xA0)) #f)
                            (else (loop (+ i 2) (%mask 'big5)))))))
               (else (%reject! info (%mask 'big5)) #f))))))))

    (define (detect-coding-utf-16 bytes head-ascii info last-block?)
      ;; GNU Emacs's `detect_coding_utf_16' (`coding.c:6100'): whether
      ;; BYTES could be UTF-16, and which byte order.
      ;;
      ;; **It does not skip the ASCII head**, unlike every other detector:
      ;; a UTF-16 file has no ASCII head to skip, and the C reads from
      ;; `coding->source'. HEAD-ASCII is taken for the walk's sake and not
      ;; used.
      ;;
      ;; Two questions, in the C's order. A byte order mark answers both
      ;; at once. Without one it *measures*: it counts the distinct bytes
      ;; at even positions and at odd ones, and a side with 128 or more of
      ;; them cannot be the half a UTF-16 ASCII file pads with - so that
      ;; side's `-nosig' category is rejected. A file with no BOM and
      ;; neither side rich is left with both, and the walk's closing
      ;; last-resort branch picks between them by priority.
      ;;--------------------------------------------------------------
      (set!detection-info-checked info
        (logior (detection-info-checked info) *category-mask-utf-16*))
      (let ((n (bytevector-length bytes)))
        (cond
         ;; `CODING_MODE_LAST_BLOCK && (src_chars & 1)': an odd byte
         ;; count is a rejection only in the last block. The read path is
         ;; never the last block, so an odd-length file still gets the
         ;; measurement below.
         ((and last-block? (odd? n))
          (%reject! info *category-mask-utf-16*) #f)
         ;; `TWO_MORE_BYTES' ran out - the C's `goto no_more_source',
         ;; which answers 1 having set nothing.
         ((< n 2) #t)
         (else
          (let ((c1 (bytevector-u8-ref bytes 0))
                (c2 (bytevector-u8-ref bytes 1)))
            (cond
             ((and (= c1 #xFF) (= c2 #xFE))
              (%found! info (logior (%mask 'utf-16-le) (%mask 'utf-16-auto)))
              (%reject! info (logior (%mask 'utf-16-be)
                                     (%mask 'utf-16-be-nosig)
                                     (%mask 'utf-16-le-nosig)))
              #t)
             ((and (= c1 #xFE) (= c2 #xFF))
              (%found! info (logior (%mask 'utf-16-be) (%mask 'utf-16-auto)))
              (%reject! info (logior (%mask 'utf-16-le)
                                     (%mask 'utf-16-be-nosig)
                                     (%mask 'utf-16-le-nosig)))
              #t)
             (else
              ;; No mark: measure the two halves.
              (let ((e (make-vector 256 #f))
                    (o (make-vector 256 #f))
                    (e-num 1)
                    (o-num 1)
                    (rejected 0))
                (vector-set! e c1 #t)
                (vector-set! o c2 #t)
                (%reject! info
                          (logior (%mask 'utf-16-auto) (%mask 'utf-16-be)
                                  (%mask 'utf-16-le)))
                (let loop ((i 2) (e-num 1) (o-num 1))
                  (let ((done? (= *category-mask-utf-16*
                                  (logand (detection-info-rejected info)
                                          *category-mask-utf-16*))))
                    (cond
                     (done? #t)
                     ((>= (+ i 1) n) #t)       ; `c2 < 0' - the source ran out
                     (else
                      (let ((x (bytevector-u8-ref bytes i))
                            (y (bytevector-u8-ref bytes (+ i 1))))
                        (let ((rejected rejected)
                              (e-num e-num)
                              (o-num o-num))
                          (unless (vector-ref e x)
                            (vector-set! e x #t)
                            (set! e-num (+ e-num 1))
                            (when (>= e-num 128)
                              (%reject! info (%mask 'utf-16-be-nosig))))
                          (unless (vector-ref o y)
                            (vector-set! o y #t)
                            (set! o-num (+ o-num 1))
                            (when (>= o-num 128)
                              (%reject! info (%mask 'utf-16-le-nosig))))
                          (loop (+ i 2) e-num o-num)))))))
                #f))))))))

    (define (%scan-head bytes)
      ;; The C's opening `for (; src < src_end; src++)' in
      ;; `detect_coding_system' (`coding.c:8712'). Three answers: the
      ;; count of leading ASCII bytes, whether a NUL byte was seen, and
      ;; whether an eight-bit byte was.
      ;;
      ;; **The ISO-2022 half is not carried.** The C asks
      ;; `detect_coding_iso_2022' about an ESC, SI or SO byte and can stop
      ;; the scan there; here those are ordinary control bytes. The
      ;; difference shows on a file holding an escape sequence - Emacs
      ;; says `iso-2022-7bit-unix', this says whatever the rest of the
      ;; bytes say - and the bytes survive either way.
      ;;--------------------------------------------------------------
      (let ((n (bytevector-length bytes)))
        (let loop ((i 0) (head 0) (null? #f) (eight-bit? #f))
          (cond
           ((>= i n) (values head null? eight-bit?))
           (else
            (let ((c (bytevector-u8-ref bytes i)))
              (cond
               ((>= c #x80)
                (if (and null? (not eight-bit?))
                    (values head null? #t)      ; the C breaks out here
                    (loop (+ i 1) head null? #t)))
               ((and (= c 0) (not null?))
                (if eight-bit?
                    (values head #t eight-bit?)
                    (loop (+ i 1) head #t eight-bit?)))
               ((not eight-bit?)
                ;; Both of the C's remaining arms are this: a byte that is
                ;; neither eight-bit nor already behind one counts as head,
                ;; whether it is a control or is printable.
                (loop (+ i 1) (+ head 1) null? eight-bit?))
               (else (loop (+ i 1) head null? eight-bit?)))))))))

    (define (%finish-detection category info null-byte-found)

      ;; The C's closing `if' chain (`coding.c:8834'), which turns the
      ;; masks into coding systems.
      ;;
      ;; `undecided' is not carried here, so the "nothing rejected and
      ;; nothing found" case answers #f - which every caller reads as "the
      ;; file declares nothing", the same thing `undecided' means to them.
      ;;--------------------------------------------------------------
      (cond
       ((or (= (logand (detection-info-rejected info) *category-mask-any*)
               *category-mask-any*)
            null-byte-found)
        (list 'no-conversion))
       ((and (= 0 (detection-info-rejected info))
             (= 0 (detection-info-found info)))
        #f)
       (category
        ;; `found' is non-zero: the category the walk stopped at.
        (let ((bound (assq category *coding-categories-bound*)))
          (and bound (list (cdr bound)))))
       (else
        ;; Nothing stopped the walk and nothing was found: the first
        ;; category in priority order that was not rejected.
        (let loop ((ps *coding-category-priority*))
          (cond ((null? ps) #f)
                ((= 0 (logand (detection-info-rejected info) (%mask (car ps))))
                 (let ((bound (assq (car ps) *coding-categories-bound*)))
                   (and bound (list (cdr bound)))))
                (else (loop (cdr ps))))))))

    (define (%detector-for category)
      (case category
        ((utf-8-nosig) detect-coding-utf-8)
        ((charset) detect-coding-charset)
        ((sjis) detect-coding-sjis)
        ((big5) detect-coding-big5)
        ((utf-16-auto) detect-coding-utf-16)
        (else #f)))

    (define (%detect-coding-system bytes highest last-block?)
      ;; GNU Emacs's `detect_coding_system': "Detect a coding system for
      ;; the text SRC of length SRC_BYTES ... If HIGHEST is nonzero, it
      ;; returns the coding system of the highest priority."
      ;;
      ;; The answer is a list of coding system *names*, or #f for the
      ;; C's `undecided'. With HIGHEST the walk stops at the first
      ;; category that accepts, which is the answer a file read wants and
      ;; is what Emacs's own file path takes.
      ;;--------------------------------------------------------------
      (let ((info (make-detection-info 0 0 0))
            (n (bytevector-length bytes)))
        (call-with-values (lambda () (%scan-head bytes))
          (lambda (head-ascii null-byte-found eight-bit-found)
            (if (and (not null-byte-found) (not eight-bit-found)
                     (>= head-ascii n)
                     (= 0 (detection-info-found info)))
                ;; Every byte was 7-bit and nothing was found: the C's
                ;; `undecided'. It skips the whole walk for this case.
                #f
                (begin
                  ;; **A NUL byte rules out everything but UTF-16**, and
                  ;; this is the key that makes UTF-16 detection reachable
                  ;; at all: a UTF-16 file of ASCII text is half NULs, and
                  ;; without this the `charset' category - which is *second*
                  ;; in priority order - accepts those bytes as Latin-1 and
                  ;; wins, because 0xFF is a perfectly good Latin-1 byte.
                  ;; The C marks every category but the five both `checked'
                  ;; and `rejected' so that only they can match
                  ;; (`coding.c:8926').
                  (when null-byte-found
                    (set!detection-info-checked
                     info (logior (detection-info-checked info)
                                  *category-mask-not-utf-16*))
                    (%reject! info *category-mask-not-utf-16*))
                ;; **The walk is bounded by a *position* compared
                ;; against raw_text's *index* - the C's won't-fix wart,
                ;; and it is what makes a file no category claims answer
                ;; `raw-text' rather than `no-conversion'.**
                ;;
                ;; The C's loop is `for (i = 0; i < coding_category_raw_text;
                ;; i++)' (`coding.c:8799'): `i' is a priority *position*
                ;; and `coding_category_raw_text' is a category *index*,
                ;; and the two are the same number only because the enum
                ;; happens to have nineteen detector categories before
                ;; raw_text. The effect is that the last two priority
                ;; entries are never visited - and since `ccl' is never
                ;; *rejected* either, `(rejected & ANY) != ANY' holds, so
                ;; the last-resort branch below never fires and the answer
                ;; is found by priority instead.
                ;;
                ;; Measured against Emacs: a three-byte file ending in a
                ;; C1 control is `(raw-text)' from `detect-coding-region'.
                ;; Answering `no-conversion' there - which this did, by
                ;; walking the whole list - is the bug this bounds.
                (let walk ((ps (list-head *coding-category-priority*
                                          (%category-index 'raw-text))))
                  (cond
                   ((null? ps)
                    (%finish-detection #f info null-byte-found))
                   ((eq? (car ps) 'raw-text)
                    ;; `raw_text' is inside the bound and is *skipped*
                    ;; rather than rejected - the C's
                    ;; `category >= coding_category_raw_text: continue' -
                    ;; which is why it is still standing when the
                    ;; last-resort branch looks for something unrejected.
                    (walk (cdr ps)))
                   (else
                    (let* ((category (car ps))
                           (bound (assq category *coding-categories-bound*))
                           (bit (%mask category)))
                      (cond
                       ((not bound)
                        ;; A category with nothing bound to it is rejected
                        ;; outright - the C's own branch, and the one this
                        ;; tree's unbound families take.
                        (%reject! info bit)
                        (walk (cdr ps)))
                       ((not (= 0 (logand (detection-info-checked info) bit)))
                        ;; This detector has already run; the C asks only
                        ;; whether it found anything.
                        (if (and highest
                                 (not (= 0 (logand (detection-info-found info) bit))))
                            (%finish-detection category info null-byte-found)
                            (walk (cdr ps))))
                       (else
                        (let ((detector (%detector-for category)))
                          (let ((accepted
                                 (and detector
                                      (detector bytes head-ascii info
                                                last-block?))))
                            (if (and accepted highest
                                     (not (= 0 (logand (detection-info-found info) bit))))
                                ;; The C's one special case: a coding
                                ;; system of the `utf-16-auto' category is
                                ;; narrowed to the byte order the detector
                                ;; saw, so that what is recorded is
                                ;; `utf-16le...' and not "some UTF-16"
                                ;; (`coding.c:8821').
                                (%finish-detection
                                 (if (eq? category 'utf-16-auto)
                                     (if (not (= 0 (logand (detection-info-found info)
                                                           (%mask 'utf-16-le))))
                                         'utf-16-le
                                         'utf-16-be)
                                     category)
                                 info null-byte-found)
                                (walk (cdr ps)))))))))))))))))

    (define (%settle-detected-coding found highest bytes)
      ;; The C's closing eol-fixup in `detect_coding_system', including
      ;; HIGHEST's final `CONSP (val) ? XCAR (val) : nil'. `found' is the
      ;; tree detector's answer: #f for undecided, otherwise a list of
      ;; base names.
      ;;--------------------------------------------------------------
      (let* ((names (or found (list 'undecided)))
             (null-byte? (bytes-have-null? bytes))
             (eol-seen (if null-byte? 'lf (%detect-eol-raw bytes)))
             (eol-type (case eol-seen
                         ((lf) 'unix)
                         ((crlf) 'dos)
                         ((cr) 'mac)
                         (else 'none)))
             (settled
              (map (lambda (name)
                     (let* ((record (%coding-of name))
                            (et (coding-system-eol-type-of record)))
                       (cond
                        ;; A variant or fixed-eol coding system has no
                        ;; vector to choose from.
                        ((symbol? et) name)
                        ((number? et) name)
                        ((eq? eol-type 'none) name)
                        (else
                         (or (coding-system-change-eol-conversion name eol-type)
                             name)))))
                   names)))
        (if highest (car settled) settled)))

    (define (detect-coding-system bytes highest)
      ;; The public door: GNU Emacs's `detect_coding_system', which
      ;; `detect-coding-region' and `detect-coding-string' call. It is the
      ;; *last block* - the whole region is here at once - which is what
      ;; `detect_coding_system' sets `CODING_MODE_LAST_BLOCK' to say.
      ;;--------------------------------------------------------------
      (%settle-detected-coding
       (%detect-coding-system bytes highest #t) highest bytes))

    (define (detect-coding-bytes bytes highest)
      ;; The read path's detector: GNU Emacs's `detect_coding', which
      ;; `decode_coding_gap' calls (`coding.c:7926') and so
      ;; `insert-file-contents' uses (`fileio.c:5114'), under the name the
      ;; file layer calls it by. The algorithm is the one above.
      ;;
      ;; **It is not `detect-coding-system'**, and the difference is
      ;; `CODING_MODE_LAST_BLOCK': `decode_coding_gap' never sets it, so
      ;; for the read path a sequence cut off by the end of the file is
      ;; *inconclusive* rather than invalid. That is why a short file Emacs
      ;; reads as UTF-8 need not be valid UTF-8 at all - `a1 a1' is
      ;; `utf-8-unix' to `find-file' and `iso-latin-1' to
      ;; `detect-coding-region'. See `detect-coding-utf-8' for the scan
      ;; that turns on it.
      ;;
      ;; The answer is settled against the line ends, as `detect_coding''s
      ;; own closing does, so what comes back is `iso-latin-1-unix' and not
      ;; `iso-latin-1'.
      ;;--------------------------------------------------------------
      (let* ((found (%detect-coding-system bytes highest #f))
             (eol (if (bytes-have-null? bytes) 'unix (detect-eol bytes))))
        (and found
             (map (lambda (name) (or (adjust-coding-eol-type name eol) name))
                  found))))

    ;;------------------------------------------------------------------
    ;; Coding regions and strings (`detect-coding-region',
    ;; `detect-coding-string', `decode-coding-region')
    ;;------------------------------------------------------------------

    (define (%coding-nonnil? value)
      (and value (not (null? value))))

    (define (%code-point-byte-length cp)
      (cond ((char-byte8? cp) 1)
            ((< cp #x80) 1)
            ((< cp #x800) 2)
            ((< cp #x10000) 3)
            (else 4)))

    (define (%buffer-region-internal-bytes beg end)
      ;; The region's characters in Emacs's multibyte internal-byte
      ;; representation. A byte8 character is one raw byte; any other
      ;; character is UTF-8. Emacs's `detect-coding-region' and
      ;; `decode-coding-region' pass exactly this byte sequence to the C
      ;; coding machinery (`CHAR_TO_BYTE' / `BYTE_POS_ADDR').
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (bt (text-editor-text ed)))
        (let loop ((pos beg) (total 0))
          (if (>= pos end)
              (let ((out (make-bytevector total 0)))
                (let fill ((pos beg) (i 0))
                  (if (>= pos end)
                      out
                      (let ((cp (buffer-text-ref bt pos)))
                        (cond
                         ((char-byte8? cp)
                          (bytevector-u8-set! out i (char-to-byte8 cp))
                          (fill (+ pos 1) (+ i 1)))
                         ((< cp #x80)
                          (bytevector-u8-set! out i cp)
                          (fill (+ pos 1) (+ i 1)))
                         ((< cp #x800)
                          (bytevector-u8-set! out i (logior #xC0 (ash cp -6)))
                          (bytevector-u8-set! out (+ i 1)
                                               (logior #x80 (logand cp #x3F)))
                          (fill (+ pos 1) (+ i 2)))
                         ((< cp #x10000)
                          (bytevector-u8-set! out i (logior #xE0 (ash cp -12)))
                          (bytevector-u8-set! out (+ i 1)
                                               (logior #x80 (logand (ash cp -6) #x3F)))
                          (bytevector-u8-set! out (+ i 2)
                                               (logior #x80 (logand cp #x3F)))
                          (fill (+ pos 1) (+ i 3)))
                         (else
                          (bytevector-u8-set! out i (logior #xF0 (ash cp -18)))
                          (bytevector-u8-set! out (+ i 1)
                                               (logior #x80 (logand (ash cp -12) #x3F)))
                          (bytevector-u8-set! out (+ i 2)
                                               (logior #x80 (logand (ash cp -6) #x3F)))
                          (bytevector-u8-set! out (+ i 3)
                                               (logior #x80 (logand cp #x3F)))
                          (fill (+ pos 1) (+ i 4))))))))
              (loop (+ pos 1)
                    (+ total
                       (%code-point-byte-length (buffer-text-ref bt pos))))))))

    (define (detect-coding-region start end . rest)
      ;; GNU Emacs's `detect-coding-region' (`coding.c:9037'): "Detect
      ;; coding system of the text in the region between START and END.
      ;; Return a list of possible coding systems ordered by priority."
      ;; With HIGHEST it answers the first coding system, or nil. Emacs
      ;; reads the region's internal bytes; this tree's buffer is code
      ;; points, so `%buffer-region-internal-bytes' supplies the same
      ;; byte sequence.
      ;;--------------------------------------------------------------
      (let ((highest (and (pair? rest) (%coding-nonnil? (car rest)))))
        (let-values (((beg end) (validate-region start end)))
          (detect-coding-system
           (%buffer-region-internal-bytes beg end) highest))))

    (define (detect-coding-string string . rest)
      ;; GNU Emacs's `detect-coding-string' (`coding.c:9072').  A Scheme
      ;; string is multibyte here; its UTF-8 bytes are the internal bytes
      ;; of an Emacs multibyte string for characters up to #x10FFFF.
      ;;--------------------------------------------------------------
      (unless (string? string)
        (error "Wrong type argument: stringp, ~a" string))
      (let ((highest (and (pair? rest) (%coding-nonnil? (car rest)))))
        (detect-coding-system (string->utf8 string) highest)))

    (define (decode-coding-region start end coding-system . rest)
      ;; GNU Emacs's `decode-coding-region' (`coding.c:9538'). START and
      ;; END are buffer positions; CODING-SYSTEM nil means
      ;; `no-conversion'. DESTINATION nil replaces the region, a buffer
      ;; inserts at its point without moving it, and t returns the
      ;; decoded text.
      ;;
      ;; Two named departures: DESTINATION t answers a `u32vector' of
      ;; code points, as `decode-coding-string' does (a Scheme string
      ;; cannot hold byte characters); and the input bytes are the
      ;; buffer's characters re-encoded to Emacs's internal byte form,
      ;; since the buffer stores code points (see
      ;; `%buffer-region-internal-bytes').
      ;;--------------------------------------------------------------
      (let ((destination (if (pair? rest) (car rest) #f)))
        (let-values (((beg end) (validate-region start end)))
          (let* ((coding (if (or (not coding-system) (null? coding-system))
                             'no-conversion
                             (check-coding-system coding-system)))
                 (bytes (%buffer-region-internal-bytes beg end))
                 (eol-seen (%detect-eol-raw bytes))
                 (actual
                  (if (coding-system-eol-type coding)
                      coding
                      (if (eq? eol-seen 'none)
                          coding
                          (or (coding-system-change-eol-conversion
                               coding
                               (case eol-seen
                                 ((lf) 'unix)
                                 ((crlf) 'dos)
                                 ((cr) 'mac)
                                 (else 'unix)))
                              coding))))
                 (decoded (decode-coding-bytes bytes actual))
                 (produced (length decoded)))
            (*last-coding-system-used* actual)
            (cond
             ((eq? destination #t)
              (list->u32vector decoded))
             ((bufferp destination)
              (with-current-buffer destination
                (save-excursion
                  (insert-from-string decoded)))
              produced)
             (else
              (let ((opoint (point)))
                (delete-region beg end)
                (goto-char beg)
                (insert-from-string decoded)
                ;; Emacs's `replace_range' point adjustment: a point at
                ;; the region start stays there; one at or past the end
                ;; shifts with the replacement; one inside clamps to the
                ;; start.
                (cond ((= opoint beg) (goto-char beg))
                      ((>= opoint end)
                       (goto-char (+ beg produced (- opoint end))))
                      ((> opoint beg) (goto-char beg))
                      (else (goto-char opoint)))
                produced)))))))

    ;;------------------------------------------------------------------
    ;; Choosing a coding system by the *file name*
    ;;------------------------------------------------------------------
    ;;
    ;; GNU Emacs's `file-coding-system-alist' (`coding.c') and
    ;; `find-operation-coding-system' (`:10763'), which is the step between
    ;; a file's own declaration and the statistics:
    ;;
    ;;     coding-system-for-read
    ;;       -> set-auto-coding            (the alist, the tag, the BOM...)
    ;;       -> find-operation-coding-system  <- this
    ;;       -> the statistical detector
    ;;
    ;; **The catch-all entry is the important one.** `("" undecided)' is
    ;; the last entry, an empty regexp that matches every name, and it is
    ;; what makes an ordinary file come back `undecided' - the answer that
    ;; hands the decision to detection. Measured: Emacs's
    ;; `(find-operation-coding-system 'insert-file-contents "/tmp/x" ...)'
    ;; is `(undecided)' for a file nothing else matches.
    ;;
    ;; The default is Emacs 31.1's own, transcribed from the running
    ;; editor - the compressed-file entries come from `jka-cmpr-hook' and
    ;; the rest from `mule.el'.

    (define-custom *file-coding-system-alist* (list
      (cons "\\.tzst\\'" '(no-conversion . no-conversion))
      (cons "\\.zst\\'" '(no-conversion . no-conversion))
      (cons "\\.dz\\'" '(no-conversion . no-conversion))
      (cons "\\.txz\\'" '(no-conversion . no-conversion))
      (cons "\\.xz\\'" '(no-conversion . no-conversion))
      (cons "\\.lzma\\'" '(no-conversion . no-conversion))
      (cons "\\.lz\\'" '(no-conversion . no-conversion))
      (cons "\\.g?z\\'" '(no-conversion . no-conversion))
      (cons "\\.\\(?:tgz\\|svgz\\|sifz\\)\\'" '(no-conversion . no-conversion))
      (cons "\\.tbz2?\\'" '(no-conversion . no-conversion))
      (cons "\\.bz2\\'" '(no-conversion . no-conversion))
      (cons "\\.Z\\'" '(no-conversion . no-conversion))
      (cons "\\.elc\\'" 'utf-8-emacs)
      (cons "\\.el\\'" 'prefer-utf-8)
      (cons "\\.utf\\(-8\\)?\\'" 'utf-8)
      (cons "\\.xml\\'" 'xml-find-file-coding-system)
      (cons "\\(\\`\\|/\\)loaddefs.el\\'" '(raw-text . raw-text-unix))
      (cons "\\.tar\\'" '(no-conversion . no-conversion))
      (cons "\\.po[tx]?\\'\\|\\.po\\." 'po-find-file-coding-system)
      (cons "\\.\\(tex\\|ltx\\|dtx\\|drv\\)\\'"
            'latexenc-find-file-coding-system)
      (cons "" 'undecided))
      "Alist to decide a coding system to use for a file I/O operation.\nThe format is ((PATTERN . VAL) ...),\nwhere PATTERN is a regular expression matching a file name,\nVAL is a coding system, a cons of coding systems, or a function symbol.\nIf VAL is a coding system, it is used for both decoding and encoding\nthe file contents.\nIf VAL is a cons of coding systems, the car part is used for decoding,\nand the cdr part is used for encoding.\nIf VAL is a function symbol, the function must return a coding system\nor a cons of coding systems which are used as above.  The function is\ncalled with an argument that is a list of the arguments with which\n‘find-operation-coding-system’ was called.  If the function can’t decide\na coding system, it can return ‘undecided’ so that the normal\ncode-detection is performed.\n\nSee also the function ‘find-operation-coding-system’\nand the variable ‘auto-coding-alist’."
      :type '(alist :key-type (regexp :tag "File regexp") :value-type (choice :value (undecided . undecided) (cons :tag "Encoding/decoding pair" :value (undecided . undecided) (coding-system :tag "Decoding") (coding-system :tag "Encoding")) (coding-system :tag "Single coding system" :value undecided) (function :value ignore)))
      :group 'mule)

    (define (find-operation-coding-system operation target . args)
      ;; GNU Emacs's `find-operation-coding-system' (`coding.c:10763'):
      ;; "Choose a coding system for an operation based on the target
      ;; name. The value names a pair of coding systems: (DECODING-SYSTEM
      ;; . ENCODING-SYSTEM)."
      ;;
      ;; The walk is the C's, and its *early return* is the part that
      ;; matters: the first entry whose regexp matches the target decides,
      ;; and if it names something this tree cannot resolve - a coding
      ;; system it does not carry, or a function from a library it does
      ;; not have - the whole lookup answers #f rather than falling
      ;; through to the catch-all (`return Qnil' in the C).
      ;;
      ;; OPERATION is `insert-file-contents' or `write-region' for a file;
      ;; the process and network alists are not carried, so any other
      ;; operation answers #f as an empty chain would.
      ;;--------------------------------------------------------------
      (if (not (memq operation '(insert-file-contents write-region)))
          #f
          (let loop ((chain (*file-coding-system-alist*)))
            (cond
             ((not (pair? chain)) #f)
             ((and (pair? (car chain))
                   (string? (caar chain))
                   (guard (e (#t #f)) (string-match (caar chain) target)))
              (let ((val (cdar chain)))
                (cond
                 ;; the C's `if (CONSP (val)) return val'
                 ((pair? val) val)
                 ((not (symbol? val)) #f)
                 ((coding-system-p val) (cons val val))
                 ;; a function symbol - `xml-find-file-coding-system' and
                 ;; its like. There is no `fboundp' registry of the right
                 ;; shape here and none of those libraries is ported, so
                 ;; this is the C's `return Qnil' for a symbol that is
                 ;; neither.
                 (else #f))))
             (else (loop (cdr chain)))))))

    (define *coding-system-for-read* (make-parameter #f))
    (define *coding-system-for-write* (make-parameter #f))
    ;; ^ GNU Emacs's `coding-system-for-read' and
    ;; `coding-system-for-write' (`coding.c'): the coding system to use
    ;; for the *next* read or write whatever the buffer's own says. They
    ;; are what `universal-coding-system-argument' (C-x RET c) and
    ;; `revert-buffer-with-coding-system' (C-x RET r) bind, and
    ;; `insert-file-contents' checks the first of them before the `coding:'
    ;; tag and before detection (`fileio.c:4317') - it is the outermost
    ;; word on the subject.

    (define *last-coding-system-used* (make-parameter #f))

    ;; ^ GNU Emacs's `last-coding-system-used' (`coding.c'): "Coding system
    ;; used for last file I/O operation." Emacs's answer can be the
    ;; *undecided* coding system it started with, when the file turned out
    ;; to need no conversion at all - measured, a pure ASCII file leaves
    ;; it `undecided' while `buffer-file-coding-system' is `utf-8-unix'.
    ;; There is no `undecided' here (the deferred choice is not carried),
    ;; so it is always the coding system actually used.

    ))
