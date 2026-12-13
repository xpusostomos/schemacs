(define-library (schemacs vc log-edit)
  ;; This library mirrors GNU Emacs's `lisp/vc/log-edit.el' - the
  ;; major mode and machinery for editing VC commit messages.
  ;;
  ;; **The parts that are not carried**, each because what it stands on
  ;; is not ported here:
  ;;
  ;;  * `log-edit-diff-fileset' and `log-edit-insert-changelog-entry`'s
  ;;    fileset check call vc.el (`vc-diff`, `vc-deduce-fileset`); the
  ;;    first signals, the second skips the "ChangeLog file not in the
  ;;    changeset" warning. Named at both sites.
  ;;  * `log-edit-generate-changelog-from-diff` needs
  ;;    `diff-add-log-current-defuns` from diff-mode.el; it signals a
  ;;    message naming diff-mode.
  ;;  * `log-edit-insert-cvs-rcstemplate` calls `cvs`, and
  ;;    `log-edit-add-to-changelog` reaches add-log, which is ported in
  ;;    `(schemacs vc add-log)` (its own vc/diff gaps are named there).
  ;;
  ;; **Representation departures**: the defcustoms are parameters read
  ;; by calling them; the buffer-local variables Emacs declares with
  ;; `defvar-local`/`setq-local` are accessor pairs over the buffer
  ;; slot; and the Lisp-2 pairs Emacs has here are split -
  ;; `log-edit-font-lock-keywords` is the *function* (font-lock's
  ;; default names it) and the data is `*log-edit-font-lock-keywords*`.
  ;; `log-edit-previous-comment`'s "Empty comment ring" messages and
  ;; rings (`log-edit.el:290`).
  ;;
  ;; The file's tool-bar map is built as Emacs builds it, from
  ;; `tool-bar-local-item-from-menu` - minus the items whose images
  ;; this tree does not ship.

  (import
    (scheme base)
    (only (guile) format)
    (only (schemacs buffer)
          current-buffer set-buffer with-current-buffer buffer-read-only?
          buffer-name buffer-file-name set!buffer-file-name
          get-buffer-create get-buffer buffer-live-p erase-buffer
          set-buffer-local-value! local-variable-p buffer-local-value
          call-with-buffer-local find-buffer-visiting)
    (only (schemacs cmds) delete-char beginning-of-line end-of-line forward-char)
    (only (schemacs dispnew) ding)
    (only (schemacs syntax) skip-chars-forward skip-chars-backward
          skip-syntax-forward skip-syntax-backward)
    (only (schemacs custom) define-custom)
    (only (schemacs editfns)
          point goto-char insert delete-region insert-buffer-substring
          buffer-substring buffer-substring-no-properties
          buffer-substring-no-properties line-beginning-position
          line-end-position forward-line bolp eobp bobp char-after char-before
          narrow-to-region widen
          save-restriction pos-bol pos-eol point-marker ngettext
          propertize point-min point-max buffer-string buffer-size
          user-full-name message save-excursion)
    (only (schemacs search)
          re-search-forward re-search-backward search-backward looking-at
          looking-back match-beginning match-end match-string
          match-string-no-properties regexp-quote save-match-data
          string-match replace-match match-substitute-replacement)
    (only (schemacs marker) marker-position set-marker copy-marker markerp)
    (only (schemacs simple)
          rfc822-goto-eoh *last-command* *this-command* special-mode
          hard-newline *use-hard-newlines*
          push-mark just-one-space delete-horizontal-space)
    (only (schemacs subr)
          run-hooks add-hook kbd string-replace run-hook-with-args
          split-string menu-bar-separator define-key-after cdr-safe delq ignore
          with-temp-buffer)
    (only (schemacs textmodes fill)
          fill-column fill-region fill-paragraph-function
          set!fill-paragraph-function fill-indent-according-to-mode
          set!fill-indent-according-to-mode fill-forward-paragraph-function
          do-auto-fill)
    (only (schemacs indent) indent-rigidly current-left-margin
          indent-to-left-margin indent-region)
    (only (schemacs indentc) indent-to current-column current-indentation)
    (only (schemacs frame)
          window-buffer selected-window window-live-p
          *current-frame* selected-frame)
    (only (schemacs window)
          display-buffer display-buffer-no-window delete-window
          quit-windows-on save-selected-window get-buffer-window
          pop-to-buffer *display-buffer-overriding-action*)
    (only (schemacs tool-bar) tool-bar-local-item-from-menu)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs font-lock)
          font-lock-register-keyword-variable! set!font-lock-defaults!
          font-lock-extra-managed-props set!font-lock-extra-managed-props)
    (only (schemacs jit-lock)
          jit-lock-contextually set!jit-lock-contextually!)
    (only (schemacs core cursor-sensor) cursor-intangible-mode)
    (only (schemacs files)
          hack-dir-local-variables-non-file-buffer
          file-relative-name find-file-noselect y-or-n-p kill-buffer)
    (only (schemacs fileio) file-readable-p file-exists-p
          expand-file-name file-name-directory file-name-nondirectory)
    (only (schemacs files) insert-file-contents)
    (only (schemacs callproc) call-process)
    (only (schemacs core ring)
          make-ring ring-empty-p ring-insert ring-ref ring-length
          ring-member ring-remove)
    (only (schemacs core seq) seq-uniq)
    (only (schemacs core cl-seq) cl-subsetp)
    (only (schemacs core easymenu) easy-menu-define)
    (only (schemacs core syntax-macros) push)
    (only (schemacs core derived) derived-mode-p define-derived-mode)
    (only (schemacs core warnings) display-warning)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs help-fns) describe-function)
    (only (schemacs minibuffer) read-from-minibuffer format-prompt)
    (only (schemacs buffer) major-mode save-current-buffer
          set!buffer-read-only *case-fold-search* *kill-buffer-hook*
          bury-buffer)
    (only (schemacs character) string-width)
    (only (schemacs minibuffer) assoc-string)
    (only (schemacs textprop) put-text-property)
    (only (schemacs search) set-match-data search-forward)
    (only (schemacs fns) mapconcat length= length< concat elt nreverse nth
          identity mapcar)
    (only (schemacs core byte-run) make-obsolete)
    (only (schemacs undo) undo-boundary)
    (only (schemacs data) aref /= mod)
    (only (schemacs pages) forward-page)
    (only (schemacs textmodes paragraphs) paragraph-start)
    (only (schemacs timefns) format-time-string)
    (only (schemacs faces) defface)
    (only (schemacs textmodes text-mode) text-mode)
    (only (schemacs eval) funcall)
    (only (schemacs startup) user-mail-address)
    (only (schemacs command) define-command call-interactively
          current-prefix-arg called-interactively?)
    (only (schemacs fns) %length nconc)
    (only (schemacs keyboard) read-key-sequence)
    (only (schemacs vc add-log)
          change-log-mode change-log-default-name set!change-log-default-name
          change-log-unindented-file-names-re change-log-read-defuns
          change-log-insert-entries add-log-find-changelog-buffer
          find-change-log *add-log-full-name* *add-log-mailing-address*
          *add-log-time-format* add-log-time-zone-rule
          *add-log-dont-create-changelog-file* add-change-log-entry
          *add-log-current-defun-function* prompt-for-change-log-name
          add-log-edit-prev-comment *log-edit-previous-comment-function*
          change-log-tag-re)
    (only (schemacs vc pcvs-util) cvs-bury-buffer cvs-insert-strings)
    (only (schemacs replace)
          replace-regexp-in-region replace-string-in-region flush-lines))

  (export
   log-edit log-edit-mode log-edit-mode-map log-edit-menu
   log-edit-tool-bar-map
   *log-edit-confirm* *log-edit-keep-buffer* *log-edit-require-final-newline*
   *log-edit-setup-invert* *log-edit-setup-add-author* *log-edit-hook*
   *log-edit-mode-hook* *log-edit-done-hook* *log-edit-strip-single-file-name*
   *log-edit-changelog-full-paragraphs*
   log-edit-files-buf log-edit-maximum-comment-ring-size
   log-edit-comment-ring set!log-edit-comment-ring
   log-edit-comment-ring-index
   set!log-edit-comment-ring-index log-edit-last-comment-match
   log-edit-callback set!log-edit-callback
   log-edit-listfun set!log-edit-listfun
   log-edit-diff-function set!log-edit-diff-function
   log-edit-parent-buffer set!log-edit-parent-buffer
   log-edit-vc-backend set!log-edit-vc-backend
   log-edit-initial-files set!log-edit-initial-files
   log-edit-new-comment-index log-edit-previous-comment
   log-edit-next-comment log-edit-comment-search-backward
   log-edit-comment-search-forward log-edit-comment-to-change-log
   *log-edit-changelog-use-first* *log-edit-author*
   *log-edit-rewrite-tiny-change* *log-edit-rewrite-fixes*
   log-edit--insert-filled-defuns log-edit-fill-entry log-edit-do-auto-fill
   log-edit-hide-buf log-edit-remember-comment log-edit-done
   log-edit-kill-buffer log-edit-files log-edit-mode-help
   *log-edit-common-indent* log-edit-set-common-indentation
   log-edit-show-diff log-edit-maybe-show-diff log-edit-show-files
   log-edit-empty-buffer-p log-edit--make-header-line
   log-edit-insert-message-template log-edit-insert-cvs-template
   log-edit-done-strip-cvs-lines log-edit-insert-cvs-rcstemplate
   log-edit-insert-filenames log-edit-insert-filenames-without-changelog
   log-edit-add-to-changelog log-edit-add-field
   log-edit-generate-changelog-from-diff log-edit-insert-changelog
   log-edit-narrow-changelog log-edit-changelog-paragraph
   log-edit-changelog-subparagraph log-edit-changelog-entry
   log-edit-changelog-ours-p log-edit-changelog-entries
   log-edit-changelog--pattern log-edit-changelog-insert-entries
   log-edit-insert-changelog-entries log-edit-insert-changelog-entry
   log-edit-toggle-header log-edit-set-header log-edit-extract-headers
   log-edit--toggle-amend
   log-edit-font-lock-keywords *log-edit-font-lock-keywords*
   log-edit-font-lock-gnu-keywords)

  (begin

    ;;----------------------------------------------------------------
    ;; The map and the menu (`log-edit.el:57-107`). The commands are
    ;; defined below in Emacs's order; the keys are bound at the end of
    ;; this library, because a `define-key` resolves its command as the
    ;; form runs.
    ;;----------------------------------------------------------------

    (define log-edit-mode-map (make-sparse-keymap))

    (define log-edit-tool-bar-map #f)
    ;; ^ Built below, after the tool-bar helpers are bound.

    ;;----------------------------------------------------------------
    ;; The options (`log-edit.el:130-243').
    ;;----------------------------------------------------------------

    (define-custom *log-edit-confirm* 'changed
      "If non-nil, `log-edit-done' will request confirmation.
If `changed', only request confirmation if the list of files has
  changed since the beginning of the `log-edit' session."
      :group 'log-edit
      :type '(choice (const changed) (const t) (const nil)))

    (define-custom *log-edit-keep-buffer* #f
      "If non-nil, don't hide the buffer after `log-edit-done'."
      :group 'log-edit :type 'boolean)

    (define-custom *log-edit-require-final-newline* #t
      "Enforce a newline at the end of commit log messages.
Enforce it silently if t, query if non-nil and don't do anything if nil."
      :group 'log-edit
      :type '(choice (const ask) (const t) (const nil)))

    (define-custom *log-edit-setup-invert* #f
      "Non-nil means `log-edit' should invert the meaning of its SETUP arg.
If SETUP is `force', this variable has no effect."
      :group 'log-edit :type 'boolean)

    (define-custom *log-edit-setup-add-author* #f
      "Non-nil means `log-edit' may add the `Author:' header.
This applies when its SETUP argument is non-nil."
      :version "24.4" :group 'log-edit :type 'boolean)

    (define *log-edit-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `log-edit-hook' (`log-edit.el:174'), declared
    ;; empty here and given its real default below its default
    ;; functions (a `define-custom` evaluates STANDARD as it is
    ;; declared, and those procedures do not exist yet).

    (define-custom *log-edit-mode-hook* '()
      "Hook run when entering `log-edit-mode'."
      :group 'log-edit :type 'hook)

    (define-custom *log-edit-done-hook* '()
      "Hook run before doing the actual commit."
      :group 'log-edit :type 'hook)

    (define-custom *log-edit-strip-single-file-name* #f
      "If non-nil, remove file name from single-file log entries."
      :type 'boolean :group 'log-edit :version "24.1")

    (define-custom *log-edit-changelog-full-paragraphs* #t
      "If non-nil, include full ChangeLog paragraphs in the log."
      :type 'boolean :group 'log-edit)

    (define log-edit-files-buf "*log-edit-files*")

    ;; Buffer-local variables, as accessor pairs (`defvar-local`).
    (define (log-edit-callback)
      (buffer-local-value (current-buffer) 'log-edit-callback #f))
    (define (set!log-edit-callback value)
      (set-buffer-local-value! (current-buffer) 'log-edit-callback value))
    (define (log-edit-listfun)
      (buffer-local-value (current-buffer) 'log-edit-listfun #f))
    (define (set!log-edit-listfun value)
      (set-buffer-local-value! (current-buffer) 'log-edit-listfun value))
    (define (log-edit-diff-function)
      (buffer-local-value (current-buffer) 'log-edit-diff-function
                          (lambda ()
                            (error "Diff functionality has not been set up"))))
    (define (set!log-edit-diff-function value)
      (set-buffer-local-value! (current-buffer) 'log-edit-diff-function value))
    (define (log-edit-parent-buffer)
      (buffer-local-value (current-buffer) 'log-edit-parent-buffer #f))
    (define (set!log-edit-parent-buffer value)
      (set-buffer-local-value! (current-buffer) 'log-edit-parent-buffer value))
    (define (log-edit-vc-backend)
      (buffer-local-value (current-buffer) 'log-edit-vc-backend #f))
    (define (set!log-edit-vc-backend value)
      (set-buffer-local-value! (current-buffer) 'log-edit-vc-backend value))
    (define (log-edit-initial-files)
      (buffer-local-value (current-buffer) 'log-edit-initial-files #f))
    (define (set!log-edit-initial-files value)
      (set-buffer-local-value! (current-buffer) 'log-edit-initial-files value))

    (define log-edit-maximum-comment-ring-size 32)
    (define log-edit-global-comment-ring
      (make-ring log-edit-maximum-comment-ring-size))
    ;; ^ The global ring. A buffer may have its own (`git-commit-mode`
    ;; makes one); `log-edit-comment-ring` is that accessor.
    (define (log-edit-comment-ring)
      (buffer-local-value (current-buffer) 'log-edit-comment-ring
                          log-edit-global-comment-ring))
    (define (set!log-edit-comment-ring value)
      (set-buffer-local-value! (current-buffer) 'log-edit-comment-ring value))

    (define (log-edit-comment-ring-index)
      (buffer-local-value (current-buffer) 'log-edit-comment-ring-index #f))
    (define (set!log-edit-comment-ring-index value)
      (set-buffer-local-value! (current-buffer) 'log-edit-comment-ring-index value))

    (define log-edit-last-comment-match "")

    ;;----------------------------------------------------------------
    ;; The comment ring (`log-edit.el:251-430').
    ;;----------------------------------------------------------------

    (define (log-edit-new-comment-index stride len)
      ;; GNU Emacs's `log-edit-new-comment-index' (`log-edit.el:251').
      (mod (cond ((log-edit-comment-ring-index)
                  (+ (log-edit-comment-ring-index) stride))
                 ;; Initialize the index on the first use of this command
                 ;; so that the first M-p gets index 0, and the first M-n
                 ;; gets index -1.
                 ((> stride 0) (- stride 1))
                 (else stride))
           len))

    (define-command (log-edit-previous-comment arg)
      ;; GNU Emacs's `log-edit-previous-comment' (`log-edit.el:263').
      (interactive "*p")
      (let ((len (ring-length (log-edit-comment-ring))))
        (if (<= len 0)
            (begin (message "Empty comment ring") (ding))
            ;; Don't use `erase-buffer' because we don't want to `widen'.
            (begin
              (delete-region (point-min) (point-max))
              (set!log-edit-comment-ring-index
               (log-edit-new-comment-index arg len))
              (message "Comment %d" (+ 1 (log-edit-comment-ring-index)))
              (insert (ring-ref (log-edit-comment-ring)
                                (log-edit-comment-ring-index)))))))

    (define-command (log-edit-next-comment arg)
      ;; GNU Emacs's `log-edit-next-comment' (`log-edit.el:279').
      (interactive "*p")
      (log-edit-previous-comment (- arg)))

    (define-command (log-edit-comment-search-backward str stride)
      ;; GNU Emacs's `log-edit-comment-search-backward'
      ;; (`log-edit.el:286').
      (interactive
       (list (read-from-minibuffer
              (format-prompt "Comment substring" log-edit-last-comment-match)
              #f #f #f #f log-edit-last-comment-match)
             #f))
      (unless stride (set! stride 1))
      (if (string=? str "")
          (set! str log-edit-last-comment-match)
          (set! log-edit-last-comment-match str))
      (let* ((str (regexp-quote str))
             (len (ring-length (log-edit-comment-ring)))
             (n (log-edit-new-comment-index stride len)))
        (let loop ()
          (when (or (>= n len) (< n 0)) (error "Not found"))
          (if (not (string-match str (ring-ref (log-edit-comment-ring) n)))
              (begin (set! n (+ n stride)) (loop))
              #f))
        (set!log-edit-comment-ring-index n)
        (log-edit-previous-comment 0)))

    (define-command (log-edit-comment-search-forward str)
      ;; GNU Emacs's `log-edit-comment-search-forward'
      ;; (`log-edit.el:317').
      (interactive
       (list (read-from-minibuffer
              (format-prompt "Comment substring" log-edit-last-comment-match)
              #f #f #f #f log-edit-last-comment-match)))
      (log-edit-comment-search-backward str -1))

    (define-command (log-edit-comment-to-change-log whoami file-name)
      ;; GNU Emacs's `log-edit-comment-to-change-log'
      ;; (`log-edit.el:332').
      (interactive
       (if (current-prefix-arg)
           (list (current-prefix-arg) (prompt-for-change-log-name))
           '(#f #f)))
      (let ((comment (ring-ref (log-edit-comment-ring) 0))
            (end #f))
        ;; Don't let add-change-log-entry insert a defun name.
        (parameterize ((*add-log-current-defun-function* ignore))
          ;; Call add-log to do half the work.
          (add-change-log-entry whoami file-name #t #t #f))
        ;; Insert the VC comment, leaving point before it.
        (set! end (save-excursion (insert comment) (point-marker)))
        (if (looking-at "\\s *\\s(")
            ;; It starts with an open-paren, as in "(foo): Frobbed."
            ;; So remove the ": " add-log inserted.
            (delete-char -2))
        ;; Canonicalize the white space between the file name and comment.
        (just-one-space)
        ;; Indent rest of the text the same way add-log indented the first line.
        (let ((indentation (current-column)))
          (save-excursion
            (let loop ()
              (if (< (point) end)
                  (begin
                    (forward-line 1)
                    (indent-to indentation)
                    (loop))
                  (set! end (point))))))
        ;; Fill the inserted text, preserving open-parens at bol.
        (let ((paragraph-start (string-append (paragraph-start)
                                              "\\|\\s *\\s(")))
          (beginning-of-line)
          (call-with-buffer-local
           'paragraph-start paragraph-start
           (lambda () (fill-region (point) end))))
        ;; Canonicalize the white space at the end of the entry so it is
        ;; separated from the next entry by a single blank line.
        (skip-syntax-forward " " end)
        (delete-char (- (skip-syntax-backward " ")))
        (or (eobp) (looking-at "\n\n")
            (insert "\n"))))

    ;;----------------------------------------------------------------
    ;; The mode's faces and keywords (`log-edit.el:435-573').
    ;;----------------------------------------------------------------

    (defface 'log-edit-summary '((t (:inherit font-lock-function-name-face)))
      "Face for the summary in `log-edit-mode' buffers.")
    (defface 'log-edit-headers-separator
      '((t (:inherit separator-line :extend t)))
      "Face for the separator line in `log-edit-mode' buffers."
      ':version "32.1")
    (defface 'log-edit-header '((t (:inherit font-lock-keyword-face)))
      "Face for the headers in `log-edit-mode' buffers.")
    (defface 'log-edit-unknown-header '((t (:inherit font-lock-comment-face)))
      "Face for unknown headers in `log-edit-mode' buffers.")

    (define log-edit-headers-alist
      '(("Summary" . log-edit-summary) ("Fixes") ("Author")))

    (define log-edit-header-contents-regexp
      "[ \t]*\\(.*\\(\n[ \t].*\\)*\\)\n?")

    (define (log-edit-match-to-eoh limit)
      ;; GNU Emacs's `log-edit-match-to-eoh' (`log-edit.el:455').
      (let ((start (point)))
        (rfc822-goto-eoh)
        (if (< (point) start)
            #f
            (begin
              (set-match-data (list start (point)))
              (point)))))

    (define (log-edit-goto-eoh)
      ;; GNU Emacs's `log-edit-goto-eoh' (`log-edit.el:470').
      (goto-char (point-min))
      (when (re-search-forward
             "^\\([^[:alpha:]]\\|[[:alnum:]-]+[^[:alnum:]-]\\)" #f 'move)
        (goto-char (match-beginning 0))))

    (define (log-edit--match-first-line limit)
      ;; GNU Emacs's `log-edit--match-first-line' (`log-edit.el:477').
      (let ((start (point)))
        (log-edit-goto-eoh)
        (skip-chars-forward "\n")
        (and (< start (line-end-position))
             (< (point) limit)
             (save-excursion
               (not (re-search-backward "^Summary:[ \t]*[^ \t\n]" #f #t)))
             (looking-at ".+")
             (begin
               (goto-char (match-end 0))
               (put-text-property (point-min) (point)
                                  'jit-lock-defer-multiline #t)
               (point)))))

    (define *log-edit-font-lock-keywords*
      ;; The C's `log-edit-font-lock-keywords' data.
      `((log-edit-match-to-eoh
         (,(concat "^\\(\\([[:alpha:]-]+\\):\\)"
                   log-edit-header-contents-regexp)
          (begin (goto-char (match-beginning 0)) (match-end 0)) #f
          (1 (if (assoc-string (match-string 2) log-edit-headers-alist #t)
                 'log-edit-header
                 'log-edit-unknown-header)
             #f lax)
          ;; From `log-edit-header-contents-regexp':
          (3 (or (cdr (assoc-string (match-string 2) log-edit-headers-alist #t))
                 'log-edit-header)
             #f lax))
         ("^\n"
          (and
           ;; This fixes a bug with `git-commit-mode', a NonGNU ELPA package
           ;; used by Magit.
           (not (bound-and-true-p git-commit-mode))
           (begin (goto-char (match-end 0)) (+ 1 (match-end 0))))
          #f
          (0 '(face log-edit-headers-separator
                    display-line-numbers-disable t front-sticky t
                    rear-nonsticky t
                    cursor-intangible t))))
        (log-edit--match-first-line (0 'log-edit-summary))))

    (define log-edit-font-lock-gnu-style #f)

    (define log-edit-font-lock-gnu-keywords
      ;; The C's `log-edit-font-lock-gnu-keywords'.
      '(("^[ \t]*\\(?:\\* .*\\)?\\(([^\n)]*,\\s-*\\)$"
         (1 '(face font-lock-warning-face
              help-echo "Continue function lists with \")\n(\".") t))
        ("):[ \t\n]*[[:alpha:]]+\\(ed\\)\\>"
         (1 '(face font-lock-warning-face help-echo "Use present tense.") t))
        ("): [a-z]" (0 '(face font-lock-warning-face help-echo "Capitalize.") t))
        ("[^[:upper:]]\\(\\. [[:upper:]]\\)"
         (1 '(face font-lock-warning-face
              help-echo "Use two spaces to end a sentence") t))
        ("^("
         (0 (let ((beg (max (point-min) (- (match-beginning 0) 2))))
              (put-text-property beg (match-end 0) 'font-lock-multiline #t)
              (if (eq? (char-syntax (char-after beg)) #\w)
                  '(face font-lock-warning-face
                    help-echo "Punctuate previous line.")))
            t))))

    (define (log-edit-font-lock-keywords)
      ;; GNU Emacs's `log-edit-font-lock-keywords' function
      ;; (`log-edit.el:568').
      (if log-edit-font-lock-gnu-style
          (append *log-edit-font-lock-keywords*
                  log-edit-font-lock-gnu-keywords)
          *log-edit-font-lock-keywords*))

    (font-lock-register-keyword-variable!
     'log-edit-font-lock-keywords log-edit-font-lock-keywords)

    ;;----------------------------------------------------------------
    ;; Setting up the buffer (`log-edit.el:576-641').
    ;;----------------------------------------------------------------

    (define-command (log-edit callback setup params buffer mode)
      ;; GNU Emacs's `log-edit' (`log-edit.el:576').
      (interactive
       (list #f #f #f #f #f))
      (let ((parent (current-buffer)))
        (if buffer (pop-to-buffer buffer))
        (when (and (*log-edit-setup-invert*) (not (eq? setup 'force)))
          (set! setup (not setup)))
        (if mode
            (funcall mode)
            (log-edit-mode))
        (set!log-edit-callback callback)
        (if (list? params)
            (for-each
             (lambda (crt)
               (set-buffer-local-value! (current-buffer) (car crt) (cdr crt)))
             params)
            ;; For backward compatibility with log-edit up to version 22.2
            ;; accept non-list PARAMS to mean `log-edit-list'.
            (set!log-edit-listfun params))
        (if buffer (set!log-edit-parent-buffer parent))
        (set!log-edit-initial-files (log-edit-files))
        (when setup
          (erase-buffer)
          (run-hooks *log-edit-hook*))
        (push-mark (point-max))
        ;; `vc-start-logentry' already emits a message; avoid a duplicate,
        ;; and ensure we don't emit one at all in the case of doing the
        ;; action immediately.
        (unless mode
          (message "%s" (substitute-command-keys
                         "Press \\[log-edit-done] when you are done editing.")))))

    (define-derived-mode (log-edit-mode text-mode "Log-Edit"
                                        log-edit-mode-map
                                        *log-edit-mode-hook*)
      "Major mode for editing version-control (VC) commit log messages.
When done editing the log entry, type \\[log-edit-done], which will
trigger the actual commit of the file(s).
Several other handy support commands are provided, and the package
from which this is used might also provide additional commands (under
the \\[vc-prefix-map] prefix for VC commands, for example).

\\{log-edit-mode-map}"
      (set!font-lock-defaults! (list 'log-edit-font-lock-keywords #t))
      (set!font-lock-extra-managed-props
       (cons 'display-line-numbers-disable (font-lock-extra-managed-props)))
      (set!font-lock-extra-managed-props
       (cons 'cursor-intangible (font-lock-extra-managed-props)))
      (set!jit-lock-contextually! #t)  ;For the "first line is summary".
      (set!fill-paragraph-function log-edit-fill-entry)
      (set-buffer-local-value! (current-buffer) 'normal-auto-fill-function
                               log-edit-do-auto-fill)
      (set-buffer-local-value! (current-buffer) 'log-edit-comment-ring-index #f)
      (add-hook *kill-buffer-hook* log-edit-remember-comment #f #t)
      (hack-dir-local-variables-non-file-buffer)
      (cursor-intangible-mode 1)
      ;; Replace the tool bar map with `log-edit-tool-bar-map'.
      (set-buffer-local-value! (current-buffer) 'tool-bar-map
                               log-edit-tool-bar-map))

    (define-command (log-edit--insert-filled-defuns func-names)
      ;; GNU Emacs's `log-edit--insert-filled-defuns'
      ;; (`log-edit.el:644').
      (if (not func-names)
          (insert ":")
          (begin
            ;; Insert a space unless this list of defun names is being
            ;; inserted at the start of a line or after a space character.
            (unless (or (memv (char-before) (list #\newline #\space))
                        (> (current-column) (fill-column)))
              (insert " "))
            (let ((inside-paren-pair #f)
                  (first-line #t)
                  (name #f))
              ;; Now insert the functions names one by one, inserting newlines
              ;; as appropriate.
              (let loop ()
                (when (pair? func-names)
                  (set! name (car func-names))
                  (set! func-names (cdr func-names))
                  ;; If inserting `name' after preexisting text in the first
                  ;; line would overflow the fill column, place it on its own
                  ;; line.
                  (if (and first-line
                           (> (current-column) 0)
                           (> (+ (current-column)
                                 (string-width name)
                                 ;; If this be the last name, the column must
                                 ;; be followed by an extra colon character.
                                 (if func-names 1 2))
                              (fill-column)))
                      (begin
                        (insert "\n")
                        ;; Iterate over this function name again.
                        (set! func-names (cons name func-names)))
                      (if inside-paren-pair
                          ;; If `name' is not the first item in a list of defuns
                          ;; and inserting it would overflow the fill column,
                          ;; start a new list of defuns on the next line.
                          (if (> (+ (current-column)
                                    (string-width name)
                                    ;; If this be the last name, the column must
                                    ;; be followed by an extra colon character;
                                    ;; however, there are two separator characters
                                    ;; that will be deleted, so the number of
                                    ;; columns to add to this in the case of
                                    ;; `name' being final and in other cases are 0
                                    ;; and 1 respectively.
                                    (if func-names 0 1))
                                 (fill-column))
                              (begin
                                (delete-char -2)
                                (insert ")\n")
                                (set! inside-paren-pair #f)
                                ;; Iterate over this function name again.
                                (set! func-names (cons name func-names)))
                              ;; Insert this defun name with a separator attached.
                              (insert name ", "))
                          ;; Otherwise, decide whether to start a list of defuns or
                          ;; to insert `name' on its own line.
                          (if (> (+ (current-column)
                                    (string-width name)
                                    (if func-names 1 2))
                                 (fill-column))
                              ;; ...would leave insufficient space for any
                              ;; subsequent defun names so insert it on its own
                              ;; line.
                              (insert (if func-names
                                          (format #f "(~a)\n" name)
                                          (format #f "(~a):" name)))
                              ;; Insert a new defun list, unless `name' is the last
                              ;; function name.
                              (insert (if (not func-names)
                                          (format #f "(~a):" name)
                                          (begin
                                            (set! inside-paren-pair #t)
                                            (format #f "(~a, " name)))))))
                  (set! first-line #f)
                  (loop)))
              ;; Close any open list of defuns.
              (when inside-paren-pair
                (delete-char -2)
                (insert "):"))))))

    (define (%pos thing)
      ;; Emacs's arithmetic coerces a marker; Scheme's does not. This is
      ;; the coercion for the positions `log-edit-fill-entry` compares.
      (if (markerp thing) (marker-position thing) thing))

    (define-command (log-edit-fill-entry justify)
      ;; GNU Emacs's `log-edit-fill-entry' (`log-edit.el:700').
      (interactive (list #f))
      (save-excursion
        (let* ((range (log-edit-changelog-paragraph))
               (beg (car range))
               (end (cadr range)))
          (if (= (%pos beg) (%pos end))
              ;; Not a ChangeLog entry, fill as normal.
              #f
              (let ((nbsp (string (integer->char 160))))
               (begin
                (set! end (copy-marker end))
                (goto-char beg)
                (let ((defuns-beg #f)
                      (defuns #f))
                  (let loop ()
                    ;; Match a regexp against the next ChangeLog entry.
                    ;; `defuns-beg' will be the end of the file name,
                    ;; which marks the beginning of the list of defuns.
                    (set! defuns-beg
                          (and (< (%pos beg) (%pos end))
                               (re-search-forward
                                (concat "\\(?1:"
                                        change-log-unindented-file-names-re
                                        "\\)\\|^\\(?1:\\)[[:blank:]]*(")
                                end #t)
                               (copy-marker (match-end 1))))
                    ;; Fill the intervening prose between the end of the
                    ;; last match and the beginning of the current match.
                    (let ((fill-indent-according-to-mode #t)
                          (e (if defuns-beg (match-beginning 0) end))
                          (b (begin (goto-char beg) (line-beginning-position)))
                          (space-beg #f)
                          (space-end #f))
                      (when (<= (line-end-position) (%pos e))
                        ;; Replace space characters within parentheses
                        ;; that resemble ChangeLog defun names between BEG
                        ;; and END with non-breaking spaces to prevent
                        ;; them from being considered break points by
                        ;; `fill-region'.
                        (save-excursion
                          (goto-char b)
                          (when (re-search-forward
                                 ;; Also replace spaces within defun lists
                                 ;; prefixed by a file name so that
                                 ;; fill-region never attempts to break
                                 ;; them, even if multiple items combine
                                 ;; with symbols to exceed the fill column
                                 ;; by the expressly permitted margin of 1
                                 ;; character.
                                 (concat "^\\([[:blank:]]*\\|\\* .*[[:blank:]]"
                                         "\\)(.*\\([[:space:]]\\).*):")
                                 e #t)
                            (set! space-beg (copy-marker (match-beginning 0)))
                            (set! space-end (copy-marker (match-end 0)))
                            (replace-regexp-in-region
                             "[[:space:]]" nbsp space-beg space-end)))
                        (call-with-buffer-local
                         'fill-indent-according-to-mode fill-indent-according-to-mode
                         (lambda () (fill-region b (%pos e) justify))))
                      ;; Restore the spaces replaced by NBSPs.
                      (when space-beg
                        (replace-string-in-region nbsp " "
                                                  space-beg space-end)
                        (set-marker space-beg #f)
                        (set-marker space-end #f)))
                    (if defuns-beg
                        (begin
                          (goto-char defuns-beg)
                          (set! defuns (change-log-read-defuns end))
                          (delete-region defuns-beg (point))
                          (log-edit--insert-filled-defuns defuns)
                          (set! beg (point))
                          (loop))
                        #f)))
                  #f)))
              #t)))

    (define (log-edit-do-auto-fill)
      ;; GNU Emacs's `log-edit-do-auto-fill' (`log-edit.el:762').
      (unless (> (save-excursion (rfc822-goto-eoh) (point))
                 (point))
        (do-auto-fill)))

    (define (log-edit-hide-buf . args)
      ;; GNU Emacs's `log-edit-hide-buf' (`log-edit.el:768').
      (let ((buf (if (pair? args) (car args) #f))
            (where (if (and (pair? args) (pair? (cdr args))) (cadr args) #f)))
        (set! buf (get-buffer (or buf log-edit-files-buf)))
        (when buf
          (save-selected-window
           (let ((win (get-buffer-window buf where)))
             (if win (guard (e (#t #f)) (delete-window win))))
           (bury-buffer buf)))))

    (define (log-edit-remember-comment . args)
      ;; GNU Emacs's `log-edit-remember-comment' (`log-edit.el:778').
      (let ((comment (if (pair? args) (car args) #f)))
        (unless comment (set! comment (buffer-string)))
        (when (or (ring-empty-p (log-edit-comment-ring))
                  (not (equal? comment
                               (ring-ref (log-edit-comment-ring) 0))))
          (ring-insert (log-edit-comment-ring) comment))))

    (define-command (log-edit-done)
      ;; GNU Emacs's `log-edit-done' (`log-edit.el:787').
      (interactive "")
      ;; Clean up empty headers.
      (goto-char (point-min))
      (let loop ()
        (when (looking-at (concat "^[a-z]*:" log-edit-header-contents-regexp))
          (let ((beg (match-beginning 0)))
            (goto-char (match-end 0))
            (if (string-match "\\`[ \n\t]*\\'" (match-string 1))
                (delete-region beg (point)))
            (loop))))
      ;; Get rid of leading empty lines.
      (goto-char (point-min))
      (when (looking-at "\\([ \t]*\n\\)+")
        (delete-region (match-beginning 0) (match-end 0)))
      ;; Get rid of trailing empty lines
      (goto-char (point-max))
      (skip-syntax-backward " ")
      (when (equal? (char-after) #\newline) (forward-char 1))
      (delete-region (point) (point-max))
      ;; Check for final newline
      (if (and (> (point-max) (point-min))
               (/= (char-before (point-max)) #\newline)
               (or (eq? (*log-edit-require-final-newline*) #t)
                   (and (*log-edit-require-final-newline*)
                        (y-or-n-p
                         (format #f "Buffer ~a does not end in newline.  Add one? "
                                 (buffer-name))))))
          (save-excursion
            (goto-char (point-max))
            (insert #\newline)))
      (log-edit-remember-comment)
      (let ((win (get-buffer-window log-edit-files-buf)))
        (if (and (*log-edit-confirm*)
                 (not (and (eq? (*log-edit-confirm*) 'changed)
                           (equal? (log-edit-files) (log-edit-initial-files))))
                 (begin
                   (log-edit-show-files)
                   (not (y-or-n-p "Really commit? "))))
            (begin (when (not win) (log-edit-hide-buf))
                   (message "Oh, well!  Later maybe?"))
            (begin
              (run-hooks *log-edit-done-hook*)
              (log-edit-hide-buf)
              (unless (or (*log-edit-keep-buffer*) (not (log-edit-parent-buffer)))
                (cvs-bury-buffer (current-buffer) (log-edit-parent-buffer)))
              (call-interactively (log-edit-callback))))))

    (define-command (log-edit-kill-buffer)
      ;; GNU Emacs's `log-edit-kill-buffer' (`log-edit.el:821').
      (interactive "")
      (log-edit-hide-buf)
      (let ((buf (current-buffer)))
        (quit-windows-on buf)
        (kill-buffer buf)))

    (define (log-edit-files)
      ;; GNU Emacs's `log-edit-files' (`log-edit.el:829').
      (guard (e (#t #f)) (funcall (log-edit-listfun))))

    (define-command (log-edit-mode-help)
      ;; GNU Emacs's `log-edit-mode-help' (`log-edit.el:834').
      (interactive "")
      (if (eq? (*last-command*) log-edit-mode-help)
          (describe-function (major-mode))
          (message "%s"
                   (substitute-command-keys
                    "Type `\\[log-edit-done]' to finish commit.  Try `\\[describe-function] log-edit-done' for more help."))))

    (define-custom *log-edit-common-indent* 0
      "Minimum indentation to use in `log-edit-set-common-indentation'."
      :group 'log-edit :type 'integer)

    (define (log-edit-set-common-indentation)
      ;; GNU Emacs's `log-edit-set-common-indentation'
      ;; (`log-edit.el:844').
      (save-excursion
        (let ((common (point-max)))
          (rfc822-goto-eoh)
          (let loop ()
            (if (< (point) (point-max))
                (begin
                  (if (not (looking-at "^[ \t]*$"))
                      (set! common (min common (current-indentation))))
                  (forward-line 1)
                  (loop))
                #f))
          (rfc822-goto-eoh)
          (indent-rigidly (point) (point-max)
                          (- (*log-edit-common-indent*) common)))))

    (define vc-patch-string #f)
    (define vc-log-fileset #f)

    (define *vc-diff-patch-string-function* (make-parameter #f))
    (define *vc-diff-fileset-function* (make-parameter #f))
    ;; ^ vc.el's two entry points, which are not ported; the functions
    ;; below signal through them.

    (define (log-edit-diff-patch)
      ;; GNU Emacs's `log-edit-diff-patch' (`log-edit.el:872').
      (if (*vc-diff-patch-string-function*)
          ((*vc-diff-patch-string-function*) vc-patch-string)
          (error "log-edit-diff-patch: vc.el is not ported")))

    (define-command (log-edit-diff-fileset)
      ;; GNU Emacs's `log-edit-diff-fileset' (`log-edit.el:877').
      (interactive "")
      (if (*vc-diff-fileset-function*)
          ((*vc-diff-fileset-function*) #f 'not-essential
                                        (list (log-edit-vc-backend) vc-log-fileset))
          (error "log-edit-diff-fileset: vc.el is not ported")))

    (define-command (log-edit-show-diff)
      ;; GNU Emacs's `log-edit-show-diff' (`log-edit.el:891').
      (interactive "")
      (funcall (log-edit-diff-function)))

    (define (log-edit-maybe-show-diff)
      ;; GNU Emacs's `log-edit-maybe-show-diff' (`log-edit.el:896').
      (unless (and (buffer-local-value (current-buffer) 'vc-parent-buffer #f)
                   (let ((parent (buffer-local-value (current-buffer)
                                                     'vc-parent-buffer #f)))
                     (with-current-buffer parent
                       (derived-mode-p 'diff-mode))))
        (save-selected-window
          (let ((*display-buffer-overriding-action*
                 (cons #f '((inhibit-same-window . #t)))))
            (funcall (log-edit-diff-function))))))

    (define-command (log-edit-show-files)
      ;; GNU Emacs's `log-edit-show-files' (`log-edit.el:916').
      (interactive "")
      (let* ((files (log-edit-files))
             (buf (get-buffer-create log-edit-files-buf)))
        (with-current-buffer buf
          (log-edit-hide-buf buf 'all)
          (set!buffer-read-only buf #f)
          (erase-buffer)
          (cvs-insert-strings files)
          (special-mode)
          (goto-char (point-min))
          (display-buffer buf '((display-buffer-below-selected)
                                (dedicated . t)
                                (window-height . shrink-window-if-larger-than-buffer)
                                (inhibit-same-window . t)
                                (reusable-frames . #f)
                                (inhibit-switch-frame . t))))))

    (define (log-edit-empty-buffer-p)
      ;; GNU Emacs's `log-edit-empty-buffer-p' (`log-edit.el:935').
      (or (= (point-min) (point-max))
          (save-excursion
            (goto-char (point-min))
            (let loop ()
              (if (and (looking-at "^\\([a-zA-Z]+: ?\\)?$")
                       (zero? (forward-line 1)))
                  (loop)
                  #f))
            (eobp))))

    (define (log-edit--make-header-line header . value-arg)
      ;; GNU Emacs's `log-edit--make-header-line' (`log-edit.el:945').
      (let ((value (if (pair? value-arg) (car value-arg) #f)))
        (concat (propertize (concat header ": ")
                            'field 'header
                            'rear-nonsticky #t)
                value
                "\n")))

    (define-command (log-edit-insert-message-template)
      ;; GNU Emacs's `log-edit-insert-message-template'
      ;; (`log-edit.el:953').
      (interactive "")
      (when (or (called-interactively? log-edit-insert-message-template)
                (log-edit-empty-buffer-p))
        (when (*log-edit-setup-add-author*)
          (insert (log-edit--make-header-line "Author")))
        (insert (log-edit--make-header-line "Summary") "\n")
        (end-of-line -1)))

    (define-command (log-edit-insert-cvs-template)
      ;; GNU Emacs's `log-edit-insert-cvs-template' (`log-edit.el:970').
      (interactive "")
      (when (or (called-interactively? log-edit-insert-cvs-template)
                (log-edit-empty-buffer-p))
        (when (file-readable-p "CVS/Template")
          (goto-char (point-max))
          (insert-file-contents "CVS/Template"))))

    (define-command (log-edit-done-strip-cvs-lines interactive)
      ;; GNU Emacs's `log-edit-done-strip-cvs-lines'
      ;; (`log-edit.el:981').
      (interactive "p")
      (when (or interactive (eq? (log-edit-vc-backend) 'CVS))
        (let ((case-fold-search #f))
          (goto-char (point-min))
          (parameterize ((*case-fold-search* #f))
            (flush-lines "^CVS:")))))

    (define-command (log-edit-insert-cvs-rcstemplate)
      ;; GNU Emacs's `log-edit-insert-cvs-rcstemplate'
      ;; (`log-edit.el:998').
      (interactive "")
      (when (or (called-interactively? log-edit-insert-cvs-rcstemplate)
                (log-edit-empty-buffer-p))
        (when (file-readable-p "CVS/Root")
          (goto-char (point-max))
          ;; Ignore the stderr stuff, even if it's an error.
          (call-process "cvs" #f '(t nil) #f
                        "checkout" "-p" "CVSROOT/rcstemplate"))))

    (define-command (log-edit-insert-filenames)
      ;; GNU Emacs's `log-edit-insert-filenames' (`log-edit.el:1011').
      (interactive "")
      (insert "Affected files:  \n"
              (mapconcat identity (log-edit-files) "  \n")))

    (define-command (log-edit-insert-filenames-without-changelog)
      ;; GNU Emacs's `log-edit-insert-filenames-without-changelog'
      ;; (`log-edit.el:1018').
      (interactive "")
      (let ((files
             (delq #f
                   (mapcar
                    (lambda (file)
                      (unless (or (cdr-safe (log-edit-changelog-entries file))
                                  (equal? (file-name-nondirectory file) "ChangeLog"))
                        file))
                    (log-edit-files)))))
        (when files
          (goto-char (point-max))
          (insert (mapconcat identity files ", ") ": "))))

    (define-command (log-edit-add-to-changelog)
      ;; GNU Emacs's `log-edit-add-to-changelog' (`log-edit.el:1033').
      (interactive "")
      (log-edit-remember-comment)
      (for-each
       (lambda (f)
         (let ((buffer-file-name (expand-file-name f)))
           (save-excursion
             (let ((saved (buffer-file-name (current-buffer))))
               (dynamic-wind
                (lambda () (set!buffer-file-name (current-buffer)
                                buffer-file-name))
                (lambda () (log-edit-comment-to-change-log #f #f))
                (lambda () (set!buffer-file-name (current-buffer) saved)))))))
       (log-edit-files)))

    (define *log-edit-changelog-use-first* (make-parameter #f))
    (define *log-edit-rewrite-tiny-change* (make-parameter #t))
    (define *log-edit-rewrite-fixes* (make-parameter #f))
    (define *log-edit-author* (make-parameter #f))

    (define (log-edit-add-field field value)
      ;; GNU Emacs's `log-edit-add-field' (`log-edit.el:1064').
      (rfc822-goto-eoh)
      (if (save-excursion (re-search-backward
                           (concat "^" field ":\\([ \t]*\\)$") #f #t))
          (replace-match (concat " " value) #t #t #f 1)
          (insert field ": " value "\n"
                  (if (looking-at "\n") "" "\n"))))

    (define *diff-add-log-current-defuns-function* (make-parameter #f))
    ;; ^ diff-mode.el's, which is not ported.

    (define-command (log-edit-generate-changelog-from-diff)
      ;; GNU Emacs's `log-edit-generate-changelog-from-diff'
      ;; (`log-edit.el:1071').
      (interactive "")
      (let* ((entries
              (with-current-buffer
                  (let* ((diff-buf #f)
                         (*display-buffer-overriding-action*
                          (cons (lambda (buf alist)
                                  (set! diff-buf buf)
                                  (display-buffer-no-window buf alist))
                                '((allow-no-window . #t)))))
                    (log-edit-show-diff)
                    diff-buf)
                (if (*diff-add-log-current-defuns-function*)
                    ((*diff-add-log-current-defuns-function*))
                    (error "log-edit-generate-changelog-from-diff: diff-mode.el is not ported"))))
             (single-line-summary
              (and (length= entries 1)
                   (length< (cdar entries) 2)
                   (< (point) (save-excursion (rfc822-goto-eoh) (point)))
                   (save-excursion (forward-line 0) (looking-at "Summary:")))))
        (change-log-insert-entries entries)
        (when single-line-summary
          (delete-char -1)
          (insert " "))))

    (define-command (log-edit-insert-changelog use-first)
      ;; GNU Emacs's `log-edit-insert-changelog' (`log-edit.el:1103').
      (interactive "P")
      (save-excursion
        (let ((eoh (save-excursion (rfc822-goto-eoh) (point))))
          (when (<= (point) eoh)
            (goto-char eoh)
            (if (looking-at "\n") (forward-char 1))))
        (let ((author
               (parameterize ((*log-edit-changelog-use-first*
                               (or use-first
                                   (eq? (*last-command*) log-edit-insert-changelog))))
                 (log-edit-insert-changelog-entries (log-edit-files)))))
          (log-edit-set-common-indentation)
          ;; Add an Author: field if appropriate.
          (when author
            (log-edit-add-field "Author" (car author))
            (log-edit-add-field "Summary" ""))
          ;; Add a Fixes: field if applicable.
          (when (pair? (*log-edit-rewrite-fixes*))
            (rfc822-goto-eoh)
            (when (re-search-forward (car (*log-edit-rewrite-fixes*)) #f #t)
              (let ((start (match-beginning 0))
                    (end (match-end 0))
                    (fixes (match-substitute-replacement
                            (cdr (*log-edit-rewrite-fixes*)))))
                (delete-region start end)
                (log-edit-add-field "Fixes" fixes))))
          (and (*log-edit-strip-single-file-name*)
               (begin
                 (rfc822-goto-eoh)
                 (if (looking-at "\n") (forward-char 1))
                 (looking-at "\\*\\s-+"))
               (let ((start (point)))
                 (forward-line 1)
                 (when (not (re-search-forward "^\\*\\s-+" #f #t))
                   (goto-char start)
                   (skip-chars-forward "^():")
                   (skip-chars-forward ": ")
                   (delete-region start (point)))))
          ;; FIXME also add "Co-authored-by" when appropriate.
          ;; Bzr accepts multiple --author arguments, others (?) don't.
          (and (*log-edit-rewrite-tiny-change*)
               (eq? 'tiny (cdr author))
               (goto-char (point-max))
               (insert "\nCopyright-paperwork-exempt: yes\n")))))

    ;;----------------------------------------------------------------
    ;; Reading the ChangeLog (`log-edit.el:1152-1500').
    ;;----------------------------------------------------------------

    (define (log-edit-narrow-changelog)
      ;; GNU Emacs's `log-edit-narrow-changelog' (`log-edit.el:1152').
      (or (eq? (major-mode) 'change-log-mode)
          (error "log-edit-narrow-changelog: Current buffer isn't a ChangeLog"))
      (goto-char (point-min))
      ;; Skip date line and subsequent blank lines.
      (forward-line 1)
      (if (looking-at "[ \t\n]*\n")
          (goto-char (match-end 0)))
      (let ((start (point)))
        (forward-page 1)
        (narrow-to-region start (point))
        (goto-char (point-min))))

    (define (log-edit-changelog-paragraph)
      ;; GNU Emacs's `log-edit-changelog-paragraph'
      ;; (`log-edit.el:1167').
      (beginning-of-line)
      (if (looking-at "^[ \t]*$")
          (skip-chars-backward " \t\n" (point-min)))
      (list (begin
              (if (re-search-backward "^[ \t]*\n" #f 'or-to-limit)
                  (goto-char (match-end 0)))
              (point))
            (if (re-search-forward "^[ \t\n]*$" #f #t)
                (match-beginning 0)
                (point-max))))

    (define (log-edit-changelog-subparagraph)
      ;; GNU Emacs's `log-edit-changelog-subparagraph'
      ;; (`log-edit.el:1180').
      (end-of-line)
      (if (search-backward "*" #f #t)
          (list (begin (beginning-of-line) (point))
                (begin
                  (forward-line 1)
                  (if (re-search-forward "^[ \t]*[\n*]" #f #t)
                      (match-beginning 0)
                      (point-max))))
          (list (point) (point))))

    (define (log-edit-changelog-entry)
      ;; GNU Emacs's `log-edit-changelog-entry' (`log-edit.el:1194').
      (save-excursion
        (if (*log-edit-changelog-full-paragraphs*)
            (log-edit-changelog-paragraph)
            (log-edit-changelog-subparagraph))))

    (define (log-edit-changelog-ours-p)
      ;; GNU Emacs's `log-edit-changelog-ours-p' (`log-edit.el:1214').
      (let ((name (or (*add-log-full-name*) (user-full-name)))
            (mail (or (*add-log-mailing-address*) (user-mail-address)))
            (time (or (and (procedure? (*add-log-time-format*))
                           (funcall (*add-log-time-format*)
                                    #f add-log-time-zone-rule))
                      (format-time-string "%Y-%m-%d"))))
        (if (not (*log-edit-changelog-use-first*))
            (looking-at (regexp-quote (format #f "~a  ~a  <~a>" time name mail)))
            ;; Check the author, to potentially add it as a "Author: " header.
            (when (looking-at "[^ \t]")
              (when (and (*log-edit-author*)
                         (not (looking-at (format #f ".+  .+  <~a>"
                                                  (regexp-quote mail))))
                         (looking-at ".+  \\(.+  <.+>\\) *\\((tiny change)\\)?"))
                (let ((author (string-replace "  " " "
                                              (match-string 1))))
                  (unless (and (*log-edit-author*)
                               (string-match (regexp-quote author)
                                             (car (*log-edit-author*))))
                    (if (not (*log-edit-author*))
                        (*log-edit-author*
                         (cons author (if (match-string 2) 'tiny)))
                        (begin
                          (set-car! (*log-edit-author*)
                                  (concat (car (*log-edit-author*)) ", " author))
                          (and (match-string 2) (not (cdr (*log-edit-author*)))
                               (set-cdr! (*log-edit-author*) 'tiny)))))))
              #t))))

    (define (log-edit-changelog-entries file)
      ;; GNU Emacs's `log-edit-changelog-entries' (`log-edit.el:1246').
      (let ((changelog-file-name
             ;; Emacs `let`-binds `default-directory` here so that
             ;; `find-change-log` searches from FILE's directory; the
             ;; variable is a buffer slot, so the dynamic binding is
             ;; `call-with-buffer-local`.
             (call-with-buffer-local
              'default-directory (file-name-directory (expand-file-name file))
              (lambda ()
                (let ((visiting-buffer (find-buffer-visiting file)))
                  ;; If there is a buffer visiting FILE, and it has a local
                  ;; value for `change-log-default-name', use that.
                  (or (and visiting-buffer
                           (local-variable-p 'change-log-default-name
                                             visiting-buffer)
                           (with-current-buffer visiting-buffer
                             (change-log-default-name)))
                      ;; `find-change-log' uses `change-log-default-name' if set
                      ;; and sets it before exiting, so we need to work around
                      ;; that memoizing which is undesired here.
                      (begin
                        (set!change-log-default-name #f)
                        (find-change-log))))))))
        (when (or (find-buffer-visiting changelog-file-name)
                  (file-exists-p changelog-file-name)
                  (*add-log-dont-create-changelog-file*))
          (with-current-buffer
              (add-log-find-changelog-buffer changelog-file-name)
            (unless (eq? (major-mode) 'change-log-mode) (change-log-mode))
            (goto-char (point-min))
            (if (looking-at "\\s-*\n") (goto-char (match-end 0)))
            (if (not (log-edit-changelog-ours-p))
                (list (current-buffer))
                (save-restriction
                  (log-edit-narrow-changelog)
                  (goto-char (point-min))
                  (let ((pattern (log-edit-changelog--pattern
                                  file changelog-file-name)))
                    (let ((texts '())
                          (pos (point)))
                      (let loop ()
                        (when (and (not (eobp))
                                   (re-search-forward pattern #f #t))
                          (let ((entry (log-edit-changelog-entry)))
                            (if (< (elt entry 1) (max (+ 1 pos) (point)))
                                ;; This is not relevant, actually.
                                #f
                                (set! texts (cons entry texts)))
                            ;; Make sure we make progress.
                            (set! pos (max (+ 1 pos) (elt entry 1)))
                            (goto-char pos))
                          (loop)))
                      (cons (current-buffer) texts)))))))))

    (define (log-edit-changelog--pattern file changelog-file-name)
      ;; GNU Emacs's `log-edit-changelog--pattern' (`log-edit.el:1307').
      (if (eq? (aref file (- (string-length file) 1)) #\/)
          ;; Match any files inside this directory.
          (concat "^\t\\* " (unless (string=? file "./") file))
          ;; Search for the name of FILE relative to the ChangeLog.  If that
          ;; doesn't occur anywhere, they're not using full relative
          ;; filenames in the ChangeLog, so just look for FILE; we'll accept
          ;; some false positives.
          (let ((pattern (file-relative-name
                          file (file-name-directory changelog-file-name))))
            ;; FIXME: When can the above return an empty string?
            (if (or (string=? pattern "")
                    (not (save-excursion
                           (search-forward pattern #f #t))))
                (set! pattern (file-name-nondirectory file)))
            (concat "\\(^\\|[^[:alnum:]]\\)"
                    (regexp-quote pattern)
                    "\\($\\|[^[:alnum:]]\\)"))))

    (define (log-edit-changelog-insert-entries buffer beg end . files)
      ;; GNU Emacs's `log-edit-changelog-insert-entries'
      ;; (`log-edit.el:1328').
      (let ((opoint (point))
            (log-name (buffer-file-name buffer))
            (case-fold-search #f)
            (bound #f))
        (insert-buffer-substring buffer beg end)
        (set! bound (point-marker))
        (when log-name
          (for-each
           (lambda (f)
             (save-excursion
               (goto-char opoint)
               (when (parameterize ((*case-fold-search* #f))
                       (re-search-forward
                        (concat "\\(^\\|[ \t]\\)\\("
                                (file-relative-name
                                 f (file-name-directory log-name))
                                "\\)[, :\n]")
                        bound #t))
                 (replace-match f #t #t #f 2))))
           files))
        ;; Eliminate tabs at the beginning of the line.
        (save-excursion
          (goto-char opoint)
          (let loop ()
            (when (re-search-forward "^\\(\t+\\)" bound #t)
              (replace-match "" #t #t)
              (loop))))))

    (define (log-edit-insert-changelog-entries files)
      ;; GNU Emacs's `log-edit-insert-changelog-entries'
      ;; (`log-edit.el:1352').
      (let ((log-entries '())
            (log-edit-author #f))
        (parameterize ((*log-edit-author* log-edit-author))
          ;; Note that any ChangeLog entry can apply to more than one file.
          ;; Here we construct a log-entries list with elements of the form
          ;;   ((LOGBUFFER ENTRYSTART ENTRYEND) FILE1 FILE2...)
          (for-each
           (lambda (file)
             (let* ((entries (log-edit-changelog-entries file))
                    (buf (car entries))
                    (key #f)
                    (entry #f))
               (for-each
                (lambda (region)
                  (set! key (cons buf region))
                  (set! entry (assoc key log-entries))
                  (if entry
                      (set-cdr! entry (append (cdr entry) (list file)))
                      (set! log-entries (cons (list key file) log-entries))))
                (cdr entries))))
           files)
          ;; Check whether all log entries come from the same ChangeLog file.
          (if (length= (seq-uniq (map car (map car log-entries))) 1)
              ;; If so, extract the commit message in toto from that file.
              (log-edit-insert-changelog-entry (car (car (car log-entries))))
              ;; Otherwise, map over the entries constructed from each ChangeLog
              ;; file used, and extract the strings.
              (for-each
               (lambda (log-entry)
                 (apply log-edit-changelog-insert-entries
                        (append (car log-entry) (cdr log-entry)))
                 (insert "\n"))
               (nreverse log-entries)))
          ;; No newline after the last entry.
          (when log-entries
            (delete-char -1))
          (*log-edit-author*))))

    (define *vc-deduce-fileset-function* (make-parameter #f))

    (define (log-edit-insert-changelog-entry buffer)
      ;; GNU Emacs's `log-edit-insert-changelog-entry'
      ;; (`log-edit.el:1388').
      (let ((summary #f) (beg #f) (end #f) (files-in-changelog '()))
        (with-current-buffer buffer
          (save-restriction
            (log-edit-narrow-changelog)
            (set! summary
                  (let ((s (buffer-substring-no-properties (pos-bol) (pos-eol))))
                    (and (string-match "^\t\\([^*].+\\)$" s)
                         (match-string 1 s))))
            (set! beg (or (and summary (forward-line)
                               (skip-syntax-forward " ")
                               (goto-char (pos-bol)))
                          (point)))
            (set! end (point-max))
            ;; List of changed files according to the ChangeLog entry.
            (save-excursion
              (let* ((bfn (buffer-file-name buffer))
                     (bn (buffer-name buffer))
                     (fnd (or (and bfn (file-name-directory bfn))
                              ;; If ChangeLog buffer is not visiting a file,
                              ;; extract the directory from the buffer name.
                              (and
                               (string-match "\\`\\*changes to \\(.+\\)\\*\\'" bn)
                               (match-string 1 bn)))))
                (let loop ()
                  (when (re-search-forward "\t\\* \\([^ :\n]+\\)[ :\n]" #f #t)
                    (let ((fn (expand-file-name
                               (concat fnd (match-string-no-properties 1)))))
                      (when (file-exists-p fn)
                        (set! files-in-changelog (cons fn files-in-changelog))))
                    (loop)))))))
        (log-edit-changelog-insert-entries buffer beg end)
        (when summary (log-edit-set-header "Summary" summary #f))
        (unless (if (*vc-deduce-fileset-function*)
                    (cl-subsetp
                     files-in-changelog
                     (save-current-buffer
                      (lambda ()
                        (nth 2 ((*vc-deduce-fileset-function*)
                                #f #f 'state-model-only-files))))
                     ':test equal?)
                    ;; vc.el is not ported: the fileset check is skipped.
                    #t)
          (display-warning
           'log-edit
           "A file in the ChangeLog entry is not in the changeset to commit!
Remove this discrepancy before committing the changes by adjusting as
appropriate either the ChangeLog entry or the selection of files to commit."))))

    (define-command (log-edit-toggle-header header value)
      ;; GNU Emacs's `log-edit-toggle-header' (`log-edit.el:1442').
      (interactive (list (read-string "Header: ") (read-string "Value: ")))
      (log-edit-set-header header value #t))

    (define-command (log-edit-set-header header value toggle)
      ;; GNU Emacs's `log-edit-set-header' (`log-edit.el:1447').
      (interactive
       (list (read-string "Header: ") (read-string "Value: ") #f))
      (let ((val #t)
            (line (log-edit--make-header-line header value)))
        (save-excursion
          (save-restriction
            (rfc822-goto-eoh)
            (narrow-to-region (point-min) (point))
            (goto-char (point-min))
            (if (re-search-forward (concat "^" header ":"
                                           log-edit-header-contents-regexp)
                                   #f #t)
                (let ((newval (not (and toggle (string=? (match-string 1) value)))))
                  (set! val newval)
                  (if newval
                      (replace-match line #t #t)
                      (replace-match "" #t #t #f 1)))
                (insert line)))
          (rfc822-goto-eoh)
          (delete-horizontal-space)
          (unless (looking-at "\n")
            (insert "\n")))
        val))

    (define (log-edit-extract-headers headers comment)
      ;; GNU Emacs's `log-edit-extract-headers' (`log-edit.el:1473').
      (with-temp-buffer
        (insert comment)
        (rfc822-goto-eoh)
        (narrow-to-region (point-min) (point))
        (let ((case-fold-search #t)
              (summary #f)
              (res '()))
          (for-each
           (lambda (header)
             (goto-char (point-min))
             (let loop ()
               (when (re-search-forward (concat "^" (car header)
                                                ":" log-edit-header-contents-regexp)
                                        #f #t)
                 (let ((txt (match-string 1)))
                   (replace-match "" #t #t)
                   (if (eq? #t (cdr header))
                       (set! summary txt)
                       (if (procedure? (cdr header))
                           (set! res (nconc res (funcall (cdr header) txt)))
                           (begin
                             (push txt res)
                             (push (or (cdr header) (car header)) res)))))
                 (loop))))
           (if (assoc "Summary" headers) headers
               (cons '("Summary" . #t) headers)))
          ;; Remove header separator if the header is empty.
          (widen)
          (goto-char (point-min))
          (when (looking-at "\\([ \t]*\n\\)+")
            (delete-region (match-beginning 0) (match-end 0)))
          (if summary (insert summary "\n\n"))
          (cons (buffer-string) res))))

    (define (log-edit--toggle-amend last-msg-fn)
      ;; GNU Emacs's `log-edit--toggle-amend' (`log-edit.el:1510').
      (when (log-edit-toggle-header "Amend" "yes")
        (goto-char (point-max))
        (unless (bolp) (insert "\n"))
        (insert (funcall last-msg-fn))
        (save-excursion
          (rfc822-goto-eoh)
          (forward-line 1)
          (let ((pt (point)))
            (and (zero? (forward-line 1))
                 (looking-at "\n\\|\\'")
                 (let ((summary (buffer-substring-no-properties
                                 pt (if (bolp) (- (point) 1) (point)))))
                   (skip-chars-forward " \n")
                   (delete-region pt (point))
                   (log-edit-set-header "Summary" summary #f)))))))

    ;;----------------------------------------------------------------
    ;; The key bindings and the menu, at the end because a `define-key`
    ;; resolves its command as the form runs (`log-edit.el:57-107').
    ;;----------------------------------------------------------------

    (define-key log-edit-mode-map (kbd "C-c C-c") log-edit-done)
    (define-key log-edit-mode-map (kbd "C-c C-a") log-edit-insert-changelog)
    (define-key log-edit-mode-map (kbd "C-c C-w")
      log-edit-generate-changelog-from-diff)
    (define-key log-edit-mode-map (kbd "C-c C-d") log-edit-show-diff)
    (define-key log-edit-mode-map (kbd "C-c C-f") log-edit-show-files)
    (define-key log-edit-mode-map (kbd "C-c C-k") log-edit-kill-buffer)
    (define-key log-edit-mode-map (kbd "M-n") log-edit-next-comment)
    (define-key log-edit-mode-map (kbd "M-p") log-edit-previous-comment)
    (define-key log-edit-mode-map (kbd "M-r") log-edit-comment-search-backward)
    (define-key log-edit-mode-map (kbd "M-s") log-edit-comment-search-forward)
    (define-key log-edit-mode-map (kbd "C-c ?") log-edit-mode-help)

    (easy-menu-define log-edit-menu log-edit-mode-map
      "Menu used for `log-edit-mode'." '("Log-Edit"
        #("Done" log-edit-done
         :help "Exit log-edit and proceed with the actual action.")
        "--"
        #("Insert ChangeLog" log-edit-insert-changelog
         :help "Insert a log message by looking at the ChangeLog")
        #("Generate ChangeLog" log-edit-generate-changelog-from-diff
         :help "Generate a log message from the diff and insert it into this buffer")
        #("Add to ChangeLog" log-edit-add-to-changelog
         :help "Insert this log message into the appropriate ChangeLog file")
        "--"
        #("Show diff" log-edit-show-diff
         :help "Show the diff for the files to be committed.")
        #("List files" log-edit-show-files
         :help "Show the list of relevant files.")
        "--"
        #("Previous comment" log-edit-previous-comment
         :help "Cycle backwards through comment history")
        #("Next comment" log-edit-next-comment
         :help "Cycle forwards through comment history.")
        #("Search comment forward" log-edit-comment-search-forward
         :help "Search forwards through comment history for a substring match of str")
        #("Search comment backward" log-edit-comment-search-backward
         :help "Search backwards through comment history for substring match of str")))

    (set! log-edit-tool-bar-map
          (let ((map (make-sparse-keymap)))
            (tool-bar-local-item-from-menu 'find-file "new" map
                                           #f ':label "New File"
                                           ':vert-only #t)
            (tool-bar-local-item-from-menu 'menu-find-file-existing "open" map
                                           #f ':label "Open" ':vert-only #t)
            (tool-bar-local-item-from-menu 'dired "diropen" map #f ':vert-only #t)
            (tool-bar-local-item-from-menu 'kill-this-buffer "close" map #f
                                           ':vert-only #t)
            (define-key-after map #(separator-1) menu-bar-separator)
            (tool-bar-local-item-from-menu 'log-edit-done "commit"
                                           map log-edit-mode-map ':vert-only #t
                                           ':help
                                           "Exit log buffer and commit the changes")
            (define-key-after map #(separator-2) menu-bar-separator)
            (tool-bar-local-item-from-menu 'log-edit-insert-changelog
                                           "load-changelog"
                                           map log-edit-mode-map ':vert-only #t
                                           ':help
                                           "Produce log message from ChangeLog file")
            (tool-bar-local-item-from-menu 'log-edit-generate-changelog-from-diff
                                           "gen-changelog"
                                           map log-edit-mode-map ':vert-only #t
                                           ':help
                                           "Generate log message skeleton from diffs")
            (tool-bar-local-item-from-menu 'log-edit-add-to-changelog
                                           "ins-changelog"
                                           map log-edit-mode-map ':vert-only #t
                                           ':help
                                           "Insert this log message into ChangeLog file")
            (define-key-after map #(separator-3) menu-bar-separator)
            (tool-bar-local-item-from-menu 'log-edit-show-diff
                                           "view-diff"
                                           map log-edit-mode-map ':vert-only #t
                                           ':help
                                           "View diffs for the files to be committed")
            (tool-bar-local-item-from-menu 'log-edit-show-files
                                           "info"
                                           map log-edit-mode-map ':vert-only #t
                                           ':help
                                           "View list of files to be committed")
            map))

    (define-custom *log-edit-hook*
        (list log-edit-insert-message-template
              log-edit-insert-cvs-template
              log-edit-insert-changelog
              log-edit-show-files)
      "Hook run at the end of `log-edit'."
      :version "31.1"
      :group 'log-edit
      :type 'hook)
    ;; ^ The real declaration, here because its STANDARD names
    ;; procedures defined above. It replaces the empty parameter made
    ;; at the top of the section.

    ;; The seam `add-log-edit-prev-comment` calls, installed at load.
    (*log-edit-previous-comment-function* log-edit-previous-comment)

    ))

