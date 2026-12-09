(define-library (schemacs external magit magit-clone)
  ;; GNU Magit's `lisp/magit-clone.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **`(setf (magit-get KEY) VALUE)' is `(magit-set VALUE KEY)`**, as
  ;; in magit-remote (the C's `gv-define-setter`).
  ;;
  ;; **The clone sentinel's `process-put`/`process-get` of its command
  ;; buffer is `process-put`/`process-get` here too** - the process
  ;; layer keeps the plist.
  (export *magit-clone-set-remote-head* *magit-clone-set-remote.pushDefault*
          *magit-clone-default-directory* *magit-clone-always-transient*
          *magit-clone-name-alist* *magit-clone-url-format*
          *magit-post-clone-hook* magit-clone magit-clone:--filter
          magit-clone-read-filter magit-clone-regular magit-clone-shallow
          magit-clone-shallow-since magit-clone-shallow-exclude
          magit-clone-bare magit-clone-mirror magit-clone-sparse
          magit-clone-internal magit-clone-read-args
          magit-clone-read-repository magit-clone--url-to-name
          magit-clone--name-to-url magit-clone--format-url)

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
    (only (schemacs core pcase) pcase-lambda)
    (only (schemacs core seq) seq-some)
    (only (schemacs fns) concat %length length> length= string-search)
    (only (schemacs subr) user-error run-hooks)
    (only (schemacs editfns) format message)
    (only (schemacs search) string-match string-match-p)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs files) read-directory-name read-file-name y-or-n-p)
    (only (schemacs fileio) expand-file-name file-exists-p file-directory-p
          file-name-as-directory file-name-nondirectory directory-file-name)
    (only (schemacs diredc) directory-files)
    (only (schemacs buffer) call-with-buffer-local with-current-buffer)
    (only (schemacs process) set-process-sentinel process-status
          process-exit-status process-put process-get)
    (only (schemacs command) define-command current-prefix-arg
          call-interactively)
    (only (schemacs transient)
          transient-define-prefix transient-define-argument
          transient-arg-value transient-args transient-setup
          transient-read-date transient-read-directory
          transient-read-existing-directory)
    (only (schemacs format-spec) format-spec)
    (only (schemacs minibuffer) read-string read-number)
    (only (schemacs external magit magit-base) magit-read-char-case
          magit-read-string-ns magit-completing-read)
    (only (schemacs external magit magit-git)
          magit-get magit-set magit-get-current-branch
          magit-convert-filename-for-git magit-call-git)
    (only (schemacs external magit magit-remote) magit-remote-unset-head)
    (only (schemacs external magit magit-process)
          *magit-credential-hook* *magit-process-raise-error*
          magit-run-git-async magit-process-sentinel magit-this-process)
    (only (schemacs external magit magit-mode) magit-status-setup-buffer))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:33-117'.
    ;;----------------------------------------------------------------

    (define-custom *magit-clone-set-remote-head* #f
      "Whether cloning creates the symbolic-ref `<remote>/HEAD'."
      :package-version '(magit . "2.4.2")
      :group 'magit-commands
      :type 'boolean)

    (define-custom *magit-clone-set-remote.pushDefault* 'ask
      "Whether to set the value of `remote.pushDefault' after cloning.

If t, then set without asking.  If nil, then don't set.  If
`ask', then ask."
      :package-version '(magit . "2.4.0")
      :group 'magit-commands
      :type '(choice (const :tag "Set" t)
                     (const :tag "Ask" ask)
                     (const :tag "Don't set" nil)))

    (define-custom *magit-clone-default-directory* #f
      "Default directory to use when `magit-clone' reads destination.
If nil (the default), then use the value of `default-directory'.
If a directory, then use that.  If a function, then call that
with the remote url as only argument and use the returned value."
      :package-version '(magit . "2.90.0")
      :group 'magit-commands
      :type '(choice (const     :tag "Value of default-directory")
                     (directory :tag "Constant directory")
                     (function  :tag "Function's value")))

    (define-custom *magit-clone-always-transient* #f
      "Whether `magit-clone' always acts as a transient prefix command.
If nil, then a prefix argument has to be used to show the transient
popup instead of invoking the default suffix `magit-clone-regular'
directly."
      :package-version '(magit . "3.0.0")
      :group 'magit-commands
      :type 'boolean)

    (define-custom *magit-clone-name-alist*
      '(("\\`\\(?:github:\\|gh:\\)?\\([^:]+\\)\\'" "github.com" "github.user")
        ("\\`\\(?:gitlab:\\|gl:\\)\\([^:]+\\)\\'"  "gitlab.com" "gitlab.user")
        ("\\`\\(?:sourcehut:\\|sh:\\)\\([^:]+\\)\\'" "git.sr.ht" "sourcehut.user"))
      "Alist mapping repository names to repository urls.

Each element has the form (REGEXP HOSTNAME USER).  When the user
enters a name when a cloning command asks for a name or url, then
that is looked up in this list.  The first element whose REGEXP
matches is used.

See the Emacs docstring for the whole description."
      :package-version '(magit . "4.0.0")
      :group 'magit-commands
      :type '(repeat (list regexp
                           (string :tag "Hostname")
                           (string :tag "User name or git variable"))))

    (define-custom *magit-clone-url-format*
      '(("git.sr.ht" . "git@%h:%n")
        (t . "git@%h:%n.git"))
      "Format(s) used when turning repository names into urls.

In a format string, %h is the hostname and %n is the repository
name, including the name of the owner."
      :package-version '(magit . "4.0.0")
      :group 'magit-commands
      :type '(choice (string :tag "Format")
                     (alist :key-type (choice (string :tag "Host")
                                              (const :tag "Default" t))
                            :value-type (string :tag "Format"))))

    (define-custom *magit-post-clone-hook* '()
      "Hook run after the repository has been successfully cloned.

When the hook is called, `default-directory' is let-bound to the
directory where the repository has been cloned."
      :package-version '(magit . "4.0.0")
      :group 'magit-commands
      :type 'hook)

    ;;----------------------------------------------------------------
    ;; Commands - `:121-367'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-clone (&optional transient)
      "Clone a repository."
      :man-page "git-clone"
      #("Fetch arguments"
        ("-B" "Clone a single branch"  "--single-branch")
        ("-n" "Do not clone tags"      "--no-tags")
        ("-S" "Clones submodules"      "--recurse-submodules" :level 6)
        ("-l" "Do not optimize"        "--no-local" :level 7))
      #("Setup arguments"
        ("-o" "Set name of remote"     ("-o" "--origin="))
        ("-b" "Set HEAD branch"        ("-b" "--branch="))
        (magit-clone:--filter :level 7)
        ("-g" "Separate git directory" "--separate-git-dir="
         transient-read-directory :level 7)
        ("-t" "Use template directory" "--template="
         transient-read-existing-directory :level 6))
      #("Local sharing arguments"
        ("-s" "Share objects"          ("-s" "--shared" :level 7))
        ("-h" "Do not use hardlinks"   "--no-hardlinks"))
      #("Clone"
        ("C" "regular"            magit-clone-regular)
        ("s" "shallow"            magit-clone-shallow)
        ("d" "shallow since date" magit-clone-shallow-since :level 7)
        ("e" "shallow excluding"  magit-clone-shallow-exclude :level 7)
        (">" "sparse checkout"    magit-clone-sparse :level 6)
        ("b" "bare"               magit-clone-bare)
        ("m" "mirror"             magit-clone-mirror))
      (interactive (list (or (*magit-clone-always-transient*)
                             (current-prefix-arg))))
      (if transient
          (transient-setup 'magit-clone)
          (call-interactively magit-clone-regular)))

    ;; The reader sits above its argument: a `:reader` slot value is the
    ;; procedure and must exist when the macro's expansion runs.
    (define (magit-clone-read-filter prompt initial-input history)
      (magit-completing-read prompt
                             (list "blob:none" "tree:0")
                             #f #f initial-input history))

    (transient-define-argument magit-clone:--filter ()
      :description "Filter some objects"
      :class 'transient-option
      :key "-f"
      :argument "--filter="
      :reader magit-clone-read-filter)

    (define-command (magit-clone-regular repository directory args)
      "Create a clone of REPOSITORY in DIRECTORY.
Then show the status buffer for the new repository."
      (interactive (magit-clone-read-args))
      (magit-clone-internal repository directory args))

    (define-command (magit-clone-shallow repository directory args depth)
      "Create a shallow clone of REPOSITORY in DIRECTORY.
Then show the status buffer for the new repository.
With a prefix argument read the DEPTH of the clone;
otherwise use 1."
      (interactive (append (magit-clone-read-args)
                           (list (if (current-prefix-arg)
                                     (read-number "Depth: " 1)
                                   1))))
      (magit-clone-internal repository directory
                            (cons (format "--depth=%s" depth) args)))

    (define-command (magit-clone-shallow-since repository directory args date)
      "Create a shallow clone of REPOSITORY in DIRECTORY.
Then show the status buffer for the new repository.
Exclude commits before DATE, which is read from the
user."
      (interactive (append (magit-clone-read-args)
                           (list (transient-read-date "Exclude commits before: "
                                                      #f #f))))
      (magit-clone-internal repository directory
                            (cons (format "--shallow-since=%s" date) args)))

    (define-command (magit-clone-shallow-exclude repository directory args exclude)
      "Create a shallow clone of REPOSITORY in DIRECTORY.
Then show the status buffer for the new repository.
Exclude commits reachable from EXCLUDE, which is a
branch or tag read from the user."
      (interactive (append (magit-clone-read-args)
                           (list (read-string "Exclude commits reachable from: "))))
      (magit-clone-internal repository directory
                            (cons (format "--shallow-exclude=%s" exclude) args)))

    (define-command (magit-clone-bare repository directory args)
      "Create a bare clone of REPOSITORY in DIRECTORY.
Then show the status buffer for the new repository."
      (interactive (magit-clone-read-args))
      (magit-clone-internal repository directory (cons "--bare" args)))

    (define-command (magit-clone-mirror repository directory args)
      "Create a mirror of REPOSITORY in DIRECTORY.
Then show the status buffer for the new repository."
      (interactive (magit-clone-read-args))
      (magit-clone-internal repository directory (cons "--mirror" args)))

    (define-command (magit-clone-sparse repository directory args)
      "Clone REPOSITORY into DIRECTORY and create a sparse checkout."
      (interactive (magit-clone-read-args))
      (magit-clone-internal repository directory (cons "--no-checkout" args)
                            'sparse))

    (define (magit-clone-internal repository directory args . rest)
      (let* ((sparse (and (pair? rest) (car rest)))
             (checkout (not (member (car args) '("--bare" "--mirror"))))
             (remote (or (transient-arg-value "--origin=" args)
                         (magit-get "clone.defaultRemote")
                         "origin"))
             (set-push-default
              (and checkout
                   (or (eq? (*magit-clone-set-remote.pushDefault*) #t)
                       (and (*magit-clone-set-remote.pushDefault*)
                            (y-or-n-p (format "Set `remote.pushDefault' to %S? "
                                              remote)))))))
        (run-hooks *magit-credential-hook*)
        (set! directory (file-name-as-directory (expand-file-name directory)))
        (when (file-exists-p directory)
          (if (file-directory-p directory)
              (when (length> (directory-files directory) 2)
                (let ((name (magit-clone--url-to-name repository)))
                  (unless (and name
                               (set! directory (file-name-as-directory
                                                (expand-file-name name directory)))
                               (not (file-exists-p directory)))
                    (user-error "%s already exists" directory))))
              (user-error "%s already exists and is not a directory" directory)))
        (magit-run-git-async "clone" args "--" repository
                             (magit-convert-filename-for-git directory))
        ;; Don't refresh the buffer we're calling from.
        (process-put magit-this-process 'inhibit-refresh #t)
        (set-process-sentinel
         magit-this-process
         (lambda (process event)
           (when (memq (process-status process) '(exit signal))
             (let ((*magit-process-raise-error* #t))
               (magit-process-sentinel process event)))
           (when (and (eq? (process-status process) 'exit)
                      (= (process-exit-status process) 0))
             (when checkout
               (call-with-buffer-local 'default-directory directory
                 (lambda ()
                   (when set-push-default
                     (magit-set remote "remote.pushDefault"))
                   (unless (*magit-clone-set-remote-head*)
                     (magit-remote-unset-head remote)))))
             (when (and sparse checkout)
               (call-with-buffer-local 'default-directory directory
                 (lambda ()
                   (magit-call-git "sparse-checkout" "init" "--cone")
                   (magit-call-git "checkout" (magit-get-current-branch)))))
             (call-with-buffer-local 'default-directory directory
               (lambda () (run-hooks *magit-post-clone-hook*)))
             (with-current-buffer (process-get process 'command-buf)
               (magit-status-setup-buffer directory)))))))

    (define (magit-clone-read-args)
      (let ((repo (magit-clone-read-repository)))
        (list repo
              (read-directory-name
               "Clone to: "
               (if (procedure? (*magit-clone-default-directory*))
                   ((*magit-clone-default-directory*) repo)
                   (*magit-clone-default-directory*))
               #f #f
               (magit-clone--url-to-name repo))
              (transient-args 'magit-clone))))

    (define (magit-clone-read-repository)
      (magit-read-char-case "Clone from " #f
        (#\u "[u]rl or name"
             (let ((str (magit-read-string-ns "Clone from url or name")))
               (if (string-match-p "\\(://\\|@\\)" str)
                   str
                   (magit-clone--name-to-url str))))
        (#\p "[p]ath"
             (magit-convert-filename-for-git
              (read-directory-name "Clone repository: ")))
        (#\l "[l]ocal url"
             (concat "file://"
                     (magit-convert-filename-for-git
                      (read-directory-name "Clone repository: file://"))))
        (#\b "[b]undle"
             (magit-convert-filename-for-git
              (read-file-name "Clone from bundle: ")))))

    (define (magit-clone--url-to-name url)
      (and (string-match "\\([^/:]+?\\)\\(/?\\.git\\)?$" url)
           (match-str 1 url)))

    (define (magit-clone--name-to-url name)
      (or (seq-some
           (pcase-lambda (`(,re ,host ,user))
             (and (string-match re name)
                  (let ((repo (match-str 1 name)))
                    (magit-clone--format-url host user repo))))
           (*magit-clone-name-alist*))
          (user-error "Not an url and no matching entry in `%s'"
                      'magit-clone-name-alist)))

    (define (magit-clone--format-url host user repo)
      (if-let ((url-format
                (cond ((pair? (*magit-clone-url-format*))
                       (let* ((fmt (*magit-clone-url-format*))
                              (cell (or (assoc host fmt) (assoc 't fmt))))
                         (and cell (cdr cell))))
                      ((string? (*magit-clone-url-format*))
                       (*magit-clone-url-format*)))))
        (format-spec
         url-format
         `((#\h . ,host)
           (#\n . ,(cond
                     ((string-search "/" repo) repo)
                     ((string-search "." user)
                      (let ((val (magit-get user)))
                        (if val
                            (concat val "/" repo)
                            (user-error "Set %S or specify owner explicitly" user))))
                     ((concat user "/" repo))))))
        (user-error
         "Bogus `magit-clone-url-format' (bad type or missing default)")))))
