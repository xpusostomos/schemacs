(define-library (schemacs eshell em-xtra)
  ;; GNU Emacs's `lisp/eshell/em-xtra.el' in file order.
  ;;
  ;; Named departures:
  ;;   * `calc-eval' is not ported: `eshell/expr' calls the seam
  ;;     `*calc-eval-function*', which signals until a caller installs
  ;;     it (a named gap, like the other unported-package seams).
  ;;   * `find-name-dired' and `find-grep-dired' (`find-dired.el') are
  ;;     not ported either: `eshell/ff' and `eshell/gf' forward to the
  ;;     seams `*find-name-dired-function*' and
  ;;     `*find-grep-dired-function*', which signal until installed.
  ;;     Emacs's `defalias' is a pair of forwarding procedures here.
  ;;   * The alias functions are registered in esh-util's alias
  ;;     registry with module symbol `eshell-xtra', which is this
  ;;     tree's stand-in for the function obarray modle lookup.
  ;;   * Every `cl-*' call passes `equal?' as a procedure, not the
  ;;     symbol `equal' (there is no function obarray here).

  (import
    (scheme base)
    (only (schemacs custom) defgroup)
    (only (schemacs core cl-seq)
          cl-substitute cl-count cl-mismatch cl-union cl-intersection
          cl-set-difference cl-set-exclusive-or)
    (only (schemacs eshell esh-util)
          eshell-flatten-and-stringify
          eshell-register-alias-function!))

  (export *calc-eval-function* *find-name-dired-function*
          *find-grep-dired-function*
          eshell/expr eshell/substitute eshell/count eshell/mismatch
          eshell/union eshell/intersection eshell/set-difference
          eshell/set-exclusive-or eshell/ff eshell/gf)

  (begin

    (defgroup eshell-xtra ()
      "This module defines some extra alias functions which are entirely
optional.  They can be viewed as samples for how to write Eshell alias
functions, or as aliases which make some of Emacs's behavior more
naturally accessible within Emacs."
      :tag "Extra alias functions"
      :group 'eshell-module)

    ;; The unported-package seams (named gaps in the file header).
    (define *calc-eval-function*
      (make-parameter
       (lambda (expr)
         (error "calc-eval is not ported (em-xtra: eshell/expr)"))))

    (define *find-name-dired-function*
      (make-parameter
       (lambda (_dir _pattern)
         (error "find-name-dired is not ported (em-xtra: eshell/ff)"))))

    (define *find-grep-dired-function*
      (make-parameter
       (lambda (_dir _regexp)
         (error "find-grep-dired is not ported (em-xtra: eshell/gf)"))))

    (define (eshell/expr . args)
      "Implementation of expr, using the calc package."
      ((*calc-eval-function*) (eshell-flatten-and-stringify args)))

    (define (eshell/substitute new old seq . args)
      "Easy front-end to `cl-substitute', for comparing lists of strings."
      (apply cl-substitute new old seq ':test equal? args))

    (define (eshell/count item seq . args)
      "Easy front-end to `cl-count', for comparing lists of strings."
      (apply cl-count item seq ':test equal? args))

    (define (eshell/mismatch seq1 seq2 . args)
      "Easy front-end to `cl-mismatch', for comparing lists of strings."
      (apply cl-mismatch seq1 seq2 ':test equal? args))

    (define (eshell/union list1 list2 . args)
      "Easy front-end to `cl-union', for comparing lists of strings."
      (apply cl-union list1 list2 ':test equal? args))

    (define (eshell/intersection list1 list2 . args)
      "Easy front-end to `cl-intersection', for comparing lists of strings."
      (apply cl-intersection list1 list2 ':test equal? args))

    (define (eshell/set-difference list1 list2 . args)
      "Easy front-end to `cl-set-difference', for comparing lists of strings."
      (apply cl-set-difference list1 list2 ':test equal? args))

    (define (eshell/set-exclusive-or list1 list2 . args)
      "Easy front-end to `cl-set-exclusive-or', for comparing lists of strings."
      (apply cl-set-exclusive-or list1 list2 ':test equal? args))

    (define (eshell/ff dir pattern)
      "Run find-name-dired through its seam."
      ((*find-name-dired-function*) dir pattern))

    (define (eshell/gf dir regexp)
      "Run find-grep-dired through its seam."
      ((*find-grep-dired-function*) dir regexp))

    (eshell-register-alias-function! "expr" eshell/expr 'eshell-xtra)
    (eshell-register-alias-function! "substitute" eshell/substitute
                                     'eshell-xtra)
    (eshell-register-alias-function! "count" eshell/count 'eshell-xtra)
    (eshell-register-alias-function! "mismatch" eshell/mismatch 'eshell-xtra)
    (eshell-register-alias-function! "union" eshell/union 'eshell-xtra)
    (eshell-register-alias-function! "intersection" eshell/intersection
                                     'eshell-xtra)
    (eshell-register-alias-function! "set-difference" eshell/set-difference
                                     'eshell-xtra)
    (eshell-register-alias-function! "set-exclusive-or"
                                     eshell/set-exclusive-or 'eshell-xtra)
    (eshell-register-alias-function! "ff" eshell/ff 'eshell-xtra)
    (eshell-register-alias-function! "gf" eshell/gf 'eshell-xtra)))
