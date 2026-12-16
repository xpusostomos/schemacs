(define-library (schemacs net tramp-compat)
  ;; GNU Emacs's `lisp/net/tramp-compat.el' in the file's order: the
  ;; compatibility layer the rest of TRAMP is written against.
  ;;
  ;; Named departures:
  ;;   * The `with-eval-after-load` warnings at the top (compiled
  ;;     version mismatch, obsolete docker/kubernetes/nspawn packages) and
  ;;     the `unload-feature` hooks are not carried: this tree has no
  ;;     `with-eval-after-load` or `unload-feature` (modules are Guile's
  ;;     and are not unloaded). `tramp-unload-hook` is still defined and
  ;;     registered so `(add-hook 'tramp-unload-hook ...)` resolves.
  ;;   * `tramp-compat-funcall` is a procedure, not a macro: a Scheme
  ;;     function is a procedure, not a symbol resolved through an
  ;;     obarray. It accepts a procedure or a symbol the tree's function
  ;;     resolver knows.
  ;;   * `tramp-compat-password-colon-equivalents` is the same parameter
  ;;     object as `*password-colon-equivalents*` (a parameter alias),
  ;;     because `defvaralias` has no Scheme counterpart.
  ;;   * `tramp-temp-name-prefix` is declared here with its tramp.el
  ;;     value ("tramp."), because tramp-compat's two temp functions
  ;;     need it before tramp.el loads; tramp.scm imports and re-exports
  ;;     it.
  ;;   * The compatibility macros for `connection-local-p'/
  ;;     `connection-local-value' forward to `(schemacs files-x)`'s
  ;;     macros, which this tree carries natively (Emacs 31's branch).
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (schemacs version) emacs-version)
    (only (schemacs xdg) xdg-cache-home)
    (only (schemacs fileio)
          file-directory-p file-writable-p expand-file-name
          file-name-as-directory make-temp-name)
    (only (schemacs files)
          make-directory make-temp-file file-name-extension
          *temporary-file-directory*)
    (only (schemacs data) functionp indirect-function)
    (only (schemacs subr) error-type-p)
    (only (schemacs auth-source) auth-info-password)
    (only (schemacs international mule-conf) *password-colon-equivalents*)
    (only (schemacs files-x) connection-local-p connection-local-value)
    (only (schemacs hook-table) register-hook!))

  (export tramp-compat-emacs-compiled-version
          tramp-compat-funcall
          tramp-compat-temporary-file-directory
          tramp-compat-make-temp-name
          tramp-compat-make-temp-file
          tramp-compat-error-type-p
          tramp-compat-auth-info-password
          tramp-compat-password-colon-equivalents
          tramp-compat-connection-local-p
          tramp-compat-connection-local-value
          tramp-temp-name-prefix
          tramp-unload-hook)

  (begin

    (define tramp-compat-emacs-compiled-version emacs-version)
    ;; ^ `tramp-compat.el:45': "The Emacs version used for compilation."
    ;; This tree is compiled/interpreted at the same 31.1 the binding
    ;; reports.

    (define (tramp-compat-funcall function . arguments)
      ;; GNU Emacs's `tramp-compat-funcall' (`tramp-compat.el:73'):
      ;; "Call FUNCTION with ARGUMENTS if it exists."
      ;;--------------------------------------------------------------
      (if (functionp function)
          (let ((proc (if (procedure? function)
                          function
                          (indirect-function function))))
            (if proc (apply proc arguments) #f))
          #f))

    ;; We must use a local directory. If it is remote, we could run into
    ;; an infloop. We try to follow the XDG specification, for security
    ;; reasons. (`tramp-compat.el:81'.)
    ;;
    ;; The fallback is `(eval (car (get 'temporary-file-directory
    ;; 'standard-value)) t)' in Emacs; this tree's `temporary-file-directory'
    ;; is the parameter `*temporary-file-directory*', whose value is that
    ;; standard value here.
    (define tramp-compat-temporary-file-directory
      (file-name-as-directory
       (let ((xdg (xdg-cache-home)))
         (if (and xdg (file-directory-p xdg) (file-writable-p xdg))
             (let ((d (expand-file-name "emacs" xdg)))
               (make-directory d #t)
               d)
             (*temporary-file-directory*)))))

    (define tramp-temp-name-prefix "tramp.")
    ;; ^ `tramp.el:913`'s `defconst`; declared here because
    ;; `tramp-compat-make-temp-name' reads it (the C's `defvar` at
    ;; `tramp-compat.el:43` would rely on the defconst coming later).

    (define (tramp-compat-make-temp-name)
      ;; GNU Emacs's `tramp-compat-make-temp-name' (`tramp-compat.el:91').
      ;;--------------------------------------------------------------
      (make-temp-name
       (expand-file-name
        tramp-temp-name-prefix tramp-compat-temporary-file-directory)))

    (define (tramp-compat-make-temp-file f . rest)
      ;; GNU Emacs's `tramp-compat-make-temp-file' (`tramp-compat.el:97'):
      ;; "Create a local temporary file (compat function). Add the
      ;; extension of F, if existing."
      ;;--------------------------------------------------------------
      (let ((dir-flag (if (pair? rest) (car rest) #f)))
        (make-temp-file
         (expand-file-name
          tramp-temp-name-prefix tramp-compat-temporary-file-directory)
         dir-flag (file-name-extension f #t))))

    (define (tramp-compat-error-type-p symbol)
      ;; GNU Emacs's `tramp-compat-error-type-p' (`tramp-compat.el:105'):
      ;; Emacs 31's `error-type-p', ported in `(schemacs subr)`. This
      ;; tree's conditions are records, so `error-type-p` answers nil for
      ;; the condition symbols it does not define, as Emacs's does for an
      ;; unknown symbol.
      ;;--------------------------------------------------------------
      (error-type-p symbol))

    (define tramp-compat-auth-info-password auth-info-password)
    ;; ^ `tramp-compat.el:112': Emacs >= 30 has `auth-info-password`.

    (define tramp-compat-password-colon-equivalents
      *password-colon-equivalents*)
    ;; ^ `tramp-compat.el:122`: Emacs 30.1 has `password-colon-equivalents`
    ;; (`(schemacs international mule-conf)`'s parameter); this is the
    ;; same parameter object, the tree's spelling of `defvaralias`.

    (define-syntax tramp-compat-connection-local-p
      ;; GNU Emacs's `tramp-compat-connection-local-p' (`tramp-compat.el:138'):
      ;; Emacs 30.1 has `connection-local-p`, which `(schemacs files-x)`
      ;; ports; this forwards to it.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ variable)
         (connection-local-p variable))
        ((_ variable application)
         (connection-local-p variable application))))

    (define-syntax tramp-compat-connection-local-value
      ;; GNU Emacs's `tramp-compat-connection-local-value'
      ;; (`tramp-compat.el:156'): Emacs 30.1 has `connection-local-value`.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ variable)
         (connection-local-value variable))
        ((_ variable application)
         (connection-local-value variable application))))

    (define tramp-unload-hook (make-parameter '()))
    ;; ^ Emacs's `tramp-unload-hook` is created on first `add-hook`; here
    ;; a hook registered by name so `(add-hook 'tramp-unload-hook ...)`
    ;; resolves through the hook table. It is never run: unloading is
    ;; Guile's module system.
    (register-hook! 'tramp-unload-hook
                    (lambda (symbol) (tramp-unload-hook))
                    (lambda (symbol value) (tramp-unload-hook value))
                    tramp-unload-hook)

    ))
