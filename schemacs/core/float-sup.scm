(define-library (schemacs core float-sup)
  ;; GNU Emacs's `lisp/emacs-lisp/float-sup.el': the floating-point
  ;; constants and the degree/radian conversions.
  ;;
  ;; **Departure**: Emacs defines `degrees-to-radians' and
  ;; `radians-to-degrees' twice - a `defconst' holding the conversion
  ;; factor and a `defmacro' of the same name whose expansion multiplies
  ;; by it.  Emacs is a Lisp-2, so the variable and macro can share a
  ;; name; Scheme is a Lisp-1 and cannot.  Here the names are procedures
  ;; that perform the multiplication, so a ported call reads exactly as
  ;; the Elisp source does; the factors themselves are private.
  ;; `internal-make-var-non-special' (an interpreter/special-variable
  ;; detail) is not carried.

  (import
    (scheme base)
    (scheme inexact)
    (only (schemacs core byte-run) make-obsolete-variable))

  (export float-pi pi float-e degrees-to-radians radians-to-degrees)

  (begin

    (define float-pi
      ;; GNU Emacs's `float-pi' (`float-sup.el:29').
      ;;--------------------------------------------------------------
      (* 4 (atan 1)))

    (define pi
      ;; GNU Emacs's `pi': obsolete since 23.3, kept for old code.
      ;;--------------------------------------------------------------
      float-pi)

    (make-obsolete-variable 'pi 'float-pi "23.3")

    (define float-e
      ;; GNU Emacs's `float-e' (`float-sup.el:36').
      ;;--------------------------------------------------------------
      (exp 1))

    (define %degrees-to-radians (/ float-pi 180.0))
    (define %radians-to-degrees (/ 180.0 float-pi))

    (define (degrees-to-radians x)
      ;; GNU Emacs's `degrees-to-radians' macro: `(* degrees-to-radians X)'.
      ;;--------------------------------------------------------------
      (* %degrees-to-radians x))

    (define (radians-to-degrees x)
      ;; GNU Emacs's `radians-to-degrees' macro.
      ;;--------------------------------------------------------------
      (* %radians-to-degrees x))

    ))
