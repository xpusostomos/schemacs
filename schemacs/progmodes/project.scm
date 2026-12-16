(define-library (schemacs progmodes project)
  ;; GNU Emacs's `lisp/progmodes/project.el' (version 0.12.0), ported in
  ;; the file's order.
  ;;
  ;; **Named seams and gaps** (the full VC subsystem, xref, grep and
  ;; fileloop/generator are separate libraries, each unported in whole):
  ;;
  ;;   * `vc', `vc-git' and `vc-hg' are partial ports that provide the
  ;;     minimal backend interface this file's VC-aware project uses
  ;;     (see `(schemacs vc vc)`'s header);
  ;;   * `xref-show-xrefs' and `xref-matches-in-files' are reached through
  ;;     `*project--xref-show-xrefs-function*` and
  ;;     `*project--xref-matches-in-files-function*`; xref.el is not
  ;;     ported beyond the pure `xref--find-ignores-arguments`;
  ;;   * `project-search` and `project-query-replace-regexp` wait on
  ;;     `generator.el` and `fileloop.el`; `project--files-safe` signals,
  ;;     and the two commands are their own named gaps;
  ;;   * `project-eshell` signals through `*project--eshell-function*`
  ;;     (eshell.el is not ported);
  ;;   * `project-list-buffers-ibuffer` signals (ibuffer is not ported);
  ;;   * `tags-table-list` is `etags.el`'s and not ported, so
  ;;     `project-vc-external-roots-function`'s default has no tags
  ;;     tables to return;
  ;;   * `project-mode-line-map`'s click binding names
  ;;     `menu-bar-project-item`, imported from `(schemacs menu-bar)`
  ;;     (Emacs preloads menu-bar, so it is already defined there; here
  ;;     the import loads it).
  ;;
  ;; Representation conventions: `defcustom` options are `define-custom`
  ;; parameters with the tree's stars and are read by calling; dynamic
  ;; variables (let-bound by Emacs) are parameters; buffer-local
  ;; `defvar-local` variables are parameter + accessor pair; histories
  ;; are `<history>` records. `project-find-functions` is the hook
  ;; parameter `*project-find-functions*`; `project-current-directory-override`
  ;; is a parameter with a buffer-local accessor pair (project-switch-project
  ;; sets it per buffer).

  (import
    (scheme base)
    (scheme char)
    (only (guile) caddr cdddr cadddr cddddr eval-when
          hash-ref hash-set! hash-for-each)
    (only (schemacs custom) define-custom custom--getter)
    (only (schemacs core eieio)
          cl-defgeneric cl-defmethod register-eieio-context-reader!)
    (only (schemacs core seq) seq-filter seq-some seq-every-p seq-find)
    (only (schemacs core pcase) pcase-let pcase-lambda)
    (only (schemacs core subr-x) when-let* if-let* and-let*)
    (only (schemacs core derived) derived-mode-p provided-mode-derived-p)
    (only (schemacs core warnings) warn)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core cl-seq) cl-remove-if cl-find-if)
    (only (schemacs core byte-run) define-obsolete-variable-alias)
    (only (schemacs core pp) pp)
    (only (schemacs data) /= string-to-number symbolp functionp default-value)
    (only (schemacs character) characterp)
    (only (schemacs casefiddle) downcase)
    (only (schemacs print) *print-length* *print-level*)
    (only (schemacs core syntax-macros) unwind-protect while-e)
    (only (schemacs fns)
          mapcar mapcan mapconcat concat nth nthcdr rassoc %length identity
          string-search symbol-name nconc sort line-number-at-pos
          make-hash-table gethash puthash delete)
    (only (schemacs subr)
          add-hook remove-hook run-hook-with-args-until-success kbd
          alist-get string-prefix-p string-suffix-p split-string
          with-temp-buffer apply-partially delete-dups delq remove
          string-trim-left string-trim-right version< version<=
          assoc-default shell-quote-argument user-error add-to-history
          car-safe delete-consecutive-dups)
    (only (schemacs buffer)
          current-buffer buffer-list buffer-name get-buffer
          get-buffer-create generate-new-buffer-name other-buffer
          with-current-buffer buffer-local-value set-buffer-local-value!
          local-variable-p kill-local-variable call-with-buffer-local
          default-directory set!buffer-default-directory major-mode
          buffer-file-name)
    (only (schemacs editfns)
          point point-min point-max goto-char save-excursion
          line-beginning-position forward-line widen save-restriction
          message buffer-string buffer-substring
          buffer-substring-no-properties format format-message insert
          propertize ngettext with-output-to-string *inhibit-message*)
    (only (schemacs fileio)
          expand-file-name file-name-as-directory directory-file-name
          file-name-directory file-name-nondirectory file-name-absolute-p
          file-name-concat directory-name-p file-exists-p file-directory-p
          file-regular-p file-symlink-p)
    (only (schemacs files)
          abbreviate-file-name file-relative-name file-in-directory-p
          file-equal-p locate-user-emacs-file directory-files-recursively
          read-file-name read-directory-name find-file find-file-noselect
          write-region insert-file-contents file-name-quote
          file-name-quoted-p file-name-unquote file-local-name
          save-some-buffers
          save-some-buffers-root find-file-existing
          *save-some-buffers-root-project-function*
          dir-locals-file *enable-dir-local-variables* hack-dir-local-variables
          file-local-variables-alist locate-dominating-file
          file-name-parent-directory *enable-local-variables*
          keyboard-escape-quit kill-buffer wildcard-to-regexp)
    (only (schemacs diredc) directory-files)
    (only (schemacs xdisp)
          file-remote-p format-mode-line register-mode-line-variable!)
    (only (schemacs window)
          display-buffer display-buffer--same-window-action
          display-buffer-other-frame other-window-prefix other-frame-prefix
          switch-to-buffer pop-to-buffer with-current-buffer-window
          quit-restore-window with-selected-window
          *switch-to-buffer-obey-display-actions*
          *display-buffer-overriding-action*)
    (only (schemacs frame) window-live-p)
    (only (schemacs minibuf)
          *history-add-new-input* *read-buffer-completion-ignore-case*
          all-completions *completion-ignore-case* try-completion)
    (only (schemacs minibuffer)
          completing-read minibuffer-with-setup-hook
          minibuffer-default-add-function set!minibuffer-default-add-function
          format-prompt make<history> history? history-entries
          set!history-entries file-name-history
          *read-file-name-completion-ignore-case* completion-table-merge
          complete-with-action *minibuffer-completion-table*
          *minibuffer-completion-predicate*
          confirm-nonexistent-file-or-buffer yes-or-no-p
          define-completion-category shell-command async-shell-command
          execute-extended-command)
    (only (schemacs replace) read-regexp query-replace-read-args)
    (only (schemacs command)
          define-command current-prefix-arg call-interactively
          called-interactively? prefix-numeric-value)
    (only (schemacs keyboard)
          read-key-sequence read-key-sequence-vector key-binding
          set-transient-map *overriding-local-map*
          *overriding-terminal-local-map* where-is-internal)
    (only (schemacs keymap)
          make-sparse-keymap define-key lookup-key map-keymap
          set-keymap-parent make-composed-keymap current-global-map
          *default-keymap* key-description)
    (only (schemacs simple)
          *non-essential* *this-command* *last-command* keyboard-quit
          string-empty-p prefix-command-preserve-state)
    (only (schemacs help) help-key-description)
    (only (schemacs buff-menu)
          list-buffers-noselect Buffer-menu-show-internal
          Buffer-menu-files-only)
    (only (schemacs dired) dired dired-current-directory
          *dired-project-root-function*)
    (only (schemacs comint) comint-check-proc)
    (only (schemacs shell) shell)
    (only (schemacs progmodes compile)
          compile recompile *compilation-buffer-name-function*
          *compilation-directory* compilation-directory)
    (only (schemacs vc vc)
          *vc-handled-backends* *vc-directory-exclusion-list*
          vc-file-prop-obarray vc-file-getprop vc-file-setprop
          vc-call-backend vc-responsible-backend vc-dir
          register-vc-backend-function! register-vc-default-function!)
    (only (schemacs vc vc-git)
          *vc-git-use-literal-pathspecs* vc-git--program-version
          vc-git-command)
    (only (schemacs vc vc-hg) vc-hg-command)
    (only (schemacs progmodes grep)
          grep-find-ignored-files grep-read-files grep-regexp-history)
    (only (schemacs progmodes xref) xref--find-ignores-arguments)
    (only (schemacs find-cmd) *find-program*)
    (only (schemacs process) process-file-shell-command)
    (only (schemacs env) *process-environment*)
    (only (schemacs lread) read-from-string)
    (only (schemacs thingatpt) thing-at-point)
    (only (schemacs textprop) get-text-property)
    (only (schemacs search) string-match-p regexp-quote string-match
          looking-at re-search-forward re-search-backward search-forward
          match-string-no-properties match-beginning match-end)
    (only (schemacs timefns) float-time)
    (only (schemacs eval) funcall)
    (only (schemacs uniquify) uniquify-get-unique-names
          uniquify-buffer-name-style)
    (only (schemacs cus-edit) customize-dirlocals)
    (only (schemacs files-x) *files-x-project-root-function*)
    (only (schemacs menu-bar) menu-bar-project-item)
    (only (schemacs symbol-props) get put)
    (only (schemacs version) emacs-major-version))

  (export
   *project-find-functions* project-current *project-prompter*
   project-current-directory-override set!project-current-directory-override
   *project-current-directory-override*
   project-root project-roots project-external-roots project-name
   project-ignores project-files project-buffers
   project--file-completion-table project--find-in-directory
   project-current-directory-override
   *project--within-roots-fallback*
   *project-files-relative-names* project-files-relative-names
   project--files-in-directory project--remote-file-names
   project--dir-ignores project--value-in-dir project--read-dir-locals
   project--get-cached project--set-cached project--clear-cache
   project-try-vc project-try-vc--search project--submodule-p
   project-vc--backend vc-default-project-list-files
   vc-git-project-list-files vc-hg-project-list-files
   project--vc-ignores project--vc-merge-submodules-p
   project--git-submodules project-combine-directories
   project-subtract-directories
   project-vc-backend-markers-alist project-vc-cache-timeout
   project-vc-external-roots-function project-vc-non-essential-cache-timeout
   *project-vc-ignores* *project-vc-merge-submodules*
   *project-vc-include-untracked* *project-vc-name*
   *project-vc-extra-root-markers*
   project-prefix-map project-other-window-map project-other-frame-map
   project-other-window-command project-other-frame-command
   project-other-tab-command
   project--other-place-command project--other-place-prefix
   *project--xref-show-xrefs-function* *project--xref-matches-in-files-function*
   project-find-regexp project-or-external-find-regexp
   project--find-regexp-in-files project--read-regexp
   project-regexp-history-variable
   *project--fileloop-initialize-search-function*
   *project--fileloop-initialize-replace-function*
   *project--fileloop-continue-function*
   project-find-file project-root-find-file project-or-external-find-file
   project-find-file-in project--find-default-from
   *project-read-file-name-function* *project-file-history-behavior*
   project--read-file-cpd-relative project--read-file-absolute
   project--read-file-name project--completing-read-strict
   project--transplant-file-name
   *project-find-matching-buffer-function* project-find-matching-file-or-directory
   project-change-to-matching-directory project-find-matching-buffer
   project-find-dir project-dired project-vc-dir project-customize-dirlocals
   *project--eshell-function* project-shell project-eshell
   project-async-shell-command project-shell-command
   project--files-safe project-search project-query-replace-regexp
   project-prefixed-buffer-name *project-compilation-buffer-name-function*
   project-compile project-recompile
   *project-ignore-buffer-conditions* *project-prune-zombie-projects*
   project-prune-zombies-default project--buffer-check project--buffers-to-kill
   *project-buffers-viewer* project-list-buffers
   project-list-buffers-buffer-menu project-list-buffers-ibuffer
   project--read-project-buffer project-switch-to-buffer
   project-display-buffer project-display-buffer-other-frame
   project--buffers-completion-table
   *project-kill-buffer-conditions* *project-kill-buffers-display-buffer-list*
   project-kill-buffers project-save-some-buffers
   *project-list-file* *project-list-exclude* project--list
   project--read-project-list project--ensure-read-project-list
   project--write-project-list project--remember-dir project-remember-project
   project--remove-from-project-list project-forget-project
   *project--dir-history* *project--name-history*
   project-prompt-project-dir project-prompt-project-name
   project-known-project-roots project-read-project
   project-execute-extended-command project-any-command
   project-prefix-or-any-command project-remember-projects-under
   project--delete-zombie-projects project-forget-zombie-projects
   project-forget-projects-under
   *project-switch-commands* *project-switch-use-entire-map*
   *project-key-prompt-style* project--keymap-prompt project--menu-prompt
   project--switch-project-command project-switch-project
   project-uniquify-dirname-transform
   *project-mode-line* project-mode-line-map project-mode-line-face
   project-mode-line-format
   project-mode-line-format-construct)

  (begin

    (define-obsolete-variable-alias
      'project-current-inhibit-prompt
      'project-current-directory-override
      "29.1")

    (define *project-find-functions* (make-parameter '()))
    ;; ^ GNU Emacs's `project-find-functions' (`project.el:190`). The
    ;; default is installed after `project-try-vc` is defined.

    (define *project-current-directory-override* (make-parameter 'unset))
    (define (project-current-directory-override)
      "Value to use instead of `default-directory' when detecting the project."
      (let ((override (*project-current-directory-override*)))
        (if (not (eq? override 'unset))
            override
            (let ((b (current-buffer)))
              (if (and b (local-variable-p
                          'project-current-directory-override b))
                  (buffer-local-value b 'project-current-directory-override #f)
                  #f)))))
    (define (set!project-current-directory-override value)
      (set-buffer-local-value! (current-buffer)
                               'project-current-directory-override value))

    (define-custom *project-prompter* #f
      "Function to call to prompt for a project."
      :type '(choice (const :tag "Prompt for a project directory"
                            project-prompt-project-dir)
                     (const :tag "Prompt for a project name"
                            project-prompt-project-name)
                     (function :tag "Custom function" nil))
      :group 'project :version "31.1")

    (define (project-current . args)
      "Return the project instance in DIRECTORY, defaulting to `default-directory'."
      (let ((maybe-prompt (if (pair? args) (car args) #f))
            (directory (if (and (pair? args) (pair? (cdr args)))
                           (cadr args) #f)))
        (unless directory
          (set! directory (or (project-current-directory-override)
                              (default-directory))))
        (parameterize ((*non-essential* (not maybe-prompt)))
          (let ((pr (project--find-in-directory directory)))
          (cond
           (pr pr)
           ((and (not (project-current-directory-override)) maybe-prompt)
            (let ((prompter (*project-prompter*)))
              (set! directory
                    (if (string? maybe-prompt)
                        (prompter maybe-prompt)
                        (prompter))))
            (set! pr (project--find-in-directory directory)))
           (else #f))
          (when maybe-prompt
            (if pr
                (project-remember-project pr)
                (begin
                  (project--remove-from-project-list
                   (abbreviate-file-name directory)
                   "Project `%s' not found; removed from list")
                  (set! pr (cons 'transient directory)))))
          pr))))

    (define (project--find-in-directory dir)
      ;; `condition-case` here catches only `permission-denied`; this
      ;; tree's one error type makes any error in a backend behave that
      ;; way, which is a departure named in DEPARTURES.md.
      (guard (e (else #f))
        (run-hook-with-args-until-success *project-find-functions* dir)))

    (define *project--within-roots-fallback* (make-parameter #f))
    ;; ^ GNU Emacs's `project--within-roots-fallback' (`project.el:295`).

    (eval-when (expand load eval)
      (register-eieio-context-reader!
       'project--within-roots-fallback
       (lambda () (*project--within-roots-fallback*))))

    (cl-defgeneric project-root (project)
      "Return root directory of the current project.")

    (cl-defmethod project-root (project
                                &context (project--within-roots-fallback
                                          (eql #f)))
      (car (project-roots project)))

    (cl-defgeneric project-roots (project)
      "Return the list containing the current project root."
      (parameterize ((*project--within-roots-fallback* #t))
        (list (project-root project))))

    (cl-defgeneric project-external-roots (_project)
      "Return the list of external roots for PROJECT."
      #f)

    (cl-defgeneric project-name (project)
      "A human-readable name for the PROJECT."
      (file-name-nondirectory (directory-file-name (project-root project))))

    (cl-defgeneric project-ignores (_project dir)
      "Return the list of glob patterns to ignore inside DIR."
      (nconc
       (mapcar (lambda (d) (concat d "/")) (*vc-directory-exclusion-list*))
       (grep-find-ignored-files dir)))

    (define (project--file-completion-table all-files)
      (project--completion-table-with-category all-files 'project-file))

    (define (project--completion-table-with-category table category)
      (lambda (string pred action)
        (cond
         ((eq? action 'metadata)
          (cons 'metadata (list (cons 'category category))))
         (else
          (complete-with-action action table string pred)))))

    (cl-defmethod project-root ((project (head transient)))
      (cdr project))

    (define *project-files-relative-names* (make-parameter #f))
    (define (project-files-relative-names)
      (*project-files-relative-names*))

    (cl-defgeneric project-files (project &optional dirs)
      "Return a list of files in directories DIRS in PROJECT."
      (mapcan
       (lambda (dir)
         (project--files-in-directory dir (project--dir-ignores project dir)))
       (or dirs (list (project-root project)))))

    (define (project--files-in-directory dir ignores . rest)
      (let ((files (and (pair? rest) (car rest))))
        (let* ((dir (file-name-as-directory dir))
               (localdir (file-name-unquote
                          (file-local-name (expand-file-name dir))))
               (command (format "%s -L . %s -type f %s -print0"
                                (*find-program*)
                                (xref--find-ignores-arguments ignores "./")
                                (if files
                                    (concat (shell-quote-argument "(")
                                            " -name "
                                            (mapconcat
                                             shell-quote-argument
                                             (split-string files)
                                             " -o -name ")
                                            " "
                                            (shell-quote-argument ")"))
                                    "")))
               (res '()))
          (call-with-buffer-local
           'default-directory dir
           (lambda ()
             (with-temp-buffer
               (let ((status (process-file-shell-command command #f #t))
                     (pt (point-min)))
                 (unless (and (integer? status) (= status 0))
                   (goto-char (point-min))
                   (if (and (not (eqv? status 127))
                            (search-forward "Permission denied\n" #f #t))
                       (let ((end (- (point) 1)))
                         (re-search-backward "\\`\\|\0")
                         (error "File listing failed: ~a"
                                (buffer-substring (+ (point) 1) end)))
                       (error "File listing failed: ~a" (buffer-string))))
                 (goto-char pt)
                 (while-e (search-forward "\0" #f #t)
                   (set! res (cons (buffer-substring-no-properties
                                    (+ pt 2) (- (point) 1))
                                   res))
                   (set! pt (point)))))))
          (if (project-files-relative-names)
              (sort (reverse res) string<?)
              (project--remote-file-names
               (mapcar (lambda (s) (concat localdir s))
                       (sort (reverse res) string<?)))))))

    (define (project--remote-file-names local-files)
      "Return LOCAL-FILES as if they were on the system of `default-directory'."
      (let ((remote-id (file-remote-p (default-directory))))
        (if (not remote-id)
            (if (file-name-quoted-p (default-directory))
                (mapcar file-name-quote local-files)
                local-files)
            (mapcar (lambda (file) (concat remote-id file))
                    local-files))))

    (cl-defgeneric project-buffers (project)
      "Return the list of all live buffers that belong to PROJECT."
      (let ((root (expand-file-name (file-name-as-directory (project-root project))))
            (bufs '()))
        (for-each
         (lambda (buf)
           (let ((dir (buffer-local-value buf 'default-directory #f)))
             (when (and dir (string-prefix-p root (expand-file-name dir)))
               (set! bufs (cons buf bufs)))))
         (buffer-list))
        (reverse bufs)))

    ;;----------------------------------------------------------------
    ;; VC-aware project backend - `project.el`'s `project-vc` group
    ;;----------------------------------------------------------------

    (define-custom *project-vc-ignores* '()
      "List of patterns to add to `project-ignores'.

Only global or directory-local values are supported. And directory-local
values will be applied to the corresponding directory subtrees."
      :type '(repeat string))

    (define-custom *project-vc-merge-submodules* #t
      "Non-nil to consider submodules part of the parent project.

After changing this variable (using Customize or .dir-locals.el)
you might have to restart Emacs to see the effect."
      :type 'boolean :version "28.1")

    (define-custom *project-vc-include-untracked* #t
      "When non-nil, the VC-aware project backend includes untracked files."
      :type 'boolean :version "29.1")

    (define-custom *project-vc-name* #f
      "When non-nil, the name of the current VC-aware project.

The best way to change the value a VC-aware project reports as
its name, is by setting this in .dir-locals.el."
      :type '(choice (const :tag "Default to the base name" nil)
                     (string :tag "Custom name"))
      :version "29.1")

    (define-custom *project-vc-extra-root-markers* '()
      "List of additional markers to signal project roots.

A marker is either a base file name or a glob pattern for such."
      :type '(repeat string) :version "29.1")

    (define project-vc-external-roots-function (lambda () '()))
    (set! project-vc-external-roots-function project-vc-external-roots-function)
    ;; ^ GNU Emacs's `project-vc-external-roots-function' (`project.el:456`),
    ;; default `(lambda () tags-table-list)`. `tags-table-list` is
    ;; `etags.el`'s and not ported; a user can set this variable.

    (define project-vc-backend-markers-alist
      '((Git . ".git")
        (Hg . ".hg")
        (Bzr . ".bzr")
        (SVN . ".svn")
        (DARCS . "_darcs")
        (Fossil . ".fslckout")
        (Got . ".got")))
    (set! project-vc-backend-markers-alist project-vc-backend-markers-alist)

    (define project-vc-cache-timeout
      '((file-remote-p . #f) (always . 2)))
    (set! project-vc-cache-timeout project-vc-cache-timeout)

    (define project-vc-non-essential-cache-timeout
      '((file-remote-p . #f) (always . 300)))
    (set! project-vc-non-essential-cache-timeout
          project-vc-non-essential-cache-timeout)

    (define (%project-callable fn)
      (cond ((procedure? fn) fn)
            ((eq? fn 'file-remote-p) file-remote-p)
            ((eq? fn 'always) (lambda (dir) #t))
            ((eq? fn 'identity) identity)
            ((eq? fn 'project-prune-zombies-default)
             project-prune-zombies-default)
            (else #f)))

    (define (project--get-cached dir key timeout)
      (let ((cached (vc-file-getprop dir key))
            (current-time (float-time)))
        (if (and (pair? cached) (number? (cdr cached))
                 (let ((timeout
                        (cond
                         ((number? timeout) timeout)
                         ((list? timeout)
                          (let ((pair
                                 (seq-find
                                  (lambda (pair)
                                    (let ((fn (%project-callable (car pair))))
                                      (and fn (fn dir))))
                                  timeout)))
                            (and pair (cdr pair))))
                         (else #f))))
                   (or (not timeout)
                       (< (- current-time (cdr cached)) timeout))))
            (car cached)
            #f)))

    (define (project--set-cached dir key value)
      (vc-file-setprop dir key (cons value (float-time))))

    (define (project--clear-cache)
      (hash-for-each
       (lambda (file al)
         (let ((pruned
                (let loop ((rest al) (acc '()))
                  (cond ((null? rest) (reverse acc))
                        ((memq (caar rest) '(project-vc project-vc-dir-locals))
                         (loop (cdr rest) acc))
                        (else (loop (cdr rest) (cons (car rest) acc)))))))
           (hash-set! vc-file-prop-obarray file pruned)))
       vc-file-prop-obarray))

    (define (project-try-vc dir)
      "Returns a project value corresponding to DIR from the VC-aware backend.

The value is cached, and depending on whether MAYBE-PROMPT was non-nil
in the `project-current' call, the timeout is determined by
`project-vc-cache-timeout' or `project-vc-non-essential-cache-timeout'."
      (let* ((timeout (if (*non-essential*)
                          project-vc-non-essential-cache-timeout
                          project-vc-cache-timeout))
             (cached (project--get-cached dir 'project-vc timeout)))
        (if (eq? cached 'none)
            #f
            (or cached
                (let ((res (project-try-vc--search dir timeout)))
                  (project--set-cached dir 'project-vc (or res 'none))
                  res)))))

    (define (project-try-vc--search dir timeout)
      (let* ((backend-markers
              (delete
               #f
               (mapcar
                (lambda (b)
                  (assoc-default b project-vc-backend-markers-alist))
                (*vc-handled-backends*))))
             (markers (append backend-markers
                              (project--value-in-dir
                               'project-vc-extra-root-markers
                               dir timeout)))
             (marker-re
              (concat "\\`"
                      (mapconcat
                       (lambda (m) (format "\\(%s\\)" (wildcard-to-regexp m)))
                       markers "\\|")
                      "\\'"))
             (last-matches #f)
             (root
              (locate-dominating-file
               dir
               (lambda (d)
                 (set! last-matches
                       (guard (e (else #f))
                         (directory-files d #f marker-re #t)))
                 (and (pair? last-matches) last-matches))))
             (backend
              (cl-find-if
               (lambda (b)
                 (member (assoc-default b project-vc-backend-markers-alist)
                         last-matches))
               (*vc-handled-backends*)))
             (project #f))
        (while-e (and root
                    (eq? backend 'Git)
                    (project--vc-merge-submodules-p root timeout)
                    (project--submodule-p root))
          (let* ((parent (file-name-directory (directory-file-name root))))
            (set! root (vc-call-backend 'Git 'root parent))))
        (when root
          (when (not backend)
            (let ((parent (parameterize ((*project-vc-extra-root-markers* '())
                                         (*enable-dir-local-variables* #f))
                            (project-try-vc--search root timeout))))
              (and parent (set! backend (nth 1 parent)))))
          (set! project (list 'vc backend root))
          project)))

    (define (project--submodule-p root)
      (let* ((gitfile (expand-file-name ".git" root)))
        (cond
         ((file-directory-p gitfile) #f)
         ((with-temp-buffer
            (insert-file-contents gitfile)
            (goto-char (point-min))
            (looking-at "gitdir: .+/\\.git/\\(worktrees/.*\\)?modules/"))
          #t)
         (else #f))))

    (cl-defmethod project-root ((project (head vc)))
      (nth 2 project))

    (cl-defmethod project-external-roots ((project (head vc)))
      (project-subtract-directories
       (project-combine-directories
        (mapcar
         file-name-as-directory
         (funcall project-vc-external-roots-function)))
       (list (project-root project))))

    (define (project-vc--backend project dir)
      (if (file-in-directory-p dir (nth 2 project))
          (cadr project)
          (vc-responsible-backend dir 'no-error)))

    (cl-defmethod project-files ((project (head vc)) &optional dirs)
      (mapcan
       (lambda (dir)
         (let ((ignores (project--value-in-dir 'project-vc-ignores dir #f))
               (backend (project-vc--backend project dir)))
           (if backend
               (vc-call-backend backend 'project-list-files dir ignores)
               (project--files-in-directory
                dir (append ignores (project-ignores #f #f))))))
       (or dirs
           (list (project-root project)))))

    (define (vc-default-project-list-files backend dir extra-ignores)
      (project--files-in-directory
       dir
       (project--vc-ignores dir backend extra-ignores)))

    (define (vc-git-project-list-files dir extra-ignores)
      (if (not (or (not extra-ignores)
                   (version<= "2.13" (vc-git--program-version))))
          (vc-default-project-list-files 'Git dir extra-ignores)
          (call-with-buffer-local
           'default-directory (expand-file-name (file-name-as-directory dir))
           (lambda ()
          (parameterize ((*vc-git-use-literal-pathspecs* #f))
          (let* ((include-untracked (project--value-in-dir
                                     'project-vc-include-untracked
                                     dir #f))
                 (submodules (project--git-submodules))
                 (gitver (vc-git--program-version))
                 (dedup (and (version<= "2.31" gitver) '("--deduplicate")))
                 (args (append '("-z" "-c" "--exclude-standard")
                               (if (and (<= 31 emacs-major-version)
                                        (version<= "2.35" gitver))
                                   '("--sparse")
                                   '())
                               (if include-untracked '("-o") '())
                               (or dedup '())))
                 (files #f))
            (when extra-ignores
              (set! args
                    (append args
                            (cons "--"
                                  (mapcar
                                   (lambda (i)
                                     (format
                                      ":(exclude,glob,top)%s"
                                      (if (string-match-p "\\*\\*" i)
                                          i
                                          (if (string-prefix-p "./" i)
                                              (substring i 2)
                                              (let ((i (concat "**/" i)))
                                                (if (string-suffix-p "/" i)
                                                    (concat i "**")
                                                    i))))))
                                   extra-ignores)))))
            (set! files
                  (delq #f
                        (mapcar
                         (lambda (file)
                           (unless (or (member file submodules)
                                       (directory-name-p file))
                             (if (*project-files-relative-names*)
                                 file
                                 (concat (default-directory) file))))
                         (split-string
                          (with-output-to-string
                            (apply vc-git-command (current-buffer) 0 #f
                                   "ls-files" args))
                          "\0" #t))))
            (when (project--vc-merge-submodules-p (default-directory) #f)
              (let ((sub-files
                     (mapcar
                      (lambda (module)
                        (when (file-directory-p module)
                          (let ((sub-files
                                 (vc-git-project-list-files
                                  (concat (default-directory) module)
                                  extra-ignores)))
                            (if (*project-files-relative-names*)
                                (mapcar (lambda (file)
                                          (concat (file-name-as-directory module)
                                                  file))
                                        sub-files)
                                sub-files))))
                      submodules)))
                (set! files (apply nconc files sub-files))))
            (if dedup files (delete-consecutive-dups files))))))))

    (define (vc-hg-project-list-files dir extra-ignores)
      (call-with-buffer-local
       'default-directory (expand-file-name (file-name-as-directory dir))
       (lambda ()
      (let* ((include-untracked (project--value-in-dir
                                 'project-vc-include-untracked
                                 dir #f))
             (args (list (concat "-mcard" (and include-untracked "u"))
                         "--no-status"
                         "-0"))
             (files #f))
        (when extra-ignores
          (set! args (nconc args
                            (mapcan
                             (lambda (i) (list "--exclude" i))
                             extra-ignores))))
        (with-temp-buffer
          (apply vc-hg-command #t 0 "." "status" args)
          (set! files (split-string (buffer-string) "\0" #t))
          (unless (*project-files-relative-names*)
            (set! files (mapcar
                         (lambda (s) (concat (default-directory) s))
                         files)))
          files)))))

    (define (project--vc-merge-submodules-p dir timeout)
      (project--value-in-dir
       'project-vc-merge-submodules
       dir
       timeout))

    (define (project--git-submodules)
      (guard (e (else '()))
        (with-temp-buffer
          (insert-file-contents ".gitmodules")
          (let loop ((res '()))
            (goto-char (point-min))
            (while-e (re-search-forward "^[ \t]*path *= *\\(.+\\)" #f #t)
              (set! res (cons (match-string-no-properties 1) res)))
            (reverse res)))))

    (cl-defmethod project-ignores ((project (head vc)) dir)
      (project--vc-ignores dir
                           (project-vc--backend project dir)
                           (project--value-in-dir 'project-vc-ignores dir #f)))

    (define (project--vc-ignores dir backend extra-ignores)
      (append
       (if backend
         (delq
          #f
          (mapcar
           (lambda (entry)
             (cond
              ((char=? #\! (string-ref entry 0)) #f)
              ((string-match "\\(/\\)[^/]" entry)
               (if (= (match-beginning 0) 0)
                   (replace-match-substring entry 1 "./" #t)
                   (concat "./" entry)))
              (else entry)))
           (vc-call-backend backend 'ignore-completion-table dir)))
         '())
       (or extra-ignores '())
       (mapcar
        (lambda (dir) (concat dir "/"))
        (*vc-directory-exclusion-list*))))

    (define (replace-match-substring string group replacement literal)
      ;; The `(replace-match "./" t t ENTRY 1)` call: replace group GROUP
      ;; of the match already made in ENTRY with REPLACEMENT.
      (let* ((mb (match-beginning group))
             (me (match-end group)))
        (concat (substring string 0 mb) replacement (substring string me))))

    (define (project-combine-directories . lists-of-dirs)
      (let* ((dirs (sort
                    (mapcar
                     (lambda (dir)
                       (file-name-as-directory (expand-file-name dir)))
                     (apply append lists-of-dirs))
                    string<?))
             (out '()))
        ;; Delete subdirectories from the list, and non-existing.
        (let loop ((rest dirs))
          (cond
           ((null? rest) (reverse out))
           ((file-exists-p (car rest))
            (if (and (pair? out)
                     (string-prefix-p (car out) (car rest)))
                (loop (cdr rest))
                (begin (set! out (cons (car rest) out))
                       (loop (cdr rest)))))
           (else (loop (cdr rest)))))))

    (define (project-subtract-directories files dirs)
      (let loop ((rest files) (acc '()))
        (cond
         ((null? rest) (reverse acc))
         ((cl-find-if (lambda (d) (file-in-directory-p (car rest) d)) dirs)
          (loop (cdr rest) acc))
         (else (loop (cdr rest) (cons (car rest) acc))))))

    (define (%custom-default-of symbol)
      ;; Emacs's `(default-value VAR)` for a `define-custom` variable:
      ;; its parameter's current value. A starred option is tried first.
      (let* ((starred (string->symbol
                       (string-append "*" (symbol->string symbol) "*")))
             (cell (or (get starred 'custom-reader)
                       (get symbol 'custom-reader))))
        (if cell
            (cell (if (get starred 'custom-reader) starred symbol))
            (default-value symbol))))

    (define (project--value-in-dir var dir timeout)
      (let* ((locals
              (and *enable-dir-local-variables*
                   (let ((cached (project--get-cached
                                  dir 'project-vc-dir-locals timeout)))
                     (if (eq? cached 'none)
                         #f
                         (or cached
                             (let ((res (project--read-dir-locals dir)))
                               (project--set-cached
                                dir 'project-vc-dir-locals (or res 'none))
                               res))))))
             (cell (and (pair? locals) (assq var locals))))
        (if cell
            (cdr cell)
            (%custom-default-of var))))

    (define (project--read-dir-locals dir)
      (with-temp-buffer
        (set-buffer-local-value! (current-buffer) 'default-directory
                                 (file-name-as-directory dir))
        (parameterize ((*enable-local-variables* ':all))
          (hack-dir-local-variables))
        (file-local-variables-alist)))

    (cl-defmethod project-buffers ((project (head vc)))
      (let* ((root (expand-file-name (file-name-as-directory (project-root project))))
             (modules (if (or (project--vc-merge-submodules-p root #f)
                              (guard (e (else #f))
                                (project--submodule-p root)))
                          '()
                          (mapcar
                           (lambda (m) (format "%s%s/" root m))
                           (project--git-submodules))))
             (bufs '()))
        (for-each
         (lambda (buf)
           (let ((dd (buffer-local-value buf 'default-directory #f)))
             (when dd
               (set! dd (expand-file-name dd))
               (when (and (string-prefix-p root dd)
                          (not (cl-find-if (lambda (module) (string-prefix-p module dd))
                                           (or modules '()))))
                 (set! bufs (cons buf bufs))))))
         (buffer-list))
        (reverse bufs)))

    (cl-defmethod project-name ((project (head vc)))
      (or (project--value-in-dir 'project-vc-name (project-root project) #f)
          (cl-call-next-method)))

    ;;----------------------------------------------------------------
    ;; Project commands - `project.el`'s `;;; Project commands`
    ;;----------------------------------------------------------------

    (define project-prefix-map
      (let ((map (make-sparse-keymap)))
        (define-key map "!" 'project-shell-command)
        (define-key map "&" 'project-async-shell-command)
        (define-key map "f" 'project-find-file)
        (define-key map "F" 'project-or-external-find-file)
        (define-key map "b" 'project-switch-to-buffer)
        (define-key map "s" 'project-shell)
        (define-key map "d" 'project-find-dir)
        (define-key map "D" 'project-dired)
        (define-key map "v" 'project-vc-dir)
        (define-key map "c" 'project-compile)
        (define-key map "e" 'project-eshell)
        (define-key map "k" 'project-kill-buffers)
        (define-key map "p" 'project-switch-project)
        (define-key map "g" 'project-find-regexp)
        (define-key map "G" 'project-or-external-find-regexp)
        (define-key map "r" 'project-query-replace-regexp)
        (define-key map "x" 'project-execute-extended-command)
        (define-key map "o" 'project-any-command)
        (define-key map (string (integer->char 2)) 'project-list-buffers)
        (define-key map (string (integer->char 24) #\s) 'project-save-some-buffers)
        map))
    ;; "Keymap for project commands."

    (define project-other-window-map
      (let ((map (make-sparse-keymap)))
        (define-key map (string (integer->char 15)) 'project-display-buffer)
        map))
    ;; "Keymap for project commands that display buffers in other windows."

    (define project-other-frame-map
      (let ((map (make-sparse-keymap)))
        (define-key map (string (integer->char 15)) 'project-display-buffer-other-frame)
        map))
    ;; "Keymap for project commands that display buffers in other frames."

    (define (project--other-place-command action . map-arg)
      (let* ((map (if (pair? map-arg) (car map-arg) #f))
             (key (read-key-sequence-vector #f #t))
             (place-cmd (lookup-key map key))
             (generic-cmd (lookup-key project-prefix-map key)))
        (parameterize ((*switch-to-buffer-obey-display-actions* #t)
                       (*display-buffer-overriding-action*
                        (if place-cmd #f action)))
          (if-let* ((cmd (or place-cmd generic-cmd)))
              (call-interactively cmd)
              (user-error "~a is undefined" (key-description key))))))

    (define (project--other-place-prefix place . extra)
      (unless (member place '(window frame tab))
        (error "Invalid place: ~a" place))
      (prefix-command-preserve-state)
      (parameterize ((*inhibit-message* #t))
        ((if (eq? place 'window)
             other-window-prefix
             (if (eq? place 'frame) other-frame-prefix #f))))
      (message "Display next project command buffer in a new %s..." place)
      (set-transient-map (if (pair? extra)
                             (make-composed-keymap project-prefix-map (car extra))
                             project-prefix-map)
                         #f #f))

    (define-command (project-other-window-command)
      "Run project command, displaying resultant buffer in another window.

The following commands are available:

\\{project-prefix-map}
\\{project-other-window-map}"
      (interactive)
      (if (< emacs-major-version 30)
          (project--other-place-command
           '((display-buffer-pop-up-window)
             (inhibit-same-window . #t))
           project-other-window-map)
          (project--other-place-prefix 'window project-other-window-map)))

    (define-command (project-other-frame-command)
      "Run project command, displaying resultant buffer in another frame.

The following commands are available:

\\{project-prefix-map}
\\{project-other-frame-map}"
      (interactive)
      (if (< emacs-major-version 30)
          (project--other-place-command
           '((display-buffer-pop-up-frame))
           project-other-frame-map)
          (project--other-place-prefix 'frame project-other-frame-map)))

    (define-command (project-other-tab-command)
      "Run project command, displaying resultant buffer in a new tab.

The following commands are available:

\\{project-prefix-map}"
      (interactive)
      (if (< emacs-major-version 30)
          (project--other-place-command '((display-buffer-in-new-tab)))
          (project--other-place-prefix 'tab)))

    ;;----------------------------------------------------------------
    ;; Seams for the unported packages the regexp/file commands use.
    ;;----------------------------------------------------------------

    (define *project--xref-show-xrefs-function* (make-parameter #f))
    (define *project--xref-matches-in-files-function* (make-parameter #f))
    (define *project--fileloop-initialize-search-function* (make-parameter #f))
    (define *project--fileloop-initialize-replace-function* (make-parameter #f))
    (define *project--fileloop-continue-function* (make-parameter #f))

    (define (project--history-record hist)
      (cond ((history? hist) hist)
            ((eq? hist 'grep-regexp-history) grep-regexp-history)
            ((eq? hist 'file-name-history) file-name-history)
            ((symbol? hist) (make<history> '()))
            (else hist)))

    (define (project--find-regexp-in-files regexp files)
      (unless (pair? files)
        (user-error "Empty file list"))
      (let ((fn (*project--xref-matches-in-files-function*)))
        (unless fn
          (error "xref-matches-in-files is not ported"))
        (let ((xrefs (fn regexp files)))
          (if (or (not xrefs) (null? xrefs))
              (user-error "No matches for: ~a" regexp)
              xrefs))))

    (define project-regexp-history-variable 'grep-regexp-history)
    (set! project-regexp-history-variable project-regexp-history-variable)

    (define (project--read-regexp)
      (let ((sym (thing-at-point 'symbol #t)))
        (read-regexp "Find regexp" (and sym (regexp-quote sym))
                     (project--history-record project-regexp-history-variable))))

    (define-command (project-find-regexp regexp)
      "Find all matches for REGEXP in the current project's roots.
With \\[universal-argument] prefix, you can specify the directory
to search in, and the file name pattern to search for.  The
pattern may use abbreviations defined in `grep-files-aliases',
e.g. entering `ch' is equivalent to `*.[ch]'.  As whitespace
triggers completion when entering a pattern, including it
requires quoting, e.g. `\\[quoted-insert]<space>'."
      (interactive (list (project--read-regexp)))
      (let* ((caller-dir (default-directory))
             (pr (project-current #t))
             (root (project-root pr)))
        (call-with-buffer-local
         'default-directory root
         (lambda ()
           (let* ((files
                   (parameterize ((*project-files-relative-names* #t))
                     (if (not (current-prefix-arg))
                         (project-files pr)
                         (let* ((dir (read-directory-name "Base directory: "
                                                          caller-dir #f #t)))
                           (set-buffer-local-value!
                            (current-buffer) 'default-directory
                            (file-name-as-directory dir))
                           (project--files-in-directory
                            dir #f (grep-read-files regexp))))))
                  (fn (*project--xref-show-xrefs-function*)))
             (unless fn
               (error "xref-show-xrefs is not ported"))
             (fn (apply-partially project--find-regexp-in-files regexp files)
                 #f))))))

    (define (project--dir-ignores project dir)
      (let ((root (project-root project)))
        (if (not (file-in-directory-p dir root))
            (project-ignores #f #f)
            (let ((ignores (project-ignores project root)))
              (if (file-equal-p root dir)
                  ignores
                  (cl-remove-if (lambda (str) (string-prefix-p "./" str))
                                ignores))))))

    (define-command (project-or-external-find-regexp regexp)
      "Find all matches for REGEXP in the project roots or external roots."
      (interactive (list (project--read-regexp)))
      (let* ((pr (project-current #t))
             (root (project-root pr)))
        (call-with-buffer-local
         'default-directory root
         (lambda ()
           (let ((files (project-files pr (cons root (project-external-roots pr))))
                 (fn (*project--xref-show-xrefs-function*)))
             (unless fn
               (error "xref-show-xrefs is not ported"))
             (fn (apply-partially project--find-regexp-in-files regexp files)
                 #f))))))

    (define (project--find-default-from filename project)
      "Ensure FILENAME is in PROJECT.

Usually, just return FILENAME.  But if
`project-current-directory-override' is set, adjust it to be
relative to PROJECT instead.

This supports using a relative file name from the current buffer
when switching projects with `project-switch-project' and then
using a command like `project-find-file'."
      (if-let* ((filename-proj (and (project-current-directory-override)
                                    (project-current #f (default-directory)))))
          (concat (file-name-as-directory (project-root project))
                  (file-relative-name filename (project-root filename-proj)))
          filename))

    (define-command (project-root-find-file filename)
      "Edit file FILENAME.

Interactively, prompt for FILENAME, defaulting to the root directory of
the current project."
      (interactive (list (read-file-name "Find file in root: "
                                         (project-root (project-current #t)) #f
                                         (confirm-nonexistent-file-or-buffer))))
      (find-file filename #t))

    (define-command (project-find-file . args)
      "Visit a file (with completion) in the current project.

The filename at point (determined by `thing-at-point'), if any,
is available as part of \"future history\".  If none, the current
buffer's file name is used.

If INCLUDE-ALL is non-nil, or with prefix argument when called
interactively, include all files under the project root, except
for VCS directories listed in `vc-directory-exclusion-list'."
      (interactive (list (current-prefix-arg)))
      (let* ((include-all (if (pair? args) (car args) #f))
             (pr (project-current #t))
             (root (project-root pr))
             (dirs (list root)))
        (parameterize ((*project-files-relative-names* #t))
          (project-find-file-in
           (delq #f (list (and (buffer-file-name)
                               (project--find-default-from (buffer-file-name) pr))
                          (thing-at-point 'filename)))
           dirs pr include-all))))

    (define-command (project-or-external-find-file . args)
      "Visit a file (with completion) in the current project or external roots.

The filename at point (determined by `thing-at-point'), if any,
is available as part of \"future history\".  If none, the current
buffer's file name is used.

If INCLUDE-ALL is non-nil, or with prefix argument when called
interactively, include all files under the project root, except
for VCS directories listed in `vc-directory-exclusion-list'."
      (interactive (list (current-prefix-arg)))
      (let* ((include-all (if (pair? args) (car args) #f))
             (pr (project-current #t))
             (dirs (cons (project-root pr) (project-external-roots pr))))
        (parameterize ((*project-file-history-behavior* #t))
          (project-find-file-in
           (delq #f (list (and (buffer-file-name)
                               (project--find-default-from (buffer-file-name) pr))
                          (thing-at-point 'filename)))
           dirs pr include-all))))

    (define-custom *project-read-file-name-function* #f
      "Function to call to read a file name from a list.
For the arguments list, see `project--read-file-cpd-relative'."
      :type '(choice (const :tag "Read with completion from relative file names"
                            project--read-file-cpd-relative)
                     (const :tag "Read with completion from file names"
                            project--read-file-absolute)
                     (function :tag "Custom function" nil))
      :group 'project :version "27.1")

    (define-custom *project-file-history-behavior* #t
      "If `relativize', entries in `file-name-history' are adjusted."
      :type '(choice (const :tag "Default behavior" t)
                     (const :tag "Adjust to be relative to current" relativize))
      :group 'project :version "30.1")

    (define (project--transplant-file-name filename project)
      (let ((old-root (get-text-property 0 'project filename)))
        (when old-root
          (expand-file-name
           (file-relative-name filename old-root)
           (project-root project)))))

    (define (project--read-file-cpd-relative prompt
                                            all-files . rest)
      (let* ((predicate (and (pair? rest) (car rest)))
             (hist (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (mb-default (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)) (caddr rest)))
             (common-parent-directory
              (let ((common-prefix (try-completion "" all-files)))
                (if (and (string? common-prefix)
                         (> (string-length common-prefix) 0))
                    (file-name-directory common-prefix)
                    #f)))
             (cpd-length (if common-parent-directory
                             (string-length common-parent-directory)
                             0))
             (common-parent-directory
              (if (file-name-absolute-p (car all-files))
                  common-parent-directory
                  (concat (default-directory)
                          (or common-parent-directory ""))))
             (prompt (if (and (zero? cpd-length)
                              (pair? all-files)
                              (file-name-absolute-p (car all-files)))
                         prompt
                         (concat prompt (format " in %s" common-parent-directory))))
             (substrings (mapcar (lambda (s) (substring s cpd-length)) all-files))
             (new-collection (project--file-completion-table substrings))
             (relname (project--completing-read-strict prompt
                                                       new-collection
                                                       predicate
                                                       hist mb-default
                                                       (unless (equal? common-parent-directory "")
                                                         common-parent-directory)))
             (absname (expand-file-name relname (or common-parent-directory
                                                    (default-directory)))))
        absname))

    (define (project--read-file-absolute prompt
                                         all-files . rest)
      (let* ((predicate (and (pair? rest) (car rest)))
             (hist (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (mb-default (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)) (caddr rest)))
             (names-absolute (file-name-absolute-p (car all-files)))
             (new-prompt (if names-absolute
                             prompt
                             (concat prompt " in " (default-directory))))
             (ct (project--file-completion-table all-files))
             (file
              (project--completing-read-strict new-prompt
                                               ct
                                               predicate
                                               hist mb-default
                                               (unless names-absolute
                                                 (default-directory)))))
        (unless (file-name-absolute-p file)
          (set! file (expand-file-name file)))
        file))

    (define (project--read-file-name project prompt
                                     all-files . rest)
      "Call `project-read-file-name-function' with appropriate history.

Depending on `project-file-history-behavior', entries are made
project-relative where possible."
      (let* ((predicate (and (pair? rest) (car rest)))
             (hist (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (mb-default (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)) (caddr rest)))
             (hist-record (project--history-record hist))
             (saved-entries (history-entries hist-record))
             (add-new (*history-add-new-input*)))
        (unless (pair? all-files)
          (user-error "Empty file list"))
        (let ((file
               (parameterize ((*history-add-new-input* #f))
                 (when (eq? (*project-file-history-behavior*) 'relativize)
                   (set!history-entries
                    hist-record
                    (mapcar
                     (lambda (f)
                       (or (project--transplant-file-name f project) f))
                     saved-entries)))
                 (let ((fn (or (*project-read-file-name-function*)
                               project--read-file-cpd-relative)))
                   (fn prompt all-files predicate hist mb-default)))))
          (set!history-entries hist-record saved-entries)
          (when (and hist add-new)
            (set!history-entries
             hist-record
             (add-to-history (history-entries hist-record)
                             (propertize file 'project (project-root project)))))
          file)))

    (define (project-find-file-in suggested-filename dirs project . rest)
      (let* ((include-all (and (pair? rest) (car rest)))
             (vc-dirs-ignores (mapcar
                               (lambda (dir) (concat dir "/"))
                               (and include-all
                                    (*vc-directory-exclusion-list*))))
             (all-files
              (if include-all
                  (mapcan
                   (lambda (dir)
                     (project--files-in-directory dir vc-dirs-ignores))
                   dirs)
                  (project-files project dirs)))
             (root (project-root project)))
        (call-with-buffer-local
         'default-directory root
         (lambda ()
           (parameterize ((*completion-ignore-case*
                           (*read-file-name-completion-ignore-case*)))
             (let ((file (project--read-file-name
                          project "Find file"
                          all-files #f 'file-name-history
                          suggested-filename)))
               (if (string-empty-p file)
                   (user-error "You didn't specify the file")
                   (find-file file))))))))

    (define *project-find-matching-buffer-function* (make-parameter #f))

    (define-command (project-find-matching-buffer)
      "Switch to a matching buffer in another project."
      (interactive)
      (let ((pr (project-current)))
        (apply (or (*project-find-matching-buffer-function*)
                   project-find-matching-file-or-directory)
               (if (project-current-directory-override)
                   (let ((override #f))
                     (parameterize ((*project-current-directory-override* override))
                       (list (project-current #t) pr)))
                   (list pr (project-read-project))))))

    (define (project-find-matching-file-or-directory current-project mirror-project)
      (let* ((line (line-number-at-pos #f #t))
             (dirp (not (buffer-file-name)))
             (mirror-root (project-root mirror-project))
             (relative-name
              (file-relative-name (cond ((derived-mode-p 'dired-mode)
                                         (dired-current-directory))
                                        ((buffer-file-name))
                                        (else (default-directory)))
                                  (project-root current-project)))
             (mirror-name (expand-file-name relative-name mirror-root))
             (orig-mirror-name mirror-name))
        (while-e (not (if dirp (file-directory-p mirror-name)
                        (file-exists-p mirror-name)))
          (set! mirror-name (directory-file-name
                             (file-name-parent-directory mirror-name)))
          (unless (file-in-directory-p mirror-name mirror-root)
            (user-error "`~a' not found in `~a'" relative-name mirror-root)))
        (find-file mirror-name)
        (save-restriction
          (widen)
          (goto-char (point-min))
          (forward-line (- line 1)))
        (unless (equal? mirror-name orig-mirror-name)
          (message "`%s' not found; visiting `%s' instead"
                   (abbreviate-file-name orig-mirror-name)
                   (abbreviate-file-name (if (file-directory-p mirror-name)
                                             (file-name-as-directory mirror-name)
                                             mirror-name))))))

    (define (project-change-to-matching-directory current-project mirror-project)
      (let* ((mirror-root (project-root mirror-project))
             (relative-name (file-relative-name (default-directory)
                                                (project-root current-project)))
             (mirror-name (expand-file-name relative-name mirror-root)))
        (if (file-directory-p mirror-name)
            (begin
              (set-buffer-local-value! (current-buffer) 'default-directory mirror-name)
              (message "Default directory changed to `%s'"
                       (set! mirror-name (default-directory)))
              mirror-name)
            (user-error "`~a' not found in `~a'" relative-name mirror-root))))

    (define (project--completing-read-strict prompt
                                            collection . rest)
      (let* ((predicate (and (pair? rest) (car rest)))
             (hist (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (mb-default (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)) (caddr rest)))
             (common-parent-directory
              (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                   (pair? (cdddr rest)) (cadddr rest)))
             (mb-default-list
              (mapcar (lambda (x)
                        (if (and common-parent-directory x
                                 (file-name-absolute-p x))
                            (file-relative-name x common-parent-directory)
                            x))
                      (if (list? mb-default)
                          mb-default
                          (list mb-default))))
             (abs-cpd (expand-file-name (or common-parent-directory "")))
             (abs-cpd-length (string-length abs-cpd))
             (hist-record (project--history-record hist))
             (saved-entries (and hist-record (history-entries hist-record))))
        (when (and hist-record common-parent-directory)
          (set!history-entries
           hist-record
           (mapcan
            (lambda (s)
              (let ((s (expand-file-name s)))
                (and (string-prefix-p abs-cpd s)
                     (not (eq? abs-cpd-length (string-length s)))
                     (list (substring s abs-cpd-length)))))
            saved-entries)))
        (let ((default-add
               (lambda ()
                 (let ((def mb-default-list))
                   (let* ((all (all-completions "" (*minibuffer-completion-table*)
                                                (*minibuffer-completion-predicate*))))
                     (if (or (not def) (list? def))
                         (append (or def '()) all)
                         (cons def (delete def all))))))))
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (parameterize ((*non-essential* #t))
                (minibuffer-with-setup-hook
                 (lambda ()
                   (set!minibuffer-default-add-function default-add))
                 (lambda ()
                   (completing-read (format "%s: " prompt)
                                    collection predicate 'confirm
                                    #f
                                    hist-record)))))
            (lambda ()
              (when hist-record
                (set!history-entries hist-record saved-entries)))))))

    (define-command (project-find-dir)
      "Start Dired in a directory inside the current project.

The current buffer's `default-directory' is available as part of
\"future history\"."
      (interactive)
      (let* ((project (project-current #t))
             (root (project-root project)))
        (call-with-buffer-local
         'default-directory root
         (lambda ()
           (parameterize ((*project-files-relative-names* #t)
                          (*completion-ignore-case*
                           (*read-file-name-completion-ignore-case*)))
             (let* ((all-files (project-files project))
                    (all-dirs (cons "./"
                                    (delq #f
                                          (delete-dups
                                           (mapcar file-name-directory all-files)))))
                    (dir (project--read-file-name
                          project "Dired"
                          all-dirs
                          #f 'file-name-history
                          (and (default-directory)
                               (project--find-default-from (default-directory)
                                                           project)))))
               (dired dir)))))))

    (define-command (project-dired)
      "Start Dired in the current project's root."
      (interactive)
      (dired (project-root (project-current #t))))

    (define-command (project-vc-dir)
      "Run VC-Dir in the current project's root."
      (interactive)
      (vc-dir (project-root (project-current #t))))

    (define-command (project-customize-dirlocals)
      "Run `customize-dirlocals' in current project's root."
      (interactive)
      (customize-dirlocals
       (expand-file-name ".dir-locals.el"
                         (project-root (project-current #t)))))

    (define-command (project-shell)
      "Start an inferior shell in the current project's root directory.
If a buffer already exists for running a shell in the project's root,
switch to it.  Otherwise, create a new shell buffer.
With \\[universal-argument] prefix arg, create a new inferior shell buffer even
if one already exists.
With numeric prefix arg, switch to the session with that number, or
create it if it doesn't already exist."
      (interactive)
      (let* ((root (project-root (project-current #t)))
             (base-name (project-prefixed-buffer-name "shell"))
             (shell-buffer-name
              (cond ((number? (current-prefix-arg))
                     (format "%s<%d>" base-name (current-prefix-arg)))
                    ((current-prefix-arg)
                     (generate-new-buffer-name base-name))
                    (else base-name)))
             (shell-buffer (get-buffer shell-buffer-name)))
        (call-with-buffer-local
         'default-directory root
         (lambda ()
           (if (and shell-buffer (not (current-prefix-arg)))
               (if (comint-check-proc shell-buffer)
                   (pop-to-buffer shell-buffer
                                  (append display-buffer--same-window-action
                                          '((category . comint))))
                   (shell shell-buffer))
               (shell shell-buffer-name))))))

    (define *project--eshell-function* (make-parameter #f))

    (define-command (project-eshell)
      "Start Eshell in the current project's root directory.
If a buffer already exists for running Eshell in the project's root,
switch to it.  Otherwise, create a new Eshell buffer.
With \\[universal-argument] prefix arg, create a new Eshell buffer even
if one already exists.
With numeric prefix arg, switch to the session with that number, or
create it if it doesn't already exist."
      (interactive)
      (let ((fn (*project--eshell-function*)))
        (if fn
            (let ((root (project-root (project-current #t))))
              (call-with-buffer-local
               'default-directory root
               (lambda ()
                 (fn (project-prefixed-buffer-name "eshell")
                     (current-prefix-arg)))))
            (error "eshell is not ported"))))

    (define-command (project-async-shell-command)
      "Run `async-shell-command' in the current project's root directory."
      (interactive)
      (let ((root (project-root (project-current #t))))
        (call-with-buffer-local
         'default-directory root
         (lambda () (call-interactively async-shell-command)))))

    (define-command (project-shell-command)
      "Run `shell-command' in the current project's root directory."
      (interactive)
      (let ((root (project-root (project-current #t))))
        (call-with-buffer-local
         'default-directory root
         (lambda () (call-interactively shell-command)))))

    (define (project--files-safe)
      (error "generator is not ported"))

    (define-command (project-search regexp)
      "Search for REGEXP in all the files of the project.
Stops when a match is found.
To continue searching for the next match, use the
command \\[fileloop-continue]."
      (interactive "sSearch (regexp): ")
      (let ((init (*project--fileloop-initialize-search-function*))
            (cont (*project--fileloop-continue-function*)))
        (unless (and init cont) (error "fileloop is not ported"))
        (init regexp (project--files-safe) 'default)
        (cont)))

    (define-command (project-query-replace-regexp from to)
      "Query-replace REGEXP in all the files of the project."
      (interactive
       (let ((query-replace-read-from-regexp-default #f))
         (let* ((args (query-replace-read-args "Query replace (regexp)" #t #t))
                (from (car args))
                (to (cadr args)))
           (list from to))))
      (let ((init (*project--fileloop-initialize-replace-function*))
            (cont (*project--fileloop-continue-function*)))
        (unless (and init cont) (error "fileloop is not ported"))
        (init from to (project--files-safe) 'default)
        (cont)))

    (define (project-prefixed-buffer-name mode)
      (concat "*"
              (if-let* ((proj (project-current #f)))
                  (project-name proj)
                  (file-name-nondirectory
                   (directory-file-name (default-directory))))
              "-"
              (downcase mode)
              "*"))

    (define-custom *project-compilation-buffer-name-function* #f
      "Function to compute the name of a project compilation buffer.
If non-nil, it overrides `compilation-buffer-name-function' for
`project-compile'."
      :version "28.1" :group 'project
      :type '(choice (const :tag "Default" nil)
                     (const :tag "Prefixed with project name"
                            project-prefixed-buffer-name)
                     (function :tag "Custom function")))

    (define-command (project-compile)
      "Run `compile' in the project root."
      (interactive)
      (let* ((root (project-root (project-current #t)))
             (orig-current-buffer
              (and (derived-mode-p 'vc-compilation-mode)
                   (local-variable-p 'compile-command (current-buffer))
                   (current-buffer))))
        (call-with-buffer-local
         'default-directory root
         (lambda ()
           (parameterize ((*compilation-buffer-name-function*
                           (or (*project-compilation-buffer-name-function*)
                               (*compilation-buffer-name-function*))))
             (call-interactively compile))))))

    (define-command (project-recompile . args)
      "Run `recompile' in the project root with an appropriate buffer."
      (interactive (list (current-prefix-arg)))
      (let* ((edit-command (and (pair? args) (car args)))
             (root (project-root (project-current #t))))
        (call-with-buffer-local
         'default-directory root
         (lambda ()
           (parameterize ((*compilation-buffer-name-function*
                           (or (*project-compilation-buffer-name-function*)
                               (*compilation-buffer-name-function*)))
                          (*compilation-directory* root))
             (recompile edit-command))))))

    (define-custom *project-ignore-buffer-conditions* '()
      "List of conditions to filter the buffers to be switched to.
If any of these conditions are satisfied for a buffer in the
current project, `project-switch-to-buffer',
`project-display-buffer' and `project-display-buffer-other-frame'
ignore it.
See the doc string of `project-kill-buffer-conditions' for the
general form of conditions."
      :type '(repeat (choice regexp function symbol)) :version "29.1"
      :group 'project)

    (define-custom *project-prune-zombie-projects*
      '((prompt . project-prune-zombies-default))
      "Remove automatically from project list the projects that were removed."
      :type 'alist :version "31.1" :group 'project)

    (define (project-prune-zombies-default project)
      "Default function used in `project-prune-zombie-projects'.
Return non-nil if PROJECT is not a remote project."
      (not (file-remote-p project)))

    (define (project--buffers-completion-table buffers)
      (lambda (string pred action)
        (cond
         ((eq? action 'metadata)
          '(metadata . ((category . project-buffer)
                        (cycle-sort-function . identity))))
         ((and (eq? action #t)
               (string-empty-p string))
          (let* ((all (complete-with-action action buffers string pred))
                 (non-internal (cl-remove-if (lambda (b)
                                               (char=? (string-ref b 0)
                                                       #\space))
                                             all)))
            (if (null? non-internal)
                all
                non-internal)))
         (else
          (complete-with-action action buffers string pred)))))

    (define-completion-category 'project-buffer '(buffer)
      "Completion category for buffers in a given project.")

    (define (project--read-project-buffer)
      (let* ((pr (project-current #t))
             (current-buffer (current-buffer))
             (other-buffer (other-buffer current-buffer))
             (buffers (project-buffers pr))
             (predicate
              (lambda (buffer)
                (set! buffer (cdr buffer))
                (and (memq buffer buffers)
                     (not (project--buffer-check
                           buffer (*project-ignore-buffer-conditions*))))))
             (buffers-alist
              (if (and (procedure? uniquify-get-unique-names)
                       (uniquify-buffer-name-style))
                  (mapcar
                   (lambda (name)
                     (cons name
                           (get-text-property 0 'uniquify-orig-buffer
                                              (or name ""))))
                   (uniquify-get-unique-names buffers))
                  (mapcar
                   (lambda (buf) (cons (buffer-name buf) buf))
                   buffers)))
             (other-name
              (when (funcall predicate (cons #f other-buffer))
                (let ((cell (rassoc other-buffer buffers-alist)))
                  (and cell (car cell)))))
             (prompt (format-prompt "Switch to buffer" other-name))
             (result
              (completing-read
               prompt
               (project--buffers-completion-table buffers-alist)
               predicate #f #f #f
               other-name))
             (buffer (or (assoc-default result buffers-alist)
                         result)))
        (if (or (get-buffer buffer)
                (file-in-directory-p (default-directory) (project-root pr)))
            buffer
            (let ((root (project-root pr)))
              (call-with-buffer-local
               'default-directory root
               (lambda () (get-buffer-create buffer)))))))

    (define-command (project-switch-to-buffer buffer-or-name)
      "Display buffer BUFFER-OR-NAME in the selected window.
When called interactively, prompts for a buffer belonging to the
current project.  Two buffers belong to the same project if their
project instances, as reported by `project-current' in each
buffer, are identical."
      (interactive (list (project--read-project-buffer)))
      (switch-to-buffer buffer-or-name))

    (define-command (project-display-buffer buffer-or-name)
      "Display BUFFER-OR-NAME in some window, without selecting it."
      (interactive (list (project--read-project-buffer)))
      (display-buffer buffer-or-name))

    (define-command (project-display-buffer-other-frame buffer-or-name)
      "Display BUFFER-OR-NAME preferably in another frame."
      (interactive (list (project--read-project-buffer)))
      (display-buffer-other-frame buffer-or-name))

    (define-custom *project-buffers-viewer* 'project-list-buffers-buffer-menu
      "Function to use in `project-list-buffers' to render the list."
      :group 'project :version "30.1"
      :type 'symbol)

    (define (%project-buffers-viewer-of viewer)
      (cond ((procedure? viewer) viewer)
            ((eq? viewer 'project-list-buffers-buffer-menu)
             project-list-buffers-buffer-menu)
            ((eq? viewer 'project-list-buffers-ibuffer)
             project-list-buffers-ibuffer)
            (else (error "Invalid `project-buffers-viewer': ~a" viewer))))

    (define-command (project-list-buffers . args)
      "Display a list of project buffers.
The list is displayed in a buffer named \"*Buffer List*\".

By default, all project buffers are listed except those whose names
start with a space (which are for internal use).  With prefix argument
ARG, show only buffers that are visiting files."
      (interactive (list (current-prefix-arg)))
      (let* ((arg (and (pair? args) (car args)))
             (pr (project-current #t))
             (viewer (*project-buffers-viewer*)))
        (funcall (%project-buffers-viewer-of viewer) pr arg)))

    (define (project-list-buffers-buffer-menu project . rest)
      "List buffers for PROJECT in Buffer-menu mode.
If FILES-ONLY is non-nil, only show the file-visiting buffers."
      (let ((files-only (and (pair? rest) (car rest)))
            (buffer-list-function
             (lambda ()
               (seq-filter
                (lambda (buffer)
                  (let ((name (buffer-name buffer))
                        (file (buffer-file-name buffer)))
                    (and (or (Buffer-menu-show-internal)
                             (not (string=? (substring name 0 1) " "))
                             file)
                         (not (eq? buffer (current-buffer)))
                         (or file (not (Buffer-menu-files-only)))))
                  )
                (project-buffers project)))))
        (display-buffer
         (list-buffers-noselect files-only buffer-list-function))))

    (define (project-list-buffers-ibuffer project . rest)
      "List buffers for PROJECT using Ibuffer.
If FILES-ONLY is non-nil, only show the file-visiting buffers."
      (error "ibuffer is not ported"))

    (*project-buffers-viewer* project-list-buffers-buffer-menu)

    (define-custom *project-kill-buffer-conditions*
      (list buffer-file-name
            '(and
              (major-mode . fundamental-mode)
              "\\`[^ ]")
            '(and (derived-mode . special-mode)
                  (not (major-mode . help-mode))
                  (not (derived-mode . gnus-mode)))
            '(derived-mode . compilation-mode)
            '(derived-mode . dired-mode)
            '(derived-mode . diff-mode)
            '(derived-mode . comint-mode)
            '(derived-mode . eshell-mode)
            '(derived-mode . change-log-mode))
      "List of conditions to kill buffers related to a project.
This list is used by `project-kill-buffers'."
      :type '(repeat (choice regexp function symbol)) :version "29.1"
      :group 'project)

    (define-custom *project-kill-buffers-display-buffer-list* #f
      "Non-nil to display list of buffers to kill before killing project buffers.
Used by `project-kill-buffers'."
      :type 'boolean :version "29.1" :group 'project)

    (define (project--buffer-check buf conditions)
      "Check if buffer BUF matches any element of the list CONDITIONS."
      (let loop ((rest conditions))
        (cond
         ((null? rest) #f)
         ((let ((c (car rest)))
            (cond
             ((string? c) (string-match-p c (buffer-name buf)))
             ((procedure? c) (c buf))
             ((and (symbol? c) (eq? c 'buffer-file-name))
              (buffer-file-name buf))
             ((eq? (car-safe c) 'major-mode)
              (eq? (major-mode buf) (cdr c)))
             ((eq? (car-safe c) 'derived-mode)
              (provided-mode-derived-p
               (major-mode buf)
               (cdr c)))
             ((eq? (car-safe c) 'not)
              (not (project--buffer-check buf (cdr c))))
             ((eq? (car-safe c) 'or)
              (project--buffer-check buf (cdr c)))
             ((eq? (car-safe c) 'and)
              (seq-every-p
               (lambda (x) (project--buffer-check buf (list x)))
               (cdr c)))
             (else #f)))
          #t)
         (else (loop (cdr rest))))))

    (define (project--buffers-to-kill pr)
      (let loop ((bs (project-buffers pr)) (acc '()))
        (cond
         ((null? bs) acc)
         ((project--buffer-check (car bs) (*project-kill-buffer-conditions*))
          (loop (cdr bs) (cons (car bs) acc)))
         (else (loop (cdr bs) acc)))))

    (define-command (project-kill-buffers . args)
      "Kill the buffers belonging to the current project."
      (interactive)
      (let* ((no-confirm (and (pair? args) (car args)))
             (project (and (pair? args) (pair? (cdr args)) (cadr args)))
             (pr (or project (project-current #t)))
             (bufs (project--buffers-to-kill pr))
             (query-user
              (lambda ()
                (yes-or-no-p
                 (format "Kill %d buffers in %s? "
                         (length bufs)
                         (project-name pr))))))
        (cond (no-confirm
               (for-each kill-buffer bufs))
              ((null? bufs)
               (message "No buffers to kill"))
              ((*project-kill-buffers-display-buffer-list*)
               (let ((action
                      (list
                       (list 'display-buffer--maybe-at-bottom
                             (cons 'dedicated #t)
                             (cons 'window-height 'fit-window-to-buffer)
                             (cons 'preserve-size (cons #f #t))
                             (cons 'body-function
                                   (lambda (_window)
                                     (list-buffers-noselect #f bufs)))))))
                 (when (with-current-buffer-window
                           (get-buffer-create "*Buffer List*")
                           action
                           (lambda (window _value)
                             (with-selected-window window
                               (unwind-protect
                                   (funcall query-user)
                                 (when (window-live-p window)
                                   (quit-restore-window window 'kill)))))
                           #f)
                   (for-each kill-buffer bufs))))
              (else
               (when (funcall query-user)
                 (for-each kill-buffer bufs))))))

    (define-command (project-save-some-buffers arg)
      "Like `save-some-buffers', but only for this project's buffers."
      (interactive (list (current-prefix-arg)))
      (save-some-buffers arg (save-some-buffers-root)))

    ;;----------------------------------------------------------------
    ;; Project list
    ;;----------------------------------------------------------------

    (define-custom *project-list-file*
      (locate-user-emacs-file (if (>= emacs-major-version 31)
                                  '("projects.eld" "projects")
                                  "projects"))
      "File in which to save the list of known projects."
      :type 'file :version "31.1" :group 'project)

    (define-custom *project-list-exclude* '()
      "Exclude projects from being remembered by `project-remember-project'."
      :type '(repeat (choice regexp function)) :version "31.1"
      :group 'project)

    (define project--list 'unset)

    (define (project--read-project-list)
      "Initialize `project--list' using contents of `project-list-file'."
      (let ((filename (*project-list-file*)))
        (set! project--list
              (if (file-exists-p filename)
                  (let* ((contents
                          (with-temp-buffer
                            (insert-file-contents filename)
                            (buffer-string)))
                         (data
                          (guard (e (else
                                     (warn "Failed to read the projects list file due to unexpected EOF")
                                     '()))
                            (car (read-from-string contents)))))
                    (mapcar
                     (lambda (elem)
                       (let ((name (car elem)))
                         (list (if (file-remote-p name) name
                                   (file-name-as-directory
                                    (abbreviate-file-name name))))))
                     data))
                  '()))
        (unless (seq-every-p
                 (lambda (elt) (and (pair? elt) (string? (car elt))))
                 (or project--list '()))
          (warn "Contents of %s are in wrong format, resetting"
                (*project-list-file*))
          (set! project--list '()))))

    (define (project--ensure-read-project-list)
      "Initialize `project--list' if it isn't already initialized."
      (when (eq? project--list 'unset)
        (project--read-project-list)
        (when-let* ((cell (assq 'list-first-read
                                (*project-prune-zombie-projects*)))
                    (pred (cdr cell)))
          (when (and (pair? project--list)
                     (parameterize ((*inhibit-message* #t)) #t))
            (project--delete-zombie-projects pred)))))

    (define (project--write-project-list)
      "Save `project--list' in `project-list-file'."
      (let ((filename (*project-list-file*)))
        (with-temp-buffer
          (insert ";;; -*- lisp-data -*-\n")
          (parameterize ((*print-length* #f) (*print-level* #f))
            (when-let* ((cell (assq 'list-write
                                    (*project-prune-zombie-projects*)))
                        (pred (cdr cell)))
              (when (pair? project--list)
                (parameterize ((*inhibit-message* #t))
                  (project--delete-zombie-projects pred))))
            (pp (mapcar (lambda (elem)
                          (let ((name (car elem)))
                            (list (if (file-remote-p name) name
                                      (expand-file-name name)))))
                        project--list)
                (current-buffer)))
          (write-region #f #f filename #f 'silent))))

    (define (project--remember-dir root . rest)
      "Add project root ROOT to the front of the project list."
      (let ((no-write (and (pair? rest) (car rest)))
            (stable (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (project--ensure-read-project-list)
        (let ((dir (abbreviate-file-name root)))
          (unless (if stable (assoc dir project--list)
                      (let ((head (car-safe (or project--list '()))))
                        (and head (equal? (car head) dir))))
            (unless stable
              (for-each
               (lambda (ent)
                 (when (equal? dir (car ent))
                   (set! project--list (delq ent project--list))))
               (or project--list '())))
            (set! project--list (cons (list dir) (or project--list '())))
            (unless no-write
              (project--write-project-list))))))

    (define-command (project-remember-project pr . rest)
      "Add project PR to the front of the project list.
If project PR satisfies `project-list-exclude', then nothing is done.
Save the result in `project-list-file' if the list of projects
has changed.
When called from Lisp, optional argument NO-WRITE non-nil means to
suppress saving `project-list-file'.
Optional argument STABLE means don't move PR to the front of the project
list if it's already present further down the project list."
      (interactive (list (project-current #t)))
      (let ((no-write (and (pair? rest) (car rest)))
            (stable (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (root (project-root pr))
            (interact (called-interactively? project-remember-project)))
        (if (seq-some (lambda (r)
                        (if (procedure? r)
                            (r pr)
                            (string-match-p r root)))
                      (*project-list-exclude*))
            (when interact (message "Current project is blacklisted!"))
            (begin
              (project--remember-dir root no-write stable)
              (when interact (message "Current project remembered"))))))

    (define (project--remove-from-project-list project-root report-message)
      (project--ensure-read-project-list)
      (let ((ent (assoc project-root project--list)))
        (if ent
            (begin
              (set! project--list (delq ent project--list))
              (message report-message project-root)
              (project--write-project-list))
            #f)))

    (define-command (project-forget-project project-root)
      "Remove directory PROJECT-ROOT from the project list."
      (interactive (list (funcall (*project-prompter*))))
      (project--remove-from-project-list
       project-root "Project `%s' removed from known projects"))

    (define *project--dir-history* (make-parameter (make<history> '())))
    (define *project--name-history* (make-parameter (make<history> '())))

    (define (project-prompt-project-dir . args)
      "Prompt the user for a directory that is one of the known project roots."
      (let ((prompt (and (pair? args) (car args)))
            (predicate (and (pair? args) (pair? (cdr args)) (cadr args)))
            (require-known (and (pair? args) (pair? (cdr args))
                                (pair? (cddr args)) (caddr args))))
        (project--ensure-read-project-list)
        (when-let* ((cell (assq 'prompt (*project-prune-zombie-projects*)))
                    (pred (cdr cell)))
          (parameterize ((*inhibit-message* #t))
            (project--delete-zombie-projects pred)))
        (let* ((dir-choice "... (choose a dir)")
               (current (let ((p (project-current)))
                          (if (and p (or (not predicate)
                                         (funcall predicate (project-root p))))
                              (project-root p)
                              #f)))
               (choices
                (project--file-completion-table
                 (if require-known project--list
                     (append project--list (list dir-choice)))))
               (pr-dir ""))
          (parameterize ((*project--dir-history*
                          (make<history> (project-known-project-roots))))
            (let loop ()
              (when (string-empty-p pr-dir)
                (set! pr-dir
                      (parameterize ((*history-add-new-input* #f))
                        (completing-read
                         (cond (prompt (format "%s: " prompt))
                               (current "Select project (default current project): ")
                               (else "Select project: "))
                         choices
                         (and predicate
                              (lambda (choice)
                                (or (equal? choice dir-choice)
                                    (funcall predicate choice))))
                         #t #f (*project--dir-history*) current)))
                (loop))))
          (if (equal? pr-dir dir-choice)
              (read-directory-name "Select directory: " (default-directory)
                                   #f #t)
              pr-dir))))

    (define (project-prompt-project-name . args)
      "Prompt the user for a project, by name, that is one of the known project roots."
      (let ((prompt (and (pair? args) (car args)))
            (predicate (and (pair? args) (pair? (cdr args)) (cadr args)))
            (require-known (and (pair? args) (pair? (cdr args))
                                (pair? (cddr args)) (caddr args))))
        (when-let* ((cell (assq 'prompt (*project-prune-zombie-projects*)))
                    (pred (cdr cell)))
          (parameterize ((*inhibit-message* #t))
            (project--delete-zombie-projects pred)))
        (let* ((dir-choice "... (choose a dir)")
               (current (let ((p (project-current)))
                          (if (and p (or (not predicate)
                                         (funcall predicate (project-root p))))
                              (project-name p)
                              #f)))
               (built
                (let loop ((dirs (reverse (project-known-project-roots)))
                           (history '())
                           (ret '()))
                  (cond
                   ((null? dirs)
                    (cons (reverse ret) history))
                   (else
                    (let* ((dir (car dirs))
                           (proj (and (or (not predicate) (funcall predicate dir))
                                      (project--find-in-directory dir)))
                           (name (and proj (project-name proj))))
                      (if (and proj name)
                          (loop (cdr dirs) (cons name history)
                                (cons (cons name proj) ret))
                          (loop (cdr dirs) history ret)))))))
               (choices (car built))
               (history-list (cdr built))
               (table (project--file-completion-table
                       (reverse (if require-known choices
                                    (cons dir-choice choices)))))
               (pr-name ""))
          (parameterize ((*project--name-history*
                          (make<history> history-list)))
            (let loop ()
              (when (string-empty-p pr-name)
                (set! pr-name
                      (parameterize ((*history-add-new-input* #f))
                        (completing-read
                         (cond (prompt (format "%s: " prompt))
                               (current "Select project (default current project): ")
                               (else "Select project: "))
                         table #f #t #f (*project--name-history*) current)))
                (loop))))
          (if (equal? pr-name dir-choice)
              (read-directory-name "Select directory: " (default-directory)
                                   #f #t)
              (let ((proj (assoc pr-name choices)))
                (if (string? proj) proj (project-root (cdr proj))))))))

    (define (project-known-project-roots)
      "Return the list of root directories of all known projects."
      (project--ensure-read-project-list)
      (mapcar car (or project--list '())))

    (define (project-read-project)
      "Read a project with completion from the known list.
Returns an object that the API methods can be used with."
      (project-current #t (funcall (*project-prompter*))))

    (define-command (project-execute-extended-command)
      "Execute an extended command in project root."
      (interactive)
      (let ((root (project-root (project-current #t))))
        (call-with-buffer-local
         'default-directory root
         (lambda () (call-interactively execute-extended-command)))))

    (define (%project-with-overriding-terminal-map map thunk)
      (let ((old *overriding-terminal-local-map*))
        (set! *overriding-terminal-local-map* (if map (list map) #f))
        (dynamic-wind
          (lambda () #f)
          thunk
          (lambda () (set! *overriding-terminal-local-map* old)))))

    (define-command (project-any-command . args)
      "Run the next command in the current project."
      (interactive)
      (let* ((overriding-map (and (pair? args) (car args)))
             (prompt-format (or (and (pair? args) (pair? (cdr args))
                                     (cadr args))
                                "[execute in %s]:"))
             (pr (project-current #t))
             (root (project-root pr))
             (command (%project-with-overriding-terminal-map
                       overriding-map
                       (lambda ()
                         (key-binding
                          (read-key-sequence
                           (format prompt-format root))
                          #t)))))
        (when command
          (if (and (symbol? command)
                   (or (string-prefix-p "project-" (symbol-name command))
                       (get command 'project-aware)))
              (parameterize ((*project-current-directory-override* root))
                (call-interactively command))
              (call-with-buffer-local
               'default-directory root
               (lambda () (call-interactively command)))))))

    (define-command (project-prefix-or-any-command)
      "Run the next command in the current project.
Works like `project-any-command', but also mixes in the shorter
bindings from `project-prefix-map'."
      (interactive)
      (project-any-command project-prefix-map "[execute in %s]:"))

    (define-command (project-remember-projects-under dir . args)
      "Remember projects below a directory DIR."
      (interactive "DDirectory: \nP")
      (let ((recursive (and (pair? args) (car args))))
        (project--clear-cache)
        (project--ensure-read-project-list)
        (let ((dirs (if recursive
                        (directory-files-recursively dir "" #t)
                        (directory-files dir #t)))
              (known (make-hash-table ':size (* 2 (length project--list))
                                      ':test 'equal))
              (count 0))
          (for-each (lambda (project)
                      (puthash (car project) #t known))
                    project--list)
          (for-each
           (lambda (subdir)
             (when (file-directory-p subdir)
               (let ((project (project--find-in-directory subdir)))
                 (when project
                   (let ((project-root (project-root project)))
                     (when (not (gethash project-root known))
                       (project-remember-project project #t)
                       (puthash project-root #t known)
                       (message "Found %s..." project-root)
                       (set! count (+ count 1))))))))
           dirs)
          (if (zero? count)
              (message "No projects were found")
              (begin
                (project--write-project-list)
                (message (ngettext "%d project was found"
                                   "%d projects were found"
                                   count)
                         count)))
          count)))

    (define (project--delete-zombie-projects predicate)
      "Helper function used by `project-forget-zombie-projects'.
PREDICATE can be a function with 1 argument which determines which
projects should be deleted."
      (for-each
       (lambda (proj)
         (when (and (funcall (or (%project-callable predicate) identity) proj)
                    (guard (e (else
                               (yes-or-no-p
                                (format "Forget unreachable project `%s'? " proj))))
                      (not (file-exists-p proj))))
           (project-forget-project proj)))
       (project-known-project-roots))
      #f)

    (define-command (project-forget-zombie-projects . args)
      "Forget all known projects that don't exist any more."
      (interactive (list #t))
      (let ((interactive (and (pair? args) (car args))))
        (project--clear-cache)
        (let ((cell (and interactive
                         (assq 'interactively (*project-prune-zombie-projects*)))))
          (project--delete-zombie-projects (and cell (cdr cell))))))

    (define-command (project-forget-projects-under dir . args)
      "Forget all known projects below a directory DIR."
      (interactive "DDirectory: \nP")
      (let ((recursive (and (pair? args) (car args))))
        (project--clear-cache)
        (let ((count 0))
          (if recursive
              (for-each (lambda (proj)
                          (when (file-in-directory-p proj dir)
                            (project-forget-project proj)
                            (set! count (+ count 1))))
                        (project-known-project-roots))
              (for-each (lambda (proj)
                          (when (file-equal-p (file-name-directory proj) dir)
                            (project-forget-project proj)
                            (set! count (+ count 1))))
                        (project-known-project-roots)))
          (if (zero? count)
              (message "No projects were forgotten")
              (begin
                (project--write-project-list)
                (message (ngettext "%d project was forgotten"
                                   "%d projects were forgotten"
                                   count)
                         count)))
          count)))

    ;;----------------------------------------------------------------
    ;; Project switching
    ;;----------------------------------------------------------------

    (define-custom *project-switch-commands*
      '((project-find-file "Find file")
        (project-find-regexp "Find regexp")
        (project-find-dir "Find directory")
        (project-vc-dir "VC-Dir")
        (project-eshell "Eshell")
        (project-any-command "Other"))
      "Alist mapping commands to descriptions.
Used by `project-switch-project' to construct a dispatch menu of
commands available upon \"switching\" to another project."
      :version "28.1" :group 'project
      :type 'sexp)

    (define-custom *project-switch-use-entire-map* #f
      "Whether `project-switch-project' will use the entire `project-prefix-map'."
      :type 'boolean :group 'project :version "28.1")

    (define-custom *project-key-prompt-style* 'brackets
      "Which presentation to use when asking to choose a command by key."
      :type '(choice (const :tag "Using help-key-binding face" t)
                     (const :tag "Using bold face and brackets" brackets))
      :group 'project :version "30.1")

    (define (project--keymap-prompt)
      "Return a prompt for the project switching using the prefix map."
      (let ((keys '()))
        (map-keymap
         (lambda (evt _)
           (when (characterp evt) (set! keys (cons evt keys))))
         project-prefix-map)
        (mapconcat (lambda (key)
                     (help-key-description
                      (if (char? key)
                          (string key)
                          (string (integer->char key)))
                      #f))
                   keys " ")))

    (define (project--menu-prompt)
      "Return a prompt for the project switching dispatch menu."
      (mapconcat
       (lambda (row)
         (let ((cmd (nth 0 row)) (label (nth 1 row)) (key (nth 2 row)))
           (when (characterp cmd)
             (let ((tmp cmd))
               (set! cmd key)
               (set! key tmp)))
           (let ((key (if key
                          (vector key)
                          (where-is-internal cmd (list project-prefix-map) #t))))
             (if (not (eq? (*project-key-prompt-style*) 'brackets))
                 (format "%s %s"
                         (propertize (key-description key)
                                     'face 'help-key-binding)
                         label)
                 (format "[%s] %s"
                         (propertize (key-description key) 'face 'bold)
                         label)))))
       (*project-switch-commands*)
       "  "))

    (define (project--switch-project-command . args)
      (let* ((dir (and (pair? args) (car args)))
             (commands-menu
              (mapcar
               (lambda (row)
                 (if (characterp (car row))
                     (reverse row)
                     row))
               (*project-switch-commands*)))
             (commands-map
              (let ((temp-map (make-sparse-keymap)))
                (set-keymap-parent temp-map project-prefix-map)
                (for-each
                 (lambda (row)
                   (let ((cmd (nth 0 row))
                         (keychar (nth 2 row)))
                     (when (and cmd keychar)
                       (define-key temp-map (vector keychar) cmd))))
                 commands-menu)
                temp-map))
             (command #f)
             (choice #f))
        (let loop ()
          (when (not command)
            (parameterize ((*overriding-local-map* commands-map))
             (let* ((prompt (if (*project-switch-use-entire-map*)
                               (project--keymap-prompt)
                               (project--menu-prompt))))
              (when choice
                (set! prompt (concat prompt
                                     (format " %s: %s"
                                             (propertize "Unrecognized input"
                                                         'face 'warning)
                                             (help-key-description choice #f)))))
              (set! choice (read-key-sequence
                            (concat
                             (if dir
                                 (format-message "Command in `%s': "
                                                 (propertize dir 'face
                                                             'font-lock-string-face))
                                 "Command: ")
                             prompt)))
              (set! command (lookup-key commands-map choice))
              (when (number? command) (set! command #f))
              (unless (or (*project-switch-use-entire-map*)
                          (assq command commands-menu))
                (set! command #f))
              (let ((global-command (lookup-key (current-global-map) choice)))
                (when (memq global-command
                            (list keyboard-quit
                                  (and (procedure? keyboard-escape-quit)
                                       keyboard-escape-quit)))
                  (call-interactively global-command)))
              (loop)))))
        (message #f)
        command))

    (define-command (project-switch-project dir)
      "\"Switch\" to another project by running an Emacs command."
      (interactive (list (funcall (*project-prompter*))))
      (project-remember-project (project-current #t dir))
      (let ((command (if (symbol? (*project-switch-commands*))
                         (*project-switch-commands*)
                         (project--switch-project-command dir)))
            (buffer (current-buffer)))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (set!project-current-directory-override dir)
            (call-interactively command))
          (lambda ()
            (with-current-buffer buffer
              (kill-local-variable 'project-current-directory-override))))))

    (define (project-uniquify-dirname-transform dirname)
      "Uniquify name of directory DIRNAME using `project-name', if in a project."
      (if-let* ((proj (project-current #f dirname)))
          (let ((root (project-root proj)))
            (expand-file-name
             (file-name-concat
              (file-name-directory root)
              (project-name proj)
              (file-relative-name dirname root))))
          dirname))

    ;;----------------------------------------------------------------
    ;; Project mode-line
    ;;----------------------------------------------------------------

    (define-custom *project-mode-line* #f
      "Whether to show current project name and Project menu on the mode line.
This feature requires the presence of the following item in
`mode-line-format': `(project-mode-line project-mode-line-format)'; it
is part of the default mode line beginning with Emacs 30.  When the
value is `non-remote', show the project name only for local files."
      :type '(choice (const :tag "Don't show project on mode line" nil)
                     (const :tag "Show project only for local files" non-remote)
                     (const :tag "Always show project on mode line" t))
      :group 'project :version "30.1")

    (define project-mode-line-map
      (let ((map (make-sparse-keymap)))
        (define-key map (vector 'mode-line 'down-mouse-1)
                    menu-bar-project-item)
        map))

    (define project-mode-line-face #f)
    (set! project-mode-line-face project-mode-line-face)

    (define project-mode-line-format-construct
      (list ':eval (lambda () (project-mode-line-format))))
    ;; The Emacs variable `project-mode-line-format' and the function of
    ;; the same name are two names in Emacs's Lisp-2; one Scheme binding
    ;; cannot be both, so the function keeps the name and the variable's
    ;; construct is this registration under `project-mode-line-format'.
    (put 'project-mode-line-format 'risky-local-variable #t)

    (define (project-mode-line-format)
      "Compose the project mode-line."
      (if (and (eq? (*project-mode-line*) 'non-remote)
               (file-remote-p (default-directory)))
          #f
          (let ((project (project-current)))
            (if project
                (let ((project-name (project-name project)))
                  (if project-name
                      (concat
                       " "
                       (propertize
                        project-name
                        'face project-mode-line-face
                        'mouse-face 'mode-line-highlight
                        'help-echo "mouse-1: Project menu"
                        'local-map project-mode-line-map))
                      #f))
                #f))))

    ;;----------------------------------------------------------------
    ;; Key bindings - `project.el`'s `;;;###autoload' `define-key`s, flat
    ;; as every C-x binding in this tree is (`ctl-x-map` does not exist).
    ;;----------------------------------------------------------------

    (define-key *default-keymap* (kbd "C-x p") project-prefix-map)
    (define-key *default-keymap* (kbd "C-x 4 p") project-other-window-command)
    (define-key *default-keymap* (kbd "C-x 5 p") project-other-frame-command)
    (define-key *default-keymap* (kbd "C-x t p") project-other-tab-command)

    ;;----------------------------------------------------------------
    ;; Registrations and defaults
    ;;----------------------------------------------------------------

    (*project-find-functions* (list project-try-vc))
    (*project-prompter* (lambda args
                          (apply project-prompt-project-dir args)))
    (*project-read-file-name-function* project--read-file-cpd-relative)

    (register-mode-line-variable!
     'project-mode-line-format
     (lambda () project-mode-line-format-construct))

    (register-vc-default-function! 'project-list-files
                                   vc-default-project-list-files)
    (register-vc-backend-function! 'Git 'project-list-files
                                   vc-git-project-list-files)
    (register-vc-backend-function! 'Hg 'project-list-files
                                   vc-hg-project-list-files)

    (*save-some-buffers-root-project-function*
     (lambda ()
       (let ((pr (project-current)))
         (and pr (project-root pr)))))

    ;; `dired-copy-filename-as-kill` with a prefix of 1 asks for the
    ;; project root (`dired.el:3629`).
    (*dired-project-root-function*
     (lambda ()
       (let ((pr (project-current #t)))
         (and pr (project-root pr)))))

    ;; `read-dir-locals-file`'s project-root fallback (`files-x.el:608`).
    (*files-x-project-root-function*
     (lambda ()
       (let ((pr (project-current)))
         (and pr (project-root pr)))))
    (*project-find-matching-buffer-function*
     (or (*project-find-matching-buffer-function*)
         project-find-matching-file-or-directory))

    ))
