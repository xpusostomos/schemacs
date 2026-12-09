(define-library (schemacs external magit magit-sparse-checkout)
  ;; GNU Magit's `lisp/magit-sparse-checkout.el' (Magit 4.7.2),
  ;; ported whole. Upstream: https://github.com/magit/magit
  ;;
  ;; **Named gap**: `magit-sparse-checkout-set` and `-add` read their
  ;; directory list with `magit-completing-read-multiple`, which
  ;; signals until `crm.el` and `completion-in-region` are ported.
  (export magit-sparse-checkout-enabled-p
          magit-sparse-checkout--auto-enable
          magit-sparse-checkout-directories magit-sparse-checkout
          magit-sparse-checkout-enable magit-sparse-checkout-set
          magit-sparse-checkout-add magit-sparse-checkout-reapply
          magit-sparse-checkout-disable
          magit-sparse-checkout-insert-header)

  (import
    (scheme base)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs core seq) seq-remove)
    (only (schemacs core pcase) pcase)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs command) define-command)
    (only (schemacs subr) user-error)
    (only (schemacs search) string-match string-match-p)
    (only (schemacs editfns) format insert propertize)
    (only (schemacs fileio) file-name-as-directory)
    (only (schemacs fns) mapcar concat)
    (only (schemacs transient) transient-args transient-define-prefix)
    (only (schemacs external magit magit-base) magit-completing-read-multiple)
    (only (schemacs external magit magit-git)
          magit-get-boolean magit-git-lines magit-revision-directories)
    (only (schemacs external magit magit-process) magit-run-git
          magit-run-git-async))

  (begin

    ;;----------------------------------------------------------------
    ;; Utilities - `:35-52'
    ;;----------------------------------------------------------------

    (define (magit-sparse-checkout-enabled-p)
      "Return non-nil if working tree is a sparse checkout."
      (magit-get-boolean "core.sparsecheckout"))

    (define (magit-sparse-checkout--auto-enable)
      (if (magit-sparse-checkout-enabled-p)
          (unless (magit-get-boolean "core.sparsecheckoutcone")
            (user-error
             "Magit's sparse checkout functionality requires cone mode"))
          ;; Note: Don't use `magit-sparse-checkout-enable' because it's
          ;; asynchronous.
          (magit-run-git "sparse-checkout" "init" "--cone")))

    (define (magit-sparse-checkout-directories)
      "Return directories that are recursively included in the sparse checkout."
      (and (magit-get-boolean "core.sparsecheckoutcone")
           (mapcar file-name-as-directory
                   (magit-git-lines "sparse-checkout" "list"))))

    ;;----------------------------------------------------------------
    ;; Commands - `:54-140'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-sparse-checkout ()
      "Create and manage sparse checkouts."
      :man-page "git-sparse-checkout"
      #("Arguments for enabling"
        :if-not magit-sparse-checkout-enabled-p
        ("-i" "Use sparse index" "--sparse-index"))
      #("Actions"
        #(:if-not magit-sparse-checkout-enabled-p
          ("e" "Enable sparse checkout" magit-sparse-checkout-enable))
        #(:if magit-sparse-checkout-enabled-p
          ("d" "Disable sparse checkout" magit-sparse-checkout-disable)
          ("r" "Reapply rules" magit-sparse-checkout-reapply))
        #(("s" "Set directories" magit-sparse-checkout-set)
          ("a" "Add directories" magit-sparse-checkout-add))))

    (define-command (magit-sparse-checkout-enable . args-arg)
      "Convert the working tree to a sparse checkout."
      (interactive (list (transient-args 'magit-sparse-checkout)))
      (let ((args (and (pair? args-arg) (car args-arg))))
        (magit-run-git-async "sparse-checkout" "init" "--cone" args)))

    (define-command (magit-sparse-checkout-set directories)
      "Restrict working tree to DIRECTORIES."
      (interactive
       (list (magit-completing-read-multiple
              "Include these directories: "
              ;; Note: Given that the appeal of sparse checkouts is
              ;; dealing with very large trees, listing all
              ;; subdirectories may need to be reconsidered.
              (magit-revision-directories "HEAD"))))
      (magit-sparse-checkout--auto-enable)
      (magit-run-git-async "sparse-checkout" "set" directories))

    (define-command (magit-sparse-checkout-add directories)
      "Add DIRECTORIES to the working tree."
      (interactive
       (list (magit-completing-read-multiple
              "Add these directories: "
              (seq-remove
               (let ((re (concat
                          "\\`"
                          (regexp-opt (magit-sparse-checkout-directories)))))
                 (llama string-match-p re %))
               (magit-revision-directories "HEAD")))))
      (magit-sparse-checkout--auto-enable)
      (magit-run-git-async "sparse-checkout" "add" directories))

    (define-command (magit-sparse-checkout-reapply)
      "Reapply the sparse checkout rules to the working tree."
      (interactive '())
      (magit-run-git-async "sparse-checkout" "reapply"))

    (define-command (magit-sparse-checkout-disable)
      "Convert sparse checkout to full checkout."
      (interactive '())
      (magit-run-git-async "sparse-checkout" "disable"))

    ;;----------------------------------------------------------------
    ;; Miscellaneous - `:142-160'
    ;;----------------------------------------------------------------

    (define (magit-sparse-checkout-insert-header)
      "Insert header line with sparse checkout information."
      (when (magit-sparse-checkout-enabled-p)
        (insert (propertize (format "%-10s" "Sparse! ")
                            'font-lock-face 'magit-section-heading))
        (insert
         (let ((dirs (magit-sparse-checkout-directories)))
           (pcase (length dirs)
             (0 "top-level directory")
             (1 (car dirs))
             (n (format "%d directories" n)))))
        (insert #\newline)))))
