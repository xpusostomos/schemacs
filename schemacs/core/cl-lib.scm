(define-library (schemacs core cl-lib)
  ;; GNU Emacs's `lisp/emacs-lisp/cl-lib.el' - the Common Lisp library
  ;; `cl-lib' renames. This library carries the one macro
  ;; `magit-section.el' needs that lives in cl-lib.el and is not a
  ;; generalized-variable placeholder: `cl-pushnew'.
  ;;
  ;; **`cl-adjoin' is imported from `cl-seq.scm', where its worker
  ;; `cl--adjoin' lives** (Emacs has `cl-adjoin' in cl-lib.el and
  ;; `cl--adjoin' in cl-seq.el; see that library's header for why the
  ;; port keeps them together).
  ;;
  ;; **The PLACE must be a symbol.** Emacs's `cl-pushnew' accepts any
  ;; generalized variable (`(car x)', `(aref v i)', ...) through `gv';
  ;; this tree has no `setf'/`gv' machinery, so a non-symbol PLACE
  ;; signals a message naming it. `magit-section.el' pushes only onto
  ;; plain variables.
  ;;
  ;; `cl-incf' and `cl-decf' are `incf' and `decf' of `(schemacs core
  ;; gv)' (gv.el), which cl-lib.el aliases (`cl-lib.el:108', `:119');
  ;; they are forwarded here and carry gv's place subset.
  ;;
  ;; Not carried: `cl-rotatef', `cl-shiftf', `cl-remf' and the rest of
  ;; cl-lib.el's generalized-variable macros, `cl-defstruct',
  ;; `cl-deftype', `cl-the', the `cl-*' type predicates (`cl-plusp',
  ;; `cl-evenp', ...), and `cl-callf'(`2'), none of which any ported
  ;; caller uses yet.

  (import (scheme base)
          (scheme char)
          (only (guile)
                caddr cdddr datum->syntax gensym syntax syntax-case
                syntax->datum)
          (only (schemacs fns) mapcar nconc)
          (only (schemacs core cl-seq) cl-adjoin)
          (only (schemacs core cl-extra) cl--mapcar-many)
          (only (schemacs core gv)
                incf decf gv-get %gv-get %gv-user %gv-user? %gv-user-tag
                %gv-get-value %gv-set! %gv-assq))

  ;; `cl-incf'/`cl-decf' are gv's `incf'/`decf' (cl-lib.el aliases them
  ;; with `defalias'), re-exported under cl-lib's names. A *forwarding
  ;; macro* - `(incf args ...)' in a template - would put cl-lib's
  ;; expansion context between the caller and gv, and the engine's
  ;; identifers would resolve in cl-lib instead of at the call site;
  ;; the rename keeps the caller's own form.
  (export cl-pushnew cl-mapcar cl-mapcon cl-oddp cl-evenp cl-digit-char-p
          cl-parse-integer
          (rename (incf cl-incf) (decf cl-decf)))

  (begin

    (define (cl-digit-char-p char . radix-arg)
      "Test if CHAR is a digit in the specified RADIX (default 10).
If true return the decimal value of digit CHAR in RADIX."
      ;; GNU Emacs's `cl-digit-char-p' (`cl-lib.el:304'). Emacs's CHAR
      ;; is a character *code*, and its table is indexed by it; this
      ;; tree's characters are `#\a' objects, so a code is converted.
      ;;--------------------------------------------------------------
      (let ((c (if (integer? char) (integer->char char) char))
            (radix (or (and (pair? radix-arg) (car radix-arg)) 10)))
        (unless (<= 2 radix 36)
          (error "args-out-of-range: radix ~a (2 36)" radix))
        (let ((n (cond ((char-numeric? c) (- (char->integer c) 48))
                       ((char-alphabetic? c)
                        (let ((base (char->integer (char-downcase c))))
                          (- base (char->integer #\a) -10)))
                       (else #f))))
          (and n (< n radix) n))))

    (define (cl-parse-integer string . kwargs)
      "Parse integer from the substring of STRING from START to END.
STRING may be surrounded by whitespace chars (chars with syntax ` ').
Other non-digit chars are considered junk.
RADIX is an integer between 2 and 36, the default is 10.  Signal
an error if the substring between START and END cannot be parsed
as an integer unless JUNK-ALLOWED is non-nil."
      ;; GNU Emacs's `cl-parse-integer' (`cl-extra.el:424').  **A named
      ;; placement departure**: cl-extra.el is the C's home, but
      ;; cl-extra imports this library (`cl--mapcar-many'), so the
      ;; caller's half goes beside `cl-digit-char-p', which it uses.
      ;; The keywords are data (`:start') at the call sites, as
      ;; everywhere in this tree; Emacs's `char-syntax' space test is
      ;; `char-whitespace?' (the standard table's space class - the one
      ;; a caller parsing a time string needs).
      ;;--------------------------------------------------------------
      (let ((start 0) (end #f) (radix 10) (junk-allowed #f))
        (let loop ((rest kwargs))
          (when (pair? rest)
            (let ((k (car rest)) (v (and (pair? (cdr rest)) (cadr rest))))
              (cond ((eq? k ':start) (set! start (or v 0)))
                    ((eq? k ':end) (set! end v))
                    ((eq? k ':radix) (set! radix (or v 10)))
                    ((eq? k ':junk-allowed) (set! junk-allowed v)))
              (loop (cddr rest)))))
        (unless (string? string)
          (error "Wrong type argument: stringp, ~a" string))
        (let* ((len (string-length string))
               (end (or end len)))
          (unless (<= start end len)
            (error "Bad interval: [~a, ~a)" start end))
          (let ((skip-ws!
                 (lambda ()
                   (let loop ()
                     (when (and (< start end)
                                (char-whitespace? (string-ref string start)))
                       (set! start (+ start 1))
                       (loop))))))
            (skip-ws!)
            (let* ((c (and (< start end) (string-ref string start)))
                   (sign (cond ((eqv? c #\+) (set! start (+ start 1)) 1)
                               ((eqv? c #\-) (set! start (+ start 1)) -1)
                               (else 1))))
              (let ((sum #f))
                (let loop ()
                  (when (< start end)
                    (let ((digit (cl-digit-char-p (string-ref string start)
                                                  radix)))
                      (when digit
                        (set! sum (+ (* (or sum 0) radix) digit))
                        (set! start (+ start 1))
                        (loop)))))
                (skip-ws!)
                (cond ((and junk-allowed (not sum)) #f)
                      (junk-allowed (* sign sum))
                      ((or (not (= start end)) (not sum))
                       (error "Not an integer string: `~a'" string))
                      (else (* sign sum)))))))))

    (define (cl-oddp integer)
      ;; GNU Emacs's `cl-oddp' (`cl-lib.el'): "(oddp INTEGER)". Ediff
      ;; uses it to pick the even/odd background face.
      (and (integer? integer) (odd? integer)))

    (define (cl-evenp integer)
      (and (integer? integer) (even? integer)))

    (define (cl-mapcar func x . rest)
      ;; GNU Emacs's `cl-mapcar' (`cl-lib.el:363'): "Apply FUNCTION to
      ;; each element of SEQ, and make a list of the results. ... With
      ;; just one SEQ, this is like `mapcar'.  With several, it is like
      ;; the Common Lisp `mapcar' function extended to arbitrary
      ;; sequence types."  The many-sequence worker is cl-extra.el's,
      ;; as Emacs has it.
      (if (pair? rest)
          (if (or (pair? (cdr rest))
                  ;; `nlistp': Emacs's `listp' is "a cons or nil", so a
                  ;; *circular* list takes the fast two-sequence loop
                  ;; (as `benchmark--adaptive' relies on - its first
                  ;; sequence is circular on purpose).  Scheme's `list?'
                  ;; asks for a *proper* list and would send it to the
                  ;; many-sequence worker, which calls `length' on it.
                  (not (or (pair? x) (null? x) (not x)))
                  (not (or (pair? (car rest)) (null? (car rest))
                           (not (car rest)))))
              (cl--mapcar-many func (cons x rest) 'accumulate)
              (let ((res '()) (y (car rest)))
                (let loop ((x x) (y y))
                  (when (and (pair? x) (pair? y))
                    (set! res (cons (func (car x) (car y)) res))
                    (loop (cdr x) (cdr y))))
                (reverse res)))
          (mapcar func x)))

    ;;----------------------------------------------------------------
    ;; Macro support - the same two-context emitter cond-let.scm uses
    ;;----------------------------------------------------------------

    (define %cl-lib-user-tag (list 'cl-lib-user))

    (define (%cl-lib-user datum)
      ;; Mark DATUM as the caller's code: it is emitted with the call
      ;; site's lexical context, while generated names resolve here.
      (cons %cl-lib-user-tag datum))

    (define (%cl-lib-user? form)
      (and (pair? form) (eq? (car form) %cl-lib-user-tag)))

    (define (%cl-lib-emit ctx-user ctx-lib form)
      (cond ((%gv-user? form)
             ;; `(schemacs core gv)`'s marker: a place's subexpressions,
             ;; which `gv-get` hands back.
             (datum->syntax ctx-user (cdr form)))
            ((%cl-lib-user? form)
             (let ((datum (cdr form)))
               (if (%cl-lib-keyword? datum)
                   ;; Elisp's `:key', `:test' and friends are
                   ;; self-evaluating keyword symbols; Guile's are
                   ;; ordinary symbols and would be variable
                   ;; references, so the expansion quotes them.
                   (list (datum->syntax ctx-lib 'quote)
                         (datum->syntax ctx-user datum))
                   (datum->syntax ctx-user datum))))
            ((symbol? form)
             (datum->syntax ctx-lib form))
            ((pair? form)
             (cons (%cl-lib-emit ctx-user ctx-lib (car form))
                   (%cl-lib-emit ctx-user ctx-lib (cdr form))))
            ((vector? form)
             (list->vector
              (map (lambda (elt) (%cl-lib-emit ctx-user ctx-lib elt))
                   (vector->list form))))
            (else form)))

    (define (%cl-lib-keyword? datum)
      ;; A keyword symbol as Elisp spells it (`:key', `:test', ...).
      ;; Guile reads `:key' as a plain symbol; `#:key' is the keyword
      ;; object and self-evaluates, so only the bare spelling needs
      ;; quoting. This is the tree's convention for keyword arguments
      ;; to ordinary procedures too (cl-seq.scm passes `':test').
      (and (symbol? datum)
           (let ((name (symbol->string datum)))
             (and (> (string-length name) 1)
                  (char=? (string-ref name 0) #\:)))))

    ;;----------------------------------------------------------------
    ;; `cl-pushnew' - `cl-lib.el:130'
    ;;----------------------------------------------------------------

    ;; "Add X to the list stored in PLACE unless X is already in the
    ;; list. PLACE is a generalized variable that stores a list.
    ;;
    ;; Like (push X PLACE), except that PLACE is unmodified if X is
    ;; `eql' to an element already in the list stored in PLACE."
    ;;
    ;; The C's two arms for a symbol PLACE, with `memql' (here `memv')
    ;; for the no-keyword arm and `cl-adjoin' for the keyword one. The
    ;; expansion answers the place's new value, as `setq' does.
    ;;----------------------------------------------------------------
    ;; `cl-incf' and `cl-decf' - `cl-lib.el:108', `:119'
    ;;------------------------------------------------------------------
    ;;
    ;; Emacs `defalias'es them to gv's `incf'/`decf' macros; a Scheme
    ;; binding cannot alias a macro, so they forward. The arguments
    ;; carry the caller's identifiers unchanged.

    (define-syntax cl-pushnew
      (lambda (stx)
        (syntax-case stx ()
          ((_ x place . keys)
           (let ((form (syntax->datum stx)))
             (unless (>= (length form) 3)
               (error "Wrong number of arguments to cl-pushnew"))
             (let ((x (cadr form))
                   (place (caddr form))
                   (keys (cdddr form)))
               (%cl-lib-emit
                stx (syntax let)
                (if (symbol? place)
                    (if (null? keys)
                        ;; Emacs: `(if (memql ,var ,place) ,place
                        ;;            (setq ,place (cons ,var ,place)))'
                        ;; with `var' bound to X first. `set!' answers the
                        ;; unspecified value, so the place is read again -
                        ;; Emacs's `setq' answers the new list.
                        (let ((var (gensym "cl-pushnew")))
                          (list 'let
                                (list (list var (%cl-lib-user x)))
                                (list 'if
                                      (list 'memv var (%cl-lib-user place))
                                      (%cl-lib-user place)
                                      (list 'begin
                                            (list 'set! (%cl-lib-user place)
                                                  (list 'cons var
                                                        (%cl-lib-user place)))
                                            (%cl-lib-user place)))))
                        (list 'begin
                              (list 'set! (%cl-lib-user place)
                                    (cons 'cl-adjoin
                                          (cons (%cl-lib-user x)
                                                (cons (%cl-lib-user place)
                                                      (map %cl-lib-user keys)))))
                              (%cl-lib-user place)))
                    ;; A generalized place: `cl-callf2 cl-adjoin'
                    ;; (`cl-lib.el:155') through `gv-get'.
                    (let ((var (gensym "cl-pushnew")))
                      (list 'let
                            (list (list var (%cl-lib-user x)))
                            (gv-get place
                                    (lambda (getter setter)
                                      (let ((nv (gensym "cl-pushnew")))
                                        (list 'let
                                              (list
                                               (list nv
                                                     (cons 'cl-adjoin
                                                           (cons var
                                                                 (cons getter
                                                                       (map %cl-lib-user
                                                                            keys))))))
                                              (setter nv)
                                              nv))))))))))))))

    (define (cl-mapcon function sequence . rest)
      ;; GNU Emacs's `cl-mapcon' (`cl-lib.el'): "Apply FUNCTION to each
      ;; slice of SEQUENCE, and `nconc' the results." The slices are the
      ;; successive tails, not the elements - `cl-mapcar' with `nconc'
      ;; is `cl-mapcan', a different function.
      (let loop ((s sequence) (acc '()))
        (if (null? s)
            (apply nconc (reverse acc))
            (loop (cdr s) (cons (function s) acc)))))
  ))
