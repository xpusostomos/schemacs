(define-library (schemacs floatfns)
  ;; GNU Emacs's `src/floatfns.c' - the floating-point primitives.
  ;;
  ;; Most of the file's DEFUNs are Guile's own (`floor', `ceiling',
  ;; `truncate', `round', `abs', `sin', `cos', `sqrt', `expt', `exp',
  ;; `log', ...), integrated rather than re-ported: this tree's numbers
  ;; are Guile's exact integers/ratios and inexact reals, so those
  ;; functions are the same answer by construction. What is carried
  ;; here is the one DEFUN with no Guile counterpart, `float', because
  ;; Emacs spells the integer-to-float conversion that way and
  ;; `cl-coerce' (`schemacs/core/cl-extra.scm') calls it.
  ;;
  ;; Not carried, each because nothing here calls it and Guile has the
  ;; value: `logb', `fceiling'/`ffloor'/`fround'/`ftruncate' (C
  ;; rounding returning floats), `isnan'/`frexp'/`ldexp'/`copysign'/
  ;; `isnormal', and the `-`/`+`/`*`/`/' float-only arithmetic.

  (import (scheme base)
          (only (guile) exact->inexact))

  (export float)

  (begin

    (define (float arg)
      ;; GNU Emacs's `float' (`floatfns.c:296'): "Return the floating
      ;; point number equal to ARG." The C is `CHECK_NUMBER' and "if
      ;; ARG is a float, give 'em the same float back"; `exact->inexact'
      ;; is the same conversion for every number this tree has.
      (if (number? arg)
          (if (inexact? arg)
              arg
              (exact->inexact arg))
          (error "Wrong type argument: numberp, ~s" arg)))))
