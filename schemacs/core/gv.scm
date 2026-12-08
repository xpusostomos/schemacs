(define-library (schemacs core gv)
  ;; GNU Emacs's `lisp/emacs-lisp/gv.el', so far as this tree needs it:
  ;; `incf' and `decf' (and the `cl-lib' spellings that alias them),
  ;; over the two kinds of place `cl-macs.scm''s `cl-letf' carries - a
  ;; variable and `(get SYMBOL PROPERTY)'.
  ;;
  ;; Emacs runs PLACE through `gv-letplace' (`gv.el:175'), the
  ;; generalized-variable machinery: a table of expanders, one per
  ;; place kind (`car', `aref', `gethash', `symbol-function', ...).
  ;; That table is the rest of the file and no ported Elisp here uses
  ;; any of its entries, so the places are the two the tree has - the
  ;; same subset boundary `cl-macs.scm''s `cl-letf' documents. A place
  ;; that is neither signals what it is.
  ;;
  ;; The return value is Emacs's: `incf' answers the incremented value
  ;; of PLACE, `decf' the decremented one.
  ;;
  ;; Not carried: `setf' and `gv-define-simple-setter'/
  ;; `gv-define-expander' (the expander table, above), `gv-letplace'
  ;; itself, `push'/`pop' over generalized places (`pop' exists in this
  ;; tree as the plain list operation), `rotatef'/`shiftf' and the
  ;; `cl-callf' family.

  (import (scheme base)
          (only (guile) datum->syntax gensym quasisyntax syntax syntax-case
                unsyntax unsyntax-splicing)
          (only (schemacs symbol-props) get put))

  (export incf decf)

  (begin

    (define (%gv-delta stx delta-form)
      ;; A generated name for the DELTA, bound once - Emacs's
      ;; `macroexp-let2 macroexp-copyable-p' in `incf'/`decf'
      ;; (`gv.el:319', `:334').
      ;;--------------------------------------------------------------
      (datum->syntax stx (gensym "delta")))

    (define-syntax incf
      ;; `(incf (get 'a 'p) 2)' - the generalized places the tree has.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ (get symbol property) delta)
           (let ((d (%gv-delta stx #'delta)))
             #`(let ((#,d delta))
                 (put symbol property
                      (+ (get symbol property) #,d))
                 (get symbol property))))
          ((_ (get symbol property))
           #'(incf (get symbol property) 1))
          ((_ place delta)
           (let ((d (%gv-delta stx #'delta)))
             #`(let ((#,d delta))
                 (set! place (+ place #,d))
                 place)))
          ((_ place)
           #'(incf place 1)))))

    (define-syntax decf
      ;; `(decf indent)' - pp.el's own use (`pp--format-definition').
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ (get symbol property) delta)
           (let ((d (%gv-delta stx #'delta)))
             #`(let ((#,d delta))
                 (put symbol property
                      (- (get symbol property) #,d))
                 (get symbol property))))
          ((_ (get symbol property))
           #'(decf (get symbol property) 1))
          ((_ place delta)
           (let ((d (%gv-delta stx #'delta)))
             #`(let ((#,d delta))
                 (set! place (- place #,d))
                 place)))
          ((_ place)
           #'(decf place 1)))))

    ))
