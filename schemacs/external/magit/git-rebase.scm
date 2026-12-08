(define-library (schemacs external magit git-rebase)
  ;; GNU Magit's `lisp/git-rebase.el' (Magit 4.7.2), ported whole: the
  ;; options and faces, the keymap and menu, the `git-rebase-action'
  ;; class and line parser, every command, Git-Rebase mode, the
  ;; font-lock keywords, the key-binding table rewrite and the imenu
  ;; helpers.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **What a reader has to know.**
  ;;
  ;;   * `defcustom' -> a starred parameter read by calling it
  ;;     (`(*git-rebase-auto-advance*)'); Emacs's unstarred names are
  ;;     value aliases to the same parameter objects.
  ;;   * `defvar-local' -> the accessor pair (`git-rebase-comment-re` /
  ;;     `set!git-rebase-comment-re`).
  ;;   * The mode hook is declared here: this tree's `define-derived-mode'
  ;;     takes the name from the caller instead of inventing it.
  ;;   * `inhibit-read-only` bindings are `parameterize`; `setq` of a
  ;;     buffer-local variable is `set-buffer-local-value!` (or its
  ;;     accessor).
  ;;   * `redisplay-highlight-region-function` and its unhighlight twin
  ;;     are buffer-local slots holding procedures, but this tree's
  ;;     redisplay does not consult them (the region is an overlay since
  ;;     2026-11-21); the two functions call the *default* value when
  ;;     one has been stored with `set-default`, and do nothing
  ;;     otherwise.  Named in DEPARTURES.md.
  ;;   * `fboundp` has no function obarray here; the key-binding table
  ;;     rewrite asks the command table (`%fbound?`).
  ;;   * `magit-stash-apply` (magit-stash.el) is a seam, unset until that
  ;;     library is ported, and `recentf-exclude`/`save-place` (not
  ;;     ported) are not carried.
  ;;   * `insert` of the descriptions is `propertize` of the whole
  ;;     formatted line, because this tree's `format` does not copy the
  ;;     format string's text properties as Emacs's does; the inserted
  ;;     text carries the face either way.
  (export git-rebase-auto-advance *git-rebase-auto-advance*
          git-rebase-show-instructions *git-rebase-show-instructions*
          git-rebase-confirm-cancel *git-rebase-confirm-cancel*
          git-rebase-mode-map git-rebase-mode-menu git-rebase-mode
          git-rebase-mode-hook git-rebase-mode-font-lock-keywords
          git-rebase-mode-show-keybindings
          git-rebase-mode-disable-before-save-hook
          git-rebase-filename-regexp git-rebase-comment-re
          set!git-rebase-comment-re git-rebase-short-options
          git-rebase-line-regexps git-rebase-action
          git-rebase-current-line git-rebase-set-action git-rebase-line-p
          git-rebase-region-bounds git-rebase-move-line-down
          git-rebase-move-line-up git-rebase-highlight-region
          git-rebase-unhighlight-region git-rebase-kill-line
          git-rebase-insert git-rebase-set-noncommit-action
          git-rebase-exec git-rebase-label git-rebase-buffer-labels
          git-rebase-reset git-rebase-update-ref git-rebase-merge
          git-rebase-merge-toggle-editmsg git-rebase-set-bare-action
          git-rebase-noop git-rebase-break git-rebase-undo
          git-rebase-show-commit git-rebase-show-or-scroll-up
          git-rebase-show-or-scroll-down git-rebase-backward-line
          git-rebase-pick git-rebase-drop git-rebase-reword
          git-rebase-edit git-rebase-squash git-rebase-squish
          git-rebase-fixup git-rebase-alter
          magit-imenu--rebase-prev-index-position-function
          magit-imenu--rebase-extract-index-name-function
          *magit-stash-apply-function*)

  (import
    (scheme base)
    (only (guile) make-parameter catch throw)
    (rename (only (guile) format) (format %gformat))
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$))
    (schemacs external llama llama)
    (only (schemacs custom) defgroup define-custom)
    (only (schemacs faces) defface)
    (only (schemacs core easymenu) easy-menu-define)
    (only (schemacs core eieio) defclass oref with-slots)
    (only (schemacs core pcase) pcase-lambda pcase-dolist pcase-let*)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs core subr-x) string-pad)
    (only (schemacs subr) user-error string-replace add-hook kbd
          replace-regexp-in-string)
    (only (schemacs fns) mapc mapcar concat)
    (only (schemacs data) default-value)
    (only (schemacs editfns)
          insert point point-min point-max goto-char save-excursion
          pos-bol pos-eol bobp buffer-substring-no-properties
          delete-and-extract-region format message
          region-beginning region-end delete-region narrow-to-region
          save-restriction propertize forward-line delete-line)
    (only (schemacs simple) use-region-p mark atomic-change-group
          undo special-mode-map special-mode)
    (only (schemacs replace) flush-lines)
    (only (schemacs search) looking-at looking-at-p re-search-forward
          match-string match-string-no-properties replace-match
          regexp-quote save-match-data)
    (only (schemacs textprop) add-text-properties)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs font-lock) set!font-lock-defaults!)
    (only (schemacs newcomment) comment-start set!comment-start)
    (only (schemacs buffer)
          current-buffer buffer-local-value set-buffer-local-value!
          with-current-buffer major-mode buffer-modified-p
          *inhibit-read-only* delete-overlay mark-active
          *case-fold-search*)
    (only (schemacs marker) copy-marker set-marker-insertion-type
          marker-position)
    (only (schemacs simple) set-mark)
    (only (schemacs dispnew) ding)
    (only (schemacs files) expand-file-name *auto-mode-alist*
          insert-file-contents)
    (only (schemacs diredc) directory-files)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs command) define-command command-record-named
          current-prefix-arg)
    (only (schemacs keyboard) undefined)
    (only (schemacs minibuffer) read-shell-command completing-read
          read-from-minibuffer)
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs symbol-props) put)
    (only (schemacs external with-editor with-editor)
          with-editor-mode with-editor-mode-variable
          with-editor-finish with-editor-cancel
          with-editor-cancel-query-functions with-editor-cancel-alist
          set!with-editor-cancel-alist
          with-editor-pre-cancel-hook with-editor-post-cancel-hook
          with-editor-server-window-alist
          set!with-editor-server-window-alist
          with-editor-file-name-history-exclude
          set!with-editor-file-name-history-exclude)
    (only (schemacs external magit magit)
          magit-hash magit-refname magit-branch-local magit-keyword
          magit-keyword-squash)
    (only (schemacs external magit magit-base)
          magit-confirm magit-delete-line magit-minibuffer-local-ns-map
          magit-file-line magit-completing-read)
    (only (schemacs external magit magit-git)
          magit-gitdir magit-git-version>= magit-read-branch-or-commit
          magit-rev-format magit-list-refs magit-get)
    (only (schemacs external magit magit-mode)
          *magit--disable-save-buffers*)
    (only (schemacs external magit magit-section)
          magit--bol-position magit--eol-position
          magit-section-highlight-overlays magit-section-highlight-range
          magit-section-keep-region-overlay)
    (only (schemacs external magit magit-diff)
          magit-show-commit magit-diff-show-or-scroll-up
          magit-diff-show-or-scroll-down magit-diff-arguments))

  (begin

    (define (%opt rest n)
      (let loop ((l rest) (i 0))
        (cond ((null? l) #f)
              ((= i n) (car l))
              (else (loop (cdr l) (+ i 1))))))

    (define (%nil? x) (or (not x) (null? x)))

    (define (%match-str n) (match-string-no-properties n))

    ;;----------------------------------------------------------------
    ;; Options (`git-rebase.el:81-143')
    ;;----------------------------------------------------------------

    (defgroup git-rebase ()
      "Edit Git rebase sequences.")

    (defgroup git-rebase-faces ()
      "Faces used by Git-Rebase mode.")

    (define-custom *git-rebase-auto-advance* #t
      "Whether to move to next line after changing a line."
      :type 'boolean
      :group 'git-rebase)

    (define-custom *git-rebase-show-instructions* #t
      "Whether to show usage instructions inside the rebase buffer."
      :type 'boolean
      :group 'git-rebase)

    (define-custom *git-rebase-confirm-cancel* #t
      "Whether confirmation is required to cancel."
      :type 'boolean
      :group 'git-rebase)

    ;; Emacs's unstarred names are the same parameter objects.
    (define git-rebase-auto-advance *git-rebase-auto-advance*)
    (define git-rebase-show-instructions *git-rebase-show-instructions*)
    (define git-rebase-confirm-cancel *git-rebase-confirm-cancel*)

    (defface 'git-rebase-hash
      '((#t :inherit magit-hash))
      "Face for commit hashes."
      ':group 'git-rebase-faces)

    (defface 'git-rebase-label
      '((#t :inherit magit-refname))
      "Face for labels in label, merge, and reset lines."
      ':group 'git-rebase-faces)

    (defface 'git-rebase-description
      '((#t))
      "Face for commit descriptions."
      ':group 'git-rebase-faces)

    (defface 'git-rebase-action
      '((#t :inherit font-lock-keyword-face))
      "Face for action keywords."
      ':group 'git-rebase-faces)

    (defface 'git-rebase-killed-action
      '((#t :inherit font-lock-comment-face :strike-through #t))
      "Face for commented commit action lines."
      ':group 'git-rebase-faces)

    (defface 'git-rebase-comment-hash
      '((#t :inherit git-rebase-hash :weight bold))
      "Face for commit hashes in commit message comments."
      ':group 'git-rebase-faces)

    (defface 'git-rebase-comment-heading
      '((#t :inherit font-lock-keyword-face))
      "Face for headings in rebase message comments."
      ':group 'git-rebase-faces)

    ;;----------------------------------------------------------------
    ;; Variables (`git-rebase.el:288-355')
    ;;----------------------------------------------------------------

    (define git-rebase-short-options
      '((#\b . "break") (#\d . "drop") (#\e . "edit") (#\f . "fixup")
        (#\l . "label") (#\m . "merge") (#\p . "pick") (#\r . "reword")
        (#\s . "squash") (#\t . "reset") (#\u . "update-ref")
        (#\x . "exec")))

    (defclass git-rebase-action ()
      ((action-type    :initform #f :initarg :action-type)
       (action         :initform #f :initarg :action)
       (action-options :initform #f :initarg :action-options)
       (target         :initform #f :initarg :target)
       (trailer        :initform #f :initarg :trailer)
       (comment-p      :initform #f :initarg :comment-p)
       (abbrev         :initform #f)))

    (define git-rebase-line-regexps
      (list
       (cons 'commit
             (concat
              (regexp-opt '("d" "drop" "e" "edit" "f" "fixup"
                            "f -C" "fixup -C" "f -c" "fixup -c"
                            "p" "pick" "r" "reword" "s" "squash")
                          "\\(?1:")
              " \\(?3:[^ \n]+\\)"
              "\\(?: \\(?4:# \\)?\\(?5:.*\\)\\)?"))
       (cons 'exec "\\(?1:x\\|exec\\) \\(?3:.*\\)")
       (cons 'bare (concat (regexp-opt '("b" "break" "noop") "\\(?1:")
                           " *$"))
       (cons 'label
             (concat (regexp-opt '("l" "label" "t" "reset"
                                   "u" "update-ref")
                                 "\\(?1:")
                     " \\(?3:[^ \n]+\\)"
                     "\\(?: \\(?4:# \\)?\\(?5:.*\\)\\)?"))
       (cons 'merge
             (concat "\\(?1:m\\|merge\\) "
                     "\\(?:\\(?2:\\(?21:-[cC]\\) \\(?22:[^ \n]+\\)\\) \\)?"
                     "\\(?3:[^ \n]+\\)"
                     "\\(?: \\(?4:# \\)?\\(?5:.*\\)\\)?"))))

    ;; `git-rebase-comment-re` is Emacs's buffer-local variable; the
    ;; accessor pair is the tree's `defvar-local`.
    (define (git-rebase-comment-re)
      (buffer-local-value (current-buffer) 'git-rebase-comment-re #f))
    (define (set!git-rebase-comment-re value)
      (set-buffer-local-value! (current-buffer) 'git-rebase-comment-re value))

    (define *magit-stash-apply-function* (make-parameter #f))

    (define (%magit-stash-apply rev)
      (let ((f (*magit-stash-apply-function*)))
        (if f
            (f rev)
            (error "magit-stash-apply: (schemacs external magit magit-stash) is not ported"))))

    (define (%comment-start)
      ;; `comment-start`'s buffer-local value, as `newcomment.el` stores
      ;; it; the mode sets it before any line is parsed.
      (buffer-local-value (current-buffer) 'comment-start "#"))

    (define (%fbound? sym)
      ;; `(fboundp SYM)` over this tree's command table.
      (and (command-record-named (symbol->string sym)) #t))

    ;;----------------------------------------------------------------
    ;; Commands (`git-rebase.el:234-285')
    ;;----------------------------------------------------------------

    (define-command (git-rebase-pick)
      "Use commit on current line.
If the region is active, act on all lines touched by the region."
      (interactive '())
      (git-rebase-set-action "pick"))

    (define-command (git-rebase-drop)
      "Drop commit on current line.
If the region is active, act on all lines touched by the region."
      (interactive '())
      (git-rebase-set-action "drop"))

    (define-command (git-rebase-reword)
      "Edit message of commit on current line.
If the region is active, act on all lines touched by the region."
      (interactive '())
      (git-rebase-set-action "reword"))

    (define-command (git-rebase-edit)
      "Stop at the commit on the current line.
If the region is active, act on all lines touched by the region."
      (interactive '())
      (git-rebase-set-action "edit"))

    (define-command (git-rebase-squash)
      "Fold commit on current line into previous commit, edit combined message.
If the region is active, act on all lines touched by the region."
      (interactive '())
      (git-rebase-set-action "squash"))

    (define-command (git-rebase-squish)
      "Fold current into previous commit, discard previous message and edit current.
This is like `git-rebase-squash', except that the other message is kept.
The action indicatore shown in the list commits is \"fixup -c\".  If the
region is active, act on all lines touched by the region."
      (interactive '())
      (git-rebase-set-action "fixup -c"))

    (define-command (git-rebase-fixup)
      "Fold commit on current line into previous commit, discard current message.
If the region is active, act on all lines touched by the region."
      (interactive '())
      (git-rebase-set-action "fixup"))

    (define-command (git-rebase-alter)
      "Meld current into previous commit, discard previous message and use current.
This is like `git-rebase-fixup', except that the other message is kept.
The action indicatore shown in the list commits is \"fixup -C\".  If the
region is active, act on all lines touched by the region."
      (interactive '())
      (git-rebase-set-action "fixup -C"))

    ;;----------------------------------------------------------------
    ;; The line parser (`git-rebase.el:357-529')
    ;;----------------------------------------------------------------

    (define (git-rebase-current-line . rest)
      "Parse current line into a `git-rebase-action' instance.
If the current line isn't recognized as a rebase line, an
instance with all nil values is returned, unless optional
BATCH is non-nil, in which case nil is returned.  Non-nil
BATCH also ignores commented lines."
      (let ((batch (and (pair? rest) (car rest))))
        (save-excursion
          (goto-char (pos-bol))
          (let* ((re-start (if batch
                               "^"
                               (format "^\\(?99:%s\\)? *"
                                       (regexp-quote (%comment-start)))))
                 (type (let loop ((rs git-rebase-line-regexps))
                         (cond
                          ((null? rs) #f)
                          (else
                           (let ((type (car (car rs)))
                                 (re (cdr (car rs))))
                             (parameterize ((*case-fold-search* #f))
                               (if (looking-at (concat re-start re))
                                   type
                                   (loop (cdr rs))))))))))
            (if type
                (git-rebase-action
                 ':action-type type
                 ':action (let ((action (%match-str 1)))
                            (if (%nil? action)
                                #f
                                (let ((cell (assoc action
                                                   git-rebase-short-options)))
                                  (if cell (cdr cell) action))))
                 ':action-options (%match-str 2)
                 ':target (%match-str 3)
                 ':trailer (%match-str 5)
                 ':comment-p (and (%match-str 99) #t))
                (if batch
                    #f
                    ;; Use empty object rather than nil to ease handling.
                    (git-rebase-action)))))))

    (define (git-rebase-set-action action)
      "Set action of commit line to ACTION.
If the region is active, operate on all lines that it touches.
Otherwise, operate on the current line.  As a special case, an
ACTION of nil comments or uncomments the rebase line, regardless
of its action type."
      (let ((bounds (git-rebase-region-bounds #t)))
        (if (pair? bounds)
            (let ((beg (car bounds))
                  (end (cadr bounds)))
              (let ((end-marker (copy-marker end))
                    (pt-below-p (and (mark-active) (< (mark) (point)))))
                (set-marker-insertion-type end-marker #t)
                (goto-char beg)
                (let loop ()
                  (when (< (point) (marker-position end-marker))
                    (let* ((obj (git-rebase-current-line))
                           (action-type (oref obj action-type))
                           (target (oref obj target))
                           (trailer (oref obj trailer))
                           (comment-p (oref obj comment-p)))
                      (cond
                       ((and action (eq? action-type 'commit))
                        (parameterize ((*inhibit-read-only* #t))
                          (magit-delete-line)
                          (insert (concat action " " target " "))
                          (when (magit-git-version>= "2.50.0")
                            (insert "# "))
                          (insert (concat trailer "\n"))))
                       ((and (not action) action-type)
                        (parameterize ((*inhibit-read-only* #t))
                          (if comment-p
                              (delete-region beg (+ beg 2))
                              (insert (%comment-start) " ")))
                        (forward-line))
                       ;; In the case of --rebase-merges, commit lines
                       ;; may have other lines with other action types,
                       ;; empty lines, and "Branch" comments
                       ;; interspersed.  Move along.
                       (else (forward-line)))
                      (loop))))
                (goto-char (cond ((*git-rebase-auto-advance*) end-marker)
                                 (pt-below-p (- (marker-position end-marker) 1))
                                 (else beg)))
                (goto-char (pos-bol))))
            (ding))))

    (define (git-rebase-line-p . rest)
      (let ((pos (and (pair? rest) (car rest))))
        (save-excursion
          (when pos (goto-char pos))
          (and (oref (git-rebase-current-line) action-type) #t))))

    (define (git-rebase-region-bounds . rest)
      "Return region bounds if both ends touch rebase lines.
Each bound is extended to include the entire line touched by the
point or mark.  If the region isn't active and FALLBACK is
non-nil, return the beginning and end of the current rebase line,
if any."
      (let ((fallback (and (pair? rest) (car rest))))
        (cond
         ((use-region-p)
          (let ((beg (magit--bol-position (region-beginning)))
                (end (magit--eol-position (region-end))))
            (and (git-rebase-line-p beg)
                 (git-rebase-line-p end)
                 (list beg (+ end 1)))))
         ((and fallback (git-rebase-line-p))
          (list (pos-bol) (+ (pos-eol) 1)))
         (else #f))))

    (define-command (git-rebase-move-line-down n)
      "Move the current commit (or command) N lines down.
If N is negative, move the commit up instead.  With an active
region, move all the lines that the region touches, not just the
current line."
      (interactive "p")
      (let* ((bounds (or (git-rebase-region-bounds)
                         (list (pos-bol) (+ (pos-eol) 1))))
             (beg (car bounds))
             (end (cadr bounds))
             (pt-offset (- (point) beg))
             (mark-offset (and (mark-active) (- (mark) beg))))
        (save-restriction
          (narrow-to-region
           (point-min)
           (- (if (*git-rebase-show-instructions*)
                  (save-excursion
                    (goto-char (point-min))
                    (let loop ()
                      ;; The output for --rebase-merges has empty lines
                      ;; and "Branch" comments interspersed.
                      (when (or (git-rebase-line-p)
                                (looking-at-p "^$")
                                (looking-at-p (concat
                                               (git-rebase-comment-re)
                                               " Branch")))
                        (forward-line)
                        (loop)))
                    (pos-bol))
                  (point-max))
              1))
          (if (or (and (< n 0) (= beg (point-min)))
                  (and (> n 0) (= end (point-max)))
                  (> end (point-max)))
              (ding)
              (begin
                (goto-char (if (< n 0) beg end))
                (forward-line n)
                (let ((buf (current-buffer)))
                  (atomic-change-group
                   (parameterize ((*inhibit-read-only* #t))
                     (insert (delete-and-extract-region beg end)))
                   (let ((new-beg (- (point) (- end beg))))
                     (when (use-region-p)
                       (set-buffer-local-value! buf 'deactivate-mark #f)
                       (set-mark (+ new-beg mark-offset)))
                     (goto-char (+ new-beg pt-offset))))))))))

    (define-command (git-rebase-move-line-up n)
      "Move the current commit (or command) N lines up.
If N is negative, move the commit down instead.  With an active
region, move all the lines that the region touches, not just the
current line."
      (interactive "p")
      (git-rebase-move-line-down (- n)))

    (define (git-rebase-highlight-region start end window rol)
      (let ((bounds (git-rebase-region-bounds)))
        (parameterize ((*inhibit-read-only* #t))
          (set-buffer-local-value! (current-buffer) 'deactivate-mark #f)
          (mapc delete-overlay (magit-section-highlight-overlays))
          (when bounds
            (magit-section-highlight-range (car bounds) (cadr bounds)
                                           'magit-section-heading-selection))
          (if (and bounds (not (magit-section-keep-region-overlay)))
              (let ((f (default-value 'redisplay-unhighlight-region-function #f)))
                (if f (f rol) #f))
              (let ((f (default-value 'redisplay-highlight-region-function #f)))
                (if f (f start end window rol) #f))))))

    (define (git-rebase-unhighlight-region rol)
      (mapc delete-overlay (magit-section-highlight-overlays))
      (let ((f (default-value 'redisplay-unhighlight-region-function #f)))
        (if f (f rol) #f)))

    (define-command (git-rebase-kill-line)
      "Comment the current action line.
If the action line is already commented, then uncomment it.
If the region is active, act on all lines touched by the region."
      (interactive '())
      (git-rebase-set-action #f))

    (define-command (git-rebase-insert rev)
      "Read an arbitrary commit and insert it below current line."
      (interactive (list (magit-read-branch-or-commit "Insert revision")))
      (forward-line)
      (let ((info (magit-rev-format "%h %s" rev)))
        (if info
            (parameterize ((*inhibit-read-only* #t))
              (insert "pick " info "\n"))
            (user-error "Unknown revision"))))

    (define (git-rebase-set-noncommit-action action value-fn arg)
      (goto-char (pos-bol))
      (let* ((initial-trailer-comment
              (and (not arg)
                   (let* ((obj (git-rebase-current-line))
                          (ln-action (oref obj action))
                          (target (oref obj target))
                          (trailer (oref obj trailer))
                          (comment-p (oref obj comment-p)))
                     (and (equal? ln-action action)
                          (list target trailer comment-p)))))
             (initial (and initial-trailer-comment
                           (car initial-trailer-comment)))
             (trailer (and initial-trailer-comment
                           (cadr initial-trailer-comment)))
             (comment-p (and initial-trailer-comment
                             (car (cddr initial-trailer-comment))))
             (value (value-fn initial)))
        (cond
         ((and (equal? value "") (not initial)) (ding))
         ((equal? value "")
          (parameterize ((*inhibit-read-only* #t))
            (magit-delete-line)))
         (else
          (if initial
              (magit-delete-line)
              (forward-line))
          (insert (concat action " " value
                          (and (equal? value initial)
                               trailer
                               (concat " " trailer))
                          "\n"))
          (unless (*git-rebase-auto-advance*)
            (forward-line -1))))))

    (define-command (git-rebase-exec . rest)
      "Insert a shell command to be run after the current commit.
If there already is such a command on the current line, then edit
that instead.  With a prefix argument insert a new command even
when there already is one on the current line.  With empty input
remove the command on the current line, if any."
      (interactive "P")
      (git-rebase-set-noncommit-action
       "exec"
       (lambda (initial) (read-shell-command "Execute: " initial))
       (and (pair? rest) (car rest))))

    (define-command (git-rebase-label . rest)
      "Add a label after the current commit.
If there already is a label on the current line, then edit that
instead.  With a prefix argument, insert a new label even when
there is already a label on the current line.  With empty input,
remove the label on the current line, if any."
      (interactive "P")
      (git-rebase-set-noncommit-action
       "label"
       (lambda (initial)
         (read-from-minibuffer "Label: " initial
                               magit-minibuffer-local-ns-map))
       (and (pair? rest) (car rest))))

    (define (git-rebase-buffer-labels)
      (let ((labels '()))
        (save-excursion
          (goto-char (point-min))
          (let loop ()
            (when (re-search-forward "^\\(?:l\\|label\\) \\([^ \n]+\\)" #f #t)
              (set! labels (cons (%match-str 1) labels))
              (loop))))
        (reverse labels)))

    (define-command (git-rebase-reset . rest)
      "Reset the current HEAD to a label.
If there already is a reset command on the current line, then
edit that instead.  With a prefix argument, insert a new reset
line even when point is already on a reset line.  With empty
input, remove the reset command on the current line, if any."
      (interactive "P")
      (git-rebase-set-noncommit-action
       "reset"
       (lambda (initial)
         (or (magit-completing-read "Label" (git-rebase-buffer-labels)
                                    #f #t initial)
             ""))
       (and (pair? rest) (car rest))))

    (define-command (git-rebase-update-ref . rest)
      "Insert an update-ref action after the current line.
If there is already an update-ref action on the current line,
then edit that instead.  With a prefix argument, insert a new
action even when there is already one on the current line.  With
empty input, remove the action on the current line, if any."
      (interactive "P")
      (git-rebase-set-noncommit-action
       "update-ref"
       (lambda (initial)
         (or (magit-completing-read "Ref" (magit-list-refs) #f #f initial)
             ""))
       (and (pair? rest) (car rest))))

    (define-command (git-rebase-merge . rest)
      "Add a merge command after the current commit.
If there is already a merge command on the current line, then
replace that command instead.  With a prefix argument, insert a
new merge command even when there is already one on the current
line.  With empty input, remove the merge command on the current
line, if any."
      (interactive "P")
      (git-rebase-set-noncommit-action
       "merge"
       (lambda (ignored)
         (or (magit-completing-read "Merge" (git-rebase-buffer-labels))
             ""))
       (and (pair? rest) (car rest))))

    (define-command (git-rebase-merge-toggle-editmsg)
      "Toggle whether an editor is invoked when performing the merge at point.
When a merge command uses a lower-case -c, the message for the
specified commit will be opened in an editor before creating the
commit.  For an upper-case -C, the message will be used as is."
      (interactive '())
      (let* ((obj (git-rebase-current-line))
             (action-type (oref obj action-type))
             (target (oref obj target))
             (action-options (oref obj action-options))
             (trailer (oref obj trailer)))
        (if (eq? action-type 'merge)
            (parameterize ((*inhibit-read-only* #t))
              (magit-delete-line)
              (insert
               (format "merge %s %s %s\n"
                       (replace-regexp-in-string
                        "-[cC]" (llama if (equal? % "-c") "-C" "-c")
                        action-options #t #t)
                       target
                       trailer)))
            (ding))))

    (define (git-rebase-set-bare-action action arg)
      (goto-char (pos-bol))
      (let* ((obj (git-rebase-current-line))
             (ln-action (oref obj action))
             (comment-p (oref obj comment-p)))
        (let ((same-action-p (equal? action ln-action)))
          (parameterize ((*inhibit-read-only* #t))
            (when (or arg
                      (not ln-action)
                      (not same-action-p)
                      (and same-action-p comment-p))
              (unless (or arg (not same-action-p))
                (magit-delete-line))
              (insert action "\n")
              (unless (*git-rebase-auto-advance*)
                (forward-line -1)))))))

    (define-command (git-rebase-noop . rest)
      "Add noop action at point.

If the current line already contains a noop action, leave it
unchanged.  If there is a commented noop action present, remove
the comment.  Otherwise add a new noop action.  With a prefix
argument insert a new noop action regardless of what is already
present on the current line.

A noop action can be used to make git perform a rebase even if
no commits are selected.  Without the noop action present, git
would see an empty file and therefore do nothing."
      (interactive "P")
      (git-rebase-set-bare-action "noop" (and (pair? rest) (car rest))))

    (define-command (git-rebase-break . rest)
      "Add break action at point.

If there is a commented break action present, remove the comment.
If the current line already contains a break action, add another
break action only if a prefix argument is given.

A break action can be used to interrupt the rebase at the
specified point.  It is particularly useful for pausing before
the first commit in the sequence.  For other cases, the
equivalent behavior can be achieved with `git-rebase-edit'."
      (interactive "P")
      (git-rebase-set-bare-action "break" (and (pair? rest) (car rest))))

    (define-command (git-rebase-undo . rest)
      "Undo some previous changes.
Like `undo' but works in read-only buffers."
      (interactive "P")
      (parameterize ((*inhibit-read-only* #t))
        (undo (and (pair? rest) (car rest)))))

    (define (git-rebase--show-commit . rest)
      (let ((scroll (and (pair? rest) (car rest))))
        (parameterize ((*magit--disable-save-buffers* #t))
          (save-excursion
            (goto-char (pos-bol))
            (let* ((obj (git-rebase-current-line))
                   (action-type (oref obj action-type))
                   (target (oref obj target))
                   (rev (and (eq? action-type 'commit) target)))
              (if rev
                  (cond ((eq? scroll 'up) (magit-diff-show-or-scroll-up))
                        ((eq? scroll 'down) (magit-diff-show-or-scroll-down))
                        (else
                         (apply magit-show-commit rev
                                (magit-diff-arguments 'magit-revision-mode))))
                  (ding)))))))

    (define-command (git-rebase-show-commit)
      "Show the commit on the current line if any."
      (interactive '())
      (git-rebase--show-commit))

    (define-command (git-rebase-show-or-scroll-up)
      "Update the commit buffer for commit on current line.

Either show the commit at point in the appropriate buffer, or if
that buffer is already being displayed in the current frame and
contains information about that commit, then instead scroll the
buffer up."
      (interactive '())
      (git-rebase--show-commit 'up))

    (define-command (git-rebase-show-or-scroll-down)
      "Update the commit buffer for commit on current line.

Either show the commit at point in the appropriate buffer, or if
that buffer is already being displayed in the current frame and
contains information about that commit, then instead scroll the
buffer down."
      (interactive '())
      (git-rebase--show-commit 'down))

    (define-command (git-rebase-backward-line . rest)
      "Move N lines backward (forward if N is negative).
Like `forward-line' but go into the opposite direction."
      (interactive "p")
      (forward-line (- (or (and (pair? rest) (car rest)) 1))))

    ;;----------------------------------------------------------------
    ;; Keymap and menu (`git-rebase.el:145-231')
    ;;----------------------------------------------------------------

    (defvar-keymap git-rebase-mode-map
      :doc "Keymap for Git-Rebase mode."
      :parent special-mode-map
      "C-m" git-rebase-show-commit
      "p"   git-rebase-backward-line
      "n"   forward-line
      "M-p" git-rebase-move-line-up
      "M-n" git-rebase-move-line-down
      "c"   git-rebase-pick
      "d"   git-rebase-drop
      "k"   git-rebase-kill-line
      "C-k" git-rebase-kill-line
      "b"   git-rebase-break
      "e"   git-rebase-edit
      "l"   git-rebase-label
      "M M" git-rebase-merge
      "M t" git-rebase-merge-toggle-editmsg
      "m"   git-rebase-edit
      "s"   git-rebase-squash
      "S"   git-rebase-squish
      "f"   git-rebase-fixup
      "F"   git-rebase-alter
      "A"   git-rebase-alter
      "q"   undefined
      "r"   git-rebase-reword
      "w"   git-rebase-reword
      "t"   git-rebase-reset
      "u"   git-rebase-update-ref
      "x"   git-rebase-exec
      "y"   git-rebase-insert
      "z"   git-rebase-noop
      "SPC" git-rebase-show-or-scroll-up
      "DEL" git-rebase-show-or-scroll-down
      "C-x C-t"        git-rebase-move-line-up
      "M-<up>"         git-rebase-move-line-up
      "M-<down>"       git-rebase-move-line-down
      "<remap> <undo>" git-rebase-undo)

    (put 'git-rebase-alter        ':advertised-binding (kbd "F"))
    (put 'git-rebase-reword       ':advertised-binding (kbd "r"))
    (put 'git-rebase-move-line-up ':advertised-binding (kbd "M-p"))
    (put 'git-rebase-kill-line    ':advertised-binding (kbd "k"))

    (easy-menu-define git-rebase-mode-menu git-rebase-mode-map
      "Git-Rebase mode menu."
      '("Rebase"
        #("Pick" git-rebase-pick #t)
        #("Drop" git-rebase-drop #t)
        #("Reword" git-rebase-reword #t)
        #("Edit" git-rebase-edit #t)
        #("Squash" git-rebase-squash #t)
        #("Fixup" git-rebase-fixup #t)
        #("Kill" git-rebase-kill-line #t)
        #("Noop" git-rebase-noop #t)
        #("Execute" git-rebase-exec #t)
        #("Move Down" git-rebase-move-line-down #t)
        #("Move Up" git-rebase-move-line-up #t)
        "---"
        #("Cancel" with-editor-cancel #t)
        #("Finish" with-editor-finish #t)))

    (define git-rebase-command-descriptions
      '((with-editor-finish           . "tell Git to make it happen")
        (with-editor-cancel           . "tell Git that you changed your mind, i.e., abort")
        (git-rebase-backward-line     . "move point to previous line")
        (forward-line                 . "move point to next line")
        (git-rebase-move-line-up      . "move the commit at point up")
        (git-rebase-move-line-down    . "move the commit at point down")
        (git-rebase-show-or-scroll-up . "show the commit at point in another buffer")
        (git-rebase-show-commit
         . "show the commit at point in another buffer and select its window")
        (undo                         . "undo last change")
        (git-rebase-drop              . "drop the commit at point")
        (git-rebase-kill-line         . "un-/comment current line")
        (git-rebase-insert            . "insert a line for an arbitrary commit")
        (git-rebase-noop              . "add noop action at point")))

    (define git-rebase-fixup-descriptions
      '((git-rebase-squish
         . "fixup -c <commit> = use commit, but meld into previous commit,\n#\
          dropping previous commit's message, and open the editor")
        (git-rebase-fixup
         . "fixup <commit> = use commit, but meld into previous commit,\n#\
          dropping <commit>'s message")
        (git-rebase-alter
         . "fixup -C <commit> = use commit, but meld into previous commit,\n#\
          dropping previous commit's message")))

    ;;----------------------------------------------------------------
    ;; Mode helpers (`git-rebase.el:792-935'), moved up - the mode
    ;; below names them and a Scheme library resolves in order.
    ;;----------------------------------------------------------------

    (define (git-rebase-cancel-confirm force)
      (or (not (buffer-modified-p))
          force
          (magit-confirm 'abort-rebase "Abort this rebase" #f 'noabort)))

    (define (git-rebase-autostash-save)
      (let ((rev (magit-file-line
                  (expand-file-name "rebase-merge/autostash" (magit-gitdir)))))
        (when rev
          (set!with-editor-cancel-alist
           (cons (cons 'stash rev) with-editor-cancel-alist)))))

    (define (git-rebase-autostash-apply)
      (let ((cell (assq 'stash with-editor-cancel-alist)))
        (when cell
          (%magit-stash-apply (cdr cell)))))

    (define (git-rebase-match-comment-line limit)
      (re-search-forward (concat (git-rebase-comment-re) ".*") limit #t))

    (define (git-rebase-mode-font-lock-keywords)
      "Font lock keywords for Git-Rebase mode."
      (let ((re (lambda (type)
                  (cdr (assq type git-rebase-line-regexps))))
            (cs (%comment-start)))
        (list
         (list (concat "^" (cdr (assq 'commit git-rebase-line-regexps)))
               (list 1 'git-rebase-action)
               (list 3 'git-rebase-hash)
               (list 4 'font-lock-comment-face #f #t)
               (list 5 'git-rebase-description #f #t))
         (list (concat "^" (cdr (assq 'exec git-rebase-line-regexps)))
               (list 1 'git-rebase-action)
               (list 3 'git-rebase-description))
         (list (concat "^" (cdr (assq 'bare git-rebase-line-regexps)))
               (list 1 'git-rebase-action))
         (list (concat "^" (cdr (assq 'label git-rebase-line-regexps)))
               (list 1 'git-rebase-action)
               (list 3 'git-rebase-label)
               (list 4 'font-lock-comment-face #f #t)
               (list 5 'git-rebase-description #f #t))
         (list (concat "^" (cdr (assq 'merge git-rebase-line-regexps)))
               (list 1 'git-rebase-action)
               (list 21 'git-rebase-action #f #t)
               (list 22 'git-rebase-hash #t #t)
               (list 3 'magit-branch-local)
               (list 4 'font-lock-comment-face #f #t)
               (list 5 'git-rebase-description #f #t))
         (list (format "^%s Branch \\(.*\\)" cs)
               (list 1 'magit-branch-local #t))
         (list "^drop \\(.+\\)"
               (list 1 'git-rebase-killed-action #t))
         (list (concat (git-rebase-comment-re) " *"
                       (cdr (assq 'commit git-rebase-line-regexps)))
               (list 0 'git-rebase-killed-action #t))
         (list git-rebase-match-comment-line
               (list 0 'font-lock-comment-face))
         (list "\\[[^[]*\\]"
               (list 0 'magit-keyword #t))
         (list "\\(?:fixup!\\|squash!\\|amend!\\)"
               (list 0 'magit-keyword-squash #t))
         (list (format "^%s Rebase \\([^ ]*\\) onto \\([^ ]*\\)" cs)
               (list 1 'git-rebase-comment-hash #t)
               (list 2 'git-rebase-comment-hash #t))
         (list (format "^%s \\(Commands:\\)" cs)
               (list 1 'git-rebase-comment-heading #t)))))

    (define (git-rebase-mode-show-keybindings)
      "Modify the \"Commands:\" section of the comment Git generates.
Modify that section to replace Git's one-letter command abbreviation,
with the key bindings used in Magit.  By default, these are the same,
except for the \"pick\" command."
      (parameterize ((*inhibit-read-only* #t))
        (save-excursion
          (goto-char (point-min))
          (when (and (*git-rebase-show-instructions*)
                     (re-search-forward
                      (concat (git-rebase-comment-re) "\\s-+p, pick")
                      #f #t))
            (goto-char (pos-bol))
            (git-rebase--insert-descriptions git-rebase-command-descriptions)
            (let ((cmd #f)
                  (line (concat (git-rebase-comment-re)
                                "\\(?:\\( \\.?     *\\)\\|"
                                "\\( +\\)\\([^\n,],\\) \\([^\n ]+\\) \\)")))
              (let loop ()
                (when (re-search-forward line #f #t)
                  (if (%match-str 1)
                      (if (assq cmd git-rebase-fixup-descriptions)
                          (delete-line)
                          (replace-match (make-string 10 #\space) #t #t #f 1))
                      (begin
                        (set! cmd
                              (string->symbol
                               (concat "git-rebase-" (%match-str 4))))
                        (cond
                         ((not (%fbound? cmd))
                          (delete-line))
                         ((eq? cmd 'git-rebase-fixup)
                          (delete-line)
                          (git-rebase--insert-descriptions
                           git-rebase-fixup-descriptions))
                         (else
                          (add-text-properties
                           (pos-bol) (+ (pos-eol) 1)
                           (list 'font-lock-face 'font-lock-comment-face))
                          (replace-match " " #t #t #f 2)
                          (replace-match
                           (string-pad
                            (save-match-data
                              (substitute-command-keys
                               (format "\\[%s]" cmd)))
                            8)
                           #t #t #f 3)))))
                  (loop))))))))

    (define (git-rebase--insert-descriptions alist)
      (pcase-dolist (`(,cmd . ,desc) alist)
        (insert
         (propertize (format "%s %s %s\n"
                             (%comment-start)
                             (string-pad
                              (substitute-command-keys
                               (format "\\[%s]" cmd))
                              8)
                             (string-replace "#" (%comment-start) desc))
                     'font-lock-face 'font-lock-comment-face))))

    (define (git-rebase-mode-disable-before-save-hook)
      (set-buffer-local-value! (current-buffer) 'before-save-hook '()))

    ;;----------------------------------------------------------------
    ;; Mode (`git-rebase.el:755-792')
    ;;----------------------------------------------------------------

    ;; This tree's `define-derived-mode' does not invent the hook.
    (define git-rebase-mode-hook (make-parameter '()))

    (define-derived-mode (git-rebase-mode special-mode "Git Rebase"
                                          git-rebase-mode-map
                                          git-rebase-mode-hook)
      "Major mode for editing of a Git rebase file.
Rebase files are generated when you run \"git rebase -i\" or run
`magit-interactive-rebase'.  They describe how Git should perform
the rebase.  See the documentation for git-rebase (e.g., by
running \"man git-rebase\" at the command line) for details."
      :interactive #f
      :group 'git-rebase
      (set!comment-start (or (magit-get "core.commentChar") "#"))
      (set!git-rebase-comment-re
       (concat "^" (regexp-quote (%comment-start))))
      (set!font-lock-defaults!
       (list (git-rebase-mode-font-lock-keywords) #t #t))
      (unless (*git-rebase-show-instructions*)
        (parameterize ((*inhibit-read-only* #t))
          (flush-lines (git-rebase-comment-re))))
      (unless (with-editor-mode-variable)
        ;; Maybe already enabled when using `shell-command' or an Emacs
        ;; shell.
        (with-editor-mode 1))
      (when (*git-rebase-confirm-cancel*)
        (add-hook with-editor-cancel-query-functions
                  git-rebase-cancel-confirm #f #t))
      (set-buffer-local-value! (current-buffer)
                               'redisplay-highlight-region-function
                               git-rebase-highlight-region)
      (set-buffer-local-value! (current-buffer)
                               'redisplay-unhighlight-region-function
                               git-rebase-unhighlight-region)
      (add-hook with-editor-pre-cancel-hook git-rebase-autostash-save #f #t)
      (add-hook with-editor-post-cancel-hook git-rebase-autostash-apply #f #t)
      (set-buffer-local-value! (current-buffer)
                               'imenu-prev-index-position-function
                               magit-imenu--rebase-prev-index-position-function)
      (set-buffer-local-value! (current-buffer)
                               'imenu-extract-index-name-function
                               magit-imenu--rebase-extract-index-name-function))

    (add-hook git-rebase-mode-hook git-rebase-mode-show-keybindings #f)
    (add-hook git-rebase-mode-hook git-rebase-mode-disable-before-save-hook #f)

    (define git-rebase-filename-regexp "/git-rebase-todo\\'")

    ;; `auto-mode-alist` is a parameter here; the pair is Emacs's.
    (*auto-mode-alist*
     (cons (cons git-rebase-filename-regexp 'git-rebase-mode)
           (*auto-mode-alist*)))

    (set!with-editor-server-window-alist
     (cons (cons git-rebase-filename-regexp 'switch-to-buffer)
           with-editor-server-window-alist))

    (set!with-editor-file-name-history-exclude
     (cons git-rebase-filename-regexp
           with-editor-file-name-history-exclude))

    ;;----------------------------------------------------------------
    ;; Imenu (`git-rebase.el:922-937')
    ;;----------------------------------------------------------------

    (define (magit-imenu--rebase-prev-index-position-function)
      "Move point to previous commit in git-rebase buffer.
Used as a value for `imenu-prev-index-position-function'."
      (catch 'found
        (lambda ()
          (let loop ()
            (unless (bobp)
              (git-rebase-backward-line)
              (if (git-rebase-line-p)
                  (throw 'found #t)
                  (loop)))))
        (lambda (key . args) (car args))))

    (define (magit-imenu--rebase-extract-index-name-function)
      "Return imenu name for line at point.
Point should be at the beginning of the line.  This function
is used as a value for `imenu-extract-index-name-function'."
      (buffer-substring-no-properties (pos-bol) (pos-eol)))
  ))
