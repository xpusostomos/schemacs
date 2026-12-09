(define-library (schemacs core let-alist)
  ;; GNU Emacs's `lisp/emacs-lisp/let-alist.el' (Emacs 31/32), ported
  ;; whole: the three helpers and the macro.
  ;;
  ;; **The macro is `syntax-case`, because it must bind identifiers that
  ;; occur in the caller's body.** The dotted symbols are collected from
  ;; the body as *syntax objects*, so each generated `let' binds the
  ;; very identifier the body mentions (hygiene: a name rebuilt with
  ;; `datum->syntax' from the macro's own context would not capture it).
  ;; The access expressions are built as data and given the defining
  ;; library's context (`datum->syntax` with `assq`), so `assq`, `cdr`
  ;; and `elt` resolve here even when the caller has not imported them.
  ;;
  ;; The data helpers below are Emacs's functions, ported as procedures,
  ;; and are what the macro uses after the syntax walk.
  (export let-alist let-alist--deep-dot-search let-alist--access-sexp
          let-alist--list-to-sexp let-alist--remove-dot)

  (import
    (scheme base)
    (scheme read)
    (only (guile) datum->syntax gensym identifier?
          syntax->datum syntax-case syntax quasisyntax
          unsyntax unsyntax-splicing vector? string=? substring)
    (only (schemacs fns) elt)
    (only (schemacs subr) string-prefix-p split-string)
    (only (schemacs search) string-match))

  (begin

    ;;----------------------------------------------------------------
    ;; Helpers - `let-alist.el:59-116'.
    ;;----------------------------------------------------------------

    (define (let-alist--deep-dot-search data)
      "Return alist of symbols inside DATA that start with a `.'."
      (cond
        ((symbol? data)
         (let ((name (symbol->string data)))
           ;; A `when` in value position is the unspecified value when
           ;; it does not fire, and `map`'s caller appends the results.
           (if (string-prefix-p "." name)
               ;; Return the cons cell inside a list, so it can be
               ;; appended with other results.
               (list (cons data (string->symbol (substring name 1))))
               '())))
        ((vector? data)
         (apply append (map let-alist--deep-dot-search (vector->list data))))
        ((not (pair? data)) '())
        ((eq? (car data) 'let-alist)
         ;; For nested `let-alist` forms, ignore symbols appearing in
         ;; the inner body (Bug#24641).
         (let-alist--deep-dot-search (cadr data)))
        (else (append (let-alist--deep-dot-search (car data))
                      (let-alist--deep-dot-search (cdr data))))))

    (define (let-alist--access-sexp symbol variable)
      "Return a sexp used to access SYMBOL inside VARIABLE."
      (let* ((clean (let-alist--remove-dot symbol))
             (name (symbol->string clean)))
        (if (string-prefix-p "." name)
            clean
            (let-alist--list-to-sexp
             (map (lambda (s) (read (open-input-string s)))
                  (reverse (split-string name "\\.")))
             variable))))

    (define (let-alist--list-to-sexp list var)
      "Turn symbols LIST into recursive calls to `cdr' `assq' on VAR."
      (let ((sym (car list))
            (rest (if (pair? (cdr list))
                      (let-alist--list-to-sexp (cdr list) var)
                      var)))
        (cond
          ((number? sym) `(elt ,rest ,sym))
          (else `(cdr (assq ',sym ,rest))))))

    (define (let-alist--remove-dot symbol)
      "Return SYMBOL, sans an initial dot."
      (let ((name (symbol->string symbol)))
        (if (string-prefix-p "." name)
            (string->symbol (substring name 1))
            symbol)))

    ;;----------------------------------------------------------------
    ;; The syntax walk the macro uses - `let-alist.el`'s
    ;; `let-alist--deep-dot-search`, over syntax instead of data.
    ;;----------------------------------------------------------------

    ;; Guile does not export `syntax->list` from `(guile)`; the same
    ;; helper `easy-mmode.scm` carries.
    (define (%let-alist-syntax->list stx)
      (let loop ((s stx) (out '()))
        (syntax-case s ()
          (() (reverse out))
          ((a . d) (loop #'d (cons #'a out)))
          (_ (reverse out)))))

    (define (%let-alist-scan x)
      (cond
        ((identifier? x)
         (let ((n (symbol->string (syntax->datum x))))
           (if (and (> (string-length n) 0)
                    (char=? (string-ref n 0) #\.))
               (list x)
               '())))
        ((pair? (syntax->datum x))
         (syntax-case x ()
           ((h . t)
            (if (and (identifier? #'h)
                     (eq? (syntax->datum #'h) 'let-alist))
                (let ((items (%let-alist-syntax->list #'t)))
                  (if (pair? items)
                      (%let-alist-scan (car items))
                      '()))
                (append (%let-alist-scan #'h)
                        (%let-alist-scan #'t))))))
        ((vector? (syntax->datum x))
         (syntax-case x ()
           (#(e ...)
            (apply append
                   (map %let-alist-scan
                        (%let-alist-syntax->list #'(e ...)))))))
        (else '())))

    (define (%let-alist-scan-list lst)
      (apply append (map %let-alist-scan lst)))

    ;; (NAME . ID) for each dotted symbol in the body, first occurrence
    ;; only - Emacs's `delete-dups` over the search.
    (define (%let-alist-unique ids)
      (let loop ((ids ids) (seen '()) (acc '()))
        (if (null? ids)
            (reverse acc)
            (let ((name (symbol->string (syntax->datum (car ids)))))
              (if (member name seen)
                  (loop (cdr ids) seen acc)
                  (loop (cdr ids) (cons name seen) (cons (car ids) acc)))))))

    ;; Emacs's `assq`/`cdr`/`elt` answer nil where Guile's raise: an
    ;; alist with no such key is the ordinary case here (`.title' on an
    ;; alist without one), so three nil-safe spellings stand in, and
    ;; they are what the expansion's access expressions name.
    (define (%let-alist-assq key alist)
      ;; Guile's `assq` raises on `#f`, where Emacs answers nil; the
      ;; alist itself is never `#f` from this expansion's own walk, but
      ;; a caller's `%let-alist-assq` may pass one (an access path on a
      ;; missing key).
      (and (pair? alist) (assq key alist)))
    (define (%let-alist-cdr x)
      (and (pair? x) (cdr x)))
    (define (%let-alist-elt seq n)
      (and (pair? seq) (elt seq n)))

    ;; The access expression for the identifier ID, as a nested list
    ;; of syntax objects: `let`, `cdr`, `assq`, `quote` and `elt` carry
    ;; this library's context (so a caller need not import `elt`), while
    ;; the alist variable is the generated identifier built with the
    ;; same donor, so it is the one the expansion's `let` binds.
    (define (%let-alist-access donor id tmp name)
      (if (string-prefix-p ".." name)
          ;; `..foo` is the outer variable `.foo', bound by a
          ;; surrounding form - `let-alist.el`'s escape.
          (datum->syntax id (string->symbol (substring name 1)))
          (let* ((parts (map (lambda (part)
                               (let ((n (string->number part)))
                                 (if n n (string->symbol part))))
                             (reverse (split-string
                                       (substring name 1) "\\."))))
                 (key (lambda (sym) (list (datum->syntax donor 'quote)
                                    (datum->syntax donor sym)))))
            (let loop ((parts parts))
              (let ((p (car parts))
                    (rest (if (pair? (cdr parts))
                              (loop (cdr parts))
                              tmp)))
                (if (number? p)
                    (list (datum->syntax donor '%let-alist-elt) rest p)
                    (list (datum->syntax donor '%let-alist-cdr)
                          (list (datum->syntax donor '%let-alist-assq)
                                (key p)
                                rest))))))))

    ;;----------------------------------------------------------------
    ;; The actual macro - `let-alist.el:120-172'.
    ;;
    ;; The expansion is built as a list of syntax objects (cond-let's
    ;; model): a plain quasisyntax cannot carry a dynamically built
    ;; access expression - unsyntax in expression position inserts the
    ;; syntax object itself rather than the code it names.
    ;;----------------------------------------------------------------

    (define-syntax let-alist
      (lambda (stx)
        (syntax-case stx ()
          ((_ alist body ...)
           (let* ((body-list (%let-alist-syntax->list #'(body ...)))
                  (ids (%let-alist-unique (%let-alist-scan-list body-list)))
                  (donor #'assq)
                  (sym (gensym "alist"))
                  (tmp (datum->syntax donor sym))
                  (bindings
                   (map (lambda (id)
                          (list id (%let-alist-access
                                    donor id tmp
                                    (symbol->string (syntax->datum id)))))
                        ids))
                  (let-id (datum->syntax donor 'let)))
             (list let-id
                   (list (list tmp #'alist))
                   (append (list let-id bindings) body-list)))))))
    )
)
