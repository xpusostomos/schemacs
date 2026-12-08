(define-library (schemacs core cl-print)
  ;; GNU Emacs's `lisp/emacs-lisp/cl-print.el' - the generic printer.
  ;; `magit-section.el' calls `cl-prin1-to-string' and defines a
  ;; `cl-print-object' method for its section class, so the generic and
  ;; the entry points are what a port needs.
  ;;
  ;; The default method prints through `(schemacs print)''s `prin1' -
  ;; print.c's printer, which is Emacs's `%S' spelling for the types
  ;; this tree has. A class with its own method (magit's sections)
  ;; prints through that method instead, as `cl-defmethod' registered
  ;; it on this generic.
  ;;
  ;; Not carried: `cl-print-to-string-with-limit' and the print-length/
  ;; print-level truncation it applies (`cl-prin1''s arguments are the
  ;; tree's `prin1''s), the hashes (`cl-print--number-table' and the
  ;; `#N=' circular notation), `cl-print-compiled', the char-table,
  ;; hash-table, record and byte-code methods (Goops and Guile's own
  ;; types print through the default method), `cl-print--currently-
  ;; printing', and `cl-print-object-contents'.

  (import (scheme base)
          (only (guile) get-output-string open-output-string)
          (only (oop goops) <pair>)
          (only (schemacs core eieio) cl-defgeneric cl-defmethod)
          (only (schemacs print) princ prin1))

  (export cl-print-object cl-prin1 cl-prin1-to-string)

  (begin

    (cl-defgeneric cl-print-object (object stream))

    (cl-defmethod cl-print-object (object stream)
      ;; "Print OBJECT to STREAM." The default: Emacs's `prin1'.
      (prin1 object stream))

    (cl-defmethod cl-print-object ((object pair) stream)
      ;; cl-print.el's cons method: `'X' for a quoted form, `(a b)' and
      ;; `(a . b)' otherwise, with every element printed through this
      ;; generic - which is what lets a class's own method show up
      ;; inside a list.
      (if (and (eq? (car object) 'quote)
               (pair? (cdr object))
               (null? (cddr object)))
          (begin
            (princ "'" stream)
            (cl-print-object (cadr object) stream))
          (begin
            (princ "(" stream)
            (cl-print-object (car object) stream)
            (let loop ((rest (cdr object)))
              (cond ((null? rest) #f)
                    ((pair? rest)
                     (princ " " stream)
                     (cl-print-object (car rest) stream)
                     (loop (cdr rest)))
                    (else
                     (princ " . " stream)
                     (cl-print-object rest stream))))
            (princ ")" stream))))

    (define (cl-prin1 object . stream-arg)
      ;; "Print OBJECT to the optional output stream STREAM." Answers
      ;; OBJECT, as `prin1' does.
      (cl-print-object object (and (pair? stream-arg) (car stream-arg)))
      object)

    (define (cl-prin1-to-string object)
      ;; "Return a string comprising OBJECT's printed representation."
      (let ((port (open-output-string)))
        (cl-print-object object port)
        (get-output-string port)))))
