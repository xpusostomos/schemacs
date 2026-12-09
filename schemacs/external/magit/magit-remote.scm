(define-library (schemacs external magit magit-remote)
  ;; GNU Magit's `lisp/magit-remote.el' (Magit 4.7.2), ported whole: the
  ;; options, the `magit-remote' and `magit-remote-configure' prefixes,
  ;; the remote commands, the per-remote Git variable infixes, and the
  ;; two transfer utilities magit-fetch/pull/push use.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Seam**: `magit-git-fetch' is magit-fetch.el's; it is a parameter
  ;; whose default signals, installed by magit-fetch when that lands
  ;; (only `magit-remote-unshallow' calls it).
  ;;
  ;; **`(setf (magit-get KEY) VALUE)' is `(magit-set VALUE KEY)`**: the
  ;; C gets the place from a `gv-define-setter' (`magit-git.el:930')
  ;; whose body is `magit-set'.
  ;;
  ;; **Function-valued infix slots are procedures, not symbols**: the
  ;; macro's slot values are expressions here, and
  ;; `magit--git-variable's `transient-init-scope' calls its `scope'
  ;; slot directly, so `:scope magit--read-remote-scope' is the
  ;; procedure (Emacs stores `#'magit--read-remote-scope' and
  ;; `funcall's the symbol). The same holds for `:choices'.
  (export *magit-remote-add-set-remote.pushDefault*
          *magit-remote-direct-configure* *magit-prefer-push-default*
          magit-remote magit-read-url magit-remote-add magit-remote-rename
          magit-remote-remove magit-remote--cleanup-push-variables
          magit--refspec-re magit-remote-prune
          magit-remote-prune-refspecs magit-remote-set-head
          magit-remote-unset-head magit-update-default-branch
          magit-remote-unshallow *magit-git-fetch-function*
          magit-remote-configure magit--read-remote-scope
          magit-remote.<remote>.url magit-remote.<remote>.fetch
          magit-remote.<remote>.pushurl magit-remote.<remote>.push
          magit-remote.<remote>.tagopt magit-remote.<remote>.followremotehead
          magit--push-remote-variable magit--select-push-remote)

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
    (only (schemacs core pcase) pcase pcase-let pcase-dolist)
    (only (schemacs core seq) seq-some seq-filter)
    (only (schemacs core eieio) oref)
    (only (schemacs fns) concat mapcar mapcan mapconcat copy-sequence
          length= length> string-search)
    (only (schemacs subr) string-prefix-p user-error)
    (only (schemacs editfns) format message propertize)
    (only (schemacs search) string-match string-match-p replace-match regexp-quote)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs files) expand-file-name y-or-n-p)
    (only (schemacs minibuffer) read-from-minibuffer)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs transient)
          transient-define-prefix transient-define-suffix
          transient-define-infix transient-setup transient-scope
          transient-current-command transient-args)
    (only (schemacs external magit magit-transient)
          magit--git-variable <magit--git-variable>
          magit--git-variable:choices <magit--git-variable:choices>
          magit--git-variable:urls <magit--git-variable:urls>)
    (only (schemacs external magit magit-base)
          magit-read-string-ns magit-read-char-case magit-confirm)
    (only (schemacs external magit magit-section) magit--propertize-face)
    (only (schemacs external magit magit-git)
          magit-get magit-get-all magit-set magit-set-all
          magit-get-current-branch magit-get-current-remote magit-list-remotes
          magit-list-remote-branches magit-remote-list-refs
          magit-read-remote magit-read-remote-branch magit-rev-parse
          magit-with-toplevel magit-git-lines magit--get-default-branch
          magit--set-default-branch magit-get-push-remote
          magit-read-other-local-branch magit-get-some-remote)
    (only (schemacs external magit magit-process)
          magit-run-git-async magit-run-git magit-call-git
          magit--log-action)
    (only (schemacs external magit magit-mode) magit-refresh))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:31'
    ;;----------------------------------------------------------------

    (define-custom *magit-remote-add-set-remote.pushDefault* 'ask-if-unset
      "Whether to set the value of `remote.pushDefault' after adding a remote.

If `ask', then always ask.  If `ask-if-unset', then ask, but only
if the variable isn't set already.  If nil, then don't ever set.
If the value is a string, then set without asking, provided that
the name of the added remote is equal to that string and the
variable isn't already set."
      :package-version '(magit . "2.4.0")
      :group 'magit-commands
      :type '(choice (const  :tag "Ask if unset" ask-if-unset)
                     (const  :tag "Always ask" ask)
                     (string :tag "Set if named")
                     (const  :tag "Don't set")))

    (define-custom *magit-remote-direct-configure* #t
      "Whether the command `magit-remote' shows Git variables.
When set to nil, no variables are displayed by this transient
command, instead the sub-transient `magit-remote-configure'
has to be used to view and change remote related variables."
      :package-version '(magit . "2.12.0")
      :group 'magit-commands
      :type 'boolean)

    (define-custom *magit-prefer-push-default* #f
      "Whether to prefer `remote.pushDefault' over per-branch variables."
      :package-version '(magit . "3.0.0")
      :group 'magit-commands
      :type 'boolean)

    ;; The seam for `magit-fetch.el`'s `magit-git-fetch'.
    (define *magit-git-fetch-function* (make-parameter #f))

    ;;----------------------------------------------------------------
    ;; Commands - `:63'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-remote (remote)
      "Add, configure or remove a remote."
      :man-page "git-remote"
      :refresh-suffixes #t
      :value '("-f")
      #("Variables"
        :if (lambda () (and (*magit-remote-direct-configure*)
                            (transient-scope)))
        ("u" magit-remote.<remote>.url)
        ("U" magit-remote.<remote>.fetch)
        ("s" magit-remote.<remote>.pushurl)
        ("S" magit-remote.<remote>.push)
        ("O" magit-remote.<remote>.tagopt)
        ("h" magit-remote.<remote>.followremotehead))
      #("Arguments for add"
        ("-f" "Fetch after add" "-f"))
      #("Actions"
        #(("a" "Add"                  magit-remote-add)
          ("r" "Rename"               magit-remote-rename)
          ("k" "Remove"               magit-remote-remove))
        #(("C" "Configure..."         magit-remote-configure)
          ("p" "Prune stale branches" magit-remote-prune)
          ("P" "Prune stale refspecs" magit-remote-prune-refspecs)
          (7 "z" "Unshallow remote"   magit-remote-unshallow))
        #(("d u" magit-update-default-branch)))
      (interactive (list (magit-get-current-remote)))
      (transient-setup 'magit-remote #f #f ':scope remote))

    (define (magit-read-url prompt . initial-input-arg)
      (let ((url (magit-read-string-ns
                  prompt
                  (if (pair? initial-input-arg) (car initial-input-arg) #f))))
        (if (string-prefix-p "~" url)
            (expand-file-name url)
            url)))

    (define-command (magit-remote-add remote url . args-arg)
      "Add a remote named REMOTE and fetch it."
      (interactive
        (let ((origin (magit-get "remote.origin.url"))
              (remote (magit-read-string-ns "Remote name")))
          (list remote
                (magit-read-url
                 "Remote url"
                 (and origin
                      (string-match "\\([^:/]+\\)/[^/]+\\(\\.git\\)?\\'" origin)
                      (replace-match remote #t #t origin 1)))
                (transient-args 'magit-remote))))
      (let ((args (if (pair? args-arg) (car args-arg) #f)))
        (cond ((let ((setting (*magit-remote-add-set-remote.pushDefault*))
                     (current (magit-get "remote.pushDefault")))
                 (cond ((string? setting) #t)
                       ((eq? setting 'ask) #t)
                       ((eq? setting 'ask-if-unset) (not current))
                       (else #f)))
               (magit-call-git "remote" "add" args remote url)
               (magit-set remote "remote.pushDefault")
               (magit-refresh))
              (else
               (magit-run-git-async "remote" "add" args remote url)))))

    (define-command (magit-remote-rename old new)
      "Rename the remote named OLD to NEW."
      (interactive
        (let ((remote (magit-read-remote "Rename remote")))
          (list remote (magit-read-string-ns (format "Rename %s to" remote)))))
      (unless (string=? old new)
        (magit-call-git "remote" "rename" old new)
        (magit-remote--cleanup-push-variables old new)
        (magit-refresh)))

    (define-command (magit-remote-remove remote)
      "Delete the remote named REMOTE."
      (interactive (list (magit-read-remote "Delete remote")))
      (magit-call-git "remote" "rm" remote)
      (magit-remote--cleanup-push-variables remote)
      (magit-refresh))

    (define (magit-remote--cleanup-push-variables remote . new-name-arg)
      (let ((new-name (if (pair? new-name-arg) (car new-name-arg) #f)))
        (magit-with-toplevel
          (when (equal? (magit-get "remote.pushDefault") remote)
            (magit-set new-name "remote.pushDefault"))
          (dolist (var (magit-git-lines "config" "--name-only"
                                        "--get-regexp"
                                        "^branch\\.[^.]*\\.pushRemote"
                                        (format "^%s$" remote)))
            (magit-call-git "config" (and (not new-name) "--unset")
                            var new-name)))))

    (define magit--refspec-re "\\`\\(\\+\\)?\\([^:]+\\):\\(.*\\)\\'")

    (define-command (magit-remote-prune remote)
      "Remove stale remote-tracking branches for REMOTE."
      (interactive (list (magit-read-remote "Prune stale branches of remote")))
      (magit-run-git-async "remote" "prune" remote))

    (define-command (magit-remote-prune-refspecs remote)
      "Remove stale refspecs for REMOTE.

A refspec is stale if there no longer exists at least one branch
on the remote that would be fetched due to that refspec.  A stale
refspec is problematic because its existence causes Git to refuse
to fetch according to the remaining non-stale refspecs.

If only stale refspecs remain, then offer to either delete the
remote or to replace the stale refspecs with the default refspec.

Also remove the remote-tracking branches that were created due to
the now stale refspecs.  Other stale branches are not removed."
      (interactive (list (magit-read-remote "Prune refspecs of remote")))
      (let* ((tracking-refs (magit-list-remote-branches remote))
             (remote-refs (magit-remote-list-refs remote))
             (variable (format "remote.%s.fetch" remote))
             (refspecs (magit-get-all variable))
             (stale '()))
        (dolist (refspec refspecs)
          (when (string-match magit--refspec-re refspec)
            (let ((theirs (match-str 2 refspec))
                  (ours   (match-str 3 refspec)))
              (unless (if (string-match "\\*" theirs)
                          (let ((re (replace-match ".*" #t #t theirs)))
                            (seq-some (lambda (x) (string-match-p re x))
                                      remote-refs))
                          (member theirs remote-refs))
                (push (cons refspec
                            (if (string-match "\\*" ours)
                                (let ((re (replace-match ".*" #t #t ours)))
                                  (seq-filter (lambda (x) (string-match-p re x))
                                              tracking-refs))
                                (list (car (member ours tracking-refs)))))
                      stale)))))
        (if (not stale)
            (message "No stale refspecs for remote %S" remote)
            ;; Emacs's `if' takes several else forms: the decision and
            ;; the `magit-refresh' after it.
            (begin
              (if (= (length stale)
                     (length refspecs))
                  (magit-read-char-case
                      (format "All of %s's refspecs are stale.  " remote) #f
                    (#\s "replace with [d]efault refspec"
                         (magit-set-all
                          (list (format "+refs/heads/*:refs/remotes/%s/*" remote))
                          variable))
                    (#\r "[r]emove remote"
                         (magit-call-git "remote" "rm" remote))
                    (#\a "[a]abort"
                         (user-error "Abort")))
                  (if (if (length= stale 1)
                          (let ((refspec (car (car stale)))
                                (refs (cdr (car stale))))
                            (magit-confirm 'prune-stale-refspecs
                              (list "Prune stale refspec %s and branch %%s" refspec)
                              (list "Prune stale refspec %s and %%d branches" refspec)
                              #f refs))
                          (magit-confirm 'prune-stale-refspecs #f
                            (format "Prune %%d stale refspecs and %d branches"
                                    (length (mapcan (lambda (x) (copy-sequence (cdr x)))
                                                    stale)))
                            #f
                            (mapcar (lambda (pair)
                                      (concat (car pair) "\n"
                                              (mapconcat
                                               (lambda (x) (concat "  " x))
                                               (cdr pair) "\n")))
                                    stale)))
                      (dolist (pair stale)
                        (let ((refspec (car pair)) (refs (cdr pair)))
                          (magit-call-git "config" "--unset" variable
                                          (regexp-quote refspec))
                          (magit--log-action
                           (lambda (refs)
                             (format "Deleting %d branches" (length refs)))
                           (lambda (ref)
                             (format "Deleting branch %s (was %s)" ref
                                     (magit-rev-parse "--short" ref)))
                           refs)
                          (dolist (ref refs)
                            (magit-call-git "update-ref" "-d" ref))))
                      (user-error "Abort")))
              (magit-refresh)))))

    (define-command (magit-remote-set-head remote . branch-arg)
      "Set the local representation of REMOTE's default branch.
Query REMOTE and set the symbolic-ref refs/remotes/<remote>/HEAD
accordingly.  With a prefix argument query for the branch to be
used, which allows you to select an incorrect value if you fancy
doing that."
      (interactive
        (let ((remote (magit-read-remote "Set HEAD for remote")))
          (list remote
                (and (current-prefix-arg)
                     (magit-read-remote-branch (format "Set %s/HEAD to" remote)
                                               remote #f #f #t)))))
      (let ((branch (if (pair? branch-arg) (car branch-arg) #f)))
        (magit-run-git "remote" "set-head" remote (or branch "--auto"))))

    (define-command (magit-remote-unset-head remote)
      "Unset the local representation of REMOTE's default branch.
Delete the symbolic-ref \"refs/remotes/<remote>/HEAD\"."
      (interactive (list (magit-read-remote "Unset HEAD for remote")))
      (magit-run-git "remote" "set-head" remote "--delete"))

    (transient-define-suffix magit-update-default-branch ()
      "Update name of the default branch after upstream changed it."
      :description "Update default branch"
      :inapt-if-not magit-get-some-remote
      (interactive)
      (pcase-let ((`(,_remote ,oldname) (magit--get-default-branch))
                  (`(,remote ,newname) (magit--get-default-branch #t)))
        (cond
          ((equal? oldname newname)
           (set! oldname
                 (read-from-minibuffer
                  (format
                   "Name of default branch is still `%s', %s\n%s `%s': " oldname
                   "but the upstreams of some local branches might need updating."
                   "Name of upstream branches to replace with" newname)))
           (magit--set-default-branch newname oldname)
           (magit-refresh))
          (else
           (unless oldname
             (set! oldname
                   (magit-read-other-local-branch
                    (format "Name of old default branch to be renamed to `%s'"
                            newname)
                    newname "master")))
           (cond
             ((y-or-n-p (format "Default branch changed from `%s' to `%s' on %s.%s?"
                                oldname newname remote "  Do the same locally"))
              (magit--set-default-branch newname oldname)
              (magit-refresh))
             ((user-error "Abort")))))))

    (define-command (magit-remote-unshallow remote)
      "Convert a shallow remote into a full one.
If only a single refspec is set and it does not contain a
wildcard, then also offer to replace it with the standard
refspec."
      (interactive (list (or (magit-get-current-remote)
                             (magit-read-remote "Delete remote"))))
      (let ((refspecs (magit-get-all "remote" remote "fetch"))
            (standard (format "+refs/heads/*:refs/remotes/%s/*" remote)))
        (when (and (length= refspecs 1)
                   (not (string-search "*" (car refspecs)))
                   (y-or-n-p (format "Also replace refspec %s with %s? "
                                     (car refspecs)
                                     standard)))
          (magit-set standard "remote" remote "fetch"))
        (let ((f (*magit-git-fetch-function*)))
          (if f
              (f "--unshallow" remote)
              (error "magit-git-fetch: (schemacs external magit magit-fetch) is not ported")))))

    ;;----------------------------------------------------------------
    ;; Configure - `:308'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-remote-configure (remote)
      "Configure a remote."
      :man-page "git-remote"
      #(:description (lambda ()
                       (concat (propertize "Configure " 'face 'transient-heading)
                               (propertize (transient-scope) 'face 'magit-branch-remote)))
        ("u" magit-remote.<remote>.url)
        ("U" magit-remote.<remote>.fetch)
        ("s" magit-remote.<remote>.pushurl)
        ("S" magit-remote.<remote>.push)
        ("O" magit-remote.<remote>.tagopt)
        ("h" magit-remote.<remote>.followremotehead))
      (interactive
        (list (or (and (not (current-prefix-arg))
                       (not (and (*magit-remote-direct-configure*)
                                 (eq? transient-current-command 'magit-remote)))
                       (magit-get-current-remote))
                  (magit--read-remote-scope))))
      (transient-setup 'magit-remote-configure #f #f ':scope remote))

    (define (magit--read-remote-scope . obj-arg)
      (let ((obj (if (pair? obj-arg) (car obj-arg) #f)))
        (magit-read-remote
         (if obj
             (format "Set %s for remote"
                     (format (oref obj variable) "<name>"))
             "Configure remote"))))

    (transient-define-infix magit-remote.<remote>.url ()
      :class 'magit--git-variable:urls
      :scope magit--read-remote-scope
      :variable "remote.%s.url"
      :multi-value #t
      :history-key 'magit-remote.<remote>.*url)

    (transient-define-infix magit-remote.<remote>.fetch ()
      :class 'magit--git-variable
      :scope magit--read-remote-scope
      :variable "remote.%s.fetch"
      :multi-value #t)

    (transient-define-infix magit-remote.<remote>.pushurl ()
      :class 'magit--git-variable:urls
      :scope magit--read-remote-scope
      :variable "remote.%s.pushurl"
      :multi-value #t
      :history-key 'magit-remote.<remote>.*url
      :seturl-arg "--push")

    (transient-define-infix magit-remote.<remote>.push ()
      :class 'magit--git-variable
      :scope magit--read-remote-scope
      :variable "remote.%s.push")

    (transient-define-infix magit-remote.<remote>.tagopt ()
      :class 'magit--git-variable:choices
      :scope magit--read-remote-scope
      :variable "remote.%s.tagOpt"
      :choices '("--no-tags" "--tags"))

    (transient-define-infix magit-remote.<remote>.followremotehead ()
      "How \"git fetch\" handles updates to \"remotes/<remote>/HEAD\".

This command sets the local value of the Git variable
`remote.<remote>.followRemoteHEAD', where <remote> is a stand-in for
the actual remote, as displayed in the menu, from which this command
is invoked.  This variable is documented in (man \"git-config(1)\").

Unfortunately Git does not provide a variable to set a default for
all remotes of all repositories, but you can set the global value for
a remote name used in multiple repository, which will then be used as
the default for that remote in all repositories.  You should consider
using \"always\" for remotes named \"origin\".

  git config set --global remote.origin.followRemoteHEAD always"
      :class 'magit--git-variable:choices
      :scope magit--read-remote-scope
      :variable "remote.%s.followRemoteHEAD"
      :choices '("create" "always" "warn")
      :default "create")

    ;;----------------------------------------------------------------
    ;; Transfer Utilities - `:391'
    ;;----------------------------------------------------------------

    (define (magit--push-remote-variable . rest)
      (let ((branch (if (pair? rest) (car rest) #f))
            (short (if (and (pair? rest) (pair? (cdr rest)))
                       (cadr rest)
                       #f)))
        (unless branch
          (set! branch (magit-get-current-branch)))
        (magit--propertize-face
         (if (or (not branch) (*magit-prefer-push-default*))
             (if short "pushDefault" "remote.pushDefault")
             (if short "pushRemote" (format "branch.%s.pushRemote" branch)))
         'bold)))

    (define (magit--select-push-remote prompt-suffix)
      (let* ((branch (or (magit-get-current-branch)
                         (user-error "No branch is checked out")))
             (remote (magit-get-push-remote branch))
             (changed #f))
        (when (or (current-prefix-arg)
                  (not remote)
                  (not (member remote (magit-list-remotes))))
          (set! changed #t)
          (set! remote
                (magit-read-remote (format "Set %s and %s"
                                           (magit--push-remote-variable)
                                           prompt-suffix)))
          (magit-set remote (magit--push-remote-variable branch)))
        (list branch remote changed)))
    ))
