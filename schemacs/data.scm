(define-library (schemacs data)
  ;; This library mirrors GNU Emacs's `src/data.c', of which the piece
  ;; the mode machinery needs is `make-local-variable'.
  ;;
  ;; One thing about the model here has to be said, because it is what
  ;; the function means in this tree: Emacs keeps a *default* value for
  ;; a variable beside the buffer-local one, and `make-local-variable'
  ;; copies the default into the buffer so that later changes to the
  ;; default stop reaching it. A buffer's slots here hold only the local
  ;; values, and the default is the caller's - `buffer-local-value'
  ;; takes it as its third argument. So "the value it previously had" is
  ;; the default the caller names, and that is what is copied in.

  (import
    (scheme base)
    (scheme case-lambda)
    (scheme char)
    ;; The global value table is a Guile hash table, as the coding system
    ;; registry is - `hashq-get-handle` is the one that tells a stored
    ;; nil from an absent entry, which `hashq-ref` cannot.
    (only (guile) ash logand logior lognot logxor logcount array?
          hashq-get-handle hashq-set! make-hash-table hash-table? struct?
          ;; `(scheme base)` does not export `exact->inexact` in this
          ;; Guile (measured: "Unbound variable" at run time), though
          ;; R7RS's table lists it; `(guile)` binds it.
          exact->inexact inexact->exact)
    (only (schemacs buffer)
          buffer-local-value set-buffer-local-value! current-buffer)
    ;; `aref`'s char-table arm - `CHAR_TABLE_REF` (`char_table_ref`).
    (only (schemacs chartab) char-table? char-table-ref char-table-set)
    ;; `custom-set-default`'s plain-variable arm: this library owns
    ;; `set-default` and `custom.scm` sits below it, so the writer is
    ;; installed here as `data.scm` loads (the seam's comment says why
    ;; the import runs this way).
    (only (schemacs custom) set-set-default-function!)
    )

  (export
   natnump numberp listp atom stringp sequencep number-to-string floatp symbolp
   functionp fboundp indirect-function *functionp-symbol-function*
   make-local-variable
   default-value set-default default-boundp
   keywordp type-of
   /=
   mod string-to-number
   aref aset
   ;; `alloc.c''s `make-bool-vector' and `bool-vector', and `data.c''s
   ;; predicates and bitwise operations. See "Bool vectors" below.
   make-bool-vector bool-vector bool-vector-p bool-vector?
   bool-vector-ref bool-vector-set!
   %bool-vector-length %bool-vector-bits %bool-vector-copy
   bool-vector-exclusive-or bool-vector-union bool-vector-intersection
   bool-vector-set-difference bool-vector-subsetp bool-vector-not
   bool-vector-count-population bool-vector-count-consecutive
   )

  (begin

    (define (natnump object)
      ;; GNU Emacs's `natnump' (`data.c:588'): "Return t if OBJECT is a
      ;; nonnegative integer." The C takes FIXNUM or BIGNUM and rejects
      ;; everything else, a float included; Guile's `integer?' is the
      ;; same test over the same domain.
      ;;--------------------------------------------------------------
      (and (integer? object) (<= 0 object)))

    (define (numberp object)
      ;; GNU Emacs's `numberp' (`data.c:598'): "Return t if OBJECT is a
      ;; number."  Emacs's numbers are fixnums, bignums and floats; a
      ;; Scheme exact rational is not a number in Emacs and is rejected.
      ;;--------------------------------------------------------------
      (and (number? object)
           (or (integer? object) (inexact? object))))

    (define (floatp object)
      ;; GNU Emacs's `floatp' (`data.c'): "Return t if OBJECT is a
      ;; floating point number."  Guile's `inexact?' is the same test
      ;; (an exact rational, which Emacs has no number for, is not a
      ;; float), and the `number?' guard keeps `(floatp 'a)' false
      ;; rather than an error.
      ;;--------------------------------------------------------------
      (and (number? object) (inexact? object)))

    (define (atom object)
      ;; GNU Emacs's `atom' (`data.c:597'): "Return t if OBJECT is not a
      ;; cons.  This is the same as `(not (consp object))'."  A vector, a
      ;; string, a symbol, a record and a number are all atoms.
      ;;--------------------------------------------------------------
      (not (pair? object)))

    (define (listp object)
      ;; GNU Emacs's `listp' (`data.c:455'): "Return t if OBJECT is a
      ;; list, that is, a cons cell or nil." Elisp's nil is `#f' *and*
      ;; `'()` here; `(listp #f)' must be `t`, which is the whole point
      ;; of writing it out rather than using `pair?'.
      ;;--------------------------------------------------------------
      (or (not object) (null? object) (pair? object)))

    (define (stringp object)
      ;; GNU Emacs's `stringp' (`data.c:414`): "Return t if OBJECT is a
      ;; string." The tree's strings are Scheme strings, so this is
      ;; `string?' under Emacs's name - the function Magit and many
      ;; other `.el` ports write.
      ;;--------------------------------------------------------------
      (string? object))

    (define (symbolp object)
      ;; GNU Emacs's `symbolp' (`data.c:379`): "Return t if OBJECT is a
      ;; symbol." A Scheme symbol is the same thing here.
      ;;--------------------------------------------------------------
      (symbol? object))

    (define *functionp-symbol-function* (make-parameter #f))
    ;; ^ A symbol's function definition is an obarray lookup in Emacs;
    ;; this tree has no function obarray, so the resolver that knows the
    ;; command and keymap registries is installed here by `keyboard.scm`
    ;; as it loads.
    (define (functionp object)
      ;; GNU Emacs's `functionp' (`data.c:2719`): "Return t if OBJECT is
      ;; a function." A Scheme procedure is a function here; a symbol is
      ;; one when the resolver installed by `keyboard.scm` finds it.
      ;;--------------------------------------------------------------
      (or (procedure? object)
          (and (symbol? object)
               (let ((resolve (*functionp-symbol-function*)))
                 (and resolve (resolve object) #t)))))

    (define (fboundp symbol)
      ;; GNU Emacs's `fboundp' (`data.c:759`): "Return t if SYMBOL's
      ;; function definition is not nil."  This tree has no function
      ;; obarray; use the same symbol resolver as `functionp`.
      ;;--------------------------------------------------------------
      (unless (symbol? symbol)
        (error "Wrong type argument: symbolp, ~a" symbol))
      (let ((resolve (*functionp-symbol-function*)))
        (and resolve (resolve symbol) #t)))

    (define (indirect-function object . rest)
      ;; GNU Emacs's `indirect-function' (`data.c:2557`): "Return the
      ;; function at the end of OBJECT's function chain. If OBJECT is
      ;; not a symbol, just return it." C's implementation answers nil
      ;; for a void symbol (measured: `(indirect-function 'nonexistent)'
      ;; is nil).
      ;;--------------------------------------------------------------
      (if (symbol? object)
          (let ((resolve (*functionp-symbol-function*)))
            (and resolve (resolve object)))
          object))

    (define (sequencep object)
      ;; GNU Emacs's `sequencep' (`data.c:472'): "Return t if OBJECT is
      ;; a sequence (list or array)." The C's test is `CONSP (object)
      ;; || NILP (object) || ARRAYP (object)': Elisp's nil is `#f' *and*
      ;; `'()` here, and Guile's `array?' covers vectors, strings,
      ;; bytevectors and the SRFI-4 vectors, as Emacs's `ARRAYP' covers
      ;; its arrays. Two of Emacs's array types are records here - the
      ;; bool-vector below and `chartab.scm`'s char-table, which this
      ;; library imports - so both are named. (A char-table is an array
      ;; in Emacs because `ARRAYP' is a type-code test, not because it
      ;; behaves like a vector; the answer is still `t'.)
      ;;--------------------------------------------------------------
      (or (not object)
          (null? object)
          (pair? object)
          (array? object)
          (bool-vector? object)
          (char-table? object)))

    (define (number-to-string number)
      ;; GNU Emacs's `number-to-string' (`data.c:3067'): "Return the
      ;; decimal representation of NUMBER as a string. Uses a minus sign
      ;; if negative. NUMBER may be an integer or a floating point
      ;; number."
      ;;
      ;; The C prints an integer itself and a float with `%g'-like
      ;; formatting; Guile's `number->string' is the decimal spelling of
      ;; both, and for the floats that reach here (times) it is the same
      ;; text Emacs produces. `subr.el''s `int-to-string' alias is not
      ;; carried - nothing here calls it.
      ;;--------------------------------------------------------------
      (number->string number))

    (define (/= num1 num2)
      ;; GNU Emacs's `/= ` (`data.c:2919'): "Return t if first arg is not
      ;; equal to second arg. Both must be numbers or markers." The C is
      ;; `arithcompare (num1, num2) & Cmp_EQ ? Qnil : Qt'; the numeric
      ;; comparison itself is the host's `='. Emacs's `coerce_marker' of
      ;; a marker argument is not carried - nothing here passes one, and
      ;; the coercion needs `markerp', which is a library above this one.
      (not (= num1 num2)))

    (define (%fmod x y)
      ;; `floatfns.c:570' `fmod_float`'s body: `fmod (f1, f2)`, then
      ;; "If the `remainder' comes out with the wrong sign, fix it."
      ;;
      ;; libm's `fmod` has no Scheme binding in this Guile (there is no
      ;; `fmod', `(ice-9 math)' does not exist, and R7RS's `remainder'
      ;; refuses a flonum), so it is the truncating remainder written
      ;; out: `x - trunc(x/y)*y`. That is fmod's definition and agrees
      ;; with it except in the last bits of very large magnitudes,
      ;; where libm's is exact and this is not - named in DEPARTURES.md.
      ;; The C's `y` of 0 gives a NaN; `(/ x 0.0)` here is an infinity
      ;; and `truncate` raises, the zero-divisor departure.
      ;;--------------------------------------------------------------
      (let ((r (- x (* y (truncate (/ x y))))))
        (if (if (< y 0) (> r 0) (< r 0)) (+ r y) r)))

    (define (mod x y)
      ;; GNU Emacs's `mod` (`data.c:3448'): "Return X modulo Y. The
      ;; result falls between zero (inclusive) and Y (exclusive). Both X
      ;; and Y must be numbers or markers."
      ;;
      ;; The C's integer arm is `integer_remainder (x, y, true)` - the
      ;; flooring kind, so `(mod -1 3)` is 2 and `(mod 1 -3)` is -2 -
      ;; and R7RS's `modulo` is that same arm. A flonum on either side
      ;; takes `fmod_float` (`floatfns.c:570'), below. The marker
      ;; coercion (`check_number_coerce_marker`) is not carried, for
      ;; `/= `'s reason: it needs `markerp', which is above this
      ;; library.
      ;;--------------------------------------------------------------
      (if (or (inexact? x) (inexact? y))
          (%fmod (exact->inexact x) (exact->inexact y))
          (modulo x y)))

    (define (%scan-digits string i len)
      ;; The run of decimal digits in STRING starting at I, as the index
      ;; of the first non-digit (`string_to_number`'s `strtol` scan).
      ;;--------------------------------------------------------------
      (let loop ((j i))
        (if (and (< j len) (char-numeric? (string-ref string j)))
            (loop (+ j 1))
            j)))

    (define (string-to-number string . base-arg)
      ;; GNU Emacs's `string-to-number` (`data.c:3092'): "Parse STRING as
      ;; a decimal number and return the number. Ignore leading spaces
      ;; and tabs, and all trailing chars. Return 0 if STRING cannot be
      ;; parsed as an integer or floating point number. If BASE,
      ;; interpret STRING as a number in that base. ... If the base used
      ;; is not 10, STRING is always parsed as an integer."
      ;;
      ;; The C delegates to `string_to_number` (`lread.c`), a
      ;; `strtol`-style scan (any base) and a `strtod`-style one (base
      ;; 10). The prefix scans here are that contract written out. Every
      ;; expectation was measured on Emacs 31.1: "12abc" 12, " 12" 12,
      ;; "1e3" 1000.0, "1e" 1 (the exponent needs digits), "1." 1 (a
      ;; trailing dot with no fraction digits does not make it a float),
      ;; "+.5" 0.5, "abc" 0, "12" base 16 is 18, "ff" base 16 is 255.
      ;;--------------------------------------------------------------
      (let* ((base (if (pair? base-arg) (car base-arg) 10))
             (len (string-length string)))
        (unless (and (integer? base) (<= 2 base) (<= base 16))
          (error "Args out of range: ~s" base))
        (let loop ((i 0))
          (if (and (< i len) (memv (string-ref string i) '(#\space #\tab)))
              (loop (+ i 1))
              (let* ((start i)
                     (sign? (and (< i len)
                                 (memv (string-ref string i) '(#\+ #\-))))
                     (i (if sign? (+ i 1) i)))
                (define (build end) (substring string start end))
                (define (value->number end float?)
                  (let ((v (string->number (build end))))
                    (cond ((not v) 0)
                          (float? (exact->inexact v))
                          ((inexact? v) (inexact->exact v))
                          (else v))))
                (cond
                 ((>= i len) 0)
                 ((= base 10)
                  (let* ((j (%scan-digits string i len))
                         (dot? (and (< j len) (char=? (string-ref string j) #\.)))
                         (k (if dot? (%scan-digits string (+ j 1) len) j))
                         (frac? (and dot? (> k (+ j 1))))
                         (int? (> j i)))
                    (cond
                     ((or int? frac?)
                      (let* ((e (if (and (< k len)
                                         (memv (string-ref string k) '(#\e #\E)))
                                    (let* ((p (if (and (< (+ k 1) len)
                                                       (memv (string-ref string (+ k 1))
                                                             '(#\+ #\-)))
                                                  (+ k 2)
                                                  (+ k 1)))
                                           (q (%scan-digits string p len)))
                                      (if (> q p) q k))
                                    k))
                             (expt? (> e k))
                             (end (cond ((and expt? (not frac?) (not int?)) i)
                                        (expt? e)
                                        (frac? k)
                                        (else j))))
                        ;; A dot with no fraction digits is not part of
                        ;; the number unless an exponent follows; the
                        ;; prefix then has none, so "1." reads as 1.
                        (value->number (if (and dot? (not frac?) (not expt?)) j end)
                                       (or frac? expt?))))
                     (else 0))))
                 (else
                  ;; Any other base: an integer only, digits valid in
                  ;; BASE, and 0 when there is none.
                  (let* ((digit-value
                          (lambda (ch)
                            (cond ((char-numeric? ch) (- (char->integer ch)
                                                         (char->integer #\0)))
                                  ((char-alphabetic? ch)
                                   (+ 10 (- (char->integer (char-downcase ch))
                                            (char->integer #\a))))
                                  (else 99))))
                         (v (let next ((j i) (acc 0))
                              (if (and (< j len)
                                       (< (digit-value (string-ref string j)) base))
                                  (next (+ j 1)
                                        (+ (* acc base)
                                           (digit-value (string-ref string j))))
                                  (cons j acc)))))
                    (if (> (car v) i) (cdr v) 0)))))))))

    (define (keywordp object)
      ;; GNU Emacs's `keywordp' (`data.c:207'): "Return t if OBJECT is a
      ;; keyword. Keywords are symbols whose names start with `:' and do
      ;; not start with `::'."
      ;;
      ;; **This is how the tree spells `:version', `:type' and the other
      ;; keywords `define-icon' and `define-custom' read as data** - a
      ;; Scheme symbol whose name starts with a colon.
      ;;--------------------------------------------------------------
      (and (symbol? object)
           (let ((name (symbol->string object)))
             (and (> (string-length name) 1)
                  (char=? #\: (string-ref name 0))
                  (not (char=? #\: (string-ref name 1)))))))

    (define (make-local-variable key . args)
      ;; GNU Emacs's `make-local-variable' (`data.c':2245): "Make
      ;; VARIABLE have a separate value in the current buffer. Other
      ;; buffers will continue to share a common default value. (The
      ;; buffer-local value of VARIABLE starts out as the same value
      ;; VARIABLE previously had.) ... Return VARIABLE."
      ;;
      ;; KEY is the variable - a symbol for a ported Elisp variable, as
      ;; everything else in this tree's buffer-local store is. The
      ;; optional argument after it is the default to copy in, and the
      ;; one after that the buffer, which is the current one by default.
      ;;--------------------------------------------------------------
      (let* ((default (if (pair? args) (car args) #f))
             (buffer (if (and (pair? args) (pair? (cdr args)))
                         (cadr args)
                         (current-buffer))))
        (set-buffer-local-value! buffer key
                                 (buffer-local-value buffer key default))
        key))

    (define *default-values* (make-hash-table 64))
    ;; ^ The global value of every variable a ported Elisp gives one - GNU
    ;; Emacs's symbol value cell, as much of it as a tree with no obarray
    ;; can have. A *symbol* keys it, because that is what Emacs's `setq`
    ;; on an undeclared variable keys the same cell by, and the
    ;; process-global table is a plain define by the convention (a
    ;; registry, not a dynamically bound value).
    ;;
    ;; It exists because a *global* minor mode's variable is not
    ;; per-buffer: `define-minor-mode`'s `:global` sets the default and
    ;; reads `default-value`, which is what tells one shared value from
    ;; a slot in each buffer's own table (`buffer-local-value`).

    (define default-value
      ;; GNU Emacs's `default-value` (`data.c:2198`): "Return the default
      ;; value of SYMBOL. This is the value that is seen in buffers that
      ;; do not have their own values for this variable."
      ;;
      ;; **The optional argument is this tree's**, and it is the same one
      ;; `buffer-local-value` takes: the answer for a symbol that has no
      ;; default yet. Emacs signals `void-variable` there, which needs a
      ;; variable registry to name the symbol in the message; a caller
      ;; that has a default to offer - which is every caller here - gets
      ;; it, and the difference is named rather than faked.
      ;;
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per lookup.
      ;;--------------------------------------------------------------
      (case-lambda
       ((symbol)
        (let ((entry (hashq-get-handle *default-values* symbol)))
          (cond (entry (cdr entry))
                (else #f))))
       ((symbol default)
        (let ((entry (hashq-get-handle *default-values* symbol)))
          (if entry (cdr entry) default)))
       ((symbol default . more)
        (let ((entry (hashq-get-handle *default-values* symbol)))
          (if entry (cdr entry) default)))))

    (define (set-default symbol value)
      ;; GNU Emacs's `set-default` (`data.c:2213`): "Set the default
      ;; value of SYMBOL to be VALUE. ... This is the value seen in
      ;; buffers that do not have their own values for this variable."
      ;; It answers VALUE.
      ;;
      ;; A buffer's own value is left alone, as the C leaves it - the
      ;; default is what a buffer without a local value reads
      ;; (`buffer-local-value`'s third argument, at every call site).
      ;;--------------------------------------------------------------
      (hashq-set! *default-values* symbol value))

    (define (default-boundp symbol)
      ;; GNU Emacs's `default-boundp` (`data.c:2232`): "Return t if
      ;; SYMBOL has a non-void default value. ... A variable may have a
      ;; buffer-local value in a buffer, and a different default value."
      ;;--------------------------------------------------------------
      (and (hashq-get-handle *default-values* symbol) #t))

    (define (aref array idx)
      ;; GNU Emacs's `aref' (`data.c:2568`): "Return the element of
      ;; ARRAY at index IDX. ARRAY may be a vector, a string, a
      ;; char-table, a bool-vector, a record, or a byte-code object.
      ;; IDX starts at 0."
      ;;
      ;; A string's element is its *character code* (`make_fixnum (c)'
      ;; in the C), not a Scheme character. Not carried: the record and
      ;; byte-code arms, because nothing here indexes a record with it -
      ;; they signal rather than returning a wrong slot.
      ;;--------------------------------------------------------------
      (cond
       ((string? array)
        (if (or (< idx 0) (>= idx (string-length array)))
            (error "Args out of range: ~s, ~s" array idx)
            (char->integer (string-ref array idx))))
       ((bool-vector? array)
        (if (or (< idx 0) (>= idx (%bool-vector-length array)))
            (error "Args out of range: ~s, ~s" array idx)
            (bool-vector-ref array idx)))
       ((char-table? array)
        (char-table-ref array idx))
       ((vector? array)
        (if (or (< idx 0) (>= idx (vector-length array)))
            (error "Args out of range: ~s, ~s" array idx)
            (vector-ref array idx)))
       (else
        (error "Wrong type argument: arrayp, ~s" array))))

    (define (aset array idx newelt)
      ;; GNU Emacs's `aset' (`data.c:2619`): "Store into the element of
      ;; ARRAY at index IDX the value NEWELT. Return NEWELT. ARRAY may
      ;; be a vector, a string, a char-table or a bool-vector. IDX starts
      ;; at 0."
      ;;
      ;; The C's string arms write a character code; the record and
      ;; byte-code arms are not carried, as in `aref' above.
      ;;--------------------------------------------------------------
      (cond
       ((string? array)
        (if (or (< idx 0) (>= idx (string-length array)))
            (error "Args out of range: ~s, ~s" array idx)
            (begin
              ;; "If ARRAY is a multibyte string, NEWELT and the previous
              ;; character at index IDX must both be ASCII" - this
              ;; tree's strings hold whole characters, and a one-ASCII-
              ;; character write is the case cc-mode makes.
              (string-set! array idx (if (char? newelt)
                                         newelt
                                         (integer->char newelt)))
              newelt)))
       ((bool-vector? array)
        (if (or (< idx 0) (>= idx (%bool-vector-length array)))
            (error "Args out of range: ~s, ~s" array idx)
            (begin (bool-vector-set! array idx newelt) newelt)))
       ((char-table? array)
        (char-table-set array idx newelt)
        newelt)
       ((vector? array)
        (if (or (< idx 0) (>= idx (vector-length array)))
            (error "Args out of range: ~s, ~s" array idx)
            (begin (vector-set! array idx newelt) newelt)))
       (else
        (error "Wrong type argument: arrayp, ~s" array))))

    ;;----------------------------------------------------------------
    ;; Bool vectors
    ;;
    ;; `make-bool-vector' and `bool-vector' are `alloc.c''s
    ;; (`:2080', `:2093'); the predicate and the bitwise operations are
    ;; `data.c''s (`:454', `:3824'-`:3995'). They live here because the
    ;; tree has no `alloc.sld', the same placement `locate-file-internal'
    ;; takes in `fileio.sld'.
    ;;
    ;; Emacs's bool vector is a distinct Lisp object - a bit array with
    ;; `t' and `nil' elements - because `aref'/`aset'/`length' and a
    ;; dozen C callers (category sets among them) treat it as a
    ;; sequence. This is the same object: a record holding the bits as
    ;; one exact integer, bit I being element I, and the length. The
    ;; integer is a bignum once it passes the fixnum range, so the
    ;; representation does not bound the vector's size; the C's
    ;; `bits_word' machinery is an optimization this does not carry.
    ;;--------------------------------------------------------------
    (define-record-type <bool-vector>
      (make-bool-vector-raw bits length)
      bool-vector?
      (bits bool-vector-bits set-bool-vector-bits!)
      (length %bool-vector-length set-bool-vector-length!))

    (define (%nil? object)
      ;; Elisp's `nil' as this tree spells it: `#f' or the empty list.
      ;; Scheme's `'()` is *true*, so the C's `NILP` is this and not
      ;; `null?` - the file's oldest hazard.
      ;;--------------------------------------------------------------
      (or (not object) (null? object)))

    (define (bool-vector-p object)
      ;; GNU Emacs's `bool-vector-p' (`data.c:454'): "Return t if OBJECT
      ;; is a bool-vector." - `BOOL_VECTOR_P', which is the record
      ;; predicate. The Emacs name has the `-p'; the record's own
      ;; predicate keeps Scheme's `?'.
      ;;--------------------------------------------------------------
      (bool-vector? object))

    (define (make-bool-vector length init)
      ;; GNU Emacs's `make-bool-vector' (`alloc.c:2080'): "Return a new
      ;; bool-vector of length LENGTH, using INIT for each element.
      ;; LENGTH must be a number. INIT matters only in whether it is t
      ;; or nil."
      ;;--------------------------------------------------------------
      (unless (and (exact-integer? length) (>= length 0))
        (error "Wrong type argument: wholenump" length))
      (make-bool-vector-raw (if (%nil? init) 0 (- (ash 1 length) 1)) length))

    (define (bool-vector . objects)
      ;; GNU Emacs's `bool-vector' (`alloc.c:2093'): "Return a new
      ;; bool-vector with specified arguments as elements."
      ;;--------------------------------------------------------------
      (make-bool-vector (length objects) #t))

    (define (%bool-vector-check bv who)
      (unless (bool-vector? bv)
        (error "Wrong type argument: bool-vector-p" bv))
      bv)

    (define (bool-vector-ref bv index)
      ;; `bool_vector_ref' (`data.c'): element INDEX as `t' or `nil'.
      ;; The C's `aref' calls it; the range check is `aref''s
      ;; (`data.c:2594').
      ;;--------------------------------------------------------------
      (%bool-vector-check bv 'aref)
      (unless (and (exact-integer? index)
                   (>= index 0)
                   (< index (%bool-vector-length bv)))
        (error "Args out of range" bv index))
      (not (zero? (logand (bool-vector-bits bv) (ash 1 index)))))

    (define (bool-vector-set! bv index value)
      ;; `bool_vector_set' (`data.c'): store whether VALUE is non-nil.
      ;; Answers VALUE, as `aset' does.
      ;;--------------------------------------------------------------
      (%bool-vector-check bv 'aset)
      (unless (and (exact-integer? index)
                   (>= index 0)
                   (< index (%bool-vector-length bv)))
        (error "Args out of range" bv index))
      (let ((bit (ash 1 index)))
        (set-bool-vector-bits!
         bv (if (%nil? value)
                (logand (bool-vector-bits bv) (lognot bit))
                (logior (bool-vector-bits bv) bit))))
      value)

    (define (%bool-vector-copy bv)
      ;; `Fcopy_sequence''s bool-vector arm (`fns.c'): a new vector with
      ;; the same elements. `copy-sequence` uses this.
      ;;--------------------------------------------------------------
      (%bool-vector-check bv 'copy-sequence)
      (make-bool-vector-raw (bool-vector-bits bv)
                            (%bool-vector-length bv)))

    (define (%bool-vector-check-compatible a b dest)
      (%bool-vector-check a 'bool-vector)
      (%bool-vector-check b 'bool-vector)
      (unless (= (%bool-vector-length a) (%bool-vector-length b))
        (error "Wrong length argument" a b))
      (when dest
        (%bool-vector-check dest 'bool-vector)
        (unless (= (%bool-vector-length dest) (%bool-vector-length a))
          (error "Wrong length argument" a b dest))))

    (define (bool-vector-binop a b dest op)
      ;; `bool_vector_binop_driver' (`data.c:3719'), for the four
      ;; operations that take an optional destination: the result is
      ;; computed, stored into DEST when one is given, and the answer is
      ;; DEST if it had to change and nil otherwise; with no DEST a new
      ;; vector is made and answered.
      ;;
      ;; The C walks machine words and tests each before writing; an
      ;; integer operation cannot be tested word by word, but "changed"
      ;; is the same comparison of the whole bit pattern.
      ;;--------------------------------------------------------------
      (%bool-vector-check-compatible a b dest)
      (let* ((result (op (bool-vector-bits a) (bool-vector-bits b)
                         (%bool-vector-length a))))
        (if dest
            (if (= result (bool-vector-bits dest))
                #f
                (begin (set-bool-vector-bits! dest result) dest))
            (make-bool-vector-raw result (%bool-vector-length a)))))

    (define (bool-vector-exclusive-or a b . rest)
      ;; GNU Emacs's `bool-vector-exclusive-or' (`data.c:3824'):
      ;; "Return A ^ B, bitwise exclusive or. If optional third argument
      ;; C is given, store result into C. ..."
      ;;--------------------------------------------------------------
      (bool-vector-binop a b (if (pair? rest) (car rest) #f)
                         (lambda (x y n) (logxor x y))))

    (define (bool-vector-union a b . rest)
      ;; GNU Emacs's `bool-vector-union' (`data.c:3835').
      ;;--------------------------------------------------------------
      (bool-vector-binop a b (if (pair? rest) (car rest) #f)
                         (lambda (x y n) (logior x y))))

    (define (bool-vector-intersection a b . rest)
      ;; GNU Emacs's `bool-vector-intersection' (`data.c:3846').
      ;;--------------------------------------------------------------
      (bool-vector-binop a b (if (pair? rest) (car rest) #f)
                         (lambda (x y n) (logand x y))))

    (define (bool-vector-set-difference a b . rest)
      ;; GNU Emacs's `bool-vector-set-difference' (`data.c:3857'):
      ;; "Return A &~ B, set difference. ..."
      ;;--------------------------------------------------------------
      (bool-vector-binop a b (if (pair? rest) (car rest) #f)
                         (lambda (x y n) (logand x (lognot y)))))

    (define (bool-vector-subsetp a b)
      ;; GNU Emacs's `bool-vector-subsetp' (`data.c:3868'): "Return t if
      ;; every t value in A is also t in B, nil otherwise."
      ;;--------------------------------------------------------------
      (%bool-vector-check-compatible a b #f)
      (zero? (logand (bool-vector-bits a)
                     (lognot (bool-vector-bits b)))))

    (define (bool-vector-not a . rest)
      ;; GNU Emacs's `bool-vector-not' (`data.c:3877'): "Compute ~A,
      ;; set complement. If optional second argument B is given, store
      ;; result into B." The mask drops the bits past LENGTH, which the
      ;; C's spare mask does.
      ;;--------------------------------------------------------------
      (%bool-vector-check a 'bool-vector-not)
      (let* ((len (%bool-vector-length a))
             (mask (- (ash 1 len) 1))
             (result (logand mask (lognot (bool-vector-bits a)))))
        (if (pair? rest)
            (let ((b (car rest)))
              (%bool-vector-check b 'bool-vector-not)
              (unless (= (%bool-vector-length b) len)
                (error "Wrong length argument" a b))
              (set-bool-vector-bits! b result)
              b)
            (make-bool-vector-raw result len))))

    (define (bool-vector-count-population a)
      ;; GNU Emacs's `bool-vector-count-population' (`data.c:3918'):
      ;; "Count how many elements in A are t."
      ;;--------------------------------------------------------------
      (%bool-vector-check a 'bool-vector-count-population)
      (logcount (bool-vector-bits a)))

    (define (bool-vector-count-consecutive a b i)
      ;; GNU Emacs's `bool-vector-count-consecutive' (`data.c:3943'):
      ;; "Count how many consecutive elements in A equal B starting at
      ;; I." B non-nil counts t elements, nil counts nil elements. I may
      ;; be one past the end ("Allow one past the end for convenience").
      ;;--------------------------------------------------------------
      (%bool-vector-check a 'bool-vector-count-consecutive)
      (unless (and (exact-integer? i) (>= i 0)
                   (<= i (%bool-vector-length a)))
        (error "Args out of range" a i))
      (let ((wanted (not (%nil? b)))
            (len (%bool-vector-length a)))
        (let loop ((pos i) (count 0))
          (if (or (>= pos len)
                  (eq? (bool-vector-ref a pos) wanted))
              (if (>= pos len) count (loop (+ pos 1) (+ count 1)))
              count))))

      ;; Install `custom-set-default`'s writer (`custom.el`'s
      ;; `set-default-toplevel-value`, here `set-default`).
      (set-set-default-function! set-default)
      (define (type-of object)
        ;; GNU Emacs's `type-of' (`data.c:187'): "Return a symbol
        ;; representing the type of OBJECT. The symbol returned names
        ;; the object's basic type; for example, (type-of 1) returns
        ;; `integer'. Contrary to `cl-type-of', the returned type is
        ;; not always the most precise type possible, because instead
        ;; this function tries to preserve compatibility with the
        ;; return value of previous Emacs versions."
        ;;
        ;; The C's first three arms are symbol/integer/subr; the rest is
        ;; `Fcl_type_of' (`data.c:215'), carried here for the types this
        ;; tree's data model can hold. Departures, all named: a character
        ;; answers `integer' (an Emacs character *is* an integer); a
        ;; bytevector answers `string' (this tree's unibyte string -
        ;; AGENTS.md keeps raw bytes in a bytevector); a record answers
        ;; `record' where the C returns the class name read from the
        ;; record's type-name field, which needs the class registry to
        ;; resolve. `cl-type-of' itself is not carried: nothing here
        ;; asks for its finer distinctions.
        ;;--------------------------------------------------------------
        (cond ((symbol? object) 'symbol)
              ((integer? object) 'integer)
              ((procedure? object) 'subr)
              ((or (eq? object #t) (eq? object #f) (null? object)) 'symbol)
              ((char? object) 'integer)
              ((string? object) 'string)
              ((bytevector? object) 'string)
              ((pair? object) 'cons)
              ((vector? object) 'vector)
              ((hash-table? object) 'hash-table)
              ((char-table? object) 'char-table)
              ((and (number? object) (inexact? object)) 'float)
              ((struct? object) 'record)
              (else 'vector)))

      )
)