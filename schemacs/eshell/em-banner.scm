(define-library (schemacs eshell em-banner)
  ;; GNU Emacs's `lisp/eshell/em-banner.el' in file order.
  ;;
  ;; Named departures:
  ;;   * `eshell-banner-message` is a starred `define-custom` parameter
  ;;     read by calling; `eshell-banner-load-hook` keeps its unstarred
  ;;     hook name.
  ;;   * `eshell-non-interactive-p` is `*eshell-non-interactive-p*` and
  ;;     `eshell-mode` the accessor `eshell-mode-variable`, per esh-mode.

  (import
    (scheme base)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs eshell esh-cmd) eshell--eval)
    (only (schemacs eshell esh-mode)
          eshell-mode-variable *eshell-non-interactive-p*
          eshell-interactive-print))

  (export *eshell-banner-message* eshell-banner-load-hook
          eshell-banner-initialize)

  (begin

    (defgroup eshell-banner ()
      "This sample module displays a welcome banner at login.
It exists so that others wishing to create their own Eshell extension
modules may have a simple template to begin with."
      :tag "Login banner"
      :group 'eshell-module)

    (define-custom *eshell-banner-message* "Welcome to the Emacs shell\n\n"
      "The banner message to be displayed when Eshell is loaded.
This can be any sexp, and should end with at least two newlines."
      :type 'sexp
      :risky #t
      :group 'eshell-banner)

    (define-custom eshell-banner-load-hook '()
      "A list of functions to run when `eshell-banner' is loaded."
      :version "24.1"
      :type 'hook
      :group 'eshell-banner)

    (define (eshell-banner-initialize)  ;Called from `eshell-mode' via intern-soft!
      "Output a welcome banner on initialization."
      (unless (*eshell-non-interactive-p*)
        (cl-assert (eshell-mode-variable))
        (cl-assert (not (or (not (*eshell-banner-message*))
                            (null? (*eshell-banner-message*)))))
        (let ((msg (eshell--eval (*eshell-banner-message*))))
          (cl-assert (not (or (not msg) (null? msg))))
          (eshell-interactive-print msg))))))
