(define-library (schemacs external magit magit-bookmark)
  ;; GNU Magit's `lisp/magit-bookmark.el' (Magit 4.7.2), ported whole.
  ;;
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **What a reader has to know before comparing it to the C.**
  ;;
  ;;   * The `magit-bookmark-variables' properties list Emacs variable
  ;;     symbols; here a `defvar-local` is a buffer slot keyed by that
  ;;     same symbol, so the values are read and written with
  ;;     `buffer-local-value`/`set-buffer-local-value!` on the symbol.
  ;;   * `magit-buffer-refname` is a `defvaralias` of
  ;;     `magit-buffer-revision` and has no binding of its own; the name
  ;;     methods read `(magit-buffer-revision)`, and the property lists
  ;;     keep the alias symbol the C names (the slot accessors resolve
  ;;     it).
  ;;   * `magit-bookmark-get-buffer-create` computes the
  ;;     `MODE-setup-buffer` name with `format` and `intern` in Emacs.
  ;;     There is no obarray here, so each mode library registers its
  ;;     setup-buffer procedure (`register-magit-setup-buffer!`) and
  ;;     this file looks it up.
  ;;   * A `defcustom` keeps its bare Emacs name and is a parameter,
  ;;     read by calling it.
  ;;   * `(##bookmark-prop-get bookmark %)` is llama's `##`; Guile
  ;;     cannot read it, so it is a `lambda`.
  (import
    (scheme base)
    (only (guile) parameterize hashq-ref)
    (only (schemacs external cond-let cond-let) cond-let)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let) (cond-let--and> cond-let--and>))
    (only (schemacs core eieio) cl-defmethod oref)
    (only (schemacs core pcase) pcase)
    (only (schemacs core syntax-macros) dolist)
    (only (schemacs core subr-x) string-join)
    (only (schemacs subr) user-error delq string-replace)
    (only (schemacs fns) concat %substring identity)
    (only (schemacs editfns) format)
    (only (schemacs buffer) current-buffer set-buffer with-current-buffer
          buffer-local-value major-mode call-with-buffer-local)
    (only (schemacs bookmark) bookmark-get-filename bookmark-prop-get
          bookmark-prop-set)
    (only (schemacs symbol-props) put get)
    (only (schemacs external magit magit-section)
          magit-root-section magit-section-hide magit-section-show
          magit-bookmark-get-filename magit-bookmark--store-buffer-values
          magit-bookmark--get-child-value magit-bookmark-get-buffer-create
          magit-bookmark-name)
    (only (schemacs external magit magit-mode)
          magit-display-buffer-function *magit-display-buffer-noselect*
          *magit-setup-buffer-functions*
          magit-buffer-revision magit-buffer-revision-oid)
    (only (schemacs external magit magit-git)
          magit-toplevel magit-rev-abbrev magit-rev-format)
    (only (schemacs external magit magit-diff)
          magit-diff-type magit-buffer-diff-range magit-buffer-diff-range-oids
          magit-buffer-diff-typearg magit-buffer-diff-args
          magit-buffer-diff-files)
    (only (schemacs external magit magit-log)
          magit-buffer-log-revisions magit-buffer-log-args
          magit-buffer-log-files magit-buffer-cherry-upstream)
    (only (schemacs external magit magit-refs)
          magit-buffer-refs-upstream magit-buffer-refs-args)
    (only (schemacs external magit magit-stash) magit-stash-mode)
    (only (schemacs external magit magit-reflog) magit-reflog-mode)
    (only (schemacs external magit magit-status) magit-status-mode))
  (export magit-bookmark-get-filename magit-bookmark--store-buffer-values
          magit-bookmark-get-buffer-create magit-bookmark-name
          magit-bookmark--get-child-value)
  (begin

    ;;----------------------------------------------------------------
    ;; Common
    ;;----------------------------------------------------------------

    (cl-defmethod magit-bookmark-get-filename
        (&context (major-mode magit-mode))
      (magit-toplevel))

    (cl-defmethod magit-bookmark--store-buffer-values
        (bookmark &context (major-mode magit-mode))
      (dolist (var (or (get (major-mode) 'magit-bookmark-variables) '()))
        (bookmark-prop-set bookmark var
                           (buffer-local-value (current-buffer) var #f))))

    (cl-defmethod magit-bookmark-get-buffer-create
        (bookmark (mode (derived-mode magit-mode)))
      (call-with-buffer-local
       'default-directory (bookmark-get-filename bookmark)
       (lambda ()
         (parameterize ((magit-display-buffer-function identity)
                        (*magit-display-buffer-noselect* #t))
           ;; Emacs applies the `MODE-setup-buffer` named by string;
           ;; the mode libraries register those procedures here.
           (let ((setup (hashq-ref *magit-setup-buffer-functions* mode)))
             (unless setup
               (error "No setup-buffer function registered for mode ~a" mode))
             (apply setup
                    (map (lambda (var) (bookmark-prop-get bookmark var))
                         (or (get mode 'magit-bookmark-variables) '()))))))))

    ;;----------------------------------------------------------------
    ;; Diff
    ;;----------------------------------------------------------------

    (put 'magit-diff-mode 'magit-bookmark-variables
         '(magit-buffer-diff-range-oids
           magit-buffer-diff-typearg
           magit-buffer-diff-args
           magit-buffer-diff-files))

    (cl-defmethod magit-bookmark-name
        (&context (major-mode magit-diff-mode))
      (format "magit-diff(%s%s)"
              (pcase (magit-diff-type)
                ('staged "staged")
                ('unstaged "unstaged")
                ('committed (magit-buffer-diff-range))
                ('undefined
                 (delq #f
                       (list (magit-buffer-diff-typearg)
                             (magit-buffer-diff-range-oids)))))
              ;; Emacs's nil is two objects here, and a slot may hold
              ;; either: the tests are `pair?' throughout.
              (if (pair? (magit-buffer-diff-files))
                  (concat " -- " (string-join (magit-buffer-diff-files) " "))
                  "")))

    ;; Revision
    (put 'magit-revision-mode 'magit-bookmark-variables
         '(magit-buffer-revision-oid
           magit-buffer-diff-args
           magit-buffer-diff-files))

    (cl-defmethod magit-bookmark-name
        (&context (major-mode magit-revision-mode))
      (format "magit-revision(%s %s)"
              (magit-rev-abbrev (magit-buffer-revision))
              (if (magit-buffer-diff-files)
                  (string-join (magit-buffer-diff-files) " ")
                  (magit-rev-format "%s" (magit-buffer-revision)))))

    ;; Stash
    (put 'magit-stash-mode 'magit-bookmark-variables
         '(magit-buffer-revision-oid
           magit-buffer-diff-args
           magit-buffer-diff-files))

    (cl-defmethod magit-bookmark-name
        (&context (major-mode magit-stash-mode))
      (format "magit-stash(%s %s)"
              (magit-rev-abbrev (magit-buffer-revision))
              (if (pair? (magit-buffer-diff-files))
                  (string-join (magit-buffer-diff-files) " ")
                  (magit-rev-format "%s" (magit-buffer-revision)))))

    (cl-defmethod magit-bookmark--get-child-value
        (section &context (major-mode magit-stash-mode))
      (string-replace (magit-buffer-revision)
                      (magit-buffer-revision-oid)
                      (oref section value)))

    ;;----------------------------------------------------------------
    ;; Log
    ;;----------------------------------------------------------------

    (put 'magit-log-mode 'magit-bookmark-variables
         '(magit-buffer-log-revisions
           magit-buffer-log-args
           magit-buffer-log-files))

    (cl-defmethod magit-bookmark-name
        (&context (major-mode magit-log-mode))
      (format "magit-log(%s%s)"
              (string-join (magit-buffer-log-revisions) " ")
              (if (pair? (magit-buffer-log-files))
                  (concat " -- " (string-join (magit-buffer-log-files) " "))
                  "")))

    ;; Cherry
    (put 'magit-cherry-mode 'magit-bookmark-variables
         '(magit-buffer-refname
           magit-buffer-cherry-upstream))

    (cl-defmethod magit-bookmark-name
        (&context (major-mode magit-cherry-mode))
      ;; `magit-buffer-refname` is the alias of `magit-buffer-revision`.
      (format "magit-cherry(%s > %s)"
              (magit-buffer-revision)
              (magit-buffer-cherry-upstream)))

    ;; Reflog
    (put 'magit-reflog-mode 'magit-bookmark-variables
         '(magit-buffer-refname))

    (cl-defmethod magit-bookmark-name
        (&context (major-mode magit-reflog-mode))
      (format "magit-reflog(%s)" (magit-buffer-revision)))

    ;;----------------------------------------------------------------
    ;; Misc
    ;;----------------------------------------------------------------

    (put 'magit-status-mode 'magit-bookmark-variables '())

    (put 'magit-refs-mode 'magit-bookmark-variables
         '(magit-buffer-refs-upstream
           magit-buffer-refs-args))

    (put 'magit-stashes-mode 'magit-bookmark-variables '())

    (cl-defmethod magit-bookmark-name
        (&context (major-mode magit-stashes-mode))
      ;; "magit-states" is Magit's own spelling.
      (format "magit-states(%s)" (magit-buffer-revision)))

  ))
