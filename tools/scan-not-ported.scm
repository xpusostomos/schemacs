#!/usr/bin/env guile
!#
;;; scan-not-ported.scm - what the tree's "not ported" notes claim, and
;;; whether the claim can still be true.
;;;
;;; `plans/NOT-PORTED-AUDIT.md` found that the phrase has three meanings
;;; in this tree - stale (the thing was ported later), a genuine gap, and
;;; a deliberate omission about platform or policy - interleaved. This
;;; tool is the cheap re-run the plan asks for: for every line saying
;;; "not ported", take the backticked names and ask the tree whether a
;;; definition exists, then whether a library named after the Emacs file
;;; exists, and print one line per name:
;;;
;;;   stale    a top-level definition of the name is in the tree
;;;   library  a schemacs library named after the .el/.c/package is
;;;   genuine  neither: the name has no counterpart here
;;;
;;; It is a *report*, not a gate: a stale note is a comment to fix, not
;;; a failing test. `tools/run-suites.py` prints its summary after the
;;; suites run.
;;;
;;;     guile -s tools/scan-not-ported.scm            # the report
;;;     guile -s tools/scan-not-ported.scm --files    # file:line too
;;;
;;; Exit status is 0 always.

(import (scheme base) (scheme write) (scheme file) (scheme char)
        (only (guile) string-prefix? string-suffix? string-contains
              string-downcase string-index make-regexp regexp-exec)
        (only (ice-9 regex) match:substring match:end)
        (only (ice-9 ftw) scandir))

(define root
  (let ((d (dirname (dirname (car (command-line))))))
    (if (string=? d "") "." d)))

(define (file-name-of path)  ; last component
  (let loop ((i (- (string-length path) 1)))
    (if (< i 0) path
        (if (char=? (string-ref path i) #\/)
            (substring path (+ i 1) (string-length path))
            (loop (- i 1))))))

(define (walk dir)
  (let ((pt (opendir dir)))
    (if (not pt)
        '()
        (let loop ((acc '()))
          (let ((entry (readdir pt)))
            (cond ((eof-object? entry) (closedir pt) acc)
                  ((or (string=? entry ".") (string=? entry ".."))
                   (loop acc))
                  (else
                   (let ((path (string-append dir "/" entry)))
                     (if (eq? 'directory (stat:type (stat path)))
                         (loop (append (walk path) acc))
                         (if (string-suffix? ".scm" path)
                             (loop (cons path acc))
                             (loop acc)))))))))))

(define files (walk (string-append root "/schemacs")))

(define (read-lines path)
  (call-with-input-file path
    (lambda (port)
      (let loop ((acc '()))
        (let ((line (read-line port)))
          (if (eof-object? line) (reverse acc) (loop (cons line acc))))))))

;;--------------------------------------------------------------------
;; Every top-level definition name in the tree.
;;--------------------------------------------------------------------
(define define-rx
  (make-regexp
   "\\(define(-command|-custom|-syntax|-record-type)?[ \t\n]+(\\(?[^ \t\n()]+)"))

(define defined (make-hash-table))
(for-each
 (lambda (path)
   (for-each
    (lambda (line)
      (let ((m (and (string-contains line "(define")
                    (regexp-exec define-rx line))))
        (if m
            (let ((name (match:substring m 2)))
              (if name (hashq-set! defined (string->symbol name) #t))))))
    (read-lines path)))
 files)

;; Library file names (basename without extension), for `.el'/package
;; mentions.
(define libraries (make-hash-table))
(for-each
 (lambda (path)
   (let ((base (file-name-of path)))
     (hashq-set! libraries
                 (string->symbol (substring base 0 (- (string-length base) 4)))
                 #t)))
 files)

(define (defined? name)
  (or (hashq-ref defined (string->symbol name) #f)
      ;; A name written with a `?' or `!' or trailing punctuation is
      ;; often the Emacs spelling of something the port renamed; try the
      ;; star-stripped spelling too.
      (let ((bare (string->symbol (string-trim name #\` #\' #\, #\.))))
        (hashq-ref defined bare #f))))

(define (library-exists? token)
  (define (try name)
    (or (hashq-ref libraries (string->symbol name) #f) #f))
  (cond ((string-suffix? ".el" token)
         (try (substring token 0 (- (string-length token) 3))))
        ((string-suffix? ".scm" token)
         (try (substring token 0 (- (string-length token) 4))))
        ((string-contains token "/")
         ;; a module path, `schemacs/x.scm' or `lisp/x.el'
         (try (file-name-of token)))
        (else #f)))

(define (string-trim s . chars)
  (let* ((n (string-length s))
         (start (let loop ((i 0))
                  (if (and (< i n) (memv (string-ref s i) chars))
                      (loop (+ i 1)) i)))
         (end (let loop ((i n))
                (if (and (> i start) (memv (string-ref s (- i 1)) chars))
                    (loop (- i 1)) i))))
    (substring s start end)))

;;--------------------------------------------------------------------
;; The scan.
;;--------------------------------------------------------------------
(define token-rx (make-regexp "`([^`']+)`"))

(define counts (make-hash-table))
(define rows '())

(define (bump! k) (hashq-set! counts k (+ 1 (hashq-ref counts k 0))))

(for-each
 (lambda (path)
   (let ((n 0))
     (for-each
      (lambda (line)
        (set! n (+ n 1))
        (if (string-contains (string-downcase line) "not ported")
            (let loop ((start 0))
              (let ((m (regexp-exec token-rx line start)))
                (if m
                    (let ((token (string-trim (match:substring m 1)
                                              #\` #\' #\, #\. #\;)))
                      (if (and (> (string-length token) 1)
                               (not (string=? (string-downcase token)
                                              "not ported")))
                          (let ((class (cond ((defined? token) "stale")
                                             ((library-exists? token) "library")
                                             (else "genuine"))))
                            (bump! class)
                            (set! rows (cons (list path n class token) rows))))
                      (loop (match:end m 0)))
                    #f)))))
      (read-lines path))))
 files)

(define show-files? (and (pair? (command-line))
                         (member "--files" (cdr (command-line)))))

(for-each
 (lambda (row)
   (if show-files?
       (begin (display (list-ref row 0)) (display ":")
              (display (list-ref row 1)) (display "  "))
       #f)
   (display (list-ref row 2)) (display "  ")
   (display (list-ref row 3)) (newline))
 (reverse rows))

(display "scan-not-ported: ")
(display (hashq-ref counts "stale" 0)) (display " stale, ")
(display (hashq-ref counts "library" 0)) (display " library, ")
(display (hashq-ref counts "genuine" 0)) (display " genuine") (newline)
