(define-library (schemacs external magit git-commit)
  ;; This library mirrors Magit 4.7.2's `lisp/git-commit.el', the
  ;; commit-message editing support.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **What is carried** (the editing core): the options and faces, the
  ;; keymaps, `global-git-commit-mode', `git-commit-setup' and the setup
  ;; helpers that stand only on this tree's own libraries, the style
  ;; checks, the message ring, the trailers (insertion and the
  ;; commands), the font-lock setup, `git-commit-elisp-text-mode' and
  ;; the post-finish hook.
  ;;
  ;; **Named gaps**, each because its dependency is not ported here:
  ;;
  ;;  * `git-commit-setup-capf' (dabbrev), `git-commit-setup-flyspell'
  ;;    (flyspell), `git-commit-setup-orglink' (orglink),
  ;;    `git-commit-setup-bug-reference' (bug-reference-mode) and
  ;;    `git-commit-propertize-diff'/`git-commit--modified-defuns'/
  ;;    the two insert-changelog commands (diff-mode and magit-diff).
  ;;  * **The transient trailer menu.** `git-commit-insert-trailer` is a
  ;;    plain command here that asks which trailer to insert with
  ;;    `completing-read', instead of a `transient-define-prefix'. The
  ;;    trailer commands themselves are ports.
  ;;  * The obsolete aliases at the end of the file (the face-alias
  ;;    machinery is not ported).
  ;;
  ;; **Representation departures**: defcustoms are parameters read by
  ;; calling; buffer-locals are accessor pairs; `normal-mode`'s
  ;; temporary `auto-mode-alist` entry is replaced by calling
  ;; `git-commit-major-mode` directly (the tree's normal-mode has not the
  ;; same entry-point trick); `with-timeout` in
  ;; `git-commit-run-post-finish-hook` is a bounded polling loop.

  (import
    (scheme base)
    (only (guile) format)
    (only (schemacs buffer)
          current-buffer with-current-buffer buffer-file-name
          set-buffer-modified-p
          buffer-local-value set-buffer-local-value! default-directory
          hook-value erase-buffer get-buffer-create
          *inhibit-read-only* call-with-buffer-local)
    (only (schemacs cmds) beginning-of-line end-of-line forward-char)
    (only (schemacs custom) define-custom)
    (only (schemacs faces) defface)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs editfns)
          point point-min point-max goto-char insert delete-region
          buffer-substring buffer-substring-no-properties buffer-string pos-bol pos-eol
          bolp eobp bobp char-after char-before message
          string-to-char line-beginning-position
          line-end-position forward-line buffer-size point-marker
          with-demoted-errors user-full-name narrow-to-region save-excursion
          save-restriction)
    (only (schemacs search)
          re-search-forward re-search-backward search-forward looking-at
          looking-back match-beginning match-end match-string
          match-string-no-properties regexp-quote replace-match
          string-match string-match-p save-match-data)
    (only (schemacs marker) marker-position set-marker)
    (only (schemacs simple)
          hard-newline open-line add-to-invisibility-spec
          remove-from-invisibility-spec)
    (only (schemacs textmodes fill)
          fill-paragraph-function set!fill-paragraph-function
          fill-indent-according-to-mode set!fill-indent-according-to-mode
          fill-forward-paragraph-function do-auto-fill auto-fill-mode)
    (only (schemacs textmodes paragraphs)
          paragraph-start set!paragraph-start)
    (only (schemacs textmodes text-mode) text-mode)
    (only (schemacs newcomment)
          comment-start set!comment-start comment-start-skip comment-end
          comment-end-skip set!comment-end comment-use-syntax
          *comment-auto-fill-only-comments*)
    (only (schemacs syntax)
          set-syntax-table syntax-table modify-syntax-entry)
    (only (schemacs font-lock)
          font-lock-register-keyword-variable!
          font-lock-add-keywords font-lock-extend-region-functions
          set!font-lock-extend-region-functions! *font-lock-multiline*
          *font-lock-extend-region-functions*
          set!font-lock-defaults! *font-lock-beg* *font-lock-end*)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs core ring)
          make-ring ring-empty-p ring-insert ring-ref ring-length
          ring-member ring-remove)
    (only (schemacs core byte-run) define-obsolete-function-alias)
    (only (schemacs core easymenu) easy-menu-define)
    (only (schemacs core syntax-macros) incf when-e)
    (only (schemacs core seq) seq-filter)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs replace) flush-lines)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs subr)
          kbd string-trim run-hooks run-hook-with-args-until-failure
          add-hook remove-hook add-to-list apply-partially user-error
          delete-dups string-prefix-p define-key-after string-suffix-p
          make-syntax-table with-temp-buffer *after-change-major-mode-hook*)
    (only (schemacs core subr-x) string-join)
    (only (schemacs fns) string< sort nreverse concat rassoc)
    (only (schemacs keymap) set-keymap-parent)
    (only (schemacs command) define-alias call-interactively)
    (only (schemacs minibuffer) completing-read read-from-minibuffer
          format-prompt)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs core lisp-mode) lisp-mode-symbol-regexp)
    (only (schemacs simple) *last-command*)
    (only (schemacs env) getenv)
    (only (schemacs timefns) current-time)
    (only (schemacs keyboard) sit-for)
    (only (schemacs keymap) define-keymap make-sparse-keymap define-key)
    (only (schemacs keyboard) sit-for)
    (only (schemacs button) make-button button-map push-button)
    (only (schemacs buffer) make-overlay overlay-put)
    (only (schemacs files)
          *find-file-hook* insert-file-contents hack-dir-local-variables hack-local-variables
          hack-local-variables-apply normal-mode y-or-n-p)
    (only (schemacs fileio) file-exists-p file-accessible-directory-p
          expand-file-name file-name-directory file-name-nondirectory)
    (only (schemacs vc log-edit)
          log-edit-mode log-edit-mode-map log-edit-comment-ring
          set!log-edit-comment-ring log-edit-comment-ring-index
          set!log-edit-comment-ring-index log-edit-new-comment-index
          log-edit-previous-comment log-edit-comment-search-backward
          log-edit-comment-search-forward log-edit-fill-entry
          log-edit-maximum-comment-ring-size log-edit-last-comment-match)
    (only (schemacs external magit magit-base)
          magit-hook-custom-get magit-completing-read)
    (only (schemacs external magit magit-git)
          magit-get magit-git-lines magit-rev-parse magit-toplevel
          magit-with-toplevel magit--separated-gitdirs
          magit-expand-git-file-name magit-list-local-branch-names)
    (only (schemacs external magit magit-process) magit-process-git)
    (only (schemacs external magit magit-mode)
          magit-repository-local-get magit-repository-local-set)
    (only (schemacs external with-editor with-editor)
          with-editor-mode with-editor-mode-variable with-editor-finish with-editor-cancel
          with-editor-finish-query-functions with-editor-pre-finish-hook
          with-editor-pre-cancel-hook with-editor-post-finish-hook
          with-editor-usage-message with-editor-file-name-history-exclude))

  (export
   global-git-commit-mode global-git-commit-mode-variable
   git-commit-mode git-commit-mode-variable
   *git-commit-major-mode* *git-commit-setup-hook*
   *git-commit-finish-query-functions* *git-commit-style-convention-checks*
   *git-commit-summary-max-length* *git-commit-trailers*
   *git-commit-use-local-message-ring* *git-commit-cd-to-toplevel*
   *git-commit-post-finish-hook* *git-commit-post-finish-hook-timeout*
   git-commit-filename-regexp git-commit-mode-map git-commit-mode-menu
   git-commit-setup git-commit-setup-check-buffer
   git-commit-setup-font-lock-in-buffer git-commit-setup-font-lock
   git-commit-finish-query-functions git-commit-check-style-conventions
   git-commit-cancel-message
   git-commit-prev-message git-commit-next-message
   git-commit-search-message-backward git-commit-search-message-forward
   git-commit-save-message git-commit-prepare-message-ring
   git-commit-buffer-message
   git-commit-insert-trailer git-commit-ack git-commit-modified
   git-commit-review git-commit-signoff git-commit-test git-commit-cc
   git-commit-reported git-commit-suggested git-commit-co-authored
   git-commit-co-developed git-commit-get-ident git-commit-self-ident
   git-commit-read-ident
   git-commit--insert-ident-trailer git-commit--insert-trailer
   git-commit--insert-trailer-1 git-commit--goto-insert-position
   git-commit--trailer-regexp git-commit-summary-regexp
   git-commit-extend-region-summary-line
   git-commit-font-lock-keywords git-commit-font-lock-keywords-1
   git-commit-font-lock-keywords-2 git-commit-font-lock-keywords-3
   git-commit-elisp-text-mode git-commit-elisp-text-mode-keywords
   git-commit-add-post-finish-hook git-commit-run-post-finish-hook
   git-commit-default-usage-message git-commit-usage-message
   git-commit-header-line-format git-commit-ensure-comment-gap
   git-commit-setup-changelog-support git-commit-setup-auto-fill
   git-commit--auto-fill-except-summary git-commit-collapse-diff
   *git-commit-need-summary-line*)

  (begin

    ;;----------------------------------------------------------------
    ;; Options (`git-commit.el:142-282').
    ;;----------------------------------------------------------------

    (define-custom *git-commit-major-mode* text-mode
      "Major mode used to edit Git commit messages."
      :group 'git-commit
      :type '(choice (function :tag "Mode") (const :tag "No major mode" #f)))

    (define-custom *git-commit-setup-hook* '()
      "Hook run at the end of `git-commit-setup'."
      :group 'git-commit :type 'hook)

    (define *git-commit-finish-query-functions* (make-parameter '()))
    ;; ^ The real declaration is below `git-commit-check-style-
    ;; conventions`, whose procedure its STANDARD names.

    (define-custom *git-commit-style-convention-checks*
        '(non-empty-second-line)
      "List of checks performed by `git-commit-check-style-conventions'."
      :options '(non-empty-second-line overlong-summary-line)
      :type '(list) :group 'git-commit)

    (define-custom *git-commit-summary-max-length* 68
      "Column beyond which characters in the summary lines are highlighted."
      :group 'git-commit :type 'number)

    (define-custom *git-commit-trailers*
        '("Acked-by" "Modified-by" "Reviewed-by" "Signed-off-by"
          "Tested-by" "Cc" "Reported-by" "Suggested-by"
          "Co-authored-by" "Co-developed-by")
      "A list of Git trailers to be highlighted."
      :group 'git-commit :type '(repeat string))

    (define-custom *git-commit-use-local-message-ring* #f
      "Whether to use a local message ring instead of the global one."
      :group 'git-commit :type 'boolean)

    (define-custom *git-commit-cd-to-toplevel* #f
      "Whether to set `default-directory' to the worktree in message buffer."
      :group 'git-commit :type 'boolean)

    (define-custom *git-commit-post-finish-hook* '()
      "Hook run after the user finished writing a commit message."
      :group 'git-commit :type 'hook)

    (define-custom *git-commit-post-finish-hook-timeout* 2
      "Time in seconds to wait for git to create a commit."
      :group 'git-commit :type 'number)

    (define *git-commit-need-summary-line* (make-parameter #t))

    ;;----------------------------------------------------------------
    ;; Faces (`git-commit.el:284-356').
    ;;----------------------------------------------------------------

    (defface 'git-commit-summary '((t (:inherit font-lock-type-face)))
      "Face used for the summary in commit messages.")
    (defface 'git-commit-overlong-summary
      '((t (:inherit font-lock-warning-face)))
      "Face used for the tail of overlong commit message summaries.")
    (defface 'git-commit-nonempty-second-line
      '((t (:inherit font-lock-warning-face)))
      "Face used for non-whitespace on the second line of commit messages.")
    (defface 'git-commit-keyword '((t (:inherit font-lock-string-face)))
      "Face used for keywords in commit messages.")
    (defface 'git-commit-trailer-token
      '((t (:inherit font-lock-keyword-face)))
      "Face used for Git trailer tokens in commit messages.")
    (defface 'git-commit-trailer-value
      '((t (:inherit font-lock-string-face)))
      "Face used for Git trailer values in commit messages.")
    (defface 'git-commit-comment-branch-local
      '((t (:inherit magit-branch-local)))
      "Face used for names of local branches in commit message comments.")
    (defface 'git-commit-comment-branch-remote
      '((t (:inherit magit-branch-remote)))
      "Face used for names of remote branches in commit message comments.")
    (defface 'git-commit-comment-detached
      '((t (:inherit git-commit-comment-branch-local)))
      "Face used for detached `HEAD' in commit message comments.")
    (defface 'git-commit-comment-heading
      '((t (:inherit git-commit-trailer-token)))
      "Face used for headings in commit message comments.")
    (defface 'git-commit-comment-button
      '((t (:inherit git-commit-comment-heading :underline t)))
      "Face used for buttons in commit message comments.")
    (defface 'git-commit-comment-file
      '((t (:inherit git-commit-trailer-value)))
      "Face used for file names in commit message comments.")
    (defface 'git-commit-comment-action '((t (:inherit bold)))
      "Face used for actions in commit message comments.")

    ;;----------------------------------------------------------------
    ;; The global mode and the file-name dispatch
    ;; (`git-commit.el:432-535').
    ;;----------------------------------------------------------------

    (define git-commit-filename-regexp
      "/\\(\\(\\(COMMIT\\|NOTES\\|PULLREQ\\|MERGEREQ\\|TAG\\)_EDIT\\|MERGE_\\|\\)MSG\\|\\(BRANCH\\|EDIT\\)_DESCRIPTION\\)\\'")

    (define (git-commit-setup-font-lock-in-buffer)
      ;; GNU Emacs's `git-commit-setup-font-lock-in-buffer'.
      (when (and (buffer-file-name)
                 (string-match-p git-commit-filename-regexp (buffer-file-name)))
        (git-commit-setup-font-lock)))

    (define (git-commit-setup-check-buffer)
      ;; GNU Emacs's `git-commit-setup-check-buffer'.
      (when (and (buffer-file-name)
                 (string-match-p git-commit-filename-regexp (buffer-file-name)))
        (git-commit-setup)))

    (define-minor-mode global-git-commit-mode
      "Edit Git commit messages."
      :global #t
      :init-value #t
      :lighter "")
    ;; The body is installed after the definition, and the mode is
    ;; enabled at load: `define-minor-mode` here drops `:initialize`,
    ;; so the hook installation is explicit (a named departure).

    (define (git-commit--global-mode-update!)
      (if (global-git-commit-mode-variable)
          (begin
            (add-hook *find-file-hook* git-commit-setup-check-buffer)
            (add-hook *after-change-major-mode-hook*
                      git-commit-setup-font-lock-in-buffer))
          (begin
            (remove-hook *find-file-hook* git-commit-setup-check-buffer)
            (remove-hook *after-change-major-mode-hook*
                      git-commit-setup-font-lock-in-buffer))))

    ;;----------------------------------------------------------------
    ;; Local mode and setup (`git-commit.el:537-620').
    ;;----------------------------------------------------------------

    (define git-commit-default-usage-message
      "Type \\[with-editor-finish] to finish, \\[with-editor-cancel] to cancel, and \\[git-commit-prev-message] and \\[git-commit-next-message] to recover older messages")

    (define git-commit-usage-message git-commit-default-usage-message)
    (define git-commit-header-line-format #f)

    (define (git-commit-setup)
      ;; GNU Emacs's `git-commit-setup', with the dir-locals and
      ;; auto-mode-alist tricks reduced to what this tree has (the
      ;; header's named departures).
      (let ((gitdir (default-directory)))
        (let ((cd (and (*git-commit-cd-to-toplevel*)
                       (or (cdr (rassoc (default-directory)
                                        (magit--separated-gitdirs)))
                           (magit-toplevel)))))
          (when cd (call-with-buffer-local 'default-directory cd (lambda () #t)))))
      (when (*git-commit-major-mode*)
        ((*git-commit-major-mode*)))
      (set-buffer-local-value! (current-buffer) 'with-editor-show-usage #f)
      (unless (with-editor-mode-variable)
        (with-editor-mode 1))
      (add-hook with-editor-finish-query-functions
                git-commit-finish-query-functions #f #t)
      (add-hook with-editor-pre-finish-hook git-commit-save-message #f #t)
      (add-hook with-editor-pre-cancel-hook git-commit-save-message #f #t)
      (git-commit-add-post-finish-hook)
      (set-buffer-local-value! (current-buffer) 'with-editor-cancel-message git-commit-cancel-message)
      (git-commit-setup-font-lock)
      (git-commit-prepare-message-ring)
      (git-commit-mode 1)
      (with-demoted-errors "Error running git-commit-setup-hook: ~a"
        (run-hooks *git-commit-setup-hook*))
      (set-buffer-modified-p #f)
      (when git-commit-header-line-format
        (set-buffer-local-value! (current-buffer) 'header-line-format
                                 (if (string? git-commit-header-line-format)
                                     (substitute-command-keys git-commit-header-line-format)
                                     git-commit-header-line-format)))
      (when git-commit-usage-message
        (set-buffer-local-value! (current-buffer) 'with-editor-usage-message git-commit-usage-message))
      (with-editor-usage-message))

    (define-minor-mode git-commit-mode
      "Auxiliary minor mode used when editing Git commit messages."
      :lighter "")

    ;;----------------------------------------------------------------
    ;; Setup helpers (`git-commit.el:620-780').
    ;;----------------------------------------------------------------

    (define (git-commit-ensure-comment-gap)
      ;; GNU Emacs's `git-commit-ensure-comment-gap'.
      (save-excursion
        (goto-char (point-min))
        (when (looking-at (format #f "\\`\n~a" (comment-start)))
          (open-line 1))))

    (define (git-commit-setup-changelog-support)
      ;; GNU Emacs's `git-commit-setup-changelog-support'.
      (set!fill-paragraph-function log-edit-fill-entry)
      (set!fill-indent-according-to-mode #t)
      (set!paragraph-start (concat (paragraph-start) "\\|\\*\\|(")))

    (define (git-commit-setup-auto-fill)
      ;; GNU Emacs's `git-commit-setup-auto-fill'.
      (auto-fill-mode 1)
      (set-buffer-local-value! (current-buffer) 'comment-auto-fill-only-comments #f)
      (when (*git-commit-need-summary-line*)
        (set-buffer-local-value! (current-buffer) 'auto-fill-function
                                 git-commit--auto-fill-except-summary)))

    (define (git-commit--auto-fill-except-summary)
      ;; GNU Emacs's `git-commit--auto-fill-except-summary'.
      (unless (eq? (pos-bol) 1)
        (do-auto-fill)))

    (define (git-commit-collapse-diff)
      ;; GNU Emacs's `git-commit-collapse-diff', over this tree's
      ;; buttons and invisibility spec.
      (save-excursion
        (goto-char (point-min))
        (when (re-search-forward (format #f "~a -+ >8 -+" (comment-start)) #f #t)
          (let ((elt (list 'git-commit-diff #t)))
            (add-to-invisibility-spec elt)
            (make-button (pos-bol) (point)
                         'face 'git-commit-comment-button
                         'keymap (define-keymap
                                   ':parent button-map
                                   "<return>" push-button
                                   "<tab>" push-button)
                         'action (lambda (button)
                                   (if (member elt (buffer-local-value (current-buffer) 'buffer-invisibility-spec #t))
                                       (remove-from-invisibility-spec elt)
                                       (add-to-invisibility-spec elt))
                                   #f))
            (let ((ov (make-overlay (point) (point-max))))
              (overlay-put ov 'invisible 'git-commit-diff))))))

    ;;----------------------------------------------------------------
    ;; Finish (`git-commit.el:782-830').
    ;;----------------------------------------------------------------

    (define (git-commit-finish-query-functions force)
      ;; GNU Emacs's `git-commit-finish-query-functions'.
      (run-hook-with-args-until-failure
       *git-commit-finish-query-functions* force))

    (define (git-commit-check-style-conventions force)
      ;; GNU Emacs's `git-commit-check-style-conventions'.
      (or force
          (save-excursion
            (goto-char (point-min))
            (re-search-forward (git-commit-summary-regexp) #f #t)
            (if (equal? (match-string-no-properties 1) "")
                #t
                (and (or (not (memq 'overlong-summary-line
                                    (*git-commit-style-convention-checks*)))
                         (equal? (match-string-no-properties 2) "")
                         (y-or-n-p "Summary line is too long.  Commit anyway? "))
                     (or (not (memq 'non-empty-second-line
                                    (*git-commit-style-convention-checks*)))
                         (not (match-string-no-properties 3))
                         (y-or-n-p "Second line is not empty.  Commit anyway? ")))))))

    (define-custom *git-commit-finish-query-functions*
        (list git-commit-check-style-conventions)
      "List of functions called to query before performing commit."
      :options '(git-commit-check-style-conventions)
      :type 'hook :group 'git-commit)

    (define (git-commit-cancel-message)
      ;; GNU Emacs's `git-commit-cancel-message'.
      (message
       (concat "Commit canceled"
               ;; Emacs tests the *symbol* against the hook variable's
               ;; value; this tree's hook holds the procedure and its
               ;; buffer-local half is merged by `hook-value` (reading
               ;; the parameter bare hands `memq` a procedure and
               ;; raises).
               (if (memq git-commit-save-message
                         (hook-value with-editor-pre-cancel-hook))
                   ".  Message saved to `log-edit-comment-ring'"
                   ""))))

    ;;----------------------------------------------------------------
    ;; History (`git-commit.el:832-930').
    ;;----------------------------------------------------------------

    (define-command (git-commit-prev-message arg)
      ;; GNU Emacs's `git-commit-prev-message'.
      (interactive "*p")
      (let ((len (ring-length (log-edit-comment-ring))))
        (if (<= len 0)
            (message "Empty comment ring")
            (begin
              (let ((msg (git-commit-buffer-message)))
                (when (and msg
                           (not (ring-member (log-edit-comment-ring) msg)))
                  (ring-insert (log-edit-comment-ring) msg)
                  (set! arg (+ arg 1))
                  (set! len (ring-length (log-edit-comment-ring)))))
              ;; Delete the message but not the instructions at the end.
              (save-restriction
                (goto-char (point-min))
                (narrow-to-region
                 (point)
                 (if (re-search-forward (concat "^" (comment-start)) #f #t)
                     (max 1 (- (point) 2))
                     (point-max)))
                (delete-region (point-min) (point)))
              (set!log-edit-comment-ring-index
               (log-edit-new-comment-index arg len))
              (message "Comment ~a" (+ 1 (log-edit-comment-ring-index)))
              (insert (ring-ref (log-edit-comment-ring)
                                (log-edit-comment-ring-index)))))))

    (define-command (git-commit-next-message arg)
      ;; GNU Emacs's `git-commit-next-message'.
      (interactive "*p")
      (git-commit-prev-message (- arg)))

    (define-command (git-commit-search-message-backward string)
      ;; GNU Emacs's `git-commit-search-message-backward'.
      (interactive
       (list (read-from-minibuffer
              (format-prompt "Comment substring" log-edit-last-comment-match)
              #f #f #f #f log-edit-last-comment-match)))
      (log-edit-comment-search-backward string #f))

    (define-command (git-commit-search-message-forward string)
      ;; GNU Emacs's `git-commit-search-message-forward'.
      (interactive
       (list (read-from-minibuffer
              (format-prompt "Comment substring" log-edit-last-comment-match)
              #f #f #f #f log-edit-last-comment-match)))
      (log-edit-comment-search-forward string))

    (define-command (git-commit-save-message)
      ;; GNU Emacs's `git-commit-save-message'.
      (interactive "")
      ;; The local is `msg', not the C's `message': in Emacs's Lisp-2 a
      ;; variable named `message' coexists with the function of the
      ;; same name; in a Lisp-1 the body's `(message "...")' calls would
      ;; apply the string.
      (let ((msg (git-commit-buffer-message)))
        (if (not msg)
            (message "Only whitespace and/or comments; message not saved")
            (begin
              (let ((index (ring-member (log-edit-comment-ring) msg)))
                (when index
                  (ring-remove (log-edit-comment-ring) index)))
              (ring-insert (log-edit-comment-ring) msg)
              (when (*git-commit-use-local-message-ring*)
                (magit-repository-local-set 'log-edit-comment-ring
                                            (log-edit-comment-ring)))
              (message "Message saved")))))

    (define (git-commit-prepare-message-ring)
      ;; GNU Emacs's `git-commit-prepare-message-ring'.
      (set-buffer-local-value! (current-buffer) 'log-edit-comment-ring-index #f)
      (when (*git-commit-use-local-message-ring*)
        (set!log-edit-comment-ring
         (magit-repository-local-get
          'log-edit-comment-ring
          (make-ring log-edit-maximum-comment-ring-size)))))

    (define (git-commit-buffer-message)
      ;; GNU Emacs's `git-commit-buffer-message'.
      (let ((flush (concat "^" (comment-start)))
            (str (buffer-substring-no-properties (point-min) (point-max))))
        (with-temp-buffer
          (insert str)
          (goto-char (point-min))
          (when (re-search-forward (concat flush " -+ >8 -+$") #f #t)
            (delete-region (pos-bol) (point-max)))
          (goto-char (point-min))
          (flush-lines flush)
          (goto-char (point-max))
          (unless (eq? (char-before) #\newline)
            (insert #\newline))
          (set! str (buffer-string)))
        (and (not (string-match "\\`[ \t\n\r]*\\'" str))
             (begin
               (when (string-match "\\`\n\\{2,\\}" str)
                 (set! str (replace-match "\n" #t #t str)))
               (when (string-match "\n\\{2,\\}\\'" str)
                 (set! str (replace-match "\n" #t #t str)))
               str))))

    ;;----------------------------------------------------------------
    ;; Trailers (`git-commit.el:932-1130').
    ;;----------------------------------------------------------------

    (define-command (git-commit-insert-trailer)
      ;; A plain command in place of the transient prefix - the header's
      ;; named departure. It asks which trailer with completion.
      (interactive "")
      (let ((choice (completing-read
                     "Insert trailer: "
                     (list "Ack" "Modified" "Reviewed" "Signed-off"
                           "Tested" "Cc" "Reported" "Suggested"
                           "Co-authored" "Co-developed"))))
        (cond ((string=? choice "Ack") (call-interactively git-commit-ack))
              ((string=? choice "Modified") (call-interactively git-commit-modified))
              ((string=? choice "Reviewed") (call-interactively git-commit-review))
              ((string=? choice "Signed-off") (call-interactively git-commit-signoff))
              ((string=? choice "Tested") (call-interactively git-commit-test))
              ((string=? choice "Cc") (call-interactively git-commit-cc))
              ((string=? choice "Reported") (call-interactively git-commit-reported))
              ((string=? choice "Suggested") (call-interactively git-commit-suggested))
              ((string=? choice "Co-authored") (call-interactively git-commit-co-authored))
              ((string=? choice "Co-developed") (call-interactively git-commit-co-developed))
              (else (user-error "Unknown trailer")))))

    (define-command (git-commit-ack name mail)
      (interactive (git-commit-get-ident "Acked-by"))
      (git-commit--insert-ident-trailer "Acked-by" name mail))
    (define-command (git-commit-modified name mail)
      (interactive (git-commit-get-ident "Modified-by"))
      (git-commit--insert-ident-trailer "Modified-by" name mail))
    (define-command (git-commit-review name mail)
      (interactive (git-commit-get-ident "Reviewed-by"))
      (git-commit--insert-ident-trailer "Reviewed-by" name mail))
    (define-command (git-commit-signoff name mail)
      (interactive (git-commit-get-ident "Signed-off-by"))
      (git-commit--insert-ident-trailer "Signed-off-by" name mail))
    (define-command (git-commit-test name mail)
      (interactive (git-commit-get-ident "Tested-by"))
      (git-commit--insert-ident-trailer "Tested-by" name mail))
    (define-command (git-commit-cc name mail)
      (interactive (git-commit-read-ident "Cc"))
      (git-commit--insert-ident-trailer "Cc" name mail))
    (define-command (git-commit-reported name mail)
      (interactive (git-commit-read-ident "Reported-by"))
      (git-commit--insert-ident-trailer "Reported-by" name mail))
    (define-command (git-commit-suggested name mail)
      (interactive (git-commit-read-ident "Suggested-by"))
      (git-commit--insert-ident-trailer "Suggested-by" name mail))
    (define-command (git-commit-co-authored name mail)
      (interactive (git-commit-read-ident "Co-authored-by"))
      (git-commit--insert-ident-trailer "Co-authored-by" name mail))
    (define-command (git-commit-co-developed name mail)
      (interactive (git-commit-read-ident "Co-developed-by"))
      (git-commit--insert-ident-trailer "Co-developed-by" name mail))

    (define (git-commit-get-ident . prompt-arg)
      ;; GNU Emacs's `git-commit-get-ident'.
      (let ((prompt (if (pair? prompt-arg) (car prompt-arg) #f)))
        (if (and prompt (current-prefix-arg))
            (git-commit-read-ident prompt)
            (list (or (getenv "GIT_AUTHOR_NAME")
                      (getenv "GIT_COMMITTER_NAME")
                      (magit-get "user.name")
                      user-full-name
                      (read-string "Name: "))
                  (or (getenv "GIT_AUTHOR_EMAIL")
                      (getenv "GIT_COMMITTER_EMAIL")
                      (getenv "EMAIL")
                      (magit-get "user.email")
                      (read-string "Email: "))))))

    (define-alias git-commit-self-ident git-commit-get-ident)

    (define git-commit-read-ident-history '())

    (define (git-commit-read-ident prompt)
      ;; GNU Emacs's `git-commit-read-ident'.
      (let ((str (magit-completing-read
                  prompt
                  (sort (delete-dups
                         (magit-git-lines "log" "-n9999" "--format=%aN <%ae>"))
                        string<)
                  #f 'any #f 'git-commit-read-ident-history)))
        (save-match-data
          (if (string-match "\\`\\([^<]+\\) *<\\([^>]+\\)>\\'" str)
              (list (string-trim (match-string-no-properties 1 str))
                    (string-trim (match-string-no-properties 2 str)))
              (user-error "Invalid input")))))

    (define (git-commit--insert-ident-trailer trailer name email)
      (git-commit--insert-trailer trailer (format #f "~a <~a>" name email)))

    (define (git-commit--insert-trailer trailer value)
      (git-commit--insert-trailer-1 (format #f "~a: ~a\n" trailer value) #f))

    (define (git-commit--insert-trailer-1 string . before-arg)
      ;; GNU Emacs's `git-commit--insert-trailer-1'.
      (let ((before-trailers (if (pair? before-arg) (car before-arg) #f)))
        (save-excursion
          (goto-char (point-min))
          (let loop ()
            (when (looking-at (comment-start))
              (forward-line)
              (loop)))
          (when (or (eobp) (looking-at "diff --git"))
            (goto-char (point-min))
            (save-excursion (insert #\newline)))
          (let ((bound (and (not (or (bobp) (eobp))) (point))))
            (goto-char (point-max))
            (unless (or (bobp) (eq? (char-before) #\newline))
              (insert #\newline))
            (cond (before-trailers
                   (git-commit--goto-insert-position bound)
                   (let loop ()
                     (when (re-search-backward (git-commit--trailer-regexp) #f #t)
                       (loop)))
                   (unless (looking-back "\n\n" #f)
                     (insert #\newline)))
                  ((re-search-backward (git-commit--trailer-regexp) #f #t)
                   (goto-char (match-end 0))
                   (if (eobp) (insert #\newline) (forward-char)))
                  (else
                   (git-commit--goto-insert-position bound)
                   (unless (looking-back "\n\n" #f)
                     (insert #\newline)))))
          (insert string)
          (unless (guard (e (#t #f)) (eq? (char-before) #\newline))
            (insert #\newline))
          (unless (guard (e (#t #f)) (eq? (char-after) #\newline))
            (insert #\newline)))))

    (define (git-commit--goto-insert-position bound)
      ;; GNU Emacs's `git-commit--goto-insert-position'.
      (let ((match (point)))
        (cond ((re-search-backward (format #f "^~a -+ >8 -+" (comment-start))
                                   #f #t)
               #f)
              ((and (eobp) (bolp))
               (forward-line -1)))
        (let loop ()
          (when (and (or (looking-at (comment-start))
                         (looking-at "[ \t]*$"))
                     (or (not bound) (> (point) bound))
                     (not (bobp)))
            (set! match (point))
            (forward-line -1)
            (loop)))
        (goto-char match)))

    ;;----------------------------------------------------------------
    ;; Font-Lock (`git-commit.el:1132-1320').
    ;;----------------------------------------------------------------

    (define (git-commit--trailer-regexp)
      ;; GNU Emacs's `git-commit--trailer-regexp'.
      (format #f
       "^\\(?:\\(~a:\\)\\( .*\\)\\|\\([-a-zA-Z]+\\): \\([^<\n]+? <[^>\n]+>\\)\\)"
       (regexp-opt (*git-commit-trailers*))))

    (define (git-commit-summary-regexp)
      ;; GNU Emacs's `git-commit-summary-regexp'.
      (if (*git-commit-need-summary-line*)
          (concat
           ;; Leading empty lines and comments
           (format #f "\\`\\(?:^\\(?:\\s-*\\|~a.*\\)\n\\)*" (comment-start))
           ;; Summary line
           (format #f "\\(.\\{0,~a\\}\\)\\(.*\\)" (*git-commit-summary-max-length*))
           ;; Non-empty non-comment second line
           (format #f "\\(?:\n~a\\|\n\\(.+\\)\\)?" (comment-start)))
          "\\(EASTER\\) \\(EGG\\)"))

    (define (git-commit-extend-region-summary-line)
      ;; GNU Emacs's `git-commit-extend-region-summary-line'.
      (save-excursion
        (save-match-data
          (goto-char (point-min))
          ;; **`when-e`, because this function is a hook's *value*.** It
          ;; is on `font-lock-extend-region-functions`, whose walk
          ;; restarts when an answer is non-nil; a Scheme `when` that
          ;; does not fire answers the *unspecified* value, which is
          ;; true, so the walk restarted for ever on a commit buffer
          ;; with no summary line (the editor spun on the first
          ;; redisplay). Emacs's `when` answers nil.
          (when-e (looking-at (git-commit-summary-regexp))
            (let ((summary-beg (match-beginning 0))
                  (summary-end (match-end 0)))
              (when-e (or (< summary-beg (*font-lock-beg*) summary-end)
                          (< summary-beg (*font-lock-end*) summary-end))
                (*font-lock-beg* (min (*font-lock-beg*) summary-beg))
                (*font-lock-end* (max (*font-lock-end*) summary-end))))))))

    (define git-commit-comment-headings
      '("Changes to be committed:"
        "Untracked files:"
        "Changed but not updated:"
        "Changes not staged for commit:"
        "Unmerged paths:"
        "Author:"
        "Date:"))

    (define (git-commit--font-lock-keywords-1)
      ;; The level-1 keywords, from the C's data.
      (list
       (list (git-commit--trailer-regexp)
             (list 1 'git-commit-trailer-token #f #t)
             (list 2 'git-commit-trailer-value #f #t)
             (list 3 'git-commit-trailer-token #f #t)
             (list 4 'git-commit-trailer-value #f #t))
       (list (git-commit-summary-regexp)
             (list 1 'git-commit-summary))
       (list "\\[[^][]+?\\]"
             (list 0 'git-commit-keyword #t))
       (list (git-commit-summary-regexp)
             (list 2 'git-commit-overlong-summary #t #t)
             (list 3 'git-commit-nonempty-second-line #t #t))))

    (define (git-commit--font-lock-keywords-2)
      (append
       (git-commit--font-lock-keywords-1)
       (list
        (list (format #f "^~a.*" (comment-start))
              (list 0 'font-lock-comment-face 'append))
        (list (format #f "^~a On branch \\(.*\\)" (comment-start))
              (list 1 'git-commit-comment-branch-local #t))
        (list (format #f "^~a \\(HEAD\\) detached at" (comment-start))
              (list 1 'git-commit-comment-detached #t))
        (list (format #f "^~a ~a" (comment-start)
                      (regexp-opt git-commit-comment-headings #t))
              (list 1 'git-commit-comment-heading #t))
        (list (format #f "^~a\t\\(?:\\([^:\n]+\\):\\s-+\\)?\\(.*\\)" (comment-start))
              (list 1 'git-commit-comment-action #t #t)
              (list 2 'git-commit-comment-file #t))
        (list "^commit [[:alnum:]]+$"
              (list 0 'git-commit-trailer-value))
        (list (format #f "\\(?:^~a[[:blank:]]+.+$\\)"
                      (regexp-opt git-commit-comment-headings))
              (list 0 'git-commit-trailer-value)))))

    (define git-commit-font-lock-keywords-1
      (list #f))                         ; filled by the setup function
    (define git-commit-font-lock-keywords-2
      (list #f))
    (define git-commit-font-lock-keywords-3
      (list #f))
    (define git-commit-font-lock-keywords (list #f))

    (define (git-commit-setup-font-lock)
      ;; GNU Emacs's `git-commit-setup-font-lock', with the level-3
      ;; branch-name keywords named as a gap (their regexp needs the
      ;; local branch list; level 2 is carried).
      (with-demoted-errors "Error running git-commit-setup-font-lock: ~a"
        (let ((table (make-syntax-table (syntax-table))))
          (when (comment-start)
            (modify-syntax-entry (string-to-char (comment-start)) "." table))
          (modify-syntax-entry #\# "." table)
          (modify-syntax-entry #\" "." table)
          (modify-syntax-entry #\' "." table)
          (modify-syntax-entry #\` "." table)
          (set-syntax-table table))
        (set!comment-start (or (magit-get "core.commentchar") "#"))
        (set-buffer-local-value! (current-buffer) 'comment-start-skip (format #f "^~a+[ \t]*" (comment-start)))
        (set!comment-end "")
        (set-buffer-local-value! (current-buffer) 'comment-end-skip "\n")
        (set-buffer-local-value! (current-buffer) 'comment-use-syntax #f)
        (set-buffer-local-value! (current-buffer) 'font-lock-multiline #t)
        (add-hook *font-lock-extend-region-functions*
                  git-commit-extend-region-summary-line #f #t)
        (let ((kw (git-commit--font-lock-keywords-2)))
          (set! git-commit-font-lock-keywords-1
                (git-commit--font-lock-keywords-1))
          (set! git-commit-font-lock-keywords-2 kw)
          (set! git-commit-font-lock-keywords-3 kw)
          (set! git-commit-font-lock-keywords kw)
          (font-lock-add-keywords #f kw))))

    ;;----------------------------------------------------------------
    ;; Elisp text mode (`git-commit.el:1322-1340').
    ;;----------------------------------------------------------------

    (define git-commit-elisp-text-mode-map (make-sparse-keymap))
    (define-custom git-commit-elisp-text-mode-hook '()
      "Hook run after entering `git-commit-elisp-text-mode'."
      :type 'hook)

    (define-derived-mode (git-commit-elisp-text-mode text-mode "ElText"
                                                      git-commit-elisp-text-mode-map
                                                      git-commit-elisp-text-mode-hook)
      "Major mode for editing commit messages of elisp projects."
      (set!font-lock-defaults! (list 'git-commit-elisp-text-mode-keywords)))

    (define git-commit-elisp-text-mode-keywords
      (list
       (list (concat "[`‘]\\(" lisp-mode-symbol-regexp "\\)['’]")
             (list 1 'font-lock-constant-face 'prepend))
       (list "\"[^\"]*\"" (list 0 'font-lock-string-face 'prepend))))
    (font-lock-register-keyword-variable!
     'git-commit-elisp-text-mode-keywords
     git-commit-elisp-text-mode-keywords)

    ;;----------------------------------------------------------------
    ;; The post-finish hook (`git-commit.el:1342-1400').
    ;;----------------------------------------------------------------

    (define (git-commit-add-post-finish-hook)
      ;; GNU Emacs's `git-commit-add-post-finish-hook'.
      (unless (memq (*last-command*)
                    '(magit-sequencer-continue magit-sequencer-skip
                                               magit-am-continue magit-am-skip
                                               magit-rebase-continue magit-rebase-skip))
        (add-hook with-editor-post-finish-hook
                  (apply-partially git-commit-run-post-finish-hook
                                   (magit-rev-parse "HEAD"))
                  #f #t)))

    (define (git-commit-run-post-finish-hook previous)
      ;; GNU Emacs's `git-commit-run-post-finish-hook`, with a bounded
      ;; polling loop in place of `with-timeout`.
      (when (*git-commit-post-finish-hook*)
        (let ((deadline (+ (current-time) (*git-commit-post-finish-hook-timeout*))))
          (let loop ()
            (if (equal? (magit-rev-parse "HEAD") previous)
                (if (< (current-time) deadline)
                    (begin (sit-for 0.01) (loop))
                    (message "No commit created after ~a second.  Not running ~a."
                             *git-commit-post-finish-hook-timeout*
                             'git-commit-post-finish-hook))
                (run-hooks *git-commit-post-finish-hook*))))))

    ;;----------------------------------------------------------------
    ;; Keymaps and menu (`git-commit.el:358-430').
    ;;----------------------------------------------------------------

    (define git-commit-redundant-bindings
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "C-c C-a") git-commit-ack)
        (define-key map (kbd "C-c M-i") git-commit-suggested)
        (define-key map (kbd "C-c C-m") git-commit-modified)
        (define-key map (kbd "C-c C-o") git-commit-cc)
        (define-key map (kbd "C-c C-p") git-commit-reported)
        (define-key map (kbd "C-c C-r") git-commit-review)
        (define-key map (kbd "C-c C-s") git-commit-signoff)
        (define-key map (kbd "C-c C-t") git-commit-test)
        map))

    (define git-commit-mode-map
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "M-p") git-commit-prev-message)
        (define-key map (kbd "M-n") git-commit-next-message)
        (define-key map (kbd "C-c M-p") git-commit-search-message-backward)
        (define-key map (kbd "C-c M-n") git-commit-search-message-forward)
        (define-key map (kbd "C-c C-i") git-commit-insert-trailer)
        (define-key map (kbd "C-c M-s") git-commit-save-message)
        map))
    ;; The C parent is `git-commit-redundant-bindings`: our keymap lookup
    ;; follows `set-keymap-parent`, and the parent is set at the end of
    ;; the library (its commands are procedures defined below).

    (easy-menu-define git-commit-mode-menu git-commit-mode-map
      "Git Commit Mode Menu."
      '("Commit"
        #("Previous" git-commit-prev-message t)
        #("Next" git-commit-next-message t)
        "-"
        #("Ack" git-commit-ack t :help "Insert an 'Acked-by' trailer")
        #("Modified-by" git-commit-modified t
          :help "Insert a 'Modified-by' trailer")
        #("Reviewed-by" git-commit-review t
          :help "Insert a 'Reviewed-by' trailer")
        #("Sign-Off" git-commit-signoff t
          :help "Insert a 'Signed-off-by' trailer")
        #("Tested-by" git-commit-test t
          :help "Insert a 'Tested-by' trailer")
        "-"
        #("CC" git-commit-cc t :help "Insert a 'Cc' trailer")
        #("Reported" git-commit-reported t
          :help "Insert a 'Reported-by' trailer")
        #("Suggested" git-commit-suggested t
          :help "Insert a 'Suggested-by' trailer")
        #("Co-authored-by" git-commit-co-authored t
          :help "Insert a 'Co-authored-by' trailer")
        #("Co-developed-by" git-commit-co-developed t
          :help "Insert a 'Co-developed-by' trailer")
        "-"
        #("Save" git-commit-save-message t)
        #("Cancel" with-editor-cancel t)
        #("Commit" with-editor-finish t)))

    ;;----------------------------------------------------------------
    ;; Wiring, at the end: parents and the global mode's hooks.
    ;;----------------------------------------------------------------

    (set-keymap-parent git-commit-mode-map git-commit-redundant-bindings)
    (git-commit--global-mode-update!)
    (global-git-commit-mode 1)

    ))
