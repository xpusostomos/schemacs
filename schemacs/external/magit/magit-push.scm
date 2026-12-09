(define-library (schemacs external magit magit-push)
  ;; GNU Magit's `lisp/magit-push.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Gap**: `magit-push-refspecs' reads several refspecs with
  ;; `magit-completing-read-multiple', i.e. `crm.el', which is not
  ;; ported (it needs `completion-in-region'); the suffix signals by
  ;; name, the same gap magit-base carries.
  (export *magit-push-options* magit-push magit-push-arguments
          magit-push:--push-option magit-git-push
          magit-push-current-to-pushremote magit-push--pushbranch-description
          magit-push-current-to-upstream magit-push--upstream-description
          magit-push-current magit-push-other *magit-push-refspecs-history*
          magit-push-refspecs magit-push-matching magit-push-tags
          magit-push-tag magit-push-notes-ref magit-push-implicitly
          magit-push-implicitly--desc magit-push-to-remote
          magit-push-to-remote--desc)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs custom) define-custom)
    (only (schemacs core syntax-macros) push dolist)
    (only (schemacs core pcase) pcase pcase-let)
    (only (schemacs core seq) seq-union)
    (only (schemacs fns) concat mapcar %length %substring length= string-search)
    (only (schemacs subr) string-prefix-p user-error run-hooks)
    (only (schemacs editfns) format message propertize)
    (only (schemacs search) string-match)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs minibuffer) read-from-minibuffer)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs transient)
          transient-define-prefix transient-define-suffix
          transient-define-infix transient-args)
    (only (schemacs external magit magit-base)
          magit-completing-read magit-completing-read-multiple magit-confirm)
    (only (schemacs external magit magit-section) magit--propertize-face)
    (only (schemacs external magit magit-git)
          magit-get magit-list-remotes magit-list-remote-branch-names
          magit-remote-branch-at-point magit-primary-remote magit-main-branch
          magit-split-branch-name magit-get-tracked magit-get-push-branch
          magit-get-push-remote magit-get-upstream-branch
          magit--unnamed-upstream-p magit--valid-upstream-p
          magit-get-current-branch magit-read-remote-branch
          magit-read-remote magit-read-tag magit-read-local-branch-or-commit
          magit-local-branch-p magit-rev-ancestor-p
          magit-list-local-branch-names magit-revision-history
          magit-git-version>=)
    (only (schemacs external magit magit-notes) magit-notes-read-ref)
    (only (schemacs external magit magit-remote)
          magit--push-remote-variable magit--select-push-remote)
    (only (schemacs external magit magit-branch) magit-branch-configure)
    (only (schemacs external magit magit-process)
          *magit-credential-hook* magit-run-git-async))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:32-36'.
    ;;----------------------------------------------------------------

    (define-custom *magit-push-options* '("skip-ci" "ci.skip")
      "Choices offered when setting \"--push-options\" in the push menu."
      :package-version '(magit . "4.7.0")
      :group 'magit-commands
      :type '(repeat string))

    ;;----------------------------------------------------------------
    ;; Menu - `:40-68'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-push ()
      "Push to another repository."
      :man-page "git-push"
      #("Arguments"
        ("-f" "Force with lease" (#f "--force-with-lease"))
        ("-F" "Force"            ("-f" "--force"))
        ("-h" "Disable hooks"    "--no-verify")
        ("-n" "Dry run"          ("-n" "--dry-run"))
        ("-u" "Set upstream"     "--set-upstream" :level 5)
        ("-T" "Include all tags" "--tags")
        ("-t" "Include related annotated tags" "--follow-tags")
        ("-o" magit-push:--push-option :level 5))
      #(:if magit-get-current-branch
        :description
        (lambda ()
          (format (propertize "Push %s to" 'face 'transient-heading)
                  (propertize (magit-get-current-branch)
                              'face 'magit-branch-local)))
        ("p" magit-push-current-to-pushremote)
        ("u" magit-push-current-to-upstream)
        ("e" "elsewhere" magit-push-current))
      #("Push"
        #(("o" "another branch"    magit-push-other)
          ("r" "explicit refspecs" magit-push-refspecs)
          ("m" "matching branches" magit-push-matching))
        #(("T" "a tag"             magit-push-tag)
          ("t" "all tags"          magit-push-tags)
          (6 "n" "a note ref"      magit-push-notes-ref)))
      #("Configure"
        ("C" "Set variables..."  magit-branch-configure)))

    (define (magit-push-arguments)
      (transient-args 'magit-push))

    (transient-define-infix magit-push:--push-option ()
      :description "Set push-options"
      :class 'transient-option
      :shortarg "-o"
      :argument "--push-option="
      :multi-value 'repeat
      :choices (lambda () (*magit-push-options*)))

    ;;----------------------------------------------------------------
    ;; Commands - `:72-405'.
    ;;----------------------------------------------------------------

    (define (magit-git-push branch target args)
      (run-hooks *magit-credential-hook*)
      ;; If the remote branch already exists, then we do not have to
      ;; qualify the target, which we prefer to avoid doing because
      ;; using the default namespace is wrong in obscure cases.
      (let ((namespace (if (magit-get-tracked target) "" "refs/heads/"))
            (split (magit-split-branch-name target)))
        (let ((remote (car split))
              (target (cdr split)))
          (magit-run-git-async "push" "-v" args remote
                               (format "%s:%s%s" branch namespace target)))))

    ;; The four descriptions sit above the suffixes that name them: a
    ;; `:description` slot value is the procedure and must exist when the
    ;; macro's expansion runs (the `:reader` rule).
    (define (magit-push--pushbranch-description)
      (let* ((branch (magit-get-current-branch))
             (target (magit-get-push-branch branch #t))
             (remote (magit-get-push-remote branch))
             (v (magit--push-remote-variable branch #t)))
        (cond
          (target)
          ((member remote (magit-list-remotes))
           (format "%s, creating it"
                   (magit--propertize-face (concat remote "/" branch)
                                           'magit-branch-remote)))
          (remote
           (format "%s, replacing invalid" v))
          ((format "%s, setting that" v)))))

    (transient-define-suffix magit-push-current-to-pushremote (args)
      "Push the current branch to its push-remote.

When the push-remote is not configured, then read the push-remote
from the user, set it, and then push to it.  With a prefix
argument the push-remote can be changed before pushed to it."
      :if magit-get-current-branch
      :description magit-push--pushbranch-description
      (interactive (list (magit-push-arguments)))
      (let* ((sel (magit--select-push-remote "push there"))
             (branch (car sel))
             (remote (cadr sel))
             (changed (car (cddr sel))))
        (when changed
          (magit-confirm 'set-and-push
            (list "Really use \"%s\" as push-remote and push \"%s\" there"
                  remote branch)))
        (run-hooks *magit-credential-hook*)
        (magit-run-git-async "push" "-v" args remote
                             (format "refs/heads/%s:refs/heads/%s"
                                     branch branch)))) ; see #3847 and #3872


    (define (magit-push--upstream-description)
      (and-let ((branch (magit-get-current-branch)))
        (or (magit-get-upstream-branch branch)
            (let ((remote (magit-get "branch" branch "remote"))
                  (merge  (magit-get "branch" branch "merge"))
                  (u (magit--propertize-face "@{upstream}" 'bold)))
              (cond
                ((magit--unnamed-upstream-p remote merge)
                 (format "%s as %s"
                         (magit--propertize-face remote 'bold)
                         (magit--propertize-face merge 'magit-branch-remote)))
                ((magit--valid-upstream-p remote merge)
                 (format "%s creating %s"
                         (magit--propertize-face remote 'magit-branch-remote)
                         (magit--propertize-face merge 'magit-branch-remote)))
                ((or remote merge)
                 (concat u ", creating it and replacing invalid"))
                ((concat u ", creating it")))))))

    (transient-define-suffix magit-push-current-to-upstream (args)
      "Push the current branch to its upstream branch.

With a prefix argument or when the upstream is either not
configured or unusable, then let the user first configure
the upstream."
      :if magit-get-current-branch
      :description magit-push--upstream-description
      (interactive (list (magit-push-arguments)))
      (let* ((branch (or (magit-get-current-branch)
                         (user-error "No branch is checked out")))
             (remote (magit-get "branch" branch "remote"))
             (merge  (magit-get "branch" branch "merge")))
        (when (or (current-prefix-arg)
                  (not (or (magit-get-upstream-branch branch)
                           (magit--unnamed-upstream-p remote merge)
                           (magit--valid-upstream-p remote merge))))
          (let ((upstream (magit-completing-read
                           (format "Set upstream of %s and push there" branch)
                           (seq-union (mapcar (lambda (%)
                                                (concat % "/" branch))
                                              (magit-list-remotes))
                                      (magit-list-remote-branch-names))
                           #f 'any #f magit-revision-history
                           (or (magit-remote-branch-at-point)
                               (and-let ((primary (magit-primary-remote)))
                                 (magit-main-branch primary))))))
            (let ((tracked (magit-get-tracked upstream)))
              (if tracked
                  (begin (set! remote (car tracked))
                         (set! merge (cdr tracked)))
                  (let ((split (magit-split-branch-name upstream)))
                    (set! remote (car split))
                    (set! merge (cdr split)))))
            (unless (string-prefix-p "refs/" merge)
              ;; User selected a non-existent remote-tracking branch.
              ;; It is very likely, but not certain, that this is the
              ;; correct thing to do.  It is even more likely that it
              ;; is what the user wants to happen.
              (set! merge (concat "refs/heads/" merge)))
            (magit-confirm 'set-and-push
              (list "Really use \"%s\" as upstream and push \"%s\" there"
                    upstream branch)))
          (push "--set-upstream" args))
        (run-hooks *magit-credential-hook*)
        (magit-run-git-async "push" "-v" args remote (concat branch ":" merge))))


    (define-command (magit-push-current target args)
      "Push the current branch to a branch read in the minibuffer."
      (interactive
       (let ((current (magit-get-current-branch)))
         (if current
             (list (magit-read-remote-branch (format "Push %s to" current)
                                             #f #f current 'confirm)
                   (magit-push-arguments))
             (user-error "No branch is checked out"))))
      (magit-git-push (magit-get-current-branch) target args))

    (define-command (magit-push-other source target args)
      "Push an arbitrary branch or commit somewhere.
Both the source and the target are read in the minibuffer."
      (interactive
       (let ((source (magit-read-local-branch-or-commit "Push")))
         (list source
               (magit-read-remote-branch
                (format "Push %s to" source) #f
                (cond ((magit-local-branch-p source)
                       (or (magit-get-push-branch source)
                           (magit-get-upstream-branch source)))
                      ((magit-rev-ancestor-p source "HEAD")
                       (or (magit-get-push-branch)
                           (magit-get-upstream-branch))))
                source 'confirm)
               (magit-push-arguments))))
      (magit-git-push source target args))

    (define *magit-push-refspecs-history* '())

    (define-command (magit-push-refspecs remote refspecs args)
      "Push one or multiple REFSPECS to a REMOTE.
Both the REMOTE and the REFSPECS are read in the minibuffer.  To
use multiple REFSPECS, separate them with commas.  Completion is
only available for the part before the colon, or when no colon
is used."
      (interactive
       (list (magit-read-remote "Push to remote")
             (magit-completing-read-multiple
              "Push refspec,s: "
              (cons "HEAD" (magit-list-local-branch-names))
              #f 'any #f '*magit-push-refspecs-history*)
             (magit-push-arguments)))
      (run-hooks *magit-credential-hook*)
      (magit-run-git-async "push" "-v" args remote refspecs))

    (define-command (magit-push-matching remote . rest)
      "Push all matching branches to another repository.
If multiple remotes exist, then read one from the user.
If just one exists, use that without requiring confirmation."
      (interactive (list (magit-read-remote "Push matching branches to" #f t)
                         (magit-push-arguments)))
      (let ((args (and (pair? rest) (car rest))))
        (run-hooks *magit-credential-hook*)
        (magit-run-git-async "push" "-v" args remote ":")))

    (define-command (magit-push-tags remote . rest)
      "Push all tags to another repository.
If only one remote exists, then push to that.  Otherwise prompt
for a remote, offering the remote configured for the current
branch as default."
      (interactive (list (magit-read-remote "Push tags to remote" #f t)
                         (magit-push-arguments)))
      (let ((args (and (pair? rest) (car rest))))
        (run-hooks *magit-credential-hook*)
        (magit-run-git-async "push" remote "--tags" args)))

    (define-command (magit-push-tag tag remote . rest)
      "Push a tag to another repository."
      (interactive
       (let ((tag (magit-read-tag "Push tag")))
         (list tag (magit-read-remote (format "Push %s to remote" tag) #f t)
               (magit-push-arguments))))
      (let ((args (and (pair? rest) (car rest))))
        (run-hooks *magit-credential-hook*)
        (magit-run-git-async "push" remote tag args)))

    (define-command (magit-push-notes-ref ref remote . rest)
      "Push a notes ref to another repository."
      (interactive
       (let ((note (magit-notes-read-ref "Push notes")))
         (list note
               (magit-read-remote (format "Push %s to remote" note) #f t)
               (magit-push-arguments))))
      (let ((args (and (pair? rest) (car rest))))
        (run-hooks *magit-credential-hook*)
        (magit-run-git-async "push" remote ref args)))

    (define (magit-push-implicitly--desc)
      ;; This implements the logic for git push as documented.
      (let* ((branch (magit-get-current-branch))
             (remote (or (magit-get-push-remote branch)
                         ;; Note: Avoid `magit-get-remote' because it
                         ;; filters out the local repo case (".").
                         (magit-get "branch" branch "remote")
                         (cond-let
                           #(#(remotes (magit-list-remotes)))
                           ((and (magit-git-version>= "2.27")
                                 (length= remotes 1))
                            (car remotes))
                           ((car (member "origin" remotes)))))))
        (if (null? remote)
            "nothing (no remote)"
            (let ((refspec (magit-get "remote" remote "push")))
              (if refspec
                  (format "to %s with refspecs %s"
                          (magit--propertize-face remote 'bold)
                          (magit--propertize-face refspec 'bold))
                  (pcase (or (magit-get "push.default") "simple")
                    ("nothing" "nothing (due to push.default)")
                    ((or "current" "simple")
                     (format "%s to %s"
                             (magit--propertize-face branch 'magit-branch-current)
                             (magit--propertize-face
                              (format "%s/%s" remote branch)
                              'magit-branch-remote)))
                    ((or "upstream" "tracking")
                     (let ((ref (magit-get "branch" branch "merge")))
                       (if ref
                           (format "%s to %s"
                                   (magit--propertize-face
                                    branch 'magit-branch-current)
                                   (cond
                                     ((string-prefix-p "refs/heads/" ref)
                                      (magit--propertize-face
                                       (format "%s/%s" remote
                                               (%substring ref (%length "refs/heads/")
                                                           (%length ref)))
                                       'magit-branch-remote))
                                     ((not (string-match "/" ref))
                                      (magit--propertize-face
                                       (format "%s/%s" remote ref)
                                       'magit-branch-remote))
                                     ((format "%s as %s"
                                              (magit--propertize-face remote 'bold)
                                              (magit--propertize-face ref 'bold)))))
                         "nothing (no upstream)")))
                    ("matching" (format "all matching to %s"
                                        (magit--propertize-face remote 'bold)))))))))

    (transient-define-suffix magit-push-implicitly (args)
      "Push somewhere without using an explicit refspec.

This command simply runs \"git push -v [ARGS]\".  ARGS are the
arguments specified in the popup buffer.  No explicit refspec
arguments are used.  Instead the behavior depends on at least
these Git variables: `push.default', `remote.pushDefault',
`branch.<branch>.pushRemote', `branch.<branch>.remote',
`branch.<branch>.merge', and `remote.<remote>.push'.

If you add this suffix to a transient prefix without explicitly
specifying the description, then an attempt is made to predict
what this command will do.  To add it use something like:

  (transient-insert-suffix \\='magit-push \"o\"
    \\='(\"i\" magit-push-implicitly))"
      :description magit-push-implicitly--desc
      (interactive (list (magit-push-arguments)))
      (run-hooks *magit-credential-hook*)
      (magit-run-git-async "push" "-v" args))



    (define (magit-push-to-remote--desc)
      (format "using %s" (magit--propertize-face "git push <remote>" 'bold)))

    (transient-define-suffix magit-push-to-remote (remote args)
      "Push to REMOTE without using an explicit refspec.
The REMOTE is read in the minibuffer.

This command simply runs \"git push -v [ARGS] REMOTE\".  ARGS
are the arguments specified in the popup buffer.  No refspec
arguments are used.  Instead the behavior depends on at least
these Git variables: `push.default', `remote.pushDefault',
`branch.<branch>.pushRemote', `branch.<branch>.remote',
`branch.<branch>.merge', and `remote.<remote>.push'.

You can add this command as a suffix using something like:

  (transient-insert-suffix \\='magit-push \"o\"
    \\='(\"x\" magit-push-to-remote))"
      :description magit-push-to-remote--desc
      (interactive (list (magit-read-remote "Push to remote")
                         (magit-push-arguments)))
      (run-hooks *magit-credential-hook*)
      (magit-run-git-async "push" "-v" args remote))

))
