(define-library (schemacs external magit magit-subtree)
  ;; GNU Magit's `lisp/magit-subtree.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  (export magit-subtree magit-subtree-import magit-subtree-export
          magit-subtree:--prefix magit-subtree-read-prefix
          magit-subtree:--message magit-subtree:--annotate
          magit-subtree:--branch magit-subtree:--onto
          magit-subtree-prefix magit-subtree-arguments magit-git-subtree
          magit-subtree-add magit-subtree-add-commit magit-subtree-merge
          magit-subtree-pull magit-subtree-push magit-subtree-split)

  (import
    (scheme base)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs core seq) seq-find seq-remove)
    (only (schemacs command) define-command)
    (only (schemacs subr) string-prefix-p user-error)
    (only (schemacs data) stringp)
    (only (schemacs files) read-directory-name file-relative-name)
    (only (schemacs minibuffer) *insert-default-directory*)
    (only (schemacs fns) concat)
    (only (schemacs fileio) file-name-absolute-p)
    (only (schemacs editfns) format)
    (only (schemacs transient) transient-args transient-define-prefix
          transient-define-argument)
    (only (schemacs external magit magit-base) magit-read-string-ns)
    (only (schemacs external magit magit-git)
          magit-toplevel magit-read-remote-or-url magit-read-refspec)
    (only (schemacs external magit magit-process) magit-run-git-async)
    (only (schemacs external magit magit-transient)
          magit-transient-read-revision))

  (begin

    (transient-define-prefix magit-subtree ()
      "Import or export subtrees."
      :man-page "git-subtree"
      #("Subtree actions"
        ("i" "Import" magit-subtree-import)
        ("e" "Export" magit-subtree-export)))

    (transient-define-prefix magit-subtree-import ()
      "Import subtrees."
      :man-page "git-subtree"
      #("Arguments"
        (magit-subtree:--prefix)
        (magit-subtree:--message)
        ("-s" "Squash" "--squash"))
      #("Subtree import actions"
        #(("a" "Add"        magit-subtree-add)
          ("c" "Add commit" magit-subtree-add-commit))
        #(("m" "Merge"      magit-subtree-merge)
          ("f" "Pull"       magit-subtree-pull))))

    (transient-define-prefix magit-subtree-export ()
      "Export subtrees."
      :man-page "git-subtree"
      #("Arguments"
        (magit-subtree:--prefix)
        (magit-subtree:--annotate)
        (magit-subtree:--branch)
        (magit-subtree:--onto)
        ("-i" "Ignore joins" "--ignore-joins")
        ("-j" "Rejoin"       "--rejoin"))
      #("Subtree export actions"
        ("p" "Push"          magit-subtree-push)
        ("s" "Split"         magit-subtree-split)))

    ;; **Placement**: the reader sits above the argument that names it in
    ;; its `:reader' slot (the value is the procedure here).
    (define (magit-subtree-read-prefix prompt . rest)
      (let ((default (and (pair? rest) (car rest))))
        (parameterize ((*insert-default-directory* #f))
          (let* ((topdir (magit-toplevel))
                 (prefix (read-directory-name (concat prompt ": ") topdir default)))
            (if (file-name-absolute-p prefix)
                (if (string-prefix-p topdir prefix)
                    (file-relative-name prefix topdir)
                    (user-error "~a isn't inside the repository at ~a"
                                prefix topdir))
                prefix)))))

    (transient-define-argument magit-subtree:--prefix ()
      :description "Prefix"
      :class 'transient-option
      :shortarg "-P"
      :argument "--prefix="
      :reader magit-subtree-read-prefix)

    (transient-define-argument magit-subtree:--message ()
      :description "Message"
      :class 'transient-option
      :shortarg "-m"
      :argument "--message=")

    (transient-define-argument magit-subtree:--annotate ()
      :description "Annotate"
      :class 'transient-option
      :key "-a"
      :argument "--annotate=")

    (transient-define-argument magit-subtree:--branch ()
      :description "Branch"
      :class 'transient-option
      :shortarg "-b"
      :argument "--branch=")

    (transient-define-argument magit-subtree:--onto ()
      :description "Onto"
      :class 'transient-option
      :key "-o"
      :argument "--onto="
      :reader magit-transient-read-revision)

    (define (magit-subtree-prefix transient prompt)
      (if-let ((arg (seq-find (llama string-prefix-p "--prefix=" %)
                              (transient-args transient))))
          (substring arg 9)
          (magit-subtree-read-prefix prompt)))

    (define (magit-subtree-arguments transient)
      (seq-remove (llama string-prefix-p "--prefix=" %)
                  (transient-args transient)))

    (define (magit-git-subtree subcmd prefix . args)
      (magit-run-git-async "subtree" subcmd (concat "--prefix=" prefix) args))

    (define-command (magit-subtree-add prefix repository ref args)
      "Add REF from REPOSITORY as a new subtree at PREFIX."
      (interactive
       (cons (magit-subtree-prefix 'magit-subtree-import "Add subtree")
             (let ((remote (magit-read-remote-or-url "From repository")))
               (list remote
                     (magit-read-refspec "Ref" remote)
                     (magit-subtree-arguments 'magit-subtree-import)))))
      (magit-git-subtree "add" prefix args repository ref))

    (define-command (magit-subtree-add-commit prefix commit args)
      "Add COMMIT as a new subtree at PREFIX."
      (interactive
       (list (magit-subtree-prefix 'magit-subtree-import "Add subtree")
             (magit-read-string-ns "Commit")
             (magit-subtree-arguments 'magit-subtree-import)))
      (magit-git-subtree "add" prefix args commit))

    (define-command (magit-subtree-merge prefix commit args)
      "Merge COMMIT into the PREFIX subtree."
      (interactive
       (list (magit-subtree-prefix 'magit-subtree-import "Merge into subtree")
             (magit-read-string-ns "Commit")
             (magit-subtree-arguments 'magit-subtree-import)))
      (magit-git-subtree "merge" prefix args commit))

    (define-command (magit-subtree-pull prefix repository ref args)
      "Pull REF from REPOSITORY into the PREFIX subtree."
      (interactive
       (cons (magit-subtree-prefix 'magit-subtree-import "Pull into subtree")
             (let ((remote (magit-read-remote-or-url "From repository")))
               (list remote
                     (magit-read-refspec "Ref" remote)
                     (magit-subtree-arguments 'magit-subtree-import)))))
      (magit-git-subtree "pull" prefix args repository ref))

    (define-command (magit-subtree-push prefix repository ref args)
      "Extract the history of the subtree PREFIX and push it to REF on REPOSITORY."
      (interactive (list (magit-subtree-prefix 'magit-subtree-export "Push subtree")
                         (magit-read-remote-or-url "To repository")
                         (magit-read-string-ns "To reference")
                         (magit-subtree-arguments 'magit-subtree-export)))
      (magit-git-subtree "push" prefix args repository ref))

    (define-command (magit-subtree-split prefix commit args)
      "Extract the history of the subtree PREFIX."
      (interactive (list (magit-subtree-prefix 'magit-subtree-export "Split subtree")
                         (magit-read-string-ns "Commit")
                         (magit-subtree-arguments 'magit-subtree-export)))
      (magit-git-subtree "split" prefix args commit))))
