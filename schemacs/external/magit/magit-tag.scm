(define-library (schemacs external magit magit-tag)
  ;; GNU Magit's `lisp/magit-tag.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; `magit-read-gpg-signing-key' is `magit.scm''s (the face file), as
  ;; in Emacs, where the tag argument's `:reader' names it.
  (export magit-tag magit-tag-arguments magit-tag:--local-user
          magit-tag-create magit-tag-delete magit-tag-prune
          magit-tag-version-regexp-alist magit-release-tag-regexp
          magit-release-commit-regexp magit-tag-release
          magit--list-releases)

  (import
    (scheme base)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs core syntax-macros) prog2)
    (only (schemacs core cl-lib) cl-pushnew)
    (only (schemacs core cl-seq) cl-set-difference)
    (only (schemacs core seq) seq-keep seq-some)
    (only (schemacs subr) apply-partially)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs subr) version-to-list version-list-<)
    (only (schemacs fns) sort %length mapcar concat)
    (only (schemacs casefiddle) capitalize)
    (only (schemacs search) string-match string-match-p regexp-quote
          save-match-data replace-match match-beginning match-end)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs minibuffer) read-from-minibuffer)
    (only (schemacs fileio) file-name-nondirectory directory-file-name)
    (only (schemacs process) set-process-sentinel process-status)
    (only (schemacs editfns) format message)
    (only (schemacs transient) transient-args)
    (only (schemacs transient) transient-define-prefix
          transient-define-argument)
    (only (schemacs external magit magit-base) magit-confirm
          magit-completing-read)
    (only (schemacs external magit magit-git)
          magit-list-tags magit-read-tag magit-read-branch-or-commit
          magit-read-remote magit-remote-list-tags magit-rev-format
          magit-toplevel magit-git-lines)
    (only (schemacs external magit magit-process) magit-run-git
          magit-run-git-with-editor magit-run-git-async magit-call-git
          magit-this-process magit-process-sentinel)
    (only (schemacs external magit magit-section) magit-region-values)
    (only (schemacs external magit magit-refs) magit-refs-setup-buffer
          magit-show-refs-arguments)
    (only (schemacs external magit magit) %magit-read-gpg-signing-key))

  (begin

    ;;----------------------------------------------------------------
    ;; Commands - `:31-61'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-tag ()
      "Create or delete a tag."
      :man-page "git-tag"
      #("Arguments"
        ("-f" "Force"        ("-f" "--force"))
        ("-e" "Edit message" ("-e" "--edit"))
        ("-a" "Annotate"     ("-a" "--annotate"))
        ("-s" "Sign"         ("-s" "--sign"))
        (magit-tag:--local-user))
      #(#("Create"
          ("t"  "tag"     magit-tag-create)
          ("r"  "release" magit-tag-release))
        #("Do"
          ("k"  "delete"  magit-tag-delete)
          ("p"  "prune"   magit-tag-prune))))

    (define (magit-tag-arguments)
      (transient-args 'magit-tag))

    (transient-define-argument magit-tag:--local-user ()
      :description "Sign as"
      :class 'transient-option
      :shortarg "-u"
      :argument "--local-user="
      ;; `magit-read-gpg-signing-key' needs `epa.el', which is not
      ;; ported; `magit.scm' carries the seam, which signals by name.
      :reader %magit-read-gpg-signing-key
      :history-key 'magit:--gpg-sign)

    (define-command (magit-tag-create name commit . args-arg)
      "Create a new tag with the given NAME at COMMIT.
With a prefix argument annotate the tag.
\n(git tag [--annotate] NAME REV)"
      (interactive
       (list (magit-completing-read "Create tag" (magit-list-tags))
             (magit-read-branch-or-commit "Place tag on")
             (let ((args (magit-tag-arguments)))
               (when (current-prefix-arg)
                 (set! args (cl-pushnew "--annotate" args ':test equal?)))
               args)))
      (let ((args (and (pair? args-arg) (car args-arg))))
        (magit-run-git-with-editor "tag" args name commit)))

    (define-command (magit-tag-delete tags)
      "Delete one or more tags."
      (interactive
       (list (let ((tags (magit-region-values 'tag)))
               (if (if-let ((tags tags)) tags #f)
                   (magit-confirm #t #f "Delete %d tags" #f tags)
                   ;; `helm-comp-read-use-marked' is helm's; it stays
                   ;; unbound here, which the C's `let' allows.
                   (magit-read-tag "Delete tag")))))
      (magit-run-git "tag" "-d" tags))

    (define-command (magit-tag-prune tags remote-tags remote)
      "Offer to delete tags missing locally from REMOTE, and vice versa."
      (interactive
       (let* ((remote (magit-read-remote "Prune tags using remote"))
              (tags (magit-list-tags))
              (rtags (prog2 (message "Determining remote tags...")
                            (magit-remote-list-tags remote)
                          (message "Determining remote tags...done")))
              (ltags (cl-set-difference tags rtags ':test equal?))
              (rtags (cl-set-difference rtags tags ':test equal?)))
         (unless (or ltags rtags)
           (message "Same tags exist locally and remotely"))
         (unless (magit-confirm #t
                                "Delete %s locally"
                                "Delete %d tags locally"
                                'noabort ltags)
           (set! ltags #f))
         (unless (magit-confirm #t
                                "Delete %s from remote"
                                "Delete %d tags from remote"
                                'noabort rtags)
           (set! rtags #f))
         (list ltags rtags remote)))
      (when tags
        (magit-call-git "tag" "-d" tags))
      (when remote-tags
        (magit-run-git-async "push" remote
                             (mapcar (llama concat ":" %) remote-tags))))

    ;;----------------------------------------------------------------
    ;; Release tags - `:78-201'
    ;;----------------------------------------------------------------

    (define magit-tag-version-regexp-alist
      '(("^[-._+ ]?snapshot\\.?$" . -4)
        ("^[-._+]$" . -4)
        ("^[-._+ ]?\\(cvs\\|git\\|bzr\\|svn\\|hg\\|darcs\\)\\.?$" . -4)
        ("^[-._+ ]?unknown\\.?$" . -4)
        ("^[-._+ ]?alpha\\.?$" . -3)
        ("^[-._+ ]?beta\\.?$" . -2)
        ("^[-._+ ]?\\(pre\\|rc\\)\\.?$" . -1)))

    (define magit-release-tag-regexp
      "\\`\\(?1:\\(?:v\\(?:ersion\\)?\\|r\\(?:elease\\)?\\)[-_/]?\\)?\\(?2:[0-9]+\\(?:\\.[0-9]+\\)*\\(?:-[a-zA-Z0-9-]+\\(?:\\.[a-zA-Z0-9-]+\\)*\\)?\\)\\'")

    (define magit-release-commit-regexp
      "\\`Release version \\(.+\\)\\'")

    (define-command (magit-tag-release tag msg . args-arg)
      "Create a release tag for HEAD."
      (interactive
       (save-match-data
         (let* ((args (magit-tag-arguments))
                (prev (car (magit--list-releases)))
                (pver (and prev (car prev)))
                (ptag (and prev (cadr prev)))
                (pmsg (and prev (caddr prev)))
                (msg (magit-rev-format "%s"))
                (ver (and (string-match magit-release-commit-regexp msg)
                          (match-str 1 msg)))
                (tag (cond
                      ((not ptag)
                       ;; Force the user to review the message used for
                       ;; the initial release tag.
                       (set! args (cl-pushnew "--edit" args ':test equal?))
                       (read-from-minibuffer
                        "Create first release tag: "
                        (if (and ver (string-match-p "\\`[0-9]" ver))
                            (concat "v" ver)
                            ver)))
                      (ver
                       (concat (and (string-match magit-release-tag-regexp ptag)
                                    (match-str 1 ptag))
                               ver))
                      (else
                       (read-from-minibuffer
                        (format "Create release tag (previous was %s): "
                                ptag)
                        ptag))))
                (ver (and (string-match magit-release-tag-regexp tag)
                          (match-str 2 tag))))
           (list tag
                 (and (seq-some (apply-partially
                                 string-match-p
                                 "\\`--\\(annotate\\|local-user\\|sign\\)")
                                args)
                      (cond ((and pver (string-match (regexp-quote pver) pmsg))
                             (replace-match ver #t #t pmsg))
                            ((and ptag (string-match (regexp-quote ptag) pmsg))
                             (replace-match tag #t #t pmsg))
                            (else
                             (format "%s %s"
                                     (capitalize
                                      (file-name-nondirectory
                                       (directory-file-name (magit-toplevel))))
                                     ver))))
                 args))))
      (let ((args (and (pair? args-arg) (car args-arg))))
        (magit-run-git-with-editor "tag" args (and msg (list "-m" msg)) tag)
        (set-process-sentinel
         magit-this-process
         (lambda (process event)
           (when (memq (process-status process) '(exit signal))
             (magit-process-sentinel process event)
             (magit-refs-setup-buffer "HEAD" (magit-show-refs-arguments)))))))

    (define (magit--list-releases)
      "Return a list of releases, highest first.
Each element has the form (VERSION TAG MESSAGE)."
      (save-match-data
        (mapcar
         cdr
         (sort (seq-keep
                (lambda (line)
                  (and-let* ((_ (string-match " +" line))
                             (tag (substring line 0 (match-beginning 0)))
                             (msg (substring line (match-end 0)))
                             (_ (string-match magit-release-tag-regexp tag))
                             (ver (match-str 2 tag))
                             (version-regexp-alist magit-tag-version-regexp-alist))
                    (list (version-to-list ver) ver tag msg)))
                ;; Cannot rely on "--sort=-version:refname" because
                ;; that gets confused if the version prefix has changed.
                (magit-git-lines "tag" "-n"))
               ':lessp version-list-< ':reverse #t ':key car))))
))
