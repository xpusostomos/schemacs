(define-library (schemacs external magit magit-submodule)
  ;; GNU Magit's `lisp/magit-submodule.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Departures**, each because a variable is a parameter or a
  ;; buffer-local slot here:
  ;; * `magit-repolist-sort-key` is a parameter in the repos port (no
  ;;   buffer-local value), so `magit-submodule-list-setup` binds it
  ;;   with `parameterize` around `magit-repolist-setup-1`;
  ;; * `magit-submodule-list-predicate` is a `define-custom` parameter
  ;;   whose per-buffer value is a buffer-local slot read with the
  ;;   parameter as its default (Emacs `setq-local`s it);
  ;; * `magit-submodule-read-name-for-path` pushes onto the
  ;;   `minibuffer-history` record and passes the history *symbol*
  ;;   (Emacs passes `(cons 'minibuffer-history 2)`, the position
  ;;   notation this tree does not have).
  (export *magit-module-sections-nested* magit-module-sections-hook
          *magit-submodule-list-mode-hook* *magit-submodule-list-columns*
          *magit-submodule-list-sort-key* *magit-submodule-list-predicate*
          magit-submodule-list-format-path-functions
          *magit-submodule-remove-trash-gitdirs*
          magit-submodule magit-submodule-arguments
          magit-submodule-add magit-submodule-read-path
          magit-submodule-add-1 magit-submodule-read-name-for-path
          magit-submodule-register magit-submodule-populate
          magit-submodule-update magit-submodule-synchronize
          magit-submodule-unpopulate magit-submodule-remove
          magit-insert-modules magit-insert-modules-overview
          magit--insert-modules-overview
          magit-modules-overview-align-numbers
          magit-modules-section-map magit-module-section-map
          magit-submodule-visit magit-insert-modules-unpulled-from-upstream
          magit-insert-modules-unpulled-from-pushremote
          magit-insert-modules-unpushed-to-upstream
          magit-insert-modules-unpushed-to-pushremote
          magit-list-submodules magit-submodule-list-mode-map
          magit-submodule-list-mode magit-submodule-list-setup
          magit-submodule-list-refresh magit-submodule--format-module
          magit-submodule-list-module-populated-p
          magit-modulelist-column-path magit-submodule--maybe-reuse-gitdir
          magit-submodule--restore-worktree)

  (import
    (scheme base)
    (only (guile) make-parameter caddr cdddr)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs custom) define-custom)
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs core eieio) defclass cl-defmethod oref oset)
    (only (schemacs core cl-seq) cl-set-difference cl-find-if)
    (only (schemacs core seq) seq-filter seq-keep)
    (only (schemacs core syntax-macros) push dolist)
    (only (schemacs core pcase) pcase pcase-let pcase-lambda pcase-dolist)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs subr) always split-string
          run-hook-with-args-until-success last)
    (only (schemacs core subr-x) string-join)
    (only (schemacs fns) concat mapcar mapconcat %length %substring)
    (only (schemacs data) stringp)
    (only (schemacs search) string-match string-match-p save-match-data)
    (only (schemacs subr) replace-regexp-in-string)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs editfns) format message insert propertize)
    (only (schemacs files) y-or-n-p file-relative-name file-exists-p
          read-directory-name make-directory delete-directory
          convert-standard-filename with-temp-file)
    (only (schemacs fileio) expand-file-name directory-file-name
          file-name-nondirectory file-name-as-directory rename-file)
    (only (schemacs diredc) directory-files)
    (only (schemacs process) process-status process-exit-status process-put
          set-process-sentinel)
    (only (schemacs buffer) current-buffer buffer-local-value
          set-buffer-local-value!)
    (only (schemacs frame) window-body-width selected-window)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs transient) <transient-suffix> transient-args
          transient-infix-value
          transient--suffixes transient-format-description
          transient-define-prefix transient-define-suffix)
    (only (schemacs external magit magit-base) magit-read-string
          magit-read-string-ns magit-confirm)
    (only (schemacs external magit magit-git)
          magit-with-toplevel magit-toplevel magit-gitdir
          magit-read-module-path magit-module-confirm magit-module-worktree-p
          magit-module-no-worktree-p magit-ignore-submodules-p
          magit-list-module-paths magit-get-current-branch magit-git-string
          magit-rev-format magit-git-lines magit-git
          magit-anything-modified-p magit-format-ref-labels)
    (only (schemacs external magit magit-process)
          magit-run-git-async magit-call-git magit-this-process
          magit-process-sentinel *magit-process-raise-error*)
    (only (schemacs external magit magit-mode) magit-refresh
          magit-display-buffer magit-generate-new-buffer
          magit-get-mode-buffer)
    (only (schemacs external magit magit-fetch) magit-fetch-modules)
    (only (schemacs external magit magit-apply) magit-stage magit-unstage)
    (only (schemacs external magit magit-section)
          magit-insert-section magit-insert-heading magit-insert-section-body
          magit-run-section-hook magit-cancel-section magit-section-value-if
          magit-menu-item magit-region-values)
    (only (schemacs external magit magit-diff) magit-diff-visit-directory
          magit-diff-type)
    (only (schemacs external magit magit-log) magit-log--wash-summary)
    (only (schemacs external magit magit-repos)
          magit-repolist-mode magit-repolist-mode-map magit-repolist-setup-1
          magit-repolist-columns set!magit-repolist-columns
          *magit-repolist-sort-key* magit-repolist-column-path
          magit-repolist-column-version magit-repolist-column-branch
          magit-repolist-column-unpulled-from-upstream
          magit-repolist-column-unpulled-from-pushremote
          magit-repolist-column-unpushed-to-upstream
          magit-repolist-column-unpushed-to-pushremote
          magit-repolist-column-stashes magit-repolist-column-branches
          magit-repolist-version<)
    (only (schemacs core tabulated-list) tabulated-list-init-header
          tabulated-list-print tabulated-list-sort-key
          set!tabulated-list-sort-key tabulated-list-entries
          set!tabulated-list-entries tabulated-list-format
          set!tabulated-list-format set!tabulated-list-revert-hook)
    (only (schemacs minibuffer) minibuffer-history history-entries
          set!history-entries)
    (only (schemacs minibuffer) read-char-choice)
    (only (schemacs timefns) format-time-string)
    (only (schemacs symbol-props) put get)
    (only (schemacs eval) funcall)
    (only (schemacs dired) dired-jump)
)

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:35-168'
    ;;----------------------------------------------------------------

    (define magit-module-sections-hook (make-parameter '()))
    ;; ^ Emacs's defcustom; the five inserters are defined below, and a
    ;; `define-custom` evaluates its standard at declaration, so the
    ;; real standard is installed at the end of the file.

    (define-custom *magit-module-sections-nested* #t
      "Whether `magit-insert-modules' wraps inserted sections."
      :type 'boolean)

    (define magit-submodule-list-mode-hook (make-parameter '()))
    ;; ^ Emacs's defcustom with `:get 'magit-hook-custom-get`; a hook
    ;; is a parameter here, and the default is installed below.

    (define-custom *magit-submodule-list-columns* '()
      "List of columns displayed by `magit-list-submodules'."
      :type '(repeat (list :tag "Column"
                           (string   :tag "Header Label")
                           (integer  :tag "Column Width")
                           (function :tag "Inserter Function")
                           (repeat   :tag "Properties"
                                     (list (choice :tag "Property"
                                                   (const :right-align)
                                                   (const :pad-right)
                                                   (const :sort)
                                                   (symbol))
                                           (sexp   :tag "Value"))))))

    (define-custom *magit-submodule-list-sort-key* '("Path")
      "Initial sort key for buffer created by `magit-list-submodules'."
      :type '(choice (const nil)
                     (cons (string :tag "Column name")
                           (boolean :tag "Flip order"))))

    (define-custom *magit-submodule-list-predicate* always
      "Predicate used to determine whether to include a module in the list."
      :type '(choice (function-item always)
                     (function-item magit-submodule-list-module-populated-p)
                     (function)))

    (define magit-submodule-list-format-path-functions (make-parameter '()))
    ;; ^ Emacs's defvar.

    (define-custom *magit-submodule-remove-trash-gitdirs* #f
      "Whether `magit-submodule-remove' offers to trash module gitdirs."
      :type 'boolean)

    ;;----------------------------------------------------------------
    ;; Menu - `:170-217'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-submodule ()
      "Act on a submodule."
      :man-page "git-submodule"
      #("Arguments"
        ("-f" "Force"            ("-f" "--force"))
        ("-r" "Recursive"        "--recursive")
        ("-N" "Do not fetch"     ("-N" "--no-fetch"))
        ("-C" "Checkout tip"     "--checkout")
        ("-R" "Rebase onto tip"  "--rebase")
        ("-M" "Merge tip"        "--merge")
        ("-U" "Use upstream tip" "--remote"))
      #("One module actions"
        ("a" magit-submodule-add)
        ("r" magit-submodule-register)
        ("p" magit-submodule-populate)
        ("u" magit-submodule-update)
        ("s" magit-submodule-synchronize)
        ("d" magit-submodule-unpopulate)
        ("k" "Remove" magit-submodule-remove))
      #("Populated modules actions"
        ("l" "List modules"  magit-list-submodules)
        ("f" "Fetch modules" magit-fetch-modules)))

    (define (magit-submodule-arguments . filters)
      (seq-filter (llama and (member % filters) %)
                  (transient-args 'magit-submodule)))

    (defclass magit--git-submodule-suffix (transient-suffix) ())

    (cl-defmethod transient-format-description ((obj magit--git-submodule-suffix))
      (let ((value (seq-filter transient-infix-value transient--suffixes)))
        (replace-regexp-in-string
         "\\[--[^]]+\\]"
         (lambda (match)
           (format (propertize "[%s]" 'face 'transient-inactive-argument)
                   (mapconcat (lambda (arg)
                                (propertize arg 'face
                                            (if (member arg value)
                                                'transient-argument
                                                'transient-inactive-argument)))
                              (save-match-data
                                (split-string (%substring match 1 -1) "|"))
                              (propertize "|" 'face 'transient-inactive-argument))))
         (cl-call-next-method obj))))

    ;;----------------------------------------------------------------
    ;; The commands - `:218-451'
    ;;----------------------------------------------------------------

    (transient-define-suffix magit-submodule-add (url path name args)
      "Add the repository at URL as a module."
      :class 'magit--git-submodule-suffix
      :description "Add            git submodule add [--force]"
      (interactive
       (magit-with-toplevel
         (let* ((url (magit-read-string-ns "Add submodule (remote url)"))
                (path (magit-submodule-read-path "Add submodules at path: " url)))
           (list url
                 (directory-file-name path)
                 (magit-submodule-read-name-for-path path)
                 (magit-submodule-arguments "--force")))))
      (magit-submodule-add-1 url path name args))

    (define (magit-submodule-read-path prompt url)
      (directory-file-name
       (file-relative-name
        (read-directory-name prompt #f #f #f
                             (and (string-match "\\([^./]+\\)\\(\\.git\\)?$" url)
                                  (match-str 1 url))))))

    (define (magit-submodule-add-1 url . rest)
      (let ((path (and (pair? rest) (car rest)))
            (name (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (args (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                       (car (cddr rest)))))
        (magit-with-toplevel
          (magit-submodule--maybe-reuse-gitdir name path)
          (magit-run-git-async "submodule" "add"
                               (and name (list "--name" name))
                               args "--" url path)
          (set-process-sentinel
           magit-this-process
           (lambda (process event)
             (when (memq (process-status process) '(exit signal))
               (if (> (process-exit-status process) 0)
                   (magit-process-sentinel process event)
                   (begin
                     (process-put process 'inhibit-refresh #t)
                     (magit-process-sentinel process event)
                     (magit-call-git "submodule" "absorbgitdirs" path)
                     (magit-refresh)))))))))

    (define (magit-submodule-read-name-for-path path . rest)
      (let* ((prefer-short (and (pair? rest) (car rest)))
             (path (directory-file-name (file-relative-name path)))
             (name (file-name-nondirectory path)))
        (set!history-entries
         minibuffer-history
         (cons (if prefer-short path name) (history-entries minibuffer-history)))
        (magit-read-string-ns
         "Submodule name" #f 'minibuffer-history
         (or (seq-keep (llama pcase-let ((`(,var ,val) (split-string % "=")))
                         (and (equal? val path)
                              (cadr (split-string var "\\."))))
                       (magit-git-lines "config" "--list" "-f" ".gitmodules"))
             (if prefer-short name path)))))

    (transient-define-suffix magit-submodule-register (modules)
      "Register MODULES."
      :description "Register       git submodule init"
      (interactive
       (list (magit-module-confirm "Register" 'magit-module-no-worktree-p)))
      (magit-with-toplevel
        (magit-run-git-async "submodule" "init" "--" modules)))

    (transient-define-suffix magit-submodule-populate (modules args)
      "Create MODULES working directories, checking out the recorded commits."
      :class 'magit--git-submodule-suffix
      :description "Populate       git submodule update --init [--recursive]"
      (interactive
       (list (magit-module-confirm "Populate" 'magit-module-no-worktree-p)
             (magit-submodule-arguments "--recursive")))
      (magit-with-toplevel
        (magit-run-git-async "submodule" "update" "--init" args "--" modules)))

    (transient-define-suffix magit-submodule-update (modules args)
      "Update MODULES by checking out the recorded commits."
      :class 'magit--git-submodule-suffix
      :description "Update         git submodule update [--force] [--no-fetch]
                     [--remote] [--recursive] [--checkout|--rebase|--merge]"
      (interactive
       (list (magit-module-confirm "Update" 'magit-module-worktree-p)
             (magit-submodule-arguments
              "--force" "--remote" "--recursive" "--checkout" "--rebase"
              "--merge" "--no-fetch")))
      (magit-with-toplevel
        (magit-run-git-async "submodule" "update" args "--" modules)))

    (transient-define-suffix magit-submodule-synchronize (modules args)
      "Synchronize url configuration of MODULES."
      :class 'magit--git-submodule-suffix
      :description "Synchronize    git submodule sync [--recursive]"
      (interactive
       (list (magit-module-confirm "Synchronize" 'magit-module-worktree-p)
             (magit-submodule-arguments "--recursive")))
      (magit-with-toplevel
        (magit-run-git-async "submodule" "sync" args "--" modules)))

    (transient-define-suffix magit-submodule-unpopulate (modules args)
      "Remove working directories of MODULES."
      :class 'magit--git-submodule-suffix
      :description "Unpopulate     git submodule deinit [--force]"
      (interactive
       (list (magit-module-confirm "Unpopulate")
             (magit-submodule-arguments "--force")))
      (magit-with-toplevel
        (magit-run-git-async "submodule" "deinit" args "--" modules)))

    (define-command (magit-submodule-remove modules args trash-gitdirs)
      "Unregister MODULES and remove their working directories."
      (interactive
       (list (let ((modules (magit-region-values 'magit-module-section #t)))
               (if-let ((modules modules))
                   (magit-confirm 'remove-modules #f "Remove %d modules" #f
                                  modules)
                   (list (magit-read-module-path "Remove module"))))
             (magit-submodule-arguments "--force")
             (current-prefix-arg)))
      (when (*magit-submodule-remove-trash-gitdirs*)
        (set! trash-gitdirs #t))
      (magit-with-toplevel
        (when-let
            ((modified
              (seq-filter (lambda (module)
                            (let ((default-directory
                                   (file-name-as-directory
                                    (expand-file-name module))))
                              (and (cddr (directory-files default-directory))
                                   (magit-anything-modified-p))))
                          modules)))
          (if (member "--force" args)
              (if (magit-confirm 'remove-dirty-modules
                                 "Remove dirty module %s"
                                 "Remove %d dirty modules"
                                 #t modified)
                  (dolist (module modified)
                    (let ((default-directory
                           (file-name-as-directory
                            (expand-file-name module))))
                      (magit-git "stash" "push"
                                 "-m" "backup before removal of this module")))
                  (set! modules (cl-set-difference modules modified
                                                   ':test equal?)))
              (begin
                (if (cdr modified)
                    (message "Omitting %s modules with uncommitted changes: %s"
                             (%length modified)
                             (string-join modified ", "))
                    (message "Omitting module %s, it has uncommitted changes"
                             (car modified)))
                (set! modules (cl-set-difference modules modified
                                                 ':test equal?)))))
        (when modules
          (let ((alist
                 (and trash-gitdirs
                      (mapcar (llama split-string % "\0")
                              (magit-git-lines
                               "submodule" "foreach" "-q"
                               "printf \"$sm_path\\0$name\n\"")))))
            (magit-git "submodule" "absorbgitdirs" "--" modules)
            (magit-git "submodule" "deinit" args "--" modules)
            (magit-git "rm" args "--" modules)
            (when (and trash-gitdirs
                       (magit-confirm 'trash-module-gitdirs
                                      "Trash gitdir of module %s"
                                      "Trash gitdirs of %d modules"
                                      #t modules))
              (dolist (module modules)
                (if-let ((name (cadr (assoc module alist))))
                    ;; Disregard if `magit-delete-by-moving-to-trash' is
                    ;; nil. Not doing so would be too dangerous.
                    (delete-directory (convert-standard-filename
                                       (expand-file-name
                                        (concat "modules/" name)
                                        (magit-gitdir)))
                                      #t #t)
                    (error "BUG: Weird module name and/or path for ~a"
                           module)))))
          (magit-refresh))))

    ;;----------------------------------------------------------------
    ;; Sections - `:452-646'
    ;;----------------------------------------------------------------

    (define (magit-insert-modules)
      "Insert submodule sections."
      (when-let ((modules (magit-list-module-paths)))
        (if (*magit-module-sections-nested*)
            (magit-insert-section '(modules #f #t)
              (magit-insert-heading
               (format "%s (%s)"
                       (propertize "Modules"
                                   'font-lock-face 'magit-section-heading)
                       (%length modules)))
              (magit-insert-section-body
               (magit--insert-modules)))
            (magit--insert-modules))))

    (define (magit--insert-modules . _section)
      (magit-run-section-hook magit-module-sections-hook))

    (define (magit-insert-modules-overview)
      "Insert sections for all modules."
      (when-let ((modules (magit-list-module-paths)))
        (magit-insert-section '(modules #f #t)
          (magit-insert-heading
           (format "%s (%s)"
                   (propertize "Modules overview"
                               'font-lock-face 'magit-section-heading)
                   (%length modules)))
          (magit-insert-section-body
           (magit--insert-modules-overview)))))

    (define magit-modules-overview-align-numbers #t)

    (define (magit--insert-modules-overview . rest)
      (let ((repos (and (pair? rest) (car rest))))
        (magit-with-toplevel
          (let* ((modules (or repos (magit-list-module-paths)))
                 (path-format (format "%%-%ds "
                                      (min (apply max (mapcar %length modules))
                                           (quotient (window-body-width (selected-window)) 2))))
                 (branch-format (format "%%-%ds "
                                        (min 25 (quotient (window-body-width (selected-window)) 3)))))
            (dolist (module modules)
              (let ((default-directory
                     (expand-file-name (file-name-as-directory module))))
                (magit-insert-section (list 'module module #t)
                  (insert (propertize (format path-format module)
                                      'font-lock-face 'magit-diff-file-heading))
                  (if (not (file-exists-p ".git"))
                      (insert "(unpopulated)")
                      (begin
                        (insert
                         (format
                          branch-format
                          (if-let ((branch (magit-get-current-branch)))
                              (propertize branch 'font-lock-face 'magit-branch-local)
                              (propertize "(detached)" 'font-lock-face 'warning))))
                        (cond-let
                          (#(desc (magit-git-string "describe" "--tags"))
                           (when (and magit-modules-overview-align-numbers
                                      (string-match-p "\\`[0-9]" desc))
                             (insert #\space))
                           (insert (propertize desc 'font-lock-face 'magit-tag)))
                          (#(abbrev (magit-rev-format "%h"))
                           (insert (propertize abbrev 'font-lock-face 'magit-hash))))))
                  (insert #\newline))))))
        (insert #\newline)))

    (defvar-keymap magit-modules-section-map
      :doc "Keymap for `modules' sections."
      "<remap> <magit-visit-thing>" 'magit-list-submodules
      "<1>" (magit-menu-item "List %t" 'magit-list-submodules))

    (defvar-keymap magit-module-section-map
      :doc "Keymap for `module' sections."
      "C-j"        'magit-submodule-visit
      "C-<return>" 'magit-submodule-visit
      "<remap> <magit-unstage-files>" 'magit-unstage
      "<remap> <magit-stage-files>"   'magit-stage
      "<remap> <magit-visit-thing>"   'magit-submodule-visit
      "<5>" (magit-menu-item "Module commands..." 'magit-submodule)
      "<4>" '(menu-item "--")
      "<3>" (magit-menu-item "Unstage %T" 'magit-unstage
                             '(:visible (eq (magit-diff-type) 'staged)))
      "<2>" (magit-menu-item "Stage %T" 'magit-stage
                             '(:visible (eq (magit-diff-type) 'unstaged)))
      "<1>" (magit-menu-item "Visit %s" 'magit-submodule-visit))

    (define-command (magit-submodule-visit module . rest)
      "Visit MODULE by calling `magit-status' on it."
      (interactive (list (or (magit-section-value-if 'module)
                             (magit-read-module-path "Visit module"))
                         (current-prefix-arg)))
      (let ((other-window (and (pair? rest) (car rest))))
        (magit-with-toplevel
          (let ((path (expand-file-name module)))
            (cond
             ((file-exists-p (expand-file-name ".git" module))
              (magit-diff-visit-directory path other-window))
             ((y-or-n-p (format "Initialize submodule '%s' first?" module))
              (magit-run-git-async "submodule" "update" "--init" "--" module)
              (set-process-sentinel
               magit-this-process
               (lambda (process event)
                 (parameterize ((*magit-process-raise-error* #t))
                   (magit-process-sentinel process event))
                 (when (and (eq? (process-status process) 'exit)
                            (= (process-exit-status process) 0))
                   (magit-diff-visit-directory path other-window)))))
             ((file-exists-p path)
              (dired-jump other-window (concat path "/."))))))))

    (define (magit-insert-modules-unpulled-from-upstream)
      "Insert sections for modules that haven't been pulled from the upstream."
      (magit--insert-modules-logs "Modules unpulled from @{upstream}"
                                  'modules-unpulled-from-upstream
                                  "HEAD..@{upstream}"))

    (define (magit-insert-modules-unpulled-from-pushremote)
      "Insert sections for modules that haven't been pulled from the push-remote."
      (magit--insert-modules-logs "Modules unpulled from @{push}"
                                  'modules-unpulled-from-pushremote
                                  "HEAD..@{push}"))

    (define (magit-insert-modules-unpushed-to-upstream)
      "Insert sections for modules that haven't been pushed to the upstream."
      (magit--insert-modules-logs "Modules unmerged into @{upstream}"
                                  'modules-unpushed-to-upstream
                                  "@{upstream}..HEAD"))

    (define (magit-insert-modules-unpushed-to-pushremote)
      "Insert sections for modules that haven't been pushed to the push-remote."
      (magit--insert-modules-logs "Modules unpushed to @{push}"
                                  'modules-unpushed-to-pushremote
                                  "@{push}..HEAD"))

    (define (magit--insert-modules-logs heading type range)
      "For internal use, don't add to a hook."
      (when-let* ((_ (not (magit-ignore-submodules-p)))
                  (modules (magit-list-module-paths)))
        (magit-insert-section ((eval type) #f #t)
          (string-match "\\`\\(.+\\) \\([^ ]+\\)\\'" heading)
          (magit-insert-heading
           (propertize (match-str 1 heading)
                       'font-lock-face 'magit-section-heading)
           " "
           (propertize (match-str 2 heading)
                       'font-lock-face 'magit-branch-remote)
           ":")
          (dolist (module modules)
            (when-let*
                ((default-directory (expand-file-name module))
                 (_ (file-exists-p (expand-file-name ".git")))
                 (all-tags " ")
                 (lines (mapcar (lambda (line)
                                  (let* ((parts (split-string line "\f"))
                                         (rev (car parts))
                                         (msg (cadr parts))
                                         (tags (car (cddr parts)))
                                         (tags (and (not (equal? tags ""))
                                                    (magit-format-ref-labels tags))))
                                    (set! all-tags (concat all-tags tags))
                                    (list rev msg tags)))
                                (magit-git-lines
                                 "-c" "push.default=current"
                                 "log" "--format=%h%x0c%s%x0c%D"
                                 "--decorate=full" "--decorate-refs=refs/tags/"
                                 range)))
                 (count (%length lines))
                 (_ (> count 0)))
              (magit-insert-section
                  (list 'module module #t ':range range)
                (magit-insert-heading count
                  (propertize module 'font-lock-face 'magit-diff-file-heading)
                  (and (not (equal? all-tags " ")) all-tags))
                (dolist (entry lines)
                  (let ((rev (car entry)) (msg (cadr entry)) (tags (caddr entry)))
                    (magit-insert-section (list 'module-commit rev #t)
                      (insert (propertize rev 'font-lock-face 'magit-hash) " "
                              (if tags (concat tags " ") "")
                              (magit-log--wash-summary msg) "\n")))))))
          (magit-cancel-section 'if-empty)
          (insert #\newline))))

    ;;----------------------------------------------------------------
    ;; List - `:648-720'
    ;;----------------------------------------------------------------

    (define-command (magit-list-submodules)
      "Display a list of the current repository's populated submodules."
      (interactive '())
      (magit-submodule-list-setup (*magit-submodule-list-columns*)))

    (defvar-keymap magit-submodule-list-mode-map
      :doc "Local keymap for Magit-Submodule-List mode buffers."
      :parent magit-repolist-mode-map)

    (define-derived-mode (magit-submodule-list-mode magit-repolist-mode
                          "Modules" magit-submodule-list-mode-map
                          magit-submodule-list-mode-hook)
      "Major mode for browsing a list of Git submodules."
      :interactive #f
      (set!tabulated-list-revert-hook
       (list magit-submodule-list-refresh #t)))

    (define (magit-submodule-list-setup columns . rest)
      (let ((predicate (and (pair? rest) (car rest))))
        (magit-display-buffer
         (or (magit-get-mode-buffer 'magit-submodule-list-mode)
             (magit-generate-new-buffer 'magit-submodule-list-mode)))
        (magit-submodule-list-mode)
        (set!magit-repolist-columns columns (current-buffer))
        (when predicate
          (set-buffer-local-value! (current-buffer)
                                   'magit-submodule-list-predicate predicate))
        ;; The repos port keeps the sort key in a parameter (Emacs has a
        ;; buffer-local); bind it around the setup - a named departure.
        (parameterize ((*magit-repolist-sort-key*
                        (*magit-submodule-list-sort-key*)))
          (magit-repolist-setup-1))
        (magit-submodule-list-refresh)))

    (define (magit-submodule-list-refresh)
      (set!tabulated-list-entries
       (seq-keep magit-submodule--format-module (magit-list-module-paths)))
      (message "Listing submodules...")
      (tabulated-list-init-header)
      (tabulated-list-print #t)
      (message "Listing submodules...done"))

    (define (magit-submodule--format-module module)
      (and (funcall (buffer-local-value (current-buffer)
                                        'magit-submodule-list-predicate
                                        (*magit-submodule-list-predicate*))
                    module)
           (let ((default-directory
                  (expand-file-name (file-name-as-directory module))))
             (list default-directory
                   (list->vector
                    (mapcar
                     (lambda (spec)
                       (let* ((title (car spec))
                              (width (cadr spec))
                              (fn (car (cddr spec)))
                              (props (car (cdr (cddr spec)))))
                         (or (and (or (file-exists-p ".git")
                                      (and
                                       (symbol? fn)
                                       (get fn 'magit-submodule-support-unpopulated)))
                                  (funcall fn (append
                                               (list (list ':path module)
                                                     (list ':title title)
                                                     (list ':width width))
                                               props)))
                             "")))
                     (magit-repolist-columns)))))))

    (put 'magit-modulelist-column-path 'magit-submodule-support-unpopulated #t)
    (put 'magit-repolist-column-path 'magit-submodule-support-unpopulated #t)
    (put 'magit-repolist-column-branch 'magit-submodule-support-unpopulated #t)

    (define (magit-submodule-list-module-populated-p module)
      "Return t if MODULE is populated, nil otherwise."
      (file-exists-p
       (expand-file-name (concat (file-name-as-directory module) ".git"))))

    (define (magit-modulelist-column-path spec)
      "Insert the relative path of the submodule."
      (let ((path (cadr (assq ':path spec))))
        (or (run-hook-with-args-until-success
             magit-submodule-list-format-path-functions path)
            path)))

    ;;----------------------------------------------------------------
    ;; Utilities - `:722-766'
    ;;----------------------------------------------------------------

    (define (magit-submodule--maybe-reuse-gitdir name path)
      (let ((gitdir (convert-standard-filename
                     (expand-file-name (concat "modules/" name)
                                       (magit-gitdir)))))
        (when (and (file-exists-p gitdir)
                   (not (file-exists-p path)))
          (pcase (read-char-choice
                  (concat
                   gitdir " already exists.\n"
                   "Type [u] to use the existing gitdir and create the working tree\n"
                   "     [r] to rename the existing gitdir and clone again\n"
                   "     [t] to trash the existing gitdir and clone again\n"
                   "   [C-g] to abort ")
                  (list #\u #\r #\t))
            (#\u (magit-submodule--restore-worktree (expand-file-name path)
                                                    gitdir))
            (#\r (rename-file gitdir (concat gitdir "-"
                                             (format-time-string "%F-%T"))))
            (#\t (delete-directory gitdir #t #t))))))

    (define (magit-submodule--restore-worktree worktree gitdir)
      (make-directory worktree #t)
      (with-temp-file (expand-file-name ".git" worktree)
        (insert "gitdir: " (file-relative-name gitdir worktree) "\n"))
      (let ((default-directory worktree))
        (magit-call-git "reset" "--hard" "HEAD" "--")))

    ;;----------------------------------------------------------------
    ;; The option standards that name late definitions
    ;;----------------------------------------------------------------

    (magit-module-sections-hook
     (list magit-insert-modules-overview
           magit-insert-modules-unpulled-from-upstream
           magit-insert-modules-unpulled-from-pushremote
           magit-insert-modules-unpushed-to-upstream
           magit-insert-modules-unpushed-to-pushremote))

    (magit-submodule-list-mode-hook '())

    (*magit-submodule-list-columns*
     (list (list "Path" 25 magit-modulelist-column-path '())
           (list "Version" 25 magit-repolist-column-version
                 '((:sort magit-repolist-version<)))
           (list "Branch" 20 magit-repolist-column-branch '())
           (list "B<P" 3 magit-repolist-column-unpulled-from-pushremote
                 '((:right-align t) (:sort <)))
           (list "B<U" 3 magit-repolist-column-unpulled-from-upstream
                 '((:right-align t) (:sort <)))
           (list "B>P" 3 magit-repolist-column-unpushed-to-pushremote
                 '((:right-align t) (:sort <)))
           (list "B>U" 3 magit-repolist-column-unpushed-to-upstream
                 '((:right-align t) (:sort <)))
           (list "S" 3 magit-repolist-column-stashes
                 '((:right-align t) (:sort <)))
           (list "B" 3 magit-repolist-column-branches
                 '((:right-align t) (:sort <))))))
)
