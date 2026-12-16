(define-library (schemacs core cl-extra)
  ;; GNU Emacs's `lisp/emacs-lisp/cl-extra.el' - the `cl-lib' extras.
  ;; This library carries the section `magit-section.el' needs,
  ;; `cl-coerce' (`cl-extra.el:46'); the rest of the file is not
  ;; carried because nothing here calls it: `cl-equalp', the
  ;; `cl--mapcar-many' machinery, the hash-table helpers
  ;; (`cl-maphash', `cl-hash-table-count'), `cl-floatp-safe',
  ;; `cl-remprop', `cl-getf', `cl-type-of' and the obsolete `cl-*'
  ;; aliases.
  ;;
  ;; `cl-coerce''s arms are Emacs's, in the C's order, over this tree's
  ;; types: `(cl-coerce "ab" 'list)' is a list of *character codes*
  ;; (`(97 98)'), as Emacs's string elements are, and
  ;; `(cl-coerce 'a 'character)' is the code 97. `vconcat' and
  ;; `concat' are `(schemacs fns)''s (`fns.c'), `bool-vector' is
  ;; `(schemacs data)''s (`alloc.c'), and `float' is
  ;; `(schemacs floatfns)''s (`floatfns.c').

  (import (scheme base)
          (only (guile) array?)
          (only (schemacs fns) concat vconcat %length copy-sequence mapcar mapc)
          (only (schemacs data) aref bool-vector bool-vector-p)
          (only (schemacs floatfns) float)
          (only (schemacs core cl-macs) cl-typep))

  (export cl-coerce cl--mapcar-many cl-subseq cl-mapc)

  (begin

    (define (cl--mapcar-many func seqs . rest)
      ;; GNU Emacs's `cl--mapcar-many' (`cl-extra.el:94'), the worker
      ;; `cl-mapcar' hands more than two sequences to.  ACC is
      ;; `accumulate' when the caller wants the values.
      ;;
      ;; The C mutates its two copies of SEQS with `setcar' and `pop';
      ;; the Scheme `pop' is a `set!', and a cons element's value is
      ;; taken out by advancing that copy's own cell.
      (let ((acc (if (pair? rest) (car rest) #f)))
        (if (pair? (cdr (cdr seqs)))
            (let* ((res '())
                   (n (apply min (mapcar %length seqs)))
                   (args (copy-sequence seqs))
                   (seqs (copy-sequence seqs)))
              (let loop ((i 0))
                (when (< i n)
                  (let inner ((p1 seqs) (p2 args))
                    (when (pair? p1)
                      (set-car! p2
                                (if (pair? (car p1))
                                    (let ((v (car (car p1))))
                                      (set-car! p1 (cdr (car p1)))
                                      v)
                                    (aref (car p1) i)))
                      (inner (cdr p1) (cdr p2))))
                  (if acc
                      (set! res (cons (apply func args) res))
                      (apply func args))
                  (loop (+ i 1))))
              (and acc (reverse res)))
            (let ((res '())
                  (x (car seqs))
                  (y (car (cdr seqs))))
              (let ((n (min (%length x) (%length y))))
                (let loop ((i 0) (x x) (y y))
                  (when (< i n)
                    (let ((val (func
                                (if (pair? x)
                                    (let ((v (car x))) (set! x (cdr x)) v)
                                    (aref x i))
                                (if (pair? y)
                                    (let ((v (car y))) (set! y (cdr y)) v)
                                    (aref y i)))))
                      (when acc
                        (set! res (cons val res))))
                    (loop (+ i 1) x y))))
              (and acc (reverse res))))))

    (define (cl-mapc func seq . rest)
      ;; GNU Emacs's `cl-mapc' (`cl-extra.el:161'): "Like `cl-mapcar',
      ;; but does not accumulate values returned by the function."
      (define (%nlistp x) (and x (not (null? x)) (not (pair? x))))
      (if (pair? rest)
          (if (or (pair? (cdr rest))
                  (%nlistp seq)
                  (%nlistp (car rest)))
              (begin (cl--mapcar-many func (cons seq rest)) seq)
              (let ((x seq) (y (car rest)))
                (let loop ((x x) (y y))
                  (when (and (pair? x) (pair? y))
                    (func (car x) (car y))
                    (loop (cdr x) (cdr y))))
                seq))
          (mapc func seq)))

    (define (cl-coerce x type)
      ;; GNU Emacs's `cl-coerce' (`cl-extra.el:46'): "Coerce OBJECT to
      ;; type TYPE. TYPE is a Common Lisp type specifier."
      ;;
      ;; `listp'/`vectorp'/`stringp'/`arrayp' are taken as their
      ;; predicates here; `(append x nil)' (any sequence to a list) is
      ;; `vconcat' followed by `vector->list', which gives the same
      ;; elements - a string's are its character codes.
      (cond ((eq? type 'list)
             (cond ((null? x) x)
                   ((pair? x) x)
                   (else (vector->list (vconcat x)))))
            ((eq? type 'vector)
             (if (vector? x) x (vconcat x)))
            ((eq? type 'bool-vector)
             (if (bool-vector-p x) x (apply bool-vector (cl-coerce x 'list))))
            ((eq? type 'string)
             (if (string? x) x (concat x)))
            ((eq? type 'array)
             (if (array? x) x (vconcat x)))
            ((and (eq? type 'character)
                  (string? x)
                  (= (string-length x) 1))
             (aref x 0))
            ((and (eq? type 'character) (symbol? x))
             (cl-coerce (symbol->string x) type))
            ((eq? type 'float)
             (float x))
            ((cl-typep x type) x)
            (else (error "Can't coerce ~a to type ~a" x type))))
    (define (cl-subseq sequence start . end-arg)
      ;; GNU Emacs's `cl-subseq' (`cl-extra.el'): "Return the subsequence
      ;; of SEQUENCE from START to END."
      (let* ((end (if (pair? end-arg) (car end-arg) #f))
             (n (cond ((string? sequence) (string-length sequence))
                      ((vector? sequence) (vector-length sequence))
                      (else (length sequence))))
             (end (or end n)))
        (cond ((string? sequence) (substring sequence start end))
              ((vector? sequence) (vector-copy sequence start end))
              (else
               (let loop ((rest sequence) (i 0) (acc '()))
                 (cond ((null? rest) (reverse acc))
                       ((< i start) (loop (cdr rest) (+ i 1) acc))
                       ((>= i end) (reverse acc))
                       (else (loop (cdr rest) (+ i 1)
                                   (cons (car rest) acc)))))))))
  ))
