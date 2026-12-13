;; One name, one binding - for `schemacs/external/**'.
;;
;; `test/loadup-test.scm`'s census walks the libraries the session's
;; environment is built from (`schemacs/editor/...` and its siblings).
;; The external packages - the Groovy modes, with-editor and all of
;; Magit - are deliberately not in that environment, so nothing checked
;; them, and `magit-region-highlight-hook` was `define-custom`'d twice
;; (magit-section and magit-mode, both with an empty standard) without
;; anything noticing. This suite is that check: every library under
;; `schemacs/external`, loaded and asked for its exports, with two
;; libraries answering a *different* binding under one name a failure.
;;
;; It is a suite of its own because loading Magit is seconds of work and
;; has no business in `loadup-test.scm`, which runs against the session's
;; namespace alone.
(import
 (scheme base)
 (scheme file)
 (only (guile) catch closedir eof-object? make-hash-table module-variable
       opendir readdir resolve-module variable-bound?)
 (only (srfi 64) test-assert test-equal test-begin test-end))

(define (scm-files dir)
  ;; Every `.scm' under DIR, recursively.
  (let ((pt (opendir dir)))
    (if (not pt)
        '()
        (let loop ((acc '()))
          (let ((entry (readdir pt)))
            (cond ((eof-object? entry) (closedir pt) (reverse acc))
                  ((or (string=? entry ".") (string=? entry ".."))
                   (loop acc))
                  (else
                   (let ((path (string-append dir "/" entry)))
                     (if (eq? 'directory (stat:type (stat path)))
                         (loop (append (scm-files path) acc))
                         (if (string-suffix? ".scm" path)
                             (loop (cons path acc))
                             (loop acc)))))))))))

(define (library-name-of file)
  ;; The `(a b c)' of the file's `(define-library (a b c) ...)'.
  (call-with-input-file file
    (lambda (port)
      (let loop ()
        (let ((form (read port)))
          (cond ((eof-object? form) #f)
                ((and (pair? form) (eq? (car form) 'define-library))
                 (cadr form))
                (else (loop))))))))

(define (exported-names file)
  ;; The names the file's library declares it exports, with a `rename''s
  ;; external name for a renamed one.
  (call-with-input-file file
    (lambda (port)
      (let loop ((form (read port)))
        (cond ((eof-object? form) '())
              ((and (pair? form) (eq? (car form) 'define-library))
               (let decl ((rest (cddr form)))
                 (cond ((null? rest) '())
                       ((and (pair? (car rest)) (eq? (car (car rest)) 'export))
                        (map (lambda (item)
                               (if (and (pair? item) (eq? (car item) 'rename))
                                   (cadr (cadr item))
                                   item))
                             (cdr (car rest))))
                       (else (decl (cdr rest))))))
              (else (loop (read port))))))))

(define (external-libraries)
  ;; The `(LIBRARY-NAME . FILE)' of every library under
  ;; `schemacs/external', relative to this suite's working directory
  ;; (the repository root, as `tools/run-suites.py` runs it).
  (let loop ((files (scm-files "schemacs/external")) (acc '()))
    (if (null? files)
        (reverse acc)
        (let ((name (library-name-of (car files))))
          (loop (cdr files) (if name (cons (cons name (car files)) acc) acc))))))

(define (duplicate-export entries)
  (let ((seen (make-hash-table)) (bad '()))
    (for-each
     (lambda (entry)
       (let ((m (resolve-module (car entry) #f #:ensure #f)))
         (when m
           (for-each
            (lambda (exported)
              (let ((v (catch #t
                         (lambda () (module-variable m exported))
                         (lambda args #f))))
                (when (and v (variable-bound? v))
                  (let ((prev (hashq-ref seen exported)))
                    (if (not prev)
                        (hashq-set! seen exported v)
                        (if (not (eq? prev v))
                            (set! bad (cons (cons exported (car entry)) bad))))))))
            (exported-names (cdr entry))))))
     entries)
    bad))

(test-begin "schemacs_external_clash_census")

(define external (external-libraries))

(test-assert "there are external libraries to walk"
  (pair? external))

;; The bundled omarchy themes are plain scripts loaded by the theme
;; machinery, not libraries, so they carry no exports and are skipped by
;; the walk - but the libraries themselves have to be found, and Magit
;; alone is forty-odd of them. A walk that found none would report "no
;; clashes" for ever.
(test-assert "the walk finds the external libraries"
  (>= (length external) 40))

(test-equal "no external library exports a name as two different bindings"
  '()
  (duplicate-export external))

(test-end "schemacs_external_clash_census")
