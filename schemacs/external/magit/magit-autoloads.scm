(define-library (schemacs external magit magit-autoloads)
  ;; The part of Magit's `magit-autoloads.el' (the generated file, not a
  ;; lisp source) that has to be in effect **before Magit is loaded**: the
  ;; global key-binding option and the function that installs the keys.
  ;;
  ;; In Emacs the `;;;###autoload' cookie before `magit.el''s
  ;; `(progn (defun magit-maybe-define-global-key-bindings ...) ...)'
  ;; copies that whole form into `magit-autoloads.el', which the package
  ;; system loads at startup - so `C-x g' is bound without loading any of
  ;; Magit, and the command it names is autoloaded. This tree has no
  ;; autoload files; this library is that file, `schemacs/main.scm' loads
  ;; it before the editor starts, and the command table's autoload
  ;; entries (`%command-autoloads') stand in for the function autoloads.
  ;;
  ;; The option and the function are declared in `magit.el' in Emacs, so
  ;; `magit.scm' imports and re-exports them from here - the form lives
  ;; once, where the generated autoloads would have put it.
  ;;--------------------------------------------------------------
  (import
    (scheme base)
    (only (schemacs custom) define-custom)
    (only (schemacs core syntax-macros) dolist)
    (only (schemacs keymap) current-global-map lookup-key
          make-sparse-keymap define-key)
    (only (schemacs keyboard) where-is-internal)
    (only (schemacs subr) kbd add-hook)
    (only (schemacs startup) *after-init-hook*)
    (only (schemacs dispnew) after-init-time))

  (export *magit-define-global-key-bindings*
          magit-maybe-define-global-key-bindings)

  (begin
    (define-custom *magit-define-global-key-bindings* 'default
      "Which set of key bindings to add to the global keymap, if any."
      :type '(choice (const :tag "Add no binding" nil)
                     (const :tag "Use default bindings" default)
                     (const :tag "Use recommended bindings" recommended)))

    (define (magit-maybe-define-global-key-bindings . rest)
      "See variable `magit-define-global-key-bindings'."
      (let ((force (and (pair? rest) (car rest))))
        (when (*magit-define-global-key-bindings*)
          (let ((map (current-global-map)))
            (dolist (pair (if (eq? (*magit-define-global-key-bindings*)
                                   'recommended)
                             '(("C-x g"   . magit-status)
                               ("C-c g"   . magit-dispatch)
                               ("C-c f"   . magit-file-dispatch))
                             '(("C-x g"   . magit-status)
                               ("C-x M-g" . magit-dispatch)
                               ("C-c M-g" . magit-file-dispatch))))
              ;; This is autoloaded and thus used before any command
              ;; library is loaded, so the keys are bound to the command
              ;; *symbols*; the dispatcher resolves them through the
              ;; command table's autoload entries on the first press.
              (when (or force
                        (not (or (lookup-key map (kbd (car pair)))
                                 (where-is-internal (cdr pair)
                                                    (make-sparse-keymap) #t))))
                (define-key map (kbd (car pair)) (cdr pair))))))))

    ;; The C's tail: a binding now if the init file has already been read
    ;; (the library loaded from a session), else at `after-init-hook'.
    (if after-init-time
        (magit-maybe-define-global-key-bindings)
        (add-hook *after-init-hook* magit-maybe-define-global-key-bindings))))
