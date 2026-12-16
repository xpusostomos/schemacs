(define-library (schemacs print)
  ;; GNU Emacs's `src/print.c', so far as this tree has needed it: the
  ;; four printing functions `prin1', `princ', `terpri', `print', their
  ;; two string forms, and the `standard-output' they default to.
  ;;
  ;; **The object printer is Guile's `write'/`display'**, which is the
  ;; departure `(schemacs editfns)' has carried for `%S'/`%s' since the
  ;; first format port: `print_object' walks every Lisp type, and this
  ;; tree's records, char-tables and buffers have no Emacs printed form
  ;; to walk. `princ-to-string' keeps the one arm the difference is
  ;; visible in - a buffer prints as its name, which is
  ;; `print_object`'s `PVEC_BUFFER` case (`print.c:1895').
  ;;
  ;; **The destinations are the C's** (`printchar', `print.c:648'): a
  ;; buffer (insert at its point), a marker (insert at it, leave the
  ;; marker after the text), a function (called with each character), a
  ;; port, `t' for the echo area, and nil for `standard-output'. The
  ;; echo area is a seam because `message' lives above this library.
  ;;
  ;; `standard-output' is a **parameter** here, as the convention at the
  ;; top of AGENTS.md requires of a dynamically bound variable: Emacs
  ;; `let`-binds it in `with-output-to-string', `with-output-to-temp-
  ;; buffer' and `eval-region', and a plain variable could not be bound
  ;; from a caller's module. Its default is `t' - Emacs's initial value,
  ;; the echo area.
  ;;
  ;; `print-length', `print-level' and `print-quoted' *are* carried,
  ;; by `print-object-to-string` below for evaluation results; the
  ;; Guile-writing `prin1-to-string' above does not read them, because
  ;; the Scheme-data writers need its spelling. Not carried at all:
  ;; `print-circle' and the `#N=' notation, `print-gensym',
  ;; `print-escape-newlines'/`-control-characters',
  ;; `print-charset-text-property', the `float-output-format'
  ;; machinery and most of the `#<...>' forms.
  ;;------------------------------------------------------------
  (import (scheme base)
          (scheme write)
          (only (scheme char) char-whitespace?)
          (only (guile) call-with-output-string)
          (only (schemacs buffer)
                bufferp buffer-name buffer-pt set!buffer-pt
                buffer-beg buffer-z current-buffer with-current-buffer)
          (only (schemacs insdel) insert-from-string)
          (only (schemacs marker)
                markerp marker-buffer marker-position set-marker))

  (export *standard-output* *print-echo-function*
          *print-length* *print-level* *print-quoted*
          prin1-to-string print-object-to-string
          princ-to-string prin1 princ terpri print
          external-debugging-output)

  (begin

    (define *standard-output* (make-parameter #t))
    ;; ^ GNU Emacs's `standard-output' (`print.c:...`): "Output stream
    ;; `princ' and `prin1' print to. It can be t, nil, a buffer, a
    ;; marker or a function." The default `t' is the echo area.

    (define *print-echo-function* (make-parameter #f))
    ;; The seam to `message', which is `editfns.scm`'s and above this
    ;; library. It takes one string. `editfns.scm` installs it as it
    ;; loads.

    (define (prin1-to-string object . noescape-arg)
      ;; GNU Emacs's `prin1-to-string' (`print.c:795'): "Return a string
      ;; containing the printed representation of OBJECT. ... This
      ;; function outputs quoting characters when necessary ... unless
      ;; the optional second argument NOESCAPE is non-nil."
      ;;
      ;; `print (..., !NILP (noescape))' is the C's switch: the escaping
      ;; printer is Guile's `write', the unescaped one `display'.
      ;; OVERRIDES, the third argument, is not carried (the print
      ;; variables are not; see the library header).
      ;;--------------------------------------------------------------
      (let ((noescape (and (pair? noescape-arg) (car noescape-arg))))
        (call-with-output-string
         (lambda (port)
           (if noescape (display object port) (write object port))))))

    (define (princ-to-string object)
      ;; GNU Emacs's `princ-to-string' (`print.c:...`): "Return a string
      ;; that would be printed for OBJECT by `princ'."
      ;;
      ;; A buffer prints as its name with the escape flag off
      ;; (`print_object`'s `PVEC_BUFFER` arm, `print.c:1895'); a killed
      ;; buffer is `#<killed buffer>'.
      ;;--------------------------------------------------------------
      (cond ((string? object) object)
            ((bufferp object)
             (or (buffer-name object) "#<killed buffer>"))
            (else
             (call-with-output-string
              (lambda (port) (display object port))))))

    (define (%print-string string printcharfun)
      ;; `printchar' (`print.c:648') over a whole string: which sink the
      ;; characters go to, and what each sink does with them.
      ;;--------------------------------------------------------------
      (let ((dest (if printcharfun printcharfun (*standard-output*))))
        (cond
         ((eq? dest #t)
          (let ((echo (*print-echo-function*)))
            (if echo
                (echo string)
                (error "print: the echo area is not available (schemacs editfns is not loaded)"))))
         ((bufferp dest)
          (with-current-buffer dest
            (insert-from-string string)))
         ((markerp dest)
          (let ((buffer (marker-buffer dest)))
            (unless buffer
              (error "Marker does not point anywhere"))
            (with-current-buffer buffer
              (let ((old (buffer-pt buffer))
                    (pos (marker-position dest)))
                (unless (and (>= pos (buffer-beg buffer))
                             (<= pos (buffer-z buffer)))
                  (error "Marker is outside the accessible part of the buffer"))
                (set!buffer-pt buffer pos)
                (insert-from-string string)
                ;; "set_marker_both (pc->old_printcharfun, ...)" - the
                ;; marker ends up after the text it wrote.
                (set-marker dest (buffer-pt buffer))
                (set!buffer-pt buffer old)))))
         ((procedure? dest)
          (string-for-each (lambda (ch) (dest ch)) string))
         ((port? dest)
          (display string dest))
         (else
          (error "Invalid printcharfun: ~a" dest)))))

    (define (external-debugging-output character)
      ;; GNU Emacs's `external-debugging-output' (`print.c:927'): write
      ;; CHARACTER to stderr and return it.  Characters are passed as
      ;; integers by Emacs's printcharfun protocol; accept a Scheme
      ;; character too, as this tree's `%print-string` passes characters.
      (let ((code (if (char? character) (char->integer character) character)))
        (write-char (integer->char code) (current-error-port))
        character))

    (define (prin1 object . printcharfun-arg)
      ;; GNU Emacs's `prin1' (`print.c:...`): "Output the printed
      ;; representation of OBJECT to the designated character stream.
      ;; This function outputs OBJECT's printed representation, which is
      ;; mostly the same as its textual form, but with quotes around
      ;; strings and with escapes for special characters. ..."
      ;;--------------------------------------------------------------
      (%print-string (prin1-to-string object)
                     (and (pair? printcharfun-arg) (car printcharfun-arg)))
      object)

    (define (princ object . printcharfun-arg)
      ;; GNU Emacs's `princ' (`print.c:...`): "Output the printed
      ;; representation of OBJECT to the designated character stream.
      ;; This function outputs OBJECT's printed representation, which is
      ;; mostly the same as its textual form, but with quotes around
      ;; strings and with escapes for special characters.  If OBJECT is a
      ;; string, its contents are printed, not its printed representation.
      ;; ..."
      ;;--------------------------------------------------------------
      (%print-string (princ-to-string object)
                     (and (pair? printcharfun-arg) (car printcharfun-arg)))
      object)

    (define (terpri . printcharfun-arg)
      ;; GNU Emacs's `terpri' (`print.c:...`): "Output a newline to the
      ;; designated character stream. ..."
      ;;--------------------------------------------------------------
      (%print-string "\n"
                     (and (pair? printcharfun-arg) (car printcharfun-arg)))
      #f)

    (define (print object . printcharfun-arg)
      ;; GNU Emacs's `print' (`print.c:...`): "Output a newline, then
      ;; the printed representation of OBJECT, then a newline. ... The
      ;; newline before OBJECT is omitted if it is the first thing
      ;; printed." The first-newline rule is `printcharfun`'s state in
      ;; the C; nothing in this tree asks for it, so both newlines are
      ;; printed, which is the answer whenever anything has been printed
      ;; before.
      ;;--------------------------------------------------------------
      (let ((dest (and (pair? printcharfun-arg) (car printcharfun-arg))))
        (%print-string "\n" dest)
        (prin1 object dest)
        (terpri dest)
        object))

    ;;----------------------------------------------------------------
    ;; The Emacs object printer, for evaluation results - `print.c`'s
    ;; `print_object`
    ;;----------------------------------------------------------------
    ;;
    ;; `prin1-to-string' above keeps Guile's spelling on purpose: the
    ;; Scheme-data writers (`dir-locals-to-string`, the custom file, the
    ;; transient values file) serialize through it and rely on `#f`
    ;; reading back as `#f'. An *evaluation result* is Emacs data - nil
    ;; is `nil', `t' is `t', a symbol is bare - and this is the printer
    ;; for it, the one `eval-expression', `eval-last-sexp',
    ;; `eval-print-last-sexp' and `eval-region' echo with.
    ;;
    ;; The variables are the C's `print_length', `print_level' and
    ;; `print_quoted' (`print.c`): a list longer than `print-length'
    ;; ends in `...', a nesting deeper than `print-level' is `...',
    ;; and `(quote X)' prints `'X' when `print-quoted' is on (its
    ;; default). The rest of the `print_*' variables are not carried;
    ;; the header above names them.
    ;;--------------------------------------------------------------

    (define *print-length* (make-parameter #f))
    (define *print-level* (make-parameter #f))
    (define *print-quoted* (make-parameter #t))

    (define (%print-symbol-name name)
      ;; `print_symbol` (`print.c:1583'): a character that has read
      ;; syntax of its own, or whitespace, is prefixed with a
      ;; backslash.
      ;;--------------------------------------------------------------
      (call-with-output-string
       (lambda (port)
         (string-for-each
          (lambda (ch)
            (when (or (char-whitespace? ch)
                      (memv ch (list #\( #\) #\[ #\] #\' #\"
                                     #\; #\\ #\` #\, #\? #\#)))
              (write-char #\\ port))
            (write-char ch port))
          name))))

    (define (%print-string-escaped string port)
      ;; `print_string` (`print.c`): quote the string and escape the
      ;; quote and the backslash; a newline and a control character
      ;; are written as they are unless `print-escape-newlines' or
      ;; `print-escape-control-characters' say otherwise (neither is
      ;; carried - their defaults print them raw).
      ;;--------------------------------------------------------------
      (write-char #\" port)
      (string-for-each
       (lambda (ch)
         (when (or (char=? ch #\") (char=? ch #\\))
           (write-char #\\ port))
         (write-char ch port))
       string)
      (write-char #\" port))

    (define (%print-quoted-head obj)
      ;; The `'`/`#'`/`` ` ``/`,` prefixes `print_object` writes for
      ;; the two-element forms, when `print-quoted' is on
      ;; (`print.c:1962-2030').
      ;;--------------------------------------------------------------
      (and (*print-quoted*)
           (pair? obj)
           (symbol? (car obj))
           (pair? (cdr obj))
           (null? (cddr obj))
           (case (car obj)
             ((quote) "'")
             ((function) "#'")
             ((backquote) "`")
             ((unquote) ",")
             ((unquote-splicing) ",@")
             (else #f))))

    (define (%print-object obj port level)
      ;; `print_object` (`print.c:1280'), for the types this tree
      ;; produces. A type with no Emacs printed form (a char-table, a
      ;; keymap, a record, a procedure) is written as `#<...>`.
      ;;--------------------------------------------------------------
      (let ((plevel (*print-level*)))
        (cond
         ((or (not obj) (null? obj)) (display "nil" port))
         ((eq? obj #t) (display "t" port))
         ((char? obj) (display (number->string (char->integer obj)) port))
         ((integer? obj) (display (number->string obj) port))
         ((number? obj) (display (number->string obj) port))
         ((symbol? obj) (display (%print-symbol-name (symbol->string obj)) port))
         ((string? obj) (%print-string-escaped obj port))
         ((bufferp obj)
          (display "#<buffer " port)
          (display (or (buffer-name obj) "killed buffer") port)
          (display ">" port))
         ((and plevel (>= level plevel))
          (display "..." port))
         ((%print-quoted-head obj)
          (display (%print-quoted-head obj) port)
          (%print-object (cadr obj) port (+ level 1)))
         ((pair? obj)
          (display "(" port)
          (let loop ((rest obj) (count 0))
            (cond
             ((or (not rest) (null? rest)) (display ")" port))
             ((and (*print-length*) (>= count (*print-length*)))
              (display " ...)" port))
             ((pair? rest)
              (when (> count 0) (display " " port))
              (%print-object (car rest) port (+ level 1))
              (loop (cdr rest) (+ count 1)))
             (else
              (display " . " port)
              (%print-object rest port (+ level 1))
              (display ")" port)))))
         ((vector? obj)
          (display "[" port)
          (let ((n (vector-length obj)))
            (let loop ((i 0))
              (when (< i n)
                (when (> i 0) (display " " port))
                (%print-object (vector-ref obj i) port (+ level 1))
                (loop (+ i 1)))))
          (display "]" port))
         ((procedure? obj) (display "#<procedure>" port))
         (else
          ;; Whatever kind of object this is, the runtime knows how to
          ;; write it; that is the same fallback `prin1-to-string'
          ;; takes for everything.
          (write obj port)))))

    (define (print-object-to-string object)
      "Return OBJECT's printed representation, as Emacs prints an
evaluation result (`print_object`): nil is `nil`, t is `t`, a symbol is
bare, and `print-length`/`print-level`/`print-quoted` are obeyed."
      ;;--------------------------------------------------------------
      (call-with-output-string
       (lambda (port) (%print-object object port 0))))



    ))
