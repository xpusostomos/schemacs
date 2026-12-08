(define-library (schemacs widget)
  ;; This library mirrors GNU Emacs's `lisp/widget.el': the two
  ;; functions that *define* a widget type. Everything else the Widget
  ;; library does is in `(schemacs wid-edit)', which mirrors
  ;; `lisp/wid-edit.el' - Emacs splits the file the same way, and its
  ;; own header says why: "This file only contains the code needed to
  ;; define new widget types. Everything else is autoloaded from
  ;; `wid-edit.el'."
  ;;
  ;; **A widget type is a symbol with a `widget-type' property.** The
  ;; property is `(CLASS . ARGS)': the type this one derives from and
  ;; the plist of defaults it adds. `widget-get' in `wid-edit' follows
  ;; the chain of `widget-type' properties, which is why defining a type
  ;; needs no more than a `put' - and why a saved widget instance is
  ;; `(TYPE . PLIST)'.
  ;;
  ;; `define-widget-keywords' is obsolete in Emacs (since 27.1) and its
  ;; expansion is nil; it is carried for source fidelity, as the tree
  ;; carries the other obsolete spellings.

  (import (scheme base)
          ;; `get' and `put' are `fns.c`'s symbol properties, in their
          ;; own leaf - the same import `(schemacs custom)' uses, so
          ;; that both can sit below the libraries that declare
          ;; variables.
          (only (schemacs symbol-props) get put)
          ;; `plist-member' is `fns.c`'s, in `intervals.scm` because
          ;; that is the library that reads plists in this tree.
          (only (schemacs intervals) plist-member))

  (export define-widget-keywords define-widget widget-plist-member)

  (begin

    (define (define-widget-keywords . keywords)
      ;; GNU Emacs's `define-widget-keywords', which is obsolete:
      ;; `(declare (obsolete nil "27.1"))' and expands to nil. A macro
      ;; there because its arguments are unevaluated; here there is
      ;; nothing to do with them either way, so a procedure is enough
      ;; and the call sites read exactly as Emacs's do.
      ;;--------------------------------------------------------------
      #f)

    (define (define-widget name class doc . args)
      ;; GNU Emacs's `define-widget': "Define a new widget type named
      ;; NAME from CLASS. ... The third argument DOC is a documentation
      ;; string for the widget."
      ;;
      ;; **The ARGS are evaluated here, as they are in Emacs** - this
      ;; is a function and not a macro there either - so a Scheme call
      ;; writes its keywords quoted: `(define-widget 'foo 'bar "doc"
      ;; ':key 'value ...)'. A keyword written bare would be an unbound
      ;; variable, which is this tree's spelling rule for every
      ;; evaluated plist (`define-minor-mode' reads its keywords as
      ;; data, but `define-widget' does not).
      ;;
      ;; DOC may be nil as well as a string, and Emacs's test is the
      ;; reason this is not a `string?' guard alone: this tree has two
      ;; nils, so both are accepted.
      ;;--------------------------------------------------------------
      (unless (or (not doc) (null? doc) (string? doc))
        (error "Widget documentation must be nil or a string"))
      (put name 'widget-type (cons class args))
      (put name 'widget-documentation doc)
      name)

    (define widget-plist-member plist-member)
    ;; ^ GNU Emacs's
    ;; `(define-obsolete-function-alias 'widget-plist-member
    ;; #'plist-member "26.1")' - the old name is the same procedure,
    ;; not a wrapper.

    ))
