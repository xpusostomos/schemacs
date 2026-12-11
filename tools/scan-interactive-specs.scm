;; Report names used inside `(interactive ...)' forms that the library
;; does not import.
;;
;; A command's interactive specification is stored as *data* and
;; evaluated at keypress time in the command's defining module.  The
;; compiler never sees its references, so a missing import there is
;; invisible until a user presses the key - `magit-stage-files`' spec
;; called `nconc` without importing it and `s` on an unstaged change
;; died with "Unbound variable: nconc".
;;
;; This walks the source of the libraries named on the command line,
;; finds every `(interactive ...)' form, and reports a called name that
;; belongs to one of the tree's core libraries but is not bound in the
;; library's module.  Usage:
;;
;;   guile --no-auto-compile -L . -L "$SITE" \
;;     -s tools/scan-interactive-specs.scm schemacs/external/magit/*.scm
;;
;; Exit status is 1 when anything is reported, so it can gate a tree.
;;--------------------------------------------------------------
(import (scheme base) (scheme read) (scheme file) (scheme process-context)
        (only (guile) module-map module-variable resolve-module)
        (ice-9 pretty-print))

(define core-libs
  '((schemacs fns) (schemacs subr) (schemacs data) (schemacs editfns)
    (schemacs buffer) (schemacs simple) (schemacs search)
    (schemacs core seq) (schemacs core subr-x) (schemacs core cl-seq)
    (schemacs core cl-lib) (schemacs core syntax-macros)))

(define core-names (make-hash-table))
(for-each
 (lambda (lib)
   (let ((m (resolve-module lib)))
     (when m
       (module-map (lambda (sym var) (hashq-set! core-names sym #t)) m))))
 core-libs)

(define (walk form acc)
  ;; Collect the `(interactive ...)' forms anywhere in FORM.
  (cond ((pair? form)
         (when (and (symbol? (car form)) (eq? (car form) 'interactive))
           (set! acc (cons form acc)))
         (let loop ((f form))
           (cond ((pair? f) (set! acc (walk (car f) acc)) (loop (cdr f)))
                 ((null? f) #f)
                 (else (set! acc (walk f acc)))))
         acc)
        ((vector? form)
         (let loop ((i 0))
           (when (< i (vector-length form))
             (set! acc (walk (vector-ref form i) acc))
             (loop (+ i 1))))
         acc)
        (else acc)))

(define (form-symbols form)
  ;; The call heads in FORM (improper lists included).
  (let ((out '()))
    (define (w f)
      (cond ((pair? f)
             (when (symbol? (car f)) (set! out (cons (car f) out)))
             (let loop ((g f))
               (cond ((pair? g) (w (car g)) (loop (cdr g)))
                     ((null? g) #f)
                     (else (w g)))))
            ((vector? f) (vector-for-each w f))))
    (w form)
    out))

(define (read-forms file)
  (call-with-input-file file
    (lambda (p)
      (let loop ((acc '()))
        (let ((f (read p)))
          (if (eof-object? f) (reverse acc) (loop (cons f acc))))))))

(define (main files)
  (let ((bad 0))
    (for-each
     (lambda (file)
       (let* ((forms (read-forms file))
              (lib (and (pair? forms) (cadr (car forms))))
              (m (and (list? lib) (resolve-module lib))))
         (when m
           (for-each
            (lambda (top)
              (for-each
               (lambda (spec)
                 (for-each
                  (lambda (sym)
                    (when (and (hashq-ref core-names sym)
                               (not (module-variable m sym)))
                      (set! bad (+ bad 1))
                      (format (current-error-port)
                              "~a: ~a is not imported but is used in an interactive spec~%"
                              file sym)))
                  (form-symbols spec)))
               (walk top '())))
            forms))))
     files)
    (exit (if (zero? bad) 0 1))))

(main (cdr (command-line)))
